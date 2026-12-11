# Study: the third-party "island" bb plugin (read-only teardown)

Subject: `island@0.1.0`, github.com/nikushiks/bb-plugin-island, commit `07ebc70` (first and only commit,
"Initial release of BB Island v0.1.0", 2026-12-11). Installed read-only copy:
`/Users/work/.bb/plugins/cache/git/github.com/nikushiks/bb-plugin-island/07ebc7046b52d72a360659aa07378aa2f80bdf0c`
(referred to below as `$P`). Data dir: `~/.bb/plugins/island/`.

Purpose of this document: learn what users value and what to do better for a **from-scratch** notch
companion. Nothing here is a spec to copy. Names, code, sprite, palette, metrics and copy text of island
must not be reused. The island code itself says its pixel sprite is modelled on the one at vibeisland.app,
and its palette matches Vibe Island's public site (`PixelPetView.swift:3`, `Ink.swift:10`). So its visual
identity is borrowed from a commercial product too, which is one more reason to design our own.

Method: read every source file (TS 2 177 lines, Swift 3 459 lines, 3 test files, 18 tests), the four
marketplace screenshots, the live helper (`bb plugin list`, `bb island status --json`, `bb island snapshot`,
`ps`, data dir, logs) and the install thread `thr_wpmt4f8n7p` (its log is in `/tmp/notch-scratch/`).
Nothing was installed, enabled, reloaded, messaged or restarted.

---

## Кратко (RU)

- island — это плагин bb (TS) плюс нативное приложение на Swift (AppKit + SwiftUI). Приложение рисует «ушки»
  по бокам чёлки: слева пиксельный зверёк, цвет которого показывает состояние, справа счётчик. При наведении
  или по ⌥Space открывается панель со списком тредов. В ней можно ответить на запрос разрешения, на вопрос
  или на ревью плана. Тосты и звуки сообщают о завершении и ошибках.
- Связь: плагин отдаёт `GET /snapshot` (полный снимок), SSE `GET /events` (только номер ревизии), long-poll
  `GET /wait` и `POST /actions/*`. Токен передаётся через stdin, соединение работает только по loopback.
- Состояние выводится в плагине. Сначала опрос всех тредов раз в 15 с, затем события bb и дочитывание
  таймлайна каждого видимого треда. «Тихое завершение» ждёт 2,5 с и проверяет, что у треда не осталось
  workflow, фоновых задач, детей и очереди.
- Обработчик на 74,2 с — это CLI-команда `bb island rebuild`. Она синхронно собирает Swift-приложение
  (`swift build -c release` и codesign). Запуск в 14:34:29, бандл готов в 14:35:43.
- Для Сергея главные минусы такие. Дочерние треды показываются отдельными строками и дублируются в
  «subtasks» родителя. Проект не виден: в строке всегда показан провайдер. Интерфейс только на английском.
  Нет пакетной уборки Done, поиска и клавиатурной сортировки. По умолчанию тред открывается при наведении.
  При частых событиях дочитывание таймлайнов нагружает сервер. Панель попадает в запись и демонстрацию
  экрана. Сборка требует Swift 6, а её логи не сохраняются: 278 МБ мусора, ошибки без текста.

---

## 1. User-facing feature inventory

### 1.1 Surfaces ("layers")
The helper is a single borderless panel whose content switches between layers (`IslandPresentation.swift:4`):

| Layer | What the user sees | Size (notched display) |
|---|---|---|
| collapsed | Two "ears" flanking the camera housing: companion (left), count badge (right). Notch area stays black. | notch width + 2 × 32 pt, notch height, plus a 9 pt concave "shoulder" fillet each side |
| toast | Ears plus a strip under the notch: status dot, thread title, alert summary, ↗. Clicking opens the thread (or its request card). Queue of up to 32 toasts, each shown for 4.5 s by default. | ≥308 pt wide, notch + 34 pt |
| flash | A 1.1 s confirmation drop ("Allowed", "Denied", "Approved", "Rejected", "Sent", "Skipped") after an action; then the next pending card, the list, or collapse. | ≥248 pt, notch + 30 pt |
| overview | Hover panel: header ("N waiting" / "N live" / product name, plus mute / pin / gear), filter pills, one promoted "hero" card, compact rows below; scrolls after 290 pt. | 364 pt wide (min notch + 180), height measured |
| approval / question / plan / generic | One request at a time, with a "‹ Sessions" back link, "‹ 1/2 ›" stepper across all pending requests, and "open in BB" ↗. | plan layer 448 pt wide |
| settings | Inline tabbed settings (Display / Behavior / Sounds / About). | panel |

On a display **without** a notch it becomes a floating capsule 6 pt below the top edge: 212 × 30 pt with the
lead thread's title and the badge when anything is non-idle, otherwise a 64 × 26 pt pill holding just the
companion (`NotchWindowController.swift:156-158`).

### 1.2 Thread states and how they look
Priority order (`tracker.ts:14-22`), used for sorting and for picking the "lead" thread that drives the
companion:

1. `needs_plan` – a plan review is pending (purple; companion "breathes" its glow)
2. `needs_approval` – permission request (orange; companion hops, with an exclamation spark)
3. `needs_answer` – question / MCP form / any other pending interaction (cyan; gentle bob)
4. `failed` – thread in `error` and either unread or failed in the last 24 h (red; companion dims, no antennae)
5. `running` – active/starting/stopping, **or** idle but still waiting on async work (see 2.3). Two activity
   flavours: "working" (blue; walking) for edits and commands, "exploring" (purple; eyes scanning) for
   reads, searches and plan steps. A thread that is waiting on async work always reads as "exploring", and
   its status line names what it waits on: "Workflow running", "Waiting on 2 subtasks", "Queued next turn"…
6. `done_unread` – idle, unread, attention in the last 24 h (green; bouncing, blinking)
7. `idle` – everything else (grey; occasional blink). Capped at `maxIdleThreads` (default 6) most recent.

The collapsed **count badge** shows one thing (`IslandSurface.swift:183-218`): the number waiting (cyan if
they are all questions, otherwise orange). If nothing waits, it shows unread failures (red), then the
running count (white), then a green ✓ for unread completions, then a faint dot.

### 1.3 Overview panel contents
- Header: "N waiting" (pulsing orange dot) / "N live" / product name; icons for mute, pin, settings.
- Filter pills: All · Needs (needs_* + failed) · Live (running) · Done (done_unread) with counts. A pill is
  hidden when it would be empty.
- **Hero card** (first match, or the row chosen with ↑/↓ or a row's chevron): companion, title, first tag,
  age (live mm:ss clock for running), "You: <last prompt>", a status line (activity line, error, reply
  preview or the request summary), context-window % (orange ≥85 %), "N bg" background tasks, an
  "Answer →"/"Review →" button, and a collapsible list of up to 12 subtasks (child threads, each with a dot,
  title and model; click opens the child). Hover reveals: quick reply, stop, retry (failed), mark read and
  archive.
- **Mini rows**: dot (pulsing when it needs you), title, first tag, age. Hover reveals: show details, quick
  reply, mark read and stop. A done_unread row shows the reply preview on hover.
- Empty state: sleeping companion + "All clear" / "No live threads" / "Nothing here".
- Quick reply: an inline text field under the hero. ⌘↩ or Return sends; Esc closes.
- Keyboard hint footer ("↑↓ switch esc close") only when opened from the hotkey.

### 1.4 Request cards (answerable from the notch)
- **Permission** (`AttentionDeck.swift:59-113`): tool name + first line of the command/path (mono). For file
  edits there is a line-numbered unified diff (≤400 lines, ≤1 200 chars per line, "+a −r", "preview
  shortened"). For a long command or permission grant there is a scrollable block. Extra decisions (e.g.
  "Allow for session") appear as chips. Deny ⌘N / Allow ⌘Y.
  Subjects handled: command, file_change, permission_grant (fs read/write and network), tool_use.
- **Question** (`:117-215`): covers provider `user_question` kinds, bb's built-in AskUserQuestion plugin,
  and Codex/Claude MCP elicitation forms (boolean → Yes/No; number and integer with bounds; string with
  length limits; enum; multi_enum with item limits). Questions are numbered options with ⌘1…⌘9. A single
  choice on a single question submits immediately. "Other answer…" gives free text. Multi-question requests
  get tabs and Next/Submit ⌘↩. Skip (cancel) is offered only for the plugin and MCP kinds.
- **Plan review** (`:219-263`): a Markdown subset (headings, bullets, numbered lists, code fences, rules,
  inline code; links disabled), ≤32 KB, and the buttons Reject ⌘N · Feedback · Approve ⌘Y. "Feedback"
  sends a normal message with `queue-if-active` and **leaves the plan pending**.
- **Generic**: title + subtitle + "This request uses its own controls in BB" + "Open in BB".
- Errors stay on the card (red message bar, 8 s); success shows a green bar for 2.2 s or a flash.

### 1.5 Gestures
- Hover over the ears (plus a 2 pt lip below them) for 180 ms (setting, 80–600) → expand; leave for
  260 ms → collapse unless pinned, editing, a menu is open, a flash is showing, or within 1.5 s of an action.
- Click on the collapsed island → expand. Click anywhere outside → collapse, unless pinned.
- **Hover-to-open done** (default ON): resting 0.4 s on a done_unread row (after a 0.24 s guard since
  expansion) fills a thin green bar, then **opens that thread in bb and activates the bb app**. Each
  thread/update fires only once.
- Row/hero click: open in bb (or jump to its pending card). Subtask click: open child.
- Toast click: open the thread, or the card for request alerts.
- Attention alerts (approval/question/plan) **auto-expand** the panel straight onto that card (default ON),
  without taking keyboard focus.

### 1.6 Keyboard
- ⌥Space global toggle (Carbon `RegisterEventHotKey`, fixed chord, cannot be changed). If it is taken,
  only the menu item tooltip says so.
- Esc closes one layer at a time: inline editor, then settings, then the panel.
- ↑/↓ moves the hero in the overview (only when the panel has key focus, i.e. opened by hotkey or click).
- ⌘Y / ⌘N allow-approve / deny-reject; ⌘1–⌘9 pick options; ⌘↩ next/submit/send.
- No Enter-to-open, no archive/mark-read keys, no filter keys, no search, no j/k.

### 1.7 Menu bar item
A template capsule icon followed by the "waiting + running" count. The menu has Toggle Island (⌥Space),
Pin/Unpin, Mute Sounds, Panel Look ▸ Black / Liquid Glass, Open BB, Settings…, and Quit Helper.

### 1.8 Settings (stored as bb plugin settings; editable in bb or inline)
- Display: panel look (Black / Liquid Glass with "darkness" 25–95 %, default 68 %); screen (Notch / Cursor
  / Primary); pixel companion on/off (off → glowing dot); hide when idle; menu bar icon; subtasks; context size.
- Behavior: expand on attention; hover to expand + delay; open done on hover; toast duration 0–15 s;
  recent idle threads 0–20.
- Sounds: mode Soft (default) / 8-bit / System / Custom / Off; volume (default 18 %, perceptual curve);
  mute when bb is focused (default off); custom folder; per-event toggle + ▶ preview for Permission,
  Question, Plan review, Completed, Failed.
- About: version, connection state, PID, revision, hotkey, "Loopback only · token header", and "Disable…"
  (two-step confirm, which sets `nativeEnabled=false`).
- The settings schema has 24 keys. Defaults are duplicated by hand in TS (`settings.ts`) and Swift
  (`Models.swift:11-67`).

### 1.9 Sounds
- Soft: two- or three-note sine chimes with a warm second partial, 15 ms attack, short exponential tail
  and slight stereo spread. Each kind has its own interval: completed rises, error falls.
- 8-bit: band-limited square arpeggios. System: Pop / Bottle / Glass / Tink / Basso. Custom:
  `approval|question|plan|completed|error` with extension `.wav/.aiff/.aif/.caf/.m4a/.mp3`, local and ≤8 MB.
- The same thread+kind will not play twice within 1.5 s. Sounds stay quiet for 5 s after wake or unlock.
  While the screen is locked, alerts are deferred (≤32) and replayed on unlock. macOS Focus / Do Not
  Disturb is **not** consulted.

### 1.10 External displays / multi-display
- "Notch" mode chooses the first screen that has a notch (safe-area top inset and both auxiliary top areas)
  and otherwise falls back to the first screen. Lid open + external monitor → the island stays on the
  laptop even if you work on the external screen. Lid closed → capsule on the primary screen.
- "Cursor" mode follows the screen under the mouse; it checks every 0.45 s with a timer.
- "Primary" mode: always the first screen.
- The panel joins all Spaces and also shows over full-screen apps.

### 1.11 Screenshots (marketplace, 1480 px wide, synthetic data)
- `collapsed.png`: dark menu bar. Left of the camera is an orange pixel creature with an exclamation mark;
  on the right, an orange rounded "2" badge. The ears fill the notch-coloured band. Menu bar items are not
  covered.
- `overview.png`: a black panel hangs from the notch. The header has an orange dot "2 waiting", and the
  speaker, pin and gear icons sit to the right of the camera. Pills: All · Needs 2 · Live 2 · Done 1. The
  hero is a blue sprite, "Fix auth token expiry check" [Claude] 14:01, "You: Reject expired JWTs…", a blue
  "Editing src/auth/middleware.ts" 34 %, and "› 1 subtask •". Four rows follow, each with a coloured dot,
  title, provider tag (Claude, Claude, Gemini, Codex) and age.
- `approval.png`: "‹ Sessions … ‹ 1/2 › ↗". "• Permission Request api-server · Enforce JWT expiration",
  "⚠ Edit src/auth/middleware.ts", a 6-line diff with line numbers and red/green rows, "+4 −1", then wide
  Deny ⌘N (grey) and Allow ⌘Y (white) buttons.
- `question.png`: "Claude asks web-app · Run billing schema migration", the question "Which environment
  should migration 0042 run against?", three teal numbered options with descriptions and ⌘1–⌘3 hints,
  "✎ Other answer…", and a centred Skip.
- Live capture from the install thread (`thr_wpmt4f8n7p/notch.png`): the real collapsed island on this
  Mac, with a grey idle sprite left of the camera and a faint dot to the right. The menu bar extra to the
  right of the notch (a calendar item "Handling Negative C… in 25m") sits only a few points from the right
  ear. The island **appears in `screencapture` output**, so it also shows up in screen recordings and
  screen shares.

---

## 2. Architecture

### 2.1 Processes and files
```
bb server ── plugin host ── server.ts (TS, runs inside bb)
                │  tracker.ts      state derivation (events + polling)
                │  http.ts         loopback HTTP routes (bb.http.route, auth:"token")
                │  revisions.ts    revision counter, SSE stream, long-poll
                │  interactions.ts normalise + answer pending interactions
                │  native-service.ts  build / sign / spawn / supervise helper
                └─ child process: ~/.bb/plugins/island/files/BBIsland.app (Swift 6, LSUIElement accessory)
                      IslandClient (URLSession) ⇄ /api/v1/plugins/island/http/*
```
Data dir contents: `BBIsland.app` (3 MB), `.swift-build/` (**278 MB**, never cleaned), `native.sha256`,
`helper.pid`, `helper.lock`; `logs/plugin.log` holds a single line, "loaded version 0.1.0".

### 2.2 Plugin ↔ helper contract
- `GET /snapshot` returns `{revision, settings, threads[], alerts[]}`. Every thread is fully denormalised:
  title, project, provider, model, reasoning, status, activity kind and line, last prompt, last reply
  preview, error, context usage, background-task labels, ≤12 subtasks, normalised interactions (with diff
  and plan text). Alerts are a ring of the last 48 `{id, threadId, kind, summary…}`; the helper fires the
  ones with `id >` the last it saw, and on (re)connect it takes a quiet baseline.
- `GET /events` is SSE. It only ever sends `data: <revision>`, plus a heartbeat every 20 s. On each new
  revision the helper re-GETs the whole snapshot.
- `GET /wait?afterRevision&timeoutMs` (≤30 s) is the long-poll used for 60 s after any stream failure;
  after that the helper tries SSE again. Reconnect backoff is 0.5–8 s.
- `POST /actions/{open, stop, archive, mark-read, retry, reply, respond, settings}` take a JSON body
  (≤128 KB) validated with zod. `respond` payloads are `decision | answers | cancel | feedback`. Failures
  return 409 with a generic "BB could not complete …".
- Auth: the bb route is declared with `auth:"token"`; the handler also requires a `127.0.0.1` host, a
  loopback peer, no `Forwarded`/`X-Forwarded-For`, no `?token=`, and an `x-bb-plugin-token` header.
  The token comes from `bb.sdk.plugins.token`. It is written once into the child's **stdin** as
  `{endpoint, token, lockPath}` and is never put in argv or on disk. The helper rejects non-loopback
  endpoints, refuses redirects, and uses an ephemeral URLSession with no cache, cookies or proxy.
- The helper reports `x-island-applied-revision` on each request. The plugin records the last-seen
  time/transport/revision for `bb island status`, which is why that status shows the client one revision
  "behind".
- The contract is mirrored by hand: `lib/contract.ts` ↔ `Models.swift`, with no version field. The Swift
  settings decoder tolerates missing keys.

### 2.3 How state is derived (tracker.ts)
- **Sources**
  1. *Reconcile* runs at start and then every **15 s** (`tracker.ts:781`). It lists **all** non-archived
     visible threads in pages of 100 (315 here, so 4 pages) plus all projects. Next it lists descendants
     (including hidden workers) of the threads currently shown and lists any missing descendants. It
     prunes deleted rows, then runs *enrich*.
  2. *Events*: `thread.created/active/idle/failed/archived/deleted/unarchived`, `interaction.pending`,
     `experimental_thread.events` (every new event sequence), `experimental_thread.read`,
     `experimental_thread.settled`, `turn.failed`. Each one upserts the row, publishes, and schedules
     enrich with a 550 ms debounce. Tombstones and per-row epochs keep stale list pages from bringing
     archived threads back.
  3. *Enrich*: for every shown thread **and every shown subtask**, with 3 in parallel, it reads pending
     interactions and then `threads.timeline` (last 3 segments, nested rows, deferred content unless a
     file-change approval needs its diff), `events.list` (the last `client/turn/requested`, to get model,
     reasoning and the last user prompt), `threads.context` (token usage) and background tasks. Results
     are cached under a key that includes the **latest event sequence**, so a streaming thread is re-read
     on every debounce cycle. After that it runs `refreshWaits`.
  4. *Waits*: for idle threads touched in the last 6 h, it calls the **workflows plugin RPC**
     `workflowActiveRuns` and `experimental_backgroundTasks.list`, with a TTL of 8 s and a 2 s timeout
     that fails open. If the workflows plugin does not answer, it backs off for 60 s.
- **Classification** (`classify`, `tracker.ts:77-96`): a pending plan > approval > any pending/flagged
  interaction > error (unread or <24 h) > active/starting/stopping > idle-but-waiting > idle & unread &
  <24 h → done_unread > idle.
- **"Still running" when idle** (`asyncWait`): the thread counts as running if it has active workflow runs
  (named, with phase), running or pending background tasks, the activity counters for workflows /
  background agents / background commands, active or pending child threads, or queued work waiting.
- **Quiet completion** (`noteState` / `scheduleSettle` / `verifySettle` / `shouldChime`):
  - active → idle arms a **2.5 s** settle timer; entering error arms **1.5 s**; going active again or
    being read cancels the timer.
  - When the timer fires, the plugin re-reads the row (2 s timeout), re-lists interactions, re-reads waits
    and the family, and then decides:
    - completed chime only if: visible, idle, unread, no pending interaction, nothing in flight, non-empty
      reply text, **root thread** (no parent and no lifecycle owner), and not started by the workflows
      plugin;
    - error alert only if still in error and no retry is queued.
  - An async wait finishing on an idle unread thread also triggers a settle (the "workflow finished"
    case). Alerts are keyed `settle/<statusChangedAt>` so each one fires once.
- **Activity kind** is a regex heuristic over the last timeline work row. "Exploring" covers commands
  starting with `rg|grep|ls|cat|git status|…`, tools named `read|search|fetch|plan|…` (after stripping
  `mcp__x__`) and the work kinds file-read/search/web. Everything else is "working".
- **Publish**: rebuild the full thread array, `JSON.stringify` it, compare it with the last digest, and
  bump the revision if it differs.

### 2.4 Polling vs events, in short
Events drive latency, and polling (15 s full list + per-thread enrichment) drives correctness. The helper
is push-notified by revision only and always pulls the full snapshot.

### 2.5 Answering interactions
`respondToInteraction` re-fetches the interaction and requires it to still be pending for that thread. It
re-normalises the interaction, then:
- approvals → `interactions.resolve` with a `decision` (only the decisions offered); grants are rebuilt
  from the request: permission_grant → its fs and network grants; allow_for_session → the session grant.
- `user_question` → `resolve {kind:"user_answer", answers}`.
- AskUserQuestion plugin → `respond {answers}` or `cancel`.
- MCP forms → `respond {action:"accept", content}`, with values coerced and bounds checked.
- plan feedback → `threads.send(queue-if-active)`; the plan is not resolved.
Answers are validated (required, single vs multi, known option ids, free text allowed).

### 2.6 Opening bb on a thread
The helper POSTs `/actions/open`, the plugin calls `bb.sdk.threads.open({threadId, file:null})`, which
tells connected bb apps to navigate. The helper then collapses (unless pinned) and activates bb:
`NSApp.yieldActivation(to:)` + `activate()` on the running app found by bundle id (read from the
hard-coded `/Applications/bb.app`, fallback `dev.bb.desktop`), or launches that path.

### 2.7 Notch geometry, window and hover tricks (NotchWindowController.swift)
- **Notch detection**: `safeAreaInsets.top > 0` and `auxiliaryTopLeftArea` / `auxiliaryTopRightArea` both
  present. The width of the camera housing is the gap `right.minX − left.maxX` (capped at 45 % of the
  screen), the centre is the midpoint of that gap, and the height is `safeAreaInsets.top`, clamped
  18–64 pt. The panel re-runs this on `didChangeScreenParametersNotification`.
- **Window**: a `NSPanel` subclass, `[.borderless, .nonactivatingPanel]`, `canBecomeKey = true`,
  `canBecomeMain = false`, `becomesKeyOnlyIfNeeded`, `hidesOnDeactivate = false`, clear and non-opaque, no
  system shadow (shadows are drawn in SwiftUI), `animationBehavior = .none`, level `statusBar + 1`,
  collection behaviour `[.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]`. The app
  runs with `.accessory` activation policy (no Dock icon). Text fields work without activating the app.
- **Shape**: one custom `Shape` whose top edge sits on the bezel, with quadratic "shoulder" fillets, an
  animatable corner radius, and a hairline gradient rim. Liquid Glass uses `.glassEffect` on macOS 26,
  otherwise `NSVisualEffectView(.hudWindow)` with a dark veil on top.
- **Animation**: a two-phase grow. The panel frame is resized synchronously with CA actions disabled, so
  the visible shape stays pixel-locked; on the next runloop turn the SwiftUI size and layer spring.
  Collapse springs inside the old canvas and the frame shrinks 520 ms later. Content heights are measured
  with a preference key, and layer swaps cross-dissolve with a slight scale, blur and offset. The app
  honours Reduce Motion.
- **Click-through**: the window is bigger than the visible shape (shadow margins). While the pointer is
  outside the shape, `ignoresMouseEvents = true`, driven by a global + local `mouseMoved` monitor that is
  only installed while margins exist. Hover detection uses an `NSTrackingArea` (`.activeAlways`) plus the
  same monitors. A global mouse-down monitor collapses the panel on outside clicks. A local keyDown
  monitor handles Esc and the arrow keys. None of these require Accessibility permission.

### 2.8 Hotkey
Carbon `InstallEventHandler` + `RegisterEventHotKey(kVK_Space, optionKey)` registers exactly one chord, so
no input-monitoring permission is needed. It is hard-coded.

### 2.9 Build / sign / launch / supervise (native-service.ts, build.sh)
1. Locate `native/` by walking up from `import.meta.url`, or from a `path:` plugin source.
2. SHA-256 over `Package.swift`, `build.sh` and `Sources/**/*.swift`. Rebuild if it differs from
   `native.sha256`, if the binary is missing, or if forced.
3. `bash build.sh <dataDir>`: restricted PATH/HOME/LANG env, a module cache inside the scratch dir,
   `xcrun swift build -c release --disable-sandbox …`, then a second `swift build --show-bin-path`. It
   assembles the `.app` with a generated Info.plist (`LSUIElement`, macOS 14 minimum), signs it ad hoc
   (`codesign -s -`), runs `codesign --verify --strict`, and swaps the bundle in atomically. Timeout
   180 s. **stderr is discarded**: any failure becomes "Swift build or bundle signing failed".
4. Spawn the binary with `stdio: [pipe, ignore, ignore]` (**helper logs go nowhere**), write the pid file,
   and send the JSON line on stdin. The helper takes an exclusive `flock` (single instance) or exits 73.
   A bad handshake exits 64.
5. Supervision: an unexpected exit restarts the helper with 0.5·2ⁿ s backoff, at most 5 times (the counter
   resets after 60 s of uptime). Stop sends SIGTERM, waits ≤2 s, then SIGKILL. Before signalling a PID it
   checks with `ps -o comm=` that the PID really is our binary.
6. Lifecycle: a `bb.background.service("island")` starts the tracker and helper and stops both on abort.
   The CLI `start|stop|restart|rebuild` goes through the same serial queue and persists `nativeEnabled`.

### 2.10 Where the "74.2 s max" handler comes from (verified)
`bb plugin list` now shows `handlers: 1473 calls / 75.5s total / 74.2s max`. All other handlers together
take ≈1.3 s, so this is one outlier:
- The install thread ran `bb island rebuild` right after Command Line Tools 26.6 were installed. Its own
  timer shows **1 m 23 s**, starting around 14:34:20.
- Build artefacts are stamped 14:34:48–14:35:42; `native.sha256`, `helper.pid` and the app are stamped
  14:35:43. The helper process (PID 63919) started at 14:35:43. That is ≈74 s of CLI handler time.
- Cause: `bb.cli.register(...).run` awaits `native.control("rebuild")` (`server.ts:160-163`), which does
  terminate → a full release `swift build` (twice) → codesign → spawn, all synchronously inside one CLI
  handler call.
- Context: the first build at install (14:27) failed because the toolchain was Swift 5.10 and the package
  needs tools 6.0. The plugin only reported "Swift build or bundle signing failed". The agent had to
  reproduce the error by hand and then install a 900 MB CLT update through an admin password prompt.
- `/wait` (≤30 s) and SSE are not the cause: `/wait` is only used during recovery and is capped below 74 s.

### 2.11 Tests
Node `node:test`, 18 tests: provider-name mapping, activity heuristic, settings migration, priority and
idle cap, alert-ring monotonicity, startup restoring plans quietly, archive tombstones, async-wait text,
chime rules, settle timing, HTTP auth and validation, interaction normalisation and responses, and diff
parsing. There are no Swift tests and no UI or geometry tests.

### 2.12 Live observations (2026-12-11 16:50)
- Helper RSS 34 MB, 0.1 % CPU, up 2 h 14 m. `lastError: null`.
- Snapshot: 7 threads (1 running, 6 idle) out of **315** live threads (137 roots, 178 children; Codex
  255, Claude 55, Pi 3, OpenCode 2). **Two of the 7 rows are child threads** (`thr_gvfbuw9dju` and
  `thr_rak63hi4wj` both have parents) and are shown as top-level rows with no parent context.
- Every row tag reads "Claude"/"Codex". The project ("Рабочий хаб", "Review Management", "Foundeo",
  "Personal") only appears in the CLI text output, never in the panel rows.

---

## 3. Weaknesses

### 3.1 Bugs and risks visible in code and logs
1. **Children are shown twice and never grouped.** `publish()` ranks every visible entry, including
   visible child threads (`tracker.ts:320`). Each child is also listed under its parent's "N subtasks".
   With fan-outs of up to 24 this fills the list with 24 "running" rows, inflates "Live", and in the
   Done filter every finished child becomes its own done_unread row (and a hover-open target). Confirmed
   live (two child rows in today's snapshot).
2. **Child failures are loud.** Completed chimes are limited to root threads, but error alerts have no
   parent check. A failing fan-out child pings with a sound and a toast.
3. **Heavy enrichment under load.** The enrich cache key includes the latest event sequence, so every
   streaming thread **and every shown subtask** is re-read (timeline + events + context + background
   tasks) about every 550 ms+ while it emits events. On top of that come a 15 s full listing of all 315
   threads, family reads, and per-idle-thread workflow RPCs. This is invisible in "handler" stats because
   it is SDK work, not handler time, but it is bb-server load that grows with parallel agents.
4. **Hover-to-open is on by default.** Resting 0.4 s on a done row switches bb to that thread and brings
   bb to the front: focus theft and an accidental mark-read for anyone skimming the list.
5. **Plan "Feedback" does not resolve the plan.** It queues a message with `queue-if-active` and leaves
   the plan pending. The thread can sit on both a pending plan and a queued message until the user also
   presses Reject or Approve.
6. **Fail-open timeouts can cause false "done".** `readRuns` gives up after 2 s and returns "no runs",
   then blinds itself to workflows for 60 s. A slow workflows plugin can therefore produce a premature
   completed chime, and "running" turns into "done" for a minute.
7. **No privacy in screen captures.** The panel keeps the default `sharingType` and appears in
   screenshots (observed), screen recordings and Zoom/Meet shares, toasts included. For an ops user
   working on client threads during calls this is a data-exposure risk.
8. **Build fragility.** It needs Swift tools 6.0 without checking first. Errors are swallowed (stderr
   discarded, no build log), 278 MB of scratch stays in the plugin data dir, and the release build takes
   ~70 s on first run and after every source change.
9. **Blocking CLI.** `rebuild`/`restart`/`start` hold one CLI handler for the whole build (74.2 s
   observed, up to the 180 s timeout).
10. **No helper logs.** stdout/stderr are discarded and the plugin log has one line. Crash causes,
    reconnects and action errors cannot be seen.
11. **Hard-coded bb location.** The app is looked up only at `/Applications/bb.app` (fallback bundle id).
    Dev builds or another install location fail to activate.
12. **Fixed ⌥Space** clashes with common launchers and assistants, and it cannot be rebound.
13. **Contract drift.** TS and Swift models and 24 setting defaults are maintained by hand on both sides,
    with no version handshake.
14. **Auto-expand for attention is dismissed by any click outside.** Clicking anything elsewhere hides
    it (only the badge remains), so the request is easy to lose.
15. Minor issues:
    - During bursts each SSE line triggers a full snapshot GET, which leads to redundant fetches.
    - The regex activity heuristic marks ops MCP calls (`google_calendar.search_events`, `aside …`,
      `bb asana …`) as "working".
    - `lastClientRevision` lags by one in status.
    - The "cursor" mode polls every 0.45 s.
    - Archive has no confirm and no undo.

### 3.2 UX gaps for this user
- **Child-heavy work (57 % children, depth 2, fan-outs to 24).** Needed: a parent card with an aggregate
  ("12/24 done · 1 needs you · 2 failed"), with children's requests bubbling up and a breadcrumb back to
  the parent. Done should be announced once per parent, not per child.
- **Codex-heavy (81 %).** The provider tag carries almost no information. Project and task type
  ("ops:", "feat:", "research:" prefixes are already in titles) matter more. Codex-specific signals
  (quota windows, `turn.failed.rateLimits`) are not used.
- **Ops work in Russian (Asana, Slack, meetings).** All UI text is English with English plurals
  ("1 subtask"/"2 subtasks"). Long Cyrillic titles are cut to one line. There are no project colours, no
  meeting awareness and no Focus/DND.
- **Full Access mode.** Approvals are rare, so the approval-first design (orange priority, diff viewer) is
  mostly idle. The valuable signals are questions, completions, failures and "what is stuck".
- **Thread hygiene (315 live threads).** There is no bulk "mark all read", no "archive finished family",
  no "stale > N days" nudge and no live-thread counter. Done shows only unread completions from the last
  24 h, and idle threads are hidden beyond 6.
- **Keyboard triage**: there is no Enter-to-open, j/k, archive/read keys, filter keys or type-to-search.
  Arrow keys only work when the panel was opened by hotkey or click.
- **Search**: none, although bb has `thread search`.
- **Usage meters**: none (context % per thread only), although bb exposes provider usage.
- **Multi-display**: in Notch mode the island stays on the laptop while you work on the external screen,
  and there is no "follow the active window's screen" option.
- **Quick actions**: no "new thread here", no "continue"/"retry all failed", and no "reply to all
  children".

### 3.3 Missing for the future voice agent
- No audio-session abstraction. Cue playback owns a private `AVAudioEngine` that starts and stops per
  cue, which would fight a future always-on microphone engine.
- Layers are a closed enum tied to thread cards. There is no generic "HUD activity" slot (listening /
  transcribing / speaking) and no command bus. Actions are UI-bound HTTP calls with no intent layer that a
  voice front-end could reuse.

---

## 4. Takeaways for the new companion

### 4.1 Keep the idea, do it better
| Idea worth keeping | Do it better |
|---|---|
| Live status beside the camera, readable at a glance | An original glyph language: each **parent task** is one glyph (ring = progress of its children, colour = most urgent state). Let the user choose ambient (count) or detailed (2–3 task glyphs). |
| Strict priority ladder: needs you > failed > running > done > idle | Rank **tasks (root + family)** rather than threads. Within a family, the most urgent child decides the state and the card says which child. |
| "Quiet completion": settle delay + still-waiting-on-async check | Build it on `experimental_thread.settled` + descendants + queued messages. Announce a parent's completion once all its children settle, with one summary line ("Готово: 24/24, 2 с ошибками"). When unsure ("unknown"), do not chime. |
| Answer questions, approvals, plans and MCP forms from the notch | Make questions first-class (Full Access user). Use one card component with Russian labels. "Feedback" should also resolve the plan (reject with comment) and say so. |
| Revision push + snapshot pull over loopback, token via stdin | Keep the token-over-stdin + loopback hardening. Add a versioned contract (one JSON Schema → TS + Swift), per-task patches instead of full re-snapshots, and the client reporting its contract version. |
| Source-fingerprint build caching, single-instance lock, supervised restart | Run the build **asynchronously** with progress and a saved log, and preflight the Swift version with a clear message. Clean scratch or keep it in a cache dir, prefer a direct `swiftc` build, and add a helper heartbeat with logs into the plugin log. |
| Non-activating, all-Spaces, full-screen-aware panel with click-through margins | Same AppKit techniques with our own metrics. Set `sharingType = .none` and a "Hide content while screen sharing/recording" switch. |
| Two-phase grow animation, Reduce Motion support | Keep the technique; our own motion design. |
| Lock/wake grace for sounds | Also respect macOS Focus/DND, mute during calendar meetings (optional), and offer per-project mute. |
| Soft synthesized cues, volume curve, per-kind toggles + preview | Our own sound set. Run it through a **shared audio service** that will later also host the microphone/TTS. |
| Global hotkey via Carbon (no Accessibility needed) | User-configurable chord; a second chord for "triage mode"; warn when the chord is taken. |
| Esc peels layers; ⌘-number answers | A full keyboard triage model: j/k or ↑↓, Enter open, Space preview, A archive, R reply, M mark read, 1–4 filters, / search, ⌘Z undo. |
| Settings as bb plugin settings (single source of truth) | Same idea, but a smaller default surface, Russian labels and "advanced" collapsed. |
| Menu-bar fallback with count | Keep, plus a "quick actions" menu (mute 1 h, triage, search). |

### 4.2 New things the study suggests (not in island)
- Family-aware model (parent → children → hidden workers), progress rings, and a breadcrumb to the parent.
- Project as the primary tag, with colours per project and a project filter. Show provider and model only
  in the detail view.
- "Inbox zero" hygiene:
  - a Done inbox with bulk mark-read and "archive finished family";
  - a stale-thread nudge with the live-thread count;
  - **undo** for every destructive action.
- Usage meters (Codex windows, Claude limits) in the collapsed state only when close to a limit.
- Search (bb `thread search`) and "open last N" from the notch.
- Russian UI with correct plural forms (1 тред / 2 треда / 5 тредов), English switchable. Two-line
  titles in Russian; avoid fixed-width tags that cut Cyrillic.
- Privacy mode: auto-redact titles while screen sharing or in a meeting.
- A voice-ready shell:
  - a generic "HUD activity" layer (mic level, partial transcript, spoken reply);
  - a command bus of typed intents (open, reply, approve, archive, search, spawn) shared by mouse,
    keyboard and later voice;
  - one audio service.
  - Do not build voice now.

### 4.3 Avoid
- Copying anything from island or Vibe Island: names ("Island", "BB Island"), the 6×4 pixel creature,
  the palette, the 32 pt ear / 364 pt panel metrics, copy text, the bundle id, and code.
- Rebuilding and stringifying the full state on every event, re-reading timelines on every event
  sequence, re-listing all 315 threads every 15 s, and per-idle-thread plugin RPC fan-out.
- Showing children as top-level rows, or chiming and alerting per child.
- Hover-to-open as a default, focus theft, and destructive actions without undo.
- Making the provider the only visible tag.
- English-only strings and English-only pluralization.
- Long synchronous CLI handlers, swallowed build errors, discarded helper stdout/stderr, and leaving
  hundreds of MB of build scratch behind.
- A hard-coded `/Applications/bb.app` path (resolve via bundle id / Launch Services, or let bb open
  itself via `threads.open`).
- Fixed global hotkeys and an always-on auto-expand that any click can silently dismiss.
- Regex "exploring vs working" as a primary signal (prefer bb's own work kinds/presentation). Ops MCP
  tools defeat the regex.
- Two hand-kept copies of the contract and settings defaults.
- A private `AVAudioEngine` for cues that will later conflict with the microphone path.

---

## Appendix: key code locations in `$P`
- State and priorities: `lib/tracker.ts:14-22` (order), `:77-96` (classify), `:126-144` (async wait),
  `:162-167` (chime rule), `:270-342` (publish, no parent filter at `:320`), `:346-404` (settle), `:575-636`
  (enrich key includes event sequence), `:781-783` (15 s reconcile).
- Contract and routes: `lib/contract.ts`, `lib/http.ts:48-141`, `lib/revisions.ts`.
- Interactions: `lib/interactions.ts:115-243` (normalise), `:309-362` (respond; feedback at `:338-343`).
- Build and launch: `lib/native-service.ts:134-227`, `native/build.sh`; CLI rebuild `server.ts:160-163`.
- Window and geometry: `NotchWindowController.swift:100-112` (panel flags), `:127-134` (screen choice),
  `:184-232` (geometry), `:287-348` (two-phase grow), `:372-451` (click-through, monitors).
- Hotkey: `HotKeyManager.swift:29`. Launcher: `BBLauncher.swift:5-22`.
- Defaults: `lib/settings.ts` (hover-to-open default true `:73-78`), `Models.swift:11-36`.
