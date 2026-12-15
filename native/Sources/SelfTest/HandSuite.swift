import AppKit
import Carbon.HIToolbox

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
        let outline = HandHit(bounds: CGRect(x: -601, y: 698, width: 8, height: 9))
        let resized = HandHit(bounds: CGRect(x: -605, y: 692, width: 19, height: 22), editable: true)
        let frozen = resized.preservingOutline(outline)
        t.equal(frozen.bounds, outline.bounds, "capture the highlighted icon even if the control expands on release")
        t.check(!frozen.editable, "a changed control cannot be an insertion target")
        t.equal(HandHit().preservingOutline(outline).bounds, outline.bounds, "never expand a lost element to its window")
        t.equal(resized.preservingOutline(nil).bounds, resized.bounds, "a quick release uses the final element")
        let password = HandHit(blocked: true)
        t.check(password.preservingOutline(outline).blocked && outline.preservingOutline(password).blocked,
                "a protected field at either stage prevents capture")
        checkArea(t)
        t.begin("hand.access")
        t.check((try? HandAccess.access(startedTrusted: true, trusted: false)) == nil &&
                (try? HandAccess.access(startedTrusted: false, trusted: false)) == false,
                "losing permission invalidates a gesture while an initial lack of AX permits a visible fallback")
        t.check((try? HandAccess.checked(.cannotComplete)) == nil && (try? HandAccess.checked(.invalidUIElement)) == nil,
                "a failed AX request must never expand the selection to its window")
        t.check((try? HandAccess.checked(.attributeUnsupported)) == .attributeUnsupported,
                "a missing attribute remains a valid window fallback")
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
        guard let win else { return }
        checkTracking(t, window: win, screen: g.screen)
        t.begin("hand.card")
        var left = g.screen
        left.visibleFrame = CGRect(x: -1200, y: 0, width: 800, height: 900)
        var right = left
        right.displayID += 1
        right.visibleFrame = CGRect(x: -400, y: 0, width: 800, height: 900)
        let across = HandHit(bounds: CGRect(x: -460, y: 640, width: 120, height: 80))
        let shown = HandOutline(window: win, screen: left, hit: across)
        t.equal(shown.area, CGRect(x: -460, y: 640, width: 60, height: 80), "clip highlight to one display")
        let markedPoint = CGPoint(x: -430, y: 680)
        t.check(shown.contains(markedPoint, window: win, screen: left), "accept the visible half")
        t.check(!shown.contains(CGPoint(x: -370, y: 680), window: win, screen: right),
                "the other half was never shown on that display")
        let cover = WindowSample(pid: 3, layer: 0, bounds: CGRect(x: -480, y: 210, width: 28, height: 25),
                                 owner: "Overlay", number: 42)
        let crop = CGRect(x: -590, y: 645, width: 180, height: 80)
        t.check(win.uncovered(crop, windows: [own, editor], ownPID: 1, primaryHeight: 900), "visible target only")
        t.check(!win.uncovered(crop, windows: [cover, editor], ownPID: 1, primaryHeight: 900), "no hidden pixels")
        let original = HandFrame(image, app: "Test")
        let mask = HandMark(tool: .mask, start: CGPoint(x: 0.65, y: 0.95), end: CGPoint(x: 0.02, y: 0.05))
        guard let flat = try? original.applying([mask]), let data = try? flat.png(),
              let bitmap = NSBitmapImageRep(data: data), let pixel = bitmap.colorAt(x: 56, y: 24)?.usingColorSpace(.deviceRGB) else {
            t.check(false, "mask PNG decodes"); return
        }
        t.check(pixel.redComponent == 0 && pixel.greenComponent == 0 && pixel.blueComponent == 0 && pixel.alphaComponent == 1,
                "redaction is opaque in the actual PNG")
        t.check(bitmap.pixelsWide == image.width && bitmap.pixelsHigh == image.height, "preserve original resolution")
        let automatic = HandFrame(image, app: "Calendar", manual: false)
        t.check((try? automatic.applying([mask]).manual) == false, "annotation never enables OCR for automatic crops")
        let inbox = HandProject(id: "p", name: "Входящие"), design = HandProject(id: "d", name: "Design")
        let english = HandProject(id: "en", name: "Inbox")
        t.equal(HandSuggestions.project([english, inbox], for: "")?.id, inbox.id, "prefer the Russian inbox")
        t.equal(HandSuggestions.project([design, inbox], for: "hello")?.id, inbox.id, "unrelated defaults to inbox")
        t.equal(HandSuggestions.project([design, inbox], for: "my design")?.id, design.id, "local project hint")
        let thread = HandThread(id: "t", title: "Review design", providerId: "codex", busy: false)
        t.equal(HandSuggestions.thread([thread], for: "Review Design again")?.id, thread.id, "local thread hint")
        t.check(HandSuggestions.thread([thread, thread], for: thread.title) == nil, "no ambiguous thread hint")
        guard let endpoints = BridgeEndpoints(baseUrl: "http://127.0.0.1:4200/api/v1/plugins/domovoy/http") else {
            t.check(false, "bridge base URL"); return
        }
        t.equal(endpoints.hand.path, "/api/v1/plugins/domovoy/http/v1/hand", "same authenticated route as BB")
        let future = #"{"ok":true,"state":"future","projects":[{},{"id":"p","name":"Inbox"}]}"#
        let tolerant = try? JSONDecoder().decode(HandReply.self, from: Data(future.utf8))
        t.check(tolerant?.state == .open && tolerant?.projects?.map(\.id) == ["p"], "unknown states and corrupted rows")
        let mixedTiers = #"""
        {"ok":true,"models":[{"id":"sol","name":"Sol","providerId":"codex","provider":"Codex",
          "efforts":["high"],"isDefault":true,"defaultEffort":"high",
          "serviceTiers":[{},{"id":"default","label":"Default"},{"id":"fast","label":"Fast"}]}]}
        """#
        let decoded = try? JSONDecoder().decode(HandReply.self, from: Data(mixedTiers.utf8))
        t.equal(decoded?.models?.first?.serviceTiers?.map(\.id), ["default", "fast"],
                "one corrupt tier does not hide a model or its valid speeds")
        let standard = HandSpeed(id: "default", label: "Default", description: nil)
        let fast = HandSpeed(id: "fast", label: "Fast", description: "2x")
        let ultra = HandSpeed(id: "ultrafast", label: "Ultrafast", description: nil)
        let unlabeled = HandSpeed(id: "fast", label: "", description: nil)
        let sol = HandModel(providerId: "codex", provider: "Codex", id: "gpt-6.2-sol", name: "Sol",
                            efforts: ["medium", "high"], defaultEffort: "medium", isDefault: true,
                            serviceTiers: [fast, standard, ultra])
        let astra = HandModel(providerId: "codex", provider: "Codex", id: "gpt-6.3-astra", name: "Astra",
                              efforts: ["high"], defaultEffort: "high", isDefault: false)
        let opus = HandModel(providerId: "claude-code", provider: "Claude", id: "claude-opus-5-5", name: "Opus",
                             efforts: ["high", "max"], defaultEffort: "high", isDefault: false,
                             serviceTiers: [standard, unlabeled])
        let catalog = HandReply(ok: true, threads: [thread], models: [opus, sol, astra])
        var sent: [HandRequest] = []
        let card = HandSession(window: win, point: point, screen: g.screen, access: HandAccess(primaryHeight: 900),
                               hit: HandHit(), lang: .ru) { payload in
            if payload.op == .projects { return HandReply(ok: true, projects: [inbox]) }
            if payload.op == .catalog { return catalog }
            sent.append(payload)
            return HandReply(ok: true, threadId: "new", state: .working)
        }
        card.route.reload()
        for _ in 0..<50 where card.route.loading { await Task.yield() }
        t.check(card.route.ready && !card.canStart, "no implicit task")
        t.begin("hand.composer")
        card.instruction = "В четверг в 16:00"
        let preserved = card.instruction
        t.equal(card.route.speed?.id, "default", "start at standard speed even when Fast is first")
        let options = HandOptions(model: card)
        let chooser = HandMenuHost()
        let menu = chooser.build(options.speedItems())
        t.equal(menu.items.filter(\.isEnabled).map(\.title), ["Обычная", "Fast", "Ultrafast"],
                "native speed menu lists only the selected model's tiers, standard first")
        t.check(menu.items.first?.state == .on && menu.items.last?.title == card.t("speedHelp"),
                "show the selected tier and usage warning")
        if let item = menu.item(withTitle: "Ultrafast") { menu.performActionForItem(at: menu.index(of: item)) }
        card.route.chooseEffort("high")
        let selected = chooser.build(options.speedItems()).items.filter { $0.state == .on }
        t.check(card.route.speed?.id == "ultrafast" && card.route.effort == "high" && selected.map(\.title) == ["Ultrafast"],
                "select the native menu item independently of effort")
        card.picker = .thread
        card.start()
        t.check(!card.canStart && !card.canAdd && card.instruction == preserved && sent.isEmpty,
                "no submit or capture during search")
        card.picker = nil
        t.check(card.canStart && card.canAdd && card.route.speed?.id == "ultrafast" && sent.isEmpty,
                "returning from search preserves draft and settings")
        card.route.chooseModel(astra.key)
        card.route.chooseSpeed("fast")
        t.check(card.route.speeds.isEmpty && card.route.speed == nil && card.canStart, "catalog without speed controls")
        card.route.chooseModel(opus.key)
        t.check(chooser.build(options.speedItems()).item(withTitle: "fast")?.isEnabled == true,
                "use the tier identifier when the provider omits a readable label")
        card.route.chooseSpeed("ultrafast")
        t.equal(card.route.speed?.id, "default", "model change resets the tier and rejects unavailable choices")
        card.route.chooseSpeed("fast")
        card.route.suggest(override: true)
        t.check(card.route.modelKey == sol.key && card.route.speed?.id == "default", "restore defaults resets speed")
        card.route.chooseSpeed("fast")
        card.route.chooseThread(thread.id)
        t.check(card.route.speed == nil && !card.canStart, "clear speed while loading a thread")
        for _ in 0..<50 where card.route.loading { await Task.yield() }
        t.check(card.route.speed?.id == "default" && card.canStart, "new destination resets acceleration")
        card.route.chooseSpeed("ultrafast")
        card.route.chooseThread(nil)
        for _ in 0..<50 where card.route.loading { await Task.yield() }
        t.check(card.route.speed?.id == "default" && card.instruction == preserved, "new task keeps only the draft")
        let compact = HandLayout.card(near: point, avoiding: crop, visible: visible)
        let large = HandLayout.card(near: point, avoiding: crop, visible: visible, expanded: true)
        t.check(compact.height < 360 && large.height == 510 && visible.contains(large), "compact prompt and full markup canvas")
        card.instruction = "Переведи"
        // Both crops are outside the test display, so neither can reach the screen capture service.
        card.read(HandRegion(area: crop, window: win, screen: g.screen, automaticPoint: nil), promptForAccess: false)
        card.read(HandRegion(area: shown.area, window: win, screen: g.screen, automaticPoint: markedPoint), promptForAccess: false)
        t.check(card.region?.area == shown.area && card.region?.automaticPoint == markedPoint && !card.canStart,
                "a failed automatic capture replaces the previous manual retry")
        card.rejectProtected()
        t.check(card.region == nil && card.frames.isEmpty && card.instruction == "Переведи",
                "a protected target clears the retry and preserves the instruction")
        card.context = String(repeating: "👨‍👩‍👧‍👧", count: 4_000)
        t.check(card.tooLong && !card.canStart, "wire lengths match server")
        card.context = ""
        card.append(original)
        card.editing = original.id
        t.check(!card.canStart, "do not submit an unfinished edit")
        card.save([mask])
        card.append(HandFrame(image, app: "Calendar"))
        t.equal(card.route.model?.id, sol.id, "Sol stays selected for multiple frames")
        card.route.chooseModel(opus.key)
        card.route.chooseEffort("high")
        card.route.chooseSpeed("fast")
        card.instruction = "Compare"
        t.check(card.route.modelKey == opus.key && card.route.effort == "high", "manual choice persists")
        card.allowed = { false }
        card.start()
        t.check(sent.isEmpty && card.phase == .ready, "do not send while presenting")
        card.allowed = { true }
        card.start()
        card.start()
        for _ in 0..<200 where card.phase == .sending { try? await Task.sleep(for: .milliseconds(10)) }
        t.check(sent.count == 1 && sent.first?.images?.count == 2 && sent.first?.context == "", "one job with two images")
        t.check(sent.first?.serviceTier == "fast" && sent.first?.effort == "high" && sent.first?.instruction == "Compare",
                "send the chosen tier and effort with only the typed instruction")
        t.check(sent.first?.images?.first == data.base64EncodedString(), "only flattened data reaches BB")
        t.check(card.frames.isEmpty && card.instruction.isEmpty && card.phase == .tracking, "clear draft after BB receipt")
        card.cancel()
        await checkUnavailableSpeed(t, window: win, screen: g.screen, catalog: catalog, frame: automatic)
        let locked = HandSession(window: win, point: point, screen: g.screen, access: HandAccess(primaryHeight: 900),
                                 hit: HandHit(blocked: true, editable: true), lang: .ru)
        locked.instruction = "Переведи"
        locked.append(original)
        t.check(locked.context.isEmpty && !locked.editable && locked.frames.isEmpty && !locked.canStart, "secure controls")
    }

    private class func checkUnavailableSpeed(_ t: SelfTest.Run, window: HandWindow, screen: ScreenInfo,
                                             catalog: HandReply, frame: HandFrame) async {
        var attempts = 0
        let card = HandSession(window: window, point: .zero, screen: screen, access: HandAccess(primaryHeight: 900),
                               hit: HandHit(), lang: .ru) { payload in
            if payload.op == .projects { return HandReply(ok: true, projects: [HandProject(id: "p", name: "Inbox")]) }
            if payload.op == .catalog { return catalog }
            attempts += 1
            return HandReply(ok: false, code: "speed")
        }
        defer { card.cancel() }
        card.route.reload()
        for _ in 0..<50 where card.route.loading { await Task.yield() }
        card.append(frame)
        card.instruction = "Сравни"
        card.route.chooseSpeed("fast")
        card.start()
        for _ in 0..<200 where card.phase == .sending || card.route.loading {
            try? await Task.sleep(for: .milliseconds(10))
        }
        t.check(attempts == 1 && card.canStart && card.notice == card.t("speedUnavailable"),
                "speed rejection is visible and never auto-retries")
        t.check(card.frames.first?.id == frame.id && card.instruction == "Сравни" && card.route.speed?.id == "default",
                "recover settings without losing the screenshot or prompt")
    }

    private class func checkTracking(_ t: SelfTest.Run, window: HandWindow, screen: ScreenInfo) {
        t.begin("hand.tracking")
        var screen = screen
        screen.visibleFrame = CGRect(x: -1200, y: 0, width: 800, height: 900)
        screen.frame = screen.visibleFrame
        let start = CGPoint(x: -620, y: 650), end = CGPoint(x: -500, y: 720)
        let first = HandHit(bounds: CGRect(x: -640, y: 630, width: 210, height: 40))
        let second = HandHit(bounds: CGRect(x: -535, y: 700, width: 110, height: 32))
        var aim = HandAim(point: start, window: window, screen: screen, now: 0)
        let request = aim
        for i in 1...20 {
            aim.move(to: CGPoint(x: start.x + CGFloat(i % 3), y: start.y), now: Double(i) / 100)
        }
        aim.accept(first, from: request)
        t.check(aim.gripTime < 0.2 && aim.outline.hit?.bounds == first.bounds,
                "small tremors cannot starve a delayed hover or postpone the grip")
        t.check(aim.needsInspection, "take a trailing sample at the latest point")
        t.equal(aim.resolved(at: start, hit: HandHit())?.bounds, first.bounds, "keep the marked crop on AX loss")
        let smaller = HandHit(bounds: CGRect(x: -630, y: 640, width: 80, height: 20))
        let inside = CGPoint(x: start.x + 10, y: start.y)
        t.equal(aim.resolved(at: inside, hit: smaller)?.bounds, first.bounds,
                "moving inside a shrinking control still captures the visible outline")
        let button = HandHit(bounds: CGRect(x: start.x + 6, y: start.y - 8, width: 16, height: 16))
        t.equal(aim.resolved(at: inside, hit: button)?.bounds, button.bounds,
                "a fast move into a separate nested button captures only the button")
        t.check(aim.canRelease(at: end, window: window, screen: screen), "mouse-up can overtake the final drag")
        t.equal(aim.resolved(at: end, hit: second)?.bounds, second.bounds, "resolve the new control on mouse-up")
        t.check(aim.resolved(at: end, hit: HandHit()) == nil, "a missed control cannot expose the window")
        t.check(aim.resolved(at: end, hit: HandHit(blocked: true))?.blocked == true, "recheck privacy on release")
        var other = screen
        other.displayID += 1
        t.check(!aim.canRelease(at: end, window: window, screen: other) &&
                !aim.canRelease(at: end, window: nil, screen: screen), "reject an unseen display or hidden window")
        aim.move(to: end, now: 0.21)
        aim.accept(first, from: request)
        t.check(aim.gripTime > 0.21 && aim.outline.hit == nil, "leave a stale outline immediately")
        t.check(aim.resolved(at: end, hit: HandHit()) == nil, "never silently capture a window between controls")
        let latest = aim
        aim.accept(HandHit(), from: latest)
        t.check(aim.preview(at: 0.22) == nil && aim.preview(at: 0.35) != nil,
                "show a window fallback only after a pause")
        aim.accept(second, from: latest)
        t.check(!aim.needsInspection && aim.outline.hit?.bounds == second.bounds, "no idle probes")
        let stale = HandAim(point: end, window: window, screen: other, now: 0)
        aim.accept(HandHit(blocked: true), from: stale)
        t.check(aim.outline.hit?.bounds == second.bounds, "ignore a late result from another display")
        var slow = request
        for i in 1...10 {
            let now = Double(i) * 0.03
            slow.move(to: CGPoint(x: start.x + CGFloat(i), y: start.y), now: now)
            t.check(slow.gripTime > now + 0.03, "steady motion by one point never grabs between events")
        }
        var secure = request
        secure.accept(HandHit(blocked: true), from: request)
        t.equal(secure.resolved(at: end, hit: second)?.bounds, second.bounds, "mouse-up clears a different secure control")
        secure.move(to: CGPoint(x: start.x + 1, y: start.y), now: 0.05)
        let tremor = secure
        secure.accept(HandHit(), from: tremor)
        t.check(secure.preview(at: 0.2) == nil && secure.resolved(at: secure.point, hit: HandHit())?.blocked == true,
                "jitter and missing metadata cannot unlock a secure field")
        t.equal(secure.resolved(at: end, hit: second)?.bounds, second.bounds,
                "a distinct control clear of the protected point is still selectable")
        var gesture = HandDrag(start: .zero, in: StageGeometry.mbp14)
        gesture.protect(start, in: window)
        secure.move(to: end, now: 0.3)
        let background = secure
        secure.accept(HandHit(), from: background)
        t.check(gesture.coversProtectedPoint(secure.preview(at: 0.5), in: window) &&
                !gesture.coversProtectedPoint(second.bounds, in: window),
                "a window fallback cannot include a protected field visited earlier in the drag")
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

        var added = 0, started = 0
        panel.onAddArea = { added += 1 }
        panel.onRun = { started += 1 }
        @discardableResult func command(_ code: UInt16, _ flags: NSEvent.ModifierFlags = .command, repeated: Bool = false) -> Bool {
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                           windowNumber: panel.windowNumber, context: nil, characters: "ф",
                                           charactersIgnoringModifiers: "ф", isARepeat: repeated, keyCode: code) {
                return panel.performKeyEquivalent(with: event)
            }
            return false
        }
        for code in KeyRouter.Code.digits.prefix(4) {
            t.check(!command(code), "Command digits no longer insert templates")
        }
        command(UInt16(kVK_ANSI_A), [.command, .shift])
        command(UInt16(kVK_ANSI_A), [.command, .shift], repeated: true)
        t.check(added == 1 && started == 0, "adding an area never sends")
        command(KeyRouter.Code.ret)
        command(KeyRouter.Code.ret, repeated: true)
        t.equal(started, 1, "Command Return handles only the original press")
        var cancels = 0
        panel.onCancel = { cancels += 1 }
        for repeated in [false, true] {
            if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: panel.windowNumber, context: nil, characters: "\u{1b}",
                                           charactersIgnoringModifiers: "\u{1b}", isARepeat: repeated,
                                           keyCode: KeyRouter.Code.escape) { panel.sendEvent(event) }
        }
        t.equal(cancels, 1, "holding Escape backs out of one level only")
    }
}
