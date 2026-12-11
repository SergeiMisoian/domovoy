import SwiftUI

// D8 Сводка (SPEC §4.9): one summary after a lock / sleep ≥ 60 s or the end of Тишина — never a replay.
// «Пока вас не было · 47 мин», chips `? 2 ждут` (amber) `✓ 3 готово` (mint) `▲ 1 сбой` (coral), «⌃⌥K — разобрать».
// A click opens the panel.

struct DigestView: View {
    let transientId: String

    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(Strings.self) private var strings
    @Environment(\.stageAccessibility) private var a11y

    var body: some View {
        let ink = CompactInk(increaseContrast: a11y.increaseContrast)
        if case .digest(let awayMs, let counts, _)? = presenter.transient(transientId)?.kind {
            VStack(alignment: .leading, spacing: 10) {
                // A digest the presenter folded from an overflowing queue has no absence (awayMs 0): chips only.
                if awayMs > 0 {
                    Text(Format.digestTitle(awayMs: awayMs, lang: strings.lang))
                        .compactStyle(Tokens.Typography.memberTitle)
                        .foregroundStyle(ink.primary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    if counts.needs > 0 {
                        chip(Tokens.State.question, text: strings.t("digest.needs", ["n": counts.needs]))
                    }
                    if counts.done > 0 {
                        chip(Tokens.State.done, text: strings.t("digest.done", ["n": counts.done]))
                    }
                    if counts.failed > 0 {
                        chip(Tokens.State.failed, text: strings.t("digest.failed", ["n": counts.failed]))
                    }
                    Spacer(minLength: 8)
                    Text(CompactCopy.withChord(strings.t("digest.cta"), hotkey: store.settings.hotkey))
                        .compactStyle(Tokens.Typography.meta)
                        .foregroundStyle(ink.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { presenter.open(.panel(lane: .all, selection: nil), source: .click) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
        }
    }

    private func chip(_ style: Tokens.StateStyle, text: String) -> some View {
        HStack(spacing: 5) {
            CompactGlyph(symbol: style.symbol ?? "", size: CompactMetric.smallGlyph, color: style.color.color)
            Text(text).compactStyle(Tokens.Typography.lanePill).foregroundStyle(Tokens.Palette.textPrimary.color)
                .lineLimit(1)
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .frame(height: Tokens.Space.alertActionRowHeight)
        .background(RoundedRectangle(cornerRadius: Tokens.Radius.chip, style: .continuous)
            .fill(Tokens.Palette.fillControl.color))
        .fixedSize()
    }
}
