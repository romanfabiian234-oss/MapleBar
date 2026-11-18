# Agent Monitor — native preview

This fork adds a small, read-only macOS Agent Monitor as a separate window. Open it from the existing menu bar menu: **Agent Monitor…**.

## What works in this stage
- Reuses CodexBar's local agent-session scanner instead of starting a competing process or usage scanner.
- Select an observed local agent's working directory or choose a Git project manually.
- Shows changed files as a nested, expandable folder tree with Git status and staged/unstaged added/removed line counts.
- Select a file to preview the bounded Git diff in the expanded window; use the expand/collapse control to switch between compact (540×480) and detailed (1170×700) layouts.
- Shows a small hover summary of current Git changes.
- **Tokens and expenses…** opens the **existing Codex Workspaces** window with the existing estimates; it does **not** calculate an additional charge or duplicate the token index.
- Polls read-only Git state every three seconds **only while the monitor window is open**, and runs Git off the main actor. The monitor stops polling when the window closes. Git stdout is bounded.
- Untracked file contents are not automatically displayed; no code is edited, committed, staged or uploaded.

## Attribution and accuracy
**Git cannot prove which agent made an edit.** File changes are labelled as workspace changes, not as actions by any specific agent. Per-agent real-time token usage depends on provider/session telemetry; do not infer it from repository-wide cost estimates. The existing Codex Workspaces view provides historical estimates with partial-data indicators, not precise real-time billing.

If session tracking is disabled, you can still use the **Folder…** action. Session visibility is controlled by CodexBar's existing settings.

## Next steps, not implemented
- Structured, authenticated per-agent event adapters and reliable attribution across concurrent processes.
- FSEvents-based change notifications and explicit performance profiling on macOS; the current three-second polling is near-real-time.
- Independent sandboxed file-monitor permission model and per-file history beyond Git diffs.
- A fork-specific, signed, notarized release and Sparkle update feed. The repository currently retains the upstream CodexBar application identity/update infrastructure. An automatic installer that silently replaces any existing CodexBar.app would risk overwriting the original app and cannot be safely enabled before fork identity, signing and rollback verification are complete.

## Verification
The new parser has unit tests for staged/unstaged/untracked paths, filenames containing spaces, unborn Git branches and rejected path escapes. macOS UI build/tests must pass before merging this preview into `main`.

Existing documentation, original feature flags and update behavior are unchanged by this feature.
