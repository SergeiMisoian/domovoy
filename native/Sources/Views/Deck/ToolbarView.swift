import SwiftUI

// The 40 pt toolbar (§4.7.2; WP-6): lanes «Все · Ждут 2 · В работе 6 · Готово 3» (counts tertiary, empty lanes
// hidden, Tab cycles) and the search field «Поиск по тредам» with its `/` shortcut (P0: local filter, §6.11).

struct ToolbarView: View {
    let model: DeckModel
    let text: DeckText
    let lane: Lane

    @State private var hovered: Lane?
    @Environment(\.stageAccessibility) private var accessibility

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 1) {
                ForEach(Self.visibleLanes(model.store), id: \.self) { item in
                    pill(item)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: DeckMetrics.pillRadius + 2, style: .continuous)
                .fill(Tokens.Palette.fillOption.color))
            .layoutPriority(1)
            Spacer(minLength: 0)
                .overlay {
                    // Yield the entire gap to longer labels or search on a narrow panel.
                    ViewThatFits(in: .horizontal) {
                        PixelPipe()
                        Color.clear
                    }
                    .allowsHitTesting(false)
                }
            SearchField(model: model, text: text)
        }
        .padding(.horizontal, Tokens.Space.panelInset)
        .frame(height: Tokens.Geometry.toolbarHeight)
    }

    /// «Все» always; the others only when they have something.
    static func visibleLanes(_ store: Store) -> [Lane] {
        let lanes = store.snap.counts.lanes
        return Lane.allCases.filter { lane in
            switch lane {
            case .all: return true
            case .needs: return lanes.needs > 0
            case .working: return lanes.working > 0
            case .done: return lanes.done > 0
            }
        }
    }

    static func count(_ lane: Lane, _ store: Store) -> Int {
        let lanes = store.snap.counts.lanes
        switch lane {
        case .all: return lanes.all
        case .needs: return lanes.needs
        case .working: return lanes.working
        case .done: return lanes.done
        }
    }

    private func pill(_ item: Lane) -> some View {
        let selected = item == lane
        return Button {
            model.setLane(item)
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: text.t(item.key))
                    .foregroundStyle(selected ? DeckColor.primary : text.ink.secondary)
                Text(verbatim: String(Self.count(item, model.store)))
                    .font(Tokens.Typography.age.font)
                    .foregroundStyle(selected ? Tokens.Palette.textSecondaryHC.color : text.ink.tertiary)
                    .contentTransition(.numericText())
            }
            .font(Tokens.Typography.lanePill.font)
            .lineLimit(1)
            .padding(.horizontal, 9)
            .frame(height: DeckMetrics.pillHeight)
            .background {
                if selected && !accessibility.increaseContrast {
                    PixelTab()
                } else {
                    RoundedRectangle(cornerRadius: DeckMetrics.pillRadius, style: .continuous)
                        .fill(selected ? Tokens.RGBA.white(0.13).color : (hovered == item ? Tokens.Palette.fillRow.color : Color.clear))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { hovered = item } else if hovered == item { hovered = nil }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A small, stepped key with a dark lower edge. The button keeps its original hit area.
private struct PixelTab: View {
    var body: some View {
        Canvas { context, size in
            let top = Tokens.RGBA(hex: 0x5080D4).color
            let face = Tokens.RGBA(hex: 0x244D94).color
            let lip = Tokens.RGBA(hex: 0x162E61).color
            func band(_ inset: CGFloat, _ y: CGFloat, _ height: CGFloat, _ color: Color) {
                let rect = CGRect(x: inset, y: y, width: size.width - 2 * inset, height: height)
                context.fill(Path(rect), with: .color(color))
            }
            band(4, 0, 1, top)
            band(4, 1, 1, face)
            band(2, 2, 2, face)
            band(0, 4, size.height - 8, face)
            band(2, size.height - 4, 2, face)
            band(4, size.height - 2, 2, lip)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// «Поиск по тредам» with `/`. While active it edits; ↑ / ↓ move the selection, ↩ opens, Esc clears.
struct SearchField: View {
    let model: DeckModel
    let text: DeckText

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: Tokens.Symbol.search)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(text.ink.tertiary)
            ZStack(alignment: .leading) {
                if model.query.isEmpty || text.presenting {
                    Text(verbatim: text.t("search.placeholder"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(text.ink.tertiary)
                        .lineLimit(1)
                        .allowsHitTesting(false)
                }
                if !text.presenting && model.searchActive && !DeckEnv.isOffscreen {
                    DeckTextInput(text: Binding(get: { model.query }, set: { model.query = $0 }),
                                  multiline: false, focused: true, fontSize: 11.5,
                                  onSubmit: { _ in model.openSelectedOrFirst() },
                                  onCancel: { model.closeSearch() },
                                  onArrow: { model.moveSelection($0) })
                } else if !text.presenting && !model.query.isEmpty {
                    Text(verbatim: model.query).font(.system(size: 11.5)).foregroundStyle(DeckColor.primary).lineLimit(1)
                }
            }
            .frame(height: 16)
            Spacer(minLength: 0)
            if !model.searchActive { ShortcutHint(label: "/") }
        }
        .padding(.horizontal, 10)
        .frame(minWidth: 88, maxWidth: DeckMetrics.searchWidth)
        .frame(height: DeckMetrics.pillHeight + 4)
        .background(RoundedRectangle(cornerRadius: DeckMetrics.pillRadius, style: .continuous)
            .fill(Tokens.Palette.fillOption.color)
            .overlay(RoundedRectangle(cornerRadius: DeckMetrics.pillRadius, style: .continuous)
                .strokeBorder(Tokens.RGBA.white(model.searchActive ? 0.32 : 0.08).color, lineWidth: 1)))
        .contentShape(Rectangle())
        .onTapGesture { if !text.presenting { model.searchActive = true } }
    }
}
