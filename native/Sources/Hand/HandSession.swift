import AppKit
import Observation

/// Preserve how the pending crop was chosen across the Screen Recording prompt and a possible retry.
struct HandRegion {
    let area: CGRect
    let automatic: HandHit?
}

/// The editable draft and its BB receipt live only in the helper. No images in snapshots, logs or preferences.
@MainActor @Observable
final class HandSession {
    enum Phase { case ready, reading, sending, tracking, result, inserting, unknown }

    let window: HandWindow
    let point: CGPoint
    let screen: ScreenInfo
    let access: HandAccess
    let strings: Strings
    let blocked: Bool
    let route: HandRouting
    private(set) var editable: Bool
    private(set) var phase: Phase = .ready
    private(set) var frames: [HandFrame] = []
    private(set) var receipt: String?
    private(set) var threadId: String?
    private(set) var status: HandStatus = .working
    private(set) var label = ""
    private(set) var recognized = ""
    var editing: UUID?
    var context: String
    var instruction = ""
    var answer = ""
    var notice: String?
    var trusted = AXIsProcessTrusted()
    var region: HandRegion?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var recognition: Task<Void, Never>?
    @ObservationIgnored private let call: HandCall
    @ObservationIgnored var allowed: () -> Bool = { true }
    @ObservationIgnored var close: () -> Void = {}
    @ObservationIgnored var selectArea: () -> Void = {}
    @ObservationIgnored var open: (String) -> Void = { _ in }
    @ObservationIgnored var accepted: () -> Void = {}
    @ObservationIgnored var finished: () -> Void = {}

    init(window: HandWindow, point: CGPoint, screen: ScreenInfo, access: HandAccess, hit: HandHit, lang: Lang,
         call: @escaping HandCall = { _ in throw URLError(.notConnectedToInternet) }) {
        self.window = window
        self.point = point
        self.screen = screen
        self.access = access
        self.strings = Strings(lang: lang)
        self.call = call
        self.route = HandRouting(call: call)
        self.blocked = hit.blocked
        self.context = ""
        self.editable = hit.editable && !hit.blocked
    }

    func t(_ key: String) -> String { strings.t("hand." + key) }
    var busy: Bool { phase == .reading || phase == .sending || phase == .inserting }
    var tooLong: Bool {
        instruction.utf16.count > HandRequest.instructionLimit || context.utf16.count > HandRequest.contextLimit
    }
    var canStart: Bool {
        !blocked && phase == .ready && editing == nil && region == nil && !tooLong && route.ready &&
            !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    var canAdd: Bool { !blocked && phase == .ready && editing == nil && frames.count < HandRequest.maxImages }
    private var source: String {
        ([instruction, context, recognized, window.app] + frames.map(\.app)).joined(separator: "\n")
    }
    var suggestedThread: HandThread? {
        guard route.threadId == nil else { return nil }
        return HandSuggestions.thread(route.threads, for: source)
    }
    var suggestedProject: HandProject? {
        guard let hint = HandSuggestions.project(route.projects, for: source),
              hint.id != route.projectId, source.lowercased().contains(hint.name.lowercased()) else { return nil }
        return hint
    }

    func requestAccess() {
        guard allowed(), !blocked else { return }
        trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        notice = t("repeat")
    }

    func read(_ area: CGRect, target: HandWindow? = nil, display: ScreenInfo? = nil) {
        guard allowed(), canAdd else { return }
        let source = target ?? window, display = display ?? screen
        let automatic = target == nil ? region?.automatic : nil
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            notice = t("accessNeeded")
            return
        }
        let center = CGPoint(x: area.midX, y: area.midY)
        guard HandWindow.clear(area, on: source), display.frame.contains(area) else {
            notice = t("moved")
            return
        }
        phase = .reading
        notice = nil
        work = Task {
            do {
                if let automatic {
                    let hit = await access.inspect(point, window: source)
                    try Task.checkCancellation()
                    guard !hit.blocked, hit.bounds == automatic.bounds else {
                        phase = .ready
                        notice = t(hit.blocked ? "protected" : "moved")
                        return
                    }
                }
                let checks = [center, CGPoint(x: area.minX, y: area.minY), CGPoint(x: area.minX, y: area.maxY - 1),
                              CGPoint(x: area.maxX - 1, y: area.minY), CGPoint(x: area.maxX - 1, y: area.maxY - 1)]
                for point in checks {
                    let hit = await access.inspect(point, window: source)
                    try Task.checkCancellation()
                    guard !hit.blocked else { phase = .ready; notice = t("protected"); return }
                }
                guard allowed() else { throw HandOCR.Failure.unavailable }
                let image = try await HandOCR.capture(area: area, from: source, screen: display)
                try Task.checkCancellation()
                guard allowed(), HandWindow.clear(area, on: source) else { throw HandOCR.Failure.moved }
                phase = .ready
                region = nil
                append(HandFrame(image, app: source.app, manual: automatic == nil))
            } catch {
                guard !Task.isCancelled else { return }
                notice = t("captureFailed")
                phase = .ready
            }
        }
    }

    func append(_ frame: HandFrame) {
        guard canAdd else { return }
        if frames.isEmpty { context = "" }
        if frame.manual || !frames.isEmpty { editable = false }
        frames.append(frame)
        changedImages()
    }

    func remove(_ id: UUID) {
        guard phase == .ready else { return }
        frames.removeAll { $0.id == id }
        editing = nil
        changedImages()
    }

    func save(_ marks: [HandMark]) {
        guard phase == .ready, let index = frames.firstIndex(where: { $0.id == editing }) else { return }
        do {
            frames[index] = try frames[index].applying(marks)
            editing = nil
            changedImages()
        } catch { notice = t("captureFailed") }
    }

    private func changedImages() {
        notice = nil
        recognition?.cancel()
        recognized = ""
        guard let latest = frames.last, latest.manual else { return }
        let image = latest.image
        // Only a local project hint. Never attach OCR alongside a masked image.
        recognition = Task { [weak self] in
            let text = await Task.detached(priority: .utility) { try? HandOCR.recognize(image) }.value
            guard !Task.isCancelled else { return }
            self?.recognized = text ?? ""
        }
    }

    func start() {
        guard allowed(), canStart, let model = route.model, let project = route.project else { return }
        let id = UUID().uuidString
        var request = HandRequest(op: .start, id: id, projectId: project.id, threadId: route.threadId,
                                  providerId: model.providerId, model: model.id, effort: route.effort,
                                  instruction: instruction, context: frames.isEmpty ? context : "")
        label = project.name + " · " + model.name
        phase = .sending
        notice = nil
        work = Task {
            do {
                let images = try await Task.detached(priority: .userInitiated) { [frames] in
                    var remaining = HandRequest.maxImageBytes
                    return try frames.map { frame in
                        let data = try frame.png()
                        remaining -= data.count
                        guard remaining >= 0 else { throw HandOCR.Failure.tooMuch }
                        return data.base64EncodedString()
                    }
                }.value
                request.images = images
            } catch {
                guard !Task.isCancelled else { return }
                phase = .ready
                notice = t("tooLarge")
                return
            }
            guard allowed(), !Task.isCancelled else { return }
            let reply = try? await call(request)
            guard !Task.isCancelled else { return }
            guard let reply, reply.ok, let thread = reply.threadId else {
                if reply == nil || reply?.code == "unknown" {
                    phase = .unknown
                    notice = t("uncertain")
                } else {
                    phase = .ready
                    notice = t("failed")
                    if ["destination", "model"].contains(reply?.code) { route.reload() }
                }
                return
            }
            receipt = id
            threadId = thread
            status = reply.state ?? .working
            phase = .tracking
            clearDraft()
            accepted()
            refreshResult()
        }
    }

    /// A receipt can race the first settle event. Check once on acceptance and debounce BB lifecycle changes.
    /// An active task has no timer in the helper and no recurring detail reads on the server.
    func refreshResult() {
        if phase == .result && status == .open { phase = .tracking }
        guard phase == .tracking, let id = receipt else { return }
        work?.cancel()
        work = Task { [weak self] in
            guard let self else { return }
            for attempt in 0..<3 {
                do { try await Task.sleep(for: .milliseconds(attempt == 0 ? 350 : 1400)) } catch { return }
                let reply = try? await call(HandRequest(op: .result, id: id))
                guard !Task.isCancelled, phase == .tracking else { return }
                guard let reply, reply.ok, reply.threadId == threadId, let next = reply.state else { continue }
                if next == .open && attempt < 2 { continue }
                status = next
                if [.queued, .working, .waiting].contains(next) { return }
                answer = reply.text ?? ""
                phase = .result
                finished()
                return
            }
            status = .open
            phase = .result
            finished()
        }
    }

    func copy() {
        guard allowed(), phase == .result, !answer.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.setString(answer, forType: .string) { notice = t("copied") }
    }

    func insert() {
        guard allowed(), editable, phase == .result, !answer.isEmpty else { return }
        phase = .inserting
        work = Task {
            if allowed(), !Task.isCancelled, HandWindow.live(at: point) == window,
               NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid,
               await access.insert(answer, at: point, window: window) {
                phase = .result
                editable = false
                close()
            } else if !Task.isCancelled {
                editable = false
                phase = .result
                notice = t("copyInstead")
            }
        }
    }

    private func clearDraft() {
        recognition?.cancel()
        recognition = nil
        route.clear()
        context = ""
        instruction = ""
        frames = []
        editing = nil
        recognized = ""
        region = nil
    }

    func cancel() {
        work?.cancel()
        work = nil
        allowed = { false }
        clearDraft()
        answer = ""
    }
}
