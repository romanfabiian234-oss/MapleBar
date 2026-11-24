---
summary: "MapleBar packaging, signing, bundled helpers and isolated update channel."
read_when:
  - Packaging/signing builds
  - Updating bundle layout or CLI bundling
---

# MapleBar packaging & signing

## Current MapleBar channel

The supported, no-cost release path is the separate local builder documented in
[MAPLEBAR_UPDATES.md](MAPLEBAR_UPDATES.md). `Scripts/maplebar_local_updates.py` verifies
the approved source, builds and signs `MapleBar.app`, tests the packaged app and Sparkle
installation, then publishes only the verified archive to `maplebar-updates`.
The upstream GitHub release workflow is **not** the MapleBar publication procedure.

## Build and bundle layout

- `Scripts/package_app.sh` builds and packages `MapleBar.app` for the host architecture by
  default; set `ARCHES="arm64 x86_64"` for a universal build. The local update worker
  uses ad-hoc code signing and separate Ed25519 signatures for Sparkle.
- The app executable is `MapleBar.app/Contents/MacOS/MapleBar`.
  The bundled CLI is `MapleBar.app/Contents/Helpers/MapleBarCLI`; the watchdog is
  `MapleBar.app/Contents/Helpers/MapleBarClaudeWatchdog`.
- The real WidgetKit extension is `MapleBar.app/Contents/PlugIns/MapleBarWidget.appex`,
  built by `WidgetExtension/MapleBarWidgetExtension.xcodeproj` using scheme
  `MapleBarWidgetExtension`.
- Core, app, CLI and widget SwiftPM targets and resource bundles still use inherited
  `CodexBar*` names. The `MapleBarClaudeWatchdog` and `MapleBarClaudeWebProbe` leaf
  targets now use fork-specific module names, but keep their legacy source paths.
  The current build requires `CodexBar_CodexBarCore.bundle` beside the helper CLI.
  The source-level resolver also accepts `CodexBar_MapleBarCore.bundle` in preparation
  for a later core module migration; packaging is not yet switched to that name.
  Do not rename the remaining modules without migrating imports, producers, readers and tests.
- `Scripts/verify_packaged_app_launch.sh` checks packaged resources, CLI access and
  AppKit liveness with an isolated temporary home; it must not access real credentials.
- Keep `Package.resolved` and the widget project's `Package.resolved` consistent.
  Packaging intentionally disables automatic dependency resolution.

## Other build tools

- `Scripts/compile_and_run.sh` launches only this checkout's `MapleBar.app`.
- `Scripts/sign-and-notarize.sh` is an optional Developer ID path requiring an
  **independent** Apple identity and Apple notarization credentials. Its app ZIP and
  dSYM ZIP names use the `MapleBar-macos-<architecture>-<version>` prefix.
  It is not a substitute for the verified local update channel.
- The inherited `.github/workflows/release.yml`, `.github/release.json` and
  `.github/scripts/release.py` retain upstream CodexBar identities, asset names,
  keys and release assumptions. Do **not** run or repurpose them for MapleBar;
  changing only their displayed names would not make a safe release workflow.
- The separate upstream CLI archive and `codexbar` compatibility alias keep their
  existing external names deliberately.

The fork must never reuse upstream signing keys, `com.steipete.codexbar`, or the
upstream Sparkle feed. See also [Sparkle](sparkle.md) and [development](DEVELOPMENT.md).
