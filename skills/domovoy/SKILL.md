---
name: domovoy
description: Inspect and control «Домовой» (Domovoy), the bb notch companion, with `bb domovoy`. Use when the notch shows nothing, wrong or stale threads; when its native helper is down, crashing or failed to build; to read which agent requests are waiting for the user; or to set Тишина (quiet) or Режим показа (presenting).
---

# «Домовой» (Domovoy) — notch companion

The plugin keeps a live model of bb threads (families, requests, ears) and serves it on contract `domovoy.v1` to a
native macOS helper, `Domovoy.app`, that draws in the notch. `bb domovoy` reads that state and controls the helper.
Every command returns at once; nothing here blocks on a build.

## Commands

| Command | Use it to |
| --- | --- |
| `bb domovoy status [--json]` | See the helper (pid, build hash, restarts, last exit, last error, build log), the contract, bridge connections, the hotkey registration, the notch geometry the helper reported, model counters (events/s, detail reads/s, patches/s) and quiet / presenting state. |
| `bb domovoy snapshot [--json] [--limit N]` | Read exactly what the helper sees: the ears, pending requests (oldest first, with the breadcrumb of hoisted child requests and danger flags) and ranked families. `--json` prints the `Snapshot` the helper receives. |
| `bb domovoy doctor` | Check bb, plugin token, Swift toolchain, native sources and build, helper process, bridge, contract and the helper's offscreen `--selftest`. Exit 1 when a check fails. Recommends only; changes nothing. |
| `bb domovoy quiet 1h\|morning\|off` | Тишина: no sounds, nods, alerts or toasts; the ears keep updating. |
| `bb domovoy present on\|off` | Режим показа: thread texts in the notch are hidden. |
| `bb domovoy restart` | Bounce the helper; it rebuilds only if its sources changed. |
| `bb domovoy rebuild` | Force a fresh Swift compile, then restart. Follow with `status` until the phase is `running`. |

## Procedure: the notch looks wrong

1. Run `bb domovoy status`. If the helper phase is `error`, read `last error` and the build log path; if it is
   `disabled`, the user turned the setting `enabled` off — leave it off unless the user asks.
2. Run `bb domovoy doctor` and fix the first `FAIL` line. A missing toolchain needs `xcode-select --install` by the
   user.
3. Compare `bb domovoy snapshot` with what the user sees. Archived and hidden (workflow worker) threads never show;
   children appear inside their family's row, and their requests are hoisted to the request list.
4. After a source change or a fixed toolchain, run `bb domovoy rebuild`, then `status`.
5. Report what you found and changed, citing the status / doctor lines.

## Rules

- Change behaviour through settings: `bb plugin config domovoy set <key> <value>` (keys: `enabled`, `language`,
  `hotkey`, `showWork`, `signals`, `children`, `sound`, `volume`, `doneDecayMin`, `stallMinutes`, `meters`,
  `debugLog`). The hotkey must include ctrl or cmd; `ctrl+space`, `ctrl+option+space` and `option+space` are refused.
- Answer, approve, stop or open threads with bb's own commands (`bb thread …`); this CLI only observes and controls
  the helper. Never approve a request on the user's behalf.
- Never install, enable, disable or reload this or any other plugin, and never change bb settings, unless the user
  asks for exactly that.
- Keep the plugin token out of output and messages; `doctor` reports only whether it is readable.
