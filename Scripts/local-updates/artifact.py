"""Identity checks performed before a local build may be signed or published."""
from pathlib import Path
import plistlib
import subprocess

BUNDLE_ID = "com.romanfabiian.maplebar"
FEED_URL = "https://raw.githubusercontent.com/romanfabiian234-oss/maplebar-updates/main/appcast.xml"


def expected_identity(version, build, public_key):
    return {
        "CFBundleIdentifier": BUNDLE_ID, "CFBundleName": "MapleBar", "CFBundleExecutable": "MapleBar",
        "CFBundleShortVersionString": version, "CFBundleVersion": str(build),
        "SUPublicEDKey": public_key, "SUFeedURL": FEED_URL, "MapleBarLocalUpdates": True,
        "SUVerifyUpdateBeforeExtraction": True, "SURequireSignedFeed": True,
        "SUSignedFeedFailureExpirationInterval": 0,
    }


def validate_identity(info, expected):
    for key, value in expected.items():
        actual = info.get(key)
        if type(actual) is not type(value) or actual != value:
            raise ValueError(f"Update identity mismatch: {key}")


def validate_app(app, version, build, public_key, source_sha, architecture):
    app = Path(app)
    plist = app / "Contents/Info.plist"
    if app.is_symlink() or plist.is_symlink() or not plist.is_file() or plist.stat().st_size > 1024 * 1024:
        raise ValueError("Unsafe update bundle")
    info = plistlib.loads(plist.read_bytes())
    validate_identity(info, expected_identity(version, build, public_key))
    commit = info.get("CodexGitCommit", "")
    if not isinstance(commit, str) or len(commit) < 9 or not source_sha.startswith(commit):
        raise ValueError("Update does not match the tested source commit")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True, capture_output=True)
    subprocess.run(["lipo", "-verify_arch", architecture, str(app / "Contents/MacOS/MapleBar")],
                   check=True, capture_output=True)
    return info
