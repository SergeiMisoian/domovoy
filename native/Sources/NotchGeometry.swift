import AppKit
import CoreGraphics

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

    /// 14" MacBook Pro at its default scaled resolution (1512×982), for --render and tests.
    static let sampleNotched: ScreenInfo = {
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let notchW: CGFloat = 185, h: CGFloat = 32
        let left = CGRect(x: 0, y: frame.maxY - h, width: (frame.width - notchW) / 2, height: h)
        let right = CGRect(x: left.maxX + notchW, y: frame.maxY - h, width: left.width, height: h)
        return ScreenInfo(displayID: 1, name: "Built-in Retina Display", frame: frame,
                          visibleFrame: CGRect(x: 0, y: 0, width: frame.width, height: frame.height - h - 1),
                          safeAreaTop: h, auxiliaryTopLeft: left, auxiliaryTopRight: right, isBuiltIn: true,
                          isPrimary: true, backingScale: 2)
    }()

    /// A 27" external display at 2560×1440 placed to the right of the laptop, without a notch.
    static let sampleExternal = ScreenInfo(
        displayID: 2, name: "External", frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
        visibleFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1415), safeAreaTop: 0, auxiliaryTopLeft: nil,
        auxiliaryTopRight: nil, isBuiltIn: false, isPrimary: false, backingScale: 2)
}

/// Where the notch is and where the helper may draw on one display.
struct NotchGeometry: Equatable, Sendable {
    var screen: ScreenInfo
    /// True when the display has a camera housing (safe-area top inset + both auxiliary top areas).
    var hasNotch: Bool
    /// Hardware cutout (global coords). On displays without a notch: the resting capsule rect.
    var notchRect: CGRect
    /// Menu-bar strip height (0 when the menu bar auto-hides and is hidden).
    var menuBarHeight: CGFloat
    /// Free menu-bar space either side of the notch, where ears may draw (empty without a notch).
    var leftEarRegion: CGRect
    var rightEarRegion: CGRect

    init(screen: ScreenInfo, metrics: NotchMetrics = .standard) {
        self.screen = screen
        let f = screen.frame
        let measuredMenuBar = max(0, f.maxY - screen.visibleFrame.maxY)

        if screen.safeAreaTop > 0, let l = screen.auxiliaryTopLeft, let r = screen.auxiliaryTopRight,
           !l.isEmpty, !r.isEmpty, r.minX - l.maxX > 40, r.minX - l.maxX < f.width * 0.45 {
            hasNotch = true
            let h = min(max(screen.safeAreaTop, 18), 64)
            notchRect = CGRect(x: l.maxX, y: f.maxY - h, width: r.minX - l.maxX, height: h)
            menuBarHeight = max(measuredMenuBar, h)
            leftEarRegion = CGRect(x: l.minX, y: f.maxY - h, width: l.width, height: h)
            rightEarRegion = CGRect(x: r.minX, y: f.maxY - h, width: r.width, height: h)
        } else {
            hasNotch = false
            menuBarHeight = measuredMenuBar
            let barForPlacement = measuredMenuBar > 0 ? measuredMenuBar : metrics.assumedMenuBarHeight
            let h = metrics.capsuleHeight, w = metrics.capsuleRestWidth
            notchRect = CGRect(x: f.midX - w / 2, y: f.maxY - barForPlacement - metrics.capsuleGap - h,
                               width: w, height: h)
            leftEarRegion = .zero
            rightEarRegion = .zero
        }
    }

    /// Top-centre point the body hangs from (global coords).
    var anchorTop: CGPoint {
        hasNotch ? CGPoint(x: notchRect.midX, y: screen.frame.maxY) : CGPoint(x: notchRect.midX, y: notchRect.maxY)
    }

    var notchSize: CGSize { notchRect.size }

    /// Window frame (global coords) holding a drawn size, with `padding` room on the sides and bottom for shadows.
    /// The origin is on whole points (AppKit rounds window origins) and the width is chosen so the frame stays exactly
    /// symmetric around the anchor (odd widths when the notch centre sits on a half point). So resizing the window
    /// never moves the drawn body, which is centred in it.
    func windowFrame(drawnSize: CGSize, padding: CGFloat) -> CGRect {
        let half = ((drawnSize.width + 2 * padding) / 2).rounded(.up)
        let x = (anchorTop.x - half).rounded(.down)
        let w = 2 * (anchorTop.x - x)
        let h = (drawnSize.height + padding).rounded(.up)
        return CGRect(x: x, y: anchorTop.y - h, width: w, height: h)
    }

    /// Widest ear that still clears the nearest status item / menu by `clearance` (nil gap = no limit known).
    func maxEarWidth(desired: CGFloat, freeGapRight: CGFloat?, freeGapLeft: CGFloat?, clearance: CGFloat,
                     minimum: CGFloat) -> CGFloat {
        guard hasNotch else { return desired }
        var w = desired
        if let g = freeGapRight { w = min(w, g - clearance) }
        if let g = freeGapLeft { w = min(w, g - clearance) }
        return max(minimum, w)
    }

    /// Ear rect on one side for a given width (global coords).
    func earRect(leading: Bool, width: CGFloat) -> CGRect {
        leading
            ? CGRect(x: notchRect.minX - width, y: notchRect.minY, width: width, height: notchRect.height)
            : CGRect(x: notchRect.maxX, y: notchRect.minY, width: width, height: notchRect.height)
    }
}

/// Which displays get a panel for a `ClientSettings.display` policy.
enum ScreenSelection {
    static func select(_ screens: [ScreenInfo], policy: DisplayPolicy) -> [ScreenInfo] {
        guard !screens.isEmpty else { return [] }
        let primary = screens.first { $0.isPrimary } ?? screens[0]
        switch policy {
        case .notch:
            let notched = screens.filter { NotchGeometry(screen: $0).hasNotch }
            return [notched.first { $0.isBuiltIn } ?? notched.first ?? primary]
        case .main:
            return [primary]
        case .all:
            return screens
        }
    }
}

// MARK: - Window list (bounds only; no Screen Recording permission needed for bounds/layers)

struct WindowSample: Equatable, Sendable {
    var pid: Int32
    var layer: Int
    /// CoreGraphics global coords (top-left origin of the primary display).
    var bounds: CGRect
    var owner: String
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
                                owner: info[kCGWindowOwnerName as String] as? String ?? "")
        }
    }

    /// AppKit global rect → CoreGraphics global rect.
    static func toCG(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }
}

/// Free menu-bar space next to the notch, measured from status-item windows (layer 25).
enum MenuBarProbe {
    static let statusItemLayer = Int(CGWindowLevelForKey(.statusWindow))

    /// (left gap, right gap) in points between the notch and the nearest status item / menu-bar window.
    static func freeGaps(geometry: NotchGeometry, windows: [WindowSample], primaryHeight: CGFloat,
                         ownPID: Int32) -> (left: CGFloat?, right: CGFloat?) {
        guard geometry.hasNotch else { return (nil, nil) }
        let notch = WindowList.toCG(geometry.notchRect, primaryHeight: primaryHeight)
        let strip = WindowList.toCG(CGRect(x: geometry.screen.frame.minX, y: geometry.notchRect.minY,
                                           width: geometry.screen.frame.width, height: geometry.notchRect.height),
                                    primaryHeight: primaryHeight)
        var right: CGFloat?
        var left: CGFloat?
        for w in windows where w.layer == statusItemLayer && w.pid != ownPID && w.bounds.intersects(strip) {
            if w.bounds.minX >= notch.maxX { right = min(right ?? .infinity, w.bounds.minX - notch.maxX) }
            if w.bounds.maxX <= notch.minX { left = min(left ?? .infinity, notch.minX - w.bounds.maxX) }
        }
        return (left, right)
    }
}

/// Heuristic per-display fullscreen detection (no public API exists):
/// a display is "fullscreen" when its menu bar window is not on screen AND the frontmost app has a
/// layer-0 window covering the display (below the camera housing on notched displays).
/// [ASSUMED] needs a live check on a fullscreen Space; the pure classifier is covered by --selftest.
enum FullscreenClassifier {
    static let menuBarLayer = Int(CGWindowLevelForKey(.mainMenuWindow))

    static func fullscreenDisplays(windows: [WindowSample], screens: [ScreenInfo], frontPID: Int32?,
                                   primaryHeight: CGFloat) -> Set<CGDirectDisplayID> {
        var out = Set<CGDirectDisplayID>()
        guard let frontPID else { return out }
        for screen in screens {
            let s = WindowList.toCG(screen.frame, primaryHeight: primaryHeight)
            let topStrip = CGRect(x: s.minX, y: s.minY, width: s.width, height: max(screen.safeAreaTop, 24))
            let menuBarVisible = windows.contains { $0.layer == menuBarLayer && $0.bounds.intersects(topStrip) }
            if menuBarVisible { continue }
            let tolerance: CGFloat = 2
            let covering = windows.contains { w in
                w.pid == frontPID && w.layer == 0
                    && w.bounds.minX <= s.minX + tolerance && w.bounds.maxX >= s.maxX - tolerance
                    && w.bounds.minY <= s.minY + screen.safeAreaTop + tolerance
                    && w.bounds.maxY >= s.maxY - tolerance
            }
            if covering { out.insert(screen.displayID) }
        }
        return out
    }
}

/// Observes Space / app / screen changes and re-classifies fullscreen displays (event-driven, no polling).
@MainActor
final class FullscreenDetector {
    private(set) var displays: Set<CGDirectDisplayID> = []
    var onChange: (Set<CGDirectDisplayID>) -> Void = { _ in }
    private var observers: [NSObjectProtocol] = []
    private var pending: Task<Void, Never>?

    func start() {
        let wnc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append(wnc.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleCheck() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleCheck() }
            })
        check()
    }

    func stop() {
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll()
        pending?.cancel()
    }

    /// Check now and again after the Space-switch animation settles.
    func scheduleCheck() {
        check()
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled else { return }
            self?.check()
        }
    }

    func check() {
        let screens = ScreenInfo.current()
        let primaryHeight = screens.first { $0.isPrimary }?.frame.height ?? 0
        let windows = WindowList.onScreen()
        var result = FullscreenClassifier.fullscreenDisplays(
            windows: windows, screens: screens, frontPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
            primaryHeight: primaryHeight)
        if windows.isEmpty, NSApp.currentSystemPresentationOptions.contains(.fullScreen),
           let primary = screens.first(where: { $0.isPrimary }) {
            result.insert(primary.displayID)
        }
        guard result != displays else { return }
        displays = result
        onChange(result)
    }
}
