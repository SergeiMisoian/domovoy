import Foundation

/// Timing / size rules of the alert queue. Design-tunable.
struct AlertPolicy: Equatable, Sendable {
    /// How long each kind stays on screen before folding back into the ears.
    var duration: [AlertKind: TimeInterval] = [.needs: 10, .error: 8, .done: 4, .unknown: 4]
    /// The same (kind, thread, interaction) is not shown again within this window.
    var dedupeWindow: TimeInterval = 30
    /// Maximum alerts held (shown + waiting). Overflow drops the least important, newest first.
    var maxQueued = 5
    /// After a hover pause, at least this much time remains when the pointer leaves.
    var minResumeTime: TimeInterval = 2

    static let standard = AlertPolicy()

    func duration(for kind: AlertKind) -> TimeInterval { duration[kind] ?? 4 }
}

struct AlertItem: Identifiable, Equatable, Sendable {
    var event: AlertEvent
    var receivedAt: Date
    /// Set while the item is on screen (only the head of the queue is shown).
    var shownAt: Date?
    /// Auto-dismiss time; nil while paused (hover) or waiting.
    var deadline: Date?
    var pausedRemaining: TimeInterval?

    var id: String { event.dedupeKey }
}

/// One-at-a-time alert queue with de-duplication, priority ordering (needs → error → done, FIFO within a kind),
/// pre-emption by requests, bounded size, hover pause and auto-dismiss deadlines.
/// Pure value type with an injected clock so `--selftest` can drive it deterministically.
struct AlertQueue: Equatable, Sendable {
    enum PushResult: Equatable, Sendable {
        case shown, queued, merged, duplicate, rejected
    }

    var policy: AlertPolicy
    private(set) var items: [AlertItem] = []
    private(set) var recent: [String: Date] = [:]

    init(policy: AlertPolicy = .standard) { self.policy = policy }

    /// The alert on screen, if any.
    var current: AlertItem? { items.first }
    var waiting: [AlertItem] { Array(items.dropFirst()) }
    var nextDeadline: Date? { items.first?.deadline }
    var isEmpty: Bool { items.isEmpty }

    @discardableResult
    mutating func push(_ event: AlertEvent, now: Date) -> PushResult {
        guard event.kind != .unknown else { return .rejected }
        recent = recent.filter { now.timeIntervalSince($0.value) < policy.dedupeWindow }
        let key = event.dedupeKey
        if let index = items.firstIndex(where: { $0.id == key }) {
            items[index].event = event
            recent[key] = now
            return .merged
        }
        if recent[key] != nil { return .duplicate }
        recent[key] = now

        // A request supersedes a waiting "done" for the same thread.
        if event.kind == .needs {
            items.removeAll { $0.shownAt == nil && $0.event.kind == .done && $0.event.threadId == event.threadId }
        }

        let item = AlertItem(event: event, receivedAt: now)
        if let head = items.first, event.kind == .needs, head.event.kind != .needs {
            // Only a request pre-empts: the current alert goes back to waiting and is shown again later in full.
            // Errors and completions wait their turn (a done strip lasts 4 s).
            items[0].shownAt = nil
            items[0].deadline = nil
            items[0].pausedRemaining = nil
            items.insert(item, at: 0)
        } else {
            items.append(item)
        }
        // The head stays where it is; everything waiting is ordered by importance, then arrival (stable).
        if items.count > 2 {
            let tail = items.dropFirst().enumerated().sorted { a, b in
                let ka = (a.element.event.kind.priority, a.element.receivedAt, a.offset)
                let kb = (b.element.event.kind.priority, b.element.receivedAt, b.offset)
                if ka.0 != kb.0 { return ka.0 < kb.0 }
                if ka.1 != kb.1 { return ka.1 < kb.1 }
                return ka.2 < kb.2
            }.map(\.element)
            items = [items[0]] + tail
        }
        while items.count > policy.maxQueued {
            // Drop the least important; among equals the newest (the tail of its group).
            let worst = items.indices.dropFirst().max { a, b in
                let pa = items[a].event.kind.priority, pb = items[b].event.kind.priority
                return pa != pb ? pa < pb : a < b
            }
            guard let worst else { break }
            items.remove(at: worst)
        }
        guard items.contains(where: { $0.id == key }) else { return .rejected }
        let wasShown = showHeadIfNeeded(now: now)
        return wasShown && items.first?.id == key ? .shown : .queued
    }

    /// Expire the head when its deadline passed. Returns true when the queue changed.
    @discardableResult
    mutating func tick(now: Date) -> Bool {
        var changed = false
        while let head = items.first, let deadline = head.deadline, deadline <= now {
            items.removeFirst()
            changed = true
            showHeadIfNeeded(now: now)
        }
        return changed
    }

    @discardableResult
    mutating func dismissCurrent(now: Date) -> Bool {
        guard !items.isEmpty else { return false }
        items.removeFirst()
        showHeadIfNeeded(now: now)
        return true
    }

    @discardableResult
    mutating func removeAll(now: Date, where predicate: (AlertEvent) -> Bool) -> Bool {
        let before = items.count
        let headID = items.first?.id
        items.removeAll { predicate($0.event) }
        if items.first?.id != headID { showHeadIfNeeded(now: now) }
        return items.count != before
    }

    /// Hover over the alert: stop its clock.
    mutating func pause(now: Date) {
        guard let deadline = items.first?.deadline else { return }
        items[0].pausedRemaining = max(0, deadline.timeIntervalSince(now))
        items[0].deadline = nil
    }

    /// Pointer left the alert: restart the clock with at least `minResumeTime`.
    mutating func resume(now: Date) {
        guard !items.isEmpty, items[0].deadline == nil, items[0].shownAt != nil else { return }
        let remaining = max(items[0].pausedRemaining ?? 0, policy.minResumeTime)
        items[0].deadline = now.addingTimeInterval(remaining)
        items[0].pausedRemaining = nil
    }

    var isPaused: Bool { items.first.map { $0.shownAt != nil && $0.deadline == nil } ?? false }

    @discardableResult
    private mutating func showHeadIfNeeded(now: Date) -> Bool {
        guard !items.isEmpty, items[0].shownAt == nil else { return false }
        items[0].shownAt = now
        items[0].deadline = now.addingTimeInterval(policy.duration(for: items[0].event.kind))
        items[0].pausedRemaining = nil
        return true
    }
}
