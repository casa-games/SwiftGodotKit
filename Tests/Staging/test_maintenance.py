from pathlib import Path
from unittest import TestCase
from unittest.mock import patch

from scripts.maintenance import (
    apple_versions, compare, inventory, latest_tag, lookup, modernized_manifest, review,
    verify_candidates, verify_locks,
)


class MaintenanceTests(TestCase):
    def test_skip_release_candidates_and_choose_highest_version(self):
        feed = b"""<rss><channel>
          <item><title>Xcode 27.3 RC (123)</title></item>
          <item><title>iOS 18.7.12 (123)</title></item>
          <item><title>iOS 27.2.1 (124)</title></item>
          <item><title>Xcode 27.2 (125)</title></item>
          <item><title>macOS 27.3 beta (123)</title></item>
        </channel></rss>"""
        self.assertEqual(apple_versions(feed), {"Xcode": "27.2", "iOS": "27.2.1"})

    def test_stable_semver_ignores_toolchain_tags(self):
        tags = ("abc refs/tags/0.9.1\nabc refs/tags/v1.0.0\nabc refs/tags/2.0.0-beta.1\n"
                "abc refs/tags/swift-6.4.3-RELEASE\nabc refs/tags/0.10.12\n")
        self.assertEqual(latest_tag(tags), "1.0.0")
        with self.assertRaises(ValueError):
            latest_tag("abc refs/tags/nightly")

    def test_sdk_compiler_and_host_have_independent_versions(self):
        self.assertEqual(compare("iOS", "27.2", "27.2.1"), "OS patch, keep SDK")
        self.assertEqual(compare("iOS", "27.2", "27.3"), "upgrade")
        self.assertEqual(compare("Swift (upstream)", "6.4.2", "6.4.3"), "review Xcode compiler")
        self.assertEqual(compare("macOS", "27.2.1", "27.2"), "check feed")
        self.assertEqual(compare("macOS", "27.2", "27.2.1"), "OS patch, keep host minimum")
        self.assertEqual(compare("macOS", "27.2", "27.3"), "upgrade")

    def test_raise_constraints_across_major_releases_without_downgrading(self):
        text = '.package(url: "https://github.com/swiftlang/swift-syntax", from: "603.0.2")'
        changed = modernized_manifest(text, {"swift-syntax": "604.0.0"})
        self.assertEqual(changed, text.replace("603.0.2", "604.0.0"))
        self.assertEqual(modernized_manifest(changed, {"swift-syntax": "603.0.2"}), changed)

    @patch("scripts.maintenance.download", return_value=b"<rss/>")
    def test_missing_release_is_reported(self, download):
        self.assertEqual(review([("macOS", "27.2.1", "apple:macOS")])[0]["status"], "unverified")

    @patch("scripts.maintenance.download", return_value=b'[{"name":"6.4.3"},{"name":"6.5"},{"name":"6.6-beta"}]')
    def test_swift_major_minor_release(self, download):
        self.assertEqual(lookup("swift:releases"), "6.5")

    @patch("scripts.maintenance.pins", side_effect=[{"swift-syntax": "new"}, {"swift-syntax": "old"}])
    def test_consumer_lock_drift_blocks_discovery(self, read):
        with self.assertRaisesRegex(ValueError, "Dependency drift"):
            verify_locks()

    @patch("scripts.maintenance.pins", return_value={"swift-syntax": ("url", {"version": "603.0.2"})})
    def test_resolver_retaining_an_old_release_fails_review(self, read):
        with self.assertRaisesRegex(ValueError, "603.0.2 instead of 604.0.0"):
            verify_candidates(Path("."), {"swift-syntax": "604.0.0"})

    @patch("scripts.maintenance.run", return_value="bad refs/tags/v7.0.1")
    def test_version_comment_does_not_prove_action_revision(self, run):
        with self.assertRaisesRegex(ValueError, "Pinned action revision"):
            lookup("action:actions/checkout@7.0.1#other")

    @patch("scripts.maintenance.ENGINE", dict(version="4.9-dev", upstream_revision="a" * 40,
                                            revision="b" * 40))
    @patch("scripts.maintenance.upstream.public_tip", return_value="c" * 40)
    def test_development_editor_compares_parent_with_master(self, tip):
        name, current, channel = next(inventory())
        self.assertEqual(current, "a" * 40)
        self.assertEqual(compare(name, current, current), "current")
        self.assertEqual(compare(name, current, lookup(channel)), "review master")
        self.assertEqual(tip.call_args.args[1:], ("godotengine/godot", "master"))
        with self.assertRaisesRegex(ValueError, "full Git revision"):
            compare(name, current, "4.8")

    @patch("scripts.maintenance.ENGINE", dict(version="4.8-stable"))
    def test_stable_pin_uses_release_channel(self):
        self.assertEqual(next(inventory()), ("Godot", "4.8", "github:godotengine/godot-builds"))
