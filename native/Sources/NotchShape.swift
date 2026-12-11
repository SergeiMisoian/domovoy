import SwiftUI

/// The notch-merging body.
///
/// `.attached` (notched displays): the top edge sits on the bezel and flares outward into the menu bar through
/// two concave fillets of radius `topRadius` (the "shoulders"), the sides drop straight down, and the bottom
/// corners are convex with `bottomRadius`. Total drawn width = `bodyWidth + 2 * topRadius`.
///
/// `.floating` (displays without a notch): a detached rounded rectangle (a capsule when
/// `bottomRadius >= bodyHeight / 2`).
///
/// The body is centred horizontally and pinned to the top of the proposed rect, and every metric is
/// animatable, so the window can stay larger than the body while SwiftUI springs between presentations.
/// Pass `bodyWidth`/`bodyHeight` < 0 to fill the rect instead.
struct NotchShape: Shape {
    enum Style: Sendable, Equatable { case attached, floating }

    var bodyWidth: CGFloat
    var bodyHeight: CGFloat
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    var style: Style

    init(bodyWidth: CGFloat = -1, bodyHeight: CGFloat = -1, topRadius: CGFloat, bottomRadius: CGFloat,
         style: Style = .attached) {
        self.bodyWidth = bodyWidth
        self.bodyHeight = bodyHeight
        self.topRadius = topRadius
        self.bottomRadius = bottomRadius
        self.style = style
    }

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(bodyWidth, bodyHeight), AnimatablePair(topRadius, bottomRadius)) }
        set {
            bodyWidth = newValue.first.first
            bodyHeight = newValue.first.second
            topRadius = newValue.second.first
            bottomRadius = newValue.second.second
        }
    }

    /// Resolved body metrics inside `rect` (clamped so curves never overlap).
    func resolved(in rect: CGRect) -> (body: CGRect, top: CGFloat, bottom: CGFloat) {
        let shoulders = style == .attached ? max(0, topRadius) : 0
        let w = max(0, bodyWidth < 0 ? rect.width - 2 * shoulders : bodyWidth)
        let h = max(0, bodyHeight < 0 ? rect.height : bodyHeight)
        let body = CGRect(x: rect.midX - w / 2, y: rect.minY, width: w, height: h)
        let t = min(shoulders, h / 2)
        let b = style == .attached ? min(max(0, bottomRadius), w / 2, max(0, h - t)) : min(max(0, bottomRadius), w / 2, h / 2)
        return (body, t, b)
    }

    func path(in rect: CGRect) -> Path {
        let (body, t, b) = resolved(in: rect)
        guard body.width > 0, body.height > 0 else { return Path() }
        if style == .floating {
            return Path(roundedRect: body, cornerRadius: b, style: .continuous)
        }
        let l = body.minX, r = body.maxX, top = body.minY, bottom = body.maxY
        var p = Path()
        p.move(to: CGPoint(x: l - t, y: top))
        p.addLine(to: CGPoint(x: r + t, y: top))
        if t > 0 {
            p.addArc(tangent1End: CGPoint(x: r, y: top), tangent2End: CGPoint(x: r, y: top + t), radius: t)
        }
        p.addLine(to: CGPoint(x: r, y: bottom - b))
        if b > 0 {
            p.addArc(tangent1End: CGPoint(x: r, y: bottom), tangent2End: CGPoint(x: r - b, y: bottom), radius: b)
        }
        p.addLine(to: CGPoint(x: l + b, y: bottom))
        if b > 0 {
            p.addArc(tangent1End: CGPoint(x: l, y: bottom), tangent2End: CGPoint(x: l, y: bottom - b), radius: b)
        }
        p.addLine(to: CGPoint(x: l, y: top + t))
        if t > 0 {
            p.addArc(tangent1End: CGPoint(x: l, y: top), tangent2End: CGPoint(x: l - t, y: top), radius: t)
        }
        p.closeSubpath()
        return p
    }

    /// Hit test in the same (top-left origin) coordinate space as `path(in:)`.
    func contains(_ point: CGPoint, in rect: CGRect) -> Bool {
        path(in: rect).contains(point, eoFill: false)
    }

    /// Bounding box of everything drawn (body plus shoulders).
    func drawnBounds(in rect: CGRect) -> CGRect {
        let (body, t, _) = resolved(in: rect)
        return style == .attached ? body.insetBy(dx: -t, dy: 0) : body
    }
}
