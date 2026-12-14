import AppKit
import CoreGraphics

extension CGRect {
    /// Global AppKit coordinates grow upwards. Keep the top and left edges, exclude bottom and right.
    func containsScreenPoint(_ point: CGPoint) -> Bool {
        NSMouseInRect(point, self, false)
    }
}

// Screen geometry (SPEC §3.1): runtime inputs, never constants. Owned by WP-3 (native-window-shell).
// WP-0 adapted the foundation's ScreenInfo and froze `StageGeometry` + the four reference geometries as the seam that
// the shape, the presenter, the views, `--render` and `--selftest` share.

/// Raw facts about one display, decoupled from `NSScreen` so all geometry math is testable offscreen.
/// Rects are global AppKit coordinates (bottom-left origin of the primary display).
struct ScreenInfo: Equatable, Sendable {
    var displayID: CGDirectDisplayID
    var name: String
    var frame: CGRect
    var visibleFrame: CGRect
    var safeAreaTop: CGFloat
    var auxiliaryTopLeft: CGRect?
    var auxiliaryTopRight: CGRect?
    var isBuiltIn: Bool
    /// Carries the global menu bar (`NSScreen.screens[0]`).
    var isPrimary: Bool
    var backingScale: CGFloat

    @MainActor
    init(screen: NSScreen, isPrimary: Bool) {
        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        displayID = CGDirectDisplayID(number?.uint32Value ?? 0)
        name = screen.localizedName
        frame = screen.frame
        visibleFrame = screen.visibleFrame
        safeAreaTop = screen.safeAreaInsets.top
        auxiliaryTopLeft = screen.auxiliaryTopLeftArea
        auxiliaryTopRight = screen.auxiliaryTopRightArea
        isBuiltIn = CGDisplayIsBuiltin(displayID) != 0
        self.isPrimary = isPrimary
        backingScale = screen.backingScaleFactor
    }

    init(displayID: CGDirectDisplayID, name: String, frame: CGRect, visibleFrame: CGRect, safeAreaTop: CGFloat,
         auxiliaryTopLeft: CGRect?, auxiliaryTopRight: CGRect?, isBuiltIn: Bool, isPrimary: Bool,
         backingScale: CGFloat) {
        self.displayID = displayID; self.name = name; self.frame = frame; self.visibleFrame = visibleFrame
        self.safeAreaTop = safeAreaTop; self.auxiliaryTopLeft = auxiliaryTopLeft
        self.auxiliaryTopRight = auxiliaryTopRight; self.isBuiltIn = isBuiltIn; self.isPrimary = isPrimary
        self.backingScale = backingScale
    }

    @MainActor
    static func current() -> [ScreenInfo] {
        NSScreen.screens.enumerated().map { ScreenInfo(screen: $0.element, isPrimary: $0.offset == 0) }
    }

    /// A synthetic display for tests and `--render`: notch `notch` (nil = none), menu bar `menuBar`.
    static func synthetic(name: String, width: CGFloat, height: CGFloat, notch: CGSize?, menuBar: CGFloat,
                          scale: CGFloat) -> ScreenInfo {
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        let visible = CGRect(x: 0, y: 0, width: width, height: height - menuBar)
        guard let notch else {
            return ScreenInfo(displayID: 2, name: name, frame: frame, visibleFrame: visible, safeAreaTop: 0,
                              auxiliaryTopLeft: nil, auxiliaryTopRight: nil, isBuiltIn: false, isPrimary: true,
                              backingScale: scale)
        }
        let side = (width - notch.width) / 2
        let left = CGRect(x: 0, y: height - notch.height, width: side, height: notch.height)
        let right = CGRect(x: side + notch.width, y: height - notch.height, width: side, height: notch.height)
        return ScreenInfo(displayID: 1, name: name, frame: frame, visibleFrame: visible, safeAreaTop: notch.height,
                          auxiliaryTopLeft: left, auxiliaryTopRight: right, isBuiltIn: true, isPrimary: true,
                          backingScale: scale)
    }
}

/// The runtime inputs of SPEC §3.1 for the chosen screen: N (notch), M (menu-bar band), cx, G.
struct StageGeometry: Equatable, Sendable {
    var screen: ScreenInfo
    /// The display has a camera housing (safe-area inset + both auxiliary top areas).
    var hasNotch: Bool
    /// N.w × N.h. Capsule mode (no notch): zero width, height = M.
    var notch: CGSize
    /// M: menu-bar band height.
    var menuBar: CGFloat
    /// Global x of the notch centre.
    var cx: CGFloat
    /// G: free gap right of the notch to the first status item; nil = unknown (P0: assume ≥ 44, fixed ears).
    var gapRight: CGFloat?

    init(screen: ScreenInfo, gapRight: CGFloat? = nil) {
        self.screen = screen
        self.gapRight = gapRight
        let f = screen.frame
        let measuredMenuBar = max(0, f.maxY - screen.visibleFrame.maxY)
        let G = Tokens.Geometry.self
        if screen.safeAreaTop > 0, let l = screen.auxiliaryTopLeft, let r = screen.auxiliaryTopRight,
           !l.isEmpty, !r.isEmpty, r.minX - l.maxX > 40 {
            hasNotch = true
            let w = min(r.minX - l.maxX, f.width * G.notchMaxWidthFactor)
            let h = min(max(screen.safeAreaTop, G.notchMinHeight), G.notchMaxHeight)
            notch = CGSize(width: w, height: h)
            cx = (l.maxX + r.minX) / 2
            // Auto-hidden menu bar: M = max(N.h + 1, 24).
            menuBar = measuredMenuBar > 0 ? measuredMenuBar : max(h + 1, G.menuBarMinimum)
        } else {
            hasNotch = false
            menuBar = measuredMenuBar > 0 ? measuredMenuBar : G.menuBarMinimum
            notch = CGSize(width: 0, height: menuBar)
            cx = f.midX
        }
    }

    /// `max(M, N.h)`: the band unsolicited surfaces must stay narrow in (the neck rule).
    var bandHeight: CGFloat { max(menuBar, notch.height) }

    /// The compact surface ends before normal windows. Never spend the synthetic menu-bar
    /// fallback as real space when the menu is auto-hidden.
    var compactBottom: CGFloat {
        if !hasNotch { return menuBar + Tokens.Geometry.capsuleGap + Tokens.Geometry.capsuleHeight }
        let workTop = screen.frame.maxY - screen.visibleFrame.maxY
        return notch.height + min(Tokens.Pixel.notchLineHeight, max(0, workTop - notch.height))
    }

    /// The same stage-coordinate bounds drive drawing and per-thread hit testing.
    var stripFrame: CGRect {
        if hasNotch {
            // Keep the hero pad clear and stop where the right edge starts to curve.
            let extra = max(0, Tokens.Pixel.ear - Tokens.Geometry.ears.r)
            return CGRect(x: stageCx - notch.width / 2, y: notch.height,
                          width: notch.width + extra, height: compactBottom - notch.height)
        }
        let width = Tokens.Pixel.capsuleWidth - 2 * Tokens.Geometry.capsuleRadius
        let thickness = Tokens.Pixel.capsuleThickness
        return CGRect(x: stageCx - width / 2, y: compactBottom - (Tokens.Pixel.capsuleBand + thickness) / 2,
                      width: width, height: thickness)
    }

    /// The camera area reported by AppKit (global coordinates); zero-width in capsule mode.
    var notchRect: CGRect {
        CGRect(x: cx - notch.width / 2, y: screen.frame.maxY - notch.height, width: notch.width, height: notch.height)
    }

    /// Panel width P (§3.3): 600, or max(520, 0.46 × screen.w) on screens narrower than 1280.
    var panelWidth: CGFloat {
        let T = Tokens.Geometry.self
        return screen.frame.width < T.smallScreenWidth
            ? max(T.panelWidthSmallScreenMin, T.panelWidthSmallScreenFactor * screen.frame.width)
            : T.panelWidth
    }

    /// Panel / card height cap: min(640, visibleFrame.h − 80).
    var panelMaxHeight: CGFloat {
        min(Tokens.Geometry.panelMaxHeight, screen.visibleFrame.height - Tokens.Geometry.panelBottomClearance)
    }

    /// The stage window frame (global): 720 × min(screen.h, 720), centred on cx, top-aligned. Sized once.
    var stageFrame: CGRect {
        let w = Tokens.Geometry.stageWidth
        let h = min(screen.frame.height, Tokens.Geometry.stageMaxHeight)
        return CGRect(x: (cx - w / 2).rounded(.down), y: screen.frame.maxY - h, width: w, height: h)
    }

    /// The notch centre inside the stage window (the stage is 720 wide, its x origin rounded down).
    var stageCx: CGFloat { cx - stageFrame.minX }

    /// Global AppKit point → stage coordinates (x from the stage's left edge, y down from the screen's top edge).
    func stagePoint(_ global: CGPoint) -> CGPoint {
        CGPoint(x: global.x - stageFrame.minX, y: screen.frame.maxY - global.y)
    }

    /// Stage coordinates → global AppKit point.
    func globalPoint(_ stage: CGPoint) -> CGPoint {
        CGPoint(x: stage.x + stageFrame.minX, y: screen.frame.maxY - stage.y)
    }

    /// Stage-coordinate rect (y down) → global AppKit rect.
    func globalRect(_ stage: CGRect) -> CGRect {
        CGRect(x: stage.minX + stageFrame.minX, y: screen.frame.maxY - stage.maxY, width: stage.width,
               height: stage.height)
    }

    /// On a notched display the clickable surface ends at the compact edge, including during jumps.
    /// Capsule mode: the capsule itself while it is visible (`capsuleWidth`), else nil (nothing to hover; the hotkey
    /// still works). `ear` = 0 when the ears are not shown (dormant).
    func hotZone(ear: CGFloat, capsuleWidth: CGFloat? = nil) -> CGRect? {
        if hasNotch {
            let w = notch.width + 2 * max(0, ear)
            return CGRect(x: cx - w / 2, y: screen.frame.maxY - compactBottom, width: w, height: compactBottom)
        }
        let lip = Tokens.Geometry.capsuleLip
        guard let capsuleWidth, capsuleWidth > 0 else { return nil }
        let spec = ShapeSpec.capsule(self, width: capsuleWidth)
        return globalRect(CGRect(x: stageCx - spec.bodyW / 2, y: spec.top, width: spec.bodyW, height: spec.height + lip))
    }

    /// Only MouseRouter sees this wider hover area. The bridge to the detached peek owns no button or clicks.
    func hoverArea(_ zone: CGRect?, mode: Presentation) -> CGRect? {
        guard !hasNotch, mode == .peek, let zone else { return zone }
        let bottom = screen.frame.maxY - ShapeSpec.detachedTop(self)
        return CGRect(x: zone.minX, y: bottom, width: zone.width, height: zone.maxY - bottom)
    }

    /// For the client hello / status (contract `Geometry`).
    func report(ear: CGFloat) -> Geometry {
        Geometry(mode: hasNotch ? .notch : .capsule,
                 screen: ScreenSize(w: Double(screen.frame.width), h: Double(screen.frame.height),
                                    scale: Double(screen.backingScale)),
                 notch: hasNotch ? NotchSize(w: Double(notch.width), h: Double(notch.height)) : nil,
                 menuBar: Double(menuBar), gap: gapRight.map(Double.init), ear: Double(ear))
    }

    // MARK: Reference geometries (§3.1, P0-03)

    /// This Mac: 14″ at 1352×878 ("larger text"), N 166×29, M 30, G 55 [M].
    static let thisMac = StageGeometry(
        screen: .synthetic(name: "This Mac 1352×878", width: 1352, height: 878, notch: CGSize(width: 166, height: 29),
                           menuBar: 30, scale: 2),
        gapRight: 55)
    /// 14″ default 1512×982 (the mockup): N ≈ 185×32, M ≈ 33.
    static let mbp14 = StageGeometry(
        screen: .synthetic(name: "14-inch 1512×982", width: 1512, height: 982, notch: CGSize(width: 185, height: 32),
                           menuBar: 33, scale: 2))
    /// 16″ default 1728×1117: N ≈ 185×32, M ≈ 33.
    static let mbp16 = StageGeometry(
        screen: .synthetic(name: "16-inch 1728×1117", width: 1728, height: 1117, notch: CGSize(width: 185, height: 32),
                           menuBar: 33, scale: 2))
    /// External 1920×1080 without a notch, M 25 (capsule mode).
    static let external = StageGeometry(
        screen: .synthetic(name: "External 1920×1080", width: 1920, height: 1080, notch: nil, menuBar: 25, scale: 1))

    static let references: [StageGeometry] = [thisMac, mbp14, external, mbp16]

    /// P0 screen policy (§4.10): the built-in notched screen, else the menu-bar screen in capsule mode.
    static func choose(_ screens: [ScreenInfo]) -> StageGeometry? {
        let notched = screens.map { StageGeometry(screen: $0) }.filter(\.hasNotch)
        if let builtIn = notched.first(where: { $0.screen.isBuiltIn }) { return builtIn }
        guard var primary = screens.first(where: { $0.isPrimary }) ?? screens.first else { return nil }
        primary.auxiliaryTopLeft = nil
        primary.auxiliaryTopRight = nil
        return StageGeometry(screen: primary)
    }
}

// MARK: - Window list (bounds only; no Screen Recording permission needed for bounds / layers) — P1 inputs

struct WindowSample: Equatable, Sendable {
    var pid: Int32
    var layer: Int
    /// CoreGraphics global coords (top-left origin of the primary display).
    var bounds: CGRect
    var owner: String
    var number: CGWindowID = 0
}

enum WindowList {
    static func onScreen() -> [WindowSample] {
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [] }
        return raw.compactMap { info in
            guard let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { return nil }
            return WindowSample(pid: pid, layer: layer, bounds: bounds,
                                owner: info[kCGWindowOwnerName as String] as? String ?? "",
                                number: (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value ?? 0)
        }
    }

    /// AppKit global rect → CoreGraphics global rect.
    static func toCG(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// G: free menu-bar space right of the notch, from status-item windows (layer 25). P1 [A: Slice 0.5].
enum MenuBarProbe {
    static let statusItemLayer = Int(CGWindowLevelForKey(.statusWindow))

    static func gapRight(geometry: StageGeometry, windows: [WindowSample], primaryHeight: CGFloat,
                         ownPID: Int32) -> CGFloat? {
        guard geometry.hasNotch else { return nil }
        let notch = WindowList.toCG(geometry.notchRect, primaryHeight: primaryHeight)
        let strip = CGRect(x: geometry.screen.frame.minX, y: notch.minY, width: geometry.screen.frame.width,
                           height: notch.height)
        var right: CGFloat?
        for w in windows where w.layer == statusItemLayer && w.pid != ownPID && w.bounds.intersects(strip) {
            if w.bounds.minX >= notch.maxX { right = min(right ?? .infinity, w.bounds.minX - notch.maxX) }
        }
        return right
    }
}
