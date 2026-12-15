import Foundation
import Observation

@MainActor @Observable
final class HandRouting {
    private(set) var projects: [HandProject] = []
    private(set) var threads: [HandThread] = []
    private(set) var catalog: HandReply?
    private(set) var projectId = ""
    private(set) var threadId: String?
    private(set) var modelKey = ""
    private(set) var effort = ""
    private var speedId = HandSpeed.standardID
    private(set) var loading = false
    private(set) var manual = false
    private(set) var failed = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let call: HandCall

    init(call: @escaping HandCall) { self.call = call }

    var models: [HandModel] { catalog?.models ?? [] }
    var model: HandModel? { models.first { $0.key == modelKey } }
    /// Show a selector only when BB offers a way back to standard speed.
    var speeds: [HandSpeed] {
        guard let tiers = model?.serviceTiers, tiers.count > 1,
              let standard = tiers.first(where: { $0.id == HandSpeed.standardID }) else { return [] }
        return [standard] + tiers.filter { $0.id != standard.id }
    }
    var speed: HandSpeed? { speeds.first { $0.id == speedId } }
    var project: HandProject? { projects.first { $0.id == projectId } }
    var thread: HandThread? { threads.first { $0.id == threadId } }
    var ready: Bool {
        guard !loading, !failed, let model, project != nil, threadId == nil || thread != nil else { return false }
        return model.efforts.isEmpty ? effort.isEmpty : model.efforts.contains(effort)
    }

    func suggest(override: Bool = false) {
        guard override || !manual, let catalog,
              let choice = HandSuggestions.choose(catalog) else { return }
        select(choice, manual: false)
    }

    func chooseModel(_ key: String) {
        guard let chosen = models.first(where: { $0.key == key }) else { return }
        select(chosen, manual: true)
    }

    private func select(_ model: HandModel, manual: Bool) {
        self.manual = manual
        modelKey = model.key
        effort = model.defaultEffort
        speedId = HandSpeed.standardID
    }

    func chooseEffort(_ value: String) {
        guard model?.efforts.contains(value) == true else { return }
        manual = true
        effort = value
    }

    func chooseSpeed(_ id: String) {
        guard speeds.contains(where: { $0.id == id }) else { return }
        manual = true
        speedId = id
    }

    func chooseProject(_ id: String) {
        guard projects.contains(where: { $0.id == id }) else { return }
        projectId = id
        threads = []
        chooseThread(nil)
    }

    func chooseThread(_ id: String?) {
        threadId = id
        reload()
    }

    /// Clear every dependent choice before awaiting the next catalog. A superseded call cannot restore stale options.
    func reload() {
        task?.cancel()
        catalog = nil
        manual = false
        modelKey = ""
        effort = ""
        loading = true
        failed = false
        task = Task { [weak self] in
            guard let self else { return }
            do {
                if projects.isEmpty || projectId.isEmpty {
                    let reply = try await call(HandRequest(op: .projects))
                    try Task.checkCancellation()
                    guard reply.ok, let list = reply.projects, !list.isEmpty else { throw URLError(.badServerResponse) }
                    projects = list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                    projectId = HandSuggestions.project(projects, for: "")?.id ?? ""
                }
                if !projectId.isEmpty {
                    let reply = try await call(HandRequest(op: .catalog, projectId: projectId, threadId: threadId))
                    try Task.checkCancellation()
                    guard reply.ok else { throw URLError(.badServerResponse) }
                    if let list = reply.threads { threads = list }
                    catalog = reply
                    suggest()
                    failed = model == nil
                }
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
            loading = false
        }
    }

    func clear() {
        task?.cancel()
        task = nil
        projects = []
        threads = []
        catalog = nil
        loading = false
    }
}
