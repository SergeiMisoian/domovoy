import CoreGraphics
import Foundation

// «Барон на поводке»: what the compact surface says, derived from the plugin's own snapshot — nothing here is
// inferred from timing or from the screen. Pure and synchronous, so `--selftest` and `--render` use the same values.
//   - the SIGN in the right ear, one at a time, by priority: no connection → request → failure → unread result →
//     work. The NUMBER beside it is always the count of exactly what the sign names (requests for a request sign,
//     failed roots, unread results, working families); no connection has no number.
//   - the second layer: an unread result behind a higher sign keeps one of Барон's ears up (`resultWaits`).
//   - the LEASH under the notch: one stroke per family in flight (lane «В работе», or blocked on its own request),
//     thick for a thread pinned in bb (`Family.pinned` ← bb `thread.pinnedAt`), thin for background work; at most
//     five readable strokes — beyond that the background folds into one coarse bundle and the detailed list stays in
//     the panel. Progress is drawn only where the family's child volume is known (`rollup.total > 0`).
// A pinned THREAD is bb's own thread pin. It is unrelated to `state.pinned` («Не закрывать», the panel pin).

/// The sign of the right ear (BR-02), highest priority first.
enum SignalSign: Hashable, Sendable {
    /// The bridge has been down > 5 s: «×», no number.
    case offline
    /// Pending requests; the glyph is the kind of the oldest one.
    case request(RequestKind)
    /// Failed root threads.
    case failed
    /// Unread results; stays until they are read.
    case result
    /// Working families; `progress` only when some of them have children (Σdone / Σtotal).
    case work(progress: Double?)
    /// Every working family is silent.
    case stalled
    case none
}

/// One stroke of the leash.
struct LeashSegment: Hashable, Sendable, Identifiable {
    /// The family (root thread) id, or `LeashSegment.bundleID` for the folded background.
    var id: String
    /// Pinned in bb: the thick stroke beside Барон.
    var pinned: Bool
    /// Waiting for an answer of yours.
    var asking: Bool
    /// Children done / total; nil = volume unknown, no progress is drawn.
    var done: Int?
    var total: Int?
    /// > 0: this stroke stands for that many background families (overloaded view).
    var bundled: Int = 0
    /// Share of the line this stroke takes (a bundle takes every slot left).
    var weight: Int = 1

    static let bundleID = "leash.bundle"

    var isBundle: Bool { bundled > 0 }

    /// 0 … 1 when the volume is known.
    var progress: Double? {
        guard let done, let total, total > 0 else { return nil }
        return min(1, max(0, Double(done) / Double(total)))
    }
}

/// The line under the notch.
struct Leash: Hashable, Sendable {
    var segments: [LeashSegment]
    /// No connection: the line is drawn torn in the middle and carries no strokes.
    var broken = false
    /// Count before folding, including pinned families waiting for an answer.
    var pinnedCount = 0

    static let none = Leash(segments: [])
    /// Readable strokes at 166 pt (BR-03).
    static let maxSegments = 5
    /// Pinned strokes kept individually when the line is overloaded.
    static let maxPinnedWhenFolded = 3

    var isEmpty: Bool { segments.isEmpty && !broken }
    /// A pinned thread is in flight: Барон looks down at its stroke.
    var hasPinned: Bool { segments.contains { $0.pinned } }

    /// x-ranges of the strokes on a line `width` pt wide: strokes fill the line from Барон's side, `gap` pt apart.
    func frames(width: CGFloat, gap: CGFloat = Tokens.Leash.gap) -> [(segment: LeashSegment, range: ClosedRange<CGFloat>)] {
        let slots = segments.reduce(0) { $0 + max(1, $1.weight) }
        guard slots > 0, width > 0 else { return [] }
        let unit = (width - CGFloat(segments.count - 1) * gap) / CGFloat(slots)
        guard unit > 0 else { return [] }
        var x: CGFloat = 0
        var out: [(LeashSegment, ClosedRange<CGFloat>)] = []
        for segment in segments {
            let w = unit * CGFloat(max(1, segment.weight))
            out.append((segment, x...(x + w)))
            x += w + gap
        }
        return out
    }

    /// The stroke at `x` (each stroke owns half of the gap beside it, so the whole line is a target).
    func segment(atX x: CGFloat, width: CGFloat, gap: CGFloat = Tokens.Leash.gap) -> LeashSegment? {
        frames(width: width, gap: gap).first { x >= $0.range.lowerBound - gap / 2 && x <= $0.range.upperBound + gap / 2 }?
            .segment
    }

    /// A new request may be behind another one, or folded into the dotted background.
    func pulseStart(for familyId: String?, width: CGFloat) -> CGFloat? {
        let strokes = frames(width: width)
        if let familyId {
            return strokes.first { $0.segment.id == familyId || $0.segment.isBundle }?.range.lowerBound
        }
        return strokes.first { $0.segment.asking }?.range.lowerBound
    }

    /// Families in flight → strokes. Pinned first, then the plugin's rank; more than five fold the background.
    static func derive(families: [Family]) -> Leash {
        let flying = families.filter { $0.lane == .working || ($0.state == .needs && !$0.requestIds.isEmpty) }
        guard !flying.isEmpty else { return .none }
        func stroke(_ f: Family) -> LeashSegment {
            let known = (f.rollup?.total ?? 0) > 0
            return LeashSegment(id: f.id, pinned: f.pinned, asking: f.state == .needs || !f.requestIds.isEmpty,
                                done: known ? f.rollup?.done : nil, total: known ? f.rollup?.total : nil)
        }
        let pinned = flying.filter(\.pinned)
        let background = flying.filter { !$0.pinned }
        if flying.count <= maxSegments { return Leash(segments: (pinned + background).map(stroke), pinnedCount: pinned.count) }
        let kept = Array(pinned.prefix(maxPinnedWhenFolded))
        let folded = flying.count - kept.count
        var segments = kept.map(stroke)
        segments.append(LeashSegment(id: LeashSegment.bundleID, pinned: false, asking: false, done: nil, total: nil,
                                     bundled: folded, weight: maxSegments - kept.count))
        return Leash(segments: segments, pinnedCount: pinned.count)
    }
}

/// Everything the compact surface shows.
struct WorkSignal: Hashable, Sendable {
    var sign: SignalSign
    /// How many of what the sign names; nil = the sign has no number.
    var count: Int?
    var requests: Int
    var failed: Int
    /// Unread results (they stay until read).
    var results: Int
    var working: Int
    var quiet: Bool
    var leash: Leash

    static let none = WorkSignal(sign: .none, count: nil, requests: 0, failed: 0, results: 0, working: 0, quiet: false,
                                 leash: .none)

    /// An unread result waits (behind the sign, or as the sign itself): one ear stays up.
    var resultWaits: Bool { results > 0 }

    /// Nothing to draw at all (D0 unless Барон idles).
    var isEmpty: Bool { sign == .none && !quiet && leash.isEmpty }

    /// `showsWork` false (`showWork = hover` at rest): the work sign and the leash are held back; what needs you is
    /// not. `stale` = the connection has been down > 5 s.
    static func derive(ears: Ears, counts: Counts, requests: [Request], families: [Family], stale: Bool,
                       showsWork: Bool = true) -> WorkSignal {
        var needs = requests.count
        var kind = requests.first?.kind ?? .question
        var failed = counts.failed
        var results = counts.done
        // The ears are the plugin's own summary of the same facts; they win where they say more.
        switch ears.left {
        case .needs(let glyph, let n):
            if n > needs { needs = n }
            if requests.isEmpty { kind = glyph }
        case .failed(let n): failed = max(failed, n)
        case .done(let n): results = max(results, n)
        case .none: break
        }
        var working = 0
        var stalled = false
        var progress: Double?
        switch ears.right {
        case .work(let n, let p): working = n; progress = p
        case .stalled(let n): working = n; stalled = true
        case .none: break
        }
        let sign: SignalSign
        let count: Int?
        if needs > 0 {
            sign = .request(kind); count = needs
        } else if failed > 0 {
            sign = .failed; count = failed
        } else if results > 0 {
            sign = .result; count = results
        } else if working > 0 {
            sign = stalled ? .stalled : .work(progress: progress); count = working
        } else {
            sign = .none; count = nil
        }
        return WorkSignal(sign: sign, count: count, requests: needs, failed: failed, results: results, working: working,
                          quiet: ears.quiet, leash: Leash.derive(families: families))
            .displayed(stale: stale, showsWork: showsWork)
    }

    /// Keep connection and visibility changes separate from the last known counters for VoiceOver.
    func displayed(stale: Bool, showsWork: Bool) -> WorkSignal {
        var visible = self
        if !showsWork {
            if case .work = sign { visible.sign = .none; visible.count = nil }
            if sign == .stalled { visible.sign = .none; visible.count = nil }
            visible.working = 0
            visible.leash = .none
        }
        if stale {
            visible.sign = .offline
            visible.count = nil
            visible.leash = Leash(segments: [], broken: true)
        }
        return visible
    }
}

/// Where a click or the pointer is on the compact surface (BR-04). The ears are full-size targets; the 1–2 pt line
/// is never the only way to a thread — its zone reaches up into the notch's bottom rows and down through the lip.
enum CompactZone: Hashable, Sendable {
    /// The left ear: Барон → the whole list.
    case baron
    /// The right ear: the sign → its request / result / thread, or the matching list.
    case status
    /// A stroke of the leash (family id, or `LeashSegment.bundleID`).
    case leash(String)
    /// The notch itself: as before, the oldest request or the list.
    case notch

    /// `point` in stage coordinates (y down from the screen's top edge). Notch screens only.
    static func at(_ point: CGPoint, geometry g: StageGeometry, leash: Leash) -> CompactZone {
        let left = g.stageCx - g.notch.width / 2
        let right = g.stageCx + g.notch.width / 2
        if point.x < left { return .baron }
        if point.x > right { return .status }
        if !leash.segments.isEmpty, point.y >= g.notch.height - Tokens.Leash.reach,
           point.y <= g.notch.height + Tokens.Geometry.hotZoneLip {
            let inset = Tokens.Leash.sideInset
            let width = g.notch.width - 2 * inset
            if let segment = leash.segment(atX: point.x - left - inset, width: width) { return .leash(segment.id) }
        }
        return .notch
    }
}

extension Store {
    var signal: WorkSignal { knownSignal.displayed(stale: conn.isStale, showsWork: true) }

    var restingSignal: WorkSignal { knownSignal.displayed(stale: conn.isStale, showsWork: settings.showWork == .always) }
}
