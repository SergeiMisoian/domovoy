import AppKit
import SwiftUI

// D3 Сигнал (SPEC §4.4): the neck body for one or more requests (pager) or a root failure.
//   Question  — «Вопрос» · tag · title · pager · ⌃⌥K; breadcrumb; the question (≤ 2 lines); chips 1…3 when a single
//               single-choice question has ≤ 3 short options that fit one line, else «Ответить · ⌃⌥K».
//   Approval  — «Разрешение» · tag · title · provider badge; «Хочет выполнить команду · ▪ project»; a mono box
//               (≤ 2 lines + cwd); the danger line; only offered decisions. Dangerous: no inline Allow, «Открыть,
//               чтобы разрешить» opens the card instead.
//   Plan      — «План готов: 7 шагов» plus the first step; «Открыть план» · «Утвердить».
//   Form      — «Этот запрос нужно открыть в bb»; «Открыть в bb».
//   Failure   — «Ход прервался: …» or the limit text; «Открыть» · «Повторить» («Повторить после сброса»).
// Buttons and chips act on the first click; a click on the body opens the card (D7); ⌘-click opens bb. Every action
// leaves through the IntentBus; a one-press answer is held 1.5 s with «Отправляется… ⌘Z — отменить».

struct AlertView: View {
    let ids: [String]
    let index: Int

    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(Strings.self) private var strings
    @Environment(IntentBus.self) private var bus
    @Environment(\.stageAccessibility) private var a11y

    /// The request this alert last acted on (its action row shows the hold / the flash instead of buttons).
    @State private var actedOn: String?

    var body: some View {
        let page = Self.page(ids: ids, index: index, store: store)
        Group {
            if let request = page.request {
                RequestAlertBody(request: request, position: page.position, total: ids.count, acted: actedOn == request.id,
                                 perform: { perform($0, for: request, hold: $1) },
                                 openCard: { openCard(request) },
                                 openInBb: { CompactEnv.open(request.threadId, store: store, presenter: presenter) },
                                 nextPage: { presenter.page(1) })
                    .id(request.id)
            } else {
                // Every request was answered (here or in bb): the presenter folds the alert; the flash stays meanwhile.
                AlertFlashRow(fallbackKey: FlashKey.answered.rawValue)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The request to show: the one at `index`, else the next one in `ids` that is still pending.
    @MainActor
    static func page(ids: [String], index: Int, store: Store) -> (request: Request?, position: Int) {
        if ids.indices.contains(index), let request = store.request(ids[index]) { return (request, index) }
        let order = Array(ids.indices.dropFirst(max(0, index))) + Array(ids.indices.prefix(max(0, index)))
        for position in order { if let request = store.request(ids[position]) { return (request, position) } }
        return (nil, index)
    }

    private func perform(_ intent: Intent, for request: Request, hold: Duration?) {
        if NSEvent.modifierFlags.contains(.command) {
            openCard(request)
            return
        }
        actedOn = request.id
        presenter.noteAction()
        guard !CompactEnv.isStale(store) else {
            store.showFlash("err.offline", isError: true)
            return
        }
        Task { _ = await bus.send(intent, hold: hold) }
    }

    /// A click on the body opens the card (D7); ⌘-click opens the thread in bb.
    private func openCard(_ request: Request) {
        if NSEvent.modifierFlags.contains(.command) {
            CompactEnv.open(request.threadId, store: store, presenter: presenter)
            return
        }
        presenter.open(.card(.request(request.id)), source: .click)
    }
}

// MARK: - One request

private struct RequestAlertBody: View {
    let request: Request
    let position: Int
    let total: Int
    let acted: Bool
    let perform: (Intent, Duration?) -> Void
    let openCard: () -> Void
    let openInBb: () -> Void
    let nextPage: () -> Void

    @Environment(Store.self) private var store
    @Environment(Strings.self) private var strings
    @Environment(\.stageAccessibility) private var a11y

    private var presenting: Bool { store.snap.state.presenting }
    private var ink: CompactInk { CompactInk(increaseContrast: a11y.increaseContrast) }
    private var chord: String { CompactCopy.chord(store.settings.hotkey) }

    var body: some View {
        let style = Tokens.State.request(request.kind)
        VStack(alignment: .leading, spacing: 0) {
            NeckHeader(symbol: style.symbol ?? "", color: style.color, word: strings.t(style.key),
                       tag: presenting ? nil : request.title.tag,
                       title: CompactCopy.title(request.title, project: request.project, presenting: presenting, strings: strings),
                       badge: request.provider == nil ? nil : request.providerName) {
                trailing
            }
            .accessibilityElement(children: .combine)
            details
            AlertActionRow(acted: acted) { actions }
                .padding(.top, 10)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: openCard)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text(strings.t("alert.answerKey")), openCard)
    }

    @ViewBuilder private var trailing: some View {
        if presenting { CompactPresentingMark() }
        if total > 1 {
            Button(action: nextPage) {
                HStack(spacing: 3) {
                    Text(strings.t("pager", ["i": position + 1, "n": total]))
                        .compactStyle(Tokens.Typography.age)
                    Image(systemName: Tokens.Symbol.expand).font(.system(size: 9, weight: .semibold))
                }
                .foregroundStyle(ink.tertiary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(strings.t("a11y.alert.pager", ["i": position + 1, "n": total]))
        }
        CompactKeycap(text: chord, ink: ink.secondary)
    }

    // MARK: Line 2 …

    @ViewBuilder private var details: some View {
        switch request.kind {
        case .question: questionDetails
        case .approval: approvalDetails
        case .plan: planDetails
        case .form, .unknown:
            Text(strings.t("card.generic"))
                .compactStyle(Tokens.Typography.meta)
                .foregroundStyle(ink.secondary)
                .lineLimit(1)
                .padding(.top, 4)
            if let form = request.form, !form.title.isEmpty, !presenting {
                Text(form.title)
                    .compactStyle(Tokens.Typography.resultLine)
                    .foregroundStyle(ink.primary)
                    .lineLimit(1)
                    .padding(.top, 2)
            }
        }
    }

    /// «из research: Judge eval harness › Прогон судей ›» for a hoisted child (hidden while presenting: the question
    /// line already says «Скрыто»).
    @ViewBuilder private var crumb: some View {
        if let root = request.breadcrumb.first, !presenting {
            let chain = ([root] + request.breadcrumb.dropFirst().suffix(1)).map { crumb in
                crumb.title.tag.map { "\($0): \(crumb.title.text)" } ?? crumb.title.text
            }
            Text(CompactCopy.content(strings.t("row.from", ["root": chain.joined(separator: " › ")]) + " ›",
                                     presenting: presenting, strings: strings))
                .compactStyle(Tokens.Typography.meta)
                .foregroundStyle(ink.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.top, 3)
        }
    }

    @ViewBuilder private var questionDetails: some View {
        crumb
        if let question = request.question?.questions.first {
            Text(CompactCopy.content(question.prompt, presenting: presenting, strings: strings))
                .compactStyle(Tokens.Typography.resultLine)
                .foregroundStyle(ink.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, request.isHoisted && !presenting ? 2 : 4)
        }
    }

    @ViewBuilder private var approvalDetails: some View {
        if let approval = request.approval {
            HStack(spacing: 5) {
                Text(CompactCopy.content(approvalHeading(approval), presenting: presenting, strings: strings)).lineLimit(1)
                Text("·")
                CompactProjectMark(mark: request.project.mark)
                Text(request.project.name).lineLimit(1)
            }
            .compactStyle(Tokens.Typography.meta)
            .foregroundStyle(ink.secondary)
            .padding(.top, 3)
            if let box = approvalBox(approval) {
                box.padding(.top, 6)
            }
            if let danger = approval.danger, danger != .unknown {
                HStack(spacing: 5) {
                    CompactGlyph(symbol: Tokens.State.dangerSymbol, size: CompactMetric.smallGlyph,
                                 color: Tokens.Palette.coral.color)
                    Text(strings.t("card.danger", ["reason": strings.t("danger.\(danger.rawValue)")]))
                        .compactStyle(Tokens.Typography.meta)
                        .foregroundStyle(Tokens.Palette.coral.color)
                        .lineLimit(1)
                    if danger == .send { CompactOutbound() }
                }
                .padding(.top, 6)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func approvalHeading(_ approval: Approval) -> String {
        switch approval.subject {
        case .command: return strings.t("card.cmd")
        case .fileChange: return strings.t("card.files", ["n": approval.files?.count ?? 0])
        case .permissionGrant: return strings.t("card.grant")
        case .toolUse:
            let tool = approval.tool
            return strings.t("card.tool", ["service": tool?.service ?? "", "tool": tool?.label ?? tool?.tool ?? ""])
        case .unknown: return strings.t("card.generic")
        }
    }

    /// The mono box: the command (≤ 2 lines, then «…») and cwd; or files / grants / the tool call's detail.
    private func approvalBox(_ approval: Approval) -> AnyView? {
        var lines: [String] = []
        var footer: String?
        var mono = true
        switch approval.subject {
        case .command:
            guard let command = approval.command else { return nil }
            lines = [command.text]
            footer = command.cwd
        case .fileChange:
            let files = approval.files ?? []
            lines = files.prefix(2).map { file in
                let counts = [file.plus.map { "+\($0)" }, file.minus.map { "−\($0)" }].compactMap { $0 }.joined(separator: " ")
                return counts.isEmpty ? file.path : "\(file.path)  \(counts)"
            }
            if files.count > 2 { footer = strings.t("peek.more", ["n": files.count - 2]) }
        case .permissionGrant:
            guard let grant = approval.grant else { return nil }
            lines = grant.read.prefix(1).map { strings.t("card.grant.read", ["path": $0]) }
                + grant.write.prefix(1).map { strings.t("card.grant.write", ["path": $0]) }
                + (grant.network ? [strings.t("card.grant.net")] : [])
        case .toolUse:
            guard let detail = approval.tool?.detail, !detail.isEmpty else { return nil }
            lines = [detail]
            mono = false
        case .unknown:
            return nil
        }
        guard !lines.isEmpty else { return nil }
        let body = CompactCopy.content(lines.joined(separator: "\n"), presenting: presenting, strings: strings)
        let cwd = presenting ? nil : footer
        return AnyView(
            VStack(alignment: .leading, spacing: 2) {
                Text(body)
                    .compactStyle(mono && !presenting ? Tokens.Typography.monoCommand : Tokens.Typography.resultLine)
                    .foregroundStyle(ink.primary)
                    .lineLimit(Tokens.Size.commandMaxLinesAlert)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                if let cwd, !cwd.isEmpty {
                    Text(cwd)
                        .compactStyle(Tokens.Typography.mono)
                        .foregroundStyle(ink.tertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Tokens.Radius.codeBox, style: .continuous)
                .fill(Tokens.RGBA.white(0.06).color))
        )
    }

    @ViewBuilder private var planDetails: some View {
        if let plan = request.plan {
            Text(strings.t("alert.planReady", ["n": plan.steps]))
                .compactStyle(Tokens.Typography.meta)
                .foregroundStyle(ink.secondary)
                .lineLimit(1)
                .padding(.top, 3)
            if let step = Self.firstStep(plan.markdown) {
                Text(CompactCopy.content(step, presenting: presenting, strings: strings))
                    .compactStyle(Tokens.Typography.resultLine)
                    .foregroundStyle(ink.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
    }

    /// The first list item of the plan, Markdown stripped: «1. Вынести ключ OpenRouter в .env.local …».
    static func firstStep(_ markdown: String) -> String? {
        for raw in markdown.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            var number: String?
            var rest: Substring?
            if let dot = line.firstIndex(where: { $0 == "." || $0 == ")" }), line[..<dot].allSatisfy(\.isNumber),
               !line[..<dot].isEmpty {
                number = String(line[..<dot])
                rest = line[line.index(after: dot)...]
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                rest = line.dropFirst(2)
            }
            guard let rest else { continue }
            let text = rest.replacingOccurrences(of: "`", with: "").replacingOccurrences(of: "**", with: "")
                .trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            return number.map { "\($0). \(text)" } ?? text
        }
        return nil
    }

    // MARK: Actions

    @ViewBuilder private var actions: some View {
        let offline = CompactEnv.isStale(store)
        switch request.kind {
        case .question:
            if let options = chipOptions, !presenting, let question = request.question?.questions.first {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        ForEach(Array(options.enumerated()), id: \.offset) { offset, option in
                            CompactChip(key: "\(offset + 1)", title: option.label, enabled: !offline) {
                                perform(.answer(requestId: request.id,
                                                answers: [question.id: AnswerValue(selected: [option.value])]),
                                        IntentBus.answerHold)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    answerButton
                }
            } else {
                answerButton
            }
        case .approval:
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                let approval = request.approval
                let offered = approval?.offered ?? []
                if offered.contains(.deny) {
                    CompactButton(title: strings.t("btn.deny"), enabled: !offline) {
                        perform(.decide(requestId: request.id, decision: .deny), nil)
                    }
                }
                if approval?.isDangerous == true && (offered.contains(.allowOnce) || offered.contains(.allowForSession)) {
                    CompactButton(title: strings.t("alert.openToAllow"), symbol: Tokens.Symbol.openInBb, action: openCard)
                } else {
                    if offered.contains(.allowForSession) {
                        CompactButton(title: strings.t("btn.session"), enabled: !offline) {
                            perform(.decide(requestId: request.id, decision: .allowForSession), nil)
                        }
                    }
                    if offered.contains(.allowOnce) {
                        CompactButton(title: strings.t("btn.allow"), kind: .primary, enabled: !offline) {
                            perform(.decide(requestId: request.id, decision: .allowOnce), nil)
                        }
                    }
                }
            }
        case .plan:
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                CompactButton(title: strings.t("alert.openPlan"), action: openCard)
                if request.plan != nil {
                    CompactButton(title: strings.t("alert.approve"), kind: .primary, enabled: !offline) {
                        perform(.decide(requestId: request.id, decision: .allowOnce), nil)
                    }
                }
            }
        case .form, .unknown:
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                CompactButton(title: strings.t("btn.open"), symbol: Tokens.Symbol.openInBb, enabled: !offline,
                              action: openInBb)
            }
        }
    }

    private var answerButton: some View {
        HStack(spacing: 6) {
            Spacer(minLength: 0)
            CompactButton(title: CompactCopy.withChord(strings.t("alert.answerKey"), hotkey: store.settings.hotkey),
                          action: openCard)
        }
    }

    /// Chips only for one single-choice question with ≤ 3 options of ≤ 24 characters (§4.4).
    private var chipOptions: [QuestionOption]? {
        guard let questions = request.question?.questions, questions.count == 1, let question = questions.first,
              !question.multiSelect, (1...Tokens.Size.chipMaxOptions).contains(question.options.count),
              question.options.allSatisfy({ $0.label.count <= Tokens.Size.chipMaxCharacters }) else { return nil }
        return question.options
    }
}

// MARK: - Root failure (§4.4 «Сбой»)

struct FailureAlertView: View {
    let transientId: String

    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(Strings.self) private var strings
    @Environment(IntentBus.self) private var bus
    @Environment(\.stageAccessibility) private var a11y

    @State private var acted = false

    var body: some View {
        let ink = CompactInk(increaseContrast: a11y.increaseContrast)
        let presenting = store.snap.state.presenting
        if let family = family {
            let style = Tokens.State.failed
            VStack(alignment: .leading, spacing: 0) {
                NeckHeader(symbol: style.symbol ?? "", color: style.color, word: strings.t(style.key),
                           tag: presenting ? nil : family.title.tag,
                           title: CompactCopy.title(family.title, project: family.project, presenting: presenting,
                                                    strings: strings),
                           badge: family.provider == nil ? nil : family.providerName) {
                    if presenting { CompactPresentingMark() }
                    CompactKeycap(text: CompactCopy.chord(store.settings.hotkey), ink: ink.secondary)
                }
                .accessibilityElement(children: .combine)
                Text(CompactCopy.content(reason(family), presenting: presenting, strings: strings))
                    .compactStyle(Tokens.Typography.meta)
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .padding(.top, 4)
                AlertActionRow(acted: acted) {
                    HStack(spacing: 6) {
                        Spacer(minLength: 0)
                        CompactButton(title: strings.t("alert.open"), symbol: Tokens.Symbol.openInBb,
                                      enabled: !CompactEnv.isStale(store)) {
                            CompactEnv.open(family.id, store: store, presenter: presenter)
                        }
                        let limit = family.error?.rateLimit
                        CompactButton(title: strings.t(limit?.resetsAt != nil ? "btn.retryAfter" : "btn.retry"),
                                      kind: .primary, enabled: !CompactEnv.isStale(store)) {
                            perform(.retry(threadId: family.id, at: limit?.resetsAt))
                        }
                    }
                }
                .padding(.top, 10)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if NSEvent.modifierFlags.contains(.command) { CompactEnv.open(family.id, store: store, presenter: presenter); return }
                presenter.open(.card(.failure(family.id)), source: .click)
            }
            .accessibilityElement(children: .contain)
        } else {
            AlertFlashRow(fallbackKey: FlashKey.retrying.rawValue)
        }
    }

    private var family: Family? {
        guard case .failure(let familyId, _, _)? = presenter.transient(transientId)?.kind else { return nil }
        return store.family(familyId)
    }

    /// «Ход прервался: {reason}», or «Лимит Codex — сброс в 19:10» for a rate limit.
    private func reason(_ family: Family) -> String {
        guard let error = family.error else { return strings.t("card.failed") }
        if let limit = error.rateLimit, let reset = limit.resetsAt?.date {
            return strings.t("card.limit", ["provider": limit.provider, "time": Format.clock(reset)])
        }
        let text = error.text.replacingOccurrences(of: "\n", with: " ")
        return strings.t("alert.failed", ["reason": text])
    }

    private func perform(_ intent: Intent) {
        if NSEvent.modifierFlags.contains(.command), let family {
            CompactEnv.open(family.id, store: store, presenter: presenter)
            return
        }
        acted = true
        presenter.noteAction()
        guard !CompactEnv.isStale(store) else {
            store.showFlash("err.offline", isError: true)
            return
        }
        Task { _ = await bus.send(intent, hold: nil) }
    }
}

// MARK: - Action row: buttons, or the hold / flash after an action

/// After an action the row shows «Отправляется… ⌘Z — отменить» while the intent is held (a click cancels it),
/// then the result flash («Ответ отправлен», «Не получилось: …»).
struct AlertActionRow<Actions: View>: View {
    let acted: Bool
    @ViewBuilder var actions: Actions

    @Environment(Store.self) private var store
    @Environment(IntentBus.self) private var bus

    var body: some View {
        Group {
            if (acted && (bus.held != nil || store.flash != nil)) || store.flash?.key == "err.offline" {
                AlertFlashRow(fallbackKey: nil)
            } else {
                actions
            }
        }
        .frame(height: Tokens.Space.alertActionRowHeight)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct AlertFlashRow: View {
    var fallbackKey: String?

    @Environment(Store.self) private var store
    @Environment(Strings.self) private var strings
    @Environment(IntentBus.self) private var bus

    var body: some View {
        let flash = store.flash
        let held = bus.held != nil && flash?.isError != true
        let isError = flash?.isError == true && !held
        let key = held ? "ok.sending" : flash?.key ?? fallbackKey ?? ""
        let args: [String: Any] = held ? [:] : (flash?.args ?? [:])
        HStack(spacing: 6) {
            if !key.isEmpty {
                CompactGlyph(symbol: isError ? Tokens.State.dangerSymbol : held ? Tokens.Symbol.undo
                                : (Tokens.State.done.symbol ?? "checkmark.circle.fill"),
                             size: CompactMetric.smallGlyph,
                             color: (isError ? Tokens.Palette.coral : held ? Tokens.Palette.textSecondary
                                        : Tokens.Palette.mint).color)
                Text(store.presenting && isError && key == "err.generic" ? strings.t("row.hidden") : strings.t(key, args))
                    .compactStyle(Tokens.Typography.button)
                    .foregroundStyle((isError ? Tokens.Palette.coral : Tokens.Palette.textPrimary).color)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(height: Tokens.Space.alertActionRowHeight)
        .contentShape(Rectangle())
        .onTapGesture { if held { bus.undoHeld() } else if flash?.undoToken != nil { Task { _ = await bus.undo() } } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(held || flash?.undoToken != nil ? .isButton : [])
    }
}
