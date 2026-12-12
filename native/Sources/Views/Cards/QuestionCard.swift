import SwiftUI

// Question card (§6.7). Options share a surface, with one column for shortcuts.
// Rows expand to fit translations and descriptions inside the scrolling body.
// One single-choice question submits on the first digit / click, held 1.5 s («Отправляется… ⌘Z»).

struct QuestionCard: View {
    let request: Request
    let draft: CardDraft
    let model: DeckModel
    let text: DeckText
    let bodyMax: CGFloat

    @Environment(\.deckKeyHints) private var hints

    private var questions: [Question] { request.question?.questions ?? [] }
    private var step: Int { min(draft.question, max(0, questions.count - 1)) }
    private var key: String { DeckModel.key(.request(request.id)) }

    var body: some View {
        if let question = questions.indices.contains(step) ? questions[step] : nil {
            VStack(alignment: .leading, spacing: 0) {
                if questions.count > 1 { stepper }
                ScrollViewReader { scroll in
                    FitOrScroll(maxHeight: bodyMax) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: text.secret(question.prompt))
                                .font(Tokens.Typography.cardPrompt.font)
                                .lineSpacing(Tokens.Typography.cardPrompt.lineSpacing)
                                .foregroundStyle(DeckColor.primary)
                                .fixedSize(horizontal: false, vertical: true)
                            if !question.options.isEmpty {
                                VStack(spacing: 0) {
                                    ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                                        if index > 0 {
                                            DeckSeparator().padding(.leading, OptionRow.textInset)
                                        }
                                        OptionRow(index: index, option: option, text: text,
                                                  focused: draft.focus == index,
                                                  multiSelect: question.multiSelect,
                                                  picked: question.multiSelect && picked(question).contains(option.value)) {
                                            model.chooseOption(request, index: index)
                                        }
                                        .id(index)
                                    }
                                }
                                .background(Tokens.Palette.fillOption.color)
                                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous))
                                .padding(.top, 14)
                            }
                        }
                    }
                    .onChange(of: draft.focus, initial: true) { _, focus in
                        if let focus { scroll.scrollTo(focus) }
                    }
                }
                .id(question.id)
                if question.allowFreeText { ownAnswer(question).padding(.top, 8) }
                if draft.required {
                    Text(verbatim: text.t("card.required"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(DeckColor.coral)
                        .padding(.top, 8)
                }
                CardActions {
                    CardLink(title: text.t("card.later"), key: "n", keyFirst: true) { model.later(request) }
                } trailing: {
                    CardLink(title: text.t("btn.open"), key: "o") { model.openInBb(request.threadId) }
                    if needsSubmit(question) {
                        DeckButton(title: submitTitle, key: "↩", kind: .primary, large: true) { model.submitStep(request) }
                            .padding(.leading, 6)
                    }
                }
            }
        }
    }

    private func picked(_ question: Question) -> [String] { draft.selected[question.id] ?? [] }

    /// A visible submit / next button: multi-select, multi-question, or a typed own answer.
    private func needsSubmit(_ question: Question) -> Bool {
        questions.count > 1 || question.multiSelect || !(draft.freeText[question.id] ?? "").isEmpty
    }

    private var submitTitle: String {
        if questions.count > 1 { return text.t(step < questions.count - 1 ? "card.next" : "card.submitAll") }
        return text.t("btn.reply")
    }

    /// Dots and «Вопрос 2 из 3».
    private var stepper: some View {
        HStack(spacing: 5) {
            ForEach(questions.indices, id: \.self) { index in
                Circle()
                    .fill(index == step ? DeckColor.primary : (index < step ? text.ink.secondary : Tokens.RGBA.white(0.2).color))
                    .frame(width: 5, height: 5)
            }
            Text(verbatim: text.t("card.questionOf", ["i": step + 1, "n": questions.count]))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(text.ink.tertiary)
                .padding(.leading, 4)
        }
        .frame(height: 16)
        .padding(.bottom, 6)
    }

    @ViewBuilder private func ownAnswer(_ question: Question) -> some View {
        if draft.field == .ownAnswer {
            ReplyField(placeholder: text.t("card.ownAnswer"), symbol: Tokens.Symbol.edit,
                       text: Binding(get: { model.draft(key).text }, set: { value in model.update(key) { $0.text = value } }),
                       onSubmit: { _ in model.commitOwnAnswer(request) },
                       onCancel: { model.update(key) { $0.field = nil } })
        } else {
            Button {
                model.update(key) { $0.field = .ownAnswer; $0.text = $0.freeText[question.id] ?? "" }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: Tokens.Symbol.edit).font(.system(size: 12)).foregroundStyle(text.ink.tertiary)
                    let typed = draft.freeText[question.id] ?? ""
                    Text(verbatim: typed.isEmpty ? text.t("card.ownAnswer") : typed)
                        .font(.system(size: 12))
                        .foregroundStyle(typed.isEmpty ? text.ink.tertiary : DeckColor.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if hints { ShortcutHint(label: "r") }
                }
                .padding(.horizontal, 10)
                .frame(height: Tokens.Size.fieldHeight)
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.button, style: .continuous)
                    .fill(Tokens.RGBA.white(0.035).color)
                    .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.button, style: .continuous)
                        .strokeBorder(Tokens.RGBA.white(0.10).color, lineWidth: 1)))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// One option: keycap · label / description.
struct OptionRow: View {
    let index: Int
    let option: QuestionOption
    let text: DeckText
    let focused: Bool
    let multiSelect: Bool
    let picked: Bool
    let action: () -> Void

    @Environment(\.deckOffline) private var offline

    @State private var hovered = false

    private static let inset: CGFloat = 12
    private static let gap: CGFloat = 10
    static let textInset = inset + Tokens.Size.optionKeycap + gap

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.row, style: .continuous)
        Button(action: action) {
            HStack(spacing: Self.gap) {
                Text(verbatim: "\(index + 1)")
                    .font(Tokens.Typography.bandLabel.font.monospacedDigit())
                    .foregroundStyle(DeckColor.amber)
                    .frame(width: Tokens.Size.optionKeycap)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: text.secret(option.label))
                        .font(Tokens.Typography.optionLabel.font)
                        .foregroundStyle(DeckColor.primary)
                    if let description = option.description, !description.isEmpty {
                        Text(verbatim: text.secret(description))
                            .font(Tokens.Typography.optionDescription.font)
                            .foregroundStyle(text.ink.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                if multiSelect {
                    Image(systemName: picked ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(picked ? DeckColor.amber : text.ink.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, Self.inset)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: Tokens.Size.optionHeight)
            .background(fill)
            .overlay(shape.strokeBorder(focused ? Tokens.Palette.rimOptionFocused.color : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .opacity(offline ? 0.4 : 1)
        .accessibilityLabel(Text(verbatim: "\(index + 1). \(text.secret(option.label))"))
        .accessibilityHint(Text(verbatim: option.description.map(text.secret) ?? ""))
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    private var fill: Color {
        if picked { return Tokens.Palette.fillOptionSelected.color }
        if focused || hovered { return Tokens.Palette.fillOptionFocused.color }
        return .clear
    }
}

// MARK: - Question logic

extension DeckModel {
    /// A digit or chip on a single single-choice question: answer at once, held 1.5 s.
    func answerOption(_ request: Request, index: Int, fromCard: Bool) {
        guard let questions = request.question?.questions, questions.count == 1, let question = questions.first,
              question.options.indices.contains(index) else { return }
        let answers = [question.id: AnswerValue(selected: [question.options[index].value])]
        resolve(request, .answer(requestId: request.id, answers: answers), held: true, fromCard: fromCard)
    }

    /// A digit / click in the card: multi-select toggles; single choice picks (and submits or moves on).
    func chooseOption(_ request: Request, index: Int) {
        let key = Self.key(.request(request.id))
        guard let questions = request.question?.questions, !questions.isEmpty else { return }
        let step = min(draft(key).question, questions.count - 1)
        let question = questions[step]
        guard question.options.indices.contains(index) else { return }
        let value = question.options[index].value
        if question.multiSelect {
            update(key) { draft in
                var picked = draft.selected[question.id] ?? []
                if let at = picked.firstIndex(of: value) { picked.remove(at: at) } else { picked.append(value) }
                draft.selected[question.id] = picked
                draft.focus = index
                draft.required = false
            }
            return
        }
        update(key) { draft in
            draft.freeText[question.id] = nil
            draft.selected[question.id] = [value]
            draft.focus = index
            draft.required = false
        }
        if questions.count == 1 {
            answerOption(request, index: index, fromCard: true)
        } else {
            submitStep(request)
        }
    }

    /// ↩ / «Далее» / «Ответить на всё»: validates the step, moves on or submits every answer (held 1.5 s).
    func submitStep(_ request: Request) {
        let key = Self.key(.request(request.id))
        guard let questions = request.question?.questions, !questions.isEmpty else { return }
        var draft = self.draft(key)
        let step = min(draft.question, questions.count - 1)
        let question = questions[step]
        let free = (draft.freeText[question.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if free.isEmpty, let focus = draft.focus, (draft.selected[question.id] ?? []).isEmpty, !question.multiSelect,
           question.options.indices.contains(focus) {
            draft.selected[question.id] = [question.options[focus].value]
        }
        let empty = (draft.selected[question.id] ?? []).isEmpty && free.isEmpty
        if question.required && empty {
            draft.required = true
            drafts[key] = draft
            return
        }
        draft.required = false
        if step < questions.count - 1 {
            draft.question = step + 1
            draft.focus = nil
            draft.field = nil
            drafts[key] = draft
            return
        }
        drafts[key] = draft
        var answers: [String: AnswerValue] = [:]
        for q in questions {
            let free = (draft.freeText[q.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            answers[q.id] = AnswerValue(selected: draft.selected[q.id] ?? [], freeText: free.isEmpty ? nil : free)
        }
        resolve(request, .answer(requestId: request.id, answers: answers), held: true, fromCard: true)
    }

    /// ↩ in «Свой ответ…»: keep the text for this question, then move on / submit.
    func commitOwnAnswer(_ request: Request) {
        let key = Self.key(.request(request.id))
        guard let questions = request.question?.questions, !questions.isEmpty else { return }
        let step = min(draft(key).question, questions.count - 1)
        let question = questions[step]
        update(key) { draft in
            draft.focus = nil
            draft.freeText[question.id] = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.field = nil
            if !question.multiSelect, !draft.text.isEmpty { draft.selected[question.id] = [] }
        }
        submitStep(request)
    }

    /// «Позже» (n): leave it pending and move on.
    func later(_ request: Request) {
        if let next = pendingRequests.first(where: { $0.id != request.id }) {
            openCard(.request(next.id))
        } else {
            leaveCard()
        }
    }

    /// j / k over the options of the current question.
    func focusOption(_ request: Request, step delta: Int) {
        let key = Self.key(.request(request.id))
        guard let questions = request.question?.questions, !questions.isEmpty else { return }
        let count = questions[min(draft(key).question, questions.count - 1)].options.count
        guard count > 0 else { return }
        update(key) { draft in
            if let focus = draft.focus {
                draft.focus = max(0, min(count - 1, focus + delta))
            } else {
                draft.focus = delta >= 0 ? 0 : count - 1
            }
        }
    }
}
