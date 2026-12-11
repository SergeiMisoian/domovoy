import SwiftUI

// Custom ring glyphs (§7.6, WP-6): the family ring of running families and the context gauge of a row.

/// The family ring (§6.3): a 17 pt arc of done/total at white 62 % over a 30 % track. No progress → a plain ring.
struct FamilyRing: View {
    let progress: Double?
    var size: CGFloat = Tokens.Geometry.familyRingSize
    var stroke: CGFloat = 2

    var body: some View {
        ZStack {
            if let progress {
                Circle().stroke(Tokens.Palette.ringTrack.color, lineWidth: stroke)
                Circle()
                    .trim(from: 0, to: max(0.001, min(1, progress)))
                    .stroke(Tokens.Palette.work.color, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            } else {
                Circle().stroke(Tokens.Palette.work.color, lineWidth: stroke)
            }
        }
        .padding(stroke / 2)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Context use ≥ 70 %: a 10 pt ring plus «71 %»; coral at ≥ 90 %.
struct ContextGauge: View {
    let percent: Double
    let text: String

    var body: some View {
        let coral = percent >= Tokens.Context.coralPercent
        HStack(spacing: 3) {
            ZStack {
                Circle().stroke(Tokens.Palette.ringTrack.color, lineWidth: 1.6)
                Circle()
                    .trim(from: 0, to: max(0.001, min(1, percent / 100)))
                    .stroke((coral ? Tokens.Palette.coral : Tokens.Palette.work).color,
                            style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(0.8)
            .frame(width: Tokens.Size.contextRing, height: Tokens.Size.contextRing)
            Text(verbatim: text)
                .font(Tokens.Typography.mono.font)
                .foregroundStyle(coral ? DeckColor.coral : DeckColor.secondary)
        }
        .fixedSize()
    }
}
