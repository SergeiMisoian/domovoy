import AppKit
import SwiftUI

// `--render <snapshot.json> <outdir> [--geometry thisMac|mbp14|mbp16|external|all] [--modes a,b,…]`
// Offscreen PNGs (2×) of EVERY presentation for a contract snapshot fixture, drawn where AppKit would place the stage:
// wallpaper, a window, the menu bar with status items, the real hardware notch silhouette, then the stage exactly as
// the live helper hosts it (StageHost + StageRoot). Default: all four reference geometries (this Mac 166×29/M30,
// 14″ 185×32/M33, 16″, external 1920×1080 without a notch → capsule + detached cards).
// Variants: dormant · ears (as in the snapshot + every L/R row, quiet, fuel, E 28/36/44) · nod frames · alert per
// request (every kind / approval subject / danger) + pager + failure · toast single / batch · digest (+ folded) · peek ·
// panel per lane (+ keyboard-armed) · card per request / result / failure · capsule · quiet · presenting · offline ·
// Reduce Motion / Increase Contrast. Transient fixtures next to the snapshot drive the neck presentations.
// Two passes per image: the first collects the views' size reports, the second draws with them. `--modes` filters by
// slug prefix (`alert` → every alert-*). Never opens a window, never needs bb. Owned by WP-3 (native-window-shell).
@MainActor
enum Renderer {
    struct Variant {
        var slug: String
        var mode: Presentation
        var transient: Transient? = nil
        /// Snapshot edits (synthetic ears, quiet, presenting).
        var edit: ((inout Snapshot) -> Void)? = nil
        /// The bridge has been down > 5 s.
        var offline = false
        /// How the panel / card was opened (keycap hints when `.hotkey`).
        var source: OpenSource? = nil
        var nod: NodState? = nil
        var accessibility = StageAccessibility()
        /// A card opened from the panel (back chevron «‹ Все»).
        var fromPanel = false
        /// Барон's reactions frozen at one moment (the turn, the ear lifts, the impulse on the leash).
        var frame: BaronFrame? = nil
        /// Where the pointer is (stage coordinates) and what it is on.
        var pointer: ((StageGeometry) -> (CGPoint, CompactZone?))? = nil
    }

    static let allModes = ["dormant", "ears", "nod", "alert", "failure", "toast", "toast-batch", "digest", "peek",
                           "panel", "card", "capsule", "quiet", "presenting", "offline", "a11y", "baron"]

    static func run(arguments: [String]) -> Int32 {
        var positional: [String] = []
        var geometryArg = "all"
        var modesArg: String?
        var index = 0
        while index < arguments.count {
            switch arguments[index] {
            case "--geometry" where index + 1 < arguments.count:
                geometryArg = arguments[index + 1]
                index += 2
            case "--modes" where index + 1 < arguments.count:
                modesArg = arguments[index + 1]
                index += 2
            default:
                positional.append(arguments[index])
                index += 1
            }
        }
        guard positional.count == 2 else {
            fail("usage: --render <snapshot.json> <outdir> [--geometry thisMac|mbp14|mbp16|external|all] [--modes a,b]")
            return HelperExit.usage.rawValue
        }
        let fixtureURL = URL(fileURLWithPath: positional[0])
        let outDir = URL(fileURLWithPath: positional[1], isDirectory: true)
        let snapshot: Snapshot
        do {
            snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: fixtureURL))
        } catch {
            fail("cannot load snapshot \(fixtureURL.path): \(BridgeClient.describe(error))")
            return HelperExit.usage.rawValue
        }
        do {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        } catch {
            fail("cannot create \(outDir.path): \(error)")
            return HelperExit.usage.rawValue
        }
        NSApplication.shared.setActivationPolicy(.prohibited)

        let named: [String: StageGeometry] = ["thisMac": .thisMac, "mbp14": .mbp14, "mbp16": .mbp16, "external": .external]
        let geometryNames = geometryArg == "all" ? ["thisMac", "mbp14", "mbp16", "external"]
            : geometryArg.split(separator: ",").map(String.init)
        let wanted = modesArg?.split(separator: ",").map(String.init)
        let name = fixtureURL.deletingPathExtension().lastPathComponent
        let transients = loadTransients(near: fixtureURL)

        var written: [String] = []
        for geometryName in geometryNames {
            guard let geometry = named[geometryName] else {
                fail("unknown geometry \(geometryName)")
                return HelperExit.usage.rawValue
            }
            for variant in variants(snapshot: snapshot, transients: transients, geometry: geometry)
            where selected(variant.slug, wanted) {
                guard let image = render(snapshot: snapshot, geometry: geometry, variant: variant,
                                         caption: "\(name) · \(geometryName) · \(variant.slug)") else {
                    fail("render failed: \(variant.slug)")
                    return HelperExit.selfTestFailed.rawValue
                }
                let url = outDir.appendingPathComponent("\(name)-\(geometryName)-\(variant.slug).png")
                guard writePNG(image, to: url) else { return HelperExit.selfTestFailed.rawValue }
                written.append(url.path)
            }
        }
        if selected("baron-poses", wanted) {
            let url = outDir.appendingPathComponent("\(name)-baron-poses.png")
            guard let sheet = renderBaronSheet(), writePNG(sheet, to: url) else {
                fail("render failed: baron-poses")
                return HelperExit.selfTestFailed.rawValue
            }
            written.append(url.path)
        }
        for path in written { print(path) }
        FileHandle.standardError.write(Data("rendered \(written.count) PNGs into \(outDir.path)\n".utf8))
        return HelperExit.ok.rawValue
    }

    /// `--modes a,b`: exact slug or slug prefix (`alert` selects `alert-*`).
    static func selected(_ slug: String, _ wanted: [String]?) -> Bool {
        guard let wanted, !wanted.isEmpty else { return true }
        return wanted.contains { slug == $0 || slug.hasPrefix("\($0)-") }
    }

    static func loadTransients(near fixture: URL) -> [String: Transient] {
        let dir = fixture.deletingLastPathComponent()
        var out: [String: Transient] = [:]
        for name in ["transient-alert", "transient-failure", "transient-toast-single", "transient-toast-batch", "transient-digest"] {
            let url = dir.appendingPathComponent("\(name).json")
            if let data = try? Data(contentsOf: url), let t = try? JSONDecoder().decode(Transient.self, from: data) {
                out[name] = t
            }
        }
        return out
    }

    // MARK: Variants

    /// Short, file-safe slug part of a request: kind, approval subject, danger.
    static func requestSlug(_ r: Request) -> String {
        var parts = [r.kind.rawValue]
        if let approval = r.approval {
            parts.append(approval.subject.rawValue.replacingOccurrences(of: "_", with: ""))
            if let danger = approval.danger { parts.append("danger\(danger.rawValue.prefix(1).uppercased())\(danger.rawValue.dropFirst())") }
        }
        if r.isHoisted { parts.append("child") }
        let id = r.id.replacingOccurrences(of: "req_", with: "")
        return (parts + [id]).joined(separator: "-")
    }

    static func variants(snapshot: Snapshot, transients: [String: Transient], geometry: StageGeometry) -> [Variant] {
        let notch = geometry.hasNotch
        let resting: Presentation = notch ? .ears : .capsule
        var out: [Variant] = [Variant(slug: "dormant", mode: .dormant, edit: { $0.ears = .none })]

        // Ears (D1) — or the capsule (D9) on a screen without a notch — as in the snapshot, then every row of §4.2.
        out.append(Variant(slug: notch ? "ears" : "capsule", mode: resting))
        for (slug, ears) in syntheticEars() {
            out.append(Variant(slug: "\(notch ? "ears" : "capsule")-\(slug)", mode: resting, edit: { only(ears, in: &$0) }))
        }
        out += baronVariants(snapshot: snapshot, resting: resting)

        // Кивок (D2): frames of the 420 ms nod; failure tint; Reduce Motion = glint only.
        if notch {
            for (label, t) in [("1-30ms", 0.03), ("2-80ms", 0.08), ("3-120ms-bottom", 0.12), ("4-200ms", 0.20),
                               ("5-300ms", 0.30), ("6-420ms", 0.42)] {
                out.append(Variant(slug: "nod-\(label)", mode: .nod, nod: Presenter.nodFrame(at: t)))
            }
            out.append(Variant(slug: "nod-failure-120ms", mode: .nod, nod: Presenter.nodFrame(at: 0.12, tint: .coral)))
            out.append(Variant(slug: "nod-reduceMotion-150ms", mode: .nod,
                               nod: Presenter.nodFrame(at: 0.15, reduceMotion: true),
                               accessibility: StageAccessibility(reduceMotion: true)))
        }

        // Сигнал (D3): every request alone (kind / subject / danger / hoisted), the batch with a pager, the failure.
        for request in snapshot.requests {
            out.append(Variant(slug: "alert-\(requestSlug(request))", mode: .alert(ids: [request.id], index: 0)))
        }
        var alertIds: [String] = []
        if case .alert(let ids, _, _, _)? = transients["transient-alert"]?.kind {
            alertIds = ids.filter { snapshot.request($0) != nil }
        }
        if alertIds.count < 2 { alertIds = Array(snapshot.requests.prefix(2).map(\.id)) }
        if alertIds.count > 1 {
            out.append(Variant(slug: "alert-pager-1of\(alertIds.count)", mode: .alert(ids: alertIds, index: 0)))
            out.append(Variant(slug: "alert-pager-2of\(alertIds.count)", mode: .alert(ids: alertIds, index: 1)))
        }
        if let t = transients["transient-failure"], case .failure(let familyId, _, _) = t.kind, snapshot.family(familyId) != nil {
            out.append(Variant(slug: "failure", mode: .failure(id: t.id), transient: t))
        }

        // Итог (D4), Сводка (D8) — including the helper's own overflow digest.
        if let t = transients["transient-toast-single"] { out.append(Variant(slug: "toast", mode: .toast(id: t.id), transient: t)) }
        if let t = transients["transient-toast-batch"] { out.append(Variant(slug: "toast-batch", mode: .toast(id: t.id), transient: t)) }
        if let t = transients["transient-digest"] { out.append(Variant(slug: "digest", mode: .digest(id: t.id), transient: t)) }
        let fold = Transient(id: "fold:1", at: snapshot.now,
                             kind: .digest(awayMs: 0, counts: Presenter.digestCounts(needs: 2, done: 1, failed: 1), cue: nil))
        out.append(Variant(slug: "digest-folded", mode: .digest(id: fold.id), transient: fold))

        // Взгляд (D5), Панель (D6) per lane and keyboard-armed, Карточка (D7) per target.
        out.append(Variant(slug: "peek", mode: .peek))
        out.append(Variant(slug: "panel", mode: .panel(lane: .all, selection: nil), source: .click))
        out.append(Variant(slug: "panel-hotkey-hints", mode: .panel(lane: .all, selection: snapshot.requests.first?.id),
                           source: .hotkey))
        for lane in [Lane.needs, .working, .done] {
            out.append(Variant(slug: "panel-lane-\(lane.rawValue)", mode: .panel(lane: lane, selection: nil), source: .click))
        }
        for request in snapshot.requests {
            out.append(Variant(slug: "card-\(requestSlug(request))", mode: .card(.request(request.id)), source: .hotkey))
        }
        if let first = snapshot.requests.first {
            out.append(Variant(slug: "card-fromPanel", mode: .card(.request(first.id)), source: .click, fromPanel: true))
        }
        for family in snapshot.families where family.lane == .done || family.state == .done {
            out.append(Variant(slug: "card-result-\(family.id)", mode: .card(.result(family.id)), source: .click))
        }
        for family in snapshot.families where family.state == .failed {
            out.append(Variant(slug: "card-failure-\(family.id)", mode: .card(.failure(family.id)), source: .click))
        }

        // Тишина (§4.12): the moon in the right ear; the panel works normally.
        let quiet: (inout Snapshot) -> Void = { s in
            s.ears.quiet = true
            s.state.quietUntil = InstantFormat.string((s.now.date ?? Date()).addingTimeInterval(3600))
        }
        out.append(Variant(slug: "quiet-\(notch ? "ears" : "capsule")", mode: resting, edit: quiet))
        out.append(Variant(slug: "quiet-panel", mode: .panel(lane: .all, selection: nil), edit: quiet, source: .click))

        // Режим показа (§4.14): titles «Тред · {tag}», texts «Скрыто»; the ears are unaffected.
        let presenting: (inout Snapshot) -> Void = { $0.state.presenting = true }
        out.append(Variant(slug: "presenting-\(notch ? "ears" : "capsule")", mode: resting, edit: presenting))
        if let first = snapshot.requests.first {
            out.append(Variant(slug: "presenting-alert", mode: .alert(ids: [first.id], index: 0), edit: presenting))
            out.append(Variant(slug: "presenting-card", mode: .card(.request(first.id)), edit: presenting, source: .click))
        }
        out.append(Variant(slug: "presenting-peek", mode: .peek, edit: presenting))
        out.append(Variant(slug: "presenting-panel", mode: .panel(lane: .all, selection: nil), edit: presenting, source: .click))

        // Нет связи (§4.15): stale ears (40 %, dashed rim), banners in peek and panel.
        out.append(Variant(slug: "offline-\(notch ? "ears" : "capsule")", mode: resting, offline: true))
        out.append(Variant(slug: "offline-empty", mode: resting, edit: { $0.ears = .none }, offline: true))
        out.append(Variant(slug: "offline-peek", mode: .peek, offline: true))
        out.append(Variant(slug: "offline-panel", mode: .panel(lane: .all, selection: nil), offline: true, source: .click))

        // Accessibility (§7.9): Increase Contrast rim / text; Reduce Transparency.
        let contrast = StageAccessibility(increaseContrast: true, reduceTransparency: true)
        out.append(Variant(slug: "a11y-contrast-panel", mode: .panel(lane: .all, selection: nil), source: .click,
                           accessibility: contrast))
        if let first = snapshot.requests.first {
            out.append(Variant(slug: "a11y-contrast-alert", mode: .alert(ids: [first.id], index: 0), accessibility: contrast))
        }
        return out
    }

    /// A snapshot that says exactly what these ears say and nothing else (no requests, families or counts of the
    /// fixture behind them), so each §4.2 row renders its own sign.
    static func only(_ ears: Ears, in s: inout Snapshot) {
        s.ears = ears
        s.requests = []
        s.families = []
        s.counts = .zero
    }

    // MARK: «Барон на поводке» (BR-01…05): the scenario, the edge cases, the reactions frame by frame

    /// One thread of a Барон scene.
    struct BaronThread {
        var id: String
        var title: String
        var pinned = false
        /// Children done / total; nil = the volume is unknown.
        var steps: (done: Int, total: Int)? = nil
        var asks = false
    }

    static let baronPinned = BaronThread(id: "thr_baron_pinned", title: "Барон: рабочие сигналы", pinned: true, steps: (2, 6))

    private static func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T? {
        try? JSONDecoder().decode(type, from: Data(json.utf8))
    }

    /// Replaces the snapshot's facts with a scene: `working` threads in flight (an asking one waits on a request
    /// taken from the fixture), `results` unread results, `failed` failed roots. Ears and counts are recomputed the
    /// way the plugin computes them (src/model/ears.ts), so the helper sees consistent regular data.
    static func scene(_ s: inout Snapshot, base: Snapshot, working: [BaronThread], results: Int = 0, failed: Int = 0,
                      extraRequests: Int = 0, quiet: Bool = false) {
        let project = ProjectRef(id: "proj_domovoy", name: "Домовой", mark: 3)
        var families: [Family] = []
        var requests: [Request] = []
        var pool = base.requests.filter { $0.kind == .question } + base.requests.filter { $0.kind != .question }
        for (rank, thread) in working.enumerated() {
            guard var family = decode(Family.self, #"{"id":"scene","project":{"id":"scene"}}"#) else { continue }
            family.id = thread.id
            family.rank = rank
            family.title = Title(text: thread.title)
            family.project = project
            family.providerName = "Claude"
            family.since = base.now
            family.pinned = thread.pinned
            family.state = .running
            family.lane = .working
            family.now = NowLine(verb: .think)
            if let steps = thread.steps {
                let rollup = #"{"total":\#(steps.total),"done":\#(steps.done),"live":\#(steps.total - steps.done)}"#
                family.rollup = decode(Rollup.self, rollup)
            }
            if thread.asks, !pool.isEmpty {
                var request = pool.removeFirst()
                request.familyId = thread.id
                request.threadId = thread.id
                request.title = family.title
                request.project = project
                request.providerName = family.providerName
                request.breadcrumb = []
                if request.question?.questions.isEmpty == false {
                    request.question?.questions[0].prompt = "Проверить полоску в капсуле?"
                    request.question?.questions[0].options = [QuestionOption(label: "Да", value: "yes"),
                                                              QuestionOption(label: "Нет", value: "no")]
                }
                family.state = .needs
                family.lane = .needs
                family.requestIds = [request.id]
                requests.append(request)
            }
            families.append(family)
        }
        for index in 0..<extraRequests {
            if pool.isEmpty {
                // More requests than the fixture has: the same ones again under new ids.
                pool = base.requests.map { original in
                    var copy = original
                    copy.id += "_\(index)"
                    return copy
                }
            }
            guard let request = pool.first else { break }
            pool.removeFirst()
            requests.append(request)
            if var family = base.family(request.familyId), !families.contains(where: { $0.id == family.id }) {
                family.requestIds = [request.id]
                family.state = .needs
                family.lane = .needs
                family.rollup = nil
                families.append(family)
            }
        }
        for index in 0..<results {
            // Complete the same pinned thread. A simultaneous result while it is still running belongs to a third thread.
            let finishedPin = index == 0 && !families.contains { $0.id == baronPinned.id }
            let json = #"{"id":"done","state":"done","lane":"done","unread":true,"result":{"line":"Все проверки прошли."}}"#
            guard var family = decode(Family.self, json) else { break }
            family.id = finishedPin ? baronPinned.id : "thr_baron_done_\(index)"
            family.title = Title(text: finishedPin ? baronPinned.title : "Проверка макета \(index + 1)")
            family.providerName = "Claude"
            family.project = project
            family.since = base.now
            family.pinned = finishedPin
            families.append(family)
        }
        let broken = base.families.first { $0.state == .failed }
        for index in 0..<failed {
            guard var family = broken else { break }
            if index > 0 { family.id += "_\(index)" }
            families.append(family)
        }
        for index in families.indices { families[index].rank = index }
        let live = families.filter { $0.lane == .working }
        var total = 0, finished = 0
        for family in live {
            guard let rollup = family.rollup, rollup.total > 0 else { continue }
            total += rollup.total
            finished += rollup.done
        }
        let left: LeftEar = !requests.isEmpty ? .needs(glyph: requests[0].kind, count: requests.count)
            : failed > 0 ? .failed(count: failed) : results > 0 ? .done(count: results) : .none
        let right: RightEar = live.isEmpty ? .none
            : .work(count: live.count, progress: total > 0 ? Double(finished) / Double(total) : nil)
        s.requests = requests
        s.families = families
        s.ears = Ears(left: left, right: right, fuel: nil, quiet: quiet)
        let needs = requests.count + failed
        s.counts = Counts(requests: requests.count, failed: failed, done: results, working: live.count, stalled: 0,
                          idle: 0, lanes: Lanes(all: needs + live.count + results, needs: needs, working: live.count,
                                                done: results))
        if quiet {
            s.state.quietUntil = InstantFormat.string((s.now.date ?? Date()).addingTimeInterval(3600))
        }
    }

    /// The show «закреплённая работа плюс фон → запрос → ответ → итог» step by step, then the edge cases.
    static func baronVariants(snapshot base: Snapshot, resting: Presentation) -> [Variant] {
        let pinned = baronPinned
        var stepped = pinned
        stepped.steps = (3, 6)
        let background = BaronThread(id: "thr_baron_bg", title: "Фоновая проверка полоски")
        var asking = background
        asking.asks = true
        func v(_ slug: String, mode: Presentation? = nil, frame: BaronFrame? = nil, offline: Bool = false,
               accessibility: StageAccessibility = StageAccessibility(),
               pointer: ((StageGeometry) -> (CGPoint, CompactZone?))? = nil,
               _ edit: @escaping (inout Snapshot) -> Void) -> Variant {
            Variant(slug: "baron-\(slug)", mode: mode ?? resting, edit: edit, offline: offline,
                    accessibility: accessibility, frame: frame, pointer: pointer)
        }
        var out: [Variant] = []
        // 1. Work: the pinned thread (2 of 6, then 3 of 6) and one background thread of unknown volume.
        out.append(v("1-work-pinned-plus-background") { scene(&$0, base: base, working: [pinned, background]) })
        out.append(v("1b-work-step-done") { scene(&$0, base: base, working: [stepped, background]) })
        // 2. The background thread asks: the sign is there at once; the head turns and one impulse runs the line.
        for (label, tilt, pulse) in [("a-020ms", 0.15, 0.05), ("b-120ms", 0.75, 0.30), ("c-240ms", 1.1, 0.60),
                                     ("d-360ms", 0.97, 0.90)] {
            out.append(v("2\(label)-question-arrives", frame: BaronFrame(tilt: tilt, pulse: pulse)) {
                scene(&$0, base: base, working: [stepped, asking])
            })
        }
        out.append(v("2e-question-waits") { scene(&$0, base: base, working: [stepped, asking]) })
        // 3. Answered: back to work.
        out.append(v("3-answered-back-to-work") { scene(&$0, base: base, working: [stepped, background]) })
        // 4. The pinned thread finished: two short ear lifts, then one ear stays up with «✓ 1» until it is read.
        for (label, lift) in [("a-090ms-up", 1.0), ("b-180ms-down", 0.1), ("c-270ms-up", 1.0)] {
            out.append(v("4\(label)-result-arrives", frame: BaronFrame(earLift: lift * Tokens.Baron.flapLift)) {
                scene(&$0, base: base, working: [background], results: 1)
            })
        }
        out.append(v("4d-result-waits") { scene(&$0, base: base, working: [background], results: 1) })
        out.append(v("4e-result-peek", mode: .peek) { scene(&$0, base: base, working: [background], results: 1) })
        // A question together with a result: the question has the sign, the ear says a result waits too.
        out.append(v("question-with-result") { scene(&$0, base: base, working: [stepped, asking], results: 1) })
        out.append(v("question-with-result-peek", mode: .peek) {
            scene(&$0, base: base, working: [stepped, asking], results: 1)
        })
        out.append(v("failed") { scene(&$0, base: base, working: [background], failed: 1) })
        // No connection: «×» without a number, the line torn, Барон turned away; nothing moves.
        out.append(v("offline", offline: true) { scene(&$0, base: base, working: [pinned, background]) })
        out.append(v("offline-peek", mode: .peek, offline: true) { scene(&$0, base: base, working: [pinned, background]) })
        // Reduce Motion and Тишина: the same facts as still pictures (no turn in progress, no impulse, no pupils).
        let reduced = StageAccessibility(reduceMotion: true)
        out.append(v("reduceMotion-question", accessibility: reduced, pointer: { g in
            (CGPoint(x: g.stageCx + 40, y: g.notch.height / 2), .notch)
        }) { scene(&$0, base: base, working: [stepped, asking]) })
        out.append(v("reduceMotion-result", accessibility: reduced) { scene(&$0, base: base, working: [background], results: 1) })
        out.append(v("quiet-work") { scene(&$0, base: base, working: [pinned, background], quiet: true) })
        out.append(v("quiet-question") { scene(&$0, base: base, working: [stepped, asking], quiet: true) })
        // The line: only background; five strokes; nine threads (the background folds); two digits.
        out.append(v("leash-background-only") {
            scene(&$0, base: base, working: [background, BaronThread(id: "thr_baron_bg2", title: "Сборка", steps: (1, 4))])
        })
        let five = [pinned, BaronThread(id: "thr_baron_pin2", title: "Полоска под вырезом", pinned: true, steps: (5, 5)),
                    background, BaronThread(id: "thr_baron_bg2", title: "Сборка", steps: (1, 4)),
                    BaronThread(id: "thr_baron_bg3", title: "Рендеры", steps: (0, 3))]
        out.append(v("leash-5-strokes") { scene(&$0, base: base, working: five) })
        let nine = five + (4...7).map { BaronThread(id: "thr_baron_bg\($0)", title: "Фон \($0)") }
        out.append(v("leash-9-folded") { scene(&$0, base: base, working: nine) })
        out.append(v("leash-9-folded-peek", mode: .peek, pointer: { g in
            let x = g.stageCx + g.notch.width / 4
            return (CGPoint(x: x, y: g.notch.height + 1), .leash(LeashSegment.bundleID))
        }) { scene(&$0, base: base, working: nine) })
        out.append(v("two-digits") { scene(&$0, base: base, working: [stepped, asking], extraRequests: 11) })
        // The pointer: pupils only (right, down-left); on a stroke — it thickens and the peek names its thread; on Барон.
        out.append(v("pointer-gaze-right", pointer: { g in (CGPoint(x: g.stageCx + 60, y: 6), .notch) }) {
            scene(&$0, base: base, working: [background])
        })
        out.append(v("pointer-gaze-down", pointer: { g in
            (CGPoint(x: g.stageCx - g.notch.width / 2 - 2, y: g.notch.height + 3), .notch)
        }) { scene(&$0, base: base, working: [background]) })
        out.append(v("pointer-on-stroke-peek", mode: .peek, pointer: { g in
            let x = g.stageCx - g.notch.width / 2 + Tokens.Leash.sideInset + 20
            return (CGPoint(x: x, y: g.notch.height + 1), .leash(pinned.id))
        }) { scene(&$0, base: base, working: [pinned, background, BaronThread(id: "thr_baron_bg2", title: "Сборка"),
                                             BaronThread(id: "thr_baron_bg3", title: "Рендеры")], results: 1, failed: 1) })
        out.append(v("pointer-petting", pointer: { g in
            (CGPoint(x: g.stageCx - g.notch.width / 2 - 14, y: g.notch.height / 2), .baron)
        }) { scene(&$0, base: base, working: [background]) })
        // Nothing at all: he dozes; hover wakes him.
        out.append(v("idle") { scene(&$0, base: base, working: []) })
        out.append(v("idle-peek", mode: .peek) { scene(&$0, base: base, working: []) })
        return out
    }

    /// Every pose side by side — 4× in colour, 1× in colour, and as a bare white silhouette at 1× and 4× (BR-01:
    /// the poses must differ by outline at the size of the ear).
    static func renderBaronSheet() -> CGImage? {
        var work = WorkSignal.none
        work.sign = .work(progress: nil)
        work.working = 1
        var pinnedWork = work
        pinnedWork.leash = Leash(segments: [LeashSegment(id: "p", pinned: true, asking: false, done: 1, total: 3)])
        var question = work
        question.sign = .request(.question)
        question.requests = 1
        var result = WorkSignal.none
        result.sign = .result
        result.results = 1
        var both = question
        both.results = 1
        var failed = WorkSignal.none
        failed.sign = .failed
        failed.failed = 1
        var offline = WorkSignal.none
        offline.sign = .offline
        var quiet = work
        quiet.quiet = true
        let poses: [(String, BaronPose, CGSize?)] = [
            ("покой / работа в фоне", .make(for: work), nil),
            ("работа закреплённого", .make(for: pinnedWork), nil),
            ("вопрос", .make(for: question), nil),
            ("итог не прочитан", .make(for: result), nil),
            ("вопрос + итог", .make(for: both), nil),
            ("ошибка", .make(for: failed), nil),
            ("нет связи", .make(for: offline), nil),
            ("тишина", .make(for: quiet), nil),
            ("курсор справа", .make(for: work, attentive: true), CGSize(width: 1, height: 0)),
            ("курсор на Бароне", .make(for: work, attentive: true, petted: true), nil),
        ]
        let sheet = VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(poses.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 18) {
                    BaronView(pose: item.1, size: 80, look: item.2, lively: true)
                    BaronView(pose: item.1, size: BaronView.earSize, look: item.2, lively: true)
                        .frame(width: 28, height: 29)
                    BaronView(pose: item.1, size: BaronView.earSize, look: item.2, lively: true)
                        .brightness(1)
                        .frame(width: 28, height: 29)
                    BaronView(pose: item.1, size: 80, look: item.2, lively: true)
                        .brightness(1)
                    Text(item.0)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.8))
                        .frame(width: 180, alignment: .leading)
                }
                .frame(height: 92)
            }
        }
        .padding(16)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = 2
        return renderer.cgImage
    }

    /// Every row of §4.2 (left L1–L4 × right R1–R3) plus the modifiers and the three ear widths.
    static func syntheticEars() -> [(String, Ears)] {
        [
            ("L1-question-R1", Ears(left: .needs(glyph: .question, count: 2), right: .work(count: 3, progress: 0.62), fuel: nil, quiet: false)),
            ("L1-plan", Ears(left: .needs(glyph: .plan, count: 1), right: .work(count: 2, progress: nil), fuel: nil, quiet: false)),
            ("L1-approval", Ears(left: .needs(glyph: .approval, count: 1), right: .work(count: 3, progress: 0.3), fuel: nil, quiet: false)),
            ("L1-form-R3", Ears(left: .needs(glyph: .form, count: 1), right: .none, fuel: nil, quiet: false)),
            ("L2-failed", Ears(left: .failed(count: 1), right: .work(count: 2, progress: 0.5), fuel: nil, quiet: false)),
            ("L3-done", Ears(left: .done(count: 3), right: .work(count: 4, progress: 0.75), fuel: nil, quiet: false)),
            ("L4-dozing-R1", Ears(left: .none, right: .work(count: 3, progress: 0.4), fuel: nil, quiet: false)),
            ("R2-stalled", Ears(left: .none, right: .stalled(count: 2), fuel: nil, quiet: false)),
            ("fuel-amber", Ears(left: .needs(glyph: .question, count: 2), right: .work(count: 3, progress: 0.62), fuel: .amber, quiet: false)),
            ("fuel-coral", Ears(left: .none, right: .work(count: 1, progress: nil), fuel: .coral, quiet: false)),
            ("quiet-moon", Ears(left: .failed(count: 1), right: .work(count: 2, progress: 0.5), fuel: nil, quiet: true)),
            ("quiet-moon-only", Ears(left: .done(count: 1), right: .none, fuel: nil, quiet: true)),
            ("E36-two-digits", Ears(left: .needs(glyph: .question, count: 12), right: .work(count: 42, progress: 0.2), fuel: nil, quiet: false)),
            ("E44-99plus", Ears(left: .needs(glyph: .approval, count: 120), right: .work(count: 7, progress: 0.9), fuel: nil, quiet: false)),
        ]
    }

    // MARK: Drawing

    static func render(snapshot base: Snapshot, geometry: StageGeometry, variant: Variant, caption: String) -> CGImage? {
        var snapshot = base
        variant.edit?(&snapshot)
        let store = Store(snapshot: snapshot)
        let captured = snapshot.now.date ?? Date()
        store.now = { captured }
        if variant.offline { store.conn = .stale(since: captured.addingTimeInterval(-120)) }
        let presenter = Presenter(store: store, clock: ManualClock())
        presenter.capsuleMode = !geometry.hasNotch
        presenter.accessibility = variant.accessibility
        presenter.reduceMotion = variant.accessibility.reduceMotion
        if let t = variant.transient { presenter.keep(t) }
        presenter.baronFrame = variant.frame
        if variant.fromPanel { presenter.open(.panel(lane: .all, selection: nil), source: variant.source ?? .click) }
        if let source = variant.source {
            if case .card(let target) = variant.mode {
                presenter.open(.card(target), source: source)
            } else if case .panel(let lane, let selection) = variant.mode {
                presenter.open(.panel(lane: lane, selection: selection), source: source)
            }
        }
        presenter.mode = variant.mode
        if let pointer = variant.pointer?(geometry) { presenter.pointerMoved(pointer.0, zone: pointer.1) }
        if let nod = variant.nod { presenter.showNodFrame(nod) }
        let strings = Strings(lang: snapshot.state.lang)
        let bus = IntentBus(store: store, transport: DryRunTransport())

        func image(scale: CGFloat) -> CGImage? {
            let spec = StageLayout.currentSpec(store: store, presenter: presenter, geometry: geometry)
            let extra = geometry.hasNotch ? 0 : ShapeSpec.detachedTop(geometry)
            let scene = RenderScene(geometry: geometry, stageHeight: max(spec.bottom, extra), caption: caption) {
                StageHost(store: store, presenter: presenter, strings: strings, bus: bus, geometry: geometry) {
                    StageRoot()
                }
            }
            let renderer = ImageRenderer(content: scene.frame(width: scene.size.width, height: scene.size.height))
            renderer.scale = scale
            return renderer.cgImage
        }
        // Pass 1 lets the views report their content height / capsule width into the presenter; pass 2 draws with it.
        autoreleasepool { _ = image(scale: 1) }
        return autoreleasepool { image(scale: 2) }
    }

    /// The same scene without the stage (wallpaper, menu bar, hardware notch): P0-01 "dormant draws nothing" compares
    /// the dormant render against this pixel by pixel.
    static func renderBackdrop(geometry: StageGeometry, stageHeight: CGFloat, caption: String) -> CGImage? {
        let scene = RenderScene(geometry: geometry, stageHeight: stageHeight, caption: caption) { EmptyView() }
        let renderer = ImageRenderer(content: scene.frame(width: scene.size.width, height: scene.size.height))
        renderer.scale = 2
        return renderer.cgImage
    }

    /// Horizontal extent (in points) of the black silhouette on one row of a render, searched ±`reach` pt around the
    /// notch centre: the menu-bar band measurement of P0-02 / P0-03 done on the PNG itself.
    static func blackExtent(_ image: CGImage, geometry: StageGeometry, y: CGFloat, reach: CGFloat = 330) -> CGFloat? {
        let scale = CGFloat(image.width) / min(geometry.screen.frame.width, 960).rounded()
        let width = min(geometry.screen.frame.width, 960).rounded()
        let cropX = min(max(geometry.screen.frame.minX, geometry.cx - width / 2), geometry.screen.frame.maxX - width)
        let cx = (geometry.cx - cropX) * scale
        let row = Int((y * scale).rounded(.down))
        guard row >= 0, row < image.height,
              let strip = image.cropping(to: CGRect(x: 0, y: row, width: image.width, height: 1)) else { return nil }
        let rep = NSBitmapImageRep(cgImage: strip)
        var first: Int?
        var last: Int?
        let from = max(0, Int(cx - reach * scale)), to = min(image.width - 1, Int(cx + reach * scale))
        for x in from...to {
            guard let color = rep.colorAt(x: x, y: 0)?.usingColorSpace(.deviceRGB) else { continue }
            let maxChannel = max(color.redComponent, color.greenComponent, color.blueComponent)
            if maxChannel <= 6.0 / 255.0 {
                if first == nil { first = x }
                last = x
            }
        }
        guard let first, let last else { return 0 }
        return CGFloat(last - first + 1) / scale
    }

    static func writePNG(_ image: CGImage, to url: URL) -> Bool {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try data.write(to: url)
            return true
        } catch {
            fail("cannot write \(url.path): \(error)")
            return false
        }
    }

    private static func fail(_ message: String) {
        FileHandle.standardError.write(Data("\(message)\n".utf8))
    }
}

/// The top strip of a screen: wallpaper, a window, the menu bar with status items, the hardware notch, and the stage
/// centred on cx — the same composition AppKit produces (stage window 720 wide, top-aligned).
struct RenderScene<Stage: View>: View {
    let geometry: StageGeometry
    let stageHeight: CGFloat
    let caption: String
    @ViewBuilder var stage: Stage

    var size: CGSize {
        let width = min(geometry.screen.frame.width, 960)
        let height = min(geometry.screen.frame.height, max(150, stageHeight + Tokens.Shadow.margin + 70))
        return CGSize(width: width.rounded(), height: height.rounded())
    }

    /// Left edge of the crop in screen coordinates (keeps cx centred).
    private var cropX: CGFloat {
        let f = geometry.screen.frame
        return min(max(f.minX, geometry.cx - size.width / 2), f.maxX - size.width)
    }

    var body: some View {
        let menuBar = geometry.menuBar
        let localCx = geometry.cx - cropX
        let stageLeft = geometry.stageFrame.minX - cropX
        ZStack(alignment: .topLeading) {
            RenderWallpaper()
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(white: 0.13).opacity(0.94))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.08)))
                .frame(width: size.width * 0.78, height: 400)
                .offset(x: size.width * 0.11, y: menuBar + 28)
            RenderMenuBar(height: menuBar, width: size.width, notchMinX: geometry.hasNotch ? localCx - geometry.notch.width / 2 : nil,
                          notchMaxX: geometry.hasNotch ? localCx + geometry.notch.width / 2 : nil, gap: geometry.gapRight ?? 55)
            if geometry.hasNotch {
                // The hardware housing: a black rect with the bottom radius the compact silhouette uses (r 9).
                NotchShape(spec: .dormant(geometry))
                    .fill(Color.black)
                    .frame(width: geometry.notch.width + 2 * Tokens.Geometry.ears.s, height: geometry.notch.height)
                    .offset(x: localCx - geometry.notch.width / 2 - Tokens.Geometry.ears.s)
            }
            stage
                .frame(width: Tokens.Geometry.stageWidth, height: size.height, alignment: .top)
                .offset(x: stageLeft)
            Text(caption)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.55))
                .padding(6)
                .frame(width: size.width, height: size.height, alignment: .bottomTrailing)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .environment(\.colorScheme, .dark)
    }
}

private struct RenderWallpaper: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.08, green: 0.09, blue: 0.16), Color(red: 0.04, green: 0.05, blue: 0.09)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 0.26, green: 0.33, blue: 0.66).opacity(0.46), .clear],
                           center: UnitPoint(x: 0.18, y: 0), startRadius: 10, endRadius: 520)
            RadialGradient(colors: [Color(red: 0.12, green: 0.47, blue: 0.52).opacity(0.32), .clear],
                           center: UnitPoint(x: 0.86, y: 0.08), startRadius: 10, endRadius: 460)
        }
    }
}

private struct RenderMenuBar: View {
    let height: CGFloat
    let width: CGFloat
    let notchMinX: CGFloat?
    let notchMaxX: CGFloat?
    let gap: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.black.opacity(0.30)).frame(width: width, height: height)
            HStack(spacing: 16) {
                Text("bb").fontWeight(.bold)
                Text("Файл"); Text("Правка"); Text("Вид")
            }
            .font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.92))
            .frame(height: height)
            .offset(x: 14)
            HStack(spacing: 14) {
                Image(systemName: "wifi"); Image(systemName: "battery.75percent"); Text("Пт 11 дек. 17:42")
            }
            .font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.92))
            .frame(height: height)
            .offset(x: (notchMaxX ?? width * 0.62) + gap)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }
}
