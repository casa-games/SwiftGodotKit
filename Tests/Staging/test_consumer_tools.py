import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import call, patch
from urllib.error import HTTPError

from scripts import consumer_tools
from scripts.maintenance import compare, lookup, swift_candidates


class ConsumerToolsTests(TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.tools = self.root / "tools"
        self.tools.mkdir()
        self.apple = self.root / "apple"
        self.apple.mkdir()

    def test_independent_swift_tools_graph_reuses_identical_pins_only(self):
        def pin(name, version):
            return dict(identity=name, kind="remoteSourceControl", location="https://github.com/apple/" + name,
                        state=dict(version=version, revision="a" * 40))
        shared = pin("swift-argument-parser", "1.8.2")
        items = [shared, pin("swift-algorithms", "1.2.1"), pin("swift-numerics", "1.1.1")]
        (self.apple / "Package.resolved").write_text(json.dumps(dict(pins=items)))
        docs = {shared["identity"]: (shared["location"], shared["state"])}
        self.assertEqual([name for name, _, _ in consumer_tools.inventory(self.root, docs)],
                         ["swift-algorithms", "swift-numerics"])
        docs[shared["identity"]] = (shared["location"], dict(version="1.8.1"))
        self.assertEqual(next(consumer_tools.inventory(self.root, docs))[0], "swift-argument-parser (tools)")

    def test_missing_or_unreviewed_lock_stops_discovery(self):
        self.assertEqual(list(consumer_tools.inventory(self.root, {})), [])
        (self.apple / "Package.swift").touch()
        with self.assertRaisesRegex(ValueError, "Missing consumer Swift tools lock"):
            list(consumer_tools.inventory(self.root, {}))
        pin = dict(identity="custom", kind="remoteSourceControl", location="https://example.org/custom",
                   state=dict(version="1.0.0"))
        (self.apple / "Package.resolved").write_text(json.dumps(dict(pins=[pin])))
        with self.assertRaisesRegex(ValueError, "Review consumer Swift package"):
            list(consumer_tools.inventory(self.root, {}))

    def test_release_urls_identify_their_own_pins_without_executing_scripts(self):
        (self.tools / "cli.py").write_text(
            'raise AssertionError("do not import")\n'
            'JQ = "1.8.2"\nIM = "7.1.2-38"\n'
            'A = f"https://github.com/jqlang/jq/releases/download/jq-{JQ}/jq"\n'
            'B = f"https://github.com/ImageMagick/ImageMagick/releases/download/{IM}/img"\n')
        (self.tools / "audio").mkdir()
        (self.tools / "audio/render.py").write_text(
            'VERSION = "1.2.3"\n'
            'URL = f"https://github.com/sfztools/sfizz/releases/download/{VERSION}/source"\n')
        (self.tools / "proof.sh").write_text('exit 99\npw=1.66.1\nnpm install "playwright@$pw"\n')
        self.assertCountEqual(list(consumer_tools.inventory(self.root, {})), [
            ("ImageMagick", "7.1.2-38", "github:ImageMagick/ImageMagick"),
            ("jq", "1.8.2", "github:jqlang/jq"),
            ("sfizz", "1.2.3", "github:sfztools/sfizz"),
            ("Playwright", "1.66.1", "npm:playwright"),
        ])

    def test_ambiguous_browser_pin_requires_review(self):
        (self.tools / "proof.sh").write_text('pw=1.65.0\npw=1.66.1\nnpm install "playwright@$pw"\n')
        with self.assertRaisesRegex(ValueError, "one exact version for Playwright"):
            list(consumer_tools.inventory(self.root, {}))

    def test_ambiguous_installers_fail_without_reading_test_fixtures(self):
        fixture = 'V = "1.8.2"\nURL = f"https://github.com/jqlang/jq/releases/download/jq-{V}/jq"\n'
        (self.tools / "tests").mkdir()
        (self.tools / "tests/fixture.py").write_text(fixture)
        self.assertEqual(list(consumer_tools.inventory(self.root, {})), [])
        for name in ("cli.py", "tools.py"):
            (self.tools / name).write_text(fixture)
        with self.assertRaisesRegex(ValueError, "Duplicate consumer installer"):
            list(consumer_tools.inventory(self.root, {}))

    @patch("scripts.consumer_tools.subprocess.check_output", return_value="cmake version 4.5.2\n")
    @patch("scripts.consumer_tools.shutil.which", return_value="/opt/homebrew/bin/cmake")
    def test_unpinned_cmake_uses_the_selected_executable_only_when_declared(self, which, command):
        self.assertEqual(list(consumer_tools.inventory(self.root, {})), [])
        command.assert_not_called()
        (self.root / "Brewfile").write_text('brew "cmake"\n')
        self.assertEqual(list(consumer_tools.inventory(self.root, {})), [("CMake", "4.5.2", "brew:cmake")])
        command.assert_called_once_with(["/opt/homebrew/bin/cmake", "--version"], text=True, timeout=10)
        which.return_value = None
        self.assertEqual(next(consumer_tools.inventory(self.root, {}))[1], "missing")
        self.assertEqual(compare("CMake", "missing", "4.5.2"), "optional tool missing")

    @patch("scripts.consumer_tools.subprocess.check_output")
    @patch("scripts.consumer_tools.shutil.which")
    def test_browser_tools_use_selected_node_keg_and_webp_encoder(self, which, command):
        (self.root / "Brewfile").write_text('brew "node"\nbrew "webp"\n')
        (self.tools / "browser.sh").write_text('export PATH="/opt/homebrew/opt/node@26/bin:$PATH"\n')
        which.side_effect = lambda tool, path: path + "/" + tool
        command.side_effect = ["1.6.0\nlibsharpyuv: 0.4.2\n", "v26.15.1\n"]
        self.assertEqual(list(consumer_tools.brew_tools(self.root)), [
            ("WebP", "1.6.0", "brew:webp"), ("Node.js (LTS)", "26.15.1", "node:lts"),
        ])
        self.assertEqual(command.call_args_list, [
            call(["/opt/homebrew/bin/cwebp", "-version"], text=True, timeout=10),
            call(["/opt/homebrew/opt/node@26/bin/node", "-v"], text=True, timeout=10),
        ])

    @patch("scripts.consumer_tools.subprocess.check_output")
    @patch("scripts.consumer_tools.shutil.which", return_value="node")
    def test_node_requires_the_selected_stable_major(self, which, command):
        (self.root / "Brewfile").write_text('brew "node@26"\n')
        command.return_value = "v27.0.0-alpha.0.5.0\n"
        with self.assertRaisesRegex(ValueError, "stable version"):
            list(consumer_tools.brew_tools(self.root))
        which.assert_called_once_with("node", path="/opt/homebrew/opt/node@26/bin")
        command.return_value = "v24.12.0\n"
        with self.assertRaisesRegex(ValueError, "Expected Node.js 26"):
            list(consumer_tools.brew_tools(self.root))
        (self.tools / "browser.sh").write_text('export PATH="/opt/homebrew/opt/node@24/bin:$PATH"\n')
        with self.assertRaisesRegex(ValueError, "Conflicting Node.js majors"):
            list(consumer_tools.brew_tools(self.root))

    @patch("scripts.maintenance.download")
    def test_node_feed_chooses_newest_lts_and_rejects_missing_lts(self, download):
        download.return_value = json.dumps([
            {"version": "v27.0.0-alpha.0.5.0", "lts": False},
            {"version": "v27.0.0", "lts": False},
            {"version": "v26.9.0", "lts": "Lithium"},
            {"version": "v26.15.1", "lts": "Lithium"},
            {"version": "v24.12.0", "lts": "Krypton"},
        ])
        self.assertEqual(lookup("node:lts"), "26.15.1")
        download.assert_called_once_with("https://nodejs.org/dist/index.json")
        download.return_value = '[{"version":"v27.0.0","lts":false}]'
        with self.assertRaisesRegex(ValueError, "No Node.js LTS"):
            lookup("node:lts")

    @patch("scripts.maintenance.download")
    def test_provider_release_formats(self, download):
        download.return_value = b'{"draft":false,"prerelease":false,"tag_name":"jq-1.8.2"}'
        self.assertEqual(lookup("github:jqlang/jq"), "1.8.2")
        download.return_value = b'{"version":"1.66.1"}'
        self.assertEqual(lookup("npm:playwright"), "1.66.1")
        download.assert_called_with("https://registry.npmjs.org/playwright/latest")
        self.assertEqual(compare("ImageMagick", "7.1.2-9", "7.1.2-39"), "upgrade")
        self.assertEqual(compare("ImageMagick", "7.1.3-1", "7.1.2-39"), "check feed")
        with self.assertRaises(ValueError):
            compare("ImageMagick", "7.1.2-39", "7.1.3-beta")

    @patch("scripts.maintenance.pins", return_value={"swift-syntax": ("source", {})})
    def test_consumer_discovery_never_widens_update_scope(self, _):
        rows = [dict(name="swift-syntax", channel="tags:source", latest="604.0.0"),
                dict(name="swift-syntax", channel="pypi:swift-syntax", latest="9.0.0"),
                dict(name="swift-algorithms", channel="tags:tools", latest="1.2.1")]
        self.assertEqual(swift_candidates(rows), {"swift-syntax": "604.0.0"})

    @patch("scripts.maintenance.shutil.which", return_value="/usr/bin/gh")
    @patch("scripts.maintenance.run", return_value='{"draft":false,"prerelease":false,"tag_name":"1.2.3"}')
    @patch("scripts.maintenance.download")
    def test_exhausted_anonymous_quota_uses_cli_for_same_public_release(self, download, run, _):
        download.side_effect = HTTPError("", 403, "rate limit", {"X-RateLimit-Remaining": "0"}, None)
        self.assertEqual(lookup("github:sfztools/sfizz"), "1.2.3")
        run.assert_called_once_with("gh", "api", "--hostname", "github.com",
                                    "repos/sfztools/sfizz/releases/latest")
        download.side_effect = HTTPError("", 403, "denied", {}, None)
        with self.assertRaises(HTTPError):
            lookup("github:sfztools/sfizz")
        self.assertEqual(run.call_count, 1)
