import AppKit
import SwiftUI

// The shell's offscreen checks (WP-3), registered with WP-7's runner as `ClientSuite` subclasses:
// `Domovoy --selftest --only shell` (or `--selftest-shell`). Everything time-based runs on a ManualClock.
//   shell.geometry  runtime inputs, coordinate maps, hot zone, auto-hidden menu bar, clamps (§3.1, §3.4)
//   shell.shape     detached / capsule silhouettes, hit-testing, the nod curve's ≤ 1 pt overshoot (§3.2, §4.3)
//   shell.layout    StageLayout per presentation × 4 geometries, the neck rule for every unsolicited surface (P0-03)
//   shell.presenter the §4.16 state machine: nod → alert, timers, hover pause, queue + fold, glints, peek, keys
//   shell.mouse     dwell 150 ms, velocity gate 1000 pt/s, exit grace 350 ms, outside click, shape click-through
//   shell.render    --render covers every presentation; dormant draws nothing; ears / neck widths on the PNG

@MainActor
enum ShellFixtures {
    static let suites: [ClientSuite.Type] = [ShellGeometrySuite.self, ShellShapeSuite.self, ShellLayoutSuite.self,
                                             ShellPresenterSuite.self, ShellMouseSuite.self, ShellRenderSuite.self,
                                             PixelSuite.self]

    static func runAndExit(_ directory: String?) -> Never {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let dir = directory.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? SelfTest.defaultFixturesDir()
        Task { @MainActor in
            let run = SelfTest.Run()
            for suite in suites { await suite.run(run, ClientSuite.Env(fixturesDir: dir)) }
            for failure in run.failures { print("FAIL \(failure)") }
            print("\(run.failures.isEmpty ? "PASS" : "FAIL") shell \(run.passed) of \(run.total)")
            exit(run.failures.isEmpty ? HelperExit.ok.rawValue : HelperExit.selfTestFailed.rawValue)
        }
        CFRunLoopRun()
        exit(HelperExit.selfTestFailed.rawValue)
    }

    static func busy(_ t: SelfTest.Run, _ env: ClientSuite.Env) -> Snapshot? {
        let s = SelfTest.load(Snapshot.self, env.fixturesDir, "snapshot-busy")
        t.check(s != nil, "snapshot-busy loads")
        return s
    }

    static func transient(_ env: ClientSuite.Env, _ name: String) -> Transient? {
        SelfTest.load(Transient.self, env.fixturesDir, name)
    }

    static func renamed(_ t: Transient, _ id: String) -> Transient {
        var copy = t
        copy.id = id
        return copy
    }
}

final class ShellGeometrySuite: ClientSuite {
    override class var name: String { "shell.geometry" }
    override class var order: Int { 300 }
    override class var summary: String { "runtime geometry inputs, coordinate maps, hot zone (§3.1, §3.4)" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("shell.geometry")
        let mac = StageGeometry.thisMac
        t.equal(mac.stageFrame.minX, 316, "this Mac: stage x = floor(cx − 360)")
        t.equal(mac.stageCx, 360, "notch centre inside the stage")
        t.equal(mac.stageFrame.size, CGSize(width: 720, height: 720), "stage 720 × min(screen.h, 720), sized once")
        t.equal(mac.stageFrame.maxY, mac.screen.frame.maxY, "stage is top-aligned")
        for g in StageGeometry.references {
            let p = CGPoint(x: 333.5, y: 41.25)
            let back = g.stagePoint(g.globalPoint(p))
            t.check(abs(back.x - p.x) < 0.001 && abs(back.y - p.y) < 0.001, "stage ⇄ global round trip: \(g.screen.name)")
        }
        t.equal(mac.hotZone(ear: 0), CGRect(x: 593, y: 848, width: 166, height: 30), "dormant hot zone ends at visibleFrame")
        t.equal(mac.hotZone(ear: 28)?.width, 222, "ears hot zone = N.w + 2E")
        t.equal(mac.hotZone(ear: 44)?.width, 254, "E 44 hot zone")
        let ext = StageGeometry.external
        var thirdParty = mac.screen
        thirdParty.isBuiltIn = false
        t.check(StageGeometry.choose([thirdParty])?.hasNotch == false, "an external screen always uses the capsule")
        t.check(!KeyCommand.stop.allowsRepeat && !KeyCommand.yes.allowsRepeat && KeyCommand.next.allowsRepeat,
                "key repeat navigates but cannot approve or confirm a stop")
        t.check(ext.hotZone(ear: 28) == nil, "capsule mode without a visible capsule: no hot zone")
        let capsuleZone = ext.hotZone(ear: 0, capsuleWidth: 80)
        t.equal(capsuleZone, CGRect(x: 920, y: 1080 - 25 - 6 - 26 - 4, width: 80, height: 30), "capsule hot zone")

        // Auto-hidden menu bar: M = max(N.h + 1, 24).
        let hidden = StageGeometry(screen: .synthetic(name: "auto-hide", width: 1352, height: 878,
                                                      notch: CGSize(width: 166, height: 29), menuBar: 0, scale: 2))
        t.equal(hidden.menuBar, 30, "auto-hidden menu bar → N.h + 1")
        t.equal(hidden.stripFrame.height, 0, "an inferred menu height cannot reserve a row of the workspace")
        t.equal(hidden.hotZone(ear: 28)?.height, 29, "hidden menu adds no click lip")
        for (inset, expected) in [(29.0, 0.0), (29.5, 0.5), (30.0, 1.0), (34.0, 1.0)] {
            let g = StageGeometry(screen: .synthetic(name: "fit", width: 1352, height: 878,
                                                      notch: CGSize(width: 166, height: 29), menuBar: inset, scale: 2))
            t.equal(g.stripFrame.height, expected, "only use available space below the camera")
            t.check((g.hotZone(ear: 28)?.minY ?? 0) >= g.screen.visibleFrame.maxY, "clicks stay above windows")
        }
        let hiddenExt = StageGeometry(screen: .synthetic(name: "auto-hide ext", width: 1920, height: 1080, notch: nil,
                                                         menuBar: 0, scale: 1))
        t.equal(hiddenExt.menuBar, 24, "auto-hidden, no notch → 24")
        // Clamps: N.w ≤ 45 % of the screen, N.h in 18…64.
        let narrow = StageGeometry(screen: .synthetic(name: "narrow", width: 300, height: 400,
                                                      notch: CGSize(width: 200, height: 80), menuBar: 30, scale: 2))
        t.equal(narrow.notch.width, 135, "N.w clamped to 45 % of the screen")
        t.equal(narrow.notch.height, 64, "N.h clamped to 64")
        t.equal(mac.report(ear: 36).mode, .notch, "report: notch mode")
        t.equal(mac.report(ear: 36).ear, 36, "report: current E")
        t.equal(ext.report(ear: 28).mode, .capsule, "report: capsule mode")
        t.equal(StageGeometry.mbp14.bandHeight, 33, "14″ band = max(M, N.h)")
    }
}

final class ShellShapeSuite: ClientSuite {
    override class var name: String { "shell.shape" }
    override class var order: Int { 310 }
    override class var summary: String { "detached / capsule silhouettes, hit-testing, nod curve (§3.2, §4.3)" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("shell.shape")
        let ext = StageGeometry.external
        let capsule = ShapeSpec.capsule(ext, width: 300)
        t.equal(capsule.bodyW, 240, "capsule width capped at 240")
        t.equal(ShapeSpec.capsule(ext, width: 10).bodyW, 44, "capsule width at least 44")
        t.equal(capsule.top, 31, "capsule top = M + 6")
        t.equal(capsule.height, 26, "capsule 26 pt high")
        t.equal(bandWidth(capsule, 30), 0, "nothing above the capsule (menu bar free)")
        t.equal(bandWidth(capsule, 31 + 13), 240, "capsule full width at mid height")
        t.check(bandWidth(capsule, 31.5) < 240, "capsule top corners are convex")
        let card = ShapeSpec.detached(ext, width: 420, content: 140, unsolicited: true)
        t.equal(card.top, 63, "detached card 6 pt under the capsule")
        t.equal(card.bottom, 203, "detached bottom = top + height")
        t.check(card.contains(CGPoint(x: 360, y: 100), cx: 360), "inside a detached card")
        t.check(!card.contains(CGPoint(x: 360, y: 40), cx: 360), "above a detached card is outside")
        t.check(!card.contains(CGPoint(x: 360 + 215, y: 100), cx: 360), "beside a detached card is outside")
        for spec in [capsule, card] {
            let path = NotchShape(spec: spec).path(in: CGRect(x: 0, y: 0, width: 720, height: spec.bottom + 1))
            let box = path.boundingRect
            t.check(box.width.isFinite && !box.isNull && abs(box.minY - spec.top) < 0.5 && abs(box.maxY - spec.bottom) < 0.5,
                    "detached path spans top…bottom", "\(box)")
            t.check(abs(box.midX - 360) < 0.5 && abs(box.width - spec.bodyW) < 0.5, "detached path centred, bodyW wide")
        }
        let hidden = ShapeSpec.hidden(ext)
        t.check(hidden.isEmpty && NotchShape(spec: hidden).path(in: CGRect(x: 0, y: 0, width: 720, height: 100)).isEmpty,
                "hidden capsule draws nothing")
        var morph = ShapeSpec.ears(.thisMac, ear: 28)
        morph.animatableData = card.animatableData
        t.check(morph.top == card.top && morph.topR == card.topR && morph.bodyW == card.bodyW,
                "animatableData carries top / topR")
        // Hit-testing the neck: ears-wide in the band, 420 below the flare.
        let g = StageGeometry.thisMac
        let neck = ShapeSpec.neck(g, ear: 28, content: 120)
        t.check(neck.contains(CGPoint(x: 360 + 110, y: 15), cx: 360), "neck: inside the ears' width in the band")
        t.check(!neck.contains(CGPoint(x: 360 + 115, y: 15), cx: 360), "neck: outside the ears' width in the band")
        t.check(neck.contains(CGPoint(x: 360 + 205, y: 80), cx: 360), "neck body: 420 wide")
        t.check(!neck.contains(CGPoint(x: 360, y: neck.height + 2), cx: 360), "below the neck is outside")

        // The nod curve (§4.3): 6 pt at 120 ms, ≤ 1 pt overshoot, settled by 420 ms; glint 0 → 0.6 → 0 in 600 ms.
        t.equal(Presenter.nodFrame(at: 0.12).dip, 6, "nod dip 6 pt at the bottom (120 ms)")
        var minimum: CGFloat = 6
        for step in 0...60 {
            minimum = min(minimum, Presenter.nodFrame(at: 0.12 + Double(step) * 0.01).dip)
        }
        t.check(minimum >= -1, "nod overshoot ≤ 1 pt", "\(minimum)")
        t.check(abs(Presenter.nodFrame(at: Presenter.nodTotal).dip) < 0.5, "nod settled at 420 ms")
        t.check(abs(Presenter.nodFrame(at: 0.3).glint - 0.6) < 0.001, "glint peaks at 60 % (300 ms)")
        t.equal(Presenter.nodFrame(at: 0.6).glint, 0, "glint gone at 600 ms")
        t.equal(Presenter.nodFrame(at: 0.12, reduceMotion: true).dip, 0, "Reduce Motion: no dip")
        t.check(Presenter.nodFrame(at: 0.12, reduceMotion: true).glint > 0, "Reduce Motion: glint only")
    }
}

final class ShellLayoutSuite: ClientSuite {
    override class var name: String { "shell.layout" }
    override class var order: Int { 320 }
    override class var summary: String { "StageLayout per presentation × 4 geometries; the neck rule for every unsolicited surface (P0-03)" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("shell.layout")
        guard let busy = ShellFixtures.busy(t, env) else { return }
        let store = Store(snapshot: busy)
        let presenter = Presenter(store: store, clock: ManualClock())
        let toast = ShellFixtures.transient(env, "transient-toast-batch")
        if let toast { presenter.keep(toast) }

        var unsolicited: [Presentation] = [.peek, .digest(id: "d")]
        for r in busy.requests { unsolicited.append(.alert(ids: [r.id], index: 0)) }
        if let toast { unsolicited.append(.toast(id: toast.id)) }
        unsolicited.append(.failure(id: "f"))
        for g in StageGeometry.references {
            presenter.capsuleMode = !g.hasNotch
            for E in Tokens.Geometry.earWidths {
                let ears: ShapeSpec = g.hasNotch ? .ears(g, ear: E) : StageLayout.capsuleSpec(geometry: g, store: store, presenter: presenter)
                var ok = true
                for mode in unsolicited {
                    for content: CGFloat in [0, 64, 180, 320] {
                        let spec = StageLayout.spec(for: mode, geometry: g, ear: E, content: content, store: store,
                                                    presenter: presenter)
                        if !spec.unsolicited || !NeckRule.holds(spec, ears: ears, band: g.bandHeight) { ok = false }
                    }
                }
                t.check(ok, "neck rule for every unsolicited presentation: \(g.screen.name), E \(Int(E))")
            }
            let panel = StageLayout.spec(for: .panel(lane: .all, selection: nil), geometry: g, ear: 28, content: 2000,
                                         store: store, presenter: presenter)
            t.check(panel.bottom <= (g.hasNotch ? g.panelMaxHeight : ShapeSpec.detachedTop(g) + g.panelMaxHeight) + 0.5,
                    "panel height capped: \(g.screen.name)")
            t.check(!panel.unsolicited, "the panel is user-opened: \(g.screen.name)")
        }

        // Capsule mode: the capsule rests 6 pt under the menu bar, cards 6 pt under it.
        let ext = StageGeometry.external
        presenter.capsuleMode = true
        let resting = StageLayout.spec(for: .capsule, geometry: ext, ear: 28, content: 0, store: store, presenter: presenter)
        t.check(resting.isDetached && resting.top == 31 && resting.height == 26, "capsule spec (§4.10)")
        let alert = StageLayout.spec(for: .alert(ids: [busy.requests[0].id], index: 0), geometry: ext, ear: 28, content: 120,
                                     store: store, presenter: presenter)
        t.check(alert.isDetached && alert.top == 63 && alert.bodyW == 420 && alert.r == 18, "alert → detached card (420, r 18)")
        let hits = StageLayout.hitSpecs(for: .card(.request(busy.requests[0].id)), geometry: ext, store: store, presenter: presenter)
        t.equal(hits.count, 2, "capsule mode hit-tests the card and the capsule")
        let empty = Store(snapshot: .empty)
        let emptyPresenter = Presenter(store: empty, clock: ManualClock())
        emptyPresenter.capsuleMode = true
        t.equal(StageLayout.spec(for: .capsule, geometry: ext, ear: 28, content: 0, store: empty, presenter: emptyPresenter).bodyW, Tokens.Pixel.capsuleWidth,
                "idle capsule retains the hero target")
        presenter.capsuleMode = false

        // Reported heights win over the fallbacks, per presentation.
        let g = StageGeometry.thisMac
        let mode = Presentation.alert(ids: [busy.requests[0].id], index: 0)
        presenter.reportContent(height: 200, for: mode)
        t.equal(StageLayout.spec(for: mode, geometry: g, ear: 28, content: 0, store: store, presenter: presenter).height,
                g.bandHeight + 12 + 200, "the view's reported height sizes the neck")
        t.equal(presenter.contentHeight(for: .peek), 0, "heights are kept per presentation")
        presenter.showNodFrame(NodState(dip: 3, glint: 0.2, tint: .amber, serial: 1))
        t.equal(StageLayout.spec(for: .nod, geometry: g, ear: 28, content: 0, store: store, presenter: presenter).height,
                30, "attention glint stays within the approved compact shell")
        t.equal(g.stripFrame, CGRect(x: 277, y: 29, width: 185, height: 1), "line reaches the right corner tangent")
        t.check(!store.signal.isEmpty, "the busy fixture has work in flight")
        if let plan = busy.requests.first(where: { $0.kind == .plan }) {
            t.equal(StageLayout.spec(for: .card(.request(plan.id)), geometry: g, ear: 28, content: 300, store: store,
                                     presenter: presenter).bodyW, 640, "plan card 640 wide")
        }
        t.equal(StageGeometry(screen: .synthetic(name: "small", width: 1200, height: 800, notch: CGSize(width: 160, height: 30),
                                                 menuBar: 31, scale: 2)).panelWidth, 552, "P = max(520, 0.46 × screen.w) below 1280")

        // Rims (§3.5).
        if let danger = busy.requests.first(where: { $0.approval?.isDangerous == true }),
           let question = busy.requests.first(where: { $0.kind == .question }) {
            t.equal(StageLayout.rim(for: .alert(ids: [danger.id], index: 0), store: store, increaseContrast: false),
                    Tokens.Rim.danger, "dangerous approval: coral rim")
            t.equal(StageLayout.rim(for: .card(.request(question.id)), store: store, increaseContrast: false),
                    Tokens.Rim.needsYou, "needs-you card: amber rim")
        }
        t.equal(StageLayout.rim(for: .panel(lane: .all, selection: nil), store: store, increaseContrast: true),
                Tokens.Rim.highContrast, "Increase Contrast: white 30 %")
        t.equal(StageLayout.rim(for: .ears, store: store, increaseContrast: false).a, 0, "ears: no rim")
        t.equal(StageLayout.hotZoneEar(for: .dormant), 0, "dormant hot zone has no ears")
        t.check(Tokens.Pixel.capsuleWidth >= 44 && Tokens.Pixel.capsuleWidth <= 240,
                "capsule width estimate within 44…240")
    }
}

final class ShellPresenterSuite: ClientSuite {
    override class var name: String { "shell.presenter" }
    override class var order: Int { 330 }
    override class var summary: String { "§4.16 state machine in virtual time: nod, timers, hover, queue, glints, peek, keys (P0-04, P0-08, P0-20)" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("shell.presenter")
        guard let busy = ShellFixtures.busy(t, env),
              let alert = ShellFixtures.transient(env, "transient-alert"),
              let failure = ShellFixtures.transient(env, "transient-failure"),
              let toast = ShellFixtures.transient(env, "transient-toast-single"),
              let digest = ShellFixtures.transient(env, "transient-digest") else {
            t.check(false, "transient fixtures load")
            return
        }
        let alertIds = ["req_q_judge", "req_send_slack"]
        // Empty facts; `.empty` carries the default showWork .always (idle Hero), `hoverOnly` the bare-notch D0.
        let idle = Snapshot.empty
        var hoverOnly = Snapshot.empty
        hoverOnly.state.settings.showWork = .hover

        func make(_ snapshot: Snapshot = busy) -> (Presenter, ManualClock, Store) {
            let clock = ManualClock()
            let store = Store(snapshot: snapshot)
            let p = Presenter(store: store, clock: clock)
            p.capsuleMode = false // mounted on a notch screen, as StageCoordinator does
            p.factsChanged()
            return (p, clock, store)
        }

        // Nod → alert → timeout (P0-04, P0-08).
        do {
            let (p, clock, _) = make()
            t.equal(p.mode, .ears, "facts → Ушки")
            p.handle(alert)
            t.equal(p.mode, .nod, "alert with nod → Кивок first")
            t.equal(p.nod.dip, 6, "the nod reaches peak intensity")
            t.equal(p.nod.tint, .amber, "amber glint for a request")
            clock.advance(0.12)
            t.equal(p.nod.dip, 0, "springs back after 120 ms")
            clock.advance(0.30)
            t.equal(p.mode, .alert(ids: alertIds, index: 0), "→ Сигнал at 420 ms")
            t.check(abs((p.deadline?.timeIntervalSince(clock.now) ?? 0) - 12) < 0.001, "approval in the batch → 12 s")
            clock.advance(11.9)
            t.equal(p.mode, .alert(ids: alertIds, index: 0), "still shown at 11.9 s")
            clock.advance(0.2)
            t.equal(p.mode, .ears, "folds into the ears (the request stays there)")
            t.equal(clock.pending, 0, "nothing ticks at rest")
        }
        // Hover pauses; leaving restarts with ≥ 3 s.
        do {
            let (p, clock, _) = make()
            p.handle(alert)
            clock.advance(0.42)
            clock.advance(2)
            p.pointer(inside: true)
            t.check(p.paused, "hover pauses the timer")
            clock.advance(60)
            t.equal(p.mode, .alert(ids: alertIds, index: 0), "a paused alert stays")
            p.pointer(inside: false)
            clock.advance(9.9)
            t.check(p.mode.isTransient, "resumes with the time left (10 s)")
            clock.advance(0.2)
            t.equal(p.mode, .ears, "then folds")
            p.handle(ShellFixtures.renamed(alert, "tr_alert_b"))
            clock.advance(0.42 + 11)
            p.pointer(inside: true)
            p.pointer(inside: false)
            clock.advance(2.9)
            t.check(p.mode.isTransient, "1 s left → at least 3 s after leaving")
            clock.advance(0.2)
            t.equal(p.mode, .ears, "folds after the 3 s minimum")
        }
        // Reduce Motion: glint only.
        do {
            let (p, clock, _) = make()
            p.reduceMotion = true
            p.handle(alert)
            t.check(p.nod.dip == 0 && p.nod.glint > 0, "Reduce Motion: no dip, the glint stays")
            clock.advance(0.42)
            t.equal(p.mode, .alert(ids: alertIds, index: 0), "Reduce Motion: alert at 420 ms")
            t.equal(p.animation, .easeOut(duration: Tokens.Motion.reducedCrossfade), "Reduce Motion: crossfade")
        }
        // Failure: coral nod, 8 s.
        do {
            let (p, clock, _) = make()
            p.handle(failure)
            t.equal(p.nod.tint, .coral, "a root failure nods coral")
            clock.advance(0.42)
            t.equal(p.mode, .failure(id: failure.id), "→ Сбой alert")
            clock.advance(8.01)
            t.equal(p.mode, .ears, "failure folds after 8 s")
        }
        // signal:false → a nod at most, no alert.
        do {
            let (p, clock, _) = make()
            let muted = Transient(id: "tr_muted", at: alert.at, kind: .alert(requestIds: alertIds, nod: true, signal: false, cue: nil))
            p.handle(muted)
            t.equal(p.mode, .nod, "signal off: the nod still shows")
            clock.advance(0.5)
            t.equal(p.mode, .ears, "signal off: no alert")
            p.handle(muted)
            p.handle(toast)
            clock.advance(0.5)
            t.equal(p.mode, .toast(id: toast.id), "an earlier nod cannot dismiss a toast")
            p.handle(digest)
            p.handle(ShellFixtures.renamed(toast, "tr_extra"))
            p.handle(alert)
            t.check(p.queue.count < Tokens.Timing.transientQueueMax, "preemption also respects the queue limit")
        }
        // Queue: a request pre-empts a toast; the toast is shown again in full; then the digest.
        do {
            let (p, clock, _) = make()
            p.handle(toast)
            t.equal(p.mode, .toast(id: toast.id), "toast → Итог (no nod)")
            p.handle(digest)
            t.equal(p.queue.count, 1, "digest waits")
            clock.advance(1)
            p.handle(alert)
            t.equal(p.mode, .nod, "a request pre-empts the toast")
            t.equal(p.queue.map(\.id), [toast.id, digest.id], "the toast waits again, first")
            clock.advance(0.42 + 12.01)
            t.equal(p.mode, .toast(id: toast.id), "then the toast again")
            clock.advance(6.01)
            t.equal(p.mode, .digest(id: digest.id), "then the digest")
            clock.advance(6.01)
            t.equal(p.mode, .ears, "then rest")
        }
        // Queue overflow folds into one digest (≤ 3 on stage + waiting).
        do {
            let (p, _, _) = make()
            for i in 1...5 { p.handle(ShellFixtures.renamed(toast, "tr_toast_\(i)")) }
            t.check((p.current == nil ? 0 : 1) + p.queue.count <= Tokens.Timing.transientQueueMax, "at most 3 transients held")
            if let fold = p.queue.last, fold.folded, case .digest(_, let counts, _)? = p.transient(fold.id)?.kind {
                t.equal(counts.done, 3, "the fold digest counts the skipped completions")
                t.check(fold.id.hasPrefix("fold:"), "fold digests are marked fold:")
            } else {
                t.check(false, "overflow folded into a digest")
            }
        }
        // An open panel is never interrupted: band glint + row highlights for 1.2 s.
        do {
            let (p, clock, _) = make()
            p.open(.panel(lane: .all, selection: nil), source: .click)
            t.check(p.armed && !p.keyHints, "a click arms without keycap hints")
            p.handle(alert)
            t.equal(p.mode, .panel(lane: .all, selection: nil), "the panel stays")
            t.equal(p.bandGlint?.tint, .amber, "the band glints amber")
            t.equal(p.highlights, Set(alertIds), "the new rows highlight")
            clock.advance(0.61)
            t.check(p.bandGlint == nil, "the glint ends")
            clock.advance(0.6)
            t.check(p.highlights.isEmpty, "highlights end after 1.2 s")
        }
        // Peek: dwell, cooldown after an action, exit grace, outside click; nothing to show → no peek.
        do {
            let (p, clock, _) = make()
            p.hoverDwell()
            t.equal(p.mode, .peek, "hover dwell → Взгляд")
            p.hoverLeft()
            t.equal(p.mode, .ears, "exit grace → back to the ears")
            p.noteAction()
            p.hoverDwell()
            t.equal(p.mode, .ears, "no peek within 1.5 s of an action")
            clock.advance(1.5)
            p.hoverDwell()
            t.equal(p.mode, .peek, "peek after the cooldown")
            p.outsideClick()
            t.equal(p.mode, .ears, "outside click closes the peek")
            let (q, _, _) = make(hoverOnly)
            q.hoverDwell()
            t.equal(q.mode, .dormant, "no data → no peek")
            q.clickEars()
            t.equal(q.mode, .panel(lane: .all, selection: nil), "click on the bare notch → Панель («Всё спокойно»)")
        }
        // Idle Hero (WP-3 live fix): connected notch, showWork .always, empty ears → stay in .ears, hover peeks.
        do {
            let working = Renderer.pixelScene(busy, [.working])
            let (p, clock, store) = make(working)
            t.equal(p.mode, .ears, "1 working → Ушки")
            store.replace(idle)
            p.factsChanged()
            t.check(p.showsIdleHero, "work ended, live, .always → idle Hero")
            t.equal(p.mode, .ears, "work ended → stays in Ушки with Hero (not Покой)")
            p.hoverDwell()
            t.equal(p.mode, .peek, "idle Hero: hover dwell → Взгляд without rows")
            p.factsChanged()
            t.equal(p.mode, .peek, "idle peek survives factsChanged")
            p.hoverLeft()
            t.equal(p.mode, .ears, "leaving → back to Ушки")
            p.noteAction()
            p.hoverDwell()
            t.equal(p.mode, .ears, "idle Hero keeps the 1.5 s cooldown")
            clock.advance(1.5)
            p.hoverDwell()
            t.equal(p.mode, .peek, "peek after the cooldown")
            p.outsideClick()
            t.equal(p.mode, .ears, "outside click → Ушки")
            p.setAway(true)
            t.check(!p.showsIdleHero && p.mode == .dormant, "away → Покой")
            p.setAway(false)
            p.factsChanged()
            t.equal(p.mode, .ears, "back from away → Hero again")
        }
        // Idle Hero exclusions: true Покой stays.
        do {
            let unapplied = Presenter(store: Store(), clock: ManualClock())
            unapplied.capsuleMode = false
            unapplied.factsChanged()
            t.check(!unapplied.showsIdleHero && unapplied.mode == .dormant, "startup without a snapshot → Покой")
            let unmounted = Presenter(store: Store(snapshot: idle), clock: ManualClock())
            unmounted.factsChanged()
            t.check(!unmounted.showsIdleHero && !unmounted.capsuleMode && unmounted.mode == .dormant,
                    "no geometry assigned → Покой, not Hero")
            unmounted.capsuleMode = false
            unmounted.factsChanged()
            t.check(unmounted.showsIdleHero && unmounted.mode == .ears, "notch attached → idle Hero")
            let (h, _, _) = make(hoverOnly)
            t.check(!h.showsIdleHero && h.mode == .dormant, "showWork .hover → Покой")
            var presenting = idle
            presenting.state.presenting = true
            let (s, _, _) = make(presenting)
            s.hoverDwell()
            t.check(!s.showsIdleHero && s.mode == .dormant, "presenting → Покой, no peek")
            let (c, _, _) = make(idle)
            c.capsuleMode = true
            c.factsChanged()
            t.check(c.showsIdleHero && c.mode == .capsule && c.capsuleVisible, "capsule mode: idle hero")
            let (x, _, xs) = make(idle)
            xs.conn = .stale(since: Date())
            x.factsChanged()
            t.check(!x.showsIdleHero && x.mode == .ears, "stale keeps its own Ушки, not Hero")
        }
        // ⌃⌥K and clicks (§5.1).
        do {
            let (p, clock, _) = make()
            p.handle(alert)
            clock.advance(0.42)
            p.hotkey()
            t.equal(p.mode, .card(.request("req_q_judge")), "⌃⌥K on an alert → that item's card")
            t.check(p.armed && p.keyHints && p.current == nil, "keyboard-armed with hints; the stage queue is cleared")
            p.hotkey()
            t.equal(p.mode, .ears, "⌃⌥K again closes")
            p.clickEars()
            t.equal(p.mode, .card(.request(busy.requests[0].id)), "click on the ears → the oldest request's card")
            t.check(!p.keyHints, "a click shows no keycap hints")
            p.peel()
            t.equal(p.mode, .ears, "Esc → ears; the request stays pending")
            var opened: [String] = []
            p.actions.openThread = { opened.append($0) }
            p.clickEars(command: true)
            t.equal(opened, [busy.requests[0].threadId], "⌘-click opens the top item in bb")
            p.handle(alert)
            clock.advance(0.42)
            p.outsideClick()
            t.equal(p.mode, .ears, "outside click folds an alert; the request stays")
        }
        // Panel ⇄ card, Esc peel, pinned.
        do {
            let (p, _, _) = make()
            p.open(.panel(lane: .working, selection: "thr_asana"), source: .click)
            p.open(.card(.request("req_q_judge")), source: .click)
            t.check(p.cardFromPanel, "card opened from the panel")
            p.peel()
            t.equal(p.mode, .panel(lane: .working, selection: "thr_asana"), "Esc on that card → back to the same panel")
            p.pinned = true
            p.outsideClick()
            t.equal(p.mode, .panel(lane: .working, selection: "thr_asana"), "pinned: an outside click keeps the panel")
            p.peel()
            t.equal(p.mode, .ears, "Esc still closes a pinned panel")
            t.check(p.pinned, "…and it stays pinned")
        }
        // After an answer (§4.8).
        do {
            let (p, _, _) = make()
            p.open(.oldestRequestOrPanel, source: .hotkey)
            p.answered("req_q_judge")
            t.equal(p.mode, .card(.request(busy.requests[1].id)), "answered → the next request")
            var single = busy
            single.requests = [busy.requests[0]]
            let (q, _, _) = make(single)
            q.open(.oldestRequestOrPanel, source: .hotkey)
            q.answered(busy.requests[0].id)
            t.equal(q.mode, .ears, "hotkey-opened, nothing else waits → collapse")
            q.open(.oldestRequestOrPanel, source: .click)
            q.answered(busy.requests[0].id)
            t.equal(q.mode, .panel(lane: .all, selection: nil), "click-opened → back to the panel")
        }
        // Away (§4.13): everything transient is dropped; nothing ticks.
        do {
            let (p, clock, _) = make()
            p.handle(alert)
            p.setAway(true)
            t.check(p.mode == .ears && p.current == nil && p.queue.isEmpty, "away: back to rest, nothing queued")
            t.equal(clock.pending, 0, "away: no timers")
            p.handle(toast)
            t.equal(p.mode, .ears, "away: transients are not shown (the plugin sends a digest later)")
            p.setAway(false)
            p.handle(digest)
            t.equal(p.mode, .digest(id: digest.id), "back: the digest shows")
        }
        // A request answered elsewhere leaves the alert.
        do {
            let (p, clock, store) = make()
            p.handle(alert)
            clock.advance(0.42)
            var next = busy
            next.requests.removeAll { $0.id == "req_q_judge" }
            store.replace(next)
            p.factsChanged()
            t.equal(p.mode, .alert(ids: ["req_send_slack"], index: 0), "a resolved request leaves the pager")
            next.requests.removeAll { $0.id == "req_send_slack" }
            store.replace(next)
            p.factsChanged()
            t.equal(p.mode, .ears, "all resolved → the alert folds")
        }
        // Keys (§5.3) after the views' responders.
        do {
            let (p, clock, store) = make()
            p.open(.panel(lane: .all, selection: nil), source: .hotkey)
            p.handle(.laneNext)
            t.equal(p.mode, .panel(lane: .needs, selection: nil), "Tab → Ждут")
            p.handle(.next)
            t.equal(p.mode, .panel(lane: .needs, selection: "req_q_judge"), "j selects the first row")
            p.handle(.open)
            t.equal(p.mode, .card(.request("req_q_judge")), "↩ opens the card")
            p.handle(.pageNext)
            t.equal(p.mode, .card(.request("req_send_slack")), "→ in a card: the next request")
            p.handle(.escape)
            t.equal(p.mode, .panel(lane: .needs, selection: "req_q_judge"), "Esc → the panel")
            p.handle(.lanePrev)
            t.equal(p.mode, .panel(lane: .all, selection: nil), "⇧Tab → Все")
            if let family = busy.families.first(where: { f in f.requestIds.contains { store.request($0) != nil } && f.lane == .working }) {
                p.select(family.id)
                p.handle(.open)
                t.equal(p.mode, .card(.request(family.requestIds.first { store.request($0) != nil } ?? "")),
                        "↩ on a family opens its hoisted child's card (P0-09)")
            }
            let recorder = DryRunTransport()
            let bus = IntentBus(store: store, transport: recorder)
            bus.now = { clock.now }
            var stopTask: Task<Void, Never>?
            p.actions.stop = { id, family in
                stopTask = Task { _ = await bus.stop(threadId: id, family: family) }
            }
            p.open(.card(.request("req_q_judge")), source: .hotkey)
            p.handle(.stop)
            await stopTask?.value
            t.check(recorder.sent.isEmpty && (store.flash?.key.hasPrefix("confirm.stop") ?? false), "⌘. once: «Остановить? Нажмите ⌘. ещё раз»")
            p.handle(.stop)
            await stopTask?.value
            t.equal(recorder.sent.count, 1, "⌘. twice within 2 s stops (P0-20)")
            p.handle(.stop)
            await stopTask?.value
            clock.advance(2.1)
            p.handle(.stop)
            await stopTask?.value
            t.equal(recorder.sent.count, 1, "presses 2 s apart do not stop")
            var seen: [KeyCommand] = []
            p.pushKeyResponder("card") { command in
                seen.append(command)
                return command == .yes
            }
            p.handle(.yes)
            t.equal(seen, [.yes], "a view's responder gets the key first")
            p.removeKeyResponder("card")
            var opened: [String] = []
            p.actions.openThread = { opened.append($0) }
            p.handle(.openInBb)
            t.equal(opened, [busy.requests[0].threadId], "o opens the card's thread in bb")
            t.equal(p.mode, .ears, "…and the card collapses (not pinned)")
            p.handle(.escape)
            clock.advance(0.01)
            p.handle(.escape)
            t.check(p.fastKeyRepeat, "keys faster than 8 Hz: no selection animation")
            clock.advance(1)
            p.handle(.escape)
            t.check(!p.fastKeyRepeat, "slow keys animate again")
        }
        // §4.16 animation table.
        do {
            let M = Tokens.Motion.self
            t.equal(Presenter.animation(from: .dormant, to: .ears, reduceMotion: false), M.dormantToEars.animation, "Покой → Ушки")
            t.equal(Presenter.animation(from: .ears, to: .dormant, reduceMotion: false), M.earsToDormant.animation, "Ушки → Покой")
            t.equal(Presenter.animation(from: .nod, to: .alert(ids: ["a"], index: 0), reduceMotion: false), M.earsToNeck.animation, "→ Сигнал")
            t.equal(Presenter.animation(from: .alert(ids: ["a"], index: 0), to: .ears, reduceMotion: false), M.neckToEars.animation, "Сигнал → Ушки")
            t.equal(Presenter.animation(from: .ears, to: .peek, reduceMotion: false), M.earsToPeek.animation, "→ Взгляд")
            t.equal(Presenter.animation(from: .peek, to: .panel(lane: .all, selection: nil), reduceMotion: false), M.toPanel.animation, "→ Панель")
            t.equal(Presenter.animation(from: .panel(lane: .all, selection: nil), to: .card(.result("x")), reduceMotion: false),
                    M.panelCard.animation, "Панель ↔ Карточка")
            t.equal(Presenter.animation(from: .card(.result("x")), to: .ears, reduceMotion: false), M.panelToEars.animation, "Панель → Ушки")
        }
        // Capsule mode rests in .capsule and draws nothing without a fact.
        do {
            let (p, _, _) = make()
            p.capsuleMode = true
            p.factsChanged()
            t.equal(p.mode, .capsule, "no notch → capsule")
            t.check(p.capsuleVisible, "a fact shows the capsule")
            let (q, _, _) = make(.empty)
            q.capsuleMode = true
            q.factsChanged()
            t.check(q.mode == .capsule && q.capsuleVisible, "idle capsule keeps the hero available")
        }
    }
}

final class ShellMouseSuite: ClientSuite {
    override class var name: String { "shell.mouse" }
    override class var order: Int { 340 }
    override class var summary: String { "dwell 150 ms, velocity gate 1000 pt/s, exit grace 350 ms, outside click (§4.6, P0-11)" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("shell.mouse")
        let clock = ManualClock()
        let m = MouseRouter(clock: clock)
        var events: [String] = []
        m.hotZone = CGRect(x: 100, y: 800, width: 222, height: 30)
        m.onInside = { events.append($0 ? "in" : "out") }
        m.onDwell = { events.append("dwell") }
        m.onLeft = { events.append("left") }
        m.onShapeInside = { events.append("shape:\($0)") }
        m.onOutsideClick = { events.append("outside") }

        // A pointer passing through fast never peeks.
        m.pointer(at: CGPoint(x: 40, y: 810))
        clock.advance(0.02)
        m.pointer(at: CGPoint(x: 140, y: 810)) // 5000 pt/s
        clock.advance(0.02)
        m.pointer(at: CGPoint(x: 360, y: 810)) // out the other side
        clock.advance(0.5)
        t.equal(events, ["in", "out", "left"], "a fast pass: in, out, grace, no dwell")
        events.removeAll()

        // Slow entry, rest: one dwell after 150 ms.
        clock.advance(1)
        m.pointer(at: CGPoint(x: 300, y: 810))
        clock.advance(0.02)
        m.pointer(at: CGPoint(x: 299, y: 811)) // ~70 pt/s
        clock.advance(0.12)
        t.equal(events, ["in"], "no dwell before 150 ms")
        clock.advance(0.04)
        t.equal(events, ["in", "dwell"], "dwell after 150 ms of slow hover")
        m.pointer(at: CGPoint(x: 298, y: 811))
        clock.advance(0.5)
        t.equal(events.filter { $0 == "dwell" }.count, 1, "one dwell per visit")
        events.removeAll()

        // Leaving: out at once, left after 350 ms; coming back inside the grace cancels it.
        m.pointer(at: CGPoint(x: 600, y: 810))
        t.equal(events, ["out"], "leaving reports at once (timers resume)")
        clock.advance(0.2)
        m.pointer(at: CGPoint(x: 300, y: 810))
        clock.advance(0.5)
        t.check(!events.contains("left"), "back within 350 ms: no exit")
        events.removeAll()
        m.pointer(at: CGPoint(x: 600, y: 810))
        clock.advance(0.34)
        t.check(!events.contains("left"), "exit waits for the grace")
        clock.advance(0.02)
        t.equal(events, ["out", "left"], "exit after 350 ms")
        events.removeAll()

        // A fast entry that stops inside still peeks 150 ms after the last fast sample.
        clock.advance(1)
        m.pointer(at: CGPoint(x: 0, y: 815))
        clock.advance(0.01)
        m.pointer(at: CGPoint(x: 200, y: 815))
        clock.advance(0.16)
        t.equal(events, ["in", "dwell"], "a fast entry that stops dwells from where it stopped")
        events.removeAll()

        // The visible shape: click-through flips on transitions; outside clicks are reported.
        m.shapeContains = { $0.y > 600 && $0.y < 800 && $0.x > 100 && $0.x < 520 }
        m.pointer(at: CGPoint(x: 300, y: 700))
        t.equal(events, ["shape:true"], "entering the shape takes the mouse (still inside: no duplicate)")
        m.pointer(at: CGPoint(x: 300, y: 500))
        t.equal(Array(events.suffix(2)), ["shape:false", "out"], "leaving the shape passes clicks through")
        events.removeAll()
        m.globalMouseDown(at: CGPoint(x: 300, y: 700))
        t.check(events.isEmpty, "a click inside the shape is not outside")
        m.globalMouseDown(at: CGPoint(x: 900, y: 300))
        t.equal(events, ["outside"], "a click elsewhere is an outside click")
        clock.advance(1)
        t.check(m.isIdle, "idle after the grace: no timers")
        t.check(!m.monitorsInstalled, "no monitors unless D3–D9 asked for them")
        m.reset()
        t.check(!m.inside && !m.insideShape && m.isIdle, "reset (lock) forgets the pointer")
        let g = StageGeometry.thisMac
        m.hotZone = g.hotZone(ear: Tokens.Pixel.ear)
        m.shapeContains = { _ in false }
        for y in [CGFloat(0), 29.5, 30] {
            events.removeAll()
            m.pointer(at: g.globalPoint(CGPoint(x: g.stageCx, y: y)))
            clock.advance(0.2)
            t.equal(events, y < 30 ? ["in", "dwell"] : [], "menu owns the top edge, workspace owns y=30 (y=\(y))")
            m.reset()
        }
    }
}

final class ShellRenderSuite: ClientSuite {
    override class var name: String { "shell.render" }
    override class var order: Int { 350 }
    override class var summary: String { "--render covers every presentation × 4 geometries; dormant = hardware; ears / neck widths measured on the PNG (P0-01…03)" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("shell.render")
        guard let busy = ShellFixtures.busy(t, env) else { return }
        let transients = Renderer.loadTransients(near: env.fixturesDir.appendingPathComponent("snapshot-busy.json"))
        let notchSlugs = Renderer.variants(snapshot: busy, transients: transients, geometry: .thisMac).map(\.slug)
        let capsuleSlugs = Renderer.variants(snapshot: busy, transients: transients, geometry: .external).map(\.slug)
        func has(_ slugs: [String], _ prefix: String) -> Int { slugs.filter { $0 == prefix || $0.hasPrefix("\(prefix)-") }.count }
        for required in ["dormant", "ears", "nod", "failure", "toast", "toast-batch", "digest", "peek", "panel", "quiet",
                         "presenting", "offline"] {
            t.check(has(notchSlugs, required) > 0, "render covers \(required)")
        }
        t.check(has(notchSlugs, "pixel") >= 14, "pixel states, edges, accessibility and jump frames")
        t.check(has(notchSlugs, "nod") >= 6, "nod frames")
        t.check(has(notchSlugs, "alert") >= busy.requests.count + 2, "an alert per request + the pager")
        t.check(has(notchSlugs, "card") >= busy.requests.count + 2, "a card per request + result + failure")
        t.check(has(capsuleSlugs, "capsule") > 0 && has(capsuleSlugs, "nod") == 0, "capsule geometry: capsule, no nod")

        // P0-01: dormant draws nothing — identical to the bare menu bar and hardware notch.
        for g in [StageGeometry.thisMac, .mbp14] {
            guard let dormant = Renderer.variants(snapshot: busy, transients: transients, geometry: g).first(where: { $0.slug == "dormant" }),
                  let image = Renderer.render(snapshot: busy, geometry: g, variant: dormant, caption: "x"),
                  let backdrop = Renderer.renderBackdrop(geometry: g, stageHeight: g.notch.height, caption: "x") else {
                t.check(false, "dormant renders")
                continue
            }
            t.check(samePixels(image, backdrop), "dormant = hardware notch, pixel for pixel: \(g.screen.name)")
        }
        // P0-02 / P0-03 on the PNG: ears are N.w + 2E; unsolicited surfaces stay within the ears in the band.
        for g in [StageGeometry.thisMac, .mbp14, .mbp16] {
            let variants = Renderer.variants(snapshot: busy, transients: transients, geometry: g)
            // Compare the actual first rows of the workspace, including the attention animation.
            let below = CGRect(x: 0, y: g.menuBar * 2, width: 1920, height: 20)
            // Match precision across the two renders. Otherwise P3 strips promote only the foreground
            // scene to 16 bits and the same wallpaper gradient rounds differently below the menu bar.
            let background = Renderer.renderBackdrop(geometry: g, stageHeight: g.menuBar, caption: "x",
                                                     colorMode: .extendedLinear)?.cropping(to: below)
            for slug in ["pixel-idle", "pixel-one", "pixel-jump", "pixel-land", "pixel-many", "nod-failure-120ms"] {
                guard let v = variants.first(where: { $0.slug == slug }), let background,
                      let image = Renderer.render(snapshot: busy, geometry: g, variant: v, caption: "x", colorMode: .extendedLinear),
                      let rows = image.cropping(to: below) else {
                    t.check(false, "\(slug) renders the workspace boundary")
                    continue
                }
                t.check(samePixels(rows, background), "\(g.screen.name) \(slug): nothing below the menu bar")
            }
            for (slug, E) in [("pixel-two", CGFloat(28)), ("pixel-many", CGFloat(28))] {
                guard let v = variants.first(where: { $0.slug == slug }),
                      let image = Renderer.render(snapshot: busy, geometry: g, variant: v, caption: "x"),
                      let width = Renderer.blackExtent(image, geometry: g, y: g.notch.height / 2) else {
                    t.check(false, "\(slug) renders")
                    continue
                }
                t.check(abs(width - (g.notch.width + 2 * E)) <= 1, "\(g.screen.name) \(slug): ears = N.w + 2E on the PNG",
                        "\(width) vs \(g.notch.width + 2 * E)")
            }
            for v in variants where v.mode.isUnsolicited && (v.slug.hasPrefix("alert-") || ["toast", "digest", "peek", "failure"].contains(v.slug)) {
                guard let image = Renderer.render(snapshot: busy, geometry: g, variant: v, caption: "x") else {
                    t.check(false, "\(v.slug) renders")
                    continue
                }
                var widest: CGFloat = 0
                var y = Tokens.Geometry.neck.s + 1
                while y < g.bandHeight {
                    widest = max(widest, Renderer.blackExtent(image, geometry: g, y: y) ?? 0)
                    y += 1
                }
                let ears = g.notch.width + 2 * Tokens.Pixel.ear
                t.check(widest <= ears + 1, "\(g.screen.name) \(v.slug): ≤ ears width in the menu-bar band (P0-03)",
                        "\(widest) vs \(ears)")
            }
        }
    }

    static func samePixels(_ a: CGImage, _ b: CGImage) -> Bool {
        guard a.width == b.width, a.height == b.height else { return false }
        let ra = NSBitmapImageRep(cgImage: a), rb = NSBitmapImageRep(cgImage: b)
        guard let da = ra.representation(using: .png, properties: [:]),
              let db = rb.representation(using: .png, properties: [:]) else { return false }
        if da == db { return true }
        // PNG bytes may differ in metadata; compare samples.
        for y in stride(from: 0, to: a.height, by: 1) {
            for x in stride(from: 0, to: a.width, by: 1) {
                guard let ca = ra.colorAt(x: x, y: y), let cb = rb.colorAt(x: x, y: y) else { return false }
                if abs(ca.redComponent - cb.redComponent) > 0.004 || abs(ca.greenComponent - cb.greenComponent) > 0.004
                    || abs(ca.blueComponent - cb.blueComponent) > 0.004 { return false }
            }
        }
        return true
    }
}
