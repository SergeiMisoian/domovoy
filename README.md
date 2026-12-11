# bb-plugin-notchwip

A native macOS notch companion for bb. The plugin server (TypeScript, this
package) keeps a live model of your bb threads and serves it to a native helper
app (Swift, `native/`) that draws the notch. "notchwip" is a placeholder name:
see [Renaming](#renaming).

```
bb server
 └─ server.ts (plugin)
     ├─ settings            src/settings.ts   one flat bb settings form (Russian labels)
     ├─ model service       src/model.ts      sweeps + bb.sdk.subscribe("thread:changed") + bb.events
     │                      src/derive.ts     pure rules: state, families, visibility, interactions
     ├─ bridge              src/bridge.ts     token HTTP routes + /events WebSocket (src/commands.ts)
     ├─ helper service      src/helper.ts     swiftc build → signed .app → spawn + supervise
     └─ CLI                 src/cli.ts        bb notchwip status|restart|rebuild|snapshot|doctor
 └─ child: <plugin files>/native/<hash>/NotchWIP.app   (LSUIElement, ad-hoc signed)
```

The plugin is headless (no `bb.app`). The wire contract is `src/contract.ts`;
its Swift mirror is `native/Sources/Models.swift`.

## Bridge

Base URL: `http://127.0.0.1:<port>/api/v1/plugins/notchwip/http`, header
`x-bb-plugin-token: <token>` on every request (bb checks it; the handlers check
it again).

| Route | Purpose |
| --- | --- |
| `GET /snapshot` | `Snapshot`: visible threads in attention order, pending interactions, counts, usage, client settings, `live`. |
| `POST /command` | One `Command` (zod-validated) → `CommandResult`. 400 invalid, 401 token, 404 unknown thread/interaction, 409 refused by bb. |
| `WS /events` | First message `{type:"snapshot"}`, then deltas: `thread`, `thread-removed`, `interaction`, `interaction-removed`, `counts`, `usage`, `settings`, `alert`, `live`, and `ping` every 20 s. Updates per thread/interaction are coalesced to ≤ 10 per second; an alert flushes pending updates first. Closes with 1012 when the plugin stops. |

The helper gets `{baseUrl, token, pluginId, protocol}` as the first JSON line
on stdin and exits on stdin EOF. Exit code 77 means "token rejected"; the
supervisor respawns it with a fresh handshake.

## State rules (src/derive.ts)

- **State ladder**: `needs` (pending request) › `error` (failed, unread) › `done`
  (idle, unread) › `running` › `queued` › `idle`.
- **Quiet completion**: a thread is never `done` while it has background work
  (agents, commands, workflows, plan mode), a queued message, or any busy
  descendant (running, queued or waiting for you, at any depth). It reads as
  `running` (or `queued`) until everything below it settles.
- **Families**: `rootId`/`depth` follow `parentThreadId` through threads the
  model knows; a child of an archived/hidden parent is its own root.
  `children` rolls up all descendants into disjoint buckets
  (`running`, `needs`, `error`, `done` = finished).
- **Visibility**: archived and hidden threads never enter the model. Idle, read
  threads untouched for `idleWindowHours` (default 24) are dropped unless
  pinned; ancestors of every shown thread are always shown.
- **Counts**: `needs`/`error` per thread; `done`/`running`/`queued` per family root.
- **Detail reads** happen only for shown threads: what it is doing now
  (`threads.events.list`, ≥ 700 ms apart per thread), context % (≥ 5 s apart),
  model, preview of the last output (done/error rows), error text.
- **Alerts**: `needs` for every new pending request; `done` for root threads
  after a 2.5 s settle and a fresh re-read; `error` after 1.5 s unless the error
  cleared or a retry is queued. Nothing fires for what already existed at start.

## Helper build

On service start the plugin compiles `native/Sources/*.swift` with
`xcrun swiftc -O -parse-as-library -target arm64-apple-macos14.0` into
`~/.bb/plugins/notchwip/files/native/<hash>/NotchWIP.app`, writes Info.plist
(LSUIElement, bundle id, microphone/speech usage placeholders), signs ad hoc,
and publishes atomically. The hash covers the sources, the compiler version
and the Info.plist, so an unchanged tree reuses the build. Each compile writes
`files/native/build.log`; a failing source is not recompiled until it changes
or you run `bb notchwip rebuild`. Toolchain or build failures show as the
plugin's needs-configuration message and in `bb notchwip status`; the server
keeps running. `helperEnabled = false` stops the helper.

## Develop

```
npm install
npm run typecheck          # tsc --noEmit
npm test                   # node --test on test/*.test.ts (compiles a trivial Swift file, ~1–3 s)
npm run test:fast          # same without the Swift compile
bb plugin build            # dist/server.js + server.meta.json
```

Tests use the SDK's `createFakePluginHost` and a scriptable fake SDK
(`test/fixtures.ts`); they never build or launch the real helper.

Install as a path plugin (`bb plugin install /Users/work/.agents/plugins/bb-plugin-notchwip`)
only when you mean to run it: the helper service builds and shows the notch.

## Renaming

Names live in `src/brand.ts` (TS) and `native/Sources/Brand.swift` (Swift).
bb also derives names from the package, so a rename touches:
`package.json` `name` (`bb-plugin-<id>`) and `bb.name`, the `skills/<id>/`
directory and its front matter, plus the two brand files.
`test/brand.test.ts` fails when they drift.
