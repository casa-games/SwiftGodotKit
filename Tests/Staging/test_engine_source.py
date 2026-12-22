"""Replay the release checks against disposable Git repositories without network access."""
import json
from pathlib import Path
import subprocess
import tempfile
from unittest import TestCase
from unittest.mock import patch

from scripts import engine_source, release


class EnginePublicationTests(TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory())).resolve()
        self.remote = self.root / "remote"
        self.remote.mkdir()
        self.git("init", "-q", "-b", "master")
        for key, value in [("user.name", "Test"), ("user.email", "test@example.invalid"),
                           ("commit.gpgsign", "false"), ("tag.gpgsign", "false"),
                           ("uploadpack.allowfilter", "true"), ("core.hooksPath", "/dev/null")]:
            self.git("config", key, value)
        self.base = self.commit("control")
        self.git("switch", "-q", "-c", "casa/runtime")
        self.runtime = self.commit("runtime")
        self.native = self.root / "GodotApple/config/godot.json"
        self.generator = self.root / "SwiftGodot/Dependencies/godot.json"
        self.native.parent.mkdir(parents=True)
        self.generator.parent.mkdir(parents=True)
        self.pin(self.runtime)
        self.enterContext(patch.multiple(engine_source, CASA=self.remote.as_uri(), UPSTREAM=self.remote.as_uri()))

    def git(self, *args):
        return subprocess.check_output(["git", *args], cwd=self.remote, text=True).strip()

    def commit(self, text):
        (self.remote / "content").write_text(text)
        self.git("add", "content")
        self.git("commit", "-qm", text)
        return self.git("rev-parse", "HEAD")

    def pin(self, sha):
        repo = "casa-games/godot" if sha != self.base else "godotengine/godot"
        self.native.write_text(json.dumps(dict(revision=sha, upstream_revision=self.base,
                                               version="4.9-dev", repository=repo)))
        self.generator.write_text(json.dumps(dict(revision=sha, version=f"4.9.dev.custom_build.{sha[:9]}")))

    def test_live_build_ignores_local_override_and_recovers_both_archives(self):
        env = {"GODOT_SOURCE": "/local"}
        with patch.dict(engine_source.os.environ, GIT_DIR="/not-a-checkout", GIT_WORK_TREE="/not-a-tree"):
            pin = release.prepare_engine(self.root, env, True)
        self.assertEqual(pin["revision"], self.runtime)
        self.assertEqual(env["GODOT_SOURCE"], str(self.root / "godot"))
        for sha in (self.base, self.runtime):
            expected = subprocess.check_output(["git", "archive", sha], cwd=self.remote)
            self.assertEqual(subprocess.check_output(["git", "archive", sha], cwd=env["GODOT_SOURCE"]), expected)

    def test_local_rehearsal_preserves_local_source_without_fetch(self):
        env = {"GODOT_SOURCE": "/local"}
        with patch.object(engine_source, "fetch") as fetch:
            release.prepare_engine(self.root, env, False)
        fetch.assert_not_called()
        self.assertEqual(env["GODOT_SOURCE"], "/local")

    def test_bootstrap_from_annotated_archive_and_refuse_replacement(self):
        self.git("tag", "-a", "casa/archive/v0.3.0", "-m", "previous runtime")
        self.commit("new runtime")
        engine_source.bootstrap(self.root)
        self.assertEqual((self.root / "godot/content").read_text(), "runtime")
        with self.assertRaisesRegex(ValueError, "already exists"):
            engine_source.bootstrap(self.root)

    def test_unpublished_object_and_lightweight_archive_are_insufficient(self):
        self.git("tag", "casa/archive/light")
        self.git("branch", "fix/open-pr")
        self.commit("new runtime")
        with self.assertRaisesRegex(ValueError, "annotated"):
            engine_source.bootstrap(self.root)
        self.assertFalse((self.root / "godot").exists())

    def test_same_short_hash_but_wrong_generator_commit(self):
        self.generator.write_text(json.dumps(dict(revision=self.runtime[:9] + "0"*31,
                                                   version=f"4.9.dev.custom_build.{self.runtime[:9]}")))
        with self.assertRaisesRegex(ValueError, "generated"):
            engine_source.read_pin(self.root)

    def test_wrong_repository_does_not_change_the_fetch_source(self):
        pin = json.loads(self.native.read_text())
        self.native.write_text(json.dumps(pin | {"repository": "someone/else"}))
        with self.assertRaisesRegex(ValueError, "casa-games/godot"):
            engine_source.read_pin(self.root)

    def test_unpublished_upstream_base_is_rejected(self):
        self.pin("0" * 40)
        with patch.object(engine_source, "CASA", "invalid"):
            native = json.loads(self.native.read_text())
            native.update(repository="godotengine/godot", upstream_revision="0" * 40)
            self.native.write_text(json.dumps(native))
            with self.assertRaisesRegex(ValueError, "Godot fetch failed"):
                engine_source.bootstrap(self.root)
        self.assertFalse((self.root / "godot").exists())

    def test_unmodified_upstream_needs_no_casa_patch(self):
        self.pin(self.base)
        with patch.object(engine_source, "CASA", "invalid"):
            engine_source.bootstrap(self.root)
        self.assertEqual((self.root / "godot/content").read_text(), "control")

    def test_two_patches_rejected_even_with_shallow_commits(self):
        self.pin(self.commit("second"))
        with self.assertRaisesRegex(ValueError, "single commit"):
            engine_source.fetch(engine_source.read_pin(self.root), self.root / "godot", commits_only=True)

    def test_release_gate_rechecks_publication_without_a_consumer(self):
        pin = engine_source.read_pin(self.root)
        proof = self.root / "proof.json"
        proof.write_text(json.dumps(dict(version=2, godot=pin, public=True, repositories={},
                                         verifiedAt="2026-01-01T15:00:00+00:00",
                                         seconds=dict.fromkeys(release.LANES, 12), totalSeconds=32)))
        with patch.multiple(release, PROOF=proof, STACK=self.root), \
             patch.object(release, "snapshot", return_value={}), patch.object(release, "verify_locks") as locks:
            release.release_check(None, None)
            locks.assert_called_once_with()
            self.commit("moved")
            with self.assertRaisesRegex(ValueError, "Publish"):
                release.release_check(None, None)
