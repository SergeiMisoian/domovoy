import SwiftUI

// D1 Ушки (SPEC §4.2): two static ears beside the hardware notch, one unit of the same width E.
// Left «вам»: L1 oldest request kind + total (amber) > L2 failed roots (coral) > L3 unread done (mint glyph, white
// count) > L4 Барон (BaronView) when only the right ear has content, or idle (`Presenter.showsIdleBaron`, dozing).
// Right «работа»: R1 static ring + running families (white 62 %) > R2 hourglass when every running family is silent >
// R3 empty, or R4 Барон when only the left ear is occupied (live, notch, showWork always, no quiet / fuel / fold).
// Modifiers: Тишина (moon instead of the ring), the fuel line (2 pt bar, no extra width), Нет связи (glyphs at 40 %; the dashed rim is the stage's).
// Nothing here loops: only numeric transitions and a 180 ms glyph cross-fade when a value changes.

struct EarsView: View {
    /// `showWork = hover` hides the right ear in D1 but not in the peek or the neck.
    var showsWork = true
    /// The toast's ✓ is landing in the left ear (matchedGeometry fold, §4.5).
    var foldGhost = false
    var namespace: Namespace.ID?

    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(Strings.self) private var strings
    @Environment(\.stageGeometry) private var geometry
    @Environment(\.earWidth) private var earWidth
    @Environment(\.stageAccessibility) private var a11y
    @State private var displayedLeft: LeftEar?

    var body: some View {
        let ears = store.ears
        let right = showsWork ? ears.right : .none
        // Hover opens the peek: that is the petting.
        // Idle (`showsIdleBaron`): dozes in the left ear in .ears / .peek;
        // the peek then drops its own Барон. Not over a landing ✓ in .ears.
        // The calm peek seats its own Барон, so no ear Барон duplicates it.
        // Only the left ear busy, right free and live: he sits on the right.
        let peeking = presenter.mode == .peek
        let earsOrPeek = presenter.mode == .ears || peeking
        let calmPeek = peeking && store.peekRows().rows.isEmpty
        let idle = presenter.showsIdleBaron
        let idleSits = idle && earsOrPeek && !(foldGhost && presenter.mode == .ears)
        let baronSits = idleSits || ((right != .none || ears.quiet) && !calmPeek)
        let still = CompactEnv.isStale(store) || ears.quiet || store.snap.state.presenting
        let mood: BaronView.Mood = (ears.quiet || (idle && !peeking))
            ? .dozing
            : ((peeking && !still) ? .petted : .calm)
        let flaps = !still && !CompactEnv.reduceMotion(a11y, presenter) && !a11y.lowPower
        let fuelLit = ears.fuel.map { $0 != .unknown } ?? false
        let baronRight = ears.left != .none && right == .none && !ears.quiet && !fuelLit && !foldGhost
            && earsOrPeek && !calmPeek && store.settings.showWork == .always
            && store.hasSnapshot && store.conn.isLive && geometry.hasNotch
            && !presenter.away && !store.presenting
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            EarLeftContent(left: displayedLeft ?? ears.left, rightHasContent: baronSits, foldGhost: foldGhost,
                           namespace: namespace, baron: mood,
                           baronFlaps: flaps)
                .padding(.trailing, Tokens.Geometry.earInsetNotch)
                .frame(width: earWidth, height: geometry.notch.height, alignment: .trailing)
            Color.clear.frame(width: geometry.notch.width, height: geometry.notch.height)
            EarRightContent(right: right, quiet: ears.quiet, baron: baronRight ? mood : nil, baronFlaps: flaps)
                .padding(.leading, Tokens.Geometry.earInsetNotch)
                .frame(width: earWidth, height: geometry.notch.height, alignment: .leading)
                .overlay(alignment: .top) { fuelLine(ears.fuel) }
            Spacer(minLength: 0)
        }
        .frame(width: Tokens.Geometry.stageWidth, height: geometry.notch.height)
        .opacity(CompactEnv.isStale(store) ? 0.4 : 1)
        .onChange(of: ears.left, initial: true) { _, value in
            if !presenter.nod.atBottom && !foldGhost { displayedLeft = value }
        }
        .onChange(of: presenter.nod.atBottom) { _, dipping in
            if !dipping { displayedLeft = store.ears.left }
        }
        .onChange(of: foldGhost) { _, flying in
            if !flying { displayedLeft = store.ears.left }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.accessibilityLabel(store: store, strings: strings))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { presenter.clickEars() }
    }

    /// 2 pt bar at y = N.h − 4, width E − 12, radius 1; amber ≥ 85 %, coral ≥ 95 %. Adds no width.
    @ViewBuilder
    private func fuelLine(_ fuel: Fuel?) -> some View {
        if let fuel, fuel != .unknown {
            RoundedRectangle(cornerRadius: Tokens.Geometry.fuelHeight / 2, style: .continuous)
                .fill((fuel == .coral ? Tokens.Palette.coral : Tokens.Palette.amber).color)
                .frame(width: max(0, earWidth - 2 * Tokens.Geometry.fuelSideInset), height: Tokens.Geometry.fuelHeight)
                .padding(.top, geometry.notch.height - Tokens.Geometry.fuelBottomInset)
                .transition(.opacity)
                .accessibilityHidden(true)
        }
    }

    // MARK: VoiceOver (§7.9): «Домовой: 2 запроса ждут ответа; в работе 3 треда»

    @MainActor
    static func accessibilityLabel(store: Store, strings: Strings) -> String {
        var label = store.earsAccessibilityLabel
        if CompactEnv.isStale(store) {
            label += "; " + strings.t("conn.stale", ["time": store.dataAt.map { Format.clock($0) } ?? "—"])
        }
        return label
    }
}

// MARK: - Left «вам» (shared by the ears and the capsule)

struct EarLeftContent: View {
    let left: LeftEar
    var rightHasContent: Bool
    var foldGhost = false
    var namespace: Namespace.ID?
    /// L4: Барон's pose and whether petting may flap his ears.
    var baron: BaronView.Mood = .calm
    var baronFlaps = false

    var body: some View {
        HStack(spacing: Tokens.Geometry.earGlyphGap) {
            switch left {
            case .needs(let glyph, let n):
                glyphSlot(Tokens.State.request(glyph).symbol ?? "", color: Tokens.Palette.amber, isDone: false)
                EarCount(n: n, color: Tokens.Palette.amber)
            case .failed(let n):
                glyphSlot(Tokens.State.failed.symbol ?? "", color: Tokens.Palette.coral, isDone: false)
                EarCount(n: n, color: Tokens.Palette.coral)
            case .done(let n):
                glyphSlot(Tokens.State.done.symbol ?? "", color: Tokens.Palette.mint, isDone: true)
                EarCount(n: n, color: Tokens.Palette.work)
                    .offset(y: foldGhost ? -1 : 0)
                    .animation(.easeOut(duration: Tokens.Motion.counts), value: foldGhost)
            case .none:
                ZStack {
                    if rightHasContent {
                        BaronView(mood: baron, size: BaronView.earSize, flaps: baronFlaps)
                            .transition(.opacity.animation(.easeOut(duration: Tokens.Motion.glyphCrossfade)))
                    }
                    ghost
                }
            }
        }
        .fixedSize()
    }

    private func glyphSlot(_ symbol: String, color: Tokens.RGBA, isDone: Bool) -> some View {
        ZStack {
            EarGlyph(symbol: symbol, color: color)
                .id(symbol)
                .transition(.opacity.animation(.easeOut(duration: Tokens.Motion.glyphCrossfade)))
            if !isDone { ghost }
        }
        .modifier(FoldTarget(active: foldGhost && isDone, namespace: namespace))
        .animation(.easeOut(duration: Tokens.Motion.glyphCrossfade), value: symbol)
    }

    /// The ✓ that flew in from the toast; lands on the real ✓ when L3 shows, else fades on top of the ear.
    @ViewBuilder private var ghost: some View {
        if foldGhost, let namespace {
            EarGlyph(symbol: Tokens.State.done.symbol ?? "", color: Tokens.Palette.mint)
                .matchedGeometryEffect(id: CompactMetric.foldCheckID, in: namespace)
                .animation(Tokens.Motion.toastFold.animation, value: foldGhost)
                .transition(.opacity.animation(.easeOut(duration: Tokens.Motion.glyphCrossfade)))
        }
    }
}

// MARK: - Right «работа»

struct EarRightContent: View {
    let right: RightEar
    let quiet: Bool
    /// R4: Барон in the free right ear while only the left one is occupied (mirrors L4 beside the notch).
    var baron: BaronView.Mood?
    var baronFlaps = false

    var body: some View {
        HStack(spacing: Tokens.Geometry.earGlyphGap) {
            switch right {
            case .work(let n, let progress):
                if quiet { moon } else { CompactRing(progress: progress).transition(.opacity) }
                EarCount(n: n, color: Tokens.Palette.work)
            case .stalled(let n):
                if quiet { moon } else { EarGlyph(symbol: Tokens.State.stalled.symbol ?? "hourglass", color: Tokens.Palette.work) }
                EarCount(n: n, color: Tokens.Palette.work)
            case .none:
                if quiet {
                    moon
                } else if let baron {
                    BaronView(mood: baron, size: BaronView.earSize, flaps: baronFlaps)
                        .transition(.opacity.animation(.easeOut(duration: Tokens.Motion.glyphCrossfade)))
                }
            }
        }
        .fixedSize()
        .animation(.easeOut(duration: Tokens.Motion.glyphCrossfade), value: quiet)
    }

    private var moon: some View {
        Image(systemName: Tokens.State.quiet.symbol ?? "moon.fill")
            .font(.system(size: Tokens.Geometry.moonSize, weight: .semibold))
            .foregroundStyle(Tokens.Palette.quietMoon.color)
            .frame(width: Tokens.Geometry.ringSize, height: Tokens.Geometry.ringSize)
            .transition(.opacity)
    }
}

// MARK: - Atoms

/// An 11 pt state glyph fitted into the ear's glyph box: wide symbols (`checklist`, the form glyph) are scaled down
/// to the box instead of spilling past the ear's outer edge.
struct EarGlyph: View {
    let symbol: String
    let color: Tokens.RGBA

    var body: some View {
        Image(systemName: symbol)
            .resizable()
            .fontWeight(.semibold)
            .scaledToFit()
            .foregroundStyle(color.color)
            .frame(maxWidth: CompactMetric.earGlyphMaxWidth, maxHeight: Tokens.Geometry.earGlyphSize)
            .fixedSize()
    }
}

/// Ear count: SF Pro Rounded 12.5 semibold, monospaced digits, numeric transition (§7.4); «99+» above 99.
struct EarCount: View {
    let n: Int
    let color: Tokens.RGBA

    var body: some View {
        Text(n > 99 ? "99+" : "\(n)")
            .compactStyle(Tokens.Typography.earCount)
            .foregroundStyle(color.color)
            .contentTransition(.numericText(value: Double(n)))
            .animation(.easeOut(duration: Tokens.Motion.counts), value: n)
            .fixedSize()
    }
}

/// When the left ear shows L3, the real ✓ is the fold's landing spot.
private struct FoldTarget: ViewModifier {
    let active: Bool
    let namespace: Namespace.ID?

    func body(content: Content) -> some View {
        if active, let namespace {
            content.matchedGeometryEffect(id: CompactMetric.foldCheckID, in: namespace)
        } else {
            content
        }
    }
}
