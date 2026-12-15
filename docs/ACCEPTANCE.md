# Verification and evidence

[Development](DEVELOPMENT.md) · [Check the fit on your Mac](INSTALL.md) · [Original criteria in §11](SPEC.md)

The automated checks use synthetic threads. They can verify layout calculations, rendered frames and how the plugin responds to events. A physical display check and an owner’s acceptance are separate steps.

## Repeat the offline checks

On macOS, install the [development dependencies](DEVELOPMENT.md) and run `scripts/acceptance.sh` from the repository root. It checks types, tests, both builds, native behavior, contract compatibility, recorded scenarios and the P0-14 batching regression. Each command should exit with code 0. Look in `.build/acceptance/` for local reports.

| Run separately | What it checks |
| --- | --- |
| `scripts/contract-roundtrip.sh` | Match fixtures and the manifest on disk. Decode and encode the payloads in Swift, then validate helper commands with Zod. |
| `scripts/demo-record.sh day fan-out-6 toast-batch` | Save snapshots, message history and a manifest into a fresh directory. Swift checks the index, frame count and contents. Omit the names for the full set. |
| `node --experimental-strip-types --no-warnings scripts/check-batch.ts` | Verify the transition to zero active families. |
| `.build/Domovoy.app/Contents/MacOS/Domovoy --selftest --json .build/acceptance/swift.json` | Save the native report after building the helper and creating the output directory. |

[The acceptance runner](../test/e2e/acceptance.test.ts) executes the cases in one process, in order. A reference like E/load means `test/e2e/load.cases.ts` and the report `e2e/load.json` under the results directory. The loopback case uses a real socket on 127.0.0.1 with a simulated WebSocket host. Other cases use a simulated SDK and a virtual clock.

## On a Mac

1. Check `bb domovoy status --json` and `bb domovoy doctor`. Wait for the connection. Check the selected display and compare the strip with the physical camera cutout.
2. For tests that answer questions, approve requests or change threads, switch to a demo scenario. Check the scenario name, new helper PID and bridge connection before interacting. Keep real requests out of the test.
3. Finish with `bb domovoy demo off` and check `bb domovoy doctor` again. Keep tokens, headers, private thread content and other windows out of reports.

For S0.4, `bb plugin token domovoy | node scripts/live-bridge.mjs --probe` passes the token through standard input. The optional `--reload` mode restarts the plugin. It measures the new snapshot, exit of the old process and handshake of the replacement. A custom port goes last.

If the helper is visible to the capture system, `scripts/live-shots.sh alert 0.3` captures the upper center after a short delay. Use `node scripts/measure-band.mjs "$png" --scale 2 --max 222 --json` with the scale and width for the test display. Those numbers describe one Mac. A transparent frame cannot establish physical fit. Use [offscreen rendering](DEVELOPMENT.md) to inspect the design separately.

## Historical results · December 12, 2026

The following observations describe the original P0 run. Use fresh reports for the current version. The [original dated record](https://github.com/SergeiMisoian/domovoy/blob/cc403cad9e8f5eba7e289ddeb59e39dcfaae0e74/docs/ACCEPTANCE.md) retains the log names and full observations.

### Offline runs

- **Initial build.** Type checking, 344 npm tests and the BB build passed. Swift compiled 83 files with optimization and warnings as errors. The native suite passed 1,291 checks in 36 sections. Contract tests passed 93 Swift and 7 Node checks. The decoder passed 399 checks in 46 sections across 248 frames from 15 scenarios.
- **Payload size.** The largest snapshot was 18,230 bytes. The median patch for `day` was 2,121 bytes. The largest patch across all scenarios was 16,709 bytes. The 4 KB budget described a typical patch.
- **Load and limits.** E/load made 1,800 reads in 600 simulated seconds, peaking at six per second. Sweeps occurred at 0, 300 and 600 seconds. E/meters showed no line at 84%, amber at 85% and 94%, then coral at 95%. E/cli rebuild took 1 ms after moving hashing out of the handler. Earlier measurements on a busy machine were 1,039 and 1,117 ms.
- **[Baron](BARON.md) at `81d7b99`.** All 344 npm tests passed with fixture checking, along with type checking and the BB build. Swift compiled 87 files without warnings. The native suite passed 1,863 checks in 42 sections, including 483 for Baron. Contract and recorded scenario totals matched the previous run. P0-14 produced one notification for three results.
- **Baron visuals.** The run generated 182 PNGs for `thisMac`, `mbp14` and `external`. Review covered the poses, request and response, simultaneous result, disconnection, reduced motion and hover highlight. A 166 × 29 pt notch with 28 pt sides produced a 222 pt width. Reviewers inspected motion frame by frame. Input and accessibility checks were automated. This revision had no live installation test.

### Live scope

BB 0.52.0 ran locally with the previous companion disabled. Live observation covered subscriptions, limits and counts. Action tests used the installed panel with an isolated test SDK, CGEvent hardware key codes and macOS Accessibility (AX). Changing the data source restarted the helper.

On this machine the helper and a control window with `sharingType = .none` were absent from the capture. Rendered PNGs show the simulated layout. AX can establish labels and focus. Sound evidence came from events and tests. Local live logs went to `.build/acceptance/live/`.

### Slice 0

| ID | Observed | Remaining limits |
| --- | --- | --- |
| S0.1 | 38 subscription changes over 60.3 seconds | One active thread. The five to ten thread target remains open. |
| S0.2 | Physical keys worked with Russian and Georgian layouts. Finder retained focus. | Paste and cursor restoration after reopening needed follow-up. |
| S0.3 | AXPress brought BB forward from Finder in 10 of 10 trials, taking 23–28 ms within a 400 ms budget. | Opening the target thread used the test host. |
| S0.4 | Missing token returned 401. Reload closed the socket with 1012. A new snapshot took 64–278 ms and the helper took 378–1,128 ms. | Times describe that Mac. |
| S0.5 | Layer 25 contained 12 objects. | Screen recording access was already granted. Behavior without access was unverified. |
| S0.6 | Deny followed by send in auto mode queued the comment in simulated Codex and Claude plans. | No real messages went out. |
| S0.7 | Four geometry renders were inspected. | Physical corner radii and the nod still needed a visual check. |

### P0 checks

| ID | Evidence and limits |
| --- | --- |
| P0-01 | Dormant for 60 seconds with monitors off, the helper used 0.005% CPU and 42.7 MiB. An earlier 0.748% and 59.1 MiB sample remained unexplained. |
| P0-02 | Six AX samples showed stable counters during the 24-child scenario. |
| P0-03 | Rendered widths at the menu band were 222.5, 221 and 221 pt with a 166 × 29 pt notch, 30 pt menu bar and 28 pt sides. The physical gap remained unverified. |
| P0-04 | The shortcut and key 1 resolved a request once while Finder retained focus. Actual sound remained unverified. |
| P0-05 | Return did not grant permission on either Russian or Georgian layouts. |
| P0-06 | A short Y press had no effect on a dangerous approval. A 720 ms hold resolved it once. N denied the next request. |
| P0-07 | A simulated plan accepted one approval and a denial with revision. |
| P0-08 | A timeout kept the request pending. |
| P0-09 | Six children occupied one family. A grandchild request kept its breadcrumb. |
| P0-10 | The 24-child scenario had ten active children. Duplicate suppression was checked offline. |
| P0-11 | Hovering in the test host left read state unchanged. |
| P0-12 | O brought BB forward in 21 ms. Command-click on a child remained unverified. |
| P0-13 | E/now showed a nine-minute stall on the virtual clock. |
| P0-14 | Three results produced one toast within the 20-second window. |
| P0-15 | The 1.2-second read delay was tested on the virtual clock. |
| P0-16 | Three minutes away produced one digest with two requests and three results. A physical screen lock was untested. |
| P0-17 | Quiet mode showed the deadline and count. Resuming produced a single digest. The morning deadline was checked in the CLI. |
| P0-18 | Presentation mode concealed commands, titles and paths in AX. |
| P0-19 | Mark read and undo affected three results. Tests covered undo windows of eight seconds for archive, two for a reply and 1.5 for an answer. |
| P0-20 | One Command + period showed a prompt. A subsequent double press stopped the thread once. |
| P0-21 | Tests covered English and Russian copy, sizing and contrast. The English sample contained some Russian thread data. |
| P0-22 | The log path returned in 278 ms. An optimized build took 53.754 seconds. All 1,392 CLI calls completed without error. |
| P0-23 | The live handshake used `domovoy.v1`. An incompatible contract exited with code 65 in isolation. |
| P0-24 | E/load produced the load figures above. Only one real thread was active. |
| P0-25 | Control + Option + K worked over Finder. A simulated doctor check covered a conflicting shortcut. |
| P0-26 | A reload returned the new snapshot in 174 ms and the new helper in 786 ms. Tests covered a five-second disconnection. |
| P0-27 | E/meters covered the 85% and 95% thresholds and a missing plugin. AX showed sample limits. Both providers appeared in the main snapshot. |
| P0-28 | CLI and model counts agreed on 319 live threads, including 110 older than 14 days. Reports excluded thread contents. |
| P0-29 | AX exposed spoken labels and counts. VoiceOver and system motion and contrast settings were untested on the device. |
| P0-30 | Offscreen previews covered capsule, peek, panel and card. No physical external display was tested. |
| P0-31 | The old process disappeared in 170 ms on reload. Standard input closed. A separate process tested parent loss. The live daemon kept running. |
| P0-32 | A competing answer in simulated BB closed the card without a duplicate resolution. A test covered the already-resolved notice. |

At the end of the run, demo mode was off and the doctor reported one helper and one connection using `domovoy.v1`. BB notification preferences were unchanged, so duplicate notifications remained possible. Owner acceptance was still outstanding.
