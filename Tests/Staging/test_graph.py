"""Regression checks for stale locks, inherited binary providers and warm builds."""
from pathlib import Path
from tempfile import TemporaryDirectory
import json
import unittest
from unittest.mock import patch

from scripts import check_graph as graph


class GraphTests(unittest.TestCase):
    def setUp(self):
        scratch = TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.packages = self.root / "SourcePackages"
        self.log = f"""Fetching from example/SwiftGodotBinary (cached)
Resolved source packages:
  SwiftGodot: {graph.SWIFT} @ local
  SwiftGodotKit: {graph.ROOT}
** BUILD SUCCEEDED **
"""
        self.expected = graph.pins(graph.SWIFT / "Package.resolved")
        self.state = {"dependencies": [], "artifacts": [
            {"source": {"type": "local"}, "targetName": "ios_libgodot", "path": str(graph.ROOT / graph.FRAMEWORK)}
        ]}
        for name, (url, pin) in self.expected.items():
            (self.packages / "checkouts" / name).mkdir(parents=True)
            self.state["dependencies"].append({
                "packageRef": {"identity": name, "location": url},
                "subpath": name, "state": {"checkoutState": pin.copy()}
            })

    def validate(self, revision=None):
        def git(args, text):
            return revision or self.expected[args[2].name][1]["revision"]
        with patch.object(graph.subprocess, "check_output", side_effect=git):
            graph.verify_dependencies(self.expected, self.packages, self.state)

    def test_warm_build_with_cached_old_dependency(self):
        graph.verify_log(self.log)
        self.validate()

    def test_wrong_graph_or_build_errors(self):
        for log in (self.log.replace("  SwiftGodot:", "  SwiftGodotBinary:"),
                    self.log.replace(str(graph.SWIFT), "/other"),
                    self.log.replace("BUILD SUCCEEDED", "BUILD FAILED"),
                    self.log + "LLVM Profile Error: default.profraw",
                    self.log + "file.swift:31: warning: deprecated"):
            with self.subTest(log=log), self.assertRaises(ValueError):
                graph.verify_log(log)

    def test_duplicate_pin(self):
        data = json.loads((graph.SWIFT / "Package.resolved").read_text())
        data["pins"].append(data["pins"][0])
        path = self.root / "bad.json"
        path.write_text(json.dumps(data))
        with self.assertRaises(ValueError):
            graph.pins(path)

    def test_revision_drift(self):
        with self.assertRaisesRegex(ValueError, "revision"):
            self.validate("0" * 40)

    def test_wrong_version(self):
        self.state["dependencies"][0]["state"]["checkoutState"]["version"] = "0.0.0"
        with self.assertRaises(ValueError):
            self.validate()

    def test_mixed_provider(self):
        self.state["dependencies"].append({"packageRef": {"identity": "swiftgodotbinary"}})
        with self.assertRaises(ValueError):
            self.validate()

    def test_wrong_archive(self):
        d = self.root / "Build/Products/Debug-iphonesimulator"
        d.mkdir(parents=True)
        (d / "libgodotkit.a").write_bytes(b"wrong slice")
        receipt = {"files": {"ios-arm64-simulator/libgodotkit.a": "0" * 64}}
        with self.assertRaisesRegex(ValueError, "archive"):
            graph.verify_product(self.root, d, "ios-arm64-simulator", receipt)
