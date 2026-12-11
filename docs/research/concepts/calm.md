# «Кивок» (Kivok): a calm-glance notch companion for bb

Status: design concept. Nothing was built, installed or reloaded. Date: 2026-12-11.
Angle: **CALM GLANCE**. The notch stays invisible until something matters. State is ambient and readable in the ears at a glance, the shape morphs fluidly, answers take one keystroke, and there is no noise.
Inputs: `research/notch/sdk.md`, `research/notch/island-study.md`, `research/notch/landscape.md`, `research/bb-inventory.md`.
Mockup: `calm.html`, next to this file (1512×982, static, inline CSS/SVG only).
Tags: **[M]** measured in the research files · **[D]** derived from a measurement · **[A]** assumption for the first build slice to verify.
Nothing here derives from the island plugin's code, assets, names, metrics or copy. The study was used only to learn what users value and what fails.

---

## 0. Кратко (RU)

- **Название: «Кивок» (Kivok).** Чёлка кивает один раз, когда ты нужен, и ты отвечаешь «одним кивком», то есть одной клавишей. «Чёлкой» остаётся место на экране: «Кивок живёт в чёлке».
- **Принцип: невидим, пока ничего не важно.** Если ничего не ждёт и ничего не работает, сверх «железа» не рисуется ни одного пикселя. Если что-то есть, по бокам появляются «ушки» шириной 28 pt с одним фактом: слева значок, справа число. Цветом выделяется только «ждёт тебя» (янтарь), сбой (коралл) и готово (мята). Работа показывается без цвета.
- **Лестница состояний:** Покой → Ушки → Кивок и Полоска (новый запрос) → Взгляд (наведение 150 мс, 3 строки) → Панель (клик, свайп вниз или ⌃⌥K) → Карточка (ответ). Завершение показывается «морганием» на 4 с. После блокировки, полноэкранного режима или тишины приходит одна сводка «Пока тебя не было».
- **Ответ одним нажатием.** ⌃⌥K открывает самый старый запрос с фокусом. Дальше одна клавиша: 1–9 выбирает вариант, ⏎ разрешает или утверждает, ⌘⌫ отклоняет, R отвечает текстом. Фокус не крадётся, наведение ничего не открывает и не отмечает прочитанным.
- **Семья одной строкой.** Родитель и до 24 детей показываются как одна строка с сегментным кольцом. Блокер ребёнка или внука поднимается наверх с «хлебными крошками». О завершении семья сообщает один раз: «Готово: 12/12 · 1 с ошибкой». Дети не звенят.
- **Пульс по событиям.** Точка на «орбите» сдвигается только тогда, когда агент сделал шаг. Зависший агент виден сразу, а в покое нет ни одной анимации и ни одного таймера.
- **P0** собирают 4 агента за одну длинную сессию: плагин (состояние семей, мост, действия, сборка) и помощник на Swift (окно, форма, движения, ушки, полоска, взгляд, панель, карточки, клавиши, RU/EN, 3 звука). Лимиты, стекло, дифф, авто-«режим показа» и Focus переходят в P1. Голос — в P2. Место под голос оставлено: HUD-слот в левом ушке, шина намерений и общий аудиосервис.

---

## 1. Name

**«Кивок»**, Latin **Kivok** (KEE-vok). Russian for *a nod*.

- **Why it fits the calm angle.** A nod is the quietest way to get someone's attention, and the quietest way to say yes. The product has one signature gesture: the notch dips once ("nods") when something needs you. You answer *одним кивком*, an idiom for "with a single nod", meaning effortlessly. It is acknowledgement, not alarm.
- **Russian-friendly.** It is a native word with five letters and easy declension: «в Кивке», «Кивком», «у Кивка». It needs no transliteration games. In English it is a short, pronounceable coinage.
- **«Чёлка» stays.** The user's word names the *place*, and Кивок is the *product* that lives there. The copy uses «чёлка» for the surface, for example «Показывать в чёлке», «Кивок в чёлке».
- **Collision check** (WebSearch, 2026-12-11; this was not a trademark search):
  - Queries: `Kivok macOS app`, `"Kivok" software OR app OR AI`, `"Кивок" приложение macOS`.
  - None returned a product with this name. The nearest names were Kivio Desktop (a screen translator), Kiva AI (a chatbot) and Kivvi (a companion app).
  - The agent-notch space is crowded with "*Island" and "*Notch" names: Vibe Island, CodeIsland, Notchi, AgentNotch, Adanotch, BeemNotch, NotchNest. Кивок uses neither word.
- **Identifiers:**
  - Package: `bb-plugin-kivok`. Plugin id: `kivok`.
  - CLI: `bb kivok`. It is not among the core or installed plugin command names listed in `sdk.md` §7.1.
  - Helper: `Kivok.app`, bundle id `local.kivok.helper`.
  - Data: `~/.bb/plugins/kivok/`. Source: `/Users/work/.agents/plugins/bb-plugin-kivok`, the user's convention for path plugins.
- **Runners-up:**
  - «Веко / Veko» (eyelid). Its states map well (closed, squint, open), but the image is a little anatomical.
  - «Мельком / Melkom» ("at a glance"). The meaning is right, but the Latin spelling is awkward.
- **Voice later.** "Кивок" has only two syllables, which is too short for an always-on wake word because it causes false accepts. Plan push-to-talk first, then test «Слушай, Кивок» / "Hey Kivok" as the wake phrase.

---

## 2. Design principles

1. **Invisible by default.** When there is nothing to say, the shape *is* the hardware notch. Nothing idles, blinks or breathes. Zero timers run when dormant.
2. **One fact at a time.** The ears carry exactly one piece of information: the most urgent class, with a type glyph on the left and a number or time on the right. Following the HIG, both ears read as one unit.
3. **Colour means "you".** Hue is reserved for *needs you* (amber), *turn died* (coral) and *finished, unread* (mint). Running work is colourless. Every colour is paired with a distinct glyph shape, so colour is never the only signal.
4. **Motion is a message.** Shapes move only when the state changes. The nod happens once per new request and never loops. The running indicator steps only when an agent acts.
5. **Answer, don't navigate.** Every request is answerable in place with one key after one hotkey. Hover never opens bb, never marks a thread read and never takes keyboard focus.
6. **A family is one thing.** A parent and its children (57% of the user's threads are children) are one row, one ring, one completion and one sound at most.
7. **Quiet is a first-class state.** Quiet mode, lock, fullscreen and presenting each suppress something specific. When they end, the user gets one summary, never a replay of every alert.

---

## 3. Presentations and states

### 3.1 Geometry baseline

| Display | Scale | Notch N (w × h) | Menu bar | Source |
|---|---|---|---|---|
| 14" MacBook Pro, default **1512 × 982** | 2.0 px/pt | **≈ 185 × 32 pt** | ≈ N.h + 1 | [D] from the 371 × 65 px housing |
| 16" MacBook Pro, default **1728 × 1117** | 2.0 px/pt | **≈ 185 × 32 pt** | ≈ N.h + 1 | [D] same 254 ppi panel and camera housing [A] |
| This Mac now, 1352 × 878 | 2.237 px/pt | **166 × 29 pt** [M] | 30 pt [M] | landscape.md §7.1 |

**Rule:** never hard-code these values. Compute N from `auxiliaryTopLeftArea`, `auxiliaryTopRightArea` and `safeAreaInsets.top`, and recompute on `NSApplication.didChangeScreenParametersNotification`. The sizes below are for the default N = 185 × 32. Where a size depends on N, it is written as a formula.

The free menu-bar gap right of the notch is **55 pt** here [M]. A compact ear plus its shoulder is 28 + 6 = **34 pt**, so the ears never cover a status item.

### 3.2 The ladder: every presentation with exact sizes

| # | Name (RU / EN) | When | Size W × H (pt) at N = 185 × 32 | Shoulder s / bottom r | Content |
|---|---|---|---|---|---|
| P0 | **Покой** / Dormant | Nothing needs you, nothing is working (or "show work" is off), and no unread completion is younger than 30 min | Nothing is drawn. The hover zone is N plus a 4 pt lip below it. | — | none |
| P1 | **Ушки** / Ears (compact) | Any ambient state (§3.3) | (N.w + 2 × 28) × N.h = **241 × 32** | 6 / 10 | left glyph · right count |
| P1w | Ушки, широкие / Wide ears | count ≥ 10, or a time label such as "19:10" | (N.w + 2 × 38) × N.h = **261 × 32** | 6 / 10 | same |
| P2 | **Кивок** / Nod | A new request (needs you), or a root turn died | The P1 shape's bottom edge dips **+6 pt** and springs back (§6.6) | — | the glyph swaps in at the bottom of the dip |
| P3 | **Полоска** / Alert strip | Follows the nod unless quiet or fullscreen | Question, plan or error: **404 × (N.h + 52) = 404 × 84**. Approval: **404 × (N.h + 132) = 404 × 164** | 8 / 20 (22 for approval) | one request, inline answer (§3.4) |
| P4 | **Моргание** / Done blink | A root thread, or a whole family, has completed | **380 × (N.h + 48) = 380 × 80** | 8 / 18 | ✓, title, one-line result; shown for 4 s |
| P5 | **Взгляд** / Peek | Hover dwell of 150 ms | **404 × (N.h + 8 + rows × 30 + 10)**, at most 3 rows, so **404 × 140** | 8 / 20 | the 3 most urgent rows, no buttons |
| P6 | **Панель** / Panel (expanded) | Click, two-finger swipe down, or ⌃⌥K | **560** × content height, capped at min(640, 0.66 × screen.h). If screen.w < 1280: 0.44 × screen.w | 10 / 26 | sections, families, footer |
| P7 | **Карточка** / Card | Space or a click on a request, or ⌃⌥K while requests are pending | **560** × content height, capped at 560. Plan cards are **640** wide | 10 / 26 | one request, answerable |
| P8 | **Сводка** / Away summary | Lock, fullscreen or quiet ends and something happened meanwhile | **404 × (N.h + 46) = 404 × 78** | 8 / 20 | count chips; shown for 6 s |
| P9 | **Капсула** / Capsule | A display without a notch | **26** high, **44 to 320** wide, placed 6 pt below the menu bar | capsule, radius 13 | glyph and count; the top title while alerting |

**Concentric radii.** An inner element's radius is the outer radius minus the inset:
- Panel and card: outer 26, rows and options 12 (14 pt inset), buttons 10, code boxes 8.
- Strips: outer 20, buttons 10.
- Insets: 16 pt horizontal (18 in the panel and card); the first content line starts 8–10 pt below the notch line.

### 3.3 Compact ears: what each ear shows

The highest-priority row wins the ears. Both ears are always one piece of information.

| Priority | State | Left ear (16 pt glyph) | Right ear | Colour |
|---|---|---|---|---|
| 1 | **Ждёт тебя** / Needs you: any pending interaction in any family, including child blockers | Type of the **oldest** request: `questionmark.circle.fill` (question or form), `checklist` (plan), `hand.raised.fill` (approval) | Total pending requests, e.g. "2" | amber, both ears |
| 2 | **Сбой** / Turn died: a root thread failed, was not retried and is unread | `exclamationmark.triangle.fill` | count | coral |
| 3 | **Лимит** / Limit: a provider is at ≥ 90 % of its 5 h window, or rate-limited (P1) | `gauge.with.dots.needle.67percent` | reset time "19:10" (wide ear) | amber at 70 % |
| 4 | **Готово** / Done: unread root or family completions younger than 30 min | `checkmark.circle.fill` | count | mint glyph, number in white at 62 % |
| 5 | **Работает** / Working: ≥ 1 family running | The **orbit** glyph (a ring plus a dot that steps once per agent action; §9.3) | Number of running families | white at 62 %, no hue |
| 5b | Затихло / Stalled: every running family has been silent for more than 10 min | `hourglass` | count | white at 62 % |
| 6 | Покой / Dormant | — | — | — |

Modifiers:
- **Тишина** (quiet): a 7 pt `moon.fill` sits before the count.
- **Нет связи** (stale connection): the glyph drops to 40 % and a 1 pt dashed rim appears.
- **Показывать работу** = «только при наведении» (show work only on hover): state 5 renders as Покой.

### 3.4 Attention alert (Кивок, then Полоска), by type

The sequence is: nod (420 ms), then the strip grows out of the ears, stays for 6 s (approvals 10 s), then folds back into the ears. Hover pauses the timer, and leaving the strip restarts it at 2 s. **The request never disappears**: the ears keep its glyph until it is answered. This fixes island's "any outside click loses the request".

| Type | Strip line 1 | Strip line 2 | Inline actions (work without key focus; `acceptsFirstMouse`) |
|---|---|---|---|
| Question | glyph · category tag · title · age | The question in one line, with ellipsis | If there are ≤ 3 options of ≤ 24 characters each: chips `1 Поднять до 120 с` `2 …` `3 …`, and a click answers. Otherwise "Ответить ⌃⌥K". |
| Approval | glyph · title · provider badge (if not the dominant provider) | "Хочет выполнить команду · Foundeo", then a mono command box with cwd | Buttons from `availableDecisions` only: **Отклонить** ⌘⌫ · **На сессию** ⌥⏎ · **Разрешить** ⏎. For destructive commands there is no inline Allow; the strip offers "Открыть, чтобы разрешить" instead (§5.4). |
| Plan | glyph · title | "План готов: 7 шагов" | **Утвердить** · **Открыть план** |
| Error (root only) | ▲ · title | "Ход прервался: <reason, one line>" | **Повторить** · **Открыть** |
| Done | — (it uses the blink, P4, not a strip) | | |

**Batching.**
- Requests that arrive within 2 s share one nod and one strip with a pager ("1 из 3").
- A family nods at most once per 2 minutes.
- Transient presentations (strip, blink, summary) are queued, at most 3 deep. Anything beyond that folds into a summary.
- Transients never interrupt an open panel or card. Instead the panel's band nods and the new row slides into its section with a short highlight.

### 3.5 Hover peek (Взгляд)

- **Opening.** A hover dwell of 150 ms opens the peek. A velocity gate ignores pointers moving faster than 1000 pt/s, so flicking past to a menu does nothing.
- **Rows.** The 3 most urgent rows, ordered needs-you, then failures, then running families by recency. Each row shows the glyph, title, status phrase (the question, the command, or "now doing") and age.
- **Clicks.** A row click opens that row's card, or its result card for done rows. A click elsewhere opens the panel. ⌘-click opens the row in bb.
- **Closing.** 350 ms exit grace.
- The peek never opens bb, never marks anything read and never takes focus.

### 3.6 Expanded panel (Панель)

From top to bottom:
1. **Band.** This is the notch row, and the ears grow into it:
   - Left: the top state, e.g. «? 2 ждут» in amber.
   - Right: «2 работают» and a `⋯` menu (Тишина, Режим показа, Не закрывать, Настройки, Открыть bb).
   - Both elements are the same views as the ear glyph and count; `matchedGeometryEffect` moves them into place, so the user sees them travel.
2. **Filter bar:** Все · Ждут · Работают · Готово, each with a count. A search field sits on the right, opened with «/».
3. **Sections:**
   - **Ждут тебя** (oldest first). The section is sticky, so up to 3 rows never scroll away.
   - **Работают** (most recent activity first).
   - **Готово** (newest first).
   - **Спят** (collapsed to a one-line count, with a hygiene hint).
4. **Footer:** usage meters on the left (P1) and key hints on the right (only when the panel was opened from the keyboard).

**Height.** The panel's height follows its content, capped at min(640, 0.66 × screen.h). The list scrolls with a rubber band.
**Closing.** A click outside collapses to the ears, and pending requests stay in the ears. `⋯ → Не закрывать` pins the panel.

### 3.7 External-display capsule (Капсула)

- **Display policy** (setting «Где показывать»):
  - **«Там, где работаешь»** (default): the screen of the key window. It is re-evaluated on `didActivateApplication` and window-move notifications; there is no polling.
  - «Только встроенный экран» (built-in only).
  - «Под курсором» (follows the cursor; driven by the existing mouse monitor, throttled to transitions).
- **On a screen without a notch** there is **never a fake notch**:
  - A **Liquid Glass capsule** (it is detached, so glass is allowed) sits 6 pt below the menu bar, centred.
  - It is 26 pt high and 44 pt wide for glyph plus count, growing to 320 pt with the top item's title while it alerts.
  - It appears only for states 1–4. "Working" shows only if «Показывать работу» = «всегда».
  - A hover drops a glass peek card under it, and a click opens the same panel as a detached glass panel with radius 22.
- **Lid closed:** the capsule moves to the main display.

### 3.8 Fullscreen apps

**Detection** [A]: on `activeSpaceDidChangeNotification` and `didActivateApplication`, compare the front app's on-screen window bounds with `screen.frame` (CGWindowList, bounds only). Whether this works without Screen Recording permission must be verified (landscape §8 Q2).

**Behaviour:**
- **Ears:** only Ждёт тебя and Сбой. On a notched Mac the fullscreen band is black, so the black ears vanish and only the glyph floats beside the camera. In the mockup this is frame «Полный экран».
- **Suppressed:** strips, blink, working and done ears.
- **Nod:** kept (setting).
- **Hover peek is disabled**, because hovering at the top edge reveals the system menu bar and the two would fight. Clicking the notch and ⌃⌥K still work.
- **Show mode:** when the front app is presenting or playing (Keynote or PowerPoint slideshow, QuickTime, IINA, VLC, browser video fullscreen; a heuristic bundle list [A]), everything is **hidden and silent**. Events queue for the away summary.

### 3.9 Quiet mode and Do Not Disturb (Тишина)

- **Own quiet mode** (P0):
  - `⋯ → Тишина`, or ⌃⌥⇧K: «на час» (1 hour) or «до утра 09:00» (until 9:00 tomorrow).
  - Scheduled «Тихие часы» (quiet hours), off by default, suggested 22:00–08:00.
- **macOS Focus** (P1): a Focus Filter (`SetFocusFilterIntent`) in the helper. It must be verified that this works for an ad-hoc-signed `LSUIElement` app [A]. There is no public "is Focus on" API.
- **Effect:**
  - No sound, no nod, no strip, no blink.
  - The **ears still show the state** with a moon, so the user can glance silently.
  - Leaving quiet mode shows the away summary (P8) if anything happened.

### 3.10 Screen lock, sleep and wake

- **On lock or sleep** (`com.apple.screenIsLocked`, `screensDidSleepNotification`, `sessionDidResignActive`):
  - remove the mouse monitors and stop rendering;
  - keep the bridge connected. The plugin holds the truth, so nothing has to be queued in the helper.
- **On unlock or wake:**
  - wait 1.5 s;
  - if any counts changed, show one **«Пока тебя не было · 47 мин»** summary with chips (`? 2 ждут` `✓ 3 готово` `▲ 1 сбой`);
  - play at most one «Кивок» sound, and only if needs-you > 0 and quiet is off;
  - **never replay** individual alerts. island replays up to 32.
- Кивок never draws on the lock screen.

### 3.11 Presenting and screen sharing

- **P0:** a manual **«Режим показа»** (presenting mode), from `⋯` or `bb kivok present on|off`:
  - titles become «Тред · ops»;
  - question, command and result texts are hidden;
  - the ears are unaffected.
- **P1:** automatic detection by heuristics [A]: Zoom, Meet or Teams share toolbars via CGWindowList owner and bounds, and QuickTime recording.
- **Best effort only:** set `sharingType = .none`, but treat redaction as the real protection. ScreenCaptureKit ignores `sharingType` on macOS 15 and later (landscape §7.9).

### 3.12 Lost connection

- If the bridge has been down for more than 5 s:
  - the ears go stale (§3.3 modifier);
  - peek and panel headers say «Нет связи с bb — данные от 17:40»;
  - the helper reconnects with backoff from 0.5 s to 8 s.
- On reconnect it reads one fresh snapshot.

### 3.13 The notch-merging shape

```
 screen top ─────────╮                                   ╭───────── (y = −1 pt overscan, no seam)
                     │╲  shoulder s (concave)       s  ╱│
                     │  ╲________________________ ___╱  │   ← hardware notch is inside this band
                     │   │                         │    │
                     │   │   content (inset 16–18) │    │
                     │   ╰──── r (continuous) ─────╯    │
```
- **Geometry:**
  - one `Shape` with animatable `(width, height, s, r)`;
  - the top edge sits at y = −1, a 1 pt overscan that hides the seam against the bezel;
  - each shoulder is a **cubic** fillet, tangent-continuous: from (x₀ − s, −1) to (x₀, s), with controls (x₀ − 0.45s, −1) and (x₀, 0.55s);
  - straight sides;
  - **continuous** (squircle) bottom corners of radius r.
- **Fill:** pure `#000` everywhere the shape touches the hardware.
- **Dormant:** the shape collapses to exactly N at alpha 0. Compact r = 10 is chosen to match the hardware's bottom radius; measure it [A].
- **Rim:**
  - a 0.5 pt inner stroke on the sides and bottom only, white at 9 %, for P3–P8;
  - **amber at 30 %** while a needs-you strip or card is shown;
  - no rim on the ears;
  - with Increase Contrast, white at 30 %.
- **Shadow:** only for P3–P8, offset y 22, blur 56, black at 70 %. The ears never cast a shadow, because it would smear the menu bar.
- **Window** (technique from landscape §7.3–7.4, our own metrics):
  - one `NSPanel`, borderless and non-activating, at level `statusBar + 1`;
  - sized once to the largest presentation plus a 40 pt shadow margin;
  - click-through outside the visible shape;
  - mouse-move monitors only (no Accessibility permission).

### 3.14 Presentation state machine

```
             ambient data appears                 hover 150 ms             click · swipe↓ · ⌃⌥K
  Покой ─────────────────────────────▶ Ушки ───────────────────▶ Взгляд ───────────────────────▶ Панель ⇄ Карточка
    ▲  ◀────── nothing left ──────────  │ ▲ ◀──── exit 350 ms ─────┘                      ⎋ · click outside · ⌃⌥K
    │                                   │ │
    │   new request ─▶ Кивок ─▶ Полоска ┘ │   (6 s · approval 10 s · hover holds)
    │   root/family done ─▶ Моргание ─────┘   (4 s)
    └── lock · show-fullscreen · quiet: frozen ──▶ on exit: Сводка (6 s) ──▶ Ушки
```

---

## 4. Interactions

### 4.1 Input matrix

| Input | Покой | Ушки | Полоска / Моргание | Взгляд | Панель | Карточка |
|---|---|---|---|---|---|---|
| Hover 150 ms | Взгляд (only if any data) | Взгляд | pauses the timer | — | — | — |
| Click | Панель ("Всё спокойно") | **Карточка** of the oldest request if any, else Панель | Body → card or result. Buttons act. | Row → its card. Elsewhere → Панель. | Row → select. Double-click → open in bb. | Buttons |
| ⌘-click | — | Open the top item in bb | Open in bb | Open the row in bb | Open in bb | Open in bb |
| Two-finger swipe ↓ over the notch | Панель | Панель | Карточка | Панель | — | — |
| Swipe ↑ | — | — | Dismiss the transient (it stays in the ears) | Close | Close | Back to Панель |
| Swipe ← → | — | — | Pager | — | — | Previous or next request |
| **⌃⌥K** | Панель | **Карточка** of the oldest request, else Панель | That item's card | Панель | Close | Close |
| Right-click | `⋯` menu | `⋯` menu | `⋯` menu | `⋯` menu | `⋯` menu | `⋯` menu |

**Focus rules:**
- Key focus is taken **only** on a click or the hotkey, and released on close.
- The panel is non-activating, so the user's app stays frontmost. Fullscreen Spaces are never kicked out (landscape §6, anti-pattern 8).

### 4.2 Keyboard map: 20 bindings

| # | Key | Where | Action |
|---|---|---|---|
| 1 | **⌃⌥K** | global | Open or close. When requests are pending, opens the oldest one's card with focus. |
| 2 | ⌃⌥⇧K | global | Quiet for 1 hour, on or off |
| 3 | ↑ ↓ | panel | Move the selection |
| 4 | → ← | panel | Expand or collapse a family |
| 5 | ⏎ | panel | Open the selected row in bb |
| 6 | Space | panel | Open the card: answer, or read the result |
| 7 | R | panel, card | Reply, steer, or comment on a deny or plan |
| 8 | E · ⇧E | panel, card | Mark read · mark the whole family or section read |
| 9 | A | panel | Archive (undoable) |
| 10 | ⌘. ⌘. | panel, card | Stop. The second press within 2 s confirms. |
| 11 | / | panel | Search |
| 12 | ⇥ · ⇧⇥ | panel | Next or previous filter |
| 13 | ⌘Z | panel | Undo the last mark-read or archive |
| 14 | 1–9 | card | Pick an option. A single question with a single answer submits at once. |
| 15 | ⏎ | card | Primary action: Allow, Submit, Approve plan, Retry, Send |
| 16 | ⌥⏎ | card | Allow for the session. In the reply field: queue after the current turn. |
| 17 | ⌘⌫ | card | Deny, Keep planning, Skip (plugin and MCP forms only) |
| 18 | ← → | card | Previous or next request in the queue |
| 19 | O | card | Open in bb |
| 20 | ⎋ | everywhere | Back one layer, or close. A request left with ⎋ stays pending. |

**Keyboard notes:**
- In-panel keys are matched by **physical key code**, so they work in the ЙЦУКЕН layout (R = К, E = У, A = Ф, O = Щ).
- The global chord is a configurable Carbon hotkey. It needs no Accessibility permission and must include ⌃ or ⌘.
- A clash is reported at registration with «Сочетание ⌃⌥K занято — выберите другое».
- Why not the alternatives:
  - ⌃Space switches input sources, which a Russian typist uses constantly.
  - ⌥Space is taken by island and by assistants.
- Global approve and deny keys do **not** exist by default (P2 opt-in). The Vibe Island Ctrl-U lesson applies.

### 4.3 How each action works

| Action | UI | Plugin call (sdk.md §4) | Undo | Feedback |
|---|---|---|---|---|
| Allow once | ⏎ / button | `interactions.resolve {decision:"allow_once", grantedPermissions: null or subject.permissions}` | no | Confirm squash (§6.6), band shows «Разрешено» for 1.2 s |
| Allow for the session | ⌥⏎ | `resolve allow_for_session` with `subject.sessionGrant` or permissions | no | «Разрешено на сессию» |
| Deny | ⌘⌫ | `resolve {decision:"deny"}` | no | «Отклонено» |
| Deny with a comment | R in the approval card, then type, then ⏎ | `deny`, then `threads.send({mode:"auto"})` [A: per-provider behaviour] | no | «Отклонено, комментарий отправлен» |
| Answer a question | 1–9, ⏎, or free text | `resolve {kind:"user_answer", answers}`; plugin and MCP forms use `respond` | no | «Ответ отправлен» |
| Skip (plugin and MCP forms only) | ⌘⌫ | `interactions.cancel` | no | «Пропущено» |
| Approve a plan | ⏎ | `resolve allow_once` on the plan | no | «План утверждён» |
| Revise a plan | R, then type, then ⏎ | `deny` (keep planning), then `threads.send(text)`. The copy says so explicitly. island left the plan pending; Кивок resolves it. | no | «Отправлено на доработку» |
| Reply or steer | R | Idle thread: `send mode:"auto"`. Active thread: ⏎ = `steer-if-supported`, ⌥⏎ = `queue-if-active`. | P1: cancel a queued message | «Отправлено» / «В очереди» |
| Stop | ⌘. twice | `threads.stop` | no | «Остановлен» |
| Retry | ⏎ in the error card | `threads.retry` (only if `failedTurn && !retryQueued`) | no | «Повтор запущен» |
| Mark read | E; ⇧E for a family or section | `threads.markRead` for every unread member | ⌘Z → `markUnread` | The row fades out of «Готово» |
| Archive | A | Archive the root (bb cascades it to children) [A: exact SDK method name] | ⌘Z or the toast within 5 s → unarchive | «В архиве · Отменить ⌘Z» |
| Open in bb | ⏎ on a row, O in a card, ⌘-click | `threads.open({threadId, file:null})`; then the helper activates `dev.bb.desktop` via `yieldActivation` + `activate()`, falling back to `openApplication` | — | Panel collapses |

**Guards:**
- Act only on `status === "pending"`, and show exactly the `availableDecisions`.
- If the request was already answered in bb, show «Запрос уже решён в bb» and close the card.
- An SDK failure leaves the card open with a coral line under the buttons: «Не получилось: <reason>».

### 4.4 How children are shown

- **Family:** a root plus all non-archived descendants. The design is built for depth 2, as seen in this user's data, but works at any depth. Hidden workflow workers are excluded unless they hold a pending interaction.
- **Family row:**
  - **Glyph:** a segmented ring, one segment per member, up to 24; beyond 24, proportional arcs. Segment colours are mint (done), coral (failed), white (running), grey (queued) and amber (needs you).
  - **Title and state:** the root's title; the family's state is that of its most urgent member.
  - **Meta line:** «7/12 готово · 2 работают · 1 сбой».
  - **Elapsed:** time since the root's current run started.
- **Expanding** (→, or the chevron):
  - members not yet done come first (needs you, failed, running, queued), at most 5, as 40 pt rows with a tree connector;
  - grandchildren are indented a further 16 pt;
  - a closing line «ещё 10: 7 готово, 2 в очереди, 1 сбой» expands everything.
- **Hoisting:**
  - a child or grandchild with a pending interaction appears in **Ждут тебя** as its own row, with the breadcrumb «из research: Judge eval harness»;
  - its family row shows the amber segment and «1 ждёт ↑»;
  - answering it clears both.
- **A root waiting on children** shows «Ждёт 3 дочерних» as its "now doing".
- **Cross-project children** show their own project chip.
- **Orphans** (parent archived) become roots.
- **Announcements:**
  - **Completion:** one blink and at most one sound per family, and only once the root has settled *and* all descendants have settled. Text: «Готово: 12/12 · 1 с ошибкой».
  - **Child failure:** a coral segment only. No sound, no strip.
  - **Child question:** a nod and a strip, because it blocks work. At most one nod per family every 2 minutes.

### 4.5 How many items fit and how scrolling works

| Surface | Items |
|---|---|
| Ears | 1 fact |
| Strip | 1 request, with a pager when there are more |
| Peek | 3 rows |
| Panel at 982 pt screen height | About **8 rows** of 46 pt visible (a family counts as one row), plus sticky section headers. Ждут тебя stays pinned up to 3 rows. |

- The panel scrolls inside the list with a trackpad rubber band.
- Rows are rendered lazily, up to 40. Past that a line reads «Показать все в bb».
- «Спят» (idle) stays collapsed until clicked, then shows the 10 most recent idle roots.

### 4.6 Search and filter

- **Filters:** ⇥ cycles through Все → Ждут → Работают → Готово, or click a chip. The filter resets when the panel closes.
- **Search:** «/» turns the band's left side into a field.
  - It filters live by title, category tag, project and provider over **every** non-archived thread the plugin holds in memory (about 315 rows from the sweep, so it is instant).
  - ↑↓ moves the selection and ⏎ opens.
- **P1:** «Искать в архиве и в тексте ⌘⏎» uses bb's thread search API [A].

### 4.7 Safety and undo

- **Undo:** every reversible action (mark read, archive) gets ⌘Z and a 5 s «Отменить» toast in the band.
- **Irreversible actions:**
  - Approvals are confirmed by the explicit key or button only.
  - Stop needs a double press.
  - Destructive commands need a 600 ms hold (P1; §5.4).
- **Hover-to-open does not exist**, and nothing is auto-opened.

---

## 5. Content model

### 5.1 Ranking

Families, not threads, are ranked:
1. needs you (by request age, oldest first)
2. turn died
3. limit
4. done and unread
5. running (by latest activity)
6. idle

This matches the Codex Pets and Claude Code agent-view priority (landscape §3.8). Within a family, the most urgent member decides the family's state, and the row says which member it is.

### 5.2 Row anatomy (panel, 46 pt)

```
[glyph 18]  ops  Reschedule overdue Asana tasks                       [Claude]   2 мин
            ● Рабочий хаб · Asana: переносит 4 из 12 задач               ◔ 71 %   [Space]
```

| Field | Rule |
|---|---|
| Glyph | State glyph (§6.3). For families, the segmented ring. |
| Category tag | Parsed from the user's `thread-names` prefix ("ops:", "fix:", "research:"…). Rendered muted in lowercase, 10.5 pt. |
| Title | The rest of the title, 13 pt semibold, one line ending in an ellipsis. The full title appears in the tooltip and on two lines in the card. |
| Project | A dusty colour dot plus the project name. Cross-project children show their own project. |
| Status phrase | Needs you: the question, or the command in mono. Running: "now doing" (§5.3). Done: the result line (§5.5). Failed: the reason. |
| Provider badge | **Exception-only.** Shown only when the provider differs from the dominant provider among visible rows. Codex is 81 % here, so only Claude, Pi and OpenCode get a badge. Configurable. |
| Elapsed | Running: time since the turn started. Needs you: waiting time ("ждёт 3 мин"). Done: «14 мин назад». SF Mono with tabular digits. |
| Context | A mini ring plus a percentage, shown only at ≥ 70 %. Coral at ≥ 90 %. |
| Children roll-up | Family rows only: «7/12 готово · 2 работают · 1 сбой». |
| Queue and background | «+1 в очереди», «фон: workflow» when relevant (from `queuedWork` and `activity.*`). |
| Key hint | Shown on the selected row only («Space»). |

### 5.3 "Now doing" one-liners (deterministic, free, instant)

The plugin sends a structured `{verb, arg}` and the helper localises it. The source is the newest `item/started` event without a matching `item/completed` (sdk.md §3.3).

| Item | RU | EN |
|---|---|---|
| commandExecution | Запускает `npm test` | Running `npm test` |
| fileChange | Правит `keys.ts` (+2 файла) | Editing `keys.ts` (+2 files) |
| fileRead | Читает `README.md` | Reading `README.md` |
| search | Ищет «timeout» | Searching "timeout" |
| webSearch / webFetch | Ищет в интернете / Открывает `openrouter.ai` | Searching the web / Fetching `openrouter.ai` |
| toolCall (MCP) | `Asana`: переносит задачи (server name + tool, humanised) | `Asana`: moving tasks |
| delegation | Делегирует субагенту | Delegating to a subagent |
| reasoning | Думает | Thinking |
| agentMessage | Пишет ответ | Writing the reply |
| contextCompaction | Сжимает контекст | Compacting context |
| idle, waiting on children | Ждёт 3 дочерних | Waiting on 3 children |
| idle, workflow running | Workflow: «nightly-sync» | Workflow: "nightly-sync" |
| no events for > 10 min while active | Тихо 12 мин — завис? | Silent for 12 min — stuck? |

The phrase updates at most once every 2 s per row, and only for rows in the helper's viewport (§10).

### 5.4 Cards

**Question card** (560 wide; P0)
- **Band:** «? Вопрос» in amber on the left; «1 из 2 ‹ ›» on the right.
- **Breadcrumb:** «● Alpina AI › research: Judge eval harness › Судья r1 · таймаут», and «ждёт 3 мин» on the right.
- **Question:** 15 pt semibold, up to 4 lines, then it scrolls.
- **Options:** rows 46 pt high with radius 12. Each has a 20 pt keycap (1–9), a 13 pt medium label and an 11 pt secondary description.
- **Free text:** «✎ Свой ответ…» R, shown only if `allowFreeText`.
- **Footer:** «⎋ позже» (later) on the left; «Открыть в bb O» on the right. «Пропустить ⌘⌫» appears only for plugin and MCP forms.
- **Multi-question:** dots in the band («Вопрос 2 из 3»). → or ⇥ moves to the next question, and the last step reads «Ответить на всё ⏎».
- **Multi-select:** Space toggles an option and ⏎ submits.
- **MCP forms:**
  - boolean → «1 Да / 2 Нет»;
  - enum → options;
  - number or string → a field with a bounds hint («от 1 до 300»).

**Approval card** (P0; the diff preview is P1)
- **Heading by subject:**
  - command → «Хочет выполнить команду»;
  - file_change → «Хочет изменить файлы (3)»;
  - permission_grant → «Просит доступ»;
  - tool_use → «Хочет вызвать Asana · create_task».
- **Body by subject:**
  - command: a mono block (wrapping up to 6 lines, then scrolling), then cwd and reason;
  - file_change: the file list with «+12 −3» per file; P1 adds a diff of up to 40 lines;
  - permission_grant: rows such as «Запись: ~/Documents/…» and «Сеть: включить».
- **Buttons:** exactly the `availableDecisions`: **Отклонить ⌘⌫ · На сессию ⌥⏎ · Разрешить ⏎**.
- **Destructive (P1):**
  - Matched by heuristics: `rm -rf`, `sudo`, `git push --force`, `git reset --hard`, `DROP`, `mkfs`, and external-messaging tools (Slack or Gmail send).
  - The card gets a coral rim and the text «Необратимое действие».
  - Allow needs **holding ⏎ for 600 ms**, shown as a filling ring, and the strip offers no inline Allow.

**Plan card** (640 wide; P0)
- **Body:** a Markdown subset (headings, lists, code, inline code; links inert) in a scroll area up to 380 pt.
- **Buttons:** **Утвердить план ⏎ · Доработать… R · Продолжить планирование ⌘⌫**.
- **Revise copy:** «План будет отклонён, а комментарий уйдёт агенту.»

**Error card** (P0)
- **Body:** «Ход прервался», then the message (mono 11 pt, 4 lines).
- **Buttons:** **Повторить ⏎ · Открыть O · Прочитано E**.
- **Rate-limit variant:** «Лимит Codex — сброс в 19:10», with **Повторить после сброса**. It hands over to bb's provider-retry when that is configured.

**Result card** (Space on a done row, or a click on the blink; P0)
- **Body:**
  - «Готово за 14 мин»;
  - the first ~8 lines of `lastAssistantText` as plain text, with links inert;
  - the family roll-up when relevant.
- **Buttons:** **Ответить R · Открыть ⏎ · Прочитано E**.

**Generic or plugin request:** the title, «Этот запрос нужно открыть в bb», and **Открыть ⏎**.

**After any answer:**
1. The card squashes by 4 pt and its glyph morphs into a mint ✓ (400 ms).
2. Then it shows the next request in the queue, or collapses to the ears.

### 5.5 Completion summary

- **Text source:** no AI. The plugin follows the user's billing rule and uses no bb cloud calls in P0.
  - **The line:** the first sentence of `lastAssistantText`, with Markdown stripped, at most 90 characters.
  - **Preferred line:** within the first 5 lines, a line that starts with «Итог», «Готово» or «Summary», or a heading.
- **Family completion:** «Готово: 12/12 · 1 с ошибкой», plus the duration.
- **Where it appears:**
  - the blink (P4);
  - the result card;
  - the row's status phrase in «Готово».
- **Decay:** done rows leave the ears after 30 min. They stay in the panel until read, and they stay in bb.

### 5.6 Usage meters (P1)

- **Source:** the `provider-usage.v1.listResources` and `getResource({refresh:false})` RPCs exposed by `provider-codex` and `provider-claude-code`, or the user's `provider-usage-local.getUsage` (seen in `bb plugin rpc list`).
- **Refresh:** every 5 min while the panel is open or any meter is ≥ 80 %, and on `turn.failed` with `rateLimits`.
- **Display:**
  - In the panel footer: two meters, for the 5 h and 7 d windows of the top two providers, e.g. «Codex · 5 ч ▰▰▰▱ 62 % · сброс 19:10».
  - Percentages are always **used**, never "remaining", so the two providers read the same way.
- **Ears:** the Лимит state appears only at ≥ 90 % or when rate-limited.
- **Sound:** never.

---

## 6. Visual system

### 6.1 Surfaces: pure black vs Liquid Glass

- **«Чёрный» (default):** every notch-attached surface is opaque `#000`. It has to read as the hardware, as Apple's island does (landscape §7.6).
- **«Стекло» (macOS 26 option, P1)**, "hardware into glass":
  - The top band (N.h + 10 pt) stays `#000`.
  - Below it, the panel or card background fades over 24 pt into `glassEffect(.regular.tint(.black.opacity(0.62)))`.
  - It is never used for the ears or strips; glass around a black cutout looks like a hole.
  - **Reduce Transparency** forces black.
  - No continuous animation ever runs on glass.
- **Detached surfaces** use glass by default: the external capsule, the settings window and the future voice bubble.

### 6.2 Colour tokens (dark-first)

| Token | Value | Use | Contrast on #000 |
|---|---|---|---|
| `surface` | #000000 | every attached shape | — |
| `text.primary` | white 96 % | titles | 19.6 : 1 |
| `text.secondary` | white 62 % | meta, status phrases | 7.8 : 1 |
| `text.tertiary` | white 46 % | ages, tags, hints | 4.6 : 1 |
| `fill.row` | white 7 % | selected row, options | — |
| `fill.control` | white 10 % | keycaps, secondary buttons | — |
| `separator` | white 8 % | footer rule | — |
| `state.you` **Янтарь** (amber) | #FFB547 | needs you | 12.0 : 1 |
| `state.fail` **Коралл** (coral) | #FF6B5E | turn died, failed segment | 7.5 : 1 |
| `state.done` **Мята** (mint) | #5CE0A8 | done, unread | 12.7 : 1 |
| `state.work` | white 62 % | running (no hue) | 7.8 : 1 |
| `button.primary` | #F5F5F7, black text | Allow, Approve, Submit | — |
| Project dots | dusty: #8FA3D9 · #B39DDB · #8CB4C9 · #D4A5B8 · #C9B99A · #A7BFA0 · #9FB0C4 · #C4A3A3 | project identity, assigned by hash, user-overridable | — |

State colours are vivid and project colours are dusty, so a project dot is never mistaken for a state.

### 6.3 State encoding: never colour alone

| State | Colour | Glyph (SF Symbol) | Shape language | Motion | Sound |
|---|---|---|---|---|---|
| Question | amber | `questionmark.circle.fill` | filled circle | nod once | «Кивок» |
| Plan | amber | `checklist` | lines | nod once | «Кивок» |
| Approval | amber | `hand.raised.fill` | hand | nod once | «Кивок» |
| Turn died | coral | `exclamationmark.triangle.fill` | triangle | nod once (root only) | «Сбой» (root only) |
| Done, unread | mint | `checkmark.circle.fill` | filled circle + tick | blink (root or family) | «Готово» (soft, batched) |
| Running | white 62 % | custom **orbit**: ring + dot | open ring | dot steps per event | none |
| Stalled | white 62 % | `hourglass` | hourglass | none | none |
| Family | per segment | segmented ring | segments | a segment fills on change | via the family rules |
| Quiet | white 46 % | `moon.fill` | crescent | none | none |
| Limit | amber 70 % | `gauge.with.dots.needle.67percent` | gauge | none | none |

### 6.4 Typography (SF Pro / SF Mono, system fonts)

| Element | Font | Size / weight | Notes |
|---|---|---|---|
| Ear count | SF Pro Rounded | 13 semibold | `monospacedDigit`, numeric content transition |
| Band labels | SF Pro Text | 12 semibold | «2 ждут», «Вопрос» |
| Row title | SF Pro Text | 13 semibold | one line |
| Child row title | SF Pro Text | 12.5 semibold | |
| Row meta, status | SF Pro Text | 11 regular | secondary |
| Category tag | SF Pro Text | 10.5 semibold | tertiary, lowercase, +0.3 tracking |
| Section header | SF Pro Text | 11 semibold | tertiary, sentence case («Ждут тебя») |
| Card question | SF Pro Display | 15 semibold, line 21 | up to 4 lines |
| Option label / description | SF Pro Text | 13 medium / 11 regular | |
| Buttons | SF Pro Text | 12.5 semibold | |
| Commands, ages, % | SF Mono | 11–11.5 medium | tabular |
| Keycaps | SF Pro Text | 10 semibold | 17 pt cap, radius 5 |

Russian text: «ёлочки» quotes, a non-breaking space before units («3 мин», «62 %»), a decimal comma («0,42 с») and CLDR plurals (§8).

### 6.5 Iconography (SF Symbols, plus 2 custom glyphs)

- **States:** `questionmark.circle.fill`, `checklist`, `hand.raised.fill`, `exclamationmark.triangle.fill`, `checkmark.circle.fill`, `hourglass`, `moon.fill`, `gauge.with.dots.needle.67percent`.
- **Actions:**
  - `arrow.up.forward.square` (open in bb), `arrowshape.turn.up.left` (reply), `stop.circle` (stop), `checkmark` (mark read), `archivebox` (archive);
  - `arrow.uturn.backward` (undo), `magnifyingglass` (search), `ellipsis` (menu), `chevron.right` / `chevron.down` (family);
  - `eye.slash` (presenting mode), `speaker.slash` (muted), `gearshape` (settings), `pin` (keep open).
- **Custom glyphs:** the **orbit** (a 5.6 pt ring at 45 % plus a 2.1 pt dot) and the **family ring** (segments with a 0.26-unit gap).
- **Reserved for voice (P2):** `mic.fill`, `waveform`, `ear` (listening).

### 6.6 Motion

All transitions stay ≤ 0.5 s (the HIG cap is 2 s). Existing elements animate to their new positions (`matchedGeometryEffect`), and counts use `.contentTransition(.numericText())`.

| Transition | Curve | Time |
|---|---|---|
| Покой → Ушки (ears grow out of the notch) | `spring(response: 0.38, dampingFraction: 0.86)`; content fades in after 120 ms over 160 ms | ~380 ms |
| Ушки → Покой | `spring(0.32, 1.0)`; content fades out first, over 100 ms | ~320 ms |
| **Кивок** (nod) | Bottom edge +6 pt in 120 ms `easeOut`, then `spring(0.30, 0.55)` back with one ≤ 1 pt overshoot. The rim glints amber, 0 → 60 % → 0, over 600 ms. | **420 ms, once** |
| Ушки → Полоска | `spring(0.42, 0.80)`, ≤ 2 pt overshoot; text rises 6 pt and fades in over 180 ms after a 90 ms delay | 420 ms |
| Полоска → Ушки (timeout) | `spring(0.36, 1.0)` | 360 ms |
| Hover → Взгляд | `spring(0.36, 0.86)`; rows stagger by 30 ms | 360 ms |
| → Панель | `spring(0.45, 0.82)`; sections stagger by 25 ms; ear views travel into the band | 450 ms |
| Панель ↔ Карточка | Height `spring(0.40, 0.88)`; content crossfades over 160 ms with a 0.98 → 1 scale | 400 ms |
| Answer confirmation ("согласие") | Height −4 pt in 90 ms, then `spring(0.28, 0.6)` back; the glyph morphs to a mint ✓ | 400 ms, then the next request or collapse |
| Моргание (done blink) | Opens with `spring(0.40, 0.85)`, holds 4 s, closes with `spring(0.34, 1.0)` | 4.8 s total |
| Orbit step | Dot rotates +30° with `spring(0.3, 0.9)`, rate-limited to ≤ 2 Hz | 300 ms |
| Family segment change | The segment colour crossfades over 250 ms | 250 ms |
| **Reduce Motion** | Every spring becomes a 150 ms `easeOut` crossfade. The nod becomes the rim glint only. The orbit becomes static. | — |

The window is never resized during an animation (landscape §7.3). Rendering pauses when the screen is locked, the shape is hidden, or the panel is occluded.

### 6.7 Sound

There are only three cues. They are synthesised by **one shared `AudioService`**, which owns a single `AVAudioEngine` (cue player node now, microphone input node reserved for voice later).

| Cue | When | Design | Default volume |
|---|---|---|---|
| **«Кивок»** | A new needs-you request, at most once per family every 2 min | Two sine notes rising a fourth, E5 → A5 (659 → 880 Hz), 70 + 140 ms; 8 ms attack; exponential 180 ms tail; second partial at −18 dB | 25 % |
| **«Готово»** | A root or family completion. Completions within a 90 s window batch into one cue. | One soft mallet tone, C6 (1047 Hz); 3rd partial at −24 dB; 5 ms attack; 300 ms decay | 15 % |
| **«Сбой»** | A root turn died, not retried, and the failure is not a rate limit | Two descending triangle-wave notes, A4 → F4 (440 → 349 Hz), low-passed at 2 kHz, 320 ms | 25 % |

**Never chime for:**
- running state, or anything from a child (except a child's needs-you, via the family rule);
- tool failures, retries or rate limits.

**Silenced when:**
- quiet mode or quiet hours are on;
- the screen is locked: one cue at most after unlock, via the summary;
- show-mode fullscreen is active;
- system output is muted.

**When bb is frontmost:**
- completions are silent;
- a needs-you request still plays, unless the thread is read within 1.2 s, which means the user is already looking at it. Every alert waits 1.2 s for exactly this reason.

**Rate limits:**
- at least 8 s between any two cues;
- at least 60 s between two cues for the same thread and kind.

**Haptics:** an `.alignment` tick on click-open. It is felt only on Force Touch trackpads.

### 6.8 Accessibility

- **VoiceOver labels:**
  - ears: «Кивок: 2 запроса ждут ответа»;
  - rows: title, project, state and age;
  - cards: the question and its options in order.
- **Contrast and motion:**
  - Reduce Motion: see §6.6.
  - Reduce Transparency: forces black.
  - Increase Contrast: rim white at 30 %, secondary text at 75 %, tertiary at 60 %.
- **Keyboard:** every action is reachable from the keyboard (§4.2).
- **Colour:** no state relies on colour alone (§6.3).
- **P1:** «Крупный текст» (+2 pt everywhere).

---

## 7. Settings (grouped)

These are stored as bb plugin settings (`bb.settings.define`), the single source of truth, and appear on bb's plugin settings page. P0 implements the keys marked ●; the rest are P1. Labels are shown in Russian, with the English label used when language = en.

| Group | Key | RU label | EN label | Type, default |
|---|---|---|---|---|
| **Основное / General** | ● `enabled` | Показывать Кивок в чёлке | Show Kivok in the notch | bool, on |
| | ● `language` | Язык | Language | Русский / English; Русский |
| | ● `hotkey` | Горячая клавиша | Shortcut | chord; ⌃⌥K |
| | ● `display` | Где показывать | Where to show | Там, где работаешь / Только встроенный экран / Под курсором; first |
| **Чёлка / Notch** | ● `showWork` | Показывать работу | Show working agents | Всегда, приглушённо / Только при наведении; first |
| | ● `hoverPeek` | Предпросмотр при наведении | Peek on hover | bool, on |
| | `hoverDelayMs` | Задержка наведения | Hover delay | 80–600 ms; 150 |
| | `look` | Вид панели | Panel look | Чёрный / Стекло; Чёрный |
| | `providerBadge` | Значок провайдера | Provider badge | Только отличный / Всегда / Никогда; first |
| **Внимание / Attention** | ● `nod` | Кивать при новом запросе | Nod on new request | bool, on |
| | ● `stripSeconds` | Показывать полоску | Alert strip duration | 0–15 s; 6 (approvals +4) |
| | ● `doneStyle` | Когда тред готов | When a thread finishes | Моргнуть / Только значок / Ничего; Моргнуть |
| | ● `children` | Дочерние треды | Child threads | Только блокеры / Всё / Ничего; Только блокеры |
| | `fullscreen` | В полноэкранном режиме | In fullscreen | Только срочное / Ничего; Только срочное |
| | `presentingAuto` | Скрывать тексты при показе экрана | Hide text while presenting | Вручную / Автоматически; Вручную |
| **Звук / Sound** | ● `sound` | Звуки | Sounds | bool, on |
| | ● `volume` | Громкость | Volume | 0–100 %; 20 |
| | `soundEvents` | Когда звучать | Play for | Ждёт тебя ✓ · Готово ✓ · Сбой ✓ |
| | ● `silentWhenBbFront` | Без звука, когда bb впереди | Silent when bb is in front | bool, on (completions only) |
| **Тишина / Quiet** | ● `quietUntil` | Тишина | Quiet | Выкл / На час / До утра; Выкл |
| | `quietHours` | Тихие часы | Quiet hours | range; off (22:00–08:00 suggested) |
| | `respectFocus` | Учитывать «Фокусирование» macOS | Respect macOS Focus | bool, on (P1) |
| **Порядок / Tidy** | ● `doneDecayMin` | Готовые уходят из ушек через | Done leaves the ears after | 5–120 min; 30 |
| | `hygieneDays` | Подсказывать уборку тредов без дела дольше | Suggest tidying threads idle for | 3–30 days; 7 |
| **Лимиты / Limits** | `usage` | Показывать лимиты | Show usage limits | В панели / Нигде; В панели |
| | `usageAlertPct` | Предупреждать с | Warn from | 70–100 %; 90 |
| **Дополнительно / Advanced** (collapsed) | ● `debugLog` | Подробный журнал помощника | Verbose helper log | bool, off |

The CLI covers the rest: `bb kivok status | restart | doctor | logs | present on|off | quiet 1h|off`.

---

## 8. Copy deck: every visible string (RU default, EN)

Plurals follow CLDR for Russian (one: 1, 21…; few: 2–4, 22–24…; many: 0, 5–20, 25…) and use ICU `{n, plural, …}`. Durations use «мин» and «ч», so no plural is needed.

| Key | RU | EN |
|---|---|---|
| `ears.needs.a11y` | {n, plural, one{# запрос ждёт ответа} few{# запроса ждут ответа} many{# запросов ждут ответа}} | {n, plural, one{# request waiting} other{# requests waiting}} |
| `band.needs` | {n, plural, one{# ждёт} other{# ждут}} | {n} waiting |
| `band.working` | {n, plural, one{# работает} other{# работают}} | {n} working |
| `band.done` | {n} готово | {n} done |
| `band.allCalm` | Всё спокойно | All calm |
| `filter.all` / `.needs` / `.working` / `.done` | Все / Ждут / Работают / Готово | All / Needs you / Working / Done |
| `section.needs` / `.working` / `.done` / `.idle` | Ждут тебя / Работают / Готово / Спят | Needs you / Working / Done / Idle |
| `section.idle.count` | {n, plural, one{# тред} few{# треда} many{# тредов}} | {n, plural, one{# thread} other{# threads}} |
| `search.placeholder` | Поиск по тредам | Search threads |
| `search.archive` | Искать в архиве и в тексте | Search archive and text |
| `search.empty` | Ничего не нашлось | Nothing found |
| `empty.panel` | Ничего не ждёт тебя | Nothing needs you |
| `row.from` | из {parent} | from {parent} |
| `row.rollup` | {done}/{total} готово · {running} работают · {failed} сбой | {done}/{total} done · {running} working · {failed} failed |
| `row.more` | ещё {n}: {done} готово, {queued} в очереди, {failed} сбой | {n} more: {done} done, {queued} queued, {failed} failed |
| `row.waitsUp` | {n} ждёт ↑ | {n} waiting ↑ |
| `row.queued` | +{n} в очереди | +{n} queued |
| `row.background` | фон: {what} | background: {what} |
| `row.context` | контекст {p} % | context {p}% |
| `time.now` / `time.min` / `time.h` | сейчас / {n} мин / {h} ч {m} мин | now / {n} min / {h} h {m} min |
| `time.ago` / `time.waits` | {t} назад / ждёт {t} | {t} ago / waiting {t} |
| `now.*` | see §5.3 | see §5.3 |
| `card.question` | Вопрос | Question |
| `card.questionOf` | Вопрос {i} из {n} | Question {i} of {n} |
| `card.ownAnswer` | Свой ответ… | Your own answer… |
| `card.submitAll` | Ответить на всё | Submit all |
| `card.later` | позже | later |
| `card.skip` | Пропустить | Skip |
| `card.yes` / `card.no` | Да / Нет | Yes / No |
| `card.range` | от {min} до {max} | {min} to {max} |
| `card.permission` | Разрешение | Permission |
| `card.cmd` | Хочет выполнить команду | Wants to run a command |
| `card.files` | Хочет изменить файлы ({n}) | Wants to change files ({n}) |
| `card.grant` | Просит доступ | Requests access |
| `card.grant.read` / `.write` / `.net` | Чтение: {path} / Запись: {path} / Сеть: включить | Read: {path} / Write: {path} / Network: enable |
| `card.tool` | Хочет вызвать {tool} | Wants to call {tool} |
| `btn.allow` / `btn.session` / `btn.deny` | Разрешить / На сессию / Отклонить | Allow / For this session / Deny |
| `btn.denyComment` | Отклонить с комментарием | Deny with comment |
| `card.destructive` | Необратимое действие — удерживайте ⏎ | Irreversible — hold ⏎ |
| `strip.openToAllow` | Открыть, чтобы разрешить | Open to allow |
| `card.plan` / `card.planSteps` | План / План готов: {n} шагов | Plan / Plan ready: {n} steps |
| `btn.approvePlan` / `btn.revise` / `btn.keepPlanning` | Утвердить план / Доработать… / Продолжить планирование | Approve plan / Revise… / Keep planning |
| `card.reviseNote` | План будет отклонён, а комментарий уйдёт агенту. | The plan will be declined and your comment sent to the agent. |
| `card.failed` | Ход прервался | The turn failed |
| `card.limit` | Лимит {provider} — сброс в {time} | {provider} limit — resets at {time} |
| `btn.retry` / `btn.retryAfter` | Повторить / Повторить после сброса | Retry / Retry after reset |
| `card.doneIn` | Готово за {t} | Finished in {t} |
| `card.familyDone` | Готово: {done}/{total} · {failed} с ошибкой | Done: {done}/{total} · {failed} with errors |
| `btn.reply` / `btn.open` / `btn.markRead` | Ответить / Открыть в bb / Прочитано | Reply / Open in bb / Mark read |
| `card.generic` | Этот запрос нужно открыть в bb | Answer this request in bb |
| `reply.placeholder` | Ответить агенту… | Reply to the agent… |
| `reply.hintIdle` | ⏎ отправить | ⏎ send |
| `reply.hintActive` | ⏎ направить сейчас · ⌥⏎ в очередь | ⏎ steer now · ⌥⏎ queue |
| `ok.allowed` / `ok.session` / `ok.denied` | Разрешено / Разрешено на сессию / Отклонено | Allowed / Allowed for session / Denied |
| `ok.deniedComment` | Отклонено, комментарий отправлен | Denied, comment sent |
| `ok.answered` / `ok.skipped` | Ответ отправлен / Пропущено | Answer sent / Skipped |
| `ok.planApproved` / `ok.planRevise` | План утверждён / Отправлено на доработку | Plan approved / Sent back for revision |
| `ok.sent` / `ok.queued` | Отправлено / В очереди | Sent / Queued |
| `ok.stopped` / `ok.retrying` | Остановлен / Повтор запущен | Stopped / Retrying |
| `ok.read` | Отмечено прочитанным · Отменить ⌘Z | Marked read · Undo ⌘Z |
| `ok.archived` | В архиве · Отменить ⌘Z | Archived · Undo ⌘Z |
| `confirm.stop` | Остановить? Нажмите ⌘. ещё раз | Stop? Press ⌘. again |
| `err.generic` | Не получилось: {reason} | Couldn't: {reason} |
| `err.alreadyResolved` | Запрос уже решён в bb | Already answered in bb |
| `err.hotkeyTaken` | Сочетание {chord} занято — выберите другое | {chord} is taken — choose another |
| `away.title` | Пока тебя не было · {t} | While you were away · {t} |
| `away.chips` | {n} ждут · {n} готово · {n} сбой | {n} waiting · {n} done · {n} failed |
| `quiet.until` / `quiet.on` / `quiet.off` | Тишина до {time} / Тишина на час / Выключить тишину | Quiet until {time} / Quiet for an hour / Turn quiet off |
| `quiet.morning` | Тишина до утра | Quiet until morning |
| `present.on` / `present.off` | Режим показа: тексты скрыты / Выйти из режима показа | Presenting: text hidden / Leave presenting mode |
| `present.redacted` | Тред · {tag} | Thread · {tag} |
| `stale` | Нет связи с bb — данные от {time} | No connection to bb — data as of {time} |
| `reconnecting` | Переподключаюсь… | Reconnecting… |
| `hygiene.hint` | {n, plural, one{# тред} few{# треда} many{# тредов}} без дела дольше {d} дн · Убрать… | {n} threads idle over {d} days · Tidy… |
| `hygiene.confirm` | Архивировать {n}? Можно вернуть | Archive {n}? You can undo |
| `usage.title` / `usage.reset` | Лимиты / сброс в {time} | Limits / resets at {time} |
| `usage.5h` / `usage.7d` | 5 ч / 7 дн | 5h / 7d |
| `menu.quiet` / `menu.present` / `menu.pin` / `menu.settings` / `menu.openBb` | Тишина / Режим показа / Не закрывать / Настройки / Открыть bb | Quiet / Presenting mode / Keep open / Settings / Open bb |
| `hint.footer` | ↑↓ выбрать · ⏎ открыть · Space ответить · R написать · E прочитано | ↑↓ select · ⏎ open · Space answer · R write · E mark read |
| `hint.strip` | ⌃⌥K — ответить с клавиатуры | ⌃⌥K — answer from keyboard |
| `doctor.clt` | Установите Command Line Tools: xcode-select --install | Install Command Line Tools: xcode-select --install |
| `doctor.building` | Собираю помощника… журнал: {path} | Building the helper… log: {path} |

---

## 9. Three signature details that make it clearly better than island

### 9.1 «Кивок»: a nod in, an answer out in one key
- **In.** When something needs you, the notch **dips 6 pt once** and the rim glints amber. Then a strip offers the answer inline. There is no hopping sprite, pulsing badge or looping glow.
- **Out.**
  - ⌃⌥K opens the oldest request with focus, and **one key answers it**: 1–9, ⏎, ⌥⏎ or ⌘⌫.
  - The card squashes into a mint ✓ (the "согласие" nod) and moves to the next request.
  - The user's app never loses focus or its fullscreen Space.
- **Versus island:**
  - island auto-expands a large panel (any outside click loses the request), hops a sprite, and uses fixed ⌥Space plus ⌘Y/⌘N chords.
  - Кивок keeps the request in the ears until it is answered, answers with single keys bound to physical keys (they work in ЙЦУКЕН), uses a configurable chord, and resolves plan feedback properly.

### 9.2 «Семья одним кольцом»: a family in one ring
- **The row.** One row and **one segmented ring** for a parent and up to 24 children, with each segment coloured by its member's state, plus the roll-up «7/12 готово · 2 работают · 1 сбой».
- **Hoisting.** A grandchild's question rises to «Ждут тебя» with the breadcrumb «из research: Judge eval harness».
- **Completion.** The family announces once, «Готово: 12/12 · 1 с ошибкой», and children never chime.
- **Versus island.** island shows children twice (as top-level rows *and* as subtasks), inflates Live and Done with fan-outs, and pings on child failures. For a user whose threads are 57 % children, with fan-outs up to 24, this single change removes most of the noise.

### 9.3 «Пульс по событиям»: a pulse that moves only on events
- **The orbit.** Running work is an **orbit glyph whose dot steps 30° only when the agent starts a new action** (`item/started`), at most 2 Hz. The behaviour follows:
  - a busy agent visibly ticks;
  - a stuck agent visibly **stops**;
  - after 10 min of silence the row says «Тихо 12 мин — завис?» and the ears switch to an hourglass.
- **Cost.** There is no continuous animation, timer or polling, so the idle CPU target is ~0 % and nothing renders while dormant.
- **Data reads are viewport-driven.** The plugin reads per-thread detail only for the rows the helper currently shows.
- **Versus island:**
  - island animates sprites, guesses working vs exploring with regexes, and re-reads the timeline of every shown thread and subtask about every 550 ms while they stream, plus a full re-list every 15 s.
  - Кивок uses bb's own item types and reads only what is visible.

Honourable mentions, also in P0:
- **«Пока тебя не было»:** one summary after lock, quiet or fullscreen, instead of replaying 32 alerts.
- **The exception-only provider badge.**
- **«Режим показа»** redaction.

---

## 10. Architecture sketch (enough for the builders)

```
bb server ─ plugin "kivok" (TS, server entry)
   ├─ state/      sweep (2 pages at start, on reconnect, every 5 min) + bb.sdk.subscribe("thread:changed")
   │              + bb.events (interaction.pending, experimental_thread.settled/read, thread.failed, turn.failed)
   │              → family index (root → descendants), classify, rank, settle (root AND descendants settled)
   ├─ viewport/   per-row detail ONLY for ids the helper shows (now-doing via events.list types:["item/started"],
   │              context, interactions), ≥1 s debounce per row
   ├─ bridge/     bb.http.route(auth:"token") GET /snapshot · POST /intent;
   │              bb.http.experimental_websocket("/events") → patch | remove | transient | hello
   ├─ actions/    one intent handler (open, answer, allow, deny, reply, steer, stop, retry, markRead, archive, undo, quiet, present)
   ├─ helper/     async swiftc build (source hash, log file, Swift preflight, scratch cleanup) + supervisor (stdin handshake)
   └─ cli/        bb kivok status | restart | doctor | logs | present | quiet
        │ stdin: {baseUrl, token, pluginId, contract:"kivok.v1"}
        ▼
Kivok.app (Swift, AppKit + SwiftUI, LSUIElement, swiftc flat sources)
   ├─ PanelController   window, geometry, hit-testing, monitors, Carbon hotkey, screen/lock/fullscreen observers
   ├─ Presenter         state machine §3.14 (+ reserved Overlay channel: none | listening | thinking | speaking)
   ├─ Store             snapshot + patches; viewport reporter
   ├─ Views             Ears · Strip · Blink · Peek · Panel · Cards · Capsule
   ├─ IntentBus         every mouse/keyboard action → typed Intent → POST /intent   (voice will emit the same intents)
   ├─ AudioService      one AVAudioEngine: cue player now; mic input node + TTS player reserved
   └─ Strings           RU/EN dictionary + CLDR plural rules; physical-keycode key map
```

- **Contract** `kivok.v1`:
  - One JSON Schema generates the TS (zod) types and the Swift `Codable` types; no copies are hand-kept.
  - The helper reports its contract version. On a major mismatch the plugin rebuilds or restarts it.
  - Island's flaw was two hand-kept copies with no version.
- **Snapshot:** `{version, revision, families[], requests[], counts, settings, usage?}`.
- **Patches:** per family, not a re-stringified full state.
- **Transients:** `nod | blink | summary` are explicit server events carrying `ids`, so the helper never infers them from diffs. The helper therefore stays dumb, and restarts are idempotent.
- **Voice-ready, not built:**
  - The left ear is the HUD slot. It will show mic level bars while listening.
  - The Overlay channel can attach `listening` / `thinking` / `speaking` to any presentation (the strip carries the live transcript or spoken caption).
  - IntentBus is the single entry point for every input method.
  - AudioService owns the engine, so cues and the microphone never fight.
  - Microphone permission will need a stable signing identity (sdk.md §9). Check the existing `BB Voice.app` first.

---

## 11. Scope

### P0: must work in v1 (one long session, 4 agents with separate write areas)

| Stream | Owner area | Delivers |
|---|---|---|
| **A · Plugin state** | `src/state/*`, `src/viewport/*`, tests | Sweep + subscribe + lifecycle events; family index; classify and rank; settle (root and descendants, 2.5 s confirm, unknown → no chime); now-doing `{verb,arg}`; interaction normalisation (question, approval in all 4 subjects, plan, MCP basic types, plugin generic); fake-host tests |
| **B · Plugin bridge and ops** | `server.ts`, `src/bridge/*`, `src/actions/*`, `src/helper/*`, `src/cli/*`, `skills/kivok/SKILL.md` | P0 settings (●); token routes plus WS; intent handler incl. undo for mark-read and archive; `threads.open`; async `swiftc` build with a log, Swift preflight and cleanup; supervisor; CLI `status/restart/doctor/logs/present/quiet` |
| **C · Helper shell** | `native/Sources/Shell/*` | Panel and geometry for N, click-through, hover dwell and velocity gate, two-finger swipe, configurable Carbon hotkey, presentation state machine, the notch-merging shape with springs, nod and squash, lock/wake summary, fullscreen rules, quiet mode, external capsule (black or material fallback), Reduce Motion |
| **D · Helper content** | `native/Sources/Views/*`, `Strings`, `Audio` | Ears (all states), strip (question chips, approval buttons, plan, error), blink, peek, panel (sections, family rings and expansion, filters, local search, footer hints), cards (question incl. multi-question and MCP basics, approval, plan Markdown subset, error, result, generic), the 20-key map, RU/EN strings with plurals, 3 synthesised cues in AudioService |

**P0 acceptance criteria** (each needs evidence: a screenshot, a log or a test):

| ID | Criterion |
|---|---|
| K-01 | Nothing to show → nothing drawn. Idle CPU ≈ 0 %, no timers, RSS < 60 MB. |
| K-02 | The ears are N.w + 56 pt wide, never cover a status item, and show exactly one fact by priority (§3.3). |
| K-03 | A new question produces exactly one nod and one strip; it is answered with ⌃⌥K then «1», with no focus change in the front app. |
| K-04 | Approval: Allow, Session and Deny map to `availableDecisions`. An already-resolved request shows «Запрос уже решён в bb». |
| K-05 | A plan is approved with ⏎; revise performs deny plus send, and the copy says so. |
| K-06 | A 12-child fan-out appears as one row with a ring. A grandchild question is hoisted with a breadcrumb. One completion blink fires per family, and no child chimes. |
| K-07 | Hover never opens bb, never marks read and never takes focus. A click outside never loses a pending request. |
| K-08 | ⏎ opens the thread in bb and bb comes to the front; there is a fallback if `activate()` is refused. |
| K-09 | Lock for 1 min and unlock → one summary and at most one cue. |
| K-10 | In a fullscreen app there is no peek and no strip; the needs-you glyph is still visible. |
| K-11 | Quiet: no sound, nod or strip, but the ears still show the state. |
| K-12 | Every visible string exists in RU and EN, and the plurals are correct for 1, 2, 5, 11, 21 and 22. |
| K-13 | The helper build is asynchronous with a saved log; a missing toolchain produces a clear `needsConfiguration` message; no scratch is left behind. |
| K-14 | Mark read and archive can be undone with ⌘Z within 5 s. |

### P1
- **New features:**
  - usage meters and the Лимит state;
  - search in the archive and in text;
  - a hygiene nudge with bulk archive;
  - a menu bar extra (count + quick actions).
- **Visual and card upgrades:**
  - the «Стекло» look and the glass capsule;
  - a file-change diff preview;
  - destructive-command hold-to-confirm.
- **Automatic quiet and redaction:**
  - presenting detection and redaction;
  - the macOS Focus filter;
  - per-project mute.
- **Settings and accessibility:**
  - inline settings in the panel;
  - «Крупный текст»;
  - Increase Contrast tuning;
  - haptics.
- **Queue management:** cancelling a queued message.

### P2
- **Voice:** the HUD (listening, thinking, speaking overlay; the left-ear mic level), push-to-talk on a Carbon key release, a wake phrase, and spoken replies through bb's `transcribeVoice` plus TTS.
- **Quick capture:** drop text or a file on the notch to start a thread in a chosen project.
- **Smarter quiet:** quiet during calendar meetings.
- **Optional AI one-liners** through bb cloud, only after an explicit cost approval.
- **More options:** custom sounds, opt-in global approve and deny keys, a panel per display.

---

## 12. Risks and open questions (first build slice)

1. Does `bb.sdk.subscribe("thread:changed")` work inside a plugin service, and at what message rate? (sdk.md §10.1)
2. Can an accessory helper bring bb to the front after a click on a non-activating panel? There is an `appOverlay` + `bbDesktop.focusWindow()` fallback. (sdk.md §5)
3. Fullscreen detection without Screen Recording permission (CGWindowList bounds only).
4. Russian IME, paste and the I-beam cursor in the non-activating panel's text fields.
5. Whether the Focus Filter intent works for an ad-hoc-signed `LSUIElement` helper.
6. Nod amplitude: 6 pt is a guess. Tune 4–8 pt on the real notch against a transparent Tahoe menu bar.
7. The hardware notch's bottom radius, to match the compact r.
8. Duplicate alerts with bb's own desktop banners. Recommend that the user turn bb's desktop channel down to `input-only` or off once Кивок is trusted. **Do not change it automatically.**
9. The archive SDK method name and its cascade behaviour (island used an `/actions/archive` route; confirm the exact `bb.sdk.threads.*` call).
10. «Кивок» as a wake word is too short (§1). Decide before P2.

---

## Sources

- Local research: `research/notch/sdk.md` (SDK surface, measured costs, action calls), `research/notch/island-study.md` (what to keep and avoid), `research/notch/landscape.md` (HIG, competitors, measured notch geometry, anti-patterns), `research/bb-inventory.md` (usage facts, families, ops threads), `bb plugin rpc list` (usage RPCs, read-only).
- Name check (WebSearch, 2026-12-11): queries listed in §1. Nearest results: [Kivio Desktop README](https://raw.githubusercontent.com/ZMGID/kivio/main/README.en.md), [Kiva AI Learning Chatbot](https://apps.apple.com/us/app/-/id6748283190), [Kivvi](https://apps.apple.com/us/app/-/id6752246255); agent-notch apps seen: [AgentNotch](https://www.producthunt.com/products/agentnotch?page=2), [Adanotch](https://www.producthunt.com/posts/adanotch), [BeemNotch](https://www.producthunt.com/p/beemnotch), [NotchNest](https://apps.apple.com/kz/app/id6747612321).
- Apple HIG Live Activities and the other external sources are cited in `research/notch/landscape.md`.
