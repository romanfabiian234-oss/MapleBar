import base64
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

import maplebar_updates as updates


BASE_FEED = (
    '<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">'
    '<channel><title>MapleBar Updates</title></channel></rss>'
)


def metadata(version="1.0.1", build=5):
    return {
        "version": version, "build": build, "tag": updates.release_tag(version),
        "archive": updates.archive_name(version),
        "signature": base64.b64encode(bytes(64)).decode(),
        "length": 1024,
    }


class MapleBarUpdatePolicyTests(unittest.TestCase):
    def test_packager_source_id_is_not_shortened_by_repository_abbreviation(self):
        source = Path("Scripts/package_app.sh").read_text()
        assignment = next(line for line in source.splitlines() if line.startswith("GIT_COMMIT="))
        with tempfile.TemporaryDirectory() as directory:
            environment = {"PATH": os.environ["PATH"], "HOME": directory, "GIT_CONFIG_NOSYSTEM": "1",
                           "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_AUTHOR_NAME": "Fixture",
                           "GIT_AUTHOR_EMAIL": "fixture@example.invalid", "GIT_COMMITTER_NAME": "Fixture",
                           "GIT_COMMITTER_EMAIL": "fixture@example.invalid", "GIT_TERMINAL_PROMPT": "0"}
            def git(*args):
                return subprocess.check_output(["git", *args], cwd=directory, env=environment, text=True).strip()
            git("init", "--quiet")
            git("config", "core.abbrev", "7")
            git("commit", "--allow-empty", "--no-gpg-sign", "--quiet", "-m", "fixture")
            packaged = subprocess.check_output(
                ["bash", "-eu", "-c", assignment + '\nprintf "%s" "$GIT_COMMIT"'],
                cwd=directory, env=environment, text=True).strip()
            self.assertEqual(packaged, git("rev-parse", "HEAD")[:12])

    def test_stable_feed_has_signed_public_release_and_incremental_build(self):
        data = updates.appcast_with(BASE_FEED, metadata())
        root = ET.fromstring(data)
        item = root.find("./channel/item")
        self.assertEqual(item.findtext(f"{{{updates.SPARKLE}}}version"), "5")
        self.assertEqual(item.findtext(f"{{{updates.SPARKLE}}}shortVersionString"), "1.0.1")
        self.assertIsNone(item.find(f"{{{updates.SPARKLE}}}channel"))
        self.assertEqual(
            item.find("enclosure").attrib["url"],
            "https://github.com/romanfabiian234-oss/maplebar-updates/"
            "releases/download/maplebar-v1.0.1/MapleBar-macos-universal-1.0.1.zip")
        self.assertIn(f"{{{updates.SPARKLE}}}edSignature", item.find("enclosure").attrib)
        self.assertEqual(root.find("./channel/title").text, "MapleBar Updates")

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
        start = source.index('# The SwiftPM module/executable target is retained')
        end = source.index('WIDGET_BUNDLE_ID=', start)
        config = "\n".join((source[start:end], 'printf "%s|%s|%s|%s" "$BUNDLE_ID" "$FEED_URL" "$BUNDLE_DISPLAY_NAME" "$AUTO_CHECKS"'))
        values = {
            "MAPLEBAR_RELEASE": "1",
            "MAPLEBAR_LOCAL_UPDATES": "0",
            "SIGNING_MODE": "identity",
            "LOWER_CONF": "release",
            "APP_IDENTITY": "Developer ID Application: Fixture (NEWTEAM001)",
            "MAPLEBAR_SPARKLE_PUBLIC_KEY": base64.b64encode(bytes(range(32))).decode(),
            "MAPLEBAR_BUNDLE_ID": "com.romanfabiian.maplebar",
            "MAPLEBAR_FEED_URL": "https://example.org/appcast.xml",
        }

        def invoke(**overrides):
            return subprocess.run(
                ["bash", "-eu", "-c", config], capture_output=True, text=True,
                env={**os.environ, **values, **overrides})

        result = invoke()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            result.stdout,
            "com.romanfabiian.maplebar|https://example.org/appcast.xml|MapleBar|true")
        for override in (
            {"SIGNING_MODE": "adhoc"},
            {"LOWER_CONF": "debug"},
            {"MAPLEBAR_FEED_URL": "http://example.org/unsafe.xml"},
            {"MAPLEBAR_BUNDLE_ID": "com.steipete.codexbar"},
            {"MAPLEBAR_SPARKLE_PUBLIC_KEY": updates.UPSTREAM_KEY},
            {"MAPLEBAR_SPARKLE_PUBLIC_KEY": "invalid"},
        ):
            with self.subTest(override=override):
                self.assertNotEqual(invoke(**override).returncode, 0)

    def test_local_channel_has_its_own_key_feed_and_strict_release_gate(self):
        source = Path("Scripts/package_app.sh").read_text()
        start = source.index('# The SwiftPM module/executable target is retained')
        end = source.index('WIDGET_BUNDLE_ID=', start)
        config = source[start:end] + '\nprintf "%s|%s|%s" "$FEED_URL" "$LOCAL_UPDATES" "$AUTO_CHECKS"'
        values = {
            "MAPLEBAR_RELEASE": "0", "MAPLEBAR_LOCAL_UPDATES": "1",
            "SIGNING_MODE": "adhoc", "LOWER_CONF": "release",
            "MAPLEBAR_SPARKLE_PUBLIC_KEY": base64.b64encode(bytes(range(32))).decode(),
        }

        def invoke(**overrides):
            return subprocess.run(["bash", "-eu", "-c", config], capture_output=True, text=True,
                                  env={**os.environ, **values, **overrides})

        result = invoke()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout,
                         "https://raw.githubusercontent.com/romanfabiian234-oss/maplebar-updates/main/appcast.xml|true|true")
        for override in (
            {"LOWER_CONF": "debug"}, {"SIGNING_MODE": "identity"}, {"MAPLEBAR_RELEASE": "1"},
            {"MAPLEBAR_SPARKLE_PUBLIC_KEY": updates.UPSTREAM_KEY},
            {"MAPLEBAR_SPARKLE_PUBLIC_KEY": "invalid"},
        ):
            with self.subTest(override=override):
                self.assertNotEqual(invoke(**override).returncode, 0)
        preview = invoke(MAPLEBAR_LOCAL_UPDATES="0")
        self.assertEqual(preview.stdout, "|false|false")

    def test_fork_identity_rejects_upstream_key_and_bundle(self):
        values = {
            "MAPLEBAR_SPARKLE_PUBLIC_KEY": base64.b64encode(bytes(range(32))).decode(),
            "MAPLEBAR_BUNDLE_ID": "com.romanfabiian.maplebar",
            "MAPLEBAR_APP_IDENTITY": "Developer ID Application: Fixture (NEWTEAM001)",
            "MAPLEBAR_TEAM_ID": "NEWTEAM001",
        }
        with patch.dict(os.environ, values):
            key, bundle = updates.assert_release_identity()
            self.assertEqual(key, values["MAPLEBAR_SPARKLE_PUBLIC_KEY"])
            self.assertEqual(bundle, values["MAPLEBAR_BUNDLE_ID"])
        with patch.dict(os.environ, {**values, "MAPLEBAR_SPARKLE_PUBLIC_KEY": updates.UPSTREAM_KEY}):
            with self.assertRaisesRegex(AssertionError, "fork-owned"):
                updates.assert_release_identity()
        with patch.dict(os.environ, {**values, "MAPLEBAR_BUNDLE_ID": "com.steipete.codexbar"}):
            with self.assertRaisesRegex(AssertionError, "bundle ID mismatch"):
                updates.assert_release_identity()
        with patch.dict(os.environ, {**values, "MAPLEBAR_TEAM_ID": "Y5PE65HELJ"}):
            with self.assertRaises(AssertionError):
                updates.assert_release_identity()


if __name__ == "__main__":
    unittest.main()
