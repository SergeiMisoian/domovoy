import AppKit

/// Only a move from the actual hero pad arms the hand. Once armed it cannot fall back to a click.
struct HandDrag {
    let start: CGPoint
    let geometry: StageGeometry
    private(set) var dragging = false
    private var protectedPoints: [(pid: pid_t, window: CGWindowID, offset: CGPoint)] = []

    init(start: CGPoint, in geometry: StageGeometry) {
        self.start = start
        self.geometry = geometry
    }

    mutating func move(to point: CGPoint) {
        if hypot(point.x - start.x, point.y - start.y) >= 6 { dragging = true }
    }

    /// Keep known protected points for this drag, even across Shift changes and window re-entry.
    mutating func protect(_ point: CGPoint, in window: HandWindow) {
        let offset = CGPoint(x: point.x - window.frame.minX, y: point.y - window.frame.minY)
        protectedPoints.append((window.pid, window.number, offset))
    }

    func coversProtectedPoint(_ box: CGRect?, in window: HandWindow?) -> Bool {
        guard let window, let box, !protectedPoints.isEmpty else { return false }
        let local = box.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
        return protectedPoints.contains {
            $0.pid == window.pid && $0.window == window.number && local.contains($0.offset)
        }
    }

    static func origin(in g: StageGeometry, character: IslandCharacter = .mario) -> CGPoint {
        let x = g.hasNotch ? g.notchRect.minX - Tokens.Pixel.ear / 2 : g.cx
        if character == .venom {
            let top = g.hasNotch ? 0 : g.compactBottom - Tokens.Geometry.capsuleHeight
            return CGPoint(x: x, y: g.screen.frame.maxY - top - Tokens.Venom.mouthY * g.venomScale)
        }
        let y = g.hasNotch ? g.notch.height * 0.62 : g.compactBottom - Tokens.Geometry.capsuleHeight / 2
        return CGPoint(x: x, y: g.screen.frame.maxY - y)
    }

    static func canStart(at point: CGPoint, in g: StageGeometry) -> Bool {
        guard let frame = g.hotZone(ear: Tokens.Pixel.ear, capsuleWidth: Tokens.Pixel.capsuleWidth),
              frame.containsScreenPoint(point) else { return false }
        if g.hasNotch { return point.x < g.notchRect.minX }
        return abs(point.x - g.cx) < Tokens.Pixel.heroWidth / 2 &&
            g.stagePoint(point).y < g.compactBottom - Tokens.Pixel.capsuleBand
    }
}

/// The most recent pointer position and the outline that still covers it. A snapshot can be
/// passed to AX while the live copy keeps moving, without queuing one lookup per mouse event.
struct HandAim {
    private(set) var point: CGPoint
    private(set) var outline: HandOutline
    private let elementDwell: TimeInterval
    private var sampledAt: TimeInterval
    private var elementReady: TimeInterval?
    private var stillAt: TimeInterval
    var gripTime: TimeInterval { elementReady ?? stillAt }
    private var motionBounds: CGRect
    private var inspected: CGPoint?
    private var protectedPoint: CGPoint?
    private var leftControl = false
    private static let dwell: TimeInterval = 0.075
    private static let jitter: CGFloat = 3

    init(point: CGPoint, window: HandWindow, screen: ScreenInfo, now: TimeInterval, elementDwell: TimeInterval = 0) {
        self.point = point
        self.elementDwell = elementDwell
        sampledAt = now
        motionBounds = CGRect(origin: point, size: .zero)
        stillAt = now + Self.dwell
        outline = HandOutline(window: window, screen: screen)
    }

    var needsInspection: Bool { inspected != point }

    func preview(at now: TimeInterval) -> CGRect? {
        guard let hit = outline.hit, !hit.blocked else { return nil }
        if let elementReady, now < elementReady { return nil }
        // Never flash the entire window between controls while crossing it.
        return hit.bounds != nil || now >= gripTime ? outline.area : nil
    }

    mutating func move(to point: CGPoint, now: TimeInterval) {
        self.point = point
        sampledAt = now
        // Repeated jitter stays inside the same small envelope. Even a slow sweep keeps extending it.
        let sample = CGRect(origin: point, size: .zero)
        let extent = motionBounds.union(sample)
        if max(extent.width, extent.height) > Self.jitter {
            motionBounds = sample
            stillAt = now + Self.dwell
        } else if extent != motionBounds {
            motionBounds = extent
            if now < stillAt { stillAt = now + Self.dwell }
        }
        if !outline.area.contains(point) || (outline.hit?.bounds == nil && !near(protectedPoint ?? inspected)) {
            if outline.hit?.bounds != nil || outline.hit?.blocked == true { leftControl = true }
            outline.hit = nil
            elementReady = nil
            inspected = nil
            protectedPoint = nil
        }
    }

    private func near(_ other: CGPoint?) -> Bool {
        guard let other else { return false }
        return hypot(point.x - other.x, point.y - other.y) <= Self.jitter
    }

    mutating func accept(_ hit: HandHit?, from request: Self) {
        guard outline.window == request.outline.window, outline.screen == request.outline.screen,
              hit?.bounds?.contains(point) ?? near(request.point) else { return }
        inspected = request.point
        guard let hit else { return }
        if hit.blocked { protectedPoint = request.point }
        else if protectedPoint != nil { return }
        // A transient AX miss must not replace a still-valid control with an entire window.
        if !hit.blocked, hit.bounds == nil, outline.hit?.bounds?.contains(point) == true {
            return
        }
        // Dwell starts at the inspected point, not when the AX reply arrives. Movement inside
        // the same element never restarts it. This only gates the drawing, not release validation.
        if elementDwell > 0 && hit.bounds != outline.hit?.bounds {
            elementReady = hit.bounds == nil ? nil : request.sampledAt + elementDwell
        }
        outline.hit = hit
    }

    func canRelease(at point: CGPoint, window: HandWindow?, screen: ScreenInfo?) -> Bool {
        outline.window == window && outline.screen == screen &&
            outline.window.frame.contains(point) && outline.screen.visibleFrame.contains(point)
    }

    /// A final mouse-up may arrive ahead of the last drag sample. In the same window, let a newly
    /// identified control replace the previous one, but never expand a missed control to the window.
    func resolved(at point: CGPoint, hit: HandHit, shown: CGRect? = nil) -> HandHit? {
        if hit.blocked { return hit }
        if let protectedPoint {
            guard let bounds = hit.bounds, bounds.contains(point), !bounds.contains(protectedPoint),
                  hypot(point.x - protectedPoint.x, point.y - protectedPoint.y) > Self.jitter else {
                return HandHit(blocked: true)
            }
            return hit
        }
        guard let marked = outline.hit?.bounds else {
            if leftControl, shown == nil, hit.bounds == nil || hit.bounds == outline.window.frame { return nil }
            return hit
        }
        if !marked.contains(point) {
            guard let fresh = hit.bounds, fresh.contains(point), fresh != outline.window.frame else { return nil }
            return hit
        }
        // A nested target away from the last inspected point can be reached before the next probe.
        // If both points still fit, preserve the shown crop even when its control changed size.
        if let child = hit.bounds, marked.contains(child), child.contains(point),
           let inspected, !child.contains(inspected) { return hit }
        return hit.preservingOutline(outline.hit)
    }
}
