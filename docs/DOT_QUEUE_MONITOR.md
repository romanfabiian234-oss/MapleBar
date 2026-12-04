# Dot activity in MapleBar

Choose **Dots** in the merged provider switcher for a compact dashboard in the
style of Codex. For setup and the full task details choose **Dot activity…**
next to **Agent Monitor…**. The local agent monitor remains unchanged.
Dots quota and cost are not inferred from Codex, and the progress bar counts
completed queue tasks, not tokens or allowance. Enter a GitHub `owner/repository`, branch
and JSON path. For an hourly schedule you may also set a minute and paste
the ChatGPT scheduled-task link. The minute is an estimate, not scheduler telemetry;
the schedule link is the authoritative view of the scheduler. This panel observes
only the configured project queue, not all Dot conversations or background jobs.

MapleBar reads the private queue through a locally installed, signed-in `gh`
(the system or Homebrew path), using a GET with a timeout and no prompts. It
does not store tokens, upload logs, start tasks, or change the schedule.
Refreshes happen while the panel is open; on read failure a previous result is
clearly marked stale. A live reservation says a task was claimed, not that a
local process was observed. A queue may be active on an hourly schedule and
still have no work, and the panel shows those separately.
