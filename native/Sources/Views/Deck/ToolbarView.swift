import SwiftUI

// The 40 pt toolbar (§4.7.2; WP-6): lanes «Все · Ждут 2 · В работе 6 · Готово 3» (counts tertiary, empty lanes
// hidden, Tab cycles) and the search field «Поиск по тредам» with its `/` keycap (P0: local filter, §6.11).

struct ToolbarView: View {
    let model: DeckModel
    let text: DeckText
    let lane: Lane

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Self.visibleLanes(model.store), id: \.self) { item in
                pill(item)
            }
            Spacer(minLength: 8)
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
                    .foregroundStyle(selected ? DeckColor.primary : DeckColor.secondary)
                Text(verbatim: String(Self.count(item, model.store)))
                    .foregroundStyle(DeckColor.tertiary)
                    .contentTransition(.numericText())
            }
            .font(Tokens.Typography.lanePill.font)
            .padding(.horizontal, 10)
            .frame(height: DeckMetrics.pillHeight)
            .background(RoundedRectangle(cornerRadius: DeckMetrics.pillRadius, style: .continuous)
                .fill(selected ? Tokens.RGBA.white(0.11).color : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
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
                .foregroundStyle(DeckColor.tertiary)
            ZStack(alignment: .leading) {
                if model.query.isEmpty || text.presenting {
                    Text(verbatim: text.t("search.placeholder"))
                        .font(.system(size: 11.5))
                        .foregroundStyle(DeckColor.tertiary)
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
            Keycap(label: "/")
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(width: DeckMetrics.searchWidth, height: DeckMetrics.pillHeight)
        .background(RoundedRectangle(cornerRadius: DeckMetrics.pillRadius, style: .continuous)
            .fill(Tokens.Palette.fillRow.color)
            .overlay(RoundedRectangle(cornerRadius: DeckMetrics.pillRadius, style: .continuous)
                .strokeBorder(Tokens.RGBA.white(model.searchActive ? 0.16 : 0).color, lineWidth: 1)))
        .contentShape(Rectangle())
        .onTapGesture { if !text.presenting { model.searchActive = true } }
    }
}
