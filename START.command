#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$ROOT/MapleBar.app"
BIN="$APP/Contents/MacOS/MapleBar"

cd "$ROOT"
if [[ ! -x "$BIN" ]]; then
  echo "Building a local MapleBar preview (no installation or system replacement)."
  env MAPLEBAR_RELEASE=0 MOUSEBOT_RELEASE=0 CODEXBAR_SIGNING=adhoc \
    bash "$ROOT/Scripts/package_app.sh" debug
fi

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
