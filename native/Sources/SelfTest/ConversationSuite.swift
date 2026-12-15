import AppKit

/// Exercise the panel's real edit commands without reading or replacing the user's clipboard.
private final class ConversationTestEditor: NSTextView {
    let board = NSPasteboard.withUniqueName()

    override func copy(_ sender: Any?) {
        board.clearContents()
        _ = writeSelection(to: board, types: writablePasteboardTypes)
    }

    override func pasteAsPlainText(_ sender: Any?) {
        _ = readSelection(from: board, type: .string)
    }
}

final class ConversationSuite: SelfTestSuite {
    override class var name: String { "conversation" }
    override class var order: Int { 415 }
    override class var summary: String { "Peek routes, scoped pages, overlapping updates and draft delivery" }

    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async {
        await checkInput(t)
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
        t.equal(running.state.compactWorkKey, "now.think", "one quiet label throughout active work")
        var next = running
        next.now = NowLine(verb: .write)
        t.equal(next.conversationRunStart(next.id), running.since, "progress does not reload the conversation")
        next.since = "2026-12-14T12:00:00.000Z"
        t.check(next.conversationRunStart(next.id) != running.since, "a new run is visible even without an idle frame")
        if let parent = store.family("thr_judge"), let start = parent.rootSince {
            t.check(start != parent.since, "a child may keep the family clock running")
            t.equal(parent.conversationRunStart(parent.id), start, "root chat follows its own clock from BB")
        } else {
            t.check(false, "missing root clock in busy fixture")
        }
        t.equal(FamilyState.queued.compactWorkKey, "strip.queued", "queue is not active work")
        for state in [FamilyState.needs, .failed, .done, .stalled, .idle, .unknown] {
            t.check(state.compactWorkKey == nil, "work label must not replace \(state)")
        }
        let text = DeckText(strings: Strings(lang: .ru), store: store)
        t.check(!text.requestDetail(child).isEmpty, "show the pending decision in the conversation")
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

    private class func checkInput(_ t: SelfTest.Run) async {
        t.begin("conversation.input")
        let panel = StagePanel(frame: CGRect(x: -1500, y: 0, width: 300, height: 60))
        let content = NSView(frame: CGRect(origin: .zero, size: panel.frame.size))
        panel.contentView = content
        let editor = ConversationTestEditor()
        defer { editor.board.releaseGlobally() }
        editor.isRichText = false
        editor.string = "текст"
        content.addSubview(editor)
        t.check(panel.makeFirstResponder(editor) && panel.textInputFocused, "editor owns the keyboard")
        func key(_ code: UInt16, _ ch: String, _ flags: NSEvent.ModifierFlags = .command, repeatKey: Bool = false) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                             windowNumber: panel.windowNumber, context: nil, characters: ch,
                             charactersIgnoringModifiers: ch, isARepeat: repeatKey, keyCode: code)!
        }
        t.check(panel.performKeyEquivalent(with: key(0, "ф")) && editor.selectedRange().length == 5, "⌘A in Russian")
        editor.selectAll(nil)
        t.check(panel.performKeyEquivalent(with: key(8, "с")) && editor.board.string(forType: .string) == "текст", "⌘C")
        editor.board.clearContents()
        editor.board.setString("диктовка", forType: .string)
        t.check(panel.performKeyEquivalent(with: key(9, "м")) && editor.string == "диктовка", "⌘V replaces selection")
        t.check(!panel.performKeyEquivalent(with: key(9, "v", [.command, .control])), "leave other shortcuts alone")
        editor.isEditable = false
        editor.selectAll(nil)
        editor.board.clearContents()
        t.check(panel.performKeyEquivalent(with: key(8, "c")) && editor.board.string(forType: .string) == "диктовка",
                "copy selected transcript text")
        t.check(!panel.performKeyEquivalent(with: key(9, "v")), "do not paste into a message")

        let field = DeckNSTextView()
        var submissions: [Bool] = []
        field.onSubmit = { submissions.append($0) }
        field.wantsFocus = true
        content.addSubview(field)
        t.check(await ClientTestKit.waitUntil(1) { panel.firstResponder === field }, "new reply field takes focus")
        panel.sendEvent(key(36, "\r", .shift))
        t.equal(field.string, "\n", "⇧Return inserts a line")
        panel.sendEvent(key(36, "\r", []))
        panel.sendEvent(key(36, "\r", [], repeatKey: true))
        panel.sendEvent(key(36, "\r"))
        panel.sendEvent(key(76, "\u{03}", []))
        panel.sendEvent(key(36, "\r", .option))
        panel.sendEvent(key(36, "\r", [.command, .control]))
        t.equal(submissions, [false, true, false], "Return, steer and keypad Enter submit once each")

        panel.makeFirstResponder(editor)
        editor.selectAll(nil)
        field.wantsFocus = true
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        t.check(panel.firstResponder === editor && editor.selectedRange().length > 0,
                "refresh does not steal the transcript selection")
        var undo = false
        panel.onKey = { event in
            undo = KeyRouter.command(keyCode: event.keyCode, modifiers: .init(event.modifierFlags)) == .undo
            return undo
        }
        panel.sendEvent(key(KeyRouter.Code.z, "я"))
        t.check(undo, "⌘Z can still cancel a pending reply while selecting a message")
    }
}
