import SwiftUI

// SEAM: owned by WP-6 (native-views-deck+cards) — implement here.
// D6 Панель (SPEC §4.7): band (the ears travel here), toolbar with lanes and search, sections «Ждут вас» /
// «В работе» / «Готово» / «Спят», footer with meters, hygiene and key hints. Entry point used by StageRoot:
// `PanelView(lane:selection:)`, laid out below the band (`\.stageGeometry.bandHeight`), width = the shoulders.
// Report the content height through `StageContentHeightKey`; report visible rows through ViewportReporter.
// WP-0 ships a text-only placeholder. TODO(WP-6): BandView, ToolbarView, SectionView, FamilyRow, NeedsRow (inline
// actions), MemberRow, Ladder, Ring, FooterView (meters / hygiene / hints), CheatSheet, search, j/k selection.

struct PanelView: View {
    let lane: Lane
    let selection: String?

    @Environment(Store.self) private var store
    @Environment(Strings.self) private var strings

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.rowGap) {
            HStack(spacing: 10) {
                ForEach(Lane.allCases, id: \.self) { item in
                    Text(strings.t(item.key))
                        .font(Tokens.Typography.lanePill.font)
                        .foregroundStyle((item == lane ? Tokens.Palette.textPrimary : Tokens.Palette.textTertiary).color)
                }
            }
            .frame(height: Tokens.Geometry.toolbarHeight)
            section("section.needs", rows: store.requests.map { "\($0.title.text)" })
            section("section.working", rows: store.families(in: .working).map { $0.title.text })
            section("section.done", rows: store.families(in: .done).map { $0.title.text })
            Text(strings.t("section.idle.line", ["n": store.snap.counts.idle]))
                .font(Tokens.Typography.meta.font)
                .foregroundStyle(Tokens.Palette.textTertiary.color)
        }
        .padding(.horizontal, Tokens.Space.panelInset)
        .padding(.bottom, Tokens.Space.panelInset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func section(_ key: String, rows: [String]) -> some View {
        if !rows.isEmpty {
            Text(strings.t(key))
                .font(Tokens.Typography.sectionHeader.font)
                .foregroundStyle(Tokens.Palette.textTertiary.color)
                .padding(.top, Tokens.Space.sectionGap)
            ForEach(Array(rows.prefix(8).enumerated()), id: \.offset) { _, row in
                Text(row)
                    .font(Tokens.Typography.rowTitle.font)
                    .foregroundStyle(Tokens.Palette.textPrimary.color)
                    .lineLimit(1)
            }
        }
    }
}
