import Foundation
import Observation

// SEAM: owned by WP-4 (native-client+models) — implement here.
// The helper's observable model of the plugin's truth (SPEC §10.14): the current Snapshot, patches applied in rev
// order, the transient de-duplication ring, connection state and the band flash. Views read it from the SwiftUI
// environment (`@Environment(Store.self)`); only BridgeClient writes snapshots and patches.
// WP-0 ships a working reference implementation of replace / apply / receive so every package runs on real data;
// WP-4 owns it from here (TODO(WP-4): stale timer after 5 s down, data-age label, highlight bookkeeping for new rows,
// Equatable row slices for cheap re-renders).

/// Connection to the plugin as the UI should show it (SPEC §4.15).
enum ConnState: Hashable, Sendable {
    /// Before the first snapshot.
    case connecting
    /// Socket open and a snapshot applied.
    case live
    /// Down for > 5 s: ears at 40 % with a dashed rim, «Нет связи с bb — данные от {time}».
    case stale(since: Date)

    var isLive: Bool { self == .live }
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

    init(key: String, args: [String: String] = [:], isError: Bool = false, undoToken: String? = nil) {
        id = UUID(); self.key = key; self.args = args; self.isError = isError; self.undoToken = undoToken
    }
}

@MainActor
@Observable
final class Store {
    /// The plugin's truth. Never edited by views.
    private(set) var snap: Snapshot = .empty
    var conn: ConnState = .connecting
    var flash: Flash?
    /// A snapshot has been applied at least once.
    private(set) var hasSnapshot = false
    /// When the last snapshot / patch arrived (for «данные от 17:40»).
    private(set) var dataAt: Date?

    /// Transients that passed the de-dup ring, in arrival order (Presenter consumes them).
    @ObservationIgnored var onTransient: ((Transient) -> Void)?
    /// A rev gap: the bridge must send `resync` with this rev.
    @ObservationIgnored var onResync: ((Int) -> Void)?
    /// Facts changed (ears / families / requests): Presenter re-evaluates D0 ⇄ D1.
    @ObservationIgnored var onFactsChanged: (() -> Void)?

    @ObservationIgnored private var seenTransients: [String] = []
    @ObservationIgnored private var seenSet: Set<String> = []

    init() {}

    init(snapshot: Snapshot) {
        replace(snapshot)
    }

    /// A full snapshot (hello, resync, GET /v1/snapshot).
    func replace(_ s: Snapshot) {
        snap = s
        hasSnapshot = true
        dataAt = Date()
        if conn != .live { conn = .live }
        onFactsChanged?()
    }

    /// Applies a patch. Returns false (and asks for a resync) on a revision gap; the snapshot is then unchanged.
    @discardableResult
    func apply(_ patch: Patch) -> Bool {
        guard hasSnapshot, patch.rev == snap.rev + 1 else {
            if hasSnapshot && patch.rev <= snap.rev { return true } // stale duplicate: ignore quietly
            onResync?(snap.rev)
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
        snap = next
        dataAt = Date()
        onFactsChanged?()
        return true
    }

    /// De-duplicates a transient (the last 64 ids) and forwards it. Returns false for a repeat.
    @discardableResult
    func receive(_ t: Transient) -> Bool {
        guard !seenSet.contains(t.id) else { return false }
        seenTransients.append(t.id)
        seenSet.insert(t.id)
        if seenTransients.count > Tokens.Timing.transientMemory {
            seenSet.remove(seenTransients.removeFirst())
        }
        onTransient?(t)
        return true
    }

    /// Routes one server message (BridgeClient calls this on the main actor).
    func handle(_ message: ServerMessage) {
        switch message {
        case .snapshot(let s): replace(s)
        case .patch(let p): apply(p)
        case .transient(let t): receive(t)
        case .hello, .bye, .pong, .unknown: break
        }
    }

    func showFlash(_ key: String, args: [String: String] = [:], isError: Bool = false, undoToken: String? = nil) {
        flash = Flash(key: key, args: args, isError: isError, undoToken: undoToken)
    }

    // MARK: Lookups for views

    var requests: [Request] { snap.requests }
    var families: [Family] { snap.families }
    var oldestRequest: Request? { snap.requests.first }
    func family(_ id: String) -> Family? { snap.family(id) }
    func request(_ id: String) -> Request? { snap.request(id) }
    var lang: Lang { snap.state.lang }
    var settings: HelperSettings { snap.state.settings }

    /// Families of a contract lane, in rank order.
    func families(in lane: FamilyLane) -> [Family] { snap.families.filter { $0.lane == lane } }
}
