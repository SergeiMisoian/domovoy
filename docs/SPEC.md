# «Домовой» (Domovoy): FINAL SPEC of the bb notch companion

Status: **final design spec, ready to build** (nothing built, installed or enabled). Date: 2026-12-11.
Supersedes the three concepts in `concepts/` (calm «Кивок», deck «Мостик», live «Тук»).
Base: calm. Grafts from deck and live follow both judges' verdicts. The decision log is in §13.
Mockup: `final-mockup.html`, next to this file (1512×982, static, inline CSS/SVG, no JS, no network).
Inputs: `sdk.md`, `island-study.md`, `landscape.md`, `concepts/*.md|.html`, both judge reports, `../bb-inventory.md`.

Tags:
- **[V]**: verified. The source was read in bb 0.52 / SDK 0.6.255 `.d.ts`, or the call was run read-only on this Mac.
- **[M]**: measured on this Mac.
- **[A]**: assumption. Slice 0 (§11.1) must prove it.

Nothing here derives from the third-party island plugin's code, assets, names, metrics or copy. The study was used only
to learn what users value and what fails.

---

## 0. Кратко (RU)

- **Имя: «Домовой» (Domovoy).** Домовой — хранитель дома: его не видно, пока всё в порядке, он следит за хозяйством и
  стучит, когда что-то не так. Чёлка у него закрывает глаза. Отсюда знак: тёмная «чёлка» и два глаза под ней. Поверхность
  на экране по-прежнему называется «чёлка»: «Домовой живёт в чёлке». CLI `bb domovoy`, плагин `bb-plugin-domovoy`.
- **Принцип: невидим, пока ничего не важно.** Ушки появляются, только когда есть факт. Левое ушко — «вам»: значок самого
  старого запроса и счёт (янтарь), иначе сбой (коралл), иначе непрочитанное готовое (мята). Правое ушко — «работа»: число
  работающих тредов-семей и статичное кольцо прогресса без цвета. В ушках ничего не движется.
- **Только три цвета несут смысл:** янтарь — нужно вам, коралл — ход умер, мята — готово и не прочитано. Работа без цвета.
  У каждого состояния своя форма значка.
- **Правило «горлышка».** Всё, что появляется само (сигнал, итог, сводка, взгляд), в полосе строки меню не шире ушек и
  расширяется только ниже неё. Строку меню и статус-иконки не закрывает. «Плечи» над строкой меню занимает только панель,
  которую вы открыли сами.
- **Кивок.** Новый запрос: чёлка один раз опускается на 6 pt с янтарным бликом по кромке, затем «сигнал» с ответом прямо
  в нём. Запрос не теряется: он остаётся в ушке, пока на него не ответят.
- **Клавиатура (по физическим клавишам, работает в ЙЦУКЕН):** ⌃⌥K открывает самый старый запрос. Дальше: y — да,
  n — нет, 1–9 — вариант, r — ответить, o — открыть в bb, e — прочитано, ⇧E — в архив, ⌘Z — отменить. ⏎ никогда не
  разрешает. Стоп — ⌘. дважды. Опасные команды и внешние отправки — удерживать y 600 мс.
- **Семья — одна строка.** Корень и до 24 детей — одна строка с «лесенкой» сегментов и счётом «18/24 · 1 ждёт · 1 сбой».
  Вопрос ребёнка или внука поднимается в «Ждут вас» с путём. О завершении семья сообщает один раз, дети не звенят.
- **«Сейчас» по-русски, без ИИ:** «Asana: переносит „Счёт Kalinka“», «Slack: отправляет ↗ в #ops», «Ждёт 3 дочерних»,
  «Молчит 9 мин · последнее: …». **«Итог»** вместо «готово»: строка результата и факты (время, 24/24, PR).
- **Тишина, блокировка, режим показа.** Тишина на час / до утра: ушки остаются, звуков и сигналов нет. После блокировки
  или тишины — одна сводка «Пока вас не было · 47 мин», без повтора всех событий. «Режим показа» скрывает тексты.
- **P0** — вертикальный срез: ведущий (контракт и токены) и 7 пакетов с раздельными файлами. Голос не делаем, но для него зарезервированы
  слот в левом ушке и горлышке, шина намерений и единый аудиосервис.

---

## 1. Name, positioning, mark

### 1.1 Name
**«Домовой»**, Latin **Domovoy** (doh-moh-VOY). In Slavic folklore the домовой is the keeper of a house: unseen while
everything is in order, keeping the household tidy, and knocking when something needs the owner's attention.

Why it fits:
- **Calm by nature.** The domovoy is invisible until needed. That is principle 1 of this product.
- **The knock.** Folklore has the domovoy knocking to warn the household. The needs-you sound is a soft double knock
  («Тук-тук»), and the visual is a single nod («Кивок»).
- **The чёлка pun.** The domovoy is shaggy, and his fringe («чёлка») hangs over his eyes. The user's word for the notch is
  «чёлка». The mark is that fringe with two eyes peeking out under it.
- **Household order.** Thread hygiene (315 live threads) is literally "keeping the house tidy".
- **Voice later.** «Домовой» has 3 syllables with final stress (до-мо-ВОЙ). It is rare in speech outside folklore, so it
  is a better wake word than the 1–2 syllable candidates. Wake phrase plan: «Домовой, …», with «Слушай, Домовой» as the
  stricter variant (§10.16). Known near-collision in speech: the adjective «домовой» in «домовой чат». Test false accepts
  before choosing the single-word form.
- **Russian-friendly.** It declines like an adjective: «у Домового», «Домовому», «в Домовом». The Latin form is the
  standard transliteration.

**Positioning (one line):**
- RU: «Домовой живёт в чёлке: невидим, пока всё в порядке, и тихо стучит, когда нужны вы.»
- EN: "Domovoy lives in your notch: invisible while all is well, it knocks quietly when your agents need you."

**Collision check** (WebSearch, 2026-12-11; this is not a trademark search):
- `"Domovoy" app macOS OR software OR AI agent` returned no app or agent with this name.
- `"Домовой" приложение для Mac OR ИИ-ассистент OR голосовой помощник` returned no product with this name.
- `domovoy github home assistant` found **one niche namesake**: "Domovoy", a Python automation framework for Home Assistant
  (PyPI `domovoy`, domovoy.readthedocs.io). It is a different domain, has no UI and is not a Mac app. This plugin is
  private and path-installed, so the overlap is acceptable. Re-check before any marketplace listing.
- The category is crowded with "\*Island" and "\*Notch" names. Domovoy uses neither word.
- `domovoy` is not a bb core command and not the CLI name of any installed plugin [V: `bb plugin list`, sdk.md §7.1].

**Runners-up:**
- «Кивок»: kept as the name of the **nod gesture**. As a wake word it has only 2 syllables.
- «Маячок»: rejected because «маячить» means "to loom annoyingly", the opposite of this product.
- «Сверчок»: rejected because Sverchok is a known Blender add-on.

### 1.2 Identifiers
| Thing | Value |
|---|---|
| Package / plugin id / CLI | `bb-plugin-domovoy` / `domovoy` / `bb domovoy` |
| bb display name | `Домовой` (RU) / `Domovoy` (EN, via the description) |
| Source path | `/Users/work/.agents/plugins/bb-plugin-domovoy` (the user's convention for path plugins; never thread storage) |
| Helper | `Domovoy.app`, bundle id `local.domovoy.helper`, `LSUIElement` |
| Data | `~/.bb/plugins/domovoy/` (`files/native/<hash>/Domovoy.app`, `files/native/build-*.log`, `files/helper.pid`, `files/helper.lock`) |
| Contract | `domovoy.v1` |

### 1.3 Mark («Чёлка и глаза»)
- **Shape.** A rounded fringe: a 14×6 pt bar with a fully rounded bottom edge and three shallow 1 pt scallops along it,
  like a fringe of hair. Below it sit two 2.2 pt eye dots, 4 pt apart and 2 pt under the fringe. The overall box is
  16×16 pt.
- **Moods.** These are static frames, never animated in P0:
  - *Дремлет* (dozing): the eyes are 3×1 pt dashes. Used for "all calm" and the empty states.
  - *Смотрит* (looking): the eyes are dots.
  - *Слушает* (listening, P2): the dots enlarge and the voice HUD shows (§10.16).
- **Colour.** Monochrome: white at 96 %, or at 34 % when shown dim. It never carries a state colour, because state is the
  ears' job.
- **Where it appears:**
  - the bb plugin icon (`assets/icon.svg`: a black rounded square with the white mark);
  - the left ear, dim and dozing, when the right ear has content and the left has none;
  - the panel band when nothing needs you;
  - empty states;
  - the future voice HUD.
- Original drawing. It is not related to any sprite or pixel creature.

### 1.4 Vocabulary used in the UI
«чёлка» is the place, «Домовой» the product. Presentation names (RU / EN):
- Покой / Dormant
- Ушки / Ears
- Кивок / Nod
- Сигнал / Alert
- Итог / Result toast
- Взгляд / Peek
- Панель / Panel
- Карточка / Card
- Сводка / Away digest
- Капсула / Capsule
- Overlay channel: Слушаю / Думаю / Говорю (reserved for voice).

---

## 2. Principles

1. **Invisible by default.** When there is nothing to say, the shape *is* the hardware notch: zero pixels, zero timers.
2. **Two ears, one glance.** The left ear says what needs **you**, and the right ear says how much is **working**. Both are
   static. They change only when the facts change.
3. **Colour means "you".** Only amber (needs you), coral (a turn died) and mint (done, unread) carry state. Running work
   is colourless. Every state also has its own glyph shape.
4. **Nothing unsolicited covers the menu bar.** Inside the menu-bar band, every surface that appears on its own is no
   wider than the ears. Only the panel you open yourself may widen at the top.
5. **Answer, don't navigate.** Every request can be answered in place, by key or click. Hover never opens bb, never marks
   anything read and never takes focus. A request is never lost.
6. **A family is one thing.** One row, one ladder, one completion, one sound at most. Children never chime.
7. **Quiet is a state, not an absence.** Тишина, lock, fullscreen and presenting each suppress something specific. Coming
   back gives one summary, never a replay.
8. **Light on bb and on the battery.** The design is event-driven. Detail is read only for rows in view, under a global
   rate cap. Nothing renders while dormant.

---

## 3. Geometry and windows

### 3.1 Runtime inputs (never constants)
Compute the following on launch and on `NSApplication.didChangeScreenParametersNotification` (debounced 300 ms).

| Symbol | Meaning | How |
|---|---|---|
| `N.w × N.h` | notch housing | `auxiliaryTopLeftArea.maxX … auxiliaryTopRightArea.minX`, `safeAreaInsets.top`; clamp `N.w` to 45 % of the screen width and `N.h` to 18–64 |
| `M` | menu-bar band height | `screen.frame.maxY − screen.visibleFrame.maxY`. If the menu bar auto-hides, use `max(N.h + 1, 24)`. |
| `cx` | notch centre x | the midpoint of the gap |
| `G` | free gap right of the notch | P1: `minX` of the first status-item window at layer 25 (CGWindowList bounds only) minus the notch's `maxX` [A: readable without Screen Recording, Slice 0]. P0: assume `G ≥ 44` and use fixed ears. |
| `E` | ear width | content-driven: 28 (1 digit), 36 (2 digits), 44 (`99+`). **Both ears always use the same E.** |

Reference geometries:

| Display | Scale | N (pt) | M (pt) | G (pt) | Source |
|---|---|---|---|---|---|
| **This Mac**, 14″ at 1352×878 ("larger text") | 2.237 px/pt | **166 × 29** | **30** | **55** | [M] landscape §7.1 |
| 14″ default, 1512×982 (the mockup) | 2.0 | ≈ 185 × 32 | ≈ 33 | unknown | derived; the mockup draws G = 55 |
| 16″ default, 1728×1117 | 2.0 | ≈ 185 × 32 | ≈ 33 | unknown | derived |
| External / lid closed | any | — (no notch) | 24–25 | — | capsule mode (§4.10) |

Check for this Mac: the largest ear plus its shoulder is 44 + 6 = 50 ≤ G − 4 = 51. A status item is never covered.

### 3.2 Three silhouettes, one Shape

```
 ПОКОЙ / УШКИ (compact)                     ГОРЛЫШКО (neck) — everything that appears on its own
 ──────╮▓▓▓▓▓▓ notch ▓▓▓▓▓▓╭──────         ──────╮ear▓▓▓ notch ▓▓▓ear╭──────  ← menu-bar band (height M):
      ╰─ear───────────ear─╯                           │                 │       width ≤ N.w + 2E (+ top fillets)
                                               ╭──────╯  f = 12        ╰──────╮
 ПЛЕЧИ (shoulders) — the user-opened panel only │   body (420 wide)           │
 ─╮▓▓▓▓▓▓▓▓▓▓▓▓▓ notch ▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓▓╭─     ╰─────────────────────────────╯   r = 20
  │ band: «? 2 ждут вас» ····· «3 в работе ⋯» │
  │ lanes · search                           │
  │ rows …                                   │
  ╰──────────────────────────────────────────╯  r = 24
```

**One SwiftUI `Shape` (`NotchShape`) draws all three.** Its animatable parameters are:

| Parameter | Meaning |
|---|---|
| `neckW` | width at the top band |
| `bodyW` | width of the body below the neck |
| `neckBottom` | y where the neck ends (`max(M, N.h)` for neck surfaces) |
| `H` | total height |
| `s` | top shoulder fillet that merges into the screen edge |
| `f` | concave flare fillet from the neck into the body |
| `rt` | convex top corner of the body, where it extends past the neck |
| `r` | bottom radius, continuous / squircle |

- **Compact:** `neckW = bodyW`, `H = N.h`.
- **Neck:** `neckW = N.w + 2E` and `bodyW = 420`.
- **Shoulders:** `neckW = bodyW = P`.

Every transition is therefore one morph, never a view swap.

**Path.** The frame origin is top-left and y grows down. The left half is listed; the right half mirrors it.
1. Move to `(cx − neckW/2 − s, −1)`. The top edge sits at y = −1, a 1 pt overscan that hides the seam.
2. Top shoulder: a concave cubic to `(cx − neckW/2, s)`, with control points `(cx − neckW/2 − 0.45s, −1)` and
   `(cx − neckW/2, 0.55s)`.
3. If `bodyW > neckW`:
   - line to `(cx − neckW/2, neckBottom)`;
   - flare: a concave cubic to `(cx − neckW/2 − f, neckBottom + f)`, with control points
     `(cx − neckW/2, neckBottom + 0.55f)` and `(cx − neckW/2 − 0.45f, neckBottom + f)`;
   - line to `(cx − bodyW/2 + rt, neckBottom + f)`;
   - convex arc of radius `rt` to `(cx − bodyW/2, neckBottom + f + rt)`.
4. Line down to `(cx − bodyW/2, H − r)`, then a continuous corner of radius `r` to `(cx − bodyW/2 + r, H)`, then a line to
   the centre.

**Constants:**

| Silhouette | `s` | `f` | `rt` | `r` |
|---|---|---|---|---|
| Ears | 6 | — | — | 9 |
| Neck surfaces | 6 | 12 | 10 | 20 |
| Panel | 10 | — | — | 24 |

The compact `r = 9` is chosen to match the hardware bottom radius; measure it in Slice 0 [A].

**The neck rule, as code.** A pure function `bandWidth(spec, y)` gives the shape's width at y. For every presentation with
`unsolicited == true` and every `y ∈ [0, max(M, N.h)]`:
- `bandWidth(spec, y) ≤ bandWidth(earsSpec(E), y)`;
- `earsWidth + 2s ≤ N.w + 2(G − 4)` whenever `G` is known.

`Domovoy --selftest` asserts both for four geometries: 166×29/M30, 185×32/M33, no notch (1920×1080, M 25) and 16″
(1728×1117) (P0-03).

### 3.3 Presentation sizes
Values are given at N = 185 × 32, M = 33. Values for this Mac (N = 166 × 29, M = 30) are in brackets.

| ID | Presentation | Silhouette | Width | Height | Content inset |
|---|---|---|---|---|---|
| D0 | **Покой** / Dormant | none; hot zone only | N.w | N.h + 4 pt hover lip | — |
| D1 | **Ушки** / Ears | compact | N.w + 2E = **241** [222] | N.h = **32** [29] | each ear: 4 pt from the notch edge, 4 pt outside |
| D2 | **Кивок** / Nod | compact | as D1 | D1 + 6 pt dip for 120 ms | — |
| D3 | **Сигнал** / Alert | neck | 420 body | M + 12 + content: question ≈ **141** [138], or ≈ 157 with a child breadcrumb; approval ≈ 177, +16 with a danger line; plan ≈ 141; error ≈ 129 | 16 horizontal, 10 pt top inset in the body |
| D4 | **Итог** / Result toast | neck | 420 | M + 12 + 100 (single); + 22 per extra item, max 3 | 16 |
| D5 | **Взгляд** / Peek | neck | 420 | M + 12 + 10 + rows × 32 + 8 (3 rows ≈ **159**); + 22 with a fuel footer | 12 |
| D6 | **Панель** / Panel | shoulders | **P = 600**. If `screen.w < 1280`: max(520, 0.46 × screen.w). | band M + toolbar 40 + list + footer 30 (52 with key hints), capped at min(640, visibleFrame.h − 80) | 18 |
| D7 | **Карточка** / Card | shoulders (the panel's layer) | 600; **plan 640** | content, capped like the panel | 18 |
| D8 | **Сводка** / Away digest | neck | 420 | M + 12 + 70 ≈ **115** | 16 |
| D9 | **Капсула** / Capsule | detached pill | 44–240, hugs content | 26, radius 13, top = M + 6 | 8 |

Under a capsule, the peek, alert, toast, digest, panel and card render as **detached cards**: same widths, radius 18, 6 pt
below the capsule, no neck.

### 3.4 Windows
- **StageWindow.** The visual layer.
  - One `NSPanel` (`.borderless, .nonactivatingPanel`), sized **once** to the largest presentation plus a 40 pt shadow
    margin: 720 × min(screen.h, 720), centred on `cx`, top-aligned.
  - It is never resized during an animation; only the Shape animates inside it.
  - `ignoresMouseEvents = true` while in D0–D2.
  - While D3–D9 is visible, mouse monitors toggle click-through outside the visible shape.
- **HotZoneWindow.** The input layer.
  - A small, invisible, always-interactive `NSPanel` over the **dead space**: the notch rect plus the visible ears
    (current E), plus a 4 pt lip below.
  - It is resized on every compact-width change (instant; nothing animates in it).
  - It owns an `NSTrackingArea` (`.mouseEnteredAndExited, .mouseMoved, .activeAlways`) for dwell, velocity and clicks,
    so **no global monitor is installed while dormant or compact**.
- **Flags for both windows:**
  - level `statusBar + 1` (26), below pop-up menus (101);
  - collection behaviour `[.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]`;
  - `hidesOnDeactivate = false`, `animationBehavior = .none`, `hasShadow = false` (shadows are drawn in SwiftUI);
  - `isOpaque = false`, `backgroundColor = .clear`;
  - `canBecomeKey = true` and `canBecomeMain = false` on the stage window;
  - `becomesKeyOnlyIfNeeded = true`;
  - `sharingType = .none`. This is best effort only: ScreenCaptureKit ignores it on macOS 15+, so redaction (§4.14) is
    the real protection.
- **Mouse monitors.** Global and local `.mouseMoved` / `.leftMouseDown` monitors are installed only while D3–D9 is visible,
  and removed on collapse. They publish only transitions. A global mouse-down outside the shape collapses the panel or
  card, unless it is pinned.
- **App.** `NSApp.setActivationPolicy(.accessory)`. The helper never calls `NSApp.activate`. Key status comes only from
  `makeKey()` on the stage panel, after a click or the hotkey.

### 3.5 Rim and shadow
- **Rim:** a 0.5 pt inner stroke on the sides and bottom only.

  | Case | Rim colour |
  |---|---|
  | D3–D9, default | white 9 % |
  | A needs-you alert or card | amber 30 % |
  | A dangerous approval | coral 45 % |
  | Ears | none |
  | Increase Contrast | white 30 % |
  | Stale connection | the ears get a 1 pt dashed rim, white 30 % |
- **Shadow:** only for D3–D9: `y 22, blur 56, black 70 %`. Ears never cast a shadow, because it would smear the menu bar.

---

## 4. Presentations and states

### 4.1 Ladder

| ID | When | Exit |
|---|---|---|
| D0 Покой | nothing needs you, nothing works (or `showWork = hover`), no unread done younger than `doneDecayMin` | data appears → D1 |
| D1 Ушки | any ambient fact (§4.2) | nothing left → D0; hover 150 ms → D5; click / ⌃⌥K → D6/D7 |
| D2 Кивок | the server sends a transient `alert` or `failure` | always continues to D3, unless the alert is muted (§4.12) |
| D3 Сигнал | after D2, for one or more requests, or a root failure | 8 s (approval 12 s); hover pauses; folds into the left ear |
| D4 Итог | the server sends a transient `toast` (a root or family completed) | 6 s; hover pauses; folds into the left-ear ✓ |
| D5 Взгляд | hover dwell 150 ms over the hot zone, if there is any data | exit grace 350 ms |
| D6 Панель | click on the ears or notch with no requests; ⌃⌥K with no requests; a click on peek background | Esc, a click outside, ⌃⌥K |
| D7 Карточка | ⌃⌥K or a click with pending requests (oldest first); ↩/Space on a row; a click on an alert or toast body | Esc → D6 (if opened from D6) or collapse |
| D8 Сводка | the server sends a transient `digest` (unlock or wake, quiet end, fullscreen end) | 6 s, or a click → D6 |
| D9 Капсула | the chosen screen has no notch | replaces D1; D3–D8 become detached cards under it |

### 4.2 Ears: what each side shows
> **Amended by [BARON.md](BARON.md) («Барон на поводке»).** The helper now seats Барон in the left ear, shows one
> sign and its number in the right ear (no connection > request > failure > unread result > work) and draws the
> leash under the notch. The rows below still define `ears` in the contract — what the plugin computes and sends —
> and the glyph, colour and width rules the sign reuses. Where the two differ on what is drawn, BARON.md wins.

Both ears are one unit (HIG). They use the same width E and change only when a value changes. Updates use
`.contentTransition(.numericText())` and a glyph crossfade of 180 ms.

**Left ear «вам».** The first matching row wins.

| # | Condition | Glyph (11 pt) | Count (12.5 pt rounded) | Colour |
|---|---|---|---|---|
| L1 | ≥ 1 pending request anywhere (including hoisted child or grandchild requests) | kind of the **oldest** request: `questionmark.circle.fill` · `checklist` · `hand.raised.fill` · `rectangle.and.pencil.and.ellipsis` | total pending requests | amber, glyph and count |
| L2 | ≥ 1 failed root, not retried, unread | `exclamationmark.triangle.fill` | count | coral |
| L3 | ≥ 1 unread completed family younger than `doneDecayMin` | `checkmark.circle.fill` | count | mint glyph; count white 62 % |
| L4 | none of the above, but the right ear has content | the mark, dozing | — | white 34 % |

**Right ear «работа».**

| # | Condition | Glyph | Count | Colour |
|---|---|---|---|---|
| R1 | ≥ 1 running family (running, stalled or queued) and not all of them silent | static **progress ring**, 11 pt, stroke 1.6. Arc = Σdone / Σtotal over running families that have children. A plain 30 % circle if no family has children. | number of running families | white 62 % |
| R2 | every running family is silent (stalled) | `hourglass` | count | white 62 % |
| R3 | nothing running (or `showWork = hover`) and the left ear has content | empty ear (black) | — | — |

**Modifiers:**
- **Тишина:** `moon.fill` at 9 pt replaces the ring in the right ear (white 46 %). If the right ear is empty, it shows the
  moon alone.
- **Fuel line:** a 2 pt bar inside the right ear at `y = N.h − 4`, width `E − 12`, radius 1.
  - Amber when any usage window is ≥ 85 % used; coral when ≥ 95 %.
  - It adds zero width.
- **Нет связи:** glyphs drop to 40 % and the ears get a dashed rim.
- **The ears never animate continuously.** Only Кивок (§4.3) and the numeric transitions move them.

### 4.3 Кивок (nod)
- **Trigger:** a transient `alert` with `nod: true`, or a `failure` on a root.
- **Motion:**
  - the bottom edge of the ears dips **+6 pt** in 120 ms (easeOut), then springs back with `spring(response 0.30,
    damping 0.55)` and at most 1 pt of overshoot;
  - at the same time the rim glints amber (coral for a failure): opacity 0 → 60 % → 0 over 600 ms;
  - **once**; it never loops.
- **Glyph change:** the left-ear glyph swaps in at the bottom of the dip.
- **Reduce Motion:** the glint only, no dip.
- **Fullscreen (P1):** the glint only.
- **Limits:**
  - at most one nod per family every 2 min;
  - requests that arrive within 2 s share one nod.

### 4.4 Сигнал (alert), neck silhouette, by type
The alert drops out of the ears into the neck body (`spring 0.42 / 0.80`). Text rises 6 pt and fades in over 180 ms after
a 90 ms delay.

- **Timing:**
  - it stays 8 s (approvals 12 s);
  - hover pauses the timer; leaving restarts it with at least 3 s left;
  - then it folds back into the left ear (`spring 0.36 / 1.0`).
- **The request never disappears.** The amber ear keeps it until it is answered, and ⌃⌥K jumps to it.
- **Clicks:** buttons and chips act on the first click (`acceptsFirstMouse`), without key focus. A click on the body opens
  D7 for that request.

| Type | Line 1 | Line 2 | Inline actions (right-aligned row, 26 pt) |
|---|---|---|---|
| **Question** | amber `questionmark.circle.fill` · «Вопрос» · tag (if the title has one) · title · pager «1 из 2» · muted `⌃⌥K` keycap | breadcrumb if it is a child («из research: Judge eval harness»), then the question in ≤ 2 lines | If it is a single question with single choice, ≤ 3 options, ≤ 24 characters each, and the chips fit on one line: chips `1 …` `2 …` `3 …` (a click answers, with a 1.5 s unsend window, §5.5). Otherwise: «Ответить · ⌃⌥K». |
| **Approval** | amber `hand.raised.fill` · «Разрешение» · title · provider badge (non-Codex only) | «Хочет выполнить команду · {project}», then a mono command box (≤ 2 lines, then «…») and cwd | Only buttons from `availableDecisions`: «Отклонить», «На сессию», «Разрешить». **Dangerous** commands or external sends: no inline Allow; «Открыть, чтобы разрешить» instead (§6.7). |
| **Plan** | amber `checklist` · «План» · title | «План готов: 7 шагов» plus the first step | «Утвердить» · «Открыть план» |
| **Form / other** | amber `rectangle.and.pencil.and.ellipsis` · «Запрос» · title | «Этот запрос нужно открыть в bb» | «Открыть в bb» |
| **Failure** (root only) | coral `exclamationmark.triangle.fill` · «Сбой» · title | «Ход прервался: {reason, 1 line}», or the limit text | «Повторить» · «Открыть» |

- **Pager:** «1 из 3 ›» in line 1, on the right.
- **Keyboard hint:** «⌃⌥K» as a muted keycap in line 1, on the right. The full hint text lives in the panel footer only.
- **Batching:**
  - requests within 2 s share one alert with a pager;
  - a transient queue of at most 3; beyond that, items fold into one digest.
- **Open panel or card:** transients never interrupt it. Instead the band glints, and the new row slides into its
  section with a 1.2 s fill highlight (white 7 % → 0).

### 4.5 Итог (result toast), neck silhouette
- **Trigger:** a transient `toast`. A root or a whole family settled (§10.4). Completions within **20 s** are batched by the
  server into one toast and one cue.
- **Single item:**
  - line 1: mint `checkmark.circle.fill` · «Готово» · tag · title (ellipsized), and on the right «Открыть · Прочитано» as
    text buttons (11.5 pt semibold);
  - lines 2–3: the **Итог** line (≤ 160 characters, ≤ 2 lines, primary 12.5 pt);
  - line 4: facts in 11 pt mono/secondary, e.g. «за 41 мин · 24/24 (2 ✕) · PR #412»;
  - when relevant, line 4 ends with a white `questionmark.bubble` and «В ответе есть вопрос».
- **Batch (2–3):** header «Готово: 3», then one line per item: title — Итог, ellipsized.
- **Exit:** after 6 s, or after the pointer leaves:
  - the ✓ glyph travels to the left ear (`matchedGeometryEffect`, `spring 0.45 / 0.90`), then the ear count ticks;
  - the body folds (`0.36 / 1.0`);
  - Reduce Motion: a crossfade.
- **Clicks:** a click on the body opens the Result card (D7).

### 4.6 Взгляд (peek), neck silhouette
- **Opening:**
  - dwell 150 ms inside the hot zone;
  - a velocity gate ignores a pointer moving faster than 1000 pt/s;
  - no peek within 1.5 s after an action;
  - no peek in fullscreen (P1).
- **Rows:** up to 3 rows of 32 pt, in this order:
  1. requests, oldest first;
  2. failures;
  3. stalled families, then running families by run start, newest first;
  4. done unread.

  Each row shows: glyph · title (12.5 semibold, ≤ 170 pt) · status phrase (11 secondary, flexible: the question, the
  command, «Думает…» or Итог) · age (11 mono). The full panel keeps the operation detail.
  A fourth line «ещё N» appears if more rows exist.
- **Fuel footer:** while the fuel line is lit, a 22 pt footer shows «Лимит Codex: неделя 91 % · сброс 17 дек.».
- **Read-only.** The peek never opens bb, never marks read, never takes focus. Hover-to-open does not exist.
- **Clicks:**
  - a request, failure or done row → its card (D7);
  - a running row, or the background → the panel (D6) with that row selected;
  - ⌘-click → open in bb.
- **Closing:** exit grace 350 ms.

### 4.7 Панель (panel), shoulders silhouette
The panel is opened by a click, by ⌃⌥K (with no requests), or by a two-finger swipe down (P1). It is **keyboard-armed**
when opened by hotkey or click:
- key window, without app activation;
- keycap hints visible **only when opened by hotkey**;
- footer hints shown.

Top to bottom:

1. **Band** (height M, in the shoulders, beside the camera). The ear views travel here (`matchedGeometryEffect`).
   - Left of the notch: the «вам» summary, e.g. amber «? 2 ждут вас». If nothing needs you, the dozing mark and
     «Всё спокойно» in white 46 %.
   - Right of the notch: «3 в работе» with the static ring, then `⋯`.
   - The `⋯` menu: Тишина ▸ (на 1 час · до утра · выключить) · Режим показа · Не закрывать · Пересобрать помощник ·
     Журнал · Открыть bb.
2. **Toolbar** (40 pt):
   - lanes «Все · Ждут 2 · В работе 6 · Готово 3». Counts are in tertiary text, and empty lanes are hidden. Tab cycles
     them.
   - On the right, a search field «Поиск по тредам» with a `/` keycap.
3. **Sections**, sentence case, 11 pt semibold, tertiary:
   - **Ждут вас.** Request rows, oldest first, then failed families, newest first. Sticky: up to 3 rows never scroll
     away. Row height 46, or 72 with an inline chip line (§6.3).
   - **В работе.** Families with any live member. Stalled first (longest silence), then by newest run start. Row height 46;
     expanded children 40.
   - **Готово.** Unread completed families, newest first. «Отметить все» is in the header, with `⇧E` on a header.
   - **Спят.** One line: «Спят: 12 тредов · показать». A click expands the 10 most recent idle roots. The hygiene count
     sits right-aligned on the same line: «315 живых · 41 без движения 14+ дн» (§6.10).
4. **Footer** (30 pt; 52 pt when the key-hint line is shown):
   - line 1: meters, at most two, e.g. «Codex · неделя 58 % · сброс 17 дек.» (§6.9);
   - line 2, keyboard-opened only: key hints «y n да/нет · 1–9 вариант · r ответить · o в bb · e прочитано · ? клавиши».
     The selected row carries its own `↩` keycap.

**Height, scrolling, closing:**
- The height follows the content, capped at min(640, visibleFrame.h − 80). The list scrolls with a rubber band.
- Rows are lazy, capped at 60 families. Beyond that, «Показать все в bb».
- About **10 rows** are visible at 640 pt, enough for 10 running families including a 24-child fan-out (P0-10).
- A click outside or Esc collapses to the ears. Requests stay in the ears. `⋯ → Не закрывать` pins the panel.

### 4.8 Карточка (card), a layer inside the panel silhouette
- **Header (all cards):**
  - kind glyph and word («Вопрос», «Разрешение», «План», «Сбой», «Готово», «Запрос»);
  - the breadcrumb, e.g. «▪ Alpina AI › research: Judge eval harness › Судья r1 · таймаут»;
  - right side: pager «1 из 3 ‹ ›», age «ждёт 3 мин», `arrow.up.forward.square` (open in bb);
  - second header line, secondary: model and provider («Codex · gpt-5.5 high»). The model is shown only here.
- **Body and actions:** §6.7.
- **Back:** a back chevron «‹ Все» (Esc) returns to D6 when the card was opened from D6.
- **After an answer:**
  1. the card squashes by 4 pt and its glyph morphs into a mint ✓ (400 ms);
  2. the band says «Ответ отправлен» for 1.2 s;
  3. it moves to the next request, or returns to D6, or collapses when the card was opened by the hotkey and nothing
     else waits.

### 4.9 Сводка (away digest), neck silhouette
- **Trigger** (the server decides; §10.4):
  - the helper reports `back` after a lock or sleep that lasted ≥ 60 s;
  - Тишина ends;
  - P1: fullscreen or show mode ends.

  It fires only if any count changed meanwhile.
- **Content:**
  - «Пока вас не было · 47 мин»;
  - chips `? 2 ждут` (amber glyph), `✓ 3 готово` (mint), `▲ 1 сбой` (coral);
  - «⌃⌥K — разобрать» on the right.
- **Sound:** at most one cue, «Тук-тук», only if needs > 0 and quiet is off.
- **Never** replays individual alerts.
- **Exit:** 6 s, or a click → panel.

### 4.10 Capsule and multi-display
- **P0 screen policy.** The built-in notched screen when it exists (`CGDisplayIsBuiltin` and auxiliary areas). Otherwise
  the menu-bar screen (`NSScreen.screens[0]`) in capsule mode. Recompute on screen-parameter changes. With the lid closed,
  the capsule moves to the main display.
- **The capsule (D9):**
  - black by default, glass in the P1 look;
  - 26 pt high, 6 pt below the menu bar, centred, radius 13;
  - content: the left-ear content · a 1 pt divider at white 14 % · the right-ear content. The width hugs the content
    (44–240).
  - While an alert shows, it grows to 240 with the request's title.
  - **Never a fake notch.**
- **P1 policy «Там, где работаешь»:**
  - the screen that holds the frontmost app's key window, re-evaluated on `didActivateApplicationNotification` and
    `activeSpaceDidChangeNotification`;
  - window bounds come from CGWindowList, bounds only;
  - 600 ms hysteresis, no polling;
  - also «Под курсором», driven by HotZone and monitor transitions only.

### 4.11 Fullscreen
- **P0:** no detection. The collection behaviour keeps the panel available on fullscreen Spaces, and it never activates,
  so the fullscreen app keeps its Space. Manual quiet covers the rest.
- **P1, detection** [A, Slice 0.5]: on `activeSpaceDidChange` and `didActivateApplication`, compare the frontmost app's
  layer-0 window bounds with `screen.frame` (CGWindowList, bounds only).
- **P1, rules** (setting `fullscreen`, default «Только срочное»):
  - **Ears:** only L1/L2 glyphs, floating in the black band (black ears on black). No right ear.
  - **Suppressed:** hover peek (hover at the top edge reveals the system menu bar), D3, D4, D8.
  - **Nod:** glint only.
  - **«Тук-тук»:** plays at 50 %.
  - **Show mode:** the frontmost app is presenting or playing (a heuristic bundle list: Keynote and PowerPoint slideshow,
    QuickTime, IINA, VLC, Zoom/Meet share). Everything is hidden and silent, and the events wait for the digest.
- The hotkey and clicks still work in fullscreen, non-activating.

### 4.12 Тишина (quiet)
- **P0 sources:**
  - manual `⋯ → Тишина ▸` «На 1 час» / «До утра» (09:00 local next morning) / «Выключить»;
  - CLI `bb domovoy quiet 1h|morning|off`.

  The state is runtime state in plugin kv, not a setting.
- **P1 sources:**
  - quiet hours;
  - a macOS Focus filter (`SetFocusFilterIntent`) [A: for an ad-hoc-signed LSUIElement app];
  - call detection, **opt-in**, excluding the helper's own process.
- **Effect:**
  - no sound, nod, alert or toast;
  - **the ears keep updating** with the moon;
  - peek and panel work normally.
- **On end:** a digest (D8) if anything happened.

### 4.13 Lock, sleep, wake
- **On lock or sleep** (`com.apple.screenIsLocked`, `screensDidSleepNotification`, `NSWorkspace.sessionDidResignActive`):
  - remove the monitors;
  - stop rendering (hide the stage);
  - send `presence {away: true}`;
  - keep the bridge connected. The plugin holds the truth, so the helper queues nothing.
- **On unlock or wake:**
  - wait 1.5 s, then send `presence {away: false}`;
  - the plugin replies with a digest transient if counts changed during an absence of ≥ 60 s.
- Domovoy never draws on the lock screen.

### 4.14 Режим показа (presenting)
- **P0:** manual, from `⋯ → Режим показа` or `bb domovoy present on|off`. The state is runtime, in plugin kv.
- **Effect:**
  - titles become «Тред · {tag or project}»;
  - questions, commands, Итог, «Сейчас» lines and breadcrumbs become «Скрыто»;
  - the ears are unaffected;
  - cues are muted, because the call may carry system audio;
  - a 9 pt `eye.slash` shows in the panel band.
- **P1:** automatic detection by heuristics (share toolbars via CGWindowList owner and bounds; QuickTime recording).
- `sharingType = .none` is set as well, but it is not relied on.

### 4.15 Lost connection
- After the bridge has been down for > 5 s:
  - the ears go stale (40 % and a dashed rim);
  - the panel and peek show a banner «Нет связи с bb — данные от 17:40»;
  - action buttons dim, and a press shows «Нет связи с bb — действие не выполнено».
- The helper reconnects with backoff 0.5 s → 8 s (jittered). WebSocket close 1012 (plugin reload) reconnects at once.
- On reconnect it reads a fresh snapshot. The server sends no replays, because the reconnect is a quiet baseline.

### 4.16 State machine
```
             facts appear                    hover 150 ms            click · ⌃⌥K · (swipe↓ P1)
   Покой ───────────────────▶ Ушки ─────────────────────▶ Взгляд ─────────────────────────▶ Панель ⇄ Карточка
     ▲ ◀── nothing left ────── │ ▲ ◀──── exit 350 ms ──────┘                     Esc · click outside · ⌃⌥K
     │                          │ │
     │  transient alert ─▶ Кивок ─▶ Сигнал ──(8 s / 12 s, hover holds)──▶ Ушки (request stays in the left ear)
     │  transient toast ───────────▶ Итог ──(6 s)──▶ ✓ flies into the left ear
     │  transient digest ──────────▶ Сводка ──(6 s)──▶ Ушки
     └── away (lock/sleep) · quiet · presenting (show mode P1): frozen or muted ──▶ end ──▶ server digest
   Overlay channel (reserved, P2): none | listening | thinking | speaking — attaches to any state; HUD slot = left ear + neck
```

| From → To | Curve | Duration |
|---|---|---|
| Покой → Ушки (ears grow out of the notch) | `spring(0.38, 0.86)`; content fades in after 120 ms over 160 ms | ~380 ms |
| Ушки → Покой | content fades out over 100 ms, then `spring(0.32, 1.0)` | ~320 ms |
| Кивок | +6 pt `easeOut` 120 ms, then `spring(0.30, 0.55)`; glint 600 ms | 420 ms, once |
| Ушки → Сигнал / Итог / Сводка | `spring(0.42, 0.80)`, ≤ 2 pt overshoot; text +6 pt and fade 180 ms after a 90 ms delay | 420 ms |
| Сигнал / Сводка → Ушки | `spring(0.36, 1.0)` | 360 ms |
| Итог → ear (fold) | ✓ travels by matchedGeometry `spring(0.45, 0.90)`; body `spring(0.36, 1.0)` | 450 ms |
| Ушки → Взгляд | `spring(0.36, 0.86)`; rows stagger 30 ms | 360 ms |
| → Панель | `spring(0.45, 0.82)`; sections stagger 25 ms (max 6); ear views travel into the band | 450 ms |
| Панель ↔ Карточка | height `spring(0.40, 0.88)`; content crossfade 160 ms with scale 0.98 → 1 | 400 ms |
| Answer confirmation | height −4 pt over 90 ms, then `spring(0.28, 0.60)`; glyph → mint ✓ | 400 ms |
| Panel → Ушки | content out over 90 ms, then `spring(0.34, 1.0)` | 340 ms |
| Selection move (j/k) | matchedGeometry `spring(0.16, 1.0)`; **no animation when key repeat > 8 Hz** | 160 ms |
| Counts | `.contentTransition(.numericText())` | 250 ms |
| Ladder segment change | crossfade of that segment only | 180 ms |
| **Reduce Motion** | every spring becomes a 150 ms `easeOut` crossfade; the nod becomes the glint only; the fold becomes a crossfade | — |

All transitions stay ≤ 0.5 s (the HIG cap is 2 s). Existing elements move rather than re-insert.

### 4.17 Transient rules (server-owned; the helper never infers transients from diffs)
- **Kinds:** `alert` (requests) · `failure` (root turn died) · `toast` (completions) · `digest` (away, quiet or show-mode
  end).
- Each carries an `id` and an optional `cue`. The helper keeps the last 64 ids and ignores repeats. Restarts and
  reconnects are idempotent.
- **Gating in the plugin:**
  - `alert` and `failure` wait **1.2 s** and are dropped if `experimental_thread.read` arrives for that thread, or the
    request resolves, in that window. Read is the proxy for "the user is already looking".
  - Quiet, presenting and away mute D2–D4 and cues. Their counts accumulate for the digest.
  - `bbFrontmost` mutes **completion** cues and toasts only.
- **Gating in the helper:** an open panel or card turns D2–D4 into band glints plus row highlights. Reduce Motion applies.
  Fullscreen rules apply (P1).

---

## 5. Interaction

### 5.1 Input matrix

| Input | Покой | Ушки | Сигнал / Итог / Сводка | Взгляд | Панель | Карточка |
|---|---|---|---|---|---|---|
| Hover 150 ms | Взгляд (only if any data) | Взгляд | pauses the timer | — | — | — |
| Click | Панель («Всё спокойно») | Карточка of the oldest request, else Панель | body → card or result card; buttons and chips act | row → card / panel; elsewhere → Панель | row → select; double-click → open in bb | buttons |
| ⌘-click | — | open the top item in bb | open in bb | open the row in bb | open in bb | open in bb |
| Right-click | `⋯` menu | `⋯` menu | `⋯` menu | `⋯` menu | `⋯` menu | `⋯` menu |
| **⌃⌥K** | Панель | Карточка of the oldest request, else Панель | that item's card | Панель | close | close |
| Two-finger swipe ↓ / ↑ (P1) | Панель / — | Панель / — | card / dismiss (stays in the ear) | Панель / close | — / close | — / back |
| Swipe ← → (P1) | — | — | pager | — | — | previous / next request |

### 5.2 Focus rules
- The stage panel becomes key **only** on a click into it or the hotkey. It resigns on close. `NSApp` is never activated,
  so the user's app stays frontmost and fullscreen Spaces are never left.
- Text fields (reply, reason, free answer, search) receive real characters, including the Russian IME and paste [A: the
  I-beam after re-show, Slice 0.2].
- Hover never changes focus or read state.

### 5.3 Keyboard map
- **Matching.** In-panel keys are matched by **physical key code** (`kVK_ANSI_*`). They work in the Russian and Georgian
  layouts without switching. Letters do nothing while a text field has focus.
- **Hints.** Keycap hints appear only when the panel or card was opened from the keyboard.
- **⏎ never approves anything.**

| Key (code) | RU layout letter | Context | Action |
|---|---|---|---|
| **⌃⌥K** (40) | Л | global (Carbon `RegisterEventHotKey`) | toggle; with requests pending, open the oldest one's card, keyboard-armed |
| `j` (38) / `↓` (125) | О | list · card options | next row / option |
| `k` (40) / `↑` (126) | Л | list · card options | previous |
| `l` (37) / `→` (124) | Д | family row | expand children |
| `h` (4) / `←` (123) | Р | child row · family | to parent · collapse |
| `←` `→` | — | card | previous / next request (pager) |
| `Tab` (48) / `⇧Tab` | — | panel | lanes: Все → Ждут → В работе → Готово |
| `↩` (36) / `Space` (49) | — | row | open the card (answer, or read the result) |
| `↩` | — | card | submit the selected answer(s) / send the field / «Далее» in multi-question forms. **Never** allow or approve. |
| `y` (16) | Н | card · selected needs row | **yes**: allow once / approve plan / retry |
| `⇧Y` | Н | approval | allow for the session (only if offered) |
| `n` (45) | Т | card · selected needs row | **no**: deny / keep planning / «Позже» on a question (it stays pending) / close a result |
| `⇧N` | Т | approval · plan | deny with a reason / revise the plan (opens the field) |
| `1`–`9` (18 19 20 21 23 22 26 28 25) | — | question card · selected question row with chips | pick an option. Single question with single choice: submits at once (1.5 s unsend). Multi-select: toggles. |
| `r` (15) | К | row · card | reply field: `↩` send (idle) or queue after this turn (running); `⌘↩` steer now; `⇧↩` newline; `Esc` cancel |
| `o` (31) | Щ | row · card | open in bb (a child opens the child) |
| `e` (14) | У | row · family · section header | mark read (a family: all unread members; a header: the whole section) |
| `⇧E` | У | row · family | archive the root and its cascade («вместе с N дочерними»), 8 s undo |
| `⌘Z` (6) | Я | panel · card | undo the last mark-read, archive, or a reply/answer still in its unsend window |
| `⌘.` (47) ×2 | Ю | row · card | stop; the second press within 2 s confirms. A family: stop its running members, deepest first. |
| `/` (44) | . | panel | search |
| `?` (⇧/) | , | panel | key cheat sheet |
| `Esc` (53) | — | everywhere | peel one layer: field → search → card → panel → collapse. A request left with Esc stays pending. |

**Holds.** Dangerous approvals (§6.7) need **`y` held for 600 ms**:
- a ring fills around the button;
- releasing early shows «Удерживайте y»;
- a mouse press-and-hold on the button works the same way.

**Global hotkey:**
- A validated string setting, default `ctrl+option+k`. It must include ⌃ or ⌘.
- `ctrl+space`, `ctrl+option+space` (both input-source switching on this Mac [V: com.apple.symbolichotkeys 60/61
  enabled]) and `option+space` (island) are **rejected** with «{chord} переключает раскладку — выберите другое» or
  «{chord} занято — выберите другое».
- On `eventHotKeyExistsErr`, the clash is reported in Russian in the panel footer and in `bb domovoy doctor`.
- No global approve or deny keys exist (P2 opt-in at most).
- P1: an in-panel recorder that writes the setting through an intent.

### 5.4 Actions → SDK
All actions are typed **intents** (§10.6), sent `POST /v1/intent`. The plugin performs the SDK call [V: sdk.md §4,
`.d.ts`].

| Action | UI | Plugin call | Undo | Feedback (band, 1.2 s) |
|---|---|---|---|---|
| Allow once | `y`, «Разрешить» | `threads.interactions.resolve({threadId, interactionId, resolution:{decision:"allow_once", grantedPermissions}})`. `grantedPermissions = subject.permissions` for permission_grant, else `null`. | — | «Разрешено» |
| Allow for session | `⇧Y`, «На сессию» | `resolve … decision:"allow_for_session", grantedPermissions: subject.sessionGrant` (`subject.permissions` for a grant) | — | «Разрешено на сессию» |
| Deny | `n`, «Отклонить» | `resolve … {decision:"deny"}` | — | «Отклонено» |
| Deny with a reason | `⇧N` → type → `↩` | `deny`, then `threads.send({threadId, mode:"auto", input:[{type:"text", text, mentions:[]}]})` [A: per provider] | — | «Отклонено, причина отправлена» |
| Answer a question | `1`–`9`, `↩`, free text | `resolve … {kind:"user_answer", answers:{[q.id]:{selected:[value…], freeText?}}}` | 1.5 s unsend (helper-held) | «Ответ отправлен» |
| Answer a Codex async question | Same question controls | `threads.interactions.respond({threadId, interactionId, value:{answers}})` with the provider's one-based `question-N` and `option-N` identifiers | Same 1.5 s unsend | «Ответ отправлен» |
| Approve a plan | `y`, «Утвердить план» | `resolve … allow_once` | — | «План утверждён» |
| Revise a plan | `⇧N`/`n` → type → `↩` | `deny` («Продолжить планирование»), then `threads.send(mode:"auto")`. The card says both happen. | — | «План отклонён, комментарий отправлен» |
| Keep planning (no note) | `n` on a plan with an empty field, then `↩` | `deny` | — | «Продолжить планирование» |
| Skip a plugin or MCP form | (generic card) «Открыть в bb» only in P0 | — | — | — |
| Reply / queue | `r` → `↩` | idle: `send mode:"auto"`; running: `send mode:"queue-if-active"` | 2 s unsend (helper-held) | «Отправлено» / «В очереди» (from `delivery`) |
| Steer now | `r` → `⌘↩` | `send mode:"steer-if-supported"` | 2 s unsend | «Направлено», or «В очереди» if the provider queued it |
| Stop | `⌘.` ×2 | `threads.stop({threadId})`; a family: each running member, deepest first | — | «Остановлено» |
| Retry | `y` on a failure | `threads.retry({threadId})`, only if `failedTurn && !failedTurn.retryQueued` | — | «Повтор запущен» |
| Retry after the limit | «Повторить после сброса» | `threads.retry({threadId, sendAt: resetsAtMs})` [V: `ThreadRetryArgs.sendAt`] | — | «Повтор в {time}» |
| Mark read | `e` | `threads.markRead` for every unread member | `⌘Z` → `markUnread` | «Прочитано · ⌘Z» |
| Archive | `⇧E` | preview `threads.experimental_listCascade({threadIds:[root], action:"archive"})`, then `threads.archive({threadId: root})` → `{archivedThreadIds}` | `⌘Z` (8 s) → `threads.unarchive` for each id | «В архиве (25) · ⌘Z» |
| Open in bb | `o`, `↩` on the result card, ⌘-click | §10.8 | — | the panel collapses (unless pinned) |
| Quiet | `⋯`, CLI | plugin kv `quietUntil` | «Выключить тишину» | «Тишина до 09:00» |
| Presenting | `⋯`, CLI | plugin kv `presenting` | toggle | «Режим показа: тексты скрыты» |

**Guards:**
- Before any resolve, `interactions.get` must show `status === "pending"`. Otherwise the result is `already_resolved` →
  «Запрос уже решён в bb», and the card closes. An expired request (`expiresAt`) → «Запрос истёк».
- Only `availableDecisions` are offered. A plugin rebuilds grants from the stored interaction, never from helper input.
- On an SDK failure the card stays open, with a coral line under the buttons: «Не получилось: {reason}».

### 5.5 Safety rules
- **A request is never lost.** It stays in the ears until answered. Outside clicks and timeouts only fold the alert.
- **Hover** never opens bb, never marks read and never takes focus.
- **Irreversible:**
  - approvals need an explicit `y` or a button (dangerous ones: a 600 ms hold);
  - stop needs ⌘. twice.
- **Reversible actions** have ⌘Z: mark read 8 s, archive 8 s.
- **Unsend windows:**
  - a **reply** can be unsent within **2 s**;
  - a one-press **answer** (digit or chip) within **1.5 s**;
  - the helper holds the intent with «Отправляется… ⌘Z — отменить»;
  - closing the panel does not cancel the send.
- **Nothing opens automatically.** No focus theft, no auto-expansion into an armed state.
- **Plan revision always resolves the plan** (deny + send), and the card says so. It does not promise the agent reads the
  note immediately: «Комментарий придёт агенту следующим сообщением».

---

## 6. Content model

### 6.1 Thread classification (per thread, in the plugin)
Inputs per thread row (sdk.md §3.1) [V]:
- `status`
- `runtime.displayStatus`
- `activity.{activeBackgroundAgentCount, activeBackgroundCommandCount, activePlanModeCount, activeWorkflowCount}`
- `queuedWork`
- `hasPendingInteraction`
- `lastReadAt`, `latestAttentionAt`, `statusChangedAt`
- `parentThreadId`, `archivedAt`, `visibility`, `providerId`, `projectId`

Plus plugin memory: `lastItemAt` (the last `item/started` or `item/completed` seen) and the failure flags `failedTurn`
and `retryQueued`.

| Thread state | Rule (first match wins) |
|---|---|
| `needs` | `hasPendingInteraction` (normalised requests exist) |
| `failed` | `displayStatus === "error"` or the last settle was `failed`; no retry queued; unread (`lastReadAt < latestAttentionAt` or null) |
| `queued` | `displayStatus ∈ {pending, provisioning, waiting-for-host}` |
| `stalled` | `displayStatus === "active"`, `now − lastItemAt ≥ stallMinutes`, and all `activity.*` = 0 |
| `running` | `displayStatus ∈ {active, starting, stopping}`, or idle with any `activity.* > 0`, or `queuedWork === "waiting"`, or (for a root) any running descendant |
| `done` | idle, settled (§10.4), unread |
| `idle` | everything else |

- **Unread** follows bb exactly: `lastReadAt === null || lastReadAt < latestAttentionAt` [V: d.ts].
- **Hidden threads** (workflow workers) never get rows. They count only through the root's `activity.*`, and in settle
  checks via `includeHidden:true`.

### 6.2 Families, ranking, lanes
- **A family** is a visible, non-archived root plus all visible non-archived descendants (`parentThreadId` chains; depth 2
  here, any depth supported). An orphan whose parent is archived or deleted becomes a root. A cross-project child stays in
  its parent's family and shows its own project.
- **Family state** is the most urgent member state, in this order: `needs` > `failed` > `stalled` > `running` > `queued` >
  `done` > `idle`, with these rules:
  - `failed` counts only if the **root** failed, or every child failed while the root is idle. A partial child failure
    shows in the ladder and the Итог instead.
  - `stalled` applies only if **every** running member is stalled.
  - `done` requires the root and all descendants settled (§10.4).
- **Rank order** (ears, peek and panel all use it):

  | Class | Order within the class |
  |---|---|
  | requests | oldest `createdAt` first |
  | failed families | newest failure first |
  | stalled | longest silence first |
  | running | newest family run start first, unaffected by item events |
  | queued | oldest first |
  | done | newest first |
  | idle | `updatedAt` descending |
- **Lanes** (panel toolbar):
  - «Ждут» = requests + failed families;
  - «В работе» = families with any live member (running, stalled or queued) that are not failed;
  - «Готово» = done families;
  - «Все» = the three together.

  «Спят» is not a lane; it is the collapsed section.
- **Dominant provider** = the most common `providerId` among live threads (Codex here). The provider badge is shown only
  for other providers.

### 6.3 Row anatomy

**Family row** (46 pt, panel):
```
[glyph 17]  ops  Перенести просроченные задачи Asana                         Claude     12:04
            ▪ Рабочий хаб · Asana: переносит „Счёт Kalinka“ на пт ↗          ◔ 71 %
```
For a family the second line ends with the ladder:
`▪ Alpina AI · Ждёт 3 дочерних    ▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▯▯▯▨  18/24 · 1 ждёт · 1 сбой`

| Field | Rule |
|---|---|
| Glyph | State glyph (§7.3). A running family with children uses the **family ring**, a 17 pt arc of done/total in white 62 % (Calm's ring, reduced to a compact glyph). |
| Category tag | `^([a-zа-яё]{2,12}):\s+` split from the title (the user's `thread-names` prefixes: ops, fix, feat, research…). 10.5 pt semibold, tertiary, lowercase. |
| Title | The rest, 13 pt semibold, one line with an ellipsis. Measured with real Cyrillic strings; the tooltip and cards show two lines. |
| Project | An 8 pt **rounded square** (radius 2) in a dusty project colour, plus the short name. Never a circle, never saturated. |
| «Сейчас» / status | `needs`: the question or the command (mono). `running`: the «Сейчас» line (§6.4). `stalled` / `queued`: the wait phrase (§6.5). `done`: the Итог line. `failed`: the reason. |
| Outbound ↗ | An amber `arrow.up.right` (9 pt) after a «Сейчас» line whose tool is an external send (§6.4). |
| Provider badge | Exceptions only: a 15 pt high outline chip «Claude», «Pi», «OpenCode», 10.5 pt. |
| Age | SF Mono 11, tabular. Running: time since the turn started (`m:ss` → «1 ч 12»), ticking at 1 Hz **only while the panel is visible**. `needs`: «ждёт 3 мин». `done`: «14 мин назад». |
| Context | A 10 pt ring plus «71 %», only at ≥ 70 %. Coral at ≥ 90 %. |
| Ladder + roll-up | Families only (§6.6). |
| Badges | At most two: «+1 в очереди», «фон: workflow». Pin glyph if pinned. |
| Selection | A white 7 % fill, radius 12. The key hint «↩» appears on the selected row only (keyboard-opened). |

**Needs row** (in «Ждут вас»; 46 pt, or 72 pt with chips):
- Line 1: kind glyph (amber) · tag · title · age «ждёт 3 мин».
- Line 2: the breadcrumb «из research: Judge eval harness ›» (children only), then the question or command in secondary.
- Line 3, or the right side:
  - question with ≤ 3 short options: chips `1 …` `2 …` `3 …`;
  - approval: «Отклонить» «Разрешить» (dangerous: «Открыть»);
  - plan: «Утвердить» «Открыть»;
  - form: «Открыть в bb».

  These answer on the first click, without focus. With the row selected, `y` / `n` / digits do the same.

**Failed row:** coral triangle · title · reason · «Повторить» «Открыть».

**Member row** (an expanded child, 40 pt): indented 22 pt with a 1 pt tree guide at white 15 %. Grandchildren indent a
further 14 pt. The row shows the state glyph, title and «Сейчас» or status, and the project square if it differs from the
root's.

### 6.4 «Сейчас» one-liners (deterministic, free)
- **Source:** the newest `item/started` without a matching `item/completed` (same `item.id`), read by
  `threads.events.list({threadId, order:"desc", limit:6, types:["item/started","item/completed"]})` [V: sdk.md §3.3; item
  fields in the `.d.ts`].
- **Contract:** the plugin sends a structured `NowLine {verb, arg?, service?, toolVerb?, outbound?, step?}`, and the
  helper localises it.
- **Update rate:** at most one change per 2 s per visible row, and a line stays at least 1.5 s.

| Item (`item.type`) | RU | EN |
|---|---|---|
| `commandExecution`, known commands | Запускает тесты · Собирает · Публикует ветку ↗ (`git push`) · Смотрит git-статус | Running tests · Building · Pushing branch ↗ · Checking git status |
| `commandExecution`, `bb <plugin> …` | as the matching service: `bb asana comment` → «Asana: комментирует ↗» | same |
| `commandExecution`, other | Выполняет `pnpm lint --fix` (mono, ≤ 40 characters) | Running `…` |
| `fileChange` | Правит `keys.ts` (+2 файла) | Editing `keys.ts` (+2 files) |
| `fileRead` | Читает `README.md` | Reading `README.md` |
| `search` | Ищет «timeout» | Searching "timeout" |
| `webSearch` / `webFetch` | Ищет в сети / Открывает `openrouter.ai` | Searching the web / Opening `openrouter.ai` |
| `toolCall` (MCP) | **{Сервис}: {глагол} {объект}**, e.g. «Asana: переносит „Счёт Kalinka“», «Slack: читает #ops-alerts», «Календарь: ищет окно» | {Service}: {verb} {object} |
| `delegation` | Поручает субагенту: {description} | Delegating: … |
| `backgroundTask` | Фоном: {description} | In background: … |
| `planSteps` | План · шаг 4/6 | Plan · step 4/6 |
| `reasoning` | Думает… (only after 1.5 s; never replaces a tool line younger than 3 s) | Thinking… |
| `agentMessage` | Пишет ответ | Writing the reply |
| `contextCompaction` | Сжимает контекст | Compacting context |
| `imageView` / `imageGeneration` | Смотрит изображение / Рисует изображение | Viewing an image / Generating an image |

**Notes on the sources:**
- **`planSteps`** has the shape `{steps:[{step, status?: active|completed|failed|pending}]}` [V: d.ts]. Step `i` is the
  number of completed steps, plus 1 if a step is active; `n` is `steps.length`. Whether Codex and Claude Code both emit it
  is [A] (hidden when absent).
- **`toolCall`** has the shape `{server?, tool, arguments?, status, presentation?}` [V: d.ts].
- **Service map** (MCP server id or prefix, case-insensitive):

  | Server id | Shown as |
  |---|---|
  | `asana` | Asana |
  | `slack` | Slack |
  | `google_calendar`, `gcal`, `calendar` | Календарь |
  | `gmail`, `mail` | Почта |
  | `google_drive`, `drive` | Диск |
  | `google_docs` | Документы |
  | `google_sheets` | Таблицы |
  | `fireflies` | Fireflies |
  | `notion` | Notion |
  | `aside`, `browser` | Браузер |
  | `n8n` | n8n |
  | `github` | GitHub |
  | `gitlab` | GitLab |
  | `linear` | Linear |
  | `figma` | Figma |

  Any other id is shown title-cased.
- **Verb map** (tool-name stem, matched on `snake_case` / `camelCase` parts):

  | Tool-name stem | RU | EN |
  |---|---|---|
  | `search`, `list`, `find`, `query` | ищет | searching |
  | `get`, `read`, `fetch`, `view` | читает | reading |
  | `create`, `add` | создаёт | creating |
  | `update`, `edit`, `set`, `patch` | обновляет | updating |
  | `move`, `reschedule` | переносит | moving |
  | `send`, `post`, `reply`, `chat_postMessage`, `publish`, `share`, `invite` | **отправляет ↗** | sending ↗ |
  | `comment` | **комментирует ↗** | commenting ↗ |
  | `delete`, `archive`, `remove` | удаляет | deleting |

  An unknown stem gives «{Сервис}: {tool}».
- **Object:** the first non-empty string argument among `name, title, subject, task_name, channel, channel_name, query, q,
  summary, text`, quoted «…» and cut to 36 characters on a word boundary.
- **Outbound ↗** (`outbound: true`): send, post, reply, comment, publish, share, invite, and `git push`. It is
  display-only in P0. It exists for the user's rule that nothing is sent without permission.

### 6.5 Waits and stalls (states that do not move)

| Condition | Phrase RU | EN |
|---|---|---|
| `displayStatus === "pending"` | В очереди: лимит параллельности [A: pending = the concurrency queue; verify with the concurrency-limit skill] | Queued: concurrency limit |
| `waiting-for-host` | Ждёт хост «{environmentHostId/name}» | Waiting for host "{name}" |
| `provisioning` | Готовит окружение | Preparing the environment |
| `starting` / `stopping` | Запускается… / Останавливается… | Starting… / Stopping… |
| idle, running descendants | Ждёт {n} дочерних (plural) | Waiting on {n} child threads |
| idle, `activeWorkflowCount > 0` | Workflow «{name}» (the name comes from `experimental_backgroundTasks.list`, `taskType:"local_workflow"`, for visible rows) | Workflow "{name}" |
| idle, `activeBackgroundCommandCount > 0` | Фоном: {description} | In background: {description} |
| queued messages | +{n} в очереди | +{n} queued |
| **stalled** | **Молчит {n} мин · последнее: {last NowLine}** | Silent {n} min · last: … |

- `stallMinutes` defaults to 8 (range 3–30).
- A thread with any `activity.*` > 0 is never stalled.
- When **every** running family is stalled, the right ear shows `hourglass` (R2).
- Stall detection needs no detail reads. It uses `lastItemAt` from the event metadata and a single 30 s server tick that
  runs only while ≥ 1 thread is running.

### 6.6 Families: ladder, roll-up, expansion, hoisting, announcements
- **Ladder** (P0). A linear micro-bar of one segment per child: segment 3 pt wide, 1 pt gap, 10 pt tall box; at most 24
  segments, so 96 pt at most.
  - Segments are coded by **shape and colour**:

    | Child state | Segment |
    |---|---|
    | done | mint, full height (10) |
    | live | white 62 %, lower half (5) |
    | needs | amber, full height plus a 2 pt notch above |
    | failed | coral, full height, diagonal hatch |
    | queued / idle | white 20 %, 2 pt stub |
  - **Sorted** done → live → queued → needs → failed, so the bar reads as progress and the exceptions sit at the end.
  - With more than 24 children, the segments become five proportional groups in the same order.
- **Roll-up text:** «18/24 · 1 ждёт · 1 сбой». Zero parts are omitted. «· 3 в работе» appears only when space allows.
  Plurals follow §8.
- **Expansion** (`l` / `→` or the chevron):
  - members that are not done come first: needs, failed, stalled/live, queued. At most **3**, as 40 pt member rows.
  - Grandchildren are indented a further 14 pt. Depth is unlimited in the model; the UI indents at most 2 levels.
  - A closing line «ещё 21: 18 готово, 1 в работе, 2 в очереди» expands everything into an inner scroll (max 240 pt).
- **Hoisting:**
  - a pending request at any depth becomes its own row in «Ждут вас», with the breadcrumb «из {root title} › {child}»;
  - the family row shows the amber segment and «1 ждёт ↑»;
  - `↩` on the family row opens that child's card directly;
  - answering clears both.
- **Announcements** (server-side, §10.4):
  - **Completion:** one toast and at most one «Готово» cue per family, only when the root **and** all descendants have
    settled. When unknown, stay silent. Text: «Готово: 24/24 · 2 с ошибкой» plus the Итог.
  - **Child failure:** a coral segment only; no sound, no alert. If **every** child failed and the root is idle: one
    failure alert and one «Сбой» cue.
  - **Child request:** nod, alert and «Тук-тук», because it blocks work. At most one nod per family every 2 min.
  - The setting `children` (§9) can narrow this further.

### 6.7 Cards

**Question** (P0; 600 wide):
- **Prompt:** 15 pt semibold, line height 21, up to 4 lines, then it scrolls.
- **Options:** 46 pt rows, radius 12, white 5.5 % fill. Each has a 20 pt keycap (1–9), a 13 pt medium label and an
  11 pt secondary description.
  - A focused option gets white 10 % and a 1 pt inner rim at white 16 %.
  - In multi-select, selected options get a check glyph and amber 14 % fill.
- **Free text:** «✎ Свой ответ…» `r`, only if `allowFreeText`. The field is 34 pt with a rim.
- **Multi-question:** dots in the header («Вопрос 2 из 3»). `↩` moves to the next question, and the last step is
  «Ответить на всё ↩». `required` questions block submission with «Нужен ответ».
- **Footer:** «n Позже» on the left; «o Открыть в bb» on the right.
- **Codex:** the `provider-codex` plugin's `async-question` renderer supplies required single-choice questions with
  optional suggestions and a free-text alternative. Only complete, supported forms use this card and the same alert
  rules as ordinary questions. Recheck the renderer, questions and options on the stored interaction before answering.
- **Generic fallback:** other plugin-defined `kind:"plugin"` or provider `<ns>/<name>` requests (including MCP forms) show the
  generic card in P0.

**Approval** (P0; the diff viewer is P1):
- **Heading by subject:**
  - `command` → «Хочет выполнить команду»;
  - `file_change` → «Хочет изменить файлы ({n})»;
  - `permission_grant` → «Просит доступ»;
  - `tool_use` → «Хочет вызвать {Service} · {tool}» (from `presentation.label/title/detail`).
- **Body by subject:**
  - `command`: a mono block (SF Mono 12, wrapping up to 6 lines, then scrolling), then cwd in tertiary, the `actions[]`
    summary («читает 3 файла») and the `reason`.
  - `file_change`: a file list with «+12 −3» per file. The counts come from the matching timeline item
    (`events.list(types:["item/started","item/completed"], limit 20)`, `item.id === subject.itemId`) [V: sdk.md §4.3]. Then
    «Открыть в bb, чтобы увидеть дифф». P1 adds a unified diff of up to 400 lines.
  - `permission_grant`: rows such as «Чтение: ~/Documents/…», «Запись: …», «Сеть: включить».
- **Buttons:** exactly `availableDecisions`: **Отклонить** `n` · **На сессию** `⇧Y` · **Разрешить** `y`. There is also
  «Отклонить с причиной» `⇧N`.
- **Dangerous:**
  - **Rules.** Command regexes:
    - `rm -[rf]{2}` in either order
    - `sudo`
    - `git push … --force|-f|--force-with-lease`
    - `git reset --hard`
    - `DROP TABLE|DATABASE`
    - `mkfs`
    - `dd if=`
    - `chmod -R 777`
    - `curl … | sh|bash`

    Also any tool or command classified as **outbound** (§6.4).
  - **Effect:**
    - a coral rim at 45 %;
    - the label «Необратимое действие: {reason}» (reasons: удаление файлов · права администратора · принудительный
      push · сброс ветки · удаление данных · внешняя отправка);
    - **Разрешить needs a 600 ms hold**;
    - the alert offers no inline Allow.

**Plan** (P0; 640 wide):
- **Body:** a Markdown subset (headings, lists, code fences, inline code; links inert), at most 32 KB, in a scroll area of
  up to 380 pt. A «7 шагов» chip and the plan file path in tertiary.
- **Buttons:** **Утвердить план** `y` · **Доработать…** `⇧N` (field) · **Продолжить планирование** `n`.
- **Note** under the field: «План будет отклонён, а комментарий придёт агенту следующим сообщением.»

**Failure** (P0):
- **Body:** «Ход прервался», then the message (SF Mono 11, up to 4 lines).
- **Buttons:** **Повторить** `y` · **Открыть** `o` · **Прочитано** `e`.
- **Rate-limit variant:** taken from `turn.failed.rateLimits` or the error text. It shows «Лимит Codex — сброс в 19:10» with
  **Повторить после сброса** (`retry` with `sendAt`). No «Сбой» cue for rate limits.

**Result** (Space or `↩` on a done row, or a click on the toast; P0):
- **Body:**
  - «Готово за 41 мин»;
  - the Итог line (bold);
  - the first ~10 lines of `lastAssistantText` as plain text (Markdown stripped, links inert);
  - the facts row;
  - the family roll-up;
  - «В ответе есть вопрос» when flagged.
- **Buttons:** **Ответить** `r` · **Открыть** `o` · **Прочитано** `e` · **В архив** `⇧E`.

**Live detail** (P1): «Сейчас», the last 4 steps, background tasks with stop, queue, context %.

**Generic:** the title, «Этот запрос нужно открыть в bb», and **Открыть в bb** `o`.

### 6.8 Итог (result line) and facts
- **Source:** `lastAssistantText` from `thread.idle` or `experimental_thread.settled{completed}`. Fallback:
  `threads.output({threadId})` (3 KB, 2 ms) [V].
- **Extraction:**
  1. Take the first paragraph that starts with `Итог|Итого|Результат|Готово|Summary|Result|Done`. A bold or heading form
     is allowed.
  2. Otherwise, take the first sentence of the last paragraph.
  3. Strip Markdown, collapse whitespace, cut to ≤ 160 characters on a word boundary, and append «…» if cut.
- **Facts:**
  - the duration (from the root's turn start to the settle);
  - for a family: «24/24 (2 ✕)»;
  - the first PR/MR link in the text (`github.com/…/pull/N`, `gitlab…/merge_requests/N`) as «PR #N» / «MR !N»;
  - the files count, if the turn diff is cheap to get (P1).
- **«В ответе есть вопрос»:** set if the last paragraph ends with «?», or a heading or list is titled
  `Нужно от вас|Вопрос(ы)|Questions|Next steps|Нужно решение`.
- **No AI in P0.** Optional bb-cloud one-liners are P2, after an explicit cost approval.

### 6.9 Usage meters and the fuel line (only what is really supplied)
- **Source** [V: `bb plugin rpc inspect provider-usage-local getUsage`]:
  ```ts
  bb.sdk.plugins.callRpc({ pluginId: "provider-usage-local", method: "getUsage",
    input: { force: false, machineIds: null, providerIds: [], maxAgeMs: 600000 }, outputSchema })
  // → machines[].providers[]: { providerId, displayName, usage: null
  //    | { status:"ok", planLabel, windows:[{ label, usedPercent, resetsAt: string|null, cost|null }], observedAt }
  //    | { status:"not_installed"|"unauthenticated"|"expired" } | { status:"error", message } }
  ```
  Percentages are **consumed**. Codex shows remaining as 100 − used in its own UI.
- **Polling:**
  - every 5 min while the panel is open or any window is ≥ 80 %;
  - otherwise every 15 min;
  - also on `turn.failed` with `rateLimits`;
  - **never `force:true`**.
- **Missing plugin:** if the plugin or RPC is missing, or returns an error, meters are hidden and nothing else changes.
- **Display:**
  - **Panel footer:** the two highest windows, always as **% used** with the reset, e.g.
    «Codex · неделя 58 % · сброс 17 дек.».
    - Labels map: `Weekly limit` → «неделя»; `5-hour`/`5h` → «5 ч»; `Weekly · {model}` → «неделя · {model}». Unknown
      labels pass through.
    - Bars: 38×4 pt; white 62 % below 85, amber ≥ 85, coral ≥ 95.
  - **Fuel line:** under the right ear (§4.2), at ≥ 85 % (amber) or ≥ 95 % (coral). It adds no width.
  - **Peek footer:** while the fuel line is lit.
- **Sound:** never. P1 adds a burn-rate forecast («≈ лимит в 16:40») from kv samples.

### 6.10 Hygiene
- **P0:** the «Спят» line of the panel shows «315 живых · 41 без движения 14+ дн» on its right side, computed from the
  in-memory sweep.
  - live = non-archived visible threads;
  - stale = `updatedAt` older than 14 days and not running.
- **P1:** «Убрать…» opens a confirm card «Архивировать 41? Можно вернуть» and runs a bulk archive with an 8 s ⌘Z. The
  «Спят» line and the confirm card are the only places it appears; it never interrupts.

### 6.11 Search
- **P0:** `/` opens a field in the toolbar. It filters the panel's families and requests locally by title, tag, project
  and «Сейчас». `↑↓` move, `↩` opens the card, `Esc` clears.
- **P1:**
  - an intent `search` matches the plugin's in-memory index of all ~315 live threads instantly;
  - tokens `@проект`, `is:ждут|работают|готово`, `>2ч`;
  - project chips;
  - `⌘↩` «Искать в bb» runs `threads.search({query})` [V: `ThreadSearchArgs {query, limitPerGroup?}`].

---

## 7. Visual system

### 7.1 Surfaces: Чёрный (default) and Стекло (Liquid Glass, P1)

| Token | Чёрный | Стекло (macOS 26, `look = glass`) |
|---|---|---|
| `surface.attached` (ears, neck, top band of panel) | `#000000` opaque | `#000000` opaque. **The notch is never glass.** |
| `surface.panelBody` (below the band) | `#000000` | top `M + 10` stays `#000`; below, a 24 pt fade into `.glassEffect(.regular.tint(.black.opacity(0.62)))` |
| `surface.detached` (capsule, detached cards, future voice bubble) | `#0B0B0E` at 96 % plus a key line | `.glassEffect(.regular.tint(.black.opacity(0.35)), in: shape)` inside one `GlassEffectContainer` |
| `fill.row` / `fill.control` / `fill.option` | white 7 % / 10 % / 5.5 % | white 10 % / 14 % / 8 % |
| `rim` | white 9 % | white 18 %, plus a top highlight at white 14 % |
| `separator` | white 8 % | white 12 % |
| `text.primary` / `.secondary` / `.tertiary` | white 96 % / 62 % / 46 % | white 96 % / 72 % / 56 % |
| Shadow | `0 22 56 black 70 %` | `0 18 44 black 50 %` |

**Glass rules:**
- Reduce Transparency forces the Чёрный tokens.
- No continuous animation ever runs on glass.
- Glass never samples glass.
- Text contrast on glass is checked over a **white** wallpaper (the worst case) and must stay ≥ 4.5:1. If not, raise the
  tint to 0.72.

### 7.2 Colour tokens (contrast on #000, WCAG 2.x)

| Token | Value | Use | Contrast |
|---|---|---|---|
| `text.primary` | white 96 % (#F5F5F5) | titles | 19.3 : 1 |
| `text.secondary` | white 62 % (#9E9E9E) | meta, «Сейчас», status | 7.8 : 1 |
| `text.tertiary` | white 46 % (#757575) | ages, tags, hints, section headers | **4.6 : 1** (≥ 4.5) |
| `state.you` **Янтарь** | `#FFB547` | needs you: glyph, count, segment, ↗ outbound | 12.0 : 1 |
| `state.fail` **Коралл** | `#FF6B5E` | turn died, failed segment, dangerous rim | 7.5 : 1 |
| `state.done` **Мята** | `#5CE0A8` | done and unread | 12.7 : 1 |
| `state.work` | white 62 % | running, stalled, ring (no hue) | 7.8 : 1 |
| `button.primary` | `#F5F5F7` with black text | Разрешить, Утвердить, Ответить на всё | — |
| `button.secondary` | white 10 % with primary text | everything else | — |
| Project marks (rounded squares) | dusty: `#8FA3D9` `#B39DDB` `#8CB4C9` `#D4A5B8` `#C9B99A` `#A7BFA0` `#9FB0C4` `#C4A3A3` | assigned by a stable hash of `projectId`; override in P1 | — |

- State colours are vivid; project marks are dusty and **square**. A project mark is never read as a state.
- No other hues exist: no per-kind colour, no colour for running or stalled work.

### 7.3 State encoding (never colour alone)

| State | Colour | SF Symbol | Shape cue | Motion | Sound |
|---|---|---|---|---|---|
| Вопрос | amber | `questionmark.circle.fill` | filled circle | nod once | Тук-тук |
| План | amber | `checklist` | lines | nod once | Тук-тук |
| Разрешение | amber | `hand.raised.fill` | hand | nod once | Тук-тук |
| Форма / запрос | amber | `rectangle.and.pencil.and.ellipsis` | form | nod once | Тук-тук |
| Сбой (root) | coral | `exclamationmark.triangle.fill` | triangle | nod once, coral glint | Сбой |
| Готово, не прочитано | mint | `checkmark.circle.fill` | circle + tick | toast, fold into the ear | Готово (batched) |
| В работе | white 62 % | custom **ring** (fallback `circle.dashed`) | open ring, static arc | none | — |
| Молчит | white 62 % | `hourglass` | hourglass | none | — |
| В очереди | white 46 % | `clock` | clock | none | — |
| Спит / прочитано | white 46 % | `circle` | hollow circle | none | — |
| Тишина | white 46 % | `moon.fill` | crescent | none | — |
| Нет связи | white 46 % | `wifi.exclamationmark` + dashed rim | dashes | none | — |
| Лимит | amber / coral | fuel line; `gauge.with.dots.needle.67percent` in the footer | bar | none | — |
| Внешняя отправка | amber | `arrow.up.right` | arrow | none | — |
| Опасно | coral | `exclamationmark.triangle.fill` + coral rim | rim | hold ring | — |

### 7.4 Typography (SF Pro / SF Pro Rounded / SF Mono, fixed sizes; minimum 10.5 pt)

| Element | Font | Size / weight / line | Notes |
|---|---|---|---|
| Ear count | SF Pro Rounded | 12.5 semibold | `monospacedDigit`, numeric transition |
| Band labels | SF Pro Text | 12 semibold | «? 2 ждут вас» |
| Row title | SF Pro Text | 13 semibold / 16 | one line in rows, two in cards |
| Member row title | SF Pro Text | 12.5 semibold | |
| Meta, «Сейчас», status | SF Pro Text | 11 regular / 14 | secondary |
| Category tag | SF Pro Text | 10.5 semibold, +0.3 tracking | tertiary, lowercase |
| Section header | SF Pro Text | 11 semibold | tertiary, **sentence case**; no uppercase Cyrillic anywhere |
| Lane pill | SF Pro Text | 11.5 medium | |
| Card prompt | SF Pro Display | 15 semibold / 21 | ≤ 4 lines |
| Option label / description | SF Pro Text | 13 medium / 11 regular | |
| Buttons | SF Pro Text | 12.5 semibold | |
| Итог line | SF Pro Text | 12.5 regular / 17 | primary |
| Commands, paths, ages, % | SF Mono | 11–12 medium | tabular |
| Keycaps | SF Pro Text | 10.5 semibold | 18 pt cap, radius 5, white 10 % |
| Meters | SF Pro Text | 11 regular, digits SF Mono 11 | never below 11 |

**Russian typography:**
- «ёлочки» quotes;
- a non-breaking space before units («3 мин», «62 %»);
- a decimal comma;
- the en dash with spaces;
- CLDR plurals (§8).

Titles are measured with real Cyrillic strings, which run about 12 % wider than Latin.

### 7.5 Spacing and radii (concentric)

| Surface | Outer radius | Inner elements | Insets |
|---|---|---|---|
| Panel / card | r 24 | rows and options 12 (inset 12), buttons 10, code boxes 8, keycaps 5 | 18 horizontal; first content 8 pt below the band |
| Neck surfaces | body r 20 | buttons and chips 10, command box 8 | 16 horizontal; 10 pt below the flare |
| Capsule | 13 | — | 8 |
| Detached cards | 18 | rows 10 | 14 |

- Vertical rhythm is 4 pt.
- Row gap 2 pt, section gap 10 pt.
- Ear content: 4 pt from the notch edge, glyph–count gap 2 pt.

### 7.6 Iconography
- **States:** see §7.3.
- **Actions:**

  | Action | Symbol |
  |---|---|
  | open in bb | `arrow.up.forward.square` |
  | reply | `arrowshape.turn.up.left` |
  | steer | `arrow.turn.down.right` |
  | stop | `stop.circle` |
  | retry | `arrow.clockwise` |
  | mark read | `checkmark` |
  | archive | `archivebox` |
  | undo | `arrow.uturn.backward` |
  | search | `magnifyingglass` |
  | menu | `ellipsis` |
  | family | `chevron.right` / `chevron.down` |
  | keep open | `pin` |
  | presenting | `eye.slash` |
  | mute | `speaker.slash` |
  | question in reply | `questionmark.bubble` |
- **Custom glyphs** (original):
  - the **ring**: an 11–17 pt circle, stroke 1.6 at white 30 %, with an arc at white 62 % for done/total;
  - the **ladder** (§6.6);
  - the **mark** (§1.3).
- **Reserved for voice:** `mic.fill`, `waveform`, and the mark's *listening* frame.

### 7.7 Motion
- See the transition table in §4.16.
- Global rules:
  - nothing loops;
  - nothing animates while dormant or compact except Кивок;
  - timers tick only on visible panel rows (ages, 1 Hz).
- Rendering pauses when the screen is locked, the stage is hidden, or the window is occluded (`occlusionState`). Effects
  are reduced under Low Power Mode: no stagger, no shadow blur animation.

### 7.8 Sound
There are three cues, synthesised once at helper launch into PCM buffers. They are original; no assets are licensed.
- **Engine:**
  - one `AudioService` owns one `AVAudioEngine` with one `AVAudioPlayerNode`;
  - the engine **starts only to play** and stops after 2 s idle, so the audio device can sleep;
  - **the input node is never touched in P0**, because accessing it can create the microphone path.

| Cue | When | Design | Default level |
|---|---|---|---|
| **«Тук-тук»** | a new needs-you request (root or hoisted); the digest if needs > 0 | two soft wooden knocks, 110 ms apart. Each: a 180 Hz body (sine, 6 ms attack, 90 ms exponential decay), a 2.4 kHz click partial at −20 dB for 8 ms, low-passed at 4 kHz | volume 25 %, perceptual curve `v²` |
| **«Готово»** | root or family completion (batched within 20 s → one cue) | one soft mallet bell, C6 (1047 Hz), with a 2.76× partial at −24 dB; 5 ms attack, 450 ms decay | 0.8 × volume |
| **«Сбой»** | a root turn died, no retry queued, not a rate limit; or every child of a family failed | two muted triangle notes A3 → F3 (220 → 175 Hz), 140 ms each, low-passed at 1.5 kHz | volume |

- **Never chime for:** running work; child completions; child failures (unless all failed); tool errors; rate-limit
  failures; retries.
- **Silenced when:**
  - Тишина;
  - presenting;
  - away (locked or asleep): at most one cue at the digest;
  - fullscreen show mode (P1);
  - the `sound` setting is off.
- **When bb is frontmost:** completions are silent. A request still knocks, unless the thread is read within the 1.2 s
  gate.
- **Rate limits:**
  - ≥ 4 s between any two cues;
  - ≥ 60 s for the same family and cue;
  - excess cues are dropped, not queued.
- **Haptic** (P1): an `.alignment` tick on click-open, on Force Touch trackpads only.

### 7.9 Accessibility
- **VoiceOver:**
  - ears: «Домовой: 2 запроса ждут ответа; в работе 3 треда»;
  - rows: title, project, state, age, with actions as custom actions;
  - cards: the prompt, then the options in order.
- **Reduce Motion:** see §4.16.
- **Reduce Transparency:** black.
- **Increase Contrast:**
  - rim at white 30 %;
  - secondary text at white 75 %, tertiary at white 60 %;
  - the ladder gets 1 pt outlines.
- **Colour:** no state is told by colour alone (§7.3). Ladder segments differ in height and hatch.
- **Keyboard:** every action is reachable from the keyboard (§5.3).
- **P1:** «Крупный текст» (+2 pt everywhere).

---

## 8. Copy (RU default · EN)

**Register:**
- impersonal labels where possible, otherwise «вы», as in Apple's Russian macOS;
- infinitives on buttons;
- sentence case;
- no exclamation marks.

**Plurals:** ICU `{n, plural, one{…} few{…} many{…} other{…}}` with CLDR Russian rules:
- one: n%10=1 and n%100≠11;
- few: n%10∈2..4 and n%100∉12..14;
- many: n%10=0, or n%10∈5..9, or n%100∈11..14;
- other: fractions.

Tests cover 0, 1, 2, 5, 11, 12, 21, 22, 25, 111. Durations use «мин», «ч», «дн», so they need no plurals.

| Key | RU | EN |
|---|---|---|
| `app.name` | Домовой | Domovoy |
| `app.tagline` | Домовой живёт в чёлке | Domovoy lives in the notch |
| **Ears / a11y** | | |
| `a11y.ears.needs` | Домовой: {n, plural, one{# запрос ждёт ответа} few{# запроса ждут ответа} many{# запросов ждут ответа} other{# запроса ждут ответа}} | Domovoy: {n, plural, one{# request waiting} other{# requests waiting}} |
| `a11y.ears.failed` | {n, plural, one{# сбой} few{# сбоя} many{# сбоев} other{# сбоя}} | {n} failed |
| `a11y.ears.done` | Готово, не прочитано: {n} | Done, unread: {n} |
| `a11y.ears.work` | в работе {n, plural, one{# тред} few{# треда} many{# тредов} other{# треда}} | {n, plural, one{# thread} other{# threads}} working |
| `a11y.ears.stalled` | все работающие молчат | all running threads are silent |
| `a11y.ears.quiet` | тишина до {time} | quiet until {time} |
| `a11y.ears.fuel` | лимит {provider} почти исчерпан | {provider} limit nearly used |
| **Band** | | |
| `band.needs` | {n, plural, one{# ждёт вас} other{# ждут вас}} | {n} waiting for you |
| `band.failed` | {n, plural, one{# сбой} few{# сбоя} other{# сбоев}} | {n} failed |
| `band.done` | {n} готово | {n} done |
| `band.calm` | Всё спокойно | All calm |
| `band.working` | {n} в работе | {n} working |
| `band.stalled` | все молчат | all silent |
| **Lanes / sections** | | |
| `lane.all` / `.needs` / `.working` / `.done` | Все / Ждут / В работе / Готово | All / Waiting / Working / Done |
| `section.needs` / `.working` / `.done` / `.idle` | Ждут вас / В работе / Готово / Спят | Waiting for you / Working / Done / Idle |
| `section.idle.line` | Спят: {n, plural, one{# тред} few{# треда} many{# тредов} other{# треда}} · показать | Idle: {n} threads · show |
| `section.done.markAll` | Отметить все | Mark all read |
| `search.placeholder` | Поиск по тредам | Search threads |
| `search.inBb` | Искать в bb | Search in bb |
| `search.empty` | Ничего не нашлось | Nothing found |
| `empty.needs` / `.working` / `.done` | Ничего не ждёт вас / Никто не работает / Всё прочитано | Nothing needs you / Nothing is running / All caught up |
| `list.more` | Показать все в bb | Show all in bb |
| **Rows** | | |
| `row.waiting` | ждёт {t} | waiting {t} |
| `row.ago` | {t} назад | {t} ago |
| `row.from` | из {root} | from {root} |
| `row.waitsUp` | {n} ждёт ↑ | {n} waiting ↑ |
| `rollup` | {done}/{total} | {done}/{total} |
| `rollup.needs` | {n} ждёт | {n} waiting |
| `rollup.failed` | {n, plural, one{# сбой} few{# сбоя} other{# сбоев}} | {n} failed |
| `rollup.live` | {n} в работе | {n} working |
| `rollup.more` | ещё {n}: {done} готово, {live} в работе, {queued} в очереди, {failed} сбой (zero parts omitted) | {n} more: {done} done, {live} working, {queued} queued, {failed} failed |
| `row.queued` | +{n} в очереди | +{n} queued |
| `row.bg` | фон: {what} | background: {what} |
| `row.context` | контекст {p} % | context {p}% |
| `row.redacted` | Тред · {tag} | Thread · {tag} |
| `row.hidden` | Скрыто | Hidden |
| `time.now` / `.min` / `.hm` / `.d` | сейчас / {n} мин / {h} ч {m} мин / {n} дн | now / {n} min / {h} h {m} min / {n} d |
| **«Сейчас»** | | |
| `now.test` / `.build` / `.push` / `.git` | Запускает тесты / Собирает / Публикует ветку / Смотрит git-статус | Running tests / Building / Pushing branch / Checking git status |
| `now.run` | Выполняет {cmd} | Running {cmd} |
| `now.edit` | Правит {file}{more, select, 0{} other{ (+{more, plural, one{# файл} few{# файла} many{# файлов} other{# файла}})}} | Editing {file}{more, select, 0{} other{ (+{more} files)}} |
| `now.read` / `.search` | Читает {file} / Ищет «{q}» | Reading {file} / Searching "{q}" |
| `now.web` / `.fetch` | Ищет в сети / Открывает {host} | Searching the web / Opening {host} |
| `now.tool` | {service}: {verb} {object} | {service}: {verb} {object} |
| `now.tool.unknown` | {service}: {tool} | {service}: {tool} |
| `verb.search` / `.read` / `.create` / `.update` / `.move` / `.send` / `.comment` / `.delete` | ищет / читает / создаёт / обновляет / переносит / отправляет / комментирует / удаляет | searching / reading / creating / updating / moving / sending / commenting / deleting |
| `now.delegate` | Поручает субагенту: {d} | Delegating: {d} |
| `now.bg` | Фоном: {d} | In background: {d} |
| `now.plan` | План · шаг {i}/{n} | Plan · step {i}/{n} |
| `now.think` / `.write` / `.compact` | Думает… / Пишет ответ / Сжимает контекст | Thinking… / Writing the reply / Compacting context |
| `now.image` / `.imageGen` | Смотрит изображение / Рисует изображение | Viewing an image / Generating an image |
| `wait.children` | Ждёт {n, plural, one{# дочерний} few{# дочерних} many{# дочерних} other{# дочернего}} | Waiting on {n, plural, one{# child} other{# children}} |
| `wait.workflow` | Workflow «{name}» | Workflow "{name}" |
| `wait.limit` | В очереди: лимит параллельности | Queued: concurrency limit |
| `wait.host` | Ждёт хост «{name}» | Waiting for host "{name}" |
| `wait.provisioning` | Готовит окружение | Preparing the environment |
| `wait.starting` / `.stopping` | Запускается… / Останавливается… | Starting… / Stopping… |
| `wait.silent` | Молчит {n} мин · последнее: {last} | Silent {n} min · last: {last} |
| **Alert** | | |
| `kind.question` / `.approval` / `.plan` / `.form` / `.failed` / `.done` | Вопрос / Разрешение / План / Запрос / Сбой / Готово | Question / Permission / Plan / Request / Failed / Done |
| `alert.answerKey` | Ответить · ⌃⌥K | Answer · ⌃⌥K |
| `alert.openToAllow` | Открыть, чтобы разрешить | Open to allow |
| `alert.planReady` | План готов: {n, plural, one{# шаг} few{# шага} many{# шагов} other{# шага}} | Plan ready: {n, plural, one{# step} other{# steps}} |
| `alert.failed` | Ход прервался: {reason} | The turn failed: {reason} |
| `pager` | {i} из {n} | {i} of {n} |
| **Cards** | | |
| `card.questionOf` | Вопрос {i} из {n} | Question {i} of {n} |
| `card.ownAnswer` | Свой ответ… | Your own answer… |
| `card.submitAll` | Ответить на всё | Submit all |
| `card.next` | Далее | Next |
| `card.later` | Позже | Later |
| `card.required` | Нужен ответ | An answer is required |
| `card.cmd` | Хочет выполнить команду | Wants to run a command |
| `card.files` | Хочет изменить {n, plural, one{# файл} few{# файла} many{# файлов} other{# файла}} | Wants to change {n, plural, one{# file} other{# files}} |
| `card.filesOpenForDiff` | Открыть в bb, чтобы увидеть дифф | Open in bb to see the diff |
| `card.grant` | Просит доступ | Requests access |
| `card.grant.read` / `.write` / `.net` | Чтение: {path} / Запись: {path} / Сеть: включить | Read: {path} / Write: {path} / Network: enable |
| `card.tool` | Хочет вызвать {service} · {tool} | Wants to call {service} · {tool} |
| `card.actions.read` | читает {n, plural, one{# файл} few{# файла} many{# файлов} other{# файла}} | reads {n} file(s) |
| `btn.allow` / `.session` / `.deny` / `.denyReason` | Разрешить / На сессию / Отклонить / Отклонить с причиной | Allow / For this session / Deny / Deny with a reason |
| `card.danger` | Необратимое действие: {reason} | Irreversible: {reason} |
| `card.hold` | Удерживайте y | Hold y |
| `danger.rm` / `.sudo` / `.forcePush` / `.reset` / `.drop` / `.send` | удаление файлов / права администратора / принудительный push / сброс ветки / удаление данных / внешняя отправка | deleting files / admin rights / force push / branch reset / deleting data / external send |
| `card.denyNote` | Агент получит отказ, а причина придёт следующим сообщением. | The agent gets the denial; your reason follows as the next message. |
| `card.plan` / `card.planSteps` | План / {n, plural, one{# шаг} few{# шага} many{# шагов} other{# шага}} | Plan / {n, plural, one{# step} other{# steps}} |
| `btn.approvePlan` / `.revise` / `.keepPlanning` | Утвердить план / Доработать… / Продолжить планирование | Approve plan / Revise… / Keep planning |
| `card.reviseNote` | План будет отклонён, а комментарий придёт агенту следующим сообщением. | The plan will be declined; your comment follows as the next message. |
| `card.failed` | Ход прервался | The turn failed |
| `card.limit` | Лимит {provider} — сброс в {time} | {provider} limit — resets at {time} |
| `btn.retry` / `.retryAfter` | Повторить / Повторить после сброса | Retry / Retry after reset |
| `card.doneIn` | Готово за {t} | Finished in {t} |
| `card.familyDone` | Готово: {done}/{total}{failed, select, 0{} other{ · {failed} с ошибкой}} | Done: {done}/{total}{failed, select, 0{} other{ · {failed} with errors}} |
| `card.hasQuestion` | В ответе есть вопрос | The reply contains a question |
| `btn.reply` / `.open` / `.markRead` / `.archive` | Ответить / Открыть в bb / Прочитано / В архив | Reply / Open in bb / Mark read / Archive |
| `card.generic` | Этот запрос нужно открыть в bb | Answer this request in bb |
| `card.back` | Все | All |
| `card.model` | {provider} · {model} | {provider} · {model} |
| **Reply field** | | |
| `reply.placeholder` | Ответить агенту… | Reply to the agent… |
| `reply.placeholderSteer` | Подсказать на ходу… | Steer while it works… |
| `reply.hintIdle` | ↩ отправить · ⇧↩ новая строка · esc отмена | ↩ send · ⇧↩ new line · esc cancel |
| `reply.hintActive` | ↩ в очередь · ⌘↩ направить сейчас · esc отмена | ↩ queue · ⌘↩ steer now · esc cancel |
| `reply.reason` | Причина для агента… | Reason for the agent… |
| **Toast / digest** | | |
| `toast.done` / `.batch` | Готово / Готово: {n} | Done / {n} done |
| `toast.in` | за {t} | in {t} |
| `toast.open` / `.read` | Открыть / Прочитано | Open / Mark read |
| `digest.title` | Пока вас не было · {t} | While you were away · {t} |
| `digest.needs` / `.done` / `.failed` | {n} ждут / {n} готово / {n} сбой | {n} waiting / {n} done / {n} failed |
| `digest.cta` | ⌃⌥K — разобрать | ⌃⌥K to triage |
| **Flashes / undo** | | |
| `ok.allowed` / `.session` / `.denied` / `.deniedReason` | Разрешено / Разрешено на сессию / Отклонено / Отклонено, причина отправлена | Allowed / Allowed for session / Denied / Denied, reason sent |
| `ok.answered` / `.planApproved` / `.planRevised` / `.keepPlanning` | Ответ отправлен / План утверждён / План отклонён, комментарий отправлен / Продолжить планирование | Answer sent / Plan approved / Plan declined, comment sent / Keep planning |
| `ok.sent` / `.queued` / `.steered` | Отправлено / В очереди / Направлено | Sent / Queued / Steered |
| `ok.stopped` / `.retrying` / `.retryAt` | Остановлено / Повтор запущен / Повтор в {time} | Stopped / Retrying / Retry at {time} |
| `ok.read` | Прочитано · ⌘Z — отменить | Marked read · ⌘Z to undo |
| `ok.archived` | В архиве ({n}) · ⌘Z — отменить | Archived ({n}) · ⌘Z to undo |
| `ok.restored` | Возвращено | Restored |
| `ok.sending` | Отправляется… ⌘Z — отменить | Sending… ⌘Z to undo |
| `ok.cancelled` | Отменено | Cancelled |
| `confirm.stop` | Остановить? Нажмите ⌘. ещё раз | Stop? Press ⌘. again |
| `confirm.stopFamily` | Остановить {n} в работе? Нажмите ⌘. ещё раз | Stop {n} running? Press ⌘. again |
| `confirm.archive` | В архив вместе с {n, plural, one{# дочерним} other{# дочерними}}? | Archive with {n, plural, one{# child} other{# children}}? |
| **Errors** | | |
| `err.generic` | Не получилось: {reason} | Couldn't: {reason} |
| `err.resolved` | Запрос уже решён в bb | Already answered in bb |
| `err.expired` | Запрос истёк | The request expired |
| `err.offline` | Нет связи с bb — действие не выполнено | No connection to bb — nothing was done |
| `err.hotkeyTaken` | Сочетание {chord} занято — выберите другое в настройках | {chord} is taken — pick another in Settings |
| `err.hotkeyReserved` | {chord} переключает раскладку — выберите другое | {chord} switches the input source — pick another |
| **Quiet / presenting / connection** | | |
| `menu.quiet` / `quiet.hour` / `quiet.morning` / `quiet.off` | Тишина / На 1 час / До утра / Выключить тишину | Quiet / For 1 hour / Until morning / Turn quiet off |
| `quiet.until` | Тишина до {time} | Quiet until {time} |
| `menu.present` / `present.on` / `present.off` | Режим показа / Режим показа: тексты скрыты / Выйти из режима показа | Presenting mode / Presenting: text hidden / Leave presenting mode |
| `menu.pin` / `.rebuild` / `.log` / `.openBb` | Не закрывать / Пересобрать помощник / Журнал / Открыть bb | Keep open / Rebuild helper / Log / Open bb |
| `conn.stale` | Нет связи с bb — данные от {time} | No connection to bb — data as of {time} |
| `conn.reconnecting` | Переподключение… | Reconnecting… |
| **Footer** | | |
| `meter.line` | {provider} · {window} {p} % · сброс {when} | {provider} · {window} {p}% · resets {when} |
| `meter.window.week` / `.5h` | неделя / 5 ч | week / 5h |
| `meter.limitPeek` | Лимит {provider}: {window} {p} % · сброс {when} | {provider} limit: {window} {p}% · resets {when} |
| `hygiene.line` | {n} живых · {m} без движения {d}+ дн | {n} live · {m} idle {d}+ d |
| `hygiene.tidy` / `.confirm` | Убрать… / Архивировать {m}? Можно вернуть | Tidy… / Archive {m}? You can undo |
| `hint.footer` | y n да/нет · 1–9 вариант · r ответить · o в bb · e прочитано · ? клавиши | y n yes/no · 1–9 option · r reply · o open · e read · ? keys |
| `keys.title` | Клавиши | Keys |
| **CLI / doctor** (TS side) | | |
| `cli.building` | Собираю помощника… журнал: {path} | Building the helper… log: {path} |
| `cli.clt` | Нужны Command Line Tools: xcode-select --install | Install Command Line Tools: xcode-select --install |
| `cli.buildFailed` | Сборка не удалась — журнал: {path} | Build failed — log: {path} |
| `cli.running` | Помощник работает · pid {pid} · {uptime} | Helper running · pid {pid} · {uptime} |
| `cli.island` | island тоже рисует в чёлке. Чтобы не было двух чёлок, отключите его на время пробы: bb plugin disable island | island also draws in the notch. To avoid two notches, disable it during the trial: bb plugin disable island |
| `cli.bbBanners` | Уведомления bb дублируют Домового. Можно понизить канал: bb push-notifications (вручную) | bb's banners duplicate Domovoy. You can lower that channel manually |

The doctor only **recommends** island and banner changes. Domovoy never changes another plugin or bb setting.

---

## 9. Settings

### 9.1 P0 settings (12 keys; `bb.settings.define`, host-rendered, `bb plugin config domovoy …`)

| # | Key | RU label | EN label | Type, default |
|---|---|---|---|---|
| 1 | `enabled` | Показывать Домового в чёлке | Show Domovoy in the notch | boolean, `true` |
| 2 | `language` | Язык | Language | select `ru`/`en` (`experimental_optionLabels` Русский/English), `ru` |
| 3 | `hotkey` | Горячая клавиша | Shortcut | string, `ctrl+option+k`; zod: `^(?:(ctrl\|option\|cmd\|shift)\+)+[a-z0-9]$`, must contain `ctrl` or `cmd`; rejects `ctrl+space`, `ctrl+option+space`, `option+space` with the RU message |
| 4 | `showWork` | Показывать работу | Show working threads | select `always` «Всегда, приглушённо» / `hover` «Только при наведении», `always` |
| 5 | `signals` | Сигналы о запросах | Request alerts | select `all` «Все» / `questions` «Только вопросы и планы» / `off` «Только ушки», `all` |
| 6 | `children` | Дочерние треды | Child threads | select `blockers` «Только блокеры» / `blockersFailures` «Блокеры и сбои» / `none` «Ничего», `blockers` |
| 7 | `sound` | Звуки | Sounds | boolean, `true` |
| 8 | `volume` | Громкость, % | Volume, % | number 0–100 (zod int), `25` |
| 9 | `doneDecayMin` | Готовые уходят из ушек через, мин | Done leaves the ears after, min | number 5–240, `30` |
| 10 | `stallMinutes` | Считать, что тред молчит, через, мин | Mark silent after, min | number 3–30, `8` |
| 11 | `meters` | Лимиты подписок | Subscription limits | boolean, `true` (hidden when provider-usage-local is absent) |
| 12 | `debugLog` | Подробный журнал помощника | Verbose helper log | boolean, `false` |

**Runtime state** lives in `bb.storage.kv`, not in settings:
- `quietUntil`
- `presenting`
- `pinned`
- `lastBaselineRev`
- the undo ledger, which is in memory only with an 8 s TTL

### 9.2 P1 settings
- `display`: «Встроенный экран» / «Там, где работаешь» / «Под курсором».
- `fullscreen`: «Только срочное» / «Ничего» / «Как обычно».
- `quietHours`: string, e.g. `22:00–08:00`, empty = off.
- `look`: «Чёрный» / «Стекло».
- `providerBadge`: «Только отличный» / «Всегда» / «Никогда».
- `hoverDelayMs`: 80–600, default 150.
- `alertSeconds`: 0–20, default 8.
- `quietInCalls`: off; opt-in.
- `presentingAuto`: off.
- `hygieneDays`: 0–60, default 14.
- `fuelLinePct`: 70–100, default 85.
- `respectFocus`: on, if the Focus filter proves feasible.
- In-panel hotkey recorder.

---

## 10. Architecture

### 10.1 Processes
```
bb.app ─ bb server (Electron-as-node) ─ plugin "domovoy" (TS, server entry; one process with bb)
   │  model/    sweep (start · reconnect · 5 min) + bb.sdk.subscribe("thread:changed") + bb.events lifecycle
   │            → thread map → families → classify → rank → ears/counts → settle → transients
   │  detail/   viewport-driven reads only (events.list · interactions.get · context · backgroundTasks), capped
   │  actions/  POST /v1/intent → SDK calls; undo ledger
   │  usage/    provider-usage-local.getUsage (force:false, 5–15 min)
   │  bridge/   GET /v1/snapshot · WS /v1/stream (patches ≤ 4 Hz, transients) · GET /v1/health   (auth:"token")
   │  helper/   background.service("helper"): async swiftc build (hash cache, log) → spawn → supervise
   │  cli       bb domovoy status|doctor|restart|rebuild|logs|quiet|present|snapshot
   └─ child process: ~/.bb/plugins/domovoy/files/native/<hash>/Domovoy.app/Contents/MacOS/Domovoy
        stdin line 1: {"baseUrl","token","pluginId","contract":"domovoy.v1","lang","logLevel"}  · exits on stdin EOF
        AppKit + SwiftUI, LSUIElement, accessory; talks only to its plugin's token routes over loopback
        stdout/stderr → JSON log lines → plugin → bb.log
```
- **Why a server-side service, not a `bb.host` entry:** the bb server runs on this Mac. The supervisor is a pure module,
  so it can move into a host entry if that ever changes (sdk.md §6.6).
- **No `bb.app` frontend in P0:** the settings render host-side, and focus uses `NSRunningApplication` (§10.8).

### 10.2 Package layout and manifest
```
/Users/work/.agents/plugins/bb-plugin-domovoy/
  package.json                    # manifest (below)
  server.ts                       # factory: settings, routes, ws, services, cli — thin wiring only
  assets/icon.svg                 # the mark (§1.3)
  skills/domovoy/SKILL.md         # agent docs for the CLI
  PLUGIN_OVERVIEW.md
  src/contract/v1.ts              # zod schemas = single source of truth (WP-0)
  src/contract/fixtures/*.json    # generated by test/contract.test.ts; decoded by the Swift selftest
  src/model/{store,sweep,subscribe,families,classify,rank,ears,settle,now,result,stall,requests}.ts
  src/detail/{viewport,budget}.ts
  src/actions/{intents,undo,danger}.ts
  src/usage/meters.ts
  src/bridge/{http,stream,transients}.ts
  src/helper/{build,supervise,paths}.ts
  src/cli.ts
  src/demo/{scenario,player}.ts   # scripted fake model for visual QA (`bb domovoy demo <name>`)
  test/**/*.test.ts               # node:test with --experimental-strip-types
  native/Sources/**/*.swift       # flat swiftc build (§10.9)
```
```json
{
  "name": "bb-plugin-domovoy", "version": "0.1.0", "type": "module",
  "engines": { "bb": ">=0.52", "bbPluginSdk": ">=0.6.255" },
  "bb": {
    "name": "Домовой [Experimental]",
    "description": "Тихий домовой в чёлке: запросы агентов, работа и итоги bb — ответ одной клавишей.",
    "branding": { "icon": "./assets/icon.svg" },
    "server": "./server.ts",
    "skills": ["skills"]
  },
  "dependencies": { "zod": "^4.6.5" },
  "devDependencies": { "@get-bb/plugin-sdk": "0.6.255", "@types/node": "^22", "hono": "^4.11.9", "typescript": "^5.7" }
}
```
- The SDK stays an **exact devDependency** [V sdk.md §1.2].
- Never import an SDK subpath in `server.ts`.
- Locate `native/` by walking up from `import.meta.dirname` to `package.json` [V].
- Install with `bb plugin install /Users/work/.agents/plugins/bb-plugin-domovoy` (the user does this; not in this spec's
  scope).

### 10.3 Plugin modules and exact SDK calls

| Module | SDK surface [V unless marked] |
|---|---|
| `sweep` | `bb.sdk.threads.list({limit:200, offset})` paged until short (315 threads ≈ 2 pages, ≈ 480 KB, 12 ms); `bb.sdk.projects.list({includePersonal:true})`; at start, on `realtime:connection` with `reconnected:true`, and every 5 min |
| `subscribe` | `bb.sdk.subscribe({event:"thread:changed", callback})` reading `changes[]`, `metadata.statusChange`, `metadata.eventTypes`, `metadata.hasPendingInteraction`; `bb.sdk.subscribe({event:"realtime:connection", callback})`. Unsubscribe in `bb.onDispose`. [A: works inside a plugin service — Slice 0.1] |
| lifecycle | `bb.events.on("interaction.pending" \| "thread.created" \| "thread.active" \| "thread.idle" \| "thread.failed" \| "thread.archived" \| "thread.unarchived" \| "thread.deleted" \| "turn.failed" \| "experimental_thread.settled" \| "experimental_thread.read" \| "experimental_thread.events" \| "experimental_thread.parentChanged" \| "message.queued" \| "message.dispatched" \| "message.cancelled", handler)` |
| `families` | `parentThreadId` from rows; `bb.sdk.threads.experimental_listDescendants({threadIds:[root], includeHidden:true})` only in the settle check; `experimental_listAncestors` for orphan repair |
| `requests` | `bb.sdk.threads.interactions.list({threadId})` for rows with `hasPendingInteraction` at sweep time; `interaction.pending` delivers live ones; `interactions.get({threadId, interactionId})` before every resolve |
| `detail` | `threads.events.list({threadId, order:"desc", limit:6, types:["item/started","item/completed"]})`; `threads.context({threadId})`; `threads.experimental_backgroundTasks.list({threadId})`; `threads.get({threadId})` (failedTurn) |
| `result` | `lastAssistantText` from events; fallback `threads.output({threadId})` |
| `actions` | `threads.interactions.resolve`, `threads.interactions.respond` (Codex async questions, P1 forms), `threads.interactions.cancel` (P1), `threads.send`, `threads.stop`, `threads.retry({threadId, sendAt?})`, `threads.markRead`, `threads.markUnread`, `threads.archive` (→ `{ok, archivedThreadIds}`), `threads.unarchive`, `threads.experimental_listCascade({threadIds, action:"archive"})`, `threads.open({threadId, file:null})` |
| `usage` | `bb.sdk.plugins.callRpc({pluginId:"provider-usage-local", method:"getUsage", input:{force:false, machineIds:null, providerIds:[], maxAgeMs:600000}, outputSchema})` |
| `bridge` | `bb.http.route("GET", "/v1/snapshot", h, {auth:"token"})`, `bb.http.route("POST", "/v1/intent", h, {auth:"token"})`, `bb.http.route("GET", "/v1/health", h, {auth:"token"})`, `bb.http.experimental_websocket("/v1/stream", factory, {auth:"token"})`; base URL from `bb.server.loopbackBaseUrl`, read inside the service |
| `helper` | `bb.background.service("helper", {start(signal)})`; `bb.storage.experimental_directory()`; `(await bb.sdk.plugins.token({pluginId: bb.pluginId})).token`; `bb.status.needsConfiguration(msg)` |
| state | `bb.settings.define({...})`, `settings.get()`, `settings.onChange`; `bb.storage.kv.get/set` for runtime state |
| `cli` | `bb.cli.register(defineCli({name:"domovoy", commands:{…}}))` with `cliCommand`; integer options always carry `min`/`max` |
| logging | `bb.log.debug\|info\|warn\|error` |

Never in hot paths: `threads.timeline` (744 KB) and `threads.experimental_headState` (58 KB) [V].

### 10.4 State derivation rules (pure, unit-tested)

**Store.** `Map<threadId, Row>` from the sweep. It is patched by `thread:changed.metadata.statusChange` (status, runtime,
activity, latestAttentionAt, statusChangedAt) and by the lifecycle events.
- Deleted and archived rows leave the map. A tombstone with an epoch stops a stale sweep page from resurrecting them.
- `lastItemAt[threadId]` is updated whenever `metadata.eventTypes` contains `item/started` or `item/completed`, or
  `experimental_thread.events` fires.

**Requests (attention).**
```
on interaction.pending {thread, interaction}:
   if thread.visibility === "hidden": ignore
   req = normalise(interaction)                       // §10.6 Request; danger rules §6.7
   requests.set(req.id, req); markFamilyDirty(root(thread))
   if baselineActive: return                          // startup/reconnect quiet baseline: no transient
   gate 1.2 s: cancel if experimental_thread.read(thread) or req resolved (interactions-changed + get ≠ pending)
   filter by settings.signals and settings.children (child request + children:"none" → ears only)
   coalesce with requests arriving within 2 s → transient {kind:"alert", requestIds, nod, signal, cue:"knock"}
   nod and cue at most once per family per 120 s; cue global gap ≥ 4 s; quiet/presenting/away → no transient, count for digest
on interactions-changed / thread:changed hasPendingInteraction:false → interactions.list(thread) → drop resolved
```

**Completion (quiet, family-aware, fail-silent).**
```
on experimental_thread.settled{outcome:"completed"} or thread.idle for T:
   R = root(T); if R.visibility hidden: return
   if !familyLooksSettled(R): return                 // any member live/queued/needs, queuedWork≠none, activity.*>0
   arm timer(R, 2.5 s); cancel on any family member status-changed→active, new child, or read of R
on timer(R):
   members = experimental_listDescendants({threadIds:[R], includeHidden:true}) + threads.list({threadIds:[R,…members]})
   (2 s timeout each; any failure/timeout → UNKNOWN → return silently)
   if all members idle/error/settled, no pending interactions, queuedWork none, activity all 0,
      and R unread, and key settle/R/R.statusChangedAt not yet fired:
        result = extractResult(lastAssistantText(R)); facts = family roll-up + duration + link
        enqueue toast item; batch window 20 s → one transient {kind:"toast", items, cue:"done" (unless bbFrontmost)}
```

**Failure.**
```
on thread.failed / settled{failed} / turn.failed for T:
   if turn.failed.rateLimits → mark rate-limited (card variant), no cue
   if T is root: re-check after 1.5 s via threads.get → failedTurn && !retryQueued → transient {kind:"failure", cue:"fail"}
   if T is child: coral segment only; if every child of root failed and root idle → one failure transient for the root
   respect settings.children ("blockersFailures" makes child failures raise a quiet alert without cue)
```

**Ears** (`ears.ts`, pure): §4.2 in this order.
- L1: `requests.size > 0` → `{kind:"needs", glyph: kindOf(oldest), count: requests.size}`.
- L2: failed roots.
- L3: done families within `doneDecayMin`.
- Else `none`.
- R: families running, stalled or queued → `{kind: allStalled ? "stalled" : "work", count, progress}`.
- `fuel` from meters; `quiet` from the state.

**Roll-up and ladder** (`families.ts`): counts per child state, the segment array sorted done → live → queued → needs →
failed (capped at 24; beyond that, 5 proportional groups) and `more` (n, done, live, queued, failed).

**«Сейчас»** (`now.ts`, pure): `NowLine` from the newest open item (§6.4); wait phrases from the row (§6.5).

**Stall** (`stall.ts`): a 30 s tick while ≥ 1 thread is running. A thread is stalled when `displayStatus === "active"`,
`now − lastItemAt ≥ stallMinutes·60 s` and every `activity.*` is 0.

**Digest.**
- The plugin keeps a counter snapshot when away, quiet or presenting starts.
- On end, after an absence of ≥ 60 s, if `{needs, done, failed}` grew: transient `{kind:"digest", awayMs, counts,
  cue: needs > 0 && !quiet ? "knock" : null}`.

**Patches.**
- A dirty-family set is flushed every 250 ms (≤ 4 Hz) as one `patch {rev, ops}`. Each family op carries the whole small
  `Family`.
- `requests`, `ears`, `counts`, `usage`, `state` and `hygiene` ops are sent only when they changed. The comparison uses a
  cheap structural hash per object, never a full-state stringify.

### 10.5 Detail-read budget (the plugin protects the bb server)
- **Viewport set** = the families and threads the helper reports visible:
  - panel rows on screen;
  - peek rows;
  - the open card;
  - the expanded family's ≤ 5 members;
  - **plus** the top 3 ranked running families, so the peek is warm.

  That is at most 16 threads.
- **«Сейчас» refresh:** only for viewport threads, on `item/*` metadata or `experimental_thread.events`. Debounce 1 s per
  thread; one change per 2 s per row.
- **Global caps:**
  - ≤ 8 detail reads/s;
  - ≤ 2 concurrent reads;
  - each read times out after 2 s and fails silent (it keeps the old line).
- **Context:** `threads.context` on `thread/contextWindowUsage/updated`, for viewport threads only, debounced 10 s.
- **Background tasks** (workflow name): on activity change for viewport threads, debounced 5 s.
- **File-change counts:** only when an approval alert or card for that request is shown.
- Threads outside the viewport cost **zero** reads. Only their metadata (status, activity, lastItemAt) is kept.
- **Counters** are exposed in `bb domovoy status --json`: events/s, reads/s, reads queued and dropped, patches/s, WS
  clients (P0-24).

### 10.6 Contract `domovoy.v1`
**Single source of truth:** the zod schemas in `src/contract/v1.ts`.
- `test/contract.test.ts` writes `src/contract/v1.schema.json` (`z.toJSONSchema`) and **fixtures**
  (`src/contract/fixtures/*.json`: a snapshot with every family state, every request kind, every transient, every intent
  and result).
- Swift `Codable` types in `native/Sources/Model/Contract.swift` are hand-written, and `Domovoy --selftest` decodes every
  fixture.
- There is no codegen, and no hand-kept defaults on two sides. The helper reads settings from the snapshot.

**Handshake.**
- stdin, one JSON line:
  `{"baseUrl":"http://127.0.0.1:38886","token":"…","pluginId":"domovoy","contract":"domovoy.v1","lang":"ru","logLevel":"info"}`.
- The helper refuses non-loopback URLs and redirects. It uses an ephemeral `URLSession` (no cache, cookies or proxy) and
  the header `x-bb-plugin-token`.
- WS first messages:
  - server: `{"type":"hello","contract":"domovoy.v1","plugin":"0.1.0","rev":N}`;
  - client: `{"type":"hello","contract":"domovoy.v1","helper":"<hash>","geometry":{…},"hotkey":{"chord":"ctrl+option+k","ok":true}}`.
- A major mismatch → the server sends `{"type":"bye","reason":"contract"}`, and the helper exits with code 65 → the
  supervisor rebuilds.

**Endpoints** (all `auth:"token"`; base `/api/v1/plugins/domovoy/http`):

| Route | Purpose |
|---|---|
| `GET /v1/snapshot` | full `Snapshot`, used on (re)connect if the WS is not yet open, and for `bb domovoy snapshot` |
| `WS /v1/stream` | server → client: `hello`, `snapshot`, `patch`, `transient`, `bye`, `pong`; client → server: `hello`, `viewport`, `presence`, `resync`, `log`, `ping` |
| `POST /v1/intent` | one discriminated union → `IntentResult` (body ≤ 128 KB, zod-validated) |
| `GET /v1/health` | `{ok, rev, helper:{pid, uptimeMs, contract}}` |
| *(reserved P2)* `POST /v1/voice/utterance` | audio or a transcript in → intent plus a spoken-reply text out (§10.16) |

**Payload types** (TypeScript notation; zod is authoritative):
```ts
type Snapshot = { type:"snapshot"; rev:number; now:string;
  ears:Ears; requests:Request[]; families:Family[]; counts:Counts; usage:Meter[]|null;
  hygiene:{ live:number; stale:number; staleDays:number };
  state:{ quietUntil:string|null; presenting:boolean; pinned:boolean; lang:"ru"|"en"; settings:HelperSettings } };
type HelperSettings = { hotkey:string; showWork:"always"|"hover"; signals:"all"|"questions"|"off";
  sound:boolean; volume:number; debugLog:boolean; meters:boolean };
type Ears = { left: {kind:"needs"; glyph:RequestKind; count:number} | {kind:"failed"|"done"; count:number} | {kind:"none"};
              right:{kind:"work"; count:number; progress:number|null} | {kind:"stalled"; count:number} | {kind:"none"};
              fuel:"amber"|"coral"|null; quiet:boolean };
type Counts = { requests:number; failed:number; done:number; working:number; stalled:number; idle:number;
                lanes:{ all:number; needs:number; working:number; done:number } };
type RequestKind = "question"|"plan"|"approval"|"form";
type Title = { tag:string|null; text:string };
type ProjectRef = { id:string; name:string; mark:number /*0..7 palette index*/ };
type Crumb = { threadId:string; title:Title };
type Request = { id:string; threadId:string; familyId:string; kind:RequestKind; createdAt:string; expiresAt:string|null;
  title:Title; breadcrumb:Crumb[]; project:ProjectRef; provider:string|null /*only if non-dominant*/; model:string|null;
  question?:{ questions:{ id:string; prompt:string; shortLabel:string|null; multiSelect:boolean; allowFreeText:boolean;
               required:boolean; options:{label:string; value:string; description:string|null}[] }[] };
  approval?:{ subject:"command"|"file_change"|"permission_grant"|"tool_use";
              decisions:("allow_once"|"allow_for_session"|"deny")[]; reason:string|null;
              command?:{ text:string; cwd:string|null; actions:{kind:"read"|"list"|"search"|"other"; n:number}[] };
              files?:{ path:string; kind:"add"|"update"|"delete"; plus:number|null; minus:number|null }[];
              grant?:{ read:string[]; write:string[]; network:boolean };
              tool?:{ service:string|null; tool:string; label:string|null; detail:string|null };
              danger:null|"rm"|"sudo"|"forcePush"|"reset"|"drop"|"send" };
  plan?:{ markdown:string; steps:number; path:string|null };
  form?:{ title:string } };
type FamilyState = "needs"|"failed"|"stalled"|"running"|"queued"|"done"|"idle";
type Seg = "done"|"live"|"needs"|"failed"|"queued";
type NowLine = { verb:"test"|"build"|"push"|"git"|"run"|"edit"|"read"|"search"|"web"|"fetch"|"tool"|"delegate"|"bg"|
                   "plan"|"think"|"write"|"compact"|"image"|"imageGen"|"waitChildren"|"workflow"|"limit"|"host"|
                   "provisioning"|"starting"|"stopping"|"silent";
                 arg?:string; more?:number; service?:string; toolVerb?:"search"|"read"|"create"|"update"|"move"|"send"|
                   "comment"|"delete"; tool?:string; outbound?:boolean; step?:{i:number; n:number}; minutes?:number;
                 last?:Omit<NowLine,"last"|"minutes"> };
type Result = { line:string; facts:{ durationMs:number|null; children:{done:number; total:number; failed:number}|null;
                link:{label:string; url:string}|null }; hasQuestion:boolean };
type Member = { id:string; depth:number; title:Title; state:FamilyState; now:NowLine|null; since:string; project?:ProjectRef };
type Family = { id:string /*root*/; rank:number; state:FamilyState; title:Title; project:ProjectRef; provider:string|null;
  since:string; unread:boolean; pinned:boolean; now:NowLine|null; result:Result|null; error:{text:string; rateLimit:
  {provider:string; resetsAt:string|null}|null}|null; rollup:{total:number; done:number; live:number; needs:number;
  failed:number; queued:number}|null; ladder:Seg[]|null; members:Member[] /*≤ 8 notable*/;
  more:{n:number; done:number; live:number; queued:number; failed:number}|null; context:number|null; queued:number;
  background:string|null; requestIds:string[] };
type Meter = { provider:string; providerName:string; window:string; windowKey:"week"|"5h"|null; usedPercent:number;
               resetsAt:string|null; observedAt:number|null };
type Patch = { type:"patch"; rev:number; ops:(
  {op:"family"; family:Family} | {op:"familyRemove"; id:string} | {op:"order"; ids:string[]} |
  {op:"requests"; requests:Request[]} | {op:"ears"; ears:Ears} | {op:"counts"; counts:Counts} |
  {op:"usage"; usage:Meter[]|null} | {op:"hygiene"; hygiene:Snapshot["hygiene"]} | {op:"state"; state:Snapshot["state"]})[] };
type Transient = { type:"transient"; id:string; at:string } & (
  {kind:"alert"; requestIds:string[]; nod:boolean; signal:boolean; cue:"knock"|null} |
  {kind:"failure"; familyId:string; signal:boolean; cue:"fail"|null} |
  {kind:"toast"; items:{familyId:string; title:Title; result:Result}[]; cue:"done"|null} |
  {kind:"digest"; awayMs:number; counts:{needs:number; done:number; failed:number}; cue:"knock"|null});
// client → server
type Viewport = { type:"viewport"; surface:"none"|"peek"|"panel"|"card"; familyIds:string[]; expanded:string|null;
                  cardRequestId:string|null; resultFamilyId:string|null };
type Presence = { type:"presence"; away:boolean; bbFrontmost:boolean; fullscreen:boolean|null; reduceMotion:boolean };
type Intent =
  | {type:"open"; threadId:string}
  | {type:"decide"; requestId:string; decision:"allow_once"|"allow_for_session"|"deny"}
  | {type:"denyWithReason"; requestId:string; text:string}
  | {type:"answer"; requestId:string; answers:Record<string,{selected:string[]; freeText?:string}>}
  | {type:"revisePlan"; requestId:string; text:string}
  | {type:"reply"; threadId:string; text:string; steer:boolean}
  | {type:"stop"; threadId:string; family:boolean}
  | {type:"retry"; threadId:string; at:string|null}
  | {type:"markRead"; threadIds:string[]} | {type:"archive"; rootId:string}
  | {type:"undo"; token:string}
  | {type:"quiet"; until:"1h"|"morning"|"off"} | {type:"presenting"; on:boolean} | {type:"pin"; on:boolean}
  | {type:"search"; query:string} /*P1*/ | {type:"setSetting"; key:"hotkey"; value:string} /*P1*/;
type IntentResult =
  | {ok:true; flash:string /*copy key*/; args?:Record<string,string>; undoToken?:string; delivery?:"sent"|"queued"; affected?:number}
  | {ok:false; code:"already_resolved"|"expired"|"not_found"|"offline"|"invalid"|"sdk_error"; message?:string};
```

- **Revisions:** `rev` increments per patch. A gap (`rev ≠ current + 1`) → the helper sends `resync` → the server sends a
  snapshot.
- **Size budget:** a snapshot < 200 KB (60 families × ~1.5 KB + requests); a typical patch < 4 KB.
- **Reload:** the WS closes with code 1012 on reload, disable or removal [V]. The helper reconnects at once, then backs
  off.

### 10.7 How answers are sent
1. The helper builds an `Intent` (IntentBus).
   - `reply` and one-press `answer` are **held** for 2 s / 1.5 s with «Отправляется… ⌘Z».
   - Everything else is sent immediately.
2. `POST /v1/intent`. The plugin validates with zod, then:
   - **Request intents:** `interactions.get`. If not `pending` → `already_resolved`; if past `expiresAt` → `expired`.
     Otherwise it builds the resolution from the **stored** interaction (§5.4):
     - only offered decisions;
     - grants taken from the subject;
     - answers validated against the question ids and option values, the required flags and the free-text permission.
   - `denyWithReason` / `revisePlan`: `resolve deny`, then `threads.send({threadId, mode:"auto", input:[{type:"text",
     text, mentions:[]}]})`. If the send fails after the deny succeeded → `{ok:true, flash:"ok.denied"}` plus a warning
     log, and the card says «Отклонено; причину отправить не удалось».
   - `reply`: idle → `mode:"auto"`; running → `queue-if-active`, or `steer-if-supported` when `steer`. `delivery` comes from
     the send result (`sent` or `queued`).
   - `markRead` / `archive`: perform the call, store an undo token (8 s TTL) → `{undoToken}`. `undo` runs the inverse.
3. The helper animates the confirmation, shows the flash, and moves on. On `ok:false` the card stays open with a coral
   line. The real state then arrives through the stream, which stays the source of truth.

### 10.8 How bb is opened on a thread
1. Intent `open {threadId}` → the plugin calls `bb.sdk.threads.open({threadId, file:null})` → `{delivered}` [V]. bb has no
   URL scheme [V].
2. The helper activates bb by bundle id `dev.bb.desktop` (never a hard-coded path):
   ```swift
   if let app = NSRunningApplication.runningApplications(withBundleIdentifier: "dev.bb.desktop").first {
       NSApp.yieldActivation(toApplicationWithBundleIdentifier: "dev.bb.desktop"); app.activate()
   }
   // after 300 ms: if NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "dev.bb.desktop" →
   //   NSWorkspace.shared.openApplication(at: urlForApplication(withBundleIdentifier:)!, configuration: .init(activates: true))
   ```
   [A: an accessory app may activate bb after a click in a non-activating panel — Slice 0.3]
3. If `delivered === 0` (no bb window is connected): the helper launches bb as above, and the plugin retries `open` 3 times,
   1.5 s apart.
4. The panel collapses unless pinned.

The `bbDesktop.focusWindow()` + `appOverlay` route is not used in P0. It is undocumented and would force a `bb.app`
frontend.

### 10.9 Helper build, sign, launch, supervise
- **Preflight:**
  - `xcrun --find swiftc` and `xcrun swiftc --version`, memoised per process;
  - require Swift ≥ 5.10;
  - missing → `bb.status.needsConfiguration("Нужны Command Line Tools: xcode-select --install")`.
- **Key:** the first 16 hex characters of `sha256(swiftc --version + every native/Sources file path and bytes + build
  flags)`.
- **Build** (async, inside the service, never in the factory or a CLI handler):
  ```
  xcrun swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 \
     -module-cache-path files/native/.mcache -o <tmp>/Domovoy.app/Contents/MacOS/Domovoy <every native/Sources/**/*.swift>
  ```
  - The plugin collects the file list itself (sorted, so the hash and the build are deterministic); `swiftc` gets no shell glob.
  - Language mode 5 with the Swift 6 compiler. All UI and store types are `@MainActor`. This keeps parallel agents clear
    of strict-concurrency fallout.
  - The build gets a generated `Info.plist`:
    - `CFBundleIdentifier local.domovoy.helper`
    - `CFBundleExecutable Domovoy`
    - `CFBundlePackageType APPL`
    - `LSUIElement true`
    - `LSMinimumSystemVersion 14.0`
    - `CFBundleShortVersionString` = the plugin version
    - **no** `NSMicrophoneUsageDescription` in P0
  - `signal` is passed to `execFile`, and the timeout is 180 s.
- **Sign:**
  - `codesign --force --sign - --timestamp=none Domovoy.app`, then `codesign --verify --strict`;
  - atomic `rename` from `.tmp-<hash>-<pid>` to `files/native/<hash>/`;
  - delete the other hashes and the `.mcache` of the old hash.
- **Logs:** each build writes `files/native/build-<hash>.log`. The last 3 logs are kept. On failure the log tail goes into
  `bb.log.error` and into the `status` / `doctor` output.
- **Spawn:**
  - `stdio: ["pipe","pipe","pipe"]`;
  - write the handshake line to stdin and keep stdin open;
  - write `files/helper.pid`;
  - the helper takes `flock(files/helper.lock)`, or exits with 73.
- **Exit codes:**

  | Code | Meaning | Supervisor action |
  |---|---|---|
  | 0 | normal | — |
  | 64 | bad handshake | — |
  | 65 | contract mismatch | rebuild |
  | 66 | 401 unauthorized | respawn with a fresh token |
  | 73 | already running | — |
- **Supervise:**
  - an unexpected exit → backoff 1 s → 60 s, at most 5 restarts per 60 s window, then status `error` with the last stderr
    lines;
  - **stop** = `stdin.end()` + SIGTERM, then SIGKILL after 3 s;
  - before signalling a pid from the pid file, confirm with `ps -o comm=` that it is our binary;
  - the service resolves within the 5 s abort budget [V: sdk.md §6.3].
- **Orphan safety:** the helper exits on stdin EOF [V]. On start, the plugin kills a stale pid that matches our binary.
- **Signing later:**
  - ad-hoc signing changes on every rebuild and may reset TCC grants [A];
  - P0 needs no TCC;
  - before voice or the Focus filter (P2), create a stable local signing identity and check the existing
    `~/Applications/BB Voice.app`.

### 10.10 CLI (`bb domovoy …`; every command returns quickly — no handler blocks on a build)

| Command | Does |
|---|---|
| `status [--json]` | helper pid, uptime, build hash, contract, WS clients, last error, counters (§10.5), quiet and presenting state, geometry reported by the helper |
| `doctor` | checks: CLT and Swift version; build log; helper running; contract match; WS connected; **hotkey registration** (clash in RU); notch geometry and G; provider-usage-local availability; subscribe delivering events; **island running** (recommends disabling it during the trial); bb desktop banners (recommends lowering them). Recommends only; changes nothing. |
| `restart` | respawn the helper (async) → «Перезапускаю помощника» |
| `rebuild` | force a build (async) → «Собираю помощника… журнал: {path}» |
| `logs [-n 200] [--build]` | tail the helper lines from the plugin log, or the last build log |
| `quiet <1h\|morning\|off>` | set the runtime quiet state |
| `present <on\|off>` | presenting mode |
| `snapshot [--json] [--limit 1..60]` | what the helper sees: ears, requests, ranked families |
| `demo <scenario\|off>` | QA only: feed the helper a scripted model (fan-out-6, fanout-24, question, approval-danger, plan, failure, toast-batch, away) without touching real threads |

`skills/domovoy/SKILL.md` documents these for agents. Agents can use `snapshot --json` to see pending requests.

### 10.11 Settings flow
- bb's settings page (host-rendered form) or `bb plugin config domovoy set <key> <value>` → zod validation (errors appear
  under the field) → `settings.onChange` → the plugin sends a `state` patch with `HelperSettings`.
- **Live in the helper:** language swaps strings at once; volume and sound apply to the next cue; a `hotkey` change
  re-registers the Carbon hotkey and reports `{ok, error}` in the next `hello` / `presence` update → status and doctor.
- `enabled = false` stops the helper (the service stays up for the CLI).
- **Plugin-only:** `signals`, `children`, `doneDecayMin`, `stallMinutes` and `meters` change the derivation; affected
  families re-emit.

### 10.12 Logging and diagnostics
- **Plugin:** `bb.log` lines `[domovoy] <area>: <msg>` (areas: model, detail, bridge, actions, helper, usage). Debug lines
  appear only when `debugLog` is on.
- **Helper:**
  - JSON lines on stderr, `{"lvl","area","msg"}`;
  - the plugin re-logs them as `[domovoy:helper]`;
  - `log` WS messages go the same way, rate-limited to 20 lines/s.
- **Never logged:** tokens, thread text beyond 80 characters, answers.
- **Build logs:** in `files/native/` (§10.9).
- **Crash:** the supervisor records the exit code, signal and the last 20 stderr lines in `status`.

### 10.13 Tests
| Layer | Tool | Covers |
|---|---|---|
| Plugin pure modules | `node --experimental-strip-types --test test/` | families, roll-up and ladder (incl. > 24 children, depth 2, orphans, cross-project); classify; ranking; ears (every priority row); settle (root + descendants; unknown → silent; 2.5 s; read cancels); failure rules (child silent, all-children failed); 1.2 s read-gate; batching (2 s alerts, 20 s toasts); «Сейчас» (every item type, MCP service and verb map, outbound, `bb asana` commands); waits and stall; Итог extraction (Russian and English samples, ≤ 160 characters, word boundary, PR/MR links, question flag); danger regexes; plural rules (0 1 2 5 11 12 21 22 25 111) |
| Plugin integration | `@get-bb/plugin-sdk/testing` `createFakePluginHost` | settings validation (hotkey rejects reserved chords); routes and token (recorded); WS hello and patch coalescing ≤ 4 Hz; intents → exact SDK calls with the right arguments (decide, answer, denyWithReason → deny + send, revisePlan, reply modes, archive + undo → unarchive, markRead + undo); `already_resolved` path; service start/abort < 5 s; build cache hit and miss, with a log file present |
| Contract | `test/contract.test.ts` | zod → JSON Schema and fixtures written; the fixtures round-trip in zod |
| Helper | `Domovoy --selftest` | decodes every fixture; **neck rule** for 4 geometries; ears ≤ gap; keycode map (y/n/r/o/e/digits); strings complete in RU and EN; plurals; token contrast (tertiary ≥ 4.5:1); shapes render offscreen without NaN |
| Visual QA | `bb domovoy demo <scenario>` + `screencapture -R` | screenshots per presentation against the mockup; menu-bar band width measured on the PNG |
| Acceptance | `docs/ACCEPTANCE.md` runbook | P0-01 … P0-32 with evidence (§11.4) |

### 10.14 Native helper architecture (Swift; flat `swiftc` over `native/Sources/**`)
```
native/Sources/
  App/        main.swift (accessory app, stdin handshake, flock, EOF/SIGTERM), Log.swift            ← native-window-shell
  Shell/      ScreenGeometry, StageWindow, HotZoneWindow, MouseRouter (dwell, velocity, outside-click),
              HotKey (Carbon register/report), KeyRouter (keycode → KeyCommand), Presenter (state machine + overlay),
              Observers (lock/sleep/wake, screens, frontmost app → presence), Activation (bring bb to front),
              NotchShape (+ ShapeSpec, bandWidth())                                                    ← native-window-shell
  Design/     Tokens.swift (colours, fonts, metrics, radii, springs, durations)                         ← WP-0 (lead)
  Model/      Contract.swift (Codable)                                                                  ← WP-0 (lead)
              Store.swift (@MainActor @Observable: snapshot, patches, connection), BridgeClient.swift (WS + POST,
              backoff, 1012/401), IntentBus.swift (typed intents, deferred send + undo, flash), ViewportReporter.swift
                                                                                                        ← native-client+models
  Audio/      AudioService.swift (one engine, start-on-demand, 2 s idle stop), Cues.swift (synthesis)  ← native-client+models
  Strings/    Strings.swift (RU/EN table §8), Plural.swift (CLDR), Format.swift (time, %, quotes)       ← native-client+models
  Voice/      VoiceSeam.swift (protocols only, no implementation)                                       ← native-client+models
  Views/Compact/  EarsView, NodEffect, AlertView (question/approval/plan/form/failure), PeekView, ToastView,
                  DigestView, CapsuleView, StageRoot (composes presentations in one NotchShape)           ← native-views-compact
  Views/Deck/     PanelView, BandView, ToolbarView, SectionView, FamilyRow, NeedsRow, MemberRow, Ladder, Ring,
                  FooterView, CheatSheet                                                                 ← native-views-deck+cards
  Views/Cards/    CardFrame, QuestionCard, ApprovalCard, PlanCard (Markdown subset), FailureCard, ResultCard,
                  GenericCard, ReplyField, HoldButton                                                    ← native-views-deck+cards
  SelfTest/   SelfTest.swift (fixtures, geometry, keys, strings, contrast)                              ← tests/QA
```
**Shared seams** (frozen by WP-0 before parallel work):
```swift
@MainActor @Observable final class Store { var snap: Snapshot; var conn: ConnState; var flash: Flash?
    func apply(_ patch: Patch); func replace(_ s: Snapshot) }
@MainActor @Observable final class Presenter {
    var mode: Presentation; var overlay: Overlay = .none; var armed: Bool; var pinned: Bool
    func handle(_ t: Transient); func open(_ target: OpenTarget); func collapse(); func peel() }
enum Presentation: Equatable { case dormant, ears, nod, alert(ids: [String], index: Int), toast(id: String), digest(id: String),
    peek, panel(lane: Lane, selection: String?), card(CardTarget), capsule }
enum CardTarget: Equatable { case request(String), result(String), failure(String) }
enum Overlay: Equatable { case none, listening(level: Float, partial: String), thinking, speaking(caption: String) } // P2
protocol IntentSending { func send(_ i: Intent, hold: Duration?) async -> IntentResult }
struct ShapeSpec: Animatable { var neckW, bodyW, neckBottom, height, s, f, rt, r: CGFloat; var unsolicited: Bool }
enum KeyCommand { case next, prev, expand, collapse, lanePrev, laneNext, open, yes, yesSession, no, noReason,
    option(Int), reply, openInBb, markRead, archive, undo, stop, search, help, escape }
```
- **Views** read `Store`, `Presenter` and `Strings` from the environment, and emit `KeyCommand`s and intents only through
  `Presenter` and `IntentBus`.
- **Shell** computes the `ShapeSpec` from the presentation, the geometry and the content size. Views report content size
  through a `PreferenceKey`.
- **Threading:** everything UI is `@MainActor`. `BridgeClient` uses `URLSessionWebSocketTask` with async receive and hops
  to the main actor to apply.
- **Strings:** `Strings.t(_ key: String, _ args: [String: Any])`, ICU-lite with `plural` and `select` (§8).

### 10.15 Energy budget (verified as acceptance P0-01)
- **Dormant:** no monitors, no timers, no rendering → ~0 % CPU, zero wakeups/s attributable, RSS < 60 MB.
- **Compact:** HotZone tracking only. The ears re-render on patches only, and patches are coalesced to ≤ 4 Hz. Most
  patches do not touch the ears, which change on facts only.
- **Panel open:** the age labels tick at 1 Hz on visible rows; the view rebuild is scoped to the row (Equatable rows).
- **Audio:** the engine is stopped except within 2 s of a cue.
- **Locked, asleep, occluded:** nothing renders.

### 10.16 Voice extension point (design only — nothing of this ships in P0/P1)
- **Overlay channel.**
  - `Presenter.overlay` = `none | listening(level, partial) | thinking | speaking(caption)`. It attaches to any
    presentation.
  - **HUD slot:**
    - the **left ear** swaps its content for a 3-bar level meter (white, no hue) and the mark's *listening* frame;
    - the **neck** shows the partial transcript, or the spoken caption, as a neck surface;
    - the neck rule applies: it counts as unsolicited, so it is no wider than the ears in the band.
  - Reduce Motion: the level becomes a static dot.
- **Components** (helper, P2):
  - `VoiceInput` captures through `AudioService`'s input node. It is the same single engine, with cues ducked while
    listening.
  - `WakeWordDetector` is a protocol (on-device only).
  - `PushToTalk` uses the Carbon hotkey's `kEventHotKeyReleased`. Push-to-talk comes first; the wake word later and opt-in.
  - `SpeechOutput` uses `AVSpeechSynthesizer` with a ru-RU voice for short spoken replies.
- **Plugin side** (P2):
  - `POST /v1/voice/utterance` (audio blob or text) → `bb.sdk.system.transcribeVoice({file, prompt})` [V: exists; uses
    the user's voice service];
  - a deterministic grammar first («ответь да», «вариант два», «открой …», «что ждёт», «прочитано», «тишина на час»);
  - LLM parsing only after an explicit cost approval;
  - the same `Intent` union, plus `{type:"say", text}` replies.
- **Policy:**
  - approvals by voice need an explicit confirmation phrase plus the visual card;
  - dangerous approvals and external sends are **never** approved by voice;
  - the microphone pauses on lock and on battery below 20 %;
  - the always-on mic is opt-in;
  - call detection (P1) must exclude the helper's own capture.
- **Prerequisites:**
  - a stable signing identity;
  - `NSMicrophoneUsageDescription` added only then;
  - confirm which process TCC attributes the mic to (a child of the bb server vs. launched via LaunchServices) [A];
  - coexistence with `~/Applications/BB Voice.app`: one microphone owner.
- **Wake phrase:** «Домовой» (до-мо-ВОЙ); fallback «Слушай, Домовой». Measure false accepts against everyday Russian
  («домовой чат») before shipping.

---

## 11. Delivery

### 11.1 Slice 0: spikes (first, about half a day; throwaway code in `/tmp/notch-scratch/`)
| ID | Question | Pass condition | Fallback |
|---|---|---|---|
| S0.1 | Does `bb.sdk.subscribe("thread:changed")` deliver inside a plugin service, and at what rate with 5–10 active threads? | events logged with `statusChange` and `eventTypes`; rate recorded | `bb.events` lifecycle + `experimental_thread.events` (≤ 1/s per thread) + the 5 min sweep |
| S0.2 | Keyboard in a non-activating panel: `makeKey()` from the Carbon hotkey while another app is frontmost; keycode matching with the RU and Georgian layouts; Russian IME, paste and I-beam after re-show | `y` / digits arrive as keycodes in the RU layout; typing «привет» works; frontmost app unchanged | text fields open a tiny key-only `NSPanel` subclass; «Открыть в bb» is always available |
| S0.3 | bb to front after a click on a non-activating panel (`yieldActivation` + `activate()`) | bb is frontmost ≤ 400 ms on 10 of 10 tries | `openApplication(activates:true)` |
| S0.4 | Token 401 without the header on the real server; WS 1012 on `bb plugin reload` and reconnect | 401 observed; reconnect ≤ 2 s | — |
| S0.5 | CGWindowList bounds of status items (layer 25) and the frontmost window, without Screen Recording | bounds present in a fresh helper | fixed ears (P0 default anyway); fullscreen detection stays manual |
| S0.6 | `threads.send(mode:"auto")` right after `deny` on a plan, for Codex and Claude Code | the behaviour recorded (queued or steer) | the copy already avoids promising immediacy |
| S0.7 | Hardware notch bottom radius; nod amplitude 4–8 pt against the transparent Tahoe menu bar | values chosen from screenshots | r 9, dip 6 |

The plugin is installed and enabled by the user, from a local path, for S0.1/S0.4. This spec does not install anything.

### 11.2 Work packages (strict file ownership; nobody edits another package's files)

| WP | Name | Owns (write access) | Delivers | Depends on |
|---|---|---|---|---|
| **WP-0** | lead: contract & tokens | `src/contract/**`, `native/Sources/Model/Contract.swift`, `native/Sources/Design/Tokens.swift`, `package.json`, `tsconfig.json`, `SPEC.md` changes, `docs/DECISIONS.md` | the zod contract v1 + fixtures; Swift Codable mirror; design tokens (§7); the shared seams in §10.14 as stub files; the empty package skeleton that builds. **Frozen after hour 1**; later changes go through the lead and bump fixtures. | — |
| **WP-1** | plugin-model | `src/model/**`, `src/detail/**`, `test/model/**`, `test/detail/**` | store, sweep, subscribe, families, classify, rank, ears, requests (normalise + danger), settle, failure, now, result, stall, transients decisions (gating, batching), viewport budget and caps | WP-0 |
| **WP-2** | plugin-server | `server.ts`, `src/bridge/**`, `src/actions/**`, `src/usage/**`, `src/helper/**`, `src/cli.ts`, `skills/**`, `assets/**`, `PLUGIN_OVERVIEW.md`, `test/server/**` | settings (§9.1); routes + WS (hello, snapshot, patches ≤ 4 Hz, transients, client messages); intents → SDK + undo ledger; meters; async build + log + preflight + cleanup; supervisor (stdin handshake, exit codes, pid/lock, backoff); CLI incl. doctor | WP-0; WP-1 interfaces (`Model.snapshot()`, `Model.onPatch`, `Model.onTransient`, `Model.setViewport`, `Model.setPresence`) |
| **WP-3** | native-window-shell | `native/Sources/App/**`, `native/Sources/Shell/**` | handshake, flock, EOF exit; geometry; Stage + HotZone windows; NotchShape + `bandWidth`; Presenter state machine (§4.16) incl. transient queue and timers; mouse router (dwell 150, velocity 1000 pt/s, grace 350, outside click); Carbon hotkey with clash report; KeyRouter (keycodes); observers (lock/sleep/wake/screens/frontmost) → presence; Activation; capsule placement; Reduce Motion plumbing | WP-0 |
| **WP-4** | native-client+models | `native/Sources/Model/**` except `Contract.swift`, `native/Sources/Audio/**`, `native/Sources/Strings/**`, `native/Sources/Voice/**` | Store; BridgeClient (WS + POST, backoff, 1012/401, resync on rev gap); IntentBus (holds + ⌘Z, flash); ViewportReporter (debounced 200 ms); AudioService + 3 cues; Strings (all §8 keys RU/EN, ICU-lite plural/select); VoiceSeam protocols | WP-0 |
| **WP-5** | native-views-compact | `native/Sources/Views/Compact/**` | Ears (all L/R rows + modifiers + fuel line), Nod effect, Alert (5 types, chips, buttons, pager), Peek, Toast (single/batch, fold to ear), Digest, Capsule, StageRoot composition | WP-0; WP-3 seams; WP-4 Store/Strings |
| **WP-6** | native-views-deck+cards | `native/Sources/Views/Deck/**`, `native/Sources/Views/Cards/**` | Panel (band, toolbar/lanes/search, sections, needs rows with inline actions, family rows, ladder, ring, member rows, footer meters/hygiene/hints, cheat sheet); Cards (question incl. multi-select and multi-question, approval 4 subjects + danger hold, plan Markdown subset, failure incl. rate limit, result, generic, reply field) | WP-0; WP-3; WP-4 |
| **WP-7** | tests/QA | `test/contract.test.ts`, `test/e2e/**`, `src/demo/**`, `native/Sources/SelfTest/**`, `docs/ACCEPTANCE.md`, `scripts/**` | contract fixtures test; demo scenarios (§10.10); Swift selftest; screenshot scripts (`screencapture -R` per presentation); acceptance runbook with evidence slots; energy measurement script (`top -l`, `ps -o rss`) | all; starts in parallel from WP-0 fixtures |

**Rules:**
- **Contract and tokens are frozen after hour 1.** A WP that needs a contract change asks the lead. The lead updates zod,
  the Swift mirror and the fixtures in one commit.
- **Seams are compiled early.** WP-0 ships stub implementations, so every WP compiles against the real types on day one.
- **One integration owner.** The lead merges in slice order and runs `bb plugin build`, `npx tsc --noEmit`,
  `node --test` and `Domovoy --selftest` before each merge.

### 11.3 Slice order (a usable product exists after each slice)
1. **Bridge + ears:** WP-0, WP-2 skeleton, WP-1 sweep/subscribe/ears, WP-3 windows/shape, WP-4 Store/Bridge, WP-5 Ears.
   Result: real ears from real data.
2. **Question alert → answer:** requests, transient alert, nod + knock, alert chips, question card, ⌃⌥K → `1`.
3. **Approval / plan / failure** with the y/n grammar, the danger hold, deny with a reason, revise.
4. **Families and «Сейчас»:** ladder, roll-up, hoisting, stall, viewport budget.
5. **Peek + panel:** lanes, sections, inline actions, local search, footer meters/hygiene, mark read / archive + undo, open
   in bb.
6. **Итог + digest + quiet + presenting + lock/wake + capsule.**
7. **Polish and acceptance:** a11y, strings audit, energy, selftest, the screenshots against `final-mockup.html`.

### 11.4 P0 acceptance criteria (each needs evidence: a screenshot, a screen recording, a log or a test)

| ID | Criterion (observable) | Evidence | From |
|---|---|---|---|
| **P0-01** | Nothing to show → nothing drawn (screenshot of the notch identical to hardware). Dormant for 60 s: average CPU < 0.5 %, RSS < 60 MB, no monitors installed (debug log). | screenshot, `top`/`ps` log | K-01 |
| **P0-02** | The ears are `N.w + 2E` wide (E 28/36/44, equal on both sides). On this Mac, ear plus shoulder ≤ 51 pt, so the first status item (55 pt) is never covered. The left ear shows the «вам» priority (L1 > L2 > L3); the right ear shows the running-family count + static ring. A 60 s recording with ≥ 5 running agents shows **no ear pixel change** except on fact changes. | screenshot with a measured band, recording | K-02, judges |
| **P0-03** | **Neck rule:** for every unsolicited presentation (alert, toast, digest, peek), the width inside the menu-bar band ≤ the ears silhouette. `Domovoy --selftest` passes for 166×29/M30, 185×32/M33, no notch, and 16″. A screenshot of a live alert on this Mac shows the status items uncovered. | selftest output, screenshot | deck |
| **P0-04** | A new question gives exactly **one** nod (≤ 420 ms, no loop), **one** alert and **one** knock. It is answerable with ⌃⌥K then `1`. `NSWorkspace.frontmostApplication` is the same before and after, and the answer lands in bb. | recording, bb thread | K-03 |
| **P0-05** | With the **Russian** (and Georgian) input source active, `y` / `n` / `1`–`9` / `r` / `o` / `e` work. **⏎ never approves**: ⏎ on an approval card does nothing harmful. | recording | deck, judges |
| **P0-06** | Approval: the buttons equal `availableDecisions` (`⇧Y` only when `allow_for_session` is offered). Deny with a reason = deny + send. An already-resolved request shows «Запрос уже решён в bb». A dangerous command (`git push --force`) needs a 600 ms hold of `y` and has no inline Allow in the alert. | test + recording | K-04, judges |
| **P0-07** | Plan: `y` approves (`allow_once`). `⇧N` + text + ↩ → deny + send, and the card text says both happen. | test + recording | K-05 |
| **P0-08** | A request is never lost: the alert times out or the user clicks outside → the amber count stays → ⌃⌥K opens that request. | recording | K-07 |
| **P0-09** | Families: a 6-child fan-out shows as **1 row** with a 6-segment ladder. Finishing it gives **1 toast and 1 «Готово» cue**; children never chime. A grandchild question is hoisted to «Ждут вас» with a breadcrumb, and ↩ on the family opens that child's card. A single child failure is silent (coral segment only). | demo `fan-out-6` + a live fan-out | K-06, deck |
| **P0-10** | 10 running threads plus a 24-child fan-out fit in **≤ 10 rows** of «В работе». No child appears as a top-level row. | screenshot | live |
| **P0-11** | Hover never opens bb, never marks read (`lastReadAt` unchanged) and never takes focus (frontmost unchanged). | test + log | K-07 |
| **P0-12** | `o` / ⌘-click opens the exact thread (a child opens the child), and bb becomes frontmost. The fallback path is exercised when `activate()` is refused. | recording, log | K-08 |
| **P0-13** | «Сейчас»: an Asana MCP call shows «Asana: {verb} «{object}»»; a Slack send shows «Slack: отправляет ↗». Lines change at most once per 2 s per row. After `stallMinutes` of silence a row says «Молчит N мин · последнее: …». When all running families are silent, the right ear shows an hourglass. | unit tests + screenshot | live, judges |
| **P0-14** | Итог: the toast shows the extracted line (≤ 160 characters) plus facts. 3 completions within 20 s → **one** toast and **one** cue. The toast folds into the left-ear ✓ count. | demo `toast-batch` recording | live, judges |
| **P0-15** | The 1.2 s read gate: marking the thread read in bb within 1.2 s of a new request cancels the nod, alert and cue (the ears still count it). Completion cues are silent while bb is frontmost. | test + recording | judge 2 |
| **P0-16** | Lock ≥ 60 s while 2 requests and 3 completions happen → unlock → **one** «Пока вас не было · N мин» digest and ≤ 1 cue. No individual replays. | recording | K-09 |
| **P0-17** | Тишина (1 h / until morning): no sound, nod, alert or toast. The ears still update and show the moon. Ending quiet shows the digest if anything happened. | recording | K-11 |
| **P0-18** | Presenting mode redacts titles to «Тред · {tag}» and hides questions, commands, Итог and «Сейчас». The ears are unaffected and cues are muted. | screenshot | K-10/judges (manual P0) |
| **P0-19** | Undo: `e` (mark read) and `⇧E` (archive, showing the cascade count) are undone with ⌘Z within 8 s (`markUnread` / `unarchive` on every archived id). A reply can be unsent within 2 s, and a one-press answer within 1.5 s. | test + recording | K-14, judges |
| **P0-20** | Stop needs ⌘. twice within 2 s. A single press shows «Остановить? Нажмите ⌘. ещё раз». | recording | calm |
| **P0-21** | Every visible string exists in RU and EN. Plurals are correct for 1, 2, 5, 11, 21, 22 (and 0, 12, 25, 111). There is no uppercase Cyrillic. No text is below 10.5 pt. Tertiary text contrast ≥ 4.5:1. | selftest + unit tests | K-12, judges |
| **P0-22** | The build is async: `bb domovoy rebuild` returns in < 1 s; a build log exists under `files/native/`. A missing CLT gives the RU `needsConfiguration` message. Only the current hash directory remains (no scratch left over). No CLI handler takes > 2 s. | `bb plugin list` handler stats, `ls` | K-13, island lesson |
| **P0-23** | Contract: the handshake carries `domovoy.v1`. A mismatch → exit 65 → rebuild + a doctor message. All fixtures decode in Swift. | selftest, log | judges |
| **P0-24** | Load: with ≥ 10 active threads for 10 min, detail reads stay ≤ 8/s (status counters); `threads.timeline` and `experimental_headState` are never called; no full re-list more often than 5 min. | `status --json`, log | judges |
| **P0-25** | Hotkey: ⌃⌥K is the default. Setting `ctrl+option+space` is rejected with the RU message. A chord taken by another app is reported in the panel footer and in `doctor`. | screenshot + test | judges |
| **P0-26** | Connection: `bb plugin reload domovoy` → the helper reconnects ≤ 8 s. A stale state shows after 5 s down. There is no alert replay after reconnect (quiet baseline). | recording, log | calm |
| **P0-27** | Meters: the footer shows % used + the reset from `provider-usage-local`. The fuel line appears at ≥ 85 % (amber) / ≥ 95 % (coral) and adds no width. Meters are hidden when the plugin is absent. `force:true` is never used. | screenshot + test | deck, judges |
| **P0-28** | The «Спят» line shows «N живых · M без движения 14+ дн», matching `bb thread list` counts. | screenshot | judges |
| **P0-29** | Accessibility: Reduce Motion → crossfades, and the nod becomes a glint only. VoiceOver reads the ears as «Домовой: 2 запроса ждут ответа; в работе 3 треда». Increase Contrast raises the rim and text. | recording, a11y inspector | calm |
| **P0-30** | Lid closed or no notched screen → a capsule on the main display, never a fake notch. Alerts and the panel appear as detached cards under it. | screenshot | calm |
| **P0-31** | Teardown: disable or reload stops the helper within 5 s. Killing the bb server makes the helper exit on stdin EOF. No orphan process remains (`ps`). | log, `ps` | sdk |
| **P0-32** | Answer races: a request answered in bb while its card is open → submitting shows «Запрос уже решён в bb» and closes the card. No double resolve. | test | judges |

**Criterion → K-ID map (calm):**

| Calm ID | P0 criterion |
|---|---|
| K-01 | P0-01 |
| K-02 | P0-02 |
| K-03 | P0-04 |
| K-04 | P0-06 |
| K-05 | P0-07 |
| K-06 | P0-09 |
| K-07 | P0-08 / P0-11 |
| K-08 | P0-12 |
| K-09 | P0-16 |
| K-10 | P1-01 (fullscreen moved to P1) |
| K-11 | P0-17 |
| K-12 | P0-21 |
| K-13 | P0-22 |
| K-14 | P0-19 |

**P1 acceptance:**
- P1-01: fullscreen rules.
- P1-02: «Там, где работаешь».
- P1-03: free-gap lamp mode.
- P1-04: call quiet (opt-in) excluding own process.
- P1-05: diff viewer.
- P1-06: search tokens + server search.
- P1-07: bulk tidy with undo.
- P1-08: glass look contrast check.
- P1-09: hotkey recorder.
- P1-10: MCP forms.

### 11.5 Scope

**P0** (above): everything in §§3–10 marked P0, built in the slice order of §11.3.

**P1:**
- **Detection:** fullscreen detection and rules (§4.11); «Там, где работаешь» / «Под курсором» display policies; free-gap
  measurement and lamp mode (8 pt lamps, no digits, when `G − 8 < E`).
- **Interaction:** two-finger swipes; the in-panel hotkey recorder.
- **Cards and search:** the unified diff viewer (≤ 400 lines); MCP / plugin form rendering
  (`respond`/`cancel`: boolean, enum, number with bounds, string); search tokens and project chips + `threads.search`;
  the live-detail card (background tasks with stop).
- **Quiet:** quiet hours; the macOS Focus filter (if feasible); call detection (opt-in; CoreAudio
  `kAudioDevicePropertyDeviceIsRunningSomewhere` / `AVCaptureDevice.isInUseByAnotherApplication`, excluding own process);
  automatic presenting detection.
- **Housekeeping:** hygiene bulk archive with undo; the burn-rate forecast; per-project mute honouring bb
  `threadNotifications` levels.
- **Look and accessibility:** the «Стекло» look; «Крупный текст»; haptics.

**P2:**
- **Voice (§10.16):** HUD, push-to-talk, wake phrase, spoken replies.
- **Capture:** quick capture (drop text or a file on the notch → new thread in a chosen project).
- **More options:** one window per display; calendar-aware quiet; optional bb-cloud Итог (after cost approval); custom
  sounds; opt-in global approve keys; a menu-bar extra.
- **Distribution:** stable signing identity; marketplace listing (after a trademark check).

---

## 12. Risks and open questions

| # | Risk | Mitigation |
|---|---|---|
| 1 | **Keyboard in a non-activating panel** (makeKey from the hotkey, RU/Georgian keycodes, IME, paste, I-beam). The speed promise depends on it. | Slice 0.2 first; the fallback is a key-only panel subclass; «Открыть в bb» is always present |
| 2 | **Bringing bb forward** from an accessory helper | Slice 0.3; `openApplication(activates:true)` fallback |
| 3 | **`bb.sdk.subscribe` inside a plugin** unverified; message rate unknown | Slice 0.1; fallback to `bb.events` + `experimental_thread.events` + the 5 min sweep |
| 4 | **Family "settled"** while hidden workflow workers or concurrency queues are alive → false «Готово» or missed completions | root + descendants (incl. hidden) + `queuedWork` + `activity.*`; 2.5 s re-check; **unknown → silent** |
| 5 | **Event volume** with 10+ agents and fan-outs of 24 | viewport-only reads, ≤ 8/s, ≤ 2 concurrent, 1 s per-thread debounce, counters in status (P0-24) |
| 6 | **Menu-bar geometry** on 1352×878 «larger text» (N 166×29, G 55, M 30); auto-hidden menu bar | everything computed at runtime; fixed ears ≤ 44 pt in P0; selftest of the neck rule; lamp mode in P1 |
| 7 | **Hotkey collisions** beyond ⌃⌥Space (launchers, assistants, island's ⌥Space during migration) | validated setting, reserved chords rejected, clash reported in RU; only one global chord |
| 8 | **Two notch overlays** while island still runs at level 26 | `doctor` recommends disabling island for the trial; never automatic |
| 9 | **Duplicate alerts** with bb's desktop banners | `doctor` recommends lowering the channel; never changes bb settings |
| 10 | **Screen-share exposure**: `sharingType = .none` is ignored by ScreenCaptureKit | manual presenting mode in P0; auto in P1 |
| 11 | **Call detection false positives** (dictation tools) and the future own mic | P1 opt-in, own process excluded |
| 12 | **Unverified SDK details**: send-after-deny per provider; `planSteps` emission per provider; `displayStatus:"pending"` meaning the concurrency queue | Slice 0.6; hide plan steps when absent; wait phrase falls back to «В очереди» |
| 13 | **Scope** for one session | vertical slices §11.3; meters and capsule are the last P0 items and the first to slip |
| 14 | **Signing and TCC** reset on rebuild | irrelevant for P0; stable identity before voice and Focus (P2) |
| 15 | **Toolchain**: CLT only; macOS 26 APIs (`glassEffect`) | P0 is black-only; `#available(macOS 26, *)` guards; preflight Swift ≥ 5.10 |
| 16 | **Name as a wake word**: «домовой чат» in everyday speech | measure false accepts; «Слушай, Домовой» fallback |
| 17 | **Battery**: global monitors, an always-on audio engine, never-paused timers, list rebuilds | monitors only while D3–D9 is visible; engine stops after 2 s; Equatable rows; energy check P0-01 |
| 18 | **Swift 6 strict concurrency** across parallel agents | `-swift-version 5`, `@MainActor` UI and store, frozen seams |

---

## 13. Decision log (what came from where)

**Base: calm «Кивок».**

Kept from calm:
- the visual system and the three-hue discipline;
- the principles;
- the state machine and its explicit server transients;
- the nod;
- «Пока вас не было»;
- the presenting mode;
- the safety rules;
- the accessibility rules;
- the K-acceptance IDs (mapped in §11.4).

**Grafted:**

| Source | Ideas taken |
|---|---|
| deck | the neck / shoulders silhouette rule and its selftest; split static ears; the fuel line and footer meters (read-only `getUsage`, `force:false`); the key grammar by keycode (y/n/digits/r/o/e/⇧E/⌘Z/j/k/Tab, `/`); the ladder (shape-coded, sorted done → live → queued → needs → failed); hoisting with ↩ into the child card; dusty **square** project marks; «В ответе есть вопрос»; the versioned wire `/v1/snapshot`, WS patches ≤ 4 Hz, `/v1/intent` → `undoToken` |
| live | ops-aware «Сейчас» (MCP service + Russian verb + object); the outbound ↗; the stall and wait taxonomy («Молчит N мин · последнее», «В очереди: лимит параллельности», «Ждёт N дочерних», Workflow); Итог extraction + facts + 20 s batching + fold into the ear; inline actions on «Ждут вас» rows |
| judge 2 | hit-testing that costs nothing while dormant (HotZone + tracking area; monitors only when visible); audio engine start-on-demand; `threads.archive` / `unarchive` + `experimental_listCascade`; the 1.2 s read gate; P0 display policy = built-in or capsule; hand-written zod + Codable checked by shared fixtures (no codegen); quiet and presenting as runtime state, not settings; `-swift-version 5` |

**Cut:**
- Live's animated ECG ear and the 1 Hz shimmer.
- Calm's stepping orbit dot and its one-fact-only ears.
- Calm's 404 pt strip and Live's 360 pt chin across the menu-bar band.
- Live's detached toast.
- Deck's ⌃⌥Space default.
- Per-kind hues (teal, lavender) and colour for running or stalled work.
- Saturated project dots.
- A provider chip on every row.
- UPPERCASE Cyrillic and text below 10.5 pt.
- Always-on keycaps.
- The diff viewer, MCP forms, swipes, fullscreen detection, «Там, где работаешь», call detection and glass in P0 (all
  moved to P1).
- ⏎ as Allow.
- Three overlapping completion patterns; the toast is the only one.
- About 25 settings each; P0 has 12.
- Per-lane 1/s polling.
- JSON-Schema codegen.
- Live's hotkey "recorder" in bb's settings form; a string setting replaces it (recorder P1 in the panel).

**Changed on purpose versus the judges:**
- The name. «Кивок» survives as the **gesture**, and the product became «Домовой» because of the wake-word concern.
- Meters stay in P0 (judge 1), but they are the last P0 slice, as judge 2 asked to protect scope.
- The 600 ms danger hold stays in P0 (judge 1's key grammar) because it is small and protects the user's
  "nothing is sent without permission" rule.

## Sources
- `research/notch/sdk.md`: SDK surface, measured costs, actions, build and supervise.
- `research/notch/island-study.md`: what users valued, and the failures to avoid.
- `research/notch/landscape.md`: HIG, competitors, anti-patterns, measured geometry on this Mac.
- `research/notch/concepts/{calm,deck,live}.md`: the three concepts.
- Both judge reports (in the orchestration brief).
- Read-only checks on 2026-12-11:
  - SDK `.d.ts`: `threads.archive|unarchive|experimental_listCascade|search`, `ThreadRetryArgs.sendAt`, `toolCall.arguments`,
    `planSteps.steps`;
  - `bb plugin rpc inspect provider-usage-local getUsage`;
  - `defaults read com.apple.symbolichotkeys` (only keys 60 ⌃Space and 61 ⌃⌥Space are enabled);
  - `bb plugin list`.
- Name check (WebSearch):
  - [Domovoy Documentation](https://domovoy.readthedocs.io/en/stable/) (namesake Python Home Assistant framework);
  - [PyPI domovoy](https://pypi.org/project/domovoy/);
  - [Home Assistant community thread](https://community.home-assistant.io/t/domovoy-write-home-assistant-automations-in-pure-type-checked-python/973067);
  - no Mac or agent app named Domovoy/Домовой found in either general query.
