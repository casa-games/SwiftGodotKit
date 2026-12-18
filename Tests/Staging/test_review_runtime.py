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
        self.enterContext(patch.dict(review.os.environ, GODOT_BIN="official"))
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
        self.assertEqual(lanes, ["official", "strict"])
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
