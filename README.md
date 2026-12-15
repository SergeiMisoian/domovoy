# Домовой · плагин для BB на macOS

Домовой показывает работу агентов, вопросы и готовые ответы у камеры MacBook. Наведи указатель на героя, чтобы посмотреть треды, или потяни его к нужному месту на экране, чтобы поставить задачу в BB. На дисплее без выреза появится компактная капсула.

## Первая установка с агентом

На Mac с Apple Silicon и macOS 14 или новее открой BB и отправь агенту этот текст. Ему нужен доступ к репозиторию.

> Установи Домового из https://github.com/SergeiMisoian/domovoy на этот Mac по инструкции docs/INSTALL.md. Сначала проверь компьютер и измерь все дисплеи через AppKit. Подбери режим для моего экрана, запусти плагин и сверь его геометрию с замером. Покажи, что получилось, и помоги проверить посадку у камеры.

**[Инструкция для первой установки](docs/INSTALL.md)** · [Как рассчитывается геометрия](docs/GEOMETRY.md) · [Персонажи, сигналы и демо](docs/PIXEL.md) · [Снимки экрана, задачи и переписка](docs/HAND.md)

Установка с агентом начинается с локального замера. При запуске Домовой сам читает параметры дисплея и пересчитывает положение при смене масштаба или монитора. Значения из примеров сохранять в настройках не нужно.

## Управление

Правый клик по островку или «⋯» в панели → **Персонаж** → **Марио** или **Веном**. [Как меняются сигналы](docs/PIXEL.md) и [как выбрать область](docs/HAND.md).

## Architecture

A native macOS notch companion for bb. The plugin server (TypeScript, this package) keeps a live model of your bb
threads — families, requests, ears — and serves it on contract `domovoy.v1` to a native helper app (Swift,
`native/`) that draws the notch. Base design: `docs/SPEC.md` and `docs/final-mockup.html`; decisions of
the base: `docs/DECISIONS.md`. This local variant uses [Искра](docs/PIXEL.md) and a single equal-width thread strip row.
The helper derives both from the ordinary snapshot. The previous compact design is archived in [BARON.md](docs/BARON.md).

```
bb server
 └─ server.ts (plugin, thin wiring)
     ├─ settings          src/settings.ts            12 P0 settings (§9.1): RU labels, EN in the description, zod
     ├─ runtime state     src/actions/session.ts     kv quietUntil / presenting / pinned; quiet ends by itself
     ├─ model service     src/model/**               DomovoyModel (src/contract/seams.ts): sweeps + subscribe + events
     │                                               → families → ears → patches + transients  (WP-1)
     ├─ usage service     src/usage/meters.ts        provider-usage-local getUsage (force:false), 5 / 15 min → model.setUsage
     ├─ bridge            src/bridge/http.ts         GET /v1/snapshot · POST /v1/intent · GET /v1/health (token)
     │                    src/bridge/conversation.ts  POST /v1/conversation (token, no-store)
     │                    src/hand/tasks.ts           POST /v1/hand (token, no-store)
     │                    src/bridge/stream.ts       WS /v1/stream: hello + contract check, client messages
     │                    src/bridge/outbox.ts       per-connection ≤ 4 Hz pacing, merged patches, transient order
     ├─ actions           src/actions/intents.ts     intents → SDK (guarded resolve, deny + send, reply modes, …)
     │                    src/actions/{resolve,undo,requests}.ts   grants from the stored interaction · 8 s ⌘Z · races
     ├─ helper service    src/helper/**              preflight → swiftc build (hash cache, log) → signed .app →
     │                                               spawn (stdin handshake) + supervise (exit codes, backoff, budget)
     ├─ demo (seam)       server.ts DemoWiring       `bb domovoy demo`: WP-7 plugs its scenarios in (src/demo/**)
     └─ CLI               src/cli.ts                 bb domovoy status|doctor|logs|restart|rebuild|snapshot|quiet|present|demo
 └─ child: ~/.bb/plugins/domovoy/files/native/<hash>/Domovoy.app   (LSUIElement, ad-hoc signed, local.domovoy.helper)
```

The plugin is headless (no `bb.app`). The wire contract is `src/contract/v1.ts` (zod, single source of truth);
fixtures in `src/contract/fixtures/`; the Swift mirror is `native/Sources/Model/Contract.swift`.

## Bridge

Base URL `http://127.0.0.1:<port>/api/v1/plugins/domovoy/http`, header `x-bb-plugin-token: <token>` on every
request (bb checks it; the handlers check it again).

| Route | Purpose |
| --- | --- |
| `GET /v1/snapshot` | full `Snapshot` |
| `WS /v1/stream` | server → helper: `hello`, `snapshot`, `patch`, `transient`, `bye`, `pong`; helper → server: `hello`, `viewport`, `presence`, `resync`, `log`, `ping` |
| `POST /v1/intent` | one `Intent` → `IntentResult` (≤ 128 KB, zod-validated) |
| `POST /v1/hand` | Projects, provider catalogs, explicit task submission with PNGs or text, and result by receipt. Authenticated JSON up to 24 MiB. See [HAND](docs/HAND.md). |
| `GET /v1/health` | `{ok, rev, helper}` |

Patches reach each helper connection at most every 250 ms: bursts are merged and the wire `rev` stays consecutive
per connection (a snapshot resets it); a transient waits behind the patch that carries its request.

The helper gets `{baseUrl, token, pluginId, contract, lang, logLevel}` as the first stdin line and exits on stdin
EOF. Exit codes (`EXIT_CODES` in the contract):

| Code | Meaning | Supervisor |
| --- | --- | --- |
| 65 | contract mismatch (`bye {reason:"contract"}`) | rebuild from the current sources, respawn |
| 66 | 401 from the bridge | respawn at once with a fresh token |
| 0 | normal exit | no respawn (phase `stopped`) until `bb domovoy restart`, `rebuild` or an `enabled` change |
| 64 | bad handshake | no respawn (phase `error`) until a request |
| 73 | `files/helper.lock` held by another helper | phase `error`; tries again after 60 s or on a request |
| other, signal | crash | respawn with backoff 1 s → 60 s; > 5 restarts in 60 s → `error` until a request (or 10 min) |

A missing toolchain (`xcode-select -p` fails, or no `swiftc`) marks the plugin `needs-configuration` with «Нужны
Command Line Tools: xcode-select --install» and parks the service. Stop = stdin EOF + SIGTERM, SIGKILL after 3 s
(inside bb's 5 s budget). Helper stderr is JSON `{"lvl","area","msg"}`, re-logged as `[domovoy:helper] <area>: <msg>`;
plugin lines read `[domovoy] <area>: <msg>` (debug lines only with `debugLog`); `bb domovoy logs` reads the helper
lines back from bb's plugin log.

Intents (SPEC §5.4, §10.7) re-read the stored interaction before every resolve (`already_resolved` / `expired`),
rebuild grants from it, run `deny` + `send(auto)` for a reason or a plan revision, pick the reply mode from the
thread's state, stop a family deepest first, and hand back an 8 s undo token for mark-read and archive. `open` does
not mark the thread read (bb does when it shows it).

## Native helper

```
native/Sources/
  App/        main (modes), Lifecycle (handshake, lock, EOF), Log, Brand, Render (--render)     WP-3
  Shell/      ScreenGeometry, NotchShape (+ ShapeSpec, bandWidth, NeckRule), Presenter, StageLayout,
              KeyRouter, HotKey, Activation, StageWindow                                         WP-3
  Design/     Tokens (SPEC §7), Mark                                                             WP-0
  Model/      Contract (WP-0) · Store, BridgeClient, IntentBus, ViewportReporter                 WP-4
              WorkSignal (thread slots, attention identities and click zones — docs/PIXEL.md)
  Audio/ Strings/ Voice/                                                                         WP-4
  Views/Compact/ (StageRoot …)                                                                   WP-5
  Views/Deck/ Views/Cards/                                                                       WP-6
  SelfTest/                                                                                      WP-7
native/Legacy/   v0 foundation code, not compiled (reference for porting)
```

## Develop

```sh
npm test                    # node:test (contract fixtures are regenerated here), incl. real swiftc helper tests
npm run test:fast           # without the swiftc tests
npx tsc --noEmit
bb plugin build             # dist/ only; installs nothing
native/build.sh             # .build/Domovoy.app (prints the warning count; --werror fails on warnings)
.build/Domovoy.app/Contents/MacOS/Domovoy --selftest
.build/Domovoy.app/Contents/MacOS/Domovoy --render src/contract/fixtures/snapshot-busy.json /tmp/domovoy-render --geometry all
.build/Domovoy.app/Contents/MacOS/Domovoy --selftest --only pixel
.build/Domovoy.app/Contents/MacOS/Domovoy --render src/contract/fixtures/snapshot-busy.json /tmp/domovoy-pixel --geometry all --modes pixel
scripts/pixel-preview.sh    # standalone .build/PixelPreview.app, synthetic data and DryRunTransport
```

Offscreen modes never show a window and never need bb. Do not run the helper without arguments by hand: the plugin's
helper service launches it.

## Install

Follow the [first-install guide](docs/INSTALL.md). Run `npm run check:mac` on the Mac running BB, then
`npm run check:mac -- --verify` once the helper connects. Both checks are read-only.
For the older, separate plugin see the [BB Island archive](docs/ISLAND-ARCHIVE.md).
