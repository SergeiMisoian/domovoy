import AppKit
import SwiftUI

final class CharacterSuite: SelfTestSuite {
    override class var name: String { "character" }
    override class var order: Int { 426 }
    override class var summary: String { "Persistent character menu, Venom cues, tongue and island geometry" }

    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async {
        guard let busy = SelfTest.load(Snapshot.self, env.fixturesDir, "snapshot-busy") else {
            t.check(false, "character fixture")
            return
        }
        choice(t, busy)
        reconnect(t, busy)
        poses(t, busy)
        motion(t)
        pixels(t, busy)
    }

    private static func choice(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("character.choice")
        let suite = "domovoy.test." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { t.check(false, "test preferences"); return }
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = Store(characterDefaults: defaults)
        store.replace(busy)
        let signal = store.signal, label = store.earsAccessibilityLabel
        t.equal(store.character, .mario, "preserve the original appearance on first launch")
        let strings = Strings()
        let menu = ShellMenu(store: store, strings: strings, actions: .init())
        func submenu() -> NSMenu? { menu.build().item(withTitle: "Персонаж")?.submenu }
        guard let choices = submenu(), choices.items.map(\.title) == ["Марио", "Веном"] else {
            t.check(false, "Russian character picker")
            return
        }
        t.equal(choices.items.map(\.state), [.on, .off], "one current choice")
        choices.performActionForItem(at: 1)
        t.equal(store.character, .venom, "menu changes active character")
        store.replace(busy)
        t.equal(store.signal, signal, "does not touch thread slots")
        t.equal(store.earsAccessibilityLabel, label, "VoiceOver retains the same numbers")
        t.equal(submenu()?.items.map(\.state), [.off, .on], "checkmark follows active character")
        t.equal(Store(characterDefaults: defaults).character, .venom, "choice survives relaunch")
        let english = ShellMenu(store: store, strings: Strings(lang: .en), actions: .init())
        let en = english.build().item(withTitle: "Character")?.submenu
        t.equal(en?.items.map(\.title), ["Mario", "Venom"], "English picker")
        en?.performActionForItem(at: 0)
        t.equal(Store(characterDefaults: defaults).character, .mario, "switching back persists")
        defaults.set("future", forKey: IslandCharacter.defaultsKey)
        t.equal(Store(characterDefaults: defaults).character, .mario, "unknown skin falls back safely")
    }

    private static func reconnect(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("character.resume")
        let clock = ManualClock(start: busy.now.date!)
        for status: ThreadStrip.Status in [.working, .request, .failed] {
            let store = Store()
            let presenter = Presenter(store: store, clock: clock)
            store.character = .venom
            store.onFactsChanged = { [weak presenter] in presenter?.factsChanged() }
            let s = Renderer.pixelScene(busy, [status])
            store.serverHello(rev: s.rev)
            store.replace(s)
            let cycle = presenter.venomCycle
            t.check(presenter.venomEntry == nil && cycle == clock.now, "baseline skips entrance only")
            clock.advance(0.2)
            store.replace(s)
            t.check(presenter.venomEntry == nil && presenter.venomCycle == cycle, "identical patch keeps phase")
            let schedule = VenomSchedule(status: status, start: nil, result: nil, swallow: nil, cycle: cycle)
            let ticks = Array(schedule.entries(from: clock.now, mode: .normal).prefix(2))
            if status == .working {
                t.check(ticks.count == 2 && VenomFrame(status: status, cycle: 0.9).wave(0) == 0.45, "working baseline waves")
                var capsule = schedule
                capsule.showsSign = false
                t.equal(Array(capsule.entries(from: clock.now, mode: .normal).prefix(2)).count, 1, "no hidden fangs ticking")
            } else {
                let period = status == .request ? 4.0 : 7.0
                t.equal(ticks.last, cycle?.addingTimeInterval(period), "wake for the first reminder")
                let frame = VenomFrame(status: status, cycle: period + 0.14)
                t.check(frame.pose.flick == 0 && (frame.sway > 0 || frame.pulse > 0), "remind without replay")
            }
        }
    }

    private static func poses(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("character.cues")
        let store = Store(), clock = ManualClock(start: busy.now.date!)
        let presenter = Presenter(store: store, clock: clock)
        store.character = .venom
        store.onFactsChanged = { [weak presenter] in presenter?.factsChanged() }
        store.replace(Renderer.pixelScene(busy, [.working]))
        store.replace(Renderer.pixelScene(busy, [.failed, .request, .done, .working]))
        let start = presenter.venomEntry
        t.equal(store.signal.primaryStatus, .request, "question wins mixed state")
        t.equal(presenter.heroJump, .rest, "no pixel hop in the second skin")
        clock.advance(0.4)
        store.replace(Renderer.pixelScene(busy, [.failed, .request, .done]))
        t.check(start != nil && presenter.venomEntry == start, "same sign keeps its phase")
        store.replace(Renderer.pixelScene(busy, [.failed, .working, .done]))
        t.equal(store.signal.primaryStatus, .failed, "failure remains after the question")
        store.replace(Renderer.pixelScene(busy, [.working, .working, .done]))
        t.check(store.signal.primaryStatus == .done && presenter.resultStart == nil, "no replay of a masked completion")
        store.replace(Renderer.pixelScene(busy, [.done]))
        t.equal(presenter.resultStart, clock.now, "new unmasked result earns a lick")
        clock.advance(0.7)
        t.check(presenter.resultStart != nil, "celebration outlasts the pixel hop")
        clock.advance(0.5)
        t.check(presenter.resultStart == nil, "finite celebration ends")
        presenter.showVenomGesture(.swallowing(clock.now))
        clock.advance(0.35)
        t.equal(presenter.venomGesture, .idle, "swallow ends")
        presenter.reduceMotion = true
        store.replace(Renderer.pixelScene(busy, [.failed]))
        t.check(!presenter.motionAllowed && presenter.venomEntry == nil, "reduce motion suppresses entrance")
        let mutedCycle = presenter.venomCycle
        presenter.reduceMotion = false
        clock.advance(0.7)
        store.replace(Renderer.pixelScene(busy, [.failed]))
        t.check(presenter.motionAllowed && mutedCycle != nil && presenter.venomCycle == mutedCycle &&
                presenter.venomEntry == nil, "resume reminders without a new failure cue")
        let work = VenomFrame(status: .working, elapsed: 0.9)
        t.check(work.wave(0) == 0.45 && work.wave(1) > 0.45, "silver wave never goes below the contrast floor")
        t.equal(VenomFrame(status: .working).wave(0), 1, "static fangs")
        t.check(VenomFrame(status: .request, elapsed: 0.32).pose.flick > 0.9, "early tongue flick")
        t.check(VenomFrame(status: .request, elapsed: 4.15).sway > 0, "four second reminder")
        t.check(VenomFrame(status: .failed, elapsed: 7.14).pulse > 0.99, "seven second reminder")
        let lick = VenomFrame(status: .done, elapsed: 0.4, result: 0.4)
        t.check(lick.pose.lick > 0 && lick.glint != nil && lick.checkProgress == 0, "lick and glint before check")
        t.equal(VenomFrame(status: .done, elapsed: 0.9, result: 0.9).checkProgress, 1, "completed check")
        t.equal(VenomFrame(status: .done, elapsed: 5, result: 0.3).checkProgress, 1, "visible check persists on another result")
        t.equal(VenomFrame(status: nil, stale: true).pose.dim, 0.4, "stale eyes at forty percent")
        let done = VenomSchedule(status: .done, start: clock.now, result: clock.now, swallow: nil)
        let end = done.entries(from: clock.now.addingTimeInterval(2), mode: .normal)
        t.equal(Array(end.prefix(2)).count, 1, "no ticking after completion")
        let question = VenomSchedule(status: .request, start: clock.now, result: nil, swallow: nil)
        let dates = Array(question.entries(from: clock.now.addingTimeInterval(2), mode: .normal).prefix(2))
        t.equal(dates.last, clock.now.addingTimeInterval(4), "idle gap before the reminder")
    }

    private static func motion(_ t: SelfTest.Run) {
        t.begin("character.tongue")
        let m = HandDrag.origin(in: .thisMac, character: .venom)
        t.check(m.x == 579 && abs(878 - m.y - 22.2) < 0.001, "tongue emerges from the mouth")
        let external = StageGeometry.external
        let e = HandDrag.origin(in: external, character: .venom)
        let y = external.screen.frame.maxY - external.menuBar - Tokens.Geometry.capsuleGap
        t.check(e.x == external.cx && abs(y - e.y - 17.76) < 0.001, "capsule mouth")
        for g in StageGeometry.references {
            let point = HandDrag.origin(in: g, character: .venom)
            t.check(HandDrag.canStart(at: point, in: g), "mouth in the existing hit zone")
        }
        let p = CGPoint(x: 368, y: 543)
        let screen = StageGeometry.thisMac.screen
        let window = HandWindow(pid: 1, number: 2, frame: screen.visibleFrame, app: "Sample")
        let control = CGRect(x: 340, y: 510, width: 160, height: 56)
        var aim = HandAim(point: p, window: window, screen: screen, now: 0, elementDwell: Tokens.Venom.elementDwell)
        let sample = aim
        aim.accept(HandHit(bounds: control), from: sample)
        aim.move(to: CGPoint(x: 401, y: 535), now: 0.06)
        t.check(aim.preview(at: 0.084) == nil && aim.preview(at: 0.085) == control, "dwell follows element identity")
        t.equal(aim.resolved(at: p, hit: HandHit(bounds: control))?.bounds, control, "early release keeps exact crop")
        let box = HandOverlayGeometry.outline(CGRect(x: 340, y: 510, width: 160, height: 56), precise: true)
        for hz: CGFloat in [60, 120] {
            var tongue = VenomTongue(mouth: m, faceScale: 1, contrast: false)
            tongue.aim(at: p, outline: box, anchor: nil, blocked: false, settledOnElement: true, now: 0)
            var stroke = tongue.frame(dt: 1 / hz, reduced: false)
            t.check(stroke.points.first == m && stroke.points.last != p && stroke.ring != nil, "extension from mouth")
            for _ in 0..<Int(2 * hz) { stroke = tongue.frame(dt: 1 / hz, reduced: false) }
            t.check(tongue.settled && stroke.points.last == p && stroke.ring == nil, "settles exactly at target")
            t.equal(stroke.gaze, CGVector(dx: p.x - m.x, dy: p.y - m.y), "teeth and eyes follow the same tip")
            t.check(stroke.stuck && stroke.width(0.95, length: 300) > stroke.width(0.85, length: 300), "tip spreads")
            let q = CGPoint(x: -641.5, y: 178)
            tongue.aim(at: q, outline: box, anchor: p, blocked: false, settledOnElement: false, now: 2)
            let move = tongue.frame(dt: 0, reduced: false)
            t.check(move.points.last == q && move.anchor == p && !move.stuck, "Shift tracks across screens without a lag")
            var cancel = tongue.retract(captured: false, reduced: false)
            var success = tongue.retract(captured: true, reduced: false)
            t.check(cancel.duration < 0.17 && success.duration >= 0.22, "cancel is shorter")
            cancel.elapsed = cancel.duration * 0.5
            let abort = tongue.frame(dt: 1 / hz, reduced: false, returning: cancel)
            t.check(abort.chip == nil && abort.flash == nil && abort.anchor == nil, "no reward on cancellation")
            success.elapsed = success.duration * 0.2
            let caught = tongue.frame(dt: 1 / hz, reduced: false, returning: success)
            t.check(caught.points.last == q && caught.chip != nil && caught.flash != nil, "tug, chip and flash")
            var still = VenomTongue(mouth: m, faceScale: 1, contrast: true)
            still.aim(at: p, outline: box, anchor: nil, blocked: true, settledOnElement: false, now: 1)
            let first = still.frame(dt: 0.01, reduced: true)
            t.equal(first.gaze, .zero, "reduced motion keeps face and teeth aligned")
            for _ in 0..<30 { stroke = still.frame(dt: 1 / hz, reduced: true) }
            t.check(first.points == stroke.points && stroke.points.last == p && still.settled && stroke.blocked,
                    "reduced motion reaches pointer immediately and stays still")
            var frame = HandOverlayFrame()
            frame.tongue = stroke
            frame.outline = box
            t.check(frame.thread == nil && frame.glove == nil && frame.bounds.contains(p), "no glove on tongue frame")
            let crop = CGRect(x: 305, y: 498, width: 310, height: 380)
            t.check(HandOverlayRender.image(frame, area: crop, scale: hz / 60) != nil, "render actual overlay layers")
        }
    }

    private static func pixels(_ t: SelfTest.Run, _ busy: Snapshot) {
        t.begin("character.pixels")
        let states: [[ThreadStrip.Status]] = [[], [.working], [.request], [.failed], [.done],
                                               [.working, .request, .failed, .done], []]
        for g in [StageGeometry.thisMac, .external] {
            for scale: CGFloat in [1, 2] {
                for (i, state) in states.enumerated() {
                    let variant = Renderer.Variant(slug: "character", mode: g.hasNotch ? .ears : .capsule,
                                                   offline: i == 6, accessibility: StageAccessibility(reduceMotion: true))
                    let sample = Renderer.pixelScene(busy, state)
                    guard let image = Renderer.render(snapshot: sample, geometry: g, variant: variant, caption: "",
                                                      scale: scale, character: .venom) else {
                        t.check(false, "render character")
                        continue
                    }
                    let pixels = NSBitmapImageRep(cgImage: image)
                    let unit = Int(scale), cx = image.width / 2
                    let y = Int(g.hasNotch ? 0 : g.menuBar + Tokens.Geometry.capsuleGap) * unit
                    func lights(_ x: Int, _ threshold: CGFloat) -> Int {
                        var count = 0
                        for row in (y + 3 * unit)..<(y + 19 * unit) {
                            for col in (x - 10 * unit)..<(x + 10 * unit) {
                                if let color = pixels.colorAt(x: col, y: row),
                                   max(color.redComponent, color.blueComponent, color.greenComponent) > threshold { count += 1 }
                            }
                        }
                        return count
                    }
                    t.check(lights(cx - (g.hasNotch ? 97 * unit : 0), 0.15) > 0, "visible eyes in every state")
                    if g.hasNotch {
                        let sign = lights(cx + 97 * unit, 0.6)
                        t.equal(sign > 0, !state.isEmpty, "only live signals have a right badge")
                        if state.count == 1 {
                            let count = (-83 * unit..<102 * unit).filter { index in
                                guard let c = pixels.colorAt(x: cx + index, y: 29 * unit) else { return false }
                                return max(c.redComponent, c.greenComponent, c.blueComponent) > 0.7
                            }.count
                            t.equal(count, 185 * unit, "line fills exactly its original span")
                        }
                    }
                }
            }
        }
    }
}
