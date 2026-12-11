import SwiftUI

// The family ladder (§6.6, WP-6): one 3 pt segment per child, 1 pt apart, in a 10 pt box (+3 pt above for the needs
// notch), at most 24 segments (96 pt). Coded by shape AND colour: done = mint full height; live = white 62 % lower
// half; queued / idle = white 20 % 2 pt stub; needs = amber full height + a 2 pt notch above; failed = coral full
// height with a diagonal hatch. Sorted done → live → queued → needs → failed. More than 24 children → five
// proportional groups in the same order (from the roll-up counts).

struct LadderView: View {
    let ladder: [LadderSeg]
    let rollup: Rollup?

    @Environment(\.stageAccessibility) private var accessibility

    private struct Piece {
        var seg: LadderSeg
        var x: CGFloat
        var width: CGFloat
    }

    static let boxHeight: CGFloat = Tokens.Ladder.height + Tokens.Ladder.needsNotch + 1

    var body: some View {
        let pieces = layout()
        let width = (pieces.last.map { $0.x + $0.width }) ?? 0
        let outline = accessibility.increaseContrast
        Canvas { context, _ in
            for piece in pieces { Self.draw(piece, in: &context, outline: outline) }
        }
        .frame(width: max(1, width), height: Self.boxHeight)
        .accessibilityHidden(true)
    }

    private func layout() -> [Piece] {
        let L = Tokens.Ladder.self
        if let rollup, rollup.total > L.maxSegments {
            // Five proportional groups within 96 pt.
            let counts: [(LadderSeg, Int)] = [(.done, rollup.done), (.live, rollup.live), (.queued, rollup.queued),
                                              (.needs, rollup.needs), (.failed, rollup.failed)].filter { $0.1 > 0 }
            let gaps = CGFloat(max(0, counts.count - 1)) * L.gap
            let usable = L.maxWidth - gaps
            let total = CGFloat(counts.reduce(0) { $0 + $1.1 })
            var x: CGFloat = 0
            return counts.map { seg, n in
                let w = max(L.segmentWidth, (usable * CGFloat(n) / max(1, total)).rounded())
                defer { x += w + L.gap }
                return Piece(seg: seg, x: x, width: w)
            }
        }
        let rank = Dictionary(uniqueKeysWithValues: L.order.enumerated().map { ($1, $0) })
        let sorted = ladder.prefix(L.maxSegments).enumerated().sorted { a, b in
            (rank[a.element] ?? 2, a.offset) < (rank[b.element] ?? 2, b.offset)
        }.map(\.element)
        return sorted.enumerated().map { index, seg in
            Piece(seg: seg, x: CGFloat(index) * (L.segmentWidth + L.gap), width: L.segmentWidth)
        }
    }

    private static func draw(_ piece: Piece, in context: inout GraphicsContext, outline: Bool) {
        let L = Tokens.Ladder.self
        let top = L.needsNotch + 1
        let radius = L.ladderRadius
        func rect(_ y: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: piece.x, y: y, width: piece.width, height: h) }
        var body: CGRect
        let colour: Color
        switch piece.seg {
        case .done:
            body = rect(top, L.height)
            colour = Tokens.Palette.mint.color
        case .live:
            body = rect(top + L.height - L.liveHeight, L.liveHeight)
            colour = Tokens.Palette.work.color
        case .needs:
            body = rect(top, L.height)
            colour = Tokens.Palette.amber.color
            context.fill(Path(roundedRect: rect(0, L.needsNotch), cornerRadius: radius), with: .color(colour))
        case .failed:
            body = rect(top, L.height)
            colour = Tokens.Palette.coral.color
        case .queued, .unknown:
            body = rect(top + L.height - L.stubHeight, L.stubHeight)
            colour = L.queuedColor.color
        }
        let path = Path(roundedRect: body, cornerRadius: radius)
        context.fill(path, with: .color(colour))
        if piece.seg == .failed {
            // Diagonal hatch: dark 1.1 pt strokes every 3 pt at 45°, clipped to the segment.
            var hatch = Path()
            var x = body.minX - body.height
            while x < body.maxX {
                hatch.move(to: CGPoint(x: x, y: body.maxY))
                hatch.addLine(to: CGPoint(x: x + body.height, y: body.minY))
                x += 3
            }
            var clipped = context
            clipped.clip(to: path)
            clipped.stroke(hatch, with: .color(Color.black.opacity(0.55)), lineWidth: 1.1)
        }
        if outline {
            body = body.insetBy(dx: 0.5, dy: 0.5)
            context.stroke(Path(roundedRect: body, cornerRadius: radius), with: .color(Tokens.RGBA.white(0.5).color), lineWidth: 1)
        }
    }
}

private extension Tokens.Ladder {
    static var ladderRadius: CGFloat { Tokens.Radius.ladderSegment }
}
