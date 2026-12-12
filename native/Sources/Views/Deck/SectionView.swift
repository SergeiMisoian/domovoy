import SwiftUI

// Section headers, the «Спят» line, empty states and the shared row chrome of the panel (§4.7, §6.3; WP-6).

// MARK: - Row chrome

/// The same hover region controls both the row highlight and its inline actions.
private struct RowHoverKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var deckRowHovered: Bool {
        get { self[RowHoverKey.self] }
        set { self[RowHoverKey.self] = newValue }
    }
}

/// Height, insets, hover and selection fills, the new-row highlight, click / double-click.
struct RowChrome: ViewModifier {
    let height: CGFloat
    var selected = false
    var fresh = false
    var onTap: (() -> Void)?
    var onDoubleTap: (() -> Void)?

    @Environment(\.stageAccessibility) private var a11y
    @State private var hovered = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
        content
            .environment(\.deckRowHovered, hovered)
            .padding(.horizontal, DeckMetrics.rowInner)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
            .background(shape.fill(selected ? Tokens.Palette.fillControl.color
                : fresh ? Tokens.Palette.highlightRow.color : hovered ? Tokens.Palette.fillOption.color : Color.clear))
            .overlay {
                if selected && a11y.increaseContrast {
                    shape.strokeBorder(Tokens.Rim.highContrast.color, lineWidth: 1).allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .onHover { hovered = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
            .highPriorityGesture(TapGesture().modifiers(.command).onEnded { onDoubleTap?() })
            .gesture(
                TapGesture(count: 2).onEnded { onDoubleTap?() }
                    .exclusively(before: TapGesture(count: 1).onEnded { onTap?() })
            )
    }
}

extension View {
    func rowChrome(height: CGFloat, selected: Bool = false, fresh: Bool = false, onTap: (() -> Void)? = nil,
                   onDoubleTap: (() -> Void)? = nil) -> some View {
        modifier(RowChrome(height: height, selected: selected, fresh: fresh, onTap: onTap, onDoubleTap: onDoubleTap))
    }
}

// MARK: - Ages

/// An age label: SF Mono 11, tertiary, tabular. Running clocks tick at 1 Hz, the rest once a minute — only while
/// the row is on screen (§6.3, §7.7).
struct AgeLabel: View {
    enum Kind: Hashable {
        /// `m:ss` → «1 ч 12» since the turn started.
        case clock
        /// «ждёт 3 мин».
        case waiting
        /// «14 мин назад».
        case ago
        /// «3 мин».
        case minutes
    }

    let kind: Kind
    let since: Instant
    let text: DeckText

    var body: some View {
        if DeckEnv.isOffscreen {
            label(text)
        } else {
            TimelineView(.periodic(from: .now, by: kind == .clock ? Tokens.Timing.ageTick : 60)) { context in
                label(text.at(context.date))
            }
        }
    }

    private func label(_ text: DeckText) -> some View {
        Text(verbatim: value(text))
            .font(Tokens.Typography.age.font)
            .foregroundStyle(text.ink.tertiary)
            .lineLimit(1)
            .fixedSize()
    }

    private func value(_ text: DeckText) -> String {
        switch kind {
        case .clock: return text.clock(since: since)
        case .waiting: return text.waiting(since: since)
        case .ago: return text.ago(since: since)
        case .minutes: return text.minutes(since: since)
        }
    }
}

// MARK: - Section header

/// «Ждут вас 2» — 11 pt semibold, tertiary, sentence case. «Готово» carries «Отметить все».
struct SectionHeader: View {
    let section: DeckSection
    let count: Int
    let first: Bool
    let selected: Bool
    let model: DeckModel
    let text: DeckText

    @Environment(\.deckKeyHints) private var hints

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 6) {
            Text(verbatim: text.t("section.\(section.rawValue)"))
                .font(Tokens.Typography.sectionHeader.font)
                .foregroundStyle(text.ink.secondary)
            Text(verbatim: String(count))
                .font(Tokens.Typography.age.font)
            Spacer(minLength: 8)
            if section == .done {
                Button {
                    model.markRead(doneIds)
                } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: text.t("section.done.markAll"))
                            .font(.system(size: 11, weight: .medium))
                        if hints { Keycap(label: "e") }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(text.ink.tertiary)
        .padding(.horizontal, DeckMetrics.rowInner)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, minHeight: DeckMetrics.sectionHeader, maxHeight: DeckMetrics.sectionHeader,
               alignment: .bottomLeading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(selected ? Tokens.Palette.fillRow.color : Color.clear))
        .padding(.top, first ? 0 : DeckMetrics.sectionLead)
        .accessibilityAddTraits(.isHeader)
    }

    private var doneIds: [String] {
        model.store.families(in: .done).flatMap { [$0.id] + $0.members.map(\.id) }
    }
}

// MARK: - «Спят» line and hygiene

/// «Спят: 12 тредов · показать» on the left, «315 живых · 41 без движения 14+ дн» on the right (§4.7, §6.10).
struct IdleLine: View {
    let model: DeckModel
    let text: DeckText

    var body: some View {
        let store = model.store
        let line = text.t("section.idle.line", ["n": store.snap.counts.idle])
        let split = line.range(of: " · ", options: .backwards)
        HStack(spacing: 7) {
            Image(systemName: Tokens.State.idle.symbol ?? "circle")
                .font(.system(size: 11))
                .foregroundStyle(text.ink.tertiary)
            if let split {
                Text(styled(String(line[..<split.upperBound]), text.ink.secondary)
                    + styled(String(line[split.upperBound...]), text.ink.tertiary))
                    .font(.system(size: 11.5))
                    .lineLimit(1)
            } else {
                Text(verbatim: line).font(.system(size: 11.5)).foregroundStyle(text.ink.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(verbatim: text.t("hygiene.line", ["n": store.snap.hygiene.live, "m": store.snap.hygiene.stale,
                                                     "d": store.snap.hygiene.staleDays]))
                .font(.system(size: 11))
                .foregroundStyle(text.ink.tertiary)
                .lineLimit(1)
        }
        .rowChrome(height: DeckMetrics.idleLine, onTap: { model.idleOpen.toggle() })
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Empty states

struct EmptyRow: View {
    let key: String
    let text: DeckText

    var body: some View {
        HStack(spacing: 8) {
            DomovoyMark(mood: .dozing, dim: true, size: 14)
            Text(verbatim: text.t(key))
                .font(.system(size: 12))
                .foregroundStyle(text.ink.tertiary)
        }
        .rowChrome(height: Tokens.Size.rowHeight)
    }
}

/// Nothing needs you and nothing runs: the dozing mark and «Всё спокойно».
struct CalmRow: View {
    let text: DeckText

    var body: some View {
        HStack(spacing: 8) {
            DomovoyMark(mood: .dozing, dim: true, size: 16)
            Text(verbatim: text.t("band.calm"))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(text.ink.tertiary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Tokens.Size.rowHeight)
    }
}

/// Beyond 60 families: «Показать все в bb».
struct ShowAllRow: View {
    let model: DeckModel
    let text: DeckText

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: text.t("list.more"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(text.ink.secondary)
            Image(systemName: Tokens.Symbol.openInBb)
                .font(.system(size: 11))
                .foregroundStyle(text.ink.tertiary)
        }
        .rowChrome(height: DeckMetrics.idleLine, onTap: { model.activateBb() })
    }
}
