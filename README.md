# MapleBar

**An experimental macOS agent-activity monitor built on [CodexBar](https://github.com/steipete/CodexBar).**

> Development preview — no independently signed MapleBar release is available yet.

MapleBar retains CodexBar's provider usage and cost infrastructure, while adding a native window for inspecting local agent sessions and Git changes. It is an independent fork, **not** the official CodexBar release.

## What is being developed

- **Agent sessions:** select a local Codex session and inspect its completed tool activity, using the existing bounded `SessionToolActivityStore`.
- **Git workspace monitor:** expandable changed-file tree, staged/unstaged counts, on-demand bounded diffs and macOS FSEvents while the window is open.
- **Token and cost overview:** estimated per-session totals from the existing Codex Workspaces cache, matched by exact session ID; no second cost scanner.
- **Signed updates:** a separate Sparkle release channel planned for MapleBar. Publication requires an independent Apple Developer ID, Sparkle signing key, publicly accessible binary feed and passing CI.

Git changes are **not automatically attributed** to an agent. Costs are historical estimates, not real-time billing. The monitor is read-only.

## Current status

Development takes place in [PR #1](https://github.com/romanfabiian234-oss/mausebot-bar/pull/1). Features, packaging and CI checks are not yet verified as a complete installable release. Do not treat the fork as a replacement for an existing CodexBar installation.

For the current feature scope and limitations, see [Agent Monitor](docs/AGENT_MONITOR.md).

## Architecture

| Component | Responsibility |
| --- | --- |
| `Sources/CodexBarCore` | Provider parsing, shared cost and session data |
| `Sources/CodexBar` | SwiftUI/AppKit windows, app state, existing menu |
| `AgentSessionsStore` | Existing local agent-session discovery |
| `SessionToolActivityStore` | Existing completed-tool activity history |
| `CodexWorkspaceUsageSidecar` | Existing cached per-session costs |
| `GitWorktreeReader` / FSEvents | Read-only Git changes and file notifications |
| `Scripts/` and `.github/workflows/` | Build, tests and signed releases |

MapleBar installs as `MapleBar.app` with its own icon, widget, CLI, helper and persistent data. SwiftPM targets retain their upstream names for source compatibility. See [Architecture](docs/architecture.md).

## Development

Requires macOS 14+, Xcode with Swift 6 support, and SwiftPM.

```bash
swift build
swift test
./START.command
```

**First Mac test:** run `./START.command` from a checked-out copy of this PR. It rebuilds the local **MapleBar.app** preview, verifies its identifier and launches it from the checkout. Open **Agent Monitor…** from the menu bar. To use the optional CLI, run `MapleBar.app/Contents/Helpers/MapleBarCLI --help` or install the separate `maplebar` shortcut from Advanced Settings.

The first preview does **not** access Keychain or install Sparkle updates. It uses separate settings, logs and `~/.config/maplebar/config.json`. Provider integrations requiring Keychain may show as unavailable until isolation is fully validated. The original CodexBar project and modules remain attributed under the MIT license.

**Do not use a preview as your daily installation:** GitHub CI and the signed MapleBar release channel still require validation. For build and test constraints, see [Development](docs/DEVELOPMENT.md).

### Documentation

- [Architecture and remaining integration risks](docs/architecture.md)
- [Agent Monitor: scope and accuracy](docs/AGENT_MONITOR.md)
- [MapleBar: signed Sparkle updates and initial setup](docs/MAPLEBAR_UPDATES.md)
- [Provider documentation inherited from CodexBar](docs/providers.md)
- [Development guide](docs/DEVELOPMENT.md)
- [Upstream CodexBar release process (not the MapleBar updater)](docs/RELEASING.md)

## License and attribution

Based on [CodexBar by Peter Steinberger and contributors](https://github.com/steipete/CodexBar), licensed under the [MIT License](LICENSE). Provider integrations and much of the original tooling remain from upstream. MapleBar is an independent development fork.
