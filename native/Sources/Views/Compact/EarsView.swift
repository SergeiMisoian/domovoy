import AppKit
import SwiftUI

/// Shared compact content for the hardware notch and the floating capsule. The fixed rectangle is the target.
/// Only the sprite inside it jumps. StageCoordinator uses the same mapping when the hot zone owns the click.
struct EarsView: View {
    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(Strings.self) private var strings
    @Environment(\.stageGeometry) private var geometry

    var body: some View {
        let notch = geometry.hasNotch
        let width = notch ? geometry.notch.width + 2 * Tokens.Pixel.ear : Tokens.Pixel.capsuleWidth
        let height = notch ? geometry.notch.height : Tokens.Geometry.capsuleHeight
        let radius = notch ? Tokens.Geometry.ears.r : Tokens.Geometry.capsuleRadius
        let band = notch ? StageLayout.stripBand(store: store) : 0
        let top = notch ? 0 : geometry.menuBar + Tokens.Geometry.capsuleGap
        let animate = presenter.motionAllowed && !presenter.mode.isOpened
        let stale = store.conn.isStale
        ZStack(alignment: .bottom) {
            PixelHero(start: animate ? presenter.jumpStart : nil,
                      previewElapsed: animate ? presenter.previewElapsed : nil,
                      availableHeight: height - (notch ? 1 : Tokens.Pixel.band))
                .opacity(stale ? 0.4 : 1)
                .offset(x: notch ? -(geometry.notch.width + Tokens.Pixel.ear) / 2 : 0)
                .padding(.bottom, notch ? band + 1 : Tokens.Pixel.band)
            if !store.signal.isEmpty {
                ThreadLine(strips: store.signal.strips, animate: animate && !CompactEnv.isOffscreen)
                    .frame(width: width - 2 * radius)
                    .padding(.bottom, 0.5)
            }
        }
        .frame(width: width, height: height + band, alignment: .bottom)
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { tap in
            let local = CGPoint(x: geometry.stageCx - width / 2 + tap.location.x, y: top + tap.location.y)
            let zone = CompactZone.at(local, geometry: geometry, signal: store.signal)
            presenter.clickCompact(zone, command: NSEvent.modifierFlags.contains(.command))
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityHint(strings.t("a11y.hero"))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { presenter.clickCompact(.hero) }
    }

    private var label: String {
        var text = store.earsAccessibilityLabel
        if store.conn.isStale {
            text += "; " + strings.t("conn.stale", ["time": store.dataAt.map { Format.clock($0) } ?? "—"])
        }
        return text
    }
}
