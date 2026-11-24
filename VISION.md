# Vision

MapleBar builds on the upstream CodexBar menu-bar application with read-only, native monitoring for local AI agents and Git workspaces. Existing provider limits, credits and cost data are reused rather than reimplemented. Fork-specific releases must not affect the original CodexBar app.

The inherited principles below remain relevant to the upstream components; the current fork scope and remaining limits are in [docs/AGENT_MONITOR.md](docs/AGENT_MONITOR.md) and [docs/architecture.md](docs/architecture.md).

## Merge by Default

- Performance improvements, unless they add too much complexity.
- Bug fixes with clear cause and bounded risk.
- New model/provider support that follows existing descriptor, strategy, settings, and test patterns.
- Small UI or UX tweaks.
- Documentation fixes.

## Needs Sign-Off

- New features.
- Package, dependency, or toolchain changes.
- Broad refactors or architecture changes.
- Changes that add meaningful maintenance complexity.
- Behavior changes that affect provider auth, data storage, releases, or user privacy.
- Provider additions that need new host APIs, bespoke UI, broad filesystem access, or unclear auth/privacy behavior.

## Platform Scope

- macOS is the home of the UI: the menu bar app, widgets, and any future native surfaces.
- The CLI (`codexbar`) is cross-platform: macOS and Linux are supported today, with feature parity for usage, cost, serve, and hooks wherever platform APIs allow.
- Windows is an aspiration, not a commitment: if Swift's Windows support matures enough to stop fighting us, shipping the CLI (and eventually more) there would be welcome. Contributions keeping the core portable are valued now.
- Desktop-environment integrations beyond macOS (KDE widgets, GNOME extensions, etc.) belong in separate, community-maintained projects consuming `codexbar serve` or `codexbar usage --json`; we link good ones from the README rather than absorbing them.
- Linux desktop and Omarchy are owner-requested exceptions: `Integrations/Linux` maintains portable Qt windows and a tray frontend consuming the Linux CLI; `Integrations/Omarchy` is a thin shell adapter sharing that backend. Provider fetching and authentication remain in the shared core/CLI.
