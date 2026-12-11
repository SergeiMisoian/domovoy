import SwiftUI

// SEAM: owned by WP-3 (native-window-shell) — implement here.
// The shell turns (presentation, geometry, content size) into the one ShapeSpec the stage draws (SPEC §10.14):
// views never size the silhouette themselves; they report their content height through `StageContentHeightKey`.
// WP-0 froze the environment keys and the function signatures; the heights below are the §3.3 table at
// N = 185 × 32, M = 33 as fallbacks until a view has reported its real size.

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
}

/// Views of a neck / panel / card surface report the height of their content (below the flare / band).
struct StageContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

@MainActor
enum StageLayout {
    /// E for the current ears: wide enough for the larger of the two counts (§3.1).
    static func earWidth(for ears: Ears) -> CGFloat {
        Tokens.Geometry.earWidth(forCount: max(ears.left.count ?? 0, ears.right.count ?? 0))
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

    /// The silhouette for a presentation. `content` = reported content height (0 = use the fallback).
    static func spec(for mode: Presentation, geometry g: StageGeometry, ear E: CGFloat, content: CGFloat,
                     store: Store, presenter: Presenter? = nil) -> ShapeSpec {
        let height = content > 0 ? content : fallbackContent(mode, store: store, presenter: presenter)
        switch mode {
        case .dormant, .capsule:
            return .dormant(g)
        case .ears:
            return .ears(g, ear: E)
        case .nod:
            return .ears(g, ear: E, dip: Tokens.Geometry.nodDip)
        case .alert, .failure, .toast, .digest, .peek:
            return .neck(g, ear: E, content: height)
        case .panel:
            let total = min(g.panelMaxHeight, g.bandHeight + height)
            return .shoulders(g, width: g.panelWidth, height: total)
        case .card(let target):
            var width = g.panelWidth
            if case .request(let id) = target, store.request(id)?.kind == .plan { width = Tokens.Geometry.planCardWidth }
            let total = min(g.panelMaxHeight, g.bandHeight + height)
            return .shoulders(g, width: width, height: total)
        }
    }
}
