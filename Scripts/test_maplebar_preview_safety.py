#!/usr/bin/env python3
"""Fast structural safety checks for the independent MapleBar preview."""
from pathlib import Path

def read(path):
    return Path(path).read_text()

package = read("Scripts/package_app.sh")
runner = read("Scripts/compile_and_run.sh")
launcher = read("Scripts/launch.sh")
start = read("START.command")
app = read("Sources/CodexBar/MapleBarApp.swift")
identity = read("Sources/CodexBarCore/MapleBarIdentity.swift")
config = read("Sources/CodexBarCore/Config/CodexBarConfigStore.swift")
migrator = read("Sources/CodexBar/Config/CodexBarConfigMigrator.swift")

assert 'APP_FINAL="$ROOT/MapleBar.app"' in package
assert 'APP_EXECUTABLE="MapleBar"' in package
assert 'BUNDLE_ID="com.romanfabiian.maplebar.debug"' in package
assert 'install_binary "CodexBar" "$APP/Contents/MacOS/$APP_EXECUTABLE"' in package
assert 'FEED_URL=""' in package and "AUTO_UPDATES=false" in package
assert 'APP_BUNDLE="${ROOT_DIR}/MapleBar.app"' in runner
assert 'pkill -x "CodexBar"' not in runner
assert 'pkill -f "claude ' not in runner
assert 'delete_keychain_service_items "com.steipete.CodexBar"' not in runner
assert 'pkill -x CodexBar' not in launcher
assert 'open "$APP"' in launcher
assert "com.romanfabiian.maplebar.debug" in start
assert "SUAutomaticallyUpdate" in start
assert 'KeychainAccessGate.forceDisabledForProcess' in app
assert 'setenv("MAPLEBAR_APP_CONTEXT", "1", 1)' in app
assert 'setenv("CODEXBAR_CONFIG", MapleBarIdentity.configURL().path, 1)' in app
assert 'setenv("CODEXBAR_DISABLE_KEYCHAIN_ACCESS", "1", 1)' in app
assert 'bundleID = "com.romanfabiian.maplebar"' in identity
assert "if isMapleBar" in config and "return MapleBarIdentity.configURL(home: home)" in config
assert "if MapleBarIdentity.isMapleBar" in migrator
assert 'MAPLEBAR_APP_CONTEXT' in identity
assert 'MAPLEBAR_APP_CONTEXT' in app

# All first-party persistent files must use the fork's own storage root.
for path in (
    "Sources/CodexBarCore/ProviderSessionStoreFile.swift",
    "Sources/CodexBarCore/ManagedCodexAccountStore.swift",
    "Sources/CodexBarCore/PiSessionCostCache.swift",
    "Sources/CodexBarCore/Providers/Codex/CodexOpenAIWorkspaceIdentityCache.swift",
    "Sources/CodexBarCore/CookieHeaderCache.swift",
    "Sources/CodexBarCore/Providers/Muse/MuseLocalUsageCache.swift",
    "Sources/CodexBarCore/Providers/Claude/ClaudeSwap/ClaudeSwapRetainedUsageStore.swift",
    "Sources/CodexBar/Providers/Codex/CodexAccountUsageSnapshotStore.swift",
    "Sources/CodexBar/HistoricalUsagePace.swift",
    "Sources/CodexBar/WidgetAccountSnapshotStore.swift",
    "Sources/CodexBarCore/Vendored/CostUsage/CostUsageStore.swift",
):
    assert "MapleBarIdentity.storageName" in read(path), path

assert "MapleBarIdentity.historyStorageName" in read(
    "Sources/CodexBar/PlanUtilizationHistoryStore.swift")
assert 'appendingPathComponent(appName, isDirectory: true)' in read(
    "Sources/CodexBarCore/TokenAccounts.swift")
assert '"com.romanfabiian.maplebar.cache"' in identity
assert 'MapleBarIdentity.isMapleBar' in read("Sources/CodexBarCore/KeychainStringStore.swift")
assert 'MapleBarIdentity.isMapleBar' in read("Sources/CodexBarCore/Logging/FileLogHandler.swift")
print("MapleBar preview isolation policy checks passed.")
