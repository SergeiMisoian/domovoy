import SwiftUI

// Failure card (§6.7; WP-6): «Ход прервался», then the message (SF Mono 11, up to 4 lines); buttons «Повторить» y ·
// «Открыть в bb» o · «Прочитано» e. Rate-limit variant: «Лимит Codex — сброс в 19:10» with «Повторить после сброса»
// (retry with sendAt = the reset). No «Сбой» cue for rate limits (the plugin decides; nothing to do here).

struct FailureCard: View {
    let family: Family
    let model: DeckModel
    let text: DeckText

    var body: some View {
        let limit = family.error?.rateLimit
        let limitLine = limit.flatMap { text.limitLine($0) }
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: limitLine ?? text.t("card.failed"))
                .font(Tokens.Typography.cardPrompt.font)
                .foregroundStyle(DeckColor.primary)
                .fixedSize(horizontal: false, vertical: true)
            if let message = family.error?.text, !message.isEmpty {
                Text(verbatim: text.secret(message))
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundStyle(DeckColor.secondary)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: Tokens.Radius.codeBox, style: .continuous).fill(Tokens.RGBA.white(0.06).color))
                    .padding(.top, 10)
            }
            if let rollup = family.rollup, rollup.total > 0, let ladder = family.ladder {
                HStack(spacing: 8) {
                    LadderView(ladder: ladder, rollup: rollup)
                    Text(verbatim: text.t("card.familyDone", ["done": rollup.done, "total": rollup.total, "failed": rollup.failed]))
                        .font(.system(size: 11.5))
                        .foregroundStyle(DeckColor.secondary)
                }
                .padding(.top, 10)
            }
            CardActions {
                DeckButton(title: text.t("btn.markRead"), key: "e", large: true) { model.readAndLeave(family) }
            } trailing: {
                DeckButton(title: text.t("btn.open"), key: "o", large: true) { model.openInBb(family.id) }
                DeckButton(title: text.t(limitLine != nil ? "btn.retryAfter" : "btn.retry"), key: "y", kind: .primary, large: true) {
                    model.retryAndLeave(family, afterReset: limitLine != nil)
                }
            }
        }
    }
}

extension DeckModel {
    /// `e` on a failure / result card: mark the family read (8 s ⌘Z) and go back.
    func readAndLeave(_ family: Family) {
        guard case .card(let target) = presenter.mode else { return }
        markRead([family.id] + family.members.map(\.id), leaving: target)
    }

    func retryAndLeave(_ family: Family, afterReset: Bool) {
        retry(family, afterReset: afterReset, leaving: .failure(family.id))
    }
}
