import SwiftUI

/// Size each cell before rasterization so the compact icons keep hard pixel edges.
struct PixelArt: View {
    let rows: [String]
    let ink: [Character: Color]
    var pixelSize: CGFloat = 1
    var width: CGFloat { CGFloat(rows.first?.count ?? 0) * pixelSize }

    var body: some View {
        Canvas { context, _ in
            context.scaleBy(x: pixelSize, y: pixelSize)
            for (y, row) in rows.enumerated() {
                for (x, pixel) in row.enumerated() {
                    guard let color = ink[pixel] else { continue }
                    context.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)), with: .color(color),
                                 style: FillStyle(antialiased: pixelSize == 1))
                }
            }
        }
        .frame(width: width, height: CGFloat(rows.count) * pixelSize)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
