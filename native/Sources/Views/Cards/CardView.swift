import SwiftUI

// D7 Карточка (SPEC §4.8, §6.7) — owned by WP-6 (native-views-deck+cards). Entry point used by StageRoot:
// `CardView(target:)`: a layer inside the panel silhouette for one request (question, approval, plan, form), a failed
// family or a result. Header: back «‹ Все» (when opened from the panel), the kind glyph, kind and title, the
// pager «1 из 3 ‹ ›», open-in-bb; the path and «Codex · gpt-5.5 high · ждёт 3 мин». Actions leave only through the
// IntentBus; ↩ never approves; dangerous approvals need the 600 ms hold. Width 600 (plan 640); the height follows
// the content (reported through `StageContentHeightKey`, band excluded), capped like the panel; long bodies scroll.

struct CardView: View {
    let target: CardTarget

    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(Strings.self) private var strings
    @Environment(IntentBus.self) private var bus
    @Environment(\.viewportReporter) private var viewport
    @Environment(\.stageAccessibility) private var accessibility
    @Environment(\.stageGeometry) private var geometry

    var body: some View {
        let model = DeckModel.attach(presenter: presenter, store: store, bus: bus, strings: strings)
        let text = DeckText(strings: strings, store: store, increaseContrast: accessibility.increaseContrast)
        let isPlan = target.requestId.flatMap { model.request($0) }?.kind == .plan
        let width = isPlan ? Tokens.Geometry.planCardWidth : geometry.panelWidth
        let band = geometry.hasNotch ? geometry.bandHeight : 0
        let inlineBand = geometry.hasNotch ? 0 : DeckMetrics.buttonLarge
        let maxContent = max(120, geometry.panelMaxHeight - band - inlineBand)
        VStack(alignment: .leading, spacing: 0) {
            BandView(model: model, text: text, width: width, notchWidth: geometry.hasNotch ? geometry.notch.width : 0,
                     height: band > 0 ? band : inlineBand)
            CardFrame(target: target, model: model, text: text, maxHeight: maxContent)
                .frame(width: width)
        }
        .frame(width: width, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, -band)
        .background(GeometryReader { proxy in
            Color.clear.preference(key: StageContentHeightKey.self, value: proxy.size.height)
        })
        .environment(\.deckKeyHints, presenter.keyHints)
        .environment(\.deckOffline, model.offline)
        .onDisappear { model.cancelHold() }
        .onChange(of: target) { model.cancelHold() }
        .onChange(of: model.offline || store.presenting) { model.cancelHold() }
        .task(id: target) {
            viewport?.report(Viewport(surface: .card, familyIds: familyIds(model), expanded: nil,
                                         cardRequestId: target.requestId,
                                         resultFamilyId: { if case .result(let id) = target { return id }; return nil }()))
        }
    }

    private func familyIds(_ model: DeckModel) -> [String] {
        switch target {
        case .request(let id): return model.request(id).map { [$0.familyId] } ?? []
        case .conversation(let id, _), .result(let id), .failure(let id): return [id]
        }
    }
}

/// Header + body + the coral error line.
struct CardFrame: View {
    let target: CardTarget
    let model: DeckModel
    let text: DeckText
    let maxHeight: CGFloat

    var body: some View {
        let key = DeckModel.key(target)
        let draft = model.draft(key)
        VStack(alignment: .leading, spacing: 0) {
            CardHeader(target: target, model: model, text: text, confirmed: draft.confirmed)
                .padding(.top, DeckMetrics.cardHeaderLead)
            if text.presenting {
                Text(verbatim: text.t("row.hidden"))
                    .font(Tokens.Typography.cardPrompt.font)
                    .foregroundStyle(text.ink.secondary)
                    .padding(.top, 12)
            } else {
                content(draft: draft)
                    .disabled(draft.busy || draft.confirmed)
                    .padding(.top, 12)
            }
            if let error = draft.error, !text.presenting {
                HStack(spacing: 6) {
                    Image(systemName: Tokens.State.dangerSymbol).font(.system(size: 11))
                    Text(verbatim: error).font(.system(size: 11.5)).lineLimit(2)
                }
                .foregroundStyle(DeckColor.coral)
                .padding(.top, 8)
            } else if case .request(let id) = target, model.store.request(id) == nil, !model.answered.contains(id) {
                // Answered or withdrawn in bb while the card was open (P0-32).
                Text(verbatim: text.t("err.resolved"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(DeckColor.coral)
                    .padding(.top, 8)
            }
        }
        .contentShape(Rectangle())
        .highPriorityGesture(TapGesture().modifiers(.command).onEnded {
            switch target {
            case .request(let id):
                if let thread = model.request(id)?.threadId { model.openInBb(thread) }
            case .conversation(_, let id), .result(let id), .failure(let id): model.openInBb(id)
            }
        })
        .padding(.horizontal, Tokens.Space.panelInset)
        .padding(.bottom, draft.confirmed && !model.presenter.reduceMotion ? 14 - Tokens.Motion.answerSquash : 14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(maxHeight: maxHeight, alignment: .top)
        .animation(model.presenter.reduceMotion ? nil : .easeInOut(duration: Tokens.Motion.answerSquashDuration),
                   value: draft.confirmed)
    }

    /// Allow for the header with a two-line title, the insets, actions and reply field.
    private var bodyMax: CGFloat { max(80, maxHeight - 68 - 26 - 110) }

    @ViewBuilder private func content(draft: CardDraft) -> some View {
        switch target {
        case .request(let id):
            if let request = model.request(id) {
                switch request.kind {
                case .question:
                    QuestionCard(request: request, draft: draft, model: model, text: text, bodyMax: bodyMax)
                case .approval:
                    ApprovalCard(request: request, draft: draft, model: model, text: text, bodyMax: bodyMax)
                case .plan:
                    PlanCard(request: request, draft: draft, model: model, text: text, bodyMax: min(Tokens.Size.planScrollMax, bodyMax))
                case .form, .unknown:
                    GenericCard(request: request, model: model, text: text)
                }
            } else {
                Text(verbatim: text.t("err.resolved"))
                    .font(Tokens.Typography.cardPrompt.font)
                    .foregroundStyle(text.ink.secondary)
            }
        case .conversation(let familyId, let threadId):
            ConversationBody(familyId: familyId, threadId: threadId, model: model, text: text, bodyMax: bodyMax)
                .id(threadId)
        case .result(let id):
            if let family = model.store.family(id) {
                ResultCard(family: family, draft: draft, model: model, text: text, bodyMax: bodyMax)
            }
        case .failure(let id):
            if let family = model.store.family(id) {
                FailureCard(family: family, model: model, text: text)
            }
        }
    }
}

/// «‹ Все · ? Вопрос · ▪ Alpina AI › research: Judge eval harness › Судья r1 · таймаут ····· 1 из 2 ‹ › ⧉».
struct CardHeader: View {
    let target: CardTarget
    let model: DeckModel
    let text: DeckText
    let confirmed: Bool

    private var request: Request? {
        if case .conversation(_, let thread) = target {
            return model.pendingRequests.first { $0.threadId == thread }
        }
        return target.requestId.flatMap { model.request($0) }
    }

    private var inConversation: Bool {
        if case .conversation = target { return true }
        return false
    }
    private var family: Family? {
        switch target {
        case .request(let id): return model.request(id).flatMap { model.store.family($0.familyId) }
        case .conversation(let id, _), .result(let id), .failure(let id): return model.store.family(id)
        }
    }

    private var conversationState: FamilyState {
        guard case .conversation(_, let thread) = target else { return .unknown }
        return request == nil ? family?.conversationState(thread) ?? .unknown : .needs
    }

    private var style: Tokens.StateStyle {
        if confirmed { return Tokens.State.done }
        switch target {
        case .conversation: return Tokens.State.family(conversationState)
        case .request: return Tokens.State.request(request?.kind ?? .form)
        case .result: return Tokens.State.done
        case .failure: return Tokens.State.failed
        }
    }

    var body: some View {
        let member = family?.members.first(where: { $0.id == threadId })
        let project = request?.project ?? member?.project ?? family?.project
        let title = request.map { text.title($0.title, project: $0.project) }
            ?? member.map { text.title($0.title, project: project) }
            ?? family.map { text.title($0.title, project: $0.project) } ?? ""
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if model.presenter.cardFromPanel || inConversation {
                    Button {
                        if model.presenter.cardFromPanel { model.leaveCard() }
                        else { model.presenter.open(.panel(lane: .all, selection: family?.id), source: .click) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: Tokens.Symbol.back).font(.system(size: 10.5, weight: .semibold))
                            Text(verbatim: text.t("card.back")).font(Tokens.Typography.lanePill.font)
                        }
                        .foregroundStyle(text.ink.secondary)
                        .frame(height: 22)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }
                Image(systemName: style.symbol ?? "circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(style.color.color)
                    .contentTransition(.symbolEffect(.replace))
                    .accessibilityHidden(true)
                Text(verbatim: text.t(kindKey, ["n": 1]))
                    .font(Tokens.Typography.bandLabel.font)
                    .foregroundStyle(style.color.color)
                    .fixedSize()
                Text(verbatim: title)
                    .font(Tokens.Typography.rowTitle.font)
                    .foregroundStyle(DeckColor.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                pager
                if let thread = threadId {
                    if !inConversation, !text.presenting {
                        Button {
                            model.openCard(.conversation(familyId: request?.familyId ?? thread, threadId: thread))
                        } label: {
                            Image(systemName: Tokens.Conversation.symbol)
                                .foregroundStyle(text.ink.secondary)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(text.t("chat.title"))
                        .accessibilityLabel(Text(verbatim: text.t("chat.title")))
                    }
                    Button { model.openInBb(thread) } label: {
                        Image(systemName: Tokens.Symbol.openInBb)
                            .font(.system(size: 12.5))
                            .foregroundStyle(text.ink.secondary)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: text.t("btn.open")))
                }
            }
            HStack(spacing: 6) {
                if let project, !text.presenting { ProjectMark(mark: project.mark, size: 7) }
                Text(verbatim: path(project))
                    .foregroundStyle(text.ink.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: modelLine)
                    .foregroundStyle(text.ink.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(1)
            }
            .font(Tokens.Typography.meta.font)
        }
    }

    /// The full path gets its own line so parent names never push the thread title offscreen.
    private func path(_ project: ProjectRef?) -> String {
        if text.presenting { return text.t("row.hidden") }
        let crumbs = (request?.breadcrumb ?? []).map { text.crumb($0.title) }
        return ([project?.name].compactMap { $0 } + crumbs).joined(separator: " › ")
    }

    private var kindKey: String {
        if confirmed { return "kind.done" }
        if inConversation, request == nil {
            switch conversationState {
            case .running: return "strip.working"
            case .queued: return "strip.queued"
            default: break
            }
        }
        return style.key
    }

    private var threadId: String? {
        switch target {
        case .request: return request?.threadId
        case .conversation(_, let id), .result(let id), .failure(let id): return id
        }
    }

    @ViewBuilder private var pager: some View {
        if case .request(let id) = target {
            let list = model.pendingRequests
            if list.count > 1, let index = list.firstIndex(where: { $0.id == id }) {
                HStack(spacing: 0) {
                    Text(verbatim: text.t("pager", ["i": index + 1, "n": list.count]))
                        .font(Tokens.Typography.age.font)
                        .foregroundStyle(text.ink.tertiary)
                        .padding(.trailing, 4)
                    pageButton("chevron.left") { model.page(-1, from: id) }
                    pageButton("chevron.right") { model.page(1, from: id) }
                }
                .fixedSize()
            }
        }
    }

    private func pageButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(text.ink.tertiary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// «Codex · gpt-5.5 high · ждёт 3 мин» (the model is shown only here).
    private var modelLine: String {
        var parts: [String] = []
        let provider = request?.providerName ?? family?.providerName ?? ""
        if let model = request?.model ?? family?.model, !provider.isEmpty {
            parts.append(text.t("card.model", ["provider": provider, "model": model]))
        } else if !provider.isEmpty {
            parts.append(provider)
        }
        switch target {
        case .request:
            if let request { parts.append(text.waiting(since: request.createdAt)) }
        case .conversation(let id, _), .result(let id), .failure(let id):
            if let family = model.store.family(id) { parts.append(text.ago(since: family.since)) }
        }
        return parts.joined(separator: " · ")
    }
}

/// A body that scrolls once it is taller than `maxHeight` (offscreen: clipped — ImageRenderer draws no ScrollView).
struct FitOrScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            if DeckEnv.isOffscreen {
                content.frame(height: maxHeight, alignment: .top).clipped()
            } else {
                ScrollView(.vertical) {
                    content.fixedSize(horizontal: false, vertical: true)
                }
                .scrollIndicators(.automatic)
                .frame(height: maxHeight)
            }
        }
        .frame(maxHeight: maxHeight, alignment: .top)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The card's action row: secondary actions on the left, the main ones on the right.
struct CardActions<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 8) {
            leading
            Spacer(minLength: 8)
            trailing
        }
        .padding(.top, 14)
    }
}

/// «n Позже», «o Открыть в bb» — the quiet footer links of question / generic cards.
struct CardLink: View {
    let title: String
    let key: String
    var keyFirst = false
    let action: () -> Void

    @Environment(\.stageAccessibility) private var a11y
    @Environment(\.deckKeyHints) private var hints

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if hints && keyFirst { Keycap(label: key) }
                Text(verbatim: title)
                    .font(Tokens.Typography.lanePill.font)
                    .foregroundStyle(CompactInk(increaseContrast: a11y.increaseContrast).secondary)
                if hints && !keyFirst { Keycap(label: key) }
            }
            .frame(height: DeckMetrics.buttonSmall)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}
