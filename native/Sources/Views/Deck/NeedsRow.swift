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

    /// «из research: Judge eval harness ›» for a hoisted request (the root of its family).
    func from(_ request: Request) -> String? {
        guard let root = request.breadcrumb.first else { return nil }
        return t("row.from", ["root": crumb(root.title)]) + " ›"
    }
}

/// A request row: 46 pt, or 72 pt with a chip line.
struct RequestRow: View {
    let request: Request
    let chips: Bool
    let selected: Bool
    let fresh: Bool
    let model: DeckModel
    let text: DeckText

    @Environment(\.deckKeyHints) private var hints

    private var mono: Bool { request.kind == .approval && request.approval?.subject == .command && !text.presenting }
    private var hasButtons: Bool { !text.presenting && !chips && request.kind != .question }

    var body: some View {
        HStack(alignment: chips ? .top : .center, spacing: DeckMetrics.glyphGap) {
            StateGlyph(subject: .request(request.kind))
                .frame(width: DeckMetrics.glyphColumn)
                .padding(.top, chips ? 9 : 0)
            VStack(alignment: .leading, spacing: 3) {
                titleLine
                detailLine
                if chips { chipLine.padding(.top, 4) }
            }
            .padding(.top, chips ? 9 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            if hasButtons {
                actions
            } else {
                VStack(alignment: .trailing, spacing: 4) {
                    AgeLabel(kind: .waiting, since: request.createdAt, text: text)
                    if selected && hints { Keycap(label: "↩") }
                }
                .padding(.top, chips ? 9 : 0)
            }
        }
        .frame(maxHeight: .infinity, alignment: chips ? .top : .center)
        .rowChrome(height: chips ? Tokens.Size.rowHeightWithChips : Tokens.Size.rowHeight, selected: selected, fresh: fresh,
                   onTap: { selected ? model.openCard(.request(request.id)) : model.select(request.id) },
                   onDoubleTap: { model.openInBb(request.threadId) })
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text(verbatim: text.t("toast.open"))) { model.openCard(.request(request.id)) }
        .accessibilityAction(named: Text(verbatim: text.t("btn.open"))) { model.openInBb(request.threadId) }
        .accessibilityLabel(Text(verbatim: "\(text.t(Tokens.State.request(request.kind).key)), \(text.title(request.title, project: request.project)), \(request.project.name)"))
    }

    private var titleLine: some View {
        HStack(spacing: 6) {
            if let tag = text.tag(request.title) {
                Text(verbatim: tag).font(Tokens.Typography.tag.font).tracking(Tokens.Typography.tag.tracking)
                    .foregroundStyle(DeckColor.tertiary).fixedSize()
            }
            Text(verbatim: text.title(request.title, project: request.project))
                .font(Tokens.Typography.rowTitle.font)
                .foregroundStyle(DeckColor.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            if let provider = request.provider { ProviderBadge(name: provider) }
        }
    }

    private var detailLine: some View {
        HStack(spacing: 5) {
            if request.approval?.danger == .send { OutboundMark() }
            if let from = text.from(request), !text.presenting {
                Text(verbatim: from).foregroundStyle(DeckColor.tertiary).lineLimit(1).fixedSize()
            }
            Text(verbatim: text.requestDetail(request))
                .font(mono ? Tokens.Typography.mono.font : Tokens.Typography.meta.font)
                .foregroundStyle(request.kind == .question ? DeckColor.emphasis : DeckColor.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            if hasButtons {
                AgeLabel(kind: .waiting, since: request.createdAt, text: text)
            }
        }
        .font(Tokens.Typography.meta.font)
    }

    private var chipLine: some View {
        HStack(spacing: 6) {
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
        HStack(spacing: 6) {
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
        .fixedSize()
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
        HStack(spacing: DeckMetrics.glyphGap) {
            StateGlyph(subject: .family(.failed, progress: nil))
                .frame(width: DeckMetrics.glyphColumn)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let tag = text.tag(family.title) {
                        Text(verbatim: tag).font(Tokens.Typography.tag.font).tracking(Tokens.Typography.tag.tracking)
                            .foregroundStyle(DeckColor.tertiary).fixedSize()
                    }
                    Text(verbatim: text.title(family.title, project: family.project))
                        .font(Tokens.Typography.rowTitle.font)
                        .foregroundStyle(DeckColor.primary)
                        .lineLimit(1)
                    if let provider = family.provider { ProviderBadge(name: provider) }
                }
                HStack(spacing: 5) {
                    ProjectMark(mark: family.project.mark)
                    Text(verbatim: family.project.name).foregroundStyle(DeckColor.secondary).lineLimit(1).fixedSize()
                    Text(verbatim: "·").foregroundStyle(DeckColor.tertiary)
                    Text(verbatim: text.status(family)).foregroundStyle(DeckColor.secondary).lineLimit(1)
                    AgeLabel(kind: .ago, since: family.since, text: text)
                }
                .font(Tokens.Typography.meta.font)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            HStack(spacing: 6) {
                if !text.presenting {
                    DeckButton(title: text.t(limited ? "btn.retryAfter" : "btn.retry"), key: "y") {
                        model.retry(family, afterReset: limited)
                    }
                }
                DeckButton(title: text.t("toast.open"), key: "o") { model.openInBb(family.id) }
            }
            .fixedSize()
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
