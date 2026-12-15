# «Домовой»: decisions of WP-0 (lead) — the frozen base for WP-1 … WP-7

> **Engineering archive.** This file describes the initial development cycle. See [the documentation index](README.md) for current instructions.

Date: 2026-12-11. Author: WP-0 (contract, tokens, skeleton). Read with `SPEC.md` (§10 architecture, §11 delivery).
Nothing here was installed, enabled, reloaded or run live; Slice 0 belongs to the integrator (see D-12).

## D-1. Contract `domovoy.v1` replaces the foundation's v0
- The foundation spoke a thread-level contract (`src/contract.ts`, protocol 1: `/snapshot`, `/events`, `/command`,
  `NotchThread`, `NotchInteraction`, `AlertEvent`). The target is SPEC §10.6: families, ears, requests, transients,
  intents. v0 is gone from the wire.
- **Single source of truth:** `src/contract/v1.ts` (zod 4, strict objects). Types are `z.infer` exports of the same
  names. `src/contract/v1.schema.json` is generated (one document, every top-level schema under `$defs`).
- **Fixtures:** `src/contract/fixtures.ts` (typed, so `tsc` checks them) → `test/contract.test.ts` writes
  `src/contract/fixtures/*.json` + `index.json` every run, validates each with its schema, round-trips it through JSON,
  and asserts coverage (every intent type, flash key, error code, transient kind, patch op, client / server message,
  request kind, approval subject, danger send + forcePush, family state, lane, «Сейчас» verb, left / right ear).
- **Swift mirror:** `native/Sources/Model/Contract.swift`, hand-written, tolerant on decode, exact on encode for what
  the helper sends. `Domovoy --selftest` decodes EVERY fixture listed in `index.json`, compares item counts, then
  re-encodes and compares the JSON (nulls normalised) — so a field missing in the mirror fails the selftest.
  The selftest finds the fixtures by walking up from its own `#filePath` to `package.json` (works for `native/build.sh`
  and for the plugin's server build, which compiles in place); `--selftest <dir>` overrides. No copy, no codegen.
- **Change rule (SPEC §11.2):** contract and tokens are frozen. A package that needs a change asks the lead, who edits
  zod + `Contract.swift` + `fixtures.ts` in one change and re-runs `npm test` (regenerates the JSON) and `--selftest`.

### Additions to §10.6 (zod is authoritative; each was needed to render the spec)
| Addition | Why |
|---|---|
| `Family.lane: needs·working·done·idle` | §6.2 lanes are plugin rules; the mockup shows a family with a hoisted child request in «В работе». The helper must not re-derive lane membership. |
| `Family.providerName`, `Family.model`, `Request.providerName` | Card headers show «Codex · gpt-5.5 high» even for the dominant provider (`provider` stays the badge, null when dominant). |
| `Member.error: TurnError\|null` | Member rows of failed children show the reason (mockup «Судья r12 · пустой ответ»). |
| `NowLine.n` | `wait.children` needs the count of children («Ждёт 3 дочерних»). |
| `Request` is a discriminated union on `kind` | Exactly one of `question/approval/plan/form`, enforced; JSON shape unchanged. |
| `IntentResult.flash` nullable, `delivered?`, error code `unsupported` | `open` has no flash and reports bb windows told (`delivered=0` → launch bb, §10.8); P1 intents answer `unsupported` until built. |
| `FlashKey` enum incl. `ok.deniedReasonFailed`, `quiet.until/off`, `present.on/off`, `menu.pin` | The plugin can only name copy keys the helper has; §10.7 needs «Отклонено; причину отправить не удалось» (added to the RU/EN table). |
| `Bye.reason: contract·disabled·shutdown`; `Pong.at` echoes `Ping.at` | Minimal closed sets for the client to act on. |
| `ClientHello.geometry/hotkey` nullable; `Presence.hotkey?` | §10.11: hotkey (re)registration is reported in hello / presence. |
| `Geometry` = `{mode, screen{w,h,scale}, notch{w,h}\|null, menuBar, gap\|null, ear}` | §10.6 left `geometry:{…}` open; status / doctor print it. |
| Snapshot: ranked families (≤ 60) **then ≤ 10 most recent idle roots** | «Спят · показать» expands idle roots (§4.7) with no fetch intent; `counts.idle` may be larger than the list. |
| `Meter.provider` is the meter's identity | A meter without a provider is dropped by the tolerant decoder. |
| Exit codes 64 / 65 / 66 / 73 (`EXIT_CODES`, `HelperExit`) | §10.9; the foundation used 77 for 401, now 66. |

## D-2. Reuse of the foundation
Kept and adapted (git history preserved with `git mv`):
- TS: the whole v0 model (`store.ts` sweep + realtime + lifecycle + detail reads + `AlertTracker`, `derive.ts` rules),
  the guarded command executor (`actions/commands.ts`: interactions.get → pending, grants from the stored interaction,
  answer validation, deny + send), the bridge's token check, the helper build / sign / cache / supervisor, the CLI,
  the fake-SDK test support and 100 foundation tests (all still green; v0-specific ones live in `test/model/`).
- Swift: handshake lifecycle, BridgeClient (backoff, watchdog ping, 401, snapshot fallback), ScreenInfo, Carbon
  hotkey, bb activation, the loopback WS server for the bridge selftest, the ImageRenderer approach for `--render`.
- **Temporary adapter `src/model/v1.ts`** implements the `DomovoyModel` seam on top of the v0 model: v1 snapshot
  (families from roots, lanes, ears, counts, requests with breadcrumbs and danger), coarse patches every 250 ms
  (per-family JSON diff), transients from v0 alerts (alert / failure / toast; muted by quiet / presenting / away),
  intents mapped onto the v0 executor (`actions/intents.ts`). Its known gaps are listed in its header; WP-1 replaces
  it behind the same interface.
- Parked, not compiled: `native/Legacy/**` holds the v0-only Swift (views, panel controller, v0 store / models /
  alert queue / layout, sound synth, v0 strings, v0 render / selftest) and the v0 fixtures. Each package reads its
  part as reference and deletes it when ported (see `native/Legacy/README.md`). Git history has them too (commit
  9fed721).

## D-3. Layout and ownership (SPEC §10.2, §10.14, §11.2) — with the deviations
| Path | Owner | Note |
|---|---|---|
| `src/contract/**` (v1.ts, seams.ts, fixtures.ts, fixtures/*.json, v1.schema.json) | WP-0 | frozen |
| `src/shared/**` (brand, schedule, sdk-types, i18n) | WP-0 | **new**: code both WP-1 and WP-2 import; frozen like the contract |
| `test/support/**` (fake SDK, rows, interactions, `until`) | WP-0 | **new**: shared test helpers; packages may add their own under their test folder |
| `native/Sources/Model/Contract.swift`, `native/Sources/Design/**` (Tokens.swift, Mark.swift) | WP-0 | frozen; the mark (§1.3) is a design element |
| `package.json`, `tsconfig.json`, `docs/DECISIONS.md`, SPEC changes | WP-0 | |
| `src/model/**` incl. `danger.ts`, `v1.ts` (adapter), `v0-types.ts`; `src/detail/**`; `test/model/**`, `test/detail/**` | WP-1 | **`danger.ts` lives in src/model/** (not §10.2's src/actions/danger.ts) because WP-1 owns "requests (normalise + danger)"; actions may import it |
| `server.ts`, `src/settings.ts`, `src/bridge/**`, `src/actions/**`, `src/usage/**`, `src/helper/**`, `src/cli.ts`, `skills/**`, `assets/**`, `PLUGIN_OVERVIEW.md`, `README.md`, `test/server/**` | WP-2 | **`src/settings.ts`** was not listed in §11.2; it is WP-2's (§9.1 settings). WP-0 already switched it to the 12 §9.1 keys and created `assets/icon.svg` |
| `native/Sources/App/**` (main, Lifecycle, Log, Brand*, Render), `native/Sources/Shell/**` | WP-3 | *Brand.swift content is WP-0's mirror of `src/shared/brand.ts`; `--render` lives here so views can render from minute one |
| `native/Sources/Model/**` except Contract.swift, `Audio/**`, `Strings/**`, `Voice/**` | WP-4 | `Strings/StringTable.swift` was extracted once from SPEC §8 (212 keys RU/EN); WP-4 edits it by hand |
| `native/Sources/Views/Compact/**` | WP-5 | |
| `native/Sources/Views/Deck/**`, `native/Sources/Views/Cards/**` | WP-6 | |
| `test/contract.test.ts`, `test/e2e/**`, `src/demo/**`, `native/Sources/SelfTest/**`, `docs/ACCEPTANCE.md`, `scripts/**` | WP-7 | WP-0 wrote the first contract test and the selftest sections; WP-7 owns them from here |
| `native/Legacy/**` | read-only | each owner deletes its own sub-folder once ported |

Empty package folders (`src/detail/`, `src/usage/`, `src/demo/`, `test/detail/`, `test/e2e/`) are not created (git
keeps no empty folders); the owner creates them.

## D-4. Shared seams (frozen before parallel work)
TypeScript (`src/contract/seams.ts`): `DomovoyModel` — `ready`, `rev`, `snapshot()`, `onPatch`, `onTransient`,
`setViewport`, `setPresence`, `configure(ModelConfig)`, `setSession(SessionInputs)`, `request(id)`, `touched(id)`,
`connectEvents(bb.events)`, `run(signal)`, `counters()`, `dispose()`; plus `ModelConfig`, `SessionInputs`, `ModelDeps`,
`ModelCounters`, `CreateModel`. WP-2 uses only this; WP-1 implements it (`createModel`).

Swift — each stub sits in its owner's folder, marked `// SEAM: owned by WP-x — implement here`, and compiles today:
| Seam | File | Frozen API (stub = working minimum) |
|---|---|---|
| Store | `Model/Store.swift` | `@MainActor @Observable final class Store { snap, conn: ConnState, flash: Flash?, hasSnapshot, dataAt; replace(_:), apply(_:) -> Bool (false = rev gap → onResync), receive(_ Transient) -> Bool (64-id ring), handle(ServerMessage); onTransient, onResync, onFactsChanged; lookups }` — reference implementation, not a stub |
| IntentBus | `Model/IntentBus.swift` | `protocol IntentSending { send(_:hold:) async -> IntentResult }`, `protocol IntentTransport { post(_:) }`, `IntentBus` (hold 2 s / 1.5 s with «Отправляется…», `undoHeld()`, flash from results, `lastUndo`), `DryRunTransport` |
| ViewportReporter | `Model/ViewportReporter.swift` | `report(_ Viewport)` debounced 200 ms, de-duplicated; `flushNow()`, `resend()` |
| BridgeClient | `Model/BridgeClient.swift` | v1 routes, `send(ClientMessage)`, `post(Intent)`, `resync(from:)`, `onMessage/helloInfo/onConnected/onUnauthorized/onContractMismatch` |
| AudioService | `Audio/AudioService.swift` | `protocol AudioServing { play(_ Cue, familyId:, context: CueContext) -> CueDecision; stop() }`; pure `CueGate` (mutes, 4 s / 60 s limits); silent stub service |
| Strings | `Strings/Strings.swift` | `@Observable Strings { lang; t(_ key, _ args) }`, `Strings.text(key,args,lang:)`, `MessageFormat` (ICU-lite plural / select, nested, `#`), `Plural.category` (CLDR RU/EN) |
| VoiceSeam | `Voice/VoiceSeam.swift` | protocols `VoiceInput`, `WakeWordDetector`, `PushToTalk`, `SpeechOutput`; `VoicePolicy` |
| Presenter | `Shell/Presenter.swift` | `enum Presentation` (§10.14 + **`.failure(id:)`** for root-failure alerts, which carry no request ids), `CardTarget`, `Overlay`, `Lane`, `OpenTarget`, `OpenSource`; `@Observable Presenter { mode, overlay, armed, keyHints, pinned, reduceMotion; handle(_ Transient), open(_:source:), collapse(), peel(), factsChanged(), handle(_ KeyCommand), transient(id), restingMode }` — no timers yet |
| Geometry | `Shell/ScreenGeometry.swift` | `StageGeometry` (N, M, cx, G, `bandHeight`, `panelWidth`, `panelMaxHeight`, `stageFrame`, `report(ear:)`, `choose(_:)`) and the four reference geometries `thisMac` (166×29/M30/G55), `mbp14`, `mbp16`, `external` |
| Shape | `Shell/NotchShape.swift` | `ShapeSpec` (§3.2 + `unsolicited`), factories `dormant/ears/neck/shoulders`, `NotchShape` (the §3.2 path), `bandWidth(_:_:)`, `NeckRule.holds/clearsStatusItems` |
| Stage layout | `Shell/StageLayout.swift` | env keys `\.stageGeometry`, `\.earWidth`, `\.stageAccessibility`; `StageContentHeightKey`; `StageLayout.spec(for:geometry:ear:content:store:presenter:)`, `earWidth(for:)`, §3.3 fallback heights |
| Keys | `Shell/KeyRouter.swift` | `enum KeyCommand` (§10.14 + `pagePrev/pageNext`), `KeyRouter.command(keyCode:modifiers:context:)` — the full §5.3 physical-code table |
| Stage window | `Shell/StageWindow.swift` | `StagePanel` (§3.4 flags), `StageWindowController` |
| Views | `Views/Compact/StageRoot.swift`, `Views/Deck/PanelView.swift`, `Views/Cards/CardView.swift` | `StageRoot()`, `PanelView(lane:selection:)`, `CardView(target:)`; read `Store`, `Presenter`, `Strings`, `IntentBus` from the environment; placeholders render today |

## D-5. Tokens (SPEC §7 → `Design/Tokens.swift`)
Colours as `RGBA` (with `.color`, `.nsColor`, `over(_:)`) and contrast notes; `Contrast.ratio` recomputes WCAG in the
selftest (tertiary 4.6 ≥ 4.5, secondary 7.8, amber 12.0, coral 7.5, mint 12.7 — all within ±0.3 of §7.2); glass P1
values; rim and shadow; state encoding (colour + SF Symbol + copy key per state); action symbols; typography as
`TextStyle` (SF Pro / Rounded / Mono via system designs, min 10.5 pt asserted); geometry constants (E 28/36/44,
silhouette s/f/rt/r, D-table sizes, capsule, stage 720); spacing and concentric radii; ladder; context and meter
thresholds; springs and durations (§4.16, all ≤ 0.5 s asserted) with the Reduce Motion crossfade; timing (alert 8 /
12 s, toast 6 s, dwell 150 ms, grace 350 ms, unsend 2 / 1.5 s, undo 8 s, hold 600 ms, stop 2 s, …); sound cue
parameters (knock 180 Hz + 2.4 kHz click, bell C6 + 2.76×, fail 220 → 175 Hz) and the v² volume curve.

## D-6. Builds
- `native/build.sh` and the server's build (`src/helper/build.ts`) compile the same list: every `*.swift` under
  `native/Sources/**`, hidden entries skipped, sorted by the byte order of the relative path (`LC_ALL=C sort` /
  code-unit order in `paths.ts`). Verified identical (29 files). Same flags:
  `-O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 -module-cache-path <cache>/.mcache`.
- The source hash covers the compiler identity, the Info.plist, the flags and every `.swift` path + bytes in every
  subfolder (not non-Swift files — they do not change the binary).
- Per-hash build logs `build-<hash>.log`, the last 3 kept; one `.mcache` is kept across builds (faster rebuilds)
  rather than deleted per hash. No `NSMicrophoneUsageDescription` in P0 (§10.9). `swiftSources` resolves the native
  dir to an absolute path (swiftc runs with `cwd` = native dir).
- Zero warnings: `native/build.sh` prints the count; `--werror` fails on any.

## D-7. Settings (§9.1) and runtime state
The foundation's 15 keys (helperEnabled, appearance, quiet hours, …) were replaced by the 12 §9.1 keys. Nothing was
ever installed, so no migration. The hotkey validator refuses `ctrl+space`, `ctrl+option+space` («… переключает
раскладку — выберите другое») and `option+space` («… занято — выберите другое») and requires ctrl or cmd. Quiet,
presenting and pinned are runtime state in plugin kv (`session`), set by intents and by `bb domovoy quiet|present`.

## D-8. Interpretations of the spec
- **Neck rule where M > N.h** (this Mac: M 30, N.h 29): the ears silhouette ends at N.h, a neck surface continues to
  max(M, N.h). `NeckRule.holds` compares every y in the band against the ears' straight width extended through the
  band — the intent of "no wider than the ears". It passes for 4 geometries × E 28/36/44 × 9 content heights, and a
  20 pt wider neck is rejected (negative control).
- **Helper logs** are JSON lines on stderr (`{"lvl","area","msg"}`, §10.12). The supervisor still prefixes raw lines
  (`helper stderr: …`); TODO(WP-2): parse the JSON and re-log as `[domovoy:helper]`.
- **Lock file**: the handshake carries no files dir, so the helper derives `files/helper.lock` from its own path
  (`files/native/<hash>/Domovoy.app/Contents/MacOS/Domovoy`) and exits 73 when the lock is held.
- **Copy**: `StringTable.swift` is §8 verbatim (no NBSP yet); NBSP before units, «ёлочки» for objects and the decimal
  comma belong to WP-4's `Format.swift`.
- **`open` still marks read** (foundation behaviour in `commands.ts`); §5.4 does not ask for it — WP-2 to decide.

## D-9. What is deliberately NOT done by WP-0
Real views (ears / alerts / peek / toast / digest / capsule / panel / cards), presenter timers and queue, hot zone,
mouse router, observers, sounds, the full model (families / classify / rank / settle / stall / «Сейчас» / Итог /
transient gating and batching / viewport budget), usage meters from provider-usage-local, the undo ledger, the CLI's
`logs` / `demo` and the rest of `doctor`, demo scenarios, `docs/ACCEPTANCE.md`. Each is a `TODO(WP-x)` in its file.

## D-10. Dependencies
No new npm dependencies. The foundation's dev dependencies stay (`@types/better-sqlite3`, `better-sqlite3`,
`cron-parser`, `hono`) because the SDK's `.d.ts` reference them with `skipLibCheck: false`. Swift uses system
frameworks only (AppKit, SwiftUI, Observation, Carbon, AVFoundation not yet, Network for the selftest).

## D-11. Verification at hand-off (numbers)
- `npx tsc --noEmit`: clean. `npm test`: 113 / 113 (incl. 6 contract tests and the real-swiftc helper tests).
- `bb plugin build`: `dist/server.js` 313 KB, `pluginId: domovoy`, SDK 0.6.255.
- `native/build.sh`: 29 files, 0 warnings. `Domovoy --selftest`: PASS 418 checks (fixtures 89 incl. decode + re-encode of all
  19 fixture files, tolerance 35, outgoing 11, contract 15, geometry 38, shape 26, keys 30, hotkey 11, strings 66,
  tokens 18, store 18, presenter 11, audio 5, render 23, bridge 22 over a loopback WS).
- The plugin's own build path (`ensureHelperBuilt` on the real sources, temp cache) compiles, caches by hash, and its
  binary's `--selftest` passes too.
- `Domovoy --render src/contract/fixtures/snapshot-busy.json <dir> --geometry all`: 47 PNGs (4 geometries ×
  presentations); this Mac's ears measure exactly N.w + 2E = 222 pt.

## D-12. Slice 0 is deferred to the integrator's live session
WP-0 never launched the helper live, never installed / enabled / reloaded the plugin, never touched island or bb
settings. Every [A] assumption has its primary path AND the spec'd fallback in code:
| Spike | Primary (in code) | Fallback (in code) |
|---|---|---|
| S0.1 `subscribe` inside a plugin service | `model.run` subscribes `thread:changed` + `realtime:connection` | try/catch → lifecycle `bb.events` + `experimental_thread.events` + 5-min sweep (foundation model) |
| S0.2 keyboard in a non-activating panel | `StagePanel.canBecomeKey`, `makeKey()` from the hotkey, physical key codes | WP-3: key-only panel subclass for text fields; «Открыть в bb» always offered |
| S0.3 bb to front | `yieldActivation` + `activate(from:)` | `openApplication(activates:true)` (Activation.swift) |
| S0.4 401 / 1012 | 401 → exit 66 → respawn; 1012 / healthy close → reconnect in 0.25 s; server closes 1012 on dispose | snapshot GET fallback while the socket fails |
| S0.5 CGWindowList status-item bounds | `MenuBarProbe.gapRight` (P1) | P0 fixed ears (`assumedGap` 44), `G = nil` |
| S0.6 send after deny | `deny` then `threads.send(mode:"auto")` | copy promises no immediacy («Комментарий придёт агенту следующим сообщением») |
| S0.7 notch radius, nod amplitude | tokens `r = 9`, dip `6` | — (adjust tokens after screenshots) |
The integrator runs Slice 0 (§11.1) with the plugin installed by the user, then records results here.
