# Handoff — «Домовой» (Domovoy), paused 2026-12-11 ~18:45 (+04)

> **Engineering archive.** This file describes the initial development cycle. See [the documentation index](README.md) for current instructions.

Paused at the user's request (Claude usage limit reached). Resume from here.

## Goal
A brand-new bb notch companion («чёлка») replacing the third-party `island` plugin
(github.com/nikushiks/bb-plugin-island — never copy its code/assets/look). bb plugin (TypeScript server) +
native Swift helper (AppKit/SwiftUI). Full version per `docs/SPEC.md` (P0-01…P0-32), then install into the
user's bb from this local path and disable `island` (reversible: `bb plugin enable island`).
Later (not now): voice agent with wake word «Домовой» (SPEC §10.16 seam only).

## State
| Item | Status |
|---|---|
| Research (SDK map, island teardown, notch landscape) | done — `docs/research/` |
| 3 concepts → 2 judges → final spec | done — `docs/SPEC.md`, `docs/final-mockup.html`, concepts in `docs/research/concepts/` |
| Foundation (v0 thread contract): TS server + Swift core | done, committed on `main` (`5a7c66f`), 100 node tests + 313 Swift selftest checks were green |
| Rename notchwip → domovoy + docs | done on `main` (`9fed721`) |
| WP-0 lead (contract `domovoy.v1`, fixtures, seams, folder layout, tokens) | **interrupted mid-way**, saved on branch `wp0-lead` (`d33a706`). Has `src/contract/v1.ts` (723 lines), `src/contract/seams.ts`, fixtures, `docs/DECISIONS.md`, files moved into the new layout (old Swift parked in `native/Legacy/`). Build/tests were NOT re-verified after the interruption. |
| WP-1…WP-7 | not started |
| Live install / Slice 0 spikes / acceptance | not started |

Nothing was installed, enabled or reloaded in bb. The old `island` is still running untouched.

## How to resume
1. `cd /Users/work/.agents/plugins/bb-plugin-domovoy && git checkout wp0-lead`.
2. Re-run the implementation workflow script (saved by Claude Code):
   `/Users/work/.claude/projects/-Users-work--bb-plugins-environment-personal-workspace-host-data-workspaces-thr-nun4km6u3q/e13453aa-93ae-4ca4-894f-be2fbdb0090c/workflows/scripts/domovoy-implement-wf_7f3d81d6-341.js`
   Its WP-0 prompt must be told to CONTINUE from the `wp0-lead` working tree (read `docs/DECISIONS.md` first), finish items
   3–9 and meet the exit criteria (tsc, npm test, `bb plugin build`, `native/build.sh`, `--selftest`, `--render`). Then the 7
   parallel packages start automatically.
3. After the workflow: integrator live session — install from this path, disable `island`, run Slice 0 spikes (SPEC §11.1),
   walk `docs/ACCEPTANCE.md`, fix, adversarial review, final report to the user.

## Unrelated leftovers
- `/Users/work/Projects/newapp` — abandoned standalone-IDE scaffold from an earlier misunderstanding (not installed). Its
  `resources/helpers/dictation.swift` (on-device RU dictation) may be reused for the voice phase.
- Research for that IDE: `/Users/work/.bb/thread-storage/thr_nun4km6u3q/research/` (bb-inventory.md, landscape.md, protocol guides).

## Update 2026-12-11 ~22:30 — sequential mode
WP-0 had in fact FINISHED before the first pause (report: docs/WP0-REPORT.md; base verified green: tsc 0, 113/113 tests,
Swift build OK, selftest 418 PASS). Packages now run ONE AT A TIME (user's request, to save limits), each committing its own
paths on branch `wp0-lead` when the whole build is green. Order: WP-1 → WP-2 → WP-4 → WP-3 → WP-5 → WP-6 → WP-7.
Workflow script: workflows/scripts/domovoy-sequential-wf_6ba62106-664.js (run id wf_6ba62106-664; resume with resumeFromRunId —
finished packages are cached). Partial edits of the interrupted parallel run are backed up on branch `wip-parallel-2`.
To see progress: `git log --oneline wp0-lead`.

## Update 2026-12-11 — paused again (Claude Code limit)
Done and committed on `wp0-lead` (build green at each commit):
- WP-1 plugin-model — e0e3a62, 0e275f7
- WP-2 plugin-server — 3a2851b, 42b98f0
Interrupted: WP-4 native-client+models — partial, unverified work saved on branch `wip-wp4` (20 files; Store, BridgeClient,
IntentBus, AudioService/Cues, Strings/Plural/NowText, selftests). Not started: WP-3, WP-5, WP-6, WP-7.

To resume (one step): re-run the sequential workflow with
`resumeFromRunId: "wf_6ba62106-664"` (script workflows/scripts/domovoy-sequential-wf_6ba62106-664.js). WP-1 and WP-2 return
from cache; WP-4 restarts — add to its prompt: "your partial work is on branch wip-wp4: `git diff wp0-lead wip-wp4` — reuse it".
