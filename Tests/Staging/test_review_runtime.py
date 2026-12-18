from pathlib import Path
from tempfile import TemporaryDirectory
import json
import subprocess
import unittest
from unittest.mock import patch

from scripts import review_runtime as review


class RuntimeReviewTests(unittest.TestCase):
    def setUp(self):
        self.folder = Path(self.enterContext(TemporaryDirectory()))
        self.run_step = self.enterContext(patch.object(review, "run"))
        self.enterContext(patch.dict(review.os.environ, GODOT_BIN="standard", GAME_ROOT=""))
        self.enterContext(patch.object(subprocess, "check_output", return_value="strict\n"))
        self.revisions = self.enterContext(patch.object(review, "revisions", return_value={"Kit": "a"}))

    def receipt(self):
        return json.loads((self.folder / "review.json").read_text())

    def test_keeps_editors_separate(self):
        lanes = []
        def trace(folder, env, name, *_):
            if name.endswith("-bridge"):
                lanes.append(env["GODOT_BIN"])
        self.run_step.side_effect = trace
        review.review(self.folder)
        self.assertEqual(lanes, ["standard", "strict"])
        self.assertTrue(self.receipt()["passed"])

    def test_early_failure_is_recorded(self):
        self.run_step.side_effect = subprocess.CalledProcessError(1, "probe")
        with self.assertRaises(subprocess.CalledProcessError):
            review.review(self.folder)
        self.assertFalse(self.receipt()["passed"])
        self.assertFalse(self.receipt()["steps"][-1]["passed"])

    def test_changed_source_invalidates_success(self):
        self.revisions.side_effect = [{"Kit": "a"}, {"Kit": "b"}]
        with self.assertRaisesRegex(ValueError, "revisions changed"):
            review.review(self.folder)
        self.assertFalse(self.receipt()["passed"])


    def test_dirty_checkout_writes_failed_receipt(self):
        self.revisions.side_effect = ValueError("dirty")
        with self.assertRaisesRegex(ValueError, "dirty"):
            review.review(self.folder)
        self.assertFalse(self.receipt()["passed"])
        self.assertEqual(self.receipt()["error"], "dirty")
        self.run_step.assert_not_called()

    def test_lock_is_verified_before_and_after_review(self):
        lock = self.folder / "tools/godot/engine.lock.json"
        lock.parent.mkdir(parents=True)
        config = self.folder / "config/godot.json"
        config.parent.mkdir()
        native = {"version": "4.9-dev", "revision": "abc", "upstream_revision": "def"}
        config.write_text(json.dumps(dict(native, sha256="ignored")))
        def write(repo="a", **fields):
            lock.write_text(json.dumps(dict(repositories={"Kit": repo}, godot=dict(native, **fields))))
        with patch.dict(review.os.environ, GAME_ROOT=str(self.folder)), patch.object(review, "ENGINE", self.folder):
            for mismatch in (dict(repo="b"), dict(version="4.9"), dict(revision="xyz"),
                             dict(upstream_revision="xyz")):
                write(**mismatch)
                with self.assertRaisesRegex(ValueError, "consumer lock"):
                    review.review(self.folder)
                self.assertFalse(self.receipt()["passed"])
                self.run_step.assert_not_called()
            write()
            review.review(self.folder)
            self.assertEqual(self.receipt()["native"], native)
            self.assertEqual(self.run_step.call_args.args[1]["SWIFTGODOT_PROBE_ROOT"],
                             str(self.folder / "probes"))
            self.run_step.side_effect = lambda *_: write(repo="b")
            with self.assertRaisesRegex(ValueError, "consumer lock"):
                review.review(self.folder)
            self.assertFalse(self.receipt()["passed"])
