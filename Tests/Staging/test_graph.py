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

    def validate(self, revision=None, changes=""):
        def git(args, text):
            if "status" in args:
                return changes
            return revision or self.expected[args[2].name][1]["revision"]
        with patch.object(graph.subprocess, "check_output", side_effect=git):
            graph.verify_dependencies(self.expected, self.packages, self.state)

    def test_warm_build_with_cached_old_dependency(self):
        graph.verify_log(self.log)
        self.validate()

    def test_aliased_package_locations_still_require_the_correct_checkout(self):
        alias = self.root / "developer root"
        alias.symlink_to(graph.SWIFT.parent, target_is_directory=True)
        log = self.log.replace(str(graph.SWIFT.parent), str(alias))
        graph.verify_sources(log)
        alias.unlink()
        alias.symlink_to(self.packages, target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "source location"):
            graph.verify_sources(log)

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

    def test_matching_head_with_local_edits(self):
        for changes in (" M Sources/Existing.swift", "?? Sources/Extra.swift"):
            with self.subTest(changes=changes), self.assertRaisesRegex(ValueError, "Modified"):
                self.validate(changes=changes)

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

    def runtime_fixture(self, platform="iphoneos", configuration="Release"):
        product = self.root / f"Build/Products/{configuration}-{platform}"
        intermediates = self.root / "Build/Intermediates.noindex"

        def inputs(project, target, name, modules):
            folder = intermediates / f"{project}.build/{product.name}/{target}.build/Objects-normal/arm64"
            folder.mkdir(parents=True)
            (folder / f"{name}.LinkFileList").write_text(" ".join(f'"{product}/{m}.o"' for m in modules))

        inputs("Host", "Host", "Host", ["SwiftGodotKit"])
        inputs("SwiftGodot", "SwiftGodot-product-t", "SwiftGodot", ["SwiftGodot", "SwiftGodotRuntime"])
        relative = "SwiftGodot.framework/SwiftGodot"
        app = product / "Host.app"
        source = product / "PackageFrameworks" / relative
        embedded = app / "Frameworks" / relative
        for framework in (source, embedded):
            framework.parent.mkdir(parents=True)
            framework.touch()
        commands = f"  name @rpath/{relative} (offset 24)\n"
        return product, app, source, embedded, commands

    @patch.object(graph, "load_commands")
    def test_device_must_embed_the_framework_built_by_this_package(self, commands):
        product, app, source, embedded, load = self.runtime_fixture()
        table = {
            app / "Host": load + "  path @executable_path/Frameworks (offset 12)\n",
            source: "  uuid original\n",
            embedded: "  uuid original\n",
        }
        commands.side_effect = table.__getitem__
        graph.verify_runtime(self.root, product, app)
        table[embedded] = "  uuid stale\n"
        with self.assertRaisesRegex(ValueError, "unexpected framework"):
            graph.verify_runtime(self.root, product, app)
        table[app / "Host"] = load + f"  path {product}/PackageFrameworks (offset 12)\n"
        with self.assertRaisesRegex(ValueError, "unexpected framework"):
            graph.verify_runtime(self.root, product, app)

    @patch.object(graph, "load_commands")
    def test_device_debug_ignores_only_the_current_mac_package_runpath(self, commands):
        product, app, source, embedded, load = self.runtime_fixture(configuration="Debug")
        debug = app / "Host.debug.dylib"
        debug.touch()
        package = f"  path {product}/PackageFrameworks (offset 12)\n"
        bundle = "  path @executable_path/Frameworks (offset 12)\n"
        table = {
            debug: load + package + bundle,
            source: "  uuid original\n",
            embedded: "  uuid original\n",
        }
        commands.side_effect = table.__getitem__
        graph.verify_runtime(self.root, product, app)

        old = self.root / "Stale/Debug-iphoneos/PackageFrameworks"
        (old / "SwiftGodot.framework").mkdir(parents=True)
        (old / "SwiftGodot.framework/SwiftGodot").touch()
        for path in (str(old), "@loader_path/../PackageFrameworks"):
            with self.subTest(path=path), self.assertRaisesRegex(ValueError, "unexpected framework"):
                table[debug] = load + package + f"  path {path} (offset 12)\n" + bundle
                graph.verify_runtime(self.root, product, app)

        table[debug] = load + package
        with self.assertRaisesRegex(ValueError, "cannot be resolved"):
            graph.verify_runtime(self.root, product, app)
        table[debug] += bundle
        table[embedded] = "  uuid stale\n"
        with self.assertRaisesRegex(ValueError, "unexpected framework"):
            graph.verify_runtime(self.root, product, app)
        embedded.unlink()
        with self.assertRaisesRegex(ValueError, "cannot be resolved"):
            graph.verify_runtime(self.root, product, app)

    @patch.object(graph, "load_commands")
    def test_linker_accepts_aliased_roots_but_rejects_identically_named_stale_objects(self, commands):
        product, app, source, embedded, load = self.runtime_fixture("iphonesimulator")
        alias = self.root / "alias"
        alias.symlink_to(product, target_is_directory=True)
        commands.return_value = load + f"  path {alias}/PackageFrameworks (offset 12)\n"
        for path in (self.root / "Build").rglob("*.LinkFileList"):
            path.write_text(path.read_text().replace(str(product), str(alias)))
        graph.verify_runtime(self.root, product, app)
        alias.unlink()
        alias.symlink_to(self.root / "other", target_is_directory=True)
        with self.assertRaisesRegex(ValueError, "linker inputs"):
            graph.verify_runtime(self.root, product, app)

    @patch.object(graph, "load_commands")
    def test_simulator_must_not_search_an_old_provider_first(self, commands):
        product, app, source, embedded, load = self.runtime_fixture("iphonesimulator")
        commands.return_value = load + f"  path {product}/PackageFrameworks (offset 12)\n"
        graph.verify_runtime(self.root, product, app)
        old = product / "SwiftGodot.framework/SwiftGodot"
        old.parent.mkdir()
        old.touch()
        commands.return_value = f"  path {product} (offset 12)\n" + commands.return_value
        with self.assertRaisesRegex(ValueError, "unexpected framework"):
            graph.verify_runtime(self.root, product, app)
