import SwiftUI

// StageRoot (WP-5, SPEC §3.2, §4, §10.14): composes every presentation inside ONE NotchShape — the silhouette
// morphs (compact ⇄ neck ⇄ shoulders), the content inside it changes. It reads Store, Presenter and Strings from the
// environment and the geometry from `\.stageGeometry`; the shell hosts it in `StageHost`.
//
// Sizing: the ShapeSpec comes from the shell (`StageLayout.spec`, WP-3). For the neck surfaces its height is taken
// from the stage's own layout pass — `StageSilhouetteLayout` measures the content and sizes the silhouette in the
// same pass — so the silhouette is exact on the first frame (live and in `--render`), with no fallback-then-jump.
// The content still reports its height through `StageContentHeightKey` (the shell keeps it per presentation for
// hit-testing); panel and card heights are the shell's (WP-6 reports them).
//
// Motion (§4.16): the presenter changes `mode` inside `withAnimation` with the §4.16 curve, so the silhouette morphs
// and the content here only declares its insertion (text rises 6 pt and fades in after 90 ms). The nod is
// `Presenter.nod`; a toast folds its ✓ into the sign's ear (the right one) by matchedGeometry; Reduce Motion →
// crossfades.
// Capsule mode (no notch): the capsule plus detached cards under it (§4.10).

struct StageRoot: View {
    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(\.stageGeometry) private var geometry
    @Environment(\.stageAccessibility) private var a11y

    @Namespace private var namespace
    /// The presentation before the current one (for the toast fold's first frame).
    @State private var previous: Presentation = .dormant
    /// The toast's ✓ is landing in the right ear (where the sign is).
    @State private var folding = false
    /// The stage outlives the ears, leash and capsule. Deliver the trigger after a new surface has mounted.
    @State private var playback = BaronReaction()

    var body: some View {
        let mode = presenter.mode
        let ear = StageLayout.earWidth(for: store)
        Group {
            if geometry.hasNotch {
                notchStage(mode, ear: ear)
            } else {
                capsuleStage(mode)
            }
        }
        .frame(width: Tokens.Geometry.stageWidth, alignment: .top)
        .environment(\.earWidth, ear)
        .environment(\.colorScheme, .dark)
        .onAppear { previous = mode }
        .onChange(of: presenter.baronReaction) { _, event in
            // No onAppear replay when a panel closes. Newly inserted animators see a change from their initial value.
            playback = event
        }
        .onChange(of: presenter.mode) { old, new in modeChanged(from: old, to: new) }
    }

    private var reduceMotion: Bool { CompactEnv.reduceMotion(a11y, presenter) }

    /// The ✓ ghost shows from the very frame the toast leaves (so matchedGeometry pairs it with the toast's ✓) until
    /// it has landed.
    private var foldGhost: Bool {
        guard !reduceMotion else { return false }
        if folding { return true }
        if case .toast = previous, presenter.mode.isCompact { return true }
        return false
    }

    private func modeChanged(from old: Presentation, to new: Presentation) {
        previous = new
        guard case .toast = old, new.isCompact, !reduceMotion, !CompactEnv.isOffscreen else { return }
        folding = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(Tokens.Motion.toastFold.response * 1000)))
            withAnimation(.easeOut(duration: Tokens.Motion.glyphCrossfade)) { folding = false }
        }
    }

    // MARK: - Notch screens

    @ViewBuilder
    private func notchStage(_ mode: Presentation, ear: CGFloat) -> some View {
        let spec = silhouetteSpec(mode, ear: ear)
        StageSilhouetteLayout(contentTop: contentTop(mode, spec: spec), fixedHeight: fixedHeight(mode, spec: spec)) {
            silhouette(mode, spec: spec)
            content(for: mode, spec: spec)
        }
        .overlay(alignment: .top) {
            if showsEars(mode) {
                EarsView(signal: mode.signal(in: store), foldGhost: foldGhost,
                         namespace: namespace, reaction: playback)
                    .transition(.asymmetric(
                        insertion: .opacity.animation(reduceMotion ? .easeOut(duration: Tokens.Motion.reducedCrossfade)
                            : .easeOut(duration: Tokens.Motion.earsContentFade).delay(Tokens.Motion.earsContentDelay)),
                        removal: .opacity.animation(.easeOut(duration: Tokens.Motion.earsToDormantFadeOut))))
            }
        }
    }

    /// Use the same nod frame as the shell.
    private func silhouetteSpec(_ mode: Presentation, ear: CGFloat) -> ShapeSpec {
        if mode == .nod {
            return .ears(geometry, ear: ear, dip: reduceMotion ? 0 : presenter.nod.dip,
                         leash: StageLayout.leashBand(store: store, mode: mode))
        }
        return StageLayout.spec(for: mode, geometry: geometry, ear: ear, content: 0, store: store, presenter: presenter)
    }

    private func contentTop(_ mode: Presentation, spec: ShapeSpec) -> CGFloat {
        switch mode {
        case .alert, .failure, .toast, .digest, .peek:
            return spec.neckBottom + spec.f + Tokens.Geometry.neckContentTopInset
        case .panel, .card:
            return geometry.bandHeight
        default:
            return spec.height
        }
    }

    /// Compact silhouettes have a known height.
    private func fixedHeight(_ mode: Presentation, spec: ShapeSpec) -> CGFloat? {
        switch mode {
        case .alert, .failure, .toast, .digest, .peek, .panel, .card: return nil
        default: return spec.height
        }
    }

    private func showsEars(_ mode: Presentation) -> Bool {
        switch mode {
        // Up while the signal says anything (a sign, the leash, Тишина, no connection); idle with
        // `showWork = always` they stay up too, so Барон dozes in the left one (WP-3 `showsIdleBaron`).
        case .ears: return !store.restingSignal.isEmpty || presenter.showsIdleBaron
        case .nod, .alert, .failure, .toast, .digest, .peek: return true
        default: return false
        }
    }

    // MARK: Silhouette

    private func silhouette(_ mode: Presentation, spec: ShapeSpec) -> some View {
        let compact = mode.isCompact
        let stale = CompactEnv.isStale(store)
        return ZStack {
            MeasuredNotchShape(spec: spec).fill(Tokens.Palette.black.color)
            if !compact {
                SilhouetteRim(spec: spec, color: rimColor(mode))
            }
            if mode == .nod {
                NodEffect.Glint(spec: spec, nod: presenter.nod)
            }
            if compact && stale && mode != .dormant {
                SilhouetteRim(spec: spec, color: Tokens.Rim.stale, width: Tokens.Rim.staleWidth, dash: Tokens.Rim.staleDash)
            }
        }
        .compositingGroup()
        .shadow(color: compact ? .clear : Tokens.Shadow.color.color, radius: compact ? 0 : Tokens.Shadow.blur / 2,
                y: compact ? 0 : Tokens.Shadow.y)
        .allowsHitTesting(!compact)
        .accessibilityHidden(true)
    }

    /// §3.5: white 9 % (Increase Contrast 30 %), a needs-you alert / card amber 30 %, a dangerous approval coral 45 %.
    private func rimColor(_ mode: Presentation) -> Tokens.RGBA {
        if case .alert(let ids, let index) = mode {
            // The page actually shown (a resolved request is skipped).
            let request = AlertView.page(ids: ids, index: index, store: store).request
            if request?.approval?.isDangerous == true { return Tokens.Rim.danger }
            return a11y.increaseContrast ? Tokens.Rim.highContrast : Tokens.Rim.needsYou
        }
        let rim = StageLayout.rim(for: mode, store: store, increaseContrast: a11y.increaseContrast)
        if a11y.increaseContrast, rim == Tokens.Rim.needsYou { return Tokens.Rim.highContrast }
        return rim
    }

    // MARK: Content

    @ViewBuilder
    private func content(for mode: Presentation, spec: ShapeSpec) -> some View {
        switch mode {
        case .alert, .failure, .toast, .digest, .peek:
            let inset = mode == .peek ? Tokens.Space.peekInset : Tokens.Space.neckInset
            let bottom = mode == .peek ? CompactMetric.peekBottomInset : CompactMetric.neckBottomInset
            neckBody(mode)
                .frame(width: spec.bodyW - 2 * inset, alignment: .topLeading)
                .padding(.bottom, bottom)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: StageContentHeightKey.self,
                                           value: Tokens.Geometry.neckContentTopInset + proxy.size.height)
                })
                .id(mode.layoutKey)
                .transition(.asymmetric(insertion: insertion, removal: .identity))
        case .panel(let lane, let selection):
            PanelView(lane: lane, selection: selection)
                .frame(width: spec.bodyW, alignment: .top)
                .transition(.asymmetric(insertion: insertion, removal: .identity))
        case .card(let target):
            CardView(target: target)
                .frame(width: spec.bodyW, alignment: .top)
                .id(mode.layoutKey)
                .transition(.asymmetric(insertion: cardInsertion, removal: .identity))
        case .dormant, .ears, .nod, .capsule:
            EmptyView()
        }
    }

    @ViewBuilder
    private func neckBody(_ mode: Presentation) -> some View {
        switch mode {
        case .alert(let ids, let index): AlertView(ids: ids, index: index)
        case .failure(let id): FailureAlertView(transientId: id)
        case .toast(let id): ToastView(transientId: id, namespace: namespace)
        case .digest(let id): DigestView(transientId: id)
        case .peek: PeekView()
        default: EmptyView()
        }
    }

    /// Text rises 6 pt and fades in over 180 ms after a 90 ms delay (§4.16); Reduce Motion: a 150 ms crossfade.
    private var insertion: AnyTransition {
        if reduceMotion { return .opacity.animation(.easeOut(duration: Tokens.Motion.reducedCrossfade)) }
        return AnyTransition.opacity.combined(with: .offset(y: Tokens.Motion.textRise))
            .animation(.easeOut(duration: Tokens.Motion.textFade).delay(Tokens.Motion.textDelay))
    }

    /// Панель ↔ Карточка: content crossfade 160 ms with scale 0.98 → 1.
    private var cardInsertion: AnyTransition {
        if reduceMotion { return .opacity.animation(.easeOut(duration: Tokens.Motion.reducedCrossfade)) }
        return AnyTransition.opacity.combined(with: .scale(scale: Tokens.Motion.cardScaleFrom, anchor: .top))
            .animation(.easeOut(duration: Tokens.Motion.cardCrossfade))
    }

    // MARK: - Capsule screens (no notch, §4.10)

    @ViewBuilder
    private func capsuleStage(_ mode: Presentation) -> some View {
        VStack(spacing: Tokens.Geometry.detachedGap) {
            if presenter.capsuleVisible {
                CapsuleView(mode: mode, reaction: playback)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: StageCapsuleWidthKey.self, value: proxy.size.width)
                    })
                    .transition(.opacity.animation(.easeOut(duration: Tokens.Motion.earsContentFade)))
            }
            detachedBody(mode)
        }
        .padding(.top, geometry.menuBar + Tokens.Geometry.capsuleGap)
        .frame(width: Tokens.Geometry.stageWidth, alignment: .top)
    }

    @ViewBuilder
    private func detachedBody(_ mode: Presentation) -> some View {
        switch mode {
        case .alert, .failure, .toast, .digest, .peek:
            DetachedCard(rim: rimColor(mode), inset: Tokens.Space.detachedInset) {
                neckBody(mode)
            }
            .id(mode.layoutKey)
            .transition(.asymmetric(insertion: insertion, removal: .identity))
        case .panel, .card:
            let spec = StageLayout.spec(for: mode, geometry: geometry, ear: 0, content: 0, store: store, presenter: presenter)
            let cap = min(Tokens.Geometry.panelMaxHeight, geometry.screen.visibleFrame.height - Tokens.Geometry.panelBottomClearance - ShapeSpec.detachedTop(geometry) + geometry.menuBar)
            DetachedCard(width: spec.bodyW, rim: rimColor(mode), inset: 0) {
                Group {
                    if case .panel(let lane, let selection) = mode {
                        PanelView(lane: lane, selection: selection)
                    } else if case .card(let target) = mode {
                        CardView(target: target)
                    }
                }
                .frame(width: spec.bodyW, alignment: .top)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxHeight: max(0, cap), alignment: .top)
                .fixedSize(horizontal: false, vertical: true)
                .clipped()
            }
            .id(mode.layoutKey)
            .transition(.asymmetric(insertion: cardInsertion, removal: .identity))
        default:
            EmptyView()
        }
    }
}

// MARK: - Layout: the silhouette sized by its content in one pass

/// Two children: [silhouette, content]. The content is placed `contentTop` below the top edge, centred; the
/// silhouette gets the full stage width and `fixedHeight`, or `contentTop` + the content's measured height.
struct StageSilhouetteLayout: Layout {
    var contentTop: CGFloat
    var fixedHeight: CGFloat?
    var width: CGFloat = Tokens.Geometry.stageWidth

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: width, height: height(subviews))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let silhouette = subviews.first else { return }
        silhouette.place(at: bounds.origin, anchor: .topLeading,
                         proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
        for content in subviews.dropFirst() {
            let size = content.sizeThatFits(.unspecified)
            content.place(at: CGPoint(x: bounds.midX, y: bounds.minY + contentTop), anchor: .top,
                          proposal: ProposedViewSize(size))
        }
    }

    private func height(_ subviews: Subviews) -> CGFloat {
        if let fixedHeight { return fixedHeight }
        let content = subviews.dropFirst().map { $0.sizeThatFits(.unspecified).height }.max() ?? 0
        return contentTop + content
    }
}
