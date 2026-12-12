import SwiftUI

// Expanded children (§6.3, §6.6; WP-6): 40 pt member rows indented under their family with a 1 pt tree guide at
// white 15 %, and the closing «ещё 21: 18 готово, 1 в работе, 2 в очереди» line.

/// The L-shaped tree guide from the parent's glyph down to this row's glyph.
struct TreeGuide: Shape {
    /// x of the vertical stroke, the row's mid-height, how far above the row it starts.
    var x: CGFloat
    var midY: CGFloat
    var above: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = DeckMetrics.treeGuideRadius
        var p = Path()
        p.move(to: CGPoint(x: x, y: -above))
        p.addLine(to: CGPoint(x: x, y: midY - r))
        p.addQuadCurve(to: CGPoint(x: x + r, y: midY), control: CGPoint(x: x, y: midY))
        p.addLine(to: CGPoint(x: x + DeckMetrics.treeGuideWidth, y: midY))
        return p
    }
}

enum MemberLayout {
    /// Members sit 26 pt right of the family row (22 pt indent + the glyph column alignment of the mockup).
    static let indent: CGFloat = Tokens.Space.memberIndent + 4
    /// The guide runs down from the parent's glyph centre.
    static let guideX: CGFloat = -9
}

struct MemberRow: View {
    let member: Member
    let family: Family
    let selected: Bool
    let model: DeckModel
    let text: DeckText

    private var request: Request? { model.store.requests.first { $0.threadId == member.id } }

    var glyphSubject: StateGlyph.Subject {
        if member.state == .needs, let request { return .request(request.kind) }
        return .family(member.state, progress: nil)
    }

    var body: some View {
        HStack(spacing: DeckMetrics.glyphGap) {
            StateGlyph(subject: glyphSubject, size: DeckMetrics.memberGlyph)
                .frame(width: DeckMetrics.glyphColumn)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: text.title(member.title, project: member.project ?? family.project))
                        .font(Tokens.Typography.memberTitle.font)
                        .foregroundStyle(DeckColor.primary)
                        .lineLimit(1)
                    if let project = member.project, project.id != family.project.id {
                        ProjectMark(mark: project.mark)
                        Text(verbatim: project.name)
                            .font(Tokens.Typography.meta.font)
                            .foregroundStyle(text.ink.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .layoutPriority(-1)
                    }
                }
                detail
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            AgeLabel(kind: member.state.isLive ? .clock : .minutes, since: member.since, text: text)
        }
        .rowChrome(height: Tokens.Size.memberRowHeight, selected: selected,
                   onTap: { selected ? model.activate(member) : model.select(member.id) },
                   onDoubleTap: { model.openInBb(member.id) })
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text(verbatim: text.t("toast.open"))) { model.activate(member) }
        .accessibilityAction(named: Text(verbatim: text.t("btn.open"))) { model.openInBb(member.id) }
        .background(alignment: .topLeading) {
            TreeGuide(x: MemberLayout.guideX, midY: Tokens.Size.memberRowHeight / 2, above: 14)
                .stroke(Tokens.Palette.treeGuide.color, lineWidth: 1)
        }
        .padding(.leading, MemberLayout.indent)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var detail: some View {
        HStack(spacing: 5) {
            switch member.state {
            case .needs:
                Text(verbatim: "↑").foregroundStyle(DeckColor.amber)
                if let request {
                    Text(verbatim: text.requestDetail(request)).foregroundStyle(text.ink.secondary).lineLimit(1)
                } else {
                    Text(verbatim: text.t("kind.question")).foregroundStyle(text.ink.secondary)
                }
            case .failed:
                Text(verbatim: text.secret(text.failureLine(member.error))).foregroundStyle(text.ink.secondary).lineLimit(1)
            default:
                if let now = member.now {
                    Text(text.nowAttributed(now, mono: Tokens.Typography.mono.font))
                        .foregroundStyle(text.ink.secondary)
                        .lineLimit(1)
                    if now.isOutbound && !text.presenting { OutboundMark() }
                }
            }
        }
        .font(Tokens.Typography.meta.font)
    }
}

/// «ещё 21: 18 готово, 1 в работе, 2 в очереди ›».
struct MoreLine: View {
    let family: Family
    let line: String
    let all: Bool
    let model: DeckModel

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: line)
                .font(.system(size: 11))
                .foregroundStyle(DeckColor.tertiary)
                .lineLimit(1)
            Image(systemName: all ? Tokens.Symbol.openInBb : Tokens.Symbol.expand)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(DeckColor.tertiary)
        }
        .padding(.leading, MemberLayout.indent + DeckMetrics.rowInner)
        .frame(maxWidth: .infinity, minHeight: DeckMetrics.moreLine, maxHeight: DeckMetrics.moreLine, alignment: .leading)
        .background(alignment: .topLeading) {
            TreeGuide(x: MemberLayout.indent + MemberLayout.guideX, midY: DeckMetrics.moreLine / 2, above: 20)
                .stroke(Tokens.Palette.treeGuide.color, lineWidth: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if all { model.openInBb(family.id) } else { model.expandedAll = true }
        }
        .accessibilityAddTraits(.isButton)
    }
}

extension DeckModel {
    /// ↩ / click on a selected member: its request card when it asks, else open it in bb.
    func activate(_ member: Member) {
        if member.state == .needs, let request = store.requests.first(where: { $0.threadId == member.id }) {
            openCard(.request(request.id))
        } else {
            openInBb(member.id)
        }
    }
}
