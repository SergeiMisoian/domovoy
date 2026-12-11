import SwiftUI

// Approval card (§6.7; WP-6). Heading by subject: «Хочет выполнить команду» / «Хочет изменить файлы (n)» /
// «Просит доступ» / «Хочет вызвать {Service} · {tool}». Body: the command (SF Mono 12, ≤ 6 lines then it scrolls),
// cwd, the actions summary and the reason; the file list with «+12 −3» and «Открыть в bb, чтобы увидеть дифф»; access
// rows; the tool's label and detail. Buttons are exactly the offered decisions — «Отклонить» n · «На сессию» ⇧Y ·
// «Разрешить» y — plus «Отклонить с причиной» ⇧N. Dangerous: «Необратимое действие: {reason}», coral rim, and
// «Разрешить» needs the 600 ms hold. ↩ never approves.

struct ApprovalCard: View {
    let request: Request
    let draft: CardDraft
    let model: DeckModel
    let text: DeckText
    let bodyMax: CGFloat

    private var key: String { DeckModel.key(.request(request.id)) }

    var body: some View {
        if let approval = request.approval {
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: heading(approval))
                    .font(Tokens.Typography.cardPrompt.font)
                    .foregroundStyle(DeckColor.primary)
                    .fixedSize(horizontal: false, vertical: true)
                FitOrScroll(maxHeight: bodyMax) {
                    subject(approval).padding(.top, 10)
                }
                if let danger = approval.danger {
                    HStack(spacing: 6) {
                        Image(systemName: Tokens.State.dangerSymbol).font(.system(size: 11.5, weight: .semibold))
                        Text(verbatim: text.t("card.danger", ["reason": text.t("danger.\(danger.rawValue)")]))
                            .font(.system(size: 12.5, weight: .medium))
                        if danger == .send { OutboundMark(size: 10) }
                    }
                    .foregroundStyle(DeckColor.coral)
                    .padding(.top, 12)
                }
                if draft.field == .reason {
                    ReplyField(placeholder: text.t("reply.reason"), symbol: Tokens.Symbol.reply,
                               note: text.t("card.denyNote"),
                               text: Binding(get: { model.draft(key).text }, set: { value in model.update(key) { $0.text = value } }),
                               onSubmit: { _ in model.denyWithReason(request) },
                               onCancel: { model.update(key) { $0.field = nil } })
                        .padding(.top, 12)
                }
                let wrap = approval.offered.count >= 3 || draft.holdHint
                if wrap {
                    denyReason(approval).padding(.top, 8)
                }
                CardActions {
                    if !wrap { denyReason(approval) }
                    if draft.holdHint {
                        Text(verbatim: text.t("card.hold"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(DeckColor.coral)
                    }
                } trailing: {
                    buttons(approval)
                }
            }
        }
    }

    @ViewBuilder private func denyReason(_ approval: Approval) -> some View {
        if approval.offered.contains(.deny) && draft.field != .reason {
            DeckButton(title: text.t("btn.denyReason"), key: "⇧N", kind: .text) {
                model.cancelHold()
                model.update(key) { $0.field = .reason }
            }
        }
    }

    private func heading(_ approval: Approval) -> String {
        switch approval.subject {
        case .command: return text.t("card.cmd")
        case .fileChange: return text.t("card.files", ["n": approval.files?.count ?? 0])
        case .permissionGrant: return text.t("card.grant")
        case .toolUse:
            let tool = approval.tool
            return text.t("card.tool", ["service": tool?.service ?? "", "tool": tool?.tool ?? ""])
        case .unknown: return text.t("card.generic")
        }
    }

    @ViewBuilder private func subject(_ approval: Approval) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch approval.subject {
            case .command:
                if let command = approval.command {
                    CommandBox(command: text.secret(command.text))
                    let meta = commandMeta(command)
                    if !meta.isEmpty {
                        Text(verbatim: meta)
                            .font(Tokens.Typography.mono.font)
                            .foregroundStyle(DeckColor.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            case .fileChange:
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array((approval.files ?? []).enumerated()), id: \.offset) { _, file in
                        FileLine(file: file, text: text)
                    }
                }
                Text(verbatim: text.t("card.filesOpenForDiff"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(DeckColor.tertiary)
            case .permissionGrant:
                if let grant = approval.grant {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(grant.read, id: \.self) { path in grantLine(text.t("card.grant.read", ["path": text.secret(path)]), "doc.text") }
                        ForEach(grant.write, id: \.self) { path in grantLine(text.t("card.grant.write", ["path": text.secret(path)]), "square.and.pencil") }
                        if grant.network { grantLine(text.t("card.grant.net"), "network") }
                    }
                }
            case .toolUse:
                if let tool = approval.tool {
                    VStack(alignment: .leading, spacing: 3) {
                        if let label = tool.label {
                            Text(verbatim: text.secret(label)).font(.system(size: 13, weight: .semibold)).foregroundStyle(DeckColor.primary)
                        }
                        if let detail = tool.detail {
                            Text(verbatim: text.secret(detail)).font(.system(size: 12)).foregroundStyle(DeckColor.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Tokens.Radius.codeBox, style: .continuous).fill(Tokens.RGBA.white(0.06).color))
                }
            case .unknown:
                EmptyView()
            }
            if let reason = approval.reason, !reason.isEmpty {
                Text(verbatim: text.secret(reason))
                    .font(.system(size: 12))
                    .foregroundStyle(DeckColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// «~/Projects/notion-sync · читает 3 файла».
    private func commandMeta(_ command: ApprovalCommand) -> String {
        var parts: [String] = []
        if let cwd = command.cwd, !cwd.isEmpty { parts.append(text.secret(cwd)) }
        let reads = command.actions.filter { $0.kind == .read }.reduce(0) { $0 + $1.n }
        if reads > 0 { parts.append(text.t("card.actions.read", ["n": reads])) }
        return parts.joined(separator: " · ")
    }

    private func grantLine(_ line: String, _ symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(DeckColor.tertiary).frame(width: 14)
            Text(verbatim: line).font(.system(size: 12.5)).foregroundStyle(DeckColor.primary).lineLimit(1).truncationMode(.middle)
        }
    }

    @ViewBuilder private func buttons(_ approval: Approval) -> some View {
        let offered = approval.offered
        if offered.contains(.deny) {
            DeckButton(title: text.t("btn.deny"), key: "n", large: true) { model.decide(request, .deny, fromCard: true) }
        }
        if offered.contains(.allowForSession) {
            if approval.isDangerous {
                HoldButton(title: text.t("btn.session"), key: "⇧Y", primary: false,
                           keyboardHolding: draft.holding && draft.holdDecision == .allowForSession,
                           reduceMotion: model.presenter.reduceMotion,
                           onComplete: { model.decide(request, .allowForSession, fromCard: true, holdConfirmed: true) },
                           onEarlyRelease: { model.update(key) { $0.holdHint = true } })
            } else {
                DeckButton(title: text.t("btn.session"), key: "⇧Y", large: true) { model.decide(request, .allowForSession, fromCard: true) }
            }
        }
        if offered.contains(.allowOnce) {
            if approval.isDangerous {
                HoldButton(title: text.t("btn.allow"), key: "y",
                           keyboardHolding: draft.holding && draft.holdDecision == .allowOnce,
                           reduceMotion: model.presenter.reduceMotion,
                           onComplete: { model.decide(request, .allowOnce, fromCard: true, holdConfirmed: true) },
                           onEarlyRelease: { model.holdRelease(request); model.update(key) { $0.holdHint = true } })
            } else {
                DeckButton(title: text.t("btn.allow"), key: "y", kind: .primary, large: true) {
                    model.decide(request, .allowOnce, fromCard: true)
                }
            }
        }
    }
}

/// SF Mono 12 on white 6 %, radius 8; wraps up to 6 lines, then scrolls (clipped offscreen).
struct CommandBox: View {
    let command: String

    var body: some View {
        let lines = command.split(separator: "\n", omittingEmptySubsequences: false).count
        let maxHeight = CGFloat(Tokens.Size.commandMaxLinesCard) * 17 + 12
        Group {
            if lines > Tokens.Size.commandMaxLinesCard || command.count > 6 * 70 {
                FitOrScroll(maxHeight: maxHeight) { code }
            } else {
                code
            }
        }
        .background(RoundedRectangle(cornerRadius: Tokens.Radius.codeBox, style: .continuous).fill(Tokens.RGBA.white(0.06).color))
    }

    private var code: some View {
        Text(verbatim: command)
            .font(Tokens.Typography.monoCommand.font)
            .lineSpacing(3)
            .foregroundStyle(DeckColor.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}

/// «＋ native/Sources/Views/Deck/Ladder.swift  +84 −0».
struct FileLine: View {
    let file: FileChange
    let text: DeckText

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(DeckColor.tertiary)
                .frame(width: 14)
            Text(verbatim: text.secret(file.path))
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(DeckColor.primary)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 8)
            if let plus = file.plus {
                Text(verbatim: "+\(plus)").font(Tokens.Typography.mono.font).foregroundStyle(DeckColor.mint)
            }
            if let minus = file.minus {
                Text(verbatim: "−\(minus)").font(Tokens.Typography.mono.font).foregroundStyle(DeckColor.coral)
            }
        }
        .frame(height: 20)
    }

    private var symbol: String {
        switch file.kind {
        case .add: return "plus"
        case .delete: return "minus"
        case .update, .unknown: return "pencil"
        }
    }
}

extension DeckModel {
    /// ⇧N → text → ↩: deny, then the reason as the next message (§5.4).
    func denyWithReason(_ request: Request) {
        let key = Self.key(.request(request.id))
        let reason = draft(key).text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reason.isEmpty else { return }
        update(key) { $0.field = nil }
        resolve(request, .denyWithReason(requestId: request.id, text: reason), held: false, fromCard: true)
    }
}
