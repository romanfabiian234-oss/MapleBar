#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/MapleBar.app"
BINARY="$APP/Contents/MacOS/MapleBar"

if [[ ! -x "$BINARY" ]]; then
  echo "MapleBar.app is not built. Run: bash Scripts/package_app.sh debug" >&2
  exit 1
fi

# LaunchServices reuses a running copy. Do not kill another app by process name.
open "$APP"
echo "Opened MapleBar from this repository."
