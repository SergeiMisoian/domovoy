import AppKit

final class HandSuite: SelfTestSuite {
    override class var name: String { "hand" }
    override class var order: Int { 420 }
    override class var summary: String { "Hero drag, window selection, safe drafts and card placement" }

    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async {
        t.begin("hand.gesture")
        let g = StageGeometry.mbp14
        let origin = HandDrag.origin(in: g)
        t.check(HandDrag.canStart(at: origin, in: g), "grip on the left")
        t.check(!HandDrag.canStart(at: CGPoint(x: 2 * g.cx - origin.x, y: origin.y), in: g), "status pad does not drag")
        t.check(!HandDrag.canStart(at: g.globalPoint(CGPoint(x: g.stageCx, y: g.compactBottom - 1)), in: g), "thread strip stays a click")
        let below = CGPoint(x: origin.x, y: g.screen.frame.maxY - g.compactBottom - 1)
        t.check(!HandDrag.canStart(at: below, in: g), "a window immediately below the left pad is a valid target")
        var gesture = HandDrag(start: origin, in: g)
        gesture.move(to: CGPoint(x: origin.x + 3, y: origin.y - 4))
        t.check(!gesture.dragging, "ordinary click tolerates mouse jitter")
        gesture.move(to: CGPoint(x: origin.x, y: origin.y - 6))
        gesture.move(to: origin)
        t.check(gesture.dragging, "returning to the grip cancels without opening the panel")
        checkEvents(t, env, geometry: g, point: origin)

        t.begin("hand.target")
        let box = CGRect(x: -820, y: 40, width: 720, height: 530)
        let own = WindowSample(pid: 1, layer: 26, bounds: box, owner: "Overlay", number: 8)
        let editor = WindowSample(pid: 2, layer: 0, bounds: box, owner: "Editor", number: 12)
        let point = CGPoint(x: -600, y: 700)
        let win = HandWindow.at(point, in: [own, editor], ownPID: 1, primaryHeight: 900)
        t.equal(win?.number, 12, "skip the helper and find the topmost window across screens")
        t.equal(win?.frame.minY, 330, "flip Core Graphics bounds exactly once")
        let popup = WindowSample(pid: 7, layer: 101, bounds: box, owner: "Popup", number: 14)
        t.check(HandWindow.at(point, in: [popup, editor], ownPID: 1, primaryHeight: 900) == nil,
                "cannot reach through a menu into the underlying window")
        t.check(HandWindow.at(.zero, in: [editor], ownPID: 1, primaryHeight: 900) == nil, "empty desktop is not a target")
        let visible = CGRect(x: -1200, y: 20, width: 1200, height: 800)
        for p in [point, CGPoint(x: -1199, y: 21), CGPoint(x: -1, y: 819), CGPoint(x: -15, y: 400)] {
            let subject = CGRect(x: p.x - 80, y: p.y - 20, width: 160, height: 40)
            let card = HandLayout.card(near: p, avoiding: subject, visible: visible)
            t.check(visible.contains(card) && !card.intersects(subject), "card stays on display and clears target")
            let full = HandLayout.card(near: p, avoiding: visible, visible: visible)
            t.check(visible.contains(full) && !full.contains(p), "avoid the selected line even in a full-window text editor")
        }
        let region = HandLayout.area(from: CGPoint(x: -55, y: 432), to: CGPoint(x: -410, y: 300), within: box)
        t.equal(region, CGRect(x: -410, y: 300, width: 310, height: 132), "reverse drag clips to the original window")
        t.check(HandLayout.area(from: point, to: point, within: box) == nil, "a click is never a screenshot")
        checkArea(t)
        t.begin("hand.drafts")
        t.check(HandPrompt(instruction: " ", context: "Hello") == nil, "no implicit model request")
        guard let prompt = HandPrompt(instruction: "  Ответь  ", context: "Привет\n--help") else {
            t.check(false, "draft accepts a visible quote"); return
        }
        let json = (try? JSONSerialization.jsonObject(with: prompt.data)) as? [String:String]
        t.equal(json, ["instruction": "Ответь", "context": "Привет\n--help"], "only explicit fields enter the model")
        t.check(!HandClaude.arguments.contains("Привет\n--help") && HandClaude.arguments.contains("--strict-mcp-config"),
                "no message text in process arguments, no inherited MCP servers")
        t.check(HandClaude.subscribed(Data(#"{"loggedIn":true,"authMethod":"claude.ai","apiProvider":"firstParty","subscriptionType":"team"}"#.utf8)),
                "signed-in subscription allowed")
        t.check(!HandClaude.subscribed(Data(#"{"loggedIn":true,"authMethod":"api_key"}"#.utf8)), "no API key fallback")
        t.begin("hand.access")
        for app in ["com.tinyspeck.slackmacgap", "com.apple.Safari", "com.unknown.Chat"] {
            t.check(!HandAccess.supportsInsertion(bundle: app, role: "AXTextArea"), "copy only in \(app)")
        }
        t.check(HandAccess.supportsInsertion(bundle: "com.apple.TextEdit", role: "AXTextArea"), "document editor")
        t.check(HandAccess.canFill(role: "AXTextField", subrole: nil, value: "", writable: true), "empty field")
        t.check(!HandAccess.canFill(role: "AXTextField", subrole: "AXSecureTextField", value: "", writable: true),
                "no password insertion")
        t.check(!HandAccess.canFill(role: "AXTextArea", subrole: nil, value: "draft", writable: true),
                "never overwrite an existing draft")
        t.check(!HandAccess.canFill(role: "AXButton", subrole: nil, value: "", writable: true), "never press or submit")
        t.check(!HandAccess.canFill(role: "AXTextField", subrole: nil, value: nil, writable: true), "unknown value is not empty")
        t.check(!HandAccess.canFill(role: "AXTextField", subrole: nil, value: "", writable: false), "respect read-only fields")
        t.begin("hand.ocr")
        let sample = NSImage(size: NSSize(width: 460, height: 86))
        sample.lockFocus()
        NSColor.white.setFill()
        NSRect(origin: .zero, size: sample.size).fill()
        ("Meet at 15:00" as NSString).draw(at: NSPoint(x: 18, y: 20),
            withAttributes: [.font: NSFont.systemFont(ofSize: 38), .foregroundColor: NSColor.black])
        sample.unlockFocus()
        guard let image = sample.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            t.check(false, "draw OCR fixture"); return
        }
        let recognized = try? HandOCR.recognize(image)
        t.check(recognized?.contains("15:00") == true, "local text recognition works without a real screenshot")
        t.begin("hand.card")
        guard let win else { return }
        var sent = 0
        let card = HandSession(window: win, point: point, screen: g.screen, access: HandAccess(primaryHeight: 900),
                               hit: HandHit(text: "Hello"), lang: .ru) { _ in
            sent += 1
            return "Привет!"
        }
        card.instruction = "Переведи"
        card.context = String(repeating: "👨‍👩‍👧‍👧", count: 2_000)
        t.check(card.tooLong && !card.canGenerate, "show the encoded byte limit before submit")
        card.context = "Hello"
        t.equal(sent, 0, "selection and editing never call the model")
        card.generate()
        card.generate()
        _ = await ClientTestKit.waitUntil(1) { card.phase == .result }
        t.equal(sent, 1, "one submit even on double click")
        t.equal(card.answer, "Привет!", "text returned for review")
        card.cancel()
        t.check(card.answer.isEmpty && card.context.isEmpty, "discard private text on dismissal")
        let locked = HandSession(window: win, point: point, screen: g.screen, access: HandAccess(primaryHeight: 900),
                                 hit: HandHit(text: "do not read", blocked: true, editable: true), lang: .ru)
        locked.instruction = "Переведи"
        t.check(locked.context.isEmpty && !locked.editable && !locked.canGenerate, "protected field has no actions")
        let task = HandSession(window: win, point: point, screen: g.screen, access: HandAccess(primaryHeight: 900),
                               hit: HandHit(text: "hello"), lang: .en) { _ in
            try? await Task.sleep(nanoseconds: 40_000_000)
            return "late result"
        }
        task.instruction = "Translate"
        task.allowed = { false }
        task.generate()
        t.check(task.phase == .ready, "recheck presentation policy before generation")
        task.allowed = { true }
        task.generate()
        await Task.yield()
        task.stop()
        try? await Task.sleep(nanoseconds: 60_000_000)
        t.check(task.phase == .ready && task.answer.isEmpty, "discard late result after stopping")
    }

    /// Route real AppKit events within the self-test process. No system event posting or on-screen panels.
    private class func checkEvents(_ t: SelfTest.Run, _ env: SelfTest.Env, geometry g: StageGeometry, point: CGPoint) {
        guard var snapshot = SelfTest.load(Snapshot.self, env.fixturesDir, "snapshot-busy"),
              let frame = g.hotZone(ear: Tokens.Pixel.ear) else { t.check(false, "mouse fixture"); return }
        let store = Store(snapshot: snapshot), zone = HotZonePanel(frame: frame)
        let presenter = Presenter(store: store)
        presenter.mode = .ears
        let hand = HandController(store: store, presenter: presenter)
        defer { hand.dismiss() }
        t.check(!hand.allowed, "snapshot alone cannot enable screen access")
        store.socket(up: true)
        t.check(hand.allowed, "connected with a snapshot")
        store.socket(up: false)
        t.check(store.canAct && !hand.allowed, "disable immediately within the disconnect grace period")
        store.serverHello(rev: snapshot.rev)
        store.socket(up: true)
        t.check(!hand.allowed, "wait for the new baseline after reconnect")
        store.replace(snapshot)
        func event(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: zone.convertPoint(fromScreen: point), modifierFlags: flags,
                               timestamp: 0, windowNumber: zone.windowNumber, context: nil,
                               eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        t.check(!hand.begin(event(.leftMouseDown, .command), point: point, geometry: g), "preserve command click")
        t.check(hand.begin(event(.leftMouseDown), point: point, geometry: g), "capture the left pad")
        NSApplication.shared.sendEvent(event(.leftMouseUp))
        t.check(!hand.tracking && presenter.mode.isOpened, "mouse-up opens the usual panel")
        presenter.mode = .peek
        t.check(hand.begin(event(.leftMouseDown), point: point, geometry: g), "capture even in hover peek")
        if let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                         windowNumber: zone.windowNumber, context: nil, characters: "\u{1b}",
                                         charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: KeyRouter.Code.escape) {
            NSApplication.shared.sendEvent(escape)
        }
        t.check(!hand.tracking && !presenter.mode.isOpened, "Escape cancels the gesture")
        snapshot.state.presenting = true
        let privateStore = Store(snapshot: snapshot)
        privateStore.socket(up: true)
        let disabled = HandController(store: privateStore, presenter: Presenter(store: privateStore))
        t.check(!disabled.begin(event(.leftMouseDown), point: point, geometry: g), "no capture while presenting")
        disabled.dismiss()
    }

    private class func checkArea(_ t: SelfTest.Run) {
        let panel = HandPanel(frame: CGRect(x: -1500, y: 40, width: 500, height: 200))
        let area = HandArea(frame: CGRect(origin: .zero, size: panel.frame.size))
        panel.contentView = area
        var result: CGRect?
        area.finished = { result = $0 }
        func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = []) {
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                             windowNumber: panel.windowNumber, context: nil, characters: "",
                                             charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) {
                area.keyDown(with: event)
            }
        }
        press(KeyRouter.Code.ret)
        t.check(result == nil, "Return without a selection never reads the whole window")
        press(KeyRouter.Code.right)
        press(KeyRouter.Code.up, [.option, .shift])
        press(KeyRouter.Code.ret)
        t.equal(result?.size, CGSize(width: 240, height: 61), "keyboard selection with precision resizing")
        t.equal(result?.midX, panel.frame.midX + 12, "selection is returned in screen coordinates")
        t.check(panel.styleMask.contains(.nonactivatingPanel) && !panel.canBecomeMain, "keep the target app active")
    }
}
