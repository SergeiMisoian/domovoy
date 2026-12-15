import AppKit

/// One frame in global AppKit coordinates. Each display draws the same curve, shifted by its own origin.
struct VenomStroke: Equatable {
    let points: [CGPoint]
    let faceScale: CGFloat
    let contrast: Bool
    let stuck: Bool
    let blocked: Bool
    var gaze: CGVector = .zero
    var anchor: CGPoint?
    var ring: CGFloat?
    var chip: CGFloat?
    var flash: CGFloat?
    var alpha: CGFloat = 1
    var outlineAge: CGFloat = 1

    var bounds: CGRect {
        var box = HandOverlayGeometry.hull(points).insetBy(dx: -16, dy: -16)
        if let anchor { box = box.union(VenomArt.dot(anchor, 5).boundingBox) }
        return box
    }

    func width(_ u: CGFloat, length: CGFloat) -> CGFloat {
        let root = min(7.6, 2.4 + length * 0.14), tip = max(2.2, root * 0.3)
        let thin = max(0.74, min(1, 1.12 - length / 1500))
        var width = root
        if u < 0.1 { width *= 0.86 + 0.14 * VenomArt.smooth(u, 0, 0.1) }
        else {
            width += (tip - root) * pow((u - 0.1) / 0.9, 0.82)
            width *= 1 + (thin - 1) * VenomArt.smooth(u, 0.1, 0.5)
        }
        if stuck { width *= 1 + 0.55 * VenomArt.smooth(u, 0.88, 0.97) }
        return width * (faceScale < 1 ? 0.86 : 1)
    }

    /// Cubic belly followed by a curled arc. Build the arc backwards so the endpoint cannot drift.
    static func axis(from mouth: CGPoint, to tip: CGPoint, belly: CGPoint, curl: CGFloat) -> [CGPoint] {
        let dx = tip.x - mouth.x, dy = tip.y - mouth.y, reach = hypot(dx, dy)
        guard reach >= 0.5 else { return [mouth, tip] }
        let ux = dx / reach, uy = dy / reach, angle = atan2(dy, dx)
        let step = min(15, max(2, reach * 0.11)) / 8
        var wrist = tip, arc: [CGPoint] = []
        for i in (0..<8).reversed() {
            arc.append(wrist)
            let a = angle + curl * (CGFloat(i) + 0.5) / 8
            wrist.x -= cos(a) * step
            wrist.y -= sin(a) * step
        }
        let d = hypot(wrist.x - mouth.x, wrist.y - mouth.y)
        let midpoint = VenomArt.mix(mouth, wrist, 0.5)
        // Bound the spring after a fling back toward the mouth.
        let lag = CGVector(dx: belly.x - midpoint.x, dy: belly.y - midpoint.y)
        let limit = min(1, min(240, d * 0.75) / max(0.1, hypot(lag.dx, lag.dy)))
        let vx = 0.3 * ux, vy = -0.7 + 0.3 * uy
        let a = min(130, d * 0.36) * (0.35 + 0.65 * max(0, -uy)) / hypot(vx, vy)
        let b = min(120, d * 0.34)
        let c1 = CGPoint(x: mouth.x + vx * a + lag.dx * limit * 0.55,
                         y: mouth.y + min(0, vy * a + lag.dy * limit * 0.55))
        let c2 = CGPoint(x: wrist.x - ux * b + lag.dx * limit * 0.95,
                         y: wrist.y - uy * b + lag.dy * limit * 0.95)
        let n = min(44, max(10, Int((reach / 9).rounded())))
        var points = (0...n).map { VenomArt.cubic(mouth, c1, c2, wrist, CGFloat($0) / CGFloat(n)) }
        points.append(contentsOf: arc.reversed())
        return points
    }
}

/// Only the belly and curl have inertia. Mouse events update the target immediately and
/// only display ticks integrate the springs. A stationary hand needs no running display link.
struct VenomTongue {
    typealias V = Tokens.Venom
    let mouth: CGPoint
    let faceScale: CGFloat
    let contrast: Bool
    private(set) var pointer: CGPoint
    private(set) var tip: CGPoint
    private var velocity = CGVector.zero
    private var belly: CGPoint
    private var speed = CGVector.zero
    private var side: CGFloat = 1
    private var curl: CGFloat = 0.95
    private var curlSpeed: CGFloat = 0
    private var previousTime: TimeInterval?
    private var age: CGFloat = 0
    private var target: HandOverlayFrame.Outline?
    private var targetAge: CGFloat = 0
    private var ringAge: CGFloat = 1
    private var stuck = false
    private var blocked = false
    private var anchor: CGPoint?
    private(set) var settled = false

    init(mouth: CGPoint, faceScale: CGFloat, contrast: Bool) {
        self.mouth = mouth
        self.faceScale = faceScale
        self.contrast = contrast
        pointer = mouth
        tip = mouth
        belly = mouth
    }

    mutating func aim(at point: CGPoint, outline: HandOverlayFrame.Outline?, anchor: CGPoint?,
                      blocked: Bool, settledOnElement: Bool, now: TimeInterval) {
        if let previousTime, point != pointer {
            let dt = max(0.001, now - previousTime)
            velocity = CGVector(dx: (point.x - pointer.x) / dt, dy: (point.y - pointer.y) / dt)
        }
        if previousTime == nil || point != pointer { previousTime = now }
        pointer = point
        if point.x > mouth.x + 6 { side = 1 }
        if point.x < mouth.x - 6 { side = -1 }
        if age == 0 { curl = side * 0.95 }
        let attached = settledOnElement && outline?.precise == true && !blocked && anchor == nil
        if attached && (!stuck || target != outline) { ringAge = 0 }
        if !attached { ringAge = 1 }
        if self.blocked != blocked || target?.precise != outline?.precise ||
            (target != outline && anchor == nil) { targetAge = 0 }
        self.anchor = anchor
        self.blocked = blocked
        target = outline
        stuck = attached
    }

    struct Return {
        let from: CGPoint
        let captured: Bool
        let duration: CGFloat
        var elapsed: CGFloat = 0
        var progress: CGFloat { min(1, max(0, elapsed / duration)) }
        var tug: CGFloat { captured ? 0.26 : 0 }
    }

    func retract(captured: Bool, reduced: Bool) -> Return {
        let distance = min(1, hypot(tip.x - mouth.x, tip.y - mouth.y) / 900)
        let duration = captured ? 0.22 + 0.12 * distance : 0.11 + 0.05 * distance
        return Return(from: tip, captured: captured, duration: reduced ? V.fadeOut : duration)
    }

    mutating func frame(dt: CGFloat, reduced: Bool, returning: Return? = nil) -> VenomStroke {
        let step = max(0, min(dt, 0.1))
        age += step
        targetAge += step
        ringAge += step
        let progress = returning?.progress ?? 0
        let tug = returning?.tug ?? 0
        let extensionAmount = min(1, age / V.reach)
        let reach = returning == nil ? 1 - pow(1 - extensionAmount, 3) :
            cos(max(0, progress - tug) / (1 - tug) * .pi / 2)
        let destination = returning?.from ?? pointer
        tip = reduced || reach >= 1 ? destination : VenomArt.mix(mouth, destination, reach)
        let taut = tug > 0 ? VenomArt.smooth(progress, 0, tug) : 0
        advance(dt: step, reduced: reduced, taut: taut, leaving: returning != nil)
        var stroke = VenomStroke(points: VenomStroke.axis(from: mouth, to: tip, belly: belly, curl: curl),
                                 faceScale: faceScale, contrast: contrast, stuck: stuck, blocked: blocked)
        if !reduced { stroke.gaze = CGVector(dx: tip.x - mouth.x, dy: tip.y - mouth.y) }
        if let returning {
            if returning.captured {
                stroke.flash = min(1, returning.elapsed / V.flash)
                if !reduced { stroke.chip = progress }
            }
            if reduced { stroke.alpha = pow(1 - progress, 2) }
            else if progress >= 1 { stroke.alpha = 0 }
        } else {
            stroke.anchor = anchor
            if reduced { stroke.alpha = min(1, age / V.fadeIn) }
            else {
                stroke.outlineAge = min(1, targetAge / 0.22)
                if ringAge < V.ring { stroke.ring = ringAge / V.ring }
            }
            settled = settled && stroke.alpha == 1 && stroke.outlineAge == 1 && stroke.ring == nil
        }
        return stroke
    }

    private mutating func advance(dt: CGFloat, reduced: Bool, taut: CGFloat, leaving: Bool) {
        let dx = tip.x - mouth.x, dy = tip.y - mouth.y, length = max(0.01, hypot(dx, dy))
        let sag = min(length * 0.1, 34) * (1 - abs(dy / length) * 0.6) * (1 - taut)
        var rest = VenomArt.mix(mouth, tip, 0.5)
        rest.y -= sag
        if reduced {
            belly = rest
            speed = .zero
            velocity = .zero
            curl = side * 0.95
            curlSpeed = 0
            settled = true
            return
        }
        let cross = (dx * velocity.dy - dy * velocity.dx) / length
        let angle: CGFloat = blocked ? 1.7 : (stuck ? 0.35 : 0.95)
        let goal = leaving ? side * 1.5 : side * angle - max(-0.7, min(0.7, cross / 1100))
        var left = dt
        while left > 0 {
            let h = min(left, 1.0 / 240)
            speed.dx += (150 * (rest.x - belly.x) - 13 * speed.dx) * h
            speed.dy += (150 * (rest.y - belly.y) - 13 * speed.dy) * h
            belly.x += speed.dx * h
            belly.y += speed.dy * h
            curlSpeed += (260 * (goal - curl) - 16 * curlSpeed) * h
            curl += curlSpeed * h
            left -= h
        }
        velocity.dx *= exp(-dt / 0.08)
        velocity.dy *= exp(-dt / 0.08)
        settled = age >= V.reach && hypot(speed.dx, speed.dy) < 4 && hypot(rest.x - belly.x, rest.y - belly.y) < 0.2
            && abs(curlSpeed) < 0.05 && abs(curl - goal) < 0.01 && hypot(velocity.dx, velocity.dy) < 3
        if settled { belly = rest; speed = .zero; velocity = .zero; curl = goal; curlSpeed = 0 }
    }
}
