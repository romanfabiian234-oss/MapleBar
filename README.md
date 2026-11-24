# MapleBar

MapleBar is an independent macOS menu-bar monitor for AI provider usage, costs, local agent sessions and Git workspaces, based on [CodexBar](https://github.com/steipete/CodexBar).

## Features

- Provider limits, credits and estimated token costs.
- Local agent sessions, completed tool activity and read-only Git changes.
- Mac CPU, memory and thermal state.
- Independent local builds and signed Sparkle updates without paid GitHub Actions or AI calls.

Git changes are not automatically attributed to an agent. Token costs are estimates, not subscription charges.

## Installation and updates

The [MapleBar update channel](https://github.com/romanfabiian234-oss/maplebar-updates/releases) publishes prepared application archives. Follow [MapleBar updates](docs/MAPLEBAR_UPDATES.md) for the trusted initial installation, local builder setup and subsequent in-app updates. Local Sparkle signatures are not Apple Developer ID notarization.

For an isolated development preview, use `./START.command` on macOS 14+ with the required Xcode and Swift toolchain. The preview does not install updates or access the original CodexBar Keychain credentials.

## Development

Follow `AGENTS.md` and the existing local validation and publication process. Do not use upstream release instructions to publish MapleBar.

- [Architecture](docs/architecture.md)
- [Development guide](docs/DEVELOPMENT.md)
- [Agent Monitor](docs/AGENT_MONITOR.md)
- [Provider documentation](docs/providers.md)

## License

Based on [CodexBar by Peter Steinberger and contributors](https://github.com/steipete/CodexBar), licensed under the [MIT License](LICENSE). See [third-party licenses](docs/THIRD_PARTY_LICENSES.md).
