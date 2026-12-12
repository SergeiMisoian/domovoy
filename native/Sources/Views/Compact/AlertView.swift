import AppKit
import SwiftUI

// D3 Сигнал (§4.4). The header gives context, then the prompt or command takes
// the full width. Only the decisions offered by bb appear in the action row.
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
    private var offline: Bool { CompactEnv.isStale(store) }
    private var ink: CompactInk { CompactInk(increaseContrast: a11y.increaseContrast) }

    var body: some View {
        let style = Tokens.State.request(request.kind)
        let chips = presenting ? nil : chipOptions
        VStack(alignment: .leading, spacing: 0) {
            NeckHeader(symbol: style.symbol ?? "", color: style.color, word: strings.t(style.key),
                       tag: presenting ? nil : request.title.tag,
                       title: CompactCopy.title(request.title, project: request.project, presenting: presenting, strings: strings),
                       badge: request.provider == nil ? nil : request.providerName) {
                if presenting { CompactPresentingMark() }
                if total > 1 { pager }
                CompactChord(text: CompactCopy.chord(store.settings.hotkey))
            }
            .accessibilityElement(children: .contain)
            details
            AlertActionRow(acted: acted) { actionRow(chips: chips) }
                .padding(.top, CompactMetric.actionRowGap)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: openCard)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text(CompactCopy.withChord(strings.t("alert.answerKey"), hotkey: store.settings.hotkey)), openCard)
    }

    private var pager: some View {
        Button(action: nextPage) {
            HStack(spacing: 3) {
                Text(strings.t("pager", ["i": position + 1, "n": total]))
                    .compactStyle(Tokens.Typography.age)
                Image(systemName: Tokens.Symbol.expand).font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(ink.secondary)
            .frame(height: CompactMetric.eyebrowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(CompactPressStyle())
        .fixedSize()
        .accessibilityLabel(strings.t("a11y.alert.pager", ["i": position + 1, "n": total]))
    }

    // MARK: Lead and captions

    @ViewBuilder private var details: some View {
        switch request.kind {
        case .question:
            if let question = request.question?.questions.first {
                lead(CompactCopy.content(question.prompt, presenting: presenting, strings: strings), lines: 3)
                    .padding(.top, CompactMetric.leadGap)
            }
            if request.isHoisted, !presenting {
                context.padding(.top, CompactMetric.captionGap)
            }
        case .approval:
            approvalDetails
        case .plan:
            if let plan = request.plan {
                caption(strings.t("alert.planReady", ["n": plan.steps]))
                    .padding(.top, CompactMetric.captionGap)
                if let step = Self.firstStep(plan.markdown) {
                    lead(CompactCopy.content(step, presenting: presenting, strings: strings), lines: 2)
                        .padding(.top, 2)
                }
            }
        case .form, .unknown:
            caption(strings.t("card.generic"))
                .padding(.top, CompactMetric.captionGap)
            if let form = request.form, !form.title.isEmpty, !presenting {
                lead(form.title, lines: 1)
                    .padding(.top, 2)
            }
        }
    }

    private func lead(_ text: String, lines: Int) -> some View {
        Text(text)
            .compactStyle(request.kind == .question ? Tokens.Typography.cardPrompt : Tokens.Typography.optionLabel)
            .foregroundStyle(ink.primary)
            .lineLimit(lines)
            .truncationMode(.tail)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// A caption over the lead: what the box below is («Хочет выполнить команду», «План готов: 7 шагов»).
    private func caption(_ text: String) -> some View {
        Text(text)
            .compactStyle(Tokens.Typography.meta)
            .foregroundStyle(ink.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
    }

    /// Context: «из research: Judge eval harness › Прогон судей · партия 1» for a hoisted child (hidden while
    /// presenting), else the project — with the dusty project square either way.
    private var context: CompactContext {
        if let root = request.breadcrumb.first, !presenting {
            let chain = ([root] + request.breadcrumb.dropFirst().suffix(1)).map { crumb in
                crumb.title.tag.map { "\($0): \(crumb.title.text)" } ?? crumb.title.text
            }
            let text = CompactCopy.content(strings.t("row.from", ["root": chain.joined(separator: " › ")]),
                                           presenting: presenting, strings: strings)
            return CompactContext(mark: request.project.mark, text: text, truncation: .middle)
        }
        return CompactContext(mark: request.project.mark, text: request.project.name)
    }

    // MARK: Approval

    @ViewBuilder private var approvalDetails: some View {
        if let approval = request.approval {
            HStack(spacing: CompactMetric.actionGap) {
                caption(CompactCopy.content(approvalHeading(approval), presenting: presenting, strings: strings))
                    .layoutPriority(1)
                if !presenting {
                    CompactContext(mark: request.project.mark, text: request.project.name)
                }
            }
            .padding(.top, CompactMetric.captionGap)
            if let content = boxContent(approval) {
                codeBox(content)
                    .padding(.top, CompactMetric.leadGap)
            }
            if let danger = approval.danger, danger != .unknown {
                HStack(spacing: 6) {
                    CompactGlyph(symbol: Tokens.State.dangerSymbol, size: CompactMetric.smallGlyph,
                                 color: Tokens.Palette.coral.color)
                    Text(strings.t("card.danger", ["reason": strings.t("danger.\(danger.rawValue)")]))
                        .compactStyle(Tokens.Typography.meta)
                        .foregroundStyle(Tokens.Palette.coral.color)
                        .lineLimit(1)
                    if danger == .send { CompactOutbound() }
                }
                .padding(.top, 8)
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

    /// What the box shows: the command (≤ 2 lines, then «…») and cwd; or files / grants / the tool call's detail.
    /// Presenting mode: «Скрыто» and no footer.
    private func boxContent(_ approval: Approval) -> (text: String, footer: String?, mono: Bool)? {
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
        let text = CompactCopy.content(lines.joined(separator: "\n"), presenting: presenting, strings: strings)
        return (text, presenting ? nil : footer, mono && !presenting)
    }

    private func codeBox(_ content: (text: String, footer: String?, mono: Bool)) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(content.text)
                .compactStyle(content.mono ? Tokens.Typography.monoCommand : Tokens.Typography.resultLine)
                .foregroundStyle(ink.primary)
                .lineLimit(Tokens.Size.commandMaxLinesAlert)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
            if let footer = content.footer, !footer.isEmpty {
                Text(footer)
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
            .fill(Tokens.Palette.fillOption.color))
        .overlay {
            if a11y.increaseContrast {
                RoundedRectangle(cornerRadius: Tokens.Radius.codeBox, style: .continuous)
                    .strokeBorder(Tokens.Rim.highContrast.color, lineWidth: 1)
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

    // MARK: Action row

    /// Let SwiftUI test the actual fonts and available width. All chips must fit
    /// together or we show a single entry point to the full question instead.
    @ViewBuilder private func actionRow(chips: [QuestionOption]?) -> some View {
        if let chips, let question = request.question?.questions.first {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: CompactMetric.actionGap) {
                    ForEach(Array(chips.enumerated()), id: \.offset) { offset, option in
                        CompactChip(key: "\(offset + 1)", title: option.label, enabled: !offline) {
                            perform(.answer(requestId: request.id,
                                            answers: [question.id: AnswerValue(selected: [option.value])]),
                                    IntentBus.answerHold)
                        }
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                standardRow
            }
        } else {
            standardRow
        }
    }

    private var standardRow: some View {
        HStack(spacing: CompactMetric.actionGap) {
            if request.kind == .approval || (request.kind == .question && request.isHoisted) || presenting {
                Spacer(minLength: 0)
            } else {
                context.frame(maxWidth: .infinity, alignment: .leading)
            }
            actions
        }
    }

    /// Only offered decisions appear here. The primary action goes on the right.
    @ViewBuilder private var actions: some View {
        switch request.kind {
        case .question:
            CompactButton(title: strings.t("btn.reply"), kind: .primary, action: openCard)
        case .approval:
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
        case .plan:
            CompactButton(title: strings.t("alert.openPlan"), action: openCard)
            if request.plan != nil {
                CompactButton(title: strings.t("alert.approve"), kind: .primary, enabled: !offline) {
                    perform(.decide(requestId: request.id, decision: .allowOnce), nil)
                }
            }
        case .form, .unknown:
            CompactButton(title: strings.t("btn.open"), symbol: Tokens.Symbol.openInBb, enabled: !offline,
                          action: openInBb)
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
        let offline = CompactEnv.isStale(store)
        if let family = family {
            let style = Tokens.State.failed
            VStack(alignment: .leading, spacing: 0) {
                NeckHeader(symbol: style.symbol ?? "", color: style.color, word: strings.t(style.key),
                           tag: presenting ? nil : family.title.tag,
                           title: CompactCopy.title(family.title, project: family.project, presenting: presenting,
                                                    strings: strings),
                           badge: family.provider == nil ? nil : family.providerName) {
                    if presenting { CompactPresentingMark() }
                    CompactChord(text: CompactCopy.chord(store.settings.hotkey))
                }
                .accessibilityElement(children: .combine)
                Text(CompactCopy.content(reason(family), presenting: presenting, strings: strings))
                    .compactStyle(Tokens.Typography.resultLine)
                    .foregroundStyle(ink.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.top, CompactMetric.leadGap)
                AlertActionRow(acted: acted) {
                    HStack(spacing: CompactMetric.actionGap) {
                        CompactContext(mark: family.project.mark, text: family.project.name)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        CompactButton(title: strings.t("alert.open"), symbol: Tokens.Symbol.openInBb, enabled: !offline) {
                            CompactEnv.open(family.id, store: store, presenter: presenter)
                        }
                        let limit = family.error?.rateLimit
                        CompactButton(title: strings.t(limit?.resetsAt != nil ? "btn.retryAfter" : "btn.retry"),
                                      kind: .primary, enabled: !offline) {
                            perform(.retry(threadId: family.id, at: limit?.resetsAt))
                        }
                    }
                }
                .padding(.top, CompactMetric.actionRowGap)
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
/// then the result flash («Ответ отправлен», «Не получилось: …»). The row keeps its height either way.
struct AlertActionRow<Actions: View>: View {
    let acted: Bool
    var height: CGFloat = Tokens.Space.alertActionRowHeight
    @ViewBuilder var actions: Actions

    @Environment(Store.self) private var store
    @Environment(IntentBus.self) private var bus

    var body: some View {
        Group {
            if (acted && (bus.held != nil || store.flash != nil)) || store.flash?.key == "err.offline" {
                AlertFlashRow(fallbackKey: nil, height: height)
            } else {
                actions
            }
        }
        .frame(height: height)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The hold / result line: its glyph in the gutter, the words on the text column.
struct AlertFlashRow: View {
    var fallbackKey: String?
    var height: CGFloat = Tokens.Space.alertActionRowHeight

    @Environment(Store.self) private var store
    @Environment(Strings.self) private var strings
    @Environment(IntentBus.self) private var bus

    var body: some View {
        let flash = store.flash
        let held = bus.held != nil && flash?.isError != true
        let isError = flash?.isError == true && !held
        let key = held ? "ok.sending" : flash?.key ?? fallbackKey ?? ""
        let args: [String: Any] = held ? [:] : (flash?.args ?? [:])
        HStack(spacing: 0) {
            if !key.isEmpty {
                CompactGlyph(symbol: isError ? Tokens.State.dangerSymbol : held ? Tokens.Symbol.undo
                                : (Tokens.State.done.symbol ?? "checkmark.circle.fill"),
                             size: CompactMetric.smallGlyph,
                             color: (isError ? Tokens.Palette.coral : held ? Tokens.Palette.textSecondary
                                        : Tokens.Palette.mint).color)
                    .frame(width: CompactMetric.gutter)
                Text(store.presenting && isError && key == "err.generic" ? strings.t("row.hidden") : strings.t(key, args))
                    .compactStyle(Tokens.Typography.button)
                    .foregroundStyle((isError ? Tokens.Palette.coral : Tokens.Palette.textPrimary).color)
                    .lineLimit(1)
                    .padding(.leading, CompactMetric.gutterGap)
            }
            Spacer(minLength: 0)
        }
        .frame(height: height)
        .contentShape(Rectangle())
        .onTapGesture { if held { bus.undoHeld() } else if flash?.undoToken != nil { Task { _ = await bus.undo() } } }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(held || flash?.undoToken != nil ? .isButton : [])
    }
}
