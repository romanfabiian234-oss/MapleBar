#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$ROOT/MapleBar.app"
BIN="$APP/Contents/MacOS/MapleBar"

cd "$ROOT"
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "MapleBar requires macOS." >&2
  exit 1
fi
for command in swift xcrun xcodebuild xcodegen; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "Missing required build tool: $command" >&2
    echo "Install Xcode and its command-line tools; XcodeGen can be installed with: brew install xcodegen" >&2
    exit 1
  fi
done
echo "Building a fresh local MapleBar preview (no installation or system replacement)."
env MAPLEBAR_RELEASE=0 MOUSEBOT_RELEASE=0 CODEXBAR_SIGNING=adhoc \
  bash "$ROOT/Scripts/package_app.sh" debug

python3 - "$APP/Contents/Info.plist" <<'PY'
import plistlib
import sys
from pathlib import Path

plist = plistlib.loads(Path(sys.argv[1]).read_bytes())
assert plist.get("CFBundleIdentifier") == "com.romanfabiian.maplebar.debug", (
    "Refusing to launch an app that is not a MapleBar debug preview")
assert plist.get("CFBundleExecutable") == "MapleBar"
assert not plist.get("SUEnableAutomaticChecks", True)
assert not plist.get("SUAutomaticallyUpdate", True)
assert not plist.get("SUFeedURL", "")
PY

echo "Verified separate MapleBar preview identity. Opening the app."
open "$APP"
