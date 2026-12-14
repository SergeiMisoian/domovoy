import SwiftUI

/// A single row. The white shimmer is global, so a change of state does not reset adjacent workers.
struct ThreadLine: View {
    let strips: [ThreadStrip]
    let animate: Bool
    @Environment(\.displayScale) private var scale

    var body: some View {
        Group {
            if animate && strips.contains(where: { $0.status == .working }) {
                TimelineView(.periodic(from: .now, by: 0.125)) { tick in
                    line(opacity: Self.white(at: tick.date.timeIntervalSinceReferenceDate))
                }
            } else {
                line(opacity: 1)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    static func white(at seconds: TimeInterval) -> Double {
        let phase = seconds * 2 * .pi / Tokens.Pixel.workPeriod
        return 1 - (1 - Tokens.Pixel.workMinOpacity) * (1 - cos(phase)) / 2
    }

    private func line(opacity: Double) -> some View {
        Canvas { context, size in
            let layout = StripLayout(width: size.width, count: strips.count, scale: scale)
            for (index, strip) in strips.enumerated() {
                let color: Color
                switch strip.status {
                case .working: color = .white.opacity(opacity)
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
            }
        }
    }
}
