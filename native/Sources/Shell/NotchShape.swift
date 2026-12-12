import SwiftUI

// One SwiftUI Shape draws all three silhouettes (SPEC §3.2): compact (ears), neck (everything that appears on its
// own) and shoulders (the panel you opened). Every transition is one morph of `ShapeSpec`, never a view swap.
// Owned by WP-3 (native-window-shell); WP-0 froze `ShapeSpec`, the factories and `bandWidth` as the seam.
// WP-3 added detached surfaces for capsule mode (SPEC §3.3, §4.10): `top` moves the silhouette below the menu bar and
// `topR` gives it convex top corners (no shoulders). Attached silhouettes keep `top = 0, topR = 0`.

/// Animatable parameters of the notch silhouette. Frame origin top-left, y grows down; the shape is centred on
/// the frame's midX (the stage window is centred on the notch centre cx).
struct ShapeSpec: Equatable, Sendable, Animatable {
    /// width at the top band
    var neckW: CGFloat
    /// width of the body below the neck
    var bodyW: CGFloat
    /// y where the neck ends (max(M, N.h) for neck surfaces)
    var neckBottom: CGFloat
    /// total height
    var height: CGFloat
    /// top shoulder fillet that merges into the screen edge
    var s: CGFloat
    /// concave flare fillet from the neck into the body
    var f: CGFloat
    /// convex top corner of the body where it extends past the neck
    var rt: CGFloat
    /// bottom radius (continuous)
    var r: CGFloat
    /// Appeared on its own (alert, toast, digest, peek, voice HUD): must obey the neck rule. Not animated.
    var unsolicited: Bool
    /// y of the top edge. 0 = attached to the screen's top edge (ears, neck, shoulders); detached surfaces (the capsule
    /// and the cards under it) start below the menu bar.
    var top: CGFloat = 0
    /// Convex top corner radius of a detached surface. 0 = attached: concave top shoulders of radius `s` instead.
    var topR: CGFloat = 0

    typealias Pair = AnimatablePair<CGFloat, CGFloat>
    var animatableData: AnimatablePair<AnimatablePair<AnimatablePair<Pair, Pair>, AnimatablePair<Pair, Pair>>, Pair> {
        get {
            AnimatablePair(AnimatablePair(AnimatablePair(Pair(neckW, bodyW), Pair(neckBottom, height)),
                                          AnimatablePair(Pair(s, f), Pair(rt, r))),
                           Pair(top, topR))
        }
        set {
            neckW = newValue.first.first.first.first
            bodyW = newValue.first.first.first.second
            neckBottom = newValue.first.first.second.first
            height = newValue.first.first.second.second
            s = newValue.first.second.first.first
            f = newValue.first.second.first.second
            rt = newValue.first.second.second.first
            r = newValue.first.second.second.second
            top = newValue.second.first
            topR = newValue.second.second
        }
    }

    /// Body wider than the neck: the concave flare and convex top corners exist.
    var hasFlare: Bool { !isDetached && bodyW > neckW + 0.5 }

    /// A detached surface (capsule mode): a rounded rect below the menu bar, no neck, no shoulders.
    var isDetached: Bool { topR > 0.01 }

    /// The widest extent including the top shoulders.
    var outerWidth: CGFloat { isDetached ? bodyW : max(neckW + 2 * s, bodyW) }

    /// y of the bottom edge (the stage draws `bottom + 1` pt tall to keep the overscan).
    var bottom: CGFloat { top + height }

    /// Draws nothing (dormant in capsule mode, or a zero notch).
    var isEmpty: Bool { height <= 0.01 || outerWidth <= 0.01 }

    /// Hit test in stage coordinates: `point.y` grows down from the screen's top edge, `cx` is the stage's centre.
    func contains(_ point: CGPoint, cx: CGFloat) -> Bool {
        guard !isEmpty else { return false }
        let w = bandWidth(self, point.y)
        return w > 0 && abs(point.x - cx) <= w / 2
    }
}

extension ShapeSpec {
    private static func silhouette(_ t: Tokens.Geometry.Silhouette, neckW: CGFloat, bodyW: CGFloat,
                                   neckBottom: CGFloat, height: CGFloat, unsolicited: Bool) -> ShapeSpec {
        ShapeSpec(neckW: neckW, bodyW: bodyW, neckBottom: neckBottom, height: height, s: t.s, f: t.f, rt: t.rt, r: t.r,
                  unsolicited: unsolicited)
    }

    /// D0 Покой: exactly the hardware notch (black on black: zero visible pixels).
    static func dormant(_ g: StageGeometry) -> ShapeSpec {
        silhouette(Tokens.Geometry.ears, neckW: g.notch.width, bodyW: g.notch.width, neckBottom: g.notch.height,
                   height: g.notch.height, unsolicited: false)
    }

    /// D1 Ушки (and D2 Кивок with `dip` = 6): N.w + 2E wide, N.h high; `leash` more while the line under the notch
    /// shows (the band its strokes are drawn on).
    static func ears(_ g: StageGeometry, ear E: CGFloat, dip: CGFloat = 0, leash: CGFloat = 0) -> ShapeSpec {
        let w = g.notch.width + 2 * E
        return silhouette(Tokens.Geometry.ears, neckW: w, bodyW: w, neckBottom: g.notch.height,
                          height: g.notch.height + dip + leash, unsolicited: false)
    }

    /// D3 / D4 / D5 / D8 and the voice HUD: neck as wide as the ears in the band, a 420 pt body below it.
    /// `content` is the body content height below the flare (insets included).
    static func neck(_ g: StageGeometry, ear E: CGFloat, content: CGFloat,
                     bodyW: CGFloat = Tokens.Geometry.neckBodyWidth) -> ShapeSpec {
        let t = Tokens.Geometry.neck
        let neckBottom = g.bandHeight
        return silhouette(t, neckW: g.notch.width + 2 * E, bodyW: bodyW, neckBottom: neckBottom,
                          height: neckBottom + t.f + content, unsolicited: true)
    }

    /// D6 / D7: shoulders as wide as the panel (only ever opened by the user).
    static func shoulders(_ g: StageGeometry, width P: CGFloat, height: CGFloat) -> ShapeSpec {
        silhouette(Tokens.Geometry.panel, neckW: P, bodyW: P, neckBottom: g.bandHeight, height: height,
                   unsolicited: false)
    }

    /// D9 Капсула: a 26 pt pill, 6 pt below the menu bar, width 44…240 hugging its content. Never a fake notch.
    static func capsule(_ g: StageGeometry, width: CGFloat) -> ShapeSpec {
        let T = Tokens.Geometry.self
        let w = min(max(width, T.capsuleMinWidth), T.capsuleMaxWidth)
        return ShapeSpec(neckW: w, bodyW: w, neckBottom: 0, height: T.capsuleHeight, s: 0, f: 0, rt: 0,
                         r: T.capsuleRadius, unsolicited: false, top: g.menuBar + T.capsuleGap, topR: T.capsuleRadius)
    }

    /// Capsule mode at rest with nothing to say: nothing drawn, no hot zone.
    static func hidden(_ g: StageGeometry) -> ShapeSpec {
        ShapeSpec(neckW: 0, bodyW: 0, neckBottom: 0, height: 0, s: 0, f: 0, rt: 0, r: 0, unsolicited: false,
                  top: g.menuBar + Tokens.Geometry.capsuleGap, topR: 0.02)
    }

    /// y where detached cards start: under the capsule, 6 pt gap.
    static func detachedTop(_ g: StageGeometry) -> CGFloat {
        let T = Tokens.Geometry.self
        return g.menuBar + T.capsuleGap + T.capsuleHeight + T.detachedGap
    }

    /// Under a capsule, peek / alert / toast / digest / panel / card render as detached cards: same widths, radius 18,
    /// 6 pt below the capsule, no neck (§3.3). `content` is the card's full height.
    static func detached(_ g: StageGeometry, width: CGFloat, content: CGFloat, unsolicited: Bool) -> ShapeSpec {
        let R = Tokens.Geometry.detachedRadius
        return ShapeSpec(neckW: width, bodyW: width, neckBottom: 0, height: max(content, 2 * R), s: 0, f: 0, rt: 0,
                         r: R, unsolicited: unsolicited, top: detachedTop(g), topR: R)
    }
}

/// Width of the silhouette at depth `y` (pt below the top edge). Pure; the neck rule and hit-testing use it.
func bandWidth(_ spec: ShapeSpec, _ yAbsolute: CGFloat) -> CGFloat {
    if spec.isDetached { return detachedWidth(spec, yAbsolute - spec.top) }
    let y = yAbsolute - spec.top
    guard y >= -1, y <= spec.height else { return 0 }
    // Top shoulder: concave fillet from neckW + 2s at y = −1 to neckW at y = s.
    if y < spec.s {
        let t = max(0, min(1, (y + 1) / (spec.s + 1)))
        return spec.neckW + 2 * spec.s * (1 - t) * (1 - t)
    }
    var width: CGFloat
    if spec.hasFlare && y > spec.neckBottom {
        let flareEnd = spec.neckBottom + spec.f
        if y < flareEnd {
            // Concave flare: the edge moves out by f as y goes neckBottom → neckBottom + f.
            let t = (y - spec.neckBottom) / max(spec.f, 0.001)
            width = spec.neckW + 2 * spec.f * t * t
        } else if y < flareEnd + spec.rt {
            // Convex top corner of the body.
            let dy = flareEnd + spec.rt - y
            let inset = spec.rt - (spec.rt * spec.rt - dy * dy).squareRoot()
            width = max(spec.neckW + 2 * spec.f, spec.bodyW - 2 * inset)
        } else {
            width = spec.bodyW
        }
    } else {
        width = spec.hasFlare ? spec.neckW : spec.bodyW
    }
    // Bottom corners.
    let bottomStart = spec.height - spec.r
    if y > bottomStart {
        let dy = y - bottomStart
        let inset = spec.r - max(0, spec.r * spec.r - dy * dy).squareRoot()
        width -= 2 * inset
    }
    return max(0, width)
}

/// Width of a detached rounded rect at local y (0 = its top edge).
private func detachedWidth(_ spec: ShapeSpec, _ y: CGFloat) -> CGFloat {
    guard y >= 0, y <= spec.height, spec.bodyW > 0 else { return 0 }
    let topR = min(spec.topR, spec.height / 2, spec.bodyW / 2)
    let r = min(spec.r, spec.height / 2, spec.bodyW / 2)
    var inset: CGFloat = 0
    if y < topR {
        let dy = topR - y
        inset = topR - max(0, topR * topR - dy * dy).squareRoot()
    } else if y > spec.height - r {
        let dy = y - (spec.height - r)
        inset = r - max(0, r * r - dy * dy).squareRoot()
    }
    return max(0, spec.bodyW - 2 * inset)
}

/// The neck rule (SPEC §3.2, P0-03) as code.
enum NeckRule {
    /// For every y in the menu-bar band [0, max(M, N.h)], an unsolicited surface is no wider than the ears.
    /// The ears silhouette ends at N.h; where M > N.h its straight width is extended through the band (the intent:
    /// nothing unsolicited is wider than the ears anywhere in the band).
    static func holds(_ spec: ShapeSpec, ears: ShapeSpec, band: CGFloat, step: CGFloat = 0.25) -> Bool {
        guard spec.unsolicited else { return true }
        var y: CGFloat = 0
        while y <= band {
            let earsY = min(y, max(ears.s, ears.height - ears.r))
            if bandWidth(spec, y) > bandWidth(ears, earsY) + 0.01 { return false }
            y += step
        }
        return true
    }

    /// `earsWidth + 2s ≤ N.w + 2(G − 4)` whenever G is known: a status item is never covered.
    static func clearsStatusItems(_ g: StageGeometry, ear E: CGFloat) -> Bool {
        guard let G = g.gapRight else { return true }
        let earsWidth = g.notch.width + 2 * E
        return earsWidth + 2 * Tokens.Geometry.ears.s <= g.notch.width + 2 * (G - Tokens.Geometry.statusItemClearance)
    }
}

/// The silhouette. Draw it black with a 0.5 pt inner rim on the sides and bottom (Tokens.Rim) for D3–D9.
struct NotchShape: Shape {
    var spec: ShapeSpec

    var animatableData: ShapeSpec.AnimatableData {
        get { spec.animatableData }
        set { spec.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let p = spec
        let cx = rect.midX
        if p.isEmpty { return Path() }
        if p.isDetached { return Self.detachedPath(p, cx: cx, top: rect.minY + p.top) }
        let top = rect.minY + p.top
        let k: CGFloat = 0.5523 // cubic approximation of a quarter circle
        let L = cx - p.neckW / 2
        let B = p.hasFlare ? cx - p.bodyW / 2 : L
        let H = top + p.height
        let r = max(0, min(p.r, p.height / 2, (p.hasFlare ? p.bodyW : p.neckW) / 2))

        // Left half, top to bottom (the right half mirrors it around cx).
        var left: [(CGPoint, CGPoint?, CGPoint?)] = [] // point, control1, control2 (nil = line)
        left.append((CGPoint(x: L, y: top + p.s), CGPoint(x: L - 0.45 * p.s, y: top - 1), CGPoint(x: L, y: top + 0.55 * p.s)))
        if p.hasFlare {
            let nb = top + p.neckBottom
            left.append((CGPoint(x: L, y: nb), nil, nil))
            left.append((CGPoint(x: L - p.f, y: nb + p.f), CGPoint(x: L, y: nb + 0.55 * p.f), CGPoint(x: L - 0.45 * p.f, y: nb + p.f)))
            left.append((CGPoint(x: B + p.rt, y: nb + p.f), nil, nil))
            left.append((CGPoint(x: B, y: nb + p.f + p.rt), CGPoint(x: B + p.rt - k * p.rt, y: nb + p.f),
                         CGPoint(x: B, y: nb + p.f + p.rt - k * p.rt)))
        }
        left.append((CGPoint(x: B, y: H - r), nil, nil))
        left.append((CGPoint(x: B + r, y: H), CGPoint(x: B, y: H - r + k * r), CGPoint(x: B + r - k * r, y: H)))

        func mirror(_ point: CGPoint) -> CGPoint { CGPoint(x: 2 * cx - point.x, y: point.y) }

        var path = Path()
        let start = CGPoint(x: L - p.s, y: top - 1)
        path.move(to: start)
        for (point, c1, c2) in left {
            if let c1, let c2 { path.addCurve(to: point, control1: c1, control2: c2) } else { path.addLine(to: point) }
        }
        // Right half, bottom to top: walk the left segments backwards, mirrored.
        path.addLine(to: mirror(left.last?.0 ?? start))
        for index in stride(from: left.count - 1, through: 0, by: -1) {
            let (_, c1, c2) = left[index]
            let target = index == 0 ? start : left[index - 1].0
            if let c1, let c2 {
                path.addCurve(to: mirror(target), control1: mirror(c2), control2: mirror(c1))
            } else {
                path.addLine(to: mirror(target))
            }
        }
        path.closeSubpath()
        return path
    }

    /// A rounded rect with convex top corners `topR` and bottom corners `r` (capsule, detached cards).
    private static func detachedPath(_ p: ShapeSpec, cx: CGFloat, top: CGFloat) -> Path {
        let k: CGFloat = 0.5523
        let L = cx - p.bodyW / 2, R = cx + p.bodyW / 2, B = top + p.height
        let tr = max(0, min(p.topR, p.height / 2, p.bodyW / 2))
        let br = max(0, min(p.r, p.height / 2, p.bodyW / 2))
        var path = Path()
        path.move(to: CGPoint(x: L + tr, y: top))
        path.addLine(to: CGPoint(x: R - tr, y: top))
        path.addCurve(to: CGPoint(x: R, y: top + tr), control1: CGPoint(x: R - tr + k * tr, y: top),
                      control2: CGPoint(x: R, y: top + tr - k * tr))
        path.addLine(to: CGPoint(x: R, y: B - br))
        path.addCurve(to: CGPoint(x: R - br, y: B), control1: CGPoint(x: R, y: B - br + k * br),
                      control2: CGPoint(x: R - br + k * br, y: B))
        path.addLine(to: CGPoint(x: L + br, y: B))
        path.addCurve(to: CGPoint(x: L, y: B - br), control1: CGPoint(x: L + br - k * br, y: B),
                      control2: CGPoint(x: L, y: B - br + k * br))
        path.addLine(to: CGPoint(x: L, y: top + tr))
        path.addCurve(to: CGPoint(x: L + tr, y: top), control1: CGPoint(x: L, y: top + tr - k * tr),
                      control2: CGPoint(x: L + tr - k * tr, y: top))
        path.closeSubpath()
        return path
    }
}
