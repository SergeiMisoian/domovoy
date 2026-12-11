import SwiftUI

// The key cheat sheet on «?» (§4.7, §5.3; WP-6). Built only from §8 copy: the footer hint segments plus the labels
// of the buttons the keys press. Rows whose label has no §8 key yet (j / k, h / l, ↩, ⌘Z, ⌘. ⌘., Esc) appear as soon as
// the optional keys `keys.move`, `keys.expand`, `keys.open`, `keys.undo`, `keys.stop`, `keys.back` exist in the
// string table (copy request in the WP-6 report) — no invented visible text.

struct CheatSheet: View {
    let text: DeckText

    struct Entry: Hashable {
        var keys: [String]
        var label: String
    }

    static func entries(_ text: DeckText) -> [Entry] {
        var out = HintLine.parse(text.t("hint.footer")).map { Entry(keys: $0.keys, label: $0.label) }
        // The last footer segment is «? клавиши» — it opened this sheet; keep it last.
        let help = out.popLast()
        out.append(Entry(keys: ["⇧Y"], label: text.t("btn.session")))
        out.append(Entry(keys: ["⇧N"], label: text.t("btn.denyReason")))
        out.append(Entry(keys: ["⇧E"], label: text.t("btn.archive")))
        out.append(Entry(keys: ["/"], label: text.t("search.placeholder")))
        out.append(Entry(keys: ["⇥"], label: Lane.allCases.map { text.t($0.key) }.joined(separator: " → ")))
        let optional: [(String, [String])] = [
            ("keys.move", ["j", "k", "↑", "↓"]), ("keys.expand", ["l", "h", "→", "←"]), ("keys.open", ["↩"]),
            ("keys.undo", ["⌘Z"]), ("keys.stop", ["⌘.", "⌘."]), ("keys.back", ["esc"]),
        ]
        for (key, caps) in optional where text.has(key) {
            out.append(Entry(keys: caps, label: text.t(key)))
        }
        if let help { out.append(Entry(keys: help.keys, label: help.label)) }
        return out
    }

    static let rowHeight: CGFloat = 24
    static let titleHeight: CGFloat = 30

    static func height(_ text: DeckText) -> CGFloat {
        let rows = (entries(text).count + 1) / 2
        return titleHeight + CGFloat(rows) * rowHeight + 8
    }

    var body: some View {
        let entries = Self.entries(text)
        let half = (entries.count + 1) / 2
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: text.t("keys.title"))
                .font(Tokens.Typography.sectionHeader.font)
                .foregroundStyle(DeckColor.tertiary)
                .frame(height: Self.titleHeight, alignment: .bottomLeading)
                .padding(.bottom, 2)
            HStack(alignment: .top, spacing: 24) {
                column(Array(entries.prefix(half)))
                column(Array(entries.dropFirst(half)))
            }
        }
        .padding(.horizontal, Tokens.Space.panelInset)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: text.t("keys.title")))
    }

    private func column(_ items: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items, id: \.self) { entry in
                HStack(spacing: 8) {
                    HStack(spacing: 3) {
                        ForEach(Array(entry.keys.enumerated()), id: \.offset) { _, key in Keycap(label: key) }
                    }
                    .frame(width: 92, alignment: .leading)
                    Text(verbatim: entry.label)
                        .font(.system(size: 11.5))
                        .foregroundStyle(DeckColor.secondary)
                        .lineLimit(1)
                }
                .frame(height: Self.rowHeight)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
