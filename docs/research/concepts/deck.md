# Мостик (Mostik): a keyboard-first command deck for bb, in the notch

Status: **concept (proposed, not built)**. Angle: COMMAND DECK. Date: 2026-12-11.
Mockup: `deck.html` in this folder (1512×982, static, inline CSS/SVG, no JS and no network).
- **Centre:** the hero deck hangs from the real notch (600×574 pt) with 7 families. Row 1 is expanded to show its
  children.
- **Numbered frames:**
  1. ears, empty and calm
  2. ears, two need you, with the fuel line
  3. approval signal with a diff
  4. family toast
  5. question card
  6. hover peek
  7. return digest
  8. external-display capsule
- **Under the deck:** state legend, sizes, key map.

The throwaway generator is `/tmp/notch-scratch/deck/gen.py`.
Inputs: `../sdk.md`, `../island-study.md`, `../landscape.md`, `../../bb-inventory.md`. Also one read-only call to
`provider-usage-local.getUsage` (`force:false`; only the schema and window labels were used). Nothing was installed, enabled,
reloaded or messaged, and no bb thread or setting was touched.
Tags: **[SDK]** backed by `sdk.md`; **[ASSUMED]** must be checked in the first build slice.

---

## Кратко (RU)

- **Мостик** — «капитанский мостик» для агентов bb. Он живёт в чёлке и буквально перекидывает мостик между
  двумя половинами строки меню. Это колода для разбора с клавиатуры: открывается по ⌃⌥Space, j/k выбирают строку,
  y/n отвечают «да»/«нет», 1–9 выбирают вариант ответа, r — ответить, o — открыть в bb, e — прочитано,
  ⌘Z — отменить. Клавиши работают и в русской раскладке.
- **Единица — семья, а не тред.** Родитель и его дети (до 24) показываются одной строкой с «лесенкой»
  (24 сегмента разной формы) и счётом «18/24». Вопрос внука всплывает к корню вместе с путём к нему.
  Завершение объявляется один раз на всю семью. Дети не звенят.
- **Два силуэта.** Колоду вызываете вы сами, и только ей можно занимать «плечи» строки меню: там стоят
  счётчики полос и лимиты подписок. Всё, что появляется само (подсказка, сигнал, тост), идёт через
  «горлышко» шириной с ушки и расширяется только ниже строки меню. Строку меню оно не закрывает.
- **Ушки.** Левое ушко «вам»: тип самого срочного запроса и общее число. Правое ушко «работа»: число живых
  семей с кольцом общего прогресса. Если какой-то лимит подписки занят на 85 % и больше, под правым ушком
  появляется янтарная «топливная полоска».
- Чёрный корпус, у каждого состояния своя форма значка (рука, облачко, планшет, восьмиугольник, кольцо,
  галочка), три коротких звука, тишина в полноэкранном режиме и при блокировке. После разблокировки вместо
  пачки уведомлений приходит одна «сводка возвращения».
- В P0 входит всё, что нужно для ежедневной работы: колода, карточки, клавиатура, семьи, лимиты, звуки
  и RU/EN. В P1 — режим показа экрана, Focus, прогноз лимита и удержание для опасных команд. В P2 — голос.

---

## 0. The pitch

You supervise 10–25 agents at once. Most are Codex (81 %), more than half are children of other agents, and many are
Russian "ops" threads. You need three things from the top of the screen:
1. a glance that says **whether anything needs you** and **how much is still running**;
2. a deck you can **clear in seconds without touching the mouse**;
3. **silence** for everything else.

Мостик does exactly this. It is not a pet or a media widget, it never moves bb in front of you on its own,
and it never sends a sound for a child thread.

---

## 1. Name

**Мостик / Mostik** (from «капитанский мостик», a ship's bridge).
- It is the command deck from which you run the crew of agents. The notch is also literally the little bridge
  between the two halves of the menu bar.
- It is two syllables, native Russian, and easy to write in Latin letters (`mostik`, with no ё/ч problem).
- The diminutive fits the user's own word, «чёлка».

**How «чёлка» stays:** «чёлка» remains the name of the *surface*, and Мостик is the *product* that lives in it. The copy
says it directly: «Мостик живёт в чёлке». Each presentation has its own word:

| Word (RU) | Presentation (EN) |
|---|---|
| ушки | compact ears |
| подсказка | hover peek |
| сигнал | attention alert |
| колода | expanded deck |
| тост | completion toast |
| капсула | external-display capsule |

**Identifiers.**
- Package: `bb-plugin-mostik`. Plugin id and CLI: `mostik` (`bb mostik status`).
- Helper: `Mostik.app`, bundle id `app.mostik.helper`.
- Source path: `/Users/work/.agents/plugins/bb-plugin-mostik`. This follows the user's convention for path plugins (`sdk.md` §1.4).

**Collision check** (web search, 2026-12-11):
- No macOS notch utility or agent companion called Mostik/Мостик was found.
- Category names cluster around "Notch\*" (NotchNest, NotchThings, NotchNook, MacNotch) and "\*Island" (Vibe Island,
  CodeIsland, Ping Island…), plus Halo and Mochi.
- `mostik` is not a bb core command and not the CLI name of an installed plugin (`sdk.md` §7.1).

**Alternates considered:**
- **Рубка** (Rubka, wheelhouse). Rejected because «рубка» also means chopping.
- **Вахта** (Vakhta, the watch). Rejected because it reads like shift work.
- **Чёлка** (Chyolka). Hard to transliterate and too generic. It is kept as the name of the surface instead.

---

## 2. Presentations and states

### 2.1 Geometry comes from the screen, never constants
`N` is the notch width and `H` the notch height. Both are computed at runtime from `NSScreen.auxiliaryTopLeftArea`,
`auxiliaryTopRightArea` and `safeAreaInsets.top`, and recomputed on `didChangeScreenParametersNotification`.

| Display (scaled resolution) | N × H (pt) | Menu bar (pt) | Source |
|---|---|---|---|
| 14" at 1352×878 (this Mac) | 166 × 29 | 30 | measured, `landscape.md` §7.1 |
| 14" at 1512×982 (default) | ≈185 × 32 | ≈33 | scaled from the measurement (the physical notch is ≈371×65 px) [ASSUMED] |
| 16" at 1728×1117 (default) | ≈185 × 32 | ≈33 | same panel density and notch hardware [ASSUMED] |

On this Mac the free gap between the notch and the first status item is **55 pt** (measured). Every width below
fits inside it.

### 2.2 Two silhouettes (the shape rule)

```
 ── menu bar ───────────╮▓▓▓▓▓▓ notch ▓▓▓▓▓▓╭──────────────────     ПЛЕЧИ (shoulders) — deck only
 ╭──────────────────────╯                  ╰──────────────────╮   top edge spans the whole deck width;
 │  lanes in left shoulder        meters in right shoulder     │   concave 10 pt fillets meet the bezel
 │  …rows…                                                     │
 ╰─────────────────────────────────────────────────────────────╯   bottom radius 22

 ── menu bar ──────────╮ear▓▓▓ notch ▓▓▓ear╭────────────────────    ГОРЛЫШКО (neck) — everything unsolicited
                ╭──────╯                   ╰──────╮                 menu-bar band ≤ ears width (N+2E);
                │   signal / peek / toast body    │                 flares out only below the menu bar
                ╰─────────────────────────────────╯
```

- **Плечи (shoulders):** only the **user-invoked deck** may cover menu-bar real estate near the notch. You opened
  it, Esc closes it at once, and its shoulders do useful work (§2.4).
- **Горлышко (neck):** the peek, signal, toast and return digest never get wider than the ears inside the menu-bar
  band. They flare out with a concave 12 pt fillet just under the menu bar.
  **Rule: «Само пришедшее не закрывает строку меню»** (nothing unsolicited covers the menu bar). The rule exists
  because island's alerts and wide peeks hid the status items that sit 55 pt from the notch (`landscape.md` anti-pattern 2).
- Both shapes are one SwiftUI `Shape` with animatable parameters: `neckWidth`, `bodyWidth`, `bodyHeight`,
  `topFillet`, `neckFillet`, `bottomRadius`. When `bodyWidth == neckWidth` it is the compact ears, and when
  `neckWidth == bodyWidth` at full height it is the deck. So every transition is a single morph, never a swap.

### 2.3 Sizes (points)

| Presentation | Menu-bar band width | Body width | Height | Top fillet | Neck→body fillet | Bottom radius |
|---|---|---|---|---|---|---|
| Dormant | N (hardware) | none | H | none | none | hardware (≈8–10) |
| **Ушки** (compact) | N + 2E | none | H | 6 | none | 10 |
| **Подсказка** (peek) | N + 2E | 420 | H + 8 + 30·rows (≤3) + 26 | 6 | 12 | 18 |
| **Сигнал** (alert) | N + 2E | 440 | H + content, ≤ 320 | 6 | 12 | 20 |
| **Тост** (done) | N + 2E | 400 | H + 66 | 6 | 12 | 18 |
| **Сводка возвращения** (digest) | N + 2E | 400 | H + 74 | 6 | 12 | 18 |
| **Колода** (deck) | 600 (setting 560 / 600 / 680) | 600 | H + 44 + list + 34, ≤ min(600, visibleHeight − 80) | 10 | none | 22 |
| **Капсула** (no notch) | 52–280 (hugs content) | none | 22, top + 1 | none | none | 11 (pill) |
| Deck under the capsule | none | 600 | as the deck | none | none | 18 on all corners, 6 pt below the menu bar |

- **Ear width `E`.** E is 30 pt for one digit, 38 for two digits and 44 for "99+". Both ears always take the
  **same** width (HIG: similarly sized). The ear glyph is 12 pt, then a 4 pt gap, then digits in SF Pro Rounded
  Semibold 12 with monospaced digits. Content is centred vertically on the notch band.
- **Free-gap guard (P1).** Read the first status item's `minX` from the `CGWindowList` bounds at layer 25. If
  `gap − 8 < E`, the ears fall back to **lamp mode**: 8 pt lamps with no digits.
- **Inner spacing.** Padding is 12. Radii are concentric: cards 10, rows 8, keycaps 4, chips 6.
- **Window.** It is sized once to the largest presentation plus 24 pt of shadow margin and is never resized
  mid-animation (`landscape.md` §7.3). Pixels outside the visible shape are click-through.
- **Deck shadow.** `0 14 40 rgba(0,0,0,.55)`. The other presentations have no shadow, because they read as hardware.

### 2.4 States, one by one

| State | When | What is visible |
|---|---|---|
| **Dormant** («пусто») | nothing needs you, nothing is live, nothing is unread | The shape equals the hardware notch, so it is invisible. No timers run and nothing animates. |
| **Ушки — спокойно** (calm) | something is live or there is unread done, but nothing needs you | Left: ✓ and the unread-done count (green), or a dim arch logo if there is none. Right: live family count with a progress ring. |
| **Ушки — нужно вам** (needs) | ≥1 pending interaction anywhere in a family | Left: glyph of the most urgent kind plus the **total** needs count. A 4 pt second lamp appears when the kinds are mixed. The key line is tinted with the state colour at 35 %. Right: unchanged. |
| **Ушки — сбой** (failed) | a root run died (no retry queued), unread | Left: octagon and count (coral). Lower priority than needs. |
| **Топливная полоска** (fuel line) | any subscription window ≥ 85 % used | A 2 pt amber underline under the right ear, with no extra width. At ≥ 95 % it turns coral. Hover shows "Claude 5ч — 91 %, сброс 16:40". |
| **Сигнал** (alert) | `interaction.pending`: question, approval or plan; optionally a root failure | The neck silhouette drops with the **full card**, mouse-answerable through first-mouse clicks. It shows for 12 s or while hovered, then retracts into the left ear; the request stays pending there. An outside click retracts it but never dismisses it. It never takes key focus; ⌃⌥Space arms the keyboard on it. Several requests get a pager, «1 из 3 ›». |
| **Подсказка** (peek) | 150 ms hover dwell on the ears or notch | Neck silhouette with the top 3 families, one line each: glyph, title, now-doing, time. It is not key. A click opens the deck on that row. |
| **Колода** (deck) | ⌃⌥Space, a click on the ears or peek, or two-finger swipe down (P1) | Shoulders silhouette with lanes, search, project chips, list, inline cards and a footer. Opened by hotkey it is **armed** (key window, keycaps shown); opened by click it is armed too. Opened by hover it is never armed. |
| **Тост** (done) | a **root family** settled: root idle and every descendant settled; completions within 8 s are batched | Neck silhouette: ✓, title, a one-line summary, the family ladder and duration, plus «o Открыть · e Прочитано». After 5 s it merges into the left-ear ✓ count. |
| **Сводка возвращения** (return digest) | unlock or wake after ≥ 5 min, or the end of quiet mode | One neck card, «С возвращением · вас не было 48 мин · 2 нужно вам · 4 готово · 1 сбой», then «⌃⌥Space — разобрать». It replaces replaying the deferred alerts one by one. Shows for 8 s. |
| **Тихий режим** (quiet) | manual (1 h / until tomorrow / on), quiet hours, Focus (P1) | Ears only. No signal, toast or sound. Needs counts still update. A moon glyph sits at the bottom-right of the right ear. |
| **Полноэкранный** (fullscreen) | the frontmost app is fullscreen on that display | The ears hide unless needs > 0. Then only the **left lamp** shows inside the black band beside the notch. No signal and no toast. The "needs" cue plays at 50 % volume. The hotkey still opens the deck as a non-activating panel, so the fullscreen app keeps its Space. |
| **Блокировка / сон** (lock and sleep) | `com.apple.screenIsLocked`, screens sleep | Everything is frozen with zero CPU, and alerts and sounds are deferred. On unlock there is 5 s of grace, then the digest. On wake there is a full resync. |
| **Нет связи** (disconnected) | the WebSocket closed or bb is not running | The right ear shows a dashed ring. The peek and deck carry a banner «Нет связи с bb · переподключение…», and rows dim with a "stale" time. Actions are disabled. |
| **Режим показа** (presenting, P1) | manual toggle, or auto-detect of screen share / recording | Titles become «Тред · Alpina AI». Question and plan text is hidden behind «Показать (удерживайте Space)». Sounds are muted. |
| **Капсула** (no notch) | lid closed, or an external display without a notch | A black 22 pt pill at the top centre, inside the 24 pt menu bar: the same two ears joined by a 1 pt divider. Liquid Glass is optional here. The deck drops 6 pt below the menu bar as a floating card with radius 18. |

**Display policy.**
- P0: use the built-in notched screen if it exists, otherwise the main screen as a capsule.
- P1 adds «Экран с курсором при открытии»: the hotkey opens the deck on the screen under the mouse. Signals go to
  the screen with the key window.
- There is never a fake notch on a notch-less display (`landscape.md` §2).

---

## 3. Interactions

### 3.1 Input ladder

| Input | Result | Notes |
|---|---|---|
| Hover over ears/notch | **Peek** after a 150 ms dwell | Velocity gate: passes faster than 1 200 pt/s across the top edge are ignored. Exit grace is 350 ms. The hover never opens the deck and never opens bb; island's default of opening done threads on hover is rejected. |
| Click on ears, peek or signal | **Deck**, armed, positioned on the clicked item | A click on a button inside a signal acts directly (first mouse). |
| **⌃⌥Space** (global, configurable) | Toggles an armed deck. If anything needs you, it opens **on the oldest pending request** with its card expanded. | Carbon `RegisterEventHotKey`, so no Accessibility permission is needed. It is layout-independent. If the chord is taken, Мостик says so in the deck footer and in `bb mostik doctor`. |
| Two-finger swipe down / up on the notch (P1) | Open / close the deck | Scroll events are read only while the pointer is over the hot rect. |
| Esc | Peels one layer: text field → card → search → deck | When the deck closes, focus returns to the previous app. Мостик never activated it in the first place. |

**Armed state.** The deck panel is key, but the app is not activated (non-activating `NSPanel` [SDK, landscape §7.3]).
- A 1 pt inner rim appears at `rgba(255,255,255,.14)`.
- Row numbers and keycap hints fade in.
- The footer shows «⌨ клавиатура».

**Keys are matched by physical key code** (`kVK_ANSI_J` …). So j/k/y/n/e/r/o work in the ЙЦУКЕН layout as
о/л/н/т/у/к/щ, without switching input source. Text fields receive real characters, including the Russian IME.

### 3.2 Keyboard map (18 keys plus ⇧ variants and arrow aliases; deck armed)

| Key | Where | Action (RU) | Action (EN) |
|---|---|---|---|
| `j` / `↓` | list, card options | следующая строка / вариант | next row / option |
| `k` / `↑` | list, card options | предыдущая | previous |
| `l` / `→` | family row | раскрыть детей | expand children |
| `h` / `←` | child row / family | к родителю / свернуть | to parent / collapse |
| `Tab` / `⇧Tab` | list | полосы: Все → Нужно → В работе → Готово | cycle lanes |
| `↩` | row | раскрыть карточку на месте | expand the inline card |
| `↩` | card | главное действие по умолчанию (отправить ответ, «далее») | default action |
| `y` | card | **да**: разрешить / утвердить план / повторить | **yes**: allow / approve plan / retry |
| `⇧Y` | approval card | разрешить на сессию (только если предложено) | allow for session (if offered) |
| `n` | card | **нет**: отклонить / доработать план / закрыть | **no**: deny / keep planning / dismiss |
| `⇧N` | approval or plan card | отклонить с причиной (поле ввода) | deny with a reason |
| `1`–`9` | question card / list | выбрать вариант / перейти к строке N | pick option / jump to row N |
| `r` | any row or card | ответить (поле ввода); `↩` в очередь, `⌘↩` направить сейчас | reply; ↩ queue, ⌘↩ steer now |
| `x` `x` | live row | стоп (двойное нажатие за 1,5 с) | stop (double tap) |
| `e` / `⇧E` | row, family, section header | прочитано (вся семья / весь раздел) / в архив | mark read (family or section) / archive |
| `o` | row, card | открыть в bb | open in bb |
| `/`, `p` | deck | поиск / фильтр по проекту (1–9, 0 = все) | search / project filter |
| `⌘Z` | deck | отменить последнее действие | undo last action |
| `?` | deck | шпаргалка по клавишам | key cheat sheet |

Grammar: **y always means "yes / go on", n always means "no / not now"**, on every card type. Digits always mean
"pick". So nobody has to learn per-card shortcuts.

### 3.3 How to …

| Task | How | What Мостик calls [SDK §4] |
|---|---|---|
| Approve | `y`. On a dangerous command (`rm -rf`, `sudo`, `git push --force`, a DB `DROP`, "send external message"), **hold `y` for 600 ms** (P1; P0 only marks the card with a warning) | `interactions.resolve({decision:"allow_once", grantedPermissions:null})`. `permission_grant` → `subject.permissions` |
| Approve for the session | `⇧Y` (shown only if it is in `availableDecisions`) | `allow_for_session` + `subject.sessionGrant` |
| Deny | `n` | `resolve({decision:"deny"})` |
| Deny with a reason | `⇧N`, type, `↩`. The card says «Отклоню и отправлю причину агенту». | `deny`, then `threads.send({mode:"auto"})` [ASSUMED per provider] |
| Answer a question | `1`–`9`. Single question with single choice: submits at once, with a 1.5 s «Отменить ⌘Z» chip. Multi-select: digits toggle, `↩` submits. Multiple questions: `↩` goes to the next, `⌘↩` «Отправить все». Free text: `r`. | `resolve({kind:"user_answer", answers})`; plugin forms: `respond` |
| Approve a plan / ask for changes | `y` = «Утвердить план». `n` = «Доработать», which opens the field; on `↩` it runs `deny` + `send(feedback)`. The card says both steps happen. (island's Feedback left the plan pending.) | `allow_once` / `deny` + `send` |
| Reply / steer | `r`, then `↩` = send (idle: start; live: **queue after this turn**) or `⌘↩` = **steer now**. Text sends wait **3 s** with «Отправляется… ⌘Z» before dispatch (setting 0–5 s). | `send({mode:"queue-if-active"})` / `send({mode:"steer-if-active"})` |
| Stop | `x` `x`. The row shows «x ещё раз — остановить». | `threads.stop` |
| Mark done | `e`. On a family it marks root and descendants. On a section header it marks the whole section. Undo with `⌘Z` for 8 s. | `markRead` (undo `markUnread`) |
| Archive | `⇧E`, with undo for 8 s | archive / unarchive [ASSUMED API names] |
| Retry a failed run | `y` on an error card | `threads.retry` |
| Open in bb | `o` or a click on ↗. The deck collapses unless pinned. A child opens the child. | `threads.open({threadId, file:null})`, then activate bundle `dev.bb.desktop` (no hard-coded path); see sdk §5.2 |
| Undo | `⌘Z`: last mark read, archive, unsent reply or (1.5 s window) single-click answer. Approvals and stops are final, which is why they have hold/double-tap. | inverse call or cancel of the queued send |

### 3.4 Children (families)

- **The model.** A *family* is a visible root plus all visible descendants (depth ≤ 2 here). Hidden workflow
  workers count only through the root's `activity.*` counters. **One row per family.**
- **Family state** is the most urgent member state, in this order: approval > question > plan > failed (unread) >
  live > waiting on children / queue > done (unread) > idle.
- **Roll-up text.** «18/24 ✓ · 1 ждёт вас · 2 сбоя · 3 в работе». The ladder is a 24-segment micro-bar with one
  segment per child, coded by shape *and* colour:

  | Child state | Segment |
  |---|---|
  | done | solid green |
  | failed | coral with diagonal hatch |
  | needs you | outlined teal with a dot |
  | live | blue lower half |
  | idle/pending | grey 25 % |

  Segments are sorted done → live → needs → failed, so the bar reads as progress. Above 24 children the segments
  become proportional. Shape is coded by segment height and pattern as well as colour (needs = tallest, live = half,
  idle = stub, failed = hatched).
- **Hoisting.** A pending request at any depth makes the root show the needs glyph. Line 2 becomes the breadcrumb
  «Вопрос в «ветка 7 · OpenRouter fallback»». `↩` on the family opens **that child's card** directly.
- **Expanding.** `l`/`→` shows children inline, indented 22 pt with a 1 pt tree guide. They are sorted needs →
  failed → live → done, at most 8, then a summary row «+ ещё 21 · 18 готово · 2 в работе · 1 сбой». `↩` on that row
  shows all of them in an inner scroll.
- **Grandchildren** indent a further 14 pt.
- **Done once.** Only the root family produces a toast, «Готово: 24 из 24, 2 с ошибками». Child completions
  update the ladder silently.
- **Child failures.** Silent, unless every child of the family failed (one cue then).

### 3.5 How much fits, scrolling

- Normal density: 40 pt rows. Ten rows plus 3 section headers fit in the deck's ≤ 448 pt list.
- Dense density: 32 pt rows, 13 rows fit.
- Because families fold, 20 agents in ~6 families usually need **no scrolling**.
- The list is virtualised. Section headers stick to the top. A 2 pt overlay scroll indicator appears only while
  scrolling.
- `j` past the last visible row auto-scrolls with 2 rows of look-ahead.
- Signal and peek never scroll. A card body (diff, plan) scrolls internally after 220 pt, using `j`/`k` or the trackpad.

### 3.6 Search and filter

- **Lanes**, shown in the left shoulder with counts:
  - «Нужно» (needs + unread failures)
  - «В работе» (live + waiting)
  - «Готово» (unread done, 24 h)
  - «Все» (adds read/idle families from the last 7 days, capped at 60)

  `Tab` cycles them.
- **`/` search.**
  - Matches instantly, locally, across title, project, now-doing and last reply excerpt of every family in the
    snapshot. Children are matched and their parents shown.
  - Tokens: `@проект`, `is:нужно|работа|готово`, `cx` / `cc` (provider), `>2ч` (age).
  - P1: deeper results via bb's thread search when the SDK exposes it.
  - Esc clears the search.
- **`p` project filter.**
  - Chips appear under the search field, numbered 1–9, with 0 meaning all. The current project is remembered per session.
  - Projects get deterministic muted colours (square swatches, so they never look like state glyphs).

### 3.7 Focus and safety rules
- Never activates itself or bb unprompted. Only `o` or a click on ↗ brings bb forward.
- It never auto-expands into an armed state. Text fields take key status only after an explicit `r`, `/` or click.
- Pending requests are never lost: an outside click retracts them into the ear, and the hotkey returns you to them.
- Every reversible action can be undone with `⌘Z`. Irreversible ones need a hold or a double-tap.

---

## 4. Content model

### 4.1 Row anatomy (40 pt)

```
 [3] (?)  Судья r1 · таймаут                          ▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▯▯▯▨▨◫ 18/24   41:12
          ■ Alpina AI  cx  Вопрос в «ветка 7 · OpenRouter fallback»                    ◔ 64%
  │   │    │                                            │                              │     │
 key glyph title (13 pt; "ops:" / "fix:" prefix in      ladder + count (families only) time  context ring (≥ 60 %)
 cap      secondary colour so the name stands out)
```

| Field | Source | Rule |
|---|---|---|
| State glyph | derived family state | 14 pt; shape and colour per §5.2 |
| Title | `title ?? titleFallback` | One line, ellipsis at the end. A category prefix (`ops:`, `fix:`, `feat:`, `research:`) is dimmed. The full title appears in the inline card. |
| Project | `projects.list` | Square swatch plus name. It is the **primary tag**, because provider says little at 81 % Codex. |
| Provider | `providerId` | 2-letter mono mark in a 16×12 chip: `cx` Codex, `cc` Claude Code, `pi`, `oc`. Model only in the card. |
| Now doing | newest open `item/started` [SDK §3.3], `backgroundTasks[].description`, interaction subject | Mapped to a short Russian verb phrase (table below). Throttled to 1 update / 2 s per row; only for visible rows. |
| Time | `statusChangedAt` / `latestAttentionAt` | Live: `mm:ss` → «1 ч 12». Needs: «ждёт 3 мин». Done: «5 мин». Monospaced digits. |
| Ladder | descendants | Families only. Width = segments × 4 pt (max 96). |
| Context | `threads.context` | 10 pt ring when ≥ 60 %. Amber ≥ 85 %. Percentage text only in the card. |
| Badges | `queuedMessageCount`, bg tasks, `pinnedAt` | `↻2` queued, `⧗1` background task, pin glyph. Max 2 badges. |

**Now-doing phrases** (from `item.type`; Russian default):

| item.type | RU | EN |
|---|---|---|
| `commandExecution` | Запускает `npm test` | Running `npm test` |
| `fileChange` | Правит `worktree-merge.ts` | Editing `worktree-merge.ts` |
| `fileRead` | Читает `landscape.md` | Reading `landscape.md` |
| `search` / `webSearch` | Ищет «…» / Ищет в сети | Searching "…" / Searching the web |
| `webFetch` | Открывает `host` | Fetching `host` |
| `toolCall` (MCP) | `Asana`: `обновляет задачу` (server name, then tool verb) | `Asana`: `update task` |
| `delegation` | Делегирует (+N дочерних) | Delegating (+N children) |
| `reasoning` | Думает | Thinking |
| `agentMessage` | Пишет ответ | Writing reply |
| `plan`/`planSteps` | Планирует | Planning |
| `contextCompaction` | Сжимает контекст | Compacting context |
| idle + children live | Ждёт N дочерних | Waiting on N children |
| idle + workflow | Workflow «name» | Workflow "name" |
| queued | В очереди | Queued |

### 4.2 Cards (inline in the deck; the same component is the signal body)

**Header (all cards).** Glyph, kind word («Вопрос», «Разрешение», «План», «Сбой», «Готово»), family breadcrumb
(«Судья r1 › ветка 7»), project, provider, and the time waiting. On the right sit the pager «1 из 3 ›» and ↗ «Открыть в bb».

| Card | Body | Actions (keys) |
|---|---|---|
| **Вопрос** (question) | Prompt (15 pt semibold, wraps up to 4 lines). Tabs «1 Исполнитель · 2 Сроки» if there are several questions. Options numbered 1–9, each with an optional one-line description. «r Свой ответ…» field if `allowFreeText`. Required marker. | `1`–`9`, `↩` next / send, `⌘↩` send all, `r` free text, `n` «Позже» (collapse; stays pending) |
| **Разрешение · команда** (approval, command) | `$ command` in mono (wraps up to 6 lines, then scrolls), `cwd`, the `actions[]` summary («читает 3 файла»), and the sessionGrant scope if offered | `y`, `⇧Y`, `n`, `⇧N` |
| **Разрешение · правка** (approval, file change) | Path, «+12 −3», a unified diff with line numbers (mono 11/16; ≤ 400 lines; long lines are cut with «…»; `j`/`k` scroll). The diff is read from the matching timeline item [SDK §4.3]. | `y`, `⇧Y`, `n`, `⇧N` |
| **Разрешение · доступ** (permission grant) | The list «Чтение: ~/Projects/…», «Запись: …», «Сеть: включить» | `y` (this turn), `⇧Y` (session), `n` |
| **Разрешение · инструмент** (tool use) | `presentation.label/title/detail` | `y`, `n` |
| **План** (plan) | Markdown subset (headings, lists, code, inline code; no links) in a 220 pt scroll, plus the plan file path | `y` Утвердить, `n` Доработать (field), `o` |
| **Сбой** (failure) | Error text (3 lines), rate-limit hint («Лимит Codex, сброс 17:40») from `turn.failed.rateLimits` | `y` Повторить, `r` ответить, `e` прочитано, `o` |
| **Готово** (completion summary) | §4.3 | `e`, `r`, `o`, `⇧E` |
| **В работе** (live detail) | Now doing, the last 4 steps (icon + phrase + time), background tasks with stop, queue, context % | `r` (⌘↩ steer), `x x`, `o` |
| **Другое** (generic/plugin form) | Title + «У этого запроса свои элементы управления в bb» | `o` |

### 4.3 Completion summary (Готово)
1. **Lead.** The first meaningful paragraph of `lastAssistantText`, with Markdown stripped, up to 3 lines and
   ≈240 characters. Headings and boilerplate («Готово!», «Summary:») are skipped.
2. **Facts.** Duration of the run. For a family: «24 из 24 · 2 с ошибками · 41 мин». For code threads (P1), the
   turn diff stats: «7 файлов · +184 −52».
3. **Follow-ups.** If the text ends with a question, or has a list headed «Нужно от вас» / «Next steps», the card
   says «В ответе есть вопрос», so you know to read it.
4. Deterministic, local and free. AI one-liners are not used, because plugins cannot call bb's AI service cheaply
   (sdk §7.4).

### 4.4 Usage meters
- **Source.** `bb.sdk.plugins.callRpc({pluginId:"provider-usage-local", method:"getUsage", input:{force:false, machineIds:null, providerIds:[], maxAgeMs:600000}})`.
  It returns `windows[{label, usedPercent, resetsAt, cost}]`. Read every 5 min while the deck is open, every 15 min
  otherwise, and **never with `force:true`**.
  - Live labels today: Codex «Weekly limit» (Pro, 58 % used), Claude «Weekly limit» (Team, 11 %) and «Weekly · Fable».
  - A 5 h window appears when it is active.
- **In the deck's right shoulder.** Three chips: «Cl 5ч ▬ 41 %», «7д ▬ 11 %», «Cx нед. ▬ 58 %».
  - Bars are 24×4 pt and always show *used* (one convention). Codex's "remaining" appears in the tooltip:
    «осталось 42 %, сброс 17 дек.».
  - Colours: < 70 % neutral white 60 %; 70–85 % blue; ≥ 85 % amber; ≥ 95 % coral (plus a hatch).
- **In the footer of the «В работе» lane.** Full labels with reset times: «Claude 5ч — 41 %, сброс через 1 ч 12 мин».
- **Burn-rate forecast (P1).** Keep `(t, usedPercent)` samples in kv and fit a slope over the last 30 min. If 100 %
  comes before `resetsAt`, show «≈ лимит в 16:40» in amber.
- **Ears.** Only the fuel line (§2.4). Never a number in the ear.
- **Missing provider plugin.** Meters are hidden. Nothing else changes.

### 4.5 Wire contract (plugin ↔ helper)
- `GET /v1/snapshot` → `{v:1, rev, now, families[], meters[], lanes{needs,live,done,all}, quiet, connection}`.
- `WS /v1/stream`: the snapshot on connect, then `{v:1, rev, patch:[{op:"upsert"|"remove", family}]}`, coalesced to
  ≤ 4 Hz.
- `POST /v1/intent` takes one typed union:
  `open | answer | approve | deny | reply | steer | stop | markRead | archive | undo | retry | setQuiet | search`.
  It returns `{ok, undoToken?, message?}`.
- **The same intent bus later takes voice commands.**
- Contract version `v` is checked on both sides. A mismatch → `bb mostik doctor` says «пересоберите помощник».

---

## 5. Visual system

### 5.1 Surfaces
- **Body: pure black `#000`.** It reads as hardware under the transparent Tahoe menu bar.
- Other surfaces:

  | Surface | Value |
  |---|---|
  | Raised card | `#0F0F12` |
  | Field and keycap | `#1C1C20` |
  | Hairline | `rgba(255,255,255,.08)` |
  | Selection | `rgba(255,255,255,.07)` + a 2 pt left bar in the state colour |
- **Key line.** 1 pt on the sides and bottom. White 8 % when calm; the state colour at 35 % when something needs
  you. With Increase Contrast it becomes white 30 %.
- **Liquid Glass (option «Стекло»).** Only for **detached** surfaces: the capsule on external displays, the
  floating deck under the capsule, and the future voice bubble. Use `.glassEffect(.regular, in:)` inside one
  `GlassEffectContainer`. Reduce Transparency → black. Never on the notch-attached body
  (`landscape.md` §7.6).

### 5.2 State language (never colour alone)

| State | Glyph (SF Symbol) | Colour (on #000) | Contrast vs #000 (WCAG, computed) | Motion |
|---|---|---|---|---|
| Разрешение (approval) | `hand.raised.fill` | Amber `#FFB340` | 11.8:1 | lamp pulses twice, then steady |
| Вопрос (question) | `questionmark.bubble.fill` | Teal `#3DD6D0` | 11.7:1 | same |
| План (plan) | `list.bullet.clipboard.fill` | Lavender `#B79CFF` | 9.2:1 | same |
| Сбой (failed) | `exclamationmark.octagon.fill` | Coral `#FF6B5E` | 7.5:1 | none |
| В работе (live) | custom trimmed ring (fallback `circle.dashed`) | Signal blue `#6EA8FF` | 8.7:1 | ring turns 1 rev / 1.6 s, only in the visible peek/deck |
| Ждёт (waiting on children/queue) | `hourglass` | Blue-grey `#8FA3BF` | 8.2:1 | none |
| Готово (done, unread) | `checkmark.circle.fill` | Green `#5EDB8A` | 12.0:1 | none |
| Прочитано (idle) | `circle` | Grey `#8E8E93` | 6.4:1 | none |
| Тихо (quiet) | `moon.fill` | Grey | — | none |
| Нет связи | `wifi.exclamationmark` / dashed ring | Grey | — | none |

- Hues are chosen to separate under deuteranopia and protanopia, and red vs green also differ by shape
  (octagon vs circle). Failed ladder segments are hatched.
- Text colours:

  | Role | Value | Contrast | Use |
  |---|---|---|---|
  | Primary | `#F5F5F7` | — | default |
  | Secondary | `#A1A1A6` | 8.2:1 | — |
  | Tertiary | `#6E6E73` | 4.1:1 | only for non-essential hints and keycaps |

### 5.3 Project marks
- An 8 pt **rounded square** swatch (states are circles or symbols, projects are squares).
- Colours come from a muted 8-hue set, assigned deterministically by a hash of the project id:

  | Hue | Hex |
  |---|---|
  | tan | `#C9A27E` |
  | sage | `#8FB8A8` |
  | slate | `#9AA4C8` |
  | mauve | `#C58FB4` |
  | sand | `#BFB27A` |
  | steel | `#7FA3B8` |
  | clay | `#C29484` |
  | grey | `#A0A0A6` |

### 5.4 Typography (SF Pro / SF Mono, Dynamic Type off: fixed sizes)

| Use | Font | Size / weight / line |
|---|---|---|
| Ear counts | SF Pro Rounded | 12 semibold, `.monospacedDigit()` |
| Row title | SF Pro Text | 13 medium / 16 |
| Row meta, now-doing | SF Pro Text | 11 regular / 14, secondary |
| Section header | SF Pro Text | 10 semibold, +0.6 tracking, uppercase (Cyrillic too), tertiary |
| Lane pills, chips | SF Pro Text | 11 medium |
| Card prompt | SF Pro Display | 15 semibold / 20 |
| Option label / description | SF Pro Text | 13 medium / 11 regular |
| Buttons | SF Pro Text | 12 semibold |
| Command, diff, paths, timers | SF Mono | 11 regular / 16 (diff), 11 medium (timers) |
| Keycaps | SF Mono | 10 medium in a 16 pt high rounded rect |

Cyrillic is about 12 % wider. Titles are measured with real strings, never a character budget.

### 5.5 Iconography (SF Symbols, monochrome, 12–14 pt, `.medium`)

| Purpose | Symbols |
|---|---|
| State glyphs | as §5.2 |
| Open in bb | `arrow.up.right.square` |
| Reply | `text.bubble` |
| Steer | `arrow.turn.down.right` |
| Stop | `stop.circle` |
| Retry | `arrow.clockwise` |
| Mark read | `checkmark` |
| Archive | `archivebox` |
| Undo | `arrow.uturn.backward` |
| Search | `magnifyingglass` |
| Pin | `pin` / `pin.fill` |
| Quiet | `moon.fill` |
| Mute sounds | `speaker.slash.fill` |
| Presenting | `eye.slash` |
| Keyboard armed | `keyboard` |
| Dangerous | `exclamationmark.triangle.fill` |
| Meter | `gauge.with.dots.needle.67percent` |
| Family | `point.3.connected.trianglepath.dotted` |
| Expand | `chevron.right` / `chevron.down` |
| Reserved for voice (unused in v1) | `mic.fill`, `waveform` |

**Brand mark.** A custom 12 pt **arch** (a bridge span on two posts). It is shown dim in the left ear only when
the right ear has content and the left has none.

### 5.6 Motion (SwiftUI `.spring(duration:bounce:)`; all < 0.5 s; HIG cap 2 s)

| Transition | Spring / timing |
|---|---|
| Dormant → ears (wings grow outward from the notch edges) | `duration 0.32, bounce 0.12` |
| Ears → peek (body flares under the neck) | `0.30, 0.10`; rows fade in after 60 ms, 12 ms stagger |
| Ears/peek → deck (shoulders widen, body drops) | `0.42, 0.14`; content fades in at 80 ms, rows stagger 12 ms (max 8) |
| Deck → ears (close) | content out 90 ms, then shape `0.28, 0.0` |
| Signal drop (the only bouncy motion) | `0.45, 0.22` + lamp pulse 2 × 1.2 s, then steady |
| Signal → ear retract | `0.34, 0.0` |
| Toast / digest | in `0.36, 0.12`; out `0.26, 0.0` |
| Selection cursor (j/k) | `matchedGeometryEffect`, `0.16, 0.0`; **no animation when key-repeat > 8 Hz** |
| Inline card expand / collapse | `0.26, 0.06` / `0.20, 0.0` |
| Counts | `.contentTransition(.numericText())`, 0.25 s |
| Ladder segment change | 180 ms crossfade of that segment only |
| Live ring | 1 rev / 1.6 s, `TimelineView(.animation(minimumInterval: 1/30, paused: !visible))`; ears are **static** |
| Reduce Motion | everything becomes a 150 ms crossfade; no pulse, rotation or bounce |

Energy budget: dormant 0 % CPU and zero wakeups; ears static; RSS < 60 MB; UI updates coalesced to ≤ 4 Hz.

### 5.7 Sound design (3 cues + silence)

Cues are synthesised by the helper at first launch into `files/sounds/*.caf` (sine partials with an exponential
envelope; no assets to license). They are played by one shared `AudioService`, which will later own the
microphone and TTS too.

| Cue | When | Sound | Level |
|---|---|---|---|
| **Стук** (knock) | a new request needs you (question, approval, plan) | two wooden mallet notes E5 → A5, 70 ms apart, 140 ms decay, partials 1× + 4× | −14 dBFS |
| **Отбой** (all clear) | a root family finished (batched within 8 s) | one soft bell G5 with a 2.76× partial, 700 ms decay | −18 dBFS |
| **Сбой** (failure) | a root run died with no retry queued, or every child of a family failed | two low muted notes A3 → F3, 120 ms each | −15 dBFS |

**Quiet rules (in order):**
1. No cue in quiet mode, during quiet hours, with Focus on (P1), while presenting (P1), when locked or asleep, or
   when the user disabled it.
2. No cue for children. Dedupe per family for 20 s, and at most 1 cue every 3 s globally.
3. Fullscreen: only «Стук», at 50 %.
4. bb frontmost: «Отбой» is muted; «Стук» plays at 50 % (bb is up, but maybe not on that thread).
5. After unlock or wake: 5 s silence, then the digest is shown **without** sound.
6. The volume slider defaults to 35 % with a perceptual (squared) curve. Each cue has its own toggle and a ▶ preview.

### 5.8 Accessibility
- VoiceOver label for the ears: «Мостик: 2 запроса ждут вас, 3 семьи в работе». Each row is one element, and the
  actions are listed as custom actions.
- Full keyboard operation. Reduce Motion and Reduce Transparency are honoured. Increase Contrast raises the key
  line and secondary text to `#C7C7CC`.
- No state is told by colour alone (§5.2).

---

## 6. Settings (grouped; bb plugin settings, Russian labels; `bb plugin config mostik …`)

Settings are declared in this order, so bb's host-rendered form reads as groups. The label prefix is the group name.
Defaults favour quiet.

| Group (RU / EN) | Key | Type | Default | Label RU | Label EN |
|---|---|---|---|---|---|
| Общие / General | `enabled` | boolean | on | Показывать Мостик в чёлке | Show Mostik in the notch |
| | `language` | select ru/en | ru | Язык | Language |
| | `hotkey` | string (chord) | `ctrl+option+space` | Горячая клавиша колоды | Deck hotkey |
| | `screen` | select builtin / cursor / main | builtin | Экран | Display |
| Чёлка / Notch | `earsMode` | select full / needsOnly / lamps | full | Что показывать в ушках | What the ears show |
| | `hideWhenEmpty` | boolean | on | Прятать, когда пусто | Hide when empty |
| | `fuelLineAt` | number 50–100 | 85 | Полоска лимита от, % | Limit line from, % |
| Колода / Deck | `deckWidth` | select 560 / 600 / 680 | 600 | Ширина колоды | Deck width |
| | `density` | select normal / dense | normal | Плотность строк | Row density |
| | `hover` | select peek / off | peek | При наведении | On hover |
| | `hoverDelayMs` | number 80–600 | 150 | Задержка наведения, мс | Hover delay, ms |
| | `allLaneDays` | number 1–30 | 7 | «Все»: за сколько дней | "All": days back |
| Внимание / Attention | `signalOn` | select all / questionsOnly / off | all | Выпадать при запросах | Drop down for requests |
| | `signalOnFailure` | boolean | off | Выпадать при сбое | Drop down on failure |
| | `toast` | select toast / dot / off | toast | Когда семья готова | When a family is done |
| | `undoSendSec` | number 0–5 | 3 | Задержка отправки ответа, с | Reply send delay, s |
| Звук / Sound | `sound` | boolean | on | Звуки | Sounds |
| | `volume` | number 0–100 | 35 | Громкость | Volume |
| | `soundKinds` | string (JSON) | all three | Какие звуки | Which sounds |
| Тишина / Quiet | `quietHours` | string | "" (off) | Тихие часы (например 22:00–08:00) | Quiet hours |
| | `fullscreen` | select needsOnly / hide / normal | needsOnly | В полноэкранных приложениях | In fullscreen apps |
| | `presentingAuto` | boolean (P1) | on | Скрывать текст при показе экрана | Hide text while presenting |
| Лимиты / Usage | `meters` | boolean | on | Показывать лимиты подписок | Show subscription meters |
| Дополнительно / Advanced | `glass` | select black / glass | black | Отдельные панели: чёрные или стекло | Detached panels: black or glass |
| | `debugLog` | boolean | off | Подробный журнал помощника | Verbose helper log |

Quick toggles that are not settings live in the deck footer's «⋯» menu (P0) and in the CLI:
- «Тихо на 1 ч» / «Тихо до утра» / «Выключить тишину»
- «Режим показа» (P1)
- «Пересобрать помощник»
- «Открыть журнал»

---

## 7. Copy: every visible string (Russian default, English alternate)

**Plurals.** Russian uses one / few / many:
- **one:** n%10 = 1 and n%100 ≠ 11
- **few:** n%10 ∈ 2…4 and n%100 ∉ 12…14
- **many:** everything else

Prefer counts next to nouns that need no plural («Нужно 2») and abbreviations (мин, ч, дн.).

| Key | RU | EN |
|---|---|---|
| product | Мостик | Mostik |
| tagline | Мостик живёт в чёлке | Mostik lives in the notch |
| lane.needs | Нужно | Needs you |
| lane.live | В работе | Live |
| lane.done | Готово | Done |
| lane.all | Все | All |
| section.needs | НУЖНО ВАМ | NEEDS YOU |
| section.live | В РАБОТЕ | LIVE |
| section.done | ГОТОВО | DONE |
| section.idle | ПРОЧИТАНО | READ |
| search.placeholder | Поиск по тредам | Search threads |
| filter.allProjects | Все проекты | All projects |
| kind.question | Вопрос | Question |
| kind.approval | Разрешение | Permission |
| kind.approval.command | Команда | Command |
| kind.approval.edit | Правка файла | File edit |
| kind.approval.grant | Доступ | Access |
| kind.approval.tool | Инструмент | Tool |
| kind.plan | План | Plan |
| kind.failed | Сбой | Failed |
| kind.done | Готово | Done |
| kind.live | В работе | Live |
| kind.other | Запрос | Request |
| action.allow | Разрешить | Allow |
| action.allowSession | На сессию | For this session |
| action.deny | Отклонить | Deny |
| action.denyReason | Отклонить с причиной | Deny with reason |
| action.approvePlan | Утвердить план | Approve plan |
| action.revisePlan | Доработать | Ask for changes |
| action.revisePlan.note | План будет отклонён, комментарий уйдёт агенту | The plan will be rejected and your note sent to the agent |
| action.send | Отправить | Send |
| action.sendAll | Отправить все | Submit all |
| action.next | Далее | Next |
| action.later | Позже | Later |
| action.ownAnswer | Свой ответ… | Your own answer… |
| action.reply | Ответить | Reply |
| action.reply.queue | ↩ в очередь | ↩ queue |
| action.reply.steer | ⌘↩ направить сейчас | ⌘↩ steer now |
| action.stop | Стоп | Stop |
| action.stop.confirm | x ещё раз — остановить | Press x again to stop |
| action.read | Прочитано | Mark read |
| action.readSection | Прочитать раздел | Mark section read |
| action.archive | В архив | Archive |
| action.retry | Повторить | Retry |
| action.open | Открыть в bb | Open in bb |
| action.undo | Отменить | Undo |
| action.holdToAllow | Удерживайте y | Hold y |
| card.dangerous | Опасная команда | Dangerous command |
| card.otherControls | У этого запроса свои элементы управления в bb | This request has its own controls in bb |
| card.diffShortened | Показана часть правки | Diff shortened |
| card.answerHasQuestion | В ответе есть вопрос | The reply contains a question |
| card.questionOf | Вопрос {n} из {m} | Question {n} of {m} |
| card.required | обязательно | required |
| pager | {n} из {m} | {n} of {m} |
| breadcrumb.questionIn | Вопрос в «{child}» | Question in "{child}" |
| breadcrumb.approvalIn | Разрешение в «{child}» | Permission in "{child}" |
| time.waiting | ждёт {t} | waiting {t} |
| time.ago | {t} назад | {t} ago |
| time.min / h / d | {n} мин / {n} ч / {n} дн. | {n} min / {n} h / {n} d |
| rollup | {done}/{total} ✓ | {done}/{total} ✓ |
| rollup.needs | {n} ждёт вас / ждут вас | {n} need(s) you |
| rollup.failed | {n} сбой / сбоя / сбоев | {n} failed |
| rollup.live | {n} в работе | {n} live |
| rollup.more | + ещё {n} | + {n} more |
| waiting.children | Ждёт {n} дочерний / дочерних / дочерних | Waiting on {n} child(ren) |
| waiting.workflow | Workflow «{name}» | Workflow "{name}" |
| waiting.queue | В очереди | Queued |
| now.* | see §4.1 table | see §4.1 table |
| toast.done | Готово | Done |
| toast.family | {done} из {total} · {failed} с ошибками · {dur} | {done} of {total} · {failed} with errors · {dur} |
| digest.title | С возвращением | Welcome back |
| digest.away | вас не было {t} | you were away {t} |
| digest.line | {a} нужно вам · {b} готово · {c} сбой | {a} need you · {b} done · {c} failed |
| digest.cta | ⌃⌥Space — разобрать | ⌃⌥Space to triage |
| empty.needs | Ничего не ждёт вас | Nothing needs you |
| empty.live | Никто не работает | Nothing is running |
| empty.done | Всё прочитано | All caught up |
| empty.search | Ничего не найдено | No matches |
| meter.claude5h | Claude 5ч | Claude 5h |
| meter.claude7d | Claude 7д | Claude 7d |
| meter.codexWeek | Codex нед. | Codex wk |
| meter.reset | сброс через {t} | resets in {t} |
| meter.remaining | осталось {p} % | {p}% left |
| meter.forecast | ≈ лимит в {hh:mm} | ≈ limit at {hh:mm} |
| footer.keyboard | клавиатура | keyboard |
| footer.hint | j k выбор · ↩ раскрыть · y n да/нет · r ответить · o в bb · ? клавиши | j k move · ↩ expand · y n yes/no · r reply · o open · ? keys |
| footer.live | {n} живых тредов · {m} новых сегодня | {n} live threads · {m} new today |
| hotkey.taken | Сочетание {chord} занято — выберите другое в настройках | {chord} is taken; pick another in Settings |
| quiet.on1h | Тихо на 1 ч | Quiet for 1 h |
| quiet.untilMorning | Тихо до утра | Quiet until morning |
| quiet.off | Выключить тишину | Turn quiet off |
| quiet.badge | Тихо | Quiet |
| presenting | Режим показа | Presenting mode |
| presenting.hidden | Скрыто на время показа экрана | Hidden while presenting |
| conn.lost | Нет связи с bb · переподключение… | No connection to bb · reconnecting… |
| conn.stale | обновлено {t} назад | updated {t} ago |
| toast.undo.read | Прочитано · ⌘Z — отменить | Marked read · ⌘Z to undo |
| toast.undo.archive | В архиве · ⌘Z — отменить | Archived · ⌘Z to undo |
| toast.undo.send | Отправляется… ⌘Z — отменить | Sending… ⌘Z to undo |
| flash.allowed / denied / sent / approved | Разрешено / Отклонено / Отправлено / Утверждено | Allowed / Denied / Sent / Approved |
| error.action | bb не смог выполнить действие: {reason} | bb couldn't do that: {reason} |
| error.expired | Запрос уже закрыт | This request is already closed |
| keys.title | Клавиши | Keys |
| menu.more | Ещё | More |
| menu.rebuild | Пересобрать помощник | Rebuild helper |
| menu.log | Открыть журнал | Open log |
| a11y.ears | Мостик: {a} ждут вас, {b} в работе | Mostik: {a} need you, {b} live |

---

## 8. Three signature details (why this beats island)

1. **Семьи вместо простыни (families, not a wall of rows).**
   - island lists children as top-level rows *and* again as subtasks.
   - Мостик folds every family into one row with a **shape-coded 24-segment ladder** and «18/24 ✓».
   - It **hoists** a grandchild's question to the root with a breadcrumb, and `↩` jumps straight to it.
   - It announces completion **once per family** («24 из 24, 2 с ошибками»). Children never make a sound.
   - With 57 % child threads and fan-outs of 24, this turns ~40 rows into ~7.
2. **Колода, которая слушается пальцев (a deck that obeys your fingers).**
   - One grammar on every card: `y` yes, `n` no, digits pick, `r` write, `o` open, `e` done, `⌘Z` undo.
   - Keys are bound by **physical key code**, so triage works in the Russian layout without switching.
   - Rows and options are numbered.
   - Irreversible actions have a hold (dangerous approvals) or a double tap (stop). Reversible ones have 8 s undo,
     and replies have a 3 s unsend window.
   - The deck takes key focus only when you summon it and never activates any app.
   - island had ⌘Y/⌘N and arrows only, with no undo.
3. **Плечи для приборов, горлышко для сигналов (shoulders for instruments, a neck for signals).**
   - The deck you summon uses the dead space beside the camera as an instrument panel: lanes and counts on the
     left, **subscription meters** (Claude 5ч/7д, Codex week) with a burn-rate forecast on the right.
   - Everything unsolicited (peek, signal, toast, digest) keeps to a **neck no wider than the ears**, so it never
     covers the menu bar.
   - A 2 pt **fuel line** under the right ear warns of a limit without adding a single pixel of width.
   - After lock or wake, **one return digest** replaces a burst of replayed alerts.

---

## 9. Architecture notes for the builders (short; see `../sdk.md` for the API)

```
bb server ─ plugin "mostik" (server.ts)
  model/      families (pure, tested): sweep at start/reconnect/5 min + bb.sdk.subscribe("thread:changed")
              + bb.events lifecycle (interaction.pending, experimental_thread.settled/read, thread.failed)
  detail/     per-visible-row reads only: events.list(item/started, limit 5), interactions.list, context;
              debounced 1 s/row; diff fetched only for an open file_change card
  meters/     provider-usage-local RPC, cached 5–15 min, never force
  intents/    one POST /v1/intent (zod union) → resolve/respond/send/stop/markRead/archive/open + undo ledger
  stream/     WS /v1/stream: snapshot + patches ≤4 Hz; contract v1
  helper/     background.service: swiftc build (hash cache, build.log kept, Swift preflight, async; CLI never blocks)
              supervise Mostik.app; token on stdin; logs piped to bb.log
  cli         bb mostik status | restart | rebuild | doctor | snapshot --json
Mostik.app (AppKit + SwiftUI, LSUIElement)
  Geometry → Shape(neck/shoulders) → PresentationMachine(dormant|ears|peek|signal|deck|toast|digest)
             + overlay channel (reserved: voice listening|thinking|speaking)  ← nothing built now
  KeyRouter (keyCodes; layout-independent) → IntentClient → POST /v1/intent
  AudioService (cues now; mic + TTS later, one engine)
```

**Room for voice (do not build now).**
- The `overlay` channel can attach to any presentation, for example a mic level in the left ear or a transcript
  bubble in the neck.
- Every action is already a typed intent, so "ответь «да» в Судье" later becomes a voice → intent mapping.
- `AudioService` owns all audio, so a future always-on microphone does not fight the cue player (`island-study.md` §3.3).
- Check `~/Applications/BB Voice.app` before designing the wake word (sdk §9).

---

## 10. Scope

### P0: v1, buildable in one long session by 3–4 agents

Split by area so agents don't collide:
- **(A)** plugin model + intents + tests
- **(B)** helper shell: geometry, shapes, presentations, hotkey
- **(C)** deck UI: rows, families, cards, keyboard
- **(D)** build/supervise/CLI + sounds + strings

1. **Plugin.**
   - Manifest and the settings in §6, except the P1 keys.
   - Token routes `GET /v1/snapshot`, `WS /v1/stream`, `POST /v1/intent`.
   - Background service with async `swiftc` build, a saved `build.log` and Swift preflight.
   - Supervisor with stdin handshake and EOF exit.
   - CLI `status | restart | rebuild | doctor | snapshot`.
2. **Model.**
   - Families, family state, ladder, lanes and ranking.
   - Event-driven updates plus a 5 min sweep.
   - Now-doing for visible rows only.
   - Interactions, with a diff for file-change approvals.
   - Completion detection on `experimental_thread.settled`. A family is done when the root and all descendants
     are settled; if unsure, no toast.
3. **Helper.**
   - Runtime notch geometry; both silhouettes as one animatable shape.
   - Dormant, ears, peek, signal, deck, toast.
   - Capsule on a notch-less main screen.
   - Lock/sleep freeze and resync.
4. **Deck.**
   - Lanes with counts, search (local), project filter, sections, family expand and collapse, scrolling.
   - Inline cards: question (single, multi, multi-question, free text), approval (command, edit with diff, grant,
     tool), plan, failure, done, live, generic.
5. **Keyboard.**
   - All 18 keys in §3.2 (plus Esc in §3.1), layout-independent.
   - Configurable hotkey (default ⌃⌥Space) with a "taken" warning.
6. **Actions.**
   - Allow / session / deny / deny with reason, answer, approve or revise plan.
   - Reply (queue) / steer, stop, mark read (family / section), archive, retry, open in bb.
   - ⌘Z undo for read, archive and unsent replies.
7. **Meters.** Shoulder chips and fuel line from provider-usage-local; hidden when absent.
8. **Sound.** Three synthesised cues, volume, per-cue toggle, quiet on/1 h/until morning, children silent.
9. **Strings.** Full RU/EN table (§7) with Russian plural rules.
10. **Tests.**
    - Node: family roll-up, ranking, lane counts, completion rule, intent validation, plurals.
    - Swift: `Mostik --selftest`, which renders the shapes offscreen for four geometries and asserts that the
      neck never exceeds N + 2E inside the menu-bar band.

**P0 acceptance checks** (by hand on this Mac):
1. With 0 activity, the notch is pixel-identical to hardware: compare screenshots, CPU 0 %.
2. Start a fan-out of 6 children. The deck shows 1 family row with a 6-segment ladder, and finishing it gives 1 toast and 1 «Отбой».
3. A child's question appears as the root's needs glyph, and ⌃⌥Space → `1` answers it in the child.
4. Answer with the Russian layout active, using `y`/`n`/digits.
5. `e` on a family marks every member read in bb, and `⌘Z` restores unread.
6. `o` opens the exact child thread in bb and brings bb forward.
7. Lock for 6 min with a pending request: there is no sound while locked, and the digest appears 5 s after unlock.
8. A signal never covers the status items: the screenshot band over the menu bar is ≤ N + 2E wide.

### P1
- Return digest polish.
- Fullscreen detection and the fullscreen rule.
- macOS Focus filter (`SetFocusFilterIntent`) and quiet hours.
- Presenting mode (manual + heuristics).
- Burn-rate forecast.
- Hold-to-allow for dangerous commands.
- Free-gap measurement and lamp mode.
- Follow-the-cursor screen policy.
- Two-finger swipe.
- Liquid Glass option for detached panels.
- Per-project and per-thread mute (respect bb's `threadNotifications` levels).
- Hygiene footer: «41 тред не открывался > 7 дн. — разобрать в bb».
- Server-side search.
- Quick capture: drop text or a file on the notch to start a thread in the filtered project.

### P2
- **Voice:** wake word, push-to-talk on the Carbon key-release, listening/speaking overlay, spoken replies via the intent bus.
- One window per display.
- Calendar-aware quiet (mute during meetings).
- Menu-bar extra with quick actions.
- Bulk reply to all children of a family.
- A stable local signing identity (keeps TCC grants for the mic).
- Marketplace listing.

---

## 11. Open questions and risks
1. The interaction between the keyboard and the non-activating panel. Does `makeKey()` on hotkey reliably take keys while another app is
   frontmost, and does the Russian IME work in the reply field? (`landscape.md` §8.4)
2. `threads.open` + `activate` from an accessory app after a click on a non-activating panel (sdk §10.2).
3. What `send` does right after `deny` on Codex vs Claude Code: queued vs steer (sdk §10.4).
4. Whether a "family settled" signal is reliable when hidden workflow workers are still running. Use the root's
   `activity.*` counters; when unsure, stay silent.
5. Signal duration and the 150 ms dwell are starting values. Tune them on the user's real menu bar.
6. Name: confirm the user likes «Мостик». Fallbacks are «Рубка» and «Вахта».

## Sources
- Local research: `../sdk.md`, `../island-study.md`, `../landscape.md` (measurements, HIG, competitor patterns), `../../bb-inventory.md`.
- Name check: web search 2026-12-11. No match for "Mostik"/"Chelka"/"Rubka" among macOS notch/agent apps. Results
  showed NotchNest (apps.apple.com/app/id6747612321), NotchThings (apps.apple.com/us/app/notchthings/id6762610441),
  Halo (apps.apple.com/app/id6810963055), Mochi (producthunt.com/p/mochi-9/mochi-11) and MacNotch (setapp.com/apps/macnotch).
