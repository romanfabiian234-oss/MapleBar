#!/usr/bin/env bash
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
PACKAGE_SCRIPT="$ROOT/Scripts/package_app.sh"
PLIST_SCRIPT=$(mktemp "${TMPDIR:-/tmp}/codexbar-package-info-plist-script.XXXXXX")
TEMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/codexbar-package-info-plist.XXXXXX")
trap 'rm -f "$PLIST_SCRIPT"; rm -rf "$TEMP_DIR"' EXIT

python3 - "$PACKAGE_SCRIPT" "$PLIST_SCRIPT" <<'PY'
import sys
from pathlib import Path

script = Path(sys.argv[1]).read_text()
start = script.index('cat > "$APP/Contents/Info.plist" <<PLIST')
end = script.index('\nPLIST\n', start) + len('\nPLIST\n')
Path(sys.argv[2]).write_text(script[start:end])
PY

APP="$TEMP_DIR/MapleBar.app"
mkdir -p "$APP/Contents"
BUNDLE_ID=com.romanfabiian.maplebar.debug
BUNDLE_DISPLAY_NAME=MapleBar
APP_EXECUTABLE=MapleBar
MENU_LAYOUT_TYPE_ID="${BUNDLE_ID}.menu-layout-item"
SPARKLE_PUBLIC_KEY=""
AUTO_UPDATES=false
LOCAL_UPDATES=false
MARKETING_VERSION=0.0.0
BUILD_NUMBER=0
FEED_URL=https://example.invalid/appcast.xml
AUTO_CHECKS=false
BUILD_TIMESTAMP=2026-01-01T00:00:00Z
GIT_COMMIT=test
APP_TEAM_ID=TESTTEAM
source "$PLIST_SCRIPT"

if command -v plutil >/dev/null 2>&1; then
  plutil -lint "$APP/Contents/Info.plist"
fi
python3 - "$APP/Contents/Info.plist" <<'PY'
import plistlib
import sys
from pathlib import Path

plist = plistlib.loads(Path(sys.argv[1]).read_bytes())
assert plist.get("LSEnvironment") == {"MallocLargeCache": "0"}
assert plist.get("SUAutomaticallyUpdate") is False
assert plist.get("CFBundleExecutable") == "MapleBar"
assert plist.get("CFBundleIdentifier") == "com.romanfabiian.maplebar.debug"
assert plist.get("CFBundleDisplayName") == "MapleBar"
assert plist.get("SUEnableAutomaticChecks") is False
assert plist.get("MapleBarLocalUpdates") is False
assert plist.get("SUVerifyUpdateBeforeExtraction") is True
assert plist.get("SURequireSignedFeed") is False
assert plist.get("SUSignedFeedFailureExpirationInterval") == 0
declarations = plist.get("UTExportedTypeDeclarations")
assert declarations == [{
    "UTTypeIdentifier": "com.romanfabiian.maplebar.debug.menu-layout-item",
    "UTTypeDescription": "MapleBar menu bar layout token",
    "UTTypeConformsTo": ["public.data"],
    "UTTypeTagSpecification": {},
}]
PY

echo "Package Info.plist tests passed."
