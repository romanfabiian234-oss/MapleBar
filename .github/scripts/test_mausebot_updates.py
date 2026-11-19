import base64
import os
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

import mausebot_updates as updates


BASE_FEED = (
    '<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">'
    '<channel><title>MauseBot Bar Updates</title></channel></rss>'
)


def metadata(version="1.0.1", build=5):
    return {
        "version": version, "build": build, "tag": updates.release_tag(version),
        "archive": updates.archive_name(version),
        "signature": base64.b64encode(bytes(64)).decode(),
        "length": 1024,
    }


class MauseBotUpdatePolicyTests(unittest.TestCase):
    def test_stable_feed_has_signed_public_release_and_incremental_build(self):
        data = updates.appcast_with(BASE_FEED, metadata())
        root = ET.fromstring(data)
        item = root.find("./channel/item")
        self.assertEqual(item.findtext(f"{{{updates.SPARKLE}}}version"), "5")
        self.assertEqual(item.findtext(f"{{{updates.SPARKLE}}}shortVersionString"), "1.0.1")
        self.assertIsNone(item.find(f"{{{updates.SPARKLE}}}channel"))
        self.assertEqual(
            item.find("enclosure").attrib["url"],
            "https://github.com/romanfabiian234-oss/mausebot-bar-updates/"
            "releases/download/mausebot-v1.0.1/MauseBot-Bar-macos-universal-1.0.1.zip")
        self.assertIn(f"{{{updates.SPARKLE}}}edSignature", item.find("enclosure").attrib)
        self.assertEqual(root.find("./channel/title").text, "MauseBot Bar Updates")

    def test_beta_release_is_opt_in(self):
        data = updates.appcast_with(BASE_FEED, metadata("1.1.0-beta.1", 7))
        item = ET.fromstring(data).find("./channel/item")
        self.assertEqual(item.findtext(f"{{{updates.SPARKLE}}}channel"), "beta")

    def test_repeated_release_is_idempotent_but_modified_or_old_builds_fail(self):
        release = metadata(build=10)
        feed = updates.appcast_with(BASE_FEED, release)
        self.assertEqual(updates.appcast_with(feed, release), feed)
        with self.assertRaisesRegex(AssertionError, "Build number must exceed"):
            updates.appcast_with(feed, metadata("1.0.2", 9))
        with self.assertRaisesRegex(AssertionError, "different signed contents"):
            updates.appcast_with(feed, metadata("1.0.2", 10))

    def test_packager_enables_sparkle_only_for_independently_signed_release(self):
        source = Path("Scripts/package_app.sh").read_text()
        start = source.index('BUNDLE_ID="com.steipete.codexbar"')
        end = source.index('WIDGET_BUNDLE_ID=', start)
        config = source[start:end] + '\\nprintf "%s|%s|%s|%s" "$BUNDLE_ID" "$FEED_URL" "$BUNDLE_DISPLAY_NAME" "$AUTO_CHECKS"'
        values = {
            "MOUSEBOT_RELEASE": "1",
            "SIGNING_MODE": "identity",
            "LOWER_CONF": "release",
            "MOUSEBOT_SPARKLE_PUBLIC_KEY": base64.b64encode(bytes(range(32))).decode(),
            "MOUSEBOT_BUNDLE_ID": "com.romanfabiian.mausebotbar",
            "MOUSEBOT_FEED_URL": "https://example.org/appcast.xml",
        }

        def invoke(**overrides):
            return subprocess.run(
                ["bash", "-eu", "-c", config], capture_output=True, text=True,
                env={**os.environ, **values, **overrides})

        result = invoke()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            result.stdout,
            "com.romanfabiian.mausebotbar|https://example.org/appcast.xml|MauseBot Bar|true")
        for override in (
            {"SIGNING_MODE": "adhoc"},
            {"LOWER_CONF": "debug"},
            {"MOUSEBOT_FEED_URL": "http://example.org/unsafe.xml"},
            {"MOUSEBOT_BUNDLE_ID": "com.steipete.codexbar"},
            {"MOUSEBOT_SPARKLE_PUBLIC_KEY": updates.UPSTREAM_KEY},
            {"MOUSEBOT_SPARKLE_PUBLIC_KEY": "invalid"},
        ):
            with self.subTest(override=override):
                self.assertNotEqual(invoke(**override).returncode, 0)

    def test_fork_identity_rejects_upstream_key_and_bundle(self):
        values = {
            "MOUSEBOT_SPARKLE_PUBLIC_KEY": base64.b64encode(bytes(range(32))).decode(),
            "MOUSEBOT_BUNDLE_ID": "com.romanfabiian.mausebotbar",
            "MOUSEBOT_APP_IDENTITY": "Developer ID Application: Fixture (NEWTEAM001)",
            "MOUSEBOT_TEAM_ID": "NEWTEAM001",
        }
        with patch.dict(os.environ, values):
            key, bundle = updates.assert_release_identity()
            self.assertEqual(key, values["MOUSEBOT_SPARKLE_PUBLIC_KEY"])
            self.assertEqual(bundle, values["MOUSEBOT_BUNDLE_ID"])
        with patch.dict(os.environ, {**values, "MOUSEBOT_SPARKLE_PUBLIC_KEY": updates.UPSTREAM_KEY}):
            with self.assertRaisesRegex(AssertionError, "fork-owned"):
                updates.assert_release_identity()
        with patch.dict(os.environ, {**values, "MOUSEBOT_BUNDLE_ID": "com.steipete.codexbar"}):
            with self.assertRaisesRegex(AssertionError, "upstream bundle"):
                updates.assert_release_identity()
        with patch.dict(os.environ, {**values, "MOUSEBOT_TEAM_ID": "Y5PE65HELJ"}):
            with self.assertRaises(AssertionError):
                updates.assert_release_identity()


if __name__ == "__main__":
    unittest.main()
