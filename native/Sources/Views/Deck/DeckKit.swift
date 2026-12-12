import AppKit
import SwiftUI

// Shared atoms of the panel (D6) and the cards (D7) — owned by WP-6 (native-views-deck+cards).
// Colours and text styles come from Tokens. Local layout metrics are shared by views and PanelList.

// MARK: - Environment

/// Live vs offscreen. `--render` (and the WP-6 harness) run with the activation policy `.prohibited`; the supervised
/// helper runs as `.accessory`. Offscreen, AppKit-backed views (ScrollView, text fields, menus) cannot be drawn by
/// `ImageRenderer`, so the deck swaps them for drawn equivalents, and ages are measured from the snapshot's own clock
/// so renders are deterministic.
@MainActor
enum DeckEnv {
    static var isOffscreen: Bool {
        guard let app = NSApp else { return true }
        return app.activationPolicy() == .prohibited
    }

    /// The reference "now" for ages: the snapshot's clock offscreen, the wall clock live.
    static func now(_ store: Store) -> Date {
        if isOffscreen, let date = store.snap.now.date { return date }
        return Date()
    }
}

/// Keycap hints are visible only when the panel or card was opened from the keyboard (§5.3).
struct DeckKeyHintsKey: EnvironmentKey {
    static let defaultValue = false
}

/// The deck's actions are dimmed while the bridge is down (§4.15).
struct DeckOfflineKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var deckKeyHints: Bool {
        get { self[DeckKeyHintsKey.self] }
        set { self[DeckKeyHintsKey.self] = newValue }
    }

    var deckOffline: Bool {
        get { self[DeckOfflineKey.self] }
        set { self[DeckOfflineKey.self] = newValue }
    }
}

// MARK: - Deck layout

enum DeckMetrics {
    /// Rows sit 8 pt inside the panel edge and pad 10 inside: 18 = Tokens.Space.panelInset.
    static let rowOuter: CGFloat = 8
    static let rowInner: CGFloat = 10
    /// Glyph column of a row, and the gap after it.
    static let glyphColumn: CGFloat = 18
    static let glyphGap: CGFloat = 10
    /// Member glyphs.
    static let memberGlyph: CGFloat = 15
    /// Section header: 22 pt, text on the bottom with 4 pt below; 6 pt above every header but the first.
    static let sectionHeader: CGFloat = 22
    static let sectionLead: CGFloat = 6
    /// «ещё N…» line under expanded members.
    static let moreLine: CGFloat = 22
    /// «Спят: …» line.
    static let idleLine: CGFloat = 26
    /// Toolbar row inside the 40 pt toolbar: pills 24 tall, radius 8; search field 176 wide.
    static let pillHeight: CGFloat = 24
    static let pillRadius: CGFloat = 8
    static let searchWidth: CGFloat = 176
    /// Band labels sit 12 pt off the notch edge; `⋯` 18 pt from the panel edge.
    static let bandNotchGap: CGFloat = 12
    /// Footer: 4 pt above the separator, 30 pt meter line, 20 pt hint line, 6 pt below.
    static let footerLead: CGFloat = 4
    static let footerHints: CGFloat = 20
    static let footerTail: CGFloat = 6
    /// The list ends 10 pt above the panel edge when there is no footer.
    static let listTail: CGFloat = 10
    /// Buttons: small 24 (rows), large 30 (cards).
    static let buttonSmall: CGFloat = 24
    static let buttonLarge: CGFloat = 30
    /// Centre inline actions against the title and detail, keeping the state glyph aligned with the title.
    static let labelBlockHeight: CGFloat = 34
    /// One extra line of options, including the space above and below the chips.
    static let chipGap: CGFloat = 6
    static let chipPadding: CGFloat = 10
    static let chipDigit: CGFloat = 8
    static let chipHeight: CGFloat = Tokens.Space.alertActionRowHeight
    static func requestHeight(chips: Bool) -> CGFloat {
        Tokens.Size.rowHeight + (chips ? chipHeight + chipGap + 2 : 0)
    }
    /// Tree guide of member rows: an L from the parent's glyph down to the child's glyph.
    static let treeGuideWidth: CGFloat = 12
    static let treeGuideRadius: CGFloat = 7
    /// Inline reply field under a row.
    static let inlineReply: CGFloat = 58
    /// Stale-connection banner.
    static let banner: CGFloat = 26
    /// Space below the band before the card header.
    static let cardHeaderLead: CGFloat = 8
}

// MARK: - Colour shorthands

extension Tokens.RGBA {
    /// SwiftUI colour shorthand used across the deck.
    var ui: Color { color }
}

enum DeckColor {
    static let primary = Tokens.Palette.textPrimary.color
    static let secondary = Tokens.Palette.textSecondary.color
    static let tertiary = Tokens.Palette.textTertiary.color
    static let amber = Tokens.Palette.amber.color
    static let coral = Tokens.Palette.coral.color
    static let mint = Tokens.Palette.mint.color
    static let work = Tokens.Palette.work.color
    /// Emphasised secondary text (the question in a needs row, the Итог line): white 84 %.
    static let emphasis = Tokens.RGBA.white(0.84).color
}

/// A run of text in one colour (and optionally one font), for mixed-style lines without `Text + Text`.
func styled(_ text: String, _ color: Color, _ font: Font? = nil) -> AttributedString {
    var run = AttributedString(text)
    run.foregroundColor = color
    if let font { run.font = font }
    return run
}

// MARK: - Keycap

/// A shortcut is plain inside a control. Standalone keys in the footer and cheat sheet get a keycap.
struct ShortcutHint: View {
    let label: String
    var onLight = false

    @Environment(\.stageAccessibility) private var a11y

    var body: some View {
        Text(verbatim: label)
            .font(Tokens.Typography.keycap.font)
            .foregroundStyle(onLight ? Color.black.opacity(a11y.increaseContrast ? 0.8 : 0.65)
                             : CompactInk(increaseContrast: a11y.increaseContrast).secondary)
            .lineLimit(1)
            .fixedSize()
            .accessibilityHidden(true)
    }
}

struct Keycap: View {
    let label: String

    var body: some View {
        ShortcutHint(label: label)
            .padding(.horizontal, 4)
            .frame(minWidth: Tokens.Size.keycapHeight, minHeight: Tokens.Size.keycapHeight)
            .background(RoundedRectangle(cornerRadius: Tokens.Radius.keycap, style: .continuous)
                .fill(Tokens.Palette.keycap.color))
    }
}

// MARK: - Buttons

enum DeckButtonKind {
    /// #F5F5F7 with black text: Разрешить, Утвердить, Ответить на всё.
    case primary
    /// White 10 % with primary text.
    case secondary
    /// Text only (secondary colour), for footers and headers.
    case text
}

/// A deck button: acts on the first click, shows its keycap only when keyboard-opened.
struct DeckButton: View {
    let title: String
    var key: String?
    var kind: DeckButtonKind = .secondary
    var large = false
    var symbol: String?
    var enabled = true
    let action: () -> Void

    @Environment(\.deckKeyHints) private var hints
    @Environment(\.deckOffline) private var offline

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                }
                Text(verbatim: title).lineLimit(1)
                if hints, let key {
                    ShortcutHint(label: key, onLight: kind == .primary)
                }
            }
            .font(Tokens.Typography.button.font)
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .text ? 2 : (large ? 14 : 10))
            .frame(height: large ? DeckMetrics.buttonLarge : DeckMetrics.buttonSmall)
            .background(background)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled && !offline ? 1 : 0.4)
        .fixedSize()
    }

    private var foreground: Color {
        switch kind {
        case .primary: return Tokens.Palette.buttonPrimaryText.color
        case .secondary: return DeckColor.primary
        case .text: return DeckColor.secondary
        }
    }

    @ViewBuilder private var background: some View {
        switch kind {
        case .primary:
            RoundedRectangle(cornerRadius: Tokens.Radius.button, style: .continuous).fill(Tokens.Palette.buttonPrimary.color)
        case .secondary:
            RoundedRectangle(cornerRadius: Tokens.Radius.button, style: .continuous).fill(Tokens.Palette.buttonSecondary.color)
        case .text:
            Color.clear
        }
    }
}

/// Inline answer. PanelList checks the width of the full row before enabling these buttons.
struct DeckChip: View {
    let index: Int
    let label: String
    let action: () -> Void

    @Environment(\.deckOffline) private var offline

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: DeckMetrics.chipGap) {
                ShortcutHint(label: "\(index)").frame(width: DeckMetrics.chipDigit)
                Text(verbatim: label)
                    .font(Tokens.Typography.lanePill.font)
                    .foregroundStyle(DeckColor.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, DeckMetrics.chipPadding)
            .frame(height: DeckMetrics.chipHeight)
            .background(RoundedRectangle(cornerRadius: Tokens.Radius.chip, style: .continuous)
                .fill(hovered ? Tokens.RGBA.white(0.18).color : Tokens.Palette.fillControl.color))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .opacity(offline ? 0.4 : 1)
        .accessibilityLabel(Text(verbatim: "\(index). \(label)"))
    }
}

// MARK: - Small marks

/// The project's dusty 8 pt rounded square (never a circle, never a state).
struct ProjectMark: View {
    let mark: Int
    var size: CGFloat = Tokens.Size.projectMark

    var body: some View {
        RoundedRectangle(cornerRadius: Tokens.Radius.projectMark, style: .continuous)
            .fill(Tokens.Palette.projectMark(mark).color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Keep thread names aligned even when some titles have a tag or provider.
struct RowTitle: View {
    let title: Title
    let project: ProjectRef
    let provider: String?
    let text: DeckText

    var body: some View {
        HStack(spacing: 6) {
            Text(verbatim: text.title(title, project: project))
                .font(Tokens.Typography.rowTitle.font)
                .lineLimit(1)
            if let tag = text.tag(title) {
                Text(verbatim: tag)
                    .font(Tokens.Typography.tag.font)
                    .tracking(Tokens.Typography.tag.tracking)
                    .foregroundStyle(text.ink.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if let provider { ProviderBadge(name: provider) }
        }
    }
}

/// Provider exception badge: 15 pt outline chip, 10.5 pt («Claude», «Pi», «OpenCode»).
struct ProviderBadge: View {
    let name: String

    @Environment(\.stageAccessibility) private var a11y

    var body: some View {
        Text(verbatim: name)
            .font(Tokens.Typography.providerBadge.font)
            .foregroundStyle(CompactInk(increaseContrast: a11y.increaseContrast).secondary)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .frame(height: Tokens.Size.providerBadgeHeight)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Tokens.RGBA.white(0.18).color, lineWidth: 1))
    }
}

/// A small tertiary badge («+1 в очереди», «фон: workflow»).
struct DeckBadge: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(DeckColor.tertiary)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 5)
            .frame(height: Tokens.Size.providerBadgeHeight)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Tokens.Palette.fillRow.color))
            .layoutPriority(-1)
    }
}

/// Amber ↗ after an external-send «Сейчас» line.
struct OutboundMark: View {
    var size: CGFloat = Tokens.Size.outboundGlyph

    var body: some View {
        Image(systemName: Tokens.State.outboundSymbol)
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(DeckColor.amber)
            .accessibilityHidden(true)
    }
}

// MARK: - State glyphs (§7.3: never colour alone)

/// The glyph of a row: request kinds, family states (running uses the family ring), with the state colour.
struct StateGlyph: View {
    enum Subject: Hashable {
        case request(RequestKind)
        case family(FamilyState, progress: Double?)
    }

    let subject: Subject
    var size: CGFloat = Tokens.Size.rowGlyph

    var body: some View {
        glyph.frame(width: size, height: size).accessibilityHidden(true)
    }

    @ViewBuilder private var glyph: some View {
        switch subject {
        case .request(let kind):
            symbol(Tokens.State.request(kind))
        case .family(let state, let progress):
            switch state {
            case .running:
                FamilyRing(progress: progress, size: size, stroke: size >= 16 ? 2 : 1.6)
            case .needs:
                // A missing request has no known kind. Keep the generic system indicator.
                systemSymbol(Tokens.State.question)
            default:
                symbol(Tokens.State.family(state))
            }
        }
    }

    private func symbol(_ style: Tokens.StateStyle) -> some View {
        systemSymbol(style).modifier(PixelBadge(style: style))
    }

    private func systemSymbol(_ style: Tokens.StateStyle) -> some View {
        Image(systemName: style.symbol ?? Tokens.State.workingFallbackSymbol)
            .font(.system(size: size * 0.94, weight: .semibold))
            .foregroundStyle(style.color.color)
    }
}

// MARK: - Separator

struct DeckSeparator: View {
    var body: some View {
        Rectangle().fill(Tokens.Palette.separator.color).frame(height: 1)
    }
}
