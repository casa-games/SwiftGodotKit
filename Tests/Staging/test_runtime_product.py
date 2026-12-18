from pathlib import Path
import plistlib
import struct
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from scripts import runtime_product as product


class ProductTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(TemporaryDirectory()))
        self.app = self.root / "Sample.app"
        self.app.mkdir()
        (self.app / "Info.plist").write_bytes(plistlib.dumps(dict(CFBundleExecutable="Sample")))
        self.pack = self.root / "main.pck"
        self.pin = "a" * 40
        self.enterContext(patch.object(product, "GODOT", dict(version="4.9-dev")))
        self.enterContext(patch.object(product, "ENGINE", self.pin))
        self.code = f"4.9.dev.custom_build\x00{self.pin}".encode()
        (self.app / "Sample").write_bytes(self.code)
        self.header = struct.pack("<4sIIII", b"GDPC", 3, 4, 9, 0)
        self.pack.write_bytes(self.header)
        (self.app / self.pack.name).write_bytes(self.header)

    def test_debug_image_and_full_revision_are_required(self):
        product.verify_product(self.app, self.pack)
        debug = self.app / "Sample.debug.dylib"
        for data in (self.code[:-1], self.code.replace(b"dev", b"stable"), self.code.replace(b"4.9", b"4.8")):
            debug.write_bytes(data)
            with self.subTest(data=data), self.assertRaisesRegex(ValueError, "linked"):
                product.verify_product(self.app, self.pack)
        debug.write_bytes(self.code)
        product.verify_product(self.app, self.pack)

    def test_stale_pack_is_rejected(self):
        (self.app / self.pack.name).write_bytes(self.header + b"old")
        with self.assertRaisesRegex(ValueError, "outdated"):
            product.verify_product(self.app, self.pack)

    def test_pack_header_and_exact_version(self):
        for data in (self.header[:-1], b"FAIL" + self.header[4:],
                     struct.pack("<4sIIII", b"GDPC", 3, 4, 8, 0),
                     struct.pack("<4sIIII", b"GDPC", 3, 4, 9, 1)):
            self.pack.write_bytes(data)
            with self.subTest(data=data), self.assertRaisesRegex(ValueError, "resource pack"):
                product.verify_pack(self.pack)
        with patch.object(product, "GODOT", dict(version="4.9.1-stable")):
            product.verify_pack(self.pack)
