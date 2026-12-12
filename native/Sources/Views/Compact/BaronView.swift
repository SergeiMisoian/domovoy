import SwiftUI

// Барон (WP-5): the Blenheim Cavalier King Charles spaniel of the approved prototype (v = 2) — long caramel wavy
// ears, the white blaze with its lozenge, glossy eyes, a blue collar with a gold medallion. Drawn natively from the
// prototype's 100 × 100 geometry; his own colours never leave him. He sits in the left ear at L4 and in the calm
// peek. Poses are static and deterministic — calm, dozing (Тишина), petted (squint, smile with the tongue).
// Entering «petted» cross-fades the face and flaps the ears once; nothing loops, nothing runs on a timer.

struct BaronView: View {
    enum Mood: Hashable { case calm, dozing, petted }

    /// The left ear: E = 28 minus the 4 pt notch inset. The calm peek: large enough to pet.
    static let earSize: CGFloat = 20
    static let peekSize: CGFloat = 26

    var mood: Mood = .calm
    var size: CGFloat = BaronView.earSize
    /// The one-shot ear flap on petting (off with Reduce Motion, Low Power, Тишина, presenting, offline).
    var flaps = false

    @State private var flapSerial = 0

    var body: some View {
        ZStack {
            BaronEar(mirrored: false, serial: flapSerial)
            BaronEar(mirrored: true, serial: flapSerial)
            Canvas { ctx, box in BaronArt.face(&ctx, box, mood: mood == .dozing ? .dozing : .calm) }
            Canvas { ctx, box in BaronArt.face(&ctx, box, mood: .petted) }
                .opacity(mood == .petted ? 1 : 0)
        }
        .frame(width: size, height: size)
        .animation(.easeOut(duration: Tokens.Motion.glyphCrossfade), value: mood)
        .onChange(of: mood) { old, new in
            if flaps, new == .petted, old != .petted { flapSerial += 1 }
        }
        .accessibilityHidden(true)
    }
}

/// One ear on its own layer: at rest it hangs still; each new `serial` swings it out and back once.
private struct BaronEar: View {
    let mirrored: Bool
    let serial: Int

    var body: some View {
        let sign: Double = mirrored ? -1 : 1
        let anchor = UnitPoint(x: mirrored ? 0.78 : 0.22, y: 0.28)
        Canvas { ctx, box in BaronArt.ear(&ctx, box, mirrored: mirrored) }
            .keyframeAnimator(initialValue: 0.0, trigger: serial) { content, lift in
                content.rotationEffect(.degrees(lift * 10 * sign), anchor: anchor)
            } keyframes: { _ in
                KeyframeTrack {
                    CubicKeyframe(1, duration: 0.14)
                    CubicKeyframe(-0.3, duration: 0.16)
                    SpringKeyframe(0, duration: 0.26)
                }
            }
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

    static func face(_ ctx: inout GraphicsContext, _ box: CGSize, mood: BaronView.Mood) {
        let s = fit(&ctx, box)
        ctx.fill(oval(50, 52, 28, 26), with: .color(cream))
        ctx.fill(oval(37, 45, 12, 13), with: .color(caramel))
        ctx.fill(oval(63, 45, 12, 13), with: .color(caramel))
        ctx.fill(oval(50, 44, 5.5, 15), with: .color(cream))   // the blaze
        ctx.fill(oval(50, 36, 3, 2.6), with: .color(caramel))  // the Blenheim lozenge
        ctx.fill(oval(50, 64, 14, 10), with: .color(cream))    // the muzzle
        let cheek = blush.opacity(mood == .petted ? 0.9 : 0.5)
        ctx.fill(oval(32, 62, 4, 2.5), with: .color(cheek))
        ctx.fill(oval(68, 62, 4, 2.5), with: .color(cheek))

        for x: CGFloat in [39, 61] {
            if mood == .calm {
                let r = eyeRadius
                ctx.fill(oval(x, 48, r, r), with: .color(ink))
                ctx.fill(oval(x + r * 0.3, 48 - r * 0.35, r * 0.36, r * 0.36), with: .color(.white))
                ctx.fill(oval(x - r * 0.35, 48 + r * 0.4, r * 0.15, r * 0.15), with: .color(.white))
            } else {
                let lid = Path { p in
                    p.move(to: CGPoint(x: x - 5, y: 49))
                    if mood == .petted {
                        p.addQuadCurve(to: CGPoint(x: x + 5, y: 49), control: CGPoint(x: x, y: 43))
                    } else {
                        p.addLine(to: CGPoint(x: x + 5, y: 49))
                    }
                }
                ctx.stroke(lid, with: .color(ink), style: line(2.4, s))
            }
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

        if mood == .petted {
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
        } else {
            ctx.stroke(Path { p in
                p.move(to: CGPoint(x: 44, y: 65))
                p.addQuadCurve(to: CGPoint(x: 50, y: 65), control: CGPoint(x: 47, y: 68))
                p.addQuadCurve(to: CGPoint(x: 56, y: 65), control: CGPoint(x: 53, y: 68))
            }, with: .color(ink), style: line(1.8, s))
        }

        ctx.stroke(Path { p in
            p.move(to: CGPoint(x: 30, y: 74))
            p.addQuadCurve(to: CGPoint(x: 70, y: 74), control: CGPoint(x: 50, y: 84))
        }, with: .color(collar), style: line(3.5, s))
        ctx.fill(oval(50, 80.5, 3.4, 3.4), with: .color(medal))
    }
}
