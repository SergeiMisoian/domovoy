import SwiftUI

/// The mark «Чёлка и глаза» (SPEC §1.3): a 14 × 6 pt fringe with a rounded, three-scalloped bottom edge and two eyes
/// 2 pt under it, in a 16 × 16 pt box. Monochrome — white 96 %, or 34 % dim; never a state colour. Static frames only.
/// Owned by WP-0 (design); used by the ears (L4), the panel band («Всё спокойно»), empty states and the voice HUD.
struct DomovoyMark: View {
    enum Mood: Hashable, Sendable {
        /// Eyes are 3 × 1 pt dashes: all calm, empty states.
        case dozing
        /// Eyes are 2.2 pt dots.
        case looking
        /// P2: the dots enlarge while listening.
        case listening
    }

    var mood: Mood = .dozing
    var dim = false
    /// Box size in pt (16 = the spec's size).
    var size: CGFloat = 16

    var body: some View {
        let color = (dim ? Tokens.Palette.dim : Tokens.Palette.textPrimary).color
        Canvas { context, canvasSize in
            let k = canvasSize.width / 16
            context.fill(Fringe().path(in: CGRect(x: 1 * k, y: 3 * k, width: 14 * k, height: 6.6 * k)), with: .color(color))
            let eyeY = 11.7 * k
            for x in [4.9 * k, 11.1 * k] {
                switch mood {
                case .dozing:
                    let rect = CGRect(x: x - 1.5 * k, y: eyeY - 0.5 * k, width: 3 * k, height: 1 * k)
                    context.fill(Path(roundedRect: rect, cornerRadius: 0.5 * k), with: .color(color))
                case .looking, .listening:
                    let r = (mood == .listening ? 1.6 : 1.1) * k
                    context.fill(Path(ellipseIn: CGRect(x: x - r, y: eyeY - r, width: 2 * r, height: 2 * r)), with: .color(color))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// Flat top with rounded corners; the bottom edge is three shallow scallops.
    private struct Fringe: Shape {
        func path(in rect: CGRect) -> Path {
            let w = rect.width, h = rect.height
            let x = rect.minX, y = rect.minY
            let corner = h * 0.15
            let edge = h * 0.6
            let dip = h - edge
            var p = Path()
            p.move(to: CGPoint(x: x + corner, y: y))
            p.addLine(to: CGPoint(x: x + w - corner, y: y))
            p.addQuadCurve(to: CGPoint(x: x + w, y: y + corner), control: CGPoint(x: x + w, y: y))
            p.addLine(to: CGPoint(x: x + w, y: y + edge))
            let third = w / 3
            for i in stride(from: 2, through: 0, by: -1) {
                let x0 = x + CGFloat(i) * third
                p.addQuadCurve(to: CGPoint(x: x0, y: y + edge), control: CGPoint(x: x0 + third / 2, y: y + edge + 2 * dip))
            }
            p.addLine(to: CGPoint(x: x, y: y + corner))
            p.addQuadCurve(to: CGPoint(x: x + corner, y: y), control: CGPoint(x: x, y: y))
            p.closeSubpath()
            return p
        }
    }
}
