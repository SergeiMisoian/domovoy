import Foundation
import Observation

// MARK: - Derived view models

/// A family: a root thread with its present descendants. The list shows families, never loose children.
struct RowGroup: Identifiable, Equatable, Sendable {
    var root: NotchThread
    /// Present descendants in tree order (depth-first; siblings by state then recency). `depth` is preserved.
    var children: [NotchThread]
    /// Most urgent of the root and everything that bubbles up from descendants (needs / error / running).
    var state: RowState
    /// Server roll-up of all descendants (falls back to a local count when the server sent none).
    var rollup: ChildRollup
    /// The thread that decides `state` (root, or the child that is blocked / failed / running).
    var focusThreadId: String
    /// Pending requests anywhere in the family, oldest first.
    var interactions: [NotchInteraction]
    /// True when the root's own parent is not in the snapshot (a child promoted to a top-level row).
    var isDetachedChild: Bool

    var id: String { root.id }
    var memberIds: [String] { [root.id] + children.map(\.id) }

    func thread(_ id: String) -> NotchThread? {
        id == root.id ? root : children.first { $0.id == id }
    }

    var focusThread: NotchThread { thread(focusThreadId) ?? root }

    /// Newest attention time across the family.
    var latestAttentionAt: EpochMs { memberThreads.map(\.latestAttentionAt).max() ?? root.latestAttentionAt }
    var updatedAt: EpochMs { memberThreads.map(\.updatedAt).max() ?? root.updatedAt }
    private var memberThreads: [NotchThread] { [root] + children }
}

/// The single most important thing right now (drives the ears and the default card).
struct AttentionItem: Equatable, Sendable {
    var state: RowState
    var group: RowGroup
    var thread: NotchThread
    var interaction: NotchInteraction?
}

/// What the compact ears show: one fact (state + count).
struct EarSummary: Equatable, Sendable {
    var state: RowState
    /// needs: pending requests; otherwise: families in `state`.
    var count: Int
    /// Kind of the oldest request when `state == .needs`.
    var interactionKind: InteractionKind?
}

/// Transient action feedback ("Allowed", "Sent", an error...).
struct Flash: Equatable, Sendable, Identifiable {
    var id = UUID()
    var text: String
    var isError: Bool
}

// MARK: - Pure selectors

enum Selectors {
    /// Groups threads into families and orders them needs → error → done → running → queued → idle.
    static func groups(threads: [String: NotchThread], interactions: [String: NotchInteraction]) -> [RowGroup] {
        var threads = threads
        // An interaction whose thread is unknown still needs an answerable row.
        for interaction in interactions.values where threads[interaction.threadId] == nil {
            threads[interaction.threadId] = placeholderThread(for: interaction)
        }

        // Group id = the top-most ancestor present in the snapshot.
        func groupRoot(_ thread: NotchThread) -> String {
            if thread.rootId != thread.id, threads[thread.rootId] != nil { return thread.rootId }
            var current = thread
            var guardCount = 0
            while let parent = current.parentId, let next = threads[parent], guardCount < 64 {
                current = next
                guardCount += 1
            }
            return current.id
        }

        var members: [String: [NotchThread]] = [:]
        for thread in threads.values {
            members[groupRoot(thread), default: []].append(thread)
        }

        var interactionsByThread: [String: [NotchInteraction]] = [:]
        for interaction in interactions.values {
            interactionsByThread[interaction.threadId, default: []].append(interaction)
        }

        var groups: [RowGroup] = []
        groups.reserveCapacity(members.count)
        for (rootId, family) in members {
            guard let root = threads[rootId] else { continue }
            let descendants = family.filter { $0.id != rootId }
            let ordered = treeOrder(root: root, descendants: descendants)
            let familyInteractions = ([root] + ordered)
                .flatMap { interactionsByThread[$0.id] ?? [] }
                .sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }

            let local = localRollup(ordered, interactionsByThread: interactionsByThread)
            let rollup = root.children.total >= local.total ? root.children : local

            var state = root.state == .unknown ? .idle : root.state
            if !(interactionsByThread[root.id] ?? []).isEmpty { state = .needs }
            if let bubbled = rollup.bubbledState { state = RowState.mostUrgent(state, bubbled) }
            for child in ordered where child.state != .done && child.state != .idle {
                state = RowState.mostUrgent(state, child.state)
            }
            if !familyInteractions.isEmpty { state = .needs }

            let focus: String
            if state == .needs, let first = familyInteractions.first {
                focus = first.threadId
            } else if state == root.state {
                focus = root.id
            } else {
                focus = ordered.first { $0.state == state }?.id ?? root.id
            }

            groups.append(RowGroup(root: root, children: ordered, state: state, rollup: rollup, focusThreadId: focus,
                                   interactions: familyInteractions,
                                   isDetachedChild: root.parentId != nil && threads[root.parentId ?? ""] == nil))
        }
        return groups.sorted(by: groupOrder)
    }

    /// needs: oldest request first · error/done: newest attention first · running/queued: most recently updated
    /// first · idle: pinned first, then most recently updated. Ties by id for stability.
    static func groupOrder(_ a: RowGroup, _ b: RowGroup) -> Bool {
        if a.state.rank != b.state.rank { return a.state.rank < b.state.rank }
        switch a.state {
        case .needs:
            let ta = a.interactions.first?.createdAt ?? a.latestAttentionAt
            let tb = b.interactions.first?.createdAt ?? b.latestAttentionAt
            if ta != tb { return ta < tb }
        case .error, .done:
            if a.latestAttentionAt != b.latestAttentionAt { return a.latestAttentionAt > b.latestAttentionAt }
        case .running, .queued:
            if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
        case .idle, .unknown:
            if a.root.pinned != b.root.pinned { return a.root.pinned }
            if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
        }
        return a.id < b.id
    }

    /// Depth-first order under the root; siblings by state rank, then most recent first.
    static func treeOrder(root: NotchThread, descendants: [NotchThread]) -> [NotchThread] {
        let present = Set(descendants.map(\.id))
        var byParent: [String: [NotchThread]] = [:]
        for thread in descendants {
            // A child whose parent is missing hangs directly under the root.
            let parent = thread.parentId.flatMap { present.contains($0) ? $0 : nil } ?? root.id
            byParent[parent, default: []].append(thread)
        }
        let sibling: (NotchThread, NotchThread) -> Bool = { a, b in
            let ra = a.state == .unknown ? RowState.idle.rank : a.state.rank
            let rb = b.state == .unknown ? RowState.idle.rank : b.state.rank
            if ra != rb { return ra < rb }
            if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
            return a.id < b.id
        }
        var out: [NotchThread] = []
        var visited: Set<String> = [root.id]
        func walk(_ id: String) {
            for child in (byParent[id] ?? []).sorted(by: sibling) where !visited.contains(child.id) {
                visited.insert(child.id)
                out.append(child)
                walk(child.id)
            }
        }
        walk(root.id)
        // Cycles or broken links: keep whatever was not reached.
        out.append(contentsOf: descendants.filter { !visited.contains($0.id) }.sorted(by: sibling))
        return out
    }

    /// Disjoint buckets like the server's roll-up: running = running|queued, needs, error, done = done|idle.
    static func localRollup(_ children: [NotchThread], interactionsByThread: [String: [NotchInteraction]]) -> ChildRollup {
        var r = ChildRollup.zero
        for child in children {
            r.total += 1
            if !(interactionsByThread[child.id] ?? []).isEmpty || child.state == .needs {
                r.needs += 1
            } else {
                switch child.state {
                case .error: r.error += 1
                case .running, .queued: r.running += 1
                case .needs: r.needs += 1
                case .done, .idle, .unknown: r.done += 1
                }
            }
        }
        return r
    }

    static func topAttention(_ groups: [RowGroup]) -> AttentionItem? {
        guard let group = groups.first, group.state != .idle, group.state != .unknown else { return nil }
        return AttentionItem(state: group.state, group: group, thread: group.focusThread,
                             interaction: group.state == .needs ? group.interactions.first : nil)
    }

    /// Families per effective state.
    static func familyCounts(_ groups: [RowGroup]) -> Counts {
        var c = Counts.zero
        for group in groups {
            switch group.state {
            case .needs: c.needs += 1
            case .error: c.error += 1
            case .done: c.done += 1
            case .running: c.running += 1
            case .queued: c.queued += 1
            case .idle, .unknown: break
            }
        }
        return c
    }

    static func ears(_ groups: [RowGroup]) -> EarSummary? {
        guard let top = groups.first, top.state != .idle, top.state != .unknown else { return nil }
        if top.state == .needs {
            let pending = groups.filter { $0.state == .needs }.reduce(0) { $0 + max(1, $1.interactions.count) }
            let oldest = groups.filter { $0.state == .needs }.compactMap(\.interactions.first)
                .min { $0.createdAt < $1.createdAt }
            return EarSummary(state: .needs, count: pending, interactionKind: oldest?.kind)
        }
        return EarSummary(state: top.state, count: groups.filter { $0.state == top.state }.count, interactionKind: nil)
    }

    static func placeholderThread(for interaction: NotchInteraction) -> NotchThread {
        NotchThread(id: interaction.threadId, title: interaction.title, tag: nil, projectId: "", projectName: nil,
                    providerId: "", providerLabel: "", model: nil, parentId: nil, rootId: interaction.threadId,
                    depth: 0, state: .needs, displayStatus: "active", unread: true, pinned: false, pendingCount: 1,
                    nowDoing: nil, runningSince: nil, background: .zero, queuedWork: .none, children: .zero,
                    contextPercent: nil, preview: nil, error: nil, isWorktree: false, branch: nil,
                    createdAt: interaction.createdAt, updatedAt: interaction.createdAt,
                    latestAttentionAt: interaction.createdAt)
    }
}

// MARK: - Store

/// In-memory model of everything the server pushes, plus derived selectors and the alert queue.
/// All mutation goes through `apply(_:)` (server messages) or the small set of UI methods below.
@MainActor
@Observable
final class AppStore {
    private(set) var threads: [String: NotchThread] = [:]
    private(set) var interactions: [String: NotchInteraction] = [:]
    private(set) var serverCounts: Counts = .zero
    private(set) var usage: [UsageWindow] = []
    private(set) var settings: ClientSettings = .defaults
    /// bb's realtime feed state as reported by the server.
    private(set) var live = true
    /// Our socket to the plugin server.
    private(set) var connection: ConnectionState = .connecting(attempt: 0)
    private(set) var hasSnapshot = false
    private(set) var revision = 0

    // Derived, recomputed after every change.
    private(set) var groups: [RowGroup] = []
    private(set) var attention: AttentionItem?
    private(set) var familyCounts: Counts = .zero
    private(set) var ears: EarSummary?

    private(set) var alerts = AlertQueue()
    private(set) var flash: Flash?

    /// Called after every state change (AppKit side re-evaluates presentations).
    @ObservationIgnored var onChange: (() -> Void)?
    /// Called once per accepted alert (sound hook).
    @ObservationIgnored var onAlert: ((AlertEvent) -> Void)?
    @ObservationIgnored var onSettingsChange: ((_ new: ClientSettings, _ old: ClientSettings) -> Void)?
    /// Injected clock (tests).
    @ObservationIgnored var clock: () -> Date = { Date() }
    /// Tests drive `tickAlerts()` by hand.
    @ObservationIgnored var schedulesTimers = true
    /// Children's done/error alerts stay quiet (a family announces once, via its root).
    @ObservationIgnored var suppressChildCompletionAlerts = true

    @ObservationIgnored private var alertTimer: Task<Void, Never>?
    @ObservationIgnored private var flashTimer: Task<Void, Never>?

    init() {}

    // MARK: Server messages

    func apply(_ messages: [ServerMessage]) {
        for message in messages { applyOne(message) }
        commit()
    }

    func apply(_ message: ServerMessage) {
        applyOne(message)
        commit()
    }

    private func applyOne(_ message: ServerMessage) {
        let now = clock()
        switch message {
        case .snapshot(let snapshot):
            threads = Dictionary(snapshot.threads.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            interactions = Dictionary(snapshot.interactions.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
            serverCounts = snapshot.counts
            usage = snapshot.usage
            updateSettings(snapshot.settings)
            live = snapshot.live
            hasSnapshot = true
            alerts.removeAll(now: now) { event in
                guard self.threads[event.threadId] != nil else { return true }
                if event.kind == .needs, let id = event.interactionId { return self.interactions[id] == nil }
                return false
            }
        case .thread(let thread):
            threads[thread.id] = thread
            if !thread.unread && thread.state != .done && thread.state != .error {
                alerts.removeAll(now: now) { $0.threadId == thread.id && ($0.kind == .done || $0.kind == .error) }
            }
        case .threadRemoved(let threadId):
            threads[threadId] = nil
            interactions = interactions.filter { $0.value.threadId != threadId }
            alerts.removeAll(now: now) { $0.threadId == threadId }
        case .interaction(let interaction):
            interactions[interaction.id] = interaction
        case .interactionRemoved(let interactionId, _):
            interactions[interactionId] = nil
            alerts.removeAll(now: now) { $0.interactionId == interactionId }
        case .counts(let counts):
            serverCounts = counts
        case .usage(let windows):
            usage = windows
        case .settings(let settings):
            updateSettings(settings)
        case .alert(let event):
            receiveAlert(event, now: now)
        case .live(let value):
            live = value
        case .ping, .unknown:
            break
        }
    }

    private func updateSettings(_ new: ClientSettings) {
        guard new != settings else { return }
        let old = settings
        settings = new
        onSettingsChange?(new, old)
    }

    private func receiveAlert(_ event: AlertEvent, now: Date) {
        if suppressChildCompletionAlerts, event.kind == .done || event.kind == .error,
           let thread = threads[event.threadId], thread.parentId != nil {
            Log.debug("alert: suppressed \(event.kind.rawValue) for child \(event.threadId)")
            return
        }
        switch alerts.push(event, now: now) {
        case .shown, .queued:
            onAlert?(event)
        case .merged, .duplicate, .rejected:
            break
        }
    }

    func setConnection(_ state: ConnectionState) {
        guard state != connection else { return }
        connection = state
        commit()
    }

    private func commit() {
        groups = Selectors.groups(threads: threads, interactions: interactions)
        attention = Selectors.topAttention(groups)
        familyCounts = Selectors.familyCounts(groups)
        ears = Selectors.ears(groups)
        revision &+= 1
        scheduleAlertTimer()
        onChange?()
    }

    // MARK: Alerts

    func tickAlerts() {
        if alerts.tick(now: clock()) { commit() } else { scheduleAlertTimer() }
    }

    func dismissAlert() {
        if alerts.dismissCurrent(now: clock()) { commit() }
    }

    /// Pointer over the alert.
    func pauseAlert() {
        alerts.pause(now: clock())
        scheduleAlertTimer()
    }

    func resumeAlert() {
        alerts.resume(now: clock())
        scheduleAlertTimer()
    }

    private func scheduleAlertTimer() {
        alertTimer?.cancel()
        alertTimer = nil
        guard schedulesTimers, let deadline = alerts.nextDeadline else { return }
        let delay = max(0, deadline.timeIntervalSince(clock()))
        alertTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000) + 5_000_000)
            guard !Task.isCancelled else { return }
            self?.tickAlerts()
        }
    }

    // MARK: UI feedback

    func showFlash(_ text: String, isError: Bool = false, duration: TimeInterval = 1.6) {
        flash = Flash(text: text, isError: isError)
        flashTimer?.cancel()
        guard schedulesTimers else { return }
        let id = flash?.id
        flashTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard let self, !Task.isCancelled, self.flash?.id == id else { return }
            self.flash = nil
            self.onChange?()
        }
        onChange?()
    }

    /// Optimistic local removal after the server accepted an answer (the server's `interaction-removed` follows).
    func resolveInteractionLocally(_ interactionId: String) {
        apply(.interactionRemoved(interactionId: interactionId, threadId: interactions[interactionId]?.threadId ?? ""))
    }

    /// Local settings change (optimistic, before the server echoes `settings`).
    func applySettingsPatchLocally(_ patch: ClientSettingsPatch) {
        updateSettings(patch.applied(to: settings))
        commit()
    }

    // MARK: Queries

    /// Counts to display: the server's when it sent any, else the local family counts.
    var counts: Counts { hasSnapshot ? serverCounts : familyCounts }

    func visibleGroups(limit: Int? = nil) -> [RowGroup] {
        let cap = max(1, limit ?? settings.maxRows)
        return Array(groups.prefix(cap))
    }

    func group(containing threadId: String) -> RowGroup? {
        groups.first { $0.memberIds.contains(threadId) }
    }

    func interactions(forThread threadId: String) -> [NotchInteraction] {
        interactions.values.filter { $0.threadId == threadId }.sorted { $0.createdAt < $1.createdAt }
    }

    /// All pending requests, oldest first.
    var pendingInteractions: [NotchInteraction] {
        interactions.values.sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
    }

    /// Anything worth showing in the ears.
    var hasAmbientContent: Bool { ears != nil }
}
