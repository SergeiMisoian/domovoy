import AppKit

// «Рука Домового», the drawing (Shell/HandOverlay.swift): pure geometry, the spring, the pixel glove and one offscreen
// render through the real layer tree on a display left of the main one. Opens no window; checks no exact colours, so
// the palette can change freely.
final class HandOverlaySuite: SelfTestSuite {
    override class var name: String { "hand.overlay" }
    override class var order: Int { 425 }
    override class var summary: String { "pointer, corner grip, spring, neutral selection, warning, offscreen render" }

    private typealias Flip = HandOverlayGeometry.Flip
    private static let flips = [Flip(), Flip(x: true), Flip(y: true), Flip(x: true, y: true)]

    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async {
        art(t)
        glove(t)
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
        let size = HandOverlayGeometry.glove
        let grid = HandOverlayArt.rows.map(Array.init)
        func ink(_ x: CGFloat, _ y: CGFloat) -> Character? {
            let row = Int(y), column = Int(x)
            guard row >= 0, row < grid.count, column >= 0, column < grid[row].count else { return nil }
            return grid[row][column]
        }
        t.equal(grid.count, Int(size.height), "sprite height")
        t.check(grid.allSatisfy { $0.count == Int(size.width) }, "every row has the sprite width")
        t.check(grid.joined().allSatisfy { $0 == "." || HandOverlayArt.inks[$0] != nil }, "only the hero's inks")
        let tip = HandOverlayGeometry.tipAnchor
        t.equal(ink(tip.x, tip.y - 1), "k", "the fingertip ends in one outline pixel")
        t.check(ink(tip.x, tip.y - 2).map { "wc".contains($0) } == true, "glove right above the fingertip")
        t.check(ink(tip.x - 2, tip.y - 1) == "." && ink(tip.x + 2, tip.y - 1) == ".", "a rounded, narrow tip")
        let cuff = HandOverlayGeometry.cuffAnchor
        t.check(ink(cuff.x, cuff.y).map { "wc".contains($0) } == true, "the thread enters the cuff")
        for flip in flips {
            let image = HandOverlayArt.glove(.pointing(flip))
            t.check(image?.width == Int(size.width) && image?.height == Int(size.height),
                    "pointing bitmap \(flip)")
        }
        for (pose, grip) in [(HandOverlayFrame.Pose.grip, HandOverlayGrip.rows), (.sideGrip(Flip()), HandOverlayGrip.sideRows)] {
            t.check(grip.joined().allSatisfy { $0 == "." || HandOverlayArt.inks[$0] != nil },
                    "the grip uses only the hero's glove palette")
            let bitmap = HandOverlayArt.glove(pose)
            t.check(bitmap?.height == grip.count && bitmap?.width == grip.first?.count,
                    "the grip renders as a rectangular pixel grid")
        }
    }

    private static func glove(_ t: SelfTest.Run) {
        t.begin("hand.overlay glove")
        let pointers = [CGPoint(x: 400, y: 300), CGPoint(x: 400.5, y: 299.5), CGPoint(x: -1700.25, y: 1120.75)]
        var worst: CGFloat = 0
        var gridded = true
        for scale: CGFloat in [1, 2] {
            for flip in flips {
                for pointer in pointers {
                    let frame = HandOverlayGeometry.gloveFrame(tip: pointer, flip: flip, scale: scale)
                    let tip = HandOverlayGeometry.place(HandOverlayGeometry.tipAnchor, in: frame, flip: flip)
                    worst = max(worst, max(abs(tip.x - pointer.x), abs(tip.y - pointer.y)) * scale)
                    gridded = gridded && (frame.minX * scale).rounded() == frame.minX * scale
                        && (frame.minY * scale).rounded() == frame.minY * scale
                }
            }
        }
        t.check(worst <= 0.5 + 1e-9, "fingertip on the pointer within half a device pixel", "\(worst) px")
        t.check(gridded, "sprite on the device pixel grid (crisp at 1× and 2×)")
        let at = CGPoint(x: 100, y: 100)
        t.equal(HandOverlayGeometry.gloveFrame(tip: at, flip: Flip(), scale: 2).minY, 100, "pointing down: all above the tip")
        t.equal(HandOverlayGeometry.gloveFrame(tip: at, flip: Flip(y: true), scale: 2).maxY, 100, "pointing up: all below")
        let hero = CGPoint(x: 756, y: 966)
        let flip = HandOverlayGeometry.flip
        t.equal(flip(CGPoint(x: 900, y: 500), hero, nil), Flip(x: true), "right of the hero: the finger leads right, down")
        t.equal(flip(CGPoint(x: 600, y: 500), hero, nil), Flip(), "left of the hero")
        t.equal(flip(CGPoint(x: 759, y: 960), hero, Flip()), Flip(), "inside the band the glove keeps its side")
        t.equal(flip(CGPoint(x: 759, y: 1400), hero, Flip()), Flip(y: true), "a display above the hero: points up")
        t.equal(flip(CGPoint(x: 759, y: 975), hero, Flip()), Flip(), "the menu bar above the hero does not flip it")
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
        let area = CGRect(x: -345, y: 430, width: 230, height: 120)
        let corner = CGPoint(x: area.minX, y: area.maxY)
        for scale: CGFloat in [1, 2] {
            func live(_ p: CGPoint) -> HandOverlayFrame {
                HandOverlayFrame.live(origin: origin, pointer: p, target: area, precise: true,
                                      flip: Flip(), scale: scale, screen: display)
            }
            let frame = live(CGPoint(x: area.midX, y: area.midY))
            guard let hand = frame.glove, let cuff = frame.thread?.last else {
                t.check(false, "a selection needs a glove and a thread")
                return
            }
            t.check(hand.contains(corner) && hand.width >= 36 && hand.height >= 28,
                    "a large glove grips the top left of the selection", "\(hand)")
            t.check(hand.contains(cuff) && cuff.y > area.maxY, "the thread ends in the cuff above the selection")
            let from = CGPoint(x: cuff.x + 130, y: cuff.y - 100)
            let halfway = frame.approaching(from: from, progress: 0.5, scale: scale)
            t.check(halfway.glove == hand.offsetBy(dx: 65, dy: -50) &&
                    halfway.thread?.last == CGPoint(x: cuff.x + 65, y: cuff.y - 50) &&
                    halfway.outline == frame.outline, "the grip glides to the corner without sliding the outline")
            t.equal(frame.approaching(from: from, progress: 1, scale: scale), frame, "land exactly on the pixel grid")
            let moved = live(CGPoint(x: area.maxX - 5, y: area.minY + 5))
            t.check(moved.glove == hand && moved.thread == frame.thread, "movement inside the selection keeps the grip still")
            for precise in [false, true] {
                let sweep = (0..<25).map { i in
                    let point = CGPoint(x: area.minX + 8 * CGFloat(i), y: area.midY)
                    return HandOverlayFrame.live(origin: origin, pointer: point, target: area, precise: precise,
                                                 flip: Flip(), scale: scale, screen: display, following: true)
                }
                let positions = Set(sweep.compactMap { $0.glove?.minX })
                t.check(positions.count == sweep.count, "moving across a single target tracks every mouse position")
                t.check(sweep.allSatisfy { $0.outline?.rect == frame.outline?.rect },
                        "moving the finger never moves the crop")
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
                                              flip: Flip(), scale: 2, screen: display)
            guard let hand = frame.glove, let outline = frame.outline else {
                t.check(false, "missing selection on a display edge"); return
            }
            t.check(display.contains(hand) && display.contains(outline.rect), "selection and grip stay on the display")
            t.check(hand.intersects(outline.rect) && !hand.contains(center), "a small target's centre stays clear", "\(box)")
        }
    }

    @MainActor
    private static func edgeGrip(_ t: SelfTest.Run) {
        t.begin("hand.overlay corner contact")
        let screen = CGRect(x: 0, y: 0, width: 400, height: 220)
        for box in [CGRect(x: 0, y: 206, width: 14, height: 14), CGRect(x: 104, y: 212, width: 8, height: 8),
                    CGRect(x: 392, y: 102, width: 8, height: 8), CGRect(x: 397, y: 0, width: 3, height: 3),
                    CGRect(x: 0, y: 212, width: 8, height: 8), screen,
                    CGRect(x: 0, y: 93, width: 16, height: 16), CGRect(x: 51, y: 107, width: 268, height: 77)] {
            var frame = HandOverlayFrame.live(origin: CGPoint(x: 235, y: 203), pointer: CGPoint(x: box.midX, y: box.midY),
                                              target: box, precise: true, flip: Flip(), scale: 2, screen: screen)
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
        let glove = HandOverlayGeometry.gloveFrame(tip: tip, flip: Flip(x: true), scale: 2)
        let right = HandOverlayGeometry.captionFrame(size: size, glove: glove, right: true, within: screen, scale: 2)
        t.check(right.minX >= glove.maxX && right.minY >= tip.y - 1, "beside the palm, never over the fingertip", "\(right)")
        let edge = HandOverlayGeometry.gloveFrame(tip: CGPoint(x: 1505, y: 978), flip: Flip(x: true), scale: 2)
        let moved = HandOverlayGeometry.captionFrame(size: size, glove: edge, right: true, within: screen, scale: 2)
        t.check(moved.maxX <= edge.minX && screen.contains(moved), "switches sides at the edge and stays on the screen")
        let left = CGRect(x: -1920, y: 120, width: 1920, height: 1080)
        let corner = HandOverlayGeometry.gloveFrame(tip: CGPoint(x: -1916, y: 1196), flip: Flip(), scale: 1)
        let placed = HandOverlayGeometry.captionFrame(size: size, glove: corner, right: false, within: left, scale: 1)
        t.check(left.contains(placed), "stays on a display left of and above the main one", "\(placed)")
    }

    @MainActor
    private static func render(_ t: SelfTest.Run) {
        t.begin("hand.overlay render")
        let area = CGRect(x: -800, y: 200, width: 420, height: 320)
        let hero = CGPoint(x: -700, y: 515), pointer = CGPoint(x: -560, y: 330)
        let window = CGRect(x: -660, y: 240, width: 230, height: 170)
        let flip = HandOverlayGeometry.flip(pointer: pointer, origin: hero, previous: nil)
        func bitmap(_ frame: HandOverlayFrame) -> Pixels? {
            HandOverlayRender.image(frame, area: area, scale: 2).flatMap(Pixels.init)
        }
        func at(_ pixels: Pixels, _ p: CGPoint) -> Pixels.Sample {
            pixels.sample(x: (p.x - area.minX) * 2, yUp: (p.y - area.minY) * 2)
        }
        let free = HandOverlayFrame.live(origin: hero, pointer: pointer, target: nil, warning: "⊘ Защищённое поле",
                                         precise: false, flip: flip, scale: 2, screen: area)
        guard let pill = free.caption?.frame, let finger = bitmap(free) else {
            t.check(false, "protected field warning is shown"); return
        }
        let body = at(finger, CGPoint(x: pill.minX + 3, y: pill.midY))
        t.check(free.outline == nil && body.alpha > 0.8 && body.luma < 0.3, "protected: a warning without a selection")
        let tip = at(finger, CGPoint(x: pointer.x, y: pointer.y + 0.25))
        t.check(tip.alpha > 0.6 && tip.luma < 0.35, "free fingertip sits on the pointer", "\(tip)")
        for precise in [false, true] {
            let frame = HandOverlayFrame.live(origin: hero, pointer: pointer, target: window, precise: precise,
                                              flip: flip, scale: 2, screen: area)
            guard let ring = frame.outline?.rect, let curve = frame.thread, let pixels = bitmap(frame) else {
                t.check(false, "missing selection or thread"); return
            }
            t.check(frame.bounds.contains(window) && frame.bounds.contains(hero) && frame.bounds.contains(frame.glove ?? .null),
                    "the panel covers the hero, glove and selection")
            t.check(frame.caption == nil && at(pixels, pointer).alpha == 0, "no fill, label or second glove at the pointer")
            let corner = at(pixels, CGPoint(x: ring.minX, y: ring.maxY))
            t.check(corner.alpha > 0.95, "the glove overlaps the top left corner", "\(corner)")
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
