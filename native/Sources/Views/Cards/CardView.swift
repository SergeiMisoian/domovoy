import SwiftUI

// SEAM: owned by WP-6 (native-views-deck+cards) — implement here.
// D7 Карточка (SPEC §4.8, §6.7): the layer inside the panel silhouette for one request (question, approval, plan,
// form), a failure or a result. Entry point used by StageRoot: `CardView(target:)`. Actions leave only through the
// IntentBus (`@Environment(IntentBus.self)`); ⏎ never approves; dangerous approvals need the 600 ms hold.
// WP-0 ships a text-only placeholder. TODO(WP-6): CardFrame (header, breadcrumb, pager, model line), QuestionCard
// (multi-select, multi-question), ApprovalCard (4 subjects + danger hold), PlanCard (Markdown subset), FailureCard
// (rate-limit variant), ResultCard, GenericCard, ReplyField, HoldButton.

struct CardView: View {
    let target: CardTarget

    @Environment(Store.self) private var store
    @Environment(Strings.self) private var strings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(header)
                .font(Tokens.Typography.sectionHeader.font)
                .foregroundStyle(Tokens.Palette.textSecondary.color)
            Text(prompt)
                .font(Tokens.Typography.cardPrompt.font)
                .foregroundStyle(Tokens.Palette.textPrimary.color)
                .lineLimit(Tokens.Size.cardPromptMaxLines)
        }
        .padding(Tokens.Space.panelInset)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: String {
        switch target {
        case .request(let id):
            guard let request = store.request(id) else { return strings.t("err.resolved") }
            let crumbs = ([request.project.name] + request.breadcrumb.map(\.title.text) + [request.title.text]).joined(separator: " › ")
            return "\(strings.t(Tokens.State.request(request.kind).key)) · \(crumbs)"
        case .result(let id): return "\(strings.t("kind.done")) · \(store.family(id)?.title.text ?? "")"
        case .failure(let id): return "\(strings.t("kind.failed")) · \(store.family(id)?.title.text ?? "")"
        }
    }

    private var prompt: String {
        switch target {
        case .request(let id):
            guard let request = store.request(id) else { return "" }
            if let q = request.question?.questions.first { return q.prompt }
            if let command = request.approval?.command { return command.text }
            if let plan = request.plan { return strings.t("alert.planReady", ["n": plan.steps]) }
            return strings.t("card.generic")
        case .result(let id): return store.family(id)?.result?.line ?? ""
        case .failure(let id): return store.family(id)?.error?.text ?? strings.t("card.failed")
        }
    }
}
