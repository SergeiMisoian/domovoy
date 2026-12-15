import Foundation
import Observation

// The helper's observable model of the plugin's truth (SPEC §10.14). Owned by WP-4 (native-client+models).
// - `snap`: the current Snapshot; patches apply in rev order. A gap (or a patch before the first snapshot, or after
//   the server restarted with a lower rev) asks for ONE resync (re-asked after 3 s if nothing came) and leaves the
//   snapshot unchanged until the fresh one arrives.
// - transients: de-duplicated over the last 64 ids (restarts and reconnects are idempotent), remembered by id for
//   lookups, buffered until a consumer (the Presenter) is attached, and turned into 1.2 s row highlights and a band
//   glint for an open panel (SPEC §4.4 «Open panel or card»). The helper never infers transients from diffs.
// - connection (SPEC §4.15): `conn` is `.live` while the socket is up, and `.stale(since:)` once it has been down for
//   more than 5 s (ears at 40 % + dashed rim, «Нет связи с bb — данные от {dataAt}»). BridgeClient.bind feeds it.
// - the band flash after an action (SPEC §5.4 «Feedback», 1.2 s; errors stay 4 s; «Отправляется…» until the hold
//   ends). Expiry runs one short task only after an action — nothing ticks while idle.
// Views read it from the environment (`@Environment(Store.self)`); only the bridge writes snapshots and patches.
// Derived selectors for the views live in Selectors.swift.

/// Connection to the plugin as the UI should show it (SPEC §4.15).
enum ConnState: Hashable, Sendable {
    /// Before the first snapshot.
    case connecting
    /// Socket open (or not yet down for 5 s) and a snapshot applied.
    case live
    /// Down for > 5 s: ears at 40 % with a dashed rim, «Нет связи с bb — данные от {time}»; actions refuse.
    case stale(since: Date)

    var isLive: Bool { self == .live }
    var isStale: Bool { if case .stale = self { return true } else { return false } }
}

/// A band flash after an action (SPEC §5.4 «Feedback», 1.2 s), or an error line under the card's buttons.
struct Flash: Hashable, Sendable, Identifiable {
    let id: UUID
    /// Copy key, e.g. "ok.allowed" or "err.resolved".
    var key: String
    var args: [String: String]
    var isError: Bool
    /// ⌘Z target, when the action is undoable.
    var undoToken: String?
    /// When it disappears; nil = until replaced (the «Отправляется…» hold).
    var until: Date?

    init(key: String, args: [String: String] = [:], isError: Bool = false, undoToken: String? = nil, until: Date? = nil) {
        id = UUID(); self.key = key; self.args = args; self.isError = isError; self.undoToken = undoToken
        self.until = until
    }

    /// Band feedback stays 1.2 s; error lines 4 s.
    static let okDuration: TimeInterval = 1.2
    static let errorDuration: TimeInterval = 4
}

/// Appearance belongs to this Mac, independently of the connected BB session.
enum IslandCharacter: String, CaseIterable, Sendable {
    case mario, venom
    static let defaultsKey = "island.character"
    var titleKey: String { "character." + rawValue }
}

@MainActor
@Observable
final class Store {
    @ObservationIgnored private var characterDefaults: UserDefaults?
    var character: IslandCharacter = .mario {
        didSet {
            if character != oldValue { characterDefaults?.set(character.rawValue, forKey: IslandCharacter.defaultsKey) }
        }
    }
    /// The plugin's truth. Never edited by views. Reading `snap` re-renders on every patch; prefer the slices below.
    private(set) var snap: Snapshot = .empty
    /// Fine-grained slices of `snap`, assigned only when they really change, so a view that reads `store.ears`
    /// re-renders on ear facts only — not on the ≤ 4 Hz family patches (SPEC §10.15, P0-02).
    private(set) var ears: Ears = .none
    /// Compact facts only. A title, timestamp or member change need not redraw the ears.
    private(set) var knownSignal = WorkSignal.none
    /// A hello starts a new baseline, including reconnects shorter than the stale threshold.
    private(set) var awaitingBaseline = false
    private(set) var requests: [Request] = []
    private(set) var families: [Family] = []
    private(set) var counts: Counts = .zero
    private(set) var usage: [Meter]?
    private(set) var hygiene: Hygiene = .zero
    private(set) var state: SessionState = .initial
    var conn: ConnState = .connecting
    var flash: Flash?
    /// A snapshot has been applied at least once.
    private(set) var hasSnapshot = false
    /// When the last snapshot / patch arrived (for «данные от 17:40»).
    private(set) var dataAt: Date?
    /// Rows to highlight after a transient arrived (request and family ids → when). Views fade a 7 % fill over
    /// 1.2 s when an id's date changes; entries older than that are pruned on the next transient.
    private(set) var highlights: [String: Date] = [:]
    /// Increments on every new transient: an open panel's band glints instead of showing D2–D4.
    private(set) var glint = 0

    /// Transients that passed the de-dup ring, in arrival order (Presenter consumes them). Setting it delivers any
    /// transients that arrived before a consumer existed.
    @ObservationIgnored var onTransient: ((Transient) -> Void)? {
        didSet { flushPendingTransients() }
    }
    /// A rev gap: the bridge must send `resync` with this rev.
    @ObservationIgnored var onResync: ((Int) -> Void)?
    /// Facts changed (ears / families / requests / connection): Presenter re-evaluates D0 ⇄ D1.
    @ObservationIgnored var onFactsChanged: (() -> Void)?

    /// Down this long → stale (SPEC §4.15). Shortened by the selftest.
    @ObservationIgnored var staleAfter: TimeInterval = Tokens.Timing.staleAfter
    /// Injectable clock (selftest).
    @ObservationIgnored var now: () -> Date = Date.init

    @ObservationIgnored private var seenTransients: [String] = []
    @ObservationIgnored private var seenSet: Set<String> = []
    @ObservationIgnored private var recent: [Transient] = []
    @ObservationIgnored private var pendingTransients: [Transient] = []
    @ObservationIgnored private var resyncAskedAt: Date?
    private var awaitingSnapshot = false
    private var socketUp = false
    @ObservationIgnored private var downSince: Date?
    @ObservationIgnored private var staleTask: Task<Void, Never>?
    @ObservationIgnored private var flashTask: Task<Void, Never>?

    static let resyncRetry: TimeInterval = 3
    static let highlightDuration: TimeInterval = 1.2
    static let recentTransients = 16

    /// Only the supervised app attaches persistent defaults. Previews and tests are isolated.
    init(characterDefaults: UserDefaults? = nil) {
        if let raw = characterDefaults?.string(forKey: IslandCharacter.defaultsKey) {
            character = IslandCharacter(rawValue: raw) ?? .mario
        }
        self.characterDefaults = characterDefaults
    }

    init(snapshot: Snapshot) {
        replace(snapshot)
    }

    // MARK: Snapshot and patches

    /// A full snapshot (hello, resync, GET /v1/snapshot).
    func replace(_ s: Snapshot) {
        publish(s, at: s.now.date ?? now())
        hasSnapshot = true
        awaitingSnapshot = false
        resyncAskedAt = nil
        dataAt = now()
        if conn == .connecting { conn = .live }
        onFactsChanged?()
        awaitingBaseline = false
    }

    /// Applies a patch. Returns false (and asks for a resync) on a revision gap; the snapshot is then unchanged.
    @discardableResult
    func apply(_ patch: Patch) -> Bool {
        guard hasSnapshot else {
            askResync()
            return false
        }
        if patch.rev <= snap.rev { return true } // stale duplicate: ignore quietly
        guard !awaitingSnapshot, patch.rev == snap.rev + 1 else {
            awaitingSnapshot = true
            askResync()
            return false
        }
        var next = snap
        next.rev = patch.rev
        for op in patch.ops {
            switch op {
            case .family(let family):
                if let index = next.families.firstIndex(where: { $0.id == family.id }) {
                    next.families[index] = family
                } else {
                    next.families.append(family)
                }
            case .familyRemove(let id):
                next.families.removeAll { $0.id == id }
            case .order(let ids):
                let rank = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
                next.families.sort { (rank[$0.id] ?? .max, $0.rank) < (rank[$1.id] ?? .max, $1.rank) }
                for index in next.families.indices { next.families[index].rank = index }
            case .requests(let requests): next.requests = requests
            case .ears(let ears): next.ears = ears
            case .counts(let counts): next.counts = counts
            case .usage(let usage): next.usage = usage
            case .hygiene(let hygiene): next.hygiene = hygiene
            case .state(let state): next.state = state
            case .unknown: continue
            }
        }
        publish(next, at: now())
        dataAt = now()
        onFactsChanged?()
        return true
    }

    /// Sets `snap` and each slice that changed (unchanged slices are not touched, so their observers stay quiet).
    private func publish(_ next: Snapshot, at date: Date) {
        snap = next
        let signal = WorkSignal.derive(next, at: date, previous: knownSignal)
        if knownSignal != signal { knownSignal = signal }
        if ears != next.ears { ears = next.ears }
        if requests != next.requests { requests = next.requests }
        if families != next.families { families = next.families }
        if counts != next.counts { counts = next.counts }
        if usage != next.usage { usage = next.usage }
        if hygiene != next.hygiene { hygiene = next.hygiene }
        if state != next.state { state = next.state }
    }

    /// The server said hello with its current rev. A rev below ours means the plugin restarted: patches wait for the
    /// fresh snapshot the server sends next (a quiet baseline, no replays).
    func serverHello(rev: Int) {
        awaitingBaseline = true
        resyncAskedAt = nil
        if hasSnapshot && rev < snap.rev { awaitingSnapshot = true }
    }

    private func askResync() {
        let t = now()
        if let at = resyncAskedAt, t.timeIntervalSince(at) < Self.resyncRetry { return }
        resyncAskedAt = t
        onResync?(snap.rev)
    }

    // MARK: Transients

    /// De-duplicates a transient (the last 64 ids) and forwards it. Returns false for a repeat.
    @discardableResult
    func receive(_ t: Transient) -> Bool {
        guard !seenSet.contains(t.id) else { return false }
        seenTransients.append(t.id)
        seenSet.insert(t.id)
        if seenTransients.count > Tokens.Timing.transientMemory {
            seenSet.remove(seenTransients.removeFirst())
        }
        recent.append(t)
        if recent.count > Self.recentTransients { recent.removeFirst() }
        markHighlights(for: t)
        if let onTransient {
            onTransient(t)
        } else {
            pendingTransients.append(t)
            if pendingTransients.count > Self.recentTransients { pendingTransients.removeFirst() }
        }
        return true
    }

    /// A transient payload seen recently (alert ids, toast items, digest counts), by id.
    func transient(_ id: String) -> Transient? { recent.last { $0.id == id } }

    /// The row ids a transient concerns, with highlight dates (views animate on change).
    func highlightDate(_ id: String) -> Date? { highlights[id] }

    private func markHighlights(for t: Transient) {
        let at = now()
        var ids: [String] = []
        switch t.kind {
        case .alert(let requestIds, _, _, _):
            ids = requestIds + requestIds.compactMap { snap.request($0)?.familyId }
        case .failure(let familyId, _, _): ids = [familyId]
        case .toast(let items, _): ids = items.map(\.familyId)
        case .digest, .unknown: ids = []
        }
        var next = highlights.filter { at.timeIntervalSince($0.value) < Self.highlightDuration }
        for id in ids { next[id] = at }
        highlights = next
        glint &+= 1
    }

    private func flushPendingTransients() {
        guard let onTransient, !pendingTransients.isEmpty else { return }
        let queued = pendingTransients
        pendingTransients.removeAll()
        for t in queued { onTransient(t) }
    }

    /// Routes one server message (BridgeClient calls this on the main actor).
    func handle(_ message: ServerMessage) {
        switch message {
        case .snapshot(let s): replace(s)
        case .patch(let p): apply(p)
        case .transient(let t): receive(t)
        case .hello(let hello): serverHello(rev: hello.rev)
        case .bye, .pong, .handChanged, .unknown: break
        }
    }

    // MARK: Connection (SPEC §4.15)

    /// The socket went up or down (BridgeClient.bind reports every state change).
    func socket(up: Bool) {
        if up {
            socketUp = true
            downSince = nil
            staleTask?.cancel()
            staleTask = nil
            let next: ConnState = hasSnapshot ? .live : .connecting
            if conn != next {
                conn = next
                onFactsChanged?()
            }
            return
        }
        guard socketUp || downSince == nil else { return } // already counting
        socketUp = false
        let since = now()
        downSince = since
        staleTask?.cancel()
        let delay = staleAfter
        staleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, delay) * 1_000_000_000))
            guard !Task.isCancelled, let self, !self.socketUp, self.downSince == since else { return }
            self.conn = .stale(since: since)
            self.onFactsChanged?()
        }
    }

    /// Whether actions may be sent now (a stale connection refuses with «Нет связи с bb — действие не выполнено»).
    var canAct: Bool { !conn.isStale && !awaitingSnapshot }

    /// Screen interaction must stop immediately, without the normal five-second reconnect grace period.
    var hasLiveSnapshot: Bool { socketUp && conn.isLive && hasSnapshot && !awaitingBaseline && !awaitingSnapshot }

    // MARK: Flash

    /// Shows a band flash. `duration` nil = the default (1.2 s, errors 4 s); `.infinity` = until replaced.
    func showFlash(_ key: String, args: [String: String] = [:], isError: Bool = false, undoToken: String? = nil,
                   duration: TimeInterval? = nil) {
        let seconds = duration ?? (isError ? Flash.errorDuration : Flash.okDuration)
        let until = seconds.isFinite ? now().addingTimeInterval(seconds) : nil
        let next = Flash(key: key, args: args, isError: isError, undoToken: undoToken, until: until)
        flash = next
        flashTask?.cancel()
        flashTask = nil
        guard seconds.isFinite else { return }
        let id = next.id
        flashTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            guard !Task.isCancelled, let self, self.flash?.id == id else { return }
            self.flash = nil
        }
    }

    /// Removes the flash (if it is still `id`, when given).
    func clearFlash(_ id: UUID? = nil) {
        guard id == nil || flash?.id == id else { return }
        flashTask?.cancel()
        flashTask = nil
        flash = nil
    }

    // MARK: Lookups for views (more in Selectors.swift)

    var oldestRequest: Request? { requests.first }
    func family(_ id: String) -> Family? { families.first { $0.id == id } }
    func request(_ id: String) -> Request? { requests.first { $0.id == id } }
    var lang: Lang { state.lang }
    var settings: HelperSettings { state.settings }
    var presenting: Bool { state.presenting }
    /// Тишина until this moment (nil = off or already over).
    var quietUntil: Date? {
        guard let until = state.quietUntil?.date, until > now() else { return nil }
        return until
    }

    /// Families of a contract lane, in rank order.
    func families(in lane: FamilyLane) -> [Family] { families.filter { $0.lane == lane } }
}
