import AppKit
import Foundation

// Helper-side acceptance checks (SPEC §11.4) that need no display and no bb, plus `--emit` (helper-encoded payloads
// for the zod round trip in scripts/contract-roundtrip.sh). Owned by WP-7 (tests/QA). Only frozen seam APIs are used.

/// P0-02 / P0-03 / P0-19 / P0-20 / P0-21 / P0-25 / P0-29 / P0-30 on the helper side.
final class AcceptanceSuite: SelfTestSuite {
    override class var name: String { "acceptance" }
    override class var order: Int { 160 }
    override class var summary: String { "P0 checks the helper can prove offscreen (ears, neck rule per presentation, unsend, copy)" }

    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async {
        ears(t)
        neckPerPresentation(t, dir: env.fixturesDir)
        await unsend(t, dir: env.fixturesDir)
        copy(t)
    }

    /// P0-02: ears are N.w + 2E wide, E from the larger count, equal on both sides; the fuel line adds no width.
    @MainActor
    static func ears(_ t: SelfTest.Run) {
        t.begin("P0-02 ears")
        for g in StageGeometry.references where g.hasNotch {
            for E in Tokens.Geometry.earWidths {
                let width = bandWidth(ShapeSpec.ears(g, ear: E), g.notch.height / 2)
                t.check(abs(width - (g.notch.width + 2 * E)) < 0.5, "\(g.screen.name): ears band = N.w + 2E (E \(Int(E)))",
                        "\(width) vs \(g.notch.width + 2 * E)")
            }
        }
        let mixed = Ears(left: .needs(glyph: .question, count: 7), right: .work(count: 42, progress: 0.5), fuel: nil, quiet: false)
        t.equal(StageLayout.earWidth(for: mixed), 36, "one E for both ears (the larger count: 42 → 36)")
        var fuelled = mixed
        fuelled.fuel = .coral
        t.equal(StageLayout.earWidth(for: fuelled), StageLayout.earWidth(for: mixed), "the fuel line adds no width (P0-27)")
        var quiet = mixed
        quiet.quiet = true
        t.equal(StageLayout.earWidth(for: quiet), StageLayout.earWidth(for: mixed), "the moon adds no width (P0-17)")
        let mac = StageGeometry.thisMac
        let widest = Tokens.Geometry.earWidths.max() ?? 44
        t.check(widest + Tokens.Geometry.ears.s <= (mac.gapRight ?? 55) - 4,
                "this Mac: widest ear + shoulder ≤ G − 4 = 51 (first status item never covered)",
                "\(widest + Tokens.Geometry.ears.s)")
    }

    /// P0-03 through the real layout function: every unsolicited presentation of the busy snapshot, every request
    /// kind (their own fallback heights), 4 geometries × 3 ear widths.
    @MainActor
    static func neckPerPresentation(_ t: SelfTest.Run, dir: URL) {
        t.begin("P0-03 neck rule")
        guard let busy = SelfTest.load(Snapshot.self, dir, "snapshot-busy") else {
            t.check(false, "snapshot-busy loads")
            return
        }
        let store = Store(snapshot: busy)
        var modes: [(String, Presentation)] = busy.requests.map { ("alert \($0.kind.rawValue) \($0.id)", .alert(ids: [$0.id], index: 0)) }
        modes += [("failure", .failure(id: "tr_failure")), ("toast", .toast(id: "tr_toast")), ("digest", .digest(id: "tr_digest")),
                  ("peek", .peek)]
        for (label, mode) in modes { t.check(mode.isUnsolicited, "\(label) counts as unsolicited") }
        for g in StageGeometry.references {
            var broken: [String] = []
            for E in Tokens.Geometry.earWidths {
                let ears = ShapeSpec.ears(g, ear: E)
                for (label, mode) in modes {
                    let spec = StageLayout.spec(for: mode, geometry: g, ear: E, content: 0, store: store)
                    if !NeckRule.holds(spec, ears: ears, band: g.bandHeight) { broken.append("\(label) E\(Int(E))") }
                }
            }
            t.check(broken.isEmpty, "\(g.screen.name): no unsolicited presentation is wider than the ears in the band",
                    broken.prefix(6).joined(separator: ", "))
        }
        let panel = StageLayout.spec(for: .panel(lane: .all, selection: nil), geometry: .thisMac, ear: 28, content: 0, store: store)
        t.check(!panel.unsolicited, "the user-opened panel may take the shoulders")
    }

    /// P0-19 (helper half): a held reply / one-press answer is cancelled by ⌘Z inside its window and never sent;
    /// otherwise it is sent exactly once after the hold.
    @MainActor
    static func unsend(_ t: SelfTest.Run, dir: URL) async {
        t.begin("P0-19 unsend")
        t.equal(Tokens.Timing.replyUnsend, 2.0, "reply unsend window 2 s")
        t.equal(Tokens.Timing.answerUnsend, 1.5, "one-press answer unsend window 1.5 s")
        t.equal(Tokens.Timing.undoWindow, 8.0, "mark read / archive undo window 8 s")
        t.equal(IntentBus.replyHold, .milliseconds(2000), "IntentBus holds replies 2 s")
        t.equal(IntentBus.answerHold, .milliseconds(1500), "IntentBus holds one-press answers 1.5 s")
        guard let busy = SelfTest.load(Snapshot.self, dir, "snapshot-busy") else { t.check(false, "snapshot-busy"); return }
        let store = Store(snapshot: busy)
        let transport = DryRunTransport()
        let bus = IntentBus(store: store, transport: transport)
        let reply = Intent.reply(threadId: "thr_a", text: "Да, продолжай", steer: false)
        async let cancelled = bus.send(reply, hold: .milliseconds(150))
        _ = await ClientTestKit.waitUntil(1) { bus.held != nil }
        t.check(bus.held?.intent == reply, "the reply is held («Отправляется… ⌘Z»)")
        t.check(bus.undoHeld(), "⌘Z inside the window cancels")
        let result = await cancelled
        t.equal(result, .ok(IntentSuccess(flash: .cancelled)), "a cancelled send reports ok.cancelled")
        t.equal(transport.sent, [], "…and nothing reached the plugin")
        let answer = Intent.answer(requestId: "req_q_judge", answers: ["q1": AnswerValue(selected: ["raise"])])
        _ = await bus.send(answer, hold: .milliseconds(50))
        t.equal(transport.sent, [answer], "an answer not undone is sent exactly once after its hold")
        t.check(!bus.undoHeld(), "⌘Z after the window has nothing to cancel")
        _ = await bus.send(.markRead(threadIds: ["thr_a"]))
        t.equal(transport.sent.count, 2, "other intents are sent at once")
    }

    /// P0-20 / P0-21 / P0-25 / P0-29 / P0-32 copy that the views rely on, in both languages.
    @MainActor
    static func copy(_ t: SelfTest.Run) {
        t.begin("P0 copy")
        let ru = Strings(lang: .ru)
        t.equal(Tokens.Timing.stopConfirm, 2.0, "stop: second ⌘. within 2 s (P0-20)")
        t.equal(ru.t("confirm.stop"), "Остановить? Нажмите ⌘. ещё раз", "P0-20 single-press copy")
        t.equal(ru.t("err.resolved"), "Запрос уже решён в bb", "P0-32 / P0-06 race copy")
        t.equal(ru.t("err.hotkeyReserved", ["chord": "⌃⌥Space"]), "⌃⌥Space переключает раскладку — выберите другое", "P0-25 reserved chord")
        t.check(ru.t("err.hotkeyTaken", ["chord": "⌃⌥K"]).contains("занято"), "P0-25 taken chord")
        // P0-29: VoiceOver reads the ears as one sentence.
        let spoken = "\(ru.t("a11y.ears.needs", ["n": 2])); \(ru.t("a11y.ears.work", ["n": 3]))"
        t.equal(spoken, "Домовой: 2 запроса ждут ответа; в работе 3 треда", "P0-29 VoiceOver sentence")
        // P0-21: Russian plural forms in a real sentence.
        let forms: [(Int, String)] = [(0, "0 запросов"), (1, "1 запрос "), (2, "2 запроса"), (5, "5 запросов"), (11, "11 запросов"),
                                      (12, "12 запросов"), (21, "21 запрос "), (22, "22 запроса"), (25, "25 запросов"),
                                      (111, "111 запросов")]
        for (n, expected) in forms {
            let text = ru.t("a11y.ears.needs", ["n": n])
            t.check(text.contains(expected), "P0-21 plural \(n)", text)
        }
        t.equal(ru.t("row.redacted", ["tag": "feat"]), "Тред · feat", "P0-18 redacted title")
        t.equal(ru.t("row.hidden"), "Скрыто", "P0-18 hidden text")
        for key in ["confirm.stop", "err.resolved", "err.hotkeyReserved", "row.redacted", "row.hidden", "digest.title",
                    "conn.stale", "quiet.until", "present.on", "a11y.ears.needs", "a11y.ears.work"] {
            t.check(Strings.has(key, lang: .en), "EN copy for \(key)")
        }
    }
}

/// `--emit <dir>`: writes every intent and client message the helper can build, encoded by the helper itself, so the
/// zod side validates exactly what would be sent (scripts/contract-roundtrip.sh, test/contract.test.ts).
final class EmitSuite: SelfTestSuite {
    override class var name: String { "emit" }
    override class var order: Int { 190 }
    override class var summary: String { "helper-encoded intents / client messages (written with --emit for the zod check)" }

    @MainActor static var intents: [Intent] {
        [
            .open(threadId: "thr_a"),
            .decide(requestId: "req_cmd", decision: .allowOnce),
            .decide(requestId: "req_cmd", decision: .allowForSession),
            .decide(requestId: "req_cmd", decision: .deny),
            .denyWithReason(requestId: "req_cmd", text: "Не трогай прод"),
            .answer(requestId: "req_q", answers: ["q1": AnswerValue(selected: ["staging"])]),
            .answer(requestId: "req_q", answers: ["q1": AnswerValue(selected: []), "q2": AnswerValue(selected: ["a", "b"], freeText: "ещё")]),
            .revisePlan(requestId: "req_plan", text: "Сначала тесты"),
            .reply(threadId: "thr_a", text: "Продолжай", steer: false),
            .reply(threadId: "thr_a", text: "Стоп, другой файл", steer: true),
            .stop(threadId: "thr_a", family: false),
            .stop(threadId: "thr_root", family: true),
            .retry(threadId: "thr_a", at: nil),
            .retry(threadId: "thr_a", at: "2026-12-11T19:10:00.000Z"),
            .markRead(threadIds: ["thr_a", "thr_b"]),
            .archive(rootId: "thr_root"),
            .undo(token: "undo_1"),
            .quiet(until: .oneHour), .quiet(until: .morning), .quiet(until: .off),
            .presenting(on: true), .presenting(on: false),
            .pin(on: true),
            .search(query: "asana"),
            .setSetting(key: "hotkey", value: "ctrl+option+k"),
        ]
    }

    @MainActor static var clientMessages: [ClientMessage] {
        var out: [ClientMessage] = StageGeometry.references.map {
            .hello(contract: Contract.id, helper: "0123456789abcdef", geometry: $0.report(ear: 28),
                   hotkey: HotkeyReport(chord: "ctrl+option+k", ok: true, error: nil))
        }
        out += [
            .hello(contract: Contract.id, helper: "dev", geometry: nil, hotkey: HotkeyReport(chord: "ctrl+option+k", ok: false, error: "taken")),
            .viewport(.none),
            .viewport(Viewport(surface: .peek, familyIds: ["thr_a", "thr_b", "thr_c"], expanded: nil, cardRequestId: nil, resultFamilyId: nil)),
            .viewport(Viewport(surface: .panel, familyIds: ["thr_a"], expanded: "thr_a", cardRequestId: nil, resultFamilyId: nil)),
            .viewport(Viewport(surface: .card, familyIds: ["thr_a"], expanded: nil, cardRequestId: "req_q", resultFamilyId: nil)),
            .viewport(Viewport(surface: .card, familyIds: ["thr_done"], expanded: nil, cardRequestId: nil, resultFamilyId: "thr_done")),
            .presence(Presence(away: true, bbFrontmost: false, fullscreen: nil, reduceMotion: false)),
            .presence(Presence(away: false, bbFrontmost: true, fullscreen: false, reduceMotion: true,
                               hotkey: HotkeyReport(chord: "ctrl+option+k", ok: true, error: nil))),
            .resync(rev: 42),
            .log(lvl: .warn, area: "shell", msg: "hotkey taken"),
            .ping(at: 1_765_470_120_000),
        ]
        return out
    }

    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async {
        t.begin("emit")
        let encoder = JSONEncoder.contract
        let intentsData = try? encoder.encode(intents)
        let messagesData = try? encoder.encode(clientMessages)
        t.check(intentsData != nil, "every intent encodes")
        t.check(messagesData != nil, "every client message encodes")
        // Every intent decodes back to itself (the mirror reads what it writes).
        if let intentsData, let back = try? JSONDecoder().decode([Intent].self, from: intentsData) {
            t.equal(back, intents, "intents decode back to themselves")
        } else { t.check(false, "intents decode back") }
        guard let dir = env.emitDir, let intentsData, let messagesData else { return }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try intentsData.write(to: dir.appendingPathComponent("helper-intents.json"))
            try messagesData.write(to: dir.appendingPathComponent("helper-client-messages.json"))
            t.check(true, "wrote helper-intents.json and helper-client-messages.json to \(dir.path)")
        } catch {
            t.check(false, "write --emit files", "\(error)")
        }
    }
}
