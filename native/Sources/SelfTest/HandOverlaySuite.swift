import AppKit

// «Рука Домового», the drawing (Shell/HandOverlay.swift): pure geometry, the spring, the pixel glove and one offscreen
// render through the real layer tree on a display left of the main one. Opens no window; checks no exact colours, so
// the palette can change freely.
final class HandOverlaySuite: SelfTestSuite {
    override class var name: String { "hand.overlay" }
    override class var order: Int { 425 }
    override class var summary: String { "pointer, corner grip, spring, neutral selection, warning, offscreen render" }

    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async {
        art(t)
        glove(t)
        continuity(t)
        glide(t)
        displays(t)
        thread(t)
        spring(t)
        target(t)
        grip(t)
        edgeGrip(t)
        caption(t)
        render(t)
    }

    private static func art(_ t: SelfTest.Run) {
        t.begin("hand.overlay art")
        let grid = HandOverlayGrip.rows.map(Array.init)
        t.equal(grid.count, 17, "one full-size grip")
        t.check(grid.allSatisfy { $0.count == 22 }, "every row has the sprite width")
        t.check(grid.joined().allSatisfy { $0 == "." || HandOverlayArt.inks[$0] != nil }, "only the hero's inks")
        t.check(HandOverlayArt.glove?.width == 22 && HandOverlayArt.glove?.height == 17,
                "the original 22 × 17 bitmap is cached for the whole gesture")
        let cuff = HandOverlayGrip.cuff
        let x = Int(cuff.x / Tokens.Hand.gripPixel), y = Int((HandOverlayGrip.size.height - cuff.y) / Tokens.Hand.gripPixel)
        t.check(grid.indices.contains(y) && grid[y].indices.contains(x) && "wc".contains(grid[y][x]),
                "thread enters the white cuff")
    }

    private static func glove(_ t: SelfTest.Run) {
        t.begin("hand.overlay glove")
        let screen = CGRect(x: -1200, y: -100, width: 1200, height: 900)
        for scale: CGFloat in [1, 2] {
            var inside = true, smooth = true, gridded = true
            for y: CGFloat in [screen.minY, 220.25, screen.maxY - 48, screen.maxY - 6, screen.maxY] {
                var previous: CGRect?
                for x in stride(from: screen.minX, through: screen.maxX, by: 1) {
                    let frame = HandOverlayGrip.free(at: CGPoint(x: x, y: y), screen: screen, scale: scale)
                    inside = inside && screen.contains(frame) && frame.size == HandOverlayGrip.size
                    gridded = gridded && (frame.minX * scale).rounded() == frame.minX * scale
                        && (frame.minY * scale).rounded() == frame.minY * scale
                    if let previous { smooth = smooth && hypot(previous.midX - frame.midX, previous.midY - frame.midY) <= 3 }
                    previous = frame
                }
            }
            t.check(inside && gridded, "fixed dimensions on screen and on the device pixel grid")
            t.check(smooth, "crossing the hero or approaching an edge never flips the hand")
        }
    }

    private static func continuity(_ t: SelfTest.Run) {
        t.begin("hand.overlay continuity")
        let screen = CGRect(x: 0, y: 0, width: 1080, height: 720)
        let origin = CGPoint(x: 440, y: 705), p = CGPoint(x: 400, y: 270)
        let control = CGRect(x: 387, y: 256, width: 200, height: 30)
        for scale: CGFloat in [1, 2] {
            func frame(_ area: CGRect?, moving: Bool, blocked: Bool = false) -> HandOverlayFrame {
                HandOverlayFrame.live(origin: origin, pointer: p, target: area,
                                      warning: blocked ? "Protected" : nil, precise: area != screen,
                                      scale: scale, screen: screen, following: moving)
            }
            let path = [frame(nil, moving: true), frame(control, moving: true), frame(control, moving: false),
                        frame(control, moving: true), frame(screen, moving: false), frame(nil, moving: true, blocked: true)]
            t.check(path.allSatisfy { $0.glove?.size == CGSize(width: 44, height: 34) },
                    "same large glove from the first drag through search, grip, resume and protection")
            t.check(path.first?.glove == path[4].glove, "no flight across an entire window during a pause")
            t.check(path[0].glove == path[1].glove && path[1].glove == path[3].glove,
                    "resolving a target in motion does not move the glove")
            let layers = HandOverlayLayers()
            for state in path { layers.apply(state, offset: screen.origin, scale: scale) }
            let sprites = layers.root.sublayers?.filter { ($0.contents as AnyObject?) === HandOverlayArt.glove }
            t.check(sprites?.count == 1 && sprites?.first?.frame == path.last?.glove,
                    "one layer keeps the same grip bitmap even at a warning")
            let nearEdge = CGPoint(x: 4, y: screen.maxY - 4)
            let edge = HandOverlayFrame.live(origin: origin, pointer: nearEdge, target: nil, precise: false,
                                             scale: scale, screen: screen, following: true)
            t.check(edge.glove.map { screen.contains($0) && !$0.contains(nearEdge) } == true,
                    "no room above or left of the pointer still leaves the hotspot clear")
            let departure = (0..<12).compactMap { index -> CGFloat? in
                let pt = CGPoint(x: origin.x, y: origin.y - CGFloat(index * 3))
                return HandOverlayFrame.live(origin: origin, pointer: pt, target: nil, precise: false,
                                             scale: scale, screen: screen, following: true).glove?.minY
            }
            t.check(Set(departure).count >= 10, "the hand starts moving immediately below the notch")
        }
    }

    private static func glide(_ t: SelfTest.Run) {
        t.begin("hand.overlay glide")
        func simulate(hz: Int) -> HandOverlayGlide {
            var motion = HandOverlayGlide()
            motion.target = CGVector(dx: -Tokens.Hand.gripReach, dy: 0)
            for _ in 0..<(hz / 10) { motion.step(dt: 1 / CGFloat(hz)) }
            return motion
        }
        let regular = simulate(hz: 60), fast = simulate(hz: 120)
        t.check(abs(regular.current.dx - fast.current.dx) < 1e-6, "same trajectory at 60 and 120 Hz")
        var stall = fast, slow = fast
        stall.step(dt: 2)
        slow.step(dt: 1.0 / 30)
        t.equal(stall.current, slow.current, "a stalled display link cannot skip to the end")
        var moving = HandOverlayGlide()
        moving.target = CGVector(dx: Tokens.Hand.gripReach, dy: 0)
        var worst: CGFloat = 0
        for _ in 0..<30 {
            let previous = moving.current.dx
            moving.step(dt: 1.0 / 60)
            worst = max(worst, abs(moving.current.dx - previous))
        }
        t.check(moving.settled && worst < 24, "longest corner approach stays smooth and comes to rest")
        let before = moving.current
        moving.target = .zero
        t.equal(moving.current, before, "resuming movement keeps the current displacement")
        let left = CGPoint(x: -48, y: 105), right = CGPoint(x: 1, y: 105)
        moving.rebase(from: left, to: right, oldPointer: CGPoint(x: -1, y: 100), pointer: CGPoint(x: 1, y: 100))
        t.equal(right.x + moving.current.dx, left.x + before.dx + 2, "crossing a screen seam moves by the pointer delta")
    }

    private static func displays(_ t: SelfTest.Run) {
        t.begin("hand.overlay displays")
        let secondary = CGRect(x: -1200, y: 105, width: 1200, height: 900)
        let primary = CGRect(x: 0, y: 0, width: 1352, height: 878)
        let displays = [secondary, primary]
        func onScreen(_ screen: CGRect, _ x: CGFloat, _ y: CGFloat) -> HandOverlayFrame {
            HandOverlayFrame.live(origin: CGPoint(x: 680, y: 860), pointer: CGPoint(x: x, y: y), target: nil,
                                  precise: false, scale: 2, screen: screen, following: true)
        }
        func visible(_ hand: CGRect) -> Bool {
            let visibleArea = displays.reduce(CGFloat(0)) { sum, screen in
                let part = hand.intersection(screen)
                return sum + part.width * part.height
            }
            return visibleArea == hand.width * hand.height
        }
        var gap = onScreen(primary, 1, 50)
        gap.place(at: CGVector(dx: -82, dy: 0), scale: 2, displays: displays)
        t.check(gap.glove.map(visible) == true, "a glove never glides into a gap between displays")
        let previous = onScreen(secondary, -1, 400)
        var next = onScreen(primary, 1, 400)
        next.place(at: CGVector(dx: -20, dy: 0), scale: 2, displays: displays)
        t.check(next.glove.map { primary.intersects($0) && secondary.intersects($0) } == true,
                "a real shared edge lets the glove cross without a jump")
        var crossing = HandOverlayGlide()
        crossing.aim(at: next, from: previous, reduceMotion: false)
        t.check(!crossing.settled, "a screen change starts a glide")
        crossing.aim(at: next, from: previous, reduceMotion: true)
        let now = crossing.current
        crossing.step(dt: 1.0 / 60)
        t.check(crossing.settled && crossing.current == now && now == next.offset,
                "Reduce Motion finishes the display change immediately")

        // Cross just above the bottom of the shared edge, then immediately turn down
        // before the next display tick. The hand used to jump 47 pt sideways in one step.
        var prior = onScreen(secondary, -1, 106)
        var motion = HandOverlayGlide()
        var smooth = true
        for y in stride(from: 106, through: 10, by: -1) {
            var current = onScreen(primary, 1, CGFloat(y))
            motion.aim(at: current, from: prior, reduceMotion: false)
            current.place(at: motion.current, scale: 2, displays: displays)
            guard let a = prior.glove, let b = current.glove else { smooth = false; break }
            smooth = smooth && visible(b) && hypot(b.midX - a.midX, b.midY - a.midY) <= 2
            prior = current
        }
        t.check(smooth, "the glove slides around the end of a shared edge without jumping or disappearing")
    }

    private static func thread(_ t: SelfTest.Run) {
        t.begin("hand.overlay thread")
        let hero = CGPoint(x: 600, y: 880), cuff = CGPoint(x: 600, y: 300)
        let c = HandOverlayGeometry.thread(from: hero, to: cuff, lag: .zero)
        t.check(c.count == 4 && c[0] == hero && c[3] == cuff, "from the hero to the cuff")
        t.check(c.allSatisfy { abs($0.x - 600) < 1e-9 }, "straight below the hero and at rest: a straight thread")
        t.check(c[2].y > cuff.y, "enters the cuff from above")
        let flung = HandOverlayGeometry.thread(from: hero, to: cuff, lag: CGVector(dx: 1e5, dy: 0))
        t.check(abs(flung[2].x - cuff.x) <= 140, "a fling bends the thread a bounded amount", "\(flung[2].x)")
        let top = HandOverlayGeometry.thread(from: hero, to: CGPoint(x: 12, y: 887), lag: CGVector(dx: 0, dy: 500))
        t.check(top.allSatisfy { (880...887).contains($0.y) }, "a grip near the menu bar keeps the curve on screen")
        let side = HandOverlayGeometry.thread(from: hero, to: CGPoint(x: 1100, y: 420), lag: .zero)
        func at(_ u: CGFloat) -> CGPoint {
            let v = 1 - u
            let a = v * v * v, b = 3 * v * v * u, d = 3 * v * u * u, e = u * u * u
            return CGPoint(x: a * side[0].x + b * side[1].x + d * side[2].x + e * side[3].x,
                           y: a * side[0].y + b * side[1].y + d * side[2].y + e * side[3].y)
        }
        let near: (CGPoint, CGPoint) -> Bool = { hypot($0.x - $1.x, $0.y - $1.y) < 1e-6 }
        t.check(near(HandOverlayGeometry.split(side, at: 0.37)[3], at(0.37)), "a retracting thread stays on its curve")
        t.check(HandOverlayGeometry.split(side, at: 0).allSatisfy { near($0, hero) }, "fully retracted into the hero")
        t.check(zip(HandOverlayGeometry.split(side, at: 1), side).allSatisfy(near), "not retracted: the whole thread")
        let zero = HandOverlayGeometry.thread(from: hero, to: hero, lag: CGVector(dx: 3, dy: 4))
        t.check(zero.allSatisfy { $0.x.isFinite && $0.y.isFinite }, "a zero-length thread at the start of a drag is finite")
    }

    private static func spring(_ t: SelfTest.Run) {
        t.begin("hand.overlay spring")
        var spring = HandOverlaySpring(position: .zero)
        let goal = CGPoint(x: 200, y: 0)
        var elapsed: CGFloat = 0, peak: CGFloat = 0, rest = false
        while elapsed < 3, !rest {
            spring.step(toward: goal, dt: 1.0 / 120)
            elapsed += 1.0 / 120
            peak = max(peak, spring.position.x)
            rest = spring.settle(at: goal)
        }
        t.check(rest && elapsed < 1.2, "a 200 pt swing comes to rest (the display link stops)", "\(elapsed) s")
        t.check(peak > 200 && peak < 250, "one soft overshoot", "peak \(peak)")
        t.check(spring.position == goal && spring.velocity == .zero, "at rest exactly on the cuff")
        var stalled = HandOverlaySpring(position: .zero)
        stalled.step(toward: CGPoint(x: 1e4, y: -1e4), dt: 5)
        t.check(stalled.position.x.isFinite && stalled.velocity.dy.isFinite, "a long stall never explodes")
    }

    private static func target(_ t: SelfTest.Run) {
        t.begin("hand.overlay target")
        let window = CGRect(x: 100.3, y: 50.6, width: 640, height: 400)
        let ring = HandOverlayGeometry.outline(window, precise: false)
        t.check(ring.rect.contains(window) && ring.rect.width - window.width <= 8, "just outside the window")
        t.check(ring.rect == ring.rect.integral, "on whole points (a crisp 2 pt line)")
        t.check(!ring.precise && HandOverlayGeometry.outline(window, precise: true).precise, "window and precise area differ")
        let tiny = HandOverlayGeometry.outline(CGRect(x: 0, y: 0, width: 4, height: 3), precise: true)
        t.check(tiny.radius >= 0 && tiny.radius <= min(tiny.rect.width, tiny.rect.height) / 2, "radius fits a tiny area")
        let usable = HandOverlayGeometry.usable
        t.check([CGRect.null, .infinite, .zero, CGRect(x: 0, y: 0, width: 0, height: 10),
                 CGRect(x: CGFloat.nan, y: 0, width: 10, height: 10)].allSatisfy { usable($0) == nil },
                "a vanished or degenerate target draws nothing")
        t.equal(usable(CGRect(x: 10, y: 10, width: -20, height: 30)), CGRect(x: -10, y: 10, width: 20, height: 30),
                "negative sizes are standardised")
    }

    @MainActor
    private static func grip(_ t: SelfTest.Run) {
        t.begin("hand.overlay grip")
        let display = CGRect(x: -1280, y: 80, width: 1280, height: 800)
        let origin = CGPoint(x: 520, y: 868)
        let area = CGRect(x: -345, y: 430, width: 60, height: 30)
        let corner = CGPoint(x: area.minX, y: area.maxY)
        for scale: CGFloat in [1, 2] {
            func live(_ p: CGPoint) -> HandOverlayFrame {
                HandOverlayFrame.live(origin: origin, pointer: p, target: area, precise: true,
                                      scale: scale, screen: display)
            }
            let frame = live(CGPoint(x: area.minX + 12, y: area.midY))
            guard let hand = frame.glove, let cuff = frame.thread?.last else {
                t.check(false, "a selection needs a glove and a thread")
                return
            }
            t.check(hand.contains(corner) && hand.width >= 36 && hand.height >= 28,
                    "a large glove grips the top left of the selection", "\(hand)")
            t.check(hand.contains(cuff) && cuff.y > area.maxY, "the thread ends in the cuff above the selection")
            let moved = live(CGPoint(x: area.minX + 14, y: area.midY))
            t.check(moved.glove == hand && moved.thread == frame.thread, "jitter inside the selection keeps the grip still")
            var glide = HandOverlayGlide()
            glide.target = frame.offset
            var transition = frame
            var valid = true
            for step in 0..<100 {
                let old = glide.current
                if step == 2 { glide.target = .zero }
                if step == 3 { glide.target = frame.offset }
                glide.step(dt: 1.0 / 120)
                transition.place(at: glide.current, scale: scale)
                let delta = hypot(glide.current.dx - old.dx, glide.current.dy - old.dy)
                valid = valid && delta <= 12 && transition.outline == frame.outline &&
                    transition.thread?.last.map { transition.glove?.contains($0) == true } == true
            }
            t.check(valid && glide.settled && transition.glove == hand,
                    "interrupting a glide preserves the thread, position and exact selection")
            for precise in [false, true] {
                let sweep = (0..<25).map { i in
                    let point = CGPoint(x: area.minX + 2 * CGFloat(i), y: area.midY)
                    return HandOverlayFrame.live(origin: origin, pointer: point, target: area, precise: precise,
                                                 scale: scale, screen: display, following: true)
                }
                let positions = Set(sweep.compactMap { $0.glove?.minX })
                t.check(positions.count == sweep.count, "moving across a single target tracks every mouse position")
                t.check(sweep.allSatisfy { $0.outline?.rect == frame.outline?.rect },
                        "moving the glove never moves the crop")
            }
            var swinging = moved
            swinging.bend(toward: origin)
            t.check(swinging.thread != moved.thread && swinging.thread?.last == cuff && swinging.glove == hand,
                    "only the thread bends as the hand settles")
        }
        for box in [display, CGRect(x: -600, y: 540, width: 8, height: 9),
                    CGRect(x: -1280, y: 864, width: 16, height: 16), CGRect(x: -310, y: 860, width: 20, height: 20)] {
            let center = CGPoint(x: box.midX, y: box.midY)
            let frame = HandOverlayFrame.live(origin: origin, pointer: center, target: box, precise: true,
                                              scale: 2, screen: display)
            guard let hand = frame.glove, let outline = frame.outline else {
                t.check(false, "missing selection on a display edge"); return
            }
            t.check(display.contains(hand) && display.contains(outline.rect), "selection and grip stay on the display")
            t.check(hand.size == HandOverlayGrip.size && !hand.contains(center), "a small target's centre stays clear", "\(box)")
        }
    }

    @MainActor
    private static func edgeGrip(_ t: SelfTest.Run) {
        t.begin("hand.overlay corner contact")
        let screen = CGRect(x: 0, y: 0, width: 400, height: 220)
        for box in [CGRect(x: 48, y: 114, width: 14, height: 14), CGRect(x: 104, y: 145, width: 8, height: 8),
                    CGRect(x: 72, y: 8, width: 32, height: 22), CGRect(x: 51, y: 107, width: 268, height: 77)] {
            let point = CGPoint(x: box.minX + 4, y: box.maxY - 4)
            var frame = HandOverlayFrame.live(origin: CGPoint(x: 235, y: 203), pointer: point,
                                              target: box, precise: true, scale: 2, screen: screen)
            // Count actual ink shared by the glove and the upper-left turn of the border. Neither transparent
            // padding in the sprite nor a thread crossing the frame should qualify as contact.
            frame.thread = nil
            var border = frame
            border.glove = nil
            frame.outline = nil
            let area = CGRect(x: box.minX - 4, y: box.maxY - 8, width: 12, height: 12)
            for scale: CGFloat in [1, 2] {
                guard let a = HandOverlayRender.image(frame, area: area, scale: scale).flatMap(Pixels.init),
                      let b = HandOverlayRender.image(border, area: area, scale: scale).flatMap(Pixels.init) else {
                    t.check(false, "corner renders"); return
                }
                t.check(stride(from: 3, to: a.bytes.count, by: 4).contains { a.bytes[$0] > 200 && b.bytes[$0] > 80 },
                        "visible glove touches upper left border at \(scale)×", "\(box)")
            }
        }
    }

    @MainActor
    private static func caption(_ t: SelfTest.Run) {
        t.begin("hand.overlay caption")
        t.equal(HandOverlayGeometry.caption("  Safari \n — Start  "), "Safari — Start", "one trimmed line")
        t.check(HandOverlayGeometry.caption(" \n\t ") == nil, "blank: no caption")
        let size = HandOverlayArt.captionSize("Safari")
        t.check(size.height >= 18 && size.width > 30 && size.width < 120, "a tiny pill", "\(size)")
        t.check(HandOverlayArt.captionSize(String(repeating: "Ж", count: 300)).width <= 8 + 180 + 8, "long names truncate")
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let tip = CGPoint(x: 700, y: 400)
        let glove = HandOverlayGrip.free(at: tip, screen: screen, scale: 2)
        let right = HandOverlayGeometry.captionFrame(size: size, glove: glove, right: true, within: screen, scale: 2)
        t.check(right.minX >= glove.maxX && right.minY >= tip.y - 1, "beside the palm, never over the fingertip", "\(right)")
        let edge = HandOverlayGrip.free(at: CGPoint(x: 1505, y: 978), screen: screen, scale: 2)
        let moved = HandOverlayGeometry.captionFrame(size: size, glove: edge, right: true, within: screen, scale: 2)
        t.check(moved.maxX <= edge.minX && screen.contains(moved), "switches sides at the edge and stays on the screen")
        let left = CGRect(x: -1920, y: 120, width: 1920, height: 1080)
        let corner = HandOverlayGrip.free(at: CGPoint(x: -1916, y: 1196), screen: left, scale: 1)
        let placed = HandOverlayGeometry.captionFrame(size: size, glove: corner, right: false, within: left, scale: 1)
        t.check(left.contains(placed), "stays on a display left of and above the main one", "\(placed)")
    }

    @MainActor
    private static func render(_ t: SelfTest.Run) {
        t.begin("hand.overlay render")
        let area = CGRect(x: -800, y: 200, width: 420, height: 320)
        let hero = CGPoint(x: -700, y: 515), pointer = CGPoint(x: -640, y: 376)
        let window = CGRect(x: -660, y: 240, width: 230, height: 170)
        func bitmap(_ frame: HandOverlayFrame) -> Pixels? {
            HandOverlayRender.image(frame, area: area, scale: 2).flatMap(Pixels.init)
        }
        func at(_ pixels: Pixels, _ p: CGPoint) -> Pixels.Sample {
            pixels.sample(x: (p.x - area.minX) * 2, yUp: (p.y - area.minY) * 2)
        }
        let free = HandOverlayFrame.live(origin: hero, pointer: pointer, target: nil, warning: "⊘ Защищённое поле",
                                         precise: false, scale: 2, screen: area)
        guard let pill = free.caption?.frame, let finger = bitmap(free) else {
            t.check(false, "protected field warning is shown"); return
        }
        let body = at(finger, CGPoint(x: pill.minX + 3, y: pill.midY))
        t.check(free.outline == nil && body.alpha > 0.8 && body.luma < 0.3, "protected: a warning without a selection")
        t.check(free.glove?.size == HandOverlayGrip.size && free.thread?.last.map { at(finger, $0).alpha > 0.95 } == true,
                "the same full glove remains visible over a protected field")
        for precise in [false, true] {
            let frame = HandOverlayFrame.live(origin: hero, pointer: pointer, target: window, precise: precise,
                                              scale: 2, screen: area)
            guard let ring = frame.outline?.rect, let curve = frame.thread, let pixels = bitmap(frame) else {
                t.check(false, "missing selection or thread"); return
            }
            t.check(frame.bounds.contains(window) && frame.bounds.contains(hero) && frame.bounds.contains(frame.glove ?? .null),
                    "the panel covers the hero, glove and selection")
            t.check(frame.caption == nil && at(pixels, pointer).alpha == 0, "no fill, label or second glove at the pointer")
            let corner = at(pixels, CGPoint(x: ring.minX, y: ring.maxY))
            if precise { t.check(corner.alpha > 0.95, "the glove overlaps the top left corner", "\(corner)") }
            let cuff = at(pixels, curve[3])
            t.check(cuff.alpha > 0.95 && cuff.luma > 0.5, "the thread enters the white cuff", "\(cuff)")
            let mid = at(pixels, HandOverlayGeometry.split(curve, at: 0.5)[3])
            t.check(mid.alpha > 0.3 && mid.neutral, "the thread is visible and neutral", "\(mid)")
            let edge = (-18...18).map { at(pixels, CGPoint(x: ring.minX, y: ring.midY + CGFloat($0))) }
            t.check(edge.allSatisfy(\.neutral) && edge.contains { $0.alpha > 0.8 }, "neutral visible edge")
            t.check(precise ? edge.allSatisfy { $0.alpha > 0.8 } : edge.contains { $0.alpha == 0 },
                    "solid on a specific area, dashed on a whole window")
            t.check(at(pixels, CGPoint(x: ring.minX - 3, y: ring.midY)).alpha == 0,
                    "no glow outside the narrow border")
        }
    }
}

/// RGBA8 pixels of a rendered image, sampled in device pixels with y up (the overlay's own convention).
private struct Pixels {
    struct Sample: CustomStringConvertible {
        var red: Double, green: Double, blue: Double, alpha: Double
        var neutral: Bool { max(red, green, blue) - min(red, green, blue) < 0.02 }
        /// Un-premultiplied luminance; 0 for a transparent pixel.
        var luma: Double { alpha > 0 ? (0.2126 * red + 0.7152 * green + 0.0722 * blue) / alpha : 0 }
        var description: String { String(format: "rgba(%.2f %.2f %.2f %.2f)", red, green, blue, alpha) }
    }

    let width: Int, height: Int
    let bytes: [UInt8]

    init?(_ image: CGImage) {
        width = image.width
        height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { [width, height] raw -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.bytes = bytes
    }

    func sample(x: CGFloat, yUp: CGFloat) -> Sample {
        let column = min(max(Int(x.rounded(.down)), 0), width - 1)
        let row = min(max(height - 1 - Int(yUp.rounded(.down)), 0), height - 1)
        let i = (row * width + column) * 4
        return Sample(red: Double(bytes[i]) / 255, green: Double(bytes[i + 1]) / 255, blue: Double(bytes[i + 2]) / 255,
                      alpha: Double(bytes[i + 3]) / 255)
    }
}
