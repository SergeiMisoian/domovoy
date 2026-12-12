import AppKit
import SwiftUI

// D1 Ушки — «Барон на поводке» (SPEC §4.2 as amended by docs/BARON.md): two ears beside the hardware notch, one unit
// of the same width E, and the leash under it.
// Left: Барон (BaronView). His pose is the second layer of the signal; he is the way to the whole list.
// Right: ONE sign and its number (`WorkSignal`), by priority — «×» no connection (no number) > the oldest request's
// kind + requests (amber) > failed roots (coral) > unread results (mint ✓, white count; stays until read) > the
// static ring + working families (white 62 %), the hourglass when every one of them is silent. The number is always
// the count of exactly what the sign names. Signs differ by shape, not by colour.
// Under the notch: the leash (LeashView) — thick strokes for threads pinned in bb, thin ones for background work.
// Modifiers: Тишина (Барон sleeps, the moon instead of the ring), the fuel line (2 pt bar, no extra width), Нет связи
// (Барон turns away at 40 %, the line is torn; the dashed rim is the stage's).
// Nothing here loops. Reactions come from the snapshot's own facts (`Presenter.baronReaction`), each once: a request
// → the head tilts towards the sign and one impulse runs along the leash; a result → two short ear lifts. A near
// pointer moves the pupils only; the pointer on Барон is petting. Off with Тишина, Reduce Motion, Low Power,
// presenting and no connection: the same picture, still.

struct EarsView: View {
    let signal: WorkSignal
    /// The toast's ✓ is landing in the right ear (matchedGeometry fold, §4.5).
    var foldGhost = false
    var namespace: Namespace.ID?

    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(Strings.self) private var strings
    @Environment(\.stageGeometry) private var geometry
    @Environment(\.earWidth) private var earWidth
    @Environment(\.stageAccessibility) private var a11y
    var reaction: BaronReaction

    var body: some View {
        let stale = CompactEnv.isStale(store)
        let peeking = presenter.mode == .peek
        let earsOrPeek = presenter.mode == .ears || peeking
        // The calm peek seats its own Барон unless he already idles in the ear.
        let calmPeek = peeking && store.peekRows().rows.isEmpty
        let idle = presenter.showsIdleBaron
        let baronSits = (idle && earsOrPeek) || (!signal.isEmpty && !calmPeek)
        let lively = Self.lively(store: store, presenter: presenter, a11y: a11y)
        let pointer = lively ? presenter.pointerAt : nil
        let seat = Self.baronSeat(geometry: geometry, ear: earWidth)
        let petted = pointer.map { seat.contains($0) } ?? false
        let pose = BaronPose.make(for: signal, idle: idle, attentive: lively && (peeking || pointer != nil),
                                  petted: petted)
        let band = signal.leash.isEmpty ? 0 : Tokens.Leash.band
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            ZStack {
                if baronSits {
                    BaronView(pose: pose, size: BaronView.earSize,
                              look: Self.look(from: CGPoint(x: seat.midX, y: seat.midY), to: pointer),
                              flapSerial: reaction.result, nudgeSerial: reaction.request,
                              lively: lively, frozen: presenter.baronFrame)
                        .transition(.opacity.animation(.easeOut(duration: Tokens.Motion.glyphCrossfade)))
                }
            }
            .padding(.trailing, Tokens.Geometry.earInsetNotch)
            .frame(width: earWidth, height: geometry.notch.height, alignment: .trailing)
            .opacity(stale ? 0.4 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(strings.t("a11y.baron"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { presenter.clickCompact(.baron) }
            Color.clear.frame(width: geometry.notch.width, height: geometry.notch.height)
                .accessibilityHidden(true)
            SignContent(signal: signal, foldGhost: foldGhost, namespace: namespace)
                .padding(.leading, Tokens.Geometry.earInsetNotch)
                .frame(width: earWidth, height: geometry.notch.height, alignment: .leading)
                .overlay(alignment: .top) { fuelLine(store.ears.fuel) }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Self.accessibilityLabel(store: store, strings: strings))
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { presenter.clickCompact(.status) }
            Spacer(minLength: 0)
        }
        .frame(width: Tokens.Geometry.stageWidth, height: geometry.notch.height)
        .overlay(alignment: .top) {
            if !signal.leash.isEmpty {
                LeashView(leash: signal.leash, width: geometry.notch.width - 2 * Tokens.Leash.sideInset,
                          hovered: presenter.hoveredLeashId, pulseSerial: reaction.request,
                          requestFamilyId: reaction.requestFamilyId, lively: lively, frozenPulse: presenter.baronFrame?.pulse)
                    .opacity(stale ? 0.6 : 1)
                    .offset(y: geometry.notch.height)
                    .transition(.opacity.animation(.easeOut(duration: Tokens.Motion.glyphCrossfade)))
            }
        }
        // While a neck surface is up the stage takes the mouse: the ears stay full-size targets there too.
        .overlay(alignment: .top) {
            Color.clear
                .frame(width: geometry.notch.width + 2 * earWidth, height: geometry.notch.height + band)
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    let x = geometry.stageCx - geometry.notch.width / 2 - earWidth + tap.location.x
                    let zone = CompactZone.at(CGPoint(x: x, y: tap.location.y), geometry: geometry, leash: signal.leash)
                    presenter.clickCompact(zone, command: NSEvent.modifierFlags.contains(.command))
                })
                .accessibilityHidden(true)
        }
    }

    /// Reactions may move: connected, not Тишина / presenting, no Reduce Motion, no Low Power.
    @MainActor
    static func lively(store: Store, presenter: Presenter, a11y: StageAccessibility) -> Bool {
        !presenter.away && store.conn.isLive && !store.ears.quiet && store.quietUntil == nil && !store.state.presenting
            && !CompactEnv.reduceMotion(a11y, presenter) && !a11y.lowPower
    }

    /// Барон's ear in stage coordinates: the pointer on it is petting; its centre is where his eyes are.
    static func baronSeat(geometry g: StageGeometry, ear E: CGFloat) -> CGRect {
        CGRect(x: g.stageCx - g.notch.width / 2 - E, y: 0, width: E, height: g.notch.height)
    }

    /// The pupils' direction towards the pointer, −1 … 1 per axis; full at `Tokens.Baron.gazeFull` pt and beyond.
    static func look(from eye: CGPoint, to pointer: CGPoint?) -> CGSize? {
        guard let pointer else { return nil }
        let dx = pointer.x - eye.x, dy = pointer.y - eye.y
        let distance = (dx * dx + dy * dy).squareRoot()
        guard distance > 0.5 else { return .zero }
        let k = min(1, distance / Tokens.Baron.gazeFull) / distance
        return CGSize(width: dx * k, height: dy * k)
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

    // MARK: VoiceOver (§7.9): «Домовой: 2 запроса ждут ответа; в работе 3 треда; закреплённых в работе: 1»

    @MainActor
    static func accessibilityLabel(store: Store, strings: Strings) -> String {
        var label = store.earsAccessibilityLabel
        if CompactEnv.isStale(store) {
            label += "; " + strings.t("conn.stale", ["time": store.dataAt.map { Format.clock($0) } ?? "—"])
        }
        return label
    }
}

// MARK: - The sign and its number (shared by the right ear and the capsule)

struct SignContent: View {
    let signal: WorkSignal
    var foldGhost = false
    var namespace: Namespace.ID?

    var body: some View {
        HStack(spacing: Tokens.Geometry.earGlyphGap) {
            switch signal.sign {
            case .offline:
                glyphSlot(Tokens.Sign.offline, color: Tokens.Palette.work, isResult: false)
            case .request(let kind):
                glyphSlot(Tokens.Sign.request(kind), color: Tokens.Palette.amber, isResult: false)
                EarCount(n: signal.count ?? 0, color: Tokens.Palette.amber)
            case .failed:
                glyphSlot(Tokens.Sign.failed, color: Tokens.Palette.coral, isResult: false)
                EarCount(n: signal.count ?? 0, color: Tokens.Palette.coral)
            case .result:
                glyphSlot(Tokens.Sign.result, color: Tokens.Palette.mint, isResult: true)
                EarCount(n: signal.count ?? 0, color: Tokens.Palette.work)
                    .offset(y: foldGhost ? -1 : 0)
                    .animation(.easeOut(duration: Tokens.Motion.counts), value: foldGhost)
            case .work(let progress):
                ZStack {
                    if signal.quiet { moon } else { CompactRing(progress: progress).transition(.opacity) }
                    ghost
                }
                EarCount(n: signal.count ?? 0, color: Tokens.Palette.work)
            case .stalled:
                ZStack {
                    if signal.quiet { moon } else { EarGlyph(symbol: Tokens.Sign.stalled, color: Tokens.Palette.work) }
                    ghost
                }
                EarCount(n: signal.count ?? 0, color: Tokens.Palette.work)
            case .none:
                ZStack {
                    if signal.quiet { moon }
                    ghost
                }
            }
        }
        .fixedSize()
        .animation(.easeOut(duration: Tokens.Motion.glyphCrossfade), value: signal.quiet)
    }

    private func glyphSlot(_ symbol: String, color: Tokens.RGBA, isResult: Bool) -> some View {
        ZStack {
            EarGlyph(symbol: symbol, color: color)
                .id(symbol)
                .transition(.opacity.animation(.easeOut(duration: Tokens.Motion.glyphCrossfade)))
            if !isResult { ghost }
        }
        .modifier(FoldTarget(active: foldGhost && isResult, namespace: namespace))
        .animation(.easeOut(duration: Tokens.Motion.glyphCrossfade), value: symbol)
    }

    /// The ✓ that flew in from the toast; lands on the real ✓ when the sign is the result, else fades on top.
    @ViewBuilder private var ghost: some View {
        if foldGhost, let namespace {
            EarGlyph(symbol: Tokens.Sign.result, color: Tokens.Palette.mint)
                .matchedGeometryEffect(id: CompactMetric.foldCheckID, in: namespace)
                .animation(Tokens.Motion.toastFold.animation, value: foldGhost)
                .transition(.opacity.animation(.easeOut(duration: Tokens.Motion.glyphCrossfade)))
        }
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
