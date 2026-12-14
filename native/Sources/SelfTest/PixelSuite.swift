import AppKit
import SwiftUI

final class PixelSuite: ClientSuite {
    override class var name: String { "pixel" }
    override class var order: Int { 360 }
    override class var summary: String { "PX-01…05: hero, equal strips, attention, hover and clicks" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        guard let busy = ShellFixtures.busy(t, env) else { return }
        projection(t, busy)
        layout(t, busy)
        reactions(t, busy)
        navigation(t, busy)
        pixels(t, busy)
        heroFit(t, busy)
        workDots(t, busy)
        statusBadge(t, busy)
        openSurfaces(t, busy)
    }

    private static func projection(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("PX-03 signals")
        let store = Store(snapshot: busy)
        t.equal(store.signal.strips.count, 14, "working families and hoisted requests counted once")
        for r in busy.requests {
            t.equal(store.signal.strip(r.familyId)?.status, .request, "every pending kind including \(r.kind)")
        }
        let label = store.earsAccessibilityLabel
        t.check(label.contains("9 запросов") && label.contains("Готово") && label.contains("в работе"), "VoiceOver", label)
        var limited = Renderer.pixelScene(busy, Array(repeating: .done, count: 61))
        limited.families.removeLast()
        store.replace(limited)
        t.equal(store.signal.strips.count, 60, "no invented slots for roots outside the ranked window")
        t.check(store.earsAccessibilityLabel.contains("Готово, не прочитано: 61"),
                "VoiceOver retains the unread total beyond the visible roots", store.earsAccessibilityLabel)
        var s = Renderer.pixelScene(busy, [.done, .failed, .working])
        let first = s.families[0].id
        let now = busy.now.date!
        s.families[0].since = InstantFormat.string(now.addingTimeInterval(-3600))
        store.replace(s)
        t.check(store.signal.strip(first) == nil, "old unread history does not enter")
        t.check(store.earsAccessibilityLabel.contains("Готово, не прочитано: 1"),
                "a result can remain unread after the admission window", store.earsAccessibilityLabel)
        s.families[0].since = busy.now
        store.replace(s)
        s.now = InstantFormat.string(now.addingTimeInterval(7200))
        s.ears.left = .none
        store.replace(s)
        t.equal(store.signal.strip(first)?.status, .done, "admitted green survives decay")
        s.families[0].unread = false
        store.replace(s)
        t.check(store.signal.strip(first) == nil, "read removes green")
        s.families[0].lane = .idle
        s.families[0].state = .idle
        s.families[0].members = busy.families[0].members
        store.replace(s)
        t.check(store.signal.strip(first) == nil, "historical member failures cannot resurrect an idle family")
        var r = busy.requests[0]
        r.familyId = s.families[1].id
        s.requests = [r, r]
        store.replace(s)
        t.check(store.signal.strips.count == 2 && store.signal.strip(r.familyId)?.status == .request,
                "request outranks failure without duplicate slots")
        r.familyId = "outside"
        s.requests = [r]
        store.replace(s)
        t.equal(store.signal.strip("outside")?.rowID, r.id, "pending even outside ranked window")
        t.equal(store.signal.strip(s.families[1].id)?.status, .failed, "failure uncovered")
        store.conn = .stale(since: now)
        t.check(store.signal.isEmpty, "no live indicators on stale data")
    }

    private static func layout(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("PX-02 layout")
        let store = Store()
        for n in [0, 1, 2, 3, 4, 60, 4, 2] {
            var s = Renderer.pixelScene(busy, Array(repeating: .working, count: n))
            store.replace(s)
            let ids = store.signal.strips.map(\.id)
            t.equal(ids.count, n, "composition \(n)")
            if n > 0 {
                s.families[0].state = .failed
                s.families[0].lane = .needs
                s.families[0].unread = true
                s.families[n - 1].pinned = true
            }
            s.families.reverse()
            store.replace(s)
            t.equal(store.signal.strips.map(\.id), ids, "pin, priority, order never change slots")
            t.check(store.signal.strips.dropFirst().allSatisfy { $0.status == .working }, "only one changes")
            for width in [CGFloat(166), 185, 204, 124] {
                let layout = StripLayout(width: width, count: n, scale: 1)
                if n == 0 { t.check(layout.index(at: 0) == nil, "no phantom hit"); continue }
                t.check(layout.range(0).lowerBound == 0 && abs(layout.range(n-1).upperBound - width) < 0.001, "both edges")
                let expected = (width - layout.gap * CGFloat(n - 1)) / CGFloat(n)
                t.check((0..<n).allSatisfy {
                    let span = layout.range($0)
                    return abs(span.upperBound - span.lowerBound - expected) < 0.001
                        && layout.index(at: (span.upperBound + span.lowerBound) / 2) == $0
                        && ($0 == 0 || span.lowerBound > layout.range($0 - 1).upperBound)
                }, "equal widths, gaps and hits × \(n)")
            }
        }
        let silver = Tokens.RGBA(hex: 0xB8E7FF)
        t.equal(ThreadLine.working(at: 0), silver, "work starts at ice silver")
        t.equal(ThreadLine.working(at: 2), .white(1), "work reaches white at two seconds")
        t.equal(ThreadLine.working(at: 4), silver, "work returns to silver after four seconds")
        for second in [1.0, 3.0] {
            let mid = ThreadLine.working(at: second)
            t.check(abs(mid.r * 255 - 219.5) < 0.01 && abs(mid.g * 255 - 243) < 0.01 && mid.b == 1 && mid.a == 1,
                    "opaque silver-white midpoint at \(second)s")
        }
    }

    private static func reactions(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("PX-04 events")
        let base = Renderer.pixelScene(busy, [.working, .working])
        let clock = ManualClock(start: busy.now.date!)
        let store = Store()
        store.now = { clock.now }
        let p = Presenter(store: store, clock: clock)
        p.capsuleMode = false
        store.onFactsChanged = { [weak p] in p?.factsChanged() }
        store.replace(busy)
        t.equal(p.heroJump, .repeating(clock.now), "pending alerts on first snapshot start immediately")
        store.replace(base)
        t.equal(p.heroJump, .rest, "work alone is still")
        var full = Renderer.pixelScene(busy, Array(repeating: .working, count: 60))
        var previous = Renderer.pixelScene(busy, [.failed, .done]).families
        for index in previous.indices {
            previous[index].id = "previous_\(index)"
            previous[index].since = InstantFormat.string(clock.now.addingTimeInterval(-240))
        }
        full.families[59] = previous[1]
        store.replace(full)
        t.equal(p.heroJump, .rest, "old result entering the ranked window stays silent")
        full.families[58] = previous[0]
        store.replace(full)
        t.equal(p.heroJump, .repeating(clock.now), "an unresolved failure still needs attention regardless of age")
        store.replace(base)
        var childrenFailed = Renderer.pixelScene(busy, [.failed, .working])
        childrenFailed.families[0].since = previous[0].since
        childrenFailed.families[0].unread = false
        store.replace(childrenFailed)
        t.equal(p.heroJump, .repeating(clock.now), "visible work just failed even when the idle root is older")
        store.replace(base)
        let question = Renderer.pixelScene(busy, [.working, .request])
        let mixed = Renderer.pixelScene(busy, [.failed, .request])
        let patch = Patch(rev: base.rev + 1, ops: question.families.map(PatchOp.family) + [.requests(question.requests)])
        let start = clock.now
        t.check(store.apply(patch) && p.heroJump == .repeating(start), "question starts on patch")
        t.equal(p.badgeStart, start, "question starts its own rhythm")
        for cycle in [0, 1, 4, 120] {
            clock.advance(by: start.addingTimeInterval(Double(cycle) * Tokens.Pixel.jumpPeriod + 0.22).timeIntervalSince(clock.now))
            t.equal(PixelHero.Pose.sample(p.heroJump.elapsed(at: clock.now), headroom: 7).lift, 7,
                    "same apex on cycle \(cycle) without incoming events")
            t.check(store.apply(patch) && p.heroJump == .repeating(start), "duplicate patch never restarts jump")
        }
        store.replace(mixed)
        t.equal(p.heroJump, .repeating(start), "additional failure joins active loop")
        t.equal(p.badgeStart, start, "failure behind question does not restart it")
        clock.advance(2)
        var ready = Renderer.pixelScene(busy, [.failed, .done])
        store.replace(ready)
        t.equal(p.heroJump, .repeating(start), "answer leaves the failure bouncing")
        let shake = clock.now
        t.equal(p.badgeStart, shake, "answer reveals failure")
        clock.advance(1)
        store.replace(ready)
        t.equal(p.badgeStart, shake, "same failure does not shake again")
        ready.families[0].lane = .idle
        ready.families[0].state = .idle
        store.replace(ready)
        t.check(p.heroJump == .rest && clock.pending == 0, "last alert cleared, no deferred success")
        let drawing = clock.now
        t.equal(p.badgeStart, drawing, "check appears independently of the hero")
        clock.advance(1)
        store.replace(ready)
        t.equal(p.badgeStart, drawing, "same result does not redraw")
        store.replace(base)
        t.equal(p.badgeStart, nil, "work restores the original dots")
        store.replace(ready)
        t.equal(p.heroJump, .rest, "previously consumed result stays silent")
        ready.families[1].since = InstantFormat.string(clock.now)
        store.replace(ready)
        let one = p.heroJump
        t.equal(one, .once(clock.now), "new success still jumps exactly once")
        clock.advance(0.47)
        store.replace(ready)
        t.equal(p.heroJump, one, "duplicate result cannot disturb landing")
        clock.advance(0.02)
        t.check(p.heroJump == .rest && clock.pending == 0, "one-shot restores standing after a missed frame")
        store.replace(question)
        t.equal(p.heroJump, .repeating(clock.now), "an active question always resumes after removal")
        store.serverHello(rev: busy.rev)
        t.equal(p.heroJump, .rest, "reconnect suspends old state")
        store.replace(question)
        t.equal(p.heroJump, .repeating(clock.now), "live baseline resumes outstanding question")
        store.replace(base)
        store.serverHello(rev: busy.rev)
        ready.families[1].since = InstantFormat.string(clock.now.addingTimeInterval(1))
        store.replace(ready)
        t.equal(p.heroJump, .rest, "reconnect never replays green")
        for i in 0..<8 {
            var s = Renderer.pixelScene(busy, [.request], round: i + 10)
            switch i {
            case 0: p.accessibility.reduceMotion = true
            case 1: p.accessibility.lowPower = true
            case 2: s.ears.quiet = true
            case 3: s.state.presenting = true
            case 4: p.setAway(true)
            case 5: p.open(.panel(lane: .all, selection: nil))
            case 6: store.conn = .stale(since: clock.now)
            default: s.state.quietUntil = InstantFormat.string(clock.now.addingTimeInterval(60))
            }
            clock.advance(1)
            store.replace(s)
            t.equal(p.heroJump, .rest, "guard \(i) suspends animation")
            t.check(!p.badgeMotionAllowed, "guard \(i) suspends badge motion")
            p.accessibility = StageAccessibility()
            p.setAway(false)
            p.forceCollapse()
            store.conn = .live
            s.ears.quiet = false
            s.state.presenting = false
            s.state.quietUntil = nil
            store.replace(s)
            t.equal(p.heroJump, .repeating(clock.now), "still active after guard \(i)")
            store.replace(base)
            t.equal(p.heroJump, .rest, "stop as soon as the question is resolved")
        }
        var silent = mixed
        silent.state.settings.signals = .off
        store.replace(silent)
        t.equal(p.heroJump, .rest, "signals off")
        t.check(!p.badgeMotionAllowed, "signals off keeps the question still")
        var questionsOnly = Renderer.pixelScene(busy, [.failed, .done])
        questionsOnly.state.settings.signals = .questions
        store.replace(questionsOnly)
        t.equal(p.heroJump, .rest, "questions only suppresses failure and success")
        t.check(!p.badgeMotionAllowed && p.badgeStart == nil, "questions only keeps failure still")
        questionsOnly.requests = question.requests
        store.replace(questionsOnly)
        t.equal(p.heroJump, .repeating(clock.now), "questions only includes pending questions")
        t.check(p.badgeMotionAllowed, "questions only allows the hop")
        store.replace(base)
        var hoisted = base
        if let child = busy.requests.first(where: { $0.isHoisted }) {
            hoisted.requests = [child, child]
            store.replace(hoisted)
            t.equal(p.heroJump, .repeating(clock.now), "hoisted request outside the window")
            p.pointer(inside: true)
            p.hoverDwell()
            clock.advance(2)
            t.check(p.mode == .peek && p.heroJump != .rest && clock.pending == 0, "hover preserves a single loop")
            p.clickCompact(.hero)
            t.equal(p.heroJump, .rest, "opening panel suspends loop")
            p.handle(.escape)
            t.check(p.heroJump != .rest && p.mode.isCompact, "closing panel resumes unresolved request")
        } else { t.check(false, "hoisted request fixture") }
        t.check(PixelHero.Pose.sample(0.22, headroom: 7).lift == 7 &&
                PixelHero.Pose.sample(0.4, headroom: 7).squash == 3 &&
                PixelHero.Pose.sample(0.5, headroom: 7) == PixelHero.Pose(), "apex, landing and rest")
    }

    private static func navigation(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("PX-01/05 hover")
        for g in [StageGeometry.thisMac, .external] {
            for count in [0, 1, 2, 3, 4, 60] {
                testStripSelection(t, busy, geometry: g, count: count)
            }
            let store = Store(snapshot: busy)
            let p = Presenter(store: store, clock: ManualClock())
            p.capsuleMode = !g.hasNotch
            p.factsChanged()
            var opened: [String] = []
            p.actions.openThread = { opened.append($0) }
            let top = g.hasNotch ? 0 : g.menuBar + Tokens.Geometry.capsuleGap
            let x = g.stageCx - (g.hasNotch ? g.notch.width / 2 + 14 : 0)
            let hero = CompactZone.at(CGPoint(x: x, y: top + 12), geometry: g, signal: store.signal)
            t.equal(hero, .hero, "stationary hero hit target")
            let bottom = g.hasNotch ? g.notch.height : top + Tokens.Geometry.capsuleHeight
            let hitBottom = g.hasNotch ? 30 : bottom + 4
            for y in [hitBottom - 11, hitBottom - 0.5] {
                let zone = CompactZone.at(CGPoint(x: g.stageCx - 20, y: y), geometry: g, signal: store.signal)
                if case .strip = zone { t.check(true, "11 pt target") } else { t.check(false, "11 pt target") }
            }
            if !g.hasNotch {
                let boot = CGPoint(x: g.stageCx + 3, y: 52)
                t.equal(CompactZone.hover(at: boot, geometry: g, signal: store.signal), .hero,
                        "the capsule hero keeps its feet when strips appear")
            }
            if g.hasNotch {
                t.equal(g.hotZone(ear: 28), CGRect(x: 565, y: 848, width: 222, height: 30), "approved click area")
                let below = CGPoint(x: g.stageCx, y: 30)
                t.check(CompactZone.hover(at: below, geometry: g, signal: store.signal) == nil,
                        "the first row of the workspace belongs to the window below")
                t.equal(CompactZone.at(CGPoint(x: x, y: 25), geometry: g, signal: store.signal), .hero,
                        "clicking the boots opens the panel")
                let four = Store(snapshot: Renderer.pixelScene(busy, [.working, .request, .failed, .done]))
                for (i, offset) in [-82, -35, 12, 101].enumerated() {
                    let point = CGPoint(x: g.stageCx + CGFloat(offset), y: 29.5)
                    t.equal(CompactZone.hover(at: point, geometry: g, signal: four.signal), .strip(four.signal.strips[i].id),
                            "hit regions match 185 pt line, slot \(i)")
                }
                for y: CGFloat in [19, 29.5] {
                    let end = CGPoint(x: g.stageCx + 101.5, y: y)
                    t.equal(CompactZone.hover(at: end, geometry: g, signal: four.signal),
                            .strip(four.signal.strips[3].id), "right extension selects last thread")
                    t.equal(CompactZone.hover(at: end, geometry: g, signal: .none), .hero,
                            "empty right pad opens panel")
                    let corner = CGPoint(x: g.stageCx + 102, y: y)
                    t.equal(CompactZone.hover(at: corner, geometry: g, signal: four.signal), .hero,
                            "right corner stays outside the strip")
                }
            }
            p.pointer(inside: true)
            p.pointerMoved(zone: hero)
            p.hoverDwell()
            t.equal(p.mode, .peek, "dwell opens peek")
            guard let request = busy.requests.last(where: { $0.isHoisted }),
                  let strip = store.signal.strip(request.familyId) else { t.check(false, "hoisted request"); return }
            p.pointerMoved(zone: .strip(strip.id))
            if !g.hasNotch {
                let button = g.hotZone(ear: Tokens.Pixel.ear, capsuleWidth: Tokens.Pixel.capsuleWidth)
                let bridge = CGPoint(x: g.stageCx, y: 62)
                t.check(g.hoverArea(button, mode: .peek)?.contains(g.globalPoint(bridge)) == true
                        && button?.contains(g.globalPoint(bridge)) == false, "gap holds hover but takes no clicks")
                p.pointerMoved(zone: CompactZone.hover(at: bridge, geometry: g, signal: store.signal))
                t.equal(p.pointedID, strip.id, "no hero hit at 62 pt")
            }
            p.pointerMoved(zone: CompactZone.hover(at: CGPoint(x: g.stageCx, y: 64), geometry: g, signal: store.signal))
            t.equal(p.pointedID, strip.id, "target preserved on crossing into row")
            let rows = PeekView.rows(store.peekRows(), keeping: strip, store: store)
            t.check(rows.rows.count == 3 && rows.rows.contains(.request(request)), "the right child replaces the last row")
            t.check(opened.isEmpty && p.mode == .peek && !p.armed, "hover never executes or arms")
            p.clickCompact(.strip(strip.id))
            t.equal(p.mode, .panel(lane: .all, selection: request.id), "click selects exact row")
            p.forceCollapse()
            p.clickCompact(.strip(strip.id), command: true)
            t.equal(opened, [request.threadId], "⌘-click goes to child")
            p.clickCompact(hero)
            t.equal(p.mode, .panel(lane: .all, selection: nil), "hero opens panel")
            p.handle(.escape)
            t.check(p.mode.isCompact && opened.count == 1, "Esc exits safely")
            p.clickCompact(.strip("gone"), command: true)
            t.equal(opened.count, 1, "stale target does nothing")
            store.conn = .stale(since: Date())
            p.clickCompact(.hero, command: true)
            t.check(opened.count == 1 && store.flash?.key == "err.offline", "offline shortcut cannot activate bb")
        }
    }

    private static func testStripSelection(_ t: SelfTest.Run, _ busy: Snapshot, geometry g: StageGeometry, count: Int) {
        let store = Store(snapshot: Renderer.pixelScene(busy, Array(repeating: .working, count: count)))
        let p = Presenter(store: store, clock: ManualClock())
        p.capsuleMode = !g.hasNotch
        p.factsChanged()
        let line = g.stripFrame
        if count == 0 {
            let point = CGPoint(x: line.midX, y: line.midY)
            t.equal(CompactZone.hover(at: point, geometry: g, signal: store.signal), g.hasNotch ? .notch : .hero,
                    "empty line cannot select a thread")
            p.clickCompact(.hero)
            t.equal(p.mode, .panel(lane: .all, selection: nil), "hero opens panel even with zero strips")
            return
        }
        let layout = StripLayout(width: line.width, count: count, scale: g.screen.backingScale)
        for (index, strip) in store.signal.strips.enumerated() {
            let span = layout.range(index)
            let point = CGPoint(x: line.minX + (span.lowerBound + span.upperBound) / 2, y: line.midY)
            guard let zone = CompactZone.hover(at: point, geometry: g, signal: store.signal) else {
                t.check(false, "missing target for \(index) of \(count)")
                continue
            }
            p.pointer(inside: true)
            p.pointerMoved(zone: zone)
            p.hoverDwell()
            t.equal(p.mode, .peek, "dwell opens peek for \(index) of \(count)")
            t.equal(p.pointedID, strip.id, "hover matches visible strip \(index) of \(count)")
            p.pointerMoved(zone: nil)
            t.equal(p.pointedID, strip.id, "selection survives crossing into peek")
            p.clickCompact(zone)
            t.equal(p.mode, .panel(lane: .all, selection: strip.id), "click selects \(index) of \(count)")
            p.forceCollapse()
        }
    }

    private static func workDots(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("PX-03 work dots")
        let g = StageGeometry.thisMac
        let work = Renderer.pixelScene(busy, [.working, .working])
        let waiting = Renderer.pixelScene(busy, [])
        for scale: CGFloat in [1, 2] {
            // The approved right pad starts 83 pt from centre. Each square is 4 pt with a 3 pt gap.
            func samples(_ snapshot: Snapshot, at seconds: TimeInterval? = nil, reduced: Bool = false) -> [Int] {
                let v = Renderer.Variant(slug: "dots", mode: .ears,
                                         accessibility: StageAccessibility(reduceMotion: reduced), elapsed: seconds)
                guard let image = Renderer.render(snapshot: snapshot, geometry: g, variant: v, caption: "", scale: scale)
                else { return [] }
                let pixels = NSBitmapImageRep(cgImage: image)
                let unit = Int(scale)
                let padX = image.width / 2 + 83 * unit
                if reduced {
                    // Check every pixel around the static dots, including the gaps and outer margins.
                    var matchingPixels = 0
                    for y in (12 * unit)..<(18 * unit) {
                        for x in 0..<(28 * unit) {
                            let c = pixels.colorAt(x: padX + x, y: y)
                            let inDot = (13..<17).contains(y / unit) && [5..<9, 12..<16, 19..<23].contains { $0.contains(x / unit) }
                            let expected = inDot ? Tokens.RGBA(hex: 0xB8E7FF) : Tokens.Palette.black
                            if let c, abs(c.redComponent - expected.r) < 0.01, abs(c.greenComponent - expected.g) < 0.01,
                               abs(c.blueComponent - expected.b) < 0.01 { matchingPixels += 1 }
                        }
                    }
                    t.equal(matchingPixels, 28 * 6 * unit * unit, "three separate 4 pt silver squares with 3 pt gaps")
                }
                return [7, 14, 21].map { offset in
                    guard let c = pixels.colorAt(x: padX + offset * unit, y: 15 * unit) else { return -1 }
                    return Int((c.blueComponent * 255).rounded())
                }
            }
            t.equal(samples(waiting), [0, 0, 0], "no working strips, no dots")
            t.equal(samples(work, at: 0.6, reduced: true), [255, 255, 255], "three steady dots with reduced motion")
            for (step, seconds) in [0.0, 0.6, 1.2, 1.8].enumerated() {
                let values = samples(work, at: seconds)
                t.check(values.count == 3 && values[step % 3] == 255 && values.filter { (90...125).contains($0) }.count == 2,
                        "one highlight travels left to right at \(seconds)s, \(scale)×", "\(values)")
            }
        }
        let signal = Store(snapshot: work).signal
        for x: CGFloat in [90, 97, 104] {
            t.equal(CompactZone.hover(at: CGPoint(x: g.stageCx + x, y: 15), geometry: g, signal: signal),
                    .hero, "dots keep the original panel target")
        }
    }

    private static func statusBadge(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("PX-03/04 right status")
        let question = Renderer.pixelScene(busy, [.working, .done, .failed, .request])
        let failure = Renderer.pixelScene(busy, [.working, .done, .failed])
        let done = Renderer.pixelScene(busy, [.working, .done])
        // Measure the entire symbol, including its shine and shadow, and check its neon face.
        func face(_ snapshot: Snapshot, _ status: ThreadStrip.Status, at seconds: TimeInterval,
                  reduced: Bool = false, offline: Bool = false) -> CGRect {
            let v = Renderer.Variant(slug: "badge", mode: .ears, offline: offline,
                                     accessibility: StageAccessibility(reduceMotion: reduced), elapsed: seconds)
            guard let image = Renderer.render(snapshot: snapshot, geometry: .thisMac, variant: v, caption: "", scale: 2)
            else { return .zero }
            let pixels = NSBitmapImageRep(cgImage: image)
            var bounds = CGRect.null
            var hasFace = false
            for y in 0..<58 {
                for x in 0..<56 {
                    guard let c = pixels.colorAt(x: image.width / 2 + 166 + x, y: y) else { continue }
                    let (r, g, b) = (c.redComponent, c.greenComponent, c.blueComponent)
                    guard max(r, g, b) > 0.42 else { continue }
                    bounds = bounds.union(CGRect(x: CGFloat(x) / 2, y: CGFloat(y) / 2, width: 0.5, height: 0.5))
                    switch status {
                    case .request where r > 0.95 && g > 0.9 && b < 0.1,
                         .failed where r > 0.95 && g < 0.45 && b < 0.4,
                         .done where r < 0.25 && g > 0.95 && b < 0.6:
                        hasFace = true
                    default: continue
                    }
                }
            }
            if offline { return bounds }
            return hasFace ? bounds : .null
        }
        // Keep the original 20×22, 22×20 and 21×20 silhouettes at 75%, allowing Retina rounding.
        let bubble = face(question, .request, at: 0)
        let triangle = face(failure, .failed, at: 0)
        let check = face(done, .done, at: 1)
        for (box, width, height, centerY) in [(bubble, 15.0, 16.5, 17.0), (triangle, 16.5, 15.0, 15.0),
                                               (check, 15.75, 15.0, 15.0)] {
            t.check(abs(box.width - width) <= 0.25 && abs(box.height - height) <= 0.25 &&
                    abs(box.midX - 14) <= 0.75 && abs(box.midY - centerY) <= 0.25,
                    "original badge proportions and placement", "\(box)")
        }
        for second in [0.26, 1.76] {
            t.equal(face(question, .request, at: second), bubble.offsetBy(dx: 0, dy: -4), "question repeats above all other signals")
        }
        t.equal(face(failure, .failed, at: 0.08), triangle.offsetBy(dx: -2, dy: 0), "failure shakes ahead of done")
        t.equal(face(failure, .failed, at: 0.28), triangle.offsetBy(dx: -1, dy: 0), "second shake is smaller")
        t.equal(face(failure, .failed, at: 0.35), triangle.offsetBy(dx: 1, dy: 0), "second shake returns")
        t.equal(face(failure, .failed, at: 0.4), triangle, "failure settles back to centre")
        t.equal(face(failure, .failed, at: 1.08), triangle, "failure stays still afterwards")
        let partial = face(done, .done, at: 0.16)
        t.check(partial.minX == check.minX && partial.width > 0 && partial.width < check.width, "check draws from the left")
        t.equal(face(done, .done, at: 0.35), check, "check finishes in 350 ms")
        t.equal(face(done, .done, at: 1.16), check, "unread result stays visible ahead of work")
        t.equal(face(question, .request, at: 0.26, reduced: true), bubble, "static question")
        t.equal(face(failure, .failed, at: 0.08, reduced: true), triangle, "static failure")
        t.equal(face(done, .done, at: 0, reduced: true), check, "static check is complete immediately")
        t.equal(face(question, .request, at: 0.26, offline: true), .null, "stale status disappears")
    }

    private static func openSurfaces(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("Right pad and toolbar")
        let snapshot = Renderer.pixelScene(busy, [.working, .request, .failed, .done])
        for g in [StageGeometry.thisMac, .external] {
            let top = g.hasNotch ? 0 : g.menuBar + Tokens.Geometry.capsuleGap
            let right = (g.hasNotch ? g.notch.width / 2 + Tokens.Pixel.ear : Tokens.Pixel.capsuleWidth / 2)
            let pad = CGRect(x: right - 28, y: top, width: 28, height: 22)
            for scale: CGFloat in [1, 2] {
                func containsGreenOrGoldPixel(_ mode: Presentation, in rect: CGRect, contrast: Bool = false) -> Bool? {
                    let v = Renderer.Variant(slug: "open", mode: mode,
                                             accessibility: StageAccessibility(increaseContrast: contrast))
                    guard let image = Renderer.render(snapshot: snapshot, geometry: g, variant: v,
                                                      caption: "", scale: scale) else { return nil }
                    let area = CGRect(x: CGFloat(image.width) / 2 + rect.minX * scale, y: rect.minY * scale,
                                      width: rect.width * scale, height: rect.height * scale)
                    guard let crop = image.cropping(to: area) else { return nil }
                    let pixels = NSBitmapImageRep(cgImage: crop)
                    for y in 0..<crop.height {
                        for x in 0..<crop.width {
                            guard let c = pixels.colorAt(x: x, y: y) else { continue }
                            if c.greenComponent > 0.6 && c.redComponent < 0.45 && c.blueComponent < 0.5 { return true }
                            if c.redComponent > 0.9 && c.greenComponent > 0.6 && c.blueComponent < 0.4 { return true }
                        }
                    }
                    return false
                }
                let label = "\(g.screen.name) \(scale)×"
                t.equal(containsGreenOrGoldPixel(g.hasNotch ? .ears : .capsule, in: pad), g.hasNotch, "badge only at the notch \(label)")
                t.equal(containsGreenOrGoldPixel(.peek, in: pad), g.hasNotch, "badge over the peek \(label)")
                t.equal(containsGreenOrGoldPixel(.peek, in: pad, contrast: true), g.hasNotch, "badge over high contrast peek \(label)")
                let toolbarTop = g.hasNotch ? g.bandHeight : ShapeSpec.detachedTop(g) + DeckMetrics.buttonLarge
                let toolbar = CGRect(x: -100, y: toolbarTop, width: 200, height: Tokens.Geometry.toolbarHeight)
                t.equal(containsGreenOrGoldPixel(.panel(lane: .all, selection: nil), in: toolbar), false, "only controls in the panel toolbar \(label)")
            }
        }
    }

    private static func heroFit(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("PX-01 hero fit")
        let scene = Renderer.pixelScene(busy, [])
        let shell = ShapeSpec.ears(.thisMac, ear: Tokens.Pixel.ear)
        // The left pad is 56 × 60 backing pixels on this Mac. Include the edges to catch overflow.
        func bounds(at seconds: TimeInterval?) -> CGRect {
            let v = Renderer.Variant(slug: "fit", mode: .ears, elapsed: seconds)
            guard let image = Renderer.render(snapshot: scene, geometry: .thisMac, variant: v, caption: "", scale: 2)
            else { return .zero }
            let pixels = NSBitmapImageRep(cgImage: image)
            var box = CGRect.null
            var outside = 0
            let left = image.width / 2 - 222
            for y in 0..<60 {
                for x in -4..<60 {
                    guard let c = pixels.colorAt(x: left + x, y: y),
                          max(c.redComponent, c.greenComponent, c.blueComponent) > 0.42 else { continue }
                    box = box.union(CGRect(x: x, y: y, width: 1, height: 1))
                    let point = CGPoint(x: (CGFloat(x) + 0.5) / 2, y: (CGFloat(y) + 0.5) / 2)
                    if !shell.contains(point, cx: 111) { outside += 1 }
                }
            }
            t.equal(outside, 0, "hero clears the rounded corner at \(seconds ?? -1)s")
            return box
        }
        let standing = bounds(at: nil)
        let takeoff = bounds(at: 0.09)
        let apex = bounds(at: 0.22)
        let landing = bounds(at: 0.4)
        t.check(takeoff.size == apex.size && takeoff.minY > apex.minY && landing.maxY == standing.maxY,
                "full glove at takeoff and boots return to the same baseline")
        t.equal(standing, CGRect(x: 12, y: 12, width: 30, height: 40), "original standing pose at 2×")
        t.equal(apex, CGRect(x: 4, y: 2, width: 44, height: 40), "original airborne pose and 5 pt lift at 2×")
        t.check(apex.minY >= 1 && apex.maxY < standing.maxY && standing.maxY <= 58,
                "glove clears the bezel and boots stay above the line", "\(standing), \(apex)")
    }

    private static func pixels(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("PX-01/02/03 raster")
        for g in [StageGeometry.thisMac, .mbp14, .mbp16, .external] {
            let mode: Presentation = g.hasNotch ? .ears : .capsule
            let width = g.hasNotch ? g.notch.width + 19
                : Tokens.Pixel.capsuleWidth - 2 * Tokens.Geometry.capsuleRadius
            let left = -(g.hasNotch ? g.notch.width : width) / 2
            let y = g.hasNotch ? g.notch.height + 0.5 : ShapeSpec.detachedTop(g) - Tokens.Geometry.detachedGap - 2
            for scale in [CGFloat(1), 2] {
                let mixed = Renderer.pixelScene(busy, [.working, .request, .failed, .done])
                if let image = Renderer.render(snapshot: mixed, geometry: g, variant: .init(slug: "pixel", mode: mode),
                                               caption: "", scale: scale) {
                    let rep = NSBitmapImageRep(cgImage: image)
                    let center = CGFloat(image.width) / 2 - (g.hasNotch ? (g.notch.width + Tokens.Pixel.ear) * scale / 2 : 0)
                    let top = g.hasNotch ? 0 : g.menuBar + Tokens.Geometry.capsuleGap
                    let bottom = g.hasNotch ? g.notch.height : top + Tokens.Geometry.capsuleHeight - Tokens.Pixel.capsuleBand
                    func capRow(_ frame: NSBitmapImageRep) -> Int? {
                        (Int(top * scale)..<Int(bottom * scale)).first { y in
                            (Int(center - 11 * scale)..<Int(center + 11 * scale)).contains { x in
                                guard let c = frame.colorAt(x: x, y: y) else { return false }
                                return c.redComponent > 0.8 && c.blueComponent < 0.4 && c.greenComponent < 0.35
                            }
                        }
                    }
                    let apex = Renderer.Variant(slug: "pixel-air", mode: mode, elapsed: 0.22)
                    if let air = Renderer.render(snapshot: mixed, geometry: g, variant: apex, caption: "", scale: scale),
                       let groundY = capRow(rep), let airY = capRow(NSBitmapImageRep(cgImage: air)) {
                        t.check(airY < groundY && airY > Int(top * scale), "red cap lifts within the stage at \(scale)×")
                    } else { t.check(false, "red cap in both poses") }
                    if !g.hasNotch {
                        let sole = Int((ShapeSpec.detachedTop(g) - Tokens.Geometry.detachedGap - Tokens.Pixel.capsuleBand) * scale) - 1
                        for dx in [-4, 3] {
                            let boot = rep.colorAt(x: image.width / 2 + dx * Int(scale), y: sole)
                            t.check(abs((boot?.redComponent ?? 0) - 0.53) < 0.04 && abs((boot?.greenComponent ?? 0) - 0.26) < 0.04,
                                    "brown sole above capsule strips at \(scale)×", "\(String(describing: boot))")
                        }
                    }
                    // Check the visible colours on an sRGB display. ImageRenderer can return extended
                    // sRGB components for P3 colours. Clip those channels without applying a second
                    // transfer function via NSBitmapImageRep's generic RGB profile.
                    func clipped(_ value: CGFloat) -> CGFloat { min(1, max(0, value)) }
                    let palette: [Tokens.RGBA] = [.init(hex: 0xB8E7FF), .init(hex: 0xFFF700), .init(hex: 0xFF574D), .init(hex: 0x00FF5D)]
                    for (i, expected) in palette.enumerated() {
                        let x = image.width / 2 + Int((left + (CGFloat(i) + 0.5) * width / 4) * scale)
                        guard let color = rep.colorAt(x: x, y: Int(y * scale)) else {
                            t.check(false, "sample"); continue
                        }
                        if i != 0 {
                            let channels = [color.redComponent, color.greenComponent, color.blueComponent]
                            t.check(channels.contains { $0 < 0 || $0 > 1 },
                                    "slot \(i) retains colour beyond sRGB at \(scale)×", "\(color)")
                        }
                        t.check(abs(clipped(color.redComponent) - expected.r) < 0.04
                                && abs(clipped(color.greenComponent) - expected.g) < 0.04
                                && abs(clipped(color.blueComponent) - expected.b) < 0.04, "slot \(i) colour at \(scale)×", "\(color)")
                    }
                } else { t.check(false, "mixed render") }
                for n in [1, 2, 3, 4, 60] {
                    let s = Renderer.pixelScene(busy, Array(repeating: .working, count: n))
                    guard let image = Renderer.render(snapshot: s, geometry: g, variant: .init(slug: "pixel", mode: mode),
                                                      caption: "", scale: scale) else { t.check(false, "render"); continue }
                    let row = NSBitmapImageRep(cgImage: image)
                    let start = Int(CGFloat(image.width) / 2 + left * scale)
                    var runs: [Int] = []
                    var lit = false
                    // Include both rounding directions for a centred odd-width tangent on a 1× screen.
                    for x in (start - 2)..<(start + Int(width * scale) + 2) {
                        let c = row.colorAt(x: x, y: Int(y * scale))
                        let silver = (c?.blueComponent ?? 0) > 0.9
                        if silver && !lit { runs.append(0) }
                        if silver { runs[runs.count - 1] += 1 }
                        lit = silver
                    }
                    let gap = StripLayout(width: width, count: n, scale: scale).gap
                    let covered = runs.reduce(0, +) + Int(gap * scale) * (n - 1)
                    t.check(runs.count == n && (runs.max() ?? 0) - (runs.min() ?? 0) <= 1
                                && covered == Int(width * scale),
                            "\(g.screen.name) \(scale)× \(n) equal runs", "\(runs)")
                }
            }
        }
    }
}
