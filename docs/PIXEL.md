# Read the notch

[Home](../README.md) · [Screen selection](HAND.md) · [Display fit](GEOMETRY.md)

Hover over the character to see what your BB agents are doing. Click a row to open a short conversation. The compact strip keeps a stable place for each parent thread, even when several child agents are running.

![A hover preview with three active threads](media/peek.png)

## Read a signal

A segment represents one root thread and its children. Segment order follows thread IDs. Changing a tab, pinning a row or receiving an update leaves the order alone. When a family has several signals, the highest priority wins.

| Priority | Color | Meaning | What to do |
| --- | --- | --- | --- |
| 1 | Yellow | A pending request, including a question from a child | Open the oldest request in that family |
| 2 | Red | A failure reported for the family | Read the error and decide whether to retry |
| 3 | Green | An unread result | Review the final answer |
| 4 | Ice silver | Running, queued or waiting | Hover for details |

A past failure in a child’s history does not turn its parent red. The initial result window is 30 minutes. A visible result can remain until read or until its state changes, while it is still in the snapshot. The helper sees up to 60 active families and up to 500 pending requests. Requests can surface outside the first 60 families. Aggregate counts cannot reconstruct missing thread IDs.

The right side shows the highest-priority status across the threads. A question mark bounces, an error sign shakes twice, a check draws once and three silver dots pulse in sequence. The strip uses equal-width segments. The shimmer shows activity, never a percentage. With a stale connection the character dims, the outline becomes dashed and the strip disappears.

## Clicks and shortcuts

| Action | Result |
| --- | --- |
| Hover over the character or strip | Show the quick preview and status labels |
| Click the character | Open the panel |
| Click a segment | Select its row |
| ⌘-click a segment | Open the matching BB thread, including the author of a child question |
| Click a preview row | Read recent messages and final answers in place |
| ⌘-click a preview row | Open the full thread in BB |
| Control + Option + K | Open the oldest pending request or the panel |
| Drag the character | [Capture an element or area](HAND.md) |
| ⌥-click the character | Reopen the latest area task |

When the strip is visible, an 11-point band makes the one-point line easier to hit. Highlighting stays in place as the pointer enters the list. Questions and failures take precedence. Active work stays ordered by start time.

![Full panel with waiting, working and completed threads](media/threads.png)

## Choose a character

Right-click the notch or open **⋯** in the panel. Select **Character** and choose **Mario** or **Venom**. The check marks the current choice. It takes effect immediately and stays on this Mac. Both choices share the same data, click targets and signal settings.

- **Mario** is the default. The sprite jumps every 560 ms while a question or failure needs attention. A new unread result triggers a single 480 ms jump. A glove follows the pointer during selection.
- **Venom** uses narrowed eyes at rest, silver fangs for activity, a yellow question mark for input and a red spike for failure. A new result triggers a quick lick, a glint and a check. During selection the tongue follows the pointer. A solid frame identifies a precise target and a dashed frame identifies a window.

New results during a higher-priority alert do not queue an extra animation. On a display without a camera cutout the character sits in the middle of a capsule. Its strip carries the signals without a separate right-side badge.

![Capsule preview on a display without a camera cutout](media/capsule.png)

## Reduce interruptions

**Quiet** suppresses sounds, nods, alerts and toasts while status continues to update. **Presenting** also hides thread text. Use **Reduce Motion** for steady indicators. Increased contrast uses system symbols where needed. Open cards, sleep, power saving and disconnection can pause motion.

The [pixel tokens](../native/Sources/Design/Tokens.swift) define the palette. Working segments move together between ice blue `#B8E7FF` and white over four seconds. On sRGB displays the other colors are close to `#FFF700`, `#FF574D` and `#00FF5D`. The strip uses sharp gaps to keep neighbors distinct.

## Preview with fictional data

With Domovoy running, `bb domovoy demo question` temporarily displays a sample question. Use `bb domovoy demo off` to return to live data. Demo choices do not resolve real requests.

For a standalone preview, run `scripts/pixel-preview.sh` and open `.build/PixelPreview.app`. Its transport is a dry run. For offscreen checks, build the helper and run the following from the repository root.

```sh
native/build.sh --werror
APP=.build/Domovoy.app/Contents/MacOS/Domovoy
"$APP" --selftest --only pixel
"$APP" --render src/contract/fixtures/snapshot-busy.json .build/pixel --geometry all --modes pixel
"$APP" --render src/contract/fixtures/snapshot-busy.json .build/alternate --character venom --geometry all --modes pixel
```

The [conversation layout check](../scripts/conversation-layout.sh) covers both characters with delayed messages of different lengths. For implementation details, see the [wire contract](../src/contract/v1.ts) and [thread classification](../src/model/classify.ts).
