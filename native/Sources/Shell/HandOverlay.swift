import AppKit
import QuartzCore

// «Рука Домового», the drawing (docs/HAND.md). While the user drags from the hero at the notch to a window, a
// transparent, click-through layer shows either Mario's glove or Venom's tongue. Both use the same selection
// and the same display link. The character never decides what to capture.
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
        var retraction: VenomTongue.Return?
    }

    private var phase = Phase.hidden
    private var panels: [CGDirectDisplayID: HandOverlayPanel] = [:]
    private var pointer = CGPoint.zero
    private var live = HandOverlayFrame()
    private var tongue: VenomTongue?
    var gestureChanged: (VenomGesture) -> Void = { _ in }
    private var grip = HandOverlayGlide()
    private var reduceMotion = false
    private var scale: CGFloat = 2
    /// The thread's belly chases the cuff; its lag bends the thread, never the glove.
    private var spring = HandOverlaySpring(position: .zero)
    private var leaving: Leaving?
    private var leaveToken = 0
    private var pendingCapture: UUID?
    private var link: CADisplayLink?
    private var linkDisplay: CGDirectDisplayID?
    private var lastTick: CFTimeInterval?
    private lazy var ticker = HandOverlayTicker(owner: self)

    init() {}

    /// A fresh press always interrupts the previous return, including an outstanding capture callback.
    func begin(_ character: IslandCharacter, mouth: CGPoint, faceScale: CGFloat, contrast: Bool) {
        pendingCapture = nil
        if phase != .hidden || tongue != nil { finish() }
        if character == .venom {
            tongue = VenomTongue(mouth: mouth, faceScale: faceScale, contrast: contrast)
            gestureChanged(.pressed)
        }
    }

    /// A solid line marks an element or Shift selection, dashes mark a whole window.
    func update(origin: CGPoint, pointer: CGPoint, target: CGRect?, warning: String? = nil,
                precise: Bool, reduceMotion: Bool, following: Bool = false,
                app: String? = nil, anchor: CGPoint? = nil) {
        guard origin.x.isFinite, origin.y.isFinite, pointer.x.isFinite, pointer.y.isFinite else { return }
        self.pointer = pointer
        self.reduceMotion = reduceMotion
        let screens = NSScreen.screens
        let display = Self.screen(at: pointer, in: screens)
        scale = display?.backingScaleFactor ?? scale
        if tongue != nil {
            live = HandOverlayFrame()
            let box = target.flatMap(HandOverlayGeometry.usable)
            live.outline = box.map { HandOverlayGeometry.outline($0, precise: precise, screen: display?.frame) }
            if let text = (warning ?? (box == nil ? nil : app)).flatMap(HandOverlayGeometry.caption) {
                let size = HandOverlayArt.captionSize(text)
                let pad = CGRect(x: pointer.x - 8, y: pointer.y + 5, width: 16, height: 16)
                let rect = HandOverlayGeometry.captionFrame(size: size, glove: pad, right: pointer.x >= origin.x,
                                                            within: display?.frame, scale: scale)
                live.caption = HandOverlayFrame.Caption(text: text, frame: rect)
            }
            tongue?.aim(at: pointer, outline: live.outline, anchor: anchor, blocked: warning != nil,
                        settledOnElement: !following, now: CACurrentMediaTime())
            phase = .live
            drawLive(screens: screens)
            return
        }
        let previous = phase == .live ? live : nil
        live = .live(origin: origin, pointer: pointer, target: target, warning: warning,
                     precise: precise, scale: scale, screen: display?.frame,
                     following: following || reduceMotion, previous: previous)
        grip.aim(at: live, from: previous, reduceMotion: reduceMotion)
        leaving = nil
        drawLive(screens: screens)
    }

    private func drawLive(screens: [NSScreen], dt: CGFloat = 0) {
        if tongue != nil {
            live.tongue = tongue?.frame(dt: dt, reduced: reduceMotion)
            trackTip(live.tongue)
            present(live, screens: screens)
            if tongue?.settled == true { stopLink() } else { startLink(screens) }
            return
        }
        if dt > 0 { grip.step(dt: dt) }
        live.place(at: grip.current, scale: scale, displays: screens.count > 1 ? screens.map(\.frame) : [])
        guard let cuff = live.thread?.last else { return }
        // A new drag, one resumed while the thread was leaving, or Reduce Motion: no swing to catch up on.
        if phase != .live || reduceMotion { spring = HandOverlaySpring(position: cuff) }
        else if dt > 0 { spring.step(toward: cuff, dt: dt) }
        phase = .live
        let rest = spring.settle(at: cuff)
        if !rest { live.bend(toward: spring.position) }
        present(live, screens: screens)
        if rest && grip.settled { stopLink() } else { startLink(screens) }
    }

    private func trackTip(_ stroke: VenomStroke?) {
        if let stroke { gestureChanged(.aiming(stroke.gaze)) }
    }

    /// Only show the chip and swallow if a screenshot was actually appended. A slow or
    /// cancelled read must never leave the overlay up or finish a later gesture.
    func captureConfirmation(onLateCapture: @escaping @MainActor () -> Void) -> (@MainActor (Bool) -> Void)? {
        guard tongue != nil, phase == .live else { return nil }
        let id = UUID()
        pendingCapture = id
        // Bound how long the pointer can stay up without guessing the outcome of the read.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { [weak self] in
            guard let self, self.pendingCapture == id else { return }
            self.hide(animated: true, cancelled: true)
        }
        return { [weak self] captured in
            guard let self, self.pendingCapture == id else { return }
            self.pendingCapture = nil
            if self.phase == .live {
                self.hide(animated: true, cancelled: !captured)
            } else if captured {
                // A slow capture can finish after the tongue has returned. Flash the card instead
                // of bringing the target overlay back on top of another window.
                onLateCapture()
                if !self.reduceMotion {
                    if self.phase != .hidden { self.finish() }
                    self.gestureChanged(.swallowing(Date()))
                }
            }
        }
    }

    /// Release or cancel. Animated: the thread snaps back into the hero (a fade under Reduce Motion); otherwise every
    /// panel is ordered out at once.
    func hide(animated: Bool, cancelled: Bool = false) {
        if !animated { pendingCapture = nil }
        guard phase != .hidden else {
            if tongue != nil { finish() }
            return
        }
        guard animated else { return finish() }
        guard phase == .live else { return }
        let screens = NSScreen.screens
        let last = live
        let reach = last.thread.map { hypot($0[3].x - $0[0].x, $0[3].y - $0[0].y) } ?? 0
        let retraction = tongue?.retract(captured: !cancelled, reduced: reduceMotion)
        let duration: TimeInterval
        if let retraction {
            duration = max(retraction.duration, cancelled ? 0 : Tokens.Venom.flash)
        } else {
            duration = reduceMotion ? Tokens.Motion.reducedCrossfade : 0.16 + 0.12 * Double(min(1, reach / 900))
        }
        let leaving = Leaving(start: CACurrentMediaTime(), duration: duration, frame: last, retraction: retraction)
        self.leaving = leaving
        phase = reduceMotion ? .fading : .retracting
        leaveToken &+= 1
        let token = leaveToken
        // A stalled display link (display asleep, screen unplugged) must never leave the hand on screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.25) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.leaveToken == token, self.leaving != nil else { return }
                self.finish(captured: self.leaving?.retraction?.captured == true && !self.reduceMotion)
            }
        }
        present(leavingFrame(leaving, 0), screens: screens)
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
            drawLive(screens: screens, dt: CGFloat(dt))
        case .retracting, .fading:
            guard let leaving else { return finish() }
            let t = CGFloat((now - leaving.start) / leaving.duration)
            guard t < 1 else { return finish(captured: leaving.retraction?.captured == true && !reduceMotion) }
            present(leavingFrame(leaving, max(0, t), dt: CGFloat(dt)), screens: screens)
        }
    }

    private func leavingFrame(_ leaving: Leaving, _ t: CGFloat, dt: CGFloat = 0) -> HandOverlayFrame {
        var frame = leaving.frame
        if var retraction = leaving.retraction {
            retraction.elapsed = t * leaving.duration
            frame.caption = nil
            if !retraction.captured { frame.outline = nil }
            frame.tongue = tongue?.frame(dt: dt, reduced: reduceMotion, returning: retraction)
            trackTip(frame.tongue)
            return frame
        }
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

    private func finish(captured: Bool = false) {
        stopLink()
        leaveToken &+= 1
        if tongue != nil { gestureChanged(captured ? .swallowing(Date()) : .idle) }
        tongue = nil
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
    private func present(_ frame: HandOverlayFrame, screens: [NSScreen]) {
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

    /// Cubic control points from the hero to the cuff.
    var thread: [CGPoint]?
    var threadAlpha: CGFloat = 1
    /// The sprite's origin is on the device pixel grid.
    var glove: CGRect?
    var tongue: VenomStroke?
    fileprivate private(set) var home = CGPoint.zero
    fileprivate private(set) var screen: CGRect?
    fileprivate private(set) var pointer = CGPoint.zero
    private enum Placement { case cursor, beside, corner }
    private var placement = Placement.cursor
    private(set) var offset = CGVector.zero
    var gloveAlpha: CGFloat = 1
    var outline: Outline?
    var caption: Caption?
    var opacity: CGFloat = 1

    /// Everything that may draw, including the strokes on either side of their paths.
    var bounds: CGRect {
        var area = CGRect.null
        if let thread { area = area.union(HandOverlayGeometry.hull(thread).insetBy(dx: -2, dy: -2)) }
        if let glove { area = area.union(glove) }
        if let tongue { area = area.union(tongue.bounds) }
        if let outline { area = area.union(outline.rect.insetBy(dx: -2, dy: -2)) }
        if let caption { area = area.union(caption.frame) }
        return area
    }

    @MainActor
    static func live(origin: CGPoint, pointer: CGPoint, target: CGRect?, warning: String? = nil, precise: Bool,
                     scale: CGFloat, screen: CGRect?, following: Bool = false, previous: Self? = nil) -> HandOverlayFrame {
        var frame = HandOverlayFrame()
        frame.screen = screen
        frame.pointer = pointer
        let area = target.flatMap(HandOverlayGeometry.usable)
        frame.outline = area.map { HandOverlayGeometry.outline($0, precise: precise, screen: screen) }
        let free = HandOverlayGrip.free(at: pointer, screen: screen, scale: scale)
        frame.home = free.origin
        var desired = HandOverlayGrip.clearPointer(pointer, free: free, beside: previous?.placement == .beside)
        if desired != free { frame.placement = .beside }
        if !following, precise, let area, let outline = frame.outline {
            let center = CGPoint(x: area.midX, y: area.midY)
            let holding = previous?.placement == .corner && previous?.outline == outline
            let grip = HandOverlayGrip.resting(near: desired, on: outline.rect, avoiding: center, pointer: pointer,
                                               screen: screen, holding: holding)
            if grip != desired { frame.placement = .corner }
            desired = grip
        }
        frame.offset = CGVector(dx: desired.minX - free.minX, dy: desired.minY - free.minY)
        frame.place(at: frame.offset, scale: scale, origin: origin)
        if let text = warning.flatMap(HandOverlayGeometry.caption) {
            let size = HandOverlayArt.captionSize(text)
            let at = HandOverlayGeometry.captionFrame(size: size, glove: desired, right: pointer.x >= origin.x,
                                                      within: screen, scale: scale)
            frame.caption = Caption(text: text, frame: at)
        }
        return frame
    }

    /// Keep one sprite and move its thread attachment with it. The capture outline is independent.
    mutating func place(at offset: CGVector, scale: CGFloat, origin: CGPoint? = nil, displays: [CGRect] = []) {
        guard let origin = origin ?? thread?.first else { return }
        let x = HandOverlayGeometry.snap(home.x + offset.dx, scale: scale)
        let y = HandOverlayGeometry.snap(home.y + offset.dy, scale: scale)
        let size = HandOverlayGrip.size
        var box = CGRect(origin: CGPoint(x: x, y: y), size: size)
        if let screen, !screen.contains(box) {
            box.origin = HandOverlayGeometry.visibleOrigin(box, screen: screen, displays: displays)
        }
        glove = box
        let end = CGPoint(x: box.minX + HandOverlayGrip.cuff.x, y: box.minY + HandOverlayGrip.cuff.y)
        thread = HandOverlayGeometry.thread(from: origin, to: end, lag: .zero)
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
    /// At the end of a shared edge the visible desktop is L-shaped. Slide around the
    /// inside corner instead of snapping the whole hand onto the pointer's display.
    static func visibleOrigin(_ box: CGRect, screen: CGRect, displays: [CGRect]) -> CGPoint {
        func fit(_ rect: CGRect) -> CGPoint {
            CGPoint(x: min(max(box.minX, rect.minX), rect.maxX - box.width),
                    y: min(max(box.minY, rect.minY), rect.maxY - box.height))
        }
        let here = fit(screen)
        for other in displays where other != screen {
            let side = (screen.maxX == other.minX || other.maxX == screen.minX)
                && min(screen.maxY, other.maxY) - max(screen.minY, other.minY) >= box.height
            let stacked = (screen.maxY == other.minY || other.maxY == screen.minY)
                && min(screen.maxX, other.maxX) - max(screen.minX, other.minX) >= box.width
            guard side || stacked else { continue }
            let outer = fit(screen.union(other))
            let there = fit(other)
            // In a missing corner, the x limit comes from one display and y from the
            // other. Clear the gap on the shorter axis. Slide toward the corner on
            // the other axis only where the two edges are competing for the hand.
            var result = outer
            for (dx, dy) in [(here.x - outer.x, there.y - outer.y), (there.x - outer.x, here.y - outer.y)] {
                guard dx != 0 && dy != 0 else { continue }
                let distance = min(abs(dx), abs(dy))
                let slide = max(0, distance - abs(abs(dx) - abs(dy)))
                result.x += copysign(abs(dx) <= abs(dy) ? distance : slide, dx)
                result.y += copysign(abs(dy) <= abs(dx) ? distance : slide, dy)
            }
            if result != here { return result }
        }
        return here
    }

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

    /// On the device pixel grid of `scale` (Retina keeps half points).
    static func snap(_ value: CGFloat, scale: CGFloat) -> CGFloat {
        let s = max(scale.rounded(), 1)
        return (value * s).rounded() / s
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

    /// Prefer the space beside the glove and switch sides at a screen edge.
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

/// Only ease the small displacement relative to the pointer. Pointer motion itself has no lag.
/// Changing direction halfway through a transition starts from the last visible displacement.
struct HandOverlayGlide {
    private(set) var current = CGVector.zero
    private var velocity = CGVector.zero
    var target = CGVector.zero
    var settled: Bool { current == target && velocity == .zero }

    init(at offset: CGVector = .zero) {
        current = offset
        target = offset
    }

    mutating func aim(at frame: HandOverlayFrame, from old: HandOverlayFrame?, reduceMotion: Bool) {
        guard let old, !reduceMotion else {
            self = HandOverlayGlide(at: frame.offset)
            return
        }
        if old.screen != frame.screen {
            rebase(from: old.home, to: frame.home, oldPointer: old.pointer, pointer: frame.pointer)
        }
        target = frame.offset
    }

    mutating func rebase(from oldHome: CGPoint, to home: CGPoint, oldPointer: CGPoint, pointer: CGPoint) {
        current.dx += (oldHome.x - oldPointer.x) - (home.x - pointer.x)
        current.dy += (oldHome.y - oldPointer.y) - (home.y - pointer.y)
    }

    /// Exact critically damped response. Only the display link advances time, so event frequency
    /// cannot accelerate the hand or rewind a frame rendered for the next display timestamp.
    mutating func step(dt: CGFloat) {
        guard !settled else { return }
        let time = min(max(dt, 0), 1.0 / 30)
        let omega = Tokens.Hand.gripResponse, decay = exp(-omega * time)
        let dx = current.dx - target.dx, dy = current.dy - target.dy
        let jx = velocity.dx + omega * dx, jy = velocity.dy + omega * dy
        current = CGVector(dx: target.dx + (dx + jx * time) * decay, dy: target.dy + (dy + jy * time) * decay)
        velocity = CGVector(dx: (velocity.dx - omega * jx * time) * decay,
                            dy: (velocity.dy - omega * jy * time) * decay)
        if hypot(current.dx - target.dx, current.dy - target.dy) < 0.25 && hypot(velocity.dx, velocity.dy) < 8 {
            current = target
            velocity = .zero
        }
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
enum HandOverlayGrip {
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
    private static let pixel = Tokens.Hand.gripPixel
    static let size = CGSize(width: CGFloat(rows[0].count) * pixel, height: CGFloat(rows.count) * pixel)
    static let cuff = CGPoint(x: 5.5 * pixel, y: size.height - 1.5 * pixel)
    private static let contactX: CGFloat = 7 * pixel

    /// One fixed hand. Keep the fingertips just above the cursor. When approaching the menu bar,
    /// slide beside it before running out of headroom. Neither axis ever flips the bitmap.
    static func free(at point: CGPoint, screen: CGRect?, scale: CGFloat) -> CGRect {
        let gap = Tokens.Hand.cursorGap
        var x = point.x - size.width - gap
        var y = point.y + gap
        if let screen {
            // Ease out both margins. A hard clamp would freeze the first part of a vertical
            // drag from the notch and the last part of a horizontal sweep to the left.
            let margin = size.width + gap
            x += margin * (1 - HandOverlayGeometry.smooth(point.x - screen.minX, 0, 2 * margin))
            let above = size.height + gap
            y -= above * (1 - HandOverlayGeometry.smooth(screen.maxY - point.y, 0, 2 * above))
            x = min(max(x, screen.minX), screen.maxX - size.width)
            y = min(max(y, screen.minY), screen.maxY - size.height)
        }
        return CGRect(origin: CGPoint(x: HandOverlayGeometry.snap(x, scale: scale),
                                      y: HandOverlayGeometry.snap(y, scale: scale)), size: size)
    }

    /// No room above or to the left. Let the same glide carry the hand to the right, with an
    /// extra margin before returning so a small tremor cannot keep switching sides.
    static func clearPointer(_ point: CGPoint, free: CGRect, beside: Bool) -> CGRect {
        let margin = beside ? Tokens.Hand.cursorGap - 1 : 1
        guard free.insetBy(dx: -margin, dy: -margin).contains(point) else { return free }
        return CGRect(x: point.x + Tokens.Hand.cursorGap, y: free.minY, width: size.width, height: size.height)
    }

    /// A large rectangle must not pull the glove across the display. Do not trade a corner
    /// for a change in silhouette or obscure the centre of a tiny button.
    static func resting(near free: CGRect, on outline: CGRect, avoiding center: CGPoint, pointer: CGPoint,
                        screen: CGRect?, holding: Bool) -> CGRect {
        let overlap = min(9 * pixel, max(1, floor(outline.height / 3)))
        var x = outline.minX - contactX, y = outline.maxY - overlap
        let gap = Tokens.Hand.cursorGap
        if pointer.x < x + size.width + gap {
            y = max(y, min(outline.maxY - 1, ceil(pointer.y + gap)))
        }
        if let screen {
            x = max(x, screen.minX)
            y = min(y, screen.maxY - size.height)
        }
        let grip = CGRect(origin: CGPoint(x: x, y: y), size: size)
        let clear = grip.insetBy(dx: 1 - gap, dy: 1 - gap)
        let reach = holding ? Tokens.Hand.gripRetention : Tokens.Hand.gripReach
        guard screen?.contains(grip) != false, !clear.contains(center), !clear.contains(pointer),
              hypot(x - free.minX, y - free.minY) <= reach else { return free }
        return grip
    }
}

/// Pixel art and caption bitmaps, cached.
@MainActor
enum HandOverlayArt {
    static let inks: [Character: UInt32] = ["w": 0xFFFFFF, "c": 0xBDCDE3, "k": 0x291822]
    static let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
    private static var measured: (text: String, size: CGSize)?

    /// A single bitmap throughout the gesture. Target detection only affects geometry.
    static let glove: CGImage? = {
        let grid = HandOverlayGrip.rows.map(Array.init)
        let width = grid.first?.count ?? 0, height = grid.count
        guard width > 0, grid.allSatisfy({ $0.count == width }) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            let row = grid[y]
            for x in 0..<width {
                guard let color = inks[row[x]] else { continue }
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
        return image
    }()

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
    private var venom: VenomLayers?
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
        glove.contents = HandOverlayArt.glove
        glove.magnificationFilter = .nearest
        glove.minificationFilter = .nearest
        root.addSublayer(glove)
        root.addSublayer(caption)
    }

    /// Only the glove eases. The border always matches the current capture area.
    func apply(_ frame: HandOverlayFrame, offset: CGPoint, scale: CGFloat) {
        if scale != self.scale {
            self.scale = scale
            for layer in [root, rim, line, thread, glove, caption] { layer.contentsScale = scale }
        }
        let border = frame.tongue == nil ? frame.outline : nil
        if offset != origin || outline != border {
            origin = offset
            setOutline(border)
        }
        if let tongue = frame.tongue {
            if venom == nil {
                let layers = VenomLayers()
                root.insertSublayer(layers.root, below: caption)
                venom = layers
            }
            venom?.apply(tongue, selection: frame.outline, offset: offset, scale: scale)
        } else {
            venom?.root.isHidden = true
        }
        setThread(frame.thread, alpha: frame.threadAlpha)
        if let rect = frame.glove {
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
        venom?.root.isHidden = true
        thread.path = nil
        glove.isHidden = true
        caption.isHidden = true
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
