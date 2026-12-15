# Work packages (remaining)

> **Engineering archive.** This file describes the initial development cycle. See [the documentation index](README.md) for current instructions.

## Common rules for every package

PROJECT: «Домовой» (Domovoy) — a native macOS notch companion for the agentic IDE bb (/Applications/bb.app 0.52, plugin SDK @get-bb/plugin-sdk 0.6.255),
built as a bb plugin: TypeScript server (bb plugin SDK) + a native Swift helper app (AppKit + SwiftUI, flat `xcrun swiftc` build of native/Sources/**, no SwiftPM)
drawing the notch UI and talking to the server over an authenticated localhost HTTP + WebSocket bridge. It replaces the third-party "island" plugin (never copy its code/look).
Repo: /Users/work/.agents/plugins/bb-plugin-domovoy, git branch wp0-lead (stay on it). Plugin id domovoy, CLI `bb domovoy`, helper Domovoy.app, bundle id local.domovoy.helper.
AUTHORITATIVE SPEC: /Users/work/.agents/plugins/bb-plugin-domovoy/docs/SPEC.md (§0–2 fully, then every section your package touches; §10 architecture, §11.2 ownership, §8 copy, §7 visual system,
P0-01…P0-32 acceptance). Base already done by WP-0 (lead): read /Users/work/.agents/plugins/bb-plugin-domovoy/docs/WP0-REPORT.md and /Users/work/.agents/plugins/bb-plugin-domovoy/docs/DECISIONS.md first, then the seams in your folders
(`// SEAM: owned by WP-x`). Contract: src/contract/v1.ts (zod, single source of truth) + native/Sources/Model/Contract.swift; fixtures in src/contract/fixtures/.
Visual reference: /Users/work/.agents/plugins/bb-plugin-domovoy/docs/final-mockup.html (render: `/Users/work/Projects/newapp/node_modules/.bin/electron /tmp/render-html/main.cjs <html> <out.png> 1512 982`).
Research: /Users/work/.agents/plugins/bb-plugin-domovoy/docs/research/{sdk.md (VERIFIED SDK map), island-study.md, landscape.md, cheatsheet.swift}.
PACKAGES RUN ONE AT A TIME in this order: WP-1 plugin-model → WP-2 plugin-server → WP-4 native-client+models → WP-3 native-window-shell → WP-5 views-compact →
WP-6 views-deck+cards → WP-7 tests/QA. Earlier packages are already committed on this branch (see `git log`); later ones still have WP-0 seam stubs — code against
the seams, never implement another package's files (if a seam is genuinely missing something, make the smallest additive change and say so).
PARTIAL WORK from an interrupted parallel run is preserved on branch `wip-parallel-2` (~10 min per package; may be incomplete or broken). Look at it for YOUR folders
with `git diff wp0-lead wip-parallel-2 -- <your paths>` and reuse what is good; never merge that branch wholesale.
HARD RULES: never install/enable/disable/reload bb plugins or change bb settings; never launch the helper in live/interactive mode (only --selftest, --render, tests);
never touch other plugins; no new npm dependencies without saying why. Russian UI copy exactly per SPEC §8.
DEFINITION OF DONE for your package — ALL must hold before you finish:
  (1) `npx tsc --noEmit` clean; (2) `npm test` all green; (3) `bb plugin build` OK; (4) `native/build.sh` OK (no new warnings);
  (5) `.build/Domovoy.app/Contents/MacOS/Domovoy --selftest` PASS; (6) for UI work: `--render` PNGs inspected with the Read tool;
  (7) COMMIT your work: `git add <only your owned paths> && git commit -m "<WP-n>: <summary>" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"`.
  If the session is running long, commit a green intermediate state first, then continue and commit again — never leave valuable work uncommitted.
FINAL ANSWER: concise report — commits made, what works and how verified (numbers), deviations from SPEC and why, seam changes, open issues for later packages.



## WP-1 plugin-model
Owned paths: src/model/**, src/detail/**, test/model/**, test/detail/**

Implement SPEC §6 (classification, families, ranking, lanes, row data,
«Сейчас» deterministic one-liners §6.4 incl. MCP service + toolVerb + outbound ↗, waits/stalls §6.5, family ladder/roll-up/expansion/hoisting/announcements §6.6, request
normalisation + danger detection §6.7/§5.5, Итог extraction §6.8, hygiene §6.10), §4.17 transient rules (server-owned: nod/alert gating, 1.2 s read-cancel window, done settle
2.5 s + all descendants settled, batch completions within 20 s, children silent, failure rules, digest on presence away→back, quiet/presenting), §10.3–10.5 (sweep/subscribe/events
with the fallback when subscribe is unavailable, detail-read budget ≤ 8/s and ≤ 2 concurrent, viewport-driven reads, never timeline/headState in hot paths), and the interfaces
WP-2 consumes: Model.snapshot(), Model.onPatch (rev-numbered, coalesced ≤ 4 Hz), Model.onTransient, Model.setViewport, Model.setPresence, quiet/presenting/pinned state.
Pure functions with exhaustive node tests (classification ladder, quiet completion, 24-child fan-out → 1 row, hoisting with breadcrumb, Сейчас strings RU/EN, stall thresholds,
transient timing with a fake clock, budget limits).


## WP-2 plugin-server
Owned paths: server.ts, src/bridge/**, src/actions/**, src/usage/**, src/helper/**, src/cli.ts, skills/**, assets/**, PLUGIN_OVERVIEW.md, README.md, test/server/**

Implement:
settings SPEC §9.1 (12 keys, bb.settings.define, RU labels, hotkey validation rejecting reserved chords with the Russian message); routes + WS per §10.6 (GET /v1/snapshot,
WS /v1/stream: hello handshake + contract check + bye, snapshot, patches ≤ 4 Hz with rev, transients, client messages viewport/presence/resync/log/ping; GET /v1/health);
POST /v1/intent → SDK per §5.4/§10.7 with zod validation, re-reading the stored interaction, already_resolved/expired, deny-with-reason / revise-plan = deny + send, reply modes,
stop (family), retry, markRead/archive with an 8 s undo ledger and inverse actions, quiet/presenting/pin; usage meters §6.9 via provider-usage-local (force:false only; hidden when
absent); helper build/sign/launch/supervise §10.9 (async build with saved log, Command Line Tools preflight → needsConfiguration in Russian, scratch cleanup, cache by recursive
source hash, handshake with contract "domovoy.v1", exit codes 64/65/77, pid/lock, backoff, clean stop ≤ 5 s); CLI §10.10 (no handler blocks > 2 s); skills/domovoy/SKILL.md.
Wire WP-1's Model. Tests: auth, intents against a fake SDK, undo ledger, CLI timing, supervisor with a shell child and a trivial Swift file.


## WP-4 native-client+models
Owned paths: native/Sources/Model/** (except Contract.swift), native/Sources/Audio/**, native/Sources/Strings/**, native/Sources/Voice/**

Implement:
the Store (observable snapshot + patch application with rev-gap → resync, transient queue, derived selectors the views need, viewport reporting debounced 200 ms, presence
reporting), BridgeClient for v1 (WS /v1/stream with hello, reconnect immediately then backoff, 1012/1005 handling, 401 → exit 77, contract mismatch → exit 65, POST /v1/intent,
GET /v1/snapshot fallback, stale state after 5 s down), IntentBus (holds: reply 2 s, one-press answer 1.5 s with «Отправляется… ⌘Z», undo tokens 8 s, flash messages, safety rules),
AudioService (engine started only to play; 3 original synthesised cues Тук-тук/Готово/Сбой per §7.8; rate limits; quiet/lock/bb-frontmost suppression), Strings (EVERY key of
SPEC §8 in RU and EN; ICU-lite plural/select, correct Russian plurals for 0/1/2/5/11/12/21/22/25/111; no uppercase Cyrillic), Voice seam protocols only (§10.16). Port anything
useful from native/Legacy/ for your areas and delete the legacy files you replaced. Add selftest checks.


## WP-3 native-window-shell
Owned paths: native/Sources/App/**, native/Sources/Shell/**

Implement SPEC §3 (runtime geometry inputs, one animatable NotchShape for
ears/neck/panel silhouettes with the neck rule and bandWidth, presentation sizes, windows: Stage + HotZone, rim/shadow), §4.16 Presenter state machine with transient queue and
timers, §4.10 capsule/multi-display, §4.11 fullscreen P0 behaviour, §4.13 lock/sleep/wake observers → presence, §5.1–5.3 input: mouse router (dwell 150 ms, ignore > 1000 pt/s,
grace 350 ms, outside click), Carbon hotkey ⌃⌥K with clash report, KeyRouter by physical key codes (Russian/Georgian layouts), focus rules (panel becomes key without activating
other apps; focus returns), bb activation (yieldActivation + activate, openApplication fallback), Reduce Motion plumbing; App entry modes (normal handshake, --selftest hook,
--render <fixture> <outdir> rendering EVERY presentation offscreen at 2x on a menu-bar-like background with the real notch silhouette, for this Mac's geometry and 3 others).
Port from native/Legacy/ and delete replaced legacy files. Geometry/shape/presenter checks into selftest.


## WP-5 views-compact
Owned paths: native/Sources/Views/Compact/**

Implement with SwiftUI using Design/Tokens.swift and Strings: Ears (all left/right variants + modifiers +
fuel line §4.2/§6.9), Nod §4.3, Alert/Сигнал for all request types + failure with chips/buttons/pager and the neck silhouette §4.4, Toast/Итог single and batch with fold-to-ear
§4.5, Peek/Взгляд §4.6, Digest/Сводка §4.9, Capsule §4.10, quiet/presenting/offline indications, and the StageRoot composition that picks the presentation from the Presenter.
Match docs/final-mockup.html closely (render and compare). Iterate with --render and LOOK at every PNG at 2x until tidy: alignment to the notch, ≥ 10.5 pt, contrast, no clipping,
RU strings fit. VoiceOver labels.


## WP-6 views-deck+cards
Owned paths: native/Sources/Views/Deck/**, native/Sources/Views/Cards/**

Implement §4.7 Panel (shoulders silhouette, toolbar, lanes Все/Ждут/
В работе/Готово with counts, search field (P1 behaviour may be visual only), sections, needs rows with inline actions, family rows with ladder and ring, member rows, «ещё N…»,
«Спят: N живых · M без движения 14+ дн», footer meters + hints, cheat sheet on «?»), and §4.8/§6.7 Cards: question (single, multi-select, multi-question, free text), approval
(command / file_change / permission_grant / tool_use; danger hold 600 ms and no inline Allow for dangerous; decisions exactly as offered), plan (Markdown subset; approve / revise
with text), failure (incl. rate limit with reset time, retry), result, generic form, reply field with queue/steer. Keyboard grammar §5.3 via the KeyRouter seam. Match
docs/final-mockup.html; iterate with --render and LOOK at every PNG until tidy. Delete legacy view files you replaced.


## WP-7 tests/QA
Owned paths: test/contract.test.ts, test/e2e/**, src/demo/**, native/Sources/SelfTest/**, docs/ACCEPTANCE.md, scripts/**, native/Legacy/** (delete what is no longer needed)

Implement:
the Swift SelfTest runner polish (all package checks registered; counts; exit code), a script that verifies every fixture validates in zod AND decodes in Swift, demo scenarios
§10.10 (a fake-SDK scenario runner replaying a realistic day: 24-child fan-out, questions, approvals, failures, completions, lock/unlock, quiet → snapshots/patches/transients
files), an e2e test that boots the plugin server in the SDK fake host + a fake helper client over the real WS and checks the machine-checkable P0 criteria (P0-09, P0-10, P0-13,
P0-14, P0-15, P0-16, P0-19, P0-22, P0-23, P0-24, P0-26, P0-27, P0-28, P0-31, P0-32), screenshot scripts for the later live session (screencapture -R per presentation), an energy
measurement script (top -l / ps -o rss), and docs/ACCEPTANCE.md: a runbook mapping EVERY P0-01…P0-32 to exact evidence (test / render PNG / live step) with result slots filled
for everything you could verify offline. Remove native/Legacy/ leftovers no package uses.
