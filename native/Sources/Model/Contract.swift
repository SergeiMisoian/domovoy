import Foundation

// Contract `domovoy.v1` — the hand-written Swift mirror of src/contract/v1.ts (zod is authoritative; SPEC §10.6).
// Owned by WP-0 (lead) and FROZEN: changes go through the lead together with the zod schema and the fixtures.
//
// Decoding is TOLERANT so an additive server change never breaks an older helper:
//   - unknown enum strings decode to `.unknown` (or a documented fallback) instead of failing;
//   - missing / null / mistyped non-identity fields fall back to a default;
//   - one malformed element in an array is skipped, not fatal for the whole message;
//   - unknown message / op / intent types decode to an `.unknown` case.
// Only identity fields (ids) are required: an object without its id is meaningless and is dropped.
//
// Encoding is EXACT for what the helper sends (Intent, ClientMessage): `T | null` fields are written as null,
// optional fields are omitted when nil, so the strict zod schemas on the server accept them. Server → helper types
// encode too (synthesised or explicit); `--selftest` decodes every fixture and re-encodes it to prove nothing is lost.
//
// Timestamps stay `Instant` strings (ISO-8601) so they round-trip byte-exactly; use `.date` to read them.

enum Contract {
    static let id = "domovoy.v1"
    static let major = 1
    static let tokenHeader = "x-bb-plugin-token"
    static let maxIntentBytes = 128 * 1024

    enum Route {
        static let snapshot = "/v1/snapshot"
        static let stream = "/v1/stream"
        static let intent = "/v1/intent"
        static let conversation = "/v1/conversation"
        static let hand = "/v1/hand"
        static let health = "/v1/health"
    }

    /// Same major as ours: "domovoy.v1", "domovoy.v1.2".
    static func sameMajor(_ contract: String) -> Bool {
        let prefix = "domovoy.v"
        guard contract.hasPrefix(prefix) else { return false }
        let rest = contract.dropFirst(prefix.count)
        let major = rest.split(separator: ".", maxSplits: 1).first.flatMap { Int($0) }
        return major == Self.major
    }
}

/// Helper process exit codes (SPEC §10.9). The supervisor (src/helper/supervise.ts) acts on 65 and 66.
enum HelperExit: Int32 {
    case ok = 0
    /// `--selftest` found a failure.
    case selfTestFailed = 1
    /// Bad command line for `--render` and friends.
    case usage = 2
    /// No or malformed handshake on stdin.
    case badHandshake = 64
    /// The server speaks another contract major (`bye{reason:"contract"}`) → the supervisor rebuilds.
    case contractMismatch = 65
    /// 401 from the bridge → the supervisor respawns with a fresh token.
    case unauthorized = 66
    /// Another helper holds files/helper.lock.
    case alreadyRunning = 73
}

// MARK: - Tolerant decoding helpers

/// String enum that decodes unknown raw values to `fallback` instead of throwing.
protocol TolerantEnum: RawRepresentable, Codable, Sendable, Hashable, CaseIterable where RawValue == String {
    static var fallback: Self { get }
}

extension TolerantEnum {
    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? Self.fallback
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    /// Every case except the fallback (the values the contract defines).
    static var known: [Self] { allCases.filter { $0 != fallback } }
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

/// Dictionary with string keys whose bad values are dropped.
struct LossyDictionary<Value: Decodable>: Decodable {
    var values: [String: Value]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        var out: [String: Value] = [:]
        for key in container.allKeys {
            if let value = try? container.decode(Value.self, forKey: key) { out[key.stringValue] = value }
        }
        values = out
    }
}

struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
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

    /// Optional array with bad elements skipped; missing / null stays nil.
    func lossyOptional<T: Decodable>(_ key: Key) -> [T]? {
        ((try? decodeIfPresent(LossyArray<T>.self, forKey: key)) ?? nil)?.elements
    }

    /// Numbers that may arrive as Int, Double or a numeric string.
    func number(_ key: Key, or fallback: Double = 0) -> Double {
        optionalNumber(key) ?? fallback
    }

    func optionalNumber(_ key: Key) -> Double? {
        if let d = optional(key) as Double? { return d.isFinite ? d : nil }
        if let s = optional(key) as String?, let d = Double(s), d.isFinite { return d }
        return nil
    }

    func integer(_ key: Key, or fallback: Int = 0) -> Int {
        optionalInteger(key) ?? fallback
    }

    func optionalInteger(_ key: Key) -> Int? {
        guard let d = optionalNumber(key), abs(d) < 9.0e15 else { return nil }
        return Int(d.rounded())
    }

    /// Required identity string: throws when missing, so lossy arrays drop the element.
    func id(_ key: Key) throws -> String {
        let value = try decode(String.self, forKey: key)
        guard !value.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "empty id")
        }
        return value
    }
}

extension KeyedEncodingContainer {
    /// Writes `nil` as JSON null (for zod `T | null` fields that must be present).
    mutating func encodeNullable<T: Encodable>(_ value: T?, forKey key: Key) throws {
        if let value { try encode(value, forKey: key) } else { try encodeNil(forKey: key) }
    }
}

// MARK: - Primitives

/// ISO-8601 timestamp string, e.g. "2026-12-11T17:42:00.000Z".
typealias Instant = String

enum InstantFormat {
    nonisolated(unsafe) private static let fractional: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) private static let plain: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    private static let lock = NSLock()

    static func date(_ text: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return fractional.date(from: text) ?? plain.date(from: text)
    }

    static func string(_ date: Date) -> Instant {
        lock.lock()
        defer { lock.unlock() }
        return fractional.string(from: date)
    }
}

extension String {
    /// Parses an `Instant`; nil when malformed.
    var date: Date? { InstantFormat.date(self) }
}

enum Lang: String, TolerantEnum {
    case ru, en
    static let fallback = Lang.ru
}

/// A thread title: the user's category prefix («ops», «fix») and the rest (SPEC §6.3).
struct Title: Codable, Hashable, Sendable {
    var tag: String?
    var text: String

    init(tag: String? = nil, text: String) { self.tag = tag; self.text = text }

    enum CodingKeys: String, CodingKey { case tag, text }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tag = c.optional(.tag)
        text = c.value(.text, or: "")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeNullable(tag, forKey: .tag)
        try c.encode(text, forKey: .text)
    }
}

/// `mark` = index into Tokens.Palette.projectMarks (0…7).
struct ProjectRef: Codable, Hashable, Sendable {
    var id: String
    var name: String
    var mark: Int

    enum CodingKeys: String, CodingKey { case id, name, mark }

    init(id: String, name: String, mark: Int) { self.id = id; self.name = name; self.mark = mark }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.id(.id)
        name = c.value(.name, or: id)
        mark = max(0, min(7, c.integer(.mark)))
    }
}

/// One ancestor in a breadcrumb.
struct Crumb: Codable, Hashable, Sendable {
    var threadId: String
    var title: Title

    enum CodingKeys: String, CodingKey { case threadId, title }

    init(threadId: String, title: Title) { self.threadId = threadId; self.title = title }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        threadId = try c.id(.threadId)
        title = c.value(.title, or: Title(text: ""))
    }
}

// MARK: - Requests

enum RequestKind: String, TolerantEnum {
    case question, plan, approval, form
    case unknown
    static let fallback = RequestKind.unknown
}

struct QuestionOption: Codable, Hashable, Sendable {
    var label: String
    var value: String
    var description: String?

    enum CodingKeys: String, CodingKey { case label, value, description }

    init(label: String, value: String, description: String? = nil) {
        self.label = label; self.value = value; self.description = description
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        value = try c.decode(String.self, forKey: .value)
        label = c.value(.label, or: value)
        description = c.optional(.description)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(label, forKey: .label)
        try c.encode(value, forKey: .value)
        try c.encodeNullable(description, forKey: .description)
    }
}

struct Question: Codable, Hashable, Sendable {
    var id: String
    var prompt: String
    var shortLabel: String?
    var multiSelect: Bool
    var allowFreeText: Bool
    var required: Bool
    var options: [QuestionOption]

    enum CodingKeys: String, CodingKey { case id, prompt, shortLabel, multiSelect, allowFreeText, required, options }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.id(.id)
        prompt = c.value(.prompt, or: "")
        shortLabel = c.optional(.shortLabel)
        multiSelect = c.value(.multiSelect, or: false)
        allowFreeText = c.value(.allowFreeText, or: false)
        required = c.value(.required, or: true)
        options = c.lossy(.options)
    }
}

struct QuestionSet: Codable, Hashable, Sendable {
    var questions: [Question]
    enum CodingKeys: String, CodingKey { case questions }
    init(from decoder: Decoder) throws {
        questions = try decoder.container(keyedBy: CodingKeys.self).lossy(.questions)
    }
}

enum Decision: String, TolerantEnum {
    case allowOnce = "allow_once"
    case allowForSession = "allow_for_session"
    case deny
    /// A decision this helper does not know; never offered, never sent.
    case unknown
    static let fallback = Decision.unknown
}

enum ApprovalSubject: String, TolerantEnum {
    case command
    case fileChange = "file_change"
    case permissionGrant = "permission_grant"
    case toolUse = "tool_use"
    case unknown
    static let fallback = ApprovalSubject.unknown
}

/// Copy keys `danger.<rawValue>`.
enum Danger: String, TolerantEnum {
    case rm, sudo, forcePush, reset, drop, send
    /// An unknown danger is still a danger: treat it like the strictest case.
    case unknown
    static let fallback = Danger.unknown
}

enum CommandActionKind: String, TolerantEnum {
    case read, list, search, other
    static let fallback = CommandActionKind.other
}

struct CommandAction: Codable, Hashable, Sendable {
    var kind: CommandActionKind
    var n: Int
    enum CodingKeys: String, CodingKey { case kind, n }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.value(.kind, or: .other)
        n = c.integer(.n)
    }
}

struct ApprovalCommand: Codable, Hashable, Sendable {
    var text: String
    var cwd: String?
    var actions: [CommandAction]
    enum CodingKeys: String, CodingKey { case text, cwd, actions }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = c.value(.text, or: "")
        cwd = c.optional(.cwd)
        actions = c.lossy(.actions)
    }
}

enum FileChangeKind: String, TolerantEnum {
    case add, update, delete
    case unknown
    static let fallback = FileChangeKind.unknown
}

struct FileChange: Codable, Hashable, Sendable {
    var path: String
    var kind: FileChangeKind
    var plus: Int?
    var minus: Int?
    enum CodingKeys: String, CodingKey { case path, kind, plus, minus }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        path = try c.decode(String.self, forKey: .path)
        kind = c.value(.kind, or: .unknown)
        plus = c.optionalInteger(.plus)
        minus = c.optionalInteger(.minus)
    }
}

struct Grant: Codable, Hashable, Sendable {
    var read: [String]
    var write: [String]
    var network: Bool
    enum CodingKeys: String, CodingKey { case read, write, network }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        read = c.lossy(.read)
        write = c.lossy(.write)
        network = c.value(.network, or: false)
    }
}

struct ToolCall: Codable, Hashable, Sendable {
    var service: String?
    var tool: String
    var label: String?
    var detail: String?
    enum CodingKeys: String, CodingKey { case service, tool, label, detail }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        service = c.optional(.service)
        tool = c.value(.tool, or: "")
        label = c.optional(.label)
        detail = c.optional(.detail)
    }
}

struct Approval: Codable, Hashable, Sendable {
    var subject: ApprovalSubject
    /// Exactly bb's availableDecisions (unknown ones decode to `.unknown`; use `offered`).
    var decisions: [Decision]
    var reason: String?
    var command: ApprovalCommand?
    var files: [FileChange]?
    var grant: Grant?
    var tool: ToolCall?
    var danger: Danger?

    enum CodingKeys: String, CodingKey { case subject, decisions, reason, command, files, grant, tool, danger }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        subject = c.value(.subject, or: .unknown)
        decisions = c.lossy(.decisions)
        reason = c.optional(.reason)
        command = c.optional(.command)
        files = c.lossyOptional(.files)
        grant = c.optional(.grant)
        tool = c.optional(.tool)
        danger = c.optional(.danger)
    }

    /// The decisions the helper may offer (unknown ones never).
    var offered: [Decision] { decisions.filter { $0 != .unknown } }
    var isDangerous: Bool { danger != nil }
}

struct Plan: Codable, Hashable, Sendable {
    var markdown: String
    var steps: Int
    var path: String?
    enum CodingKeys: String, CodingKey { case markdown, steps, path }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        markdown = c.value(.markdown, or: "")
        steps = c.integer(.steps)
        path = c.optional(.path)
    }
}

struct Form: Codable, Hashable, Sendable {
    var title: String
    enum CodingKeys: String, CodingKey { case title }
    init(from decoder: Decoder) throws {
        title = try decoder.container(keyedBy: CodingKeys.self).value(.title, or: "")
    }
}

/// A pending bb interaction, normalised (SPEC §6.7). Exactly one of question / approval / plan / form is set,
/// matching `kind` (zod enforces it; the mirror keeps them optional for tolerance).
struct Request: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var threadId: String
    var familyId: String
    var kind: RequestKind
    var createdAt: Instant
    var expiresAt: Instant?
    var title: Title
    /// Ancestors of the asking thread, root first ([] for a root request).
    var breadcrumb: [Crumb]
    var project: ProjectRef
    /// Badge: only when not the dominant provider.
    var provider: String?
    /// Always (card header «Codex · gpt-5.5 high»).
    var providerName: String
    var model: String?
    var question: QuestionSet?
    var approval: Approval?
    var plan: Plan?
    var form: Form?

    enum CodingKeys: String, CodingKey {
        case id, threadId, familyId, kind, createdAt, expiresAt, title, breadcrumb, project, provider, providerName
        case model, question, approval, plan, form
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.id(.id)
        threadId = try c.id(.threadId)
        familyId = c.value(.familyId, or: threadId)
        kind = c.value(.kind, or: .unknown)
        createdAt = c.value(.createdAt, or: "")
        expiresAt = c.optional(.expiresAt)
        title = c.value(.title, or: Title(text: ""))
        breadcrumb = c.lossy(.breadcrumb)
        project = c.value(.project, or: ProjectRef(id: "", name: "", mark: 0))
        provider = c.optional(.provider)
        providerName = c.value(.providerName, or: provider ?? "")
        model = c.optional(.model)
        question = c.optional(.question)
        approval = c.optional(.approval)
        plan = c.optional(.plan)
        form = c.optional(.form)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(threadId, forKey: .threadId)
        try c.encode(familyId, forKey: .familyId)
        try c.encode(kind, forKey: .kind)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encodeNullable(expiresAt, forKey: .expiresAt)
        try c.encode(title, forKey: .title)
        try c.encode(breadcrumb, forKey: .breadcrumb)
        try c.encode(project, forKey: .project)
        try c.encodeNullable(provider, forKey: .provider)
        try c.encode(providerName, forKey: .providerName)
        try c.encodeNullable(model, forKey: .model)
        try c.encodeIfPresent(question, forKey: .question)
        try c.encodeIfPresent(approval, forKey: .approval)
        try c.encodeIfPresent(plan, forKey: .plan)
        try c.encodeIfPresent(form, forKey: .form)
    }

    var created: Date? { createdAt.date }
    /// A request from a child or grandchild (hoisted into «Ждут вас»).
    var isHoisted: Bool { !breadcrumb.isEmpty }
}

// MARK: - Families

enum FamilyState: String, TolerantEnum {
    case needs, failed, stalled, running, queued, done, idle
    case unknown
    static let fallback = FamilyState.unknown

    /// SPEC §6.2 urgency, 0 = most urgent; unknown sorts with idle.
    var urgency: Int {
        switch self {
        case .needs: return 0
        case .failed: return 1
        case .stalled: return 2
        case .running: return 3
        case .queued: return 4
        case .done: return 5
        case .idle, .unknown: return 6
        }
    }

    var isLive: Bool { self == .running || self == .stalled || self == .queued }
}

/// Panel lane of a family row, decided by the plugin (contract `Lane`). Not the toolbar lane (`Lane`, Presenter).
enum FamilyLane: String, TolerantEnum {
    case needs, working, done, idle
    case unknown
    static let fallback = FamilyLane.unknown
}

/// One ladder segment (SPEC §6.6).
enum LadderSeg: String, TolerantEnum {
    case done, live, needs, failed, queued
    case unknown
    static let fallback = LadderSeg.unknown
}

/// Copy keys now.<verb> / wait.<verb> (SPEC §8).
enum NowVerb: String, TolerantEnum {
    case test, build, push, git, run, edit, read, search, web, fetch, tool, delegate, bg, plan, think, write, compact
    case image, imageGen, waitChildren, workflow, limit, host, provisioning, starting, stopping, silent
    case unknown
    static let fallback = NowVerb.unknown
}

/// Copy keys verb.<rawValue>.
enum ToolVerb: String, TolerantEnum {
    case search, read, create, update, move, send, comment, delete
    case unknown
    static let fallback = ToolVerb.unknown
}

struct NowStep: Codable, Hashable, Sendable {
    var i: Int
    var n: Int
    init(i: Int, n: Int) { self.i = i; self.n = n }
    enum CodingKeys: String, CodingKey { case i, n }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        i = c.integer(.i)
        n = c.integer(.n)
    }
}

/// Structured «Сейчас» / wait phrase (SPEC §6.4–6.5). The helper localises it (Strings).
struct NowLine: Codable, Hashable, Sendable {
    var verb: NowVerb
    var arg: String?
    var n: Int?
    var more: Int?
    var service: String?
    var toolVerb: ToolVerb?
    var tool: String?
    var outbound: Bool?
    var step: NowStep?
    /// silent: minutes since the last item
    var minutes: Int?
    /// silent: the line before the silence (never itself silent)
    var last: NowLine? {
        get { lastStorage.first }
        set { lastStorage = newValue.map { [$0] } ?? [] }
    }
    private var lastStorage: [NowLine] = []

    init(verb: NowVerb, arg: String? = nil) { self.verb = verb; self.arg = arg }

    enum CodingKeys: String, CodingKey { case verb, arg, n, more, service, toolVerb, tool, outbound, step, minutes, last }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        verb = c.value(.verb, or: .unknown)
        arg = c.optional(.arg)
        n = c.optionalInteger(.n)
        more = c.optionalInteger(.more)
        service = c.optional(.service)
        toolVerb = c.optional(.toolVerb)
        tool = c.optional(.tool)
        outbound = c.optional(.outbound)
        step = c.optional(.step)
        minutes = c.optionalInteger(.minutes)
        if let last = c.optional(.last) as NowLine? { lastStorage = [last] }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(verb, forKey: .verb)
        try c.encodeIfPresent(arg, forKey: .arg)
        try c.encodeIfPresent(n, forKey: .n)
        try c.encodeIfPresent(more, forKey: .more)
        try c.encodeIfPresent(service, forKey: .service)
        try c.encodeIfPresent(toolVerb, forKey: .toolVerb)
        try c.encodeIfPresent(tool, forKey: .tool)
        try c.encodeIfPresent(outbound, forKey: .outbound)
        try c.encodeIfPresent(step, forKey: .step)
        try c.encodeIfPresent(minutes, forKey: .minutes)
        try c.encodeIfPresent(last, forKey: .last)
    }

    var isOutbound: Bool { outbound == true }
}

struct ChildFacts: Codable, Hashable, Sendable {
    var done: Int
    var total: Int
    var failed: Int
    enum CodingKeys: String, CodingKey { case done, total, failed }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        done = c.integer(.done)
        total = c.integer(.total)
        failed = c.integer(.failed)
    }
}

struct ResultLink: Codable, Hashable, Sendable {
    var label: String
    var url: String
}

struct ResultFacts: Codable, Hashable, Sendable {
    var durationMs: Int?
    var children: ChildFacts?
    var link: ResultLink?
    enum CodingKeys: String, CodingKey { case durationMs, children, link }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        durationMs = c.optionalInteger(.durationMs)
        children = c.optional(.children)
        link = c.optional(.link)
    }
}

/// Итог line and facts (SPEC §6.8). (Named to avoid Swift.Result.)
struct FamilyResult: Codable, Hashable, Sendable {
    var line: String
    var facts: ResultFacts
    var hasQuestion: Bool
    enum CodingKeys: String, CodingKey { case line, facts, hasQuestion }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        line = c.value(.line, or: "")
        facts = try (c.optional(.facts) as ResultFacts?) ?? ResultFacts(from: EmptyDecoder())
        hasQuestion = c.value(.hasQuestion, or: false)
    }
}

struct RateLimit: Codable, Hashable, Sendable {
    var provider: String
    var resetsAt: Instant?
    enum CodingKeys: String, CodingKey { case provider, resetsAt }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = c.value(.provider, or: "")
        resetsAt = c.optional(.resetsAt)
    }
}

/// Why a turn died; `rateLimit` → the limit variant of the failure card.
struct TurnError: Codable, Hashable, Sendable {
    var text: String
    var rateLimit: RateLimit?
    enum CodingKeys: String, CodingKey { case text, rateLimit }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = c.value(.text, or: "")
        rateLimit = c.optional(.rateLimit)
    }
}

/// A notable descendant under an expanded family row.
struct Member: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var depth: Int
    var title: Title
    var state: FamilyState
    var now: NowLine?
    var since: Instant
    var error: TurnError?
    /// Only when it differs from the root's project.
    var project: ProjectRef?

    enum CodingKeys: String, CodingKey { case id, depth, title, state, now, since, error, project }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.id(.id)
        depth = max(1, c.integer(.depth, or: 1))
        title = c.value(.title, or: Title(text: ""))
        state = c.value(.state, or: .unknown)
        now = c.optional(.now)
        since = c.value(.since, or: "")
        error = c.optional(.error)
        project = c.optional(.project)
    }
}

struct Rollup: Codable, Hashable, Sendable {
    var total: Int
    var done: Int
    var live: Int
    var needs: Int
    var failed: Int
    var queued: Int
    enum CodingKeys: String, CodingKey { case total, done, live, needs, failed, queued }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        total = c.integer(.total)
        done = c.integer(.done)
        live = c.integer(.live)
        needs = c.integer(.needs)
        failed = c.integer(.failed)
        queued = c.integer(.queued)
    }
}

struct MoreMembers: Codable, Hashable, Sendable {
    var n: Int
    var done: Int
    var live: Int
    var queued: Int
    var failed: Int
    enum CodingKeys: String, CodingKey { case n, done, live, queued, failed }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        n = c.integer(.n)
        done = c.integer(.done)
        live = c.integer(.live)
        queued = c.integer(.queued)
        failed = c.integer(.failed)
    }
}

/// A root thread and its descendants: one row (SPEC §6.2–6.6).
struct Family: Codable, Hashable, Sendable, Identifiable {
    /// = root thread id
    var id: String
    var rank: Int
    var state: FamilyState
    var rootState: FamilyState?
    var rootSince: Instant?
    var lane: FamilyLane
    var title: Title
    var project: ProjectRef
    var provider: String?
    var providerName: String
    var model: String?
    var since: Instant
    var unread: Bool
    var pinned: Bool
    var now: NowLine?
    var result: FamilyResult?
    var error: TurnError?
    var rollup: Rollup?
    var ladder: [LadderSeg]?
    var members: [Member]
    var more: MoreMembers?
    /// percent; shown only ≥ 70
    var context: Double?
    var queued: Int
    var background: String?
    var requestIds: [String]

    enum CodingKeys: String, CodingKey {
        case id, rank, state, rootState, rootSince, lane, title, project, provider, providerName, model, since, unread, pinned, now, result
        case error, rollup, ladder, members, more, context, queued, background, requestIds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.id(.id)
        rank = c.integer(.rank)
        state = c.value(.state, or: .unknown)
        rootState = c.optional(.rootState)
        rootSince = c.optional(.rootSince)
        lane = c.value(.lane, or: .unknown)
        title = c.value(.title, or: Title(text: ""))
        project = c.value(.project, or: ProjectRef(id: "", name: "", mark: 0))
        provider = c.optional(.provider)
        providerName = c.value(.providerName, or: provider ?? "")
        model = c.optional(.model)
        since = c.value(.since, or: "")
        unread = c.value(.unread, or: false)
        pinned = c.value(.pinned, or: false)
        now = c.optional(.now)
        result = c.optional(.result)
        error = c.optional(.error)
        rollup = c.optional(.rollup)
        ladder = c.lossyOptional(.ladder)
        members = c.lossy(.members)
        more = c.optional(.more)
        context = c.optionalNumber(.context)
        queued = c.integer(.queued)
        background = c.optional(.background)
        requestIds = c.lossy(.requestIds)
    }

    /// Has children (shows the ladder and the family ring).
    var isFamily: Bool { rollup != nil }
}

// MARK: - Ears, counts, meters, state

enum LeftEar: Codable, Hashable, Sendable {
    /// L1: glyph = kind of the oldest request
    case needs(glyph: RequestKind, count: Int)
    /// L2
    case failed(count: Int)
    /// L3
    case done(count: Int)
    /// L4 (dozing mark if the right ear has content) or nothing
    case none

    enum CodingKeys: String, CodingKey { case kind, glyph, count }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let count = c.integer(.count)
        switch c.value(.kind, or: "none") as String {
        case "needs": self = .needs(glyph: c.value(.glyph, or: .unknown), count: count)
        case "failed": self = .failed(count: count)
        case "done": self = .done(count: count)
        default: self = .none
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .needs(let glyph, let count):
            try c.encode("needs", forKey: .kind)
            try c.encode(glyph, forKey: .glyph)
            try c.encode(count, forKey: .count)
        case .failed(let count):
            try c.encode("failed", forKey: .kind)
            try c.encode(count, forKey: .count)
        case .done(let count):
            try c.encode("done", forKey: .kind)
            try c.encode(count, forKey: .count)
        case .none:
            try c.encode("none", forKey: .kind)
        }
    }

    var count: Int? {
        switch self {
        case .needs(_, let n), .failed(let n), .done(let n): return n
        case .none: return nil
        }
    }
}

enum RightEar: Codable, Hashable, Sendable {
    /// R1: progress 0…1 over running families with children; nil = plain 30 % circle
    case work(count: Int, progress: Double?)
    /// R2: every running family is silent
    case stalled(count: Int)
    /// R3
    case none

    enum CodingKeys: String, CodingKey { case kind, count, progress }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let count = c.integer(.count)
        switch c.value(.kind, or: "none") as String {
        case "work": self = .work(count: count, progress: c.optionalNumber(.progress).map { max(0, min(1, $0)) })
        case "stalled": self = .stalled(count: count)
        default: self = .none
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .work(let count, let progress):
            try c.encode("work", forKey: .kind)
            try c.encode(count, forKey: .count)
            try c.encodeNullable(progress, forKey: .progress)
        case .stalled(let count):
            try c.encode("stalled", forKey: .kind)
            try c.encode(count, forKey: .count)
        case .none:
            try c.encode("none", forKey: .kind)
        }
    }

    var count: Int? {
        switch self {
        case .work(let n, _), .stalled(let n): return n
        case .none: return nil
        }
    }
}

enum Fuel: String, TolerantEnum {
    case amber, coral
    case unknown
    static let fallback = Fuel.unknown
}

struct Ears: Codable, Hashable, Sendable {
    var left: LeftEar
    var right: RightEar
    var fuel: Fuel?
    var quiet: Bool

    static let none = Ears(left: .none, right: .none, fuel: nil, quiet: false)

    init(left: LeftEar, right: RightEar, fuel: Fuel?, quiet: Bool) {
        self.left = left; self.right = right; self.fuel = fuel; self.quiet = quiet
    }

    enum CodingKeys: String, CodingKey { case left, right, fuel, quiet }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        left = c.value(.left, or: .none)
        right = c.value(.right, or: .none)
        fuel = c.optional(.fuel)
        quiet = c.value(.quiet, or: false)
    }

    /// D0 (Покой): nothing to draw.
    var isEmpty: Bool { left == .none && right == .none && !quiet }
}

struct Lanes: Codable, Hashable, Sendable {
    var all: Int
    var needs: Int
    var working: Int
    var done: Int
    static let zero = Lanes(all: 0, needs: 0, working: 0, done: 0)
    init(all: Int, needs: Int, working: Int, done: Int) { self.all = all; self.needs = needs; self.working = working; self.done = done }
    enum CodingKeys: String, CodingKey { case all, needs, working, done }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        all = c.integer(.all)
        needs = c.integer(.needs)
        working = c.integer(.working)
        done = c.integer(.done)
    }
}

struct Counts: Codable, Hashable, Sendable {
    var requests: Int
    var failed: Int
    var done: Int
    var working: Int
    var stalled: Int
    var idle: Int
    var lanes: Lanes

    static let zero = Counts(requests: 0, failed: 0, done: 0, working: 0, stalled: 0, idle: 0, lanes: .zero)

    init(requests: Int, failed: Int, done: Int, working: Int, stalled: Int, idle: Int, lanes: Lanes) {
        self.requests = requests; self.failed = failed; self.done = done; self.working = working
        self.stalled = stalled; self.idle = idle; self.lanes = lanes
    }

    enum CodingKeys: String, CodingKey { case requests, failed, done, working, stalled, idle, lanes }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        requests = c.integer(.requests)
        failed = c.integer(.failed)
        done = c.integer(.done)
        working = c.integer(.working)
        stalled = c.integer(.stalled)
        idle = c.integer(.idle)
        lanes = c.value(.lanes, or: .zero)
    }
}

/// Copy keys meter.window.<key>.
enum WindowKey: String, TolerantEnum {
    case week
    case fiveHours = "5h"
    case unknown
    static let fallback = WindowKey.unknown
}

struct Meter: Codable, Hashable, Sendable {
    var provider: String
    var providerName: String
    var window: String
    var windowKey: WindowKey?
    /// consumed, 0…100
    var usedPercent: Double
    var resetsAt: Instant?
    /// epoch ms
    var observedAt: Double?

    enum CodingKeys: String, CodingKey { case provider, providerName, window, windowKey, usedPercent, resetsAt, observedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = try c.id(.provider)
        providerName = c.value(.providerName, or: provider)
        window = c.value(.window, or: "")
        windowKey = c.optional(.windowKey)
        usedPercent = max(0, min(100, c.number(.usedPercent)))
        resetsAt = c.optional(.resetsAt)
        observedAt = c.optionalNumber(.observedAt)
    }
}

struct Hygiene: Codable, Hashable, Sendable {
    var live: Int
    var stale: Int
    var staleDays: Int
    static let zero = Hygiene(live: 0, stale: 0, staleDays: 14)
    init(live: Int, stale: Int, staleDays: Int) { self.live = live; self.stale = stale; self.staleDays = staleDays }
    enum CodingKeys: String, CodingKey { case live, stale, staleDays }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        live = c.integer(.live)
        stale = c.integer(.stale)
        staleDays = c.integer(.staleDays, or: 14)
    }
}

enum ShowWork: String, TolerantEnum {
    case always, hover
    static let fallback = ShowWork.always
}

enum Signals: String, TolerantEnum {
    case all, questions, off
    static let fallback = Signals.all
}

/// What the helper renders with (SPEC §9.1). Defaults equal the plugin defaults; the snapshot always carries them.
struct HelperSettings: Codable, Hashable, Sendable {
    var hotkey: String = "ctrl+option+k"
    var showWork: ShowWork = .always
    var signals: Signals = .all
    var sound: Bool = true
    var volume: Int = 25
    var debugLog: Bool = false
    var meters: Bool = true

    static let defaults = HelperSettings()

    init() {}

    enum CodingKeys: String, CodingKey { case hotkey, showWork, signals, sound, volume, debugLog, meters }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = HelperSettings.defaults
        hotkey = c.value(.hotkey, or: d.hotkey)
        showWork = c.value(.showWork, or: d.showWork)
        signals = c.value(.signals, or: d.signals)
        sound = c.value(.sound, or: d.sound)
        volume = max(0, min(100, c.integer(.volume, or: d.volume)))
        debugLog = c.value(.debugLog, or: d.debugLog)
        meters = c.value(.meters, or: d.meters)
    }
}

struct SessionState: Codable, Hashable, Sendable {
    var quietUntil: Instant?
    var presenting: Bool
    var pinned: Bool
    var lang: Lang
    var settings: HelperSettings

    static let initial = SessionState(quietUntil: nil, presenting: false, pinned: false, lang: .ru, settings: .defaults)

    init(quietUntil: Instant?, presenting: Bool, pinned: Bool, lang: Lang, settings: HelperSettings) {
        self.quietUntil = quietUntil; self.presenting = presenting; self.pinned = pinned; self.lang = lang
        self.settings = settings
    }

    enum CodingKeys: String, CodingKey { case quietUntil, presenting, pinned, lang, settings }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        quietUntil = c.optional(.quietUntil)
        presenting = c.value(.presenting, or: false)
        pinned = c.value(.pinned, or: false)
        lang = c.value(.lang, or: .ru)
        settings = c.value(.settings, or: .defaults)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeNullable(quietUntil, forKey: .quietUntil)
        try c.encode(presenting, forKey: .presenting)
        try c.encode(pinned, forKey: .pinned)
        try c.encode(lang, forKey: .lang)
        try c.encode(settings, forKey: .settings)
    }

    func isQuiet(at now: Date) -> Bool {
        guard let until = quietUntil?.date else { return false }
        return until > now
    }
}

// MARK: - Server → helper messages

struct Snapshot: Codable, Hashable, Sendable {
    var rev: Int
    var now: Instant
    var ears: Ears
    /// Every pending request, oldest first.
    var requests: [Request]
    /// Ranked families (≤ 60 live) then ≤ 10 recent idle roots.
    var families: [Family]
    var counts: Counts
    /// nil = meters unavailable / off
    var usage: [Meter]?
    var hygiene: Hygiene
    var state: SessionState

    static let empty = Snapshot(rev: 0, now: "", ears: .none, requests: [], families: [], counts: .zero, usage: nil,
                                hygiene: .zero, state: .initial)

    init(rev: Int, now: Instant, ears: Ears, requests: [Request], families: [Family], counts: Counts, usage: [Meter]?,
         hygiene: Hygiene, state: SessionState) {
        self.rev = rev; self.now = now; self.ears = ears; self.requests = requests; self.families = families
        self.counts = counts; self.usage = usage; self.hygiene = hygiene; self.state = state
    }

    enum CodingKeys: String, CodingKey { case type, rev, now, ears, requests, families, counts, usage, hygiene, state }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rev = c.integer(.rev)
        now = c.value(.now, or: "")
        ears = c.value(.ears, or: .none)
        requests = c.lossy(.requests)
        families = c.lossy(.families)
        counts = c.value(.counts, or: .zero)
        usage = c.lossyOptional(.usage)
        hygiene = c.value(.hygiene, or: .zero)
        state = c.value(.state, or: .initial)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("snapshot", forKey: .type)
        try c.encode(rev, forKey: .rev)
        try c.encode(now, forKey: .now)
        try c.encode(ears, forKey: .ears)
        try c.encode(requests, forKey: .requests)
        try c.encode(families, forKey: .families)
        try c.encode(counts, forKey: .counts)
        try c.encodeNullable(usage, forKey: .usage)
        try c.encode(hygiene, forKey: .hygiene)
        try c.encode(state, forKey: .state)
    }

    func family(_ id: String) -> Family? { families.first { $0.id == id } }
    func request(_ id: String) -> Request? { requests.first { $0.id == id } }
}

enum PatchOp: Codable, Hashable, Sendable {
    case family(Family)
    case familyRemove(id: String)
    case order(ids: [String])
    case requests([Request])
    case ears(Ears)
    case counts(Counts)
    case usage([Meter]?)
    case hygiene(Hygiene)
    case state(SessionState)
    /// An op this helper does not know: ignored.
    case unknown(op: String)

    enum CodingKeys: String, CodingKey { case op, family, id, ids, requests, ears, counts, usage, hygiene, state }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let op: String = c.value(.op, or: "")
        switch op {
        case "family": self = .family(try c.decode(Family.self, forKey: .family))
        case "familyRemove": self = .familyRemove(id: try c.id(.id))
        case "order": self = .order(ids: c.lossy(.ids))
        case "requests": self = .requests(c.lossy(.requests))
        case "ears": self = .ears(try c.decode(Ears.self, forKey: .ears))
        case "counts": self = .counts(try c.decode(Counts.self, forKey: .counts))
        case "usage": self = .usage(c.lossyOptional(.usage))
        case "hygiene": self = .hygiene(try c.decode(Hygiene.self, forKey: .hygiene))
        case "state": self = .state(try c.decode(SessionState.self, forKey: .state))
        default: self = .unknown(op: op)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .family(let f): try c.encode("family", forKey: .op); try c.encode(f, forKey: .family)
        case .familyRemove(let id): try c.encode("familyRemove", forKey: .op); try c.encode(id, forKey: .id)
        case .order(let ids): try c.encode("order", forKey: .op); try c.encode(ids, forKey: .ids)
        case .requests(let r): try c.encode("requests", forKey: .op); try c.encode(r, forKey: .requests)
        case .ears(let e): try c.encode("ears", forKey: .op); try c.encode(e, forKey: .ears)
        case .counts(let n): try c.encode("counts", forKey: .op); try c.encode(n, forKey: .counts)
        case .usage(let u): try c.encode("usage", forKey: .op); try c.encodeNullable(u, forKey: .usage)
        case .hygiene(let h): try c.encode("hygiene", forKey: .op); try c.encode(h, forKey: .hygiene)
        case .state(let s): try c.encode("state", forKey: .op); try c.encode(s, forKey: .state)
        case .unknown(let op): try c.encode(op, forKey: .op)
        }
    }
}

/// ≤ 4 Hz; rev = previous + 1, otherwise the helper sends `resync`.
struct Patch: Codable, Hashable, Sendable {
    var rev: Int
    var ops: [PatchOp]

    init(rev: Int, ops: [PatchOp]) { self.rev = rev; self.ops = ops }

    enum CodingKeys: String, CodingKey { case type, rev, ops }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rev = try c.decode(Int.self, forKey: .rev)
        ops = c.lossy(.ops)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("patch", forKey: .type)
        try c.encode(rev, forKey: .rev)
        try c.encode(ops, forKey: .ops)
    }
}

enum Cue: String, TolerantEnum {
    /// «Тук-тук»
    case knock
    /// «Сбой»
    case fail
    /// «Готово»
    case done
    case unknown
    static let fallback = Cue.unknown
}

struct ToastItem: Codable, Hashable, Sendable {
    var familyId: String
    var title: Title
    var result: FamilyResult
    enum CodingKeys: String, CodingKey { case familyId, title, result }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        familyId = try c.id(.familyId)
        title = c.value(.title, or: Title(text: ""))
        result = try c.decode(FamilyResult.self, forKey: .result)
    }
}

struct DigestCounts: Codable, Hashable, Sendable {
    var needs: Int
    var done: Int
    var failed: Int
    enum CodingKeys: String, CodingKey { case needs, done, failed }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        needs = c.integer(.needs)
        done = c.integer(.done)
        failed = c.integer(.failed)
    }
}

enum TransientKind: Hashable, Sendable {
    /// requests within 2 s share one alert (pager)
    case alert(requestIds: [String], nod: Bool, signal: Bool, cue: Cue?)
    case failure(familyId: String, signal: Bool, cue: Cue?)
    case toast(items: [ToastItem], cue: Cue?)
    case digest(awayMs: Int, counts: DigestCounts, cue: Cue?)
    case unknown(kind: String)

    var cue: Cue? {
        switch self {
        case .alert(_, _, _, let cue), .failure(_, _, let cue), .toast(_, let cue), .digest(_, _, let cue): return cue
        case .unknown: return nil
        }
    }
}

/// Server-owned one-shot moment (SPEC §4.17). The helper keeps the last 64 ids and ignores repeats.
struct Transient: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var at: Instant
    var kind: TransientKind

    init(id: String, at: Instant, kind: TransientKind) { self.id = id; self.at = at; self.kind = kind }

    enum CodingKeys: String, CodingKey { case type, id, at, kind, requestIds, nod, signal, cue, familyId, items, awayMs, counts }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.id(.id)
        at = c.value(.at, or: "")
        let cue: Cue? = c.optional(.cue)
        switch c.value(.kind, or: "") as String {
        case "alert":
            kind = .alert(requestIds: c.lossy(.requestIds), nod: c.value(.nod, or: false),
                          signal: c.value(.signal, or: true), cue: cue)
        case "failure":
            kind = .failure(familyId: try c.id(.familyId), signal: c.value(.signal, or: true), cue: cue)
        case "toast":
            kind = .toast(items: c.lossy(.items), cue: cue)
        case "digest":
            kind = .digest(awayMs: c.integer(.awayMs), counts: try c.decode(DigestCounts.self, forKey: .counts), cue: cue)
        case let other:
            kind = .unknown(kind: other)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("transient", forKey: .type)
        try c.encode(id, forKey: .id)
        try c.encode(at, forKey: .at)
        switch kind {
        case .alert(let ids, let nod, let signal, let cue):
            try c.encode("alert", forKey: .kind)
            try c.encode(ids, forKey: .requestIds)
            try c.encode(nod, forKey: .nod)
            try c.encode(signal, forKey: .signal)
            try c.encodeNullable(cue, forKey: .cue)
        case .failure(let familyId, let signal, let cue):
            try c.encode("failure", forKey: .kind)
            try c.encode(familyId, forKey: .familyId)
            try c.encode(signal, forKey: .signal)
            try c.encodeNullable(cue, forKey: .cue)
        case .toast(let items, let cue):
            try c.encode("toast", forKey: .kind)
            try c.encode(items, forKey: .items)
            try c.encodeNullable(cue, forKey: .cue)
        case .digest(let awayMs, let counts, let cue):
            try c.encode("digest", forKey: .kind)
            try c.encode(awayMs, forKey: .awayMs)
            try c.encode(counts, forKey: .counts)
            try c.encodeNullable(cue, forKey: .cue)
        case .unknown(let kind):
            try c.encode(kind, forKey: .kind)
        }
    }
}

struct ServerHello: Codable, Hashable, Sendable {
    var contract: String
    var plugin: String
    var rev: Int
}

enum ByeReason: String, TolerantEnum {
    case contract, disabled, shutdown
    case unknown
    static let fallback = ByeReason.unknown
}

enum ServerMessage: Hashable, Sendable {
    case hello(ServerHello)
    case snapshot(Snapshot)
    case patch(Patch)
    case transient(Transient)
    case bye(reason: ByeReason)
    case pong(at: Double)
    case handChanged(id: String)
    /// A type this helper does not know: ignored.
    case unknown(type: String)

    private enum TypeKey: String, CodingKey { case type, contract, plugin, rev, reason, at, id }

    static func decode(_ data: Data) throws -> ServerMessage {
        try JSONDecoder().decode(Wire.self, from: data).message
    }

    /// Decoding wrapper (enums with payloads decode through it).
    struct Wire: Codable {
        var message: ServerMessage

        init(_ message: ServerMessage) { self.message = message }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: TypeKey.self)
            let type: String = c.value(.type, or: "")
            switch type {
            case "hello":
                message = .hello(ServerHello(contract: c.value(.contract, or: ""), plugin: c.value(.plugin, or: ""),
                                             rev: c.integer(.rev)))
            case "snapshot": message = .snapshot(try Snapshot(from: decoder))
            case "patch": message = .patch(try Patch(from: decoder))
            case "transient": message = .transient(try Transient(from: decoder))
            case "bye": message = .bye(reason: c.value(.reason, or: .unknown))
            case "pong": message = .pong(at: c.number(.at))
            case "handChanged": message = .handChanged(id: try c.decode(String.self, forKey: .id))
            default: message = .unknown(type: type)
            }
        }

        func encode(to encoder: Encoder) throws {
            switch message {
            case .hello(let h):
                var c = encoder.container(keyedBy: TypeKey.self)
                try c.encode("hello", forKey: .type)
                try c.encode(h.contract, forKey: .contract)
                try c.encode(h.plugin, forKey: .plugin)
                try c.encode(h.rev, forKey: .rev)
            case .snapshot(let s): try s.encode(to: encoder)
            case .patch(let p): try p.encode(to: encoder)
            case .transient(let t): try t.encode(to: encoder)
            case .bye(let reason):
                var c = encoder.container(keyedBy: TypeKey.self)
                try c.encode("bye", forKey: .type)
                try c.encode(reason, forKey: .reason)
            case .handChanged(let id):
                var c = encoder.container(keyedBy: TypeKey.self)
                try c.encode("handChanged", forKey: .type)
                try c.encode(id, forKey: .id)
            case .pong(let at):
                var c = encoder.container(keyedBy: TypeKey.self)
                try c.encode("pong", forKey: .type)
                try c.encode(at, forKey: .at)
            case .unknown(let type):
                var c = encoder.container(keyedBy: TypeKey.self)
                try c.encode(type, forKey: .type)
            }
        }
    }
}

// MARK: - Helper → server messages (encoded exactly; the server is strict)

struct ScreenSize: Codable, Hashable, Sendable {
    var w: Double
    var h: Double
    var scale: Double
}

struct NotchSize: Codable, Hashable, Sendable {
    var w: Double
    var h: Double
}

enum GeometryMode: String, TolerantEnum {
    case notch, capsule
    static let fallback = GeometryMode.capsule
}

/// The notch geometry the helper measured (SPEC §3.1), for status / doctor.
struct Geometry: Codable, Hashable, Sendable {
    var mode: GeometryMode
    var screen: ScreenSize
    var notch: NotchSize?
    var menuBar: Double
    var gap: Double?
    var ear: Double

    init(mode: GeometryMode, screen: ScreenSize, notch: NotchSize?, menuBar: Double, gap: Double?, ear: Double) {
        self.mode = mode; self.screen = screen; self.notch = notch; self.menuBar = menuBar; self.gap = gap; self.ear = ear
    }

    enum CodingKeys: String, CodingKey { case mode, screen, notch, menuBar, gap, ear }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mode, forKey: .mode)
        try c.encode(screen, forKey: .screen)
        try c.encodeNullable(notch, forKey: .notch)
        try c.encode(menuBar, forKey: .menuBar)
        try c.encodeNullable(gap, forKey: .gap)
        try c.encode(ear, forKey: .ear)
    }
}

struct HotkeyReport: Codable, Hashable, Sendable {
    var chord: String
    var ok: Bool
    /// "taken" (eventHotKeyExistsErr), "invalid", "reserved", …
    var error: String?

    init(chord: String, ok: Bool, error: String?) { self.chord = chord; self.ok = ok; self.error = error }

    enum CodingKeys: String, CodingKey { case chord, ok, error }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(chord, forKey: .chord)
        try c.encode(ok, forKey: .ok)
        try c.encodeNullable(error, forKey: .error)
    }
}

enum ViewportSurface: String, TolerantEnum {
    case none, peek, panel, card
    static let fallback = ViewportSurface.none
}

/// What is on screen; debounced 200 ms by ViewportReporter (SPEC §10.5).
struct Viewport: Codable, Hashable, Sendable {
    var surface: ViewportSurface
    var familyIds: [String]
    var expanded: String?
    var cardRequestId: String?
    var resultFamilyId: String?

    static let none = Viewport(surface: .none, familyIds: [], expanded: nil, cardRequestId: nil, resultFamilyId: nil)

    init(surface: ViewportSurface, familyIds: [String], expanded: String?, cardRequestId: String?, resultFamilyId: String?) {
        self.surface = surface; self.familyIds = familyIds; self.expanded = expanded
        self.cardRequestId = cardRequestId; self.resultFamilyId = resultFamilyId
    }

    enum CodingKeys: String, CodingKey { case type, surface, familyIds, expanded, cardRequestId, resultFamilyId }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        surface = c.value(.surface, or: .none)
        familyIds = c.lossy(.familyIds)
        expanded = c.optional(.expanded)
        cardRequestId = c.optional(.cardRequestId)
        resultFamilyId = c.optional(.resultFamilyId)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("viewport", forKey: .type)
        try c.encode(surface, forKey: .surface)
        try c.encode(familyIds, forKey: .familyIds)
        try c.encodeNullable(expanded, forKey: .expanded)
        try c.encodeNullable(cardRequestId, forKey: .cardRequestId)
        try c.encodeNullable(resultFamilyId, forKey: .resultFamilyId)
    }
}

struct Presence: Codable, Hashable, Sendable {
    var away: Bool
    var bbFrontmost: Bool
    /// nil = not detected (P0)
    var fullscreen: Bool?
    var reduceMotion: Bool
    var hotkey: HotkeyReport?

    init(away: Bool, bbFrontmost: Bool, fullscreen: Bool?, reduceMotion: Bool, hotkey: HotkeyReport? = nil) {
        self.away = away; self.bbFrontmost = bbFrontmost; self.fullscreen = fullscreen
        self.reduceMotion = reduceMotion; self.hotkey = hotkey
    }

    enum CodingKeys: String, CodingKey { case type, away, bbFrontmost, fullscreen, reduceMotion, hotkey }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        away = c.value(.away, or: false)
        bbFrontmost = c.value(.bbFrontmost, or: false)
        fullscreen = c.optional(.fullscreen)
        reduceMotion = c.value(.reduceMotion, or: false)
        hotkey = c.optional(.hotkey)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode("presence", forKey: .type)
        try c.encode(away, forKey: .away)
        try c.encode(bbFrontmost, forKey: .bbFrontmost)
        try c.encodeNullable(fullscreen, forKey: .fullscreen)
        try c.encode(reduceMotion, forKey: .reduceMotion)
        try c.encodeIfPresent(hotkey, forKey: .hotkey)
    }
}

enum LogLevel: String, TolerantEnum {
    case debug, info, warn, error
    static let fallback = LogLevel.info
}

enum ClientMessage: Hashable, Sendable, Encodable {
    case hello(contract: String, helper: String, geometry: Geometry?, hotkey: HotkeyReport?)
    case viewport(Viewport)
    case presence(Presence)
    case resync(rev: Int)
    case log(lvl: LogLevel, area: String, msg: String)
    case ping(at: Int)

    private enum CodingKeys: String, CodingKey { case type, contract, helper, geometry, hotkey, rev, lvl, area, msg, at }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .viewport(let v): try v.encode(to: encoder)
        case .presence(let p): try p.encode(to: encoder)
        case .hello(let contract, let helper, let geometry, let hotkey):
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode("hello", forKey: .type)
            try c.encode(contract, forKey: .contract)
            try c.encode(helper, forKey: .helper)
            try c.encodeNullable(geometry, forKey: .geometry)
            try c.encodeNullable(hotkey, forKey: .hotkey)
        case .resync(let rev):
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode("resync", forKey: .type)
            try c.encode(rev, forKey: .rev)
        case .log(let lvl, let area, let msg):
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode("log", forKey: .type)
            try c.encode(lvl, forKey: .lvl)
            try c.encode(String(area.prefix(40)), forKey: .area)
            try c.encode(String(msg.prefix(2_000)), forKey: .msg)
        case .ping(let at):
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode("ping", forKey: .type)
            try c.encode(at, forKey: .at)
        }
    }

    /// Decoding for fixtures / tests (the server never sends these).
    static func decode(_ data: Data) throws -> ClientMessage? {
        try JSONDecoder().decode(ClientWire.self, from: data).message
    }

    private struct ClientWire: Decodable {
        var message: ClientMessage?
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            switch c.value(.type, or: "") as String {
            case "hello":
                message = .hello(contract: c.value(.contract, or: ""), helper: c.value(.helper, or: ""),
                                 geometry: c.optional(.geometry), hotkey: c.optional(.hotkey))
            case "viewport": message = .viewport(try Viewport(from: decoder))
            case "presence": message = .presence(try Presence(from: decoder))
            case "resync": message = .resync(rev: c.integer(.rev))
            case "log": message = .log(lvl: c.value(.lvl, or: .info), area: c.value(.area, or: ""), msg: c.value(.msg, or: ""))
            case "ping": message = .ping(at: c.integer(.at))
            default: message = nil
            }
        }
    }

    func jsonData() throws -> Data { try JSONEncoder.contract.encode(self) }
}

// MARK: - Intents (POST /v1/intent)

struct AnswerValue: Codable, Hashable, Sendable {
    var selected: [String]
    var freeText: String?

    init(selected: [String], freeText: String? = nil) { self.selected = selected; self.freeText = freeText }

    enum CodingKeys: String, CodingKey { case selected, freeText }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        selected = c.lossy(.selected)
        freeText = c.optional(.freeText)
    }
}

enum QuietUntil: String, TolerantEnum {
    case oneHour = "1h"
    case morning
    case off
    static let fallback = QuietUntil.off
}

/// Everything the helper asks the plugin to do (SPEC §5.4). Built by views, sent through IntentBus.
enum Intent: Hashable, Sendable, Codable {
    case open(threadId: String)
    case decide(requestId: String, decision: Decision)
    case denyWithReason(requestId: String, text: String)
    case answer(requestId: String, answers: [String: AnswerValue])
    case revisePlan(requestId: String, text: String)
    case reply(threadId: String, text: String, steer: Bool)
    case stop(threadId: String, family: Bool)
    case retry(threadId: String, at: Instant?)
    case markRead(threadIds: [String])
    case archive(rootId: String)
    case undo(token: String)
    case quiet(until: QuietUntil)
    case presenting(on: Bool)
    case pin(on: Bool)
    /// P1
    case search(query: String)
    /// P1 (key is always "hotkey")
    case setSetting(key: String, value: String)
    /// A type this helper does not know (fixtures from a newer server); never sent.
    case unknown(type: String)

    enum CodingKeys: String, CodingKey {
        case type, threadId, requestId, decision, text, answers, steer, family, at, threadIds, rootId, token, until, on
        case query, key, value
    }

    var type: String {
        switch self {
        case .open: return "open"
        case .decide: return "decide"
        case .denyWithReason: return "denyWithReason"
        case .answer: return "answer"
        case .revisePlan: return "revisePlan"
        case .reply: return "reply"
        case .stop: return "stop"
        case .retry: return "retry"
        case .markRead: return "markRead"
        case .archive: return "archive"
        case .undo: return "undo"
        case .quiet: return "quiet"
        case .presenting: return "presenting"
        case .pin: return "pin"
        case .search: return "search"
        case .setSetting: return "setSetting"
        case .unknown(let type): return type
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let type: String = c.value(.type, or: "")
        switch type {
        case "open": self = .open(threadId: try c.id(.threadId))
        case "decide": self = .decide(requestId: try c.id(.requestId), decision: c.value(.decision, or: .unknown))
        case "denyWithReason": self = .denyWithReason(requestId: try c.id(.requestId), text: c.value(.text, or: ""))
        case "answer":
            let answers = ((try? c.decodeIfPresent(LossyDictionary<AnswerValue>.self, forKey: .answers)) ?? nil)?.values ?? [:]
            self = .answer(requestId: try c.id(.requestId), answers: answers)
        case "revisePlan": self = .revisePlan(requestId: try c.id(.requestId), text: c.value(.text, or: ""))
        case "reply": self = .reply(threadId: try c.id(.threadId), text: c.value(.text, or: ""), steer: c.value(.steer, or: false))
        case "stop": self = .stop(threadId: try c.id(.threadId), family: c.value(.family, or: false))
        case "retry": self = .retry(threadId: try c.id(.threadId), at: c.optional(.at))
        case "markRead": self = .markRead(threadIds: c.lossy(.threadIds))
        case "archive": self = .archive(rootId: try c.id(.rootId))
        case "undo": self = .undo(token: try c.id(.token))
        case "quiet": self = .quiet(until: c.value(.until, or: .off))
        case "presenting": self = .presenting(on: c.value(.on, or: false))
        case "pin": self = .pin(on: c.value(.on, or: false))
        case "search": self = .search(query: c.value(.query, or: ""))
        case "setSetting": self = .setSetting(key: c.value(.key, or: ""), value: c.value(.value, or: ""))
        default: self = .unknown(type: type)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(type, forKey: .type)
        switch self {
        case .open(let threadId): try c.encode(threadId, forKey: .threadId)
        case .decide(let requestId, let decision):
            try c.encode(requestId, forKey: .requestId)
            try c.encode(decision, forKey: .decision)
        case .denyWithReason(let requestId, let text), .revisePlan(let requestId, let text):
            try c.encode(requestId, forKey: .requestId)
            try c.encode(text, forKey: .text)
        case .answer(let requestId, let answers):
            try c.encode(requestId, forKey: .requestId)
            try c.encode(answers, forKey: .answers)
        case .reply(let threadId, let text, let steer):
            try c.encode(threadId, forKey: .threadId)
            try c.encode(text, forKey: .text)
            try c.encode(steer, forKey: .steer)
        case .stop(let threadId, let family):
            try c.encode(threadId, forKey: .threadId)
            try c.encode(family, forKey: .family)
        case .retry(let threadId, let at):
            try c.encode(threadId, forKey: .threadId)
            try c.encodeNullable(at, forKey: .at)
        case .markRead(let ids): try c.encode(ids, forKey: .threadIds)
        case .archive(let rootId): try c.encode(rootId, forKey: .rootId)
        case .undo(let token): try c.encode(token, forKey: .token)
        case .quiet(let until): try c.encode(until, forKey: .until)
        case .presenting(let on), .pin(let on): try c.encode(on, forKey: .on)
        case .search(let query): try c.encode(query, forKey: .query)
        case .setSetting(let key, let value):
            try c.encode(key, forKey: .key)
            try c.encode(value, forKey: .value)
        case .unknown: break
        }
    }

    func jsonData() throws -> Data { try JSONEncoder.contract.encode(self) }

    /// Request the intent acts on, if any.
    var requestId: String? {
        switch self {
        case .decide(let id, _), .denyWithReason(let id, _), .answer(let id, _), .revisePlan(let id, _): return id
        default: return nil
        }
    }
}

/// Copy keys (SPEC §8) the plugin may name as the confirmation flash.
enum FlashKey: String, TolerantEnum {
    case allowed = "ok.allowed"
    case session = "ok.session"
    case denied = "ok.denied"
    case deniedReason = "ok.deniedReason"
    case deniedReasonFailed = "ok.deniedReasonFailed"
    case answered = "ok.answered"
    case planApproved = "ok.planApproved"
    case planRevised = "ok.planRevised"
    case keepPlanning = "ok.keepPlanning"
    case sent = "ok.sent"
    case queued = "ok.queued"
    case steered = "ok.steered"
    case stopped = "ok.stopped"
    case retrying = "ok.retrying"
    case retryAt = "ok.retryAt"
    case read = "ok.read"
    case archived = "ok.archived"
    case restored = "ok.restored"
    case cancelled = "ok.cancelled"
    case quietUntil = "quiet.until"
    case quietOff = "quiet.off"
    case presentOn = "present.on"
    case presentOff = "present.off"
    case pin = "menu.pin"
    /// A key this helper does not know: show nothing rather than a raw key.
    case unknown
    static let fallback = FlashKey.unknown
}

enum IntentErrorCode: String, TolerantEnum {
    case alreadyResolved = "already_resolved"
    case expired
    case notFound = "not_found"
    case offline
    case invalid
    case sdkError = "sdk_error"
    case unsupported
    case unknown
    static let fallback = IntentErrorCode.unknown
}

enum Delivery: String, TolerantEnum {
    case sent, queued
    case unknown
    static let fallback = Delivery.unknown
}

struct IntentSuccess: Codable, Hashable, Sendable {
    /// nil = no band flash (e.g. open)
    var flash: FlashKey?
    var args: [String: String]?
    var undoToken: String?
    var delivery: Delivery?
    var affected: Int?
    var delivered: Int?

    init(flash: FlashKey?, args: [String: String]? = nil, undoToken: String? = nil, delivery: Delivery? = nil,
         affected: Int? = nil, delivered: Int? = nil) {
        self.flash = flash; self.args = args; self.undoToken = undoToken; self.delivery = delivery
        self.affected = affected; self.delivered = delivered
    }
}

enum IntentResult: Codable, Hashable, Sendable {
    case ok(IntentSuccess)
    case failed(code: IntentErrorCode, message: String?)

    enum CodingKeys: String, CodingKey { case ok, flash, args, undoToken, delivery, affected, delivered, code, message }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if c.value(.ok, or: false) {
            self = .ok(IntentSuccess(
                flash: c.optional(.flash),
                args: ((try? c.decodeIfPresent(LossyDictionary<String>.self, forKey: .args)) ?? nil)?.values,
                undoToken: c.optional(.undoToken),
                delivery: c.optional(.delivery),
                affected: c.optionalInteger(.affected),
                delivered: c.optionalInteger(.delivered)))
        } else {
            self = .failed(code: c.value(.code, or: .unknown), message: c.optional(.message))
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .ok(let s):
            try c.encode(true, forKey: .ok)
            try c.encodeNullable(s.flash, forKey: .flash)
            try c.encodeIfPresent(s.args, forKey: .args)
            try c.encodeIfPresent(s.undoToken, forKey: .undoToken)
            try c.encodeIfPresent(s.delivery, forKey: .delivery)
            try c.encodeIfPresent(s.affected, forKey: .affected)
            try c.encodeIfPresent(s.delivered, forKey: .delivered)
        case .failed(let code, let message):
            try c.encode(false, forKey: .ok)
            try c.encode(code, forKey: .code)
            try c.encodeIfPresent(message, forKey: .message)
        }
    }

    var isOK: Bool { if case .ok = self { return true } else { return false } }

    /// Transport failure (no answer from the plugin).
    static let offline = IntentResult.failed(code: .offline, message: nil)
}

// MARK: - Handshake and health

/// stdin line 1 (SPEC §10.6).
struct Handshake: Codable, Hashable, Sendable {
    var baseUrl: String
    var token: String
    var pluginId: String
    var contract: String
    var lang: Lang
    var logLevel: LogLevel

    enum CodingKeys: String, CodingKey { case baseUrl, token, pluginId, contract, lang, logLevel }

    init(baseUrl: String, token: String, pluginId: String, contract: String, lang: Lang, logLevel: LogLevel) {
        self.baseUrl = baseUrl; self.token = token; self.pluginId = pluginId; self.contract = contract
        self.lang = lang; self.logLevel = logLevel
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        baseUrl = try c.decode(String.self, forKey: .baseUrl)
        token = try c.decode(String.self, forKey: .token)
        pluginId = c.value(.pluginId, or: "")
        contract = c.value(.contract, or: "")
        lang = c.value(.lang, or: .ru)
        logLevel = c.value(.logLevel, or: .info)
    }
}

struct HealthHelper: Codable, Hashable, Sendable {
    var pid: Int?
    var uptimeMs: Int?
    var contract: String?
    enum CodingKeys: String, CodingKey { case pid, uptimeMs, contract }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pid = c.optionalInteger(.pid)
        uptimeMs = c.optionalInteger(.uptimeMs)
        contract = c.optional(.contract)
    }
}

struct Health: Codable, Hashable, Sendable {
    var ok: Bool
    var rev: Int
    var helper: HealthHelper
}

// MARK: - Coding support

extension JSONEncoder {
    /// Encoder for the wire: stable key order (for logs and tests), no slash escaping.
    static var contract: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

/// A decoder with no data: lets a tolerant `init(from:)` build its all-defaults value.
struct EmptyDecoder: Decoder {
    var codingPath: [CodingKey] = []
    var userInfo: [CodingUserInfoKey: Any] = [:]
    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        KeyedDecodingContainer(EmptyKeyed<Key>())
    }
    func unkeyedContainer() throws -> UnkeyedDecodingContainer {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "empty"))
    }
    func singleValueContainer() throws -> SingleValueDecodingContainer {
        throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "empty"))
    }

    private struct EmptyKeyed<K: CodingKey>: KeyedDecodingContainerProtocol {
        var codingPath: [CodingKey] = []
        var allKeys: [K] = []
        func contains(_ key: K) -> Bool { false }
        func decodeNil(forKey key: K) throws -> Bool { true }
        func decode<T: Decodable>(_ type: T.Type, forKey key: K) throws -> T {
            throw DecodingError.keyNotFound(key, .init(codingPath: [], debugDescription: "empty"))
        }
        func nestedContainer<N: CodingKey>(keyedBy type: N.Type, forKey key: K) throws -> KeyedDecodingContainer<N> {
            KeyedDecodingContainer(EmptyKeyed<N>())
        }
        func nestedUnkeyedContainer(forKey key: K) throws -> UnkeyedDecodingContainer {
            throw DecodingError.keyNotFound(key, .init(codingPath: [], debugDescription: "empty"))
        }
        func superDecoder() throws -> Decoder { EmptyDecoder() }
        func superDecoder(forKey key: K) throws -> Decoder { EmptyDecoder() }
    }
}
