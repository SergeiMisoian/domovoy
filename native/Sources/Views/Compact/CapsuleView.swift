import SwiftUI

struct CapsuleView: View {
    @Environment(Store.self) private var store

    var body: some View {
        EarsView()
            .background(Capsule().fill(.black))
            .overlay {
                if store.conn.isStale {
                    Capsule().strokeBorder(Tokens.Rim.stale.color,
                                           style: StrokeStyle(lineWidth: Tokens.Rim.staleWidth, dash: Tokens.Rim.staleDash))
                }
            }
            .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
    }
}

/// A detached card under the capsule: #0B0B0E at 96 %, a 1 pt key line, radius 18, the D3–D9 shadow.
struct DetachedCard<Content: View>: View {
    @Environment(\.stageAccessibility) private var a11y
    var width: CGFloat = Tokens.Geometry.neckBodyWidth
    var rim: Tokens.RGBA = Tokens.Rim.standard
    var inset: CGFloat = Tokens.Space.detachedInset
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(inset)
            .frame(width: width, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: Tokens.Radius.detached, style: .continuous)
                    .fill(a11y.reduceTransparency ? Color.black : Tokens.Palette.detached.color)
                    .shadow(color: Tokens.Shadow.color.color, radius: Tokens.Shadow.blur / 2, y: Tokens.Shadow.y)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Tokens.Radius.detached, style: .continuous)
                    .strokeBorder(rim.color, lineWidth: CompactMetric.detachedKeyLine)
            }
            // A detached card reports its full height (StageLayout.detachedSpec, hit-testing).
            .background(GeometryReader { proxy in
                Color.clear.preference(key: StageContentHeightKey.self, value: proxy.size.height)
            })
    }
}
