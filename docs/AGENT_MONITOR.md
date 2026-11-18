# Agent Monitor — native preview

This fork adds a small, read-only macOS Agent Monitor as a separate window. Open it from the existing menu bar menu: **Agent Monitor…**.

## What works in this stage
- Reuses CodexBar's local agent-session scanner instead of starting a competing process or usage scanner.
- Click a Codex session to see its latest **completed tool operations** (command/tool/file change categories, result, duration and time). This uses the existing bounded `SessionToolActivityStore` only on selection or manual refresh; operation inputs and outputs are not requested or displayed by the monitor. Other providers remain unsupported for this view.
- The same selected session shows **cached tokens, estimated USD cost, and model** using the exact Codex session ID and the existing Workspaces cache/projection. Displays cache timestamp, history window and partial-coverage warnings. If cache data is missing, the monitor shows no invented totals.
- **New:** the monitor follows committed updates from the existing Workspaces index and Codex's already-published token revisions. It only re-reads the cache for a selected session, debounces rapid notifications, and immediately hides previous-scope totals on account/privacy changes. This does not start another scanner or refresh tool history. Only the open window observes index changes; the observer is removed on close.
- Select an observed local agent's working directory or choose a Git project manually.
- Shows changed files as a nested, expandable folder tree with Git status and staged/unstaged added/removed line counts.
- Select a file to preview the bounded Git diff in the expanded window; use the expand/collapse control to switch between compact (540×480) and detailed (1170×700) layouts.
- Shows a small hover summary of current Git changes.
- **Cost report…** opens the **existing Codex Workspaces** window with its existing estimates; it does **not** calculate an additional charge or duplicate the token index.
- Uses recursive macOS FSEvents while the monitor window is open; bursts are coalesced, and a 30-second fallback check handles missed or unavailable events. Git runs off the main actor with bounded output. The watcher and refresh task stop on window close.
- An untracked file's bounded Git diff is shown **only when selected**. Symbolic links and paths outside the repository are rejected; nothing is edited, staged, committed or uploaded.

## Attribution and accuracy
**Git cannot prove which agent made an edit.** File changes are labelled as workspace changes, not as actions by any specific agent. Per-agent real-time token usage depends on provider/session telemetry; do not infer it from repository-wide cost estimates. The existing Codex Workspaces view provides historical estimates with partial-data indicators, not precise real-time billing.

If session tracking is disabled, you can still use the **Folder…** action. Session visibility is controlled by CodexBar's existing settings.

The displayed operations are a **completed-event history**, not guaranteed live in-progress commands. Git changes remain workspace-level and are not claimed as authored by a particular agent.

## Next steps, not implemented
- Structured, authenticated per-agent event adapters and reliable attribution across concurrent processes.
- Verify FSEvents responsiveness and CPU/RAM usage on an actual Mac, including larger repositories, sleep/wake, rapid edits and permissions failures.
- Independent sandboxed file-monitor permission model and per-file history beyond Git diffs.
- A fork-specific, signed, notarized release and Sparkle update feed. The repository currently retains the upstream CodexBar application identity/update infrastructure. An automatic installer that silently replaces any existing CodexBar.app would risk overwriting the original app and cannot be safely enabled before fork identity, signing and rollback verification are complete.

## Verification
The new parser has unit tests for staged/unstaged/untracked paths, filenames containing spaces, unborn Git branches and rejected path escapes. macOS UI build/tests must pass before merging this preview into `main`.

Existing documentation, original feature flags and update behavior are unchanged by this feature.
