import SwiftUI

// Generic card (§6.7; WP-6): a plugin-defined or provider `<ns>/<name>` request, including MCP forms, in P0 — the title,
// «Этот запрос нужно открыть в bb» and «Открыть в bb» o (forms render in P1).

struct GenericCard: View {
    let request: Request
    let model: DeckModel
    let text: DeckText

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: title)
                .font(Tokens.Typography.cardPrompt.font)
                .foregroundStyle(DeckColor.primary)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: text.t("card.generic"))
                .font(.system(size: 12.5))
                .foregroundStyle(DeckColor.secondary)
                .padding(.top, 6)
            CardActions {
                CardLink(title: text.t("card.later"), key: "n", keyFirst: true) { model.later(request) }
            } trailing: {
                DeckButton(title: text.t("btn.open"), key: "o", kind: .primary, large: true) { model.openInBb(request.threadId) }
            }
        }
    }

    private var title: String {
        let form = request.form?.title ?? ""
        return form.isEmpty ? text.title(request.title, project: request.project) : text.secret(form)
    }
}
