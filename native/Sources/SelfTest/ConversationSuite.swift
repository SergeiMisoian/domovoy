import Foundation

final class ConversationSuite: SelfTestSuite {
    override class var name: String { "conversation" }
    override class var order: Int { 415 }
    override class var summary: String { "Peek routes, scoped pages, overlapping updates and draft delivery" }

    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async {
        t.begin("conversation.pages")
        guard let latest = SelfTest.load(ConversationPage.self, env.fixturesDir, "conversation-page"),
              let first = latest.messages.first, let older = latest.older,
              let snap = SelfTest.load(Snapshot.self, env.fixturesDir, "snapshot-busy"),
              let child = snap.requests.first(where: { $0.threadId != $0.familyId }),
              let running = snap.families.first(where: { $0.state == .running }) else {
            t.check(false, "conversation fixtures")
            return
        }
        var history = ConversationHistory()
        let request = ConversationRequest(threadId: latest.threadId)
        t.check(!history.accept(latest, for: ConversationRequest(threadId: "wrong")), "reject another thread")
        t.check(history.accept(latest, for: request), "accept requested thread")
        let earlier = ConversationMessage(id: "earlier", role: .user, text: "first", createdAt: first.createdAt, files: 0, truncated: false)
        let old = ConversationPage(ok: true, threadId: request.threadId, messages: [earlier, first], older: older)
        let previous = ConversationRequest(threadId: request.threadId, cursor: older)
        t.check(history.accept(old, for: previous) && history.older == nil, "stop a repeated cursor")
        t.check(!history.accept(old, for: previous), "ignore a late page")
        t.check(history.accept(latest, for: request), "refresh")
        t.equal(history.messages, [earlier] + latest.messages, "preserve earlier messages and remove duplicates")
        let bad = Data(#"{"ok":true,"threadId":"a","messages":[{"id":"0","role":"tool"},{"id":"1","role":"user","text":"hi"}]}"#.utf8)
        let page = try? JSONDecoder().decode(ConversationPage.self, from: bad)
        t.equal(page?.messages.map(\.id), ["1"], "skip unfamiliar roles and tolerate missing fields")

        t.begin("conversation.actions")
        let store = Store(snapshot: snap)
        store.socket(up: true)
        let transport = DryRunTransport()
        let bus = IntentBus(store: store, transport: transport)
        bus.replyHold = .milliseconds(70)
        let presenter = Presenter(store: store)
        let model = DeckModel.attach(presenter: presenter, store: store, bus: bus, strings: Strings(lang: .ru))
        t.equal(store.family("thr_judge")?.conversationState("thr_judge"), .running, "child question does not hide root steer")
        t.equal(store.family(child.familyId)?.conversationState(child.threadId), .needs, "use the child state")
        let target = PeekView.conversation(.request(child))
        presenter.open(.peek)
        presenter.open(.card(target))
        t.equal(presenter.focusedThreadId, child.threadId, "hoisted question points to the child")
        t.equal(target, .conversation(familyId: child.familyId, threadId: child.threadId), "retain family for viewport")
        t.check(transport.sent.isEmpty, "reading does not open BB, mark read or answer")
        let parent = PeekView.conversation(.family(running))
        presenter.open(.panel(lane: .all, selection: running.id))
        model.openCard(parent)
        t.equal(presenter.focusedThreadId, running.id, "running thread opens in card")
        let key = DeckModel.key(parent)
        t.check(key != DeckModel.key(target), "separate reply drafts")
        model.update(key) { $0.text = "подсказка" }
        model.reply(threadId: running.id, text: model.draft(key).text, steer: true, card: key)
        t.check(await ClientTestKit.waitUntil(3) { !model.sendingReply }, "mock sent")
        t.equal(transport.sent, [.reply(threadId: running.id, text: "подсказка", steer: true)], "steer only the selected thread")
        t.check(model.draft(key).text.isEmpty, "clear the delivered draft")
        model.update(key) { $0.text = "без отправки" }
        model.reply(threadId: running.id, text: model.draft(key).text, steer: false, card: key)
        t.check(await ClientTestKit.waitUntil(1) { bus.held != nil }, "queued for the undo window")
        bus.cancelHeldReplies()
        t.check(await ClientTestKit.waitUntil(1) { !model.sendingReply }, "loss of connection cancels the hold")
        t.equal(model.draft(key).text, "без отправки", "cancel preserves the draft")
        bus.allowReply = { store.hasLiveSnapshot && !presenter.away }
        bus.replyHold = .milliseconds(200)
        model.reply(threadId: running.id, text: model.draft(key).text, steer: false, card: key)
        t.check(await ClientTestKit.waitUntil(1) { bus.held != nil }, "second hold")
        store.socket(up: false)
        t.check(await ClientTestKit.waitUntil(1) { !model.sendingReply }, "recheck before the five second grace period")
        t.equal(transport.sent.count, 1, "no late delivery")
        store.socket(up: true)
        _ = model.handle(.escape)
        t.equal(presenter.mode, .panel(lane: .all, selection: running.id), "return to selection")
    }
}
