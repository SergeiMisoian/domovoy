# «Тук» — a heartbeat monitor for your agent crew

Concept for a brand-new bb notch companion. Angle: **LIVE ACTIVITY**. The goal is to make running work readable at a glance.
Status: **proposed** (design only; nothing built, installed or enabled). Date: 2026-12-11.
Mockup: `live.html` in this folder (1512×982, static, inline CSS/SVG, no network, no JS).
- **Centre**: the expanded deck «Экипаж» hangs from the real notch, at 1:1 with 14" defaults. It contains 7 threads, including a 24-child family with 3 children shown.
- **Left**: ① compact dormant + live, ② compact with 2 waiting, ③ approval alert chin.
- **Right**: ④ question card, ⑤ «Итог» toast.
- **Bottom**: ⑥ hover peek, a state legend, the 20-key map, and sound and mode thumbnails.
- The only motion is the ECG scroll and the shimmer. They run only under `prefers-reduced-motion: no-preference`, and a "Остановить анимацию" checkbox pauses them.
- Checked by rendering a QuickLook thumbnail (`qlmanage -t`) of a 0.667-zoom copy in `/tmp/notch-scratch/live-render/`. That is not a browser check; spacing in Safari may differ by a few points.
Inputs: `../sdk.md`, `../island-study.md`, `../landscape.md`, `../../bb-inventory.md`. Nothing is copied from the third-party island plugin or from Vibe Island: no code, names, sprite, palette, metrics or copy. Sizes, colours, glyph language, sounds and strings below are original.

---

## Кратко (RU)

- **Имя: «Тук» (Tuk).** «Тук-тук» значит две вещи сразу: стук сердца (экипаж жив и работает) и стук в дверь (агент просит вас). Плагин `bb-plugin-tuk`, CLI `bb tuk`, приложение `Tuk.app`. Сама поверхность в интерфейсе называется «чёлка».
- **Главная идея.** Чёлка работает как кардиомонитор экипажа. Левое ухо показывает живую кардиограмму: каждый шаг любого агента даёт «удар». Правое ухо показывает счёт самого срочного класса. Когда агент ждёт вас, кривая делает двойной янтарный «тук-тук», и в тот же момент звучит такой же звук. Если агент молчит дольше порога, линия становится ровной, а строка получает статус «Молчит 7 мин».
- **В каждой строке видно, что идёт прямо сейчас:** глагол по-русски («Правит tracker.ts», «Asana: ищет просроченные задачи», «Ждёт 3 дочерних»), шаг плана «4/6» с полоской, таймер хода, «рой» детей, % контекста (только когда он близок к пределу).
- **«Рой».** Семья из 24 детей занимает одну строку, где каждый ребёнок — сегмент полоски в цвете своего состояния. Блокеры детей и внуков поднимаются наверх с «хлебными крошками». О завершении семья сообщает один раз, с одним «Итогом».
- **Тост «Итог».** Вместо простого «готово» показывается результат: строка итога из последнего ответа и факты (время, файлы, дети). Кнопки: Открыть ↩, Ответить R, Готово D. Через 6 с тост «влетает» в правое ухо.
- **Звук.** Всего три звука: «тук-тук» (нужно вам), «дзынь» (итог корня или семьи), «бум» (ход умер). Без звука, когда bb на переднем плане с этим тредом, в созвоне, при блокировке экрана и в режиме «Тишина».
- **P0** можно собрать за одну длинную сессию силами 3–4 агентов. Голос пока не делаем, но в архитектуре уже есть канал HUD, шина намерений и единый AudioService.

---

## 1. Name

**Тук** (Latin: **Tuk**). Plugin id `tuk`, package `bb-plugin-tuk`, CLI `bb tuk …`, helper bundle `Tuk.app`, bundle id `local.tuk.notch`.

Why this name:
- The word is onomatopoeic, and in Russian it carries both halves of the product. «тук-тук» is a **heartbeat** (the crew is alive) and a **knock on the door** (someone needs you). The sound design and the knock animation are built on that double meaning.
- It is three letters, sits naturally in Russian speech ("Тук постучал", "глянь в Тук") and is easy to type in both layouts (`bb tuk`).
- The surface stays «чёлка», the user's own word. Settings and copy refer to «чёлка» as the place and «Тук» as the product: "Показывать чёлку", "Тук: тишина на 1 ч".

Collision check (2026-12-11, WebSearch standard):
- No notch or agent app is called "Tuk" or "Tuktuk".
- No bb core CLI name or installed plugin id `tuk` exists (`~/.bb/plugins/*`, core list in `../sdk.md` §7.1).
- **"Pulse" was rejected.** Pulse Island (notch app with AI-tool monitoring, Product Hunt) and AgentPulse (GitHub agent status monitor) already exist.
- Runner-up: **«Вахта» / Vakhta** ("the watch" on a ship's crew). No app uses it either. It is more serious, but it also suggests shift work, and it has no sound to build a cue on.

---

## 2. Presentations and states

### 2.1 Geometry basis
All sizes derive at runtime from the hardware notch rect `N = (wN, hN)`, read from `NSScreen.auxiliaryTopLeft/RightArea` and `safeAreaInsets.top`. Nothing is hard-coded.

| Display | Resolution (pt) | Notch `wN × hN` | Menu bar |
|---|---|---|---|
| 14" MBP, default | 1512 × 982 | ≈ 185 × 32 | ≈ 33 |
| 16" MBP, default | 1728 × 1117 | ≈ 185 × 32 | ≈ 33 |
| **This Mac** (14", "larger text") | 1352 × 878 | **166 × 29** (measured) | 30 (measured) |

The notch is the same physical size on 14" and 16". At default scaling both are about 254 pt-equivalent per inch, so the point size is the same; other scalings change it proportionally. The free gap measured right of the notch is 55 pt, so an ear must stay ≤ 44 pt.

### 2.2 The shape that merges with the notch
One SwiftUI `Shape` (`TukShape`) with four animatable parameters: `width`, `height`, `shoulder` (concave top fillet radius) and `corner` (convex bottom radius).
- The top edge sits flush on the bezel (y = 0) and is `shoulder` wider on each side than the body.
- At each end a **concave quarter fillet** of radius `shoulder` flares into the screen edge. It is centred at (`x0 − shoulder`, `shoulder`), so the black flows into the bezel instead of starting with a hard corner.
- The sides run straight down. The bottom corners are **continuous (squircle) convex arcs** of radius `corner`.
- The part over the camera is always pure black #000. Content never goes within 4 pt of the camera housing edges (`notchRect.insetBy(-4, 0)` is a no-draw zone).
- Hairline "key line": a 0.5 pt inner stroke, `white 7%`. It turns into the state colour at 40% while an alert is up, so the black reads on dark Tahoe wallpapers under the transparent menu bar.

| Presentation | Width | Height | `shoulder` | `corner` | Notes |
|---|---|---|---|---|---|
| Dormant | `wN` | `hN` | 0 | hardware (≈ 9) | Identical to the hardware notch, so it is invisible. No window content, no timers. |
| Compact, one ear (minimal) | `wN + 36` | `hN` | 6 | 10 | Only the right ear (score). Used when nothing runs but something is unread or waiting. |
| Compact, two ears | `wN + 2·36` (**257** / 238 here) | `hN` | 6 | 10 | Left ear = heartbeat, right ear = score. 2-digit count → right ear 44 pt. |
| Alert chin | **360** | `hN + 60` (**92** / 89) | 6 | 18 | Grows **down**, not sideways, so menu-bar items are never covered. |
| Hover peek ("crew strip") | **440** | `hN + 12 + rows·30 + 10`, ≤ 5 rows (max **204**) | 8 | 20 | One-line lanes. |
| Card mode (one request) | **400** | content, ≤ 520 | 8 | 24 | Opened from an alert or the hotkey on a request. |
| Expanded deck | **600** | `min(content, screenH − 140)` (≤ 640 on 14") | 8 | 26 | Inner cards use radius 16 (= 26 − 10 padding), so they are concentric. Rows 10. |
| Toast «Итог» (detached) | **380** | 84 single / 132 batched | — | 22 (continuous) | Floats 8 pt below the current shape bottom and never touches the notch. |
| External-display capsule | **128** | 26 | — | 13 | 5 pt below the menu bar, centred. Grows down into peek or deck with corner 20/26. |

The window is created once at the largest size (deck + 24 pt shadow margin) and never resized during animation. Only the shape animates inside it. Click-through applies outside the shape (`ignoresMouseEvents` is toggled by global and local mouse monitors, so no Accessibility permission is needed). The level is `statusBar + 1` (26), which is below pop-up menus.

### 2.3 What each ear shows (compact)

**Left ear: «Сердце» (heart).** It is present only while at least one agent runs, so the ear itself means "the crew is alive".
- A 24 × 14 pt live trace (ECG) scrolls left at 6 pt/s, a 4 s window.
- Every `item/started` across the crew adds a **beat**: a small QRS spike, 4 pt wide and +5/−3 pt high. Beats from overlapping agents stack in amplitude, capped at 3×. A busy crew looks like a fast heart rate; one agent thinking looks like a slow one.
- **Knock**: when a request arrives, the trace draws a distinct **amber double spike** ("тук-тук", 2 × 120 ms, 90 ms apart), in sync with the knock sound.
- **Flatline**: if every running agent has been silent for longer than the stall threshold, the trace is flat lilac with one small tick per 10 s.
- **Quiet mode**: the trace becomes a static moon glyph (`moon.fill`, 11 pt, 55% white).
- Reduce Motion: four static bars whose heights encode the beat rate over the last 20 s. They are redrawn only when the rate changes.
- Render budget: 8 fps while visible, 0 fps when no beat has arrived in the last 4 s (the trace freezes flat). Paused on lock, sleep and occlusion.

**Right ear: «Счёт» (score).** It shows the top priority class only: `[glyph 11 pt][numeral, SF Pro Rounded Semibold 13]`.

| Priority | Class | Glyph (SF Symbol) | Colour | Example |
|---|---|---|---|---|
| 1 | Needs you: question | `bubble.left.fill` with "?" | Amber | bubble glyph + "2" |
| 1 | Needs you: plan review | `list.bullet.clipboard.fill` | Amber | |
| 1 | Needs you: approval | `hand.raised.fill` | Amber | |
| 1 | Needs you: form | `rectangle.and.pencil.and.ellipsis` | Amber | |
| 2 | Failed (root or family, unread) | `exclamationmark.triangle.fill` | Coral | |
| 3 | Running | none; a 20 pt ring around the numeral (11 pt semibold inside) = overall progress (plan steps + children done) | Periwinkle | `◔3` |
| 4 | Finished, unread | `checkmark` | Green | `✓4` |

- With mixed classes the numeral counts only the top class. A **3 pt pip** to its outer side shows the next class colour (for example amber "2" plus a periwinkle pip = 2 need you, others run).
- Numbers use `.contentTransition(.numericText())`. The glyph cross-fades when the class changes.

**Hidden / dormant.** Nothing runs, nothing waits, nothing is unread (or all is read) → dormant. The shape is the hardware notch, and there are zero wake-ups.

### 2.4 Attention alert («сигнал», the chin)
- **Triggers.** A new pending interaction on a root, or bubbled up from any descendant; a root or family turn that died (`experimental_thread.settled` failed, no retry queued). **Never** for: a child failure that the parent can still handle, recoverable tool errors, or completions (those get the toast).
- **Content**, two lines in a 360 pt chin under the notch:
  - Line 1: glyph + kind label ("Вопрос", "План", "Разрешение", "Сбой") · title (13 semibold) · elapsed.
  - Line 2: the question or the command, 1 line, 12 pt; or the error first line.
  - Right edge: hint chip "⌃⌥T".
- **Behaviour.**
  - The chin drops with spring 0.38/0.74 and a 4 pt overshoot; the knock beat and the knock sound fire together.
  - It stays **8 s** (pauses while hovered), then retracts into the right ear, where the amber count stays.
  - A click or the hotkey opens **card mode** on that request.
  - A click elsewhere does **not** lose it. The amber count stays, and the next hotkey press goes to the oldest waiting request.
- **Several at once.** One chin with "Вопрос · ещё 2 ждут". Requests are never stacked as separate chins.

### 2.5 Hover peek — the «crew strip»
- **Trigger.** Pointer dwell of 150 ms inside the compact shape plus a 2 pt lip. A velocity gate ignores pointers crossing faster than 1200 pt/s. On exit there is a 350 ms grace period.
- Up to **5 lanes**, 30 pt each, ordered needs you → failed → stalled → running → finished. Then "ещё N" if needed.
- Lane layout: `[state glyph 12][title 13 semibold, ≤ 190 pt, 1 line][ticker 11 pt secondary, flexible][progress 36×3 plan bar or swarm bar][elapsed 11 pt mono digits]`.
- A peek is read-only. It never opens bb, marks anything read or takes focus. Hover-to-open does not exist.
- Clicking a lane opens the deck with that lane selected.

### 2.6 Expanded deck («Экипаж»)
Opened by a click on the notch or ears, a two-finger swipe down on the notch, or the hotkey. 600 pt wide.
1. **Header** (36 pt). The heartbeat trace (the same view instance, `matchedGeometryEffect`, flies from the left ear) · "Экипаж" · "6 в работе · 2 ждут" · on the right: search `magnifyingglass`, quiet `moon`, pin `pin`, settings `gearshape`.
2. **Filter chips**: Все · Ждут 2 · В работе 6 · Готово 3 (Tab cycles; a chip is hidden when empty).
3. **Нужно вам**. One row per request, 56 pt. The selected row unfolds in place into its answer card (accordion, §4.3), so context is never lost.
4. **В работе**. Lanes of 50 pt (2 lines). Families have a swarm bar, and ←/→ expands their children.
5. **Готово**. Unread finished roots and families, each with its «Итог» line (44 pt). "Отметить все" is in the section header.
6. **Footer** (34 pt). Usage meters (Codex 5 ч / 7 дн, Claude 5 ч / 7 дн) and the hygiene line "Живых тредов 315 · 41 без движения 14+ дн → Убрать…".
- Scroll: trackpad, inertial; selection auto-scrolls. About 9 rows are visible at 640 pt. The model caps lanes at 40; older ones are reached through search.

### 2.7 External-display capsule
- **Policy setting** «Экран»: "Встроенный (с чёлкой)" (default) · "Где курсор" · "Главный".
- **Lid closed** → the main display. A notch-less display gets a **capsule** (never a fake notch): 128 × 26, radius 13, 5 pt below the menu bar, centred. It holds a 20 pt trace + score.
- The capsule may use Liquid Glass because it is detached. Black + key line is the default.
- "Где курсор" switches screens on mouse-monitor events (no polling timer), with 600 ms hysteresis.

### 2.8 Fullscreen apps
- Detection: `NSApp.currentSystemPresentationOptions` KVO plus `activeSpaceDidChange` and a frontmost-window bounds check. Treat this as heuristic and verify in the prototype.
- Default «В полноэкранном режиме: только "нужно вам"»:
  - the ears hide; the shape is dormant;
  - a new request shows the chin for 4 s and then a **4 pt amber dot** at the notch's bottom edge until handled;
  - no toasts (completions queue for the next non-fullscreen moment as one batched toast);
  - sounds still follow the quiet rules.
- Other options: "Как обычно" · "Ничего".

### 2.9 Quiet mode («Тишина») and DND
- Start it with the M key, the menu-bar item or `bb tuk quiet 1h`. Choices: на 1 час · до утра (08:00 local) · пока не выключу.
- During quiet: no sounds, no chin, no toasts. Ears stay. The left ear shows the moon. The amber count still updates, because silent awareness is useful.
- **Automatic quiet** (each one a setting, defaults in brackets):
  - [on] **in a call**: the default input device is running in another process (CoreAudio `kAudioDevicePropertyDeviceIsRunningSomewhere`) or the camera is in use (`AVCaptureDevice.isInUseByAnotherApplication`). Neither needs a permission. Our own future voice capture is excluded.
  - [on] **macOS Focus active**: via `INFocusStatusCenter` (needs `NSFocusStatusUsageDescription` and a user grant) [ASSUMED feasible for an LSUIElement app; P1]. P2 adds a **Focus Filter** ("Тук: тишина" selectable in Focus settings) via `SetFocusFilterIntent`.
  - [on] **bb frontmost on that thread**: no sound or chin for the thread being viewed. If `experimental_thread.read` arrives within the 2.5 s settle window, the toast is cancelled.
- Privacy companion: **«Скрывать текст в созвоне»** [on]. During a call, rows show only project + state + timer ("Alpina AI · работает 12:04"). Titles, tickers and Итоги are replaced by "Скрыто на время созвона". `sharingType = .none` is set as well, but it does not block ScreenCaptureKit, so redaction is the real guard.

### 2.10 Screen lock, sleep and wake
- **Lock or display sleep.** Stop rendering, keep the model, defer alerts (up to 50, coalesced per family), play no sound.
- **Unlock or wake.** 5 s grace period. Then, if anything happened, one **"Пока вас не было"** chin appears: "3 завершено · 1 ждёт · 1 сбой", with a click into the deck. The knock sound plays only if something needs you.
- **Helper restart or bb reconnect.** A quiet baseline: no replays of old alerts. The model resyncs from a full snapshot.

### 2.11 Connection lost
- If the WebSocket to the plugin drops for longer than 5 s, the key line turns grey-dashed and the right ear gets a `wifi.slash` 9 pt glyph.
- The deck header then says "Нет связи с bb · переподключаюсь…". Shown counts are marked stale ("данные на 17:42").

---

## 3. Interactions

### 3.1 Hover vs click vs hotkey
| Input | Result |
|---|---|
| Hover 150 ms over notch or ears | Peek (read-only crew strip) |
| Leave for 350 ms | Collapse (unless pinned, typing, or within 1.5 s after an action) |
| Click on notch or ears | Deck (or card mode if a chin is showing) |
| Two-finger swipe down on the notch / up inside the deck | Open / close the deck |
| Horizontal swipe in card mode | Previous / next request |
| Click outside | Collapse the deck. Requests are never dismissed; they stay in the amber count. |
| **⌃⌥T** (global, rebindable) | Toggle the deck. If something needs you, open card mode on the oldest request with keyboard focus. |

- The hotkey uses Carbon `RegisterEventHotKey` on virtual key codes, so it works in the Russian layout and needs no Accessibility permission. A clash (`eventHotKeyExistsErr`) shows in settings as "Сочетание занято другим приложением".
- ⌥Space and ⌃Space are deliberately avoided: they are used for input-source switching, island and ChatGPT.
- The panel is non-activating. It becomes key only when it was opened by the hotkey, or when the user clicks into a text field. bb and fullscreen Spaces never lose focus because of a card.

### 3.2 Keyboard map (deck and card mode, 20 keys)
Letter keys are matched by **key code**, so they also work in the Russian layout (A = Ф, R = К, …). Letters do nothing while a text field has focus.

| # | Key | Action (RU label in hints) |
|---|---|---|
| 1 | ↑ ↓ | Move selection |
| 2 | ← → | Collapse / expand a family's children |
| 3 | ↩ | Open in bb (row) · confirm the highlighted option (question card) |
| 4 | Space | Peek detail: full Итог, full command, plan text |
| 5 | 1–9 | Choose a question option (single question, single choice → submits at once) |
| 6 | A | Allow once / approve plan |
| 7 | ⇧A | Allow for this session (only when offered) |
| 8 | X | Deny / keep planning |
| 9 | R | Reply (idle) or steer (running): inline field |
| 10 | ⌘. | Stop (needs a second ⌘. within 2 s; on a parent, stops the family) |
| 11 | D | Done: mark read and drop from the deck (family = all members) |
| 12 | ⇧D | Done for the whole section ("Отметить все") |
| 13 | ⌘⌫ | Archive (6 s undo) |
| 14 | ⌘Z | Undo the last done, archive or quiet change |
| 15 | / | Search |
| 16 | Tab | Next filter chip (⇧Tab previous) |
| 17 | M | Quiet: on for 1 h / off |
| 18 | P | Pin the deck open |
| 19 | Esc | Back one layer: field → card → deck → collapsed |
| 20 | ⌃⌥T | Global toggle |

Inside the reply field: ↩ sends (`mode:"auto"`, which steers a running turn when the provider supports it, otherwise queues). ⌥↩ queues after the current turn (`queue-if-active`). ⇧↩ inserts a newline. ⌘↩ submits a multi-question form. Esc cancels.

### 3.3 How to do each job
| Job | Mouse | Keyboard | SDK call (plugin side) |
|---|---|---|---|
| Approve / allow | "Разрешить" | A / ⇧A | `interactions.resolve({decision:"allow_once"\|"allow_for_session", grantedPermissions})` |
| Deny | "Отклонить" | X | `resolve({decision:"deny"})` |
| Deny with a note | "Отклонить с комментарием…" | X then type, ↩ | `deny`, then `threads.send({mode:"auto"})`; the card says so |
| Answer a question | click an option / "Свой ответ…" | 1–9 / R | `resolve({kind:"user_answer", answers})` |
| Plan: approve / revise | "Одобрить план" / "Доработать…" | A / R | `allow_once` / `deny` + send note (the plan **is** resolved, unlike island's feedback that left it pending) |
| Reply to an idle thread | "Ответить" | R | `threads.send({mode:"auto"})` |
| Steer a running agent | "Подсказать" on a lane | R | `threads.send({mode:"auto"})` → the "steered" flash, or "в очереди" if the provider can't steer |
| Stop | ⋯ → "Остановить" | ⌘. ⌘. | `threads.stop`; family: stop running members, deepest first |
| Mark done | "Готово" | D | `threads.markRead` (+ descendants) |
| Archive | ⋯ → "В архив" | ⌘⌫ | `threads.archive`, with an undo window kept in the plugin |
| Open in bb | row click / "Открыть" | ↩ | `threads.open({threadId, file:null})`, then the helper activates bb by bundle id |
| Retry a dead turn | "Повторить" on a failed row | ↩ on the button | `threads.retry` |

Every one of these goes through one **IntentBus** in the helper (`Intent.approve(id, scope)`, `.answer`, `.reply(mode)`, `.stop`, `.markDone`, `.archive`, `.undo`, `.open`, `.search`, `.quiet(until)`). Mouse, keyboard, CLI (`bb tuk …`) and later voice all emit the same intents.

### 3.4 Children
- **Rows**: a child never appears as a top-level row. A family is one lane: the parent title plus a **swarm bar** (§4.2).
- **Expand** (→ or a click on the swarm bar): the children that run, wait or failed appear indented by 16 pt, at most 6, sorted by state. One summary line follows: "+18 готово · +2 в работе". Finished children are not listed one by one.
- **Depth 2**: a grandchild's state rolls into its child's segment. That child's row gets its own mini swarm. The tree never shows more than two indents.
- **Blockers bubble up**: a waiting child or grandchild shows in «Нужно вам» with a breadcrumb such as "Прогон судей r1 › Судья r1 · таймаут". Answering acts on the child. ↩ opens the child in bb.
- **Hidden workflow workers** count in the swarm (with `includeHidden`) but never get rows.
- **Cross-project children** (32 here): the breadcrumb shows the child's project chip when it differs from the parent's.

### 3.5 Capacity, scrolling, search, filter
- Compact: aggregates only. Peek: 5 lanes. Deck: about 9 rows visible, scrolls, 40 lanes in the model. Card mode: one request, paged ‹ 1/3 ›.
- Search (/): the field replaces the chips. It filters the local model at once by title, project and ticker. ↩ with no local hit runs `bb thread search` on the server and shows old or archived threads in a "Ещё в bb" group (P1).
- Filters: the chips. Project filter (P1): typing `@alp` in search narrows to a project.

---

## 4. Content model

### 4.1 Lane (thread row) fields
| Field | Source | Shown where | Rule |
|---|---|---|---|
| State glyph | classification (§4.5) | peek, deck | shape and colour, never colour alone |
| Title | `title` → category prefix ("ops", "fix", "research"…) split off | peek (1 line), deck (1 line + project) | The prefix becomes a 10 pt muted chip; the rest is 13 pt semibold. Cyrillic gets 2 lines in card mode. |
| Project | `projects.list` (cached) | deck line 1 | 6 pt colour dot (stable hash → 8-colour project palette) + short name |
| Provider mark | `providerId` | deck line 1, right | Monochrome 14 pt letter tile: `Cx` Codex, `Cl` Claude Code, `Pi`, `Oc`. 45% white. Model only in Space-detail. |
| **Сейчас** (now-doing ticker) | latest unmatched `item/started` (§4.4) | peek, deck line 2 | Russian one-liner, ≤ 1 change per 2 s per lane, ≥ 1.5 s dwell |
| **Plan progress** | latest `planSteps` item (Codex plan / Claude todos as normalised by bb) [ASSUMED shape; verify] | deck line 2 right, peek | "шаг 4/6" + 6-segment bar 48×3 pt; current step label in Space-detail. Hidden when absent. |
| **Elapsed** | `turn/started` createdAt (running) / `statusChangedAt` (others) | peek, deck | Running: `m:ss` → `h:mm:ss`, mono digits, ticks 1 Hz only when visible. Finished: "3 мин назад". |
| Children roll-up | descendants (`experimental_listDescendants`) | deck line 2 | swarm bar + "18/24 · 1 ждёт · 1 ✕" |
| Context % | `thread/contextWindowUsage/updated` → `threads.context` | deck line 1 | 14 pt ring, only ≥ 70% (orange ≥ 85%) |
| Queue | `queuedMessageCount` / `queue-changed` | deck line 1 | "+1 в очереди" |
| Background | `activity.*` counts | deck line 2 suffix | "· фон 2" |
| Outbound marker | toolCall verb ∈ send/post/create-message | ticker | `arrow.up.right` 9 pt amber: an **external action in progress** (Slack post, email). Visible on purpose for the user's no-unapproved-sending rule. |

### 4.2 Swarm bar (families)
- Width 120 pt (deck) / 36 pt (peek), height 4 pt. Each child is a segment: `max(2, 120/n − 1)` pt wide with 1 pt gaps; 24 children → 4 pt each.
- Segment fill:

  | State | Fill |
  |---|---|
  | finished | solid green |
  | running | periwinkle, 1 Hz shimmer only while visible |
  | needs you | amber + 2 pt notch above |
  | failed | coral |
  | stalled | lilac |
  | queued / not started | 25% white outline |

- Order: by spawn time, so the bar also reads as a timeline.
- Label after the bar: "18/24" plus the non-zero exceptions: "· 1 ждёт · 1 ✕".
- A family counts as **running** while any member runs. It is **finished** when all members have settled. It is **failed** only if the root failed or every child failed. Partial child failures show in the Итог instead.

### 4.3 Answer cards
All cards share one frame: breadcrumb (project chip › parent › thread) · kind label + age · body · actions row · key hints in 10 pt.

| Card | Body | Actions |
|---|---|---|
| **Question** (`user_question`, AskUserQuestion plugin, MCP forms) | Prompt (15 pt semibold, up to 4 lines), options as rows `[1] Label — one-line description`, "Свой ответ…" field. Multi-question: "Вопрос 2 из 3" stepper, then "Отправить ответы". | 1–9 / ↩ / R / Пропустить (only when cancellable) |
| **Plan** | Rendered Markdown subset, ≤ 320 pt tall, scrolls. Step count chip "7 шагов". | Одобрить план (A) · Доработать… (R) · Продолжить планирование (X) |
| **Approval: command** | Mono command (SF Mono 12, up to 6 lines, scroll), cwd as a muted path, "why" `reason` if present. | Разрешить (A) · на сессию (⇧A, only if offered) · Отклонить (X) |
| **Approval: file change** | File list with +/− counts. Unified diff ≤ 200 lines (P1; P0 shows the file list + "Открыть в bb для диффа"). | same |
| **Approval: permission grant** | Human sentence: "Хочет запись в ~/Documents/… и доступ в сеть" | same |
| **Risky** (rule list: `rm -rf`, `sudo`, `git push --force*`, `git reset --hard`, `DROP`, outbound send/post tools) | Coral key line, label "Опасно: принудительный push" | Разрешить needs a **0.8 s hold** (a ring fills). X is unchanged. |
| **Generic / unknown kind** | title + "Этот запрос отвечается в bb" | Открыть в bb |
| **Failure** | Error first line + `turn.failed` rate-limit hint ("лимит Codex, сброс в 18:10") | Повторить · Открыть · Готово |

### 4.4 «Сейчас» — Russian one-liners (deterministic, no AI cost)
Source: on `experimental_thread.events` (≤ 1/s per thread) the plugin reads `threads.events.list({threadId, order:"desc", limit:6, types:["item/started","item/completed"]})` and takes the newest started item without a matching completed one. Only lanes that are visible or ranked count. Results are cached by `(threadId, item.id)`.

| Item | RU | EN |
|---|---|---|
| `fileChange` | Правит `tracker.ts` (+2 файла) | Editing `tracker.ts` (+2 files) |
| `fileRead` | Читает `case-19.json` | Reading `case-19.json` |
| `search` | Ищет «rateLimit» в коде | Searching code for "rateLimit" |
| `webSearch` / `webFetch` | Ищет в сети «…» / Открывает openrouter.ai | Searching the web / Opening openrouter.ai |
| `commandExecution` known | Запускает тесты · Собирает · Публикует ветку · Смотрит git-статус | Running tests · Building · Pushing branch · Checking git status |
| `commandExecution` other | Выполняет `pnpm lint --fix` (mono, truncated) | Running `…` |
| `toolCall` MCP | {Service}: {verb} {object} — «Asana: переносит „Счёт Kalinka“ на пт», «Slack: читает #ops-alerts», «Календарь: ищет окно на завтра» | {Service}: {verb} … |
| `toolCall` bb CLI | Запускает дочерний тред · Ждёт 3 дочерних · Читает вывод «Судья r1» | Spawning a child · Waiting on 3 children · Reading output of … |
| `delegation` | Поручает субагенту: {description} | Delegating: … |
| `backgroundTask` | Фоном: {description} | In background: … |
| `planSteps` | Обновляет план · шаг 4/6 | Updating plan · step 4/6 |
| `reasoning` | Думает… (shown only after 1.5 s; never replaces a tool line younger than 3 s) | Thinking… |
| `agentMessage` | Пишет ответ | Writing reply |
| `contextCompaction` | Сжимает контекст | Compacting context |
| idle + waits | Ждёт 3 дочерних · Workflow «sync»: фаза 2/4 · В очереди: лимит параллельности · Ждёт хост «mini» | Waiting on 3 children · … · Queued: concurrency limit · Waiting for host … |

- Service names map from MCP server ids: `asana`→Asana, `slack`→Slack, `google_calendar`→Календарь, `gmail`→Почта, `fireflies`→Fireflies, `notion`→Notion, `aside`→Браузер.
- Verbs map from tool-name stems: `search/list/find`→ищет, `get/read/fetch`→читает, `create`→создаёт, `update/move/reschedule`→переносит/обновляет, `send/post/reply`→**отправляет ↗**, `delete/archive`→удаляет.
- Unknown tools fall back to "{Service}: {tool}".

### 4.5 Classification (per thread, then per family)
Priority: **needs you** (pending interaction anywhere in the family) › **failed** (root error unread, or turn died) › **stalled** (running, no event for longer than the threshold, default 6 min, and no background counts) › **queued** (waiting on the concurrency limit or host) › **running** (`displayStatus` active/starting/stopping, or idle with workflow/background/child/queue activity) › **finished unread** › **idle**.
- **Quiet completion**:
  - a 2.5 s settle after `experimental_thread.settled{completed}`;
  - re-check descendants, queue and background;
  - if unknown or timed out, **don't announce** (unlike island's fail-open).
- A family is announced once, when its root settles and no member is running.

### 4.6 Completion summary («Итог»)
- **Source**: `lastAssistantText` from `thread.idle` / `settled`.
- **Extraction**:
  1. the first paragraph starting with `Итог|Итого|Результат|Готово|Summary|Result|Done` (bold allowed);
  2. else the first sentence of the last paragraph;
  3. strip Markdown, keep ≤ 160 chars, end on a word boundary.
- **Facts row**: `⏱ 12 мин · ✎ 4 файла · 24/24 детей (2 ✕) · MR !412` (an MR/PR link is detected in the text).
- **Batched**: ≥ 2 completions within 20 s → one toast "Завершено 3" with three Итог lines.
- Optional (P2, off): an AI summary via bb cloud, only after a cost check approved by the user.

### 4.7 Usage meters
- **Source**: the user's `provider-usage-local` plugin RPC `getUsage` (contract `providerUsageRpcContract`, discoverable) [VERIFIED: source]. Percentages are *consumed*. Refresh on deck open and at most every 5 min.
- **Deck footer**: two compact meters per provider: `Codex 5 ч ▮▮▮▯ 62% · 7 дн 41%`, `Claude 5 ч 23% · 7 дн 58%`, plus "сброс 18:10" on hover.
- **Compact**: nothing, unless a window is ≥ 85% consumed. Then the right ear gets an amber `gauge.with.dots.needle.67percent` 9 pt pip. A turn that dies on a rate limit says so on its card.

---

## 5. Visual system

### 5.1 Surfaces
Dark-first. Two looks; **Чёрный** is the default.

| Token | Чёрный (default) | Стекло (macOS 26) |
|---|---|---|
| Notch-attached body | `#000000` opaque | `#000000` opaque (the notch is never glass) |
| Deck inner cards | `#121317` | `#121317` at 92% |
| Hover/selected row | `#1B1D22`, 1 pt inner `white 6%` | same |
| Toast, capsule (detached) | `#0E0F12` 96% + key line | `.glassEffect(.regular.tint(.black.opacity(0.35)))` in a `GlassEffectContainer`; falls back to black under Reduce Transparency |
| Key line | `white 7%`, 0.5 pt | `white 12%` |
| Shadow (expanded only) | `0 18 40 black 55%` | same |

Text colours:

| Token | Hex | Usage |
|---|---|---|
| Primary | `#F2F3F5` | |
| Secondary | `#A6ABB5` | |
| Tertiary | `#6E7380` | |
| Disabled | `#474B55` | |

### 5.2 State colours (contrast on #000) plus shape
| State | Colour | Contrast | Glyph | Shape cue |
|---|---|---|---|---|
| Needs you (all kinds) | Amber `#FFB020` | 11.8:1 | kind glyph (bubble / clipboard / hand / form) | filled glyph + 2 pt notch on the swarm segment; the knock beat |
| Failed | Coral `#FF5D5D` | 6.9:1 | `exclamationmark.triangle.fill` | triangle |
| Stalled («молчит») | Lilac `#B69CFF` | 8.6:1 | `moon.zzz.fill` | flat trace, dashed ring |
| Queued (limit/host) | Steel `#8E96A3` | 7.0:1 | `clock` | outline |
| Running | Periwinkle `#86AEFF` | 9.6:1 | `waveform.path.ecg` | beats, progress ring |
| Finished | Green `#39D98A` | 10.9:1 | `checkmark.circle.fill` | check |
| Idle / read | `#5C616C` | 3.6:1 (non-text) | `circle` | hollow |

- **Rule**: colour encodes the **urgency class**; the glyph encodes the **kind**. "Needs you" is one colour on purpose, so the eye learns "amber = me".
- **Colour-blind check**: amber vs green vs coral are separated by glyph (bubble / check / triangle), and in the swarm by the 2 pt notch for amber.
- **Project palette** (dots only, 8 hues at 70% saturation, not reused for state): `#5EC2B7 #E59C6B #9FA8FF #D98AD6 #C3C36B #6BB0E5 #E57A93 #8FD48F`.

### 5.3 Typography (SF Pro / SF Mono, Dynamic Type off; system font for Cyrillic)
| Use | Font | Size / weight | Tracking |
|---|---|---|---|
| Ear numeral | SF Pro Rounded | 13 semibold, `monospacedDigit` | 0 |
| Chin title | SF Pro Text | 13 semibold | −0.1 |
| Chin line 2 | SF Pro Text | 12 regular | 0 |
| Deck header | SF Pro Display | 15 semibold | −0.2 |
| Lane title | SF Pro Text | 13 semibold | −0.1 |
| Ticker | SF Pro Text | 11.5 regular, secondary | 0 |
| Category chip | SF Pro Text | 10 semibold, uppercase-free, tertiary on `white 6%` | +0.2 |
| Timer | SF Mono | 11 medium | 0 |
| Commands / paths | SF Mono | 12 regular | 0 |
| Question prompt | SF Pro Text | 15 semibold | −0.2 |
| Итог line | SF Pro Text | 12.5 regular, primary | 0 |
| Key hints | SF Pro Text | 10 medium, tertiary; keys in 9 pt mono capsule | 0 |

### 5.4 Iconography (SF Symbols, hierarchical rendering, 11–13 pt)
- State glyphs: `waveform.path.ecg`, `bubble.left.fill`, `list.bullet.clipboard.fill`, `hand.raised.fill`, `rectangle.and.pencil.and.ellipsis`, `exclamationmark.triangle.fill`, `moon.zzz.fill`, `clock`, `checkmark.circle.fill`.
- Header: `magnifyingglass`, `moon`, `pin` / `pin.fill`, `gearshape`.
- Actions: `arrow.up.forward.app` (open in bb), `arrowshape.turn.up.left` (reply), `stop.circle` (stop), `checkmark` (done), `archivebox` (archive), `arrow.uturn.backward` (undo).
- Meta: `arrow.up.right` (outbound action), `gauge.with.dots.needle.67percent` (usage), `wifi.slash` (no connection), `person.2.wave.2` (in a call), `timer`.
- Ticker kinds:
  - **Text verbs** (no icon, to save width): edit, read, search, run.
  - **Service marks** (2-letter mono tiles in 9 pt): `As` Asana, `Sl` Slack, `Ка` Календарь.
  - Original tiles, no vendor logos.

### 5.5 Motion
All springs are `.spring(response:dampingFraction:)`. HIG cap: < 2 s. Reduce Motion → 0.15 s cross-fades, static trace, no overshoot.

| Transition | Spring / timing |
|---|---|
| Dormant → compact (ears grow out of the notch) | 0.32 / 0.86 |
| Compact → peek | 0.36 / 0.84 |
| Peek / compact → deck | 0.42 / 0.80 (≈ 0.12 bounce) |
| Any → collapse | 0.30 / 1.0 (no bounce) |
| Alert chin drop | 0.38 / 0.74, + 4 pt overshoot |
| Alert retract into ear | 0.34 / 0.92 |
| Toast appear | 0.40 / 0.82 from −6 pt, opacity 0→1 |
| **Toast → ear ("влетает")** | 0.55 s: the toast scales to the 6 pt pip along a curved path to the right ear (matchedGeometry), then the ear numeral ticks +1 |
| Ticker change | push from bottom, 0.22 s easeOut, ≥ 1.5 s dwell |
| Count change | `.numericText()` 0.25 s |
| Heartbeat beat | QRS 180 ms; knock 2 × 120 ms with 90 ms gap |
| Swarm segment state change | colour cross-fade 0.3 s; completion "pop" 1.15× scale 0.2 s |
| Row insert / remove | only the moving row animates (HIG); others fade |

- Existing elements move rather than re-insert: the left-ear trace becomes the deck header trace, and the right-ear numeral becomes the "N ждут" chip.
- Idle CPU budget: dormant 0 wakeups; compact with beats ~8 fps of a 24×14 layer; nothing else ticks.

### 5.6 Sound design
Three cues, synthesised once into tiny `.caf` files bundled with the helper, each ≤ 0.6 s, mastered to −20 LUFS. Played through the helper's **AudioService** (one owner; later it also owns the mic and TTS and does the ducking).

| Cue | When | Sound |
|---|---|---|
| **«Тук-тук»** | a new request (root, or bubbled from a child); also the away-digest if something needs you | two soft low wooden knocks, 170 Hz body + felt-mallet click, 90 ms apart, 0.32 s total |
| **«Дзынь»** | a root or family finished (once per family; batched within 20 s → one cue) | two-note glass bell, E5 → B5, 0.5 s tail |
| **«Бум»** | a root or family turn died (not child failures, not tool errors, not rate-limit auto-retries) | single muted low thump, 110 → 80 Hz, 0.4 s |

- Volume: default **25%** with a perceptual curve (`v²`); the slider 0–100% has a ▶ preview per cue.
- Same thread + cue at most once per 10 s. At most 1 cue per 3 s globally; the rest are dropped, not queued.
- Silent when:
  - quiet mode is on;
  - in a call;
  - Focus is on (if granted);
  - the screen is locked (deferred to the digest);
  - bb is frontmost on that thread;
  - within 5 s after wake;
  - in fullscreen with the setting "Ничего".
- No ambient heartbeat sound, ever. The heartbeat is visual only.

---

## 6. Settings (bb plugin settings = one source of truth; the helper only reads them)
Grouped and Russian-first. "Дополнительно" is collapsed by default.

| Group | Key | RU label | EN label | Type / default |
|---|---|---|---|---|
| Основное | `enabled` | Показывать чёлку | Show the notch | bool / on |
| | `language` | Язык | Language | ru · en / ru |
| | `hotkey` | Горячая клавиша | Hotkey | recorder / ⌃⌥T |
| | `display` | Экран | Display | Встроенный · Где курсор · Главный / Встроенный |
| Отображение | `look` | Вид | Look | Чёрный · Стекло / Чёрный |
| | `heartbeat` | Кардиограмма в левом ухе | Heartbeat in the left ear | bool / on |
| | `showProject` | Показывать проект | Show project | bool / on |
| | `peekRows` | Строк при наведении | Rows on hover | 3–8 / 5 |
| | `hoverDelay` | Задержка наведения, мс | Hover delay, ms | 80–600 / 150 |
| Внимание | `alertKinds` | Сигнал для: вопросов · планов · разрешений · сбоев | Alert for: questions · plans · approvals · failures | multi / all |
| | `toasts` | Показывать «Итог» | Show results | bool / on |
| | `toastSeconds` | Сколько держать «Итог», с | Result toast duration, s | 0–20 / 6 |
| | `stallMinutes` | Считать, что агент молчит, через, мин | Mark agent silent after, min | 2–30 / 6 |
| | `fullscreen` | В полноэкранном режиме | In fullscreen | Только «нужно вам» · Как обычно · Ничего |
| Звук | `sound` | Звуки | Sounds | bool / on |
| | `volume` | Громкость | Volume | 0–100 / 25 |
| | `cues` | Тук-тук · Дзынь · Бум (▶) | Knock · Chime · Thud (▶) | per-cue toggles / all on |
| | `quietInCalls` | Тихо в созвоне | Quiet during calls | bool / on |
| | `quietInFocus` | Тихо в режиме «Фокус» | Quiet in Focus | bool / on |
| Приватность | `redactInCalls` | Скрывать текст в созвоне | Hide text during calls | bool / on |
| Дети | `childrenDefault` | Дети в списке | Children in list | Свёрнуты · Развёрнуты / Свёрнуты |
| | `childAlerts` | Сигналы от детей | Alerts from children | Только запросы · Запросы и сбои · Никогда / Только запросы |
| Уборка | `hygieneDays` | Предлагать убрать треды без движения, дней | Suggest archiving threads idle for, days | 0 (off)–60 / 14 |
| Дополнительно | `diagnostics` | Журнал помощника | Helper log | bool / on |
| | (button) | Пересобрать помощник | Rebuild helper | — |

---

## 7. Copy (Russian default · English)
Plurals use the CLDR Russian rules (one: 1, 21…; few: 2–4, 22–24…; many: 0, 5–20, 25…). They are written as `{n} агент|агента|агентов`.

| Surface | RU | EN |
|---|---|---|
| a11y left ear | Экипаж работает: {n} агент\|агента\|агентов | Crew working: {n} agent(s) |
| a11y right ear | Ждут вас: {n} | Waiting for you: {n} |
| Chin kinds | Вопрос · План · Разрешение · Форма · Сбой | Question · Plan · Permission · Form · Failed |
| Chin more | ещё {n} ждут\|ждут\|ждут | {n} more waiting |
| Chin hint | ⌃⌥T — ответить | ⌃⌥T to answer |
| Deck title | Экипаж | Crew |
| Deck counts | {n} в работе · {m} ждут\|ждут\|ждут | {n} working · {m} waiting |
| Chips | Все · Ждут · В работе · Готово | All · Waiting · Working · Done |
| Sections | Нужно вам · В работе · Готово | Needs you · Working · Done |
| Section action | Отметить все | Mark all done |
| Plan step | шаг {i}/{n} | step {i}/{n} |
| Swarm | {a}/{b} · {w} ждёт\|ждут\|ждут · {f} ✕ | {a}/{b} · {w} waiting · {f} ✕ |
| Children summary | +{n} готово · +{m} в работе | +{n} done · +{m} working |
| Context | контекст {p}% | context {p}% |
| Queue | +{n} в очереди | +{n} queued |
| Background | фон {n} | {n} in background |
| Stalled | Молчит {n} мин · последнее: {ticker} | Silent {n} min · last: {ticker} |
| Waits | Ждёт {n} дочерний\|дочерних\|дочерних · Workflow «{name}»: фаза {i}/{n} · В очереди: лимит параллельности · Ждёт хост «{name}» · Запускается… · Останавливается… | Waiting on {n} child(ren) · Workflow "{name}": phase {i}/{n} · Queued: concurrency limit · Waiting for host "{name}" · Starting… · Stopping… |
| Times | только что · {n} мин назад · {n} ч назад · вчера | just now · {n} min ago · {n} h ago · yesterday |
| Approval | Хочет выполнить · Хочет изменить {n} файл\|файла\|файлов · Хочет доступ: {what} | Wants to run · Wants to edit {n} file(s) · Requests access: {what} |
| Approval buttons | Разрешить · На сессию · Отклонить · Отклонить с комментарием… | Allow · For session · Deny · Deny with note… |
| Risky | Опасно: {reason} · Удерживайте, чтобы разрешить | Risky: {reason} · Hold to allow |
| Risk reasons | удаление файлов · права администратора · принудительный push · сброс ветки · внешняя отправка | deleting files · admin rights · force push · branch reset · external send |
| Question | Вопрос от агента · Свой ответ… · Пропустить · Далее · Отправить ответы · Вопрос {i} из {n} | Agent asks · Other answer… · Skip · Next · Submit answers · Question {i} of {n} |
| Plan | План на согласование · {n} шаг\|шага\|шагов · Одобрить план · Доработать… · Продолжить планирование | Plan for review · {n} step(s) · Approve plan · Revise… · Keep planning |
| Plan note | Комментарий уйдёт агенту, план будет отклонён | Your note goes to the agent; the plan is declined |
| Deny note | Агент получит отказ и ваш комментарий | The agent gets the denial and your note |
| Generic | Этот запрос отвечается в bb · Открыть в bb | Answer this request in bb · Open in bb |
| Toast | Завершено · Итог · Открыть · Ответить · Готово | Finished · Result · Open · Reply · Done |
| Toast batch | Завершено {n} | {n} finished |
| Failure toast | Сбой · Повторить · Открыть | Failed · Retry · Open |
| Rate limit | Лимит {provider}, сброс в {time} | {provider} limit, resets at {time} |
| Flash | Разрешено · Отклонено · Отправлено · Подсказка отправлена · В очереди · План одобрен · Остановлено · Отмечено · В архиве — ⌘Z вернуть · Возвращено | Allowed · Denied · Sent · Steer sent · Queued · Plan approved · Stopped · Marked done · Archived — ⌘Z to undo · Restored |
| Stop confirm | Остановить? Нажмите ⌘. ещё раз · Остановить семью ({n} в работе)? | Stop? Press ⌘. again · Stop the family ({n} working)? |
| Reply field | Ответить агенту… · Подсказать на ходу… | Reply to agent… · Steer while it works… |
| Reply hints | ↩ отправить · ⌥↩ в очередь · esc отмена | ↩ send · ⌥↩ queue · esc cancel |
| Errors | Не получилось: запрос уже закрыт · Не получилось: {reason} · Нет связи с bb · Переподключаюсь… · Данные на {time} | Couldn't: request already closed · Couldn't: {reason} · bb not reachable · Reconnecting… · Data as of {time} |
| Empty | Всё спокойно · Никто не работает · Ничего не найдено | All quiet · No one is working · Nothing found |
| Quiet | Тишина · на 1 час · до утра · пока не выключу · Тишина до {time} · Выключить тишину | Quiet · for 1 hour · until morning · until I turn it off · Quiet until {time} · Turn off quiet |
| Away | Пока вас не было · {n} завершено · {m} ждёт\|ждут\|ждут · {f} сбой\|сбоя\|сбоев | While you were away · {n} finished · {m} waiting · {f} failed |
| Call | Скрыто на время созвона · В созвоне — тихо | Hidden during a call · In a call — quiet |
| Search | Поиск по тредам… · Ещё в bb | Search threads… · More in bb |
| Hygiene | Живых тредов {n} · {m} без движения {d}+ дн · Убрать… · Убрать {m} в архив? · Убрано {m} — ⌘Z вернуть | {n} live threads · {m} idle {d}+ days · Clean up… · Archive {m}? · Archived {m} — ⌘Z to undo |
| Usage | Лимиты · 5 ч · 7 дн · сброс {time} · Почти исчерпан лимит {provider} | Limits · 5h · 7d · resets {time} · {provider} limit nearly used |
| Menu-bar item | Открыть экипаж · Тишина ▸ · Настройки… · Перезапустить помощник · Выйти | Open crew · Quiet ▸ · Settings… · Restart helper · Quit |
| Settings hotkey | Сочетание занято другим приложением | Shortcut is used by another app |
| Build | Собираю помощник… · Нужны Command Line Tools: xcode-select --install · Сборка не удалась — журнал: {path} | Building helper… · Install Command Line Tools: xcode-select --install · Build failed — log: {path} |

---

## 8. Three signature details (clearly better than island)

1. **The heartbeat ear with stall detection («Молчит»).**
   - Island's companion shows a *mood*. Tuk shows *vital signs*: every agent action is a beat, and the knock is a visible double beat in sync with the knock sound.
   - The trace flatlines when work silently stalls. That covers a provider hang, a child blocked on the concurrency limit (which bb blocks silently today) or a waiting host. The lane then says "Молчит 7 мин · последнее: Slack: читает #ops-alerts".
   - Island marks such threads as "running" forever.
2. **«Рой» (swarm) family lanes.**
   - A 24-child fan-out is **one** lane with a segmented timeline bar ("18/24 · 1 ждёт · 1 ✕").
   - Blockers from children and grandchildren bubble up with breadcrumbs. Completion is announced once per family, with one Итог, one «дзынь».
   - Island lists children as duplicate top-level rows and pings per child failure.
3. **«Итог» toasts with live «Сейчас» lanes.**
   - Every running lane speaks Russian ("Правит tracker.ts", "Asana: переносит … ↗", "шаг 4/6", "18:42").
   - Every completion arrives as a *result*: an Итог line plus facts and Open ↩ / Reply R / Done D. It then flies into the ear instead of vanishing.
   - Outbound actions carry ↗, so sends are never invisible.
   - Island shows "Done" with an English status and opens bb on hover (focus theft). Tuk never opens anything on hover.

Also better by construction:
- Russian-first copy with real plurals.
- Key-code shortcuts that work in the Russian layout.
- A rebindable hotkey that avoids input-source chords.
- Undo for done and archive.
- Call-aware quiet and redaction.
- Events-first plugin with no 15 s full re-list and no per-event timeline reads.
- An async build with saved logs.

---

## 9. Architecture (short; leaves room for voice)

```
bb server ─ plugin "tuk" (server.ts)
  ├─ Model: full sweep at start/reconnect/5 min; bb.sdk.subscribe("thread:changed") + bb.events.on(...)
  │    families (parentThreadId + experimental_listDescendants), classification, stall timers
  ├─ Activity: on experimental_thread.events → events.list(item/started|completed, limit 6) for ranked lanes only
  │    → RU/EN one-liners, planSteps, turn start; debounce 500 ms/thread; ≤ 1 ticker change / 2 s
  ├─ Settle: experimental_thread.settled → 2.5 s verify → Итог extraction → toast/alert events
  ├─ HTTP (auth:"token"): GET /snapshot · POST /intent  ·  WS /events: {v, rev, patches[] , cues[]}
  ├─ CLI: bb tuk status|doctor|restart|snapshot|quiet <dur>
  └─ background.service("helper"): async swiftc build (hash-cached, logged), spawn, stdin handshake, supervise
Tuk.app (LSUIElement, SwiftUI + AppKit)
  ├─ Geometry · Panel · Presentation FSM: dormant|compact|peek|card|deck  + overlay channel: chin|toast|digest|hud(reserved)
  ├─ Store (applies patches) · Clock (1 Hz only when visible) · Heartbeat (beat queue → 8 fps layer)
  ├─ IntentBus (mouse, keys, CLI, later voice) → POST /intent
  └─ AudioService (cues now; mic level, wake word, TTS later — one engine, ducking)
```

- The contract has one versioned JSON Schema (`contract/v1.json`). TS types and Swift `Codable` are generated from it, or checked by a contract test. The helper sends its contract version in the handshake, and a mismatch gives a clear "обновите помощник" message.
- **Voice later**:
  - a `hud(listening|thinking|speaking)` overlay slot: the left ear shows the mic level, the chin shows the partial transcript;
  - Carbon key-release events for push-to-talk;
  - `bb.sdk.system.transcribeVoice` for speech-to-text.
  
  Nothing of this ships now. Check the user's separate `BB Voice.app` first.

---

## 10. Scope

### P0 — v1, one long session, 3–4 agents in parallel (plugin model · helper shell · cards/keys · copy/sound)
- **Plugin**:
  - model + families + classification (incl. stalled and queued);
  - «Сейчас» one-liners (RU/EN map), turn timers, plan steps when present (hidden if the shape is unverified);
  - quiet completion + Итог extraction;
  - WS patches; intents (open, approve/deny, answer, plan approve/revise, reply/steer, stop, mark done, archive + undo, retry);
  - CLI `status|doctor|restart|snapshot`;
  - async logged build.
- **Helper**:
  - geometry; dormant/compact (heartbeat + score); chin; peek; deck with sections and swarm bars (children expand, max 2 indents); card mode for question, plan, command/permission approval (file change = file list + open in bb);
  - Итог toast (single + batched) with fly-to-ear;
  - keyboard map; ⌃⌥T rebindable;
  - three cues + volume; quiet rules: manual quiet, lock/wake digest, bb-frontmost suppression;
  - fullscreen "only needs you"; external capsule (built-in / main policy);
  - RU/EN strings with plurals; Reduce Motion.
- **Acceptance**:
  - idle CPU ≈ 0% when dormant, < 60 MB RSS;
  - 10 running threads with a 24-child fan-out show as ≤ 10 lanes;
  - a child question is answerable from the notch;
  - a family completion gives one sound.

### P1
- Stall threshold tuning UI and the "queued on concurrency limit" explanation linking to `concurrency-limit`.
- Usage meters footer + compact near-limit pip.
- Search, including server `thread search` and project filter `@`.
- Hygiene line and bulk archive with undo.
- Call detection auto-quiet + redaction; Focus status.
- Liquid Glass look; trackpad swipes; "Где курсор" display policy.
- MCP forms and multi-question forms; full diff viewer for file changes; risky-command hold-to-allow.
- Helper log viewer in `bb tuk doctor`.

### P2
- Voice HUD (listening / thinking / speaking) on the reserved overlay slot; push-to-talk; wake word later (opt-in).
- Optional AI Итог via bb cloud (after a cost check approved by the user).
- Focus Filter intent; haptic tick on Force Touch trackpads.
- «Кардиограмма дня»: a scrollable day timeline of the crew's beats, done/failed markers and time spent waiting on you.
- Custom sound packs; per-project mute; one-key "new thread here" quick capture; iPhone Live Activity mirror.

---

## 11. Open questions for the prototype
1. Exact `planSteps` item shape for Codex vs Claude Code in bb 0.52 (`events.list` on a live thread).
2. The `experimental_thread.events` rate with 10 busy threads. Is the per-lane `events.list` (≈ 2 ms, 1.4 KB) affordable at 1/s × 10? The budget assumes yes.
3. Whether `INFocusStatusCenter` works for an ad-hoc-signed LSUIElement helper.
4. CoreAudio "running somewhere" false positives (for example a dictation app holding the mic).
5. Activation of bb from a non-activating panel click (see `../sdk.md` §5.2).
