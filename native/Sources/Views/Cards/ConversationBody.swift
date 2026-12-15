import SwiftUI

/// The transcript exists only while this card is visible. Replies use the same cancellable outbox as result cards.
struct ConversationBody: View {
    private typealias Layout = Tokens.Conversation
    let familyId: String
    let threadId: String
    let model: DeckModel
    let text: DeckText
    let bodyMax: CGFloat

    @State private var history = ConversationHistory()
    @State private var loading = false
    @State private var failed = false
    @State private var query = Query()

    private struct Query: Equatable {
        let id = UUID()
        var cursor: ConversationCursor?
    }

    private var target: CardTarget { .conversation(familyId: familyId, threadId: threadId) }
    private var key: String { DeckModel.key(target) }
    private var family: Family? { model.store.family(familyId) }
    private var state: FamilyState {
        family?.conversationState(threadId) ?? .unknown
    }
    private var pending: Request? { model.pendingRequests.first { $0.threadId == threadId } }
    private var available: Bool {
        model.store.hasLiveSnapshot && !model.store.presenting && !model.presenter.away
            && model.presenter.mode == .card(target)
    }
    /// A visible thread in the live snapshot can already take a reply while the transcript loads.
    private var canReply: Bool {
        guard available, !model.offline, pending == nil, !failed else { return false }
        return history.loaded || state != .unknown
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if available {
                ScrollViewReader { proxy in
                    controls(proxy)
                    ScrollView(.vertical) {
                        // A late page can make a bottom-anchored lazy stack alternate height
                        // estimates forever on macOS. Measure the loaded messages exactly.
                        // Earlier pages are still fetched only on request.
                        VStack(spacing: Layout.messageGap) {
                            if let older = history.older {
                                link("chat.earlier") { query = Query(cursor: older) }
                                    .disabled(loading)
                            }
                            if history.messages.isEmpty && !failed && (loading || (state.compactWorkKey == nil && pending == nil)) {
                                Text(verbatim: text.t(loading || !history.loaded ? "chat.loading" : "chat.empty"))
                                    .font(Tokens.Typography.resultLine.font)
                                    .foregroundStyle(text.ink.secondary)
                            }
                            ForEach(history.messages) { message in
                                bubble(message).id(message.id)
                            }
                        }
                        .padding(.trailing, Layout.messageInset)
                    }
                    .defaultScrollAnchor(.bottom)
                    .frame(height: min(Layout.maxTranscriptHeight, bodyMax))
                    .task(id: query) { await load(query, proxy: proxy) }
                }
                if model.sendingReply {
                    HStack {
                        Text(verbatim: text.t("ok.sending"))
                            .font(Tokens.Typography.resultLine.font)
                            .foregroundStyle(text.ink.secondary)
                        Spacer()
                        if case .reply(let id, _, _)? = model.bus.held?.intent, id == threadId {
                            DeckButton(title: text.t("keys.undo")) { model.bus.undoHeld() }
                        }
                    }.frame(height: Tokens.Size.fieldHeight)
                } else if let pending {
                    HStack(spacing: Layout.messageInset) {
                        Text(verbatim: text.requestDetail(pending))
                            .font(Tokens.Typography.resultLine.font)
                            .foregroundStyle(text.ink.secondary)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                        DeckButton(title: text.t("chat.question"), kind: .primary, symbol: Tokens.Conversation.symbol) {
                            model.openCard(.request(pending.id))
                        }
                    }
                } else {
                    composer
                }
            } else {
                Text(verbatim: text.t("err.offline"))
                    .font(Tokens.Typography.resultLine.font)
                    .foregroundStyle(text.ink.secondary)
            }
        }
        .onChange(of: state) { query = Query() }
        .onChange(of: family?.conversationRunStart(threadId)) { query = Query() }
        .onChange(of: pending?.id) { query = Query() }
        .onChange(of: model.sendingReply) { _, sending in if !sending { query = Query() } }
        .onChange(of: available) { _, live in if !live { clear() } }
        .onDisappear { clear() }
    }

    private func clear() {
        query = Query()
        history = ConversationHistory()
        failed = false
        loading = false
    }

    private func load(_ request: Query, proxy: ScrollViewProxy) async {
        guard available else { return }
        let input = ConversationRequest(threadId: threadId, cursor: request.cursor)
        let first = history.messages.first?.id
        loading = true
        failed = false
        let page = try? await model.presenter.loadConversation(input)
        guard !Task.isCancelled, request == query, available else { return }
        loading = false
        guard let page, history.accept(page, for: input) else { failed = true; return }
        await Task.yield()
        guard !Task.isCancelled, request == query, available else { return }
        if request.cursor != nil, let first {
            proxy.scrollTo(first, anchor: .top)
        } else if let last = history.messages.last?.id {
            proxy.scrollTo(last, anchor: .bottom)
        }
    }

    private func controls(_ proxy: ScrollViewProxy) -> some View {
        HStack(spacing: 12) {
            if failed {
                Text(verbatim: text.t("chat.error")).foregroundStyle(DeckColor.coral)
            } else {
                Label(text.t("chat.title"), systemImage: Layout.symbol)
                    .foregroundStyle(text.ink.secondary)
                if familyId == threadId {
                    if state == .failed {
                        link("chat.failure") { model.openCard(.failure(familyId)) }
                    } else if state == .done {
                        link("chat.result") { model.openCard(.result(familyId)) }
                    }
                }
            }
            Spacer()
            if let last = history.messages.last {
                link("chat.bottom") { proxy.scrollTo(last.id, anchor: .bottom) }
            }
            link(failed ? "btn.retry" : "chat.refresh") {
                query = Query(cursor: failed ? query.cursor : nil)
            }.disabled(loading)
        }
        .font(Tokens.Typography.lanePill.font)
    }

    private func link(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: text.t(label))
                .font(Tokens.Typography.lanePill.font)
                .foregroundStyle(DeckColor.primary)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func bubble(_ message: ConversationMessage) -> some View {
        let user = message.role == .user
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(verbatim: text.t(user ? "chat.user" : "chat.agent"))
                    .font(Tokens.Typography.lanePill.font)
                if let date = message.createdAt.date {
                    let format = Date.FormatStyle.dateTime.day().month().hour().minute()
                        .locale(Locale(identifier: text.lang == .ru ? "ru_RU" : "en_US"))
                    Text(verbatim: date.formatted(format))
                        .font(Tokens.Typography.meta.font)
                }
            }
            .foregroundStyle(text.ink.secondary)
            if !message.text.isEmpty {
                Text(verbatim: message.text)
                    .font(Tokens.Typography.resultLine.font)
                    .lineSpacing(Layout.lineSpacing)
                    .foregroundStyle(DeckColor.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if message.files > 0 {
                Text(verbatim: text.t("chat.files", ["n": message.files]))
                    .font(Tokens.Typography.meta.font)
                    .foregroundStyle(text.ink.secondary)
            }
            if message.truncated {
                link("chat.truncated") { model.openInBb(threadId) }
            }
        }
        .padding(Layout.messageInset)
        .background((user ? Layout.authorFill : Layout.agentFill).color,
                    in: RoundedRectangle(cornerRadius: Tokens.Radius.button, style: .continuous))
        .padding(user ? .leading : .trailing, Layout.gutter)
        .frame(maxWidth: .infinity, alignment: user ? .trailing : .leading)
    }

    private var composer: some View {
        let draft = model.draft(key)
        let enabled = canReply && !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let active = state.isLive
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                ReplyField(placeholder: text.t(active ? "reply.placeholderSteer" : "reply.placeholder"),
                           text: Binding(get: { model.draft(key).text }, set: { value in
                               model.update(key) { $0.text = value }
                           }), onSubmit: { send(steer: active && $0) }, onCancel: { model.leaveCard() })
                if active {
                    DeckButton(title: text.t("chat.steer"), large: true, enabled: enabled) { send(steer: true) }
                }
                DeckButton(title: text.t(active ? "chat.queue" : "chat.send"), kind: .primary, large: true, enabled: enabled) {
                    send(steer: false)
                }
            }
            Text(verbatim: text.t(active ? "reply.hintActive" : "reply.hintIdle"))
                .font(Tokens.Typography.meta.font).foregroundStyle(text.ink.secondary)
        }
    }

    private func send(steer: Bool) {
        guard canReply else { return }
        model.reply(threadId: threadId, text: model.draft(key).text, steer: steer, card: key)
    }
}
