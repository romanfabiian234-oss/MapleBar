import base64
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import types
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    loaded = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(loaded)
    return loaded


worker = load(ROOT / "Scripts/maplebar_local_updates.py", "local_worker")
artifact = load(ROOT / "Scripts/local-updates/artifact.py", "local_artifact")
publisher = load(ROOT / ".github/scripts/maplebar_updates.py", "local_publisher")


class CheckpointTests(unittest.TestCase):
    def test_jobs_respect_power_thermal_and_cpu_limits(self):
        ac = "Now drawing from 'AC Power'"
        battery = "Now drawing from 'Battery Power'"
        for power, thermal, cores, expected in [
            (ac, 0, 10, 5), (ac, 0, 24, 6), (battery, 0, 10, 3),
            (ac, 1, 10, 2), (battery, 1, 10, 2), (ac, 0, 1, 1),
            (ac, 0, None, 1),
        ]:
            self.assertEqual(worker.build_jobs(power, thermal, cores), expected)

    def test_verification_context_changes_with_source_environment_or_toolchain(self):
        with patch.object(worker, "capture", return_value="toolchain"):
            original = worker.validation_context("sha", "pipeline", {"PATH": "/bin"})
            self.assertIsNotNone(original)
            self.assertEqual(original, worker.validation_context("sha", "pipeline", {"PATH": "/bin"}))
            self.assertNotEqual(original, worker.validation_context("new", "pipeline", {"PATH": "/bin"}))
            self.assertNotEqual(original, worker.validation_context("sha", "new", {"PATH": "/bin"}))
            self.assertNotEqual(original, worker.validation_context("sha", "pipeline", {"PATH": "/usr/bin"}))
        with patch.object(worker, "capture", return_value="other toolchain"):
            self.assertNotEqual(original, worker.validation_context("sha", "pipeline", {"PATH": "/bin"}))
        with patch.object(worker, "capture", side_effect=OSError("unavailable")):
            self.assertIsNone(worker.validation_context("sha", "pipeline", {}))

    def test_retry_reuses_only_successful_gates_for_identical_context(self):
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            steps = [(name, [name], {}, 1) for name in ("lint", "tests", "policy")]
            called = []

            def step(arguments, *_):
                called.append(arguments[0])
                if arguments[0] == "tests" and called == ["lint", "tests"]:
                    raise RuntimeError("failed")

            def run(context):
                return worker.run_verified_checks(stage, stage, "sha", context, steps, None,
                                                  lambda: None, lambda *_, **__: None)

            with patch.object(worker, "capture", side_effect=lambda args, *_: "sha" if args[1] == "rev-parse" else ""), \
                 patch.object(worker, "run_step", side_effect=step):
                with self.assertRaises(RuntimeError):
                    run("first")
                self.assertEqual(worker.read_json(stage / "checks.json")["completed"], ["lint"])
                self.assertEqual(run("first"), ["lint", "tests", "policy"])
                self.assertEqual(called, ["lint", "tests", "tests", "policy"])
                self.assertEqual(run("first"), ["lint", "tests", "policy"])
                self.assertEqual(len(called), 4)
                run("changed")
                self.assertEqual(called[-3:], ["lint", "tests", "policy"])
                run(None)
                self.assertEqual(called[-3:], ["lint", "tests", "policy"])

    def test_dependency_change_invalidates_receipt_before_reuse(self):
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            with patch.object(worker, "capture", side_effect=lambda args, *_: "sha" if args[1] == "rev-parse" else ""), \
                 patch.object(worker, "run_step"):
                worker.run_verified_checks(stage, stage, "sha", "context",
                                           [("lint", ["lint"], {}, 1)], None,
                                           lambda: None, lambda *_, **__: None)
                with self.assertRaises(ValueError):
                    worker.run_verified_checks(stage, stage, "sha", "context",
                                               [("lint", ["lint"], {}, 1)], None,
                                               lambda: None, lambda *_, **__: None,
                                               context_valid=lambda: False)

    def test_binary_dependency_change_invalidates_fingerprint(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            build = root / ".build"
            (build / "checkouts").mkdir(parents=True)
            (build / "artifacts").mkdir()
            (build / "workspace-state.json").write_text("{}")
            binary = build / "artifacts" / "fixture"
            binary.write_bytes(b"one")
            original = worker.dependency_context(root)
            self.assertIsNotNone(original)
            binary.write_bytes(b"two")
            self.assertNotEqual(original, worker.dependency_context(root))
            (build / "workspace-state.json").unlink()
            self.assertIsNone(worker.dependency_context(root))

    def test_dirty_source_never_creates_a_success_receipt(self):
        with tempfile.TemporaryDirectory() as directory:
            stage = Path(directory)
            with patch.object(worker, "capture", return_value=" M source.swift"), \
                 patch.object(worker, "run_step"):
                with self.assertRaises(ValueError):
                    worker.run_verified_checks(stage, stage, "sha", "context",
                                               [("lint", ["lint"], {}, 1)], None,
                                               lambda: None, lambda *_, **__: None)
            self.assertFalse((stage / "checks.json").exists())


class LocalUpdatePolicyTests(unittest.TestCase):
    def test_launchd_path_uses_the_configured_python_for_subscripts(self):
        path = worker.dependency_path("/opt/homebrew/bin/gh", "/opt/homebrew/bin/node")
        selected = subprocess.check_output(
            ["python3", "-c", "import sys; print(sys.executable)"], env=dict(os.environ, PATH=path), text=True).strip()
        self.assertEqual(Path(selected).resolve(), Path(sys.executable).resolve())


    def test_battery_builds_require_opt_in_above_fifty_and_safe_thermal_state(self):
        battery = "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=123)\t95%; discharging; 10:00 remaining"
        self.assertTrue(worker.defer_for_power(battery, 0))
        self.assertFalse(worker.defer_for_power(battery, 0, True))
        for percent in [0, 49, 50, 101]:
            self.assertTrue(worker.defer_for_power(battery.replace("95%", f"{percent}%"), 0, True))
        self.assertFalse(worker.defer_for_power(battery.replace("95%", "51%"), 1, True))
        self.assertTrue(worker.defer_for_power(battery, 2, True))
        self.assertTrue(worker.defer_for_power(battery.replace("95%;", "unknown;"), 0, True))
        self.assertTrue(worker.defer_for_power("Unknown power source", 0, True))
        self.assertFalse(worker.defer_for_power("AC Power", 0))
        self.assertTrue(worker.defer_for_power("AC Power", 3))

    def test_resource_deferral_terminates_and_drains_the_owned_build_process(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            pid_file = root / "pid"
            def check():
                if pid_file.exists():
                    raise worker.BuildDeferred()
            program = "import os,time; from pathlib import Path; Path('pid').write_text(str(os.getpid())); time.sleep(60)"
            with (root / "build.log").open("w") as log, patch.object(worker, "RESOURCE_POLL_SECONDS", 0.05):
                with self.assertRaises(worker.BuildDeferred):
                    worker.run_step([sys.executable, "-c", program], root, os.environ.copy(), log, 10, check)
            pid = int(pid_file.read_text())
            with self.assertRaises(ProcessLookupError):
                os.kill(pid, 0)

    def test_only_explicit_stable_version_metadata_can_request_a_release(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "version.env"
            path.write_text("MARKETING_VERSION=1.2.0\nBUILD_NUMBER=185\n")
            self.assertEqual(worker.version_info(path), ("1.2.0", 185))
            for value in ["MARKETING_VERSION=1.2.0\nBUILD_NUMBER=0", "MARKETING_VERSION=1.2.0-beta.1\nBUILD_NUMBER=185",
                          "MARKETING_VERSION=1.2.0\nBUILD_NUMBER=185\nBUILD_NUMBER=186",
                          "MARKETING_VERSION=1.2.0\nBUILD_NUMBER=185\nrm -rf anything"]:
                path.write_text(value)
                with self.subTest(value=value), self.assertRaises(ValueError):
                    worker.version_info(path)

    def test_malformed_or_entity_expanding_feed_cannot_reset_the_known_build(self):
        self.assertEqual(worker.feed_builds(b"<rss><channel/></rss>"), [])
        for value in [b'<!DOCTYPE rss [<!ENTITY x "x">]><rss><channel/></rss>',
                      b"<rss><channel><item/></channel></rss>", b"<other/>",
                      b"<rss>\0</rss>"]:
            with self.subTest(value=value), self.assertRaises(ValueError):
                worker.feed_builds(value)
        feed = ('<rss xmlns:sparkle="' + worker.SPARKLE + '"><channel><item>'
                '<sparkle:version>185</sparkle:version></item></channel></rss>').encode()
        self.assertEqual(worker.feed_builds(feed), [185])

    def test_private_state_is_atomic_and_symlink_targets_are_not_modified(self):
        with tempfile.TemporaryDirectory() as directory:
            root = worker.private_directory(Path(directory) / "state")
            target = root / "status.json"
            worker.atomic_json(target, {"phase": "testing"})
            self.assertEqual(worker.read_json(target), {"phase": "testing"})
            self.assertEqual(target.stat().st_mode & 0o777, 0o600)
            other = root / "other"
            other.write_text("preserve")
            temporary = target.with_name(target.name + ".tmp")
            temporary.symlink_to(other)
            with self.assertRaises(OSError):
                worker.atomic_json(target, {"phase": "bad"})
            self.assertEqual(other.read_text(), "preserve")
            with self.assertRaises(ValueError):
                worker.read_json(temporary)

    def test_an_unverified_high_build_cannot_poison_the_published_version(self):
        feed = ('<rss xmlns:sparkle="' + worker.SPARKLE + '"><channel><item>'
                '<sparkle:version>999999</sparkle:version></item></channel></rss>').encode()
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            with patch.object(worker, "capture", side_effect=RuntimeError("bad signature")) as verify:
                with self.assertRaises(RuntimeError):
                    worker.verified_feed_builds(root, feed, 185)
                self.assertEqual(verify.call_args.args[0][-2], "--verify")
            with self.assertRaises(ValueError):
                worker.verified_feed_builds(root, b"<rss><channel/></rss>", 185)

    def test_parallel_workers_cannot_both_acquire_the_release_lock(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            with worker.exclusive(root):
                with self.assertRaises(BlockingIOError):
                    with worker.exclusive(root):
                        self.fail("Second worker acquired the release lock")

    def test_unsigned_preview_wrong_identity_wrong_key_and_wrong_version_are_rejected(self):
        expected = artifact.expected_identity("1.2.0", 185, "fixture-public-key")
        artifact.validate_identity(dict(expected), expected)
        changes = {"CFBundleIdentifier": "com.steipete.codexbar", "CFBundleVersion": "184",
                   "SUPublicEDKey": "other-key", "SUFeedURL": "http://untrusted/",
                   "MapleBarLocalUpdates": False, "SURequireSignedFeed": False,
                   "SUVerifyUpdateBeforeExtraction": False, "SUSignedFeedFailureExpirationInterval": 1}
        for key, value in changes.items():
            with self.subTest(key=key), self.assertRaises(ValueError):
                artifact.validate_identity(dict(expected, **{key: value}), expected)



class PublicationTransactionTests(unittest.TestCase):
    def exercise(self, remote_corrupt=False, already_exists=False):
        with tempfile.TemporaryDirectory() as directory:
            archive = Path(directory) / "MapleBar-1.2.0.zip"
            archive.write_bytes(b"verified-archive")
            info = {"archive": archive.name, "length": archive.stat().st_size,
                    "sha256": publisher.sha256_file(archive), "version": "1.2.0", "tag": "maplebar-v1.2.0"}
            original = b"old-feed"
            candidate = b"signed-new-feed"
            feed = {"content": base64.b64encode(original).decode(), "sha": "prior-blob"}
            calls = []

            def command(*args, **_):
                calls.append(args)
                if args[:3] == ("gh", "release", "download"):
                    destination = Path(args[args.index("--dir") + 1]) / archive.name
                    destination.write_bytes(b"damaged" if remote_corrupt else archive.read_bytes())
                return ""

            with patch.object(publisher, "run", side_effect=command), \
                 patch.object(publisher, "gh_json", return_value={"content": base64.b64encode(candidate).decode()}), \
                 patch.object(publisher.subprocess, "run", return_value=types.SimpleNamespace(returncode=0 if already_exists else 1)):
                if remote_corrupt:
                    with self.assertRaises(ValueError):
                        publisher.publish_verified_artifact(archive, info, candidate, feed)
                else:
                    publisher.publish_verified_artifact(archive, info, candidate, feed)
            return calls

    def test_uploaded_bytes_are_verified_before_the_atomic_feed_update(self):
        calls = self.exercise()
        actions = [args[2] for args in calls]
        self.assertEqual(actions[:2], ["create", "download"])
        self.assertIn("--method", calls[-1])
        self.assertIn("sha=prior-blob", calls[-1])
        self.assertFalse(any("--clobber" in args for args in calls))

    def test_corrupt_uploaded_or_existing_archive_never_advances_feed(self):
        for exists in [False, True]:
            calls = self.exercise(remote_corrupt=True, already_exists=exists)
            self.assertFalse(any("--method" in args for args in calls))
            if exists:
                self.assertFalse(any(args[:3] == ("gh", "release", "create") for args in calls))

    def test_retry_reuses_an_identical_asset_without_replacing_the_release(self):
        calls = self.exercise(already_exists=True)
        self.assertEqual(calls[0][:3], ("gh", "release", "download"))
        self.assertFalse(any(args[:3] == ("gh", "release", "create") for args in calls))


class WorkerTransitionTests(unittest.TestCase):
    def exercise(self, fail_tests=False, defer_power=False):
        with tempfile.TemporaryDirectory() as directory, patch.dict(os.environ):
            root = Path(directory)
            checkout = root / "source"
            checkout.mkdir()
            (checkout / "version.env").write_text("MARKETING_VERSION=1.2.0\nBUILD_NUMBER=185\n")
            (checkout / "MapleBar.app").mkdir()
            for name in ["runner.py", "artifact.py", "feed.py", "keys-tool", "sign_update"]:
                (root / name).write_bytes(b"trusted-helper")
            worker.atomic_json(root / "config.json", {"source": worker.SOURCE, "updates": worker.UPDATES,
                               "publicKey": "fixture-key", "path": os.environ["PATH"], "gh": "/usr/bin/gh",
                               "architecture": "arm64"})
            worker.atomic_json(root / "status.json", {"publishedBuild": 184})
            sha = "a" * 40
            old = publisher.appcast_with(b"<rss><channel/></rss>", {
                "version": "1.1.4", "build": 184, "tag": "maplebar-v1.1.4", "archive": "old.zip",
                "signature": "old-signature", "length": 10})
            events = []

            def capture(arguments, cwd=None, **_):
                args = [str(a) for a in arguments]
                if args[0].endswith("keys-tool"):
                    return "fixture-key" if args[1] == "public" else "0"
                if args[:2] == ["git", "remote"]:
                    return worker.ORIGIN
                if args[:2] == ["git", "rev-parse"]:
                    return sha
                if args[0] == "pmset":
                    return "AC Power"
                if args[0] == "ditto":
                    Path(args[-1]).write_bytes(b"verified-archive")
                if args[0].endswith("sign_update"):
                    events.append("sign-archive" if "-p" in args else "signature-check-or-feed")
                    return base64.b64encode(bytes(64)).decode() if "-p" in args else ""
                return ""

            def step(arguments, *_):
                events.append(tuple(arguments))
                if defer_power and arguments[0] == "./Scripts/test.sh":
                    raise worker.BuildDeferred()
                if fail_tests and arguments[0] == "./Scripts/test.sh":
                    raise RuntimeError("regression failed")

            def github(path, _):
                if "/branches/main" in path:
                    return {"commit": {"sha": sha}}
                if "/contents/" in path:
                    return {"content": base64.b64encode(old).decode(), "sha": "old-blob"}
                return {"private": False, "default_branch": "main"}

            feed = types.SimpleNamespace(gh_json=github, appcast_with=publisher.appcast_with,
                                         sha256_file=publisher.sha256_file,
                                         publish_verified_artifact=lambda *_, **__: events.append("publish"))
            identity = types.SimpleNamespace(validate_app=lambda *_: events.append("identity-check"))
            with patch.object(worker, "capture", side_effect=capture), \
                 patch.object(worker, "native_architecture", return_value="arm64"), \
                 patch.object(worker, "module", side_effect=lambda _, name: feed if name == "maplebar_feed" else identity), \
                 patch.object(worker, "run_step", side_effect=step):
                if fail_tests:
                    with self.assertRaises(RuntimeError):
                        worker.run_worker(root)
                else:
                    worker.run_worker(root)
                first = worker.read_json(root / "status.json")
                previous_events = len(events)
                worker.run_worker(root)
                second_events = events[previous_events:]
                second = worker.read_json(root / "status.json")
            return events[:previous_events], first, second_events, second

    def test_publication_follows_every_gate_and_an_unchanged_version_is_not_rebuilt(self):
        events, first, second, state = self.exercise()
        self.assertEqual(first["phase"], "published")
        steps = [event for event in events if isinstance(event, tuple)]
        self.assertEqual(len(steps), 5)
        self.assertEqual(steps[1], ("./Scripts/test.sh", "--direct-workers", "4"))
        self.assertLess(events.index("identity-check"), events.index("sign-archive"))
        self.assertLess(events.index("sign-archive"), events.index("publish"))
        self.assertEqual(state["publishedBuild"], 185)
        self.assertEqual(state["phase"], "up-to-date")
        self.assertFalse(any(isinstance(e, tuple) or e == "publish" for e in second))

    def test_power_deferral_preserves_the_old_release_without_a_failure_cooldown(self):
        events, first, second, state = self.exercise(defer_power=True)
        self.assertEqual(first["phase"], "deferred-power-or-heat")
        self.assertEqual(first["publishedBuild"], 184)
        self.assertIsNone(first.get("failedCommit"))
        self.assertIsNone(first.get("error"))
        self.assertNotIn("publish", events)
        self.assertNotIn("sign-archive", events)
        self.assertEqual(state["phase"], "deferred-power-or-heat")
        self.assertTrue(any(isinstance(event, tuple) for event in second))

    def test_failed_tests_preserve_the_old_version_and_retry_delay_skips_heavy_work(self):
        events, first, second, state = self.exercise(fail_tests=True)
        self.assertEqual(first["phase"], "failed")
        self.assertEqual(first["publishedBuild"], 184)
        self.assertNotIn("sign-archive", events)
        self.assertNotIn("publish", events)
        self.assertEqual(state["phase"], "retry-later")
        self.assertFalse(any(isinstance(e, tuple) for e in second))


@unittest.skipUnless(sys.platform == "darwin" and shutil.which("swiftc"), "Requires macOS CryptoKit")
class SigningKeyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.directory = tempfile.TemporaryDirectory()
        cls.tool = Path(cls.directory.name) / "keys-tool"
        subprocess.run(["swiftc", ROOT / "Scripts/local-updates/keys.swift", "-o", cls.tool], check=True,
                       capture_output=True, timeout=60)

    @classmethod
    def tearDownClass(cls):
        cls.directory.cleanup()

    def test_key_is_private_stable_and_does_not_use_keychain(self):
        with tempfile.TemporaryDirectory() as directory:
            key = Path(directory) / "key"
            first = subprocess.check_output([self.tool, "generate", key], text=True).strip()
            seed_hash = publisher.sha256_file(key)
            second = subprocess.check_output([self.tool, "generate", key], text=True).strip()
            self.assertEqual(len(base64.b64decode(first)), 32)
            self.assertEqual(first, second)
            self.assertEqual(publisher.sha256_file(key), seed_hash)
            self.assertEqual(key.stat().st_mode & 0o777, 0o600)
            key.chmod(0o644)
            rejected = subprocess.run([self.tool, "public", key], capture_output=True)
            self.assertNotEqual(rejected.returncode, 0)
            self.assertEqual(rejected.stdout, b"")


if __name__ == "__main__":
    unittest.main()
