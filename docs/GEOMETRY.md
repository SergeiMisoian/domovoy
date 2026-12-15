# Fitting the MacBook camera

[Home](../README.md) · [Measure your Mac](INSTALL.md) · [Signals](PIXEL.md)

Domovoy reads the display at runtime. The figures below document one MacBook Pro. Use the [first-install check](INSTALL.md#2-measure-the-display-before-installing) to get the values for your own setup.

## How the layout adapts

[ScreenGeometry.swift](../native/Sources/Shell/ScreenGeometry.swift) uses the end of `auxiliaryTopLeftArea` and the start of `auxiliaryTopRightArea` to find the horizontal camera reservation. Its height comes from `safeAreaInsets.top`. The distance from the top of the display to the usable desktop is `frame.maxY - visibleFrame.maxY`.

The helper prefers the built-in display with a usable camera reservation. It measures again when displays, scale or sleep state change. With no qualifying cutout, it uses the primary display.

![The compact capsule on an external display](media/capsule.png)

The thread line gets at most one point between the bottom of the reservation and the first row of usable desktop space. If the margin disappears, the line and segment hit targets hide. The character still opens the panel. A fallback menu height for auto-hide never creates extra room. When a line fits, the hit area extends upward to 11 points along its length. Alerts and jumps remain inside the compact bounds.

## Worked example

The 14-inch M3 Pro MacBook Pro used for the December 2026 fit check reported a desktop of 1352 × 878 points at 2×. Coordinates below start at the upper-left corner. Right and bottom bounds are exclusive.

| Element | Horizontal range in pt | Vertical range in pt | Size in pt |
| --- | --- | --- | --- |
| Camera reservation | 593–759 | 0–29 | 166 × 29 |
| Current strip | 593–778 | 29–30 | 185 × 1 |
| Character side | 565–593 | 0–30 | 28 × 30 |
| Status side | 759–787 | 0–30 | 28 × 30 |
| Compact body and click target, excluding upper curves | 565–787 | 0–30 | 222 × 30 |

![Calibration image with temporary red side areas and the original one-point line](geometry/bottom-fit.png)

The calibration image used red sides to check alignment. The production surface is black. The initial 166-point line occupied 332 × 2 backing pixels. The current strip extends 19 points into the right side, stopping at the 9-point corner radius. That makes it 370 × 2 backing pixels.

The [recorded measurement](geometry/notch-geometry.json) separates the 2704 × 1756 backing buffer from the physical panel. A screenshot captures the image before the camera housing obscures pixels. It cannot establish the exact physical corner radii. Check the actual display with the owner.

## Verify a change

The [earlier build](geometry/bottom-excess.png) left three points of background below the line. The [comparison](geometry/bottom-check.json) shows why the strip alone is insufficient. Inspect the first rows of the desktop against a clean background and check the click window bounds too.

```sh
native/build.sh --werror
.build/Domovoy.app/Contents/MacOS/Domovoy --selftest
.build/Domovoy.app/Contents/MacOS/Domovoy --render src/contract/fixtures/snapshot-busy.json .build/geometry --geometry all --modes pixel,nod
```

See the [hardware research](geometry/notch-research.md), [SDK notes](geometry/notch-sdk.md) and [earlier BB Island plugin](ISLAND-ARCHIVE.md) for historical context.
