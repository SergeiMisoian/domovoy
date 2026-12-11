import AppKit
import SwiftUI

// Shared atoms of the compact presentations (WP-5, native-views-compact): glyphs, keycaps, buttons, chips, the
// neck line-1 header, text styling, the silhouette rim. Words, numbers, ages, «Сейчас» lines and redaction come from
// WP-4 (Strings, Format, NowText, Store selectors); state and actions from WP-3's Presenter.
// Everything here is prefixed `Compact…` / `Neck…` so it never collides with the deck / cards package (WP-6) in the
// single flat module. Colours, sizes and curves come from Design/Tokens.swift; copy from Strings (§8).

// MARK: - Environment helpers

@MainActor
enum CompactEnv {
    /// `--render` / `--selftest` run with the `.prohibited` activation policy; the supervised helper is `.accessory`.
    /// Offscreen there is no clock and no lifecycle: views show their resting (or peak) frame and use the
    /// snapshot's `now` so fixture ages are deterministic.
    static var isOffscreen: Bool { NSApplication.shared.activationPolicy() == .prohibited }

    /// Reference time for ages: the snapshot's `now` offscreen (fixtures), the store's clock live.
    static func now(_ store: Store) -> Date {
        if isOffscreen, let date = store.snap.now.date { return date }
        return store.now()
    }

    static func open(_ thread: String, store: Store, presenter: Presenter) {
        guard store.canAct else { store.showFlash("err.offline", isError: true); return }
        presenter.openInBb(thread)
    }

    /// Down for more than 5 s (the store flips to `.stale`): ears at 40 % with a dashed rim, banners, dim actions
    /// (§4.15).
    static func isStale(_ store: Store) -> Bool {
        if case .stale = store.conn { return true }
        return false
    }

    /// Reduce Motion from either source (the shell's mirror or the presenter's flag).
    static func reduceMotion(_ a11y: StageAccessibility, _ presenter: Presenter) -> Bool {
        a11y.reduceMotion || presenter.reduceMotion
    }
}

/// Text inks with Increase Contrast applied (§7.9: secondary 75 %, tertiary 60 %).
struct CompactInk {
    var increaseContrast: Bool

    var primary: Color { Tokens.Palette.textPrimary.color }
    var secondary: Color { (increaseContrast ? Tokens.Palette.textSecondaryHC : Tokens.Palette.textSecondary).color }
    var tertiary: Color { (increaseContrast ? Tokens.Palette.textTertiaryHC : Tokens.Palette.textTertiary).color }
    var rim: Tokens.RGBA { increaseContrast ? Tokens.Rim.highContrast : Tokens.Rim.standard }
}

extension View {
    /// Font, tracking and the line spacing that reaches the token's line height.
    func compactStyle(_ style: Tokens.TextStyle) -> some View {
        font(style.font).tracking(style.tracking).lineSpacing(style.lineSpacing)
    }
}

/// View-level metrics of the compact package that are not tokens (taken from final-mockup.html).
enum CompactMetric {
    /// Kind glyph in the neck line 1 and in peek rows.
    static let lineGlyph: CGFloat = 14
    /// Widest an ear glyph may get (11 pt tall): one digit + 2 pt gap + 4 pt insets still fit E = 28.
    static let earGlyphMaxWidth: CGFloat = 13
    /// Glyphs inside digest chips, the danger line and the fuel footer.
    static let smallGlyph: CGFloat = 12
    /// Keycap inside a chip.
    static let chipKeycap: CGFloat = 16
    /// Gap between line 1 / line 2 / body blocks of a neck surface.
    static let lineGap: CGFloat = 6
    /// Bottom inset of a neck body (top inset is Tokens.Geometry.neckContentTopInset).
    static let neckBottomInset: CGFloat = 12
    /// Peek: rows have 6 pt inner padding inside the 12 pt surface inset; bottom 8 (§3.3 D5).
    static let peekRowPadding: CGFloat = 6
    static let peekBottomInset: CGFloat = 8
    /// Keycap fill inside a chip (white 12 %, one step above the chip's white 10 %).
    static let chipKeycapFill = Tokens.RGBA.white(0.12)
    /// The capsule's own small shadow (final-mockup.html: 0 6 16 black 45 %) — the D3–D9 shadow would smear the
    /// menu bar under a 26 pt pill.
    static let capsuleShadow = Tokens.RGBA(0, 0, 0, 0.45)
    static let capsuleShadowBlur: CGFloat = 16
    static let capsuleShadowY: CGFloat = 6
    /// Detached cards (capsule mode) key line.
    static let detachedKeyLine: CGFloat = 1
    /// Ear glyph cross-fade id namespace for the toast fold.
    static let foldCheckID = "domovoy.fold.check"
}

// MARK: - Copy

@MainActor
enum CompactCopy {
    /// Presenting mode (§4.14): titles become «Тред · {tag or project}» (WP-4's Format).
    static func title(_ title: Title, project: ProjectRef?, presenting: Bool, strings: Strings) -> String {
        Format.title(title, project: project, presenting: presenting, lang: strings.lang)
    }

    /// Presenting mode: questions, commands, Итог, «Сейчас» and breadcrumbs become «Скрыто».
    static func content(_ text: String, presenting: Bool, strings: Strings) -> String {
        Format.body(text, presenting: presenting, lang: strings.lang)
    }

    /// The hotkey setting as keycap glyphs: `ctrl+option+k` → «⌃⌥K» (order ⌃⌥⇧⌘ as macOS prints it).
    static func chord(_ hotkey: String) -> String {
        HotKeyParser.parse(hotkey)?.display ?? "⌃⌥K"
    }

    /// Copy that names the default chord («Ответить · ⌃⌥K», «⌃⌥K — разобрать») follows the user's hotkey.
    static func withChord(_ text: String, hotkey: String) -> String {
        let chord = chord(hotkey)
        return chord == "⌃⌥K" ? text : text.replacingOccurrences(of: "⌃⌥K", with: chord)
    }
}

// MARK: - Atoms

/// An SF Symbol at a fixed point size in a state colour.
struct CompactGlyph: View {
    let symbol: String
    var size: CGFloat = CompactMetric.lineGlyph
    var color: Color
    var weight: Font.Weight = .semibold

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: weight))
            .foregroundStyle(color)
            .frame(width: size + 2, height: size + 2)
            .accessibilityHidden(true)
    }
}

/// The static progress ring (§7.6): track white 30 %, arc white 62 % for done / total, from 12 o'clock clockwise.
/// `progress == nil` draws the plain track («a plain 30 % circle if no family has children»).
struct CompactRing: View {
    var progress: Double?
    var size: CGFloat = Tokens.Geometry.ringSize
    var stroke: CGFloat = Tokens.Geometry.ringStroke
    var dim = false

    var body: some View {
        ZStack {
            Circle().inset(by: stroke / 2).stroke(Tokens.Palette.ringTrack.color, lineWidth: stroke)
            if let progress, progress > 0 {
                Circle().inset(by: stroke / 2)
                    .trim(from: 0, to: min(1, progress))
                    .stroke(Tokens.Palette.work.color, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A muted keycap (§7.4: 10.5 semibold, 18 pt cap, radius 5, white 10 %).
struct CompactKeycap: View {
    let text: String
    var height: CGFloat = Tokens.Size.keycapHeight
    var ink: Color = Tokens.Palette.textSecondary.color
    var fill: Color = Tokens.Palette.keycap.color

    var body: some View {
        Text(text)
            .compactStyle(Tokens.Typography.keycap)
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 4)
            .frame(minWidth: height, minHeight: height, maxHeight: height)
            .background(RoundedRectangle(cornerRadius: Tokens.Radius.keycap, style: .continuous).fill(fill))
            .accessibilityHidden(true)
    }
}

/// Inline action buttons of the neck (26 pt row, radius 10, 12.5 semibold). Primary = #F5F5F7 with black text.
struct CompactButton: View {
    enum Kind { case primary, secondary }
    let title: String
    var kind: Kind = .secondary
    var symbol: String?
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).compactStyle(Tokens.Typography.button).lineLimit(1)
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(kind == .primary ? Color.black.opacity(0.6) : Tokens.Palette.textSecondary.color)
                }
            }
            .foregroundStyle(kind == .primary ? Tokens.Palette.buttonPrimaryText.color : Tokens.Palette.textPrimary.color)
            .padding(.horizontal, 12)
            .frame(height: Tokens.Space.alertActionRowHeight)
            .background(RoundedRectangle(cornerRadius: Tokens.Radius.button, style: .continuous)
                .fill((kind == .primary ? Tokens.Palette.buttonPrimary : Tokens.Palette.buttonSecondary).color))
            .contentShape(RoundedRectangle(cornerRadius: Tokens.Radius.button, style: .continuous))
            .opacity(enabled ? 1 : 0.4)
            .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// An answer chip `1 Поднять до 120 с` (§4.4): answers on the first click with the 1.5 s unsend window.
struct CompactChip: View {
    let key: String
    let title: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                CompactKeycap(text: key, height: CompactMetric.chipKeycap, ink: Tokens.Palette.textPrimary.color,
                              fill: CompactMetric.chipKeycapFill.color)
                Text(title).compactStyle(Tokens.Typography.lanePill).foregroundStyle(Tokens.Palette.textPrimary.color)
                    .lineLimit(1)
            }
            .padding(.leading, 5)
            .padding(.trailing, 10)
            .frame(height: Tokens.Space.alertActionRowHeight)
            .background(RoundedRectangle(cornerRadius: Tokens.Radius.chip, style: .continuous)
                .fill(Tokens.Palette.fillControl.color))
            .contentShape(RoundedRectangle(cornerRadius: Tokens.Radius.chip, style: .continuous))
            .opacity(enabled ? 1 : 0.4)
            .fixedSize()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(key): \(title)")
    }
}

/// The 8 pt dusty project square (§6.3), here 7 pt as in the neck's line 2.
struct CompactProjectMark: View {
    let mark: Int
    var size: CGFloat = 7

    var body: some View {
        RoundedRectangle(cornerRadius: Tokens.Radius.projectMark, style: .continuous)
            .fill(Tokens.Palette.projectMark(mark).color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Provider badge for non-dominant providers (§6.3): a 15 pt outline chip.
struct CompactProviderBadge: View {
    let name: String

    var body: some View {
        Text(name)
            .compactStyle(Tokens.Typography.providerBadge)
            .foregroundStyle(Tokens.Palette.textSecondary.color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .frame(height: Tokens.Size.providerBadgeHeight)
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous)
                .strokeBorder(Tokens.RGBA.white(0.18).color, lineWidth: 1))
    }
}

/// Category tag (10.5 semibold, +0.3 tracking, tertiary, lowercase).
struct CompactTag: View {
    let tag: String
    var ink: Color

    var body: some View {
        Text(tag.lowercased())
            .compactStyle(Tokens.Typography.tag)
            .foregroundStyle(ink)
            .lineLimit(1)
            .fixedSize()
    }
}

/// Line 1 of every neck surface: glyph · kind word · tag · title … trailing accessories.
struct NeckHeader<Trailing: View>: View {
    let symbol: String
    let color: Tokens.RGBA
    let word: String
    var tag: String?
    let title: String
    var badge: String?
    var glyphID: String?
    var namespace: Namespace.ID?
    @ViewBuilder var trailing: Trailing

    @Environment(\.stageAccessibility) private var a11y

    var body: some View {
        let ink = CompactInk(increaseContrast: a11y.increaseContrast)
        HStack(spacing: 6) {
            glyph
            Text(word).compactStyle(Tokens.Typography.bandLabel).foregroundStyle(color.color).lineLimit(1).fixedSize()
            if let tag, !tag.isEmpty { CompactTag(tag: tag, ink: ink.tertiary) }
            Text(title)
                .compactStyle(Tokens.Typography.bandLabel)
                .foregroundStyle(ink.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)
            if let badge { CompactProviderBadge(name: badge) }
            Spacer(minLength: 4)
            trailing
        }
        .frame(height: 18)
    }

    @ViewBuilder private var glyph: some View {
        let view = CompactGlyph(symbol: symbol, size: CompactMetric.lineGlyph, color: color.color)
        if let glyphID, let namespace {
            view.matchedGeometryEffect(id: glyphID, in: namespace)
        } else {
            view
        }
    }
}

/// The outbound ↗ (amber, 9 pt) after a «Сейчас» line or a danger reason.
struct CompactOutbound: View {
    var body: some View {
        Image(systemName: Tokens.State.outboundSymbol)
            .font(.system(size: Tokens.Size.outboundGlyph, weight: .bold))
            .foregroundStyle(Tokens.Palette.amber.color)
            .accessibilityHidden(true)
    }
}

/// A small tertiary `eye.slash` while presenting mode hides texts (§4.14).
struct CompactPresentingMark: View {
    var body: some View {
        Image(systemName: Tokens.Symbol.presenting)
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(Tokens.Palette.textTertiary.color)
            .accessibilityLabel(Text(verbatim: "presenting"))
    }
}

// MARK: - Surfaces (rim, glint) — always drawn with the stage's measured height

/// NotchShape whose height follows the frame it is laid out in (the stage measures its content in one layout pass,
/// so the silhouette is exact on the first frame, offscreen included). Everything else comes from the ShapeSpec.
struct MeasuredNotchShape: Shape {
    var spec: ShapeSpec

    var animatableData: ShapeSpec.AnimatableData {
        get { spec.animatableData }
        set { spec.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var s = spec
        s.height = rect.height
        return NotchShape(spec: s).path(in: rect)
    }
}

/// The 0.5 pt inner rim on the sides and the bottom only (§3.5): stroke twice as wide, clipped to the inside,
/// masked out above the top shoulders.
struct SilhouetteRim: View {
    let spec: ShapeSpec
    let color: Tokens.RGBA
    var width: CGFloat = Tokens.Rim.width
    var dash: [CGFloat] = []

    var body: some View {
        MeasuredNotchShape(spec: spec)
            .stroke(color.color, style: StrokeStyle(lineWidth: width * 2, dash: dash))
            .clipShape(MeasuredNotchShape(spec: spec))
            .mask(alignment: .top) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: spec.s + 2)
                    Color.black
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
