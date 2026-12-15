import AppKit
import QuartzCore

// «Рука Домового», the drawing (docs/HAND.md). While the user drags from the hero at the notch to a window, a
// transparent, click-through layer shows one pixel glove on a thin thread. It points while searching, then holds the
// top left of the target. Only a protected field gets a caption. The frame is hollow and monochrome.
// On release the thread snaps back into the hero (a short fade under Reduce Motion). Input is global AppKit
// coordinates (y up). One panel per screen the drawing touches, at the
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
    private var pointer = CGPoint.zero
    private var live = HandOverlayFrame()
    private var landing: (start: CFTimeInterval, from: CGPoint, target: HandOverlayFrame)?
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

    /// A solid line marks an element or Shift selection, dashes mark a whole window.
    func update(origin: CGPoint, pointer: CGPoint, target: CGRect?, warning: String? = nil,
                precise: Bool, reduceMotion: Bool, following: Bool = false) {
        guard origin.x.isFinite, origin.y.isFinite, pointer.x.isFinite, pointer.y.isFinite else { return }
        let appearing = phase == .hidden
        self.pointer = pointer
        self.reduceMotion = reduceMotion
        flip = HandOverlayGeometry.flip(pointer: pointer, origin: origin, previous: appearing ? nil : flip)
        let screens = NSScreen.screens
        let display = Self.screen(at: pointer, in: screens)
        scale = display?.backingScaleFactor ?? scale
        let next = HandOverlayFrame.live(origin: origin, pointer: pointer, target: target, warning: warning,
                                         precise: precise, flip: flip, scale: scale, screen: display?.frame,
                                         following: following)
        let now = CACurrentMediaTime()
        if phase == .live, !reduceMotion, !following, next.outline != nil,
           case .pointing = live.pose, let from = live.thread?.last {
            landing = (now, from, next)
        } else if reduceMotion || landing?.target != next {
            landing = nil
        }
        live = next
        advanceGrip(at: now)
        guard let cuff = live.thread?.last else { return }
        // A new drag, one resumed while the thread was leaving, or Reduce Motion: no swing to catch up on.
        if phase != .live || reduceMotion { spring = HandOverlaySpring(position: cuff) }
        phase = .live
        leaving = nil
        let rest = spring.settle(at: cuff)
        if !rest { live.bend(toward: spring.position) }
        present(live, screens: screens, appearing: appearing)
        if rest && landing == nil { stopLink() } else { startLink(screens) }
    }

    private func advanceGrip(at now: CFTimeInterval) {
        guard let landing else { return }
        let t = CGFloat((now - landing.start) / Tokens.Hand.gripDuration)
        live = landing.target.approaching(from: landing.from, progress: t, scale: scale)
        if t >= 1 { self.landing = nil }
    }

    /// Release or cancel. Animated: the thread snaps back into the hero (a fade under Reduce Motion); otherwise every
    /// panel is ordered out at once.
    func hide(animated: Bool) {
        landing = nil
        guard phase != .hidden else { return }
        guard animated else { return finish() }
        guard phase == .live else { return }
        let screens = NSScreen.screens
        let last = live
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
            advanceGrip(at: now)
            guard let cuff = live.thread?.last else { return finish() }
            spring.step(toward: cuff, dt: CGFloat(dt))
            let rest = spring.settle(at: cuff)
            live.bend(toward: spring.position)
            present(live, screens: screens, appearing: false)
            if rest && landing == nil { stopLink() }
        case .retracting, .fading:
            guard let leaving else { return finish() }
            let t = CGFloat((now - leaving.start) / leaving.duration)
            guard t < 1 else { return finish() }
            present(leavingFrame(leaving, max(0, t)), screens: screens, appearing: false)
        }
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
        landing = nil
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
            panel.layers.apply(frame, offset: screen.frame.origin, scale: screen.backingScaleFactor)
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
    }

    // The pose survives retraction, even once the selection border has disappeared.
    enum Pose: Hashable {
        case pointing(HandOverlayGeometry.Flip)
        case grip
        case sideGrip(HandOverlayGeometry.Flip)
    }

    /// Cubic control points from the hero to the cuff.
    var thread: [CGPoint]?
    var threadAlpha: CGFloat = 1
    /// The sprite's origin is on the device pixel grid.
    var glove: CGRect?
    var pose = Pose.pointing(.init())
    var gloveAlpha: CGFloat = 1
    var outline: Outline?
    var caption: Caption?
    var opacity: CGFloat = 1

    /// Everything that may draw, including the strokes on either side of their paths.
    var bounds: CGRect {
        var area = CGRect.null
        if let thread { area = area.union(HandOverlayGeometry.hull(thread).insetBy(dx: -2, dy: -2)) }
        if let glove { area = area.union(glove) }
        if let outline { area = area.union(outline.rect.insetBy(dx: -2, dy: -2)) }
        if let caption { area = area.union(caption.frame) }
        return area
    }

    /// While moving, follow the pointer even over a known target. Only a resting hand grips its corner.
    @MainActor
    static func live(origin: CGPoint, pointer: CGPoint, target: CGRect?, warning: String? = nil, precise: Bool,
                     flip: HandOverlayGeometry.Flip, scale: CGFloat, screen: CGRect?, following: Bool = false) -> HandOverlayFrame {
        var frame = HandOverlayFrame()
        let cuff: CGPoint
        let area = target.flatMap(HandOverlayGeometry.usable)
        frame.outline = area.map { HandOverlayGeometry.outline($0, precise: precise, screen: screen) }
        if !following, let area, let outline = frame.outline {
            let grip = HandOverlayGrip(on: outline.rect, avoiding: CGPoint(x: area.midX, y: area.midY), screen: screen)
            frame.pose = grip.pose
            frame.glove = grip.frame
            cuff = grip.cuff
        } else {
            let glove = HandOverlayGeometry.gloveFrame(tip: pointer, flip: flip, scale: scale)
            frame.pose = .pointing(flip)
            frame.glove = glove
            cuff = HandOverlayGeometry.place(HandOverlayGeometry.cuffAnchor, in: glove, flip: flip)
            if let text = warning.flatMap(HandOverlayGeometry.caption) {
                let size = HandOverlayArt.captionSize(text)
                let at = HandOverlayGeometry.captionFrame(size: size, glove: glove, right: flip.x, within: screen, scale: scale)
                frame.caption = Caption(text: text, frame: at)
            }
        }
        frame.thread = HandOverlayGeometry.thread(from: origin, to: cuff, lag: .zero)
        return frame
    }

    /// Move the glove and its thread attachment together. Leave the highlighted pixels unchanged.
    func approaching(from start: CGPoint, progress: CGFloat, scale: CGFloat) -> Self {
        guard progress < 1, let glove, let origin = thread?.first, let cuff = thread?.last else { return self }
        let weight = 1 - HandOverlayGeometry.smooth(progress, 0, 1)
        let dx = HandOverlayGeometry.snap((start.x - cuff.x) * weight, scale: scale)
        let dy = HandOverlayGeometry.snap((start.y - cuff.y) * weight, scale: scale)
        var frame = self
        frame.glove = glove.offsetBy(dx: dx, dy: dy)
        let end = CGPoint(x: cuff.x + dx, y: cuff.y + dy)
        frame.thread = HandOverlayGeometry.thread(from: origin, to: end, lag: .zero)
        return frame
    }

    /// Only the two control points change, never the thread's attachment to the cuff.
    mutating func bend(toward spring: CGPoint) {
        guard let origin = thread?.first, let cuff = thread?.last else { return }
        let lag = CGVector(dx: spring.x - cuff.x, dy: spring.y - cuff.y)
        thread = HandOverlayGeometry.thread(from: origin, to: cuff, lag: lag)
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

    /// Cubic control points from the hero to the cuff: the thread leaves the hero toward the hand, enters the cuff
    /// straight along the arm, and the spring's lag bends its belly (more near the hand, like a whip).
    static func thread(from origin: CGPoint, to end: CGPoint, lag: CGVector) -> [CGPoint] {
        let dx = end.x - origin.x, dy = end.y - origin.y
        let length = hypot(dx, dy)
        // The top of a maximized window can put the cuff level with the hero. Keep the curve on screen.
        let rise = (dy > 0 ? 1 : -1) * min(abs(dy) * 0.6, length * 0.36, 160)
        let limit = min(length * 0.6, 140)
        let size = hypot(lag.dx, lag.dy)
        let k = size > limit ? limit / size : 1
        let bend = CGVector(dx: lag.dx * k, dy: min(max(lag.dy * k, -abs(rise) / 2), abs(rise) / 2))
        return [origin,
                CGPoint(x: origin.x + dx * 0.25 + bend.dx * 0.45, y: origin.y + rise * 0.6 + bend.dy * 0.45),
                CGPoint(x: end.x + bend.dx * 0.85, y: end.y - rise + bend.dy * 0.85),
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

    /// Keep the border on screen even for a maximized window. Never change the actual capture rectangle.
    static func outline(_ target: CGRect, precise: Bool, screen: CGRect? = nil) -> HandOverlayFrame.Outline {
        var rect = target.insetBy(dx: -2, dy: -2).integral
        if let screen {
            let visible = rect.intersection(screen.insetBy(dx: 1, dy: 1))
            if !visible.isEmpty { rect = visible }
        }
        let radius = min(Tokens.Hand.selectionRadius, min(rect.width, rect.height) / 2)
        return HandOverlayFrame.Outline(rect: rect, radius: radius, precise: precise)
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

// MARK: - Art

/// A hand over the front of the frame. Sprite coordinates start at the top left and count down.
struct HandOverlayGrip {
    static let rows = [
        "...kkkkkk.............",
        "..kkwwwwwk............",
        ".kwwwwwwck.kkkk.......",
        ".kwwwwcckkkwwwwkkk....",
        ".kwwcckkwwwwwwwwwwkk..",
        "..kkkkwwwwwwkwwwwkwwk.",
        "..kwwwwwwwwckwwwckwwck",
        ".kwwwwkwwwwckwwwckwwck",
        "kwwwwckwwwwckwwwckwwck",
        "kwwwwckwwwwckwwwckccck",
        "kwwwwckwcccckwwwckkkk.",
        "kwwwwckkccckkwccck....",
        ".kwwwwkkkkk..kcck.....",
        ".kwwwwwwwck...kk......",
        "..kwwwwwwck...........",
        "...kccccck............",
        "...kkkkkk.............",
    ]
    /// At a display edge a downward grip can hide a small button. These fingers wrap its left side.
    static let sideRows = [
        ".....kkkkkkkk.",
        "....kwwwwwwwwk",
        ".kkkwwwwwwccck",
        "kwwkwwwwkkkkk.",
        "kwwkwwwwwwwwck",
        "kwwkwwwwwccck.",
        "kcckwwwwkkkk..",
        ".kkkwwwwwwwk..",
        "....kccccck...",
        ".....kkkkk....",
    ]
    private static let corner = CGPoint(x: 7, y: 8)
    private static let sleeve = CGPoint(x: 5.5, y: 1.5)
    private static let size = CGSize(width: CGFloat(rows[0].count) * Tokens.Hand.gripPixel,
                                     height: CGFloat(rows.count) * Tokens.Hand.gripPixel)
    let pose: HandOverlayFrame.Pose
    let frame: CGRect
    let cuff: CGPoint

    init(on rect: CGRect, avoiding center: CGPoint, screen: CGRect?) {
        let pixel = Tokens.Hand.gripPixel
        let size = Self.size
        let reach = size.height - Self.corner.y * pixel
        // A short control only gets the fingertips. Keep its centre visible.
        let overlap = min(reach, max(1, floor(rect.height / 3)))
        var x = rect.minX - Self.corner.x * pixel
        var y = rect.maxY - overlap
        if let screen {
            y = min(max(y, screen.minY), screen.maxY - size.height)
            x = max(x, screen.minX)
            let cramped = x + size.width > screen.maxX || (x == screen.minX && rect.width < 10)
            if cramped || (y <= center.y && x + size.width >= center.x) {
                self = Self(sideOf: rect, avoiding: center, screen: screen)
                return
            }
        }
        pose = .grip
        frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        cuff = CGPoint(x: frame.minX + Self.sleeve.x * pixel, y: frame.maxY - Self.sleeve.y * pixel)
    }

    private init(sideOf rect: CGRect, avoiding center: CGPoint, screen: CGRect) {
        let columns = CGFloat(Self.sideRows[0].count), rows = CGFloat(Self.sideRows.count)
        let left = floor(center.x - screen.minX), above = ceil(screen.maxY - center.y) - 1
        // At the physical corner even the small sprite may need to approach from the other side.
        let room = max(left / columns, above / rows)
        let nearLeft = rect.minX - screen.minX < columns
        let mirrored = room < 0.5 || (nearLeft && center.x - rect.minX < 6)
        let limit: CGFloat = nearLeft ? 1 : Tokens.Hand.gripPixel
        let unit = mirrored ? 1 : min(limit, room >= 1 ? floor(room) : room)
        let w = floor(columns * unit), h = floor(rows * unit)
        let finger = max(1, floor(2 * unit))
        let reach = min(finger, max(1, floor(center.x - rect.minX)))
        let x = mirrored ? floor(center.x) + 1 : max(screen.minX, rect.minX + reach - w)
        let top = min(screen.maxY, rect.maxY + finger)
        let y = !mirrored && x + w > center.x ? max(top - h, floor(center.y) + 1) : top - h
        frame = CGRect(x: x, y: max(y, screen.minY), width: w, height: h)
        pose = .sideGrip(.init(x: mirrored, y: rect.maxY < frame.midY))
        cuff = CGPoint(x: mirrored ? frame.maxX - finger : frame.minX + finger, y: frame.midY)
    }
}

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
    private static var gloves: [HandOverlayFrame.Pose: CGImage] = [:]
    private static var measured: (text: String, size: CGSize)?

    /// One bitmap per pose. Scale only at the layer, with nearest-neighbour sampling.
    static func glove(_ pose: HandOverlayFrame.Pose) -> CGImage? {
        if let image = gloves[pose] { return image }
        let grid: [[Character]]
        let flip: HandOverlayGeometry.Flip
        switch pose {
        case .pointing(let direction):
            grid = rows.map(Array.init)
            flip = direction
        case .grip:
            grid = HandOverlayGrip.rows.map(Array.init)
            flip = .init()
        case .sideGrip(let direction):
            grid = HandOverlayGrip.sideRows.map(Array.init)
            flip = direction
        }
        let width = grid.first?.count ?? 0, height = grid.count
        guard width > 0, grid.allSatisfy({ $0.count == width }) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            let row = grid[flip.y ? height - 1 - y : y]
            for x in 0..<width {
                guard let color = inks[row[flip.x ? width - 1 - x : x]] else { continue }
                let i = (y * width + x) * 4
                bytes[i] = UInt8(color >> 16 & 0xFF)
                bytes[i + 1] = UInt8(color >> 8 & 0xFF)
                bytes[i + 2] = UInt8(color & 0xFF)
                bytes[i + 3] = 0xFF
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: width * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        gloves[pose] = image
        return image
    }

    /// Pill size for a warning: one line of at most 180 pt of text, height from the font.
    static func captionSize(_ text: String) -> CGSize {
        if let measured, measured.text == text { return measured.size }
        let width = min(ceil(NSAttributedString(string: text, attributes: [.font: font]).size().width), 180)
        let size = CGSize(width: width + 2 * Tokens.Hand.padding, height: max(18, ceil(font.capHeight) + 10))
        measured = (text, size)
        return size
    }

    /// A dark pill with one line of white text (tail-truncated), drawn at the screen's scale, so it
    /// reads on light and dark backgrounds alike.
    static func caption(_ text: String, size: CGSize, scale: CGFloat) -> CGImage? {
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        let pill = CGRect(origin: .zero, size: size)
        let radius = size.height / 2
        context.addPath(CGPath(roundedRect: pill, cornerWidth: radius, cornerHeight: radius, transform: nil))
        context.setFillColor(Tokens.Hand.background.opacity(0.94).nsColor.cgColor)
        context.fillPath()
        context.addPath(CGPath(roundedRect: pill.insetBy(dx: 0.25, dy: 0.25), cornerWidth: radius - 0.25,
                               cornerHeight: radius - 0.25, transform: nil))
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.14))
        context.setLineWidth(0.5)
        context.strokePath()
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let string = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: NSColor(white: 1, alpha: 0.94), .paragraphStyle: style,
        ])
        // Capitals centred in the pill, baseline on the device pixel grid.
        let baseline = HandOverlayGeometry.snap((size.height - font.capHeight) / 2, scale: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        string.draw(with: CGRect(x: Tokens.Hand.padding, y: baseline + font.descender,
                                 width: size.width - 2 * Tokens.Hand.padding,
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
    private let rim = CAShapeLayer()
    private let line = CAShapeLayer()
    private let thread = CAShapeLayer()
    private let glove = CALayer()
    private let caption = CALayer()
    private var origin = CGPoint.zero
    private var scale: CGFloat = 0
    private var outline: HandOverlayFrame.Outline?
    private var drawn: (text: String, scale: CGFloat)?

    init() {
        root.anchorPoint = .zero
        for layer in [rim, line, thread] {
            layer.anchorPoint = .zero
            layer.fillColor = nil
            layer.lineJoin = .round
            root.addSublayer(layer)
        }
        rim.lineWidth = Tokens.Hand.selectionWidth
        rim.strokeColor = Tokens.Hand.graphite.nsColor.cgColor
        line.lineWidth = Tokens.Hand.selectionCore
        line.strokeColor = Tokens.Hand.paper.nsColor.cgColor
        thread.lineCap = .round
        thread.lineWidth = Tokens.Hand.threadWidth
        thread.strokeColor = Tokens.Hand.thread.nsColor.cgColor
        glove.magnificationFilter = .nearest
        glove.minificationFilter = .nearest
        root.addSublayer(glove)
        root.addSublayer(caption)
    }

    /// The outline and fingers move in one transaction. Animating just the border would detach the grip
    /// and show a different rectangle than the one a fast mouse-up captures.
    func apply(_ frame: HandOverlayFrame, offset: CGPoint, scale: CGFloat) {
        if scale != self.scale {
            self.scale = scale
            for layer in [root, rim, line, thread, glove, caption] { layer.contentsScale = scale }
        }
        if offset != origin || outline != frame.outline {
            origin = offset
            setOutline(frame.outline)
        }
        setThread(frame.thread, alpha: frame.threadAlpha)
        if let rect = frame.glove {
            glove.contents = HandOverlayArt.glove(frame.pose)
            glove.frame = local(rect)
            glove.opacity = Float(frame.gloveAlpha)
        }
        glove.isHidden = frame.glove == nil
        if let warning = frame.caption {
            if drawn?.text != warning.text || drawn?.scale != scale {
                caption.contents = HandOverlayArt.caption(warning.text, size: warning.frame.size, scale: scale)
                drawn = (warning.text, scale)
            }
            caption.frame = local(warning.frame)
        }
        caption.isHidden = frame.caption == nil
        root.opacity = Float(frame.opacity)
    }

    func reset() {
        root.removeAllAnimations()
        root.opacity = 1
        setOutline(nil)
        thread.path = nil
        glove.isHidden = true
        caption.isHidden = true
    }

    func appear() {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = Float(0)
        animation.toValue = Float(1)
        animation.duration = Tokens.Hand.appearDuration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        root.add(animation, forKey: "appear")
    }

    private func local(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - origin.x, y: point.y - origin.y) }
    private func local(_ rect: CGRect) -> CGRect { rect.offsetBy(dx: -origin.x, dy: -origin.y) }

    private func setOutline(_ new: HandOverlayFrame.Outline?) {
        outline = new
        let path = new.map { CGPath(roundedRect: local($0.rect), cornerWidth: $0.radius,
                                    cornerHeight: $0.radius, transform: nil) }
        for shape in [rim, line] {
            shape.path = path
            shape.lineDashPattern = new?.precise == false ? Tokens.Hand.windowDash : nil
        }
    }

    private func setThread(_ curve: [CGPoint]?, alpha: CGFloat) {
        guard let curve, curve.count == 4 else {
            thread.path = nil
            return
        }
        let path = CGMutablePath()
        path.move(to: local(curve[0]))
        path.addCurve(to: local(curve[3]), control1: local(curve[1]), control2: local(curve[2]))
        thread.path = path
        thread.opacity = Float(alpha)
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
        layers.apply(frame, offset: area.origin, scale: scale)
        context.scaleBy(x: scale, y: scale)
        context.interpolationQuality = .none
        layers.root.render(in: context)
        return context.makeImage()
    }
}
