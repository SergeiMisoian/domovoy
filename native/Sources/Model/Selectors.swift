import Foundation

// Derived selectors the views need (SPEC §4.2, §4.6, §4.7, §6.2, §6.6, §6.9, §6.11). Owned by WP-4.
// Pure extensions on the contract Snapshot — the plugin already ranked families and assigned lanes (§6.2), so the
// helper never re-derives lanes or rank; it only slices, orders the peek, pages requests, and filters locally.
// Store forwards the common ones so views can write `store.needsItems`.

/// A row of «Ждут вас»: requests oldest first, then failed families in rank order (newest failure first).
enum NeedsItem: Hashable, Sendable, Identifiable {
    case request(Request)
    case failure(Family)

    var id: String {
        switch self {
        case .request(let r): return r.id
        case .failure(let f): return f.id
        }
    }
}

/// A row of the peek (SPEC §4.6).
enum PeekRow: Hashable, Sendable, Identifiable {
    case request(Request)
    case family(Family)

    var id: String {
        switch self {
        case .request(let r): return r.id
        case .family(let f): return f.id
        }
    }
}

struct PeekRows: Hashable, Sendable {
    var rows: [PeekRow]
    /// «ещё N» when more rows exist.
    var more: Int

    static let empty = PeekRows(rows: [], more: 0)
}

/// Local search hits (SPEC §6.11, P0): requests and families whose title, tag, project or «Сейчас» match.
struct SearchHits: Hashable, Sendable {
    var requests: [Request]
    var families: [Family]
    var isEmpty: Bool { requests.isEmpty && families.isEmpty }
}

extension Snapshot {
    /// Requests of one family (hoisted children included), oldest first.
    func requests(inFamily familyId: String) -> [Request] { requests.filter { $0.familyId == familyId } }

    /// The request a family row opens with ↩ (its oldest, possibly a hoisted grandchild's; SPEC §6.6).
    func requestTarget(forFamily familyId: String) -> Request? { requests.first { $0.familyId == familyId } }

    /// The family a request belongs to.
    func family(of request: Request) -> Family? { family(request.familyId) }

    /// Families of a lane, in rank order.
    func families(inLane lane: FamilyLane) -> [Family] { families.filter { $0.lane == lane } }

    /// Failed families (lane «Ждут», state failed), in rank order.
    var failedFamilies: [Family] { families.filter { $0.lane == .needs && $0.state == .failed } }

    /// «Ждут вас»: requests oldest first, then failed families.
    var needsItems: [NeedsItem] { requests.map(NeedsItem.request) + failedFamilies.map(NeedsItem.failure) }

    /// «В работе»: live families (stalled first, then by activity — the plugin's rank).
    var workingFamilies: [Family] { families(inLane: .working) }

    /// «Готово»: unread completed families, newest first.
    var doneFamilies: [Family] { families(inLane: .done) }

    /// «Спят»: the ≤ 10 most recent idle roots the snapshot carries (`counts.idle` may be larger).
    var idleFamilies: [Family] { families(inLane: .idle) }

    /// Anything to show at all (ears, requests or non-idle families).
    var hasFacts: Bool { !ears.isEmpty || !requests.isEmpty || families.contains { $0.lane != .idle } }

    /// The peek's rows (SPEC §4.6): requests oldest first, failures, stalled then running (and queued) families,
    /// done unread; at most `limit`, with «ещё N».
    func peekRows(limit: Int = Tokens.Geometry.peekMaxRows) -> PeekRows {
        var all: [PeekRow] = requests.map(PeekRow.request)
        all += failedFamilies.map(PeekRow.family)
        let working = workingFamilies
        all += working.filter { $0.state == .stalled }.map(PeekRow.family)
        all += working.filter { $0.state == .running || $0.state == .needs }.map(PeekRow.family)
        all += working.filter { $0.state == .queued }.map(PeekRow.family)
        all += doneFamilies.filter(\.unread).map(PeekRow.family)
        var seen: Set<String> = []
        all = all.filter { seen.insert($0.id).inserted }
        let n = max(0, limit)
        return PeekRows(rows: Array(all.prefix(n)), more: max(0, all.count - n))
    }

    /// «1 из 3» for a request among all pending requests (1-based).
    func pager(forRequest id: String) -> (index: Int, total: Int)? {
        guard let i = requests.firstIndex(where: { $0.id == id }) else { return nil }
        return (i + 1, requests.count)
    }

    /// The request before / after `id` (card pager ← →).
    func neighbour(ofRequest id: String, step: Int) -> Request? {
        guard let i = requests.firstIndex(where: { $0.id == id }) else { return requests.first }
        let j = i + step
        return requests.indices.contains(j) ? requests[j] : nil
    }

    /// Panel footer meters: the two highest windows (SPEC §6.9); empty when meters are off or unavailable.
    var topMeters: [Meter] {
        guard state.settings.meters, let usage else { return [] }
        return Array(usage.sorted { $0.usedPercent > $1.usedPercent }.prefix(2))
    }

    /// The meter behind the fuel line and the peek footer (≥ 85 %), if lit.
    var fuelMeter: Meter? {
        guard state.settings.meters, let usage else { return nil }
        return usage.filter { $0.usedPercent >= Tokens.Meters.amberPercent }.max { $0.usedPercent < $1.usedPercent }
    }

    /// Local search (SPEC §6.11 P0): title, tag, project and the «Сейчас» line, case- and diacritic-insensitive
    /// («ё» matches «е»). An empty query matches nothing.
    func search(_ query: String, lang: Lang) -> SearchHits {
        let needle = Self.fold(query)
        guard !needle.isEmpty else { return SearchHits(requests: [], families: []) }
        func matches(_ fields: [String?]) -> Bool { fields.contains { $0.map { Self.fold($0).contains(needle) } ?? false } }
        let hitRequests = requests.filter { r in
            matches([r.title.text, r.title.tag, r.project.name] + r.breadcrumb.map(\.title.text))
        }
        let hitFamilies = families.filter { f in
            matches([f.title.text, f.title.tag, f.project.name, NowText.render(f.now, lang: lang).text,
                     f.result?.line] + f.members.map(\.title.text))
        }
        return SearchHits(requests: hitRequests, families: hitFamilies)
    }

    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "ru"))
            .replacingOccurrences(of: "ё", with: "е")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension Store {
    /// A snapshot made of only the slices a selector needs, so a view tracks just those (not every patch).
    private func slices(requests r: Bool = false, families f: Bool = false, usage u: Bool = false) -> Snapshot {
        Snapshot(rev: 0, now: "", ears: .none, requests: r ? requests : [], families: f ? families : [], counts: .zero,
                 usage: u ? usage : nil, hygiene: .zero, state: state)
    }

    var needsItems: [NeedsItem] { slices(requests: true, families: true).needsItems }
    var workingFamilies: [Family] { families(in: .working) }
    var doneFamilies: [Family] { families(in: .done) }
    var idleFamilies: [Family] { families(in: .idle) }
    var failedFamilies: [Family] { slices(families: true).failedFamilies }
    var topMeters: [Meter] { slices(usage: true).topMeters }
    var fuelMeter: Meter? { slices(usage: true).fuelMeter }
    func peekRows(limit: Int = Tokens.Geometry.peekMaxRows) -> PeekRows {
        slices(requests: true, families: true).peekRows(limit: limit)
    }
    func requests(inFamily id: String) -> [Request] { requests.filter { $0.familyId == id } }
    func requestTarget(forFamily id: String) -> Request? { requests.first { $0.familyId == id } }
    func pager(forRequest id: String) -> (index: Int, total: Int)? { slices(requests: true).pager(forRequest: id) }
    func neighbour(ofRequest id: String, step: Int) -> Request? { slices(requests: true).neighbour(ofRequest: id, step: step) }
    func search(_ query: String) -> SearchHits { slices(requests: true, families: true).search(query, lang: lang) }

    /// VoiceOver label of the sign (SPEC §7.9): «Домовой: 2 запроса ждут ответа; в работе 3 треда; на поводке
    /// закреплено в bb: 1» — every counter, not only the one the sign shows. The numbers are the last known ones while
    /// the connection is down (the caller appends «Нет связи с bb — данные от …»).
    var earsAccessibilityLabel: String {
        let fuel = ears.fuel != nil && ears.fuel != .unknown ? fuelMeter?.providerName : nil
        return Format.signalAccessibility(knownSignal, quietUntil: quietUntil, fuelProvider: fuel, lang: lang)
    }
}
