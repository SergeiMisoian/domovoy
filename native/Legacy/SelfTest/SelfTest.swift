import AppKit
import SwiftUI

/// `--selftest [fixturesDir]`: offscreen checks of everything that does not need a live display or bb.
/// Prints one line per failure and a final PASS/FAIL line; exit code 0 / 1.
@MainActor
enum SelfTest {
    final class Run {
        private(set) var passed = 0
        private(set) var failures: [String] = []
        private var section = ""

        func begin(_ name: String) { section = name }

        func check(_ condition: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
            if condition {
                passed += 1
            } else {
                let d = detail()
                failures.append("[\(section)] \(name)\(d.isEmpty ? "" : ": \(d)")")
            }
        }

        func equal<T: Equatable>(_ a: T, _ b: T, _ name: String) {
            check(a == b, name, "got \(a), expected \(b)")
        }

        var total: Int { passed + failures.count }
    }

    static func runAndExit(arguments: [String]) -> Never {
        let run = Run()
        // Offscreen only: no Dock icon; controller tests create windows but never order them in.
        NSApplication.shared.setActivationPolicy(.prohibited)
        let fixturesDir = arguments.first.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultFixturesDir()
        decoding(run)
        commands(run)
        store(run)
        alertQueue(run)
        presentation(run)
        geometry(run)
        shape(run)
        hotkeys(run)
        sound(run)
        lifecycle(run)
        fullscreen(run)
        fixtures(run, dir: fixturesDir)
        renderSmoke(run, dir: fixturesDir)
        controller(run, dir: fixturesDir)
        Task { @MainActor in
            await BridgeSelfTest.run(run)
            finish(run)
        }
        dispatchMain()
    }

    private static func finish(_ run: Run) -> Never {
        for failure in run.failures { print("FAIL \(failure)") }
        if run.failures.isEmpty {
            print("PASS \(run.passed) checks")
            exit(ExitCode.ok.rawValue)
        }
        print("FAIL \(run.failures.count) of \(run.total) checks")
        exit(ExitCode.selfTestFailed.rawValue)
    }

    /// native/Fixtures next to the sources this binary was compiled from.
    static func defaultFixturesDir() -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)
    }

    static func decode(_ json: String) -> ServerMessage? {
        try? ServerMessage.decode(Data(json.utf8))
    }

    // MARK: Fixtures (embedded, one per message type)

    static let threadJSON = """
        {"id":"thr_a","title":"Reschedule overdue Asana tasks","tag":"ops","projectId":"proj_1","projectName":"Рабочий хаб",
         "providerId":"codex","providerLabel":"Codex","model":"gpt-5.5-codex","parentId":null,"rootId":"thr_a","depth":0,
         "state":"running","displayStatus":"active","unread":false,"pinned":false,"pendingCount":0,
         "nowDoing":{"kind":"tool","subject":"asana · update_task","since":1797003540000},"runningSince":1797003360000,
         "background":{"agents":0,"commands":1,"workflows":0,"planMode":0},"queuedWork":"none",
         "children":{"total":2,"running":1,"needs":1,"error":0,"done":0},"contextPercent":31,"preview":null,"error":null,
         "isWorktree":false,"branch":null,"createdAt":1797000000000,"updatedAt":1797003540000,"latestAttentionAt":1797001800000}
        """
    static let interactionJSON = """
        {"id":"int_q","threadId":"thr_b","createdAt":1797003480000,"expiresAt":null,"kind":"question","title":"Модель",
         "reason":null,"command":null,"cwd":null,"files":[],"plan":null,"decisions":[],
         "questions":[{"id":"q1","prompt":"Какую модель взять?","shortLabel":null,"multiSelect":false,"allowFreeText":true,
           "required":true,"options":[{"label":"Claude","value":"claude","description":null},
           {"label":"GPT","value":"gpt","description":"дешевле"},{"label":"Gemini","value":"gemini","description":null}]}]}
        """
    static let settingsJSON = """
        {"language":"en","appearance":"glass","sounds":"system","volume":55,"showCompanion":false,"hoverToOpen":false,
         "openDoneOnHover":true,"hotkey":"ctrl+opt+space","maxRows":12,
         "quietHours":{"enabled":true,"from":"22:00","to":"08:00"},"display":"all"}
        """

    static var snapshotJSON: String {
        """
        {"type":"snapshot","snapshot":{"protocol":1,"generatedAt":1797003600000,
         "threads":[\(threadJSON),
           {"id":"thr_b","title":"Child asks","rootId":"thr_a","parentId":"thr_a","depth":1,"state":"needs","pendingCount":1,
            "createdAt":1797003000000,"updatedAt":1797003480000,"latestAttentionAt":1797003480000},
           {"id":"thr_c","title":"Finished","state":"done","unread":true,"latestAttentionAt":1797003500000},
           {"id":"thr_d","title":"Failed","state":"error","unread":true,"error":"boom","latestAttentionAt":1797003400000},
           {"id":"thr_e","title":"Sleeping","state":"idle","pinned":true,"updatedAt":1796000000000}],
         "interactions":[\(interactionJSON)],
         "counts":{"needs":1,"error":1,"done":1,"running":0,"queued":0},
         "usage":[{"provider":"Codex","label":"5h","usedPercent":64,"resetsAt":null}],
         "settings":\(settingsJSON),"live":true}}
        """
    }

    // MARK: Decoding

    static func decoding(_ t: Run) {
        t.begin("decode")
        guard case .snapshot(let s)? = decode(snapshotJSON) else {
            t.check(false, "snapshot message decodes")
            return
        }
        t.equal(s.threads.count, 5, "snapshot thread count")
        t.equal(s.interactions.count, 1, "snapshot interaction count")
        t.equal(s.settings.language, .en, "settings.language")
        t.equal(s.settings.display, .all, "settings.display")
        t.equal(s.settings.volume, 55, "settings.volume")
        t.equal(s.settings.quietHours.enabled, true, "settings.quietHours")
        t.equal(s.usage.first?.usedPercent, 64, "usage percent")
        let a = s.threads[0]
        t.equal(a.nowDoing?.kind, .tool, "nowDoing.kind")
        t.equal(a.children.needs, 1, "children rollup")
        t.equal(a.background.commands, 1, "background")
        t.equal(a.contextPercent, 31, "contextPercent")
        let minimal = s.threads[2]
        t.equal(minimal.rootId, "thr_c", "missing rootId defaults to id")
        t.equal(minimal.providerLabel, "", "missing providerLabel defaults")
        t.equal(minimal.queuedWork, QueuedWork.none, "missing queuedWork defaults to none")
        t.equal(s.interactions[0].questions.first?.options.count, 3, "question options")

        if case .thread(let th)? = decode(#"{"type":"thread","thread":\#(threadJSON)}"#) {
            t.equal(th.id, "thr_a", "thread message")
        } else { t.check(false, "thread message decodes") }
        t.equal(decode(#"{"type":"thread-removed","threadId":"thr_x"}"#), .threadRemoved(threadId: "thr_x"), "thread-removed")
        if case .interaction(let i)? = decode(#"{"type":"interaction","interaction":\#(interactionJSON)}"#) {
            t.equal(i.kind, .question, "interaction message")
            t.check(i.isQuestion, "interaction isQuestion")
        } else { t.check(false, "interaction message decodes") }
        t.equal(decode(#"{"type":"interaction-removed","interactionId":"int_q","threadId":"thr_b"}"#),
                .interactionRemoved(interactionId: "int_q", threadId: "thr_b"), "interaction-removed")
        t.equal(decode(#"{"type":"counts","counts":{"needs":2,"error":0,"done":1,"running":3,"queued":0}}"#),
                .counts(Counts(needs: 2, error: 0, done: 1, running: 3, queued: 0)), "counts")
        t.equal(decode(#"{"type":"usage","usage":[{"provider":"Claude","label":"7d","usedPercent":88.5,"resetsAt":1797000000000}]}"#),
                .usage([UsageWindow(provider: "Claude", label: "7d", usedPercent: 88.5, resetsAt: 1_797_000_000_000)]), "usage")
        if case .settings(let st)? = decode(#"{"type":"settings","settings":\#(settingsJSON)}"#) {
            t.equal(st.hotkey, "ctrl+opt+space", "settings message")
        } else { t.check(false, "settings message decodes") }
        t.equal(decode(#"{"type":"alert","alert":{"kind":"done","threadId":"thr_c","interactionId":null,"title":"Done","body":"ok","at":5}}"#),
                .alert(AlertEvent(kind: .done, threadId: "thr_c", interactionId: nil, title: "Done", body: "ok", at: 5)), "alert")
        t.equal(decode(#"{"type":"live","live":false}"#), .live(false), "live")
        t.equal(decode(#"{"type":"ping","at":123}"#), .ping(at: 123), "ping")

        // Tolerance
        t.equal(decode(#"{"type":"future-thing","x":1}"#), .unknown(type: "future-thing"), "unknown message type")
        if case .thread(let th)? = decode(#"{"type":"thread","thread":{"id":"z","state":"hibernating","queuedWork":"maybe","nowDoing":{"kind":"juggling","subject":"x","since":1}}}"#) {
            t.equal(th.state, .unknown, "unknown RowState")
            t.equal(th.queuedWork, .unknown, "unknown QueuedWork")
            t.equal(th.nowDoing?.kind, .other, "unknown ActivityKind → other")
        } else { t.check(false, "thread with unknown enums decodes") }
        if case .interaction(let i)? = decode(#"{"type":"interaction","interaction":{"id":"i","threadId":"t","kind":"mcp_form","decisions":["allow_once","allow_forever"],"files":[{"path":"a","kind":"rename"},{"bad":true}],"questions":[{"prompt":"no id"}]}}"#) {
            t.equal(i.kind, .other, "unknown InteractionKind → other")
            t.equal(i.decisions, [.allowOnce, .unknown], "unknown Decision kept as .unknown")
            t.equal(i.knownDecisions, [.allowOnce], "knownDecisions drops unknown")
            var all = i
            all.decisions = [.allowOnce, .allowForSession, .deny]
            t.equal(all.displayDecisions, [.deny, .allowForSession, .allowOnce], "button order: allow-once trailing")
            t.equal(i.files.count, 2, "files decoded leniently")
            t.equal(i.files.first?.kind, .unknown, "unknown file kind")
            t.equal(i.questions.count, 0, "question without id skipped")
        } else { t.check(false, "interaction with unknown enums decodes") }
        if case .settings(let st)? = decode(#"{"type":"settings","settings":{"language":"de","sounds":"loud","volume":"70","maxRows":0}}"#) {
            t.equal(st.language, .ru, "unknown language → default")
            t.equal(st.sounds, .soft, "unknown sounds → default")
            t.equal(st.volume, 70, "numeric string volume")
            t.equal(st.maxRows, 1, "maxRows clamped ≥ 1")
            t.equal(st.hotkey, Brand.defaultHotKey, "missing hotkey → default")
        } else { t.check(false, "partial settings decode") }
        if case .snapshot(let sn)? = decode(#"{"type":"snapshot","snapshot":{"threads":[{"id":"ok"},{"title":"no id"}],"interactions":[{"id":"x"}]}}"#) {
            t.equal(sn.threads.count, 1, "lossy thread array")
            t.equal(sn.interactions.count, 0, "interaction without threadId skipped")
            t.equal(sn.live, true, "missing live → true")
        } else { t.check(false, "sparse snapshot decodes") }
        t.check(decode(#"{"type":"thread"}"#) == nil, "thread message without thread fails (ignored by bridge)")
        t.check(decode("not json") == nil, "garbage fails")

        let hs = ProcessLifecycle.parseHandshake(#"{"baseUrl":"http://127.0.0.1:38886/api/v1/plugins/notchwip/http","token":"t0k","pluginId":"notchwip","protocol":1}"#)
        t.equal(hs?.token, "t0k", "handshake parses")
        t.check(ProcessLifecycle.parseHandshake(#"{"baseUrl":"file:///etc","token":"x"}"#) == nil, "handshake rejects non-http")
        t.check(ProcessLifecycle.parseHandshake(#"{"baseUrl":"http://127.0.0.1:1","token":""}"#) == nil, "handshake rejects empty token")
        t.check(ProcessLifecycle.parseHandshake("{") == nil, "handshake rejects garbage")
        let ep = BridgeEndpoints(baseUrl: "http://127.0.0.1:38886/api/v1/plugins/notchwip/http/")
        t.equal(ep?.events.absoluteString, "ws://127.0.0.1:38886/api/v1/plugins/notchwip/http/events", "events URL")
        t.equal(ep?.command.absoluteString, "http://127.0.0.1:38886/api/v1/plugins/notchwip/http/command", "command URL")
        t.equal(ep?.snapshot.absoluteString, "http://127.0.0.1:38886/api/v1/plugins/notchwip/http/snapshot", "snapshot URL")
        t.equal(BridgeEndpoints(baseUrl: "https://h/x")?.events.scheme, "wss", "https → wss")
    }

    // MARK: Commands

    static func json(_ command: Command) -> [String: Any] {
        guard let data = try? command.jsonData(),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    static func commands(_ t: Run) {
        t.begin("command")
        t.equal(json(.open(threadId: "a"))["type"] as? String, "open", "open type")
        let approve = json(.approve(threadId: "a", interactionId: "i", decision: .allowForSession))
        t.equal(approve["decision"] as? String, "allow_for_session", "approve decision raw value")
        t.equal(approve["interactionId"] as? String, "i", "approve interactionId")
        let answer = json(.answer(threadId: "a", interactionId: "i",
                                  answers: ["q1": QuestionAnswer(selected: ["x"], freeText: nil),
                                            "q2": QuestionAnswer(selected: [], freeText: "free")]))
        let answers = answer["answers"] as? [String: [String: Any]]
        t.equal(answers?["q1"]?["selected"] as? [String], ["x"], "answer selected")
        t.check(answers?["q1"]?["freeText"] == nil, "nil freeText omitted")
        t.equal(answers?["q2"]?["freeText"] as? String, "free", "answer freeText")
        t.equal(json(.denyWithMessage(threadId: "a", interactionId: "i", message: "m"))["type"] as? String,
                "deny-with-message", "deny-with-message type")
        let reply = json(.reply(threadId: "a", text: "hi", mode: .steer))
        t.equal(reply["mode"] as? String, "steer", "reply mode")
        t.equal(json(.markRead(threadId: "a"))["type"] as? String, "mark-read", "mark-read type")
        t.equal(json(.stop(threadId: "a"))["type"] as? String, "stop", "stop type")
        t.equal(json(.archive(threadId: "a"))["type"] as? String, "archive", "archive type")
        t.equal(json(.retry(threadId: "a"))["type"] as? String, "retry", "retry type")
        let patch = json(.setSettings(ClientSettingsPatch(volume: 30, display: .main)))
        t.equal(patch["type"] as? String, "set-settings", "set-settings type")
        let p = patch["patch"] as? [String: Any]
        t.equal(p?["volume"] as? Double, 30, "patch volume")
        t.equal(p?["display"] as? String, "main", "patch display")
        t.equal(p?.count, 2, "patch omits nil fields")
        t.equal(json(.pong(at: 42))["at"] as? Double, 42, "pong at")

        let ok = try? JSONDecoder().decode(CommandResult.self, from: Data(#"{"ok":true,"message":"delivered=0"}"#.utf8))
        t.equal(ok?.ok, true, "result ok")
        t.equal(ok?.delivered, 0, "result delivered")
        let bad = try? JSONDecoder().decode(CommandResult.self, from: Data(#"{"ok":false,"error":"stale"}"#.utf8))
        t.equal(bad?.error, "stale", "result error")
        t.equal(ClientSettingsPatch(language: .en).applied(to: .defaults).language, .en, "patch applies")
    }

    // MARK: Store

    static func makeThread(_ id: String, _ state: RowState, parent: String? = nil, root: String? = nil, depth: Int = 0,
                           updated: EpochMs = 0, attention: EpochMs = 0, unread: Bool = false,
                           pinned: Bool = false, rollup: ChildRollup = .zero) -> NotchThread {
        NotchThread(id: id, title: id, tag: nil, projectId: "p", projectName: nil, providerId: "codex",
                    providerLabel: "Codex", model: nil, parentId: parent, rootId: root ?? id, depth: depth, state: state,
                    displayStatus: "idle", unread: unread, pinned: pinned, pendingCount: 0, nowDoing: nil,
                    runningSince: nil, background: .zero, queuedWork: .none, children: rollup, contextPercent: nil,
                    preview: nil, error: nil, isWorktree: false, branch: nil, createdAt: 0, updatedAt: updated,
                    latestAttentionAt: attention)
    }

    static func makeInteraction(_ id: String, thread: String, created: EpochMs, kind: InteractionKind = .command) -> NotchInteraction {
        NotchInteraction(id: id, threadId: thread, createdAt: created, expiresAt: nil, kind: kind, title: id,
                         reason: nil, command: "ls", cwd: nil, files: [], plan: nil, questions: [],
                         decisions: [.allowOnce, .deny], grant: nil)
    }

    static func store(_ t: Run) {
        t.begin("store")
        let now = Date(epochMs: 1_000_000)
        let store = AppStore()
        store.schedulesTimers = false
        store.clock = { now }
        var alertsHeard: [AlertKind] = []
        store.onAlert = { alertsHeard.append($0.kind) }

        let threads = [
            makeThread("idle1", .idle, updated: 10),
            makeThread("pinned", .idle, updated: 1, pinned: true),
            makeThread("run1", .running, updated: 50),
            makeThread("run2", .running, updated: 80),
            makeThread("done1", .done, attention: 70, unread: true),
            makeThread("done2", .done, attention: 90, unread: true),
            makeThread("err1", .error, attention: 60, unread: true),
            makeThread("q1", .queued, updated: 5),
            makeThread("fam", .idle, updated: 20, rollup: ChildRollup(total: 3, running: 1, needs: 1, error: 0, done: 1)),
            makeThread("famA", .needs, parent: "fam", root: "fam", depth: 1, updated: 30),
            makeThread("famB", .running, parent: "fam", root: "fam", depth: 1, updated: 40),
            makeThread("famC", .done, parent: "famB", root: "fam", depth: 2, updated: 45, unread: true),
            makeThread("orphanChild", .running, parent: "missingParent", root: "missingRoot", depth: 1, updated: 60),
            makeThread("needs2", .needs, updated: 99),
        ]
        let interactions = [makeInteraction("iA", thread: "famA", created: 200),
                            makeInteraction("iN", thread: "needs2", created: 100)]
        let snapshot = Snapshot(protocolVersion: 1, generatedAt: 0, threads: threads, interactions: interactions,
                                counts: .zero, usage: [], settings: .defaults, live: true)
        store.apply(.snapshot(snapshot))

        let order = store.groups.map(\.id)
        t.equal(order, ["needs2", "fam", "err1", "done2", "done1", "run2", "orphanChild", "run1", "q1", "pinned", "idle1"],
                "family order needs → error → done → running → queued → idle")
        let fam = store.groups.first { $0.id == "fam" }
        t.equal(fam?.state, .needs, "child request bubbles to family")
        t.equal(fam?.children.map(\.id), ["famA", "famB", "famC"], "children in tree order")
        t.equal(fam?.focusThreadId, "famA", "focus = blocked child")
        t.equal(fam?.rollup.total, 3, "server rollup used")
        t.equal(store.groups.first { $0.id == "orphanChild" }?.isDetachedChild, true, "detached child flagged")
        t.check(!store.groups.contains { $0.id == "famA" || $0.id == "famB" }, "children never top-level")
        t.equal(store.attention?.interaction?.id, "iN", "top attention = oldest request")
        t.equal(store.ears, EarSummary(state: .needs, count: 2, interactionKind: .command), "ears: total pending requests")
        t.equal(store.familyCounts, Counts(needs: 2, error: 1, done: 2, running: 3, queued: 1), "family counts")

        // Deltas
        store.apply(.interactionRemoved(interactionId: "iN", threadId: "needs2"))
        store.apply(.thread(makeThread("needs2", .idle, updated: 99)))
        t.equal(store.groups.first?.id, "fam", "answered request drops out of needs")
        store.apply(.threadRemoved(threadId: "fam"))
        t.equal(store.groups.first { $0.id == "famB" }?.children.map(\.id), ["famC"],
                "root removed → children regroup under top-most present ancestor")
        t.check(store.interactions["iA"] != nil, "child interaction survives root removal")
        store.apply(.counts(Counts(needs: 9, error: 0, done: 0, running: 0, queued: 0)))
        t.equal(store.counts.needs, 9, "server counts shown")
        store.apply(.live(false))
        t.equal(store.live, false, "live flag")
        store.apply(.usage([UsageWindow(provider: "Codex", label: "5h", usedPercent: 1, resetsAt: nil)]))
        t.equal(store.usage.count, 1, "usage applied")
        var settingsChanged = 0
        store.onSettingsChange = { _, _ in settingsChanged += 1 }
        var s2 = ClientSettings.defaults
        s2.hotkey = "cmd+shift+k"
        store.apply(.settings(s2))
        store.apply(.settings(s2))
        t.equal(settingsChanged, 1, "settings change fires once")

        // Orphan interaction → placeholder row
        store.apply(.interaction(makeInteraction("iOrphan", thread: "ghost", created: 1)))
        t.check(store.groups.contains { $0.id == "ghost" && $0.state == .needs }, "orphan interaction gets a row")

        // Alerts through the store
        store.apply(.alert(AlertEvent(kind: .done, threadId: "famC", interactionId: nil, title: "c", body: nil, at: 0)))
        t.check(store.alerts.isEmpty, "child done alert suppressed")
        store.apply(.alert(AlertEvent(kind: .needs, threadId: "famA", interactionId: "iA", title: "a", body: nil, at: 0)))
        t.equal(store.alerts.current?.event.interactionId, "iA", "child needs alert shown")
        store.apply(.alert(AlertEvent(kind: .needs, threadId: "famA", interactionId: "iA", title: "a", body: nil, at: 0)))
        t.equal(alertsHeard, [.needs], "duplicate alert does not chime again")
        store.apply(.interactionRemoved(interactionId: "iA", threadId: "famA"))
        t.check(store.alerts.isEmpty, "resolving the request removes its alert")
        store.apply(.alert(AlertEvent(kind: .done, threadId: "done1", interactionId: nil, title: "d", body: nil, at: 0)))
        store.apply(.thread(makeThread("done1", .idle, attention: 70, unread: false)))
        t.check(store.alerts.isEmpty, "reading the thread drops its done alert")
        t.equal(store.visibleGroups(limit: 2).count, 2, "visibleGroups limit")

        // A fresh snapshot (e.g. after reconnect) prunes alerts whose thread or request is gone.
        store.apply(.alert(AlertEvent(kind: .error, threadId: "err1", interactionId: nil, title: "e", body: nil, at: 1)))
        store.apply(.alert(AlertEvent(kind: .needs, threadId: "ghost", interactionId: "iOrphan", title: "g", body: nil, at: 1)))
        t.equal(store.alerts.items.count, 2, "two alerts queued before resync")
        let resync = Snapshot(protocolVersion: 1, generatedAt: 0, threads: [makeThread("err1", .error, unread: true)],
                              interactions: [], counts: .zero, usage: [], settings: .defaults, live: true)
        store.apply(.snapshot(resync))
        t.equal(store.alerts.items.map(\.event.threadId), ["err1"], "resync keeps live alerts, drops stale ones")
        t.equal(store.groups.map(\.id), ["err1"], "resync replaces the model")
    }

    // MARK: Alert queue

    static func alertQueue(_ t: Run) {
        t.begin("alerts")
        let t0 = Date(timeIntervalSince1970: 1_000)
        func ev(_ kind: AlertKind, _ thread: String, _ interaction: String? = nil) -> AlertEvent {
            AlertEvent(kind: kind, threadId: thread, interactionId: interaction, title: thread, body: nil, at: 0)
        }
        var q = AlertQueue()
        t.equal(q.push(ev(.done, "a"), now: t0), .shown, "first alert shown")
        t.equal(q.current?.deadline, t0.addingTimeInterval(4), "done deadline 4 s")
        t.equal(q.push(ev(.done, "b"), now: t0), .queued, "second waits")
        t.equal(q.push(ev(.error, "c"), now: t0), .queued, "error waits behind shown head")
        t.equal(q.waiting.map(\.event.threadId), ["c", "b"], "waiting ordered error before done")
        t.equal(q.push(ev(.needs, "d", "i1"), now: t0.addingTimeInterval(1)), .shown, "needs pre-empts")
        t.equal(q.current?.event.threadId, "d", "needs on screen")
        t.equal(q.waiting.map(\.event.threadId), ["c", "a", "b"], "pre-empted head re-queued by priority")
        t.equal(q.push(ev(.needs, "d", "i1"), now: t0.addingTimeInterval(2)), .merged, "same alert merges")
        q.pause(now: t0.addingTimeInterval(3))
        t.check(q.isPaused, "hover pauses")
        t.check(!q.tick(now: t0.addingTimeInterval(60)), "paused alert does not expire")
        q.resume(now: t0.addingTimeInterval(60))
        t.equal(q.current?.deadline, t0.addingTimeInterval(68), "resume keeps remaining time (8 s)")
        t.check(q.tick(now: t0.addingTimeInterval(68)), "expires at deadline")
        t.equal(q.current?.event.threadId, "c", "next alert promoted")
        t.equal(q.current?.shownAt, t0.addingTimeInterval(68), "promoted alert shown now")
        q.dismissCurrent(now: t0.addingTimeInterval(69))
        t.equal(q.current?.event.threadId, "a", "dismiss promotes next")
        t.equal(q.push(ev(.done, "a"), now: t0.addingTimeInterval(70)), .merged, "queued duplicate merges")
        q.removeAll(now: t0.addingTimeInterval(71)) { _ in true }
        t.check(q.isEmpty, "removeAll empties")
        t.equal(q.push(ev(.done, "a"), now: t0.addingTimeInterval(72)), .duplicate, "recent duplicate rejected")
        t.equal(q.push(ev(.done, "a"), now: t0.addingTimeInterval(200)), .shown, "allowed again after window")
        t.equal(q.push(ev(.unknown, "x"), now: t0.addingTimeInterval(200)), .rejected, "unknown kind rejected")

        var small = AlertQueue(policy: AlertPolicy(maxQueued: 3))
        small.push(ev(.done, "1"), now: t0)
        small.push(ev(.done, "2"), now: t0)
        small.push(ev(.error, "3"), now: t0)
        small.push(ev(.done, "4"), now: t0)
        t.equal(small.items.map(\.event.threadId), ["1", "3", "2"], "overflow drops least important newest")
        var sup = AlertQueue()
        sup.push(ev(.error, "x"), now: t0)
        sup.push(ev(.done, "t"), now: t0)
        sup.push(ev(.needs, "t", "i"), now: t0)
        t.check(!sup.items.contains { $0.event.kind == .done }, "request supersedes waiting done of same thread")
    }

    // MARK: Presentation

    static func presentation(_ t: Run) {
        t.begin("presentation")
        func r(_ intent: UserIntent, ambient: Bool, alert: AlertKind?, fs: Bool) -> Presentation {
            PresentationResolver.resolve(PresentationInput(intent: intent, hasAmbient: ambient, alert: alert, fullscreen: fs))
        }
        t.equal(r(.none, ambient: false, alert: nil, fs: false), .hidden, "nothing → hidden")
        t.equal(r(.none, ambient: true, alert: nil, fs: false), .compact, "ambient → compact")
        t.equal(r(.peek, ambient: true, alert: nil, fs: false), .peek, "hover → peek")
        t.equal(r(.peek, ambient: true, alert: .done, fs: false), .alert, "alert beats peek")
        t.equal(r(.expanded(.click), ambient: true, alert: .needs, fs: false), .expanded, "expanded beats alert")
        t.equal(r(.none, ambient: true, alert: nil, fs: true), .hidden, "fullscreen hides ears")
        t.equal(r(.peek, ambient: true, alert: nil, fs: true), .hidden, "fullscreen ignores hover")
        t.equal(r(.none, ambient: true, alert: .needs, fs: true), .alert, "fullscreen still shows requests")
        t.equal(r(.none, ambient: true, alert: .done, fs: true), .hidden, "fullscreen drops done alerts")
        t.equal(r(.expanded(.hotkey), ambient: false, alert: nil, fs: true), .expanded, "hotkey works in fullscreen")
    }

    // MARK: Geometry

    static func geometry(_ t: Run) {
        t.begin("geometry")
        // Measured on this Mac (landscape.md §7.1): 1352×878, notch x 593…759, safe top 29, menu bar 30.
        let measured = ScreenInfo(
            displayID: 7, name: "Built-in", frame: CGRect(x: 0, y: 0, width: 1352, height: 878),
            visibleFrame: CGRect(x: 0, y: 0, width: 1352, height: 848), safeAreaTop: 29,
            auxiliaryTopLeft: CGRect(x: 0, y: 849, width: 593, height: 29),
            auxiliaryTopRight: CGRect(x: 759, y: 849, width: 593, height: 29), isBuiltIn: true, isPrimary: true,
            backingScale: 2)
        let g = NotchGeometry(screen: measured)
        t.check(g.hasNotch, "notch detected")
        t.equal(g.notchRect, CGRect(x: 593, y: 849, width: 166, height: 29), "notch rect")
        t.equal(g.menuBarHeight, 30, "menu bar height")
        t.equal(g.anchorTop, CGPoint(x: 676, y: 878), "anchor at notch centre, screen top")
        t.equal(g.rightEarRegion.minX, 759, "right ear region")
        let compact = PanelLayoutEngine.layout(.compact, geometry: g, content: LayoutContent())
        t.equal(compact.bodySize, CGSize(width: 226, height: 29), "compact = notch + 2 ears")
        let wf = g.windowFrame(drawnSize: compact.drawnSize, padding: compact.padding)
        t.equal(wf.maxY, 878, "window top on screen top")
        t.equal(wf.midX, 676, "window centred on notch")
        let half = NotchGeometry(screen: .sampleNotched).windowFrame(drawnSize: CGSize(width: 185, height: 32), padding: 0)
        t.check(half.minX == half.minX.rounded() && half.midX == 756, "half-point notch centre: integral origin, exact centre",
                "\(half)")
        t.equal(wf.width, 238, "compact window = body + shoulders")
        let expanded = PanelLayoutEngine.layout(.expanded, geometry: g, content: LayoutContent(rows: 50))
        t.check(expanded.bodySize.height <= 878 * 0.66 + 0.5, "expanded height capped", "\(expanded.bodySize)")
        t.equal(expanded.bodySize.width, 560, "expanded width")
        let narrow = NotchGeometry(screen: ScreenInfo(
            displayID: 9, name: "small", frame: CGRect(x: 0, y: 0, width: 1024, height: 640),
            visibleFrame: CGRect(x: 0, y: 0, width: 1024, height: 615), safeAreaTop: 0, auxiliaryTopLeft: nil,
            auxiliaryTopRight: nil, isBuiltIn: false, isPrimary: true, backingScale: 1))
        t.equal(PanelLayoutEngine.layout(.expanded, geometry: narrow, content: LayoutContent()).bodySize.width,
                max(404, 1024 * 0.44), "narrow screen width rule")
        // ears clamp to the 55 pt free gap measured to the first status item
        let ear = g.maxEarWidth(desired: 40, freeGapRight: 55, freeGapLeft: nil, clearance: 6, minimum: 22)
        t.equal(ear, 40, "ear fits the gap")
        t.equal(g.maxEarWidth(desired: 40, freeGapRight: 30, freeGapLeft: nil, clearance: 6, minimum: 22), 24, "ear clamped")
        t.equal(g.maxEarWidth(desired: 40, freeGapRight: 10, freeGapLeft: nil, clearance: 6, minimum: 22), 22, "ear minimum")

        let ext = NotchGeometry(screen: .sampleExternal)
        t.check(!ext.hasNotch, "external has no notch")
        t.equal(ext.notchRect.midX, ScreenInfo.sampleExternal.frame.midX, "capsule centred")
        t.equal(ext.notchRect.maxY, 1440 - 25 - 6, "capsule 6 pt below the menu bar")
        let extCompact = PanelLayoutEngine.layout(.compact, geometry: ext, content: LayoutContent())
        t.equal(extCompact.style, .floating, "external uses floating style")
        let extFrame = ext.windowFrame(drawnSize: extCompact.drawnSize, padding: 0)
        t.equal(extFrame.maxY, 1440 - 25 - 6, "capsule window top")
        let autoHidden = ScreenInfo(displayID: 3, name: "x", frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                                    visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080), safeAreaTop: 0,
                                    auxiliaryTopLeft: nil, auxiliaryTopRight: nil, isBuiltIn: false, isPrimary: true,
                                    backingScale: 1)
        t.equal(NotchGeometry(screen: autoHidden).notchRect.maxY, 1080 - 24 - 6, "auto-hidden menu bar → assumed height")
        let bogus = ScreenInfo(displayID: 4, name: "x", frame: CGRect(x: 0, y: 0, width: 1000, height: 800),
                               visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 770), safeAreaTop: 30,
                               auxiliaryTopLeft: CGRect(x: 0, y: 770, width: 100, height: 30),
                               auxiliaryTopRight: CGRect(x: 900, y: 770, width: 100, height: 30), isBuiltIn: false,
                               isPrimary: false, backingScale: 1)
        t.check(!NotchGeometry(screen: bogus).hasNotch, "implausible notch width rejected")

        // Display selection
        let screens = [ScreenInfo.sampleExternal.with(primary: true), measured.with(primary: false)]
        t.equal(ScreenSelection.select(screens, policy: .notch).map(\.displayID), [7], "notch policy → built-in")
        t.equal(ScreenSelection.select(screens, policy: .main).map(\.displayID), [2], "main policy → primary")
        t.equal(ScreenSelection.select(screens, policy: .all).count, 2, "all policy")
        t.equal(ScreenSelection.select([ScreenInfo.sampleExternal], policy: .notch).map(\.displayID), [2],
                "notch policy without notch → primary")

        // Menu-bar probe: status item at x 814 → 55 pt gap right of the notch
        let windows = [WindowSample(pid: 1, layer: MenuBarProbe.statusItemLayer, bounds: CGRect(x: 814, y: 0, width: 38, height: 30), owner: "Control Centre"),
                       WindowSample(pid: 1, layer: MenuBarProbe.statusItemLayer, bounds: CGRect(x: 900, y: 0, width: 38, height: 30), owner: "Control Centre"),
                       WindowSample(pid: 99, layer: MenuBarProbe.statusItemLayer, bounds: CGRect(x: 760, y: 0, width: 10, height: 30), owner: "self")]
        let gaps = MenuBarProbe.freeGaps(geometry: g, windows: windows, primaryHeight: 878, ownPID: 99)
        t.equal(gaps.right, 55, "free gap right of notch")
        t.check(gaps.left == nil, "no status items left of notch")
    }

    static func shape(_ t: Run) {
        t.begin("shape")
        let rect = CGRect(x: 0, y: 0, width: 300, height: 100)
        let s = NotchShape(bodyWidth: 200, bodyHeight: 60, topRadius: 10, bottomRadius: 16)
        t.check(s.contains(CGPoint(x: 150, y: 30), in: rect), "centre inside")
        t.check(s.contains(CGPoint(x: 48, y: 1), in: rect), "shoulder flare inside near the top edge")
        t.check(!s.contains(CGPoint(x: 41, y: 9), in: rect), "below the concave shoulder is outside")
        t.check(!s.contains(CGPoint(x: 52, y: 58), in: rect), "outside the rounded bottom corner")
        t.check(!s.contains(CGPoint(x: 150, y: 70), in: rect), "below the body is outside")
        t.check(!s.contains(CGPoint(x: 20, y: 30), in: rect), "beside the body is outside")
        t.equal(s.drawnBounds(in: rect), CGRect(x: 40, y: 0, width: 220, height: 60), "drawn bounds include shoulders")
        let capsule = NotchShape(bodyWidth: 80, bodyHeight: 26, topRadius: 0, bottomRadius: 13, style: .floating)
        t.check(capsule.contains(CGPoint(x: 150, y: 13), in: rect), "capsule centre inside")
        t.check(!capsule.contains(CGPoint(x: 111, y: 1), in: rect), "capsule corner outside")
        let tiny = NotchShape(bodyWidth: 10, bodyHeight: 4, topRadius: 20, bottomRadius: 20)
        t.check(!tiny.path(in: rect).isEmpty, "radii clamp on tiny bodies")
        t.check(NotchShape(bodyWidth: 0, bodyHeight: 0, topRadius: 5, bottomRadius: 5).path(in: rect).isEmpty, "empty body")
    }

    static func hotkeys(_ t: Run) {
        t.begin("hotkey")
        let opt = HotKeyParser.parse("opt+space")
        t.equal(opt?.normalized, "opt+space", "opt+space")
        t.equal(opt?.keyCode, 49, "space key code")
        t.equal(opt?.display, "⌥Space", "display")
        t.equal(HotKeyParser.parse("ctrl+opt+space")?.normalized, "ctrl+opt+space", "ctrl+opt+space")
        t.equal(HotKeyParser.parse("⌥Space")?.normalized, "opt+space", "glyph form")
        t.equal(HotKeyParser.parse("Ctrl-Alt-J")?.normalized, "ctrl+opt+j", "dash form, alt alias")
        t.equal(HotKeyParser.parse("cmd+shift+;")?.keyCode, 41, "punctuation key")
        t.equal(HotKeyParser.parse("ctrl+-")?.normalized, "ctrl+-", "literal minus key")
        t.equal(HotKeyParser.parse("f5")?.normalized, "f5", "bare function key allowed")
        t.check(HotKeyParser.parse("k") == nil, "bare letter rejected")
        t.check(HotKeyParser.parse("hyper+k") == nil, "unknown modifier rejected")
        t.check(HotKeyParser.parse("opt+bogus") == nil, "unknown key rejected")
        t.check(HotKeyParser.parse("") == nil, "empty = off")
    }

    static func sound(_ t: Run) {
        t.begin("sound")
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func at(_ h: Int, _ m: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: h, minute: m))! }
        let night = QuietHours(enabled: true, from: "22:00", to: "08:00")
        t.check(SoundGate.inQuietHours(night, now: at(23, 0), calendar: cal), "23:00 quiet (wrap)")
        t.check(SoundGate.inQuietHours(night, now: at(7, 59), calendar: cal), "07:59 quiet (wrap)")
        t.check(!SoundGate.inQuietHours(night, now: at(8, 0), calendar: cal), "08:00 not quiet")
        t.check(!SoundGate.inQuietHours(night, now: at(12, 0), calendar: cal), "noon not quiet")
        let lunch = QuietHours(enabled: true, from: "13:00", to: "14:00")
        t.check(SoundGate.inQuietHours(lunch, now: at(13, 30), calendar: cal), "daytime window")
        t.check(!SoundGate.inQuietHours(QuietHours(enabled: false, from: "00:00", to: "23:59"), now: at(12, 0), calendar: cal), "disabled")
        t.check(!SoundGate.inQuietHours(QuietHours(enabled: true, from: "9:5x", to: "10:00"), now: at(9, 30), calendar: cal), "bad time ignored")

        var s = ClientSettings.defaults
        let now = at(12, 0)
        func decide(_ ctx: SoundContext = SoundContext(), last: [String: Date] = [:], lastAny: Date? = nil) -> String {
            SoundGate.decide(key: "k", settings: s, context: ctx, now: now, lastPlayed: last, lastAny: lastAny, calendar: cal).reason
        }
        t.equal(decide(), "ok", "plays by default")
        t.equal(decide(SoundContext(locked: true)), "screen locked", "locked mutes")
        t.equal(decide(SoundContext(suppressedUntil: now.addingTimeInterval(3))), "wake grace", "5 s after wake mutes")
        t.equal(decide(SoundContext(focusActive: true)), "focus", "Focus mutes")
        t.equal(decide(last: ["k": now.addingTimeInterval(-1)]), "repeat", "repeat within 1.5 s")
        t.equal(decide(lastAny: now.addingTimeInterval(-0.1)), "too soon", "min gap between chimes")
        s.quietHours = QuietHours(enabled: true, from: "11:00", to: "13:00")
        t.equal(decide(), "quiet hours", "quiet hours mute")
        s.quietHours = .off
        s.sounds = .off
        t.equal(decide(), "sounds off", "off")
        s.sounds = .soft
        s.volume = 0
        t.equal(decide(), "volume 0", "volume 0")
        t.equal(SoundGate.gain(volumePercent: 50), 0.25, "perceptual gain")
        t.equal(SoundGate.gain(volumePercent: 150), 1, "gain clamps")

        for kind in ChimeKind.allCases {
            let (l, r) = ChimeSynth.render(kind)
            let peak = max(l.map(abs).max() ?? 0, r.map(abs).max() ?? 0)
            t.check(l.count > 10_000 && l.count == r.count, "\(kind) chime length", "\(l.count)")
            t.check(abs(peak - 0.6) < 0.001, "\(kind) chime normalised", "\(peak)")
            t.check(abs(l.last ?? 1) < 0.01, "\(kind) chime ends silent")
        }
    }

    static func lifecycle(_ t: Run) {
        t.begin("lifecycle")
        t.equal(Backoff.delay(attempt: 0, closeCode: 1012, jitter: 0), 0.25, "1012 retries fast")
        t.equal(Backoff.delay(attempt: 0, closeCode: nil, jitter: 0), 0.5, "first backoff")
        t.equal(Backoff.delay(attempt: 0, closeCode: 1005, wasHealthy: true, jitter: 0), 0.25, "healthy session retries fast")
        t.equal(Backoff.delay(attempt: 1, closeCode: 1012, wasHealthy: true, jitter: 0), 1, "only the first retry is fast")
        t.equal(Backoff.delay(attempt: 3, closeCode: nil, jitter: 0), 4, "exponential")
        t.equal(Backoff.delay(attempt: 30, closeCode: nil, jitter: 0), 30, "capped at 30 s")
        t.equal(Backoff.delay(attempt: 30, closeCode: nil, jitter: 1), 36, "jitter ±20%")
        t.equal(ExitCode.unauthorized.rawValue, 77, "401 exit code")
        t.equal(ExitCode.badHandshake.rawValue, 64, "bad handshake exit code")
        t.check(!Brand.helperName.isEmpty && Brand.bundleIdentifier.contains(Brand.pluginId), "brand names consistent")
        t.check(Brand.logTag.hasPrefix(Brand.pluginId), "log tag derives from the plugin id")
        t.equal(Loc.russianPlural(1, one: "a", few: "b", many: "c"), "a", "ru plural 1")
        t.equal(Loc.russianPlural(3, one: "a", few: "b", many: "c"), "b", "ru plural 3")
        t.equal(Loc.russianPlural(11, one: "a", few: "b", many: "c"), "c", "ru plural 11")
        t.equal(Loc.russianPlural(22, one: "a", few: "b", many: "c"), "b", "ru plural 22")
        t.equal(Loc(lang: .ru).stateSummary(.needs, 2), "2 ждут", "ru summary")
        t.equal(Loc(lang: .en).rollup(ChildRollup(total: 12, running: 2, needs: 1, error: 0, done: 9)),
                "9/12 done · 1 waiting · 2 working", "rollup line")
    }

    static func fullscreen(_ t: Run) {
        t.begin("fullscreen")
        let screen = ScreenInfo.sampleNotched
        let menuBar = WindowSample(pid: 0, layer: FullscreenClassifier.menuBarLayer, bounds: CGRect(x: 0, y: 0, width: 1512, height: 33), owner: "Window Server")
        let full = WindowSample(pid: 42, layer: 0, bounds: CGRect(x: 0, y: 32, width: 1512, height: 950), owner: "Keynote")
        let zoomed = WindowSample(pid: 42, layer: 0, bounds: CGRect(x: 0, y: 33, width: 1512, height: 900), owner: "Safari")
        func fs(_ w: [WindowSample], front: Int32? = 42) -> Bool {
            FullscreenClassifier.fullscreenDisplays(windows: w, screens: [screen], frontPID: front, primaryHeight: 982).contains(1)
        }
        t.check(fs([full]), "covering window, menu bar gone → fullscreen")
        t.check(!fs([menuBar, full]), "menu bar visible → not fullscreen")
        t.check(!fs([zoomed]), "zoomed window that does not reach the bottom → not fullscreen")
        t.check(!fs([full], front: 7), "covering window of a background app → not fullscreen")
        t.check(!fs([full], front: nil), "no front app → not fullscreen")
    }

    // MARK: Shipped fixtures

    static func fixtures(_ t: Run, dir: URL) {
        t.begin("fixtures")
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        t.check(!files.isEmpty, "fixtures found", dir.path)
        for file in files {
            let name = file.lastPathComponent
            guard let fixture = try? Fixture.load(file) else {
                t.check(false, "\(name) decodes")
                continue
            }
            t.check(!fixture.snapshot.threads.isEmpty, "\(name) has threads")
            let store = Renderer.makeStore(fixture: fixture, onlyAlert: nil)
            let roots = Set(store.groups.map(\.id))
            t.check(store.groups.allSatisfy { !$0.root.isRoot ? $0.isDetachedChild : true },
                    "\(name): only roots (or detached children) are rows")
            t.check(fixture.snapshot.threads.filter { $0.parentId != nil }.allSatisfy { child in
                !roots.contains(child.id) || store.groups.first { $0.id == child.id }?.isDetachedChild == true
            }, "\(name): children grouped")
            if name == "busy.json" {
                t.equal(store.groups.count, 11, "busy: families")
                t.equal(store.familyCounts, fixture.snapshot.counts, "busy: local family counts match server counts")
                t.equal(store.groups.first?.id, "thr_pln01", "busy: oldest request first")
                t.equal(store.groups.first { $0.id == "thr_alp01" }?.children.count, 5, "busy: family of 6")
                t.equal(store.alerts.current?.event.kind, .needs, "busy: needs alert on screen")
                t.equal(store.alerts.items.count, 3, "busy: three alerts queued")
                t.equal(store.ears?.count, 4, "busy: four pending requests in the ears")
            }
            if name == "edge.json" {
                t.equal(fixture.snapshot.settings.language, .en, "edge: English")
                t.check(store.groups.contains { $0.id == "thr_not_in_snapshot" }, "edge: orphan interaction row")
                t.equal(store.groups.first { $0.id == "thr_fan" }?.children.count, 24, "edge: fan-out grouped")
                t.equal(store.threads["thr_min"]?.state, .unknown, "edge: unknown state tolerated")
                t.equal(fixture.alerts.count, 2, "edge: unknown alert kind decoded")
                t.equal(store.alerts.items.count, 1, "edge: unknown alert kind not queued")
            }
        }
    }

    /// Renders one scene in memory to prove the ImageRenderer path works headless.
    static func renderSmoke(_ t: Run, dir: URL) {
        t.begin("render")
        guard let fixture = try? Fixture.load(dir.appendingPathComponent("busy.json")) else {
            t.check(false, "busy.json for render smoke")
            return
        }
        NSApplication.shared.setActivationPolicy(.prohibited)
        for presentation in [Presentation.compact, .expanded] {
            let image = Renderer.render(fixture: fixture, screen: .sampleNotched,
                                        variant: Renderer.Variant(slug: "smoke", presentation: presentation),
                                        caption: "smoke")
            t.check(image != nil && (image?.width ?? 0) >= 1800, "renders \(presentation)", "\(image?.width ?? 0)")
        }
    }
}

extension SelfTest {
    /// Window-controller logic, headless: presentation transitions, grow-then-shrink frames, hit testing,
    /// Esc layering, hotkey, fullscreen, requests answered elsewhere, hidden/floating behaviour.
    static func controller(_ t: Run, dir: URL) {
        t.begin("controller")
        guard let fixture = try? Fixture.load(dir.appendingPathComponent("busy.json")) else {
            t.check(false, "busy.json for controller tests")
            return
        }
        let store = Renderer.makeStore(fixture: fixture, onlyAlert: nil)
        let actions = NotchActions(store: store, sender: DryRunSender(), activator: NoopActivator())
        let geometry = NotchGeometry(screen: .sampleNotched)
        let c = NotchWindowController(geometry: geometry, store: store, actions: actions, headless: true)
        defer { c.close() }
        c.refresh(force: true)
        t.equal(c.model.presentation, .alert, "head of the alert queue shows first")
        t.check(c.isShown && !c.panel.isVisible, "shown logically, never on screen (headless)")
        let alertFrame = c.panel.frame
        t.equal(alertFrame.maxY, geometry.screen.frame.maxY, "window hangs from the top edge")
        t.equal(alertFrame.midX, geometry.notchRect.midX, "window centred on the notch")
        t.check(c.bodyContains(CGPoint(x: geometry.notchRect.midX, y: geometry.screen.frame.maxY - 40)), "body is hit area")
        t.check(!c.bodyContains(CGPoint(x: alertFrame.minX + 3, y: alertFrame.minY + 3)), "shadow padding is click-through")
        t.check(!c.bodyContains(CGPoint(x: alertFrame.minX + 18 + 3, y: alertFrame.maxY - 8)),
                "outside the concave shoulder is click-through")

        c.handle(.selectInteraction("int_q1"))
        t.equal(c.model.presentation, .expanded, "clicking a request opens its card")
        t.equal(c.model.selectedInteractionId, "int_q1", "card selected")
        t.check(store.alerts.current?.event.interactionId != "int_q1", "the clicked alert is dismissed")
        let target = geometry.windowFrame(drawnSize: c.model.layout.drawnSize, padding: c.model.layout.padding)
        t.check(c.panel.frame.contains(alertFrame) && c.panel.frame.contains(target), "window grows to the union first")
        c.settleNow()
        t.equal(c.panel.frame, target, "window settles to the target frame")

        c.escape()
        t.check(c.model.selectedInteractionId == nil && c.model.presentation == .expanded, "Esc: card → list")
        c.escape()
        t.equal(c.model.intent, .none, "Esc: list → collapsed")
        t.equal(c.model.presentation, .alert, "remaining alerts show after collapsing")
        while store.alerts.current != nil { store.dismissAlert() }
        c.refresh()
        c.settleNow()
        t.equal(c.model.presentation, .compact, "ears when nothing is alerting")
        let compactFrame = geometry.windowFrame(drawnSize: c.model.layout.drawnSize, padding: 0)
        t.equal(c.panel.frame, compactFrame, "compact window is exactly the ears")

        c.setFullscreen(true)
        t.equal(c.model.presentation, .hidden, "fullscreen hides the ears")
        store.apply(.alert(AlertEvent(kind: .done, threadId: "thr_doc01", interactionId: nil, title: "x", body: nil,
                                      at: fixture.snapshot.generatedAt + 60_000)))
        c.refresh()
        t.equal(c.model.presentation, .hidden, "fullscreen ignores done alerts")
        store.dismissAlert()
        store.apply(.alert(AlertEvent(kind: .needs, threadId: "thr_cmd01", interactionId: "int_cm1", title: "x",
                                      body: nil, at: fixture.snapshot.generatedAt + 61_000)))
        c.refresh()
        t.equal(c.model.presentation, .alert, "fullscreen still shows requests")
        store.dismissAlert()
        c.setFullscreen(false)
        t.equal(c.model.presentation, .compact, "ears return after fullscreen")

        c.toggleFromHotkey()
        t.equal(c.model.presentation, .expanded, "hotkey expands")
        t.equal(c.model.selectedInteractionId, store.pendingInteractions.first?.id, "hotkey opens the oldest request")
        c.toggleFromHotkey()
        t.equal(c.model.presentation, .compact, "hotkey toggles closed")

        c.handle(.selectInteraction("int_cm1"))
        store.apply(.interactionRemoved(interactionId: "int_cm1", threadId: "thr_cmd01"))
        c.refresh()
        t.check(c.model.selectedInteractionId == nil && c.model.presentation == .expanded,
                "a request answered elsewhere closes its card, the list stays")
        c.handle(.collapse)
        t.equal(c.model.presentation, .compact, "collapse intent")

        // Nothing to show: notched display keeps a notch-sized hover zone, external display orders out.
        let quiet = AppStore()
        quiet.schedulesTimers = false
        quiet.apply(.snapshot(Snapshot.empty))
        let quietActions = NotchActions(store: quiet, sender: DryRunSender(), activator: NoopActivator())
        let n = NotchWindowController(geometry: geometry, store: quiet, actions: quietActions, headless: true)
        n.refresh(force: true)
        t.equal(n.model.presentation, .hidden, "idle → hidden")
        t.check(n.isShown, "notched hidden keeps the hover zone")
        t.check(n.panel.frame.contains(geometry.notchRect) && n.panel.frame.width <= geometry.notchRect.width + 1,
                "hover zone = the camera housing", "\(n.panel.frame) vs \(geometry.notchRect)")
        t.check(n.bodyContains(CGPoint(x: geometry.notchRect.midX, y: geometry.notchRect.midY)), "hover zone hit")
        n.close()
        let e = NotchWindowController(geometry: NotchGeometry(screen: .sampleExternal), store: quiet,
                                      actions: quietActions, headless: true)
        e.refresh(force: true)
        t.check(!e.isShown, "external hidden is ordered out")
        e.close()
    }
}

extension ScreenInfo {
    func with(primary: Bool) -> ScreenInfo {
        var copy = self
        copy.isPrimary = primary
        return copy
    }
}
