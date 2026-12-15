# WP-0 report — «Домовой» base: contract, tokens, skeleton

> **Engineering archive.** This file describes the initial development cycle. See [the documentation index](README.md) for current instructions.

The base for the seven packages is ready. Every exit criterion passes: `npx tsc --noEmit` is clean, `npm test` 113/113, `bb plugin build` OK, `native/build.sh` 29 files with 0 warnings, `--selftest` PASS 418 checks including every fixture, and `--render` produced 195 PNGs. Nothing was committed, installed, enabled or reloaded, and the helper was never launched live. git only has the `git mv` renames staged; the rest is unstaged or untracked for you to commit.

## What was delivered
1. **Rename:** notchwip → domovoy everywhere.
   - Covered: `package.json`, the lockfile, the TS brand constants, the Swift brand, the bundle id `local.domovoy.helper`, `Domovoy.app`, the CLI `bb domovoy`, `skills/domovoy/`, README and PLUGIN_OVERVIEW.
   - Engines are unchanged. I added the original mark at `assets/icon.svg`.
2. **Folder layout** per §10.2 and §10.14. Foundation files were moved with `git mv` into the package that owns them.
   - Foundation Swift code that only speaks v0 (old views, panel controller, store, sound synth, old fixtures) is parked, not compiled, in `native/Legacy/`. Each owner ports its part and deletes it.
3. **Contract** `src/contract/v1.ts` (zod) covers everything in §10.6. `test/contract.test.ts` writes `v1.schema.json` and 19 fixtures plus `index.json`, validates them and checks every variant is covered. The fixtures include `snapshot-busy` (17 families: the 24-child fan-out, the hoisted grandchild question, all 4 approval subjects, dangerous send and force push, plan, form, rate-limited failure, silent, queued, done with Итог).
4. **Swift mirror** `native/Sources/Model/Contract.swift`. The selftest decodes every fixture, compares item counts, then re-encodes and compares the JSON, so any field missing from the mirror fails it.
5. **Tokens** `native/Sources/Design/Tokens.swift` cover all of §7 plus geometry, timing and sound. The selftest recomputes contrast (tertiary 4.6 : 1).
6. **Seams** compile today, each marked `// SEAM: owned by WP-x`:
   - TS: `src/contract/seams.ts` (`DomovoyModel`, which WP-2 uses and WP-1 implements).
   - Swift: Store, IntentBus, ViewportReporter, BridgeClient, AudioService (pure cue gate), Strings (the full §8 RU/EN table extracted from the spec, with plural/select), VoiceSeam, Presenter, StageGeometry with the 4 reference screens, ShapeSpec + NotchShape + `bandWidth` + neck rule, StageLayout, KeyRouter (full keycode table), StageWindow, and the entry views StageRoot / PanelView / CardView.
7. **Server skeleton:** `src/model/v1.ts` is a temporary adapter that turns the foundation model's output into v1 snapshots, patches and transients. `/v1/snapshot`, `/v1/stream`, `/v1/intent` and `/v1/health` work and are tested. The settings were switched to the 12 keys of §9.1.
8. **Builds:** the server and `native/build.sh` compile the same recursive file list in the same order (checked: identical, 29 files) with the same flags. The source hash covers subfolders. The server's own build path also compiled, cached and passed its selftest.
9. **`docs/DECISIONS.md`** records all of this, with numbered decisions D-1 … D-12.

## Changes to the spec (the contract wins over the spec text)
- **Added to the contract**, each needed to render the spec:
  - `Family.lane`, so the helper never re-derives lanes. The mockup puts a family with a hoisted child question in «В работе».
  - `providerName` and `model` on families and requests, for the card header.
  - `Member.error` and `NowLine.n`.
  - `Request` is a union on `kind`.
  - On intent results: `flash` can be null, `delivered`, the error code `unsupported`, and a closed list of flash keys including the new `ok.deniedReasonFailed`.
  - The snapshot carries up to 10 idle families for «Спят · показать».
  - The Presenter has an extra `.failure(id:)` state, because a root-failure alert has no request ids.
- **Moved files:**
  - `danger.ts` lives in `src/model/` (WP-1), not `src/actions/`, because WP-1 owns request normalisation and danger.
  - Shared code now sits in `src/shared/**` and `test/support/**`, owned by WP-0.
  - `src/settings.ts` is assigned to WP-2; §11.2 does not list it.
- **Neck rule on this Mac:** the menu bar (30) is taller than the notch (29), so read literally the rule fails by 1 pt. I compare against the ears' straight width carried down through the band, which is the intent of "no wider than the ears".
- **Build details:** the hash covers only `.swift` files, and one module cache is kept across builds instead of being deleted per hash.

## Things the integrator should know
- **Supervisor log parsing:** the helper now logs JSON lines on stderr, but the supervisor still re-logs them raw. WP-2 should parse them into `[domovoy:helper]`.
- **Helper lock path:** the lock file location is worked out from the helper's own path, because the handshake carries no files folder.
- **Adapter gaps** (listed in `src/model/v1.ts`): no stalled state, no digest, no read gate or batching, and coarse «Сейчас» lines.
- **Undo, reply mode and family stop** are TODO(WP-2) in `src/actions/intents.ts`.
- **Placeholder views:** the current views are text only. The panel and card have a fixed 420 pt fallback height until WP-6 reports real content heights.
- **`open` marks the thread read:** the foundation does this but SPEC §5.4 doesn't ask for it. It needs a decision.
- **Slice 0 is deferred to your live session.** Every [A] assumption has its primary path and the spec'd fallback in code; the table is in D-12.
- **No new npm dependencies.**

## Files
- `/Users/work/.agents/plugins/bb-plugin-domovoy/docs/DECISIONS.md`
- `/Users/work/.agents/plugins/bb-plugin-domovoy/src/contract/v1.ts`
- `/Users/work/.agents/plugins/bb-plugin-domovoy/src/contract/seams.ts`
- `/Users/work/.agents/plugins/bb-plugin-domovoy/src/contract/fixtures.ts` (generates `fixtures/*.json` and `v1.schema.json`)
- `/Users/work/.agents/plugins/bb-plugin-domovoy/src/model/v1.ts`
- `/Users/work/.agents/plugins/bb-plugin-domovoy/native/Sources/Model/Contract.swift`
- `/Users/work/.agents/plugins/bb-plugin-domovoy/native/Sources/Design/Tokens.swift`
- `/Users/work/.agents/plugins/bb-plugin-domovoy/native/Legacy/README.md`
- Renders: `/tmp/domovoy-render/` (e.g. `snapshot-busy-thisMac-ears.png`, where the ears measure exactly 222 pt, as §3.3 expects)