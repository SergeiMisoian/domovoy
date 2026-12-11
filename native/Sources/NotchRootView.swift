import Observation
import SwiftUI

/// UI requests from views to the window controller (presentation changes are AppKit-side decisions).
enum PanelIntent: Equatable, Sendable {
    case expand(ExpandSource)
    case collapse
    /// Show the request card for an interaction (nil = back to the list).
    case selectInteraction(String?)
    case dismissAlert
    case togglePin
}

/// Per-display UI state, observed by the SwiftUI tree.
@MainActor
@Observable
final class PanelModel {
    var geometry: NotchGeometry
    var layout: PanelLayout
    var intent: UserIntent = .none
    var isFullscreen = false
    var isHovering = false
    /// Expanded with keyboard focus (hotkey or click).
    var hasKeyFocus = false
    /// Pinned panels do not collapse on mouse exit / outside clicks.
    var isPinned = false
    var selectedInteractionId: String?
    /// True in --render: no AppKit-backed controls (ScrollView, TextField, glass), no timers.
    var renderMode = false
    /// Fixed "now" for --render so ages are deterministic.
    var renderNow: Date?

    @ObservationIgnored var onIntent: ((PanelIntent) -> Void)?

    var presentation: Presentation { layout.presentation }
    var now: Date { renderNow ?? Date() }

    init(geometry: NotchGeometry, layout: PanelLayout) {
        self.geometry = geometry
        self.layout = layout
    }

    func send(_ intent: PanelIntent) { onIntent?(intent) }
}

extension LayoutContent {
    /// Counts the content that drives sizes for one panel. Keep in sync with what the views show.
    @MainActor
    static func make(store: AppStore, panel: PanelModel?, metrics: NotchMetrics = .standard) -> LayoutContent {
        var c = LayoutContent()
        let groups = store.visibleGroups()
        c.rows = groups.count
        c.childLines = groups.reduce(0) { $0 + min($1.children.count, metrics.maxChildLinesPerRow) }
        c.peekRows = min(metrics.peekMaxRows, max(1, store.groups.filter { $0.state != .idle }.count))
        c.hasUsageFooter = !store.usage.isEmpty
        if let alert = store.alerts.current?.event {
            c.alertHasActions = AlertActions.forAlert(alert, store: store) != .none
        }
        if let id = panel?.selectedInteractionId, let interaction = store.interactions[id] {
            c.cardKind = interaction.kind
            c.cardFiles = interaction.files.count
            c.cardDiffLines = interaction.files.first { $0.diff != nil }?.diff?.split(separator: "\n").count ?? 0
            c.cardQuestions = interaction.questions.count
            c.cardQuestionOptions = interaction.questions.map(\.options.count).reduce(0, +)
            c.cardOptionsWithDescription = interaction.questions.flatMap(\.options)
                .filter { $0.description?.isEmpty == false }.count
            c.cardFreeText = interaction.questions.contains { $0.allowFreeText }
            let text = interaction.plan ?? interaction.command ?? ""
            c.cardTextLines = text.isEmpty ? 0 : text.split(separator: "\n", omittingEmptySubsequences: false).count
                + (interaction.grant.map { $0.read.count + $0.write.count + ($0.network == true ? 1 : 0) } ?? 0)
            c.cardHasReason = interaction.reason?.isEmpty == false
        }
        return c
    }
}

/// What the alert strip offers inline (decided once, used by both layout and view).
enum AlertActions: Equatable, Sendable {
    case none
    case options(Question)
    case decisions([Decision])
    case openOnly
    case retryOpen

    @MainActor
    static func forAlert(_ event: AlertEvent, store: AppStore) -> AlertActions {
        switch event.kind {
        case .needs:
            guard let id = event.interactionId, let interaction = store.interactions[id] else { return .openOnly }
            if interaction.isQuestion, interaction.questions.count == 1, let q = interaction.questions.first,
               !q.multiSelect, (1...3).contains(q.options.count), q.options.allSatisfy({ $0.label.count <= 24 }) {
                return .options(q)
            }
            if !interaction.knownDecisions.isEmpty, interaction.kind != .fileChange {
                return .decisions(interaction.displayDecisions)
            }
            return .openOnly
        case .error: return .retryOpen
        case .done: return .openOnly
        case .unknown: return .none
        }
    }
}

private struct RenderModeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while rendering offscreen with ImageRenderer (avoid AppKit-backed controls).
    var notchRenderMode: Bool {
        get { self[RenderModeKey.self] }
        set { self[RenderModeKey.self] = newValue }
    }
}

/// Core container: draws the body shape, hosts the (replaceable) content views and animates between layouts.
/// The window is at least as large as the drawn body; the body is pinned top-centre.
struct NotchRootView: View {
    let store: AppStore
    let panel: PanelModel
    let actions: NotchActions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let layout = panel.layout
        let open = layout.presentation.isOpen
        ZStack(alignment: .top) {
            BodyFill(layout: layout, appearance: store.settings.appearance, renderMode: panel.renderMode)
                .shadow(color: .black.opacity(open ? 0.45 : 0), radius: open ? 14 : 0, x: 0, y: open ? 6 : 0)

            NotchContentView(store: store, panel: panel, actions: actions, layout: layout)
                .frame(width: layout.bodySize.width, height: layout.bodySize.height, alignment: .top)
                .clipShape(ContentClip(layout: layout))
                .opacity(layout.fillOpacity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.notchRenderMode, panel.renderMode)
        .environment(\.colorScheme, .dark)
        .animation(animation(open: open), value: layout)
    }

    private func animation(open: Bool) -> Animation {
        if reduceMotion { return .easeOut(duration: 0.15) }
        return open ? .spring(response: 0.4, dampingFraction: 0.8) : .spring(response: 0.34, dampingFraction: 0.9)
    }
}

/// The body: pure black when attached to the notch (it must read as hardware). The detached capsule on displays
/// without a notch may use Liquid Glass (macOS 26) when `appearance == glass`.
private struct BodyFill: View {
    let layout: PanelLayout
    let appearance: Appearance
    let renderMode: Bool

    var body: some View {
        let shape = layout.shape
        if layout.style == .floating && appearance == .glass {
            if renderMode {
                shape.fill(Color(white: 0.16).opacity(0.82))
                    .overlay(shape.stroke(Color.white.opacity(0.16), lineWidth: 0.5))
                    .opacity(layout.fillOpacity)
            } else if #available(macOS 26.0, *) {
                Color.clear
                    .glassEffect(.regular.tint(Color.black.opacity(0.35)), in: shape)
                    .opacity(layout.fillOpacity)
            } else {
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(Color.black.opacity(0.35)))
                    .opacity(layout.fillOpacity)
            }
        } else {
            shape.fill(Color.black)
                .opacity(layout.fillOpacity)
        }
    }
}

/// Clips content to the body (no shoulders) with the body's bottom radius.
private struct ContentClip: Shape {
    var layout: PanelLayout

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(layout.bottomRadius, layout.bodySize.height) }
        set { layout.bottomRadius = newValue.first; layout.bodySize.height = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        NotchShape(topRadius: 0, bottomRadius: layout.bottomRadius,
                   style: layout.style == .floating ? .floating : .attached).path(in: rect)
    }
}
