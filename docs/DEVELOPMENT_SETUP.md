---
summary: "MapleBar development setup and isolated previews."
read_when:
  - Setting up local development
  - Troubleshooting a preview or signing
---

# Development Setup Guide

Use macOS 14+, the required Xcode and Swift toolchain, Node.js, Git and the GitHub CLI. See [Development](DEVELOPMENT.md) for build requirements and [MapleBar updates](MAPLEBAR_UPDATES.md) for the independent release channel.

## Reducing Keychain Permission Prompts

Development previews must not request the original CodexBar credentials. Do not grant unexpected prompts or reset existing credentials to work around a build problem. A preview uses its own app identity and configuration.

## Stable Signing

The local update channel uses its existing local signing and Sparkle setup. Do not substitute upstream keys or signing identities. Optional Developer ID packaging is separate.

## Cleaning Up Old App Bundles

Use Finder to inspect the exact checkout and remove only unneeded preview bundles. Never delete or replace an installed application or its data.

## Development Workflow

Run `./START.command` to build and open an isolated preview. Use `./Scripts/compile_and_run.sh` to rebuild and restart only that checkout's app. Never terminate apps by a global process-name match.

During development, use focused tests and `make check`. Release validation is performed by the configured local builder, as documented in [MapleBar updates](MAPLEBAR_UPDATES.md).

## Troubleshooting

If a preview fails, inspect its build output and check the exact checkout. Keep installed applications and their data intact. If a preview is stale, rebuild it using the existing scripts. For update failures, inspect the local builder status rather than reinstalling or deleting settings.
