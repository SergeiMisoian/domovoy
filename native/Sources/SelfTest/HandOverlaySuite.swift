import AppKit

// «Рука Домового», the drawing (Shell/HandOverlay.swift): pure geometry, the spring, the pixel glove and one offscreen
// render through the real layer tree on a display left of the main one. Opens no window; checks no exact colours, so
// the palette can change freely.
final class HandOverlaySuite: SelfTestSuite {
    override class var name: String { "hand.overlay" }
    override class var order: Int { 425 }
    override class var summary: String { "glove tip on the pointer, flips, thread, spring, outline, caption, offscreen render" }

    private typealias Flip = HandOverlayGeometry.Flip
    private static let flips = [Flip(), Flip(x: true), Flip(y: true), Flip(x: true, y: true)]

    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async {
        art(t)
        glove(t)
        thread(t)
        spring(t)
        target(t)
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
            let image = HandOverlayArt.glove(flip)
            t.check(image?.width == Int(size.width) + 1 && image?.height == Int(size.height) + 1,
                    "bitmap with its pixel shadow \(flip)")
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
        let c = HandOverlayGeometry.thread(from: hero, to: cuff, up: false, lag: .zero)
        t.check(c.count == 4 && c[0] == hero && c[3] == cuff, "from the hero to the cuff")
        t.check(c.allSatisfy { abs($0.x - 600) < 1e-9 }, "straight below the hero and at rest: a straight thread")
        t.check(c[2].y > cuff.y, "enters the cuff from above")
        let flung = HandOverlayGeometry.thread(from: hero, to: cuff, up: false, lag: CGVector(dx: 1e5, dy: 0))
        t.check(abs(flung[2].x - cuff.x) <= 140, "a fling bends the thread a bounded amount", "\(flung[2].x)")
        let side = HandOverlayGeometry.thread(from: hero, to: CGPoint(x: 1100, y: 420), up: false, lag: .zero)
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
        let zero = HandOverlayGeometry.thread(from: hero, to: hero, up: false, lag: CGVector(dx: 3, dy: 4))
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
    private static func caption(_ t: SelfTest.Run) {
        t.begin("hand.overlay caption")
        t.equal(HandOverlayGeometry.caption("  Safari \n — Start  "), "Safari — Start", "one trimmed line")
        t.check(HandOverlayGeometry.caption(" \n\t ") == nil, "blank: no caption")
        let size = HandOverlayArt.captionSize("Safari")
        t.check(size.height >= 18 && size.width > 30 && size.width < 120, "a tiny pill", "\(size)")
        t.check(HandOverlayArt.captionSize(String(repeating: "Ж", count: 300)).width <= 17 + 180 + 8, "long names truncate")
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
        let frame = HandOverlayFrame.live(origin: hero, pointer: pointer, target: window, label: "Safari", precise: false,
                                          flip: flip, lag: .zero, scale: 2, screen: area)
        t.check(frame.bounds.contains(window) && frame.bounds.contains(pointer) && frame.bounds.contains(hero),
                "bounds cover the hero, the glove and the target (the panels that must show)")
        t.check(HandOverlayFrame.live(origin: hero, pointer: pointer, target: nil, label: nil, precise: true, flip: flip,
                                      lag: .zero, scale: 2, screen: area).outline == nil, "no target, no outline")
        guard let image = HandOverlayRender.image(frame, area: area, scale: 2), let pixels = Pixels(image) else {
            t.check(false, "renders offscreen")
            return
        }
        func at(_ p: CGPoint) -> Pixels.Sample { pixels.sample(x: (p.x - area.minX) * 2, yUp: (p.y - area.minY) * 2) }
        let tip = at(CGPoint(x: pointer.x, y: pointer.y + 0.25))
        t.check(tip.alpha > 0.6 && tip.luma < 0.35, "the fingertip's dark edge sits right on the pointer", "\(tip)")
        t.check(at(CGPoint(x: pointer.x, y: pointer.y - 1.25)).alpha < 0.5, "nothing of the glove below the pointer")
        let fill = HandOverlayGeometry.place(CGPoint(x: HandOverlayGeometry.tipAnchor.x - 1, y: HandOverlayGeometry.tipAnchor.y - 2.5),
                                             in: frame.glove ?? .null, flip: flip)
        let white = at(fill)
        t.check(white.alpha > 0.9 && white.luma > 0.7, "white glove inside the finger", "\(white)")
        guard let ring = frame.outline?.rect, let pill = frame.caption?.frame, let c = frame.thread else {
            t.check(false, "missing target outline, caption or thread"); return
        }
        // A window has a dashed edge. Verify both the dashes and the gaps over several periods.
        let edge = (-18...18).map { at(CGPoint(x: ring.minX, y: ring.midY + CGFloat($0))).alpha }
        t.check(edge.contains { $0 > 0.8 } && edge.contains { $0 < 0.5 }, "a window has a dashed outline")
        let precise = HandOverlayFrame.live(origin: hero, pointer: pointer, target: window, label: "Safari", precise: true,
                                            flip: flip, lag: .zero, scale: 2, screen: area)
        guard let exact = precise.outline?.rect, let bitmap = HandOverlayRender.image(precise, area: area, scale: 2),
              let solid = Pixels(bitmap) else { t.check(false, "missing precise outline"); return }
        t.check((-18...18).allSatisfy {
            solid.sample(x: (exact.minX - area.minX) * 2, yUp: (exact.midY - area.minY + CGFloat($0)) * 2).alpha > 0.8
        }, "a specific element has a continuous outline")
        let body = at(CGPoint(x: pill.minX + 3, y: pill.midY))
        t.check(body.alpha > 0.8 && body.luma < 0.3, "the caption is a dark, readable pill", "\(body)")
        let mid = HandOverlayGeometry.split(c, at: 0.5)[3]
        t.check(at(mid).alpha > 0.3, "the thread is drawn between the hero and the glove")
        t.check(at(CGPoint(x: area.maxX - 6, y: area.minY + 6)).alpha < 0.01, "transparent elsewhere (click-through look)")
    }
}

/// RGBA8 pixels of a rendered image, sampled in device pixels with y up (the overlay's own convention).
private struct Pixels {
    struct Sample: CustomStringConvertible {
        var red: Double, green: Double, blue: Double, alpha: Double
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
