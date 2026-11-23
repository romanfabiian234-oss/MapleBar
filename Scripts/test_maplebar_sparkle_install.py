#!/usr/bin/env python3
"""Real Sparkle installation and rejection tests. Uses only disposable apps, keys and localhost."""
import functools
import http.server
import importlib.util
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import threading
import time
import uuid

ROOT = Path(__file__).resolve().parent.parent
SDK = ROOT / ".build/artifacts/sparkle/Sparkle"
FRAMEWORKS = SDK / "Sparkle.xcframework/macos-arm64_x86_64"
CLI_SOURCE = ROOT / ".build/checkouts/Sparkle/sparkle-cli"
LSREGISTER = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"


def run(*arguments):
    result = subprocess.run([str(a) for a in arguments], text=True, capture_output=True, timeout=90)
    if result.returncode:
        raise RuntimeError(f"{Path(str(arguments[0])).name} failed: {result.stderr[-2000:]}")
    return result.stdout.strip()


def main():
    if not (SDK / "bin/sign_update").is_file():
        raise RuntimeError("Build MapleBar first to resolve its pinned Sparkle SDK")
    spec = importlib.util.spec_from_file_location("maplebar_artifact", ROOT / "Scripts/local-updates/artifact.py")
    artifact = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(artifact)
    with tempfile.TemporaryDirectory(prefix="MapleBar-Sparkle-Verification-") as temporary:
        root = Path(temporary).resolve()
        web = root / "web"
        web.mkdir()
        keys = root / "keys"
        keys.mkdir(mode=0o700)
        public = run("swift", ROOT / "Scripts/local-updates/keys.swift", "generate", keys / "private")
        signer = SDK / "bin/sign_update"
        probe = root / "Probe.app"
        (probe / "Contents/MacOS").mkdir(parents=True)
        (probe / "Contents/Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "com.romanfabiian.maplebar.sparkle-probe",
            "CFBundleExecutable": "Probe", "CFBundlePackageType": "APPL",
            "CFBundleVersion": "1", "CFBundleName": "MapleBar Sparkle Probe", "LSUIElement": True,
        }))
        driver = probe / "Contents/MacOS/Probe"
        run("clang", "-fobjc-arc", "-fmodules", "-DSPU_OBJC_DIRECT_MEMBERS=", "-DSPU_OBJC_DIRECT=",
            "-framework", "AppKit", "-framework", "Sparkle", "-F", FRAMEWORKS,
            f"-Wl,-rpath,{FRAMEWORKS}", "-I", CLI_SOURCE,
            CLI_SOURCE / "SPUCommandLineUserDriver.m", ROOT / "Scripts/local-updates/SparkleInstallProbe.m",
            "-o", driver)
        run("codesign", "--force", "--sign", "-", probe)
        requests = []

        class Handler(http.server.SimpleHTTPRequestHandler):
            def do_GET(self):
                requests.append(self.path)
                super().do_GET()

            def log_message(self, *_):
                pass

        server = http.server.ThreadingHTTPServer(
            ("127.0.0.1", 0), functools.partial(Handler, directory=str(web)))
        threading.Thread(target=server.serve_forever, daemon=True).start()
        domains = []
        try:
            for scenario in ["valid", "damaged-archive", "damaged-feed", "wrong-bundle"]:
                domain = "com.romanfabiian.maplebar.fixture." + uuid.uuid4().hex
                domains.append(domain)
                case = root / scenario
                published = web / scenario
                published.mkdir()
                base = f"http://127.0.0.1:{server.server_port}/{scenario}"

                def app(parent, build, identifier):
                    target = parent / "Fixture.app"
                    (target / "Contents/MacOS").mkdir(parents=True)
                    executable = target / "Contents/MacOS/Fixture"
                    shutil.copyfile("/usr/bin/true", executable)
                    executable.chmod(0o755)
                    (target / "Contents/Info.plist").write_bytes(plistlib.dumps({
                        "CFBundleIdentifier": identifier, "CFBundleName": "MapleBar Test Fixture",
                        "CFBundleExecutable": "Fixture", "CFBundlePackageType": "APPL",
                        "CFBundleVersion": str(build), "CFBundleShortVersionString": f"1.0.{build}",
                        "LSUIElement": True, "SUPublicEDKey": public, "SUFeedURL": base + "/appcast.xml",
                        "SUEnableAutomaticChecks": False, "SUVerifyUpdateBeforeExtraction": True,
                        "SURequireSignedFeed": True, "SUSignedFeedFailureExpirationInterval": 0,
                        # HTTP is permitted only in this disposable loopback fixture. Production requires HTTPS.
                        "NSAppTransportSecurity": {"NSAllowsArbitraryLoads": True},
                    }))
                    run("codesign", "--force", "--sign", "-", target)
                    return target

                old = app(case / "installed", 100, domain)
                new = app(case / "candidate", 101, domain if scenario != "wrong-bundle" else domain + ".other")
                marker = uuid.uuid4().hex
                run("defaults", "write", domain, "preservedSetting", "-string", marker)
                if scenario == "wrong-bundle":
                    info = plistlib.loads((new / "Contents/Info.plist").read_bytes())
                    try:
                        artifact.validate_identity(info, {"CFBundleIdentifier": domain})
                    except ValueError:
                        if run("defaults", "read", domain, "preservedSetting") != marker:
                            raise RuntimeError("Identity rejection changed settings")
                        print("PASS wrong-bundle: publisher rejected identity before signing", flush=True)
                        continue
                    raise RuntimeError("Publisher accepted an incorrect bundle ID")
                archive = published / "update.zip"
                run("ditto", "-c", "-k", "--keepParent", new, archive)
                signature = run(signer, "--ed-key-file", keys / "private", "-p", archive)
                feed = published / "appcast.xml"
                feed.write_text(
                    '<?xml version="1.0"?><rss version="2.0" '
                    'xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>'
                    '<title>MapleBar fixture</title><item><title>Verified test</title>'
                    '<sparkle:version>101</sparkle:version><sparkle:shortVersionString>1.0.101</sparkle:shortVersionString>'
                    f'<enclosure url="{base}/update.zip" length="{archive.stat().st_size}" '
                    f'type="application/octet-stream" sparkle:edSignature="{signature}"/></item></channel></rss>')
                run(signer, "--ed-key-file", keys / "private", feed)
                if scenario == "damaged-archive":
                    data = bytearray(archive.read_bytes())
                    data[len(data) // 2] ^= 1
                    archive.write_bytes(data)
                if scenario == "damaged-feed":
                    feed.write_bytes(feed.read_bytes().replace(b"Verified test", b"Untrusted text"))
                requests.clear()
                result = subprocess.run([str(driver), str(old)], text=True, capture_output=True, timeout=60)
                expected = "101" if scenario == "valid" else "100"
                deadline = time.monotonic() + 10
                while time.monotonic() < deadline:
                    actual = plistlib.loads((old / "Contents/Info.plist").read_bytes())["CFBundleVersion"]
                    if actual == expected:
                        break
                    time.sleep(0.1)
                if actual != expected or (result.returncode == 0) != (scenario == "valid"):
                    raise RuntimeError(f"{scenario}: expected {expected}, got {actual}; {result.stderr[-2200:]}")
                if scenario == "damaged-feed" and any(p.endswith("/update.zip") for p in requests):
                    raise RuntimeError("An untrusted feed initiated an archive download")
                if run("defaults", "read", domain, "preservedSetting") != marker:
                    raise RuntimeError("Update changed settings outside the app bundle")
                run("codesign", "--verify", "--deep", "--strict", old)
                print(f"PASS {scenario}: build {actual}, settings preserved", flush=True)
        finally:
            server.shutdown()
            for domain in domains:
                subprocess.run(["defaults", "delete", domain], capture_output=True)
                cache = Path.home() / "Library/Caches" / domain
                if cache.is_dir() and not cache.is_symlink():
                    shutil.rmtree(cache)
            for app in root.rglob("*.app"):
                subprocess.run([LSREGISTER, "-u", str(app)], capture_output=True)


if __name__ == "__main__":
    main()
