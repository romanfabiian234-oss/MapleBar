---
summary: "MapleBar Sparkle integration and independent local updates."
read_when:
  - Touching Sparkle settings, feed URL, or keys
  - Generating or troubleshooting the Sparkle appcast
  - Validating update toggles or updater UI
---

# Sparkle integration

- Framework: Sparkle, pinned through SwiftPM in `Package.swift` and `Package.resolved`.
- Updater: `SPUStandardUpdaterController` owned by `AppDelegate` in `MapleBarApp.swift`.
- Feed and key: MapleBar has its own signed appcast and Ed25519 key. See [MapleBar updates](MAPLEBAR_UPDATES.md). Never reuse the upstream feed or signing key.
- UI: About has separate toggles for automatic checks and automatic download-and-install (both on by default, with the install toggle disabled while checks are off); menu shows “Check for Updates…” when no update is staged, or “Update ready, restart now?” once an update is downloaded. These actions and About → Check for Updates open Sparkle's update UI, including its install confirmation for a staged update.
- LSUIElement: works; updater window will show when checking. App is non-sandboxed.
- The local MapleBar channel publishes stable versions. The upstream beta and Homebrew channels are separate.

## Release flow

The configured MapleBar local builder verifies, signs and publishes approved builds; Sparkle downloads and installs them. Manual checks request an existing local builder when configured. See [MapleBar updates](MAPLEBAR_UPDATES.md) for the canonical procedure. The upstream [release process](RELEASING.md) is not a MapleBar publishing procedure.

## Notes
- Release notes are embedded as Markdown in `<description sparkle:format="markdown">`, with linked GitHub issue and contributor references. Sparkle 2.9+ renders headings, lists, and wrapping text on macOS 12+; CodexBar supports macOS 14+. Older CodexBar builds carrying Sparkle 2.8.1 display these notes as readable plain text and can still install the update. Keep the format attribute: without it, Sparkle interprets the description as HTML.
- Changing the trusted feed or key is a compatibility-sensitive migration. Preserve the existing trust root for installed clients.
- Auto-check is persisted in CodexBar's `autoUpdateEnabled` default and applied to Sparkle at launch. Automatic install is persisted only by Sparkle (`SUAutomaticallyUpdate`, Info.plist default `true`), so the Settings toggle and Sparkle's update-alert checkbox stay in sync; CodexBar never writes it at launch. New installations retain the previous default-on behavior. Existing installations retain their saved install choice, including an explicit opt-out; no migration resets opt-ins or opt-outs. Settings observes the stored install choice directly because Sparkle’s effective download flag is false while checks are disabled. Manual “Check for Updates…” remains in About.
- Sparkle retains installation control after a background download. The install-on-quit delegate records update readiness and returns `false`; returning `true` stalls Sparkle's update session and causes manual checks to do nothing. Dismissing a downloaded or staged installation keeps the update-ready menu action available.
- Upstream behavior, retained for compatibility: CodexBar disables Sparkle in Homebrew and unsigned builds; those installs should be updated via `brew` or reinstalling from Releases. Homebrew installs check their receipt's owning cask version daily (official or steipete/tap, when automatic checks are on) and offer a one-click `brew upgrade` from the menu and About.
- Homebrew detection follows the Caskroom artifact symlink to the installed app, including apps moved into `/Applications`; separate app copies remain eligible for Sparkle.
