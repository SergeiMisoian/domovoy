import CoreGraphics
import Foundation

// Presentation model and design-tunable metrics. The visual design team owns the numbers in `NotchMetrics`
// and the size rules in `PanelLayoutEngine`; the AppKit core only consumes `PanelLayout`.

enum Presentation: String, CaseIterable, Sendable {
    /// Nothing drawn. On notched displays the window stays over the camera housing as a hover zone.
    case hidden
    /// Ears beside the notch (or a small capsule on other displays): one fact.
    case compact
    /// Hover dwell: the few most urgent rows, no buttons.
    case peek
    /// Click / hotkey: the full list, or a request card when one is selected.
    case expanded
    /// A transient strip for the head of the alert queue.
    case alert

    var isOpen: Bool { self == .peek || self == .expanded || self == .alert }
}

enum ExpandSource: String, Sendable {
    case click, hotkey, alert
}

/// What the user asked for on one panel; combined with store state by `PresentationResolver`.
enum UserIntent: Equatable, Sendable {
    case none
    case peek
    case expanded(ExpandSource)

    var isExpanded: Bool { if case .expanded = self { return true } else { return false } }
}

struct PresentationInput: Equatable, Sendable {
    var intent: UserIntent
    /// The ears have something to say (any non-idle family).
    var hasAmbient: Bool
    /// Kind of the alert at the head of the queue, if any.
    var alert: AlertKind?
    /// A fullscreen app owns this display.
    var fullscreen: Bool
}

enum PresentationResolver {
    /// expanded (explicit user action) > alert > peek > ears > hidden.
    /// Fullscreen: ears and peek are suppressed; only needs/error alerts and explicit expansion show.
    static func resolve(_ input: PresentationInput) -> Presentation {
        if input.intent.isExpanded { return .expanded }
        if let alert = input.alert, alert != .unknown {
            if !input.fullscreen || alert == .needs || alert == .error { return .alert }
        }
        if input.fullscreen { return .hidden }
        if input.intent == .peek { return .peek }
        return input.hasAmbient ? .compact : .hidden
    }
}

/// Design-tunable numbers (points / seconds).
struct NotchMetrics: Equatable, Sendable {
    // Compact ears
    var earWidth: CGFloat = 30
    var minEarWidth: CGFloat = 22
    var statusItemClearance: CGFloat = 6
    // Radii
    var compactTopRadius: CGFloat = 6
    var compactBottomRadius: CGFloat = 10
    var openTopRadius: CGFloat = 10
    var openBottomRadius: CGFloat = 22
    // Peek
    var peekWidth: CGFloat = 404
    var peekRowHeight: CGFloat = 30
    var peekMaxRows = 3
    // Alert strip
    var alertWidth: CGFloat = 404
    var alertBodyHeight: CGFloat = 54
    var alertBodyHeightWithActions: CGFloat = 92
    // Expanded
    var expandedWidth: CGFloat = 560
    var expandedMaxHeight: CGFloat = 640
    var expandedMaxScreenFraction: CGFloat = 0.66
    var narrowScreenWidth: CGFloat = 1280
    var narrowScreenFraction: CGFloat = 0.44
    var headerHeight: CGFloat = 34
    var rowHeight: CGFloat = 46
    var childLineHeight: CGFloat = 20
    var maxChildLinesPerRow = 3
    var footerHeight: CGFloat = 28
    var cardMinHeight: CGFloat = 220
    var contentInset: CGFloat = 16
    // Window
    var hiddenLip: CGFloat = 4
    var shadowPadding: CGFloat = 18
    // Displays without a notch
    var capsuleHeight: CGFloat = 26
    var capsuleRestWidth: CGFloat = 64
    var capsuleGap: CGFloat = 6
    var assumedMenuBarHeight: CGFloat = 24
    // Timing
    var hoverOpenDelay: TimeInterval = 0.15
    var hoverCloseDelay: TimeInterval = 0.35
    /// Longest presentation animation; the window shrinks after it.
    var settleDuration: TimeInterval = 0.5

    static let standard = NotchMetrics()
}

/// Content facts that change sizes (counted by the store, consumed by the layout engine).
struct LayoutContent: Equatable, Sendable {
    var rows: Int = 0
    var childLines: Int = 0
    var peekRows: Int = 0
    var alertHasActions = false
    var cardKind: InteractionKind?
    var cardFiles = 0
    var cardDiffLines = 0
    var cardQuestionOptions = 0
    var cardOptionsWithDescription = 0
    var cardQuestions = 0
    var cardFreeText = false
    /// Lines of plan / command text.
    var cardTextLines = 0
    var cardHasReason = false
    var hasUsageFooter = false
}

/// Everything the window and the root view need for one presentation on one display.
struct PanelLayout: Equatable, Sendable {
    var presentation: Presentation
    var style: NotchShape.Style
    /// Body without shoulders.
    var bodySize: CGSize
    var topRadius: CGFloat
    var bottomRadius: CGFloat
    /// Height of the notch band at the top of the body (content starts below it; ears live inside it).
    var bandHeight: CGFloat
    /// Width of each ear inside the band (compact and open states).
    var earWidth: CGFloat
    /// Room for shadows on the sides and bottom of the window.
    var padding: CGFloat
    /// Fill alpha (0 when hidden, so the body can grow out of the hardware notch).
    var fillOpacity: Double

    var drawnSize: CGSize {
        CGSize(width: bodySize.width + (style == .attached ? 2 * topRadius : 0), height: bodySize.height)
    }

    var windowSize: CGSize { CGSize(width: drawnSize.width + 2 * padding, height: drawnSize.height + padding) }

    var shape: NotchShape {
        NotchShape(bodyWidth: bodySize.width, bodyHeight: bodySize.height, topRadius: topRadius,
                   bottomRadius: bottomRadius, style: style)
    }
}

enum PanelLayoutEngine {
    static func layout(_ presentation: Presentation, geometry: NotchGeometry, content: LayoutContent,
                       earWidth: CGFloat? = nil, metrics m: NotchMetrics = .standard) -> PanelLayout {
        let notch = geometry.notchSize
        let ear = earWidth ?? m.earWidth
        let attached = geometry.hasNotch
        let style: NotchShape.Style = attached ? .attached : .floating
        let band = attached ? notch.height : m.capsuleHeight
        let screen = geometry.screen.frame

        func clampHeight(_ h: CGFloat) -> CGFloat {
            let cap = min(m.expandedMaxHeight, screen.height * m.expandedMaxScreenFraction)
            return min(max(h, band + 40), cap)
        }
        let openWidth: CGFloat = screen.width < m.narrowScreenWidth
            ? max(m.peekWidth, screen.width * m.narrowScreenFraction) : m.expandedWidth
        let minOpenWidth = attached ? notch.width + 2 * ear + 40 : 0

        switch presentation {
        case .hidden:
            let size = attached ? notch : CGSize(width: m.capsuleRestWidth, height: m.capsuleHeight)
            return PanelLayout(presentation: .hidden, style: style, bodySize: size, topRadius: 0,
                               bottomRadius: attached ? m.compactBottomRadius : m.capsuleHeight / 2,
                               bandHeight: band, earWidth: 0, padding: 0, fillOpacity: 0)
        case .compact:
            let size = attached
                ? CGSize(width: notch.width + 2 * ear, height: notch.height)
                : CGSize(width: max(m.capsuleRestWidth, 2 * ear + 12), height: m.capsuleHeight)
            return PanelLayout(presentation: .compact, style: style, bodySize: size, topRadius: m.compactTopRadius,
                               bottomRadius: attached ? m.compactBottomRadius : m.capsuleHeight / 2,
                               bandHeight: band, earWidth: ear, padding: 0, fillOpacity: 1)
        case .peek:
            let rows = max(1, min(m.peekMaxRows, content.peekRows))
            let h = band + 8 + CGFloat(rows) * m.peekRowHeight + 10
            return PanelLayout(presentation: .peek, style: style,
                               bodySize: CGSize(width: max(m.peekWidth, minOpenWidth), height: h),
                               topRadius: m.openTopRadius, bottomRadius: m.openBottomRadius - 2, bandHeight: band,
                               earWidth: ear, padding: m.shadowPadding, fillOpacity: 1)
        case .alert:
            let body = content.alertHasActions ? m.alertBodyHeightWithActions : m.alertBodyHeight
            return PanelLayout(presentation: .alert, style: style,
                               bodySize: CGSize(width: max(m.alertWidth, minOpenWidth), height: band + body),
                               topRadius: m.openTopRadius, bottomRadius: m.openBottomRadius - 2, bandHeight: band,
                               earWidth: ear, padding: m.shadowPadding, fillOpacity: 1)
        case .expanded:
            var h: CGFloat
            if let kind = content.cardKind {
                h = band + m.headerHeight + cardHeight(kind, content: content) + m.footerHeight
            } else {
                let rows = max(1, content.rows)
                h = band + m.headerHeight + CGFloat(rows) * m.rowHeight
                    + CGFloat(content.childLines) * m.childLineHeight + m.footerHeight + 8
            }
            h = clampHeight(h)
            return PanelLayout(presentation: .expanded, style: style,
                               bodySize: CGSize(width: max(openWidth, minOpenWidth), height: h),
                               topRadius: m.openTopRadius, bottomRadius: m.openBottomRadius, bandHeight: band,
                               earWidth: ear, padding: m.shadowPadding, fillOpacity: 1)
        }
    }

    /// Estimated card body heights per request kind (the card scrolls when content is longer).
    static func cardHeight(_ kind: InteractionKind, content c: LayoutContent) -> CGFloat {
        let title: CGFloat = 26 + (c.cardHasReason ? 22 : 0)
        switch kind {
        case .question:
            let plain = CGFloat(max(0, c.cardQuestionOptions - c.cardOptionsWithDescription))
            let described = CGFloat(c.cardOptionsWithDescription)
            return title + CGFloat(max(1, c.cardQuestions)) * 30 + plain * 37 + described * 51
                + (c.cardFreeText ? 42 : 0) + 8
        case .fileChange:
            return title + CGFloat(min(c.cardFiles, 4)) * 22 + 22 + CGFloat(min(c.cardDiffLines, 30)) * 13 + 8
        case .plan:
            return title + 24 + CGFloat(min(max(c.cardTextLines, 3), 24)) * 15 + 52
        case .command:
            return title + 24 + CGFloat(min(max(c.cardTextLines, 1), 12)) * 14 + 26
        case .permission, .tool, .other:
            return title + 24 + CGFloat(min(c.cardTextLines, 8)) * 14 + 70
        }
    }
}
