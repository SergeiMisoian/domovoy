import Foundation
import Observation
import SwiftUI

// SEAM: owned by WP-3 (native-window-shell).
// The presentation state machine of SPEC §4.16: Покой ⇄ Ушки → Кивок → Сигнал / Итог / Сводка, Взгляд, Панель ⇄
// Карточка, Капсула, plus the voice overlay channel. WP-0 froze the types and the method set; WP-3 implemented:
//   - the transient queue (≤ 3 on stage + waiting; beyond that the waiting items fold into one digest), urgent items
//     (alert / failure) pre-empting a toast or digest, stale alerts dropped when their requests resolved;
//   - timers 8 s (approvals 12 s) / 6 s / 6 s, hover pause, resume with ≥ 3 s left (a toast folds after the pointer
//     leaves), the nod sequence (dip 6 pt in 120 ms, spring back, glint 0 → 60 % → 0 over 600 ms, alert at 420 ms;
//     Reduce Motion: glint only), helper-side gating (an open panel or card turns transients into band glints and
//     row highlights; away mutes everything);
//   - peek on hover dwell (fed by MouseRouter after its 150 ms dwell and velocity gate), no peek within 1.5 s of an
//     action, exit after the grace; outside click; hotkey / click routing (§5.1); Esc peel; default key grammar
//     (lanes, pager, ↩ on the selection, o, ⌘Z, ⌘. twice) after the views' key responders;
//   - one animation per transition (§4.16 table; Reduce Motion → 150 ms easeOut crossfade), applied by the presenter
//     with `withAnimation`, so views only declare the shape and content.
// All timers come from an injectable `ShellClock`: `--selftest` drives this class in virtual time.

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

    /// One visibility rule for drawing, band height, hit testing and actions. A nod reveals the impulse.
    @MainActor
    func signal(in store: Store) -> WorkSignal {
        switch self {
        case .dormant, .ears, .capsule: return store.restingSignal
        default: return store.signal
        }
    }

    /// D3 / D4 / D8: a server transient on the neck (or a detached card under the capsule), with a timeout.
    var isTransient: Bool {
        switch self {
        case .alert, .failure, .toast, .digest: return true
        default: return false
        }
    }

    /// D3–D9 surfaces that take the mouse (monitors installed, click-through outside the shape).
    var isInteractive: Bool { !isCompact }

    /// Key for the content height a view reported for this presentation (selection changes keep the height).
    var layoutKey: String {
        switch self {
        case .alert(let ids, let index): return "alert:\(ids.indices.contains(index) ? ids[index] : ids.first ?? "")"
        case .failure(let id): return "failure:\(id)"
        case .toast(let id): return "toast:\(id)"
        case .digest(let id): return "digest:\(id)"
        case .peek: return "peek"
        case .panel(let lane, _): return "panel:\(lane.rawValue)"
        case .card(.request(let id)): return "card:request:\(id)"
        case .card(.result(let id)): return "card:result:\(id)"
        case .card(.failure(let id)): return "card:failure:\(id)"
        case .dormant, .ears, .nod, .capsule: return ""
        }
    }

    /// Coarse kind for the §4.16 animation table.
    fileprivate var stageKind: StageKind {
        switch self {
        case .dormant: return .dormant
        case .ears, .nod, .capsule: return .compact
        case .alert, .failure, .toast, .digest: return .neck
        case .peek: return .peek
        case .panel: return .panel
        case .card: return .card
        }
    }
}

fileprivate enum StageKind { case dormant, compact, neck, peek, panel, card }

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

/// Tint of a glint: the nod's rim glint and the panel band's glint (§4.3, §4.4).
enum GlintTint: String, Hashable, Sendable {
    case amber, coral, mint

    var color: Tokens.RGBA {
        switch self {
        case .amber: return Tokens.Palette.amber
        case .coral: return Tokens.Palette.coral
        case .mint: return Tokens.Palette.mint
        }
    }
}

/// The nod (D2) as animatable values: views draw the ears with `dip` (StageLayout already folds it into the
/// ShapeSpec) and the rim glint at `glint` opacity in `tint`. `serial` changes once per nod.
struct NodState: Hashable, Sendable {
    /// 0 … 6 pt below N.h.
    var dip: CGFloat = 0
    /// Rim glint opacity 0 … 0.6.
    var glint: Double = 0
    var tint: GlintTint = .amber
    var serial = 0
    /// The left-ear glyph swaps in at the bottom of the dip (§4.3).
    var atBottom: Bool { dip >= Tokens.Geometry.nodDip - 0.01 }
}

/// Барон's one-shot reactions (BR-02), counted from the snapshot's own facts: a request appeared → the head turns to
/// the sign and one impulse runs along the leash; an unread result appeared → two short ear lifts.
struct BaronReaction: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case request, result }
    var request = 0
    var result = 0
    var last: Kind?
    var requestFamilyId: String?
}

/// A transient that arrived while the panel or card was open: the band glints once (§4.4 «Open panel or card»).
struct BandGlint: Hashable, Sendable {
    var serial: Int
    var tint: GlintTint
}

/// One server transient on, or waiting for, the stage.
struct StageItem: Hashable, Sendable, Identifiable {
    enum Kind: Hashable, Sendable {
        case alert(requestIds: [String])
        case failure(familyId: String)
        case toast(familyIds: [String])
        case digest
    }

    var transient: Transient
    var kind: Kind
    /// Dip the ears first (alert with `nod`, every root failure).
    var nod: Bool
    /// Show D3 / D4 / D8 at all (alert `signal`; false = the ears only, maybe a nod).
    var signal: Bool
    /// Synthesised by the helper when the queue overflowed (a digest of what was skipped; `awayMs` = 0).
    var folded = false

    var id: String { transient.id }

    init?(_ t: Transient) {
        transient = t
        switch t.kind {
        case .alert(let ids, let nod, let signal, _):
            guard !ids.isEmpty else { return nil }
            kind = .alert(requestIds: ids); self.nod = nod; self.signal = signal
        case .failure(let familyId, let signal, _):
            kind = .failure(familyId: familyId); nod = true; self.signal = signal
        case .toast(let items, _):
            guard !items.isEmpty else { return nil }
            kind = .toast(familyIds: items.map(\.familyId)); nod = false; signal = true
        case .digest:
            kind = .digest; nod = false; signal = true
        case .unknown:
            return nil
        }
    }

    /// Needs-you items pre-empt a toast or digest on the stage.
    var isUrgent: Bool {
        switch kind {
        case .alert, .failure: return true
        case .toast, .digest: return false
        }
    }

    var tint: GlintTint {
        switch kind {
        case .alert: return .amber
        case .failure: return .coral
        case .toast, .digest: return .mint
        }
    }

    /// Ids a panel row highlight should light up.
    var highlightIds: [String] {
        switch kind {
        case .alert(let ids): return ids
        case .failure(let id): return [id]
        case .toast(let ids): return ids
        case .digest: return []
        }
    }
}

/// What the shell does outside the presenter (wired by the app delegate; no-ops in --render and --selftest).
private extension DigestCounts {
    init(needs: Int, done: Int, failed: Int) {
        self.needs = needs
        self.done = done
        self.failed = failed
    }
}

struct ShellActions {
    /// `open {threadId}` intent + bring bb to the front (§10.8).
    var openThread: @MainActor (_ threadId: String) -> Void = { _ in }
    /// ⌘Z: the held intent, else the last undo token (§5.5).
    var undo: @MainActor () -> Void = {}
    /// ⌘. delegates to IntentBus.stop.
    var stop: @MainActor (_ threadId: String, _ family: Bool) -> Void = { _, _ in }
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
    /// «Не закрывать» (mirrors the plugin's runtime state `state.pinned`).
    var pinned = false
    /// Reduce Motion is on (views pick crossfades from Tokens.Motion).
    var reduceMotion = false
    /// Where the card was opened from (Esc returns to the panel when it was).
    private(set) var cardFromPanel = false
    /// Payloads of the transients currently shown (toast / digest / failure), by id.
    private(set) var transients: [String: Transient] = [:]

    @ObservationIgnored let store: Store
    /// The chosen screen's notch: nil until the shell assigns geometry, true = confirmed notch, false = capsule.
    @ObservationIgnored private var screenHasNotch: Bool?
    /// The chosen screen has no notch (capsule mode). False while geometry is unassigned.
    @ObservationIgnored var capsuleMode: Bool {
        get { screenHasNotch == false }
        set { screenHasNotch = !newValue }
    }

    // MARK: WP-3 additions (read by views and the shell)

    /// The nod's dip and rim glint (D2).
    private(set) var nod = NodState()
    /// A transient arrived while the panel / card was open.
    private(set) var bandGlint: BandGlint?
    /// Request / family ids whose rows light up for 1.2 s (white 7 % → 0).
    private(set) var highlights: Set<String> = []
    /// The pointer is over the hot zone or the visible shape (MouseRouter).
    private(set) var hovering = false
    /// Where it is, in stage coordinates (whole points), while it is there: Барон's pupils follow it.
    private(set) var pointerAt: CGPoint?
    /// The part of the compact surface under it (the stroke of the leash it points at is highlighted and named).
    private(set) var hoverZone: CompactZone?
    /// `--render`: Барон's reactions frozen at one moment.
    var baronFrame: BaronFrame?
    /// Барон's reactions to new requests and results (see `BaronReaction`).
    private(set) var baronReaction = BaronReaction()
    /// Locked or asleep: nothing is drawn (§4.13).
    private(set) var away = false
    /// The transient on stage (D3 / D4 / D8) and the ones waiting (≤ 2 waiting + 1 on stage).
    private(set) var current: StageItem?
    private(set) var queue: [StageItem] = []
    /// The current item's timer is paused by hover.
    private(set) var paused = false
    /// How the open panel / card was opened.
    private(set) var openedBy: OpenSource?
    /// Keys arrive faster than 8 Hz: selection moves without animation (§4.16).
    private(set) var fastKeyRepeat = false
    /// The global hotkey's registration (footer and doctor show a clash in Russian, §5.3).
    var hotkeyReport: HotkeyReport?
    /// Increase Contrast / Reduce Transparency / Low Power, mirrored from the system by the shell.
    var accessibility = StageAccessibility()
    /// Content heights the views reported, per `Presentation.layoutKey`.
    private(set) var contentHeights: [String: CGFloat] = [:]
    /// Width the capsule view reported (0 = estimate from the ears).
    var capsuleWidth: CGFloat = 0
    /// The animation of the last transition (views may reuse it for content).
    private(set) var animation: Animation = .default

    @ObservationIgnored var clock: ShellClock
    @ObservationIgnored var actions = ShellActions()
    /// Every mode change (the shell updates windows, monitors, key status, viewport).
    @ObservationIgnored var onTransition: ((Presentation, Presentation) -> Void)?
    @ObservationIgnored var onKeyRelease: ((UInt16) -> Bool)?
    @ObservationIgnored var onFocusLoss: (() -> Void)?

    @ObservationIgnored private var itemTimer: ShellTimer?
    @ObservationIgnored private var nodTimers: [ShellTimer] = []
    @ObservationIgnored private var glintTimer: ShellTimer?
    @ObservationIgnored private var highlightTimers: [String: ShellTimer] = [:]
    @ObservationIgnored private(set) var deadline: Date?
    @ObservationIgnored private(set) var remaining: TimeInterval?
    @ObservationIgnored private var peekBlockedUntil: Date?
    @ObservationIgnored private var lastKeyAt: Date?
    @ObservationIgnored private let playsIntro: Bool
    @ObservationIgnored private var panelReturn: Presentation = .panel(lane: .all, selection: nil)
    @ObservationIgnored private var responders: [(id: String, handler: @MainActor (KeyCommand) -> Bool)] = []
    @ObservationIgnored private var foldSerial = 0
    /// Requests and unread results of the previous snapshot (nil before the first one: a quiet baseline).
    @ObservationIgnored private var seenRequests: Set<String>?
    @ObservationIgnored private var seenResults: Set<String>?
    @ObservationIgnored private var glintSerial = 0

    init(store: Store, clock: ShellClock? = nil) {
        self.store = store
        self.clock = clock ?? LiveClock.shared
        playsIntro = clock != nil
    }

    // MARK: Resting

    /// Where the presenter rests when nothing is open: ears, capsule or dormant.
    /// Capsule mode always rests in `.capsule`; StageLayout draws nothing (and the hot zone is gone) while the ears
    /// are empty, so the capsule never sits on screen without a fact.
    var restingMode: Presentation {
        if capsuleMode { return .capsule }
        if store.restingSignal.isEmpty && !showsIdleBaron { return .dormant }
        return .ears
    }

    /// Confirmed physical notch, connected, showWork «always», nothing in the ears: rest in `.ears` with Baron instead
    /// of the bare D0, and let hover peek. No Baron before the shell assigns geometry, before the first snapshot,
    /// with «on hover», while presenting or away; stale rests in bare ears and capsule in `.capsule` instead.
    var showsIdleBaron: Bool {
        screenHasNotch == true && store.hasSnapshot && store.conn.isLive && !away && !store.presenting
            && store.settings.showWork == .always && store.signal.isEmpty
    }

    /// The capsule has something to show (ears content, or the stale connection state).
    var capsuleVisible: Bool { !store.signal.isEmpty || !mode.isCompact }

    /// Any row a peek could show (§4.1: hover peeks only if there is any data).
    var hasPeekData: Bool {
        !store.snap.requests.isEmpty || store.snap.families.contains { $0.lane != .idle }
    }

    func transient(_ id: String) -> Transient? { transients[id] }

    /// Keeps a transient's payload without presenting it (--render, tests).
    func keep(_ t: Transient) { transients[t.id] = t }

    // MARK: Transitions

    /// The §4.16 table. Reduce Motion turns every spring into a 150 ms easeOut crossfade.
    static func animation(from: Presentation, to: Presentation, reduceMotion: Bool) -> Animation {
        let M = Tokens.Motion.self
        if reduceMotion { return .easeOut(duration: M.reducedCrossfade) }
        let spring: Tokens.Spring
        switch (from.stageKind, to.stageKind) {
        case (.dormant, .compact): spring = M.dormantToEars
        case (.compact, .dormant): spring = M.earsToDormant
        case (.compact, .compact), (.dormant, .dormant): spring = M.dormantToEars
        case (.neck, .compact), (.neck, .dormant), (.peek, .compact), (.peek, .dormant): spring = M.neckToEars
        case (_, .neck): spring = M.earsToNeck
        case (_, .peek): spring = M.earsToPeek
        case (.panel, .card), (.card, .panel), (.card, .card), (.panel, .panel): spring = M.panelCard
        case (_, .panel), (_, .card): spring = M.toPanel
        case (.panel, _), (.card, _): spring = M.panelToEars
        }
        return spring.animation
    }

    private func go(_ next: Presentation, animation explicit: Animation? = nil) {
        let from = mode
        guard from != next else { return }
        let a = explicit ?? Self.animation(from: from, to: next, reduceMotion: reduceMotion)
        animation = a
        withAnimation(a) { mode = next }
        onTransition?(from, next)
    }

    /// Records a content height a view reported for `mode` (the shell's StageHost calls this).
    func reportContent(height: CGFloat, for mode: Presentation) {
        let key = mode.layoutKey
        guard !key.isEmpty, height > 0, abs((contentHeights[key] ?? 0) - height) > 0.25 else { return }
        if contentHeights.count > 48 { contentHeights.removeAll() }
        contentHeights[key] = height
    }

    func contentHeight(for mode: Presentation) -> CGFloat { contentHeights[mode.layoutKey] ?? 0 }

    // MARK: Transients (SPEC §4.3–§4.5, §4.9, §4.17)

    /// A server transient arrived (already de-duplicated by Store).
    func handle(_ t: Transient) {
        guard let item = StageItem(t) else { return }
        guard !away, store.quietUntil == nil else { return }
        pruneTransients()
        transients[t.id] = t
        // An open panel or card is never interrupted: the band glints and the rows highlight instead.
        if mode.isOpened {
            glint(item)
            return
        }
        if !item.signal {
            // Ears only; a nod if the plugin asked for one and nothing else is on stage.
            if item.nod, current == nil, mode.isCompact, !capsuleMode {
                runNod(tint: item.tint) { [weak self] in self?.settle() }
            }
            return
        }
        if current == nil {
            show(item)
        } else if let shown = current, item.isUrgent, !shown.isUrgent, !paused {
            // A request pre-empts a toast or digest; that one waits and is shown again in full.
            itemTimer?.cancel()
            queue.insert(shown, at: 0)
            current = nil
            show(item)
        } else {
            enqueue(item)
        }
    }

    private func enqueue(_ item: StageItem) {
        if item.isUrgent, let index = queue.firstIndex(where: { !$0.isUrgent }) {
            queue.insert(item, at: index)
        } else {
            queue.append(item)
        }
        foldOverflow()
    }

    /// At most 3 transients on stage + waiting (§4.4 «Batching»); beyond that the waiting ones fold into one digest.
    private func foldOverflow() {
        let limit = Tokens.Timing.transientQueueMax
        guard (current == nil ? 0 : 1) + queue.count > limit else { return }
        let keep = max(0, limit - (current == nil ? 0 : 1) - 1)
        let folded = Array(queue.dropFirst(keep))
        queue = Array(queue.prefix(keep))
        var needs = 0, done = 0, failed = 0
        for item in folded {
            switch item.kind {
            case .alert(let ids): needs += ids.filter { store.request($0) != nil || !store.hasSnapshot }.count
            case .failure: failed += 1
            case .toast(let ids): done += ids.count
            case .digest:
                if case .digest(_, let counts, _) = item.transient.kind {
                    needs += counts.needs; done += counts.done; failed += counts.failed
                }
            }
        }
        foldSerial += 1
        let counts = Self.digestCounts(needs: needs, done: done, failed: failed)
        let t = Transient(id: "fold:\(foldSerial)", at: InstantFormat.string(clock.now),
                          kind: .digest(awayMs: 0, counts: counts, cue: nil))
        guard var item = StageItem(t) else { return }
        item.folded = true
        transients[t.id] = t
        queue.append(item)
    }

    static func digestCounts(needs: Int, done: Int, failed: Int) -> DigestCounts {
        DigestCounts(needs: needs, done: done, failed: failed)
    }

    private func show(_ item: StageItem) {
        cancelNod()
        current = item
        foldOverflow()
        paused = false
        if item.nod, playsIntro, !capsuleMode {
            runNod(tint: item.tint) { [weak self] in self?.present(item) }
        } else {
            present(item)
        }
    }

    /// Puts an item on the neck and starts its timer; skips items that went stale meanwhile.
    private func present(_ item: StageItem) {
        guard current?.id == item.id, !away else { return }
        let presentation: Presentation
        let seconds: TimeInterval
        switch item.kind {
        case .alert(let ids):
            let live = store.hasSnapshot ? ids.filter { store.request($0) != nil } : ids
            guard !live.isEmpty else {
                finishCurrent()
                return
            }
            presentation = .alert(ids: live, index: 0)
            let approval = live.contains { store.request($0)?.kind == .approval }
            seconds = approval ? Tokens.Timing.approvalAlertSeconds : Tokens.Timing.alertSeconds
        case .failure:
            presentation = .failure(id: item.id)
            seconds = Tokens.Timing.alertSeconds
        case .toast:
            presentation = .toast(id: item.id)
            seconds = Tokens.Timing.toastSeconds
        case .digest:
            presentation = .digest(id: item.id)
            seconds = Tokens.Timing.digestSeconds
        }
        go(presentation)
        if hovering {
            paused = true
            remaining = seconds
            deadline = nil
        } else {
            startTimer(seconds)
        }
    }

    private func startTimer(_ seconds: TimeInterval) {
        itemTimer?.cancel()
        deadline = clock.now.addingTimeInterval(seconds)
        remaining = nil
        paused = false
        itemTimer = clock.schedule(after: seconds) { [weak self] in self?.finishCurrent() }
    }

    /// The current transient is done (timeout, outside click, Esc, its requests resolved): next, or fold to rest.
    func finishCurrent() {
        itemTimer?.cancel()
        itemTimer = nil
        deadline = nil
        remaining = nil
        paused = false
        current = nil
        if !queue.isEmpty, !away, !mode.isOpened {
            show(queue.removeFirst())
            return
        }
        if mode.isTransient || mode == .nod { settle() }
    }

    /// Back to rest without touching an open panel / card.
    private func settle() {
        if mode.isOpened { return }
        go(restingMode)
    }

    // MARK: Nod (§4.3)

    /// Dip +6 pt in 120 ms (easeOut), spring back (0.30 / 0.55), rim glint 0 → 60 % → 0 over 600 ms; then `done`
    /// at 420 ms. Reduce Motion: the glint only.
    private func runNod(tint: GlintTint, then done: @escaping @MainActor () -> Void) {
        nodTimers.forEach { $0.cancel() }
        nodTimers.removeAll()
        let M = Tokens.Motion.self
        let serial = nod.serial + 1
        nod = NodState(dip: 0, glint: 0, tint: tint, serial: serial)
        go(.nod, animation: reduceMotion ? .easeOut(duration: M.reducedCrossfade) : .easeOut(duration: M.nodDipDuration))
        if !reduceMotion {
            withAnimation(.easeOut(duration: M.nodDipDuration)) { nod.dip = Tokens.Geometry.nodDip }
        }
        withAnimation(.easeOut(duration: M.nodGlintDuration / 2)) { nod.glint = M.nodGlintPeak }
        nodTimers.append(clock.schedule(after: M.nodDipDuration) { [weak self] in
            guard let self, self.nod.serial == serial, !self.reduceMotion else { return }
            withAnimation(M.nodReturn.animation) { self.nod.dip = 0 }
        })
        nodTimers.append(clock.schedule(after: M.nodGlintDuration / 2) { [weak self] in
            guard let self, self.nod.serial == serial else { return }
            withAnimation(.easeIn(duration: M.nodGlintDuration / 2)) { self.nod.glint = 0 }
        })
        nodTimers.append(clock.schedule(after: Self.nodTotal) { [weak self] in
            guard let self, self.nod.serial == serial else { return }
            if self.nod.dip != 0 { self.nod.dip = 0 }
            done()
        })
    }

    /// 120 ms dip + 300 ms spring back (§4.16 «Кивок … 420 ms, once»).
    static let nodTotal: TimeInterval = 0.42

    /// The nod's values at time `t` after it starts (what the animations above produce): the dip eases out to 6 pt in
    /// 120 ms, then springs back (response 0.30, damping 0.55: ≤ 1 pt overshoot); the glint eases 0 → 0.6 → 0 over
    /// 600 ms. Used by --render for nod frames and by the selftest for the overshoot cap.
    static func nodFrame(at t: TimeInterval, tint: GlintTint = .amber, reduceMotion: Bool = false) -> NodState {
        let M = Tokens.Motion.self
        let peak = Tokens.Geometry.nodDip
        var dip: CGFloat = 0
        if !reduceMotion {
            if t <= M.nodDipDuration {
                let x = max(0, t) / M.nodDipDuration
                dip = peak * CGFloat(1 - (1 - x) * (1 - x))
            } else {
                let s = t - M.nodDipDuration
                let omega = 2 * Double.pi / M.nodReturn.response
                let zeta = M.nodReturn.damping
                let wd = omega * (1 - zeta * zeta).squareRoot()
                let decay = exp(-zeta * omega * s)
                dip = peak * CGFloat(decay * (cos(wd * s) + zeta * omega / wd * sin(wd * s)))
            }
        }
        let half = M.nodGlintDuration / 2
        var glint: Double = 0
        if t <= half {
            let x = max(0, t) / half
            glint = M.nodGlintPeak * (1 - (1 - x) * (1 - x))
        } else if t < M.nodGlintDuration {
            let x = (t - half) / half
            glint = M.nodGlintPeak * (1 - x * x)
        }
        return NodState(dip: dip, glint: glint, tint: tint, serial: 1)
    }

    /// --render: freeze the nod at a frame.
    func showNodFrame(_ frame: NodState) { nod = frame }

    private func cancelNod() {
        nodTimers.forEach { $0.cancel() }
        nodTimers.removeAll()
        if nod.dip != 0 || nod.glint != 0 { nod = NodState(dip: 0, glint: 0, tint: nod.tint, serial: nod.serial + 1) }
    }

    // MARK: Glints and highlights (an open panel / card)

    private func glint(_ item: StageItem) {
        glintSerial += 1
        bandGlint = BandGlint(serial: glintSerial, tint: item.tint)
        let serial = glintSerial
        glintTimer?.cancel()
        glintTimer = clock.schedule(after: Tokens.Motion.nodGlintDuration) { [weak self] in
            guard let self, self.bandGlint?.serial == serial else { return }
            self.bandGlint = nil
        }
        let ids = Set(item.highlightIds)
        guard !ids.isEmpty else { return }
        highlights.formUnion(ids)
        for id in ids {
            highlightTimers[id]?.cancel()
            highlightTimers[id] = clock.schedule(after: Tokens.Motion.rowHighlight) { [weak self] in
                guard let self else { return }
                self.highlightTimers[id] = nil
                withAnimation(.easeOut(duration: Tokens.Motion.rowHighlight)) { _ = self.highlights.remove(id) }
            }
        }
    }

    private func pruneTransients() {
        guard transients.count > 16 else { return }
        var keep = Set(queue.map(\.id))
        if let current { keep.insert(current.id) }
        switch mode {
        case .toast(let id), .digest(let id), .failure(let id): keep.insert(id)
        default: break
        }
        let newest = transients.values.sorted { $0.at > $1.at }.prefix(8).map(\.id)
        keep.formUnion(newest)
        transients = transients.filter { keep.contains($0.key) }
    }

    // MARK: Pointer (MouseRouter → here)

    /// The pointer entered / left the hot zone or the visible shape (immediate; no dwell).
    /// Hover pauses a transient's timer; leaving restarts it with ≥ 3 s left (a toast folds right after the pointer
    /// leaves, §4.5).
    func pointer(inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
        guard current != nil, mode.isTransient else { return }
        if inside {
            guard !paused else { return }
            let left = deadline.map { max(0, $0.timeIntervalSince(clock.now)) } ?? Tokens.Timing.alertSeconds
            itemTimer?.cancel()
            itemTimer = nil
            remaining = left
            deadline = nil
            paused = true
        } else if paused {
            let left = remaining ?? Tokens.Timing.alertResumeMinimum
            if case .toast = mode {
                startTimer(min(left, Tokens.Timing.exitGrace))
            } else {
                startTimer(max(left, Tokens.Timing.alertResumeMinimum))
            }
        }
    }

    /// The pointer moved inside the hot zone or the visible shape (`nil` = it left). Reuses MouseRouter's samples:
    /// no monitor and no timer of its own. Whole points only, so a resting pointer re-renders nothing.
    func pointerMoved(_ point: CGPoint?, zone: CompactZone?) {
        let rounded = point.map { CGPoint(x: $0.x.rounded(), y: $0.y.rounded()) }
        if pointerAt != rounded { pointerAt = rounded }
        if hoverZone != zone { hoverZone = zone }
    }

    /// The leash stroke under the pointer (a family id, or `LeashSegment.bundleID`).
    var hoveredLeashId: String? {
        if case .leash(let id)? = hoverZone { return id }
        return nil
    }

    /// Hover dwell (150 ms, slow pointer) over the hot zone: D5 Взгляд, if there is anything to show.
    func hoverDwell() {
        guard !away, mode.isCompact, mode != .nod, current == nil, hasPeekData || showsIdleBaron else { return }
        if let until = peekBlockedUntil, clock.now < until { return }
        if capsuleMode && !capsuleVisible { return }
        go(.peek)
    }

    /// The pointer stayed outside for the exit grace (350 ms): the peek closes.
    func hoverLeft() {
        if mode == .peek { go(restingMode) }
    }

    /// A click outside the visible shape (global monitor).
    func outsideClick() {
        switch mode {
        case .peek: go(restingMode)
        case .alert, .failure, .toast, .digest: finishCurrent() // folds; a request stays in the ears
        case .panel, .card: if !pinned { collapse() }
        default: break
        }
    }

    /// A click on the hot zone (ears, notch, capsule). ⌘-click opens the top item in bb (§5.1).
    func clickEars(command: Bool = false) {
        if command {
            if let id = topThreadId { openInBb(id) }
            return
        }
        open(.oldestRequestOrPanel, source: .click)
    }

    /// A click on the compact surface by zone (BR-04): Барон → the whole list; the sign → its one request / result /
    /// thread, else the matching list; a stroke of the leash → the list on that thread's row; the notch → as before.
    /// ⌘-click opens the zone's thread in bb. Every card keeps its own confirmations: nothing is answered, approved
    /// or marked read from here.
    func clickCompact(_ zone: CompactZone, command: Bool = false) {
        switch zone {
        case .notch:
            clickEars(command: command)
        case .baron:
            if command {
                if let id = topThreadId { openInBb(id) }
                return
            }
            open(.panel(lane: .all, selection: nil), source: .click)
        case .status:
            guard let target = statusTarget else {
                clickEars(command: command)
                return
            }
            if command, let id = target.threadId {
                openInBb(id)
                return
            }
            open(target.open, source: .click)
        case .leash(let id):
            guard id != LeashSegment.bundleID, let family = store.family(id) else {
                // Requests without running work have no row in the working lane.
                let lane: Lane = store.requests.isEmpty ? .working : .all
                open(.panel(lane: lane, selection: nil), source: .click)
                return
            }
            if command {
                openInBb(id)
            } else {
                let row = family.lane == .needs ? store.requestTarget(forFamily: id)?.id : nil
                open(.panel(lane: .all, selection: row ?? id), source: .click)
            }
        }
    }

    /// Only the first 60 active families are listed. Both clicks must respect the full count on the sign.
    private var statusTarget: (open: OpenTarget, threadId: String?)? {
        let signal = mode.signal(in: store)
        let single = signal.count == 1
        switch signal.sign {
        case .none:
            return nil
        case .offline:
            return (.panel(lane: .all, selection: nil), nil)
        case .request:
            let first = store.requests.first
            if single, let first { return (.card(.request(first.id)), first.threadId) }
            return (.panel(lane: .needs, selection: first?.id), nil)
        case .failed:
            let id = store.failedFamilies.first?.id
            if single, let id { return (.card(.failure(id)), id) }
            return (.panel(lane: .needs, selection: id), nil)
        case .result:
            let id = store.doneFamilies.first?.id
            if single, let id { return (.card(.result(id)), id) }
            return (.panel(lane: .done, selection: id), nil)
        case .work, .stalled:
            let id = single ? store.workingFamilies.first?.id : nil
            return (.panel(lane: .working, selection: id), id)
        }
    }

    /// No peek within 1.5 s after an action (§4.6). Views call it after any button / key action.
    func noteAction() {
        peekBlockedUntil = clock.now.addingTimeInterval(Tokens.Timing.peekCooldownAfterAction)
    }

    // MARK: Opening and closing

    /// ⌃⌥K (§5.1): toggles; on a transient opens that item's card; otherwise the oldest request's card or the panel.
    func hotkey() {
        if mode.isOpened {
            forceCollapse()
            return
        }
        switch mode {
        case .alert(let ids, let index):
            let id = ids.indices.contains(index) ? ids[index] : ids.first
            if let id { open(.card(.request(id)), source: .hotkey) } else { open(.oldestRequestOrPanel, source: .hotkey) }
        case .failure(let id):
            if case .failure(let familyId, _, _)? = transients[id]?.kind {
                open(.card(.failure(familyId)), source: .hotkey)
            } else {
                open(.oldestRequestOrPanel, source: .hotkey)
            }
        case .toast(let id):
            if case .toast(let items, _)? = transients[id]?.kind, let first = items.first {
                open(.card(.result(first.familyId)), source: .hotkey)
            } else {
                open(.panel(lane: .all, selection: nil), source: .hotkey)
            }
        case .digest, .peek:
            open(.panel(lane: .all, selection: nil), source: .hotkey)
        default:
            open(.oldestRequestOrPanel, source: .hotkey)
        }
    }

    /// Open something (click, ⌃⌥K, a row, a toast body).
    func open(_ target: OpenTarget, source: OpenSource = .click) {
        if case .peek = target {
            guard mode.isCompact else { return }
            go(.peek)
            return
        }
        // The user is looking now: whatever waited on the stage is moot (it stays in the ears / rows).
        clearStage()
        armed = source == .hotkey || source == .click
        keyHints = source == .hotkey
        openedBy = source
        switch target {
        case .oldestRequestOrPanel:
            if let oldest = store.snap.requests.first {
                cardFromPanel = false
                go(.card(.request(oldest.id)))
            } else {
                go(.panel(lane: .all, selection: nil))
            }
        case .panel(let lane, let selection):
            go(.panel(lane: lane, selection: selection))
        case .card(let target):
            if case .panel = mode {
                cardFromPanel = true
                panelReturn = mode
            } else if case .card = mode {
                // card → card keeps where Esc returns to
            } else {
                cardFromPanel = false
            }
            go(.card(target))
        case .peek:
            break
        }
    }

    /// Fold everything back to the resting mode (requests stay in the ears). An open panel / card stays when pinned.
    func collapse() {
        guard !pinned || !mode.isOpened else { return }
        if mode.isTransient, current != nil {
            finishCurrent()
            return
        }
        armed = false
        keyHints = false
        cardFromPanel = false
        openedBy = nil
        cancelNod()
        if !mode.isOpened { transients = transients.filter { key, _ in queue.contains { $0.id == key } } }
        go(restingMode)
    }

    /// Esc / ⌃⌥K / «‹ Все»: closes even when pinned.
    func forceCollapse() {
        let wasPinned = pinned
        pinned = false
        collapse()
        pinned = wasPinned
    }

    /// Esc: peel one layer — card → panel (if opened from it) → collapse. (Fields and search are view-local and
    /// handled by the views' key responders first.)
    func peel() {
        switch mode {
        case .card where cardFromPanel:
            cardFromPanel = false
            go(panelReturn)
        case .panel, .card:
            forceCollapse()
        case .alert, .failure, .toast, .digest:
            finishCurrent()
        case .peek:
            go(restingMode)
        default:
            break
        }
    }

    /// After an answer in a card (§4.8): the next request, else back to the panel, else collapse when the card was
    /// opened by the hotkey and nothing else waits.
    func answered(_ requestId: String) {
        noteAction()
        guard case .card = mode else { return }
        if let next = store.snap.requests.first(where: { $0.id != requestId }) {
            go(.card(.request(next.id)))
        } else if cardFromPanel {
            cardFromPanel = false
            go(panelReturn)
        } else if openedBy == .hotkey {
            forceCollapse()
        } else {
            go(.panel(lane: .all, selection: nil))
        }
    }

    /// Open a thread in bb (`o`, ⌘-click, «Открыть в bb»): intent + activation; the panel collapses unless pinned.
    func openInBb(_ threadId: String) {
        noteAction()
        actions.openThread(threadId)
        if mode.isTransient { finishCurrent() } else if mode.isOpened || mode == .peek { collapse() }
    }

    /// Panel selection (j/k, clicks); the shell keeps it in the presentation.
    func select(_ id: String?) {
        if case .panel(let lane, let old) = mode, old != id { mode = .panel(lane: lane, selection: id) }
    }

    /// Panel lane (toolbar pills, Tab).
    func setLane(_ lane: Lane) {
        if case .panel(let old, _) = mode, old != lane { go(.panel(lane: lane, selection: nil)) }
    }

    /// The alert pager «1 из 3 ›».
    func page(_ delta: Int) {
        guard case .alert(let ids, let index) = mode, ids.count > 1 else { return }
        let next = (index + delta + ids.count) % ids.count
        go(.alert(ids: ids, index: next), animation: Tokens.Motion.animation(Tokens.Motion.panelCard, reduceMotion: reduceMotion))
    }

    /// Hides the stage (lock / sleep) or shows it again; everything transient is dropped while away — the plugin
    /// holds the truth and sends one digest on return (§4.13).
    func setAway(_ value: Bool) {
        guard away != value else { return }
        away = value
        guard value else { return }
        clearStage()
        hovering = false
        pointerAt = nil
        hoverZone = nil
        armed = false
        keyHints = false
        cardFromPanel = false
        openedBy = nil
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) { mode = restingMode }
        onTransition?(mode, mode)
    }

    private func clearStage() {
        glintTimer?.cancel()
        glintTimer = nil
        bandGlint = nil
        for timer in highlightTimers.values { timer.cancel() }
        highlightTimers.removeAll()
        highlights.removeAll()
        itemTimer?.cancel()
        itemTimer = nil
        queue.removeAll()
        current = nil
        deadline = nil
        remaining = nil
        paused = false
        cancelNod()
    }

    /// The snapshot changed: leave D0 / D1 when facts appear or vanish; drop an alert whose requests resolved.
    func factsChanged() {
        if store.quietUntil != nil, current != nil || mode == .nod {
            clearStage()
            settle()
        }
        if store.hasSnapshot, pinned != store.snap.state.pinned { pinned = store.snap.state.pinned }
        noteBaronFacts()
        switch mode {
        case .dormant, .ears, .capsule:
            go(restingMode)
        case .alert(let ids, let index):
            let live = ids.filter { store.request($0) != nil }
            if live.isEmpty {
                finishCurrent()
            } else if live != ids {
                go(.alert(ids: live, index: min(index, live.count - 1)))
            }
        case .peek:
            if !hasPeekData && !showsIdleBaron { go(restingMode) }
        case .panel(let lane, let selection):
            if let selection, !selectableIds(lane).contains(selection) {
                mode = .panel(lane: lane, selection: nil)
            }
        default:
            break
        }
    }

    /// Compares the snapshot's requests and unread results with the previous ones. The first snapshot is the
    /// baseline; nothing reacts while away, in Тишина, presenting, without a connection, or with Reduce Motion / Low
    /// Power. A request outranks a result: when both arrive together only the request reacts — the ear just rises.
    private func noteBaronFacts() {
        guard store.hasSnapshot else { return }
        let requests = Set(store.snap.requests.map(\.id))
        let results = Set(store.doneFamilies.map(\.id))
        defer {
            seenRequests = requests
            seenResults = results
        }
        guard !store.awaitingBaseline, let seenRequests, let seenResults else { return }
        let allowed = !away && store.conn.isLive && store.quietUntil == nil && !store.snap.ears.quiet
            && !store.presenting && !reduceMotion && !accessibility.reduceMotion && !accessibility.lowPower
        guard allowed, !mode.isOpened else { return }
        if let newRequest = store.requests.first(where: { !seenRequests.contains($0.id) }) {
            baronReaction.request &+= 1
            baronReaction.last = .request
            baronReaction.requestFamilyId = newRequest.familyId
        } else if !results.isSubset(of: seenResults), requests.isEmpty {
            baronReaction.result &+= 1
            baronReaction.last = .result
            baronReaction.requestFamilyId = nil
        }
    }

    // MARK: Keys (KeyRouter → here)

    /// Views register a responder while visible (top-most first); it returns true when it handled the key.
    func pushKeyResponder(_ id: String, _ handler: @escaping @MainActor (KeyCommand) -> Bool) {
        responders.removeAll { $0.id == id }
        responders.append((id, handler))
    }

    func removeKeyResponder(_ id: String) {
        responders.removeAll { $0.id == id }
    }

    /// The context KeyRouter needs (← / → page in a card).
    var keyContext: KeyContext {
        if case .card = mode { return .card }
        return .panel
    }

    /// A key arrived while the stage is key: views' responders first, then the shell's default grammar (§5.3).
    func handle(_ command: KeyCommand) {
        let now = clock.now
        if let last = lastKeyAt {
            let fast = now.timeIntervalSince(last) < 1 / Tokens.Motion.selectionMaxRepeatHz
            if fast != fastKeyRepeat { fastKeyRepeat = fast }
        }
        lastKeyAt = now
        for responder in responders.reversed() where responder.handler(command) { return }
        switch command {
        case .escape:
            peel()
        case .laneNext, .lanePrev:
            guard case .panel(let lane, _) = mode else { return }
            setLane(nextLane(from: lane, forward: command == .laneNext))
        case .pageNext, .pagePrev:
            let delta = command == .pageNext ? 1 : -1
            if case .alert = mode {
                page(delta)
            } else if case .card(.request(let id)) = mode {
                let ids = store.snap.requests.map(\.id)
                if let index = ids.firstIndex(of: id), ids.count > 1 {
                    go(.card(.request(ids[(index + delta + ids.count) % ids.count])))
                }
            }
        case .next, .prev:
            guard case .panel(let lane, let selection) = mode else { return }
            let ids = selectableIds(lane)
            guard !ids.isEmpty else { return }
            let index = selection.flatMap { ids.firstIndex(of: $0) }
            let next: Int
            if let index { next = command == .next ? min(ids.count - 1, index + 1) : max(0, index - 1) } else { next = 0 }
            select(ids[next])
        case .open:
            openSelection()
        case .openInBb:
            if let id = focusedThreadId { openInBb(id) }
        case .undo:
            actions.undo()
            noteAction()
        case .stop:
            guard let id = focusedThreadId else { return }
            let family = store.family(id)?.isFamily == true
            actions.stop(id, family)
            noteAction()
        default:
            break
        }
    }

    private func nextLane(from lane: Lane, forward: Bool) -> Lane {
        let lanes = store.snap.counts.lanes
        let visible = Lane.allCases.filter { l in
            switch l {
            case .all: return true
            case .needs: return lanes.needs > 0 || !store.snap.requests.isEmpty
            case .working: return lanes.working > 0
            case .done: return lanes.done > 0
            }
        }
        guard let index = visible.firstIndex(of: lane) else { return .all }
        let step = forward ? 1 : -1
        return visible[(index + step + visible.count) % visible.count]
    }

    /// Row ids in panel order for a lane: requests, then failed, running and done families (§4.7 sections).
    func selectableIds(_ lane: Lane) -> [String] {
        let requests = store.snap.requests.map(\.id)
        func families(_ l: FamilyLane) -> [String] { store.snap.families.filter { $0.lane == l }.map(\.id) }
        switch lane {
        case .all: return requests + families(.needs) + families(.working) + families(.done)
        case .needs: return requests + families(.needs)
        case .working: return families(.working)
        case .done: return families(.done)
        }
    }

    /// ↩ / Space on the selection (or on the alert): open its card.
    func openSelection() {
        switch mode {
        case .alert(let ids, let index):
            if ids.indices.contains(index) { open(.card(.request(ids[index])), source: openedBy ?? .click) }
        case .panel(_, let selection?):
            if let target = cardTarget(for: selection) { open(.card(target), source: openedBy ?? .click) }
        default:
            break
        }
    }

    /// What ↩ opens for a row id: a request → its card; a family with a (hoisted) request → that request's card;
    /// a failed family → the failure card; a done family → the result card.
    func cardTarget(for id: String) -> CardTarget? {
        if store.request(id) != nil { return .request(id) }
        guard let family = store.family(id) else { return nil }
        if let request = family.requestIds.first(where: { store.request($0) != nil }) { return .request(request) }
        switch family.state {
        case .failed: return .failure(id)
        case .done: return .result(id)
        default: return family.result != nil ? .result(id) : nil
        }
    }

    /// The thread `o` / ⌘. act on: the card's thread, the selected row, the alert's request.
    var focusedThreadId: String? {
        switch mode {
        case .card(.request(let id)): return store.request(id)?.threadId
        case .card(.result(let id)), .card(.failure(let id)): return id
        case .panel(_, let selection?):
            return store.request(selection)?.threadId ?? store.family(selection)?.id
        case .alert(let ids, let index):
            return ids.indices.contains(index) ? store.request(ids[index])?.threadId : nil
        case .failure(let id):
            if case .failure(let familyId, _, _)? = transients[id]?.kind { return familyId }
            return nil
        default:
            return nil
        }
    }

    /// ⌘-click on the ears: the oldest request's thread, else the top-ranked family.
    var topThreadId: String? {
        store.snap.requests.first?.threadId ?? store.snap.families.first { $0.lane != .idle }?.id
    }
}
