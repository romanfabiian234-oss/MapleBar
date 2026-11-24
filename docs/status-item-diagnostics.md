---
summary: "Opt-in startup traces for missing Tahoe menu bar items."
read_when:
  - Investigating missing status items or Control Center hosting
  - Preparing a diagnostic build for issue 3377
---

# Status-item startup diagnostics

Launch with `CODEXBAR_STATUS_ITEM_DIAGNOSTICS=1` to write newline-delimited JSON to stdout, capped at 128 records per process. Logging defaults off. Tracing adds no UI, permission requests, or recovery behavior, reads no credentials, and captures no pixels. Normal startup still includes configured provider refreshes.

Stages: `will-finish-launching`, `did-finish-launching`, `created` (zero width), `named`, `sized`, `rendered`, `startup-check` (about two seconds), and `settled` (about 15 seconds). A startup recreation adds `startup-recovery-check` immediately after rendering the replacement. Both check stages include `context.startupAge` (seconds since scheduling) and `context.recoveryEligible` (the actual recovery decision). Later creation/recovery can add records within the cap. Timestamps use system uptime.

Records include autosave identity, visibility, length, main-thread/running state, activation policy (`0` regular, `1` accessory, `2` prohibited), AppKit button/window numbers and frames, and screen frames. Rendered/check/settled records add expected visibility and the `VisibleCC` default. Recognized empty SwiftUI Settings windows include number, geometry, and visibility, without titles; size alone does not identify a window.

`menuBarHosts` contains the layer-25 window count, sorted window numbers, counts by owner, unnamed count, and autosave-name candidates (number, owner, Quartz bounds, onscreen state). It includes Control Center/Control Centre and MenuBarAgent, which hosts status items on macOS 27. Older captures called this field `controlCenter` and excluded MenuBarAgent; a zero count in those captures does not establish a macOS 27 hosting failure. It excludes other apps' window titles and provider/account content. `windowQuerySucceeded=false` means the query failed, not zero windows.

A named match is only a **candidate**: names can collide or be redacted, and AppKit/Quartz coordinates differ. Do not infer hosting/rendered pixels from a match or trigger recovery from an empty match. Compare the full host window-number set and owner counts before creation and after settling, plus AppKit and candidate Quartz geometry. AppKit/WindowServer queries can perturb timing-sensitive failures; report if tracing changes the symptom.

For a missing AppKit window, check the startup age and recovery decision, then compare the replacement's immediate
`startup-recovery-check` with the later `settled` sample. Eligibility is not proof that the replacement was hosted or
rendered. The existing recovery check uses button width and window presence, not window height; preserve zero-height
frames in reports and compare them with a healthy item on the same OS before attributing them to a failed host.

## Reporter capture

Use the exact MapleBar build being investigated. For a production-identity issue, the separate debug
identity is a control only. Do not reset preferences, move group containers or use the upstream CodexBar identity.

Quit the diagnostic app's existing instance normally before launching the same bundle, so duplicate instances
do not compete for its autosave name. Launch through LaunchServices (adjust the app path):

```sh
umask 077
open -a /path/to/MapleBar.app \
  --env CODEXBAR_STATUS_ITEM_DIAGNOSTICS=1 \
  --stdout "$HOME/Desktop/maplebar-status-items.jsonl"
```

Record whether the icon appeared after startup settled, whether Bartender was running, and whether the
allow-list toggle remained on. Quit the diagnostic app normally. Inspect the JSON before sharing it with
the build commit and observed symptom. Do not attach unrelated application logs.

## Maintainer build recipe

For an isolated control build, use the existing `./START.command` preview procedure. To collect startup
diagnostics, quit that preview normally and use the capture command above with its exact bundle path.
The debug identity `com.romanfabiian.maplebar.debug` cannot establish a production-identity fix.

For a production comparison, use the independent MapleBar packaging and validation procedure in
[MapleBar updates](MAPLEBAR_UPDATES.md). Never modify the installed CodexBar bundle, copy its
entitlements into MapleBar, or attempt to sign with the upstream maintainer's certificate.
Building and tracing alone do not establish a fix.
