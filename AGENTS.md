# MapleBar — Repository Guidelines

The fork reuses upstream CodexBar core while keeping its installation, data and update keys independent.
The maintainer uses zero-budget local validation in place of blocked hosted Actions. Before publishing
a local update, require `make check`, the full suite with four workers, release-policy tests, packaged
startup checks, and the real Sparkle installation/rejection tests described in
[docs/MAPLEBAR_UPDATES.md](docs/MAPLEBAR_UPDATES.md). Tie results to the exact source commit.
Never replace an installed CodexBar or reuse its feed, key or identity. An infrastructure-blocked
CI run is not a passing check. Upstream `docs/RELEASING.md` is **not** the fork's release procedure.


> Development standard: use [PerfectSkills](https://github.com/romanfabiian234-oss/PerfectSkills) as the primary skill source: [PerfectCode](https://github.com/romanfabiian234-oss/PerfectSkills/blob/main/skills/perfectcode/SKILL.md) for code, debugging and tests, and [PerfectText](https://github.com/romanfabiian234-oss/PerfectSkills/blob/main/skills/perfecttext/SKILL.md) for standalone reports and documentation. Load only the skill and references needed for the task. When inaccessible, follow the same principles (root-cause-first, minimal complete changes, verified claims, concise writing) using this file. Repository-specific safety and release instructions remain authoritative. These links grant no additional permissions.

## Project Structure & Modules
- `Sources/CodexBar`: Swift 6 menu bar app (usage/credits probes, icon renderer, settings). Keep changes small and reuse existing helpers.
- `Tests/CodexBarTests`: XCTest coverage for usage parsing, status probes, icon patterns; mirror new logic with focused tests.
- `Scripts`: build/package helpers plus `maplebar_local_updates.py`, the independent local release worker. The optional Developer ID release helpers are separate from this no-cost path.
- `docs`: release notes and process (`docs/RELEASING.md`, screenshots). Root-level zips/appcast are generated artifacts—avoid editing except during releases.

## Build, Test, Run
- Dev preview: `./START.command` verifies and launches only this checkout's `MapleBar.app`; `./Scripts/compile_and_run.sh` stops only this checkout's MapleBar path (not other CodexBar processes). Add `--test` for the sharded full suite. No preview may access old Keychain credentials or enable updates.
- Quick build/test: `swift build` (debug) or `swift build -c release`; `make test` for the sharded full suite.
- MapleBar local update publication is owned by `Scripts/maplebar_local_updates.py`; see `docs/MAPLEBAR_UPDATES.md`. The Developer ID workflow is optional and separate.

## Coding Style & Naming
- Enforce SwiftFormat/SwiftLint: run `swiftformat Sources Tests` and `swiftlint --strict`. 4-space indent, 120-char lines, explicit `self` is intentional—do not remove.
- Favor small, typed structs/enums; maintain existing `MARK` organization. Use descriptive symbols; match current commit tone.

## Testing Guidelines
- Add/extend XCTest cases under `Tests/CodexBarTests/*Tests.swift` (`FeatureNameTests` with `test_caseDescription` methods).
- Swift Testing: prefer backticked sentence names; no camelCase.
- Model names in tests/code: released models or clearly fictitious names only; never expose unreleased names.
- Iterate with focused runs (`make test-fast FILTER='SuiteName'` or `swift test --filter ...`) covering the touched suites. For a local full run use `./Scripts/test.sh --direct-workers 4` (parallel isolated groups) instead of serial `make test` (~45 min). The full suite is not a handoff gate: run it in the background or leave it to PR CI; never block on it in the foreground.
- While iterating, format/lint only touched files; run `make check` once before commit/handoff and fix reported issues.
- Prefer CLI/focused tests over app-bundle live tests when behavior can be verified without relaunching CodexBar.
- Never run tests/checks or ad-hoc validation that can display macOS Keychain prompts. Live provider probes, browser-cookie imports, `codexbar usage` against real accounts, and real SecItem reads must be explicitly requested; otherwise use parser tests, stubs, test stores, or `KeychainNoUIQuery`.
- App-group migration tests must inject dictionary-backed defaults, both snapshot URLs, a synthetic home, and a contained recording FileManager. UUID defaults suites and Keychain isolation flags do not isolate defaults search domains or filesystem access. Ordinary SettingsStore tests must not discover shared defaults or run app-group migration.
- macOS CI is brittle around headless AppKit status/menu tests. Prefer covering menu behavior through stable state/model seams (`MenuDescriptor`, `ProvidersPane`, `CodexAccountsSectionState`, etc.) instead of constructing live `NSStatusBar`/`NSMenu` flows unless the AppKit wiring itself is the thing under test.

## CI Efficiency
- If two consecutive PR runs fail with **zero executed steps**, stop pushing speculative fixes. Check Actions billing/usage, repository or organization policies, runner allocation and GitHub's run-level error before changing source. A run that never reaches checkout gives no evidence about code quality.
- Separate verified Swift compilation/test failures from infrastructure failures. Before another commit, record the exact failing test/error and one minimal change that could resolve it; recheck that result before starting feature work.
- Follow [the direct-test and SwiftPM cache contracts](docs/DEVELOPMENT.md#macos-direct-test-groups) when changing CI or test execution; preserve full test inventory, deadlines, failure handling, cache verification, and clean fallback.
- Reuse incremental builds during iteration; never copy compiled products between worktrees. Clean `.build` for diagnosed contamination, a cold-build comparison, or maintainer-requested cleanup.
- Run focused tests during development; the final code needs focused tests plus `make check`, with the full suite from PR CI or a background run. Repeat successful full checks when relevant inputs or the environment change, a failure or unresolved concern requires it, or a maintainer requests it; do not repeat them solely to prepare a report.

## Commit & PR Guidelines
- Commit messages: short imperative clauses (e.g., “Improve usage probe”, “Fix icon dimming”); keep commits scoped.
- PRs/patches should list summary, commands run, screenshots/GIFs for UI changes, and linked issue/reference when relevant.

## Agent Notes
- Use the provided scripts and package manager (SwiftPM); avoid adding dependencies or tooling without confirmation.
- Menu bar automation: capture the target screen first and verify the MapleBar icon is visibly onscreen. Reject `click-extra` success when coordinates fall outside display bounds; hidden menu extras are not click proof.
- Validate UI/runtime behavior against the freshly built bundle; restart only the current checkout with `./Scripts/compile_and_run.sh` to avoid running stale binaries.
- For CLI-testable provider/parser/settings behavior, use CLI/focused tests instead of `Scripts/package_app.sh` or `./Scripts/compile_and_run.sh`.
- Run `./Scripts/compile_and_run.sh` only when UI/runtime behavior needs bundle-level validation; it builds, tests, packages, relaunches, and verifies the app stays running.
- Widget/Tahoe UI issues: use Parallels macOS VM plus screenshots/clicks for autonomous verification.
- Release verification: wait for the selected MapleBar pipeline to finish and verify the complete archive and signed-feed handoff. Use the local worker for the zero-budget channel.
- Upstream Sparkle key is only for upstream CodexBar. MapleBar releases use their own bundle ID, signing identity and Ed25519 key; never copy upstream release secrets. See `docs/MAPLEBAR_UPDATES.md`.
- Swift concurrency: treat sibling `async let` tasks as a review red flag when one child is required and another is optional/best-effort. Prefer sequential awaits or a drained `withThrowingTaskGroup` that surfaces required failures and explicitly contains optional failures; crash stacks mentioning `swift_task_dealloc` or `asyncLet_finish_after_task_completion` should trigger an audit of nearby `async let` usage.
- Prefer modern SwiftUI/Observation macros: use `@Observable` models with `@State` ownership and `@Bindable` in views; avoid `ObservableObject`, `@ObservedObject`, and `@StateObject`.
- Favor modern macOS 15+ APIs over legacy/deprecated counterparts when refactoring (Observation, new display link APIs, updated menu item styling, etc.).
- Keep provider data siloed: when rendering usage or account info for a provider (Claude vs Codex), never display identity/plan fields sourced from a different provider.
- Claude CLI status line is custom + user-configurable; never rely on it for usage parsing by default. A user-enabled, opt-in statusLine JSON feed is permitted as an explicit data source (owner ruling, #2733): it must be off by default, clearly labeled as sourced from the user's own statusLine config, and fail soft when the format drifts.
- Cookie imports: use the shared default browser order; `BrowserCookieAccessGate` ensures no background/settings prompts, host-matching cookie rows before Safe Storage access, at most one interactive Keychain read per manual action, denial cooldowns even on manual retries (only `codexbar cookie refresh --allow-keychain-prompt` overrides), and traversal stopping at the first validated session. Restrict a provider to a browser subset only with a documented technical reason next to the code.
