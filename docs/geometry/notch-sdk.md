# AppKit and the camera boundary

This is a historical check of revision `6683a1d` using macOS SDK 26.5. See [display fit](../GEOMETRY.md) for the current layout.

The Mac15,6 test setup used 1352 × 878 points, a 2× backing scale and a 3024 × 1964 physical panel. Vertical measurements run down from the top edge.

## Available information

In `AppKit.framework/Headers/NSScreen.h`, lines 54–65 of that SDK, `safeAreaInsets` describes the occluded margins. The two auxiliary top areas describe visible rectangles on each side. Together they identify a 166 × 29 point camera reservation. Its exact shape and physical dimensions remain unknown.

The backing buffer is 2704 × 1756 samples. The reserved region occupies 332 × 58 samples. See `CoreGraphics.framework/Headers/CGDirectDisplay.h`, lines 164–172 and 222–230, for display points and pixels.

## Available space

The measured top margin was 30 points. Subtracting the 29-point reservation leaves room for a one-point strip. When the menu bar is hidden, measure the actual margin again. A 20-point character fits beside the camera with room for its jump.

## Historical defect

With active threads, the older version added 28 points on each side of the camera, giving the body a width of 222 points. The surface and click window reached 33 points down, three points into the desktop. The 204-point strip spanned y = 29.5 to 32.5. The correction needed to cover the background, the line and the hit window together.

This finding came from inspecting the original design tokens, screen geometry, hot zones, notch shape and compact views. The physical check came later.
