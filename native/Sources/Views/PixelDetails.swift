import SwiftUI

/// A one-point grid like PixelHero. Fixed-size art never scales with the width of a row.
private struct PixelArt: View {
    let rows: [String]
    let ink: [Character: Color]

    var body: some View {
        Canvas { context, _ in
            for (y, row) in rows.enumerated() {
                for (x, pixel) in row.enumerated() {
                    guard let color = ink[pixel] else { continue }
                    context.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)), with: .color(color))
                }
            }
        }
        .frame(width: CGFloat(rows.first?.count ?? 0), height: CGFloat(rows.count))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A single coin and pipe on the open surface. Neither is a meter or a control.
struct PixelPipe: View {
    @Environment(\.stageAccessibility) private var accessibility

    static var height: CGFloat { CGFloat(rows.count) }
    static var width: CGFloat { CGFloat(rows[0].count) }

    private static let rows = [
        "......oooo......",
        ".....oyyyyo.....",
        "....oywwyaao....",
        "....oywayyao..y.",
        "....oywayyao.ywy",
        "....oyyayyao..y.",
        "....oayyyyao....",
        ".....oaaaao.....",
        "......oooo......",
        "................",
        ".llllllllllllll.",
        "lbwwbgggggggsssd",
        "gbllbgggggggsssd",
        "gblbbgggggggsssd",
        "dddddddddddddddd",
        "..ssssssssssdd..",
        "..gblbgggggssd..",
        "..gblbgggggssd..",
        "..gbbbgggggssd..",
        "..dddddddddddd..",
    ]
    private static let ink: [Character: Color] = [
        "o": 0xD57618, "y": 0xFFDA45, "w": 0xFFF9B8, "g": 0x3BB95D,
        "l": 0xB2FA86, "b": 0x73E369, "s": 0x198349, "d": 0x115439,
        "a": 0xF5A120,
    ].mapValues { Tokens.RGBA(hex: $0).color }

    var body: some View {
        if !accessibility.increaseContrast {
            PixelArt(rows: Self.rows, ink: Self.ink)
        }
    }
}

/// Only question, failure and completion symbols change. Keep the system glyphs for permissions,
/// plans, forms, stalled work and Increase Contrast. Real progress rings have their own views.
struct PixelBadge: ViewModifier {
    let style: Tokens.StateStyle
    @Environment(\.stageAccessibility) private var accessibility

    private static let question = [
        ".++++++++++++.",
        "+############-",
        "+#-########-#-",
        "+####@@@@####-",
        "+###@@##@@###-",
        "+###@@##@@###-",
        "+######@@####-",
        "+#####@@#####-",
        "+#####@@#####-",
        "+############-",
        "+#-###@@###-#-",
        "+#####@@#####-",
        "+###########--",
        ".------------.",
    ]
    private static let failure = [
        "......++......",
        ".....+##-.....",
        ".....+##-.....",
        "....+#@@#-....",
        "....+#@@#-....",
        "...+##@@##-...",
        "...+##@@##-...",
        "..+###@@###-..",
        "..+########-..",
        ".+####@@####-.",
        ".+####@@####-.",
        "+############-",
        "+###########--",
        ".------------.",
    ]
    private static let done = [
        "....++++++....",
        "..++######--..",
        ".+##########-.",
        ".+#######@@#-.",
        "+#######@@@##-",
        "+######@@@###-",
        "+##@##@@@####-",
        "+#@@@@@@#####-",
        "+##@@@@######-",
        "+###@@#######-",
        ".+##########-.",
        ".+##########-.",
        "..--######--..",
        "....------....",
    ]

    private var rows: [String]? {
        switch style {
        case Tokens.State.question: return Self.question
        case Tokens.State.failed: return Self.failure
        case Tokens.State.done: return Self.done
        default: return nil
        }
    }

    func body(content: Content) -> some View {
        if !accessibility.increaseContrast, let rows {
            let c = style.color
            let shine = Tokens.RGBA.white(0.4).over(c).color
            let shade = Tokens.RGBA(0, 0, 0, 0.35).over(c).color
            PixelArt(rows: rows, ink: ["#": c.color, "+": shine, "-": shade, "@": .black])
        } else {
            content
        }
    }
}
