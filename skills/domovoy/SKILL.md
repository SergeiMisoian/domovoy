---
name: domovoy
description: Inspect and control «Домовой» (Domovoy), the bb notch companion, with `bb domovoy`. Use for first installation and display fit on a new Mac, stale or missing threads, helper failures, pending requests, quiet or presenting mode, and demo scenarios.
---

# «Домовой» (Domovoy) — notch companion

The plugin keeps a live model of bb threads (families, requests, ears) and serves it on contract `domovoy.v1` to a
native macOS helper, `Domovoy.app`, that draws in the notch. `bb domovoy` reads that state and controls the helper.
Every command answers within 2 s; nothing here waits for a build.

## First installation or a different Mac

Follow `docs/INSTALL.md` in the Domovoy source folder. For an existing installation, find its `rootDir` via
`bb plugin list --json`. If that version predates `check:mac`, use a current checkout for both checks and leave the
installed source in place. Run `npm run check:mac` on the Mac hosting BB, then
`npm run check:mac -- --verify` after the helper connects. AppKit measures the active display. Keep the automatic
layout and report the actual mode, scale and camera reservation. Ask the owner to check the physical fit.
Neither measurement needs a screenshot. Only install when the user has requested installation.

## Commands

| Command | Use it to |
| --- | --- |
| `bb domovoy status [--json]` | See the helper (phase, pid, uptime, build hash, restarts, last exit with its last stderr lines, last error, build log), the contract, bridge connections, the hotkey registration, the notch geometry the helper reported, load counters (events/s, detail reads/s, patches/s, wire patches/s), meters and quiet / presenting state. `--json` for scripts and load checks. |
| `bb domovoy snapshot [--json] [--limit 1..60]` | Read exactly what the helper sees: the ears, pending requests (oldest first, with request ids, breadcrumbs of hoisted child requests and danger flags) and ranked families. `--json` prints the `Snapshot` the helper receives. |
| `bb domovoy doctor` | Check Command Line Tools and Swift, the build and its log, the helper process, contract, socket, hotkey registration, notch geometry, provider-usage-local, bb events, and whether island or bb banners also notify. Exit 1 when a check fails. It only recommends. |
| `bb domovoy logs [-n 200] [--build]` | The last helper lines (`[domovoy:helper] …`) from bb's plugin log, or the newest build log. The full plugin log is `bb plugin logs domovoy`. |
| `bb domovoy quiet 1h\|morning\|off` | Тишина: no sounds, nods, alerts or toasts; the ears keep updating; «morning» is 09:00. |
| `bb domovoy present on\|off` | Режим показа: thread texts in the notch are hidden and cues are muted. |
| `bb domovoy restart` | Respawn the helper (it rebuilds only if its sources changed). |
| `bb domovoy rebuild` | Force a fresh Swift compile, then restart; prints the build log path. Follow with `status`. |
| `bb domovoy demo <scenario>\|off` | QA only: the helper shows a scripted scenario (`fan-out-6`, `fanout-24`, `question`, `approval-danger`, `plan`, `failure`, `toast-batch`, `away`) on a fake bb; real threads are never touched. `off` returns to real data. A build without the scenarios answers «Демо-сценарии не подключены в этой сборке». |

## Procedure: the notch looks wrong

1. Run `bb domovoy status`. If the helper phase is `error`, read `last error`, the last stderr lines and the build log
   path (`bb domovoy logs --build`). If it is `disabled`, the user turned the setting off — leave it unless asked.
   `stopped` (the helper exited normally) and `error` after exit 64 / 73 do not restart by themselves:
   `bb domovoy restart` starts the helper again.
2. Run `bb domovoy doctor` and address the first `FAIL` line. A missing toolchain needs `xcode-select --install` by
   the user. A hotkey line in Russian means another app holds the chord; suggest another one in the settings.
3. Compare `bb domovoy snapshot` with what the user sees. Archived and hidden (workflow worker) threads never show;
   children appear inside their family's row and their requests are hoisted to the request list.
4. After a source change or a fixed toolchain, run `bb domovoy rebuild`, then `status` until the phase is `running`.
5. Report what you found and changed, quoting the status / doctor lines.

## Rules

- Change behaviour through settings: `bb plugin config domovoy set <key> <value>` (keys: `enabled`, `language`,
  `hotkey`, `showWork`, `signals`, `children`, `sound`, `volume`, `doneDecayMin`, `stallMinutes`, `meters`,
  `debugLog`). The hotkey must include ctrl or cmd; `ctrl+space`, `ctrl+option+space` and `option+space` are refused.
- Answer, approve, stop or open threads with bb's own commands (`bb thread …`); this CLI observes and controls the
  helper. Never approve a request on the user's behalf.
- Never install, enable, disable or reload this or any other plugin, and never change bb settings, unless the user
  asks for exactly that. `doctor` recommendations about island or bb banners are for the user to act on.
- Keep the plugin token out of output and messages; `doctor` reports only whether it is readable.
