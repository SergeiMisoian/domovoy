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
        var s = Renderer.pixelScene(busy, [.done, .failed, .working])
        let first = s.families[0].id
        let now = busy.now.date!
        s.families[0].since = InstantFormat.string(now.addingTimeInterval(-3600))
        store.replace(s)
        t.check(store.signal.strip(first) == nil, "old unread history does not enter")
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
            for width in [CGFloat(204), 124] {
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
        t.check(ThreadLine.white(at: 0) > ThreadLine.white(at: 2) && ThreadLine.white(at: 2) >= 0.83,
                "white breathes softly")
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
        t.check(p.jumpStart == nil, "initial snapshot is silent")
        var full = Renderer.pixelScene(busy, Array(repeating: .working, count: 60))
        store.replace(full)
        var hidden = Renderer.pixelScene(busy, [.failed, .done]).families
        for index in hidden.indices {
            hidden[index].id = "previous_\(index)"
            hidden[index].since = InstantFormat.string(clock.now.addingTimeInterval(-240))
        }
        full.families.replaceSubrange(58..<60, with: hidden)
        store.replace(full)
        t.check(p.jumpStart == nil, "old failure and result entering the ranked window are not new events")
        store.replace(base)
        var childrenFailed = Renderer.pixelScene(busy, [.failed, .working])
        childrenFailed.families[0].since = hidden[0].since
        childrenFailed.families[0].unread = false
        store.replace(childrenFailed)
        t.equal(p.jumpStart, clock.now, "visible work just failed even when the idle root's timestamp predates baseline")
        clock.advance(1)
        store.replace(base)
        let mixed = Renderer.pixelScene(busy, [.failed, .request])
        let patch = Patch(rev: base.rev + 1, ops: mixed.families.map(PatchOp.family) + [.requests(mixed.requests)])
        t.check(store.apply(patch) && p.jumpStart == clock.now, "failure + question → one jump")
        let first = p.jumpStart
        clock.advance(0.25)
        var ready = Renderer.pixelScene(busy, [.failed, .done])
        store.replace(ready)
        t.equal(p.jumpStart, first, "adjacent patch coalesced")
        clock.advance(0.22)
        t.equal(p.jumpStart, first, "landing is still visible before the deadline")
        clock.advance(0.02)
        t.check(p.jumpStart == nil && clock.pending == 0, "standing pose restored even if the last frame is skipped")
        clock.advance(1)
        store.replace(ready)
        store.replace(base)
        store.replace(mixed)
        t.check(p.jumpStart == nil && clock.pending == 0, "repeated event after removal stays consumed")
        ready.families[1].since = InstantFormat.string(clock.now)
        store.replace(ready)
        t.equal(p.jumpStart, clock.now, "new result even on same root")
        clock.advance(1)
        ready.families[0].since = InstantFormat.string(clock.now)
        store.replace(ready)
        t.equal(p.jumpStart, clock.now, "new failure on same root")
        store.serverHello(rev: busy.rev)
        store.replace(Renderer.pixelScene(busy, [.request], round: 7))
        t.check(p.jumpStart == nil, "reconnect baseline")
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
            t.check(p.jumpStart == nil, "quiet guard \(i)")
            p.accessibility = StageAccessibility()
            p.setAway(false)
            p.forceCollapse()
            store.conn = .live
            s.ears.quiet = false
            s.state.presenting = false
            s.state.quietUntil = nil
            store.replace(s)
            t.check(p.jumpStart == nil, "no replay after guard \(i)")
        }
        var silent = Renderer.pixelScene(busy, [.request], round: 98)
        silent.state.settings.signals = .off
        store.replace(silent)
        t.check(p.jumpStart == nil, "signals off")
        var questionsOnly = Renderer.pixelScene(busy, [.done])
        questionsOnly.families[0].since = InstantFormat.string(clock.now)
        questionsOnly.state.settings.signals = .questions
        store.replace(questionsOnly)
        t.check(p.jumpStart == nil, "questions only suppresses success jump")
        store.replace(Renderer.pixelScene(busy, [.request], round: 99))
        t.equal(p.jumpStart, clock.now, "brand-new question")
        t.check(PixelHero.Pose.sample(0.22, headroom: 7).lift == 7 &&
                PixelHero.Pose.sample(0.4, headroom: 7).squash == 3 &&
                PixelHero.Pose.sample(0.5, headroom: 7) == PixelHero.Pose(), "apex, landing and rest")
    }

    private static func navigation(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("PX-01/05 hover")
        for g in [StageGeometry.thisMac, .external] {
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
            for y in [bottom - 7, bottom + 3] {
                let zone = CompactZone.at(CGPoint(x: g.stageCx - 1, y: y), geometry: g, signal: store.signal)
                if case .strip = zone { t.check(true, "11 pt target") } else { t.check(false, "11 pt target") }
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

    private static func pixels(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("PX-01/02/03 raster")
        for g in [StageGeometry.thisMac, .mbp14, .mbp16, .external] {
            let mode: Presentation = g.hasNotch ? .ears : .capsule
            let width = g.hasNotch ? g.notch.width + 2 * (Tokens.Pixel.ear - Tokens.Geometry.ears.r)
                : Tokens.Pixel.capsuleWidth - 2 * Tokens.Geometry.capsuleRadius
            let y = g.hasNotch ? g.notch.height + 2 : ShapeSpec.detachedTop(g) - Tokens.Geometry.detachedGap - 2
            for scale in [CGFloat(1), 2] {
                let mixed = Renderer.pixelScene(busy, [.working, .request, .failed, .done])
                if let image = Renderer.render(snapshot: mixed, geometry: g, variant: .init(slug: "pixel", mode: mode),
                                               caption: "", scale: scale) {
                    let rep = NSBitmapImageRep(cgImage: image)
                    if !g.hasNotch {
                        let sole = Int((ShapeSpec.detachedTop(g) - Tokens.Geometry.detachedGap - Tokens.Pixel.band) * scale) - 1
                        let boot = rep.colorAt(x: image.width / 2 - Int(4 * scale), y: sole)
                        t.check((boot?.redComponent ?? 0) > 0.8 && (boot?.greenComponent ?? 0) > 0.6,
                                "both boots fit above capsule strips at \(scale)×", "\(String(describing: boot))")
                    }
                    let palette: [Tokens.RGBA] = [.white(1), Tokens.Pixel.question, Tokens.Pixel.failed, Tokens.Pixel.done]
                    for (i, expected) in palette.enumerated() {
                        let x = image.width / 2 + Int((CGFloat(i) - 1.5) * width * scale / 4)
                        // ImageRenderer already delivered sRGB bytes. Converting NSCalibratedRGB a second
                        // time via usingColorSpace would apply a different transfer function.
                        guard let color = rep.colorAt(x: x, y: Int(y * scale)) else {
                            t.check(false, "sample"); continue
                        }
                        t.check(abs(color.redComponent - expected.r) < 0.04 && abs(color.greenComponent - expected.g) < 0.04
                                && abs(color.blueComponent - expected.b) < 0.04, "slot \(i) colour at \(scale)×", "\(color)")
                    }
                } else { t.check(false, "mixed render") }
                for n in [1, 2, 3, 4, 60] {
                    let s = Renderer.pixelScene(busy, Array(repeating: .working, count: n))
                    guard let image = Renderer.render(snapshot: s, geometry: g, variant: .init(slug: "pixel", mode: mode),
                                                      caption: "", scale: scale) else { t.check(false, "render"); continue }
                    let row = NSBitmapImageRep(cgImage: image)
                    let start = Int((CGFloat(image.width) - width * scale) / 2)
                    var runs: [Int] = []
                    var lit = false
                    // Include both rounding directions for a centred odd-width tangent on a 1× screen.
                    for x in (start - 2)..<(start + Int(width * scale) + 2) {
                        let c = row.colorAt(x: x, y: Int(y * scale))?.usingColorSpace(.sRGB)
                        let white = (c?.redComponent ?? 0) > 0.7
                        if white && !lit { runs.append(0) }
                        if white { runs[runs.count - 1] += 1 }
                        lit = white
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
