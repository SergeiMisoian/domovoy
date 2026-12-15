# Camera housing measurements

This historical note concerns one MacBook Pro. The [current layout guide](../GEOMETRY.md) explains how to measure other Macs.

## What the display reports

The [hardware record](notch-hardware.txt) identifies an Apple M3 Pro Mac15,6. Apple’s [model list](https://support.apple.com/en-ie/108052) and [technical specifications](https://support.apple.com/en-us/117736) identify the November 2023 14-inch MacBook Pro with a 14.2-inch panel, 3024 × 1964 physical pixels and a density of 254 pixels per inch.

Apple describes the [camera housing](https://support.apple.com/en-us/102125) as part of the display bezel. Software can draw into the reserved region even though the housing obscures that image. A black background around it can blend into the bezel.

Apple’s published specifications do not give the exact cutout shape. The [14-inch dimensional drawing](https://developer.apple.com/download/files/accessories/dimensional-drawings/macbook-pro-14-inch.pdf) checked during this investigation listed 310.84 × 216.30 mm on sheet 3. This machine measures 312.6 × 221.2 mm. The drawing cannot settle the camera dimensions for this model.

## What the app can use

The [AppKit sample](notch-geometry.json) reports a scaled desktop of 1352 × 878 points and a backing buffer of 2704 × 1756 pixels. The visible top regions end at x = 593 and begin at x = 759. Their height and [top safe inset](https://developer.apple.com/documentation/appkit/nsscreen/safeareainsets) are 29 points.

Projecting the reservation onto the Core Graphics display dimensions gives an estimate of 37.0 × 6.5 mm. This estimate describes a reserved rectangle. It cannot reveal the curve of the housing.

The [visible frame](https://developer.apple.com/documentation/appkit/nsscreen/visibleframe) starts 30 points below the top of the display in this mode. The original proposal was a line from y = 29 to 30, about 0.22 mm high. The [SDK investigation](notch-sdk.md) also identified three points of excess height in the old surface and click region. The [fit check](../GEOMETRY.md) records the correction.
