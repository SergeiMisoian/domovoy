import SwiftUI

// Result card (§6.7; WP-6; Space / ↩ on a done row, or a click on the toast): «Готово за 41 мин», the Итог line
// (bold), the facts row («за 41 мин · PR #412»), the family roll-up with its ladder, «В ответе есть вопрос» when
// flagged. Buttons «Ответить» r · «Открыть в bb» o · «Прочитано» e · «В архив» ⇧E. The reply field queues while the
// family still runs (⌘↩ steers).
// Contract gap (WP-6 report): the first ~10 lines of `lastAssistantText` are not in `domovoy.v1`, so they are not shown.

struct ResultCard: View {
    let family: Family
    let draft: CardDraft
    let model: DeckModel
    let text: DeckText
    let bodyMax: CGFloat

    private var key: String { DeckModel.key(.result(family.id)) }

    var body: some View {
        let result = family.result
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: heading(result))
                .font(Tokens.Typography.cardPrompt.font)
                .foregroundStyle(DeckColor.primary)
            if let line = result?.line, !line.isEmpty {
                Text(verbatim: text.secret(line))
                    .font(.system(size: 13, weight: .semibold))
                    .lineSpacing(4)
                    .foregroundStyle(DeckColor.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            if let facts = result?.facts {
                let line = text.facts(facts, includeChildren: family.rollup == nil)
                if !line.isEmpty {
                    Text(verbatim: line)
                        .font(Tokens.Typography.mono.font)
                        .foregroundStyle(DeckColor.secondary)
                        .padding(.top, 8)
                }
            }
            if let rollup = family.rollup, rollup.total > 0 {
                HStack(spacing: 8) {
                    if let ladder = family.ladder { LadderView(ladder: ladder, rollup: rollup) }
                    Text(verbatim: text.t("card.familyDone", ["done": rollup.done, "total": rollup.total, "failed": rollup.failed]))
                        .font(.system(size: 11.5))
                        .foregroundStyle(DeckColor.secondary)
                }
                .padding(.top, 8)
            }
            if result?.hasQuestion == true {
                HStack(spacing: 6) {
                    Image(systemName: Tokens.Symbol.questionInReply).font(.system(size: 12))
                    Text(verbatim: text.t("card.hasQuestion")).font(.system(size: 12, weight: .medium))
                }
                .foregroundStyle(DeckColor.primary)
                .padding(.top, 10)
            }
            if draft.field == .reply {
                let steer = family.state.isLive
                ReplyField(placeholder: text.t(steer ? "reply.placeholderSteer" : "reply.placeholder"),
                           hint: text.t(steer ? "reply.hintActive" : "reply.hintIdle"),
                           text: Binding(get: { model.draft(key).text }, set: { value in model.update(key) { $0.text = value } }),
                           onSubmit: { steerNow in model.replyFromCard(family, steer: steer && steerNow) },
                           onCancel: { model.update(key) { $0.field = nil } })
                    .padding(.top, 12)
            }
            CardActions {
                DeckButton(title: text.t("btn.archive"), key: "⇧E", large: true) { model.archiveAndLeave(family) }
                DeckButton(title: text.t("btn.markRead"), key: "e", large: true) { model.readAndLeave(family) }
            } trailing: {
                DeckButton(title: text.t("btn.open"), key: "o", large: true) { model.openInBb(family.id) }
                if draft.field != .reply && !model.sendingReply {
                    DeckButton(title: text.t("btn.reply"), key: "r", kind: .primary, large: true) {
                        model.update(key) { $0.field = .reply }
                    }
                }
            }
        }
    }

    private func heading(_ result: FamilyResult?) -> String {
        if let ms = result?.facts.durationMs { return text.t("card.doneIn", ["t": text.duration(ms: ms)]) }
        return text.t("kind.done")
    }
}

extension DeckModel {
    func replyFromCard(_ family: Family, steer: Bool) {
        let key = Self.key(.result(family.id))
        reply(threadId: family.id, text: draft(key).text, steer: steer, card: key)
    }

    func archiveAndLeave(_ family: Family) {
        guard case .card(let target) = presenter.mode else { return }
        archive(family, leaving: target)
    }
}
