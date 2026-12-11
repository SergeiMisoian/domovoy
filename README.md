# bb-plugin-domovoy — «Домовой» (Domovoy)

A native macOS notch companion for bb. The plugin server (TypeScript, this package) keeps a live model of your bb
threads — families, requests, ears — and serves it on contract `domovoy.v1` to a native helper app (Swift,
`native/`) that draws the notch. Design: `docs/SPEC.md` (authoritative) and `docs/final-mockup.html`; decisions of
the base: `docs/DECISIONS.md`.

```
bb server
 └─ server.ts (plugin, thin wiring)
     ├─ settings          src/settings.ts            12 P0 settings (§9.1), Russian labels
     ├─ model service     src/model/**               DomovoyModel (src/contract/seams.ts): sweeps + subscribe + events
     │                                               → families → ears → patches ≤ 4 Hz + transients
     ├─ bridge            src/bridge/http.ts         GET /v1/snapshot · WS /v1/stream · POST /v1/intent · GET /v1/health
     ├─ actions           src/actions/**             intents → SDK calls (guarded resolve, deny + send, …)
     ├─ helper service    src/helper/**              swiftc build (hash cache, log) → signed .app → spawn + supervise
     └─ CLI               src/cli.ts                 bb domovoy status|doctor|restart|rebuild|snapshot|quiet|present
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
| `GET /v1/health` | `{ok, rev, helper}` |

The helper gets `{baseUrl, token, pluginId, contract, lang, logLevel}` as the first stdin line and exits on stdin
EOF (exit codes: 64 bad handshake, 65 contract mismatch → rebuild, 66 unauthorized → respawn, 73 already running).

## Native helper

```
native/Sources/
  App/        main (modes), Lifecycle (handshake, lock, EOF), Log, Brand, Render (--render)     WP-3
  Shell/      ScreenGeometry, NotchShape (+ ShapeSpec, bandWidth, NeckRule), Presenter, StageLayout,
              KeyRouter, HotKey, Activation, StageWindow                                         WP-3
  Design/     Tokens (SPEC §7), Mark                                                             WP-0
  Model/      Contract (WP-0) · Store, BridgeClient, IntentBus, ViewportReporter                 WP-4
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
```

Offscreen modes never show a window and never need bb. Do not run the helper without arguments by hand: the plugin's
helper service launches it.

## Install

The user installs it as a path plugin (`bb plugin install /Users/work/.agents/plugins/bb-plugin-domovoy`). Nothing in
this repository installs, enables or reloads plugins or changes bb settings.
