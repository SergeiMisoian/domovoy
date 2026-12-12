import SwiftUI

// Rows of «Ждут вас» (§4.7, §6.3; WP-6): a request (question / approval / plan / form, hoisted ones with their
// breadcrumb) with inline actions that answer on the first click, and a failed family with «Повторить».

extension DeckText {
    /// Line 2 of a request: the question, the command, the files, the access, the tool, the plan or the form.
    func requestDetail(_ request: Request) -> String {
        if presenting { return t("row.hidden") }
        switch request.kind {
        case .question:
            return secret(request.question?.questions.first?.prompt ?? "")
        case .approval:
            guard let approval = request.approval else { return "" }
            switch approval.subject {
            case .command:
                let command = approval.command?.text ?? ""
                return secret(Self.oneLine(command))
            case .fileChange:
                return t("card.files", ["n": approval.files?.count ?? 0])
            case .permissionGrant:
                return t("card.grant")
            case .toolUse:
                let tool = approval.tool
                return t("card.tool", ["service": tool?.service ?? "", "tool": tool?.label ?? tool?.tool ?? ""])
            case .unknown:
                return approval.reason.map(secret) ?? ""
            }
        case .plan:
            return t("alert.planReady", ["n": request.plan?.steps ?? 0])
        case .form, .unknown:
            let title = request.form?.title ?? ""
            return title.isEmpty ? t("card.generic") : secret(title)
        }
    }

    /// A command on one line: continuation backslashes and newlines folded into spaces.
    static func oneLine(_ command: String) -> String {
        command.replacingOccurrences(of: "\\\n", with: " ")
            .split(whereSeparator: \.isNewline).joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ")
    }

    /// Show the root of a hoisted request beside its title.
    func from(_ request: Request) -> String? {
        guard let root = request.breadcrumb.first else { return nil }
        return t("row.from", ["root": crumb(root.title)])
    }
}

/// Only the active row needs its actions. VoiceOver can reach them without a
/// pointer, and a hovered row never advertises another row's keyboard bindings.
private struct InlineActions<Actions: View>: View {
    let selected: Bool
    @ViewBuilder var actions: Actions

    @Environment(\.deckRowHovered) private var hovered
    @Environment(\.deckKeyHints) private var hints
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        if selected || hovered || voiceOver {
            HStack(spacing: 6) { actions }
                .fixedSize()
                .frame(height: DeckMetrics.labelBlockHeight)
                .environment(\.deckKeyHints, hints && selected)
        }
    }
}

struct RequestRow: View {
    let request: Request
    let chips: Bool
    let selected: Bool
    let fresh: Bool
    let model: DeckModel
    let text: DeckText

    @Environment(\.deckKeyHints) private var hints

    private var mono: Bool { request.kind == .approval && request.approval?.subject == .command && !text.presenting }
    private var hasButtons: Bool { !text.presenting && request.kind != .question }

    var body: some View {
        HStack(alignment: .top, spacing: DeckMetrics.glyphGap) {
            StateGlyph(subject: .request(request.kind))
                .frame(width: DeckMetrics.glyphColumn)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    RowTitle(title: request.title, project: request.project, provider: request.provider, text: text)
                        .foregroundStyle(DeckColor.primary)
                    if !text.presenting, let from = text.from(request) {
                        Text(verbatim: from)
                            .font(Tokens.Typography.meta.font)
                            .foregroundStyle(text.ink.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    AgeLabel(kind: .waiting, since: request.createdAt, text: text)
                    if selected && hints && !hasButtons { Keycap(label: "↩") }
                }
                detailLine
                if chips { chipLine.padding(.top, DeckMetrics.chipGap - 3) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if hasButtons {
                InlineActions(selected: selected) { actions }
            }
        }
        .rowChrome(height: DeckMetrics.requestHeight(chips: chips), selected: selected, fresh: fresh,
                   onTap: { selected ? model.openCard(.request(request.id)) : model.select(request.id) },
                   onDoubleTap: { model.openInBb(request.threadId) })
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text(verbatim: text.t("toast.open"))) { model.openCard(.request(request.id)) }
        .accessibilityAction(named: Text(verbatim: text.t("btn.open"))) { model.openInBb(request.threadId) }
        .accessibilityLabel(Text(verbatim: "\(text.t(Tokens.State.request(request.kind).key)), \(text.title(request.title, project: request.project)), \(request.project.name)"))
    }

    private var detailLine: some View {
        HStack(spacing: 5) {
            if request.approval?.danger == .send && !text.presenting { OutboundMark() }
            Text(verbatim: text.requestDetail(request))
                .font(mono ? Tokens.Typography.mono.font : Tokens.Typography.lanePill.font)
                .foregroundStyle(request.kind == .question ? DeckColor.emphasis : text.ink.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private var chipLine: some View {
        HStack(spacing: DeckMetrics.chipGap) {
            if let question = request.question?.questions.first {
                ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                    DeckChip(index: index + 1, label: text.secret(option.label)) {
                        model.answerOption(request, index: index, fromCard: false)
                    }
                }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        switch request.kind {
        case .approval:
            let approval = request.approval
            if approval?.offered.contains(.deny) == true {
                DeckButton(title: text.t("btn.deny"), key: "n") { model.decide(request, .deny, fromCard: false) }
            }
            if approval?.isDangerous == true {
                // No inline Allow for dangerous commands or external sends: the card holds it (§6.7).
                DeckButton(title: text.t("toast.open"), key: "↩") { model.openCard(.request(request.id)) }
            } else if approval?.offered.contains(.allowOnce) == true {
                DeckButton(title: text.t("btn.allow"), key: "y") { model.decide(request, .allowOnce, fromCard: false) }
            } else {
                DeckButton(title: text.t("toast.open"), key: "↩") { model.openCard(.request(request.id)) }
            }
        case .plan:
            DeckButton(title: text.t("btn.approvePlan"), key: "y") { model.decide(request, .allowOnce, fromCard: false) }
            DeckButton(title: text.t("toast.open"), key: "↩") { model.openCard(.request(request.id)) }
        default:
            DeckButton(title: text.t("btn.open"), key: "o") { model.openInBb(request.threadId) }
        }
    }
}

/// A failed family in «Ждут вас»: coral triangle · title · reason · «Повторить» «Открыть».
struct FailedRow: View {
    let family: Family
    let selected: Bool
    let fresh: Bool
    let model: DeckModel
    let text: DeckText

    var body: some View {
        let limited = family.error?.rateLimit?.resetsAt != nil
        HStack(alignment: .top, spacing: DeckMetrics.glyphGap) {
            StateGlyph(subject: .family(.failed, progress: nil))
                .frame(width: DeckMetrics.glyphColumn)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    RowTitle(title: family.title, project: family.project, provider: family.provider, text: text)
                        .foregroundStyle(DeckColor.primary)
                    Spacer(minLength: 0)
                    AgeLabel(kind: .ago, since: family.since, text: text)
                }
                HStack(spacing: 5) {
                    ProjectMark(mark: family.project.mark)
                    Text(verbatim: family.project.name)
                        .foregroundStyle(text.ink.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(verbatim: "·").foregroundStyle(text.ink.tertiary)
                    Text(verbatim: text.status(family)).foregroundStyle(text.ink.secondary).lineLimit(1)
                }
                .font(Tokens.Typography.meta.font)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            InlineActions(selected: selected) {
                if !text.presenting {
                    DeckButton(title: text.t(limited ? "btn.retryAfter" : "btn.retry"), key: "y") {
                        model.retry(family, afterReset: limited)
                    }
                }
                DeckButton(title: text.t("toast.open"), key: "o") { model.openInBb(family.id) }
            }
        }
        .rowChrome(height: Tokens.Size.rowHeight, selected: selected, fresh: fresh,
                   onTap: { selected ? model.openCard(.failure(family.id)) : model.select(family.id) },
                   onDoubleTap: { model.openInBb(family.id) })
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text(verbatim: text.t("toast.open"))) { model.openCard(.failure(family.id)) }
        .accessibilityAction(named: Text(verbatim: text.t("btn.open"))) { model.openInBb(family.id) }
        .accessibilityLabel(Text(verbatim: "\(text.t("kind.failed")), \(text.title(family.title, project: family.project)), \(family.project.name)"))
    }
}
