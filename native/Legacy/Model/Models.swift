import Foundation

// Swift mirror of src/contract.ts (the wire contract owned by the integrator).
//
// Decoding is deliberately tolerant so an additive server change never breaks an older helper:
// - unknown enum strings map to an `.unknown` / `.other` case instead of failing;
// - missing or mistyped non-identity fields fall back to a default;
// - one malformed element in an array is skipped, not fatal for the whole message;
// - unknown message types decode to `ServerMessage.unknown`.
// Only identity fields (ids) are required: an object without an id is meaningless.

/// Epoch milliseconds, as sent by the server.
typealias EpochMs = Double

extension Date {
    init(epochMs: EpochMs) { self.init(timeIntervalSince1970: epochMs / 1000) }
    var epochMs: EpochMs { (timeIntervalSince1970 * 1000).rounded() }
}

// MARK: - Tolerant decoding helpers

/// String enum that decodes unknown raw values to `fallback` instead of throwing.
protocol TolerantEnum: RawRepresentable, Codable, Sendable, Hashable, CaseIterable where RawValue == String {
    static var fallback: Self { get }
}

extension TolerantEnum {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = Self(rawValue: raw) ?? Self.fallback
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Decodes an array element by element and drops the elements that fail.
struct LossyArray<Element: Decodable>: Decodable {
    var elements: [Element]

    init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var out: [Element] = []
        if let count = container.count { out.reserveCapacity(count) }
        while !container.isAtEnd {
            if let value = try? container.decode(Element.self) {
                out.append(value)
            } else {
                // Advance past the bad element.
                _ = try? container.decode(SkipValue.self)
            }
        }
        elements = out
    }
}

/// Consumes any JSON value.
private struct SkipValue: Decodable {
    init(from decoder: Decoder) throws {}
}

extension KeyedDecodingContainer {
    /// Value or `fallback` when the key is missing, null, or has the wrong type.
    func value<T: Decodable>(_ key: Key, or fallback: @autoclosure () -> T) -> T {
        ((try? decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback()
    }

    /// Optional value; missing, null and wrong type all become nil.
    func optional<T: Decodable>(_ key: Key) -> T? {
        (try? decodeIfPresent(T.self, forKey: key)) ?? nil
    }

    /// Array with bad elements skipped; missing / null becomes [].
    func lossy<T: Decodable>(_ key: Key) -> [T] {
        ((try? decodeIfPresent(LossyArray<T>.self, forKey: key)) ?? nil)?.elements ?? []
    }

    /// Numbers that may arrive as Int, Double or a numeric string.
    func number(_ key: Key, or fallback: Double = 0) -> Double {
        if let d = optional(key) as Double? { return d }
        if let s = optional(key) as String?, let d = Double(s) { return d }
        return fallback
    }

    func optionalNumber(_ key: Key) -> Double? {
        if let d = optional(key) as Double? { return d }
        if let s = optional(key) as String?, let d = Double(s) { return d }
        return nil
    }

    func integer(_ key: Key, or fallback: Int = 0) -> Int {
        let d = number(key, or: Double(fallback))
        return d.isFinite ? Int(d) : fallback
    }
}

// MARK: - Enums

/// Attention order, highest first.
enum RowState: String, TolerantEnum {
    case needs, error, done, running, queued, idle
    case unknown

    static let fallback = RowState.unknown

    /// 0 = most urgent. Unknown sorts with idle.
    var rank: Int {
        switch self {
        case .needs: return 0
        case .error: return 1
        case .done: return 2
        case .running: return 3
        case .queued: return 4
        case .idle, .unknown: return 5
        }
    }

    /// Most urgent of two states.
    static func mostUrgent(_ a: RowState, _ b: RowState) -> RowState { a.rank <= b.rank ? a : b }

    /// States that ask the user to look (needs / error / done).
    var isAttention: Bool { rank <= 2 }
    /// States that represent live work.
    var isActive: Bool { self == .running || self == .queued }
}

enum ActivityKind: String, TolerantEnum {
    case thinking, writing, editing, command, reading, searching, web, tool, delegating, planning, waiting, other
    static let fallback = ActivityKind.other
}

enum QueuedWork: String, TolerantEnum {
    case none, waiting, failed
    case unknown
    static let fallback = QueuedWork.unknown
}

enum InteractionKind: String, TolerantEnum {
    case command
    case fileChange = "file_change"
    case permission, plan, tool, question, other
    static let fallback = InteractionKind.other
}

enum Decision: String, TolerantEnum {
    case allowOnce = "allow_once"
    case allowForSession = "allow_for_session"
    case deny
    /// A decision this helper does not know; never sent back.
    case unknown
    static let fallback = Decision.unknown
}

enum FileChangeKind: String, TolerantEnum {
    case add, update, delete, move
    case unknown
    static let fallback = FileChangeKind.unknown
}

enum AlertKind: String, TolerantEnum {
    case needs, done, error
    case unknown
    static let fallback = AlertKind.unknown

    /// 0 = most important.
    var priority: Int {
        switch self {
        case .needs: return 0
        case .error: return 1
        case .done: return 2
        case .unknown: return 3
        }
    }
}

enum Language: String, TolerantEnum {
    case ru, en
    static let fallback = Language.ru
}

enum Appearance: String, TolerantEnum {
    case black, glass
    static let fallback = Appearance.black
}

enum SoundMode: String, TolerantEnum {
    case soft, system, off
    static let fallback = SoundMode.soft
}

enum DisplayPolicy: String, TolerantEnum {
    case notch, main, all
    static let fallback = DisplayPolicy.notch
}

enum ReplyMode: String, TolerantEnum {
    case auto, steer, queue
    static let fallback = ReplyMode.auto
}

// MARK: - Threads

struct NowDoing: Codable, Equatable, Hashable, Sendable {
    var kind: ActivityKind
    var subject: String
    var since: EpochMs
}

extension NowDoing {
    enum CodingKeys: String, CodingKey { case kind, subject, since }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.value(.kind, or: .other)
        subject = c.value(.subject, or: "")
        since = c.number(.since)
    }
}

/// Descendant roll-up; the four buckets are disjoint and add up to `total`.
struct ChildRollup: Codable, Equatable, Hashable, Sendable {
    var total: Int
    var running: Int
    var needs: Int
    var error: Int
    var done: Int

    static let zero = ChildRollup(total: 0, running: 0, needs: 0, error: 0, done: 0)
}

extension ChildRollup {
    enum CodingKeys: String, CodingKey { case total, running, needs, error, done }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        total = c.integer(.total)
        running = c.integer(.running)
        needs = c.integer(.needs)
        error = c.integer(.error)
        done = c.integer(.done)
    }

    /// Most urgent state the roll-up implies for its parent family (nil when nothing to bubble up).
    /// `error` does not bubble (the bucket also counts failures the user already saw; unseen child errors bubble via
    /// the child rows themselves), and `done` does not bubble (a family is done when its root is).
    var bubbledState: RowState? {
        if needs > 0 { return .needs }
        if running > 0 { return .running }
        return nil
    }
}

struct BackgroundWork: Codable, Equatable, Hashable, Sendable {
    var agents: Int
    var commands: Int
    var workflows: Int
    var planMode: Int

    static let zero = BackgroundWork(agents: 0, commands: 0, workflows: 0, planMode: 0)
    var total: Int { agents + commands + workflows + planMode }
}

extension BackgroundWork {
    enum CodingKeys: String, CodingKey { case agents, commands, workflows, planMode }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        agents = c.integer(.agents)
        commands = c.integer(.commands)
        workflows = c.integer(.workflows)
        planMode = c.integer(.planMode)
    }
}

struct NotchThread: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var title: String
    var tag: String?
    var projectId: String
    var projectName: String?
    var providerId: String
    var providerLabel: String
    var model: String?
    var parentId: String?
    var rootId: String
    var depth: Int
    var state: RowState
    var displayStatus: String
    var unread: Bool
    var pinned: Bool
    var pendingCount: Int
    var nowDoing: NowDoing?
    var runningSince: EpochMs?
    var background: BackgroundWork
    var queuedWork: QueuedWork
    var children: ChildRollup
    var contextPercent: Double?
    var preview: String?
    var error: String?
    var isWorktree: Bool
    var branch: String?
    var createdAt: EpochMs
    var updatedAt: EpochMs
    var latestAttentionAt: EpochMs

    var isRoot: Bool { parentId == nil }
}

extension NotchThread {
    enum CodingKeys: String, CodingKey {
        case id, title, tag, projectId, projectName, providerId, providerLabel, model, parentId, rootId, depth
        case state, displayStatus, unread, pinned, pendingCount, nowDoing, runningSince, background, queuedWork
        case children, contextPercent, preview, error, isWorktree, branch, createdAt, updatedAt, latestAttentionAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = c.value(.title, or: "")
        tag = c.optional(.tag)
        projectId = c.value(.projectId, or: "")
        projectName = c.optional(.projectName)
        providerId = c.value(.providerId, or: "")
        providerLabel = c.value(.providerLabel, or: c.value(.providerId, or: ""))
        model = c.optional(.model)
        parentId = c.optional(.parentId)
        rootId = c.value(.rootId, or: id)
        depth = c.integer(.depth, or: parentId == nil ? 0 : 1)
        state = c.value(.state, or: .unknown)
        displayStatus = c.value(.displayStatus, or: "idle")
        unread = c.value(.unread, or: false)
        pinned = c.value(.pinned, or: false)
        pendingCount = c.integer(.pendingCount)
        nowDoing = c.optional(.nowDoing)
        runningSince = c.optionalNumber(.runningSince)
        background = c.value(.background, or: .zero)
        queuedWork = c.value(.queuedWork, or: .none)
        children = c.value(.children, or: .zero)
        contextPercent = c.optionalNumber(.contextPercent)
        preview = c.optional(.preview)
        error = c.optional(.error)
        isWorktree = c.value(.isWorktree, or: false)
        branch = c.optional(.branch)
        createdAt = c.number(.createdAt)
        updatedAt = c.number(.updatedAt, or: createdAt)
        latestAttentionAt = c.number(.latestAttentionAt, or: updatedAt)
    }
}

// MARK: - Interactions

struct FileDiff: Codable, Equatable, Hashable, Sendable {
    var path: String
    var kind: FileChangeKind
    var movePath: String?
    var diff: String?
    var additions: Int
    var deletions: Int
}

extension FileDiff {
    enum CodingKeys: String, CodingKey { case path, kind, movePath, diff, additions, deletions }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = c.value(.path, or: "")
        kind = c.value(.kind, or: .unknown)
        movePath = c.optional(.movePath)
        diff = c.optional(.diff)
        additions = c.integer(.additions)
        deletions = c.integer(.deletions)
    }
}

struct QuestionOption: Codable, Equatable, Hashable, Sendable {
    var label: String
    var value: String
    var description: String?
}

extension QuestionOption {
    enum CodingKeys: String, CodingKey { case label, value, description }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let value: String? = c.optional(.value)
        let label: String? = c.optional(.label)
        guard let v = value ?? label else {
            throw DecodingError.keyNotFound(CodingKeys.value, .init(codingPath: c.codingPath, debugDescription: "option without value"))
        }
        self.value = v
        self.label = label ?? v
        description = c.optional(.description)
    }
}

struct Question: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var prompt: String
    var shortLabel: String?
    var multiSelect: Bool
    var allowFreeText: Bool
    var required: Bool
    var options: [QuestionOption]
}

extension Question {
    enum CodingKeys: String, CodingKey { case id, prompt, shortLabel, multiSelect, allowFreeText, required, options }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        prompt = c.value(.prompt, or: "")
        shortLabel = c.optional(.shortLabel)
        multiSelect = c.value(.multiSelect, or: false)
        allowFreeText = c.value(.allowFreeText, or: false)
        required = c.value(.required, or: true)
        options = c.lossy(.options)
    }
}

/// [additive in contract] What a 'permission' request asks for.
struct PermissionGrantSummary: Codable, Equatable, Hashable, Sendable {
    var read: [String]
    var write: [String]
    /// true = network access requested; nil = not part of the request.
    var network: Bool?
}

extension PermissionGrantSummary {
    enum CodingKeys: String, CodingKey { case read, write, network }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        read = c.lossy(.read)
        write = c.lossy(.write)
        network = c.optional(.network)
    }
}

struct NotchInteraction: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var threadId: String
    var createdAt: EpochMs
    var expiresAt: EpochMs?
    var kind: InteractionKind
    var title: String
    var reason: String?
    var command: String?
    var cwd: String?
    var files: [FileDiff]
    var plan: String?
    var questions: [Question]
    var decisions: [Decision]
    var grant: PermissionGrantSummary?

    /// Decisions this helper can send back (unknown ones are dropped), in bb's order.
    var knownDecisions: [Decision] { decisions.filter { $0 != .unknown } }
    /// Display order for buttons: deny first (leading), allow-for-session, then allow-once at the trailing
    /// (primary) edge. Only decisions bb offered.
    var displayDecisions: [Decision] {
        let known = knownDecisions
        return known.filter { $0 == .deny } + known.filter { $0 == .allowForSession } + known.filter { $0 == .allowOnce }
    }
    var isQuestion: Bool { kind == .question || (!questions.isEmpty && decisions.isEmpty) }
}

extension NotchInteraction {
    enum CodingKeys: String, CodingKey {
        case id, threadId, createdAt, expiresAt, kind, title, reason, command, cwd, files, plan, questions, decisions, grant
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        threadId = try c.decode(String.self, forKey: .threadId)
        createdAt = c.number(.createdAt)
        expiresAt = c.optionalNumber(.expiresAt)
        kind = c.value(.kind, or: .other)
        title = c.value(.title, or: "")
        reason = c.optional(.reason)
        command = c.optional(.command)
        cwd = c.optional(.cwd)
        files = c.lossy(.files)
        plan = c.optional(.plan)
        questions = c.lossy(.questions)
        decisions = c.lossy(.decisions)
        grant = c.optional(.grant)
    }
}

// MARK: - Usage, settings, counts

struct UsageWindow: Codable, Equatable, Hashable, Sendable {
    var provider: String
    var label: String
    var usedPercent: Double
    var resetsAt: EpochMs?
}

extension UsageWindow {
    enum CodingKeys: String, CodingKey { case provider, label, usedPercent, resetsAt }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = c.value(.provider, or: "")
        label = c.value(.label, or: "")
        usedPercent = c.number(.usedPercent)
        resetsAt = c.optionalNumber(.resetsAt)
    }
}

struct QuietHours: Codable, Equatable, Hashable, Sendable {
    var enabled: Bool
    /// Local "HH:MM".
    var from: String
    var to: String

    static let off = QuietHours(enabled: false, from: "22:00", to: "08:00")
}

extension QuietHours {
    enum CodingKeys: String, CodingKey { case enabled, from, to }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.value(.enabled, or: false)
        from = c.value(.from, or: "22:00")
        to = c.value(.to, or: "08:00")
    }
}

struct ClientSettings: Codable, Equatable, Hashable, Sendable {
    var language: Language
    var appearance: Appearance
    var sounds: SoundMode
    /// 0..100 (percent).
    var volume: Double
    var showCompanion: Bool
    var hoverToOpen: Bool
    var openDoneOnHover: Bool
    /// e.g. "ctrl+opt+space"; "" = off.
    var hotkey: String
    var maxRows: Int
    var quietHours: QuietHours
    var display: DisplayPolicy

    /// Helper-side defaults, used until the first snapshot arrives and for missing fields.
    static let defaults = ClientSettings(
        language: .ru, appearance: .black, sounds: .soft, volume: 40, showCompanion: true, hoverToOpen: true,
        openDoneOnHover: false, hotkey: Brand.defaultHotKey, maxRows: 30, quietHours: .off, display: .notch)

    /// Linear gain 0...1 from the percent volume.
    var volumeFraction: Double { min(max(volume, 0), 100) / 100 }
}

extension ClientSettings {
    enum CodingKeys: String, CodingKey {
        case language, appearance, sounds, volume, showCompanion, hoverToOpen, openDoneOnHover, hotkey, maxRows
        case quietHours, display
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ClientSettings.defaults
        language = c.value(.language, or: d.language)
        appearance = c.value(.appearance, or: d.appearance)
        sounds = c.value(.sounds, or: d.sounds)
        volume = c.number(.volume, or: d.volume)
        showCompanion = c.value(.showCompanion, or: d.showCompanion)
        hoverToOpen = c.value(.hoverToOpen, or: d.hoverToOpen)
        openDoneOnHover = c.value(.openDoneOnHover, or: d.openDoneOnHover)
        hotkey = c.value(.hotkey, or: d.hotkey)
        maxRows = max(1, c.integer(.maxRows, or: d.maxRows))
        quietHours = c.value(.quietHours, or: d.quietHours)
        display = c.value(.display, or: d.display)
    }
}

/// `Partial<ClientSettings>` for the `set-settings` command; nil fields are omitted from the JSON.
struct ClientSettingsPatch: Codable, Equatable, Sendable {
    var language: Language?
    var appearance: Appearance?
    var sounds: SoundMode?
    var volume: Double?
    var showCompanion: Bool?
    var hoverToOpen: Bool?
    var openDoneOnHover: Bool?
    var hotkey: String?
    var maxRows: Int?
    var quietHours: QuietHours?
    var display: DisplayPolicy?

    init(language: Language? = nil, appearance: Appearance? = nil, sounds: SoundMode? = nil, volume: Double? = nil,
         showCompanion: Bool? = nil, hoverToOpen: Bool? = nil, openDoneOnHover: Bool? = nil, hotkey: String? = nil,
         maxRows: Int? = nil, quietHours: QuietHours? = nil, display: DisplayPolicy? = nil) {
        self.language = language; self.appearance = appearance; self.sounds = sounds; self.volume = volume
        self.showCompanion = showCompanion; self.hoverToOpen = hoverToOpen; self.openDoneOnHover = openDoneOnHover
        self.hotkey = hotkey; self.maxRows = maxRows; self.quietHours = quietHours; self.display = display
    }

    func applied(to s: ClientSettings) -> ClientSettings {
        var out = s
        if let language { out.language = language }
        if let appearance { out.appearance = appearance }
        if let sounds { out.sounds = sounds }
        if let volume { out.volume = volume }
        if let showCompanion { out.showCompanion = showCompanion }
        if let hoverToOpen { out.hoverToOpen = hoverToOpen }
        if let openDoneOnHover { out.openDoneOnHover = openDoneOnHover }
        if let hotkey { out.hotkey = hotkey }
        if let maxRows { out.maxRows = maxRows }
        if let quietHours { out.quietHours = quietHours }
        if let display { out.display = display }
        return out
    }
}

struct Counts: Codable, Equatable, Hashable, Sendable {
    var needs: Int
    var error: Int
    var done: Int
    var running: Int
    var queued: Int

    static let zero = Counts(needs: 0, error: 0, done: 0, running: 0, queued: 0)

    func count(for state: RowState) -> Int {
        switch state {
        case .needs: return needs
        case .error: return error
        case .done: return done
        case .running: return running
        case .queued: return queued
        case .idle, .unknown: return 0
        }
    }
}

extension Counts {
    enum CodingKeys: String, CodingKey { case needs, error, done, running, queued }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        needs = c.integer(.needs)
        error = c.integer(.error)
        done = c.integer(.done)
        running = c.integer(.running)
        queued = c.integer(.queued)
    }
}

struct Snapshot: Codable, Equatable, Sendable {
    var protocolVersion: Int
    var generatedAt: EpochMs
    var threads: [NotchThread]
    var interactions: [NotchInteraction]
    var counts: Counts
    var usage: [UsageWindow]
    var settings: ClientSettings
    var live: Bool

    static let empty = Snapshot(protocolVersion: Brand.protocolVersion, generatedAt: 0, threads: [], interactions: [],
                                counts: .zero, usage: [], settings: .defaults, live: true)
}

extension Snapshot {
    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol"
        case generatedAt, threads, interactions, counts, usage, settings, live
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        protocolVersion = c.integer(.protocolVersion, or: Brand.protocolVersion)
        generatedAt = c.number(.generatedAt)
        threads = c.lossy(.threads)
        interactions = c.lossy(.interactions)
        counts = c.value(.counts, or: .zero)
        usage = c.lossy(.usage)
        settings = c.value(.settings, or: .defaults)
        live = c.value(.live, or: true)
    }
}

struct AlertEvent: Codable, Equatable, Hashable, Sendable {
    var kind: AlertKind
    var threadId: String
    var interactionId: String?
    var title: String
    var body: String?
    var at: EpochMs

    /// Identity used for de-duplication.
    var dedupeKey: String { "\(kind.rawValue):\(threadId):\(interactionId ?? "-")" }
}

extension AlertEvent {
    enum CodingKeys: String, CodingKey { case kind, threadId, interactionId, title, body, at }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.value(.kind, or: .unknown)
        threadId = try c.decode(String.self, forKey: .threadId)
        interactionId = c.optional(.interactionId)
        title = c.value(.title, or: "")
        body = c.optional(.body)
        at = c.number(.at)
    }
}

// MARK: - Messages

enum ServerMessage: Equatable, Sendable {
    case snapshot(Snapshot)
    case thread(NotchThread)
    case threadRemoved(threadId: String)
    case interaction(NotchInteraction)
    case interactionRemoved(interactionId: String, threadId: String)
    case counts(Counts)
    case usage([UsageWindow])
    case settings(ClientSettings)
    case alert(AlertEvent)
    case live(Bool)
    case ping(at: EpochMs)
    /// A message type this helper does not know (ignored).
    case unknown(type: String)

    var typeName: String {
        switch self {
        case .snapshot: return "snapshot"
        case .thread: return "thread"
        case .threadRemoved: return "thread-removed"
        case .interaction: return "interaction"
        case .interactionRemoved: return "interaction-removed"
        case .counts: return "counts"
        case .usage: return "usage"
        case .settings: return "settings"
        case .alert: return "alert"
        case .live: return "live"
        case .ping: return "ping"
        case .unknown(let type): return "unknown(\(type))"
        }
    }

    static func decode(_ data: Data) throws -> ServerMessage {
        try JSONDecoder().decode(ServerMessage.self, from: data)
    }
}

extension ServerMessage: Decodable {
    enum CodingKeys: String, CodingKey {
        case type, snapshot, thread, threadId, interaction, interactionId, counts, usage, settings, alert, live, at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type = try c.decode(String.self, forKey: .type)
        switch type {
        case "snapshot": self = .snapshot(try c.decode(Snapshot.self, forKey: .snapshot))
        case "thread": self = .thread(try c.decode(NotchThread.self, forKey: .thread))
        case "thread-removed": self = .threadRemoved(threadId: try c.decode(String.self, forKey: .threadId))
        case "interaction": self = .interaction(try c.decode(NotchInteraction.self, forKey: .interaction))
        case "interaction-removed":
            self = .interactionRemoved(interactionId: try c.decode(String.self, forKey: .interactionId),
                                       threadId: c.value(.threadId, or: ""))
        case "counts": self = .counts(try c.decode(Counts.self, forKey: .counts))
        case "usage": self = .usage(c.lossy(.usage))
        case "settings": self = .settings(try c.decode(ClientSettings.self, forKey: .settings))
        case "alert": self = .alert(try c.decode(AlertEvent.self, forKey: .alert))
        case "live": self = .live(c.value(.live, or: true))
        case "ping": self = .ping(at: c.number(.at))
        default: self = .unknown(type: type)
        }
    }
}

struct QuestionAnswer: Codable, Equatable, Hashable, Sendable {
    var selected: [String]
    /// Omitted from JSON when nil.
    var freeText: String?
}

/// Helper → server command (POST <base>/command).
enum Command: Equatable, Sendable {
    case open(threadId: String)
    case approve(threadId: String, interactionId: String, decision: Decision)
    case answer(threadId: String, interactionId: String, answers: [String: QuestionAnswer])
    case denyWithMessage(threadId: String, interactionId: String, message: String)
    case reply(threadId: String, text: String, mode: ReplyMode)
    case stop(threadId: String)
    case markRead(threadId: String)
    case archive(threadId: String)
    case retry(threadId: String)
    case setSettings(ClientSettingsPatch)
    case pong(at: EpochMs)

    var typeName: String {
        switch self {
        case .open: return "open"
        case .approve: return "approve"
        case .answer: return "answer"
        case .denyWithMessage: return "deny-with-message"
        case .reply: return "reply"
        case .stop: return "stop"
        case .markRead: return "mark-read"
        case .archive: return "archive"
        case .retry: return "retry"
        case .setSettings: return "set-settings"
        case .pong: return "pong"
        }
    }

    func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }
}

extension Command: Encodable {
    enum CodingKeys: String, CodingKey {
        case type, threadId, interactionId, decision, answers, message, text, mode, patch, at
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(typeName, forKey: .type)
        switch self {
        case .open(let threadId), .stop(let threadId), .markRead(let threadId), .archive(let threadId),
             .retry(let threadId):
            try c.encode(threadId, forKey: .threadId)
        case .approve(let threadId, let interactionId, let decision):
            try c.encode(threadId, forKey: .threadId)
            try c.encode(interactionId, forKey: .interactionId)
            try c.encode(decision, forKey: .decision)
        case .answer(let threadId, let interactionId, let answers):
            try c.encode(threadId, forKey: .threadId)
            try c.encode(interactionId, forKey: .interactionId)
            try c.encode(answers, forKey: .answers)
        case .denyWithMessage(let threadId, let interactionId, let message):
            try c.encode(threadId, forKey: .threadId)
            try c.encode(interactionId, forKey: .interactionId)
            try c.encode(message, forKey: .message)
        case .reply(let threadId, let text, let mode):
            try c.encode(threadId, forKey: .threadId)
            try c.encode(text, forKey: .text)
            try c.encode(mode, forKey: .mode)
        case .setSettings(let patch):
            try c.encode(patch, forKey: .patch)
        case .pong(let at):
            try c.encode(at, forKey: .at)
        }
    }
}

/// `{ok:true, message?} | {ok:false, error}`.
struct CommandResult: Codable, Equatable, Sendable {
    var ok: Bool
    var message: String?
    var error: String?

    static func success(_ message: String? = nil) -> CommandResult { CommandResult(ok: true, message: message) }
    static func failure(_ error: String) -> CommandResult { CommandResult(ok: false, error: error) }

    /// For `open`: number of bb windows told to navigate (`message` = "delivered=<n>"), nil when absent.
    var delivered: Int? {
        guard let message, message.hasPrefix("delivered=") else { return nil }
        return Int(message.dropFirst("delivered=".count))
    }
}

extension CommandResult {
    enum CodingKeys: String, CodingKey { case ok, message, error }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.value(.ok, or: false)
        message = c.optional(.message)
        error = c.optional(.error)
        if !ok && error == nil { error = message ?? "unknown error" }
    }
}

/// First JSON line on stdin.
struct Handshake: Codable, Equatable, Sendable {
    /// e.g. http://127.0.0.1:38886/api/v1/plugins/<pluginId>/http
    var baseUrl: String
    var token: String
    var pluginId: String
    var protocolVersion: Int

    enum CodingKeys: String, CodingKey {
        case baseUrl, token, pluginId
        case protocolVersion = "protocol"
    }

    init(baseUrl: String, token: String, pluginId: String, protocolVersion: Int) {
        self.baseUrl = baseUrl; self.token = token; self.pluginId = pluginId; self.protocolVersion = protocolVersion
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        baseUrl = try c.decode(String.self, forKey: .baseUrl)
        token = try c.decode(String.self, forKey: .token)
        pluginId = c.value(.pluginId, or: Brand.pluginId)
        protocolVersion = c.integer(.protocolVersion, or: Brand.protocolVersion)
    }
}
