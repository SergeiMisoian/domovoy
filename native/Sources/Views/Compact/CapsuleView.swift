import SwiftUI

// D9 Капсула (SPEC §4.10): the chosen screen has no notch (external display, lid closed). Never a fake notch:
// a detached 26 pt pill 6 pt below the menu bar, centred, radius 13 — left-ear content · 1 pt divider (white 14 %)
// · right-ear content, hugging the content (44–240). While an alert shows it grows to 240 with the request's title.
// Under it, the peek, alert, toast, digest, panel and card render as detached cards: same widths, radius 18, 6 pt
// below the capsule, no neck (`DetachedCard`).

struct CapsuleView: View {
    let mode: Presentation
    @Environment(Presenter.self) private var presenter

    @Environment(Store.self) private var store
    @Environment(Strings.self) private var strings
    @Environment(\.stageAccessibility) private var a11y

    var body: some View {
        let ears = store.snap.ears
        let title = alertTitle
        let right = store.settings.showWork == .hover && mode == .capsule ? RightEar.none : ears.right
        HStack(spacing: 8) {
            EarLeftContent(left: ears.left, rightHasContent: true)
            if let title {
                Text(title)
                    .compactStyle(Tokens.Typography.bandLabel)
                    .foregroundStyle(Tokens.Palette.textPrimary.color)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if right != .none || ears.quiet {
                Rectangle().fill(Tokens.Palette.capsuleDivider.color).frame(width: 1, height: 12)
                EarRightContent(right: right, quiet: ears.quiet)
            }
        }
        .padding(.horizontal, Tokens.Space.capsuleInset + 4)
        .frame(height: Tokens.Geometry.capsuleHeight)
        .frame(width: title != nil ? Tokens.Geometry.capsuleMaxWidth : nil)
        .frame(minWidth: Tokens.Geometry.capsuleMinWidth, maxWidth: Tokens.Geometry.capsuleMaxWidth)
        .opacity(CompactEnv.isStale(store) ? 0.4 : 1)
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
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(EarsView.accessibilityLabel(store: store, strings: strings))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { presenter.clickEars() }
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
