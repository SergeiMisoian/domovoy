import AppKit

// Artwork and motion values from the supplied venom-island prototype. Measurements are in points.
extension Tokens {
    enum Venom {
        static let faceWidth: CGFloat = 28
        static let faceHeight: CGFloat = 30
        static let mouthY: CGFloat = 22.2
        static let capsuleScale: CGFloat = 0.8
        static let blendRate: CGFloat = 0.065
        static let blendDuration = 4 * blendRate
        static let workFloor: CGFloat = 0.45
        static let workIn: CGFloat = 0.18
        static let questionGrow: CGFloat = 0.42
        static let questionSettle: CGFloat = 1.6
        static let questionPeriod: CGFloat = 4
        static let questionReminder: CGFloat = 0.6
        static let failurePeriod: CGFloat = 7
        static let failureReminder: CGFloat = 0.28
        static let questionCue: CGFloat = 0.72
        static let failureCue: CGFloat = 0.56
        static let celebration: CGFloat = 1.1
        static let checkDelay: CGFloat = 0.5
        static let glintStart: CGFloat = 0.22
        static let glintDuration: CGFloat = 0.38
        static let glintOvershoot: CGFloat = 12
        static let glintRadius: CGFloat = 18
        static let glintOpacity = 0.85
        static let swallow: CGFloat = 0.34
        static let reach: CGFloat = 0.13
        static let elementDwell: TimeInterval = 0.085
        static let fadeIn: CGFloat = 0.12
        static let fadeOut: CGFloat = 0.18
        static let ring: CGFloat = 0.28
        static let flash: CGFloat = 0.3
        static let eye = RGBA.white(1)
        static let tooth = RGBA(hex: 0xF6F2E4)
        static let rim = RGBA(hex: 0x7C93C9)
        static let gloss = RGBA(hex: 0xDCE7FF)
        static let gleam = RGBA(hex: 0x9DB3E8)
        static let gum = RGBA(hex: 0x7B1424)
        static let maw = [RGBA(hex: 0x4A0A14), RGBA(hex: 0x17030A)]
        static let question = RGBA(hex: 0xFFF700)
        static let questionShade = RGBA(hex: 0xC58200)
        static let questionLight = RGBA(hex: 0xFFFDB5)
        static let failed = RGBA(hex: 0xFF574D)
        static let failureShade = RGBA(hex: 0xBE202C)
        static let failureLight = RGBA(hex: 0xFFB79E)
        static let failureInk = RGBA(hex: 0x2B050B)
        static let done = RGBA(hex: 0x00FF5D)
        static let doneShade = RGBA(hex: 0x009746)
        static let doneLight = RGBA(hex: 0xCCFFDA)
        static let tongue = [RGBA(hex: 0x560915), RGBA(hex: 0x8A1226), RGBA(hex: 0xA2172F), RGBA(hex: 0xBE2643)]
        static let stops: [CGFloat] = [0, 0.12, 0.75, 1]
        static let edge = RGBA(hex: 0x2E040C, alpha: 0.92)
        static let band = RGBA(hex: 0xD83858, alpha: 0.85)
        static let shine = RGBA(hex: 0xFFE2E8, alpha: 0.94)
        static let groove = RGBA(hex: 0x3A0510, alpha: 0.5)
        static let blocked = RGBA(hex: 0xFF8A80)
    }
}

extension Tokens.RGBA {
    var cg: CGColor { nsColor.cgColor }
}

/// Paths in the supplied 28 × 30 drawing coordinate system, also used for the global drag.
enum VenomArt {
    typealias V = Tokens.Venom

    static func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    static func mix(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        point(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
    }

    static func quad(_ a: CGPoint, _ c: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
        mix(mix(a, c, t), mix(c, b, t), t)
    }

    static func cubic(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, _ t: CGFloat) -> CGPoint {
        mix(quad(a, b, c, t), quad(b, c, d, t), t)
    }

    static func smooth(_ value: CGFloat, _ from: CGFloat = 0, _ to: CGFloat = 1) -> CGFloat {
        let t = max(0, min(1, (value - from) / (to - from)))
        return t * t * (3 - 2 * t)
    }

    static func bump(_ t: CGFloat, _ rise: CGFloat, _ peak: CGFloat, _ end: CGFloat, hold: CGFloat? = nil) -> CGFloat {
        smooth(t, rise, peak) * (1 - smooth(t, hold ?? peak, end))
    }

    static func dot(_ p: CGPoint, _ radius: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius), transform: nil)
    }

    static func gradient(_ ctx: CGContext, _ colors: [Tokens.RGBA], _ stops: [CGFloat],
                         _ a: CGPoint, _ b: CGPoint) {
        guard let paint = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                     colors: colors.map(\.cg) as CFArray, locations: stops) else { return }
        ctx.drawLinearGradient(paint, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
}

/// Arc-length samples keep the tapered stroke and its highlights aligned even on a tightly curled tip.
struct VenomRibbon {
    struct Sample {
        let center: CGPoint
        let normal: CGVector
        let u: CGFloat
        let width: CGFloat
    }
    let samples: [Sample]

    init(_ points: [CGPoint], progress: CGFloat = 1, width: (CGFloat, CGFloat) -> CGFloat) {
        guard points.count > 1, progress > 0 else { samples = []; return }
        var path = points, distances: [CGFloat] = [0]
        for (a, b) in zip(points, points.dropFirst()) {
            distances.append((distances.last ?? 0) + hypot(b.x - a.x, b.y - a.y))
        }
        let length = max(0.0001, (distances.last ?? 0) * min(1, progress))
        if progress < 1, let i = distances.firstIndex(where: { $0 >= length }), i > 0 {
            let t = (length - distances[i - 1]) / (distances[i] - distances[i - 1])
            path[i] = VenomArt.mix(path[i - 1], path[i], t)
            path.removeSubrange((i + 1)...)
            distances[i] = length
        }
        samples = path.indices.map { i in
            let a = path[max(0, i - 1)], b = path[min(path.count - 1, i + 1)]
            let d = max(0.0001, hypot(b.x - a.x, b.y - a.y))
            let normal = CGVector(dx: (a.y - b.y) / d, dy: (b.x - a.x) / d)
            let u = distances[i] / length
            return Sample(center: path[i], normal: normal, u: u, width: width(u, length))
        }
    }

    func path(_ fraction: CGFloat = 1, shift: CGFloat = 0, range: ClosedRange<CGFloat>? = nil,
              power: CGFloat = 1, flipped: Bool = false) -> CGPath {
        let result = CGMutablePath()
        var back: [CGPoint] = []
        var first: (CGPoint, CGFloat, CGFloat)?
        var last: (CGPoint, CGFloat, CGFloat)?
        for p in samples {
            var w = p.width
            if let range {
                guard range.contains(p.u) else { continue }
                let t = (p.u - range.lowerBound) / (range.upperBound - range.lowerBound)
                w *= pow(max(0, sin(.pi * t)), power)
            }
            let n = p.normal, light = -0.42 * n.dx + (flipped ? 0.91 : -0.91) * n.dy
            let dx = n.dx * light * shift * w, dy = n.dy * light * shift * w
            let center = CGPoint(x: p.center.x + dx, y: p.center.y + dy)
            let h = max(0.01, w * fraction / 2)
            let front = CGPoint(x: center.x + n.dx * h, y: center.y + n.dy * h)
            let cap = (center, h, atan2(n.dy, n.dx))
            if first == nil {
                first = cap
                result.move(to: front)
            } else { result.addLine(to: front) }
            last = cap
            back.append(CGPoint(x: center.x - n.dx * h, y: center.y - n.dy * h))
        }
        guard let (a, r, start) = first, let (b, s, end) = last, back.count > 1 else { return CGMutablePath() }
        result.addArc(center: b, radius: s, startAngle: end, endAngle: end - .pi, clockwise: true)
        for p in back.dropLast().reversed() { result.addLine(to: p) }
        result.addArc(center: a, radius: r, startAngle: start + .pi, endAngle: start, clockwise: true)
        result.closeSubpath()
        return result
    }
}
