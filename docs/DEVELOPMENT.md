# Building Domovoy

[Home](../README.md) · [Installation](INSTALL.md) · [Display geometry](GEOMETRY.md) · [Checks](ACCEPTANCE.md)

Domovoy runs as a TypeScript plugin inside BB and a separate Swift app on the same Mac. BB owns the threads. The helper owns the visible interface, input, screen selection and local cues. BB builds and supervises the helper.

## Local development

Run these commands from the repository root on Apple silicon with macOS 14 or later. Install the dependencies with `npm ci --ignore-scripts --no-audit --no-fund` first. The [installation guide](INSTALL.md) lists the toolchain and version checks.

```sh
npm test                    # Node tests including swiftc integration
npm run test:fast           # without the swiftc tests
npm run typecheck
bb plugin build             # dist/ only; installs nothing
native/build.sh             # .build/Domovoy.app (prints the warning count; --werror fails on warnings)
.build/Domovoy.app/Contents/MacOS/Domovoy --selftest
.build/Domovoy.app/Contents/MacOS/Domovoy --render src/contract/fixtures/snapshot-busy.json /tmp/domovoy-render --geometry all
.build/Domovoy.app/Contents/MacOS/Domovoy --selftest --only pixel
.build/Domovoy.app/Contents/MacOS/Domovoy --render src/contract/fixtures/snapshot-busy.json /tmp/domovoy-pixel --geometry all --modes pixel
scripts/pixel-preview.sh    # standalone .build/PixelPreview.app, synthetic data and DryRunTransport
```

The offscreen modes work without a running BB server. Let BB launch the interactive helper so it receives its handshake and holds the right instance lock.

## Runtime

The server entry point is [server.ts](../server.ts). The [Zod contract](../src/contract/v1.ts), [fixtures](../src/contract/fixtures/) and [Swift mirror](../native/Sources/Model/Contract.swift) describe the wire format. Keep them in sync. Use `scripts/contract-roundtrip.sh` to check both directions.

| Component | Responsibility |
| --- | --- |
| [Settings](../src/settings.ts) and [session](../src/actions/session.ts) | Preferences, quiet mode, presenting and pins |
| [Model](../src/model/) | Combine BB events and periodic reads into thread families, requests, patches and transient notifications |
| [Usage](../src/usage/meters.ts) | Read subscription limits when the optional `provider-usage-local` plugin is available |
| [Bridge](../src/bridge/) | Authenticate local traffic, check the protocol version and pace UI updates |
| [Actions](../src/actions/) | Validate actions against the current interaction and send them to BB |
| [Area tasks](../src/hand/) | Resolve destinations, available models, uploads, task receipts and matching results |
| [Helper service](../src/helper/) | Check the toolchain, cache the Swift build, sign the app locally and supervise it |
| [Demo](../src/demo/) and [CLI](../src/cli.ts) | Run scripted scenarios and inspect the helper |

## Local connection

The bridge lives under `http://127.0.0.1:<port>/api/v1/plugins/domovoy/http`. Both BB and the plugin check the `x-bb-plugin-token` header. Keep tokens out of reports and screenshots.

| Route | Purpose |
| --- | --- |
| `GET /v1/snapshot` | Full thread state |
| `WS /v1/stream` | Initial handshake, patches, notifications, viewport, presence, resync and heartbeat |
| `POST /v1/intent` | A validated action and its result, up to 128 KB |
| `POST /v1/conversation` | On-demand conversation pages for the open thread |
| `POST /v1/hand` | Project and model lists, task submission with PNGs or text, and receipt-based results. JSON body limit of 24 MiB. See [area tasks](HAND.md). |
| `GET /v1/health` | Health, revision and helper status |

The outbox merges bursts and emits at most four patches per second per connection. Each connection maintains its own revision sequence. A snapshot resets that sequence. A notification waits for the patch containing its request.

Before resolving a request the server reads the stored interaction again and checks for expiration or an earlier resolution. Grants come from that interaction. A denial with a reason or a revised plan runs a denial followed by a message. A family stop proceeds from the deepest child back to the parent. Marking a thread read and archiving a thread have an eight-second undo window. Opening the thread in BB leaves read status to BB.

## Helper lifecycle

The app is cached under `~/.bb/plugins/domovoy/files/native/<hash>/Domovoy.app`. On startup it reads the bridge address, token, plugin ID, contract, language and log level as one line on standard input. It exits on EOF. The supervisor uses the following recovery rules.

| Exit | Meaning | Recovery |
| --- | --- | --- |
| 0 | Normal shutdown | Wait for a restart, rebuild or enabled setting change |
| 64 | Invalid handshake | Wait for a request |
| 65 | Incompatible contract | Rebuild from the current source and start again |
| 66 | Bridge returned 401 | Start again with a fresh token |
| 73 | Another helper holds the lock | Retry after 60 seconds or on request |
| Other exit or signal | Crash | Back off from one to 60 seconds. More than five restarts in a minute pauses retries until a request or a ten-minute cooldown. |

Missing Command Line Tools put the plugin in `needs-configuration`. During shutdown the service closes stdin and sends SIGTERM, then SIGKILL after three seconds if needed. `bb domovoy logs` reads the helper output from the plugin log. Enable debug logging only for the time needed to diagnose a problem.

## Swift source map

[App](../native/Sources/App/) contains launch modes, the handshake and the offscreen renderer. [Shell](../native/Sources/Shell/) owns display geometry, keyboard handling, the presenter and the stage window. [Model](../native/Sources/Model/) keeps the store, bridge client and intent bus. [Views](../native/Sources/Views/) renders the compact status, deck and cards. [Hand](../native/Sources/Hand/) handles screen selection, markup and the composer.

[Design](../native/Sources/Design/), [Strings](../native/Sources/Strings/) and [Audio](../native/Sources/Audio/) provide shared visual, localization and sound resources. [SelfTest](../native/Sources/SelfTest/) contains the native checks. [Voice](../native/Sources/Voice/) defines extension points only. This release has no wake word or microphone listener.

The [original design specification](SPEC.md) and [decision log](DECISIONS.md) document earlier iterations. For current behavior, use the [signals](PIXEL.md), [area](HAND.md) and [geometry](GEOMETRY.md) guides.
