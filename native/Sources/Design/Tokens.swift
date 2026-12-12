import AppKit
import SwiftUI

// Design tokens: the single source of every colour, glyph, type size, spacing, radius, curve, duration and sound
// parameter in SPEC §3 (geometry constants), §4.16 (motion), §7 (visual system) and §7.8 (sound).
// Owned by WP-0 (lead) and FROZEN after hour 1 — views never hard-code these values. Ask the lead for changes.
//
// Contrast notes are WCAG 2.x ratios on #000 (SPEC §7.2); `Tokens.Contrast` recomputes them in --selftest.

enum Tokens {
    // MARK: - Colour (§7.1, §7.2)

    /// A colour as white/RGB + alpha, so the selftest can compute contrast without AppKit colour spaces.
    struct RGBA: Hashable, Sendable {
        var r: Double, g: Double, b: Double, a: Double

        init(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) { self.r = r; self.g = g; self.b = b; self.a = a }

        /// `#RRGGBB`
        init(hex: UInt32, alpha: Double = 1) {
            self.init(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255, alpha)
        }

        static func white(_ alpha: Double) -> RGBA { RGBA(1, 1, 1, alpha) }

        var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
        var nsColor: NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: a) }
        func opacity(_ alpha: Double) -> RGBA { RGBA(r, g, b, alpha) }

        /// The opaque colour this paints over `background`.
        func over(_ background: RGBA) -> RGBA {
            RGBA(r * a + background.r * (1 - a), g * a + background.g * (1 - a), b * a + background.b * (1 - a), 1)
        }
    }

    enum Palette {
        static let black = RGBA(hex: 0x000000)
        /// Surface of detached cards and the capsule (Чёрный): #0B0B0E at 96 %.
        static let detached = RGBA(hex: 0x0B0B0E, alpha: 0.96)

        /// Titles. 19.3 : 1 on #000.
        static let textPrimary = RGBA.white(0.96)
        /// Meta, «Сейчас», status. 7.8 : 1.
        static let textSecondary = RGBA.white(0.62)
        /// Ages, tags, hints, section headers. 4.6 : 1 (≥ 4.5 — the floor; never go lower).
        static let textTertiary = RGBA.white(0.46)

        /// Increase Contrast variants (§7.9).
        static let textSecondaryHC = RGBA.white(0.75)
        static let textTertiaryHC = RGBA.white(0.60)

        /// Янтарь — needs you: glyph, count, ladder segment, outbound ↗. 12.0 : 1.
        static let amber = RGBA(hex: 0xFFB547)
        /// Коралл — a turn died, failed segment, dangerous rim. 7.5 : 1.
        static let coral = RGBA(hex: 0xFF6B5E)
        /// Мята — done and unread. 12.7 : 1.
        static let mint = RGBA(hex: 0x5CE0A8)
        /// Running / stalled work and the ring: no hue. 7.8 : 1.
        static let work = RGBA.white(0.62)
        /// Ring track behind the arc.
        static let ringTrack = RGBA.white(0.30)
        /// Dozing mark / dim glyphs.
        static let dim = RGBA.white(0.34)
        /// Тишина moon in the right ear.
        static let quietMoon = RGBA.white(0.46)

        /// Primary button: #F5F5F7 with black text (Разрешить, Утвердить, Ответить на всё).
        static let buttonPrimary = RGBA(hex: 0xF5F5F7)
        static let buttonPrimaryText = RGBA(hex: 0x000000)
        /// Secondary button: white 10 % with primary text.
        static let buttonSecondary = RGBA.white(0.10)

        /// Row fill, control fill, option fill (Чёрный).
        static let fillRow = RGBA.white(0.07)
        static let fillControl = RGBA.white(0.10)
        static let fillOption = RGBA.white(0.055)
        /// Focused option and its inner rim (§6.7).
        static let fillOptionFocused = RGBA.white(0.10)
        static let rimOptionFocused = RGBA.white(0.16)
        /// Selected multi-select option fill: amber 14 %.
        static let fillOptionSelected = amber.opacity(0.14)
        /// New-row highlight start (fades to 0 over 1.2 s).
        static let highlightRow = RGBA.white(0.07)
        static let separator = RGBA.white(0.08)
        /// Member-row tree guide.
        static let treeGuide = RGBA.white(0.15)
        /// Capsule divider between left and right content.
        static let capsuleDivider = RGBA.white(0.14)
        /// Keycap fill.
        static let keycap = RGBA.white(0.10)

        /// Dusty project marks, drawn as 8 pt rounded squares (never circles, never saturated). Index = ProjectRef.mark.
        static let projectMarks: [RGBA] = [
            RGBA(hex: 0x8FA3D9), RGBA(hex: 0xB39DDB), RGBA(hex: 0x8CB4C9), RGBA(hex: 0xD4A5B8),
            RGBA(hex: 0xC9B99A), RGBA(hex: 0xA7BFA0), RGBA(hex: 0x9FB0C4), RGBA(hex: 0xC4A3A3),
        ]

        static func projectMark(_ index: Int) -> RGBA { projectMarks[((index % 8) + 8) % 8] }
    }

    /// Стекло (P1, macOS 26 `look = glass`) — values reserved so P1 is a token swap. The notch is never glass.
    enum Glass {
        static let panelTint = 0.62
        static let panelTintReduced = 0.72
        static let detachedTint = 0.35
        static let fillRow = RGBA.white(0.10)
        static let fillControl = RGBA.white(0.14)
        static let fillOption = RGBA.white(0.08)
        static let rim = RGBA.white(0.18)
        static let rimTopHighlight = RGBA.white(0.14)
        static let separator = RGBA.white(0.12)
        static let textSecondary = RGBA.white(0.72)
        static let textTertiary = RGBA.white(0.56)
        /// Black band at the top of the glass panel body, then a 24 pt fade.
        static let fadeHeight: CGFloat = 24
    }

    // MARK: - Rim and shadow (§3.5)

    enum Rim {
        static let width: CGFloat = 0.5
        /// D3–D9 default.
        static let standard = RGBA.white(0.09)
        /// A needs-you alert or card.
        static let needsYou = Palette.amber.opacity(0.30)
        /// A dangerous approval.
        static let danger = Palette.coral.opacity(0.45)
        /// Increase Contrast.
        static let highContrast = RGBA.white(0.30)
        /// Stale connection: the ears get a 1 pt dashed rim.
        static let staleWidth: CGFloat = 1
        static let stale = RGBA.white(0.30)
        static let staleDash: [CGFloat] = [3, 2]
    }

    enum Shadow {
        /// D3–D9 only; ears never cast a shadow.
        static let y: CGFloat = 22
        static let blur: CGFloat = 56
        static let color = RGBA(0, 0, 0, 0.70)
        static let glassY: CGFloat = 18
        static let glassBlur: CGFloat = 44
        static let glassColor = RGBA(0, 0, 0, 0.50)
        /// Window margin around the largest presentation for the shadow.
        static let margin: CGFloat = 40
    }

    // MARK: - State encoding (§7.3): never colour alone

    struct StateStyle: Hashable, Sendable {
        var color: RGBA
        /// SF Symbol name; `nil` = a custom glyph (ring, ladder, mark).
        var symbol: String?
        /// Copy key of the word.
        var key: String
    }

    enum State {
        static let question = StateStyle(color: Palette.amber, symbol: "questionmark.circle.fill", key: "kind.question")
        static let plan = StateStyle(color: Palette.amber, symbol: "checklist", key: "kind.plan")
        static let approval = StateStyle(color: Palette.amber, symbol: "hand.raised.fill", key: "kind.approval")
        static let form = StateStyle(color: Palette.amber, symbol: "rectangle.and.pencil.and.ellipsis", key: "kind.form")
        static let failed = StateStyle(color: Palette.coral, symbol: "exclamationmark.triangle.fill", key: "kind.failed")
        static let done = StateStyle(color: Palette.mint, symbol: "checkmark.circle.fill", key: "kind.done")
        /// Custom ring; fallback symbol `circle.dashed`.
        static let working = StateStyle(color: Palette.work, symbol: nil, key: "band.working")
        static let workingFallbackSymbol = "circle.dashed"
        static let stalled = StateStyle(color: Palette.work, symbol: "hourglass", key: "band.stalled")
        static let queued = StateStyle(color: Palette.textTertiary, symbol: "clock", key: "wait.limit")
        static let idle = StateStyle(color: Palette.textTertiary, symbol: "circle", key: "section.idle")
        static let quiet = StateStyle(color: Palette.quietMoon, symbol: "moon.fill", key: "menu.quiet")
        static let offline = StateStyle(color: Palette.textTertiary, symbol: "wifi.exclamationmark", key: "conn.stale")
        static let limitSymbol = "gauge.with.dots.needle.67percent"
        static let outboundSymbol = "arrow.up.right"
        static let dangerSymbol = "exclamationmark.triangle.fill"

        static func request(_ kind: RequestKind) -> StateStyle {
            switch kind {
            case .question: return question
            case .plan: return plan
            case .approval: return approval
            case .form, .unknown: return form
            }
        }

        static func family(_ state: FamilyState) -> StateStyle {
            switch state {
            case .needs: return question
            case .failed: return failed
            case .stalled: return stalled
            case .running: return working
            case .queued: return queued
            case .done: return done
            case .idle, .unknown: return idle
            }
        }
    }

    /// The compact signs (BR-02): bare, bold shapes that differ without colour — «?» and its kin for a request, a
    /// triangle for a failure, «✓» for an unread result, «×» for no connection; work keeps the ring / the hourglass.
    enum Sign {
        static let result = "checkmark"
        static let failed = "exclamationmark.triangle.fill"
        static let offline = "xmark"
        static let stalled = "hourglass"

        static func request(_ kind: RequestKind) -> String {
            switch kind {
            case .question: return "questionmark"
            case .plan: return "checklist"
            case .approval: return "hand.raised.fill"
            case .form, .unknown: return "rectangle.and.pencil.and.ellipsis"
            }
        }
    }

    // MARK: - Iconography (§7.6)

    enum Symbol {
        static let openInBb = "arrow.up.forward.square"
        static let reply = "arrowshape.turn.up.left"
        static let steer = "arrow.turn.down.right"
        static let stop = "stop.circle"
        static let retry = "arrow.clockwise"
        static let markRead = "checkmark"
        static let archive = "archivebox"
        static let undo = "arrow.uturn.backward"
        static let search = "magnifyingglass"
        static let menu = "ellipsis"
        static let expand = "chevron.right"
        static let collapse = "chevron.down"
        static let back = "chevron.left"
        static let pin = "pin"
        static let presenting = "eye.slash"
        static let mute = "speaker.slash"
        static let questionInReply = "questionmark.bubble"
        static let edit = "pencil"
        /// Reserved for voice (P2).
        static let mic = "mic.fill"
        static let waveform = "waveform"
    }

    // MARK: - Typography (§7.4): fixed sizes, minimum 10.5 pt, no uppercase Cyrillic

    struct TextStyle: Hashable, Sendable {
        enum Family: String, Sendable { case text, display, rounded, mono }
        var family: Family
        var size: CGFloat
        var weight: Weight
        /// Line height in pt (nil = natural).
        var lineHeight: CGFloat?
        var tracking: CGFloat = 0
        var monospacedDigits = false

        enum Weight: String, Sendable { case regular, medium, semibold, bold }

        var font: Font {
            let w: Font.Weight
            switch weight {
            case .regular: w = .regular
            case .medium: w = .medium
            case .semibold: w = .semibold
            case .bold: w = .bold
            }
            let design: Font.Design
            switch family {
            case .text, .display: design = .default
            case .rounded: design = .rounded
            case .mono: design = .monospaced
            }
            let base = Font.system(size: size, weight: w, design: design)
            return monospacedDigits ? base.monospacedDigit() : base
        }

        /// Extra line spacing for SwiftUI `.lineSpacing` to reach `lineHeight`.
        var lineSpacing: CGFloat { max(0, (lineHeight ?? size * 1.2) - size * 1.2) }
    }

    enum Typography {
        static let minimumSize: CGFloat = 10.5
        static let earCount = TextStyle(family: .rounded, size: 12.5, weight: .semibold, lineHeight: nil, monospacedDigits: true)
        static let bandLabel = TextStyle(family: .text, size: 12, weight: .semibold, lineHeight: nil)
        static let rowTitle = TextStyle(family: .text, size: 13, weight: .semibold, lineHeight: 16)
        static let memberTitle = TextStyle(family: .text, size: 12.5, weight: .semibold, lineHeight: nil)
        static let meta = TextStyle(family: .text, size: 11, weight: .regular, lineHeight: 14)
        static let tag = TextStyle(family: .text, size: 10.5, weight: .semibold, lineHeight: nil, tracking: 0.3)
        static let sectionHeader = TextStyle(family: .text, size: 11, weight: .semibold, lineHeight: nil)
        static let lanePill = TextStyle(family: .text, size: 11.5, weight: .medium, lineHeight: nil)
        static let cardPrompt = TextStyle(family: .display, size: 15, weight: .semibold, lineHeight: 21)
        static let optionLabel = TextStyle(family: .text, size: 13, weight: .medium, lineHeight: nil)
        static let optionDescription = TextStyle(family: .text, size: 11, weight: .regular, lineHeight: nil)
        static let button = TextStyle(family: .text, size: 12.5, weight: .semibold, lineHeight: nil)
        static let toastAction = TextStyle(family: .text, size: 11.5, weight: .semibold, lineHeight: nil)
        static let resultLine = TextStyle(family: .text, size: 12.5, weight: .regular, lineHeight: 17)
        static let mono = TextStyle(family: .mono, size: 11, weight: .medium, lineHeight: nil, monospacedDigits: true)
        static let monoCommand = TextStyle(family: .mono, size: 12, weight: .medium, lineHeight: nil)
        static let age = TextStyle(family: .mono, size: 11, weight: .medium, lineHeight: nil, monospacedDigits: true)
        static let keycap = TextStyle(family: .text, size: 10.5, weight: .semibold, lineHeight: nil)
        static let meter = TextStyle(family: .text, size: 11, weight: .regular, lineHeight: nil)
        static let meterDigits = TextStyle(family: .mono, size: 11, weight: .regular, lineHeight: nil, monospacedDigits: true)
        static let providerBadge = TextStyle(family: .text, size: 10.5, weight: .medium, lineHeight: nil)

        static let all: [TextStyle] = [
            earCount, bandLabel, rowTitle, memberTitle, meta, tag, sectionHeader, lanePill, cardPrompt, optionLabel,
            optionDescription, button, toastAction, resultLine, mono, monoCommand, age, keycap, meter, meterDigits,
            providerBadge,
        ]
    }

    /// Russian typography (§7.4): «ёлочки», NBSP before units, decimal comma, spaced en dash.
    enum Typo {
        static let nbsp = "\u{00A0}"
        static let quoteOpenRU = "«", quoteCloseRU = "»"
        static let quoteOpenEN = "\u{201C}", quoteCloseEN = "\u{201D}"
        static let enDash = " – "
        /// Cyrillic titles run about 12 % wider than Latin: budget widths with this factor.
        static let cyrillicWidthFactor: CGFloat = 1.12
    }

    // MARK: - Geometry constants (§3)

    enum Geometry {
        /// Ear width E by digits: 1 digit 28, 2 digits 36, `99+` 44. Both ears always use the same E.
        static let earWidths: [CGFloat] = [28, 36, 44]
        static func earWidth(forCount count: Int) -> CGFloat {
            count >= 100 ? 44 : count >= 10 ? 36 : 28
        }
        /// Ear content insets: 4 pt from the notch edge, 4 pt outside; glyph–count gap 2.
        static let earInsetNotch: CGFloat = 4
        static let earInsetOuter: CGFloat = 4
        static let earGlyphGap: CGFloat = 2
        static let earGlyphSize: CGFloat = 11
        static let ringStroke: CGFloat = 1.6
        static let ringSize: CGFloat = 11
        static let familyRingSize: CGFloat = 17
        static let moonSize: CGFloat = 9
        /// Fuel line: 2 pt bar at y = N.h − 4, width E − 12, radius 1. Amber ≥ 85 %, coral ≥ 95 %.
        static let fuelHeight: CGFloat = 2
        static let fuelBottomInset: CGFloat = 4
        static let fuelSideInset: CGFloat = 6
        static let fuelAmberPercent = 85.0
        static let fuelCoralPercent = 95.0

        /// NotchShape constants per silhouette (§3.2): top shoulder s, flare f, convex top rt, bottom radius r.
        struct Silhouette: Hashable, Sendable { var s: CGFloat, f: CGFloat, rt: CGFloat, r: CGFloat }
        static let ears = Silhouette(s: 6, f: 0, rt: 0, r: 9)
        static let neck = Silhouette(s: 6, f: 12, rt: 10, r: 20)
        static let panel = Silhouette(s: 10, f: 0, rt: 0, r: 24)

        /// Presentation widths (§3.3).
        static let neckBodyWidth: CGFloat = 420
        static let panelWidth: CGFloat = 600
        static let panelWidthSmallScreenMin: CGFloat = 520
        static let panelWidthSmallScreenFactor: CGFloat = 0.46
        static let smallScreenWidth: CGFloat = 1280
        static let planCardWidth: CGFloat = 640
        static let panelMaxHeight: CGFloat = 640
        static let panelBottomClearance: CGFloat = 80
        static let toolbarHeight: CGFloat = 40
        static let footerHeight: CGFloat = 30
        static let footerHeightWithHints: CGFloat = 52
        /// Nod: the ears' bottom edge dips +6 pt.
        static let nodDip: CGFloat = 6
        /// Peek rows.
        static let peekRowHeight: CGFloat = 32
        static let peekMaxRows = 3
        static let peekFuelFooter: CGFloat = 22
        /// Toast: + 22 pt per extra item, max 3.
        static let toastExtraItemHeight: CGFloat = 22
        static let toastMaxItems = 3
        /// Neck surfaces: 12 pt below the band before content, 10 pt top inset in the body.
        static let neckBodyTopGap: CGFloat = 12
        static let neckContentTopInset: CGFloat = 10
        /// Capsule (D9): 26 high, radius 13, 6 pt below the menu bar, 44–240 wide.
        static let capsuleHeight: CGFloat = 26
        static let capsuleRadius: CGFloat = 13
        static let capsuleGap: CGFloat = 6
        static let capsuleMinWidth: CGFloat = 44
        static let capsuleMaxWidth: CGFloat = 240
        /// Detached cards under a capsule: radius 18, 6 pt below it.
        static let detachedRadius: CGFloat = 18
        static let detachedGap: CGFloat = 6
        /// Hot zone lip below the notch / ears.
        static let hotZoneLip: CGFloat = 4
        /// Stage window: 720 × min(screen.h, 720), centred on cx, top-aligned (sized once).
        static let stageWidth: CGFloat = 720
        static let stageMaxHeight: CGFloat = 720
        /// Clearance kept from the first status item (neck rule: ear + shoulder ≤ G − 4).
        static let statusItemClearance: CGFloat = 4
        /// Clamp N: width ≤ 45 % of the screen, height 18…64.
        static let notchMaxWidthFactor: CGFloat = 0.45
        static let notchMinHeight: CGFloat = 18
        static let notchMaxHeight: CGFloat = 64
        /// Auto-hidden menu bar: M = max(N.h + 1, 24).
        static let menuBarMinimum: CGFloat = 24
        /// Assumed free gap right of the notch in P0 (fixed ears).
        static let assumedGap: CGFloat = 44
    }

    // MARK: - «Барон на поводке»: the line under the notch and Барон's reactions

    enum Leash {
        /// Black band the ears silhouette grows by while the line shows; the strokes sit on its centre.
        static let band: CGFloat = 3
        /// Thick = a thread pinned in bb, thin = background work; +0.5 pt under the pointer.
        static let thick: CGFloat = 2
        static let thin: CGFloat = 1
        static let hoverGain: CGFloat = 0.5
        /// Between strokes, and from the notch's corners to the line.
        static let gap: CGFloat = 4
        static let sideInset: CGFloat = 6
        /// The line's pointer zone reaches this far up into the notch (plus the hot-zone lip below).
        static let reach: CGFloat = 7
        /// Volume unknown: even static dashes. The folded background: dots.
        static let dash: [CGFloat] = [5, 2.5]
        static let dots: [CGFloat] = [0.01, 3.5]
        /// No connection: the gap torn in the middle of the line.
        static let tear: CGFloat = 12
        static let done = RGBA.white(0.92)
        static let rest = RGBA.white(0.30)
        static let unknown = RGBA.white(0.62)
        /// The one impulse a new request sends along the line, and its length.
        static let pulseDuration = 0.40
        static let pulseLength: CGFloat = 14
    }

    enum Baron {
        /// Pupils follow a near pointer by at most this many artboard units (100 = Барон's box).
        static let gazeReach: CGFloat = 2.6
        /// Pointer distance (pt) at which the gaze is fully turned.
        static let gazeFull: CGFloat = 36
        /// A request: the head tilts towards the sign once and stays tilted while it waits.
        static let tilt = 16.0
        static let tiltNudge = 5.0
        static let turn = Spring(response: 0.34, damping: 0.58)
        /// An ear up (an unread result) and the two short lifts when a result arrives.
        static let earUpAngle = 140.0
        static let earUpScale: CGFloat = 0.62
        static let earTuckAngle = 9.0
        static let earTuckScale: CGFloat = 0.74
        static let earLift = Spring(response: 0.26, damping: 0.62)
        /// Small enough that a hanging ear never leaves the 28 pt ear.
        static let flapLift = 0.16
        static let flapBeat = 0.09
        static let flapSettle = 0.22
    }

    // MARK: - Spacing and radii (§7.5): concentric

    enum Space {
        /// Vertical rhythm.
        static let unit: CGFloat = 4
        static let rowGap: CGFloat = 2
        static let sectionGap: CGFloat = 10
        static let panelInset: CGFloat = 18
        static let panelFirstContentGap: CGFloat = 8
        static let neckInset: CGFloat = 16
        static let peekInset: CGFloat = 12
        static let capsuleInset: CGFloat = 8
        static let detachedInset: CGFloat = 14
        static let rowInset: CGFloat = 12
        /// Member rows indent 22 pt; grandchildren a further 14 pt; at most 2 levels.
        static let memberIndent: CGFloat = 22
        static let grandchildIndent: CGFloat = 14
        static let maxIndentLevels = 2
        static let alertActionRowHeight: CGFloat = 26
    }

    enum Radius {
        static let panel: CGFloat = 24
        static let neckBody: CGFloat = 20
        static let capsule: CGFloat = 13
        static let detached: CGFloat = 18
        /// Rows and options inside the panel (inset 12).
        static let row: CGFloat = 12
        static let detachedRow: CGFloat = 10
        static let button: CGFloat = 10
        static let chip: CGFloat = 10
        static let codeBox: CGFloat = 8
        static let keycap: CGFloat = 5
        static let projectMark: CGFloat = 2
        static let meterBar: CGFloat = 2
        static let ladderSegment: CGFloat = 0.5
    }

    enum Size {
        static let rowHeight: CGFloat = 46
        static let rowHeightWithChips: CGFloat = 72
        static let memberRowHeight: CGFloat = 40
        static let optionHeight: CGFloat = 46
        static let keycapHeight: CGFloat = 18
        static let optionKeycap: CGFloat = 20
        static let fieldHeight: CGFloat = 34
        static let rowGlyph: CGFloat = 17
        static let projectMark: CGFloat = 8
        static let outboundGlyph: CGFloat = 9
        static let providerBadgeHeight: CGFloat = 15
        static let contextRing: CGFloat = 10
        static let meterBar = CGSize(width: 38, height: 4)
        /// Panel: rows lazy, capped at 60 families; ≈ 10 rows visible at 640 pt.
        static let maxPanelFamilies = 60
        static let stickyNeedsRows = 3
        static let expandedMembers = 3
        static let expandedInnerScrollMax: CGFloat = 240
        static let planScrollMax: CGFloat = 380
        static let cardPromptMaxLines = 4
        static let commandMaxLinesAlert = 2
        static let commandMaxLinesCard = 6
        static let rowTitleMaxWidthPeek: CGFloat = 170
        /// Chips inline in an alert: single question, single choice, ≤ 3 options of ≤ 24 characters.
        static let chipMaxOptions = 3
        static let chipMaxCharacters = 24
    }

    /// Ladder (§6.6): 3 pt segment, 1 pt gap, 10 pt box, ≤ 24 segments (96 pt).
    enum Ladder {
        static let segmentWidth: CGFloat = 3
        static let gap: CGFloat = 1
        static let height: CGFloat = 10
        static let liveHeight: CGFloat = 5
        static let stubHeight: CGFloat = 2
        static let needsNotch: CGFloat = 2
        static let maxSegments = 24
        static let groupsBeyondMax = 5
        static let queuedColor = RGBA.white(0.20)
        static let order: [LadderSeg] = [.done, .live, .queued, .needs, .failed]
        static var maxWidth: CGFloat { CGFloat(maxSegments) * (segmentWidth + gap) - gap }
    }

    /// Context ring shows at ≥ 70 %, coral at ≥ 90 %.
    enum Context {
        static let showPercent = 70.0
        static let coralPercent = 90.0
    }

    /// Meter bars: white 62 % below 85, amber ≥ 85, coral ≥ 95.
    enum Meters {
        static let amberPercent = 85.0
        static let coralPercent = 95.0
        static func color(_ percent: Double) -> RGBA {
            percent >= coralPercent ? Palette.coral : percent >= amberPercent ? Palette.amber : Palette.work
        }
    }

    // MARK: - Motion (§4.16, §7.7)

    struct Spring: Hashable, Sendable {
        var response: Double
        var damping: Double
        var animation: Animation { .spring(response: response, dampingFraction: damping) }
    }

    enum Motion {
        /// Покой → Ушки: content fades in after 120 ms over 160 ms.
        static let dormantToEars = Spring(response: 0.38, damping: 0.86)
        static let earsContentDelay = 0.12
        static let earsContentFade = 0.16
        /// Ушки → Покой: content out over 100 ms first.
        static let earsToDormant = Spring(response: 0.32, damping: 1.0)
        static let earsToDormantFadeOut = 0.10
        /// Кивок: +6 pt easeOut 120 ms, then spring back (≤ 1 pt overshoot); glint 0 → 60 % → 0 over 600 ms. Once.
        static let nodDipDuration = 0.12
        static let nodReturn = Spring(response: 0.30, damping: 0.55)
        static let nodGlintDuration = 0.60
        static let nodGlintPeak = 0.60
        /// Ушки → Сигнал / Итог / Сводка; text rises 6 pt and fades in 180 ms after a 90 ms delay.
        static let earsToNeck = Spring(response: 0.42, damping: 0.80)
        static let textRise: CGFloat = 6
        static let textFade = 0.18
        static let textDelay = 0.09
        /// Сигнал / Сводка → Ушки.
        static let neckToEars = Spring(response: 0.36, damping: 1.0)
        /// Итог → ear: ✓ travels by matchedGeometry; body folds with neckToEars.
        static let toastFold = Spring(response: 0.45, damping: 0.90)
        /// Ушки → Взгляд; rows stagger 30 ms.
        static let earsToPeek = Spring(response: 0.36, damping: 0.86)
        static let peekStagger = 0.03
        /// → Панель; sections stagger 25 ms (max 6).
        static let toPanel = Spring(response: 0.45, damping: 0.82)
        static let panelStagger = 0.025
        static let panelStaggerMax = 6
        /// Панель ↔ Карточка: height spring, content crossfade 160 ms with scale 0.98 → 1.
        static let panelCard = Spring(response: 0.40, damping: 0.88)
        static let cardCrossfade = 0.16
        static let cardScaleFrom: CGFloat = 0.98
        /// Answer confirmation: height −4 pt over 90 ms, then spring; glyph → mint ✓ (400 ms).
        static let answerSquash: CGFloat = 4
        static let answerSquashDuration = 0.09
        static let answerSpring = Spring(response: 0.28, damping: 0.60)
        static let answerTotal = 0.40
        /// Panel → Ушки: content out over 90 ms first.
        static let panelToEars = Spring(response: 0.34, damping: 1.0)
        static let panelContentOut = 0.09
        /// Selection move (j/k); no animation when key repeat > 8 Hz.
        static let selection = Spring(response: 0.16, damping: 1.0)
        static let selectionMaxRepeatHz = 8.0
        /// Counts use `.contentTransition(.numericText())` over 250 ms; glyph crossfade 180 ms; ladder segment 180 ms.
        static let counts = 0.25
        static let glyphCrossfade = 0.18
        static let ladderSegment = 0.18
        /// Band «Ответ отправлен» etc.
        static let flash = 1.2
        /// New row fill highlight white 7 % → 0.
        static let rowHighlight = 1.2
        /// HIG cap check: every transition stays ≤ 0.5 s.
        static let maxTransition = 0.5

        /// Every spring above (the selftest checks the ≤ 0.5 s cap).
        static let allSprings: [Spring] = [dormantToEars, earsToDormant, nodReturn, earsToNeck, neckToEars, toastFold,
                                           earsToPeek, toPanel, panelCard, answerSpring, panelToEars, selection]

        /// Reduce Motion: every spring becomes a 150 ms easeOut crossfade; the nod becomes the glint only.
        static let reducedCrossfade = 0.15
        static func animation(_ spring: Spring, reduceMotion: Bool) -> Animation {
            reduceMotion ? .easeOut(duration: reducedCrossfade) : spring.animation
        }
    }

    // MARK: - Timing (§4, §5)

    enum Timing {
        /// Alert stays 8 s (approvals 12 s); hover pauses; leaving restarts with ≥ 3 s left.
        static let alertSeconds = 8.0
        static let approvalAlertSeconds = 12.0
        static let alertResumeMinimum = 3.0
        static let toastSeconds = 6.0
        static let digestSeconds = 6.0
        /// Hover: dwell 150 ms; velocity gate 1000 pt/s; no peek within 1.5 s after an action; exit grace 350 ms.
        static let hoverDwell = 0.15
        static let hoverVelocityGate: CGFloat = 1000
        static let peekCooldownAfterAction = 1.5
        static let exitGrace = 0.35
        /// Nod limits: one per family per 2 min; requests within 2 s share one nod / alert.
        static let nodPerFamily = 120.0
        static let batchWindow = 2.0
        /// Transient queue ≤ 3, then fold into a digest; helper keeps the last 64 transient ids.
        static let transientQueueMax = 3
        static let transientMemory = 64
        /// Unsend windows: reply 2 s, one-press answer 1.5 s. Undo (mark read, archive): 8 s.
        static let replyUnsend = 2.0
        static let answerUnsend = 1.5
        static let undoWindow = 8.0
        /// Dangerous approvals: hold y / the button 600 ms.
        static let dangerHold = 0.6
        /// Stop: ⌘. twice within 2 s.
        static let stopConfirm = 2.0
        /// Age labels tick at 1 Hz only while the panel is visible.
        static let ageTick = 1.0
        /// Connection: stale after 5 s down; reconnect backoff 0.5 → 8 s, jittered; 1012 → at once.
        static let staleAfter = 5.0
        static let reconnectMin = 0.5
        static let reconnectMax = 8.0
        /// Viewport reports debounce.
        static let viewportDebounce = 0.2
        /// Screen-parameter changes debounce.
        static let screenDebounce = 0.3
        /// Unlock / wake → presence {away:false} after 1.5 s.
        static let wakeDelay = 1.5
        /// «Сейчас»: ≤ 1 change per 2 s per row, a line stays ≥ 1.5 s.
        static let nowLineMinInterval = 2.0
        static let nowLineMinStay = 1.5
    }

    // MARK: - Sound (§7.8): three original cues, synthesised once into PCM

    struct ToneSpec: Hashable, Sendable {
        var frequency: Double
        var attack: Double
        var decay: Double
        /// Level relative to the cue (dB).
        var levelDB: Double = 0
        var waveform: Waveform = .sine
        enum Waveform: String, Sendable { case sine, triangle }
    }

    struct CueSpec: Hashable, Sendable {
        /// Notes in order; `spacing` seconds apart (onset to onset).
        var notes: [[ToneSpec]]
        var spacing: Double
        var lowPassHz: Double
        /// Multiplier on the volume setting.
        var gain: Double
    }

    enum Sound {
        static let sampleRate = 44_100.0
        /// «Тук-тук»: two soft wooden knocks 110 ms apart — 180 Hz body (6 ms attack, 90 ms decay) + 2.4 kHz click at
        /// −20 dB for 8 ms, low-passed at 4 kHz.
        static let knock = CueSpec(
            notes: [[ToneSpec(frequency: 180, attack: 0.006, decay: 0.090),
                     ToneSpec(frequency: 2_400, attack: 0.001, decay: 0.008, levelDB: -20)]],
            spacing: 0.110, lowPassHz: 4_000, gain: 1.0)
        static let knockRepeats = 2
        /// «Готово»: one mallet bell C6 (1047 Hz) with a 2.76× partial at −24 dB; 5 ms attack, 450 ms decay; 0.8 × volume.
        static let done = CueSpec(
            notes: [[ToneSpec(frequency: 1_047, attack: 0.005, decay: 0.450),
                     ToneSpec(frequency: 1_047 * 2.76, attack: 0.005, decay: 0.450, levelDB: -24)]],
            spacing: 0, lowPassHz: 12_000, gain: 0.8)
        /// «Сбой»: two muted triangle notes A3 → F3 (220 → 175 Hz), 140 ms each, low-passed at 1.5 kHz.
        static let fail = CueSpec(
            notes: [[ToneSpec(frequency: 220, attack: 0.005, decay: 0.140, waveform: .triangle)],
                    [ToneSpec(frequency: 175, attack: 0.005, decay: 0.140, waveform: .triangle)]],
            spacing: 0.140, lowPassHz: 1_500, gain: 1.0)
        /// Default level 25 %, perceptual curve v².
        static let defaultVolumePercent = 25
        static func gain(volumePercent: Int) -> Double {
            let v = Double(max(0, min(100, volumePercent))) / 100
            return v * v
        }
        /// ≥ 4 s between any two cues; ≥ 60 s for the same family and cue; excess cues are dropped.
        static let minGap = 4.0
        static let sameFamilyGap = 60.0
        /// The engine stops after 2 s idle so the audio device can sleep.
        static let engineIdleStop = 2.0
        /// While bb is fullscreen (P1) the knock plays at 50 %.
        static let fullscreenFactor = 0.5

        static func spec(_ cue: Cue) -> CueSpec? {
            switch cue {
            case .knock: return knock
            case .done: return done
            case .fail: return fail
            case .unknown: return nil
            }
        }
    }

    // MARK: - Contrast (§7.2) — WCAG 2.x, recomputed by --selftest

    enum Contrast {
        static func luminance(_ c: RGBA) -> Double {
            func channel(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b)
        }

        /// Ratio of `foreground` (composited over `background`) to `background`.
        static func ratio(_ foreground: RGBA, on background: RGBA = Palette.black) -> Double {
            let fg = luminance(foreground.over(background))
            let bg = luminance(background)
            return (max(fg, bg) + 0.05) / (min(fg, bg) + 0.05)
        }

        static let minimumText = 4.5
    }
}

extension Tokens.RGBA {
    /// Shorthand for views: `Tokens.Palette.amber.c`.
    var c: Color { color }
}
