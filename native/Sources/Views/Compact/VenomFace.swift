import CoreGraphics
import Foundation

/// The face and the drag use the same gaze and upper teeth, including during retraction.
enum VenomGesture: Equatable {
    case idle, pressed, aiming(CGVector), swallowing(Date)
}

struct VenomPose: Equatable {
    var left: CGFloat = 1, right: CGFloat = 1
    var raise: CGFloat = 0, anger: CGFloat = 0, happy: CGFloat = 0
    var jaw: CGFloat = 0, grin: CGFloat = 1, tilt: CGFloat = 0
    var dx: CGFloat = 0, dy: CGFloat = 0
    var lookX: CGFloat = 0, lookY: CGFloat = 0
    var tip: CGFloat = 0, gloss: CGFloat = 1, dim: CGFloat = 1
    var lick: CGFloat = 0, flick: CGFloat = 0

    static func aiming(_ v: CGVector) -> Self {
        var pose = Self(left: 1.14, right: 1.14, jaw: 1)
        let length = hypot(v.dx, v.dy)
        if length > 6 {
            pose.lookX = v.dx / length
            pose.lookY = max(0, -v.dy / length) * 0.8
            pose.tilt = min(0.08, max(-0.08, v.dx / 900))
        }
        return pose
    }
}

extension VenomArt {
    static func face(in ctx: CGContext, pose p: VenomPose, contrast: Bool) {
        ctx.saveGState()
        ctx.setAlpha(p.dim)
        ctx.setLineCap(.round)
        ctx.translateBy(x: 14 + p.dx, y: 16 + p.dy)
        ctx.rotate(by: p.tilt)
        ctx.translateBy(x: -14, y: -16)
        if !contrast { gloss(ctx, p) }
        ctx.saveGState()
        ctx.translateBy(x: p.lookX * 0.7, y: p.lookY * 0.5)
        ctx.setFillColor(V.eye.cg)
        if !contrast { ctx.setShadow(offset: .zero, blur: 1.4, color: V.gloss.opacity(0.5).cg) }
        ctx.addPath(eye(p, openness: p.left, raise: 0))
        ctx.fillPath()
        ctx.translateBy(x: 28, y: 0)
        ctx.scaleBy(x: -1, y: 1)
        ctx.addPath(eye(p, openness: p.right, raise: p.raise))
        ctx.fillPath()
        ctx.restoreGState()
        mouth(ctx, p, contrast: contrast)
        ctx.restoreGState()
    }

    private static func gloss(_ ctx: CGContext, _ p: VenomPose) {
        ctx.saveGState()
        ctx.move(to: point(1, 13.4))
        ctx.addCurve(to: point(14, 1.5), control1: point(0.8, 6), control2: point(7, 1.5))
        ctx.addCurve(to: point(27, 13.4), control1: point(21, 1.5), control2: point(27.2, 6))
        ctx.setLineWidth(0.9)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        gradient(ctx, [V.rim.opacity(0), V.gleam.opacity(0.8 * p.gloss), V.rim.opacity(0.34 * p.gloss), V.rim.opacity(0)],
                 [0, 0.3, 0.65, 1], point(1, 13), point(27, 5))
        ctx.restoreGState()
        ctx.setStrokeColor(V.gloss.opacity(0.75 * p.gloss).cg)
        ctx.setLineWidth(0.8)
        ctx.move(to: point(7.6, 3.9))
        ctx.addQuadCurve(to: point(13.2, 2.6), control: point(10.2, 2.7))
        ctx.strokePath()
        let fade = 1 - smooth(p.jaw, 0.25, 0.6)
        ctx.setStrokeColor(V.rim.opacity(0.3 * fade * p.gloss).cg)
        ctx.setLineWidth(0.7)
        ctx.move(to: point(8.2, 26.6))
        ctx.addQuadCurve(to: point(19.8, 26.6), control: point(14, 29))
        ctx.strokePath()
    }

    private static func eye(_ p: VenomPose, openness: CGFloat, raise: CGFloat) -> CGPath {
        let a = point(1.7, 6.3 - 0.8 * raise)
        let b = point(12.6 + 0.2 * p.anger, 13.8 + 0.6 * p.anger - 0.2 * raise)
        let dx = b.x - a.x, dy = b.y - a.y, length = hypot(dx, dy)
        let nx = dy / length, ny = -dx / length
        let open = max(0.1, openness) * (1 + 0.16 * raise)
        var top = 3.5 * open * (1 - 0.5 * p.anger), bottom = 2.5 * open * (1 - 1.7 * p.happy)
        let pad = max(0, (1.15 - top - bottom) / 2)
        top += pad
        bottom += pad
        func at(_ t: CGFloat, _ h: CGFloat) -> CGPoint { point(a.x + dx * t + nx * h, a.y + dy * t + ny * h) }
        let path = CGMutablePath()
        path.move(to: a)
        path.addCurve(to: b, control1: at(0.16, top * 1.2), control2: at(0.72, top * 0.95))
        for i in 1..<10 {
            let v = cubic(b, at(0.74, -bottom * 0.7), at(0.3, -bottom * 1.5), a, CGFloat(i) / 10)
            let jag: CGFloat = openness > 0.6 && (i == 4 || i == 7) ? 0.8 * open : 0
            path.addLine(to: point(v.x + nx * jag, v.y + ny * jag))
        }
        path.closeSubpath()
        return path
    }

    struct Mouth {
        let left: CGPoint, right: CGPoint, upper: CGPoint, lower: CGPoint
        let grin: CGFloat
        init(_ p: VenomPose) {
            grin = max(0, min(1.25, p.grin))
            let half = 8.2 + 1.1 * grin, y = 19 - 1.6 * grin
            left = CGPoint(x: 14 - half, y: y)
            right = CGPoint(x: 14 + half, y: y)
            upper = CGPoint(x: 14, y: 22.6 + 1.2 * grin)
            lower = CGPoint(x: 14, y: upper.y + min(1.2, max(0, p.jaw)) * 12.4)
        }

        func teeth(top: Bool) -> CGPath {
            let lengths: [CGFloat] = top ? [2.1, 3, 2.5, 3.4, 2.5, 3, 2.1] : [2.3, 2.9, 2.6, 2.6, 2.9, 2.3]
            let c = top ? upper : lower
            let path = CGMutablePath()
            for (i, length) in lengths.enumerated() {
                let t = (top ? 0.11 : 0.175) + CGFloat(i) * 0.13
                let mid = quad(left, c, right, t)
                let a = mix(left, c, t), b = mix(c, right, t)
                let factor = (top ? 1 : -1) * length * min(1, grin) / hypot(b.x - a.x, b.y - a.y)
                path.move(to: quad(left, c, right, t - 0.065))
                path.addLine(to: point(mid.x - (b.y - a.y) * factor, mid.y + (b.x - a.x) * factor))
                path.addLine(to: quad(left, c, right, t + 0.065))
                path.closeSubpath()
            }
            return path
        }
    }

    private static func mouth(_ ctx: CGContext, _ p: VenomPose, contrast: Bool) {
        let m = Mouth(p)
        if m.grin < 0.3 {
            ctx.move(to: point(m.left.x + 1.5, m.left.y + 0.6))
            ctx.addQuadCurve(to: point(m.right.x - 1.5, m.right.y + 0.6), control: point(14, m.upper.y - 1.2))
            ctx.setStrokeColor(V.rim.opacity(contrast ? 1 : 0.5).cg)
            ctx.setLineWidth(0.8)
            ctx.strokePath()
            return
        }
        if m.lower.y - m.upper.y > 0.4 {
            let jaw = CGMutablePath()
            jaw.move(to: m.left)
            jaw.addQuadCurve(to: m.right, control: m.upper)
            jaw.addQuadCurve(to: m.left, control: m.lower)
            ctx.saveGState()
            ctx.addPath(jaw)
            ctx.clip()
            gradient(ctx, V.maw, [0, 1], point(0, 18), point(0, 28))
            ctx.restoreGState()
            ctx.setStrokeColor(V.gum.cg)
            ctx.setLineWidth(0.6)
            ctx.addPath(jaw)
            ctx.strokePath()
        }
        ctx.setFillColor(V.tooth.cg)
        ctx.addPath(m.teeth(top: false))
        ctx.fillPath()
        let root = point(14, (m.left.y + m.upper.y) / 2 + 1.4)
        if p.tip > 0.02 {
            let y = root.y - 0.6 + 5.4 * p.tip
            ctx.saveGState()
            ctx.translateBy(x: 17.4, y: root.y - 0.8)
            ctx.rotate(by: -0.16)
            ctx.translateBy(x: -17.4, y: 0.8 - root.y)
            ctx.setFillColor(V.tongue[2].cg)
            ctx.move(to: point(15.2, root.y - 0.8))
            ctx.addArc(center: point(17.3, y - 2.1), radius: 2.1, startAngle: .pi, endAngle: 0, clockwise: true)
            ctx.addLine(to: point(19.4, root.y - 0.8))
            ctx.fillPath()
            ctx.setStrokeColor(V.groove.cg)
            ctx.setLineWidth(0.5)
            ctx.move(to: point(17.3, root.y))
            ctx.addLine(to: point(17.3, y - 1.4))
            ctx.strokePath()
            if !contrast {
                ctx.setFillColor(V.shine.cg)
                ctx.fillEllipse(in: CGRect(x: 15.7, y: y - 3.6, width: 1, height: 2))
            }
            ctx.restoreGState()
        }
        if p.lick > 0 && p.lick < 1 {
            let q = p.lick
            let reach: CGFloat = q < 0.18 ? 1 - pow(1 - q / 0.18, 3) : 1 - smooth(q, 0.82, 1)
            let lip = quad(m.left, m.upper, m.right, 0.18 + 0.7 * smooth(q, 0.12, 0.82))
            let tip = mix(root, point(lip.x, lip.y - 2.4), reach)
            let c = point(root.x + 0.65 * (tip.x - root.x), root.y + 4.6 * reach)
            tinyTongue(ctx, from: root, control: c, to: tip, width: 3.6, contrast: contrast)
        } else if p.flick > 0.01 {
            let f = p.flick
            let tip = point(root.x + 8.2 * f, root.y + f * (2.6 - 1.4 * f))
            let c = point(root.x + 3.2 * f, root.y + 4.2 * f)
            tinyTongue(ctx, from: root, control: c, to: tip, width: 3.3, contrast: contrast)
        }
        ctx.setFillColor(V.tooth.cg)
        ctx.addPath(m.teeth(top: true))
        ctx.fillPath()
    }

    private static func tinyTongue(_ ctx: CGContext, from a: CGPoint, control: CGPoint, to b: CGPoint,
                                   width: CGFloat, contrast: Bool) {
        let samples = (0...14).map { quad(a, control, b, CGFloat($0) / 14) }
        let ribbon = VenomRibbon(samples) { u, _ in width * (1 - 0.54 * pow(u, 0.8)) }
        ctx.saveGState()
        ctx.addPath(ribbon.path())
        ctx.clip()
        gradient(ctx, V.tongue, V.stops, a, b)
        ctx.restoreGState()
        ctx.addPath(ribbon.path())
        ctx.setLineWidth(0.7)
        ctx.setStrokeColor(V.edge.cg)
        ctx.strokePath()
        if !contrast {
            ctx.addPath(ribbon.path(0.5, shift: 0.2))
            ctx.setFillColor(V.band.cg)
            ctx.fillPath()
            ctx.addPath(ribbon.path(0.17, shift: 0.29, range: 0.2...0.6))
            ctx.setFillColor(V.shine.cg)
            ctx.fillPath()
        }
    }
}
