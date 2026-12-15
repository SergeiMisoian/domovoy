import Foundation

extension FamilyState {
    /// The compact surfaces show a steady label. The full panel keeps operation details.
    var compactWorkKey: String? {
        switch self {
        case .running: return "now.think"
        case .queued: return "strip.queued"
        default: return nil
        }
    }
}

extension Family {
    func conversationState(_ threadId: String) -> FamilyState {
        if threadId == id { return rootState ?? state }
        return members.first { $0.id == threadId }?.state ?? .unknown
    }

    /// A quick completion followed by a queued task can arrive in one update, still running.
    func conversationRunStart(_ threadId: String) -> Instant? {
        guard conversationState(threadId) == .running else { return nil }
        if threadId == id { return rootSince ?? since }
        return members.first { $0.id == threadId }?.since
    }
}

struct ConversationCursor: Codable, Hashable, Sendable {
    let anchorId: String
    let anchorSeq: Int
}

struct ConversationRequest: Codable, Hashable, Sendable {
    let threadId: String
    var cursor: ConversationCursor?
}

struct ConversationMessage: Codable, Hashable, Sendable, Identifiable {
    enum Role: String, Codable, Sendable { case user, assistant }
    let id: String
    let role: Role
    let text: String
    let createdAt: Instant
    let files: Int
    let truncated: Bool
}

extension ConversationMessage {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        role = try c.decode(Role.self, forKey: .role)
        text = c.value(.text, or: "")
        createdAt = c.value(.createdAt, or: "")
        files = c.value(.files, or: 0)
        truncated = c.value(.truncated, or: false)
    }
}

struct ConversationPage: Codable, Hashable, Sendable {
    let ok: Bool
    let threadId: String
    let messages: [ConversationMessage]
    var older: ConversationCursor?
}

extension ConversationPage {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.value(.ok, or: false)
        threadId = try c.decode(String.self, forKey: .threadId)
        messages = c.lossy(.messages)
        older = c.optional(.older)
    }
}

/// State belongs to a single visible card. Earlier pages may overlap or contain only tool work.
struct ConversationHistory {
    private(set) var messages: [ConversationMessage] = []
    private(set) var older: ConversationCursor?
    private(set) var loaded = false

    mutating func accept(_ page: ConversationPage, for request: ConversationRequest) -> Bool {
        guard page.ok, page.threadId == request.threadId else { return false }
        var seen = Set<String>()
        let items = page.messages.filter { seen.insert($0.id).inserted }
        if let cursor = request.cursor {
            guard cursor == older else { return false }
            let known = Set(messages.map(\.id))
            messages = items.filter { !known.contains($0.id) } + messages
            older = page.older == cursor ? nil : page.older
        } else if let first = items.first, let index = messages.firstIndex(where: { $0.id == first.id }) {
            // A final answer can arrive after its prompt while the card stays open.
            messages = Array(messages.prefix(index)) + items
            if index == 0 { older = page.older }
        } else {
            messages = items
            older = page.older
        }
        loaded = true
        return true
    }
}
