# Landscape: macOS notch / Dynamic-Island apps and agent companions (2024–2026)

Research date: 2026-12-11. Purpose: collect interaction and visual ideas for a new, from-scratch bb notch companion. It supervises 5–20 agent threads and lets the user approve, answer and reply quickly. It must also leave room for a later voice HUD.
Method: WebSearch (standard), WebFetch of vendor pages, READMEs, Apple HIG JSON and forums, plus local probes on the user's Mac (throwaway builds in `/tmp/notch-scratch/`).
Tags: **[P]** primary (vendor docs, README, Apple docs, fetched); **[S]** secondary (reviews, roundups, competitor pages, search summaries; treat as leads); **[M]** measured locally on this Mac (macOS 26.3, Swift 6.3.3, SDK 26.5).
Companion files in this folder: `cheatsheet.swift` (all snippets below; it typechecks with `swiftc -typecheck -swift-version 6`) and `notch-shape-render.png` (the custom `NotchShape` rendered offscreen in 4 states).
Not consulted: the existing third-party island plugin's code (studied separately in `island-study.md`). Nothing here derives from it.

---

## Кратко (RU)

- Рынок «умных чёлок» разделился. С одной стороны — универсальные утилиты: NotchNook, Boring Notch, Alcove, DynamicLake, Atoll, MediaMate (музыка, полка файлов, HUD громкости). С другой — 15+ «агентских» чёлок 2025–2026: Vibe Island, CodeIsland, Notchi, Ping Island, ClaudeNotch, Claude Island/Vibe Notch, AgentPeek и др. Почти все агентские повторяют одно ядро: статус каждого агента, ответ на апрув/вопрос/план прямо в чёлке, точный прыжок в нужное окно, звуки по событиям, учёт лимитов.
- Ценят пользователи четыре вещи: (1) **отвечать на месте**, а не только видеть статус, (2) **точный прыжок** в нужный тред, (3) **тишину**: не будить из-за того, что уже на экране, и «скрываться в полноэкранном режиме», (4) **нативность и экономию батареи**. Ругают: случайные раскрытия при наведении, перекрытие меню и полноэкранного видео, «фальшивую чёлку» на внешнем мониторе, разряд батареи от постоянной анимации, глобальные хоткеи, которые ломают привычные сочетания клавиш, и интерфейс, который со временем надоедает.
- Модель Apple (HIG Live Activities) задаёт словарь: compact (leading + trailing) → minimal (несколько активностей) → expanded. Фон чёрный и непрозрачный, контент «прижат» к сенсору, анимации не дольше 2 с, алерты только для важного, авто-скрытие через 15–30 мин.
- Для bb это значит следующее. Пустая чёлка невидима. Слева показывается «нужно тебе» (счётчик и тип), справа — «работает» (N). При наведении открывается peek с однострочными сводками, по клику или свайпу вниз — карточки с ответами. Дочерние треды сворачиваются под родителя, блокеры любой глубины всплывают наверх.
- Техника (проверено на этом Mac): чёлка шириной 166 pt и высотой 29 pt, строка меню 30 pt, первый статус-айтем справа на 55 pt от чёлки. Нужна `NSPanel` (borderless + nonactivating) на уровне `statusBar+1 = 26`, то есть под всплывающими меню (101). Наведение ловим глобальным монитором мыши (без Accessibility), хоткеи — через Carbon (без Accessibility). Форма — своя `Shape` с вогнутыми «плечами». Тело чёлки чисто чёрное, Liquid Glass только для отделённых пузырей.

---

## 1. Apple's reference model: Dynamic Island + Live Activities

### 1.1 HIG presentations [P] (developer.apple.com/design/human-interface-guidelines/live-activities)
- **Compact** (one activity): two elements, **leading and trailing** the camera. "Design both sides to read as one piece of information", use consistent colour and type, keep them **similarly sized**, "narrow and snug against the camera", "don't add padding", and **link both to the same screen**. Tap opens the app; touch-and-hold expands.
- **Minimal** (several activities): up to 3. One is attached, the others are detached circles or ovals. "Prefer updated information over a static logo" (the Timer shows time remaining).
- **Expanded**: an enlarged compact view. "Keep element placement consistent so the layout expands predictably." "Wrap content tightly around the TrueDepth camera."
- **Alerts**: show the expanded presentation and play a sound. "Alert only for essential updates", "avoid alerting too often", and **don't send push notifications for the same updates** as the Live Activity.
- **Motion**: extending and contracting transitions, **max 2 s**. "When the layout changes, **animate existing elements to their new positions** instead of removing and re-inserting them." In lists, "animate only the element that moves" and fade the rest. Use numeric content transitions for counters.
- **Colour and shape**: background is **black and opaque**, can't be customised. In Dark Mode a **key line** appears around the island; "tint it to match your content". Use `ContainerRelativeShape` and **concentric margins**, inset pills for content blocks, and "don't draw content to the edge". Use large, medium-or-heavier text. A logo goes without a container. "Don't add app elements that draw attention to the Dynamic Island."
- **Numbers (iPhone)**: compact leading/trailing 52.33×36.67 or 62.33×36.67 pt; minimal 36.67–45 wide; expanded 371–408 × 84–160 pt (height grows with content). In limited width everything fits in a 28 pt circle.
- **Lifecycle**: "update only when the underlying content changes". Height grows as information arrives. End immediately when the task ends. A custom dismissal of **15–30 min** is "adequate in most cases". "Prefer one Live Activity with a dynamic layout that rotates through events" over many separate ones.

### 1.2 2025–2026 updates
- **macOS 26 Tahoe** shows iPhone Live Activities in the **Mac menu bar**: "a small icon or a compact view" depending on space. A click opens the expanded (Lock Screen) view, and a second click opens the app through iPhone Mirroring. It can be dismissed with a close button [P support.apple.com/120684; S TechRadar, 9to5Mac]. This is Apple's own template for a **two-click ladder** on the Mac: compact in the bar, then a click-to-expand card, then a click into the app.
- **WWDC26 session 223** [P]: in iOS 27 compact and minimal views also show in landscape. `isDynamicIslandLimitedInWidth` swaps text for an icon. Buttons are App Intents (`LiveActivityIntent`) that appear both in the Lock Screen view and in the **expanded island**. `staleDate` marks outdated content. Guidance: "immediate, glanceable information".
- **macOS 26 menu bar is transparent by default**. "Show menu bar background" is a toggle in System Settings › Menu Bar [S 9to5Mac, iDB]. So a black notch extension sits on top of the wallpaper, not on a grey bar. Black wings are therefore very visible, which is one more reason to keep them narrow and only show them when there is something to say.
- **HIG, menu bar** [P]: "the system hides menu bar extras to make room for app menus"; "you can't ... predict the location of your menu bar extra"; "Avoid relying on the presence of menu bar extras". The menu bar is 24 pt in the HIG, but **30 pt measured on this Mac** [M].

---

## 2. General-purpose notch utilities

| App | Open trigger | Closed / compact | Expanded | Notable | Problems reported |
|---|---|---|---|---|---|
| **NotchNook** (lo.cafe, paid) | Hover: notch "expands slightly". **Click or two-finger swipe down** opens the full panel [S DigitalTrends/search summary] | Album art + waveform on both sides when music plays [S MacStories] | "Nook" widgets (media, calendar, mirror, shortcuts) + "Tray" for files; widgets scroll horizontally [S iMore] | Drag a file onto the notch to expand to AirDrop/Tray [S MacStories] | Battery/CPU drain; dev advised rollback to 1.4.6 [S MacRumors forum]. "Always looks like a notch even on external displays, visually jarring". Now Playing "always visible on top of fullscreen apps" [S MacStories]. Swipe controls unreliable [S] |
| **Boring Notch** (GPL-3, ~11k★) | "Hover over the notch to see it expand" [P README] | Closed notch size from auxiliary areas, default width 185 [P source `sizing/matters.swift`] | Music + visualizer, calendar, file shelf (AirDrop), HUD replacement | One window per screen keyed by display UUID ("showOnAllDisplays"), listens to `didChangeScreenParametersNotification`. Open size 640×190, corner radii opened (top 19, bottom 24) / closed (6, 14). SkyLight window on lock screen [P source] | Not notarized (xattr workaround). "Fixed performance issues causing high CPU" in 2.8 RC1, 2026-09 [S Softpedia changelog] |
| **Alcove** (paid) | Hover/click | Minimal mode (the source of Atoll's "Minimalistic Mode") [P Atoll README] | Live activities, HUDs | "Beautiful animations" [S MacStories Club headline]. **Vertical swipes expand or dismiss activities; sideways swipe = next track** [S ifun.de, reviews]. Lock-screen presence | French review: "less polished than iOS" [S] |
| **DynamicLake Pro** (paid) | "Responds when you hover over or click" [S thesweetbits] | Live activities "visible around the notch area" | Notifications incl. **calls/meetings from Zoom/Meet/Teams while in fullscreen**; quick reply to Messages/WhatsApp [S MacRumors dev post]; DynaDrop/DynaClip file areas | "Finer controls: decide which notifications are shown and how" | Needs Accessibility permission; "minor visual quirks after major macOS updates" [S] |
| **Atoll** (GPL-3) | "One hover away" | Live activities in the closed notch (timer) | Media, timers, system stats, **terminal tab (SwiftTerm)**, LLM usage | "Stays out of the way until you reach for it". Classic-notch or Dynamic-Island look, plus minimalist mode. Extension SDK (AtollExtensionKit / atoll-js) [P README] | — |
| **MediaMate** (paid) | Media/volume/brightness keys | Notch "expands slightly to reveal a slider" | Now Playing HUD | **Per-display style** (iOS-style on an external display, notch style on the built-in one). **Timing rules** for how long the UI stays up and which events expand it. **Hide when a Focus mode is active** [S MacStories] | — |
| **DynamicNotchKit** (lib) | `await notch.expand()` | `DynamicNotchInfo(icon:title:description:)` | Any SwiftUI view | `NSPanel` at `.screenSaver` level, all Spaces, no shadow. **Auto `.floating` style on Macs without a notch**. `notchSize` = screen width minus both auxiliary areas, height = `safeAreaInsets.top`. Fallback 300 pt wide + menu bar height [P README + source summary] | — |

Takeaways for us:
- The best of them use a **3-step ladder**: a closed/compact live activity, then a hover that "grows slightly", then a click or swipe that opens the full panel. A hover that jumps straight to the full panel is where the accidental openings come from.
- **Gestures** feel native when they are trackpad gestures: a two-finger swipe down opens, up closes, sideways steps. Not drags.
- Even notch utilities go **per-display**: a different style on external displays, one window per screen, and "hide in Focus".
- **Performance is the #1 complaint** about polished notch apps. All of them shipped CPU fixes at some point.

---

## 3. Agent notch companions (Claude Code / Codex / multi-agent), 2025–2026

The category grew from one app (Claude Island, mid-2025) to 15+ apps by late 2026 [S vibeisland.app roundup]. Most are **named "*Island"** (Vibe Island, CodeIsland, Ping Island, Open Island, Agent Island, Coder Island, Pi Island, Claude Island). **Naming lesson: avoid "island" and "notch" in our name.**

### 3.1 Vibe Island (commercial, ~$15–20 one-time) [P GitHub README + vendor guides; S reviews]
- States per agent: **working, waiting for input, needs approval, done**.
- **Permission cards**: tool + target + source session. For edits there's a **line-numbered red/green diff with "+3 −1"**. Allow / Deny, shown as ⌘Y / ⌘N in the mockup. Questions show **numbered options ⌘1–⌘3 or free text**. **Plan review renders full Markdown** with approve or feedback.
- **Requests queue, each labelled with its agent and session**. Pending approvals, questions and plans **persist across app restarts and updates**.
- After an action the card shows "✓ Approved". When a task finishes: "**Done — click to jump**". A click jumps to the **exact terminal tab or split pane**, IDE window, or agent-app conversation. The reviewer calls jump-back precision "the standout" [S vibecoding.app].
- Also: background commands and **open local ports** an agent started (open or stop in one click); usage-limit tracking with **reset cards** and pre-exhaustion alerts; SSH remote agents; "under 100 MB RAM, near-zero idle CPU, no Electron".
- On non-notch or external displays: "a compact floating bar at the top center" [S vendor roundup].
- Criticisms [S vibecoding.app]: most agents are **monitor-only**, so you still switch to the terminal. "The interface wore thin over time". One release **enabled global shortcuts by default that overrode shell bindings (Ctrl-U)**. Licence checks phone home.

### 3.2 CodeIsland (wxtsky, MIT) [P README]
- The collapsed bar shows the **agent's latest public output** when no tool is active.
- **Auto-expand configurable separately for approvals and questions**. Settings for **hover delay**, open/close speed, panel size, notch width, font size, reply lines.
- **"Smart suppress"**: no pings when you're already viewing that session. **Completion style: full card or "glance dot"**. Follow-up reminders, session cleanup, silence rules, quiet hours, **mute while away, muted when the screen is locked**.
- Sounds: 8-bit per event. "A failed tool call no longer rings the error sound, **only a turn that dies does**."
- Hotkeys ⌘⇧I toggle, ⌘⇧A approve, ⌘⇧D deny. **Approve and deny are off by default**, and enabled bindings appear as **badges on the card**.
- "**Hides in full screen**", "**steps around menu-bar icons**", display selection, works on notch-less and external displays. Cards show git branch and worktree. Finished replies render Markdown. Group sessions by project or tool.
- Companions: iPhone/Watch mirror to the real Dynamic Island and Lock Screen, plus an **ESP32 desk buddy** that sleeps when agents are idle, types while they work, and waves when approval is needed.

### 3.3 CodeIsland fork by xmqywx (DEV article) [S dev.to/krisying]
- Collapsed: a tiny status indicator. Expanded: session list with **colour-coded terminal tags**, real-time tool tracking, **subagent ⚡ badges with collapsible detail**, a 5h/7d usage bar with reset timers, and a chat-detail view with diffs and "Go to Terminal".
- **AskUserQuestion quick reply**: options as buttons, answer sent into the terminal.
- **Popup suppression** design: "The most annoying thing about notification apps?" is interrupting about something you can already see. Detection granularity varies by terminal (workspace, session, window or tab).

### 3.4 Notchi (sk-ruban, GPL-3) [P README]
- **A pixel mascot per session on a "grass island"** in the notch. Sprite states: idle, working, sleeping, compacting, waiting. Optional emotions from prompt sentiment (needs an API key).
- **Subagents appear as smaller mini-mascots beside their parent**; clicking one opens its own activity feed.
- Click to expand: live activity feed, session time, a usage dashboard (30-day cost chart, quota bars).
- Sounds are optional, custom sounds can be imported, and sounds are "**auto-muted when terminal is focused**".
- Hooks → JSON over a **Unix socket** → event parser → **state machine** → sprite animation. Sparkle updates, 5 languages following the system language.

### 3.5 Claude Island → Vibe Notch (farouqaldori) [P README]
- The original (2025). Hooks in `~/.claude/hooks/` send events over a Unix socket. "Animated overlay that expands from the MacBook notch". Approve/deny from the notch. Chat history with Markdown.
- Includes **Mixpanel analytics** (launch, session started). It went quiet for 4 months, and the roundup says there have been no commits since April 2026 [S]. Lesson: avoid telemetry and avoid single-maintainer fragility.

### 3.6 Ping Island (erha19, OSS) [P site]
- "**Stay compact until a session needs approval, input, review, or intervention**." "Built around the interruptions that break deep work."
- Question cards: options **with a one-line description each** ("Keep shipping — Continue the feature that is already in motion"). Multi-question forms end with a single "**Submit all answers**".
- v0.4 "**Detached Buddy mode**": the buddy sits beside the active window instead of the notch, and prompts appear as side bubbles that "grow from the Buddy". The **clients you want monitored are enabled one by one**.

### 3.7 ClaudeNotch (rawsun007, source-available) [P site]
- "Allow, Deny, or Always-Allow". **Enter to allow, Esc to deny**. "**rm -rf, sudo and force-push need Touch ID or a press-and-hold**"; destructive commands get a different card. The diff shows inside the card.
- Reply to background agents from their row. **Drag a folder onto the notch to start a session**. Up to 12 sessions with branch and spend.
- Live spend, context left, plan-limit reset times, **stop at a budget cap**, "**warns when you'll hit a limit at your current rate**".
- "**Draws on all displays and follows your cursor between them**." Pet mode: "backflips when you boop it". "No app switching, no lost focus".
- Honest positioning: "not useful if you watch short tasks in the terminal or run everything on auto-approve".

### 3.8 Others (brief) [S unless noted]
- **claude-visor**: shows the full command or diff before approving, and supports **deny with feedback** ("use a different approach instead").
- **Agent Island** (dev.to/lzwglory): "keeps state visible **without becoming another window to manage**", because the top of the screen "is already where they check system status". App Store build is "sandbox-safe monitoring".
- **AgentPeek** (session board, dev-server tracking, spend), **CrewTower**, **Pushary Isle** (phone approvals via cloud), **Glint**, **Buddi** (ASCII companion), **NotchClaude** (usage only).
- **Codex / ChatGPT Pets** [P learn.chatgpt.com/docs/pets]: a floating pet above all windows. States are **Running, Needs input (approval/answer/decision), Ready (completed, unread), Blocked (failed)**. "**When several chats have activity, the pet prioritizes them: Needs input, Blocked, Ready, Running**." A bell opens a **thread tray**. Controls under the pet **start a chat by typing or speaking** (⌥Space). Reduced motion gives a still frame. Position persists, and arrow keys and Esc move it. This is the closest existing model for our **future voice mode**.
- **Menu-bar monitors**: Claude Status Bar (animated icon while working, **yellow dot when awaiting permission**), CodexBar (one status item per provider or merged), Perch, cli-usage-bar (reads local transcripts), VibeBar [S GitHub READMEs].
- **Claude Code agent view** (prior research, `../landscape.md` §2.2) [P]: **one-line AI summary per row**, refreshed at most every 15 s. Groups ordered Pinned › Ready for review › Needs input › Working › Completed. **Peek panel** answers choice questions by number. **Agent teams: idle rows auto-hide after 30 s, and more than 3 idle collapse into "N idle agents"**.

### 3.9 Feature matrix (agent companions)

| | Answer in place | Plan review | Queue | Jump precision | Smart suppress | Sounds | Fullscreen | Non-notch | Subagents |
|---|---|---|---|---|---|---|---|---|---|
| Vibe Island | approve, choose, text | Markdown | labelled queue, persists | tab/pane | — | 8-bit per event | ? | floating bar | — |
| CodeIsland | approve, deny, always, multi-Q | — | — | tab/pane | yes | per event, quiet hours, lock-mute | **hides** | yes | — |
| Notchi | quick reply | — | — | — | sound mute on terminal focus | custom | ? | notch only | **mini mascots** |
| Ping Island | approve, answer, multi-Q submit-all | review | — | terminal/tmux/IDE | — | sound packs | ? | detached buddy | — |
| ClaudeNotch | allow, deny, always + Touch ID for destructive | options | — | own window | — | yes | ? | **pill, follows cursor** | — |
| Codex Pets | (opens chat) | — | priority order | thread | — | — | — | floating | — |

---

## 4. What users value and where to do better

Most-valued patterns, in order of how often they recur:
1. **Answer without switching**: approve, choose, reply, review a plan. Monitor-only is the top complaint.
2. **Precise jump** to the exact thread or pane.
3. **Quiet by default**: stay compact until needed, suppress what's already on screen, no error sound for recoverable failures, mute when locked or away.
4. **Glanceable aggregate**: a count plus the most urgent type, readable in under 1 s.
5. **Native and light**: under 100 MB, near-zero idle CPU, no Electron.
6. **Personality, done lightly**: mascots and pets are loved (Notchi, Codex Pets, desk buddies) but must not cost battery or attention.

Gaps nobody fills well, and opportunities for bb:
- **Tree awareness.** 57% of the user's threads are children (depth ≤2, fan-outs ≤24). Only Notchi shows subagents, as mini sprites. Nobody bubbles a **grandchild blocker** up with a breadcrumb, or collapses a 24-child fan-out into one progress row (for example "18/24 ✓ · 2 need you · 4 running").
- **Non-coding ops threads** (Asana, Slack, meetings, in Russian). Everyone assumes terminals, diffs and branches. For ops threads the summary line and the question text matter more than diffs.
- **Full Access mode.** Approvals are rare, so the valuable cards are **questions, plan approvals, child blockers and unread completions**. Design the expanded view around "reply" and "read the result", not around Allow/Deny.
- **Hygiene.** No companion helps archive. The notch could offer gentle, batched hygiene ("7 finished threads read >3 days ago: archive?") in the expanded footer. It must never interrupt.
- **Voice.** Only Codex Pets has speak-to-start. Nobody has a notch-native listening HUD. Reserve the slot now.

---

## 5. Top 20 ideas to adopt (with sources)

1. **A four-state presentation ladder**: *dormant* (nothing to show: shape equals the physical notch, invisible) → *compact* (narrow leading and trailing wings) → *peek* (hover: grows down to one-line rows) → *expanded* (click or two-finger swipe down: cards). Sources: HIG compact/minimal/expanded; NotchNook "expands slightly" on hover, click or swipe for the full view; macOS 26 menu-bar Live Activities click-to-expand.
2. **Leading = "needs you", trailing = "working"**, designed as one unit and similarly sized (HIG). Leading shows an attention glyph by type (? question, ✓ plan, ⛔ blocker, ! approval) plus a count. Trailing shows a running count with a slow progress ring. Unread completions are a small dot, not a wing (CodeIsland "glance dot").
3. **Priority order everywhere**: Needs input › Blocked/Failed › Ready (unread) › Running. The compact view shows only the top class. Source: Codex/ChatGPT Pets priority; Claude Code agent view grouping.
4. **Stay invisible until needed.** With no attention items and nothing running, collapse to the hardware notch. Never animate idle. Sources: Ping Island "stay compact until…"; Atoll "out of the way until you reach for it"; HIG "update only when content changes".
5. **Answer in place** with three card types:
   - Question: numbered options ⌘1–9, each with a one-line description, plus a free-text field.
   - Plan: scrollable Markdown, then Approve or "Reply with changes".
   - Approval: Allow, Deny, or Allow for this thread.
   Sources: Vibe Island, Ping Island, CodeIsland, ClaudeNotch.
6. **A labelled request queue with a pager** ("2 of 5 · Asana-sync › child 3"), handled one at a time. Pending items survive helper restarts (state lives in bb, not the helper). Source: Vibe Island.
7. **Reply and deny with reason** in one field. ⌘⏎ sends a reply, ⏎ confirms the default option. Sources: claude-visor deny-with-feedback; Ping Island "Submit all answers" for multi-question forms.
8. **Guarded destructive approvals**: press-and-hold (or Touch ID later) for rm -rf, sudo, force-push, "send external message". Use a different card colour. Source: ClaudeNotch.
9. **Smart suppress**: no sound or auto-expand for a thread the user is currently viewing in bb; mute sounds while bb is frontmost on that thread; mute when the screen is locked or the user is away. Sources: CodeIsland, Notchi, dev.to xmqywx; bb already suppresses notifications for the focused thread.
10. **Precise jump**: a row click deep-links to the exact bb thread. For a child blocker it opens the child with a parent breadcrumb. "Done — click to jump" on completion cards. Sources: Vibe Island, CodeIsland.
11. **Tree roll-up**:
   - Children sit under their parent as a mini progress row ("18/24 ✓ · 2 need you").
   - Blockers from any depth hoist to the top with a breadcrumb.
   - Idle children auto-hide after ~30 s, and more than 3 idle collapse to "N idle".
   Sources: Notchi mini-mascots; Claude Code agent teams.
12. **A one-line "now" summary per row**: latest tool or last assistant sentence, truncated, throttled to ≤1 update per ~10–15 s per row. Sources: Claude Code agent view (Haiku summary, ≤15 s); CodeIsland collapsed bar shows latest output.
13. **Unread completions decay**: show as a dot or row; "Mark all read" sits in the expanded view; completions auto-dismiss from the notch after 15–30 min (they stay in bb). Sources: HIG dismissal guidance; Codex "Mark all as read".
14. **Sparse, distinct sounds and an optional haptic**:
   - Three sounds at most: needs-you, completed batch, a turn died. No sound for recoverable tool failures.
   - Quiet hours and "hide in Focus".
   - A haptic tick on open (Force Touch trackpad only).
   Sources: CodeIsland; HIG "alert only for essential updates"; MediaMate Focus filter; iamzachmoore notch haptics.
15. **Trackpad gestures on the notch**: two-finger swipe down opens and up closes; horizontal swipe pages the request queue; scrolling inside the cards scrolls. Sources: NotchNook, Alcove, iamzachmoore (scroll opens and closes).
16. **Keyboard-first expanded view without stealing focus**:
   - One global hotkey (with ⌘ or ⌃) opens the panel focused on the top request.
   - Inside: ⏎, ⎋, ⌘1–9, Tab, ⌘⏎.
   - Global approve and deny are **off by default**, and active bindings show as badges.
   Sources: CodeIsland; the Vibe Island Ctrl-U lesson; Codex Pets ⌥Space.
17. **Display policy**: on the built-in notched display, attach to the notch. On external or notch-less displays use a **floating pill**, never a fake notch. Offer "follow cursor between displays" as an option. Sources: MacStories critique of NotchNook; Vibe Island floating bar; DynamicNotchKit `.floating`; ClaudeNotch; MediaMate per-display styles.
18. **Fullscreen and screen-share courtesy**: in fullscreen Spaces, drop to the dot-only minimal state (or hide). Add a "presenting" mode that hides text (titles and summaries become "3 need you") while screen sharing or by hotkey. Sources: CodeIsland "hides in full screen"; MacStories complaint about NotchNook over fullscreen video. `sharingType = .none` is **not** a reliable capture blocker on macOS 15+ [P Apple DTS forum].
19. **One companion, not N sprites**: a single small pixel creature whose mood is the aggregate state (sleeping / working / waving for you / sad on failure). It animates only while something is running and the panel is visible, and shows a still frame under Reduce Motion. Sources: Codex Pets (still frame on reduced motion); Notchi; CodeIsland desk buddy. Our own sprite and style, no borrowed assets.
20. **Quick capture and a voice slot**: drop text or a file on the notch, or press the hotkey, to start a new bb thread in a chosen project. Reserve the leading slot for a future mic and listening state ("type or speak" like Codex Pets). Sources: ClaudeNotch drag-folder-to-start; Codex Pets start-by-typing-or-speaking.

Bonus (lower priority):
- **Usage and limit chip** in the expanded footer: Codex quota, Claude reset time, "at current rate you'll hit the limit at 17:40". Sources: Vibe Island, ClaudeNotch, Notchi; bb's provider-usage-local plugin.
- **Gentle hygiene card** (no source does this).
- **A tinted key line**: a 0.5–1 pt stroke in the attention colour so the black shape reads on dark wallpapers under the transparent Tahoe menu bar. Source: HIG Dark Mode key line.
- **Stale indicator** when the bb connection drops. Source: WWDC26 `staleDate`.

---

## 6. Ten anti-patterns

1. **A hover that fully expands with no dwell or intent check.** The notch sits next to menu items people aim for, so a bare hover causes accidental big panels. Instead: hover gives a small peek after a ~150 ms dwell; a click or swipe gives the full view; mouse exit has a grace period of about 300–400 ms. (NotchNook's "expands slightly" is the right instinct.)
2. **Covering the menu bar or its menus.**
   - Wide compact wings hide the status items closest to the notch. Measured here: the first status item is only **55 pt** right of the notch [M].
   - A `.screenSaver` level draws over the pop-up menus those items open.
   - Keep wings ≤ ~40 pt, use the free gap measured at runtime, and set the level below `popUpMenu`.
3. **A fake notch on displays that have none** ("visually jarring", MacStories).
4. **Sitting over fullscreen video or presentations** (MacStories on NotchNook). Detect fullscreen and drop to minimal.
5. **Constant rendering**: visualizers, `repeatForever` animations, timers, polling. Reports: NotchNook battery complaints (rollback advised); Boring Notch high-CPU fix; a Setapp case study (one notch row: 26.5% → 10.4% CPU only after culling off-screen items and skipping redundant rebuilds); iamzachmoore (media polling "hurts performance"). Be **push-driven** and render only on change.
6. **Alert fatigue**: a sound or expansion for every completion or tool error, and duplicate OS notifications for the same event (HIG: don't duplicate). The rule is to alert only for "needs you", batch completions, and ring only on turn death.
7. **Hijacking keys**: global shortcuts on by default, or Option/Shift-only combos (rejected on macOS 15.0–15.1 [P Apple forum]; collide with Russian layout typing). Vibe Island broke Ctrl-U in shells.
8. **Stealing focus or activating the app** when a card appears. An activating window can even **kick a fullscreen app out of its Space** [P Apple forum]. Use a non-activating panel and take key status only when the user clicks into a text field.
9. **Monitor-only or a "Swiss-army notch"**:
   - Showing status you can't act on forces a context switch ("interface wore thin").
   - Piling on media, shelf, weather and mirror dilutes the one job.
   Stick to agent supervision plus quick capture and, later, voice.
10. **Fragile or opaque plumbing**:
   - Hard-coded notch sizes (Boring Notch defaults to 185 pt; this Mac's notch is **166 pt** [M]).
   - Telemetry (Claude Island's Mixpanel).
   - Licence phone-home, unsigned builds needing `xattr`, single-maintainer abandonment.
   - Liquid Glass everywhere: glass-on-glass, continuous glass animation; one community report claims about 13% vs 1% battery on iOS [S].

---

## 7. Implementation cheat-sheet (macOS 14–26, AppKit + SwiftUI)

All code is in `cheatsheet.swift` (original code, typechecked under Swift 6 strict concurrency against the macOS 26.5 SDK).

### 7.1 Measured on this Mac [M]
```
Built-in Retina Display  frame 1352×878 pt @2x
safeAreaInsets.top = 29         menu bar height (frame.maxY - visibleFrame.maxY) = 30
auxiliaryTopLeftArea  = x 0…593,   y 849, h 29
auxiliaryTopRightArea = x 759…1352, y 849, h 29   → notch = x 593…759, width 166 pt
first status item (layer 25) starts at x 814      → free gap right of notch = 55 pt
NSWindow.Level: normal 0 · floating 3 · modalPanel 8 · mainMenu 24 · statusBar 25 ·
                popUpMenu 101 · overlay 102 · help 200 · screenSaver 1000 · assistiveTechHigh 1500
```
On macOS 26 every status-item window was owned by "Control Centre" in `CGWindowListCopyWindowInfo` [M]. Bounds and layer are usable to find the free gap. Window *names* may need Screen Recording permission; check bounds-only behaviour in a fresh helper that has no permission.

### 7.2 Notch geometry
```swift
let f = screen.frame
if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea, screen.safeAreaInsets.top > 0 {
    let h = screen.safeAreaInsets.top
    notchRect = CGRect(x: l.maxX, y: f.maxY - h, width: r.minX - l.maxX, height: h)  // global, bottom-left origin
} else { /* notch-less: floating pill centred at top, height = max(menuBarHeight, 24) */ }
```
- The auxiliary areas exist on macOS 12+ and are `nil` when the top isn't obscured [P Apple docs].
- Prefer the built-in display: `CGDisplayIsBuiltin(displayID) != 0`.
- Recompute on `NSApplication.didChangeScreenParametersNotification`, which covers scaling changes, lid open/close and display hot-plug.
- Never hard-code sizes. Scaled resolutions change points per notch.

### 7.3 The panel
```swift
final class NotchPanel: NSPanel {
  init(frame: CGRect) {
    super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    isFloatingPanel = true
    level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)   // 26: above menu bar, below pop-up menus (101)
    collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    isOpaque = false; backgroundColor = .clear; hasShadow = false
    isMovable = false; hidesOnDeactivate = false; animationBehavior = .none
    becomesKeyOnlyIfNeeded = true
  }
  override var canBecomeKey: Bool { true }    // lets a reply field take focus without activating the app
  override var canBecomeMain: Bool { false }
}
final class FirstMouseHostingView<V: View>: NSHostingView<V> {
  override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }   // first click acts even though panel isn't key
}
```
- Make the helper a **UI-less agent**: `LSUIElement = YES` or `NSApp.setActivationPolicy(.accessory)`. Then it has no Dock icon and no app menu. Launch at login via `SMAppService.mainApp.register()` (macOS 13+).
- **Level choice**: DynamicNotchKit uses `.screenSaver`. An Apple forum reply reports `.screenSaver` stays above fullscreen Safari, QuickTime and YouTube on macOS 26. The cost is that it also covers menus and system UI. Start at 26 and **test on fullscreen Spaces**. Raise only if `.fullScreenAuxiliary` at 26 isn't enough, and stay below 101 if possible.
- **Never resize the window during animation.** Size it once to the largest presentation (expanded plus shadow padding) and animate the SwiftUI shape inside it. Boring Notch does this (window = open size + shadow padding), and so did iamzachmoore ("spans the full top so it doesn't resize during animations").
- Text input: `.nonactivatingPanel` "can receive keyboard input without activating the owning app" [P Apple docs]. A known glitch is that the I-beam cursor can go missing after re-show (GitHub NonActivatingPanelIssue). Test Russian IME input.

### 7.4 Hover and click-through without Accessibility
- **Key insight: the physical notch rectangle is dead space.** No menu item or status item can live there. So the dormant/compact panel can be mouse-interactive over `notchRect` (plus the wings) **without blocking anything**. Everything else stays click-through.
- Global **mouse** monitors need no permission. Only key events require Accessibility: "Key-related events may only be monitored if … trusted for accessibility" [P Apple docs]. Monitors are observe-only and don't fire for your own app's events, so add a local monitor too.
```swift
NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { _ in check() }
NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { e in check(); return e }
func check() { let inside = hotRect.contains(NSEvent.mouseLocation); if inside != wasInside { wasInside = inside; onChange(inside) } }
```
- Publish **only on transitions**. Toggle `panel.ignoresMouseEvents = !(inside || presentation == .expanded)`. Tracking areas don't fire while `ignoresMouseEvents` is true, which is why monitors drive this.
- Timings (our proposal, to tune in a prototype): peek dwell 120–180 ms; exit grace 300–400 ms; no auto-expand while the mouse is moving fast across the top edge (velocity gate).

### 7.5 Shape and motion
```swift
struct NotchShape: Shape {
  var topRadius: CGFloat; var bottomRadius: CGFloat
  var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { .init(topRadius, bottomRadius) } set { topRadius = newValue.first; bottomRadius = newValue.second } }
  func path(in r: CGRect) -> Path { /* concave quad-curve shoulders at top, convex corners at bottom — see cheatsheet.swift */ }
}
// usage
NotchShape(topRadius: expanded ? 14 : 6, bottomRadius: expanded ? 26 : 12)
  .fill(.black)
  .frame(width: size.width, height: size.height)
  .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.38, bounce: expanded ? 0.18 : 0.08), value: presentation)
```
- See `notch-shape-render.png`: dormant 166×29, compact +34 pt wings, peek, and expanded 560×240, all with radii that hand off smoothly.
- For reference, Boring Notch's radii are closed (top 6, bottom 14) and open (19, 24) [P].
- Morph content with `matchedGeometryEffect` inside **one** view tree. Keep leading and trailing elements as the *same* views that move into the expanded header (HIG: "animate existing elements to their new positions"). Use `.contentTransition(.numericText())` for counts. Cap every transition under 2 s (HIG); aim for 0.3–0.45 s springs.
- Respect `accessibilityReduceMotion`: crossfade instead of spring, and show a still sprite.

### 7.6 Black vs Liquid Glass (macOS 26)
- The **notch-attached body must be pure black**. It has to read as the hardware, and Apple's own island is "black opaque" with a non-customisable background [P HIG]. Glass around a physical black cutout looks like a hole.
- Use **Liquid Glass only for detached elements**: toast bubbles under the island, a settings window, and a future voice "listening" bubble.
```swift
if #available(macOS 26.0, *) { content.glassEffect(.regular, in: Capsule()) } else { content.background(.ultraThinMaterial, in: Capsule()) }
```
- Glass rules [P WWDC25 310 / S LiquidGlassReference]:
  - Put several glass elements in one `GlassEffectContainer(spacing:)`. Glass can't sample glass.
  - Morph between them with `glassEffectID(_:in:)`.
  - Use `.identity` to toggle glass cheaply.
  - Avoid continuous animation on glass.
  - Honour Reduce Transparency.

### 7.7 Energy
- **Push, don't poll.** The bb plugin streams state changes to the helper over a local socket or stdio. The reference agent apps use hooks → Unix socket → state machine. Coalesce UI updates to ≤ 4 Hz and summaries to ≤ 1 per 10–15 s per row.
- Animate only when visible *and* working: `TimelineView(.animation(minimumInterval: 1/8, paused: !(working && visible)))`. A sprite at 8 fps is plenty, and nothing animates in dormant state.
- Pause on `NSWorkspace.screensDidSleepNotification`, on lock, and when the panel is occluded (`window.occlusionState`). Lower effects under `ProcessInfo.processInfo.isLowPowerModeEnabled`.
- Use Equatable row views, cache fonts and images, render only visible rows, and never rebuild the whole list per tick (Setapp case study).
- Budget, to verify with Activity Monitor and Instruments: idle **~0% CPU**, under 60 MB RSS, zero wakeups per second when dormant.

### 7.8 Global hotkeys without Accessibility
- Use Carbon `RegisterEventHotKey` (full code in `cheatsheet.swift`). It needs no permission and is sandbox-compatible. sindresorhus/KeyboardShortcuts wraps it and provides a recorder UI.
- `kEventHotKeyReleased` also exists, which gives **push-to-talk** later without Accessibility.
- Include ⌘ or ⌃. Option/Shift-only hotkeys failed on macOS 15.0–15.1; Apple said this was fixed in 15.2, with later user reports of regressions [P Apple forum 763878].
- A Carbon hotkey only fires if the frontmost app doesn't consume the key [S].

### 7.9 Multi-display, Spaces, fullscreen
- Choose a policy: `built-in only` (default), `follow cursor`, or `all displays`. With all displays, run one panel per screen keyed by display UUID, as Boring Notch does.
- Fullscreen detection is heuristic. Options:
  - KVO `NSApp.currentSystemPresentationOptions` (contains `.fullScreen` when the active app is fullscreen; reported, verify).
  - Combine `NSWorkspace.activeSpaceDidChangeNotification` with a `CGWindowList` bounds check.
  - Apple forum: "comparing window size to screen size doesn't work on MacBook with notch, or the menu bar is set to auto-hide".
- Screen sharing: there is no public API to block capture on macOS 15+, and `sharingType = .none` is ignored by ScreenCaptureKit [P DTS forum]. Offer a manual or auto "presenting" mode that redacts text.

### 7.10 Sounds, haptics, focus
- `NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)` works only on Force Touch trackpads and respects user preferences [P].
- Use short custom sounds (`NSSound`) with volume and quiet hours. Respect Focus by letting users hide in Focus. MediaMate does this through **Focus Filters** (`SetFocusFilterIntent`).

### 7.11 Voice-ready architecture (build later, reserve now)
- Model presentation as `dormant | compact | peek | expanded`, plus a separate **overlay channel** `listening | thinking | speaking` that can attach to any state. Example: compact wings show a live mic level on the leading side.
- Keep audio capture, wake word and TTS in a separate module or process with its own `NSMicrophoneUsageDescription`. The notch UI only renders levels and transcripts pushed to it.
- Push-to-talk = Carbon hotkey pressed and released. An always-on wake word means the mic privacy indicator is always lit plus a continuous energy cost, so make it opt-in and pause on battery or lock.
- The reply field and the voice transcript feed the same "send to thread" action, so voice later is just another input source.

---

## 8. Open questions to settle in a prototype
1. Does level 26 + `.fullScreenAuxiliary` show over fullscreen Spaces on macOS 26.3, or is a higher level needed?
2. Is `CGWindowList` bounds for status items readable without Screen Recording permission in a fresh helper? This decides whether "measure the free gap" is viable or we need fixed narrow wings.
3. Wings vs chin: wings cover menu-bar real estate, while a chin below the notch covers window toolbars, and macOS 26 centres many toolbar items. Prototype both with real apps (Safari, bb).
4. Text entry in the non-activating panel: IME (Russian), I-beam cursor, and paste.
5. Hover dwell, exit grace and velocity-gate values. Test with the user's real menu bar.

---

## Sources

Apple
- HIG Live Activities: https://developer.apple.com/design/human-interface-guidelines/live-activities (fetched via https://developer.apple.com/tutorials/data/design/human-interface-guidelines/live-activities.json)
- HIG Menu bar: https://developer.apple.com/design/human-interface-guidelines/the-menu-bar
- WWDC26 session 223 "Live Activities essentials": https://developer.apple.com/videos/play/wwdc2026/223/
- WWDC25 310 (AppKit new design, NSGlassEffectView): https://developer.apple.com/videos/play/wwdc2025/310/
- iPhone Live Activities on Mac (Tahoe): https://support.apple.com/en-kz/120684 ; https://www.techradar.com/computing/mac-os/one-of-my-favorite-iphone-features-arrives-on-the-mac-with-tahoe-and-i-cant-stop-using-it
- NSScreen.auxiliaryTopLeftArea: https://developer.apple.com/documentation/appkit/nsscreen/auxiliarytopleftarea-uglc
- NSEvent.addGlobalMonitorForEvents: https://developer.apple.com/documentation/appkit/nsevent/addglobalmonitorforevents(matching:handler:)
- NSPanel.becomesKeyOnlyIfNeeded / nonactivatingPanel: https://developer.apple.com/documentation/appkit/nspanel/becomeskeyonlyifneeded ; https://developer.apple.com/documentation/appkit/nsnonactivatingpanelmask
- NSHapticFeedbackManager: https://developer.apple.com/documentation/appkit/nshapticfeedbackmanager
- Forum: RegisterEventHotKey Option/Shift on Sequoia: https://developer.apple.com/forums/thread/763878
- Forum: overlay above fullscreen / non-activating panel: https://origin-devforums.apple.com/forums/thread/826308
- Forum: sharingType none vs ScreenCaptureKit: https://developer.apple.com/forums/thread/792152
- Forum: fullscreen detection: https://developer.apple.com/forums/thread/792917 ; currentSystemPresentationOptions: https://developer.apple.com/documentation/appkit/nsapplication/currentsystempresentationoptions
- Tahoe menu bar background toggle: https://9to5mac.com/2025/06/23/macos-tahoe-26-beta-2-includes-toggle-to-restore-menu-bar-background/

Notch utilities
- NotchNook: https://www.imore.com/apps/mac-apps/this-dollar25-app-gives-my-macbook-pro-a-dynamic-island-and-it-was-worth-every-penny ; https://digitaltrends.com/computing/macbook-notch-redeemed ; https://forums.macrumors.com/threads/notchnook.2463695/ ; https://setapp.com/apps/notchnook
- NotchNook + MediaMate review: https://www.macstories.net/reviews/notchnook-and-mediamate-two-apps-to-add-a-dynamic-island-to-the-mac/
- Boring Notch: https://github.com/TheBoredTeam/boring.notch ; source https://raw.githubusercontent.com/TheBoredTeam/boring.notch/main/boringNotch/boringNotchApp.swift ; https://raw.githubusercontent.com/TheBoredTeam/boring.notch/main/boringNotch/sizing/matters.swift ; changelog https://mac.softpedia.com/progChangelog/Boring-Notch-Changelog-143461.html
- Alcove: https://www.ifun.de/alcove-bringt-das-dynamic-island-auf-den-mac-246561/ ; https://alternativeto.net/software/alcove/about ; https://www.macstories.net/club/alcove-an-excellent-notch-utility-with-beautiful-animations
- DynamicLake Pro: https://thesweetbits.com/tools/dynamiclake-review/ ; https://forums.macrumors.com/threads/i-made-dynamic-island-notifications-with-quick-reply-for-macos.2431579
- Atoll: https://raw.githubusercontent.com/Ebullioscopic/Atoll/main/ReadMe.md
- DynamicNotchKit: https://github.com/MrKai77/DynamicNotchKit (Utility/DynamicNotchPanel.swift, NSScreen+Extensions.swift)
- iamzachmoore "dynamic notch" build notes: https://iamzachmoore-website.pages.dev/posts/dynamic-notch
- Setapp notch-app CPU case study: https://setapp.com/tech-talks/reduce-notch-app-cpu-usage

Agent companions
- Vibe Island: https://github.com/vibeislandapp/vibe-island ; https://vibeisland.app/guides/approve-ai-agent-permissions-from-notch/ ; https://vibeisland.app/best-ai-agent-notch-apps/ ; review https://vibecoding.app/blog/vibe-island-review
- CodeIsland (wxtsky): https://github.com/wxtsky/CodeIsland
- CodeIsland fork article (xmqywx): https://dev.to/krisying/i-turned-my-macbooks-notch-into-a-control-center-for-ai-coding-agents-2o57
- Notchi: https://github.com/sk-ruban/notchi (README raw)
- Claude Island / Vibe Notch: https://github.com/farouqaldori/claude-island
- Ping Island: https://erha19.github.io/ping-island
- ClaudeNotch: https://rawsun007.github.io/claude-notch/
- Agent Island: https://dev.to/lzwglory/i-built-a-macos-notch-workspace-for-local-ai-coding-agents-9h8
- ChatGPT/Codex Pets: https://learn.chatgpt.com/docs/pets?surface=app ; https://www.hongkiat.com/blog/codex-pets-custom-hatch-guide/
- Menu-bar monitors: https://github.com/m1ckc3s/claude-status-bar ; https://github.com/sibbl/CodexBar ; https://github.com/ik-labs/perch ; https://github.com/svenedik/cli-usage-bar
- Prior bb research: ../landscape.md (Claude Code agent view, agent teams), ../bb-inventory.md

Implementation references
- Liquid Glass reference: https://github.com/conorluddy/LiquidGlassReference
- Floating panel (Cindori): https://cindori.com/developer/floating-panel
- Non-activating panel text focus: https://gist.github.com/sarunw/26725860e3ac318971b7bc84a54d14b7 ; https://www.github.com/PitNikola/NonActivatingPanelIssue
- KeyboardShortcuts: https://github.com/sindresorhus/KeyboardShortcuts
- Carbon hotkeys without Accessibility: https://dev.to/quicopy/the-macos-global-shortcut-that-wont-fire-in-zed-when-a-23-year-old-carbon-api-meets-a-self-drawn-24o9
