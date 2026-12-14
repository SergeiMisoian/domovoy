import AppKit
import QuartzCore

// «Рука Домового», the drawing (docs/HAND.md). While the user drags from the hero at the notch to a window, a
// transparent, click-through layer above every app shows a thin elastic silver-neon thread from the hero to a pixel
// white glove whose fingertip sits exactly on the pointer, outlines the target (window: ice blue, precise area: mint)
// and puts a tiny caption of the app beside the glove. On release the thread snaps back into the hero (a short fade
// under Reduce Motion). Input is global AppKit coordinates (y up). One panel per screen the drawing touches, at the
// level of the system drag image; panels never take the mouse, key or main status and are ordered out when hidden.
// A display link runs only while the thread swings, retracts or fades: no observers, timers or monitors while idle or
// hidden. Geometry, art and the layer tree are separate types, so `HandOverlayRender` draws a frame offscreen for the
// self-test without a window. Gesture, controller and target search live in Hand/*; they only call update / hide.

@MainActor
final class HandOverlay {
    private enum Phase { case hidden, live, retracting, fading }

    private struct Leaving {
        var start: CFTimeInterval
        var duration: CFTimeInterval
        /// The last live frame, frozen at release.
        var frame: HandOverlayFrame
    }

    private var phase = Phase.hidden
    private var panels: [CGDirectDisplayID: HandOverlayPanel] = [:]
    private var origin = CGPoint.zero
    private var pointer = CGPoint.zero
    private var target: CGRect?
    private var label: String?
    private var precise = false
    private var reduceMotion = false
    private var scale: CGFloat = 2
    private var flip = HandOverlayGeometry.Flip()
    /// The thread's belly chases the cuff; its lag bends the thread, never the glove.
    private var spring = HandOverlaySpring(position: .zero)
    private var leaving: Leaving?
    private var leaveToken = 0
    private var link: CADisplayLink?
    private var linkDisplay: CGDirectDisplayID?
    private var lastTick: CFTimeInterval?
    private lazy var ticker = HandOverlayTicker(owner: self)

    init() {}

    /// Every pointer move of the drag. `target` nil = nothing under the pointer; `precise` = a specific area (mint)
    /// rather than a window (ice). Never activates the app or takes input.
    func update(origin: CGPoint, pointer: CGPoint, target: CGRect?, label: String?, precise: Bool, reduceMotion: Bool) {
        guard origin.x.isFinite, origin.y.isFinite, pointer.x.isFinite, pointer.y.isFinite else { return }
        let appearing = phase == .hidden
        self.origin = origin
        self.pointer = pointer
        self.target = target.flatMap(HandOverlayGeometry.usable)
        self.label = label.flatMap(HandOverlayGeometry.caption)
        self.precise = precise
        self.reduceMotion = reduceMotion
        flip = HandOverlayGeometry.flip(pointer: pointer, origin: origin, previous: appearing ? nil : flip)
        let screens = NSScreen.screens
        scale = Self.screen(at: pointer, in: screens)?.backingScaleFactor ?? scale
        let cuff = HandOverlayGeometry.cuff(tip: pointer, flip: flip, scale: scale)
        // A new drag, one resumed while the thread was leaving, or Reduce Motion: no swing to catch up on.
        if phase != .live || reduceMotion { spring = HandOverlaySpring(position: cuff) }
        phase = .live
        leaving = nil
        present(liveFrame(screens), screens: screens, appearing: appearing)
        if spring.settle(at: cuff) { stopLink() } else { startLink(screens) }
    }

    /// Release or cancel. Animated: the thread snaps back into the hero (a fade under Reduce Motion); otherwise every
    /// panel is ordered out at once.
    func hide(animated: Bool) {
        guard phase != .hidden else { return }
        guard animated else { return finish() }
        guard phase == .live else { return }
        let screens = NSScreen.screens
        let last = liveFrame(screens)
        let reach = last.thread.map { hypot($0[3].x - $0[0].x, $0[3].y - $0[0].y) } ?? 0
        let duration = reduceMotion ? Tokens.Motion.reducedCrossfade : 0.16 + 0.12 * Double(min(1, reach / 900))
        let leaving = Leaving(start: CACurrentMediaTime(), duration: duration, frame: last)
        self.leaving = leaving
        phase = reduceMotion ? .fading : .retracting
        leaveToken &+= 1
        let token = leaveToken
        // A stalled display link (display asleep, screen unplugged) must never leave the hand on screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.25) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.leaveToken == token, self.leaving != nil else { return }
                self.finish()
            }
        }
        present(leavingFrame(leaving, 0), screens: screens, appearing: false)
        startLink(screens)
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        let dt = lastTick.map { now - $0 } ?? link.duration
        lastTick = now
        let screens = NSScreen.screens
        switch phase {
        case .hidden:
            stopLink()
        case .live:
            let cuff = HandOverlayGeometry.cuff(tip: pointer, flip: flip, scale: scale)
            spring.step(toward: cuff, dt: CGFloat(dt))
            let rest = spring.settle(at: cuff)
            present(liveFrame(screens), screens: screens, appearing: false)
            if rest { stopLink() }
        case .retracting, .fading:
            guard let leaving else { return finish() }
            let t = CGFloat((now - leaving.start) / leaving.duration)
            guard t < 1 else { return finish() }
            present(leavingFrame(leaving, max(0, t)), screens: screens, appearing: false)
        }
    }

    private func liveFrame(_ screens: [NSScreen]) -> HandOverlayFrame {
        let cuff = HandOverlayGeometry.cuff(tip: pointer, flip: flip, scale: scale)
        return HandOverlayFrame.live(origin: origin, pointer: pointer, target: target, label: label, precise: precise,
                                     flip: flip, lag: CGVector(dx: spring.position.x - cuff.x, dy: spring.position.y - cuff.y),
                                     scale: scale, screen: Self.screen(at: pointer, in: screens)?.frame)
    }

    private func leavingFrame(_ leaving: Leaving, _ t: CGFloat) -> HandOverlayFrame {
        var frame = leaving.frame
        if phase == .fading {
            frame.opacity = (1 - t) * (1 - t) // Ease out to transparent without moving the hand.
            return frame
        }
        frame.outline = nil
        frame.caption = nil
        guard let curve = frame.thread, let glove = frame.glove else { return frame }
        // An elastic snap: slow to let go, fastest as it lands in the hero; the glove rides the end and fades early.
        let part = HandOverlayGeometry.split(curve, at: cos(t * .pi / 2))
        frame.thread = part
        frame.threadAlpha = 1 - HandOverlayGeometry.smooth(t, 0.7, 1)
        frame.glove = glove.offsetBy(dx: HandOverlayGeometry.snap(part[3].x - curve[3].x, scale: scale),
                                     dy: HandOverlayGeometry.snap(part[3].y - curve[3].y, scale: scale))
        frame.gloveAlpha = 1 - HandOverlayGeometry.smooth(t, 0, 0.6)
        return frame
    }

    private func finish() {
        stopLink()
        leaving = nil
        phase = .hidden
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for panel in panels.values {
            panel.orderOut(nil)
            panel.layers.reset()
        }
        CATransaction.commit()
    }

    /// Draws the frame on every screen it touches (each panel draws the same global scene shifted by its screen's
    /// origin, so a thread crossing displays lines up), orders out the rest and forgets unplugged screens.
    private func present(_ frame: HandOverlayFrame, screens: [NSScreen], appearing: Bool) {
        let area = frame.bounds
        var attached = Set<CGDirectDisplayID>()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for screen in screens {
            guard let id = Self.displayID(screen) else { continue }
            attached.insert(id)
            guard screen.frame.intersects(area) else {
                if let panel = panels[id], panel.isVisible {
                    panel.orderOut(nil)
                    panel.layers.reset()
                }
                continue
            }
            let panel = panels[id] ?? HandOverlayPanel(frame: screen.frame)
            panels[id] = panel
            if panel.frame != screen.frame { panel.setFrame(screen.frame, display: false) }
            let fresh = !panel.isVisible
            panel.layers.apply(frame, offset: screen.frame.origin, scale: screen.backingScaleFactor,
                               animated: !fresh, reduceMotion: reduceMotion)
            if fresh {
                if appearing { panel.layers.appear() }
                panel.orderFrontRegardless()
            }
        }
        CATransaction.commit()
        for (id, panel) in panels where !attached.contains(id) {
            panel.orderOut(nil)
            panels[id] = nil
        }
    }

    /// A display link on the pointer's screen, moved when the glove moves to another display.
    private func startLink(_ screens: [NSScreen]) {
        guard let screen = Self.screen(at: pointer, in: screens), let id = Self.displayID(screen) else { return }
        guard link == nil || linkDisplay != id else { return }
        stopLink()
        let link = screen.displayLink(target: ticker, selector: #selector(HandOverlayTicker.tick(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
        linkDisplay = id
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
        linkDisplay = nil
        lastTick = nil
    }

    private static func displayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    /// The screen under the point, else the nearest one (an edge or a gap between displays).
    private static func screen(at point: CGPoint, in screens: [NSScreen]) -> NSScreen? {
        func distance(_ r: CGRect) -> CGFloat {
            hypot(max(r.minX - point.x, 0, point.x - r.maxX), max(r.minY - point.y, 0, point.y - r.maxY))
        }
        return screens.first { NSMouseInRect(point, $0.frame, false) }
            ?? screens.min { distance($0.frame) < distance($1.frame) }
    }
}

/// Display-link target (the link retains it); the owner is weak, so a released overlay stops its link.
@MainActor
private final class HandOverlayTicker: NSObject {
    weak var owner: HandOverlay?

    init(owner: HandOverlay) {
        self.owner = owner
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let owner else { return link.invalidate() }
        owner.tick(link)
    }
}

/// Borderless, transparent, click-through panel over one whole screen at the level of the system drag image (above
/// menus and the Dock, like any dragged item). Never key or main; joins every Space and full-screen apps.
private final class HandOverlayPanel: NSPanel {
    let layers: HandOverlayLayers

    init(frame: CGRect) {
        layers = HandOverlayLayers()
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.draggingWindow)))
        collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isMovable = false
        hidesOnDeactivate = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        // As the stage: best effort only, presenting mode is the real protection.
        sharingType = .none
        let surface = HandOverlaySurface(frame: CGRect(origin: .zero, size: frame.size))
        surface.layer = layers.root
        surface.wantsLayer = true
        contentView = surface
        setFrame(frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Layer-hosting content that hit-testing and accessibility never see.
private final class HandOverlaySurface: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }
}

// MARK: - Frame and geometry (pure)

/// One drawing in global AppKit coordinates (y up); nil parts are not drawn.
struct HandOverlayFrame: Equatable {
    struct Outline: Equatable {
        var rect: CGRect
        var radius: CGFloat
        var precise: Bool
    }

    struct Caption: Equatable {
        var text: String
        var frame: CGRect
        var ink: HandOverlayInk
    }

    /// Cubic control points from the hero to the cuff.
    var thread: [CGPoint]?
    var threadAlpha: CGFloat = 1
    /// The sprite without its pixel shadow, its origin on the device pixel grid.
    var glove: CGRect?
    var flip = HandOverlayGeometry.Flip()
    var gloveAlpha: CGFloat = 1
    var outline: Outline?
    var caption: Caption?
    var opacity: CGFloat = 1

    /// Everything that may draw, with room for the glow and the outline band.
    var bounds: CGRect {
        var area = CGRect.null
        if let thread { area = area.union(HandOverlayGeometry.hull(thread).insetBy(dx: -12, dy: -12)) }
        if let glove { area = area.union(glove.insetBy(dx: -2, dy: -2)) }
        if let outline { area = area.union(outline.rect.insetBy(dx: -6, dy: -6)) }
        if let caption { area = area.union(caption.frame) }
        return area
    }

    /// The live drawing for one pointer position; the overlay passes the spring's lag, the self-test none.
    @MainActor
    static func live(origin: CGPoint, pointer: CGPoint, target: CGRect?, label: String?, precise: Bool,
                     flip: HandOverlayGeometry.Flip, lag: CGVector, scale: CGFloat, screen: CGRect?) -> HandOverlayFrame {
        var frame = HandOverlayFrame()
        let glove = HandOverlayGeometry.gloveFrame(tip: pointer, flip: flip, scale: scale)
        let cuff = HandOverlayGeometry.place(HandOverlayGeometry.cuffAnchor, in: glove, flip: flip)
        frame.thread = HandOverlayGeometry.thread(from: origin, to: cuff, up: flip.y, lag: lag)
        frame.glove = glove
        frame.flip = flip
        frame.outline = target.map { HandOverlayGeometry.outline($0, precise: precise) }
        if let label {
            let size = HandOverlayArt.captionSize(label)
            let at = HandOverlayGeometry.captionFrame(size: size, glove: glove, right: flip.x, within: screen, scale: scale)
            frame.caption = Caption(text: label, frame: at, ink: target == nil ? .silver : .accent(precise: precise))
        }
        return frame
    }
}

/// Pure geometry in global AppKit coordinates (y up); the self-test checks it without windows.
enum HandOverlayGeometry {
    struct Flip: Hashable, Sendable {
        /// Mirrored: the finger on the right, leading toward a pointer right of the hero.
        var x = false
        /// Pointing up: the pointer is clearly above the hero (a display arranged above).
        var y = false
    }

    /// The glove sprite in pt: one art pixel per point, like the hero.
    static let glove = CGSize(width: 15, height: 20)
    /// As authored (pointing down, finger on the left; x from the left, y down from the top): the bottom centre of the
    /// fingertip, which lands exactly on the pointer, and the point inside the cuff where the thread enters.
    static let tipAnchor = CGPoint(x: 5.5, y: 20)
    static let cuffAnchor = CGPoint(x: 9, y: 2)
    /// Window corner radius for the outline (macOS 26 rounds windows more).
    static let windowRadius: CGFloat = ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)) ? 16 : 10

    /// A finite, non-empty rectangle, or nil (a vanished or degenerate target draws nothing).
    static func usable(_ rect: CGRect) -> CGRect? {
        guard !rect.isNull, !rect.isInfinite else { return nil }
        let r = rect.standardized
        guard r.minX.isFinite, r.minY.isFinite, r.width.isFinite, r.height.isFinite, r.width >= 1, r.height >= 1 else {
            return nil
        }
        return r
    }

    /// One trimmed line, or nil when nothing readable is left.
    static func caption(_ text: String) -> String? {
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return line.isEmpty ? nil : line
    }

    /// Which way the glove faces. Bands around the hero keep it from flickering at the start of a drag.
    static func flip(pointer: CGPoint, origin: CGPoint, previous: Flip?) -> Flip {
        let dx = pointer.x - origin.x, dy = pointer.y - origin.y
        var flip = previous ?? Flip(x: dx >= 0, y: dy > 24)
        if dx > 6 { flip.x = true } else if dx < -6 { flip.x = false }
        if dy > 24 { flip.y = true } else if dy < -24 { flip.y = false }
        return flip
    }

    /// On the device pixel grid of `scale` (Retina keeps half points).
    static func snap(_ value: CGFloat, scale: CGFloat) -> CGFloat {
        let s = max(scale.rounded(), 1)
        return (value * s).rounded() / s
    }

    /// Where an authored sprite point lands in a placed frame, mirrored as `flip` says.
    static func place(_ point: CGPoint, in frame: CGRect, flip: Flip) -> CGPoint {
        CGPoint(x: frame.minX + (flip.x ? glove.width - point.x : point.x),
                y: frame.minY + (flip.y ? point.y : glove.height - point.y))
    }

    /// The sprite frame whose fingertip is on `tip`, its origin on the device pixel grid so the art stays crisp.
    static func gloveFrame(tip: CGPoint, flip: Flip, scale: CGFloat) -> CGRect {
        let at = place(tipAnchor, in: CGRect(origin: .zero, size: glove), flip: flip)
        return CGRect(origin: CGPoint(x: snap(tip.x - at.x, scale: scale), y: snap(tip.y - at.y, scale: scale)), size: glove)
    }

    /// Where the thread enters the glove placed for `tip`.
    static func cuff(tip: CGPoint, flip: Flip, scale: CGFloat) -> CGPoint {
        place(cuffAnchor, in: gloveFrame(tip: tip, flip: flip, scale: scale), flip: flip)
    }

    /// Cubic control points from the hero to the cuff: the thread leaves the hero toward the hand, enters the cuff
    /// straight along the arm, and the spring's lag bends its belly (more near the hand, like a whip).
    static func thread(from origin: CGPoint, to end: CGPoint, up: Bool, lag: CGVector) -> [CGPoint] {
        let dx = end.x - origin.x, dy = end.y - origin.y
        let length = hypot(dx, dy)
        let side: CGFloat = up ? 1 : -1
        let reach = min(max(length * 0.36, 2), 160)
        let limit = min(length * 0.6, 140)
        let size = hypot(lag.dx, lag.dy)
        let k = size > limit ? limit / size : 1
        let bend = CGVector(dx: lag.dx * k, dy: lag.dy * k)
        return [origin,
                CGPoint(x: origin.x + dx * 0.25 + bend.dx * 0.45, y: origin.y + side * reach * 0.6 + bend.dy * 0.45),
                CGPoint(x: end.x + bend.dx * 0.85, y: end.y - side * reach + bend.dy * 0.85),
                end]
    }

    /// The part of a cubic from its start to `t` (de Casteljau).
    static func split(_ c: [CGPoint], at t: CGFloat) -> [CGPoint] {
        guard c.count == 4 else { return c }
        func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
        let a = mix(c[0], c[1]), b = mix(c[1], c[2]), d = mix(c[2], c[3])
        let ab = mix(a, b), bd = mix(b, d)
        return [c[0], a, ab, mix(ab, bd)]
    }

    /// Bounding box of the control points (it contains the curve).
    static func hull(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .null }
        return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    static func smooth(_ t: CGFloat, _ from: CGFloat, _ to: CGFloat) -> CGFloat {
        let x = min(max((t - from) / (to - from), 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// The highlight just outside the target on whole points: a window gets 3 pt and its corner radius, a precise
    /// area 2 pt.
    static func outline(_ target: CGRect, precise: Bool) -> HandOverlayFrame.Outline {
        let outset: CGFloat = precise ? 2 : 3
        let rect = target.insetBy(dx: -outset, dy: -outset).integral
        let radius = min((precise ? 5 : windowRadius) + outset, min(rect.width, rect.height) / 2)
        return HandOverlayFrame.Outline(rect: rect, radius: max(radius, 0), precise: precise)
    }

    /// Beside the glove on the side the finger leads to, level with the palm, so it never covers the fingertip or
    /// what it points at; switches sides at a screen edge and stays on the screen.
    static func captionFrame(size: CGSize, glove: CGRect, right: Bool, within screen: CGRect?, scale: CGFloat) -> CGRect {
        let gap: CGFloat = 6, margin: CGFloat = 4
        var x = right ? glove.maxX + gap : glove.minX - gap - size.width
        var y = glove.midY - size.height / 2
        if let screen {
            if right, x + size.width > screen.maxX - margin { x = glove.minX - gap - size.width }
            if !right, x < screen.minX + margin { x = glove.maxX + gap }
            x = min(max(x, screen.minX + margin), screen.maxX - margin - size.width)
            y = min(max(y, screen.minY + margin), screen.maxY - margin - size.height)
        }
        return CGRect(x: snap(x, scale: scale), y: snap(y, scale: scale), width: size.width, height: size.height)
    }
}

/// The thread's belly: a damped spring chasing the cuff (ζ ≈ 0.58: one soft overshoot, at rest in about 0.6 s).
struct HandOverlaySpring: Equatable {
    static let stiffness: CGFloat = 170
    static let damping: CGFloat = 15

    var position: CGPoint
    var velocity = CGVector.zero

    /// Semi-implicit Euler in steps of at most 1/240 s; a long frame is capped, so a stall never explodes.
    mutating func step(toward target: CGPoint, dt: CGFloat) {
        var left = min(max(dt, 0), 0.1)
        while left > 0 {
            let h = min(left, 1.0 / 240)
            velocity.dx += (Self.stiffness * (target.x - position.x) - Self.damping * velocity.dx) * h
            velocity.dy += (Self.stiffness * (target.y - position.y) - Self.damping * velocity.dy) * h
            position.x += velocity.dx * h
            position.y += velocity.dy * h
            left -= h
        }
    }

    /// Snaps to rest once the motion is below what a display shows; true when at rest.
    mutating func settle(at target: CGPoint) -> Bool {
        guard hypot(target.x - position.x, target.y - position.y) < 0.2, hypot(velocity.dx, velocity.dy) < 4 else {
            return false
        }
        position = target
        velocity = .zero
        return true
    }
}

/// sRGB ink. Ice and mint match Tokens.Hand; the glove keeps the hero's own inks (HandOverlayArt).
struct HandOverlayInk: Hashable, Sendable {
    let color: Tokens.RGBA

    static let silver = Self(color: Tokens.Hand.silver)
    static let glow = Self(color: Tokens.Hand.glow)
    static let ice = Self(color: Tokens.Hand.ice)
    static let mint = Self(color: Tokens.Hand.mint)
    static let shade = Self(color: Tokens.Palette.black)
    static let pill = Self(color: Tokens.Hand.background.opacity(0.9))

    static func accent(precise: Bool) -> HandOverlayInk { precise ? mint : ice }

    func opacity(_ alpha: Double) -> HandOverlayInk { Self(color: color.opacity(alpha)) }

    var cg: CGColor {
        CGColor(srgbRed: color.r, green: color.g, blue: color.b, alpha: color.a)
    }
}

// MARK: - Art

/// Pixel art and caption bitmaps, cached.
@MainActor
enum HandOverlayArt {
    /// The glove as authored: pointing down, thumb and finger on the left, cuff on top where the thread enters. Inks
    /// are the hero's glove white `w`, its cool shade `c` and its darkest ink `k` as the outline, so it reads on white.
    static let rows = [
        ".....kkkkkkkk..",
        "....kwwwwwwwwk.",
        "....kwwwwwwwck.",
        "....kcccccccck.",
        "...kkkkkkkkkkkk",
        "...kwwwwwwwwwck",
        ".kkkwwwwwwwwwck",
        "kwwcwwwwwwwwwck",
        "kwwcwwwwwwwwwck",
        "kwwcwwwwwwwwcck",
        ".kwcwwwkwwcwwck",
        ".kkkwwwkwwcwwck",
        "...kwwwkkkkkkk.",
        "...kwwck.......",
        "...kwwck.......",
        "...kwwck.......",
        "...kwwck.......",
        "...kwwck.......",
        "...kwwck.......",
        "....kkk........",
    ]
    static let inks: [Character: UInt32] = ["w": 0xFFFFFF, "c": 0xBDCDE3, "k": 0x291822]
    static let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
    private static var gloves: [HandOverlayGeometry.Flip: CGImage] = [:]
    private static var measured: (text: String, size: CGSize)?

    /// The sprite mirrored as asked, plus a one-pixel shadow to the right and below: (15 + 1) × (20 + 1) px.
    static func glove(_ flip: HandOverlayGeometry.Flip) -> CGImage? {
        if let image = gloves[flip] { return image }
        let grid = rows.map(Array.init)
        let w = Int(HandOverlayGeometry.glove.width), h = Int(HandOverlayGeometry.glove.height)
        func ink(_ x: Int, _ y: Int) -> UInt32? {
            guard x >= 0, y >= 0, x < w, y < h, y < grid.count else { return nil }
            let row = grid[flip.y ? h - 1 - y : y]
            let column = flip.x ? w - 1 - x : x
            return column < row.count ? inks[row[column]] : nil
        }
        let width = w + 1, height = h + 1
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                if let color = ink(x, y) {
                    bytes[i] = UInt8(color >> 16 & 0xFF)
                    bytes[i + 1] = UInt8(color >> 8 & 0xFF)
                    bytes[i + 2] = UInt8(color & 0xFF)
                    bytes[i + 3] = 0xFF
                } else if ink(x - 1, y - 1) != nil {
                    bytes[i + 3] = 0x47 // black at 28 %, premultiplied
                }
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        gloves[flip] = image
        return image
    }

    /// Pill size for a caption: dot, one line of at most 180 pt of text, height from the font.
    static func captionSize(_ text: String) -> CGSize {
        if let measured, measured.text == text { return measured.size }
        let width = min(ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width), 180)
        let size = CGSize(width: 17 + width + 8, height: max(18, ceil(font.capHeight) + 10))
        measured = (text, size)
        return size
    }

    /// A dark pill with an accent dot and one line of white text (tail-truncated), drawn at the screen's scale, so it
    /// reads on light and dark backgrounds alike.
    static func caption(_ text: String, ink: HandOverlayInk, size: CGSize, scale: CGFloat) -> CGImage? {
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        let pill = CGRect(origin: .zero, size: size)
        let radius = size.height / 2
        context.addPath(CGPath(roundedRect: pill, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setFillColor(HandOverlayInk.pill.cg)
        context.fillPath()
        context.addPath(CGPath(roundedRect: pill.insetBy(dx: 0.25, dy: 0.25), cornerWidth: radius - 0.25,
                               cornerHeight: radius - 0.25, transform: nil))
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.14))
        context.setLineWidth(0.5)
        context.strokePath()
        context.setFillColor(ink.cg)
        context.fillEllipse(in: CGRect(x: 7, y: (size.height - 5) / 2, width: 5, height: 5))
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let string = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: NSColor(white: 1, alpha: 0.94), .paragraphStyle: style,
        ])
        // Capitals centred in the pill, baseline on the device pixel grid.
        let baseline = HandOverlayGeometry.snap((size.height - font.capHeight) / 2, scale: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        string.draw(with: CGRect(x: 17, y: baseline + font.descender, width: size.width - 17 - 8,
                                 height: font.ascender - font.descender),
                    options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }
}

// MARK: - Layers

/// The layers of one surface (a screen's panel or an offscreen render), in that surface's coordinates.
@MainActor
final class HandOverlayLayers {
    let root = CALayer()
    private let target = CALayer()
    private let band = CAShapeLayer()
    private let rim = CAShapeLayer()
    private let line = CAShapeLayer()
    private let thread = CALayer()
    private let glow = CALayer()
    private let shade = CAShapeLayer()
    private let core = CAShapeLayer()
    private let glove = CALayer()
    private let caption = CALayer()
    private var origin = CGPoint.zero
    private var scale: CGFloat = 0
    private var outline: HandOverlayFrame.Outline?
    private var flip: HandOverlayGeometry.Flip?
    private var drawn: (caption: HandOverlayFrame.Caption, scale: CGFloat)?

    init() {
        root.anchorPoint = .zero
        for layer in [target, thread] {
            layer.anchorPoint = .zero
            root.addSublayer(layer)
        }
        // Focus-ring style: a soft band with a faint fill, a dark rim for light windows, a crisp 2 pt line.
        target.opacity = 0
        for layer in [band, rim, line] {
            layer.fillColor = nil
            layer.lineJoin = .round
            target.addSublayer(layer)
        }
        band.lineWidth = 8
        rim.lineWidth = 4
        rim.strokeColor = HandOverlayInk.shade.opacity(0.22).cg
        line.lineWidth = 2
        // Neon on dark backgrounds (a blurred glow from an explicit shadow path, no offscreen pass), a dark rim under
        // the silver core for light ones.
        glow.shadowColor = HandOverlayInk.glow.cg
        glow.shadowOpacity = 0.9
        glow.shadowRadius = 3.5
        glow.shadowOffset = .zero
        shade.strokeColor = HandOverlayInk.shade.opacity(0.32).cg
        shade.lineWidth = 2.8
        core.strokeColor = HandOverlayInk.silver.cg
        core.lineWidth = 1.3
        for layer in [shade, core] {
            layer.fillColor = nil
            layer.lineCap = .round
            layer.lineJoin = .round
        }
        for layer in [glow, shade, core] { thread.addSublayer(layer) }
        thread.isHidden = true
        glove.magnificationFilter = .nearest
        glove.minificationFilter = .nearest
        glove.contentsGravity = .resize
        glove.isHidden = true
        caption.contentsGravity = .resize
        caption.opacity = 0
        root.addSublayer(glove)
        root.addSublayer(caption)
    }

    /// `offset` is the surface's origin in global coordinates; `animated` false shows the state at once.
    func apply(_ frame: HandOverlayFrame, offset: CGPoint, scale: CGFloat, animated: Bool, reduceMotion: Bool) {
        if scale != self.scale {
            self.scale = scale
            for layer in [root, target, band, rim, line, thread, glow, shade, core, glove, caption] {
                layer.contentsScale = scale
            }
        }
        let moved = offset != origin
        origin = offset
        setOutline(frame.outline, animated: animated && !moved, reduceMotion: reduceMotion, force: moved)
        setThread(frame.thread, alpha: frame.threadAlpha)
        setGlove(frame.glove, flip: frame.flip, alpha: frame.gloveAlpha)
        setCaption(frame.caption, animated: animated)
        root.opacity = Float(frame.opacity)
    }

    /// Nothing drawn (the panel is being ordered out).
    func reset() {
        for layer in [root, target, band, rim, line, caption] { layer.removeAllAnimations() }
        outline = nil
        target.opacity = 0
        caption.opacity = 0
        thread.isHidden = true
        glove.isHidden = true
        root.opacity = 1
    }

    /// The first frame of a drag fades in.
    func appear() {
        root.add(Self.animation("opacity", from: Float(0), to: Float(1), 0.12), forKey: "appear")
    }

    private func local(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - origin.x, y: point.y - origin.y) }
    private func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -origin.x, dy: -origin.y) }

    private func setOutline(_ new: HandOverlayFrame.Outline?, animated: Bool, reduceMotion: Bool, force: Bool) {
        let old = outline
        guard new != old || force else { return }
        outline = new
        guard let new else {
            Self.fade(target, to: 0, animated ? 0.14 : 0)
            return
        }
        let path = Self.rounded(local(new.rect), new.radius)
        let ink = HandOverlayInk.accent(precise: new.precise)
        let shapes = [band, rim, line]
        let paths = shapes.map { $0.presentation()?.path ?? $0.path }
        let colors = [band, line].map { $0.presentation()?.strokeColor ?? $0.strokeColor }
        for shape in shapes { shape.path = path }
        band.strokeColor = ink.opacity(0.24).cg
        band.fillColor = ink.opacity(new.precise ? 0.09 : 0.05).cg
        line.strokeColor = ink.cg
        line.lineDashPattern = new.precise ? nil : Tokens.Hand.windowDash
        if animated, !reduceMotion, old == nil {
            // Settles onto the target from a little outside, like a focus ring.
            let start = Self.rounded(local(new.rect.insetBy(dx: -6, dy: -6)), new.radius + 6)
            for shape in shapes { shape.add(Self.animation("path", from: start, to: path, 0.22), forKey: "path") }
        } else if animated, !reduceMotion, let old, old.rect != new.rect {
            for (shape, from) in zip(shapes, paths) {
                shape.add(Self.animation("path", from: from, to: path, 0.18), forKey: "path")
            }
        }
        if animated, let old, old.precise != new.precise {
            for (shape, from) in zip([band, line], colors) {
                shape.add(Self.animation("strokeColor", from: from, to: shape.strokeColor, 0.16), forKey: "strokeColor")
            }
        }
        Self.fade(target, to: 1, animated && old == nil ? 0.16 : 0)
    }

    private func setThread(_ curve: [CGPoint]?, alpha: CGFloat) {
        guard let curve, curve.count == 4 else {
            thread.isHidden = true
            return
        }
        let path = CGMutablePath()
        path.move(to: local(curve[0]))
        path.addCurve(to: local(curve[3]), control1: local(curve[1]), control2: local(curve[2]))
        shade.path = path
        core.path = path
        glow.shadowPath = path.copy(strokingWithWidth: 1.6, lineCap: .round, lineJoin: .round, miterLimit: 4)
        thread.opacity = Float(alpha)
        thread.isHidden = false
    }

    private func setGlove(_ frame: CGRect?, flip: HandOverlayGeometry.Flip, alpha: CGFloat) {
        guard let frame else {
            glove.isHidden = true
            return
        }
        if flip != self.flip {
            glove.contents = HandOverlayArt.glove(flip)
            self.flip = flip
        }
        // The image carries its one-pixel shadow to the right of and below the sprite.
        glove.frame = CGRect(x: frame.minX - origin.x, y: frame.minY - 1 - origin.y,
                             width: frame.width + 1, height: frame.height + 1)
        glove.opacity = Float(alpha)
        glove.isHidden = false
    }

    private func setCaption(_ new: HandOverlayFrame.Caption?, animated: Bool) {
        guard let new else {
            if caption.opacity > 0 { Self.fade(caption, to: 0, animated ? 0.12 : 0) }
            return
        }
        if let drawn, drawn.scale == scale, drawn.caption.text == new.text, drawn.caption.ink == new.ink,
           drawn.caption.frame.size == new.frame.size {
            // Same bitmap; only the position changes.
        } else {
            caption.contents = HandOverlayArt.caption(new.text, ink: new.ink, size: new.frame.size, scale: scale)
        }
        drawn = (new, scale)
        caption.frame = local(new.frame)
        if caption.opacity < 1 { Self.fade(caption, to: 1, animated ? 0.12 : 0) }
    }

    private static func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
        let r = max(0, min(radius, rect.width / 2, rect.height / 2))
        return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
    }

    private static func fade(_ layer: CALayer, to value: Float, _ duration: CFTimeInterval) {
        let from = layer.presentation()?.opacity ?? layer.opacity
        layer.opacity = value
        if duration > 0, from != value {
            layer.add(animation("opacity", from: from, to: value, duration), forKey: "opacity")
        } else {
            layer.removeAnimation(forKey: "opacity")
        }
    }

    private static func animation(_ key: String, from: Any?, to: Any?, _ duration: CFTimeInterval) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        // Quick to leave, soft to land.
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
        return animation
    }
}

/// Offscreen drawing of one frame through the real layer tree (self-test and visual QA); opens no window.
@MainActor
enum HandOverlayRender {
    /// `area` is the global rectangle to draw (a screen's frame or less), `scale` its backing scale.
    static func image(_ frame: HandOverlayFrame, area: CGRect, scale: CGFloat) -> CGImage? {
        let width = Int((area.width * scale).rounded()), height = Int((area.height * scale).rounded())
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let layers = HandOverlayLayers()
        layers.root.frame = CGRect(origin: .zero, size: area.size)
        layers.apply(frame, offset: area.origin, scale: scale, animated: false, reduceMotion: true)
        context.scaleBy(x: scale, y: scale)
        layers.root.render(in: context)
        return context.makeImage()
    }
}
