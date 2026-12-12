import AppKit
import SwiftUI

// D9 Капсула (SPEC §4.10): the chosen screen has no notch (external display, lid closed). Never a fake notch:
// a detached 26 pt pill 6 pt below the menu bar, centred, radius 13 — Барон · the sign and its number · 1 pt divider
// (white 14 %) · work, when the sign is not work itself — hugging the content (44–240). While an alert shows it
// grows to 240 with the request's title. There is no leash here: a pinned thread in flight is the small bar under
// the work count, and Барон looks down at it. Барон's half opens the list, the rest the sign's target.
// Under it, the peek, alert, toast, digest, panel and card render as detached cards: same widths, radius 18, 6 pt
// below the capsule, no neck (`DetachedCard`).

struct CapsuleView: View {
    let mode: Presentation
    let reaction: BaronReaction
    @Environment(Presenter.self) private var presenter

    @Environment(Store.self) private var store
    @Environment(Strings.self) private var strings
    @Environment(\.stageAccessibility) private var a11y

    /// Барон in the pill.
    static let baronSize: CGFloat = 18

    /// Work has its own place beside a sign that outranks it.
    static func showsWorkBeside(_ signal: WorkSignal) -> Bool {
        guard signal.working > 0 else { return false }
        switch signal.sign {
        case .work, .stalled, .none: return false
        default: return true
        }
    }

    /// The capsule's two targets by x from its left edge: Барон's end → the list, the rest → the sign.
    static func zone(atX x: CGFloat) -> CompactZone {
        x <= Tokens.Space.capsuleInset + 4 + baronSize + 4 ? .baron : .status
    }

    var body: some View {
        let stale = CompactEnv.isStale(store)
        let signal = mode.signal(in: store)
        let title = alertTitle
        let lively = EarsView.lively(store: store, presenter: presenter, a11y: a11y)
        let pose = BaronPose.make(for: signal, idle: false, attentive: lively && presenter.pointerAt != nil)
        HStack(spacing: 8) {
            BaronView(pose: pose, size: Self.baronSize, flapSerial: reaction.result,
                      nudgeSerial: reaction.request, lively: lively, frozen: presenter.baronFrame)
                .opacity(stale ? 0.4 : 1)
            if signal.sign != .none || signal.quiet {
                SignContent(signal: signal)
                    .overlay(alignment: .bottom) { pinnedBar(Self.signIsWork(signal) && signal.leash.hasPinned) }
            }
            if let title {
                Text(title)
                    .compactStyle(Tokens.Typography.bandLabel)
                    .foregroundStyle(Tokens.Palette.textPrimary.color)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if Self.showsWorkBeside(signal) {
                Rectangle().fill(Tokens.Palette.capsuleDivider.color).frame(width: 1, height: 12)
                workBeside(signal)
            }
        }
        .padding(.horizontal, Tokens.Space.capsuleInset + 4)
        .frame(height: Tokens.Geometry.capsuleHeight)
        .frame(width: title != nil ? Tokens.Geometry.capsuleMaxWidth : nil)
        .frame(minWidth: Tokens.Geometry.capsuleMinWidth, maxWidth: Tokens.Geometry.capsuleMaxWidth)
        .background {
            Capsule(style: .continuous).fill(a11y.reduceTransparency ? Color.black : Tokens.Palette.detached.color)
                .overlay(Capsule(style: .continuous).strokeBorder(
                    CompactEnv.isStale(store) ? Tokens.Rim.stale.color : Tokens.Palette.capsuleDivider.color,
                    style: StrokeStyle(lineWidth: CompactMetric.detachedKeyLine,
                                       dash: CompactEnv.isStale(store) ? Tokens.Rim.staleDash : [])))
                .shadow(color: CompactMetric.capsuleShadow.color, radius: CompactMetric.capsuleShadowBlur / 2,
                        y: CompactMetric.capsuleShadowY)
        }
        .fixedSize()
        // With a detached surface open the stage sits above the hot zone and receives the tap itself.
        .contentShape(Capsule())
        .gesture(SpatialTapGesture().onEnded { tap in
            presenter.clickCompact(Self.zone(atX: tap.location.x), command: NSEvent.modifierFlags.contains(.command))
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EarsView.accessibilityLabel(store: store, strings: strings))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { presenter.clickCompact(.status) }
        .accessibilityAction(named: Text(strings.t("a11y.baron"))) { presenter.clickCompact(.baron) }
    }

    /// The ring and the working count beside a higher sign; a 2 pt bar under them when a pinned thread is in flight.
    private func workBeside(_ signal: WorkSignal) -> some View {
        var work = signal
        work.sign = isStalled ? .stalled : .work(progress: workProgress)
        work.count = signal.working
        return SignContent(signal: work)
            .overlay(alignment: .bottom) { pinnedBar(signal.leash.hasPinned) }
    }

    static func signIsWork(_ signal: WorkSignal) -> Bool {
        switch signal.sign {
        case .work, .stalled: return true
        default: return false
        }
    }

    /// The capsule's stand-in for the thick stroke: a 2 pt bar under the work count while a pinned thread is in flight.
    @ViewBuilder
    private func pinnedBar(_ shown: Bool) -> some View {
        if shown {
            Capsule().fill(Tokens.Leash.done.color)
                .frame(height: Tokens.Leash.thick)
                .offset(y: Tokens.Leash.thick + 2)
                .accessibilityHidden(true)
        }
    }

    private var isStalled: Bool {
        if case .stalled = store.ears.right { return true }
        return false
    }

    private var workProgress: Double? {
        if case .work(_, let progress) = store.ears.right { return progress }
        return nil
    }

    /// The request title while an alert shows (presenting mode redacts it).
    private var alertTitle: String? {
        guard case .alert(let ids, let index) = mode, let request = AlertView.page(ids: ids, index: index, store: store).request
        else { return nil }
        return CompactCopy.title(request.title, project: request.project, presenting: store.snap.state.presenting,
                                 strings: strings)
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
