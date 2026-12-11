import SwiftUI

// A family row (§6.3; WP-6): one row for a root and all its children — state glyph (the family ring while it runs),
// tag, title, provider badge, badges; project square, «Сейчас» / status, the ladder and the roll-up; age and context.

struct FamilyRow: View {
    let family: Family
    let selected: Bool
    let fresh: Bool
    let expanded: Bool
    let model: DeckModel
    let text: DeckText

    @Environment(\.deckKeyHints) private var hints

    private var progress: Double? {
        guard let rollup = family.rollup, rollup.total > 0 else { return nil }
        return Double(rollup.done) / Double(rollup.total)
    }

    var body: some View {
        HStack(spacing: DeckMetrics.glyphGap) {
            StateGlyph(subject: .family(family.state == .needs ? .running : family.state, progress: progress))
                .frame(width: DeckMetrics.glyphColumn)
            VStack(alignment: .leading, spacing: 3) {
                titleLine
                statusLine
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            VStack(alignment: .trailing, spacing: 4) {
                AgeLabel(kind: ageKind, since: family.since, text: text)
                if let context = family.context, context >= Tokens.Context.showPercent {
                    ContextGauge(percent: context, text: "\(Int(context.rounded()))\(Tokens.Typo.nbsp)%")
                } else if selected && hints {
                    Keycap(label: "↩")
                }
            }
        }
        .rowChrome(height: Tokens.Size.rowHeight, selected: selected, fresh: fresh,
                   onTap: { selected ? model.activate(family) : model.select(family.id) },
                   onDoubleTap: { model.openInBb(family.id) })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: accessibility))
        .accessibilityAction(named: Text(verbatim: text.t("toast.open"))) { model.activate(family) }
        .accessibilityAction(named: Text(verbatim: text.t("btn.open"))) { model.openInBb(family.id) }
    }

    private var ageKind: AgeLabel.Kind {
        switch family.state {
        case .running, .stalled, .queued, .needs: return .clock
        default: return .ago
        }
    }

    private var titleLine: some View {
        HStack(spacing: 6) {
            if let tag = text.tag(family.title) {
                Text(verbatim: tag).font(Tokens.Typography.tag.font).tracking(Tokens.Typography.tag.tracking)
                    .foregroundStyle(text.ink.tertiary).fixedSize()
            }
            Text(verbatim: text.title(family.title, project: family.project))
                .font(Tokens.Typography.rowTitle.font)
                .foregroundStyle(family.state == .idle ? text.ink.secondary : DeckColor.primary)
                .lineLimit(1)
            if !family.members.isEmpty || (family.more?.n ?? 0) > 0 {
                Button {
                    model.toggleExpanded(family.id)
                } label: {
                    Image(systemName: expanded ? Tokens.Symbol.collapse : Tokens.Symbol.expand)
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(text.ink.tertiary)
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if let provider = family.provider { ProviderBadge(name: provider) }
            if family.queued > 0 { DeckBadge(text: text.t("row.queued", ["n": family.queued])) }
            if let background = family.background { DeckBadge(text: text.t("row.bg", ["what": text.secret(background)])) }
            if family.pinned {
                Image(systemName: Tokens.Symbol.pin).font(.system(size: 9.5)).foregroundStyle(text.ink.tertiary)
            }
        }
    }

    private var statusLine: some View {
        HStack(spacing: 5) {
            ProjectMark(mark: family.project.mark)
            Text(verbatim: family.project.name).foregroundStyle(text.ink.secondary).lineLimit(1).fixedSize()
            if !status.characters.isEmpty {
                Text(verbatim: "·").foregroundStyle(text.ink.tertiary)
                Text(status)
                    .foregroundStyle(family.state == .done ? DeckColor.emphasis : text.ink.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)
            }
            if family.now?.isOutbound == true && !text.presenting { OutboundMark() }
            if let rollup = family.rollup, let ladder = family.ladder, !ladder.isEmpty || rollup.total > 0 {
                LadderView(ladder: ladder, rollup: rollup)
                    .padding(.leading, 3)
                Text(rollupText(rollup))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .font(Tokens.Typography.meta.font)
    }

    private var status: AttributedString {
        switch family.state {
        case .done, .failed, .idle:
            if family.state == .idle, family.result == nil, let now = family.now {
                return text.nowAttributed(now, mono: Tokens.Typography.mono.font)
            }
            return AttributedString(text.status(family))
        default:
            guard let now = family.now else { return AttributedString() }
            return text.nowAttributed(now, mono: Tokens.Typography.mono.font)
        }
    }

    private func rollupText(_ rollup: Rollup) -> AttributedString {
        let hoisted = !family.requestIds.isEmpty
        var out = AttributedString()
        for (index, part) in text.rollupParts(rollup, hoisted: hoisted, withLive: false).enumerated() {
            if index > 0 { out += styled(" · ", text.ink.tertiary) }
            out += styled(part.text, part.color)
        }
        return out
    }

    private var accessibility: String {
        let state = text.t(Tokens.State.family(family.state).key, ["n": 1])
        let age = family.state.isLive ? text.clock(since: family.since) : text.ago(since: family.since)
        return "\(text.title(family.title, project: family.project)), \(family.project.name), \(state), \(age)"
    }
}

extension DeckModel {
    /// ↩ / a click on a selected family: the hoisted request's card, the failure / result card, or expand.
    func activate(_ family: Family) {
        if let target = cardTarget(for: family) {
            openCard(target)
        } else if !family.members.isEmpty {
            toggleExpanded(family.id)
        }
    }

    func toggleExpanded(_ id: String) {
        if expanded == id {
            expanded = nil
        } else {
            expanded = id
        }
        expandedAll = false
    }
}
