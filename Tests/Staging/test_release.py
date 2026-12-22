"""Exercise the coordinated release gates without touching any public refs."""
import json
from pathlib import Path
import subprocess
import tempfile
from unittest import TestCase
from unittest.mock import patch

from scripts import release


class StackReleaseTests(TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name).resolve()
        self.repo = self.root / "Example"
        self.repo.mkdir()
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.name", "Test")
        self.git("config", "user.email", "test@example.invalid")
        self.git("config", "commit.gpgsign", "false")
        self.git("config", "tag.gpgsign", "false")
        self.git("config", "core.hooksPath", "/dev/null")
        (self.repo / "file").write_text("test")
        self.git("add", "file")
        self.git("commit", "-qm", "test")
        self.sha = self.git("rev-parse", "HEAD")
        self.pins = {"Example": self.sha}
        for name, value in [("PROJECTS", ("Example",)), ("url", lambda _: self.repo.as_uri())]:
            control = patch.object(release, name, value)
            control.start()
            self.addCleanup(control.stop)

    def git(self, *args):
        return subprocess.check_output(["git", *args], text=True, cwd=self.repo).strip()

    def test_clean_clone_uses_commits_and_excludes_products(self):
        (self.repo / "product").write_text("untracked")
        with self.assertRaisesRegex(ValueError, "set aside"):
            release.snapshot(self.root)
        for live in [False, True]:
            clone = self.root / str(live)
            clone.mkdir()
            release.checkout(self.root, clone, self.pins, live)
            self.assertEqual(release.snapshot(clone), self.pins)
            self.assertFalse((clone / "Example/product").exists())

    def test_clean_environment_keeps_editor_and_jobs_but_drops_developer_overrides(self):
        overrides = dict(GENERATE_DOCS="1", DOCS_OUTPUT="old", GAME_ROOT="old", SIMULATOR_ID="old",
                         KIT_BUILD_ROOT="old", SWIFTGODOT_SCRATCH="old", MAKEFLAGS="-n",
                         GODOT_BIN="editor", JOBS="3")
        with patch.dict(release.os.environ, overrides, clear=True):
            self.assertEqual(release.build_environment(self.root),
                             dict(GODOT_BIN="editor", JOBS="3", KIT_BUILD_ROOT=str(self.root / "xcode")))

    def test_clean_release_rechecks_external_editor_with_cloned_inputs(self):
        native = self.root / "GodotApple"
        checkout = self.root / "isolated"
        receipt = Path("build/editors") / self.sha / "editor.json"
        (native / receipt).parent.mkdir(parents=True)
        (native / receipt).write_text("trusted")
        config = checkout / "GodotApple/config/godot.json"
        config.parent.mkdir(parents=True)
        config.write_text(json.dumps(dict(revision=self.sha)))
        editor = str(native / "external editor")
        env = {}
        with patch.object(subprocess, "check_output", return_value=editor + "\n") as host, \
             patch.object(subprocess, "run") as cloned:
            release.prepare_editor(self.root, checkout, env)
            self.assertEqual(host.call_args.kwargs["cwd"], native)
            self.assertEqual(cloned.call_args.kwargs["cwd"], checkout / "GodotApple")
            self.assertEqual(env["GODOT_BIN"], editor)
            self.assertEqual((checkout / "GodotApple" / receipt).read_text(), "trusted")
            self.assertTrue(cloned.call_args.kwargs["check"])
            cloned.side_effect = subprocess.CalledProcessError(1, "verify")
            with self.assertRaises(subprocess.CalledProcessError):
                release.prepare_editor(self.root, checkout, env)

    def test_public_main_must_match(self):
        with self.assertRaisesRegex(ValueError, "main differs"):
            release.checkout(self.root, self.root / "check", {"Example": "a" * 40}, True)
        with self.assertRaisesRegex(ValueError, "main differs"):
            release.check_remote(self.repo, "a" * 40, None)

    def test_require_matching_annotated_public_tag(self):
        release.check_remote(self.repo, self.sha, None)
        self.git("tag", "v0.1.0")
        with self.assertRaisesRegex(ValueError, "annotated"):
            release.check_remote(self.repo, self.sha, "v0.1.0")
        self.git("tag", "-a", "v0.2.0", "-m", "coordinated")
        release.check_remote(self.repo, self.sha, "v0.2.0")
        with self.assertRaisesRegex(ValueError, "annotated"):
            release.check_remote(self.repo, self.sha, "v0.3.0")
        with self.assertRaisesRegex(ValueError, "release tag"):
            release.check_remote(self.repo, self.sha, "*")

    def test_release_requires_public_complete_proof_of_these_revisions(self):
        pin = dict(version="4.9-dev", revision=self.sha, upstream_revision="a" * 40)
        report = dict(version=2, godot=pin, public=True, repositories=self.pins, totalSeconds=32,
                      verifiedAt="2026-01-01T15:00:00+00:00", seconds=dict.fromkeys(release.LANES, 12))
        release.check_proof(report, self.pins, pin)
        for bad in [dict(public=False), dict(seconds={"host": 3}), dict(repositories={}),
                    dict(verifiedAt="yesterday"), dict(verifiedAt="2026-01-01"), dict(totalSeconds=0),
                    dict(totalSeconds="30"), dict(totalSeconds=1), dict(totalSeconds=float("nan")),
                    dict(version=1), dict(godot={}), dict(godot=pin | {"revision": "b" * 40}),
                    dict(seconds=dict.fromkeys(release.LANES, -1))]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                release.check_proof(report | bad, self.pins, pin)

    @patch.object(release, "verify_locks")
    def test_consumer_matches_exact_git_and_godot_revisions(self, verify):
        config = self.root / "GodotApple/config/godot.json"
        config.parent.mkdir(parents=True)
        engine = dict(version="4.9-dev", revision="a"*40, upstream_revision="c"*40)
        config.write_text(json.dumps(engine))
        lock = self.repo / "tools/godot/engine.lock.json"
        lock.parent.mkdir(parents=True)
        lock.write_text(json.dumps(dict(repositories=self.pins, godot=engine)))
        self.git("add", "tools")
        self.git("commit", "-qm", "pins")
        release.check_consumer(self.root, self.repo, self.pins)
        verify.assert_called_once_with(self.repo)
        with self.assertRaises(ValueError):
            release.check_consumer(self.root, self.repo, {})
        for key in ("revision", "upstream_revision"):
            config.write_text(json.dumps(engine | {key: "b"*40}))
            with self.subTest(key=key), self.assertRaisesRegex(ValueError, "pins do not match"):
                release.check_consumer(self.root, self.repo, self.pins)

    def test_consumer_pins_must_be_committed_even_if_the_worktree_matches(self):
        lock = self.repo / "tools/godot/engine.lock.json"
        lock.parent.mkdir(parents=True)
        lock.write_text("{}")
        self.git("add", "tools")
        self.git("commit", "-qm", "pins")
        lock.write_text(json.dumps(dict(repositories=self.pins)))
        with self.assertRaisesRegex(ValueError, "Commit"):
            release.check_consumer(self.root, self.repo, self.pins)

    def test_each_phase_waits_for_its_prerequisites(self):
        completed = set()

        def verify(root, name, env):
            if name == "host":
                self.assertTrue({"engine", "bindings"} <= completed)
            elif name in {"package", "signal", "demo"}:
                self.assertIn("host", completed)
            completed.add(name)
            return 1

        with patch.object(release, "lane", side_effect=verify):
            for workers in ["1", "3"]:
                completed.clear()
                times = release.run_phases(self.root, {"STACK_WORKERS": workers})
                self.assertEqual(set(times), set(release.LANES))
            with self.assertRaises(ValueError):
                release.run_phases(self.root, {"STACK_WORKERS": "0"})

    def test_failed_prep_stops_all_xcode_builds(self):
        def fail(root, name, env):
            if name == "host":
                raise ValueError("staging")

        with patch.object(release, "lane", side_effect=fail) as run:
            with self.assertRaisesRegex(ValueError, "staging"):
                release.run_phases(self.root, {})
            self.assertEqual({call.args[1] for call in run.call_args_list}, {"engine", "bindings", "host"})

    def test_no_followup_after_failed_stage(self):
        with patch.object(release.subprocess, "run", return_value=subprocess.CompletedProcess([], 2)) as task:
            with self.assertRaisesRegex(ValueError, "build failed"):
                release.lane(self.root, "engine", {})
        task.assert_called_once()
