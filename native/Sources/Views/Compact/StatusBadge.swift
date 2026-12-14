import SwiftUI

/// The question loops while it is pending. Failure and success have finite timelines.
struct StatusBadge: View {
    let status: ThreadStrip.Status
    let animate: Bool
    let start: Date?
    let previewElapsed: TimeInterval?

    private static let shake: [CGFloat] = [0, -2, 2, 0, -1, 1, 0]

    var body: some View {
        if !animate || CompactEnv.isOffscreen {
            symbol(at: animate ? previewElapsed : nil)
        } else if let start {
            if status == .request {
                TimelineView(.animation(minimumInterval: 1.0 / 24)) { tick in
                    symbol(at: tick.date.timeIntervalSince(start))
                }
            } else {
                let end = max(Tokens.Pixel.checkDraw, Double(Self.shake.count - 1) * Tokens.Pixel.shakeStep)
                // Keep the settled pose for two ticks. AppKit can coalesce the very last update.
                let last = Int(ceil(end * 30)) + 1
                let frames = (0...last).map { start.addingTimeInterval(Double($0) / 30) }
                TimelineView(.explicit(frames)) { tick in
                    symbol(at: tick.date.timeIntervalSince(start))
                }
                .id(start)
            }
        } else {
            symbol(at: nil)
        }
    }

    @ViewBuilder private func symbol(at seconds: TimeInterval?) -> some View {
        let elapsed = max(0, seconds ?? 0)
        switch status {
        case .request:
            let phase = elapsed.truncatingRemainder(dividingBy: Tokens.Pixel.questionPeriod)
            let t = min(1, phase / Tokens.Pixel.questionHop)
            Self.question.offset(y: 2 - (16 * t * (1 - t)).rounded())
        case .failed:
            let step = min(Self.shake.count - 1, Int(elapsed / Tokens.Pixel.shakeStep))
            Self.failure.offset(x: Self.shake[step])
        case .done:
            let progress = seconds == nil ? 1 : min(1, elapsed / Tokens.Pixel.checkDraw)
            Self.check.mask(alignment: .leading) {
                Rectangle().frame(width: (Self.check.width * progress).rounded())
            }
        case .working:
            EmptyView()
        }
    }

    private static let question = PixelArt(rows: [
        "..++++++++++++++++..",
        "..################..",
        "+######@@@@@@#######",
        "+######@@@@@@@@#####",
        "+####@@@@@@@@@@#####",
        "+####@@@####@@@#####",
        "+####@@@####@@@#####",
        "+#########@@@@@#####",
        "+#######@@@@@#######",
        "+#######@@@#########",
        "+#######@@@#########",
        "+###################",
        "########@@@#########",
        "########@@@#########",
        "--######@@@#######--",
        "--################--",
        "..---#####--------..",
        "..---#####--------..",
        ".....###--..........",
        ".....###--..........",
        ".....---............",
        ".....---............",
    ], ink: Tokens.Pixel.questionInk, pixelSize: Tokens.Pixel.badgePixelSize)

    private static let failure = PixelArt(rows: [
        ".........++++.........",
        ".........####.........",
        ".........####.........",
        ".......++######.......",
        ".......########.......",
        ".......##@@@@##.......",
        ".....++##@@@@####.....",
        ".....####@@@@####.....",
        ".....####@@@@####.....",
        "...######@@@@######...",
        "...######@@@@######...",
        "...######@@@@######...",
        ".####################.",
        ".####################.",
        ".########@@@@########.",
        "#########@@@@#########",
        "#########@@@@#########",
        "######################",
        "----------------------",
        "----------------------",
    ], ink: Tokens.Pixel.failureInk, pixelSize: Tokens.Pixel.badgePixelSize)

    private static let check = PixelArt(rows: [
        "..................+++.",
        "..................###.",
        "................++###.",
        "................#####.",
        "..............#######.",
        "..............#######.",
        "............#######--.",
        "............#######--.",
        "#+++......#######--...",
        "####......#######--...",
        "######..#######--.....",
        "######..#######--.....",
        "--###########--.......",
        "--###########--.......",
        "..--#######--.........",
        "..--#######--.........",
        "....--###--...........",
        "....--###--...........",
        "......---.............",
        "......---.............",
    ], ink: Tokens.Pixel.checkInk, pixelSize: Tokens.Pixel.badgePixelSize)
}
