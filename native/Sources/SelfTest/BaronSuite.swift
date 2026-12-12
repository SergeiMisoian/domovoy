import AppKit
import SwiftUI

// «Барон на поводке» (docs/BARON.md, BR-01…BR-05) proved offscreen: the sign and its number from the snapshot's own
// facts, the leash (pinned thick, background thin, five strokes, the folded background, progress only with a known
// volume), the click zones and what each opens, Барон's poses and one-shot reactions, the still picture in Тишина /
// Reduce Motion / no connection, and the same things measured on `--render` PNGs.

final class BaronSuite: ClientSuite {
    override class var name: String { "baron" }
    override class var order: Int { 360 }
    override class var summary: String { "«Барон на поводке»: sign + number, leash, zones and clicks, poses, reactions, PNG measurements (BR-01…05)" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        guard let busy = ShellFixtures.busy(t, env) else { return }
        signal(t, busy)
        leash(t, busy)
        zonesAndClicks(t, busy)
        posesAndReactions(t, busy)
        renders(t, busy, env)
    }

    // MARK: Scenes

    static let pinned = Renderer.BaronThread(id: "thr_baron_pinned", title: "Барон: рабочие сигналы", pinned: true,
                                             steps: (2, 6))
    static let background = Renderer.BaronThread(id: "thr_baron_bg", title: "Фоновая проверка полоски")
    static var asking: Renderer.BaronThread {
        var thread = background
        thread.asks = true
        return thread
    }

    static func scene(_ base: Snapshot, working: [Renderer.BaronThread] = [], results: Int = 0, failed: Int = 0,
                      extraRequests: Int = 0, quiet: Bool = false) -> Snapshot {
        var s = base
        Renderer.scene(&s, base: base, working: working, results: results, failed: failed,
                       extraRequests: extraRequests, quiet: quiet)
        return s
    }

    @MainActor
    static func make(_ snapshot: Snapshot) -> (Presenter, ManualClock, Store) {
        let store = Store(snapshot: snapshot)
        let clock = ManualClock()
        let presenter = Presenter(store: store, clock: clock)
        presenter.capsuleMode = false
        presenter.factsChanged()
        store.onFactsChanged = { [weak presenter] in presenter?.factsChanged() }
        return (presenter, clock, store)
    }

    // MARK: BR-02 the sign and its number

    @MainActor
    static func signal(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("BR-02 sign and number")
        let store = Store(snapshot: busy)
        let s = store.signal
        t.equal(s.sign, .request(.question), "busy fixture: the oldest request's kind is the sign")
        t.equal(s.count, busy.requests.count, "the number beside a request sign = pending requests")
        t.equal(s.failed, busy.counts.failed, "failed roots are counted behind the sign")
        t.equal(s.results, busy.counts.done, "unread results are counted behind the sign")
        t.equal(s.working, busy.counts.working, "working families are counted behind the sign")
        t.check(s.resultWaits, "a result behind a request keeps the ear up")

        func sign(_ snapshot: Snapshot, stale: Bool = false, showsWork: Bool = true) -> WorkSignal {
            WorkSignal.derive(ears: snapshot.ears, counts: snapshot.counts, requests: snapshot.requests,
                              families: snapshot.families, stale: stale, showsWork: showsWork)
        }
        let work = sign(scene(busy, working: [pinned, background]))
        t.check(work.sign == .work(progress: 2.0 / 6.0) && work.count == 2, "work: the ring + working families",
                "\(work.sign) \(String(describing: work.count))")
        let question = sign(scene(busy, working: [pinned, asking]))
        t.check(question.sign == .request(.question) && question.count == 1, "a request outranks work; count = requests")
        let asked = scene(busy, working: [pinned, asking])
        t.equal(asked.requests.first?.title.text, background.title, "the question names the same background thread")
        t.equal(asked.requests.first?.project, asked.family(background.id)?.project, "question and family share a project")
        t.equal(question.working, 1, "…and the asking thread is no longer counted as working")
        let failed = sign(scene(busy, working: [background], failed: 1))
        t.check(failed.sign == .failed && failed.count == 1, "a failure outranks work; count = failed roots")
        let result = sign(scene(busy, working: [background], results: 2))
        t.check(result.sign == .result && result.count == 2, "an unread result outranks work; count = unread results")
        let finished = scene(busy, working: [background], results: 1)
        t.equal(finished.doneFamilies.first?.id, pinned.id, "the pinned thread completes in the last frame")
        t.equal(finished.doneFamilies.first?.title.text, pinned.title, "the result keeps the thread title")
        let both = sign(scene(busy, working: [asking], results: 1))
        t.check(both.sign == .request(.question) && both.count == 1 && both.resultWaits,
                "question + result: the question has the sign, its count is requests only, the result waits behind")
        let failedAndResult = sign(scene(busy, results: 1, failed: 1))
        t.check(failedAndResult.sign == .failed && failedAndResult.count == 1, "priority: failure before result")
        let offline = sign(scene(busy, working: [pinned, asking], results: 1), stale: true)
        t.check(offline.sign == .offline && offline.count == nil, "no connection: «×» first, without a number")
        t.check(offline.leash.broken && offline.leash.segments.isEmpty, "no connection: the line is torn, no strokes")

        // The result stays until it is read: the ears' own «done» decays (doneDecayMin), the sign does not.
        var decayed = scene(busy, results: 1)
        decayed.ears.left = .none
        t.check(sign(decayed).sign == .result && sign(decayed).count == 1, "decayed in the ears, still unread → «✓ 1» stays")
        var read = decayed
        read.counts.done = 0
        read.families = []
        t.equal(sign(read).sign, SignalSign.none, "read → the sign goes")
        t.check(sign(read).isEmpty, "nothing left → empty (D0 or the idle Барон)")

        // showWork = hover holds work and the leash back at rest; what needs you is never held back.
        let held = sign(scene(busy, working: [pinned, background]), showsWork: false)
        t.check(held.sign == SignalSign.none && held.leash.isEmpty, "showWork = hover: no work sign, no leash at rest")
        t.equal(sign(scene(busy, working: [pinned, asking]), showsWork: false).sign, .request(.question),
                "showWork = hover: a request still shows")

        // Shapes, not colours: the four signs that must never be confused use four different symbols.
        let symbols = [Tokens.Sign.request(.question), Tokens.Sign.result, Tokens.Sign.offline, Tokens.Sign.failed]
        t.equal(Set(symbols).count, 4, "question / result / no connection / failure: four different shapes")
        t.check(!symbols.contains { $0.contains("circle") }, "no shared outline (no circled variants) among them")

        // Two digits stay readable: the ear widens for the number that is shown.
        let twelve = Store(snapshot: scene(busy, working: [asking], extraRequests: 11))
        t.equal(twelve.signal.count, 12, "12 pending requests")
        t.equal(StageLayout.earWidth(for: twelve), 36, "two digits → E = 36")
        t.equal(StageLayout.earWidth(for: Store(snapshot: scene(busy, working: [pinned, asking]))), 28, "one digit → E = 28")
        var manyResults = scene(busy, results: 1)
        manyResults.counts.done = 14
        manyResults.ears.left = .none
        t.equal(StageLayout.earWidth(for: Store(snapshot: manyResults)), 36, "14 unread results (decayed in the ears) → E = 36")

        // VoiceOver names every counter, and the pinned context.
        let label = Store(snapshot: scene(busy, working: [pinned, asking], results: 1)).earsAccessibilityLabel
        t.check(label.contains("1 запрос ждёт ответа") && label.contains("Готово, не прочитано: 1")
                    && label.contains("в работе 1 тред") && label.contains("закреплено в bb: 1"), "VoiceOver label", label)
    }

    // MARK: BR-03 the leash

    @MainActor
    static func leash(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("BR-03 leash")
        let two = Leash.derive(families: scene(busy, working: [background, pinned]).families)
        t.equal(two.segments.map(\.id), [pinned.id, background.id], "the pinned thread's stroke is first, beside Барон")
        t.check(two.segments[0].pinned && !two.segments[1].pinned, "pinned = thick, background = thin")
        t.equal(two.segments[0].progress, 2.0 / 6.0, "progress where the child volume is known (2 of 6)")
        t.check(two.segments[1].progress == nil, "no progress where the volume is unknown")
        t.check(two.hasPinned, "a pinned thread is in flight")

        // The thread pin (bb `pinnedAt` → Family.pinned) is not the panel pin (state.pinned, «Не закрывать»).
        var panelPinned = scene(busy, working: [background])
        panelPinned.state.pinned = true
        t.check(!Leash.derive(families: panelPinned.families).hasPinned, "«Не закрывать» pins no thread: no thick stroke")
        var threadPinned = scene(busy, working: [pinned])
        threadPinned.state.pinned = false
        t.check(Leash.derive(families: threadPinned.families).hasPinned, "a thread pinned in bb is thick whatever the panel pin")

        // An asking thread keeps its stroke while it waits.
        let waiting = Leash.derive(families: scene(busy, working: [pinned, asking]).families)
        t.check(waiting.segments.count == 2 && waiting.segments[1].asking, "the asking thread stays on the line, lit")

        // Five readable strokes; beyond that the background folds and the list keeps the detail.
        let five = (0..<5).map { Renderer.BaronThread(id: "t\($0)", title: "T\($0)", pinned: $0 < 2, steps: $0 == 3 ? (1, 4) : nil) }
        let fiveLeash = Leash.derive(families: scene(busy, working: five).families)
        t.equal(fiveLeash.segments.count, 5, "five threads → five strokes")
        t.check(!fiveLeash.segments.contains { $0.isBundle }, "nothing folded at five")
        let nine = (0..<9).map { Renderer.BaronThread(id: "t\($0)", title: "T\($0)", pinned: $0 < 2) }
        let nineSnapshot = scene(busy, working: nine)
        let folded = Leash.derive(families: nineSnapshot.families)
        t.equal(folded.segments.map(\.id), ["t0", "t1", LeashSegment.bundleID], "nine threads: the pinned ones, then one bundle")
        t.equal(folded.segments.last?.bundled, 7, "the bundle stands for the seven background threads")
        t.equal(folded.segments.reduce(0) { $0 + $1.weight }, Leash.maxSegments, "the bundle takes the slots that are left")
        t.equal(nineSnapshot.workingFamilies.count, 9, "the detailed list keeps all nine")
        let manyPinned = (0..<8).map { Renderer.BaronThread(id: "p\($0)", title: "P\($0)", pinned: true) }
        let capped = Leash.derive(families: scene(busy, working: manyPinned).families)
        t.equal(capped.segments.count, Leash.maxPinnedWhenFolded + 1, "many pinned: three stay, the rest fold")
        t.check(capped.segments.count <= Leash.maxSegments, "never more than five strokes")
        let label = Store(snapshot: scene(busy, working: manyPinned)).earsAccessibilityLabel
        t.check(label.contains("закреплено в bb: 8"), "VoiceOver counts all eight pins before folding", label)

        // Geometry on this Mac: 166 pt notch → a 154 pt line; five strokes stay ≥ 24 pt each, 4 pt apart.
        let mac = StageGeometry.thisMac
        let width = mac.notch.width - 2 * Tokens.Leash.sideInset
        let frames = fiveLeash.frames(width: width)
        t.equal(frames.count, 5, "five frames")
        t.check(frames.allSatisfy { $0.range.upperBound - $0.range.lowerBound >= 24 }, "five strokes ≥ 24 pt each at 166 pt",
                "\(frames.map { $0.range.upperBound - $0.range.lowerBound })")
        t.check(abs((frames.last?.range.upperBound ?? 0) - width) < 0.01 && frames.first?.range.lowerBound == 0,
                "the strokes fill the line from Барон to the sign")
        for (a, b) in zip(frames, frames.dropFirst()) {
            t.check(abs(b.range.lowerBound - a.range.upperBound - Tokens.Leash.gap) < 0.01, "4 pt between strokes")
        }
        t.check(Tokens.Leash.thick == 2 && Tokens.Leash.thin == 1 && Tokens.Leash.thick + Tokens.Leash.hoverGain <= Tokens.Leash.band,
                "thick 2 pt, thin 1 pt, both inside the 3 pt band even under the pointer")

        // The silhouette: N.h + 3 only while the line shows; the neck rule and the status items are untouched.
        let working = Store(snapshot: scene(busy, working: [pinned, background]))
        t.equal(StageLayout.leashBand(store: working), Tokens.Leash.band, "work in flight → the band")
        t.equal(StageLayout.leashBand(store: Store(snapshot: scene(busy, results: 1))), 0, "no work → no band")
        let presenter = Presenter(store: working, clock: ManualClock())
        presenter.capsuleMode = false
        for g in StageGeometry.references where g.hasNotch {
            let spec = StageLayout.spec(for: .ears, geometry: g, ear: 28, content: 0, store: working, presenter: presenter)
            t.equal(spec.height, g.notch.height + Tokens.Leash.band, "\(g.screen.name): ears = N.h + 3 with the leash")
            t.check(abs(bandWidth(spec, g.notch.height / 2) - (g.notch.width + 56)) < 0.5, "\(g.screen.name): still N.w + 2E wide")
            let neck = ShapeSpec.neck(g, ear: 28, content: 96)
            t.check(NeckRule.holds(neck, ears: spec, band: g.bandHeight), "\(g.screen.name): the neck rule holds over the taller ears")
            t.check(NeckRule.clearsStatusItems(g, ear: 28), "\(g.screen.name): status items stay clear")
        }
        t.equal(mac.hotZone(ear: 28)?.height, mac.notch.height + Tokens.Geometry.hotZoneLip,
                "the hot zone (N.h + 4 pt lip) covers the 3 pt band")
        var hoverOnly = scene(busy, working: [pinned, background])
        hoverOnly.state.settings.showWork = .hover
        t.equal(StageLayout.leashBand(store: Store(snapshot: hoverOnly)), 0, "showWork = hover: no band at rest")
        let (h, _, _) = make(hoverOnly)
        t.equal(h.mode, .dormant, "no empty ears or invisible work targets with hover-only work")
        h.hoverDwell()
        t.equal(h.mode, .peek, "the bare notch still reveals hover-only work")
        var nodScene = scene(busy, working: [pinned, asking])
        nodScene.state.settings.showWork = .hover
        let (n, _, nodStore) = make(nodScene)
        n.showNodFrame(NodState(dip: 3, glint: 0.2, tint: .amber, serial: 1))
        let nod = StageLayout.spec(for: .nod, geometry: mac, ear: 28, content: 0, store: nodStore, presenter: n)
        t.equal(nod.height, mac.notch.height + 3 + Tokens.Leash.band, "a nod reveals the impulse band even with hover-only work")
        t.equal(CompactZone.at(CGPoint(x: mac.stageCx + 30, y: mac.notch.height + 1), geometry: mac,
                               leash: Presentation.nod.signal(in: nodStore).leash), .leash(asking.id),
                "during a nod the second stroke takes the same clicks it shows")
    }

    // MARK: BR-04 zones and clicks

    @MainActor
    static func zonesAndClicks(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("BR-04 zones and clicks")
        let g = StageGeometry.thisMac
        let snapshot = scene(busy, working: [pinned, background])
        let leash = Leash.derive(families: snapshot.families)
        let left = g.stageCx - g.notch.width / 2, right = g.stageCx + g.notch.width / 2
        // Full-size targets: every point of an ear is its zone, top to lip.
        for y in stride(from: CGFloat(0), through: g.notch.height + Tokens.Geometry.hotZoneLip, by: 1) {
            for dx in stride(from: CGFloat(1), to: 28, by: 3) {
                t.check(CompactZone.at(CGPoint(x: left - dx, y: y), geometry: g, leash: leash) == .baron
                            && CompactZone.at(CGPoint(x: right + dx, y: y), geometry: g, leash: leash) == .status,
                        "ears are whole targets at y \(Int(y)), dx \(Int(dx))")
            }
        }
        t.equal(CompactZone.at(CGPoint(x: g.stageCx, y: 10), geometry: g, leash: leash), .notch, "the notch itself")
        let inset = Tokens.Leash.sideInset
        let line = g.notch.width - 2 * inset
        // The line is never a 1–2 pt target: its zone runs from 7 pt above the notch's bottom through the lip.
        var hitRows = 0
        for y in stride(from: CGFloat(0), through: g.notch.height + Tokens.Geometry.hotZoneLip, by: 1) {
            if CompactZone.at(CGPoint(x: left + inset + 20, y: y), geometry: g, leash: leash) == .leash(pinned.id) { hitRows += 1 }
        }
        t.check(hitRows >= 11, "a stroke's zone is ≥ 11 pt tall, not 1–2 pt", "\(hitRows)")
        t.equal(CompactZone.at(CGPoint(x: left + inset + line - 10, y: g.notch.height + 1), geometry: g, leash: leash),
                .leash(background.id), "the far stroke")
        t.equal(CompactZone.at(CGPoint(x: left + inset + line / 2, y: g.notch.height + 1), geometry: g, leash: leash),
                .leash(pinned.id), "the gap belongs to a neighbour: no dead spot on the line")
        t.equal(CompactZone.at(CGPoint(x: g.stageCx, y: g.notch.height + 1), geometry: g, leash: .none), .notch,
                "no leash → the notch")
        t.check(CompactZone.at(CGPoint(x: left + 30, y: g.notch.height + 25), geometry: g, leash: leash)
                    != .leash(pinned.id), "moving over a peek row cannot point at a different thread on the leash")
        t.equal(CapsuleView.zone(atX: 10), .baron, "capsule: Барон's end")
        t.equal(CapsuleView.zone(atX: 60), .status, "capsule: the sign's end")

        // Барон → the whole list, whatever the sign.
        do {
            let (p, _, _) = make(scene(busy, working: [pinned, asking], results: 1))
            p.clickCompact(.baron)
            t.equal(p.mode, .panel(lane: .all, selection: nil), "Барон → the whole list")
            t.check(p.armed && !p.keyHints, "opened by a click: armed for keys, no keycap hints")
        }
        // The sign → the one item, or the matching list.
        do {
            let one = scene(busy, working: [pinned, asking])
            let (p, _, _) = make(one)
            p.clickCompact(.status)
            t.equal(p.mode, .card(.request(one.requests[0].id)), "«? 1» → that request's card")
            var opened: [String] = []
            let (q, _, _) = make(one)
            q.actions.openThread = { opened.append($0) }
            q.clickCompact(.status, command: true)
            t.equal(opened, [one.requests[0].threadId], "⌘-click on «? 1» → that thread in bb")
            let many = scene(busy, working: [pinned, asking], extraRequests: 2)
            let (m, _, _) = make(many)
            m.clickCompact(.status)
            t.equal(m.mode, .panel(lane: .needs, selection: many.requests[0].id), "«? 3» → the list of what waits")
            m.forceCollapse()
            m.actions.openThread = { opened.append($0) }
            m.clickCompact(.status, command: true)
            t.equal(opened.count, 1, "⌘-click with several targets opens no thread by guess")
        }
        do {
            let one = scene(busy, working: [background], results: 1)
            let id = one.families.first { $0.lane == .done }?.id ?? ""
            let (p, _, _) = make(one)
            p.clickCompact(.status)
            t.equal(p.mode, .card(.result(id)), "«✓ 1» → that result's card")
            let (m, _, _) = make(scene(busy, working: [background], results: 3))
            m.clickCompact(.status)
            t.check({ if case .panel(.done, _) = m.mode { return true } else { return false } }(), "«✓ 3» → the list of results")
            var limited = scene(busy, results: 2)
            limited.families.removeLast() // the second result ranks below the server's 60-family cutoff
            let (l, _, _) = make(limited)
            var opened: [String] = []
            l.actions.openThread = { opened.append($0) }
            l.clickCompact(.status, command: true)
            t.equal(l.mode, .panel(lane: .done, selection: limited.families.first?.id),
                    "«✓ 2» opens the list even when the snapshot carries only one result")
            t.check(opened.isEmpty, "no arbitrary thread when the full sign count exceeds one")
        }
        do {
            let one = scene(busy, working: [background], failed: 1)
            let id = one.families.first { $0.state == .failed }?.id ?? ""
            let (p, _, _) = make(one)
            p.clickCompact(.status)
            t.equal(p.mode, .card(.failure(id)), "«! 1» → that failure's card")
        }
        do {
            let (p, _, _) = make(scene(busy, working: [pinned]))
            p.clickCompact(.status)
            t.equal(p.mode, .panel(lane: .working, selection: pinned.id), "work, one thread → the list on its row")
            let (m, _, _) = make(scene(busy, working: [pinned, background]))
            m.clickCompact(.status)
            t.equal(m.mode, .panel(lane: .working, selection: nil), "work, several → the list of work")
        }
        do {
            let (p, _, store) = make(scene(busy, working: [pinned, background]))
            store.conn = .stale(since: Date())
            p.factsChanged()
            p.clickCompact(.status)
            t.equal(p.mode, .panel(lane: .all, selection: nil), "«×» → the list with the connection banner and the last known rows")
        }
        // A stroke → the list on that thread's row; the bundle → the list of work; the notch → as before.
        do {
            let (p, _, _) = make(snapshot)
            p.clickCompact(.leash(background.id))
            t.equal(p.mode, .panel(lane: .all, selection: background.id), "a stroke → the list on its thread's row")
            p.forceCollapse()
            p.clickCompact(.leash(LeashSegment.bundleID))
            t.equal(p.mode, .panel(lane: .working, selection: nil), "the folded background → the list of work")
            p.forceCollapse()
            var opened: [String] = []
            p.actions.openThread = { opened.append($0) }
            p.clickCompact(.leash(pinned.id), command: true)
            t.equal(opened, [pinned.id], "⌘-click on a stroke → its thread in bb")
            let (n, _, _) = make(busy)
            n.clickCompact(.notch)
            t.equal(n.mode, .card(.request(busy.requests[0].id)), "the notch → the oldest request's card, as before")
        }
        // The same targets from the peek, including waiting threads without a separate family row.
        do {
            let waiting = scene(busy, working: [pinned, asking])
            let (p, _, _) = make(waiting)
            p.hoverDwell()
            p.clickCompact(.leash(asking.id))
            t.equal(p.mode, .panel(lane: .all, selection: waiting.requests.first?.id),
                    "the waiting thread has a request row, not a second family row")
            let crowded = scene(busy, working: [asking], extraRequests: 7)
            let (m, _, _) = make(crowded)
            m.clickCompact(.leash(LeashSegment.bundleID))
            t.equal(m.mode, .panel(lane: .all, selection: nil), "a folded group of requests opens a list with requests")
        }
        do {
            let (p, _, _) = make(scene(busy, working: [asking]))
            p.capsuleMode = true
            p.factsChanged()
            p.hoverDwell()
            t.equal(p.mode, .peek, "capsule dwell opens the peek")
            p.clickCompact(CapsuleView.zone(atX: 10))
            t.equal(p.mode, .panel(lane: .all, selection: nil), "Барон still opens the list with a detached peek")
            p.forceCollapse()
            p.hoverDwell()
            p.clickCompact(CapsuleView.zone(atX: 60))
            t.equal(p.mode, .card(.request(p.store.requests[0].id)), "a detached peek keeps the request target")
        }
        // The pointer: stored in whole points, cleared when it leaves and when away.
        do {
            let (p, _, _) = make(snapshot)
            p.pointerMoved(CGPoint(x: 300.4, y: 30.2), zone: .leash(pinned.id))
            t.equal(p.pointerAt, CGPoint(x: 300, y: 30), "pointer in whole points")
            t.equal(p.hoveredLeashId, pinned.id, "the stroke under the pointer")
            p.pointerMoved(nil, zone: nil)
            t.check(p.pointerAt == nil && p.hoveredLeashId == nil, "left → nothing pointed")
            p.pointerMoved(CGPoint(x: 300, y: 30), zone: .baron)
            p.setAway(true)
            t.check(p.pointerAt == nil && p.hoverZone == nil, "away clears the pointer")
        }
        // The peek names the pointed thread even when its row did not make the cut.
        do {
            let crowded = scene(busy, working: [pinned, background], results: 1, failed: 1, extraRequests: 3)
            let store = Store(snapshot: crowded)
            let plain = store.peekRows()
            t.check(!plain.rows.contains { PeekView.familyId($0) == background.id }, "crowded peek: the background row is cut")
            let kept = PeekView.rows(plain, keeping: background.id, store: store)
            t.check(kept.rows.contains { PeekView.familyId($0) == background.id } && kept.rows.count == plain.rows.count,
                    "pointing at its stroke brings its row in, same height")
        }
    }

    // MARK: BR-01 / BR-02 poses and reactions

    @MainActor
    static func posesAndReactions(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("BR-01 BR-02 poses and reactions")
        func signal(_ snapshot: Snapshot, stale: Bool = false) -> WorkSignal {
            WorkSignal.derive(ears: snapshot.ears, counts: snapshot.counts, requests: snapshot.requests,
                              families: snapshot.families, stale: stale)
        }
        let work = BaronPose.make(for: signal(scene(busy, working: [background])))
        let pinnedWork = BaronPose.make(for: signal(scene(busy, working: [pinned, background])))
        let question = BaronPose.make(for: signal(scene(busy, working: [pinned, asking])))
        let result = BaronPose.make(for: signal(scene(busy, working: [background], results: 1)))
        let both = BaronPose.make(for: signal(scene(busy, working: [pinned, asking], results: 1)))
        let failed = BaronPose.make(for: signal(scene(busy, working: [background], failed: 1)))
        let offline = BaronPose.make(for: signal(scene(busy, working: [pinned]), stale: true))
        let quiet = BaronPose.make(for: signal(scene(busy, working: [pinned, asking], quiet: true)))
        t.check(work.tilt == 0 && work.farEar == 0 && work.nearEar == 0 && work.face == .open, "work: ears hanging, eyes open")
        t.check(pinnedWork.gaze.height > 0.9, "the pinned thread in flight: he looks down at its stroke")
        t.check(work.gaze == .zero, "background only: he looks straight")
        t.check(question.tilt == 1 && question.gaze.width > 0.9, "a request: the head is turned to the sign")
        t.check(result.nearEar == 1 && result.farEar == 0 && result.tilt == 0, "an unread result: one ear up")
        t.check(both.tilt == 1 && both.nearEar == 1, "question + result: turned to the sign, one ear up")
        t.check(failed.farEar == -1 && failed.nearEar == -1, "a failure: ears tucked")
        t.check(offline.face == .away && offline.tilt == 0 && offline.nearEar == 0, "no connection: turned away, still")
        t.check(quiet.face == .dozing && quiet.tilt == 1, "Тишина: eyes closed; the sign's pose stays")
        // Outlines: (tilt, far ear, near ear, has a face) differ for every state that must be told apart.
        let outlines = [work, question, result, both, failed].map { "\($0.tilt)|\($0.farEar)|\($0.nearEar)" }
        t.equal(Set(outlines).count, outlines.count, "five different outlines: work / question / result / both / failure")

        // Hover is not the result signal: the pointer changes the eyes or the face, never the ears or the tilt.
        let attentive = BaronPose.make(for: signal(scene(busy, working: [background])), attentive: true)
        let petted = BaronPose.make(for: signal(scene(busy, working: [background])), attentive: true, petted: true)
        t.check(attentive.farEar == work.farEar && attentive.nearEar == work.nearEar && attentive.tilt == work.tilt,
                "a near pointer leaves the outline alone")
        t.check(petted.face == .petted && petted.nearEar == 0 && petted.farEar == 0, "petting: the face, not the ears")
        t.check(petted != result && attentive != result, "the hover reaction is not the result pose")
        let idle = BaronPose.make(for: .none, idle: true)
        t.equal(idle.face, .dozing, "nothing to report: he dozes")
        t.equal(BaronPose.make(for: .none, idle: true, attentive: true).face, .open, "…and wakes when the pointer comes")

        // The pupils: towards the pointer, never past the limit; no pointer → the pose's own gaze.
        let eye = CGPoint(x: 263, y: 14.5)
        t.check(EarsView.look(from: eye, to: nil) == nil, "no pointer → no pointer-led gaze")
        let far = EarsView.look(from: eye, to: CGPoint(x: 463, y: 14.5)) ?? .zero
        t.check(abs(far.width - 1) < 0.001 && abs(far.height) < 0.001, "far right → fully right, not more")
        let near = EarsView.look(from: eye, to: CGPoint(x: 263, y: 14.5 + 9)) ?? .zero
        t.check(near.width == 0 && near.height > 0.2 && near.height < 0.3, "9 pt below → a quarter of the way down")
        t.check(Tokens.Baron.gazeReach <= 3, "pupils move ≤ 3 % of his box: a small movement of the pupils only")

        // Reactions come from the snapshot's facts, each once.
        do {
            let start = scene(busy, working: [pinned, background])
            let (p, _, store) = make(start)
            t.equal(p.baronReaction, BaronReaction(), "the first snapshot is the baseline: no reaction")
            store.replace(scene(busy, working: [pinned, asking]))
            t.check(p.baronReaction.request == 1 && p.baronReaction.last == .request && p.baronReaction.result == 0,
                    "a request appeared → one turn + one impulse")
            p.factsChanged()
            t.equal(p.baronReaction.request, 1, "the same facts again → nothing")
            store.replace(scene(busy, working: [pinned, background]))
            t.equal(p.baronReaction.request, 1, "answered → nothing")
            store.replace(scene(busy, working: [background], results: 1))
            t.check(p.baronReaction.result == 1 && p.baronReaction.last == .result, "a result appeared → two ear lifts, once")
            store.replace(scene(busy, working: [background], results: 1))
            t.equal(p.baronReaction.result, 1, "still unread → no second reaction")
            t.equal(store.signal.sign, .result, "…and «✓» is still there")
        }
        do {
            let (p, _, store) = make(scene(busy, working: [pinned, background]))
            store.replace(scene(busy, working: [asking], results: 1))
            t.check(p.baronReaction.request == 1 && p.baronReaction.result == 0,
                    "question and result together: only the question reacts")
            store.replace(scene(busy, working: [asking], results: 2))
            t.equal(p.baronReaction.result, 0, "a result behind a waiting question: the ear rises, no flapping")
        }
        do {
            let (p, _, store) = make(scene(busy, working: [background]))
            store.serverHello(rev: store.snap.rev)
            store.replace(scene(busy, working: [asking]))
            t.equal(p.baronReaction, BaronReaction(), "quick reconnect before stale: the first snapshot is silent")
            store.replace(scene(busy, working: [background], results: 1))
            t.equal(p.baronReaction.result, 1, "new events after the baseline still react")
        }
        do {
            var first = pinned
            first.asks = true
            let (p, _, store) = make(scene(busy, working: [first, background]))
            store.replace(scene(busy, working: [first, asking]))
            t.equal(p.baronReaction.request, 1, "a second thread asks while a pinned request is still pending")
            t.equal(p.baronReaction.requestFamilyId, background.id, "the impulse belongs to the new request")
            t.equal(store.signal.leash.pulseStart(for: p.baronReaction.requestFamilyId, width: 154), 79,
                    "the pulse starts at the second stroke, after 75 pt and a 4 pt gap")
            p.clickCompact(.baron)
            store.replace(scene(busy, results: 1))
            p.forceCollapse()
            t.equal(p.baronReaction.result, 0, "returning from the list does not replay a hidden reaction")
        }
        do {
            let (p, _, store) = make(scene(busy))
            store.replace(scene(busy, working: [asking]))
            t.equal(p.baronReaction.requestFamilyId, asking.id, "first question from idle creates its own pulse")
            t.equal(store.signal.leash.pulseStart(for: asking.id, width: 154), 0, "first stroke starts beside Барон")
        }
        // The still picture: Тишина, Reduce Motion, Low Power, presenting, no connection.
        do {
            let (p, _, store) = make(scene(busy, working: [pinned, background], quiet: true))
            store.replace(scene(busy, working: [pinned, asking], quiet: true))
            t.equal(p.baronReaction, BaronReaction(), "Тишина: no reaction")
            t.check(!EarsView.lively(store: store, presenter: p, a11y: StageAccessibility()), "Тишина: nothing moves")
            t.equal(store.signal.sign, .request(.question), "Тишина: the sign and the number stay")
        }
        do {
            let (p, _, store) = make(scene(busy, working: [pinned, background]))
            p.reduceMotion = true
            store.replace(scene(busy, working: [pinned, asking]))
            t.equal(p.baronReaction, BaronReaction(), "Reduce Motion: no reaction")
            t.check(!EarsView.lively(store: store, presenter: p, a11y: StageAccessibility()), "Reduce Motion: nothing moves")
            t.check(!EarsView.lively(store: store, presenter: Presenter(store: store, clock: ManualClock()),
                                     a11y: StageAccessibility(lowPower: true)), "Low Power: nothing moves")
        }
        do {
            let (p, _, store) = make(scene(busy, working: [pinned, background]))
            store.conn = .stale(since: Date())
            store.replace(scene(busy, working: [pinned, asking]))
            t.equal(p.baronReaction, BaronReaction(), "no connection: no reaction")
            t.check(!EarsView.lively(store: store, presenter: p, a11y: StageAccessibility()), "no connection: nothing moves")
            t.equal(p.mode, .ears, "no connection rests in the ears (the «×»)")
        }
        // Resting: an unread result alone keeps the ears up; the idle Барон still dozes with nothing.
        do {
            var decayed = scene(busy, results: 1)
            decayed.ears.left = .none
            let (p, _, _) = make(decayed)
            t.check(p.mode == .ears && !p.showsIdleBaron, "an unread result keeps the ears up after the ears' decay")
            let (i, _, _) = make(scene(busy))
            t.check(i.showsIdleBaron && i.mode == .ears, "nothing at all → the idle Барон")
        }
    }

    // MARK: BR-05 the same things on the PNGs

    @MainActor
    static func renders(_ t: SelfTest.Run, _ busy: Snapshot, _ env: ClientSuite.Env) {
        t.begin("BR-05 renders")
        let transients = Renderer.loadTransients(near: env.fixturesDir.appendingPathComponent("snapshot-busy.json"))
        let required = ["baron-1-work-pinned-plus-background", "baron-2e-question-waits", "baron-3-answered-back-to-work",
                        "baron-4d-result-waits", "baron-question-with-result", "baron-offline",
                        "baron-reduceMotion-question", "baron-leash-5-strokes", "baron-leash-9-folded", "baron-two-digits"]
        for g in [StageGeometry.thisMac, .mbp14, .external] {
            let slugs = Set(Renderer.variants(snapshot: busy, transients: transients, geometry: g).map(\.slug))
            t.check(required.allSatisfy(slugs.contains), "\(g.screen.name): the scenario and the edge cases are rendered",
                    "\(required.filter { !slugs.contains($0) })")
        }
        t.check(Renderer.renderBaronSheet() != nil, "the pose sheet renders")

        let g = StageGeometry.thisMac
        let variants = Renderer.variants(snapshot: busy, transients: transients, geometry: g)
        func image(_ slug: String) -> CGImage? {
            guard let v = variants.first(where: { $0.slug == slug }) else { return nil }
            return Renderer.render(snapshot: busy, geometry: g, variant: v, caption: "x")
        }
        let left = g.stageCx - g.notch.width / 2 + Tokens.Leash.sideInset
        let line = g.notch.width - 2 * Tokens.Leash.sideInset
        let mid = g.notch.height + Tokens.Leash.band / 2
        guard let work = image("baron-1-work-pinned-plus-background"), let idle = image("baron-idle"),
              let offline = image("baron-offline"), let question = image("baron-2e-question-waits") else {
            t.check(false, "baron variants render")
            return
        }
        // This Mac: 28 pt ears beside the 166 pt notch; the black grows by the 3 pt band only while the line shows.
        t.check(abs((Renderer.blackExtent(work, geometry: g, y: g.notch.height / 2) ?? 0) - 222) <= 1,
                "this Mac: 28 + 166 + 28 = 222 pt wide")
        // On this row the ears' bottom corners (r 9) are already turning in, so the black is a few points short of 222.
        let banded = Renderer.blackExtent(work, geometry: g, y: mid) ?? 0
        t.check(banded >= g.notch.width + 40 && banded <= 222,
                "work in flight: the black band under the notch spans the ears (minus their bottom corners)", "\(banded)")
        t.equal(Renderer.blackExtent(idle, geometry: g, y: mid) ?? -1, 0, "no work → nothing drawn under the notch")
        if let backdrop = Renderer.renderBackdrop(geometry: g, stageHeight: g.notch.height, caption: "x") {
            t.check(lit(idle, g, y: mid, from: left, width: line) == lit(backdrop, g, y: mid, from: left, width: line),
                    "no work → the row under the notch is the bare menu bar")
        }
        // Thick beside Барон, thin beyond: 0.6 pt above the centre only the 2 pt stroke is lit.
        let upper = lit(work, g, y: mid - 0.8, from: left, width: line)
        let centre = lit(work, g, y: mid, from: left, width: line)
        t.check(!upper.isEmpty && (upper.max() ?? 0) < line / 2, "the thick (pinned) stroke occupies Барон's half only",
                "\(upper.min() ?? -1)…\(upper.max() ?? -1)")
        t.check((centre.max() ?? 0) > line * 0.9, "the thin (background) stroke reaches the sign's end", "\(centre.max() ?? -1)")
        t.check(!centre.contains { $0 > line / 2 - 1.5 && $0 < line / 2 + 1.5 }, "the strokes are separate (a gap between them)")
        // Progress only where the volume is known: 2 of 6 → the first third of the pinned stroke is bright.
        let bright = lit(work, g, y: mid, from: left, width: line, floor: 0.75)
        let pinnedWidth = (line - Tokens.Leash.gap) / 2
        t.check(abs((bright.max() ?? 0) - pinnedWidth / 3) <= 2.5 && !bright.contains { $0 > line / 2 },
                "2 of 6 → a bright third on the pinned stroke; nothing bright on the unknown one",
                "\(bright.max() ?? -1) vs \(pinnedWidth / 3)")
        // No connection: the torn line — lit on both sides, dark in the middle.
        let torn = lit(offline, g, y: mid, from: left, width: line)
        t.check(torn.contains { $0 < line / 2 - 8 } && torn.contains { $0 > line / 2 + 8 }
                    && !torn.contains { abs($0 - line / 2) < Tokens.Leash.tear / 2 - 1.5 }, "no connection: the line is torn in the middle")
        // A waiting request lights its whole stroke.
        let asked = lit(question, g, y: mid, from: left, width: line, floor: 0.75)
        t.check(asked.contains { $0 > line * 0.9 }, "the asking thread's stroke is lit to the sign's end")
        // Reduce Motion draws the same resting picture as the scenario's last question frame.
        if let reduced = image("baron-reduceMotion-question") {
            t.check(ShellRenderSuite.samePixels(reduced, question), "Reduce Motion: the same still picture, pointer or not")
        } else {
            t.check(false, "reduceMotion variant renders")
        }
        // Two digits: the ears widen to 36 and stay inside the status-item clearance.
        if let twelve = image("baron-two-digits") {
            t.check(abs((Renderer.blackExtent(twelve, geometry: g, y: g.notch.height / 2) ?? 0) - 238) <= 1,
                    "«? 12»: 36 + 166 + 36 = 238 pt wide")
        }
    }

    /// x positions (pt from `from`) of the lit pixels on one row of a render: brightness ≥ `floor` on a black strip.
    static func lit(_ image: CGImage, _ g: StageGeometry, y: CGFloat, from: CGFloat, width: CGFloat,
                    floor: CGFloat = 0.12) -> [CGFloat] {
        let shown = min(g.screen.frame.width, 960).rounded()
        let scale = CGFloat(image.width) / shown
        let cropX = min(max(g.screen.frame.minX, g.cx - shown / 2), g.screen.frame.maxX - shown)
        let originX = (g.stageFrame.minX - cropX + from) * scale
        let row = Int((y * scale).rounded(.down))
        guard row >= 0, row < image.height,
              let strip = image.cropping(to: CGRect(x: 0, y: row, width: image.width, height: 1)) else { return [] }
        let rep = NSBitmapImageRep(cgImage: strip)
        var out: [CGFloat] = []
        let first = max(0, Int(originX)), last = min(image.width - 1, Int(originX + width * scale))
        guard first <= last else { return [] }
        for x in first...last {
            guard let color = rep.colorAt(x: x, y: 0)?.usingColorSpace(.deviceRGB) else { continue }
            if min(color.redComponent, color.greenComponent, color.blueComponent) >= floor {
                out.append((CGFloat(x) - originX) / scale)
            }
        }
        return out
    }
}
