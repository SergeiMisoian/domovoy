import SwiftUI

// SEAM: owned by WP-3 (native-window-shell).
// The shell turns (presentation, geometry, content size) into the one ShapeSpec the stage draws (SPEC §10.14):
// views never size the silhouette themselves; they report their content height through `StageContentHeightKey`
// (the capsule its width through `StageCapsuleWidthKey`). `StageHost` (below) wraps the views' StageRoot, collects
// those reports into the Presenter (per presentation, so a re-shown surface keeps its height) and injects the
// environment. The fallback heights are the §3.3 table until a view has reported its real size.
//
// Capsule mode (no notch, §3.3 / §4.10): the resting surface is the 26 pt capsule 6 pt below the menu bar (drawn only
// while there is a fact), and every other presentation is a detached card 6 pt under it — same widths, radius 18.

/// The chosen screen's geometry, for every view on the stage.
struct StageGeometryKey: EnvironmentKey {
    static let defaultValue = StageGeometry.mbp14
}

/// Ear width E currently in use (both ears always share it).
struct EarWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 28
}

/// Increase Contrast / Reduce Transparency are read from the system; the shell mirrors them here for views.
struct StageAccessibilityKey: EnvironmentKey {
    static let defaultValue = StageAccessibility()
}

struct StageAccessibility: Hashable, Sendable {
    var reduceMotion = false
    var increaseContrast = false
    var reduceTransparency = false
    /// Low Power Mode: no stagger, no animated shadow blur (§7.7).
    var lowPower = false
}

/// The helper's viewport reporter (views report the rows they show, §10.5). nil in --render / --selftest.
struct ViewportReporterKey: EnvironmentKey {
    static let defaultValue: ViewportReporter? = nil
}

extension EnvironmentValues {
    var stageGeometry: StageGeometry {
        get { self[StageGeometryKey.self] }
        set { self[StageGeometryKey.self] = newValue }
    }

    var earWidth: CGFloat {
        get { self[EarWidthKey.self] }
        set { self[EarWidthKey.self] = newValue }
    }

    var stageAccessibility: StageAccessibility {
        get { self[StageAccessibilityKey.self] }
        set { self[StageAccessibilityKey.self] = newValue }
    }

    var viewportReporter: ViewportReporter? {
        get { self[ViewportReporterKey.self] }
        set { self[ViewportReporterKey.self] = newValue }
    }
}

/// Views of a neck / panel / card surface report the height of their content (below the flare / band; a detached
/// card reports its full height).
struct StageContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The capsule view reports the width its content needs (44 … 240 is applied by the shell).
struct StageCapsuleWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

@MainActor
enum StageLayout {
    /// E for the current ears: wide enough for the larger of the two counts (§3.1).
    static func earWidth(for ears: Ears) -> CGFloat {
        Tokens.Geometry.earWidth(forCount: max(ears.left.count ?? 0, ears.right.count ?? 0))
    }

    /// E in use: the ears' own counts, and the number beside the sign (unread results outlive the ears' decay).
    static func earWidth(for store: Store) -> CGFloat {
        max(earWidth(for: store.ears), Tokens.Geometry.earWidth(forCount: store.signal.count ?? 0))
    }

    /// Ear width the hot zone covers: 0 while dormant (only the notch hovers).
    static func hotZoneEar(for mode: Presentation, store: Store) -> CGFloat {
        mode == .dormant ? 0 : earWidth(for: store)
    }

    /// A torn line and a nod's impulse need the same band as the resting leash.
    static func leashBand(store: Store, mode: Presentation = .ears) -> CGFloat {
        mode.signal(in: store).leash.isEmpty ? 0 : Tokens.Leash.band
    }

    /// Estimated capsule width (§4.10: Барон · the sign and its number · 1 pt divider · work, 8 pt insets) until the
    /// view reports.
    static func estimatedCapsuleWidth(for store: Store) -> CGFloat {
        func side(_ count: Int?) -> CGFloat {
            guard let count else { return 11 }
            let digits = CGFloat(count > 99 ? 3 : String(count).count)
            return 11 + Tokens.Geometry.earGlyphGap + digits * 7.6
        }
        let signal = store.signal
        var width = 2 * Tokens.Space.capsuleInset + 8 + CapsuleView.baronSize
        if signal.sign != .none || signal.quiet { width += 8 + side(signal.count) }
        if CapsuleView.showsWorkBeside(signal) { width += 1 + 2 * 8 + side(signal.working) }
        return min(max(width, Tokens.Geometry.capsuleMinWidth), Tokens.Geometry.capsuleMaxWidth)
    }

    /// Fallback content heights below the flare (§3.3 at N 185 × 32, M 33), until views report.
    static func fallbackContent(_ mode: Presentation, store: Store, presenter: Presenter? = nil) -> CGFloat {
        switch mode {
        case .alert(let ids, let index):
            let id = ids.indices.contains(index) ? ids[index] : ids.first
            guard let request = id.flatMap({ store.request($0) }) else { return 96 }
            switch request.kind {
            case .approval: return request.approval?.isDangerous == true ? 148 : 132
            case .question: return request.isHoisted ? 112 : 96
            case .plan, .form, .unknown: return 96
            }
        case .failure: return 84
        case .toast(let id):
            // Single item 100; a batch adds 22 pt per extra item, max 3 (§3.3).
            var items = 1
            if case .toast(let list, _)? = presenter?.transient(id)?.kind { items = list.count }
            return 100 + CGFloat(max(0, min(items, Tokens.Geometry.toastMaxItems) - 1)) * Tokens.Geometry.toastExtraItemHeight
        case .digest: return 70
        case .peek:
            let rows = min(Tokens.Geometry.peekMaxRows, store.snap.requests.count + store.snap.families.filter { $0.lane != .idle }.count)
            let fuel = store.snap.ears.fuel != nil ? Tokens.Geometry.peekFuelFooter : 0
            return 10 + CGFloat(max(1, rows)) * Tokens.Geometry.peekRowHeight + 8 + fuel
        case .panel, .card: return 420
        case .dormant, .ears, .nod, .capsule: return 0
        }
    }

    /// The silhouette for a presentation. `content` = reported content height (0 = what the views reported to the
    /// presenter for this presentation, else the §3.3 fallback).
    static func spec(for mode: Presentation, geometry g: StageGeometry, ear E: CGFloat, content: CGFloat,
                     store: Store, presenter: Presenter? = nil) -> ShapeSpec {
        let reported = content > 0 ? content : (presenter?.contentHeight(for: mode) ?? 0)
        let height = reported > 0 ? reported : fallbackContent(mode, store: store, presenter: presenter)
        if !g.hasNotch { return detachedSpec(for: mode, geometry: g, content: height, store: store, presenter: presenter) }
        switch mode {
        case .dormant:
            return .dormant(g)
        case .capsule:
            // A notched screen never shows the capsule; treat a stray .capsule as the ears.
            return store.restingSignal.isEmpty ? .dormant(g) : .ears(g, ear: E, leash: leashBand(store: store))
        case .ears:
            return .ears(g, ear: E, leash: leashBand(store: store))
        case .nod:
            return .ears(g, ear: E, dip: presenter?.nod.dip ?? Tokens.Geometry.nodDip,
                         leash: leashBand(store: store, mode: .nod))
        case .alert, .failure, .toast, .digest, .peek:
            return .neck(g, ear: E, content: height)
        case .panel:
            let total = min(g.panelMaxHeight, g.bandHeight + height)
            return .shoulders(g, width: g.panelWidth, height: total)
        case .card(let target):
            let total = min(g.panelMaxHeight, g.bandHeight + height)
            return .shoulders(g, width: cardWidth(target, geometry: g, store: store), height: total)
        }
    }

    /// Plan cards are 640 wide, every other card as wide as the panel (§3.3 D7).
    static func cardWidth(_ target: CardTarget, geometry g: StageGeometry, store: Store) -> CGFloat {
        if case .request(let id) = target, store.request(id)?.kind == .plan { return Tokens.Geometry.planCardWidth }
        return g.panelWidth
    }

    /// Capsule mode: the main surface. Resting → the capsule (hidden without a fact); others → a detached card.
    static func detachedSpec(for mode: Presentation, geometry g: StageGeometry, content: CGFloat, store: Store,
                             presenter: Presenter?) -> ShapeSpec {
        switch mode {
        case .dormant, .ears, .nod, .capsule:
            return capsuleSpec(geometry: g, store: store, presenter: presenter)
        case .alert, .failure, .toast, .digest, .peek:
            return .detached(g, width: Tokens.Geometry.neckBodyWidth, content: content, unsolicited: true)
        case .panel:
            let cap = g.screen.visibleFrame.height - Tokens.Geometry.panelBottomClearance - ShapeSpec.detachedTop(g) + g.menuBar
            return .detached(g, width: g.panelWidth, content: min(content, min(Tokens.Geometry.panelMaxHeight, cap)),
                             unsolicited: false)
        case .card(let target):
            let cap = g.screen.visibleFrame.height - Tokens.Geometry.panelBottomClearance - ShapeSpec.detachedTop(g) + g.menuBar
            return .detached(g, width: cardWidth(target, geometry: g, store: store),
                             content: min(content, min(Tokens.Geometry.panelMaxHeight, cap)), unsolicited: false)
        }
    }

    /// The capsule (D9) in capsule mode: visible while the ears have a fact (or the connection is stale) or another
    /// surface is open under it; otherwise nothing.
    static func capsuleSpec(geometry g: StageGeometry, store: Store, presenter: Presenter?) -> ShapeSpec {
        let visible = presenter?.capsuleVisible ?? !store.signal.isEmpty
        guard visible else { return .hidden(g) }
        let reported = presenter?.capsuleWidth ?? 0
        return .capsule(g, width: reported > 0 ? reported : estimatedCapsuleWidth(for: store))
    }

    /// Every shape that takes clicks now (stage coordinates): the main surface, plus the capsule above a detached card.
    static func hitSpecs(for mode: Presentation, geometry g: StageGeometry, store: Store, presenter: Presenter) -> [ShapeSpec] {
        let main = spec(for: mode, geometry: g, ear: earWidth(for: store), content: 0, store: store,
                        presenter: presenter)
        if !g.hasNotch, !mode.isCompact {
            return [main, capsuleSpec(geometry: g, store: store, presenter: presenter)].filter { !$0.isEmpty }
        }
        return main.isEmpty ? [] : [main]
    }

    /// The spec the stage draws right now (views can call this instead of composing the inputs themselves).
    static func currentSpec(store: Store, presenter: Presenter, geometry g: StageGeometry) -> ShapeSpec {
        spec(for: presenter.mode, geometry: g, ear: earWidth(for: store), content: 0, store: store,
             presenter: presenter)
    }

    /// Rim colour of a surface (§3.5): ears none; D3–D9 white 9 %; needs-you alert / card amber 30 %; dangerous
    /// approval coral 45 %; Increase Contrast white 30 %. The nod glint is drawn on top by the views (`Presenter.nod`).
    static func rim(for mode: Presentation, store: Store, increaseContrast: Bool) -> Tokens.RGBA {
        func requestRim(_ id: String?) -> Tokens.RGBA {
            guard let request = id.flatMap({ store.request($0) }) else { return Tokens.Rim.standard }
            return request.approval?.isDangerous == true ? Tokens.Rim.danger : Tokens.Rim.needsYou
        }
        switch mode {
        case .dormant, .ears, .nod, .capsule: return Tokens.RGBA(0, 0, 0, 0)
        case .alert(let ids, let index): return requestRim(ids.indices.contains(index) ? ids[index] : ids.first)
        case .card(.request(let id)): return requestRim(id)
        default: return increaseContrast ? Tokens.Rim.highContrast : Tokens.Rim.standard
        }
    }
}

/// The stage's root as the shell hosts it (live window and --render alike): injects the environment, collects the
/// views' size reports into the Presenter, and keeps the view tree's identity stable across presentations.
struct StageHost<Content: View>: View {
    let store: Store
    let presenter: Presenter
    let strings: Strings
    let bus: IntentBus
    let geometry: StageGeometry
    var viewport: ViewportReporter?
    @ViewBuilder var content: Content

    var body: some View {
        content
            .opacity(presenter.mode == .dormant ? 0 : 1)
            .accessibilityHidden(presenter.mode == .dormant)
            .environment(store)
            .environment(presenter)
            .environment(strings)
            .environment(bus)
            .environment(\.stageGeometry, geometry)
            .environment(\.stageAccessibility, presenter.accessibility)
            .environment(\.viewportReporter, viewport)
            .environment(\.earWidth, StageLayout.earWidth(for: store))
            .onPreferenceChange(StageContentHeightKey.self) { height in
                MainActor.assumeIsolated { presenter.reportContent(height: height, for: presenter.mode) }
            }
            .onPreferenceChange(StageCapsuleWidthKey.self) { width in
                MainActor.assumeIsolated { if width > 0, abs(presenter.capsuleWidth - width) > 0.5 { presenter.capsuleWidth = width } }
            }
            .frame(width: Tokens.Geometry.stageWidth, alignment: .top)
            .frame(maxHeight: .infinity, alignment: .top)
    }
}
