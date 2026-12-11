import SwiftUI

// Plan card (§6.7; WP-6; 640 wide): a «7 шагов» chip and the plan file path, the Markdown subset in a scroll area of up
// to 380 pt, buttons «Утвердить план» y · «Доработать…» ⇧N (field) · «Продолжить планирование» n. Under the field:
// «План будет отклонён, а комментарий придёт агенту следующим сообщением.» Revision always resolves the plan
// (deny + send); an empty field with ↩ is «Продолжить планирование» (deny only).

struct PlanCard: View {
    let request: Request
    let draft: CardDraft
    let model: DeckModel
    let text: DeckText
    let bodyMax: CGFloat

    private var key: String { DeckModel.key(.request(request.id)) }

    var body: some View {
        let plan = request.plan
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(verbatim: text.t("card.planSteps", ["n": plan?.steps ?? 0]))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(DeckColor.primary)
                    .padding(.horizontal, 8)
                    .frame(height: DeckMetrics.chipHeight)
                    .background(RoundedRectangle(cornerRadius: Tokens.Radius.chip, style: .continuous).fill(Tokens.Palette.fillControl.color))
                if let path = plan?.path, !text.presenting {
                    Text(verbatim: path)
                        .font(Tokens.Typography.mono.font)
                        .foregroundStyle(DeckColor.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            FitOrScroll(maxHeight: bodyMax) {
                if text.presenting {
                    Text(verbatim: text.t("row.hidden")).font(.system(size: 12.5)).foregroundStyle(DeckColor.secondary)
                } else {
                    MarkdownView(markdown: plan?.markdown ?? "")
                }
            }
            .padding(.top, 12)
            if draft.field == .revise {
                ReplyField(placeholder: text.t("reply.placeholder"), symbol: Tokens.Symbol.edit, note: text.t("card.reviseNote"),
                           text: Binding(get: { model.draft(key).text }, set: { value in model.update(key) { $0.text = value } }),
                           onSubmit: { _ in model.revisePlan(request) },
                           onCancel: { model.update(key) { $0.field = nil } })
                    .padding(.top, 12)
            }
            CardActions {
                DeckButton(title: text.t("btn.keepPlanning"), key: "n", large: true) { model.decide(request, .deny, fromCard: true) }
            } trailing: {
                if draft.field != .revise {
                    DeckButton(title: text.t("btn.revise"), key: "⇧N", large: true) {
                        model.update(key) { $0.field = .revise; $0.text = "" }
                    }
                }
                DeckButton(title: text.t("btn.approvePlan"), key: "y", kind: .primary, large: true) {
                    model.decide(request, .allowOnce, fromCard: true)
                }
            }
        }
    }
}

extension DeckModel {
    /// ↩ in the revise field: text → revisePlan (deny + send); empty → keep planning (deny).
    func revisePlan(_ request: Request) {
        let key = Self.key(.request(request.id))
        let note = draft(key).text.trimmingCharacters(in: .whitespacesAndNewlines)
        update(key) { $0.field = nil }
        if note.isEmpty {
            decide(request, .deny, fromCard: true)
        } else {
            resolve(request, .revisePlan(requestId: request.id, text: note), held: false, fromCard: true)
        }
    }
}
