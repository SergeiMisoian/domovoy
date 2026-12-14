import CoreGraphics
import Foundation

/// One independent root in Domovoy. A hoisted request owns its family's slot but opens the actual asking thread.
struct ThreadStrip: Hashable, Sendable, Identifiable {
    enum Status: Hashable, Sendable { case working, failed, request, done }

    let id: String
    let status: Status
    var requestID: String?
    var rowID: String { requestID ?? id }
}

struct WorkSignal: Hashable, Sendable {
    /// Only completions are one-shot events. A later turn on the same thread has its own settle time.
    struct ResultID: Hashable, Sendable {
        let root: String
        let since: Instant
    }

    var strips: [ThreadStrip] = []
    var results: Set<ResultID> = []
    var pinnedCount = 0

    static let none = WorkSignal()
    var isEmpty: Bool { strips.isEmpty }

    /// The right pad summarizes all visible strips without changing their order.
    var primaryStatus: ThreadStrip.Status? {
        [ThreadStrip.Status.request, .failed, .done, .working].first { status in
            strips.contains { $0.status == status }
        }
    }

    /// HelperSettings has no doneDecayMin. Use the server default only on *admission*, never evict a visible
    /// unread result on a timer. The client cannot infer individual IDs from aggregate ears/counts.
    static let freshWindow: TimeInterval = 30 * 60

    static func derive(_ snapshot: Snapshot, at now: Date, previous: WorkSignal) -> WorkSignal {
        var next = WorkSignal()
        var slots: [String: ThreadStrip] = [:]
        for family in snapshot.families {
            let id = family.id
            let status: ThreadStrip.Status
            switch (family.lane, family.state) {
            case (.needs, .failed):
                // Family.state is read-gated by the server, unlike the historical member errors in a rollup.
                status = .failed
            case (.done, .done) where family.unread:
                let result = ResultID(root: id, since: family.since)
                guard previous.results.contains(result) || isFresh(family.since, now: now) else { continue }
                status = .done
                next.results.insert(result)
            case (.working, _):
                status = .working
            case (.needs, .needs) where !family.requestIds.isEmpty:
                status = .request
            default:
                continue
            }
            slots[id] = ThreadStrip(id: id, status: status)
        }
        // v1 sends ALL pending requests oldest first, including roots outside the ranked family window.
        // Match the server's priority: a pending question/permission supersedes failure, result and work.
        var seenRequests = Set<String>()
        for request in snapshot.requests {
            guard seenRequests.insert(request.id).inserted else { continue }
            let id = request.familyId
            if slots[id]?.requestID == nil {
                slots[id] = ThreadStrip(id: id, status: .request, requestID: request.id)
            }
        }
        next.strips = slots.values.sorted { $0.id < $1.id }
        next.pinnedCount = snapshot.families.filter { $0.pinned && slots[$0.id] != nil }.count
        return next
    }

    private static func isFresh(_ since: Instant, now: Date) -> Bool {
        guard let date = since.date else { return false }
        return now.timeIntervalSince(date) < freshWindow
    }

    func strip(_ id: String) -> ThreadStrip? { strips.first { $0.id == id } }
}

/// Each inner cell owns half of either adjacent gap. The layout is independent of the hero's pose.
struct StripLayout: Sendable {
    let width: CGFloat
    let count: Int
    let scale: CGFloat

    var gap: CGFloat {
        guard count > 1 else { return 0 }
        let cell = width / CGFloat(count)
        return min(cell / 2, cell >= 8 ? 2 : 1 / max(1, scale))
    }
    var pitch: CGFloat { count > 0 ? (width + gap) / CGFloat(count) : 0 }

    func range(_ index: Int) -> Range<CGFloat> {
        let start = CGFloat(index) * pitch
        let end = CGFloat(index + 1) * pitch - gap
        return start..<end
    }

    func index(at x: CGFloat) -> Int? {
        guard pitch > 0 else { return nil }
        return min(count - 1, max(0, Int((x + gap / 2) / pitch)))
    }
}

enum CompactZone: Hashable, Sendable {
    case hero
    case strip(String)
    case notch

    /// Stage coordinates below the actual lip (e.g. on the way to a detached row) carry no new selection.
    static func hover(at point: CGPoint, geometry g: StageGeometry, signal: WorkSignal) -> CompactZone? {
        let zone = g.hotZone(ear: Tokens.Pixel.ear, capsuleWidth: Tokens.Pixel.capsuleWidth)
        guard zone?.containsScreenPoint(g.globalPoint(point)) == true else { return nil }
        return at(point, geometry: g, signal: signal)
    }

    static func at(_ point: CGPoint, geometry g: StageGeometry, signal: WorkSignal) -> CompactZone {
        let frame = g.stripFrame
        if !g.hasNotch, abs(point.x - g.stageCx) < Tokens.Pixel.heroWidth / 2,
           point.y < g.compactBottom - Tokens.Pixel.capsuleBand { return .hero }
        let hitBottom = g.compactBottom + (g.hasNotch ? 0 : Tokens.Geometry.capsuleLip)
        let line = StripLayout(width: frame.width, count: signal.strips.count, scale: g.screen.backingScale)
        // The target extends upwards along the whole line, including its right end. Keep the hero pad free.
        if frame.height > 0, point.y >= hitBottom - Tokens.Pixel.stripHitHeight, point.y < hitBottom,
           !g.hasNotch || (point.x >= frame.minX && point.x < frame.maxX),
           let index = line.index(at: point.x - frame.minX) {
            return .strip(signal.strips[index].id)
        }
        if !g.hasNotch || abs(point.x - g.stageCx) >= g.notch.width / 2 { return .hero }
        return .notch
    }
}

extension Store {
    var signal: WorkSignal { conn.isStale ? .none : knownSignal }
}
