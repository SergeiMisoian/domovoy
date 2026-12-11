# bb plugin SDK surface for a native notch companion

Status: researched and probed. No plugin was installed, enabled, reloaded or removed. No bb setting, thread or the running island helper was touched.
Date: 2026-12-11. bb 0.52.0 (`/Applications/bb.app`, bundle id `dev.bb.desktop`), `@get-bb/plugin-sdk` 0.6.255, macOS 26.3 arm64, Swift 6.3.3 (CLT), Node 22.15.1.

Tags:
- **[VERIFIED: built/ran]**: I executed it (build, fake-host test, curl/WebSocket against the live server, swiftc/codesign).
- **[VERIFIED: source]**: I read it in the shipped bb 0.52 bundle (`app.asar`, `bb-app/server/dist`, `bb-app/app/dist`) or in the SDK `.d.ts` declarations.
- **[DOCS]**: the bb-plugin-authoring skill references.
- **[ASSUMED]**: an inference that a live install still has to confirm.

Probe plugin: `/tmp/notch-scratch/bb-plugin-probe` (the probe is described in §8).
Declarations to read for exact types: `/tmp/notch-scratch/bb-plugin-probe/node_modules/@get-bb/plugin-sdk/bundled-types/bb-plugin-sdk.d.ts` (33k lines).

---

## 0. Recommended architecture

```
bb server process (Electron-as-node, pid child of bb.app)
 └─ plugin server entry (server.ts)
     ├─ bb.sdk.subscribe("thread:changed") + bb.events.on(...)  → in-memory model of threads
     ├─ bb.http.route(..., {auth:"token"})  GET /snapshot, POST /open, POST /answer, ...
     ├─ bb.http.experimental_websocket("/events", ..., {auth:"token"})  → push deltas
     ├─ bb.background.service("helper")  → build Swift once per source hash, spawn, supervise
     └─ bb.cli.register(defineCli({name:"<name>", commands:{status,restart,doctor,...}}))
 └─ child: <files>/native/<hash>/<Name>.app/Contents/MacOS/<Name>  (LSUIElement, ad-hoc signed)
       stdin: JSON handshake {baseUrl, token, pluginId}; exits on stdin EOF
       talks only to the plugin's token routes and WebSocket; activates bb via NSWorkspace
```

- Run the helper from a **server-side `bb.background.service`**. The server runs on this MacBook, so this is the simplest place. A `bb.host` entry only becomes the right place if the bb server ever moves to another machine (§6.6).
- **Events first.** Do one full read at start and on reconnect. After that, use the realtime feed `bb.sdk.subscribe({event:"thread:changed"})`. Its `metadata.statusChange` already carries `status`, `runtime.displayStatus`, `activity` and `latestAttentionAt`, so most changes need no refetch. Use the lifecycle events (`interaction.pending`, `thread.idle`/`failed`, `experimental_thread.read`, `experimental_thread.settled`) for cards and sounds. Make per-thread reads only for the rows the notch shows, and debounce them.
- **Leave room for voice** (§9): the helper is a real `.app` with its own bundle id. `bb.sdk.system.transcribeVoice({file, prompt?})` already exists, and bb.app holds the microphone entitlement.

---

## 1. Package, manifest, build, install, dev loop, versioning

### 1.1 Layout (headless plugin plus native source) [VERIFIED: built/ran]
```
bb-plugin-<name>/
  package.json        manifest (the "bb" key)
  server.ts           backend entry (default-export factory)
  src/*.ts            pure modules (snapshot, helper supervisor, ...)
  native/Sources/*.swift   helper source, compiled on the user's Mac
  skills/<name>/SKILL.md   agent-facing docs for the CLI (contract rule)
  PLUGIN_OVERVIEW.md  store/overview text (optional for path installs)
  dist/               written by `bb plugin build` (server.js, .map, server.meta.json)
```
- The scaffold (`bb plugin new probe`) also writes `app.tsx`, `components/`, `lib/`, `hooks/` and the UI devDependencies. Delete them, and the `bb.app` key, for a headless plugin [DOCS][VERIFIED: built/ran].
- Keep `bb.app` only if you want a bb-window surface: a `settingsSection`, a nav panel, or the `experimental_appOverlay` focus trick in §5.3.

### 1.2 Manifest [VERIFIED: built/ran]
```json
{
  "name": "bb-plugin-<name>",            // plugin id = "<name>" (prefix stripped, lowercased)
  "version": "0.1.0",
  "type": "module",
  "engines": { "bb": ">=0.52", "bbPluginSdk": ">=0.6.255" },   // what `bb plugin new` writes on 0.52
  "bb": {
    "name": "<Display name> [Experimental]",   // one bracketed tag allowed; "[Experimental]" is a reserved colored tag
    "description": "<= ~140 chars outcome sentence",
    "branding": { "icon": "PanelTop" },        // a BB icon name or "./assets/icon.svg"
    "server": "./server.ts",
    "skills": ["skills"]
  },
  "dependencies": { "zod": "^4.6.5" },          // runtime imports get bundled
  "devDependencies": { "@get-bb/plugin-sdk": "0.6.255", "@types/node": "^22", "hono": "^4.11.9",
                       "better-sqlite3": "^13.0.3", "@types/better-sqlite3": "^9.6.0", "typescript": "^5.7" }
}
```
- The SDK stays an **exact devDependency**: the server provides only the bare `@get-bb/plugin-sdk` at load time [DOCS][VERIFIED: source]. Importing a subpath such as `@get-bb/plugin-sdk/process` in `server.ts` forces the SDK into `dependencies`, and `bb plugin types --check` flags the wrong placement. Use `node:child_process` directly instead.
- `engines.bb` is checked at load and during update selection. Dev builds (`0.0.0`) skip it. `engines.bbPluginSdk` must stay on the same SDK major (0), and `server.meta.json` stamps `sdkMajor:0`, `sdkVersion:"0.6.255"`, `builtWith.bbVersion:"0.52.0"` [VERIFIED: built/ran].
- Settings with no `bb.app` still render: the plugin appears in the settings sidebar because it declares settings descriptors [DOCS].

### 1.3 Build [VERIFIED: built/ran]
- `bb plugin build [path]` needs no running server. It took 0.23 s with the toolchain cached under `~/.bb/plugins/toolchain-*`. It writes `dist/server.js` (215 KB minified with zod), `server.js.map`, `server.meta.json` and `dist/package.json`.
- `bb plugin types --check` printed: `pin is 0.6.255, host is 0.6.255`.
- `npx tsc --noEmit` passes with `allowImportingTsExtensions`. `.ts` import specifiers work because bb bundles server sources with esbuild [VERIFIED: source, `start-server.js` `esbuild.build({bundle:true, platform:"node", target:"node22"})`].
- `import.meta.url`, `import.meta.dirname` and `__dirname` are rewritten per module to the **original source path** on path installs (`transformSourceModuleLocation`). Locate `native/` by walking up from `import.meta.dirname` until `package.json` is found; the same code then works from `dist/server.js` [VERIFIED: source][VERIFIED: built/ran in fake host].

### 1.4 Install from a local path (not done here) [DOCS]
- `bb plugin install /abs/path/bb-plugin-<name>` (`--yes` skips the prompt) registers the directory **in place** and builds at install time. A build failure fails the install.
- Do **not** install from `$BB_THREAD_STORAGE` or a bb worktree. If you do, bb copies the source to `<dataDir>/plugins/<id>/preserved-source`, and later edits must go there.
- The user's existing convention for path plugins is `/Users/work/.agents/plugins/bb-plugin-*` (`thread-names`, `project-folders`) [VERIFIED: ran `bb plugin list`]. Put the new plugin there.
- On-disk state lives under `~/.bb/plugins/<id>/`:
  - `data.db` (SQLite)
  - `secrets/` (secret settings and the HTTP token)
  - `files/` (`bb.storage.experimental_directory()`)
  - `logs/plugin.log` (JSONL, rotates at 5 MB)
- **Uninstall deletes `secrets/` and `files/`**, which includes the compiled helper. `data.db` and the logs stay [DOCS].

### 1.5 Dev loop [DOCS]
- `bb plugin dev [path]` watches the source and reloads the installed plugin on every save. It needs a running bb and an installed path plugin.
- Use `bb plugin reload <id>` for a one-off reload, `bb plugin logs <id> -f` to follow logs, and `bb plugin list` for status, services, handler stats and the CLI name.
- Swift is **not** rebuilt by `bb plugin dev`. The service rebuilds when the source hash changes on its next start. Run `bb <name> restart` (your own CLI) to pick up a new build without a reload (§6.4).

### 1.6 Versioning [DOCS]
- A path install always runs from disk, so `version` only feeds `server.meta.json` and the plugin card.
- For a later git release: tag `vX.Y.Z`. Users can then `bb plugin install git:<url>@^0.1.0` and get updates via `bb plugin outdated` / `bb plugin update`. Never retag; bb pins tag→commit.

---

## 2. Server factory, settings, storage, logging

### 2.1 Factory [DOCS][VERIFIED: built/ran]
```ts
import { cliCommand, defineCli, type BbPluginApi } from "@get-bb/plugin-sdk";
export default async function plugin(bb: BbPluginApi) { /* register everything; 30 s time box */ }
```
- **Members:**
  - `pluginId`, `log`, `settings`, `storage`, `http`, `rpc`, `realtime`, `background`, `cli`, `agents`, `providers`, `ui`, `events`
  - `experimental_hooks`, `experimental_environments`, `experimental_machines`, `status`, `server`, `hosts`, `experimental_aiServices`, `experimental_experiment(key)`
  - `sdk`, `onDispose(fn)` (LIFO), `onInstall(fn)`

  Source: [VERIFIED: source, `interface BbPluginApi` d.ts:26145].
- **There is no `onUninstall`.** Disable, removal and shutdown all run the same teardown: services are aborted with 5 s grace each, then dispose hooks run [DOCS].
- **Load failures.** If the factory throws, the plugin goes to status `error`. A throwing reload keeps the old generation running [DOCS].
- **Stale API object.** A `bb` captured from a previous load throws `PluginContextStaleError`. Never store it in module state [DOCS].

### 2.2 Settings [VERIFIED: built/ran in fake host][DOCS]
```ts
const settings = bb.settings.define({
  helperEnabled: { type: "boolean", label: "Показывать чёлку", default: true },
  language:      { type: "select", label: "Язык", options: ["ru","en"],
                   experimental_optionLabels: { ru: "Русский", en: "English" }, default: "ru" },
  maxRows:       { type: "number", label: "Строк в обзоре",
                   experimental_schema: z.number().int().min(1).max(100), default: 30 },
  // free text / JSON: { type:"string", experimental_multiline:true, experimental_schema: z.string()..., default:"[]" }
  // project picker:   { type:"project", label:"Проект" }  → stores a proj_* id
  // secret:           { type:"string", label:"API key", secret:true }  → 0600 file in secrets/, never in db/frontend; not multiline
});
const v = await settings.get();          // a descriptor with a default gives a non-optional value
await settings.experimental_set({ language: "en" });   // accepts null to unset
settings.onChange((next, prev) => { ... });           // no reload on save
```
- **Validation.** A value outside the zod schema is rejected with the message shown under the field: `Too big: expected number to be <=100` [VERIFIED: built/ran].
- **Where the UI appears.** Settings → plugin page (host-rendered form), or `bb plugin config <id> [set|unset] <key> <value>`. A frontend `settingsSection` slot can add custom UI below the form (needs `bb.app`) [DOCS].
- **Reacting to changes.** `onChange` fired and bounced the helper when `helperMode` changed [VERIFIED: built/ran].
- **Unconfigured state.** `bb.status.needsConfiguration(msg)` marks the plugin unconfigured instead of crashing. A service can throw `{name:"NeedsConfigurationError"}` for the same effect [DOCS].

### 2.3 Storage [DOCS]
- `bb.storage.kv.get<T>(key) | set(key, v) | delete(key) | list(prefix?)`: JSON values, at most 256 KB each. Use it for UI state such as dismissed cards and per-thread mute.
- `bb.storage.database()` returns a better-sqlite3 handle (WAL, busy_timeout 5000). Apply schema with `bb.storage.migrate(db, [...])`, which is append-only. Use it for a history or summary cache.
- `bb.storage.experimental_directory()` returns `~/.bb/plugins/<id>/files` (mode 0700, created on demand). It holds the Swift build cache and pid file [VERIFIED: built/ran in fake host, temp dir].

### 2.4 Logging [DOCS]
- `bb.log.debug|info|warn|error(msg)` writes to the server log as `[plugin:<id>]` and to `logs/plugin.log`. Read it with `bb plugin logs <id> [-n N] [-f]`.
- bb also logs plugin throws, service crashes and host-worker stdout/stderr there. The probe pipes helper stdout/stderr into `bb.log.info`, and the lines appeared in harness logs [VERIFIED: built/ran].

---

## 3. Reading live state

### 3.1 Thread list rows: everything the notch overview needs [VERIFIED: built/ran via curl `GET /api/v1/threads`]

Call `bb.sdk.threads.list({ limit, offset?, archived?, hasParent?, parentThreadId?, projectId?, includeHidden?, threadIds?(≤200), ... })`. `limit` is required. Page with `offset` until a page comes back short. There is **no status filter**: for that use `threads.count({status, groupBy})` or `threads.listRunning()`.

A row (ThreadListResponse item) has these fields:
```
id, projectId, environmentId, providerId, title, titleFallback, sectionId, status, parentThreadId,
sourceThreadId, lifecycleOwnerThreadId, originKind, originPluginId, visibility ("visible"|"hidden"),
parentNotifications ("auto"|"stuck"|"off"), archivedAt, pinnedAt, pinSortKey, deletedAt,
lastReadAt, latestAttentionAt, createdAt, updatedAt, statusChangedAt,
activity { activeBackgroundAgentCount, activeBackgroundCommandCount, activePlanModeCount, activeWorkflowCount },
queuedWork ("none"|"waiting"|"failed"), hasPendingInteraction,
runtime { displayStatus: "pending"|"idle"|"starting"|"active"|"stopping"|"error"|"provisioning"|"waiting-for-host",
          failure: null|"provisioning" },
environmentBranchName, environmentHostId, environmentName, environmentPath, environmentStatus,
environmentHostLifecycle, environmentProviderId, environmentIsWorktree, environmentWorkspaceDisplayKind,
workEnvironmentIds
```
- **Unread:** `lastReadAt === null || lastReadAt < latestAttentionAt`. bb's own definition of read is `lastReadAt >= latestAttentionAt` [VERIFIED: source d.ts:24250].
- **Needs me:** `hasPendingInteraction`. **Pinned:** `pinnedAt !== null`. **Archived:** `archivedAt` (excluded by default).
- **Live work:** use `runtime.displayStatus` for the main run. `activity.*` counts work that continues while the thread is idle. Example: thread `thr_nun4km6u3q` was `idle` with `activeBackgroundCommandCount:1, activeWorkflowCount:1` [VERIFIED: built/ran].
- **Model** is not in the row. Get it from `bb.sdk.threads.defaultExecutionOptions({threadId})`, which returns `{model:"claude-opus-5-5", permissionMode:"full", reasoningLevel:"ultracode", serviceTier:"fast", source}` [VERIFIED: built/ran]. Provider display names come from `bb.sdk.providers.list()`.
- **Project names:** `bb.sdk.projects.list({ includePersonal: true })` → `[{id, name, ...}]`, 17 KB, about 2 ms [VERIFIED: built/ran].
- **Tree:** `parentThreadId` on each row. `bb.sdk.threads.experimental_listAncestors({threadIds})` and `experimental_listDescendants({threadIds, includeArchived?, includeHidden?})` take 1–200 ids. `threads.childSummary({threadId})` → `{nonDeletedChildCount, unarchivedDescendantCount}` [VERIFIED: built/ran]. Count children with `threads.count({parentThreadId, groupBy})`.
- **Global badge:** `bb.sdk.system.attention()` → `{hasAttention}` [VERIFIED: built/ran].
- **Hidden threads** (workflow workers) are excluded unless `includeHidden:true`. They never raise attention, but plugin events still reach you for them [DOCS].

### 3.2 Per-thread detail (call only for threads the notch is showing)
| Need | Call | Shape | Measured |
|---|---|---|---|
| Full DTO incl. `queuedMessageCount`, `activeBackgroundAgentCount`, `failedTurn`, `canSpawnChild` | `threads.get({threadId, include?})` | `ThreadResponse` | ~2 ms |
| Context % | `threads.context({threadId})` | `{usage:{usedTokens, modelContextWindow, estimated, cost?, snapshot?{model,...}}}` | 13.5 KB, 2 ms. Live example: 374,966 / 1,000,000 [VERIFIED: built/ran] |
| Background tasks (what runs while idle) | `threads.experimental_backgroundTasks.list({threadId})`; stop one with `.stop({threadId,itemId})` | `{backgroundTasks:[{itemId, taskType:"local_bash"\|"local_workflow"\|…, description, taskStatus:"running"…, stoppable}]}` | 0.4 KB, 2 ms [VERIFIED: built/ran] |
| To-dos / plan mode / model fallback | `threads.experimental_headState({threadId})` | `{pendingTodos, activePromptMode, modelFallback, contextWindowUsage, providerCommands, sessionOptions, extensionStates}` | **58 KB** (providerCommands is the bulk); avoid polling it [VERIFIED: built/ran] |
| Last assistant message | `threads.output({threadId})` | `{output: string\|null}` | 3 KB, 2 ms [VERIFIED: built/ran]; also `lastAssistantText` on `thread.idle` |
| Queued messages | `threads.queuedMessages.list({threadId})` | rows with `waitingOn:{kind:"time"\|"thread-busy"\|"stopping"\|"turn-starting"\|"provisioning"\|"host-offline"\|"interaction"\|"app-update"\|"plugin"\|"superseded"}` | [VERIFIED: source] |
| Transcript page | `threads.timeline({threadId})` | rows the app shows | **744 KB / 15 ms**, so never poll it [VERIFIED: built/ran] |

### 3.3 What the agent is doing right now, e.g. "Editing src/x.ts"
Read the newest `item/started` events. For finished items also request `item/completed`.

```ts
const rows = await bb.sdk.threads.events.list({
  threadId, order: "desc", limit: 5, types: ["item/started"],
});
// row = { id, scope:{kind:"turn",turnId}, threadId, seq, createdAt, type:"item/started",
//         data:{ providerThreadId, item:{ type, id, ... } } }
```
- **Cost:** 3 filtered rows = 1.4 KB / 2 ms. An unfiltered desc page of 20 = 75 KB [VERIFIED: built/ran].
- **Item `type` → one-liner.** Fields per type come from the declarations [VERIFIED: source]:
  - `commandExecution` `{command, cwd, description?, status, exitCode?, approvalStatus}` → "Запускает `npm test`"
  - `fileChange` `{changes:[{path, kind:"add"|"update"|"delete", diff?, movePath?}], approvalStatus}` → "Правит src/x.ts"
  - `fileRead` `{path?}` → "Читает …"
  - `search` `{query}`
  - `webSearch`
  - `webFetch` `{url}`
  - `toolCall` `{server?, tool}` → "Asana: …" (shows the MCP server)
  - `delegation` → "Делегирует субагенту"
  - `backgroundTask` → "Фоновая задача"
  - `reasoning` → "Думает"
  - `agentMessage` → "Пишет ответ"
  - `plan`, `planSteps`, `contextCompaction`, `imageView`, `imageGeneration`, `extension`, `userMessage`
- **Current item:** the newest started item without a matching `item/completed` (same `item.id`). Check `status: "pending"` on `commandExecution`.
- **When to re-read:** on `thread:changed` events whose `metadata.eventTypes` contains `item/started` or `item/completed`. The other route is `experimental_thread.events` (§3.4).

### 3.4 Change notifications

**A. `bb.sdk.subscribe` (SDK realtime feed). This should be the backbone** [VERIFIED: source d.ts:21992-22062, 528-649]
```ts
const off = bb.sdk.subscribe({ event: "thread:changed", /* threadId?: "thr_…" */ callback: (m) => { … } });
bb.onDispose(off);
// event names: "thread:changed" | "project:changed" | "environment:changed" | "host:changed"
//              | "system:changed" | "system:config-changed" | "realtime:connection"
// thread message: { type:"changed", entity:"thread", id?, changes: Array<
//   "thread-created"|"thread-deleted"|"status-changed"|"events-appended"|"interactions-changed"|
//   "read-state-changed"|"pin-state-changed"|"archived-changed"|"parent-changed"|"title-changed"|
//   "queue-changed"|"environment-changed"|"history-compacted"|"history-rewritten"|"storage-changed"|
//   "tabs-changed"|"terminals-changed">,
//   metadata?: { projectId?, hasPendingInteraction?, timelineSequence?, backgroundActivityChanged?,
//     eventTypes?: ("item/started"|"item/completed"|"turn/started"|"turn/completed"|
//                   "thread/contextWindowUsage/updated"|"system/interaction/lifecycle"|...)[],
//     statusChange?: { status, runtime:{displayStatus,failure}, activity:{…4 counts}, latestAttentionAt,
//                      statusChangedAt, updatedAt } } }
// "realtime:connection": { state:"connected"|"connecting"|"disconnected", reconnected, reconnectDelayMs }
```
- Run a full resync on `realtime:connection` when `reconnected:true`.
- The same feed is bb's own `/ws`. A WebSocket client can connect to `ws://127.0.0.1:38886/ws` without credentials while "Require sign-in" is off. It accepts `{"type":"subscribe","targets":[{"kind":"thread-list"},{"kind":"system"}]}` and answers `{"type":"ping"}` with `{"type":"pong"}` [VERIFIED: built/ran].
- Other targets: `thread-detail{threadId}`, `project-list`, `environment-list`, `host-list` [VERIFIED: source].
- No thread changed during my 20 s window, so I observed no change payloads.
- Whether `bb.sdk.subscribe` works inside a plugin's server is [DOCS] ("SDK realtime observation … `bb.sdk.subscribe({event, callback, ...selector})` returns an unsubscribe"). Confirm it live in the first slice.

**B. `bb.events.on` lifecycle announcements** (fire-and-forget; not replayed while unloaded) [VERIFIED: source `PluginThreadEventPayloads`][DOCS]

| Event | Payload | Use in the notch |
|---|---|---|
| `thread.created` | `{thread: ThreadResponse}` | new row (first message may not be in the timeline yet) |
| `thread.active` | `{thread}` | "работает" animation |
| `thread.idle` | `{thread, lastAssistantText: string\|null}` | "готово" card + sound; one-liner of the result |
| `thread.failed` | `{thread, error: string\|null}` | error card |
| `thread.archived` / `thread.unarchived` / `thread.deleted` | `{thread}` | drop/restore row (cascades fire per child) |
| `interaction.pending` | `{thread, interaction: PendingInteraction}` | **approval/question/plan card** (fires after the row commits) |
| `message.queued` / `message.dispatched` / `message.cancelled` | `{entry: ThreadQueuedMessage}` | queue badge |
| `turn.failed` | `{threadId, requestId, turnId, errorInfo, inputAccepted, rateLimits, attemptNumber, originPluginId}` | rate-limit hint, Retry button |
| `experimental_thread.settled` | `{outcome:"completed",thread,lastAssistantText} \| {outcome:"failed",thread,error} \| {outcome:"cancelled",thread,entry} \| {outcome:"archived"\|"deleted",thread}` | one "run ended" funnel (switch with no default) |
| `experimental_thread.read` | `{thread}` (now `lastReadAt >= latestAttentionAt`) | clear unread in the notch |
| `experimental_thread.events` | `{thread, sequence}` (≤1/s per thread, plus a trailing update) | refresh "doing now" via `events.list({afterSeq})` |
| `experimental_thread.parentChanged` | `{thread, previousParentThreadId}` | re-parent in the tree |
| `experimental_terminal.input`, `experimental_environment.removed`, `experimental_host.deleted` | n/a | not needed |

The fake host confirmed delivery: `thread.idle` was followed by `experimental_thread.settled` with outcome `completed` [VERIFIED: built/ran].

**C. Hooks.** `bb.experimental_hooks.on("message.dispatch" | "thread.delete_finalize")` are questions that can block core. A notch companion does not need them [DOCS].

**D. Cost: polling vs events** [VERIFIED: built/ran, warm server, loopback]
- `GET threads?limit=200`: 5.5–7 ms, **260 KB**. The full 315 threads are 2 pages, about 480 KB and 12 ms per sweep. `sidebar-page`: 263 KB / 7 ms. `projects`: 17 KB / 2 ms.
- Polling the full list every 2 s means about 240 KB/s of JSON for bb and the plugin to serialize and parse, plus SQLite load. That is cheap in time but pure waste.
- The realtime feed carries status, activity and attention deltas inline. Recommendation: **1 full sweep at start, on reconnect and every 5 min as a safety net.** Everything else is event-driven. Per-thread detail reads (2–3 ms each, small) only for the ≤ N visible rows, debounced to ≥ 500 ms per thread.

---

## 4. Interactions (approvals, questions, plans)

### 4.1 List and get [VERIFIED: source][VERIFIED: built/ran for an empty list]
- `bb.sdk.threads.interactions.list({threadId})` → `PendingInteraction[]`, 2 bytes when empty. `.get({threadId, interactionId})` → `PendingInteraction`.
- There is no cross-thread "all pending" call. Find candidates with `hasPendingInteraction` in list rows or `metadata.hasPendingInteraction`, then list per thread. `interaction.pending` delivers the object directly.

```ts
type PendingInteraction = ProviderPendingInteraction | PluginPendingInteraction;
// common: { id, threadId, turnId, createdAt, expiresAt?, status:"pending"|"resolving"|"resolved"|"interrupted",
//           statusReason, resolution, resolvedAt, providerId?, providerRequestId?, providerThreadId?, origin? }
payload =
 | { kind:"approval", availableDecisions: ("allow_once"|"allow_for_session"|"deny")[], reason: string|null,
     subject:
       | { kind:"command", itemId, command, cwd|null,
           actions:[{type:"read",command,name,path}|{type:"listFiles",command,path}|{type:"search",command,path,query}|{type:"unknown",command}],
           sessionGrant: {fileSystem:{read[],write[]}|null, network:{enabled}|null} | null }
       | { kind:"file_change", itemId, writeScope|null, sessionGrant|null }          // diff is NOT here, see 4.3
       | { kind:"permission_grant", itemId, toolName|null, permissions:{fileSystem|null, network|null} }
       | { kind:"plan", itemId, plan: string /*markdown*/, planFilePath|null }
       | { kind:"tool_use", itemId, tool, presentation:{label:{pending,completed}, icon:{glyph}, detail?, title?, badge?, tint?} } }
 | { kind:"user_question", questions:[{ id, prompt, shortLabel?, multiSelect, allowFreeText, required,
                                       options?:[{label, value, description?}] }] }
 | { kind:"<ns>/<name>", title, data: Json }          // provider plugin-defined request (answer with respond)
 | { kind:"plugin", title, data, presentation? }      // bb.ui.requestInput form (origin.kind:"plugin", rendererId)
```

### 4.2 Answer [VERIFIED: source, `interactions.resolve/respond/cancel` d.ts; resolution builder `Nm/Mm` in bb 0.52 `thread-detail-*.js`]
```ts
// approve once (command / file_change / plan / tool_use)
resolve({ threadId, interactionId, resolution: { decision: "allow_once", grantedPermissions: null } })
// approve for session: command/file_change → grantedPermissions = subject.sessionGrant
resolve({ ..., resolution: { decision: "allow_for_session", grantedPermissions: subject.sessionGrant } })
// permission_grant (turn or session) → grantedPermissions = subject.permissions
resolve({ ..., resolution: { decision: "allow_once" | "allow_for_session", grantedPermissions: subject.permissions } })
// deny: NO message field exists
resolve({ ..., resolution: { decision: "deny" } })
// question: options and/or free text, keyed by question id
resolve({ ..., resolution: { kind: "user_answer", answers: { [q.id]: { selected: ["value"], freeText?: "…" } } } })
// plugin form / plugin-defined provider request
respond({ threadId, interactionId, value: <json> })
cancel({ threadId, interactionId })
```
- **Plan buttons.** bb labels plan decisions "Approve plan" (`allow_once`) and "Keep planning" (`deny`) [VERIFIED: source].
- **"Deny with a message" and "reject plan with feedback"** are not single SDK operations. Run `resolve({decision:"deny"})`, then `threads.send({threadId, mode:"auto", input:[{type:"text", text, mentions:[]}]})` [ASSUMED: the message either queues behind the turn (`waitingOn:"interaction"`/`thread-busy`) or steers it; verify per provider].
- **CLI equivalents** for manual tests: `bb thread interactions list|show|approve|grant --scope turn|session|answer --choice q=v --text q=t|respond|deny` [VERIFIED: ran `--help`].
- **Guards.** Act only when `status==="pending"`. Show `availableDecisions` exactly, because some subjects have no `allow_for_session`. Interactions can expire (`expiresAt`).

### 4.3 Diffs and commands for the card [VERIFIED: source]
- **Command:** `subject.command`, `cwd` and `actions[]` are in the payload.
- **File change:** the diff lives on the timeline item `subject.itemId`. Read `threads.events.list({threadId, order:"desc", limit:20, types:["item/started","item/completed"]})` and pick `data.item.id === itemId`, then `item.changes[].{path, kind, diff, movePath, truncation}`. `turn/diff/updated` events carry the turn diff.

### 4.4 Quick reply, steer, stop, mark read [VERIFIED: source][DOCS]
```ts
await bb.sdk.threads.send({ threadId, mode: "auto", input: [{ type: "text", text, mentions: [] }] });
// mode: "start" | "steer" | "auto" | "queue-if-active" | "steer-if-active" | "steer-if-supported"
// → { ok:true, delivery:"sent", messageSequence } | { ok:true, delivery:"queued", queuedMessage:{…, waitingOn} }
await bb.sdk.threads.stop({ threadId });        // interrupts the turn and releases the runtime; may stay "stopping"
await bb.sdk.threads.markRead({ threadId });     // → ThreadResponse; fires experimental_thread.read
await bb.sdk.threads.markUnread({ threadId });
await bb.sdk.threads.retry({ threadId });        // when thread.failedTurn && !failedTurn.retryQueued
await bb.sdk.threads.experimental_backgroundTasks.stop({ threadId, itemId });
```
Optional per-send overrides: `model`, `reasoningLevel`, `permissionMode`, `sendAt`, `compactFirst` [VERIFIED: source].

---

## 5. Bring bb to the front on a specific thread

### 5.1 What exists
- **No URL scheme.** bb.app 0.52 has no `CFBundleURLTypes`, and `main.js` never calls `setAsDefaultProtocolClient`, `open-url` or `requestSingleInstanceLock`. A `bb://` deep link does not exist [VERIFIED: source].
- **`bb.sdk.threads.open({threadId, split?, file: null})`** → `{delivered: number}`. `file` is required but nullable. `split` is one of `"right"|"down"|"left"|"top"|"replace"`, default replace. The server broadcasts `{type:"thread-open", projectId, threadId, split, file}` on `/ws` to every connected app client. The renderer **navigates only**: its handler calls `pT({navigate, projectId, threadId, split})`, and nothing calls `focusWindow` [VERIFIED: source `index-*.js` `lb.onThreadOpen`]. `bb thread open <id>` is the same call [VERIFIED: ran `--help`; not executed, to avoid moving the user's UI].
- **`threads.paneAction({threadId, action:"maximize"|"restore"|"toggle"|"spotlight"|"clear-spotlight"})`** → `{delivered}` [VERIFIED: source].
- **Window focus exists only inside the renderer.** The preload exposes `window.bbDesktop.focusWindow()`, which sends IPC `bb-desktop:focus-window`. Main then runs `restore()`, `show()`, `app.focus({steal:true})` and `browserWindow.focus()`. The bundled push-notifications plugin calls it on notification click [VERIFIED: source `main.js` / `preload.cjs` / `push-notifications/dist/app.js`].

### 5.2 Recommended (native-first, plugin-assisted)
1. The helper calls `POST /open {threadId}` on the plugin. The plugin calls `bb.sdk.threads.open({threadId, file:null})`. If `delivered === 0`, no bb window is connected: launch bb, wait for it, retry.
2. The helper activates bb:
   ```swift
   let id = "dev.bb.desktop"
   if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first {
       NSApp.yieldActivation(toApplicationWithBundleIdentifier: id)   // macOS 14+ cooperative activation
       app.activate()
   } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
       let cfg = NSWorkspace.OpenConfiguration(); cfg.activates = true
       NSWorkspace.shared.openApplication(at: url, configuration: cfg)
   }
   ```
   This is [ASSUMED] to be reliable when triggered by a click. The open question is whether an `.accessory` app whose non-activating panel got the click is allowed to activate others. If `activate()` is declined, fall back to `openApplication` with `activates = true`. This is test #1 of the build phase.
3. **Plugin-side fallback** [ASSUMED; private-ish API]:
   - Add a `bb.app` with an `experimental_appOverlay` component.
   - It listens with `useRealtime("focus", …)` to `bb.realtime.publish("focus", {threadId})` from the server.
   - When `"bbDesktop" in window`, it calls `useBbNavigate().toThread(threadId)` and then `window.bbDesktop.focusWindow()`.
   - The guard keeps web and mobile clients from reacting.
   - This uses Electron's own steal-focus path, the one bb uses for notification clicks. `bbDesktop` is undocumented, so feature-detect it.

---

## 6. Helper bridge: authenticated localhost API, token handover, lifecycle, Swift build

### 6.1 HTTP routes and WebSocket [DOCS][VERIFIED: built/ran in fake host]
```ts
bb.http.route("GET", "/snapshot", async (c) => c.json(await buildSnapshot(...)), { auth: "token" });
bb.http.route("POST", "/open", async (c) => { const { threadId } = await c.req.json(); … }, { auth: "token" });
bb.http.experimental_websocket("/events", () => ({
  onOpen: (s) => sockets.add(s), onClose: (s) => sockets.delete(s), onMessage: (s, data) => {…},
}), { auth: "token" });
```
- **URLs:**
  - `http://127.0.0.1:38886/api/v1/plugins/<id>/http/snapshot`
  - `ws://127.0.0.1:38886/api/v1/plugins/<id>/http/events`

  Get the base from `bb.server.loopbackBaseUrl`. It is bind-gated, so read it inside a handler or service.
- **Methods:** GET, POST, PUT, PATCH, DELETE, HEAD, OPTIONS. Paths are exact matches; `:` and `*` are literal.
- **Handler:** a Hono `Context` (`c.json`, `c.req.json()`, `c.req.raw.signal`).
- **Auth modes:**
  - `"token"`: header `x-bb-plugin-token: <token>` or `?token=`.
  - `"local"`: a bb-app origin or no Origin, plus a signed-in caller. **Anyone counts as signed in while "Require sign-in" is off.**
  - `"none"`: no check.
- **Context:** bb's own `/api/v1/*` and `/ws` currently answer on loopback with no credentials [VERIFIED: built/ran]. The plugin token is still the right contract because it keeps working when sign-in is enabled.
- **Reload:** WebSockets close with **1012** on reload, disable or removal. The helper must reconnect with backoff.
- **SSE:** a streaming `Response` from a route is undocumented [ASSUMED]. Prefer the documented WebSocket.
- **Fake-host result:** `GET /snapshot` returned 200 with correct counts. `/events` sent `hello` plus a `settled` push after `thread.idle` [VERIFIED: built/ran].

### 6.2 Token handover [VERIFIED: built/ran]
- `(await bb.sdk.plugins.token({ pluginId: bb.pluginId })).token` returns the token. `{ rotate: true }` rotates it and invalidates the old one. The CLI equivalent is `bb plugin token <id> [--rotate]`. The token is stored in `~/.bb/plugins/<id>/secrets/`.
- **Pass it on stdin as the first JSON line**: `{"baseUrl","token","pluginId"}`. argv and env are visible in `ps eww`, so avoid them.
- **Proven end to end.** The compiled, ad-hoc-signed `ProbeHelper.app` read the handshake, set `x-bb-plugin-token` and got **200** from a loopback mock with the right token and **401** with a wrong one. Plain `http://127.0.0.1` from an `LSUIElement` bundle was not blocked by ATS.
- On 401 the helper should exit with a distinct code so the supervisor respawns it with a fresh handshake [ASSUMED design].

### 6.3 Background service lifecycle [DOCS][VERIFIED: built/ran in fake host]
```ts
bb.background.service("helper", { async start(signal) { await superviseHelper({ signal, ... }); } });
```
- **Start:** after the factory completes.
- **Abort:** `signal` aborts on reload, disable, removal or shutdown. The service must resolve within **5 s**, or the plugin is marked degraded.
- **Crash:** a crash, meaning a throw out of `start`, restarts it with capped exponential backoff.
- **Child supervision inside the service** (`src/helper.ts`):
  - spawn with `stdio: pipe`
  - race {child exit → backoff 1 s→60 s and respawn | restart request | abort}
  - stop = `stdin.end()` + SIGTERM, then SIGKILL after 3 s
  - pid file in `files/`
- **Measured** [VERIFIED: built/ran]:
  - shell child up in about 100 ms
  - `bb probe restart` swapped the pid (`restarts:1`, `lastExit` recorded)
  - after `abort()` the service resolved in **4–6 ms** with the child gone
  - the Swift helper exited 0 on stdin EOF (`"stdin closed; exiting"`)
- **Orphan safety.** If bb dies hard (SIGKILL or crash), no dispose hook runs. The helper's stdin EOF watcher is the guarantee, and it was observed. Also clean up a stale pid from `helper.pid` on start.
- **Real process tree** [VERIFIED: ran `ps`]:
  - `bb.app` → `bb-app-bridge.mjs` → `server/dist/index.js` (the plugin server)
  - the third-party island helper is a direct child of that server process
  - the host daemon `host-daemon/dist/daemon-bundle.mjs` is a sibling
  - the server `PATH` contains `/usr/bin`, so `xcrun`, `swiftc` and `codesign` resolve.

### 6.4 Compile the bundled Swift at start; cache by source hash [VERIFIED: built/ran]
- **Where:** `<bb.storage.experimental_directory()>/native/<hash>/<Name>.app`. Uninstall deletes it.
- **Key:** `sha256(xcrun swiftc --version + every native/ file path and bytes)`, first 16 hex characters. The pipeline:
  1. build into `.tmp-<hash>-<pid>`
  2. sign
  3. verify
  4. `rename` atomically
  5. delete other hashes
- **Tool:** `xcrun swiftc -O -parse-as-library -target arm64-apple-macos14.0 -o <App>/Contents/MacOS/<Name> native/Sources/*.swift`, plus a generated `Info.plist` (`CFBundleIdentifier`, `CFBundleExecutable`, `CFBundlePackageType APPL`, `LSUIElement true`, `LSMinimumSystemVersion`).
- **Timings:**
  - Plain `swiftc`, one AppKit file: **3.3 s cold, 0.7 s warm**. The cache hit costs 93 ms, almost all of it `swiftc --version`, which can be memoized.
  - SwiftPM `swift build -c release --scratch-path …`: **34.6 s cold** (the manifest compile dominates) and 0.4 s warm.
  - Prefer plain `swiftc` over a flat file list unless you need SwiftPM resources or targets.
- **Signing:** `codesign --force --sign - --timestamp=none <App>.app` then `codesign --verify --strict`. The arm64 linker already ad-hoc signs (`flags=0x2(adhoc)`). The bundle signature also seals `Info.plist`.
- Pass `signal` to `execFile` so a reload kills a running compile. Compile inside the service, never in the factory, which has a 30 s box.
- **Requirement:** Xcode CLT, present here (Swift 6.3.3). On a missing toolchain, call `bb.status.needsConfiguration("Install Xcode Command Line Tools: xcode-select --install")`.

### 6.5 Clean stop on disable, uninstall and bb quit [DOCS][VERIFIED: built/ran in fake host]
- **Disable, remove, reload and server shutdown** all abort the service: SIGTERM plus stdin EOF to the helper, then dispose hooks.
- **bb quit** runs the same sequence in normal shutdown. On a hard kill the helper self-exits on EOF.
- **Uninstall** additionally deletes `files/` (build cache) and `secrets/` (token).
- There is no uninstall-specific hook. The helper must not keep its own login item or LaunchAgent, so nothing survives removal.

### 6.6 Alternative: a `bb.host` daemon entry [DOCS]
- Declare `bb.host`, `experimental_defineHostEntry({contract, handlers, dispose})` and `bb.hosts.experimental_client(...)`.
- The worker is lazy and stops after 5 min idle unless a handler takes `context.experimental_retainWorker()`.
- Calls time out after 30 s, `dispose` gets 5 s, and `experimental_killProcessesWithCwdUnder` is available.
- **Only worth it if the server ever runs off this Mac**, because the notch must run where the screen is. Keep the supervisor as a pure module so it can move into a host entry later.

---

## 7. CLI, notifications, sounds, AI one-liners

### 7.1 CLI [VERIFIED: built/ran in fake host]
```ts
bb.cli.register(defineCli({
  name: "<name>", summary: "…",
  commands: {
    status:  cliCommand({ summary: "…", options: { json: { type: "boolean", description: "…" } }, run: ({options}) => ({ exitCode: 0, stdout: "…" }) }),
    restart: cliCommand({ summary: "…", run: () => ({ exitCode: 0, stdout: "restart requested" }) }),
    snapshot: cliCommand({ summary: "…", options: { limit: { type: "integer", min: 1, max: 100, default: 10, description: "…" } },
                           run: async ({ options }, ctx /* {cwd?,threadId?,projectId?,signal?} */) => ({ exitCode: 0, stdout }) }),
  },
}));
```
- **Rules:**
  - One top-level command per plugin, `[a-z0-9-]+`.
  - Command keys may contain spaces for subcommands (`"account add"`).
  - An integer option **requires `min` and `max`**, which `tsc` enforces.
- **Free behaviour from `defineCli`:** typos get "Did you mean" (`unknown option '--limt' (Did you mean --limit?)`, exit 1 plus usage), `--help` works at every level, and `--json` gives an error envelope.
- `run` executes on the server, and output is capped at 32 MiB.
- **Name collisions:** a clash with a core command makes the plugin answer only to `bb plugin run <id> …`. Current core names: browser, control, status, settings, project, prompt-history, provider, machine, server, terminal, environment, file, theme, plugin, marketplace, skill, guide, core, diagnostics, voice. Installed plugins already own asana, automation, git, pull-request, island, project-folders, prompts, workflows, and others.
- **Agents** discover commands through the generated `plugin-commands` skill, which lists `summary` and usage. Also ship `skills/<name>/SKILL.md`.

### 7.2 Notifications [VERIFIED: ran `bb plugin rpc list`][DOCS]
```ts
await bb.sdk.plugins.callRpc({ pluginId: "push-notifications", method: "notifications.send",
  input: { title, body, threadId }, outputSchema: z.object({ ok: z.literal(true), channels: z.array(z.enum(["web","desktop","mobile"])) }) });
```
- Title and body are cut to 80 and 180 characters. A click opens the thread.
- Also available: `threadNotifications.list({threadIds})` and `.set({threadId, level})`. Respect `muted` and `input-only` per thread to stay consistent with bb.
- The notch should notify **instead of** bb's banners, not in addition. The user's push config is desktop-only.

### 7.3 Sounds
- **There is no sound API in any SDK declaration** [VERIFIED: source, grep]. Play sounds in the helper (`NSSound(named:)` or bundled `.caf` files through `AVAudioPlayer`). Gate them with a setting and with Focus / Do Not Disturb.

### 7.4 AI one-liners ("что сейчас делает", in Russian)
- **Plugins cannot call bb's selected AI service.** `bb.experimental_aiServices.register` only lets a plugin *provide* titles, commits or voice. `system.testAiService({task:"thread-title"|"commit-message"})` runs bb's fixed prompt, so it does not fit [VERIFIED: source].
- **Default: deterministic one-liners** from `item/started` (§3.3) and `backgroundTasks[].description`. They cost nothing, are instant and are already partly in Russian (`description` for Claude). Thread titles are already "category: Title" from the user's `thread-names` plugin.
- **Optional bb cloud completion.** The same path the user's `thread-names` plugin uses in production:
  ```ts
  await bb.sdk.plugins.callRpc({ pluginId: "bb-account", method: "bb-account.v1.fetch",
    input: { target: "api", method: "POST", path: "/api/ai/v1/complete", body: { prompt }, timeoutMs: 6500 },
    outputSchema });  // → { status, body: { text } }
  ```
  The schema is from `bb plugin rpc inspect bb-account bb-account.v1.fetch` [VERIFIED: ran]. Readiness comes from `callRpc({pluginId:"bb-ai", method:"overview"})` [VERIFIED: source of thread-names]. Quotas and cost are **unknown** [ASSUMED]. Under the user's rules this needs an explicit cost check and approval before use. Not called here.
- **Rejected options:**
  - `threads.experimental_regenerateTitle`, because it rewrites the title.
  - Spawning hidden summarizer threads: heavy, and they add to thread clutter.
  - Calling `claude -p` or `codex exec` directly: paid, slow.

---

## 8. Probe plugin `/tmp/notch-scratch/bb-plugin-probe` (not installed)

| File | What it proves |
|---|---|
| `package.json` | headless manifest; `engines {bb:">=0.52", bbPluginSdk:">=0.6.255"}`; SDK exact devDependency |
| `server.ts` | 4 settings (boolean, select with labels, number with zod, select); `GET /snapshot` and `GET /health` with `auth:"token"`; `/events` WebSocket; `interaction.pending` and `experimental_thread.settled` → WS push; `background.service("helper")`; `defineCli` `probe status\|restart\|snapshot`; `onChange` → restart |
| `src/snapshot.ts` | pages `threads.list` (200 per page) plus `projects.list({includePersonal:true})` → ranked rows (needsInput, unread, running, pinned) and counts |
| `src/helper.ts` | plugin-root discovery, source hash, `swiftc` build → `.app` → ad-hoc sign → atomic publish; supervisor with backoff, restart and graceful stop; stdin handshake |
| `native/Sources/main.swift` | `LSUIElement` AppKit helper: reads the handshake, optionally GETs `/snapshot` with the token, exits on stdin EOF or SIGTERM |
| `test/fake-host.ts [swift]`, `test/settings.ts` | drive everything through `@get-bb/plugin-sdk/testing` `createFakePluginHost` |

Commands run, all passing:
```
bb plugin new probe                                   # scaffold; installs SDK 0.6.255
npx tsc --noEmit -p .                                 # exit 0
bb plugin build                                       # dist/server.js 215 KB + map + server.meta.json
bb plugin types --check                               # pin 0.6.255 == host 0.6.255
node --experimental-strip-types --no-warnings test/fake-host.ts         # shell child
node --experimental-strip-types --no-warnings test/fake-host.ts swift   # real Swift build (3.3 s), spawn, restart, stop
node --experimental-strip-types --no-warnings test/settings.ts          # schema rejection + onChange restart
```
The fake host has limits: HTTP auth is recorded, not enforced; services run only when driven; `bb.sdk` is stubbed. Live install remains to be checked for:
- token enforcement
- `bb.sdk.subscribe` inside a plugin
- `threads.open` focus behaviour
- reload, disable and quit teardown against the real server

---

## 9. Room for voice later (do not build now)
- **Transcription:** `bb.sdk.system.transcribeVoice({ file: Blob, prompt?, signal? })` uses the user's selected voice service, currently `provider-codex` [VERIFIED: source][VERIFIED: ran `GET /system/ai-services`]. The helper can capture audio and the plugin can transcribe it through bb.
- **Microphone permission** depends on which process macOS treats as responsible:
  - bb.app has `NSMicrophoneUsageDescription` and the `com.apple.security.device.audio-input` entitlement under hardened runtime [VERIFIED: ran `plutil`/`codesign`].
  - A helper spawned as a child of the bb server is likely attributed to bb.app as the responsible process for TCC prompts [ASSUMED].
  - Launching through LaunchServices (`NSWorkspace.openApplication`) gives the helper its own TCC identity. It then needs its own usage string, and parent-death detection must switch from stdin EOF to a WS heartbeat or `DispatchSource.makeProcessSource(pid:eventMask:.exit)`.
  - Ad-hoc signatures change on every rebuild, so TCC grants may reset [ASSUMED]. Rebuild only when the source hash changes, and consider a stable local signing identity before voice work.
- The user already runs a separate `~/Applications/BB Voice.app` (pid 1854) [VERIFIED: ran `ps`]. Check what it does before designing the wake word, to avoid two microphones fighting.

## 10. Open items for the first build slice
1. Live-check `bb.sdk.subscribe("thread:changed")` from a plugin service, its message rate with 5–10 active threads, and reconnect behaviour.
2. Check focus: `threads.open` plus `NSRunningApplication.activate()` / `yieldActivation` from an accessory app after a click on a non-activating panel. Compare with the `appOverlay` + `bbDesktop.focusWindow()` fallback.
3. Confirm `auth:"token"` returns 401 without the token on the real server, and the WS 1012 close and reconnect on `bb plugin reload`.
4. Find out what `send(mode:"auto")` does after `deny` on a plan, for Claude Code and for Codex.
5. Get a CLI name and plugin id that collide with nothing above (the new product name is still undecided).
