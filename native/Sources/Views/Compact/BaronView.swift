import SwiftUI

// Барон (WP-5): the Blenheim Cavalier King Charles spaniel of the approved prototype (v = 2) — long caramel wavy
// ears, the white blaze with its lozenge, glossy eyes, a blue collar with a gold medallion. Drawn natively from the
// prototype's 100 × 100 geometry; his own colours never leave him. He lives in the left ear and in the calm peek.
//
// «Барон на поводке»: his pose is the second layer of the work signal (`BaronPose`), and every pose differs by its
// outline, not by details of the face — ears hanging (calm / work), head tilted towards the sign (a request waits),
// one ear up (an unread result), ears tucked (a failure), the back of his head (no connection).
// Motion, each once and only on a real event: the head tilts when a request arrives, the ears lift twice when a
// result arrives. A near pointer moves his pupils and nothing else; the pointer on Барон himself is petting (squint,
// smile with the tongue). Nothing loops, nothing runs on a timer; with `lively` off (Тишина, Reduce Motion, Low
// Power, presenting, no connection) every pose is a still picture.

/// What Барон looks like for a signal. Pure: `--selftest` checks it, `--render` draws it.
struct BaronPose: Hashable, Sendable {
    enum Face: Hashable, Sendable {
        /// Eyes open; the pupils follow `gaze` or the pointer.
        case open
        /// Eyes closed (Тишина, idle).
        case dozing
        /// Squint and a smile with the tongue: the pointer is on him.
        case petted
        /// The back of his head: no connection.
        case away
    }

    var face: Face = .open
    /// Head tilt towards the sign, 0 … 1.
    var tilt: Double = 0
    /// −1 tucked … 0 hanging … 1 up. `near` is the ear on the notch side.
    var farEar: Double = 0
    var nearEar: Double = 0
    /// Where he looks when no pointer leads his eyes, −1 … 1 per axis (x towards the sign, y down).
    var gaze: CGSize = .zero

    static let calm = BaronPose()
    static let dozing = BaronPose(face: .dozing)

    /// `idle`: nothing at all to report (he dozes). `attentive`: the pointer is near and motion is allowed.
    /// `petted`: the pointer is on him.
    static func make(for signal: WorkSignal, idle: Bool = false, attentive: Bool = false, petted: Bool = false) -> BaronPose {
        var pose = BaronPose()
        if signal.sign == .offline {
            pose.face = .away
            return pose
        }
        pose.nearEar = signal.resultWaits ? 1 : 0
        switch signal.sign {
        case .request:
            pose.tilt = 1
            pose.gaze = CGSize(width: 1, height: 0.1)
        case .failed:
            pose.farEar = -1
            if !signal.resultWaits { pose.nearEar = -1 }
            pose.gaze = CGSize(width: 1, height: 0)
        case .work, .stalled:
            if signal.leash.hasPinned { pose.gaze = CGSize(width: 0.35, height: 1) }
        case .result, .offline, .none:
            break
        }
        if signal.quiet || (idle && !attentive) {
            pose.face = .dozing
        } else if petted {
            pose.face = .petted
        }
        return pose
    }
}

/// `--render` only: the reactions frozen at one moment (live, the animators produce these values).
struct BaronFrame: Hashable, Sendable {
    /// Extra ear lift of the result reaction, 0 … `Tokens.Baron.flapLift`.
    var earLift: Double = 0
    /// Head tilt in place of the pose's (the turn towards a new request in progress), 0 … 1.
    var tilt: Double?
    /// The impulse along the leash, 0 … 1.
    var pulse: Double?
}

struct BaronView: View {
    enum Mood: Hashable { case calm, dozing, petted }

    /// The left ear: E = 28 minus the 4 pt notch inset. The calm peek: large enough to pet.
    static let earSize: CGFloat = 20
    static let peekSize: CGFloat = 26

    var pose: BaronPose = .calm
    var size: CGFloat = BaronView.earSize
    /// Pointer-led gaze (−1 … 1 per axis); nil = the pose's own.
    var look: CGSize?
    /// Each new value plays once: two short ear lifts (a result arrived) / a small extra tilt (another request).
    var flapSerial = 0
    var nudgeSerial = 0
    /// Reactions may move. Off: the same poses as still pictures.
    var lively = false
    /// The calm peek's Барон swings his ears once when petting starts (his ears carry no status there).
    var swingsWhenPetted = false
    var frozen: BaronFrame?

    @State private var swingSerial = 0

    /// The calm peek's Барон: a mood, no signal.
    init(mood: Mood, size: CGFloat = BaronView.earSize, flaps: Bool = false) {
        switch mood {
        case .calm: pose = .calm
        case .dozing: pose = .dozing
        case .petted: pose = BaronPose(face: .petted)
        }
        self.size = size
        lively = flaps
        swingsWhenPetted = flaps
    }

    init(pose: BaronPose, size: CGFloat = BaronView.earSize, look: CGSize? = nil, flapSerial: Int = 0,
         nudgeSerial: Int = 0, lively: Bool = false, frozen: BaronFrame? = nil) {
        self.pose = pose
        self.size = size
        self.look = look
        self.flapSerial = flapSerial
        self.nudgeSerial = nudgeSerial
        self.lively = lively
        self.frozen = frozen
    }

    var body: some View {
        let gaze = lively ? (look ?? pose.gaze) : pose.gaze
        let face = pose.face
        let tilt = (frozen?.tilt ?? pose.tilt) * Tokens.Baron.tilt
        let lift = frozen?.earLift ?? 0
        ZStack {
            BaronEar(mirrored: false, lift: pose.farEar + lift, flapSerial: flapSerial, swingSerial: swingSerial,
                     lively: lively)
            BaronEar(mirrored: true, lift: pose.nearEar + lift, flapSerial: flapSerial, swingSerial: swingSerial,
                     lively: lively)
            Canvas { ctx, box in BaronArt.head(&ctx, box) }
            BaronOpenFace(gx: gaze.width, gy: gaze.height)
                .opacity(face == .open ? 1 : 0)
                .animation(lively ? .easeOut(duration: 0.12) : nil, value: gaze)
            Canvas { ctx, box in BaronArt.expression(&ctx, box, face: .dozing) }
                .opacity(face == .dozing ? 1 : 0)
            Canvas { ctx, box in BaronArt.expression(&ctx, box, face: .petted) }
                .opacity(face == .petted ? 1 : 0)
            Canvas { ctx, box in BaronArt.back(&ctx, box) }
                .opacity(face == .away ? 1 : 0)
        }
        .frame(width: size, height: size)
        .keyframeAnimator(initialValue: 0.0, trigger: nudgeSerial) { content, nudge in
            content.rotationEffect(.degrees(tilt + (lively ? nudge * Tokens.Baron.tiltNudge : 0)), anchor: BaronArt.neck)
        } keyframes: { _ in
            KeyframeTrack {
                CubicKeyframe(1, duration: 0.12)
                SpringKeyframe(0, duration: 0.30)
            }
        }
        .animation(lively ? Tokens.Baron.turn.animation : nil, value: tilt)
        .animation(lively ? .easeOut(duration: Tokens.Motion.glyphCrossfade) : nil, value: face)
        .onChange(of: face) { old, new in
            if swingsWhenPetted, new == .petted, old != .petted { swingSerial += 1 }
        }
        .accessibilityHidden(true)
    }
}

/// The eyes-open face on its own layer: the gaze is animatable, so the pupils glide instead of jumping.
private struct BaronOpenFace: View, Animatable {
    var gx: CGFloat
    var gy: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(gx, gy) }
        set { gx = newValue.first; gy = newValue.second }
    }

    var body: some View {
        Canvas { ctx, box in BaronArt.expression(&ctx, box, face: .open, gaze: CGSize(width: gx, height: gy)) }
    }
}

/// One ear on its own layer. `lift` poses it (−1 tucked … 0 hanging … 1 up); each new `flapSerial` lifts it twice,
/// briefly, and each new `swingSerial` swings it out and back once (petting in the calm peek).
private struct BaronEar: View {
    let mirrored: Bool
    var lift: Double
    let flapSerial: Int
    let swingSerial: Int
    var lively: Bool

    var body: some View {
        let sign: Double = mirrored ? -1 : 1
        let anchor = UnitPoint(x: mirrored ? 0.78 : 0.22, y: 0.28)
        let B = Tokens.Baron.self
        Canvas { ctx, box in BaronArt.ear(&ctx, box, mirrored: mirrored) }
            .keyframeAnimator(initialValue: 0.0, trigger: flapSerial) { content, flap in
                content.modifier(EarPose(lift: lift + (lively ? flap * B.flapLift : 0), mirrored: mirrored))
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(1, duration: B.flapBeat)
                    CubicKeyframe(0.1, duration: B.flapBeat)
                    CubicKeyframe(1, duration: B.flapBeat)
                    SpringKeyframe(0, duration: B.flapSettle)
                }
            }
            .animation(lively ? B.earLift.animation : nil, value: lift)
            .keyframeAnimator(initialValue: 0.0, trigger: swingSerial) { content, swing in
                content.rotationEffect(.degrees(lively ? swing * 10 * sign : 0), anchor: anchor)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(1, duration: 0.14)
                    CubicKeyframe(-0.3, duration: 0.16)
                    SpringKeyframe(0, duration: 0.26)
                }
            }
    }
}

/// An ear's pose as one rotation and scale about its root: hanging → up turns it over the head and shortens it;
/// hanging → tucked pulls it in against the cheek.
private struct EarPose: ViewModifier {
    var lift: Double
    let mirrored: Bool

    func body(content: Content) -> some View {
        let B = Tokens.Baron.self
        // The ear's root on the skull: it turns about the point it grows from, so a raised ear stays attached.
        let anchor = UnitPoint(x: mirrored ? 0.69 : 0.31, y: 0.31)
        let sign: Double = mirrored ? -1 : 1
        let up = max(0, min(1.3, lift))
        let tuck = max(0, min(1, -lift))
        let scale = 1 - (1 - B.earUpScale) * CGFloat(min(1, up))
        let angle = (B.earUpAngle * up - B.earTuckAngle * tuck) * sign
        content
            .scaleEffect(x: scale * (1 - 0.2 * CGFloat(tuck)), y: scale * (1 - (1 - B.earTuckScale) * CGFloat(tuck)),
                         anchor: anchor)
            .rotationEffect(.degrees(angle), anchor: anchor)
    }
}

/// The prototype's artwork, coordinate for coordinate (viewBox 0 0 100 100).
private enum BaronArt {
    static let caramel = rgb(0xB4582D)
    static let chestnut = rgb(0x7A3518)
    static let ink = rgb(0x2A1912)
    static let cream = rgb(0xFBF5EC)
    static let blush = rgb(0xF29B93)
    static let mouth = rgb(0x5A1F17)
    static let tongue = rgb(0xF07F86)
    static let collar = rgb(0x3C6FD6)
    static let medal = rgb(0xF2C14E)
    static let earStretch: CGFloat = 1.15
    static let eyeRadius: CGFloat = 7

    static func rgb(_ v: UInt32) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
              blue: Double(v & 0xFF) / 255)
    }

    /// Fits the artboard into the canvas; returns the scale (for the hairline floor).
    static func fit(_ ctx: inout GraphicsContext, _ box: CGSize) -> CGFloat {
        let s = min(box.width, box.height) / 100
        ctx.translateBy(x: (box.width - 100 * s) / 2, y: (box.height - 100 * s) / 2)
        ctx.scaleBy(x: s, y: s)
        return s
    }

    /// Strokes never thinner than 0.35 pt, so the waves and the brows survive at 20 pt on Retina.
    static func line(_ width: CGFloat, _ s: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: max(width, 0.35 / max(s, 0.01)), lineCap: .round, lineJoin: .round)
    }

    static func oval(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: cx - rx, y: cy - ry, width: 2 * rx, height: 2 * ry))
    }

    static func ear(_ ctx: inout GraphicsContext, _ box: CGSize, mirrored: Bool) {
        let s = fit(&ctx, box)
        let t = CGAffineTransform(translationX: mirrored ? 100 : 0, y: 30)
            .scaledBy(x: mirrored ? -1 : 1, y: earStretch)
            .translatedBy(x: 0, y: -30)
        let flap = Path { p in
            p.move(to: CGPoint(x: 33, y: 30))
            p.addCurve(to: CGPoint(x: 9, y: 59), control1: CGPoint(x: 18, y: 27), control2: CGPoint(x: 8, y: 41))
            p.addCurve(to: CGPoint(x: 23, y: 88), control1: CGPoint(x: 10, y: 76), control2: CGPoint(x: 15, y: 88))
            p.addCurve(to: CGPoint(x: 35, y: 56), control1: CGPoint(x: 31, y: 88), control2: CGPoint(x: 34, y: 73))
            p.closeSubpath()
        }
        let waves = Path { p in
            p.move(to: CGPoint(x: 15, y: 56))
            p.addQuadCurve(to: CGPoint(x: 15, y: 62), control: CGPoint(x: 19, y: 59))
            p.addQuadCurve(to: CGPoint(x: 15, y: 68), control: CGPoint(x: 11, y: 65))
            p.addQuadCurve(to: CGPoint(x: 15, y: 74), control: CGPoint(x: 19, y: 71))
            p.move(to: CGPoint(x: 24, y: 60))
            p.addQuadCurve(to: CGPoint(x: 24, y: 66), control: CGPoint(x: 28, y: 63))
            p.addQuadCurve(to: CGPoint(x: 24, y: 72), control: CGPoint(x: 20, y: 69))
        }
        ctx.fill(flap.applying(t), with: .color(caramel))
        ctx.stroke(waves.applying(t), with: .color(chestnut), style: line(1.6, s))
    }

    /// The neck: the head tilts about it.
    static let neck = UnitPoint(x: 0.5, y: 0.8)

    /// Everything that never changes: skull, patches, blaze, muzzle, brows, nose, collar.
    static func head(_ ctx: inout GraphicsContext, _ box: CGSize) {
        let s = fit(&ctx, box)
        ctx.fill(oval(50, 52, 28, 26), with: .color(cream))
        ctx.fill(oval(37, 45, 12, 13), with: .color(caramel))
        ctx.fill(oval(63, 45, 12, 13), with: .color(caramel))
        ctx.fill(oval(50, 44, 5.5, 15), with: .color(cream))   // the blaze
        ctx.fill(oval(50, 36, 3, 2.6), with: .color(caramel))  // the Blenheim lozenge
        ctx.fill(oval(50, 64, 14, 10), with: .color(cream))    // the muzzle
        for x: CGFloat in [39, 61] {
            let brow = Path { p in
                p.move(to: CGPoint(x: x - 4, y: 37))
                p.addQuadCurve(to: CGPoint(x: x + 4, y: 37), control: CGPoint(x: x, y: 34.5))
            }
            ctx.stroke(brow, with: .color(chestnut), style: line(2, s))
        }
        let nose = Path { p in
            p.move(to: CGPoint(x: 44.5, y: 57.5))
            p.addQuadCurve(to: CGPoint(x: 55.5, y: 57.5), control: CGPoint(x: 50, y: 54.5))
            p.addQuadCurve(to: CGPoint(x: 50, y: 63.5), control: CGPoint(x: 54.5, y: 62.5))
            p.addQuadCurve(to: CGPoint(x: 44.5, y: 57.5), control: CGPoint(x: 45.5, y: 62.5))
            p.closeSubpath()
        }
        ctx.fill(nose, with: .color(ink))
        ctx.fill(oval(48.5, 58.3, 1.6, 0.9), with: .color(.white.opacity(0.6)))
        collarBand(&ctx, s)
        ctx.fill(oval(50, 80.5, 3.4, 3.4), with: .color(medal))
    }

    static func collarBand(_ ctx: inout GraphicsContext, _ s: CGFloat) {
        ctx.stroke(Path { p in
            p.move(to: CGPoint(x: 30, y: 74))
            p.addQuadCurve(to: CGPoint(x: 70, y: 74), control: CGPoint(x: 50, y: 84))
        }, with: .color(collar), style: line(3.5, s))
    }

    /// Eyes, cheeks and mouth of one face. `gaze` (−1 … 1 per axis) moves the pupils of the open eyes only.
    static func expression(_ ctx: inout GraphicsContext, _ box: CGSize, face: BaronPose.Face, gaze: CGSize = .zero) {
        let s = fit(&ctx, box)
        let cheek = blush.opacity(face == .petted ? 0.9 : 0.5)
        ctx.fill(oval(32, 62, 4, 2.5), with: .color(cheek))
        ctx.fill(oval(68, 62, 4, 2.5), with: .color(cheek))

        let reach = Tokens.Baron.gazeReach
        let length = min(1, (gaze.width * gaze.width + gaze.height * gaze.height).squareRoot())
        let unit = length > 0.001 ? CGSize(width: gaze.width / max(length, 1), height: gaze.height / max(length, 1)) : .zero
        let shift = CGSize(width: unit.width * reach, height: unit.height * reach)
        for x: CGFloat in [39, 61] {
            switch face {
            case .open:
                let r = eyeRadius
                // The glossy eye fills its socket at rest; looking aside uncovers a sliver of white opposite the gaze.
                let socket = oval(x, 48, r, r)
                let pupil = r - 0.36 * reach * length
                var eye = ctx
                eye.clip(to: socket)
                eye.fill(socket, with: .color(cream))
                eye.fill(oval(x + shift.width, 48 + shift.height, pupil, pupil), with: .color(ink))
                eye.fill(oval(x + shift.width + r * 0.3, 48 + shift.height - r * 0.35, r * 0.36, r * 0.36),
                         with: .color(.white))
                eye.fill(oval(x + shift.width - r * 0.35, 48 + shift.height + r * 0.4, r * 0.15, r * 0.15),
                         with: .color(.white))
            case .dozing, .petted:
                let lid = Path { p in
                    p.move(to: CGPoint(x: x - 5, y: 49))
                    if face == .petted {
                        p.addQuadCurve(to: CGPoint(x: x + 5, y: 49), control: CGPoint(x: x, y: 43))
                    } else {
                        p.addLine(to: CGPoint(x: x + 5, y: 49))
                    }
                }
                ctx.stroke(lid, with: .color(ink), style: line(2.4, s))
            case .away:
                break
            }
        }

        if face == .petted {
            ctx.fill(Path { p in
                p.move(to: CGPoint(x: 44, y: 65))
                p.addQuadCurve(to: CGPoint(x: 56, y: 65), control: CGPoint(x: 50, y: 75))
                p.closeSubpath()
            }, with: .color(mouth))
            ctx.fill(Path { p in
                p.move(to: CGPoint(x: 47, y: 68))
                p.addQuadCurve(to: CGPoint(x: 53, y: 68), control: CGPoint(x: 50, y: 75))
                p.closeSubpath()
            }, with: .color(tongue))
        } else if face != .away {
            ctx.stroke(Path { p in
                p.move(to: CGPoint(x: 44, y: 65))
                p.addQuadCurve(to: CGPoint(x: 50, y: 65), control: CGPoint(x: 47, y: 68))
                p.addQuadCurve(to: CGPoint(x: 56, y: 65), control: CGPoint(x: 53, y: 68))
            }, with: .color(ink), style: line(1.8, s))
        }
    }

    /// The back of his head (no connection): the caramel crown with the Blenheim spot, the collar, no face.
    static func back(_ ctx: inout GraphicsContext, _ box: CGSize) {
        let s = fit(&ctx, box)
        ctx.fill(oval(50, 52, 28, 26), with: .color(caramel))
        ctx.fill(oval(50, 41, 6, 7.5), with: .color(cream))
        ctx.stroke(Path { p in
            p.move(to: CGPoint(x: 50, y: 52))
            p.addLine(to: CGPoint(x: 50, y: 64))
        }, with: .color(chestnut), style: line(1.6, s))
        collarBand(&ctx, s)
    }
}
