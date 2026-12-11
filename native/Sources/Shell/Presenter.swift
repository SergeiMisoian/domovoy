import Foundation
import Observation

// SEAM: owned by WP-3 (native-window-shell) — implement here.
// The presentation state machine of SPEC §4.16: Покой ⇄ Ушки → Кивок → Сигнал / Итог / Сводка, Взгляд, Панель ⇄
// Карточка, Капсула, plus the voice overlay channel. WP-0 froze the types and the method set; the bodies below are
// a minimal stand-in (no timers, no queue, no hover) so views, --render and --selftest run from day one.
// TODO(WP-3): transient queue ≤ 3 → digest fold, 8 s / 12 s / 6 s timers with hover pause, nod limits, Reduce Motion,
// capsule placement, outside-click collapse, pinned, keyboard arming.

/// Panel toolbar lanes (SPEC §4.7): Все · Ждут · В работе · Готово. Not the contract's `FamilyLane`.
enum Lane: String, CaseIterable, Hashable, Sendable {
    case all, needs, working, done

    /// Copy key of the pill.
    var key: String { "lane.\(rawValue)" }
}

/// What a card shows (D7).
enum CardTarget: Hashable, Sendable {
    /// A pending request (question, approval, plan, form) by request id.
    case request(String)
    /// A done family's Итог by family id.
    case result(String)
    /// A failed family by family id.
    case failure(String)
}

/// Presentations D0–D9 (SPEC §3.3, §4.1).
enum Presentation: Hashable, Sendable {
    /// D0 Покой: nothing drawn; hot zone only.
    case dormant
    /// D1 Ушки.
    case ears
    /// D2 Кивок: the ears dip once, then the alert.
    case nod
    /// D3 Сигнал: requests in `ids`, pager at `index`.
    case alert(ids: [String], index: Int)
    /// D3 Сбой (root failure) — an alert of the failure type, by transient id.
    case failure(id: String)
    /// D4 Итог, by transient id.
    case toast(id: String)
    /// D8 Сводка, by transient id.
    case digest(id: String)
    /// D5 Взгляд.
    case peek
    /// D6 Панель.
    case panel(lane: Lane, selection: String?)
    /// D7 Карточка.
    case card(CardTarget)
    /// D9 Капсула (no notch): replaces D1; D3–D8 render as detached cards under it.
    case capsule

    /// Appeared on its own: must obey the neck rule (SPEC §2.4).
    var isUnsolicited: Bool {
        switch self {
        case .alert, .failure, .toast, .digest, .peek: return true
        default: return false
        }
    }

    /// The user opened it (shoulders silhouette).
    var isOpened: Bool {
        switch self {
        case .panel, .card: return true
        default: return false
        }
    }

    /// Compact silhouette (ears / nod / dormant): the stage ignores the mouse.
    var isCompact: Bool {
        switch self {
        case .dormant, .ears, .nod, .capsule: return true
        default: return false
        }
    }
}

/// Voice overlay channel (P2, SPEC §10.16): attaches to any presentation; HUD = left ear + neck.
enum Overlay: Hashable, Sendable {
    case none
    case listening(level: Float, partial: String)
    case thinking
    case speaking(caption: String)
}

/// What a click / hotkey / row asks to open.
enum OpenTarget: Hashable, Sendable {
    /// ⌃⌥K or a click on the ears: the oldest request's card, else the panel.
    case oldestRequestOrPanel
    case panel(lane: Lane, selection: String?)
    case card(CardTarget)
    /// Hover dwell over the hot zone.
    case peek
}

/// How a panel / card was opened (keycap hints show only when keyboard-armed).
enum OpenSource: Hashable, Sendable {
    case hotkey, click, hover, transient
}

@MainActor
@Observable
final class Presenter {
    var mode: Presentation = .dormant
    var overlay: Overlay = .none
    /// Keyboard-armed (opened by hotkey or click): the panel is key, footer hints shown.
    var armed = false
    /// Show keycap hints (opened from the keyboard only).
    var keyHints = false
    /// «Не закрывать».
    var pinned = false
    /// Reduce Motion is on (views pick crossfades from Tokens.Motion).
    var reduceMotion = false
    /// Where the card was opened from (Esc returns to the panel when it was).
    private(set) var cardFromPanel = false
    /// Payloads of the transients currently shown (toast / digest / failure), by id.
    private(set) var transients: [String: Transient] = [:]

    @ObservationIgnored let store: Store
    /// The chosen screen has no notch (capsule mode).
    @ObservationIgnored var capsuleMode = false

    init(store: Store) {
        self.store = store
    }

    /// Where the presenter rests when nothing is open: ears, capsule or dormant.
    var restingMode: Presentation {
        if store.snap.ears.isEmpty && store.conn == .live { return capsuleMode ? .capsule : .dormant }
        return capsuleMode ? .capsule : .ears
    }

    func transient(_ id: String) -> Transient? { transients[id] }

    /// A server transient arrived (already de-duplicated by Store).
    func handle(_ t: Transient) {
        // An open panel or card is never interrupted: the band glints and the row highlights instead (TODO(WP-3)).
        if mode.isOpened { return }
        switch t.kind {
        case .alert(let ids, _, let signal, _):
            guard signal, !ids.isEmpty else { return }
            mode = .alert(ids: ids, index: 0)
        case .failure(_, let signal, _):
            guard signal else { return }
            transients[t.id] = t
            mode = .failure(id: t.id)
        case .toast:
            transients[t.id] = t
            mode = .toast(id: t.id)
        case .digest:
            transients[t.id] = t
            mode = .digest(id: t.id)
        case .unknown:
            return
        }
    }

    /// Open something (click, ⌃⌥K, a row, a toast body).
    func open(_ target: OpenTarget, source: OpenSource = .click) {
        armed = source == .hotkey || source == .click
        keyHints = source == .hotkey
        switch target {
        case .oldestRequestOrPanel:
            if let oldest = store.snap.requests.first {
                cardFromPanel = false
                mode = .card(.request(oldest.id))
            } else {
                mode = .panel(lane: .all, selection: nil)
            }
        case .panel(let lane, let selection):
            mode = .panel(lane: lane, selection: selection)
        case .card(let target):
            if case .panel = mode { cardFromPanel = true } else { cardFromPanel = false }
            mode = .card(target)
        case .peek:
            guard mode.isCompact else { return }
            mode = .peek
        }
    }

    /// Fold everything back to the resting mode (requests stay in the ears).
    func collapse() {
        guard !pinned || !mode.isOpened else { return }
        armed = false
        keyHints = false
        cardFromPanel = false
        transients.removeAll()
        mode = restingMode
    }

    /// Esc: peel one layer — card → panel (if opened from it) → collapse. (Fields and search are view-local.)
    func peel() {
        if case .card = mode, cardFromPanel {
            cardFromPanel = false
            mode = .panel(lane: .all, selection: nil)
            return
        }
        let wasPinned = pinned
        pinned = false
        collapse()
        pinned = wasPinned
    }

    /// The snapshot changed: leave D0 / D1 when facts appear or vanish.
    func factsChanged() {
        switch mode {
        case .dormant, .ears, .capsule: mode = restingMode
        default: break
        }
    }

    /// A key arrived while the stage is key (KeyRouter → here). TODO(WP-3): full grammar of SPEC §5.3.
    func handle(_ command: KeyCommand) {
        switch command {
        case .escape: peel()
        default: break
        }
    }
}
