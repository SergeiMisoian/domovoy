import SwiftUI

/// One sample drives both pads and the line. Entrances may be suppressed independently of reminders.
struct VenomFrame {
    typealias V = Tokens.Venom
    var status: ThreadStrip.Status?
    var stale = false
    var previous: ThreadStrip.Status?
    var elapsed: CGFloat?
    var cycle: CGFloat?
    var result: CGFloat?
    var gesture: VenomGesture = .idle
    var now = Date()
    var animate = true

    func wave(_ index: Int) -> CGFloat {
        Tokens.Pixel.wave(index, at: (cycle ?? elapsed).map { Double($0) }, minimum: V.workFloor)
    }

    private func reminder(_ period: CGFloat, _ duration: CGFloat) -> CGFloat {
        guard let elapsed = cycle ?? elapsed, elapsed >= period else { return 0 }
        let t = elapsed.truncatingRemainder(dividingBy: period)
        return t < duration ? t / duration : 0
    }

    var sway: CGFloat {
        if let elapsed, elapsed > V.questionGrow, elapsed < V.questionSettle {
            let t = elapsed - V.questionGrow
            return 0.3 * sin(4 * .pi * t) * exp(-4 * t)
        }
        let r = reminder(V.questionPeriod, V.questionReminder)
        return 0.2 * sin(2 * .pi * r) * (1 - r)
    }

    var pulse: CGFloat { sin(.pi * reminder(V.failurePeriod, V.failureReminder)) }

    var checkTime: CGFloat {
        guard let elapsed else { return 1 }
        // A second result can arrive under a visible check. Don't erase it to draw it again.
        let delay = result.map { abs($0 - elapsed) < 0.01 } == true ? V.checkDelay : 0
        return elapsed - delay
    }
    var checkProgress: CGFloat { min(1, max(0, checkTime / Tokens.Pixel.checkDraw)) }
    var glint: CGFloat? {
        guard status == .done, let result, gesture == .idle else { return nil }
        let q = (result - V.glintStart) / V.glintDuration
        return q > 0 && q < 1 ? VenomArt.smooth(q) : nil
    }

    private func base(_ kind: ThreadStrip.Status?) -> VenomPose {
        switch kind {
        case .working: return VenomPose(left: 0.92, right: 0.92, lookX: 0.35)
        case .request: return VenomPose(left: 0.78, right: 1.1, raise: 1, grin: 0.72, tilt: -0.09, lookX: 0.5)
        case .failed: return VenomPose(left: 0.74, right: 0.74, anger: 1, jaw: 0.5, dy: -0.3)
        case .done: return VenomPose(left: 0.78, right: 0.78, happy: 0.8, jaw: 0.08, grin: 1.12, tip: 1)
        case nil: return VenomPose(left: 0.2, right: 0.2, grin: 0, gloss: 0.55)
        }
    }

    var pose: VenomPose {
        if stale { return VenomPose(left: 0.2, right: 0.2, grin: 0, gloss: 0.4, dim: 0.4) }
        var p = base(status)
        switch gesture {
        case .aiming(let delta): return .aiming(delta)
        case .pressed: return VenomPose(left: 1.12, right: 1.12, jaw: 0.34)
        case .swallowing(let date) where animate:
            let t = now.timeIntervalSince(date) / V.swallow
            let squeeze = 1 - 0.55 * VenomArt.bump(t, 0.15, 0.4, 1)
            p.left *= squeeze
            p.right *= squeeze
            p.dy += 0.9 * VenomArt.bump(t, 0.18, 0.4, 0.95)
            return p
        default: break
        }
        guard animate else { return p }
        if let elapsed, elapsed < V.blendDuration {
            let prior = base(previous)
            let weight = exp(-elapsed / V.blendRate)
            for key in [\VenomPose.left, \.right, \.raise, \.anger, \.happy, \.jaw, \.grin, \.tilt,
                        \.dx, \.dy, \.lookX, \.lookY, \.tip, \.gloss] {
                p[keyPath: key] += (prior[keyPath: key] - p[keyPath: key]) * weight
            }
        }
        switch status {
        case .request:
            let q = (elapsed ?? 1) / V.questionCue
            let brow = VenomArt.bump(reminder(V.questionPeriod, V.questionReminder), 0, 0.3, 1)
            p.left += 0.3 * VenomArt.bump(q, 0, 0.16, 0.7)
            p.right += 0.28 * VenomArt.bump(q, 0, 0.16, 0.8) + 0.22 * brow
            p.tilt -= 0.04 * brow
            p.dx += VenomArt.bump(q, 0, 0.2, 0.85)
            p.jaw += 0.32 * VenomArt.bump(q, 0.12, 0.3, 0.8, hold: 0.6)
            p.flick = VenomArt.bump(q, 0.2, 0.42, 0.78)
        case .failed:
            let q = (elapsed ?? 1) / V.failureCue
            p.dy -= 1.2 * VenomArt.bump(q, 0, 0.14, 0.7)
            p.jaw += 0.4 * VenomArt.bump(q, 0, 0.22, 1) + 0.18 * pulse
            if q < 1 { p.dx += sin(q * 6 * .pi) * (1 - q) * 0.9 }
        case .done:
            if let result {
                let q = result / V.celebration
                p.jaw += 0.5 * VenomArt.bump(q, 0, 0.1, 0.56, hold: 0.44)
                p.lick = min(1, max(0, (q - 0.07) / 0.44))
                p.tip *= VenomArt.smooth(q, 0.5, 0.62)
                p.dy += 0.5 * VenomArt.bump(q, 0.5, 0.62, 0.9)
            }
        default: break
        }
        return p
    }
}

/// Sleep between reminders. Unlike a repeating animation timeline, idle and done run out of entries.
struct VenomSchedule: TimelineSchedule, Hashable {
    typealias V = Tokens.Venom
    let status: ThreadStrip.Status?
    let start: Date?
    let result: Date?
    let swallow: Date?
    var cycle: Date?
    var showsSign = true

    func entries(from date: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        AnySequence(sequence(first: date) { tick -> Date? in
            let step: TimeInterval = mode == .lowFrequency ? 1.0 / 10 : 1.0 / 30
            if let swallow, tick.timeIntervalSince(swallow) <= V.swallow { return tick.addingTimeInterval(step) }
            if let result, tick.timeIntervalSince(result) <= V.celebration { return tick.addingTimeInterval(step) }
            guard let epoch = start ?? cycle else { return nil }
            let elapsed = tick.timeIntervalSince(epoch)
            let period: TimeInterval, active: TimeInterval
            switch status {
            case .working:
                if start != nil && elapsed < V.blendDuration { return tick.addingTimeInterval(step) }
                return showsSign ? tick.addingTimeInterval(1.0 / 15) : nil
            case .request:
                if start != nil && elapsed < V.questionSettle { return tick.addingTimeInterval(step) }
                period = V.questionPeriod
                active = V.questionReminder
            case .failed:
                if start != nil && elapsed < V.failureCue { return tick.addingTimeInterval(step) }
                period = V.failurePeriod
                active = V.failureReminder
            case .done, nil: return start != nil && elapsed < 0.8 ? tick.addingTimeInterval(step) : nil
            }
            let t = elapsed.truncatingRemainder(dividingBy: period)
            return tick.addingTimeInterval(elapsed >= period && t <= active ? step : period - t)
        })
    }
}

struct VenomView: View {
    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(\.stageGeometry) private var geometry
    @Environment(\.stageAccessibility) private var accessibility

    var body: some View {
        let status = store.signal.primaryStatus
        let motion = (status == .working || status == nil) ? presenter.motionAllowed : presenter.badgeMotionAllowed
        let gesture = presenter.venomGesture
        let schedule = VenomSchedule(status: status, start: presenter.venomEntry, result: presenter.resultStart,
                                     swallow: { if case .swallowing(let date) = gesture { return date }; return nil }(),
                                     cycle: presenter.venomCycle, showsSign: geometry.hasNotch)
        Group {
            if !motion || CompactEnv.isOffscreen {
                let time = motion ? presenter.previewElapsed.map { CGFloat($0) } : nil
                drawing(VenomFrame(status: status, stale: store.conn.isStale, elapsed: time,
                                   result: status == .done ? time : nil, gesture: gesture, animate: motion))
            } else {
                TimelineView(schedule) { tick in
                    let now = tick.date
                    drawing(VenomFrame(status: status, previous: presenter.previousPose,
                                       elapsed: schedule.start.map { max(0, CGFloat(now.timeIntervalSince($0))) },
                                       cycle: schedule.cycle.map { max(0, CGFloat(now.timeIntervalSince($0))) },
                                       result: schedule.result.map { max(0, CGFloat(now.timeIntervalSince($0))) },
                                       gesture: gesture, now: now))
                }.id(schedule)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func drawing(_ frame: VenomFrame) -> some View {
        let notch = geometry.hasNotch
        let line = geometry.stripFrame
        let factor = geometry.venomScale
        let contrast = accessibility.increaseContrast
        let signY = geometry.notch.height * 0.5
        return ZStack(alignment: .bottom) {
            Canvas { context, size in
                context.withCGContext { ctx in
                    ctx.saveGState()
                    let center = notch ? Tokens.Pixel.ear / 2 : size.width / 2
                    ctx.translateBy(x: center - 14 * factor, y: 0)
                    ctx.scaleBy(x: factor, y: factor)
                    ctx.clip(to: CGRect(x: 0, y: 0, width: 28, height: 30))
                    VenomArt.face(in: ctx, pose: frame.pose, contrast: contrast)
                    ctx.restoreGState()
                    if notch && !frame.stale {
                        ctx.translateBy(x: size.width - Tokens.Pixel.ear / 2, y: signY)
                        ctx.scaleBy(x: factor, y: factor)
                        ctx.clip(to: CGRect(x: -14, y: -signY, width: 28, height: 2 * signY))
                        VenomArt.sign(in: ctx, frame: frame, contrast: contrast)
                    }
                }
            }
            if !store.signal.isEmpty && line.height > 0 {
                ThreadLine(strips: store.signal.strips, animate: presenter.motionAllowed && !CompactEnv.isOffscreen,
                           glint: contrast ? nil : frame.glint)
                    .frame(width: line.width, height: line.height)
                    .offset(x: line.midX - geometry.stageCx, y: line.maxY - geometry.compactBottom)
            }
        }
    }
}

extension StageGeometry {
    var venomScale: CGFloat {
        hasNotch ? min(1, compactBottom / Tokens.Venom.faceHeight) : Tokens.Venom.capsuleScale
    }
}
