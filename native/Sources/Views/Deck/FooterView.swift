import SwiftUI

// The panel footer (§4.7.4, §6.9; WP-6): line 1, at most two usage meters as % used with the reset
// («Codex · неделя ▬ 58 % · сброс 17 дек.»), bars 38 × 4 (white 62 % below 85, amber ≥ 85, coral ≥ 95); line 2,
// only when keyboard-opened, the key hints «y n да/нет · 1–9 вариант · …» with keycaps.

struct FooterView: View {
    let model: DeckModel
    let text: DeckText
    let hints: Bool

    /// The two highest windows, when meters are on and supplied (hidden when provider-usage-local is absent).
    static func meters(_ store: Store) -> [Meter] {
        guard store.settings.meters, let usage = store.snap.usage, !usage.isEmpty else { return [] }
        return Array(usage.sorted { $0.usedPercent > $1.usedPercent }.prefix(2))
    }

    /// Footer height for the layout: 4 + separator + meters 30 + hints 20 + 6, or the plain list tail.
    static func height(meters: Bool, hints: Bool) -> CGFloat {
        guard meters || hints else { return DeckMetrics.listTail }
        return DeckMetrics.footerLead + 1 + (meters ? Tokens.Geometry.footerHeight : 4)
            + (hints ? DeckMetrics.footerHints : 0) + DeckMetrics.footerTail
    }

    var body: some View {
        let meters = Self.meters(model.store)
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: DeckMetrics.footerLead)
            DeckSeparator()
            if meters.isEmpty {
                Color.clear.frame(height: 4)
            } else {
                HStack(spacing: 16) {
                    ForEach(Array(meters.enumerated()), id: \.offset) { index, meter in
                        MeterView(meter: meter, text: text, gauge: index == 0)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Tokens.Space.panelInset)
                .frame(height: Tokens.Geometry.footerHeight)
            }
            if let report = model.presenter.hotkeyReport, !report.ok {
                Text(verbatim: text.t(report.error == "reserved" ? "err.hotkeyReserved" : "err.hotkeyTaken", ["chord": report.chord]))
                    .foregroundStyle(DeckColor.coral)
                    .font(Tokens.Typography.meta.font)
                    .frame(height: DeckMetrics.footerHints)
                    .padding(.horizontal, Tokens.Space.panelInset)
            } else if hints {
                HintLine(text: text)
                    .padding(.horizontal, Tokens.Space.panelInset)
                    .frame(height: DeckMetrics.footerHints)
            }
            Color.clear.frame(height: DeckMetrics.footerTail)
        }
    }
}

/// «Codex · неделя ▬ 58 % · сброс 17 дек.» — `meter.line` with the bar before the percentage.
struct MeterView: View {
    let meter: Meter
    let text: DeckText
    let gauge: Bool

    var body: some View {
        let pieces = text.meterPieces(meter)
        let unit = pieces.after.hasPrefix(" %") ? " %" : (pieces.after.hasPrefix("%") ? "%" : "")
        let rest = String(pieces.after.dropFirst(unit.count))
        HStack(spacing: 6) {
            if gauge {
                Image(systemName: Tokens.State.limitSymbol)
                    .font(.system(size: 11))
                    .foregroundStyle(text.ink.tertiary)
            }
            Text(verbatim: pieces.before.trimmingCharacters(in: .whitespaces))
                .font(Tokens.Typography.meter.font)
                .foregroundStyle(text.ink.secondary)
                .lineLimit(1)
            bar
            Text(verbatim: pieces.percent + unit.replacingOccurrences(of: " ", with: Tokens.Typo.nbsp))
                .font(Tokens.Typography.meterDigits.font)
                .foregroundStyle(text.ink.secondary)
                .fixedSize()
            if !rest.isEmpty {
                Text(verbatim: rest.trimmingCharacters(in: .whitespaces))
                    .font(Tokens.Typography.meter.font)
                    .foregroundStyle(text.ink.tertiary)
                    .lineLimit(1)
                    .layoutPriority(-1)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var bar: some View {
        let size = Tokens.Size.meterBar
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: Tokens.Radius.meterBar).fill(Tokens.RGBA.white(0.13).color)
            RoundedRectangle(cornerRadius: Tokens.Radius.meterBar)
                .fill(Tokens.Meters.color(meter.usedPercent).color)
                .frame(width: size.width * CGFloat(max(0, min(100, meter.usedPercent))) / 100)
        }
        .frame(width: size.width, height: size.height)
    }
}

/// `hint.footer` as keycaps + labels: «y n да/нет · 1–9 вариант · r ответить · o в bb · e прочитано · ? клавиши».
struct HintLine: View {
    let text: DeckText

    /// Splits a hint segment into its keys and its label: the first token is a key, then single ASCII tokens.
    static func parse(_ footer: String) -> [(keys: [String], label: String)] {
        footer.components(separatedBy: " · ").compactMap { segment in
            let tokens = segment.split(separator: " ").map(String.init)
            guard let first = tokens.first else { return nil }
            var keys = [first]
            var index = 1
            while index < tokens.count - 1, tokens[index].count == 1, tokens[index].unicodeScalars.allSatisfy(\.isASCII) {
                keys.append(tokens[index])
                index += 1
            }
            return (keys, tokens.dropFirst(index).joined(separator: " "))
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(Self.parse(text.t("hint.footer")).enumerated()), id: \.offset) { _, item in
                HStack(spacing: 4) {
                    ForEach(item.keys, id: \.self) { Keycap(label: $0) }
                    Text(verbatim: item.label)
                        .font(.system(size: 10.5))
                        .foregroundStyle(text.ink.tertiary)
                        .lineLimit(1)
                }
                .fixedSize()
            }
            Spacer(minLength: 0)
        }
    }
}
