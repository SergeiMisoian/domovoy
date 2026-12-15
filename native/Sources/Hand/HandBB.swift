import Foundation

enum HandOperation: String, TolerantEnum {
    case projects, catalog, start, result, unknown
    static let fallback = Self.unknown
}
enum HandStatus: String, TolerantEnum {
    case queued, working, waiting, ready, failed, cancelled, open
    static let fallback = Self.open

    var style: Tokens.StateStyle {
        switch self {
        case .queued: Tokens.State.queued
        case .working: Tokens.State.working
        case .waiting: Tokens.State.question
        case .ready: Tokens.State.done
        case .failed: Tokens.State.failed
        case .open, .cancelled: Tokens.State.idle
        }
    }
}

struct HandRequest: Codable, Sendable {
    static let contextLimit = 32_000
    static let instructionLimit = 8_000
    static let maxImages = 6
    static let maxImageBytes = 17 * 1024 * 1024
    let op: HandOperation
    var id: String?
    var projectId: String?
    var threadId: String?
    var providerId: String?
    var model: String?
    var effort: String?
    var serviceTier: String?
    var instruction: String?
    var context: String?
    var images: [String]?
}

struct HandProject: Codable, Identifiable, Sendable {
    let id: String
    let name: String
}

struct HandThread: Codable, Identifiable, Sendable {
    let id: String
    let title: String
    let providerId: String
    let busy: Bool
}

struct HandSpeed: Codable, Identifiable, Sendable {
    static let standardID = "default"
    let id: String
    let label: String
    let description: String?
}

struct HandModel: Codable, Sendable {
    let providerId: String
    let provider: String
    let id: String
    let name: String
    let efforts: [String]
    let defaultEffort: String
    let isDefault: Bool
    var serviceTiers: [HandSpeed]?

    var key: String { providerId + "/" + id }
}

extension HandModel {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        providerId = try c.decode(String.self, forKey: .providerId)
        provider = try c.decode(String.self, forKey: .provider)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        efforts = try c.decode(LossyArray<String>.self, forKey: .efforts).elements
        defaultEffort = try c.decode(String.self, forKey: .defaultEffort)
        isDefault = try c.decode(Bool.self, forKey: .isDefault)
        serviceTiers = c.lossyOptional(.serviceTiers)
    }
}

struct HandReply: Codable, Sendable {
    let ok: Bool
    var code: String?
    var projects: [HandProject]?
    var threads: [HandThread]?
    var models: [HandModel]?
    var preferredModel: String?
    var preferredProvider: String?
    var preferredEffort: String?
    var threadId: String?
    var state: HandStatus?
    var text: String?
}

extension HandReply {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decode(Bool.self, forKey: .ok)
        code = c.optional(.code)
        projects = c.lossyOptional(.projects)
        threads = c.lossyOptional(.threads)
        models = c.lossyOptional(.models)
        preferredModel = c.optional(.preferredModel)
        preferredProvider = c.optional(.preferredProvider)
        preferredEffort = c.optional(.preferredEffort)
        threadId = c.optional(.threadId)
        state = c.optional(.state)
        text = c.optional(.text)
    }
}

typealias HandCall = @MainActor (HandRequest) async throws -> HandReply

/// Local hints never publish the draft, AX value or recognized words to a model-selection service.
enum HandSuggestions {
    static func thread(_ threads: [HandThread], for input: String) -> HandThread? {
        let source = input.lowercased()
        guard !source.isEmpty else { return nil }
        let matches = threads.filter { $0.title.count >= 5 && source.contains($0.title.lowercased()) }
        return matches.count == 1 ? matches[0] : nil
    }

    static func project(_ projects: [HandProject], for input: String) -> HandProject? {
        let source = input.lowercased()
        let matches = projects.filter {
            $0.name.count >= 4 && source.contains($0.name.lowercased())
        }
        if matches.count == 1 { return matches[0] }
        return projects.first { $0.name.lowercased() == "входящие" }
            ?? projects.first { $0.name.lowercased() == "inbox" }
            ?? projects.first { $0.id == "proj_personal" }
    }

    /// Server orders compatible choices Sol → Astra → Opus. Only offer models BB actually returned.
    static func choose(_ catalog: HandReply) -> HandModel? {
        catalog.models?.first(where: \.isDefault) ?? catalog.models?.first
    }
}
