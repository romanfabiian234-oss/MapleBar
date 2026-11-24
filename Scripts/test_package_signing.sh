#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PACKAGE_SCRIPT="$ROOT/Scripts/package_app.sh"

python3 - "$PACKAGE_SCRIPT" "$ROOT/Scripts/compile_and_run.sh" "$ROOT/Scripts/sign-and-notarize.sh" <<'PY'
import base64
import itertools
import os
import plistlib
import subprocess
import sys
import tempfile
from pathlib import Path

package = Path(sys.argv[1]).read_text()
runner = Path(sys.argv[2]).read_text()
signer = Path(sys.argv[3]).read_text()

# Test real packaging blocks without invoking a compiler, keychain, or Apple notarization.
start = package.index('# The SwiftPM module/executable target is retained')
end = package.index('BUILD_TIMESTAMP=', start)
branding = package[start:end]
helper_start = package.index('resolve_package_signing_identity() {')
helper_end = package.index('\n}\n', helper_start) + 3
identity_helper = package[helper_start:helper_end]
identity_listing = '  1) ' + 'A' * 40 + ' "Developer ID Application: Maple Fixture (TESTTEAM01)"\n'
identity_stub = 'security() { printf "%s" "$MOCK_IDENTITIES"; };'
public_key = base64.b64encode(bytes(range(32))).decode()
valid_feed = 'https://raw.githubusercontent.com/example/maplebar-updates/main/appcast.xml'

for mode, config in itertools.product(('adhoc', 'identity'), ('debug', 'release')):
    with tempfile.TemporaryDirectory(prefix='maplebar-signing-test-') as temp:
        root = Path(temp)
        app = root / 'MapleBar.app'
        app.mkdir()
        env = dict(os.environ, ROOT=str(root), APP=str(app), SIGNING_MODE=mode, LOWER_CONF=config,
                   ALLOW_LLDB='0', APP_TEAM_ID='TESTTEAM01', MOCK_IDENTITIES=identity_listing,
                   MAPLEBAR_RELEASE='0', MOUSEBOT_RELEASE='0',
                   APP_IDENTITY='Developer ID Application: Maple Fixture (TESTTEAM01)')
        result = subprocess.run(
            ['bash', '-eu', '-c', identity_stub + '\n' + identity_helper + '\n' + branding +
             '\nprintf "%s|%s|%s|%s" "$BUNDLE_ID" "$APP_EXECUTABLE" "$AUTO_CHECKS" "$AUTO_UPDATES"'],
            env=env, capture_output=True, text=True)
        assert result.returncode == 0, result.stderr
        suffix = '.debug' if config == 'debug' else ''
        assert result.stdout == f'com.romanfabiian.maplebar{suffix}|MapleBar|false|false'
        entitlements = plistlib.loads((root / '.build/entitlements/CodexBar.entitlements').read_bytes())
        assert entitlements['com.apple.security.application-groups'] == [
            f'TESTTEAM01.com.romanfabiian.maplebar{suffix}']

cases = [
    ({'SIGNING_MODE': 'identity', 'LOWER_CONF': 'release',
      'MAPLEBAR_SPARKLE_PUBLIC_KEY': public_key, 'MAPLEBAR_FEED_URL': valid_feed}, True),
    ({'SIGNING_MODE': 'adhoc', 'LOWER_CONF': 'release',
      'MAPLEBAR_SPARKLE_PUBLIC_KEY': public_key, 'MAPLEBAR_FEED_URL': valid_feed}, False),
    ({'SIGNING_MODE': 'identity', 'LOWER_CONF': 'debug',
      'MAPLEBAR_SPARKLE_PUBLIC_KEY': public_key, 'MAPLEBAR_FEED_URL': valid_feed}, False),
    ({'SIGNING_MODE': 'identity', 'LOWER_CONF': 'release',
      'MAPLEBAR_SPARKLE_PUBLIC_KEY': 'invalid', 'MAPLEBAR_FEED_URL': valid_feed}, False),
    ({'SIGNING_MODE': 'identity', 'LOWER_CONF': 'release',
      'MAPLEBAR_SPARKLE_PUBLIC_KEY': public_key, 'MAPLEBAR_FEED_URL': 'http://unsafe.invalid'}, False),
    ({'SIGNING_MODE': 'identity', 'LOWER_CONF': 'release',
      'MAPLEBAR_SPARKLE_PUBLIC_KEY': public_key, 'MAPLEBAR_FEED_URL': valid_feed,
      'APP_IDENTITY': 'Developer ID Application: Peter Steinberger (Y5PE65HELJ)'}, False),
    ({'SIGNING_MODE': 'identity', 'LOWER_CONF': 'release',
      'MOUSEBOT_RELEASE': '1', 'MAPLEBAR_SPARKLE_PUBLIC_KEY': public_key,
      'MAPLEBAR_FEED_URL': valid_feed}, False),
]
for overrides, success in cases:
    with tempfile.TemporaryDirectory(prefix='maplebar-release-test-') as temp:
        root = Path(temp)
        app = root / 'MapleBar.app'
        app.mkdir()
        env = dict(os.environ, ROOT=str(root), APP=str(app), SIGNING_MODE='identity',
                   LOWER_CONF='release', ALLOW_LLDB='0', APP_TEAM_ID='TESTTEAM01',
                   APP_IDENTITY='Developer ID Application: Maple Fixture (TESTTEAM01)',
                   MOCK_IDENTITIES=identity_listing, MAPLEBAR_RELEASE='1',
                   MOUSEBOT_RELEASE='0', MAPLEBAR_BUNDLE_ID='com.romanfabiian.maplebar')
        env.update(overrides)
        result = subprocess.run(
            ['bash', '-eu', '-c', identity_stub + '\n' + identity_helper + '\n' + branding +
             '\n:'],
            env=env, capture_output=True, text=True)
        assert (result.returncode == 0) == success, (overrides, result.stderr)

# Dev scripts must not send process-wide termination signals to the upstream app.
assert 'pkill -x "CodexBar"' not in runner
assert 'delete_keychain_service_items "com.steipete.CodexBar"' not in runner
assert 'APP_BUNDLE="${ROOT_DIR}/MapleBar.app"' in runner
assert 'APP_BUNDLE="MapleBar.app"' in signer

# Test the real archive-name expressions without running signing, notarization or a release.
start = signer.index('ARCHES_VALUE=${ARCHES:-')
end = signer.index('\nNOTARYTOOL_OPTIONS=', start)
archive_rules = signer[start:end]
for arches, label in [('arm64', 'macos-arm64'), ('x86_64', 'macos-x86_64'),
                      ('arm64 x86_64', 'macos-universal')]:
    env = dict(os.environ, ROOT=str(Path(sys.argv[1]).resolve().parent.parent), APP_NAME='MapleBar',
               MARKETING_VERSION='1.3.1', ARCHES=arches)
    command = ('source "$ROOT/Scripts/release_artifacts.sh"\n' + archive_rules +
               '\nprintf "%s|%s" "$ZIP_NAME" "$DSYM_ZIP"')
    result = subprocess.run(['bash', '-eu', '-c', command], env=env, capture_output=True, text=True)
    assert result.returncode == 0, result.stderr
    expected = f'MapleBar-{label}-1.3.1'
    assert result.stdout == f'{expected}.zip|{expected}.dSYM.zip', result.stdout

# Leaf helpers use MapleBar SwiftPM module names without moving legacy source directories.
manifest = (Path(sys.argv[1]).resolve().parent.parent / 'Package.swift').read_text()
for target, source in [
    ('MapleBarClaudeWatchdog', 'Sources/CodexBarClaudeWatchdog'),
    ('MapleBarClaudeWebProbe', 'Sources/CodexBarClaudeWebProbe'),
]:
    assert f'.executable(name: "{target}", targets: ["{target}"])' in manifest
    declaration = f'.executableTarget(\\n                name: "{target}",'
    assert declaration in manifest, f'Missing SwiftPM target {target}'
    settings = manifest.split(declaration, 1)[1].split('swiftSettings:', 1)[0]
    assert f'path: "{source}"' in settings, f'{target} source path changed unexpectedly'

print('MapleBar package identity, release guards, archives, helper targets and isolation passed.')
PY
