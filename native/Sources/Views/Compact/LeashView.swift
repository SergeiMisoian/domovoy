import SwiftUI

// The leash (BR-03): the line under the notch, from Барон to the sign. One stroke per family in flight:
//   thick (2 pt)  — a thread pinned in bb, beside Барон;
//   thin  (1 pt)  — background work;
//   dots          — the folded background when more than five would not read («ещё N в фоне» is in the list);
//   torn          — no connection: a plain line with a gap in the middle, no strokes.
// Progress shows only where the family's child volume is known: the done part bright on a dim rest. Unknown volume
// is an even, static dash — never a bar that could be read as «nothing done yet».
// Nothing here loops. One impulse runs along the line, once, when a request arrives (`pulseSerial`); the stroke
// under the pointer gains half a point and full brightness. With `lively` off the line is a still picture.

struct LeashView: View {
    let leash: Leash
    /// The line's width (the notch minus the corner insets).
    let width: CGFloat
    /// The stroke under the pointer.
    var hovered: String?
    /// Each new value sends one impulse from the asking stroke to the sign.
    var pulseSerial = 0
    var requestFamilyId: String?
    var lively = false
    /// `--render`: the impulse frozen at 0 … 1.
    var frozenPulse: Double?

    var body: some View {
        let T = Tokens.Leash.self
        Canvas { ctx, box in
            let y = box.height / 2
            if leash.broken {
                Self.drawTorn(&ctx, width: box.width, y: y)
                return
            }
            for (segment, range) in leash.frames(width: box.width) {
                Self.draw(segment, range: range, y: y, hovered: segment.id == hovered, in: &ctx)
            }
        }
        .frame(width: width, height: T.band)
        .overlay {
            if !leash.broken {
                pulse(from: leash.pulseStart(for: requestFamilyId, width: width) ?? 0)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func pulse(from start: CGFloat) -> some View {
        let T = Tokens.Leash.self
        if let frozenPulse {
            PulseMark(progress: frozenPulse, start: start, width: width)
        } else if lively {
            Color.clear
                .keyframeAnimator(initialValue: -1.0, trigger: pulseSerial) { _, progress in
                    PulseMark(progress: progress, start: start, width: width)
                } keyframes: { _ in
                    KeyframeTrack {
                        CubicKeyframe(0, duration: 0.001)
                        CubicKeyframe(1, duration: T.pulseDuration)
                        CubicKeyframe(-1, duration: 0.001)
                    }
                }
        }
    }

    // MARK: Drawing

    static func draw(_ segment: LeashSegment, range: ClosedRange<CGFloat>, y: CGFloat, hovered: Bool,
                     in ctx: inout GraphicsContext) {
        let T = Tokens.Leash.self
        let weight = (segment.pinned ? T.thick : T.thin) + (hovered ? T.hoverGain : 0)
        let from = CGPoint(x: range.lowerBound + weight / 2, y: y)
        let to = CGPoint(x: range.upperBound - weight / 2, y: y)
        func stroke(_ a: CGPoint, _ b: CGPoint, _ color: Tokens.RGBA, dash: [CGFloat] = []) {
            guard b.x > a.x else { return }
            let path = Path { p in p.move(to: a); p.addLine(to: b) }
            ctx.stroke(path, with: .color(color.color),
                       style: StrokeStyle(lineWidth: weight, lineCap: dash.isEmpty ? .round : (dash[0] < 1 ? .round : .butt),
                                          dash: dash))
        }
        let lit = hovered ? Tokens.RGBA.white(1) : T.done
        if segment.isBundle {
            stroke(from, to, hovered ? lit : T.unknown, dash: T.dots)
        } else if segment.asking {
            // It waits for you: the whole stroke is lit, whatever its progress.
            stroke(from, to, lit)
        } else if let progress = segment.progress {
            stroke(from, to, T.rest)
            let x = from.x + (to.x - from.x) * CGFloat(progress)
            if progress > 0 { stroke(from, CGPoint(x: max(x, from.x + 0.01), y: y), lit) }
        } else {
            stroke(from, to, hovered ? lit : T.unknown, dash: T.dash)
        }
    }

    static func drawTorn(_ ctx: inout GraphicsContext, width: CGFloat, y: CGFloat) {
        let T = Tokens.Leash.self
        let half = (width - T.tear) / 2
        guard half > 0 else { return }
        for (a, b) in [(0, half), (width - half, width)] {
            let path = Path { p in
                p.move(to: CGPoint(x: a + T.thin / 2, y: y))
                p.addLine(to: CGPoint(x: b - T.thin / 2, y: y))
            }
            ctx.stroke(path, with: .color(T.unknown.color), style: StrokeStyle(lineWidth: T.thin, lineCap: .round))
        }
    }
}

/// The impulse: a short bright dash travelling from `start` to the line's sign end, fading in and out.
private struct PulseMark: View {
    var progress: Double
    let start: CGFloat
    let width: CGFloat

    var body: some View {
        let T = Tokens.Leash.self
        let p = CGFloat(max(0, min(1, progress)))
        let head = start + (width - start) * p
        let tail = max(start, head - T.pulseLength)
        Canvas { ctx, box in
            guard progress >= 0, head > tail else { return }
            let path = Path { path in
                path.move(to: CGPoint(x: tail, y: box.height / 2))
                path.addLine(to: CGPoint(x: head, y: box.height / 2))
            }
            ctx.stroke(path, with: .linearGradient(Gradient(colors: [.white.opacity(0), .white]),
                                                   startPoint: CGPoint(x: tail, y: 0), endPoint: CGPoint(x: head, y: 0)),
                       style: StrokeStyle(lineWidth: T.thick + T.hoverGain, lineCap: .round))
        }
        .opacity(progress < 0 ? 0 : Double(sin(.pi * min(1, max(0.08, p)))) * 0.9 + 0.1)
        .allowsHitTesting(false)
    }
}
