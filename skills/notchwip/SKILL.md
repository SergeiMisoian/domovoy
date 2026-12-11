---
name: notchwip
description: Inspect and control the Notchwip notch companion with `bb notchwip`. Use when the notch shows nothing, wrong or stale threads; when its native helper is down, crashing or failed to build; or to read what the notch currently shows.
---

# Notchwip (notch companion)

The plugin keeps a live model of bb threads and serves it to a native macOS helper app that
draws the notch. `bb notchwip` reads that state and controls the helper. Every command returns
at once; nothing here blocks on a build.

## Commands

| Command | Use it to |
| --- | --- |
| `bb notchwip status [--json]` | See the helper (pid, build hash, restarts, last exit, last error, build log path), bridge connections and last pong, the thread model (threads, shown, requests, realtime live, last sweep). |
| `bb notchwip snapshot [--json] [--limit N]` | Read exactly what the notch shows: threads in attention order (needs › error › done › running › queued › idle) grouped by family, plus pending requests. `--json` prints the Snapshot the helper receives. |
| `bb notchwip doctor` | Check bb version, plugin token, Swift toolchain, native sources and build, helper process, bridge, and the notch screens reported by the helper's offscreen `--selftest`. Exit 1 when a check fails. |
| `bb notchwip restart` | Bounce the helper; it rebuilds only if its sources changed. |
| `bb notchwip rebuild` | Force a fresh Swift compile, then restart. Follow with `status` until the phase is `running`. |

## Procedure: the notch looks wrong

1. Run `bb notchwip status`. If the helper phase is `error`, read `last error` and the build log
   path; if it is `disabled`, the user turned the setting `helperEnabled` off; leave it off unless
   the user asks.
2. Run `bb notchwip doctor` and fix the first `FAIL` line. A missing toolchain needs
   `xcode-select --install` by the user.
3. Compare `bb notchwip snapshot` with what the user sees. A thread missing from the snapshot is
   filtered on purpose: archived, hidden, or idle and read for longer than the `idleWindowHours`
   setting (pinned threads always show).
4. After a source change or a fixed toolchain, run `bb notchwip rebuild`, then `status`.
5. Report what you found and changed, citing the status/doctor lines.

## Rules

- Change behaviour through settings: `bb plugin config notchwip set <key> <value>` (keys: `helperEnabled`,
  `language`, `appearance`, `display`, `showCompanion`, `hoverToOpen`, `openDoneOnHover`, `hotkey`,
  `maxRows`, `sounds`, `volume`, `quietHoursEnabled`, `quietHoursFrom`, `quietHoursTo`, `idleWindowHours`).
- Answer, approve, stop or open threads with bb's own commands (`bb thread …`); this CLI only observes
  and controls the helper.
- Keep the plugin token out of output and messages; `doctor` reports only whether it is readable.
