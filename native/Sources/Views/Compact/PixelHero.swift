import SwiftUI

/// Искра. Original 20 × 19 sprite. The pointed hood, lantern eyes and long scarf read at one point per cell.
/// On takeoff he lifts his hands and tucks one boot. Two compressed poses keep his soles on the ground.
struct PixelHero: View {
    private static let hood = [
        ".............hh.....",
        "...........hhmt.....",
        ".........hhmmt......",
        ".......hhmmmtt......",
        "......hmmmmmmmt.....",
        ".....hmmtttttmmt....",
        "....hmmttddddttmt...",
        "....hmtdnnnnnndtt...",
        "....mtndnwwnnwwnd...",
        "....mtndnwwnnwwnd...",
        "....ttndnyynnyynd...",
        ".....tdnnnnnnnnd....",
    ]
    private static let standing = [
        ".....oyyyyyyyyo.....",
        "..ooyyyooooooot.....",
        ".yyootmmmmmtthmt....",
        ".oo..twdmmyttdwo....",
        "......dtttttd.......",
        "......otd..dto......",
        ".....yyod..doyy.....",
    ]
    private static let flying = [
        ".w..oyyyyyyyyyo...w.",
        ".oyyyoyoooooooto..o.",
        ".....tmmmmmtthtttt..",
        "......dtmmyttd......",
        ".....odtttttddoo....",
        "....yyo....ttooyy...",
        "...........dd.......",
    ]
    private static let ink: [Character: Color] = [
        "h": 0xADFFF0, "m": 0x34E5CB, "t": 0x12A7A7, "d": 0x146175,
        "n": 0x0C2036, "w": 0xFFFADE, "y": 0xFFCF50, "o": 0xEF782E,
    ].mapValues { Tokens.RGBA(hex: $0).color }

    struct Pose: Equatable {
        var lift = 0
        var squash = 0

        static func sample(_ elapsed: TimeInterval, headroom: Int) -> Pose {
            switch elapsed {
            case 0..<0.065: return Pose(squash: 2)
            case 0.065..<0.375:
                let t = (elapsed - 0.065) / 0.31
                return Pose(lift: Int((4 * t * (1 - t) * Double(min(headroom, 7))).rounded()))
            case 0.375..<0.43: return Pose(squash: 3)
            case 0.43..<Tokens.Pixel.jumpDuration: return Pose(squash: 1)
            default: return Pose()
            }
        }
    }

    var start: Date?
    var previewElapsed: TimeInterval?
    var availableHeight: CGFloat

    var body: some View {
        Group {
            if let previewElapsed {
                sprite(elapsed: previewElapsed)
            } else if let start {
                // Finite schedule. No repeating timer after touchdown, no replay when the view remounts.
                let frames = (0...15).map { start.addingTimeInterval(Double($0) / 30) }
                TimelineView(.explicit(frames)) { context in
                    sprite(elapsed: max(context.date, Date()).timeIntervalSince(start))
                }
            } else {
                sprite(elapsed: -1)
            }
        }
        .frame(width: 20, height: availableHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func sprite(elapsed: TimeInterval) -> some View {
        Canvas { context, size in
            let height = min(19, Int(size.height))
            let baseline = min(Int(size.height), height + (Int(size.height) - height + 5) / 2)
            let pose = Pose.sample(elapsed, headroom: max(0, baseline - height))
            let rows = Self.hood + (pose.lift > 0 ? Self.flying : Self.standing)
            let drawn = height - pose.squash
            for y in 0..<drawn {
                let row = rows[Int((Double(y) * Double(rows.count - 1) / Double(drawn - 1)).rounded())]
                let top = baseline - drawn - pose.lift + y
                for (x, pixel) in row.enumerated() {
                    guard let color = Self.ink[pixel] else { continue }
                    context.fill(Path(CGRect(x: x, y: top, width: 1, height: 1)), with: .color(color),
                                 style: FillStyle(antialiased: false))
                }
            }
        }
    }
}
