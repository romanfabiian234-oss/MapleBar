# Agent Monitor — native preview

This fork adds a small, read-only macOS Agent Monitor as a separate window. Open it from the existing menu bar menu: **Agent Monitor…**.

## MapleBar 1.1 menu and resource monitoring

The menu places provider limits first, then **Состояние Mac**, Agent Sessions, contextual reports and settings.
CPU uses host tick deltas, RAM uses active, wired and compressed pages, and memory pressure comes from macOS.
Thermal status uses the system's nominal/fair/serious/critical state. Celsius readings are unavailable.
Sampling runs every two seconds while a root menu is open and stops when it closes.

Hover a session to open its details submenu, also reachable with the keyboard's right arrow.
It reads cached tokens and estimated cost by session ID, recent native tool operations, project Git changes,
and resource usage of the available agent process tree. Git changes describe the project and may have several authors.
A shared process can serve several sessions. Missing PID, denied process access or absent usage cache is shown explicitly.
Process arguments and environments are excluded. CPU 100% in the process list means one full core.

Operation previews read a bounded tail on a cold load and resume at the last complete record on append.
They keep the newest 20,000 operations in memory and show the newest 60 in the window.
The initial eight-megabyte tail, skipped history and incomplete records are labeled as partial coverage.
The strict history/details reader retains its original snapshot validation contract.

Diffs are displayed in pages of 1,200 lines with an explicit count and a button to reveal the next page.
The in-memory diff limit is eight megabytes, exceeding it produces a visible error.
Git subprocesses receive cancellation on file changes and window close, and repeated file events coalesce during a read.

## What works in this stage
- Reuses CodexBar's local agent-session scanner instead of starting a competing process or usage scanner.
- Click a Codex session to see its latest **completed tool operations** (command/tool/file change categories, result, duration and time). This uses the existing bounded `SessionToolActivityStore` only on selection or manual refresh; operation inputs and outputs are not requested or displayed by the monitor. Other providers remain unsupported for this view.
- The same selected session shows **cached tokens, estimated USD cost, and model** using the exact Codex session ID and the existing Workspaces cache/projection. Displays cache timestamp, history window and partial-coverage warnings. If cache data is missing, the monitor shows no invented totals.
- **New:** the monitor follows committed updates from the existing Workspaces index and Codex's already-published token revisions. It only re-reads the cache for a selected session, debounces rapid notifications, and immediately hides previous-scope totals on account/privacy changes. This does not start another scanner or refresh tool history. Only the open window observes index changes; the observer is removed on close.
- Select an observed local agent's working directory or choose a Git project manually.
- Shows changed files as a nested, expandable folder tree with Git status and staged/unstaged added/removed line counts.
- Select a file to preview the bounded Git diff in the expanded window; use the expand/collapse control to switch between compact (540×480) and detailed (1170×700) layouts.
- A worktree refresh also reloads the selected diff when line counts stay the same. File previews use literal paths, so Git wildcard characters in filenames do not select neighbouring files.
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
- A signed, notarized release and verified update and rollback through the separate MapleBar Sparkle feed. See [MapleBar updates](MAPLEBAR_UPDATES.md).

## Verification
The new parser has unit tests for staged/unstaged/untracked paths, filenames containing spaces, unborn Git branches and rejected path escapes. macOS UI build/tests must pass before merging this preview into `main`.
