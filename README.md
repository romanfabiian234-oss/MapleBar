# MauseBot Bar

**An experimental macOS agent-activity monitor built on [CodexBar](https://github.com/steipete/CodexBar).**

> Development preview — no independently signed MauseBot Bar release is available yet.

MauseBot Bar retains CodexBar's provider usage and cost infrastructure, while adding a native window for inspecting local agent sessions and Git changes. It is an independent fork, **not** the official CodexBar release.

## What is being developed

- **Agent sessions:** select a local Codex session and inspect its completed tool activity, using the existing bounded `SessionToolActivityStore`.
- **Git workspace monitor:** expandable changed-file tree, staged/unstaged counts, on-demand bounded diffs and macOS FSEvents while the window is open.
- **Token and cost overview:** estimated per-session totals from the existing Codex Workspaces cache, matched by exact session ID; no second cost scanner.
- **Signed updates:** a separate Sparkle release channel planned for MauseBot Bar. Publication requires an independent Apple Developer ID, Sparkle signing key, publicly accessible binary feed and passing CI.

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

The source still retains legacy `CodexBar` executable names and configuration paths. Independent packaging is incomplete. See [Architecture](docs/architecture.md).

## Development

Requires macOS 14+, Xcode with Swift 6 support, and SwiftPM.

```bash
swift build
swift test
./Scripts/package_app.sh
```

**Development builds still package as `CodexBar.app`.** Do not replace or kill another installation unintentionally. Run targeted tests before packaging; consult [Development](docs/DEVELOPMENT.md) for project-specific build and testing constraints.

### Documentation

- [Architecture and remaining integration risks](docs/architecture.md)
- [Agent Monitor: scope and accuracy](docs/AGENT_MONITOR.md)
- [MauseBot Bar: signed Sparkle updates and initial setup](docs/MAUSEBOT_UPDATES.md)
- [Provider documentation inherited from CodexBar](docs/providers.md)
- [Development guide](docs/DEVELOPMENT.md)
- [Upstream CodexBar release process (not the MauseBot updater)](docs/RELEASING.md)

## License and attribution

Based on [CodexBar by Peter Steinberger and contributors](https://github.com/steipete/CodexBar), licensed under the [MIT License](LICENSE). Provider integrations and much of the original tooling remain from upstream. MauseBot Bar is an independent development fork.
