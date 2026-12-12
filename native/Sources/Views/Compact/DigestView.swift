import SwiftUI

// D8 Сводка (SPEC §4.9): one summary after a lock / sleep ≥ 60 s or the end of Тишина — never a replay.

struct DigestView: View {
    let transientId: String

    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(Strings.self) private var strings
    @Environment(\.stageAccessibility) private var a11y

    var body: some View {
        let ink = CompactInk(increaseContrast: a11y.increaseContrast)
        if case .digest(let awayMs, let counts, _)? = presenter.transient(transientId)?.kind {
            VStack(alignment: .leading, spacing: 0) {
                // A digest the presenter folded from an overflowing queue has no absence (awayMs 0): counts only.
                if awayMs > 0 {
                    HStack(spacing: 0) {
                        DomovoyMark(mood: .looking, size: CompactMetric.gutter)
                            .frame(width: CompactMetric.gutter)
                        Text(Format.digestTitle(awayMs: awayMs, lang: strings.lang))
                            .compactStyle(Tokens.Typography.bandLabel)
                            .foregroundStyle(ink.secondary)
                            .lineLimit(1)
                            .padding(.leading, CompactMetric.gutterGap)
                        Spacer(minLength: 0)
                    }
                    .frame(height: CompactMetric.eyebrowHeight)
                }
                let totals = HStack(spacing: CompactMetric.digestCountGap) {
                    if counts.needs > 0 {
                        count(Tokens.State.question, text: strings.t("digest.needs", ["n": counts.needs]), ink: ink)
                    }
                    if counts.done > 0 {
                        count(Tokens.State.done, text: strings.t("digest.done", ["n": counts.done]), ink: ink)
                    }
                    if counts.failed > 0 {
                        count(Tokens.State.failed, text: strings.t("digest.failed", ["n": counts.failed]), ink: ink)
                    }
                }
                let shortcut = Text(CompactCopy.withChord(strings.t("digest.cta"), hotkey: store.settings.hotkey))
                    .compactStyle(Tokens.Typography.meta)
                    .foregroundStyle(ink.tertiary)
                    .lineLimit(1)
                    .fixedSize()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        totals
                        Spacer(minLength: CompactMetric.columnGap)
                        shortcut
                    }
                    VStack(alignment: .leading, spacing: CompactMetric.captionGap) {
                        totals
                        shortcut
                    }
                }
                .frame(minHeight: Tokens.Geometry.toastExtraItemHeight)
                .padding(.top, awayMs > 0 ? CompactMetric.leadGap : 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { presenter.open(.panel(lane: .all, selection: nil), source: .click) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
        }
    }

    private func count(_ style: Tokens.StateStyle, text: String, ink: CompactInk) -> some View {
        HStack(spacing: 0) {
            CompactGlyph(symbol: style.symbol ?? "", size: CompactMetric.lineGlyph, color: style.color.color)
                .frame(width: CompactMetric.gutter)
            Text(text)
                .compactStyle(Tokens.Typography.memberTitle)
                .foregroundStyle(ink.primary)
                .lineLimit(1)
                .padding(.leading, CompactMetric.gutterGap)
        }
        .fixedSize()
    }
}
