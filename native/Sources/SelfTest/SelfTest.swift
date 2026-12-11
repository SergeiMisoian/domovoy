import AppKit
import SwiftUI

// `--selftest [fixturesDir]`: offscreen checks of everything that needs no live display and no bb (SPEC §10.13).
// Prints one line per failure and a final PASS / FAIL line; exit 0 / 1. Owned by WP-7 (tests/QA); WP-0 wrote the
// contract, geometry, keys, strings, tokens, store, presenter and render sections against the frozen seams.
@MainActor
enum SelfTest {
    final class Run {
        private(set) var passed = 0
        private(set) var failures: [String] = []
        private var section = ""
        private(set) var sections: [String: Int] = [:]

        func begin(_ name: String) { section = name }

        func check(_ condition: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
            if condition {
                passed += 1
                sections[section, default: 0] += 1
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
        NSApplication.shared.setActivationPolicy(.prohibited)
        let dir = arguments.first.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? defaultFixturesDir()
        fixtures(run, dir: dir)
        tolerance(run)
        outgoing(run)
        contract(run)
        geometry(run)
        shape(run)
        keys(run)
        hotkeys(run)
        strings(run)
        tokens(run)
        store(run, dir: dir)
        presenter(run, dir: dir)
        audio(run)
        renderSmoke(run, dir: dir)
        Task { @MainActor in
            await BridgeSelfTest.run(run, fixturesDir: dir)
            finish(run)
        }
        dispatchMain()
    }

    private static func finish(_ run: Run) -> Never {
        for failure in run.failures { print("FAIL \(failure)") }
        let summary = run.sections.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        if run.failures.isEmpty {
            print("PASS \(run.passed) checks (\(summary))")
            exit(HelperExit.ok.rawValue)
        }
        print("FAIL \(run.failures.count) of \(run.total) checks")
        exit(HelperExit.selfTestFailed.rawValue)
    }

    /// src/contract/fixtures of the plugin these sources belong to (walks up from this file to package.json).
    static func defaultFixturesDir() -> URL {
        var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<8 {
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("package.json").path) {
                return url.appendingPathComponent("src/contract/fixtures", isDirectory: true)
            }
            url.deleteLastPathComponent()
        }
        return URL(fileURLWithPath: "src/contract/fixtures", isDirectory: true)
    }

    static func load<T: Decodable>(_ type: T.Type, _ dir: URL, _ name: String) -> T? {
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("\(name).json")) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - Contract fixtures: decode every file, compare counts, re-encode and compare (nulls normalised)

    struct IndexFile: Decodable {
        struct Entry: Decodable { var name: String; var file: String; var schema: String; var many: Bool; var count: Int }
        var contract: String
        var fixtures: [Entry]
    }

    /// JSON tree with null-valued keys removed (absent and null are the same thing to the mirror).
    static func normalized(_ value: Any) -> Any {
        if let dict = value as? [String: Any] {
            var out: [String: Any] = [:]
            for (k, v) in dict where !(v is NSNull) { out[k] = normalized(v) }
            return out
        }
        if let array = value as? [Any] { return array.map(normalized) }
        return value
    }

    static func sameJSON(_ a: Data, _ b: Data) -> (Bool, String) {
        guard let x = try? JSONSerialization.jsonObject(with: a), let y = try? JSONSerialization.jsonObject(with: b) else {
            return (false, "not JSON")
        }
        let nx = normalized(x) as AnyObject
        let ny = normalized(y) as AnyObject
        if nx.isEqual(ny) { return (true, "") }
        return (false, firstDifference(normalized(x), normalized(y), path: "$"))
    }

    static func firstDifference(_ a: Any, _ b: Any, path: String) -> String {
        if let da = a as? [String: Any], let db = b as? [String: Any] {
            for key in Set(da.keys).union(db.keys).sorted() {
                guard let va = da[key] else { return "\(path).\(key) missing after decode → encode" }
                guard let vb = db[key] else { return "\(path).\(key) appeared after decode → encode" }
                if !(va as AnyObject).isEqual(vb) { return firstDifference(va, vb, path: "\(path).\(key)") }
            }
            return path
        }
        if let aa = a as? [Any], let ab = b as? [Any] {
            guard aa.count == ab.count else { return "\(path) count \(aa.count) vs \(ab.count)" }
            for (i, (va, vb)) in zip(aa, ab).enumerated() where !(va as AnyObject).isEqual(vb) {
                return firstDifference(va, vb, path: "\(path)[\(i)]")
            }
            return path
        }
        return "\(path): \(a) vs \(b)"
    }

    /// Decodes one value of a contract schema and re-encodes it. Returns (count, re-encoded data) or nil.
    static func roundTrip(schema: String, data: Data) throws -> (count: Int, data: Data)? {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder.contract
        func one<T: Codable>(_ type: T.Type, count: (T) -> Int) throws -> (Int, Data) {
            let value = try decoder.decode(T.self, from: data)
            return (count(value), try encoder.encode(value))
        }
        switch schema {
        case "Snapshot": return try one(Snapshot.self) { $0.families.count + $0.requests.count }
        case "Patch": return try one(Patch.self) { $0.ops.count }
        case "Transient": return try one(Transient.self) { _ in 1 }
        case "Handshake": return try one(Handshake.self) { _ in 1 }
        case "Health": return try one(Health.self) { _ in 1 }
        default: return nil
        }
    }

    static func roundTripMany(schema: String, data: Data) throws -> (count: Int, data: Data)? {
        let decoder = JSONDecoder()
        let encoder = JSONEncoder.contract
        switch schema {
        case "ServerMessage":
            let values = try decoder.decode([ServerMessage.Wire].self, from: data)
            return (values.filter { if case .unknown = $0.message { return false } else { return true } }.count,
                    try encoder.encode(values))
        case "ClientMessage":
            let raw = try JSONSerialization.jsonObject(with: data) as? [Any] ?? []
            let messages = try raw.map { try ClientMessage.decode(JSONSerialization.data(withJSONObject: $0)) }
            return (messages.compactMap { $0 }.count, try encoder.encode(messages.compactMap { $0 }))
        case "Intent":
            let values = try decoder.decode([Intent].self, from: data)
            return (values.filter { if case .unknown = $0 { return false } else { return true } }.count, try encoder.encode(values))
        case "IntentResult":
            let values = try decoder.decode([IntentResult].self, from: data)
            return (values.count, try encoder.encode(values))
        case "NowLine":
            let values = try decoder.decode([NowLine].self, from: data)
            return (values.filter { $0.verb != .unknown }.count, try encoder.encode(values))
        default: return nil
        }
    }

    static func fixtures(_ t: Run, dir: URL) {
        t.begin("fixtures")
        guard let indexData = try? Data(contentsOf: dir.appendingPathComponent("index.json")),
              let index = try? JSONDecoder().decode(IndexFile.self, from: indexData) else {
            t.check(false, "index.json readable", dir.path)
            return
        }
        t.equal(index.contract, Contract.id, "fixtures are for \(Contract.id)")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let listed = Set(index.fixtures.map(\.file))
        for file in files where file.hasSuffix(".json") && file != "index.json" {
            t.check(listed.contains(file), "\(file) is listed in index.json")
        }
        t.check(index.fixtures.count >= 19, "every fixture family present", "\(index.fixtures.count)")
        for entry in index.fixtures {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent(entry.file)) else {
                t.check(false, "\(entry.file) readable")
                continue
            }
            do {
                let result = entry.many ? try roundTripMany(schema: entry.schema, data: data)
                    : try roundTrip(schema: entry.schema, data: data)
                guard let result else {
                    t.check(false, "\(entry.file): schema \(entry.schema) known to the mirror")
                    continue
                }
                t.equal(result.count, entry.count, "\(entry.file) decodes every item")
                let (same, where_) = sameJSON(data, result.data)
                t.check(same, "\(entry.file) re-encodes to the same JSON (mirror complete)", where_)
            } catch {
                t.check(false, "\(entry.file) decodes", BridgeClient.describe(error))
            }
            // Server messages also route through the ServerMessage envelope.
            if ["Snapshot", "Patch", "Transient"].contains(entry.schema), !entry.many {
                let routed = try? ServerMessage.decode(data)
                switch (entry.schema, routed) {
                case ("Snapshot", .snapshot?), ("Patch", .patch?), ("Transient", .transient?): t.check(true, "\(entry.file) routes")
                default: t.check(false, "\(entry.file) routes as \(entry.schema)", "\(String(describing: routed))")
                }
            }
        }
        // Spot checks on the busy snapshot (realistic content the views rely on).
        if let busy = load(Snapshot.self, dir, "snapshot-busy") {
            t.check(busy.families.count >= 8, "busy: ≥ 8 families", "\(busy.families.count)")
            t.equal(busy.ears.left, .needs(glyph: .question, count: busy.requests.count), "busy: left ear = oldest request kind")
            let judge = busy.family("thr_judge")
            t.equal(judge?.ladder?.count, 24, "busy: 24-segment ladder")
            t.equal(judge?.lane, .working, "busy: fan-out with a hoisted request stays in «В работе»")
            let hoisted = busy.request("req_q_judge")
            t.equal(hoisted?.breadcrumb.count, 2, "busy: grandchild question carries its breadcrumb")
            t.equal(hoisted?.question?.questions.first?.options.count, 3, "busy: 3 options")
            let dangers = Set(busy.requests.compactMap { $0.approval?.danger })
            t.check(dangers.contains(.send) && dangers.contains(.forcePush), "busy: dangerous send and force push")
            t.equal(Set(busy.requests.compactMap { $0.approval?.subject }),
                    Set([.command, .fileChange, .permissionGrant, .toolUse]), "busy: all four approval subjects")
            t.check(busy.families.contains { $0.error?.rateLimit != nil }, "busy: rate-limited failure")
            t.check(busy.families.contains { $0.now?.verb == .silent && $0.now?.last != nil }, "busy: «Молчит … последнее»")
            t.check(busy.families.contains { $0.now?.verb == .limit }, "busy: «лимит параллельности»")
            t.check(busy.families.contains { $0.result?.hasQuestion == true }, "busy: Итог with a question")
            t.equal(busy.requests.map(\.createdAt), busy.requests.map(\.createdAt).sorted(), "busy: requests oldest first")
            t.equal(busy.families.map(\.rank), Array(busy.families.indices), "busy: ranks are positions")
        } else { t.check(false, "snapshot-busy decodes") }
        if let en = load(Snapshot.self, dir, "snapshot-en") {
            t.equal(en.state.lang, .en, "snapshot-en is English")
            t.equal(en.requests.first?.question?.questions.count, 2, "snapshot-en: multi-question")
        }
        if let quiet = load(Snapshot.self, dir, "snapshot-quiet") {
            t.check(quiet.ears.quiet && quiet.state.presenting && quiet.state.quietUntil != nil, "snapshot-quiet: Тишина + показ")
        }
        if let empty = load(Snapshot.self, dir, "snapshot-empty") { t.check(empty.ears.isEmpty, "snapshot-empty is Покой") }
    }

    // MARK: - Tolerance (unknown enums, lossy arrays, missing optionals)

    static func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T? {
        try? JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    static func tolerance(_ t: Run) {
        t.begin("tolerance")
        let snap = decode(Snapshot.self, """
            {"type":"snapshot","rev":3,"now":"2026-12-11T17:42:00.000Z",
             "ears":{"left":{"kind":"sparkle","count":2},"right":{"kind":"work","count":1,"progress":7},"fuel":"plasma","quiet":false},
             "requests":[{"id":"r1","threadId":"t1","kind":"telepathy","title":{"tag":null,"text":"x"}},{"threadId":"no-id"},
                         {"id":"r2","threadId":"t2","kind":"approval","approval":{"subject":"teleport","decisions":["allow_once","allow_forever"],"danger":"meteor"}}],
             "families":[{"id":"f1","state":"hibernating","lane":"elsewhere","ladder":["done","sparkle"],"members":[{"id":"m1","state":"done"},{"nope":1}],
                          "now":{"verb":"juggle","last":{"verb":"test"}}},{"title":"no id"}],
             "counts":{"requests":"2"},"usage":[{"provider":"codex","usedPercent":150},{"bad":true}],
             "state":{"lang":"de","settings":{"volume":400,"showWork":"sometimes"}},"futureField":{"x":1}}
            """)
        t.check(snap != nil, "a snapshot with unknown values still decodes")
        guard let snap else { return }
        t.equal(snap.ears.left, .none, "unknown left ear kind → none")
        t.equal(snap.ears.right, .work(count: 1, progress: 1), "progress clamped to 1")
        t.equal(snap.ears.fuel, .unknown, "unknown fuel → .unknown")
        t.equal(snap.requests.count, 2, "request without id dropped")
        t.equal(snap.requests.first?.kind, .unknown, "unknown request kind → .unknown")
        t.equal(snap.requests.first?.familyId, "t1", "missing familyId → threadId")
        let approval = snap.requests.last?.approval
        t.equal(approval?.subject, .unknown, "unknown subject → .unknown")
        t.equal(approval?.decisions, [.allowOnce, .unknown], "unknown decision kept as .unknown")
        t.equal(approval?.offered, [.allowOnce], "unknown decisions are never offered")
        t.equal(approval?.danger, .unknown, "unknown danger still counts as dangerous")
        t.check(approval?.isDangerous == true, "isDangerous")
        t.equal(snap.families.count, 1, "family without id dropped")
        let f = snap.families.first
        t.equal(f?.state, .unknown, "unknown family state")
        t.equal(f?.lane, .unknown, "unknown lane")
        t.equal(f?.ladder, [.done, .unknown], "unknown ladder segment")
        t.equal(f?.members.count, 1, "bad member skipped")
        t.equal(f?.now?.verb, .unknown, "unknown verb")
        t.equal(f?.now?.last?.verb, .test, "nested last line")
        t.equal(snap.counts.requests, 2, "numeric string count")
        t.equal(snap.usage?.count, 1, "bad meter skipped")
        t.equal(snap.usage?.first?.usedPercent, 100, "usedPercent clamped")
        t.equal(snap.state.lang, .ru, "unknown lang → ru")
        t.equal(snap.state.settings.volume, 100, "volume clamped")
        t.equal(snap.state.settings.showWork, .always, "unknown showWork → default")
        t.equal(snap.state.settings.hotkey, "ctrl+option+k", "missing hotkey → default")

        t.equal(decode(Patch.self, #"{"type":"patch","rev":5,"ops":[{"op":"teleport"},{"op":"familyRemove","id":"x"},{"op":"family"}]}"#)?.ops,
                [.unknown(op: "teleport"), .familyRemove(id: "x")], "unknown op kept as .unknown, broken op skipped")
        if case .unknown(let kind)? = decode(Transient.self, #"{"type":"transient","id":"t","at":"","kind":"fireworks"}"#)?.kind {
            t.equal(kind, "fireworks", "unknown transient kind")
        } else { t.check(false, "unknown transient kind decodes") }
        t.equal(try? ServerMessage.decode(Data(#"{"type":"hologram"}"#.utf8)), .unknown(type: "hologram"), "unknown message type")
        t.check((try? ServerMessage.decode(Data("not json".utf8))) == nil, "garbage fails")
        t.equal(decode(IntentResult.self, #"{"ok":true,"flash":"ok.teleported"}"#), .ok(IntentSuccess(flash: .unknown)),
                "unknown flash key → .unknown (shown as nothing)")
        t.equal(decode(IntentResult.self, #"{"ok":false,"code":"meteor"}"#), .failed(code: .unknown, message: nil), "unknown error code")
        t.equal(decode(Intent.self, #"{"type":"levitate"}"#), .unknown(type: "levitate"), "unknown intent type")
        let minimal = decode(Snapshot.self, #"{"type":"snapshot"}"#)
        t.equal(minimal?.families.count, 0, "an empty snapshot decodes with defaults")
        t.equal(minimal?.ears, Ears.none, "missing ears → none")
    }

    // MARK: - What the helper sends is exact (the server's zod is strict)

    static func keysOf(_ value: some Encodable) -> [String: Any] {
        guard let data = try? JSONEncoder.contract.encode(value),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    static func outgoing(_ t: Run) {
        t.begin("outgoing")
        let retry = keysOf(Intent.retry(threadId: "t", at: nil))
        t.check(retry["at"] is NSNull, "retry.at nil is sent as null")
        t.equal(Set(retry.keys), ["type", "threadId", "at"], "retry has exactly its keys")
        let answer = keysOf(Intent.answer(requestId: "r", answers: ["q1": AnswerValue(selected: ["a"])]))
        let q1 = (answer["answers"] as? [String: Any])?["q1"] as? [String: Any]
        t.check(q1 != nil && q1?["freeText"] == nil, "answer omits an absent freeText")
        let hello = keysOf(ClientMessage.hello(contract: Contract.id, helper: "h", geometry: nil, hotkey: nil))
        t.check(hello["geometry"] is NSNull && hello["hotkey"] is NSNull, "hello sends null geometry / hotkey")
        let viewport = keysOf(ClientMessage.viewport(.none))
        t.equal(Set(viewport.keys), ["type", "surface", "familyIds", "expanded", "cardRequestId", "resultFamilyId"], "viewport keys")
        let presence = keysOf(ClientMessage.presence(Presence(away: false, bbFrontmost: true, fullscreen: nil, reduceMotion: false)))
        t.check(presence["fullscreen"] is NSNull && presence["hotkey"] == nil, "presence: fullscreen null, hotkey omitted")
        let geometry = keysOf(StageGeometry.thisMac.report(ear: 28))
        t.equal(geometry["mode"] as? String, "notch", "geometry mode")
        t.equal((geometry["notch"] as? [String: Any])?["w"] as? Double, 166, "geometry notch width")
        t.equal(geometry["gap"] as? Double, 55, "geometry gap")
        let external = keysOf(StageGeometry.external.report(ear: 28))
        t.check(external["notch"] is NSNull && external["gap"] is NSNull, "external: notch and gap null")
        let log = keysOf(ClientMessage.log(lvl: .warn, area: String(repeating: "a", count: 60), msg: "m"))
        t.equal((log["area"] as? String)?.count, 40, "log area cut to 40")
    }

    // MARK: - Contract helpers, handshake

    static func contract(_ t: Run) {
        t.begin("contract")
        t.check(Contract.sameMajor("domovoy.v1"), "same major")
        t.check(Contract.sameMajor("domovoy.v1.4"), "minor ok")
        t.check(!Contract.sameMajor("domovoy.v2"), "major 2 differs")
        t.check(!Contract.sameMajor("notchwip"), "old contract differs")
        let good = #"{"baseUrl":"http://127.0.0.1:38886/api/v1/plugins/domovoy/http","token":"t0k","pluginId":"domovoy","contract":"domovoy.v1","lang":"en","logLevel":"debug"}"#
        if case .success(let hs) = ProcessLifecycle.validate(good) {
            t.equal(hs.lang, .en, "handshake lang")
            t.equal(hs.logLevel, .debug, "handshake logLevel")
        } else { t.check(false, "valid handshake accepted") }
        t.equal(failure(ProcessLifecycle.validate(#"{"baseUrl":"http://example.com/x","token":"t","contract":"domovoy.v1"}"#)),
                .notLoopback, "non-loopback refused")
        t.equal(failure(ProcessLifecycle.validate(#"{"baseUrl":"http://127.0.0.1:1","token":"","contract":"domovoy.v1"}"#)),
                .emptyToken, "empty token refused")
        t.equal(failure(ProcessLifecycle.validate(#"{"baseUrl":"http://127.0.0.1:1","token":"t","contract":"domovoy.v2"}"#)),
                .contract("domovoy.v2"), "other contract refused")
        t.equal(failure(ProcessLifecycle.validate("{")), .malformed, "garbage refused")
        t.check(ProcessLifecycle.isLoopback("http://localhost:9/x") && !ProcessLifecycle.isLoopback("file:///etc"), "loopback rule")
        t.equal(HelperExit.contractMismatch.rawValue, 65, "exit 65 = contract mismatch")
        t.equal(HelperExit.unauthorized.rawValue, 66, "exit 66 = unauthorized")
        t.equal(HelperExit.alreadyRunning.rawValue, 73, "exit 73 = already running")
        t.check("2026-12-11T17:42:00.000Z".date != nil && "2026-12-11T17:42:00Z".date != nil, "Instant parses")
    }

    static func failure(_ r: Result<Handshake, ProcessLifecycle.HandshakeProblem>) -> ProcessLifecycle.HandshakeProblem? {
        if case .failure(let p) = r { return p }
        return nil
    }

    // MARK: - Geometry and the neck rule (P0-03)

    static func geometry(_ t: Run) {
        t.begin("geometry")
        let mac = StageGeometry.thisMac
        t.check(mac.hasNotch, "this Mac has a notch")
        t.equal(mac.notch, CGSize(width: 166, height: 29), "this Mac N = 166 × 29")
        t.equal(mac.menuBar, 30, "this Mac M = 30")
        t.equal(mac.bandHeight, 30, "band = max(M, N.h)")
        t.equal(mac.cx, 676, "cx = centre of the gap")
        t.equal(StageGeometry.mbp14.notch.width, 185, "14″ N.w")
        t.check(!StageGeometry.external.hasNotch, "external has no notch (capsule)")
        t.equal(StageGeometry.external.menuBar, 25, "external M = 25")
        t.equal(StageGeometry.mbp16.panelWidth, 600, "panel P = 600")
        t.equal(StageGeometry.thisMac.panelMaxHeight, 640, "panel cap = min(640, visible − 80)")
        t.equal(Tokens.Geometry.earWidth(forCount: 7), 28, "E = 28 for 1 digit")
        t.equal(Tokens.Geometry.earWidth(forCount: 42), 36, "E = 36 for 2 digits")
        t.equal(Tokens.Geometry.earWidth(forCount: 120), 44, "E = 44 for 99+")
        for E in Tokens.Geometry.earWidths {
            t.check(NeckRule.clearsStatusItems(mac, ear: E), "this Mac: ear \(Int(E)) + shoulder ≤ G − 4 (status item uncovered)")
        }
        // Neck rule for 4 geometries × 3 ear widths × every unsolicited content height.
        for g in StageGeometry.references {
            for E in Tokens.Geometry.earWidths {
                let ears = ShapeSpec.ears(g, ear: E)
                var ok = true
                for content: CGFloat in [70, 84, 96, 100, 112, 132, 148, 166, 220] {
                    let neck = ShapeSpec.neck(g, ear: E, content: content)
                    if !NeckRule.holds(neck, ears: ears, band: g.bandHeight) { ok = false }
                }
                t.check(ok, "neck rule: \(g.screen.name), E \(Int(E))")
            }
            // Negative control: a neck wider than the ears in the band must fail the rule.
            var wide = ShapeSpec.neck(g, ear: 28, content: 96)
            wide.neckW += 20
            t.check(!NeckRule.holds(wide, ears: .ears(g, ear: 28), band: g.bandHeight), "rule rejects a wide neck: \(g.screen.name)")
            // The opened panel is exempt (shoulders over the menu bar are allowed).
            t.check(NeckRule.holds(.shoulders(g, width: g.panelWidth, height: 400), ears: .ears(g, ear: 28), band: g.bandHeight),
                    "panel is not unsolicited")
        }
        t.equal(StageGeometry.choose([StageGeometry.external.screen, StageGeometry.thisMac.screen])?.hasNotch, true,
                "P0 screen policy prefers the notched built-in")
        t.equal(StageGeometry.choose([StageGeometry.external.screen])?.hasNotch, false, "no notch → capsule")
    }

    static func shape(_ t: Run) {
        t.begin("shape")
        let g = StageGeometry.mbp14
        let specs: [(String, ShapeSpec)] = [
            ("dormant", .dormant(g)), ("ears", .ears(g, ear: 36)), ("nod", .ears(g, ear: 36, dip: 6)),
            ("neck", .neck(g, ear: 36, content: 96)), ("panel", .shoulders(g, width: 600, height: 560)),
        ]
        for (name, spec) in specs {
            let path = NotchShape(spec: spec).path(in: CGRect(x: 0, y: 0, width: 720, height: spec.height + 1))
            let box = path.boundingRect
            t.check(!path.isEmpty && box.width.isFinite && box.height.isFinite && !box.width.isNaN, "\(name) path is finite")
            t.check(abs(box.midX - 360) < 0.5, "\(name) is centred on cx", "\(box.midX)")
            t.check(abs(box.maxY - spec.height) < 0.5, "\(name) bottom = height", "\(box.maxY) vs \(spec.height)")
            t.check(box.width <= spec.outerWidth + 0.5, "\(name) within its outer width")
        }
        let neck = ShapeSpec.neck(g, ear: 36, content: 96)
        t.equal(bandWidth(neck, 20), g.notch.width + 72, "neck width in the band = N.w + 2E")
        t.equal(bandWidth(neck, 80), 420, "body width below the flare = 420")
        t.check(bandWidth(neck, neck.height - 1) < 420, "bottom corners narrow the body")
        t.check(neck.unsolicited && !ShapeSpec.ears(g, ear: 28).unsolicited, "unsolicited flag")
        let a = ShapeSpec.ears(g, ear: 28)
        var b = a
        b.animatableData = neck.animatableData
        t.equal(b.bodyW, neck.bodyW, "animatableData round-trips")
        t.check(Presentation.alert(ids: ["x"], index: 0).isUnsolicited && Presentation.peek.isUnsolicited
                && !Presentation.panel(lane: .all, selection: nil).isUnsolicited, "presentation unsolicited flags")
    }

    // MARK: - Keys by physical code (P0-05)

    static func keys(_ t: Run) {
        t.begin("keys")
        let none: KeyRouter.Modifiers = []
        let shift: KeyRouter.Modifiers = .shift
        let cmd: KeyRouter.Modifiers = .command
        t.equal(KeyRouter.command(keyCode: 16, modifiers: none), .yes, "y (16, RU Н) → yes")
        t.equal(KeyRouter.command(keyCode: 16, modifiers: shift), .yesSession, "⇧Y → session")
        t.equal(KeyRouter.command(keyCode: 45, modifiers: none), .no, "n (45, RU Т) → no")
        t.equal(KeyRouter.command(keyCode: 45, modifiers: shift), .noReason, "⇧N → reason")
        t.equal(KeyRouter.command(keyCode: 15, modifiers: none), .reply, "r (15, RU К)")
        t.equal(KeyRouter.command(keyCode: 31, modifiers: none), .openInBb, "o (31, RU Щ)")
        t.equal(KeyRouter.command(keyCode: 14, modifiers: none), .markRead, "e (14, RU У)")
        t.equal(KeyRouter.command(keyCode: 14, modifiers: shift), .archive, "⇧E → archive")
        let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
        for (i, code) in digits.enumerated() {
            t.equal(KeyRouter.command(keyCode: code, modifiers: none), .option(i + 1), "digit \(i + 1) (code \(code))")
        }
        t.equal(KeyRouter.command(keyCode: 6, modifiers: cmd), .undo, "⌘Z")
        t.equal(KeyRouter.command(keyCode: 47, modifiers: cmd), .stop, "⌘.")
        t.equal(KeyRouter.command(keyCode: 36, modifiers: none), .open, "↩ opens, never approves")
        t.check(KeyRouter.command(keyCode: 36, modifiers: none) != .yes, "⏎ is not yes")
        t.equal(KeyRouter.command(keyCode: 53, modifiers: none), .escape, "Esc")
        t.equal(KeyRouter.command(keyCode: 44, modifiers: none), .search, "/")
        t.equal(KeyRouter.command(keyCode: 44, modifiers: shift), .help, "?")
        t.equal(KeyRouter.command(keyCode: 38, modifiers: none), .next, "j")
        t.equal(KeyRouter.command(keyCode: 40, modifiers: none), .prev, "k")
        t.equal(KeyRouter.command(keyCode: 123, modifiers: none, context: .card), .pagePrev, "← in a card pages")
        t.equal(KeyRouter.command(keyCode: 123, modifiers: none, context: .panel), .collapse, "← in the panel collapses")
        t.equal(KeyRouter.command(keyCode: 48, modifiers: shift), .lanePrev, "⇧Tab")
        t.check(KeyRouter.command(keyCode: 16, modifiers: .control) == nil, "⌃y is not ours")
    }

    static func hotkeys(_ t: Run) {
        t.begin("hotkey")
        let spec = HotKeyParser.parse("ctrl+option+k")
        t.equal(spec?.keyCode, 40, "⌃⌥K key code 40 (RU Л)")
        t.equal(spec?.normalized, "ctrl+option+k", "normal form")
        t.equal(HotKeyParser.parse("Option+Ctrl+K")?.normalized, "ctrl+option+k", "order and case normalised")
        t.equal(HotKeyParser.parse("⌃⌥K")?.normalized, "ctrl+option+k", "glyph chords")
        t.equal(HotKeyParser.problem("ctrl+option+k"), nil, "default chord ok")
        t.equal(HotKeyParser.problem("ctrl+space"), "reserved", "⌃Space switches the layout")
        t.equal(HotKeyParser.problem("ctrl+option+space"), "reserved", "⌃⌥Space switches the layout")
        t.equal(HotKeyParser.problem("option+space"), "reserved", "⌥Space is island's")
        t.equal(HotKeyParser.problem("shift+k"), "noCtrlOrCmd", "needs ⌃ or ⌘")
        t.equal(HotKeyParser.problem("hyper+k"), "invalid", "garbage")
        t.equal(Brand.defaultHotKey, HelperSettings.defaults.hotkey, "brand default = settings default")
    }

    // MARK: - Strings and plurals (P0-21)

    static func strings(_ t: Run) {
        t.begin("strings")
        let cases: [(Int, PluralCategory)] = [(0, .many), (1, .one), (2, .few), (5, .many), (11, .many), (12, .many),
                                              (21, .one), (22, .few), (25, .many), (111, .many)]
        for (n, expected) in cases { t.equal(Plural.category(Double(n), lang: .ru), expected, "ru plural \(n)") }
        t.equal(Plural.category(1.5, lang: .ru), .other, "ru fraction → other")
        t.equal(Plural.category(1, lang: .en), .one, "en 1")
        t.equal(Plural.category(2, lang: .en), .other, "en 2")
        let ru = Strings(lang: .ru)
        t.equal(ru.t("band.needs", ["n": 2]), "2 ждут вас", "band.needs 2")
        t.equal(ru.t("band.needs", ["n": 1]), "1 ждёт вас", "band.needs 1")
        t.equal(ru.t("a11y.ears.needs", ["n": 2]), "Домовой: 2 запроса ждут ответа", "a11y 2")
        t.equal(ru.t("a11y.ears.needs", ["n": 5]), "Домовой: 5 запросов ждут ответа", "a11y 5")
        t.equal(ru.t("a11y.ears.work", ["n": 3]), "в работе 3 треда", "work 3")
        t.equal(ru.t("wait.children", ["n": 21]), "Ждёт 21 дочерний", "children 21")
        t.equal(ru.t("now.edit", ["file": "keys.ts", "more": 2]), "Правит keys.ts (+2 файла)", "select + nested plural")
        t.equal(ru.t("now.edit", ["file": "keys.ts", "more": 0]), "Правит keys.ts", "select 0 branch")
        t.equal(ru.t("card.familyDone", ["done": 24, "total": 24, "failed": 2]), "Готово: 24/24 · 2 с ошибкой", "familyDone")
        t.equal(ru.t("pager", ["i": 1, "n": 3]), "1 из 3", "pager")
        t.equal(Strings(lang: .en).t("band.needs", ["n": 2]), "2 waiting for you", "en band.needs")
        t.equal(ru.t("no.such.key"), "no.such.key", "missing key shows the key")
        // Completeness: both languages carry the same keys; every flash key and every request kind has copy.
        t.equal(Set(StringTable.ru.keys), Set(StringTable.en.keys), "RU and EN have the same keys")
        for key in FlashKey.known.map(\.rawValue) + ["ok.sending", "err.resolved", "err.expired", "err.offline", "err.generic"] {
            t.check(Strings.has(key, lang: .ru) && Strings.has(key, lang: .en), "copy for \(key)")
        }
        for kind in RequestKind.known { t.check(Strings.has(Tokens.State.request(kind).key, lang: .ru), "kind word for \(kind)") }
        for danger in Danger.known { t.check(Strings.has("danger.\(danger.rawValue)", lang: .ru), "danger copy \(danger)") }
        // No uppercase Cyrillic words (SPEC §7.4).
        let upper = StringTable.ru.filter { _, v in
            v.split(whereSeparator: { !$0.isLetter }).contains { word in
                word.count >= 2 && word.allSatisfy { ("А"..."Я").contains($0) || $0 == "Ё" }
            }
        }
        t.check(upper.isEmpty, "no uppercase Cyrillic", "\(upper.keys.sorted())")
    }

    // MARK: - Tokens (§7): contrast, sizes, motion caps

    static func tokens(_ t: Run) {
        t.begin("tokens")
        let C = Tokens.Contrast.self
        let P = Tokens.Palette.self
        func near(_ value: Double, _ spec: Double) -> Bool { abs(value - spec) <= 0.3 }
        t.check(C.ratio(P.textTertiary) >= C.minimumText, "tertiary ≥ 4.5 : 1", "\(C.ratio(P.textTertiary))")
        t.check(near(C.ratio(P.textTertiary), 4.6), "tertiary ≈ 4.6", "\(C.ratio(P.textTertiary))")
        t.check(near(C.ratio(P.textSecondary), 7.8), "secondary ≈ 7.8", "\(C.ratio(P.textSecondary))")
        t.check(C.ratio(P.textPrimary) > 18, "primary ≈ 19.3", "\(C.ratio(P.textPrimary))")
        t.check(near(C.ratio(P.amber), 12.0), "amber ≈ 12.0", "\(C.ratio(P.amber))")
        t.check(near(C.ratio(P.coral), 7.5), "coral ≈ 7.5", "\(C.ratio(P.coral))")
        t.check(near(C.ratio(P.mint), 12.7), "mint ≈ 12.7", "\(C.ratio(P.mint))")
        t.check(C.ratio(P.textTertiaryHC) > C.ratio(P.textTertiary), "Increase Contrast raises tertiary")
        t.equal(P.projectMarks.count, 8, "8 dusty project marks")
        t.check(Tokens.Typography.all.allSatisfy { $0.size >= Tokens.Typography.minimumSize }, "no text below 10.5 pt")
        let springs = Tokens.Motion.allSprings
        t.equal(springs.count, 12, "12 springs")
        t.check(springs.allSatisfy { $0.response <= Tokens.Motion.maxTransition }, "every transition ≤ 0.5 s")
        t.equal(Tokens.Ladder.maxWidth, 95, "ladder ≤ 96 pt")
        t.equal(Tokens.Sound.gain(volumePercent: 25), 0.0625, "volume curve v²")
        t.check(Tokens.Sound.spec(.knock) != nil && Tokens.Sound.spec(.done) != nil && Tokens.Sound.spec(.fail) != nil, "three cues")
        t.equal(Tokens.State.request(.question).symbol, "questionmark.circle.fill", "question glyph")
        t.equal(Tokens.State.family(.stalled).symbol, "hourglass", "stalled glyph")
        t.check(NSImage(systemSymbolName: Tokens.State.approval.symbol ?? "", accessibilityDescription: nil) != nil, "SF Symbols resolve")
    }

    // MARK: - Store and presenter seams

    static func store(_ t: Run, dir: URL) {
        t.begin("store")
        guard let busy = load(Snapshot.self, dir, "snapshot-busy"),
              let p1 = load(Patch.self, dir, "patch-busy"), let p2 = load(Patch.self, dir, "patch-misc") else {
            t.check(false, "fixtures for the store load")
            return
        }
        let store = Store()
        var resyncs: [Int] = []
        var facts = 0
        store.onResync = { resyncs.append($0) }
        store.onFactsChanged = { facts += 1 }
        store.replace(busy)
        t.equal(store.conn, .live, "snapshot → live")
        t.check(store.apply(p1), "patch rev 42 applies")
        t.equal(store.snap.rev, 42, "rev 42")
        t.equal(store.requests.count, busy.requests.count - 1, "requests op replaced the list")
        t.equal(store.family("thr_asana")?.now?.toolVerb, .move, "family op upserted")
        t.equal(store.snap.ears.fuel, .coral, "ears op")
        t.check(store.apply(p1) && store.snap.rev == 42, "a repeated older patch is ignored quietly")
        t.check(store.apply(p2), "patch rev 43 applies")
        t.check(store.family("thr_readme") == nil, "familyRemove")
        t.equal(store.snap.usage == nil, true, "usage op to null")
        t.check(store.snap.state.quietUntil != nil, "state op")
        var gap = p2
        gap.rev = 99
        t.check(!store.apply(gap), "a rev gap is refused")
        t.equal(resyncs.last, 43, "…and asks for a resync from 43")
        t.check(facts >= 3, "facts-changed callbacks fire")
        var seen: [String] = []
        store.onTransient = { seen.append($0.id) }
        if let alert = load(Transient.self, dir, "transient-alert") {
            t.check(store.receive(alert), "first transient delivered")
            t.check(!store.receive(alert), "repeat ignored")
            for i in 0..<70 { store.receive(Transient(id: "x\(i)", at: "", kind: .unknown(kind: "k"))) }
            t.check(store.receive(alert), "the ring forgets after 64")
        }
        t.equal(seen.first, "tr_alert_0001", "onTransient forwards")
    }

    static func presenter(_ t: Run, dir: URL) {
        t.begin("presenter")
        guard let busy = load(Snapshot.self, dir, "snapshot-busy"), let empty = load(Snapshot.self, dir, "snapshot-empty") else {
            t.check(false, "fixtures for the presenter load")
            return
        }
        let store = Store(snapshot: busy)
        let presenter = Presenter(store: store)
        presenter.factsChanged()
        t.equal(presenter.mode, .ears, "facts → ears")
        if let alert = load(Transient.self, dir, "transient-alert") {
            presenter.handle(alert)
            t.equal(presenter.mode, .alert(ids: ["req_q_judge", "req_send_slack"], index: 0), "alert transient → Сигнал")
        }
        presenter.open(.oldestRequestOrPanel, source: .hotkey)
        t.equal(presenter.mode, .card(.request("req_q_judge")), "⌃⌥K → the oldest request's card")
        t.check(presenter.armed && presenter.keyHints, "hotkey arms with hints")
        presenter.peel()
        t.equal(presenter.mode, .ears, "Esc collapses to the ears (request stays)")
        presenter.open(.panel(lane: .all, selection: nil))
        presenter.open(.card(.result("thr_fireflies")))
        presenter.peel()
        t.equal(presenter.mode, .panel(lane: .all, selection: nil), "Esc on a card opened from the panel → panel")
        if let toast = load(Transient.self, dir, "transient-toast-single") {
            presenter.handle(toast)
            t.equal(presenter.mode, .panel(lane: .all, selection: nil), "an open panel is never interrupted")
            presenter.collapse()
            presenter.handle(toast)
            t.equal(presenter.mode, .toast(id: toast.id), "toast → Итог")
            t.check(presenter.transient(toast.id) != nil, "toast payload kept")
        }
        store.replace(empty)
        presenter.collapse()
        t.equal(presenter.mode, .dormant, "nothing left → Покой")
        presenter.capsuleMode = true
        presenter.collapse()
        t.equal(presenter.mode, .capsule, "no notch → capsule")
    }

    static func audio(_ t: Run) {
        t.begin("audio")
        let now = Date()
        let ctx = CueContext()
        t.check(CueGate.decide(.knock, familyId: "f", context: ctx, now: now, lastAny: nil, lastByKey: [:]).plays, "knock plays")
        var quiet = ctx
        quiet.quiet = true
        t.equal(CueGate.decide(.knock, familyId: "f", context: quiet, now: now, lastAny: nil, lastByKey: [:]),
                .muted(reason: "quiet"), "Тишина mutes")
        t.equal(CueGate.decide(.done, familyId: "f", context: ctx, now: now, lastAny: now.addingTimeInterval(-2), lastByKey: [:]),
                .dropped(reason: "gap 4 s"), "≥ 4 s between cues")
        t.equal(CueGate.decide(.done, familyId: "f", context: ctx, now: now, lastAny: now.addingTimeInterval(-10),
                               lastByKey: ["done:f": now.addingTimeInterval(-30)]),
                .dropped(reason: "same family 60 s"), "≥ 60 s per family and cue")
        if case .play(let gain) = CueGate.decide(.done, familyId: nil, context: ctx, now: now, lastAny: nil, lastByKey: [:]) {
            t.check(abs(gain - 0.0625 * 0.8) < 1e-9, "«Готово» at 0.8 × volume²")
        } else { t.check(false, "done plays") }
    }

    // MARK: - Render smoke: every presentation renders offscreen without NaN

    static func renderSmoke(_ t: Run, dir: URL) {
        t.begin("render")
        guard let busy = load(Snapshot.self, dir, "snapshot-busy") else {
            t.check(false, "snapshot-busy for render")
            return
        }
        let transients = Renderer.loadTransients(near: dir.appendingPathComponent("snapshot-busy.json"))
        for geometry in [StageGeometry.thisMac, .external] {
            for variant in Renderer.variants(snapshot: busy, transients: transients, geometry: geometry) {
                let image = Renderer.render(snapshot: busy, geometry: geometry, variant: variant, caption: variant.slug)
                t.check(image != nil && (image?.width ?? 0) > 0, "\(geometry.screen.name) \(variant.slug) renders")
            }
        }
    }
}
