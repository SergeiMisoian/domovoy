import AppKit
import SwiftUI

/// Shared compact content for the hardware notch and the floating capsule. The fixed rectangle is the target.
/// StageCoordinator uses the same mapping when the hot zone owns the click.
struct EarsView: View {
    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(Strings.self) private var strings
    @Environment(\.stageGeometry) private var geometry

    var body: some View {
        let notch = geometry.hasNotch
        let width = notch ? geometry.notch.width + 2 * Tokens.Pixel.ear : Tokens.Pixel.capsuleWidth
        let height = notch ? geometry.notch.height : Tokens.Geometry.capsuleHeight
        let line = geometry.stripFrame
        let band = notch ? line.height : 0
        let top = notch ? 0 : geometry.menuBar + Tokens.Geometry.capsuleGap
        let animate = presenter.motionAllowed
        let stale = store.conn.isStale
        ZStack(alignment: .bottom) {
            PixelHero(jump: CompactEnv.isOffscreen ? .rest : presenter.heroJump,
                      previewElapsed: animate ? presenter.previewElapsed : nil,
                      availableHeight: height - (notch ? 1 : Tokens.Pixel.capsuleBand))
                .opacity(stale ? 0.4 : 1)
                .offset(x: notch ? -(geometry.notch.width + Tokens.Pixel.ear) / 2 : 0)
                .padding(.bottom, notch ? band + 1 : Tokens.Pixel.capsuleBand)
            if !store.signal.isEmpty && line.height > 0 {
                ThreadLine(strips: store.signal.strips, animate: animate && !CompactEnv.isOffscreen)
                    .frame(width: line.width, height: line.height)
                    .padding(.leading, line.minX - (geometry.stageCx - width / 2))
                    .frame(width: width, alignment: .leading)
                    .padding(.bottom, geometry.compactBottom - line.maxY)
            }
        }
        .frame(width: width, height: height + band, alignment: .bottom)
        .overlay(alignment: .trailing) {
            if notch, let status = store.signal.primaryStatus {
                Group {
                    if status == .working {
                        WorkDots(animate: animate, previewElapsed: presenter.previewElapsed)
                    } else {
                        StatusBadge(status: status, animate: presenter.badgeMotionAllowed,
                                    start: presenter.badgeStart, previewElapsed: presenter.previewElapsed)
                            .offset(Tokens.Pixel.badgeOffset)
                            .scaleEffect(min(1, height / Tokens.Pixel.ear))
                    }
                }
                .frame(width: Tokens.Pixel.ear)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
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

/// A decorative activity cue inside the existing right pad. The strips still own all thread selection.
private struct WorkDots: View {
    let animate: Bool
    let previewElapsed: TimeInterval?

    var body: some View {
        if animate && !CompactEnv.isOffscreen {
            TimelineView(.animation(minimumInterval: 1.0 / 15)) { tick in
                dots(at: tick.date.timeIntervalSinceReferenceDate)
            }
        } else {
            dots(at: animate ? previewElapsed : nil)
        }
    }

    private func dots(at seconds: TimeInterval?) -> some View {
        HStack(spacing: Tokens.Pixel.dotGap) {
            ForEach(0..<Tokens.Pixel.dotCount, id: \.self) { index in
                Rectangle()
                    .fill(Tokens.Pixel.workSilver.color)
                    .frame(width: Tokens.Pixel.dotSize, height: Tokens.Pixel.dotSize)
                    .opacity(opacity(index, at: seconds))
            }
        }
    }

    private func opacity(_ index: Int, at seconds: TimeInterval?) -> Double {
        guard let seconds else { return 1 }
        let phase = seconds / Tokens.Pixel.dotPeriod - Double(index) / Double(Tokens.Pixel.dotCount)
        let wave = (1 + cos(phase * 2 * .pi)) / 2
        let minimum = Tokens.Pixel.dotMinOpacity
        return minimum + (1 - minimum) * wave * wave
    }
}
