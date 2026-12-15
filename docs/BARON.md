# Baron and the leash

[Current controls](PIXEL.md) · [Initial design](SPEC.md) · [Historical tests](ACCEPTANCE.md)

**Archived design.** This revision introduced a dog to the left of the camera, a single count on the right and a thin strip below. It changed the native compact layout described in §4.2. The TypeScript plugin, `domovoy.v1`, fixtures, settings and expanded views stayed the same.

The sample Mac had a 166 × 29 pt cutout, a 30 pt menu bar and 28 pt on each side. The strip spanned 154 pt. All numbers here describe that prototype.

## Reading the badge

The first matching row wins. The number counts only the category shown.

| Condition | Symbol | Count and source |
| --- | --- | --- |
| Disconnected for over five seconds | Cross | No count when `Store.conn == .stale` |
| Waiting for input | Oldest request’s question mark, raised hand, checklist or editor | All `requests`, matching `ears.left.needs` |
| Root failure | Warning triangle | `counts.failed` |
| Unread result | Checkmark | `counts.done` |
| Active family | Progress ring, or hourglass if all have stalled | Working families from `ears.right` |

Each symbol has a distinct outline. Amber, mint, coral and white reinforce the meaning. The checkmark stays until the result is read. The decay setting still affects `ears.left.done`. Two digits widen both sides to 36 pt and `99+` widens them to 44 pt.

Quiet mode replaces the work ring with a moon. With `showWork = hover`, work alone leaves the notch clear until hover. On an external display the dog remains a hover target. Other signals appear immediately. The strip accepts clicks during the nod.

## Poses and reactions

| State | Pose |
| --- | --- |
| Idle or background work | Relaxed ears, looking forward |
| Pinned work | Looking down at the segment |
| Request | Head tilted 16° toward the badge |
| Unread result | The ear next to the cutout rises |
| Both request and result | Tilt with one raised ear |
| Failure | Flattened ears, looking at the badge |
| Disconnected | Turned away at 40% opacity |
| Quiet and idle | Eyes closed |

An incoming request immediately changes the badge. The head turns once and a pulse travels from the relevant segment to the badge in 0.4 seconds. A new result produces two ear flicks and leaves one ear up. If both arrive together, the request takes priority and the ear rises without flicking.

The first snapshot after connecting sets a baseline. Events received with a panel or card open do not replay when it closes. Nearby pointer movement shifts only the pupils, by up to 2.6% of the character’s size. Hovering directly over Baron produces a squint and smile. The existing `MouseRouter` supplies the samples.

Quiet, Reduce Motion, Low Power Mode, presentation mode and disconnection suppress movement. The badge, count, pose and segment weights remain legible.

## How the strip works

- Working families and families waiting for a reply each get a segment. With the strip visible the silhouette extends 3 pt below its resting height.
- BB pins come first at the left. A 2 pt segment means the root has `thread.pinnedAt`, exposed as `Family.pinned`. Background segments are 1 pt.
- Up to five segments fit. Above five, the first three pins at most remain distinct and a wider dotted segment combines the rest. The panel keeps the list.
- A known total (`rollup.total > 0`) allows a bright completed portion and a dim remainder. Unknown totals use a steady dotted line. Waiting segments light up fully. A gap in the middle of one continuous line signals disconnection.

BB’s server SDK 0.6.255 supplied a root pin but had no reliable source for the currently selected thread. Without a pin the dog looks forward and all lines have the background weight. The panel lists project and thread names with a pin icon where applicable. Keeping the panel open (`state.pinned`) is independent of pinning a thread in BB.

## Opening a thread

| Target | Click | Command-click |
| --- | --- | --- |
| Left side | Open the full list | Open the top thread in BB |
| Right side | Open a unique request, result or failure card. Focus a unique working row. Otherwise open the relevant list. | Open the unique target in BB |
| Segment | Focus its row or open the list for grouped work | Open the individual thread in BB |
| Camera region | Open the oldest request or the list | Preserve the original behavior |

Use the full count to establish uniqueness. A snapshot may hold just 60 active families. A badge with two results and only one visible row still opens the list. A waiting family selects its oldest request. When requests exist, grouped work opens the full list so that waiting threads stay reachable.

The hit target extends 7 pt above the bottom of the cutout and 4 pt below it. Hover brightens a segment and adds 0.5 pt of thickness. The peek highlights the row. Clicks navigate. Cards handle answers, approvals, read state and cancellation.

Control + Option + K remains available. VoiceOver exposes the list and a badge with every count, including the pin total before grouping.

## Displays without a cutout

The capsule shows Baron, the badge and a separate work count if the badge represents something else. A 2 pt underline indicates pinned work. Clicking the left edge opens the list. The rest activates the badge even with the peek open. VoiceOver provides both actions on a single button.

## Scope and test archive

This revision left pinning in BB. It had no current-thread marker, failure segment or separate sitting and lying poses. Only the head fit the available space.

The original test setup at `81d7b99` used the following commands.

```sh
native/build.sh --werror
APP=.build/Domovoy.app/Contents/MacOS/Domovoy
"$APP" --selftest --only baron
"$APP" --render src/contract/fixtures/snapshot-busy.json /tmp/domovoy-baron --geometry thisMac,mbp14,external --modes baron
```

The suite checked badge priority, counts, geometry, clicks, poses, motion and rendered line widths. The pose sheet showed silhouettes at 1× and 4×. Frames covered a pinned thread from work through a question to the result, simultaneous events, disconnection, reduced motion, quiet mode, grouping, large counts and pointer movement.
