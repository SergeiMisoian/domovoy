import Foundation
import Observation

// Self-test suites of the client model (SPEC §4.15, §4.17, §5.4, §5.5, §10.5–§10.7). Owned by WP-4.
// Run by `ClientSelfTests` (Model/ClientSelfTests.swift) from `Domovoy --selftest`.
//   client.store     resync once per gap, hello after a server restart, transient buffer / lookup / highlights,
//                    stale after 5 s down, flash expiry, selectors on snapshot-busy
//   client.intents   holds + ⌘Z, safety (offline, resolved, expired, offered decisions, danger hold, answers),
//                    duplicate presses, undo tokens, two-press stop, result → flash
//   client.bridge    backoff (1012 / 1005 fast), endpoints, bind → stale; viewport + presence resent per reconnect
//   client.reporters viewport debounce / de-dup / cap; presence de-dup and the 1.5 s un-away delay

@MainActor
enum ClientTestKit {
    static func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }

    static func sleep(_ ms: Int) async { try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000) }

    /// A one-op patch at `rev`.
    static func patch(_ rev: Int, _ ops: [PatchOp] = []) -> Patch { Patch(rev: rev, ops: ops) }
}

final class ClientStoreSuite: ClientSuite {
    override class var name: String { "client.store" }
    override class var order: Int { 210 }
    override class var summary: String { "rev gaps → one resync, transient buffer + highlights, stale after 5 s, flash expiry, selectors" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("client.store")
        let dir = env.fixturesDir
        guard let busy = SelfTest.load(Snapshot.self, dir, "snapshot-busy"),
              let quiet = SelfTest.load(Snapshot.self, dir, "snapshot-quiet"),
              let alert = SelfTest.load(Transient.self, dir, "transient-alert"),
              let toast = SelfTest.load(Transient.self, dir, "transient-toast-single") else {
            t.check(false, "fixtures load")
            return
        }
        // Rev gaps: one resync per gap, re-asked after 3 s; a patch before the snapshot asks once too.
        var clock = Date(timeIntervalSince1970: 1_797_000_000)
        let store = Store()
        store.now = { clock }
        var resyncs: [Int] = []
        var facts = 0
        store.onResync = { resyncs.append($0) }
        store.onFactsChanged = { facts += 1 }
        t.check(!store.apply(ClientTestKit.patch(1)), "a patch before any snapshot is refused")
        t.check(!store.apply(ClientTestKit.patch(2)), "…again")
        t.equal(resyncs, [0], "…with one resync, not one per patch")
        store.replace(busy)
        t.equal(store.conn, .live, "snapshot → live")
        t.check(store.apply(ClientTestKit.patch(busy.rev + 1)), "rev + 1 applies")
        let gap = ClientTestKit.patch(busy.rev + 5)
        t.check(!store.apply(gap) && !store.apply(gap), "a gap is refused (twice)")
        t.equal(resyncs.count, 2, "one resync per gap while waiting")
        t.check(!store.apply(ClientTestKit.patch(busy.rev + 2)), "wait for the baseline even if a late patch is contiguous")
        clock = clock.addingTimeInterval(Store.resyncRetry + 0.1)
        _ = store.apply(gap)
        t.equal(resyncs.count, 3, "asked again after 3 s without a snapshot")
        t.check(store.apply(ClientTestKit.patch(busy.rev)), "an old duplicate is ignored quietly")
        // A server restart: hello with a lower rev → patches wait for the fresh snapshot.
        store.serverHello(rev: 0)
        t.check(!store.apply(ClientTestKit.patch(busy.rev + 2)), "after a restart hello, patches wait for the snapshot")
        var fresh = busy
        fresh.rev = 0
        store.replace(fresh)
        t.check(store.apply(ClientTestKit.patch(1)), "the fresh snapshot's rev + 1 applies")
        t.check(facts >= 4, "facts-changed fires on snapshot and patches")

        // Transients: buffered until a consumer exists, de-duplicated, remembered, highlighted.
        let consumerless = Store(snapshot: busy)
        t.check(consumerless.receive(alert), "a transient is accepted with no consumer yet")
        t.check(!consumerless.receive(alert), "a repeat id is ignored")
        consumerless.receive(toast)
        var delivered: [String] = []
        consumerless.onTransient = { delivered.append($0.id) }
        t.equal(delivered, [alert.id, toast.id], "…and delivered in order once the presenter attaches")
        t.equal(consumerless.transient(alert.id), alert, "transient payloads are looked up by id")
        if case .alert(let ids, _, _, _) = alert.kind, let first = ids.first {
            t.check(consumerless.highlightDate(first) != nil, "an alert highlights its request rows")
            if let family = busy.request(first)?.familyId {
                t.check(consumerless.highlightDate(family) != nil, "…and their family rows")
            }
        }
        t.equal(consumerless.glint, 2, "the band glints once per new transient")

        // Connection: down for 5 s → stale; up → live (SPEC §4.15). Shortened to 0.15 s here.
        let conn = Store(snapshot: busy)
        conn.staleAfter = 0.15
        var connFacts = 0
        conn.onFactsChanged = { connFacts += 1 }
        conn.socket(up: true)
        conn.socket(up: false)
        t.equal(conn.conn, .live, "a short drop is not stale yet")
        t.check(conn.canAct, "…and actions still go out")
        let stale = await ClientTestKit.waitUntil(2) { conn.conn.isStale }
        t.check(stale, "down longer than staleAfter → stale")
        t.check(!conn.canAct, "a stale connection refuses actions")
        t.check(connFacts >= 1, "going stale re-evaluates the resting mode")
        conn.replace(busy)
        t.check(conn.conn.isStale, "a fallback snapshot refreshes the data but not the connection")
        t.check(conn.dataAt != nil, "dataAt for «данные от …»")
        conn.socket(up: true)
        t.equal(conn.conn, .live, "socket up → live again")
        conn.socket(up: false)
        conn.socket(up: true)
        await ClientTestKit.sleep(250)
        t.equal(conn.conn, .live, "a drop shorter than staleAfter never shows stale")
        let fresh2 = Store()
        fresh2.socket(up: true)
        t.equal(fresh2.conn, .connecting, "socket up without a snapshot stays «connecting»")

        // Flash: 1.2 s by default, errors 4 s, sticky for the hold; expiry clears only its own flash.
        let flashing = Store()
        flashing.showFlash("ok.allowed", duration: 0.05)
        t.equal(flashing.flash?.key, "ok.allowed", "flash shown")
        await ClientTestKit.sleep(150)
        t.check(flashing.flash == nil, "…and gone after its duration")
        flashing.showFlash("ok.sending", duration: .infinity)
        t.check(flashing.flash?.until == nil, "«Отправляется…» stays until replaced")
        flashing.showFlash("err.resolved", isError: true)
        if let until = flashing.flash?.until {
            t.check(abs(until.timeIntervalSinceNow - Flash.errorDuration) < 0.5, "errors stay 4 s")
        } else { t.check(false, "error flash has an expiry") }
        flashing.showFlash("ok.read")
        if let until = flashing.flash?.until {
            t.check(abs(until.timeIntervalSinceNow - Flash.okDuration) < 0.3, "ok flashes stay 1.2 s (SPEC §5.4)")
        } else { t.check(false, "ok flash has an expiry") }
        flashing.clearFlash()
        t.check(flashing.flash == nil, "clearFlash")

        // Fine-grained observation: a family-only patch leaves observers of the ears and requests alone (P0-02).
        final class Flag: @unchecked Sendable { var raised = false }
        let tracked = Store(snapshot: busy)
        let earsFlag = Flag(), requestsFlag = Flag(), familiesFlag = Flag()
        withObservationTracking { _ = tracked.ears } onChange: { earsFlag.raised = true }
        withObservationTracking { _ = tracked.requests } onChange: { requestsFlag.raised = true }
        withObservationTracking { _ = tracked.families } onChange: { familiesFlag.raised = true }
        if var running = busy.families.first(where: { $0.state == .running }) {
            running.now = NowLine(verb: .think)
            t.check(tracked.apply(Patch(rev: busy.rev + 1, ops: [.family(running)])), "family-only patch applies")
            t.check(!earsFlag.raised, "…observers of the ears are not invalidated")
            t.check(!requestsFlag.raised, "…nor of the requests")
            t.check(familiesFlag.raised, "…the families' observers are")
            t.equal(tracked.family(running.id)?.now?.verb, .think, "…and the slice carries the new family")
        } else { t.check(false, "busy has a running family") }

        // Selectors on the busy afternoon.
        let s = Store(snapshot: busy)
        let needs = s.needsItems
        t.equal(needs.count, busy.requests.count + busy.families.filter { $0.lane == .needs && $0.state == .failed }.count,
                "«Ждут вас» = requests + failed families")
        t.equal(needs.first?.id, busy.requests.first?.id, "…oldest request first")
        if case .failure(let f)? = needs.last { t.equal(f.state, .failed, "…failures after the requests") } else {
            t.check(false, "the last needs item is a failure")
        }
        let peek = s.peekRows()
        t.equal(peek.rows.count, 3, "peek shows 3 rows")
        t.check(peek.more > 0, "«ещё N» when more exist")
        t.equal(peek.rows.first?.id, busy.requests.first?.id, "peek starts with the oldest request")
        let noRequests: Snapshot = {
            var x = busy
            x.requests = []
            return x
        }()
        let peekNoReq = noRequests.peekRows()
        if case .family(let f)? = peekNoReq.rows.first { t.equal(f.state, .failed, "without requests: failures first") }
        if peekNoReq.rows.count > 1, case .family(let f) = peekNoReq.rows[1] {
            t.equal(f.state, .stalled, "…then stalled families")
        }
        t.equal(s.pager(forRequest: busy.requests[1].id)?.index, 2, "pager «2 из …»")
        t.equal(s.pager(forRequest: busy.requests[1].id)?.total, busy.requests.count, "pager total")
        t.equal(s.neighbour(ofRequest: busy.requests[0].id, step: 1)?.id, busy.requests[1].id, "card pager →")
        t.check(s.neighbour(ofRequest: busy.requests[0].id, step: -1) == nil, "no ← before the first")
        if let hoisted = busy.requests.first(where: { $0.isHoisted }) {
            t.equal(s.requestTarget(forFamily: hoisted.familyId)?.id, hoisted.id, "↩ on a family opens its hoisted child's card")
        } else { t.check(false, "busy has a hoisted request") }
        t.check(s.workingFamilies.allSatisfy { $0.lane == .working } && !s.workingFamilies.isEmpty, "«В работе» lane")
        t.check(s.doneFamilies.allSatisfy { $0.lane == .done }, "«Готово» lane")
        t.check(s.idleFamilies.count <= 10, "≤ 10 idle roots")
        let meters = s.topMeters
        t.check(meters.count <= 2 && meters.first.map { m in meters.allSatisfy { $0.usedPercent <= m.usedPercent } } ?? true,
                "footer meters: the two highest")
        t.check((s.fuelMeter?.usedPercent ?? 0) >= 85, "the fuel meter is ≥ 85 %")
        t.equal(s.search("kalinka").families.isEmpty, false, "search by title (Latin)")
        t.equal(s.search("ЛЕСЕНКА").requests.isEmpty, false, "search is case-insensitive (Cyrillic)")
        t.equal(s.search("ёлка").isEmpty, s.search("елка").isEmpty, "ё and е match the same")
        t.check(s.search("   ").isEmpty, "an empty query finds nothing")
        t.check(s.search("Рабочий хаб").families.count >= 2, "search by project name")
        t.check(s.earsAccessibilityLabel.hasPrefix("Домовой: 9 запросов ждут ответа"), "ears VoiceOver label from the store",
                s.earsAccessibilityLabel)
        t.check(Store(snapshot: quiet).quietUntil != nil || quiet.state.quietUntil?.date ?? .distantPast < Date(),
                "quietUntil from the state (nil once over)")
        t.check(s.snap.hasFacts, "busy has facts")
    }
}

final class ClientIntentsSuite: ClientSuite {
    override class var name: String { "client.intents" }
    override class var order: Int { 220 }
    override class var summary: String { "holds + ⌘Z, safety (offline, resolved, expired, danger hold, answers), duplicates, undo, stop ×2" }

    @MainActor
    static func makeBus(_ snapshot: Snapshot?) -> (Store, DryRunTransport, IntentBus) {
        let store = snapshot.map { Store(snapshot: $0) } ?? Store()
        let transport = DryRunTransport()
        let bus = IntentBus(store: store, transport: transport)
        bus.replyHold = .milliseconds(120)
        bus.answerHold = .milliseconds(90)
        return (store, transport, bus)
    }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("client.intents")
        guard let busy = SelfTest.load(Snapshot.self, env.fixturesDir, "snapshot-busy") else {
            t.check(false, "snapshot-busy loads")
            return
        }
        let real = IntentBus(store: Store(), transport: DryRunTransport())
        t.equal(real.defaultHold(.reply(threadId: "t", text: "x", steer: false)), .milliseconds(2000), "reply holds 2 s")
        t.equal(real.defaultHold(.answer(requestId: "r", answers: [:])), .milliseconds(1500), "answer holds 1.5 s")
        t.check(real.defaultHold(.decide(requestId: "r", decision: .deny)) == nil, "decisions go at once")
        t.check(real.defaultHold(.markRead(threadIds: ["t"])) == nil, "mark read goes at once")

        // Hold + ⌘Z (SPEC §5.5).
        do {
            let (store, transport, bus) = makeBus(busy)
            let reply = Intent.reply(threadId: "thr_asana", text: "Да, продолжай", steer: false)
            async let first = bus.submit(reply)
            await ClientTestKit.sleep(30)
            t.equal(bus.held?.intent, reply, "the reply is held")
            t.equal(store.flash?.key, "ok.sending", "«Отправляется… ⌘Z — отменить»")
            t.equal(transport.sent, [], "nothing sent inside the window")
            let undone = await bus.undo()
            t.check(undone, "⌘Z cancels the held reply")
            let r1 = await first
            t.equal(r1, .ok(IntentSuccess(flash: .cancelled)), "a cancelled send reports ok.cancelled")
            t.equal(store.flash?.key, "ok.cancelled", "«Отменено»")
            t.equal(transport.sent, [], "…and the reply never reached the plugin")
            transport.result = .ok(IntentSuccess(flash: .queued, delivery: .queued))
            let r2 = await bus.submit(reply)
            t.equal(transport.sent, [reply], "a reply not undone is sent once after the hold")
            t.equal(store.flash?.key, "ok.queued", "the result's flash replaces «Отправляется…»")
            t.check(r2.isOK, "reply ok")
            // A one-press answer: request id is pending while held, then sent.
            transport.result = .ok(IntentSuccess(flash: .answered))
            guard let q = busy.request("req_q_judge") else { t.check(false, "question request"); return }
            async let picked = bus.pick(q, option: 0)
            await ClientTestKit.sleep(20)
            t.check(bus.pendingRequestIds.contains(q.id), "a held answer marks its request pending")
            let r3 = await picked
            t.check(r3.isOK, "one-press answer sent after its hold")
            if case .answer(_, let answers)? = transport.sent.last {
                t.equal(answers["q1"]?.selected, ["raise"], "option 1 → its value")
            } else { t.check(false, "an answer intent was posted") }
            // Duplicate press after success while the request is still in the snapshot: swallowed.
            let dup = await bus.pick(q, option: 1)
            t.equal(dup, .failed(code: .invalid, message: "duplicate"), "a second press on an answered request is swallowed")
            t.equal(transport.sent.count, 2, "…and not posted")
        }

        // Safety (SPEC §5.4 guards, §5.5, §6.7).
        do {
            let (store, transport, bus) = makeBus(busy)
            let r0 = await bus.decide("req_force_push", .allowOnce)
            t.equal(r0, .failed(code: .invalid, message: nil), "a dangerous Allow without the hold is refused")
            t.equal(store.flash?.key, "card.hold", "…with «Удерживайте y»")
            let r1 = await bus.decide("req_force_push", .allowForSession, holdConfirmed: true)
            t.check(!r1.isOK, "a decision that is not offered is refused (force push has no «На сессию»)")
            let r2 = await bus.decide("req_force_push", .allowOnce, holdConfirmed: true)
            t.check(r2.isOK, "the dangerous Allow passes after the 600 ms hold")
            let r3 = await bus.decide("req_send_slack", .deny)
            t.check(r3.isOK, "deny needs no hold")
            t.equal(transport.sent.count, 2, "only the allowed decisions were posted")
            let gone = await bus.decide("req_missing", .allowOnce)
            t.equal(gone, .failed(code: .alreadyResolved, message: nil), "a request gone from the snapshot → already resolved")
            t.equal(store.flash?.key, "err.resolved", "«Запрос уже решён в bb» (P0-32)")
            let expired = await bus.decide("req_grant_n8n", .allowOnce)
            t.equal(expired, .failed(code: .expired, message: nil), "an expired request → «Запрос истёк»")
            let wrongKind = await bus.decide("req_q_judge", .allowOnce)
            t.check(!wrongKind.isOK, "a question is not decided")
            let planOK = await bus.decide("req_plan_openrouter", .allowOnce)
            t.check(planOK.isOK, "approve a plan (allow_once)")
            let emptyReason = await bus.send(.denyWithReason(requestId: "req_cmd_tests", text: "  "), hold: nil)
            t.equal(store.flash?.key, "card.required", "deny with an empty reason is refused")
            t.check(!emptyReason.isOK, "…not sent")
            let emptyRevise = await bus.send(.revisePlan(requestId: "req_send_slack", text: "ok"), hold: nil)
            t.check(!emptyRevise.isOK, "revise only a plan")
            let count = transport.sent.count
            // Answers vs the stored question.
            func answer(_ values: [String: AnswerValue]) async -> IntentResult {
                await bus.send(.answer(requestId: "req_q_judge", answers: values), hold: nil)
            }
            let unknownOption = await answer(["q1": AnswerValue(selected: ["nope"])])
            t.check(!unknownOption.isOK, "an unknown option value is refused")
            let twoOnSingle = await answer(["q1": AnswerValue(selected: ["raise", "keep"])])
            t.check(!twoOnSingle.isOK, "two values on a single-choice question are refused")
            let unknownQuestion = await answer(["q9": AnswerValue(selected: ["raise"])])
            t.check(!unknownQuestion.isOK, "an unknown question id is refused")
            let none = await answer([:])
            t.check(!none.isOK, "no answer at all is refused")
            t.equal(store.flash?.key, "card.required", "…with «Нужен ответ»")
            t.equal(transport.sent.count, count, "none of the invalid answers was posted")
            let free = await answer(["q1": AnswerValue(selected: [], freeText: "Своё")])
            t.check(free.isOK, "free text where allowed")
            // Offline: a stale connection refuses everything with «Нет связи с bb — действие не выполнено».
            store.staleAfter = 0.05
            store.socket(up: false)
            _ = await ClientTestKit.waitUntil(1) { store.conn.isStale }
            let sentBefore = transport.sent.count
            let offline = await bus.send(.markRead(threadIds: ["thr_fireflies"]), hold: nil)
            t.equal(offline, .failed(code: .offline, message: nil), "stale → offline refusal")
            t.equal(store.flash?.key, "err.offline", "«Нет связи с bb — действие не выполнено»")
            t.equal(transport.sent.count, sentBefore, "…nothing posted")
            t.check(bus.lastFailure != nil, "the card's coral line has the failure")
        }

        // Re-check after the hold: answered in bb meanwhile → not posted.
        do {
            let (store, transport, bus) = makeBus(busy)
            let intent = Intent.answer(requestId: "req_q_judge", answers: ["q1": AnswerValue(selected: ["keep"])])
            async let held = bus.submit(intent)
            await ClientTestKit.sleep(20)
            var resolved = busy
            resolved.requests.removeAll { $0.id == "req_q_judge" }
            store.replace(resolved)
            let r = await held
            t.equal(r, .failed(code: .alreadyResolved, message: nil), "resolved in bb during the hold → not sent")
            t.equal(transport.sent, [], "…nothing posted")
        }

        // Concurrent duplicate presses (key repeat) never double-resolve.
        do {
            let (_, transport, bus) = makeBus(busy)
            async let a = bus.decide("req_cmd_tests", .deny)
            async let b = bus.decide("req_cmd_tests", .deny)
            let (ra, rb) = await (a, b)
            t.equal([ra.isOK, rb.isOK].filter { $0 }.count, 1, "two presses → one decision")
            t.equal(transport.sent.count, 1, "…posted once")
        }

        // Undo tokens (⌘Z within 8 s) and the two-press stop.
        do {
            let (store, transport, bus) = makeBus(busy)
            transport.results["markRead"] = .ok(IntentSuccess(flash: .read, undoToken: "u1", affected: 3))
            transport.results["undo"] = .ok(IntentSuccess(flash: .restored))
            _ = await bus.send(.markRead(threadIds: ["thr_fireflies"]), hold: nil)
            t.equal(store.flash?.key, "ok.read", "«Прочитано · ⌘Z — отменить»")
            t.equal(store.flash?.undoToken, "u1", "the flash carries the undo token")
            t.equal(bus.lastUndo?.token, "u1", "undo token kept")
            store.conn = .stale(since: Date())
            let offlineUndo = await bus.undo()
            t.check(!offlineUndo && bus.lastUndo?.token == "u1", "offline undo retains the unexpired token")
            store.conn = .live
            transport.results["undo"] = .offline
            let lostResponse = await bus.undo()
            t.check(!lostResponse && bus.lastUndo?.token == "u1", "transport loss still allows retry")
            transport.results["undo"] = .ok(IntentSuccess(flash: .restored))
            let undone = await bus.undo()
            t.check(undone, "⌘Z sends undo")
            t.equal(transport.sent.last, .undo(token: "u1"), "intent undo with the token")
            t.equal(store.flash?.key, "ok.restored", "«Возвращено»")
            let again = await bus.undo()
            t.check(!again, "a token is used once")
            bus.undoWindow = 0.05
            _ = await bus.send(.archive(rootId: "thr_fireflies"), hold: nil)
            transport.results["archive"] = nil
            _ = await bus.send(.markRead(threadIds: ["thr_models"]), hold: nil)
            await ClientTestKit.sleep(80)
            let sentBefore = transport.sent.count
            let late = await bus.undo()
            t.check(!late && transport.sent.count == sentBefore, "after the undo window ⌘Z does nothing")

            bus.stopWindow = 0.15
            let first = await bus.stop(threadId: "thr_asana", family: false)
            t.equal(first, .armed, "⌘. once arms")
            t.equal(store.flash?.key, "confirm.stop", "«Остановить? Нажмите ⌘. ещё раз» (P0-20)")
            t.check(!transport.sent.contains(.stop(threadId: "thr_asana", family: false)), "…nothing sent yet")
            let second = await bus.stop(threadId: "thr_asana", family: false)
            if case .sent = second {} else { t.check(false, "second ⌘. within 2 s sends") }
            t.equal(transport.sent.last, .stop(threadId: "thr_asana", family: false), "stop posted")
            let armedAgain = await bus.stop(threadId: "thr_import", family: true, running: 3)
            t.equal(armedAgain, .armed, "another thread arms afresh")
            t.equal(store.flash?.key, "confirm.stopFamily", "family stop copy")
            t.equal(store.flash?.args["n"], "3", "«Остановить 3 в работе?»")
            await ClientTestKit.sleep(200)
            let expiredArm = await bus.stop(threadId: "thr_import", family: true, running: 3)
            t.equal(expiredArm, .armed, "a second press after 2 s arms again instead of stopping")
            let beforeStop = transport.sent.count
            _ = await bus.submit(.stop(threadId: "thr_import", family: false))
            _ = await bus.send(.stop(threadId: "thr_other", family: false), hold: nil)
            t.equal(transport.sent.count, beforeStop, "changing scope or target re-arms every public stop path")
        }

        // Results → flash (SPEC §5.4 «Feedback», guards).
        do {
            let (store, transport, bus) = makeBus(busy)
            transport.result = .failed(code: .alreadyResolved, message: nil)
            _ = await bus.decide("req_cmd_tests", .deny)
            t.equal(store.flash?.key, "err.resolved", "already_resolved → «Запрос уже решён в bb»")
            transport.result = .failed(code: .sdkError, message: "timeout")
            _ = await bus.send(.retry(threadId: "thr_models", at: nil), hold: nil)
            t.equal(store.flash?.key, "err.generic", "sdk_error → «Не получилось: …»")
            t.equal(store.flash?.args["reason"], "timeout", "…with the reason")
            t.check(store.flash?.isError == true, "error flash")
            t.equal(bus.lastFailure?.intent, .retry(threadId: "thr_models", at: nil), "lastFailure keeps the intent")
            transport.result = .ok(IntentSuccess(flash: .retrying))
            _ = await bus.send(.retry(threadId: "thr_models", at: nil), hold: nil)
            t.check(bus.lastFailure == nil, "success clears the coral line")
            transport.result = .ok(IntentSuccess(flash: nil, delivered: 1))
            let opened = await bus.send(.open(threadId: "thr_asana"), hold: nil)
            t.equal(opened, .ok(IntentSuccess(flash: nil, delivered: 1)), "open passes `delivered` through")
            transport.result = .failed(code: .notFound, message: nil)
            _ = await bus.send(.revisePlan(requestId: "req_plan_openrouter", text: "Сделай короче"), hold: nil)
            t.equal(store.flash?.key, "err.resolved", "not_found on a request → «Запрос уже решён в bb»")
            transport.result = .ok(IntentSuccess(flash: .retryAt, args: ["time": "19:10"]))
            _ = await bus.send(.retry(threadId: "thr_models", at: "2026-12-11T15:10:00.000Z"), hold: nil)
            t.equal(store.flash?.args["time"], "19:10", "flash args pass through («Повтор в 19:10»)")
        }

        // Pure answer checks.
        let single = SelfTest.decode(Question.self, #"{"id":"q","prompt":"?","shortLabel":null,"multiSelect":false,"allowFreeText":false,"required":true,"options":[{"label":"A","value":"a","description":null},{"label":"B","value":"b","description":null}]}"#)
        let multi = SelfTest.decode(Question.self, #"{"id":"m","prompt":"?","shortLabel":null,"multiSelect":true,"allowFreeText":true,"required":false,"options":[{"label":"A","value":"a","description":null},{"label":"B","value":"b","description":null}]}"#)
        if let single, let multi {
            t.equal(IntentSafety.checkAnswers(["q": AnswerValue(selected: ["a"])], [single, multi]), .allow, "required answered")
            t.check(!IntentSafety.checkAnswers(["m": AnswerValue(selected: ["a", "b"])], [single, multi]).allows,
                    "a required question left out blocks submission")
            t.equal(IntentSafety.checkAnswers(["q": AnswerValue(selected: ["b"]), "m": AnswerValue(selected: ["a", "b"])],
                                              [single, multi]), .allow, "multi-select takes several")
            t.check(!IntentSafety.checkAnswers(["q": AnswerValue(selected: ["a"], freeText: "x")], [single]).allows,
                    "free text where not allowed is refused")
        } else { t.check(false, "question JSON decodes") }
        t.equal(IntentSafety.check(.markRead(threadIds: ["x"]), snapshot: nil, canAct: false), .refuse(code: .offline, flash: "err.offline", args: [:]),
                "offline wins over everything")
        t.equal(IntentSafety.check(.decide(requestId: "x", decision: .allowOnce), snapshot: nil, canAct: true),
                .refuse(code: .offline, flash: "err.offline", args: [:]), "no approvals before the baseline")
        t.equal(IntentSafety.guardKey(.answer(requestId: "r", answers: [:])), "request:r", "request intents share one guard key")
        t.check(IntentSafety.guardKey(.reply(threadId: "t", text: "a", steer: false)) == nil, "replies are never de-duplicated")
    }
}

final class ClientBridgeSuite: ClientSuite {
    override class var name: String { "client.bridge" }
    override class var order: Int { 230 }
    override class var summary: String { "backoff (1012/1005 at once, 0.5 → 8 s), endpoints, bind → stale; viewport/presence resent on reconnect" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("client.bridge")
        // Backoff (SPEC §4.15).
        t.equal(Backoff.delay(attempt: 0, closeCode: 1012, jitter: 0), Backoff.fastRetry, "1012 → reconnect at once")
        t.equal(Backoff.delay(attempt: 0, closeCode: 1005, wasHealthy: true, jitter: 0), Backoff.fastRetry,
                "1005 after a healthy session → at once")
        t.equal(Backoff.delay(attempt: 0, closeCode: 1005, wasHealthy: false, jitter: 0), 0.5, "1005 on a failed attempt → 0.5 s")
        t.equal(Backoff.delay(attempt: 0, closeCode: nil, wasHealthy: true, jitter: 0), Backoff.fastRetry, "healthy close → at once")
        t.equal(Backoff.delay(attempt: 1, closeCode: 1012, jitter: 0), 1.0, "then backoff 1 s")
        t.equal(Backoff.delay(attempt: 3, closeCode: nil, jitter: 0), 4.0, "4 s")
        t.equal(Backoff.delay(attempt: 9, closeCode: nil, jitter: 0), 8.0, "capped at 8 s")
        let jittered = (0..<200).map { _ in Backoff.delay(attempt: 9, closeCode: nil) }
        t.check(jittered.allSatisfy { $0 >= 8 * 0.8 - 1e-9 && $0 <= 8 }, "jitter respects the upper limit")
        t.check(Set(jittered.map { Int($0 * 100) }).count > 5, "jitter actually varies")
        t.check(Backoff.delay(attempt: 0, closeCode: nil, jitter: -1) >= 0.1, "never below 0.1 s")
        // Endpoints: loopback http(s) only.
        let e = BridgeEndpoints(baseUrl: "http://127.0.0.1:38886/api/v1/plugins/domovoy/http/")
        t.equal(e?.stream.absoluteString, "ws://127.0.0.1:38886/api/v1/plugins/domovoy/http/v1/stream", "ws stream URL")
        t.equal(e?.intent.absoluteString, "http://127.0.0.1:38886/api/v1/plugins/domovoy/http/v1/intent", "intent URL")
        t.equal(BridgeEndpoints(baseUrl: "https://127.0.0.1:1/x")?.stream.scheme, "wss", "https → wss")
        t.check(BridgeEndpoints(baseUrl: "ftp://127.0.0.1/x") == nil, "other schemes refused")
        t.check(!ProcessLifecycle.isLoopback("http://example.com:38886/x"), "non-loopback refused")

        // bind → stale after the socket stays down (nothing listens on port 9 here).
        do {
            guard let endpoints = BridgeEndpoints(baseUrl: "http://127.0.0.1:9/api/v1/plugins/domovoy/http") else {
                t.check(false, "endpoints")
                return
            }
            let store = Store()
            store.staleAfter = 0.3
            let client = BridgeClient(endpoints: endpoints, token: "t")
            client.onUnauthorized = {}
            client.onContractMismatch = { _ in }
            client.bind(store: store)
            client.start()
            let stale = await ClientTestKit.waitUntil(4) { store.conn.isStale }
            t.check(stale, "bind: a socket that never comes up → stale after staleAfter", "\(store.conn)")
            let before = client.stats.resyncs
            store.replace(SelfTest.load(Snapshot.self, env.fixturesDir, "snapshot-calm") ?? .empty)
            _ = store.apply(ClientTestKit.patch(store.snap.rev + 7))
            t.equal(client.stats.resyncs, before + 1, "bind: a rev gap asks the bridge for a resync")
            client.stop()
        }

        do {
            let hello = #"{"type":"hello","contract":"domovoy.v1","plugin":"0.1.0","rev":41}"#
            guard let server = try? LoopbackBridgeServer(token: "tok", frames: [hello, "{"], snapshotBody: "{}", firstCloseCode: nil),
                  await server.start(),
                  let endpoints = BridgeEndpoints(baseUrl: "http://127.0.0.1:\(server.port)") else {
                t.check(false, "hello-only server")
                return
            }
            defer { server.stop() }
            let store = Store(snapshot: .empty)
            store.conn = .stale(since: Date())
            let client = BridgeClient(endpoints: endpoints, token: "tok")
            client.bind(store: store)
            client.start()
            let seen = await ClientTestKit.waitUntil(3) { client.stats.decodeFailures == 1 }
            t.check(seen && store.conn.isStale && !store.canAct, "hello and malformed data cannot restore stale actions")
            client.stop()
        }

        do {
            let dir = env.fixturesDir
            func text(_ name: String) -> String {
                (try? String(contentsOf: dir.appendingPathComponent("\(name).json"), encoding: .utf8))?
                    .replacingOccurrences(of: "\n", with: "") ?? "{}"
            }
            let hello = #"{"type":"hello","contract":"domovoy.v1","plugin":"0.1.0","rev":41}"#
            guard let server = try? LoopbackBridgeServer(token: "tok", frames: [hello, text("snapshot-busy")],
                                                         snapshotBody: text("snapshot-busy"), firstCloseCode: 1012),
                  await server.start(),
                  let endpoints = BridgeEndpoints(baseUrl: "http://127.0.0.1:\(server.port)/api/v1/plugins/domovoy/http") else {
                t.check(false, "loopback server")
                return
            }
            defer { server.stop() }
            let store = Store()
            let client = BridgeClient(endpoints: endpoints, token: "tok")
            client.onUnauthorized = {}
            let viewport = ViewportReporter(debounce: .milliseconds(10)) { [weak client] in client?.send(.viewport($0)) }
            let presence = PresenceReporter(wakeDelay: .milliseconds(10)) { [weak client] in client?.send(.presence($0)) }
            client.bind(store: store, viewport: viewport, presence: presence)
            viewport.report(surface: .panel, familyIds: ["thr_asana", "thr_judge"])
            viewport.flushNow()
            presence.setReduceMotion(true)
            client.start()
            let twice = await ClientTestKit.waitUntil(6) {
                server.wsAccepted >= 2 && server.clientFrames.filter { $0.contains(#""type":"presence""#) }.count >= 2
                    && server.clientFrames.filter { $0.contains(#""type":"viewport""#) }.count >= 2
            }
            t.check(twice, "viewport and presence are re-sent after the hello of every (re)connect",
                    "accepted=\(server.wsAccepted) frames=\(server.clientFrames.count)")
            t.equal(store.conn, .live, "bind: connected + snapshot → live")
            t.check(store.hasSnapshot, "snapshot applied through bind")
            let vp = server.clientFrames.last { $0.contains(#""type":"viewport""#) } ?? ""
            t.check(vp.contains("thr_asana") && vp.contains(#""surface":"panel""#), "the resent viewport is the last one", vp)
            let pr = server.clientFrames.last { $0.contains(#""type":"presence""#) } ?? ""
            t.check(pr.contains(#""reduceMotion":true"#), "the resent presence carries the facts", pr)
            client.stop()
        }
    }
}

final class ClientReportersSuite: ClientSuite {
    override class var name: String { "client.reporters" }
    override class var order: Int { 240 }
    override class var summary: String { "viewport debounce 200 ms / de-dup / cap 40; presence de-dup and the 1.5 s un-away delay" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("client.reporters")
        // Viewport (SPEC §10.5).
        var sent: [Viewport] = []
        let reporter = ViewportReporter(debounce: .milliseconds(40)) { sent.append($0) }
        reporter.report(surface: .peek, familyIds: ["a"])
        reporter.report(surface: .peek, familyIds: ["a", "b"])
        reporter.report(surface: .panel, familyIds: ["a", "b", "c"])
        t.equal(sent.count, 0, "nothing inside the debounce window")
        _ = await ClientTestKit.waitUntil(1) { !sent.isEmpty }
        await ClientTestKit.sleep(60)
        t.equal(sent.count, 1, "three reports in 200 ms → one")
        t.equal(sent.last?.familyIds, ["a", "b", "c"], "…the last one wins")
        reporter.report(surface: .panel, familyIds: ["a", "b", "c"])
        reporter.flushNow()
        t.equal(sent.count, 1, "an identical report is not re-sent")
        reporter.report(surface: .panel, familyIds: ["a", "a", "b"] + (0..<60).map { "f\($0)" })
        reporter.flushNow()
        t.equal(sent.last?.familyIds.count, ViewportReporter.maxFamilies, "ids capped at 40")
        t.equal(Array(sent.last?.familyIds.prefix(2) ?? []), ["a", "b"], "duplicates removed, order kept")
        reporter.clear()
        reporter.flushNow()
        t.equal(sent.last, Viewport.none, "collapse reports surface none")
        let n = sent.count
        reporter.resend()
        t.equal(sent.count, n + 1, "resend after a reconnect")
        // Presence (SPEC §4.13).
        var presences: [Presence] = []
        let presence = PresenceReporter(wakeDelay: .milliseconds(80)) { presences.append($0) }
        presence.setReduceMotion(false)
        t.equal(presences.count, 1, "the first report goes out")
        presence.setReduceMotion(false)
        t.equal(presences.count, 1, "no change → nothing sent")
        presence.setAway(true)
        t.equal(presences.last?.away, true, "away goes out at once")
        presence.setAway(false)
        t.equal(presences.last?.away, true, "un-away waits 1.5 s")
        await ClientTestKit.sleep(20)
        presence.setAway(true)
        await ClientTestKit.sleep(150)
        t.equal(presences.filter { !$0.away }.count, 1, "a lock again inside the window never reports the flicker")
        presence.setAway(false)
        presence.setBBFrontmost(true)
        await ClientTestKit.sleep(30)
        t.equal(presences.last?.away, true, "facts changed during the delay wait with it")
        let delivered = await ClientTestKit.waitUntil(1) { presences.last?.away == false }
        t.check(delivered && presences.last?.bbFrontmost == true, "…and go out together after the delay")
        presence.setHotkey(HotkeyReport(chord: "ctrl+option+k", ok: false, error: "taken"))
        t.equal(presences.last?.hotkey?.error, "taken", "a hotkey clash is reported (SPEC §10.11)")
        let count = presences.count
        presence.resend()
        t.equal(presences.count, count + 1, "resend after a reconnect")
        t.equal(presence.current.bbFrontmost, true, "current facts for the cue context")
    }
}
