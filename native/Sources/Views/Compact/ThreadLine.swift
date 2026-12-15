import SwiftUI

/// One shared silver-to-white pulse keeps adjacent workers in sync across state changes.
struct ThreadLine: View {
    let strips: [ThreadStrip]
    let animate: Bool
    var glint: CGFloat?
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if animate && strips.contains(where: { $0.status == .working }) {
                TimelineView(.periodic(from: .now, by: 0.125)) { tick in
                    line(workColor: Self.working(at: tick.date.timeIntervalSinceReferenceDate).color)
                }
            } else {
                line(workColor: Tokens.Pixel.workSilver.color)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    static func working(at seconds: TimeInterval) -> Tokens.RGBA {
        let phase = seconds * 2 * .pi / Tokens.Pixel.workPeriod
        return Tokens.RGBA.white((1 - cos(phase)) / 2).over(Tokens.Pixel.workSilver)
    }

    private func line(workColor: Color) -> some View {
        Canvas { context, size in
            let layout = StripLayout(width: size.width, count: strips.count, scale: scale)
            for (index, strip) in strips.enumerated() {
                let color: Color
                switch strip.status {
                case .working: color = workColor
                case .request: color = Tokens.Pixel.question
                case .failed: color = Tokens.Pixel.failed
                case .done: color = Tokens.Pixel.done
                }
                let span = layout.range(index)
                // Snap to device pixels while a gap and a stroke can both fit. At subpixel densities
                // keep all IDs and their exact fractional coverage instead of dropping or grouping any.
                let dense = layout.pitch * scale < 2
                let x = dense ? span.lowerBound : (span.lowerBound * scale).rounded() / scale
                let end = dense ? span.upperBound : (span.upperBound * scale).rounded() / scale
                let rect = CGRect(x: x, y: 0, width: end - x, height: size.height)
                context.fill(Path(rect), with: .color(color))
                if let glint {
                    let pad = Tokens.Venom.glintOvershoot, radius = Tokens.Venom.glintRadius
                    let x = -pad + glint * (size.width + 2 * pad)
                    let gradient = Gradient(colors: [.clear, .white.opacity(Tokens.Venom.glintOpacity), .clear])
                    context.fill(Path(rect), with: .linearGradient(gradient, startPoint: CGPoint(x: x - radius, y: 0),
                                                                    endPoint: CGPoint(x: x + radius, y: 0)))
                }
            }
        }
    }
}
