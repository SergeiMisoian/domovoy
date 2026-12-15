import CoreGraphics
import Foundation

extension VenomArt {
    private static func curve(_ nodes: [CGPoint], steps: Int) -> [CGPoint] {
        var path = [nodes[0]]
        for i in stride(from: 0, to: nodes.count - 1, by: 3) {
            for k in 1...steps {
                path.append(cubic(nodes[i], nodes[i + 1], nodes[i + 2], nodes[i + 3], CGFloat(k) / CGFloat(steps)))
            }
        }
        return path
    }

    private static let hook = curve([
        point(0.3, 4), point(0.3, 2.2), point(0.6, 0.9), point(2.2, -0.4),
        point(4, -1.8), point(5, -3.6), point(4.4, -5.7),
        point(3.8, -8.2), point(0.6, -9.2), point(-1.9, -8),
        point(-3.8, -7.1), point(-4.9, -5.4), point(-4.1, -3.8),
    ], steps: 12)
    private static let down = curve([point(-7.9, -0.3), point(-6.3, 1.1), point(-4.5, 3.5), point(-2.8, 5.3)], steps: 10)
    private static let up = curve([
        point(-2.8, 5.3), point(-0.3, 1.6), point(3.4, -3.3), point(7.7, -6.4),
        point(8.3, -6.9), point(8.9, -7), point(9, -6.3),
    ], steps: 14)

    static func sign(in ctx: CGContext, frame: VenomFrame, contrast: Bool) {
        ctx.saveGState()
        ctx.setLineCap(.round)
        switch frame.status {
        case .working: fangs(ctx, frame, contrast)
        case .request: question(ctx, frame, contrast)
        case .failed: burst(ctx, frame, contrast)
        case .done: check(ctx, frame, contrast)
        case nil: break
        }
        ctx.restoreGState()
    }

    private static func ink(_ ctx: CGContext, _ ribbon: VenomRibbon, contrast: Bool,
                            shade: Tokens.RGBA, color: Tokens.RGBA, light: Tokens.RGBA) {
        ctx.addPath(ribbon.path())
        ctx.setFillColor((contrast ? color : shade).cg)
        ctx.fillPath()
        guard !contrast else { return }
        ctx.addPath(ribbon.path(0.84, shift: 0.1))
        ctx.setFillColor(color.cg)
        ctx.fillPath()
        ctx.addPath(ribbon.path(0.2, shift: 0.26, range: 0.22...0.8))
        ctx.setFillColor(light.cg)
        ctx.fillPath()
    }

    private static func fangs(_ ctx: CGContext, _ frame: VenomFrame, _ contrast: Bool) {
        let silver = Tokens.Pixel.workSilver
        let enter = smooth(frame.elapsed ?? 1, 0, V.workIn)
        ctx.setAlpha(enter)
        ctx.setLineWidth(1.3)
        ctx.setStrokeColor(silver.opacity(0.6).cg)
        ctx.move(to: point(-7.9, -5.6))
        ctx.addQuadCurve(to: point(7.9, -5.6), control: point(0, -7.8))
        ctx.strokePath()
        for i in 0..<3 {
            let length: CGFloat = i == 1 ? 11.4 : 9.2
            ctx.saveGState()
            ctx.translateBy(x: CGFloat(i - 1) * 5.3, y: i == 1 ? -6.3 : -5.4)
            ctx.rotate(by: 0.14 * CGFloat(1 - i))
            ctx.setAlpha(enter * frame.wave(i))
            ctx.setFillColor(silver.cg)
            ctx.move(to: point(-2.2, 0))
            ctx.addQuadCurve(to: point(0, length), control: point(-1.5, 0.58 * length))
            ctx.addQuadCurve(to: point(2.2, 0), control: point(1.5, 0.58 * length))
            ctx.fillPath()
            if !contrast {
                ctx.setFillColor(V.eye.opacity(0.75).cg)
                ctx.move(to: point(-1.5, 0.5))
                ctx.addQuadCurve(to: point(-0.3, length * 0.78), control: point(-1.1, length * 0.5))
                ctx.addQuadCurve(to: point(-0.6, 0.5), control: point(-0.7, length * 0.4))
                ctx.fillPath()
            }
            ctx.restoreGState()
        }
    }

    private static func question(_ ctx: CGContext, _ frame: VenomFrame, _ contrast: Bool) {
        let grow = smooth(frame.elapsed ?? 1, 0, V.questionGrow)
        let size = smooth(grow, 0, 0.3)
        ctx.addPath(dot(point(0.3, 7.6), 1.85 * size))
        ctx.setFillColor((contrast ? V.question : V.questionShade).cg)
        ctx.fillPath()
        ctx.addPath(dot(point(0.15, 7.45), 1.55 * size))
        ctx.setFillColor(V.question.cg)
        ctx.fillPath()
        guard grow > 0.08 else { return }
        let base = hook[0], sway = frame.sway
        let bent = hook.enumerated().map { index, p -> CGPoint in
            let angle = sway * pow(CGFloat(index) / CGFloat(hook.count - 1), 1.6)
            let dx = p.x - base.x, dy = p.y - base.y
            return point(base.x + dx * cos(angle) - dy * sin(angle), base.y + dx * sin(angle) + dy * cos(angle))
        }
        let ribbon = VenomRibbon(bent, progress: grow) { u, _ in
            u < 0.5 ? 3.3 + 0.4 * u : 3.5 - 2.25 * smooth(u, 0.5, 1)
        }
        ink(ctx, ribbon, contrast: contrast, shade: V.questionShade, color: V.question, light: V.questionLight)
    }

    private static func burst(_ ctx: CGContext, _ frame: VenomFrame, _ contrast: Bool) {
        let shake: [CGFloat] = [0, -2, 2, 0, -1, 1, 0]
        let elapsed = frame.elapsed ?? 1
        ctx.translateBy(x: shake[min(6, Int(elapsed / Tokens.Pixel.shakeStep))], y: 0)
        let x = min(1, elapsed / 0.16) - 1
        let k = (1 + 0.4 * x * x * (2.9 * x + 1.9)) * (1 + 0.1 * frame.pulse)
        let radii: [CGFloat] = [9.2, 7.6, 8.4, 7.4, 8.8, 7.5, 8.5, 7.7]
        let star = CGMutablePath()
        star.move(to: point(0, -radii[0] * k))
        for i in 1...8 {
            let a = CGFloat(i - 2) * .pi / 4, b = a - .pi / 8, r = radii[i % 8] * k
            star.addQuadCurve(to: point(cos(a) * r, sin(a) * r), control: point(cos(b) * 4.472, sin(b) * 4.472))
        }
        ctx.setFillColor((contrast ? V.failed : V.failureShade).cg)
        ctx.addPath(star)
        ctx.fillPath()
        if !contrast {
            ctx.saveGState()
            ctx.addPath(star)
            ctx.clip()
            ctx.translateBy(x: -0.55, y: -0.65)
            ctx.setFillColor(V.failed.cg)
            ctx.addPath(star)
            ctx.fillPath()
            ctx.setStrokeColor(V.failureLight.cg)
            ctx.setLineWidth(0.8)
            ctx.addArc(center: point(0.55, 0.65), radius: 4.3, startAngle: 1.08 * .pi, endAngle: 1.42 * .pi, clockwise: false)
            ctx.strokePath()
            ctx.restoreGState()
        }
        ctx.setFillColor(V.failureInk.cg)
        ctx.move(to: point(-1.5, -4.2))
        ctx.addQuadCurve(to: point(1.5, -4.2), control: point(0, -5.5))
        ctx.addQuadCurve(to: point(0.7, 1.7), control: point(1.2, -0.6))
        ctx.addQuadCurve(to: point(-0.7, 1.7), control: point(0, 2.2))
        ctx.addQuadCurve(to: point(-1.5, -4.2), control: point(-1.2, -0.6))
        ctx.fillPath()
        ctx.addPath(dot(point(0, 4.3), 1.4))
        ctx.fillPath()
    }

    private static func check(_ ctx: CGContext, _ frame: VenomFrame, _ contrast: Bool) {
        let t = frame.checkTime, draw = frame.checkProgress
        let scale = 1 + 0.14 * bump(t, 0.3, 0.42, 0.7)
        ctx.scaleBy(x: scale, y: scale)
        let color = contrast ? V.done : V.eye.opacity(0.6 * bump(t, 0.3, 0.4, 0.62)).over(V.done)
        let a = VenomRibbon(down, progress: draw / 0.3) { u, _ in 2.8 + 1.6 * u }
        let b = VenomRibbon(up, progress: (draw - 0.3) / 0.7) { u, _ in 4.6 - 3.1 * pow(u, 0.9) }
        for leg in [a, b] where !leg.samples.isEmpty {
            ink(ctx, leg, contrast: contrast, shade: V.doneShade, color: color, light: V.doneLight)
        }
        let q = (t - 0.33) / 0.32
        if !contrast && q > 0 && q < 1 {
            ctx.setFillColor(V.doneLight.opacity(1 - q).cg)
            let drops: [(CGFloat, CGFloat, CGFloat)] = [(0.9, -0.45, 1), (0.3, -0.95, 0.85), (1, 0.25, 0.7)]
            for (dx, dy, r) in drops {
                let d = 1.6 + 3.4 * q
                ctx.addPath(dot(point(8.2 + dx * d, -6.6 + dy * d), r * (1 - 0.6 * q)))
                ctx.fillPath()
            }
        }
    }
}
