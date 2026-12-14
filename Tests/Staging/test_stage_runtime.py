"""Exercise the staging boundary without compiling an engine."""
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from scripts.stage_runtime import NATIVE, ROOT, SLICES, ENGINE, FRAMEWORK, digest, stage


class StageRuntimeTests(unittest.TestCase):
    def setUp(self):
        self.scratch = TemporaryDirectory()
        self.addCleanup(self.scratch.cleanup)
        root = Path(self.scratch.name)
        self.source = root / "build" / FRAMEWORK
        self.target = root / FRAMEWORK
        self.receipt = self.source.parent / "libgodot.json"
        for name in ["Info.plist", "ios-arm64/libgodotkit.a", "ios-arm64-simulator/libgodotkit.a"]:
            file = self.source / name
            file.parent.mkdir(exist_ok=True, parents=True)
            file.write_text(name)
        for platform in SLICES:
            header = self.source / platform / "Headers/libgodot.h"
            header.parent.mkdir()
            header.write_bytes((ROOT / "Sources/libgodot/libgodot.h").read_bytes())
        self.apple = json.loads((NATIVE / "config/apple.json").read_text())
        self.write_receipt(ENGINE)
        self.target.mkdir()
        (self.target / "existing").write_text("preserve")

    def write_receipt(self, revision):
        files = {str(path.relative_to(self.source)): digest(path)
                 for path in self.source.rglob("*") if path.is_file()}
        self.receipt.write_text(json.dumps({"inputs": {"godot": {"revision": revision}, "apple": self.apple}, "files": files}))

    def test_success(self):
        stage(self.source, self.target)
        self.assertEqual((self.target / "Info.plist").read_text(), "Info.plist")
        self.assertFalse((self.target / "existing").exists())

    def test_tampered(self):
        (self.source / "ios-arm64/libgodotkit.a").write_text("different")
        with self.assertRaisesRegex(ValueError, "differ"):
            stage(self.source, self.target)
        self.assertTrue((self.target / "existing").exists())

    def test_wrong_engine(self):
        self.write_receipt("wrong")
        with self.assertRaisesRegex(ValueError, "revision"):
            stage(self.source, self.target)
        self.assertTrue((self.target / "existing").exists())

    def test_symbolic_link(self):
        (self.source / "replacement").symlink_to("Info.plist")
        with self.assertRaisesRegex(ValueError, "symbolic link"):
            stage(self.source, self.target)
        self.assertTrue((self.target / "existing").exists())

    def test_failed_swap_restores_previous_framework(self):
        rename = Path.rename

        def fail_commit(source, target):
            if target == self.target and source.name == FRAMEWORK:
                raise OSError("interrupted replacement")
            return rename(source, target)

        with patch.object(Path, "rename", fail_commit):
            with self.assertRaisesRegex(OSError, "interrupted replacement"):
                stage(self.source, self.target)
        self.assertEqual((self.target / "existing").read_text(), "preserve")

    def test_old_deployment(self):
        self.apple["ios"] = "15.0"
        self.write_receipt(ENGINE)
        with self.assertRaisesRegex(ValueError, "Stale Apple"):
            stage(self.source, self.target)
        self.assertTrue((self.target / "existing").exists())

    def test_api_drift_even_with_matching_receipt(self):
        (self.source / SLICES[0] / "Headers/libgodot.h").write_text("void other(void);")
        self.write_receipt(ENGINE)
        with self.assertRaisesRegex(ValueError, "C interface"):
            stage(self.source, self.target)

    def test_check_is_read_only(self):
        stage(self.source, self.target)
        stage(self.source, self.target, check=True)
        (self.target / "Info.plist").write_text("drift")
        with self.assertRaisesRegex(ValueError, "differ"):
            stage(self.source, self.target, check=True)
        self.assertEqual((self.target / "Info.plist").read_text(), "drift")
