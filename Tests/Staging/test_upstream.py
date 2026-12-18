import json
from pathlib import Path
import subprocess
import tempfile
from unittest import TestCase
from unittest.mock import patch

from scripts import upstream as u


def git(repo, *args):
    return subprocess.check_output(["git", *args], cwd=repo, text=True).strip()


def init(repo):
    repo.mkdir()
    git(repo, "init", "-q", "-b", "main")
    git(repo, "config", "user.name", "Test")
    git(repo, "config", "user.email", "test@example.invalid")
    git(repo, "config", "commit.gpgsign", "false")
    git(repo, "config", "core.hooksPath", "/dev/null")


def commit(repo, message):
    git(repo, "add", ".")
    git(repo, "commit", "-qm", message)
    return git(repo, "rev-parse", "HEAD")


class UpstreamTests(TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        self.repo = self.root / "SwiftGodotKit"
        init(self.repo)
        self.file = self.repo / "file"
        self.file.write_text("old\n")
        self.base = commit(self.repo, "base")

    def test_divergence_patch_match_survives_revert_and_is_not_ancestry(self):
        self.file.write_text("new\n")
        local = commit(self.repo, "local change")
        git(self.repo, "switch", "-q", "-c", "other", self.base)
        self.file.write_text("new\n")
        commit(self.repo, "same diff, different subject")
        self.file.write_text("old\n")
        other = commit(self.repo, "revert")
        comparison = u.compare(self.repo, local, other, True)
        self.assertEqual(comparison["status"], "diverged")
        self.assertEqual((comparison["ahead"], comparison["behind"]), (1, 2))
        self.assertTrue(comparison["treeDiff"])
        self.assertEqual(comparison["localNonMerges"], [
            dict(commit=local, equivalentPatch=True, subject="local change")])
        self.assertEqual(u.compare(self.repo, self.base, local, True)["status"], "behind")

    def test_merge_included_in_counts_but_not_in_change_list(self):
        git(self.repo, "switch", "-qc", "feature")
        self.file.write_text("new\n")
        change = commit(self.repo, "feature")
        git(self.repo, "switch", "-q", "main")
        git(self.repo, "merge", "--no-ff", "-qm", "merge", change)
        comparison = u.compare(self.repo, u.head(self.repo), self.base, True)
        self.assertEqual(comparison["ahead"], 2)
        self.assertEqual(comparison["localNonMerges"], [
            dict(commit=change, equivalentPatch=False, subject="feature")])

    def test_unrelated_or_missing_history_does_not_claim_deltas(self):
        git(self.repo, "switch", "-q", "--orphan", "other")
        self.file.write_text("new root\n")
        other = commit(self.repo, "unrelated")
        for tip, reason in ((other, "no common ancestor"), ("0" * 40, "fetch tip to compare"),
                            (None, "no trusted tracking ref")):
            self.assertEqual(u.compare(self.repo, self.base, tip, True), dict(status=reason))

    def test_apple_patch_checks_are_independent_and_leave_index_untouched(self):
        self.file.write_text("new\n")
        delta = git(self.repo, "diff") + "\n"
        # Changes on disk cannot masquerade as an upstream commit.
        self.assertEqual(u.patch_status(self.repo, delta), "forward applies")
        self.assertEqual(git(self.repo, "diff", "--cached"), "")
        self.assertEqual(self.file.read_text(), "new\n")
        commit(self.repo, "land")
        self.assertIn("review for removal", u.patch_status(self.repo, delta))
        self.assertEqual(git(self.repo, "status", "--porcelain"), "")
        self.file.write_text("incompatible\n")
        commit(self.repo, "conflict")
        self.assertIn("context", u.patch_status(self.repo, delta))

    def test_cached_report_rejects_wrong_owner_and_never_queries_network(self):
        git(self.repo, "remote", "add", "origin", "https://github.com/example/SwiftGodotKit.git")
        git(self.repo, "update-ref", "refs/remotes/origin/main", self.base)
        self.assertIsNone(u.cached_tip(self.repo, "origin", "casa-games/SwiftGodotKit"))
        self.file.write_text("dirty\n")
        native = dict(version="1", revision=self.base, upstream_revision="b"*40)
        for name in ("GodotApple", "SwiftGodot"):
            repo = self.root / name
            init(repo)
            (repo / "config").mkdir()
            (repo / "config/godot.json").write_text(json.dumps(native))
            commit(repo, "initial")
        consumer = self.root / "My Game"
        lock = consumer / "tools/godot/engine.lock.json"
        lock.parent.mkdir(parents=True)
        pins = {name: u.head(self.root / name) for name in u.PROJECTS}
        pins["SwiftGodot"] = "f" * 40
        lock.write_text(json.dumps(dict(repositories=pins, godot=native)))
        git(self.repo, "remote", "set-url", "origin", "git@github.com:casa-games/SwiftGodotKit.git")
        with patch.object(u, "public_tip", side_effect=AssertionError):
            report = u.collect(self.root, games=[consumer])
        self.assertTrue(report["repositories"]["SwiftGodotKit"]["dirty"])
        game, = report["consumers"]
        self.assertTrue(game["engineMatches"])
        for wrong in (dict(native, upstream_revision="c"*40), dict(version="1", revision=self.base)):
            lock.write_text(json.dumps(dict(repositories=pins, godot=wrong)))
            self.assertFalse(u.consumer(self.root, consumer, report["repositories"], report["engine"])["engineMatches"])
        self.assertTrue(game["pins"]["SwiftGodotKit"]["casaMain"])
        self.assertEqual(game["pins"]["SwiftGodot"]["status"], "missing commit")
        self.assertEqual(game["pins"]["GodotApple"]["status"], "current HEAD")

    def test_live_cannot_silently_substitute_a_cached_ref(self):
        with patch.object(u, "public_tip", side_effect=ValueError("offline")):
            with self.assertRaisesRegex(ValueError, "offline"):
                u.inspect(self.repo, True, False)
        with patch.object(u, "public_tip", return_value="f" * 40):
            live = u.inspect(self.repo, True, False)
        self.assertEqual(live["refs"]["origin"]["status"], "fetch tip to compare")
