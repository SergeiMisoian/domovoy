import SwiftUI

/// Two pixel poses drawn from the supplied reference. Both share a scale, centre and ground line.
struct PixelHero: View {
    private static let standing = [
        "........hhrrrdd........",
        ".......hrwwwwwrd.......",
        "......hrwrwwwrwrd......",
        ".....hrrwrrwrrwrrd.....",
        ".....rrrwrwrwrwrrd.....",
        ".....drrwwwwwwwrrd.....",
        "......dbkkpppkkbd......",
        ".....spbwipppiwbps.....",
        ".....spbwiplliwbps.....",
        "......pkkplllpkkp......",
        "......skkkpppkkks......",
        ".......pkkkkkkkp.......",
        ".......rBpppppBr.......",
        "......rrBrrrrrBrr......",
        ".....rrByBBBBByBrr.....",
        "....cwwBBBBBBBBBwwc....",
        "....cwc.aBBBBBa.cwc....",
        "........BBa.aBB........",
        "......tttta.atttt......",
        "......ggggg.ggggg......",
    ]
    private static let flying = [
        "..................wwwc.",
        ".....hrrrrrd.....wwwwc.",
        "....hrrrwwwwd....cwwcc.",
        "...hrrrwrrwrrd...dccd..",
        "...rrrrwrwrwrd...rrrd..",
        "..drrrrrrrrrrrr.rrrd...",
        "...bbbbbpskkppksrrd....",
        "..spbbpppwippwisrd.....",
        "..spbpppkwiplllp.......",
        "...bpppkkkppppps.......",
        "....bpppkkkkkkkp.......",
        ".....rrppkkppp...tttg..",
        "...rrrBrrrrBr..BBtttg..",
        ".cwwrrByBBByBBBBBtttg..",
        "wwwwd.aBBBBBBBBa..ggg..",
        "cwc....aBBBBBa.........",
        ".......aaBBBa..........",
        "....ttgBBBa............",
        "....ttgaa..............",
        ".....ggg...............",
    ]
    private static let ink: [Character: Color] = [
        "h": 0xFF7662, "r": 0xFA212E, "d": 0xB40F24, // cap and shirt
        "p": 0xFFB77D, "s": 0xE7804B, "l": 0xFFDC9D, "i": 0x124898,
        "b": 0x76361E, "k": 0x291822, "w": 0xFFFFFF, "c": 0xBDCDE3,
        "B": 0x2876FF, "a": 0x1944BC, "y": 0xFFDF34, "t": 0xC56C38, "g": 0x874325,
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

    var jump: HeroJump
    var previewElapsed: TimeInterval?
    var availableHeight: CGFloat
    var hasNotch: Bool

    var body: some View {
        Group {
            if let previewElapsed {
                sprite(elapsed: previewElapsed)
            } else if jump == .rest {
                sprite(elapsed: -1)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { tick in
                    sprite(elapsed: jump.elapsed(at: tick.date))
                }
            }
        }
        .frame(width: hasNotch ? Tokens.Pixel.ear : Tokens.Pixel.heroWidth, height: availableHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func sprite(elapsed: TimeInterval) -> some View {
        Canvas { context, size in
            // The last column of the flying pose is transparent. Fit the 22 visible columns
            // and leave space for a 3 pt rise and a Retina pixel above the raised glove.
            let flightWidth: CGFloat = 22
            let room = size.height - Tokens.Pixel.minimumLift
            let height = hasNotch ? Self.standing.count : min(Self.standing.count, Int(room))
            let unit = hasNotch ? min(size.width / flightWidth, (room - Tokens.Pixel.heroTopInset) / CGFloat(height)) : 1
            guard unit > 0 else { return }
            let headroom = Int(size.height - CGFloat(height) * unit - Tokens.Pixel.heroTopInset)
            let pose = Pose.sample(elapsed, headroom: max(0, headroom))
            let rows = pose.lift > 0 ? Self.flying : Self.standing
            let drawn = height - pose.squash
            guard drawn > 1 else { return }
            // Fold the knees and torso first. Uniform scaling loses the eyes, cap badge and buttons.
            let folds = [17, 12, 16, 0, 8, 11, 6, 3, 10].prefix(rows.count - drawn)
            let columns = pose.lift > 0 ? flightWidth : CGFloat(Self.standing[0].count)
            let left = hasNotch ? (size.width - columns * unit) / 2 : 0
            let top = size.height - CGFloat(drawn) * unit - CGFloat(pose.lift)
            context.translateBy(x: left, y: top)
            context.scaleBy(x: unit, y: unit)
            var y = 0
            for (index, row) in rows.enumerated() where !folds.contains(index) {
                for (x, pixel) in row.enumerated() {
                    guard let color = Self.ink[pixel] else { continue }
                    context.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)), with: .color(color),
                                 style: FillStyle(antialiased: false))
                }
                y += 1
            }
        }
    }
}
