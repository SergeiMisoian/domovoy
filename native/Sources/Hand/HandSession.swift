import AppKit
import Observation

/// Transient, in-memory state for exactly one target. Nothing is saved in the bb snapshot or replayed.
@MainActor @Observable
final class HandSession {
    enum Phase { case ready, reading, drafting, result, inserting }
    typealias Generator = @MainActor (HandPrompt) async throws -> String
    let window: HandWindow
    let point: CGPoint
    let screen: ScreenInfo
    let access: HandAccess
    let strings: Strings
    let blocked: Bool
    private(set) var editable: Bool
    private(set) var phase: Phase = .ready
    var context: String
    var instruction = ""
    var answer = ""
    var notice: String?
    var trusted = AXIsProcessTrusted()
    var region: CGRect?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let generator: Generator
    @ObservationIgnored var allowed: () -> Bool = { true }
    @ObservationIgnored var close: () -> Void = {}
    @ObservationIgnored var selectArea: () -> Void = {}

    init(window: HandWindow, point: CGPoint, screen: ScreenInfo, access: HandAccess, hit: HandHit, lang: Lang,
         generator: @escaping Generator = { try await HandClaude.draft($0) }) {
        self.window = window
        self.point = point
        self.screen = screen
        self.access = access
        self.strings = Strings(lang: lang)
        self.generator = generator
        self.blocked = hit.blocked
        self.context = hit.blocked ? "" : hit.text
        self.editable = hit.editable && !hit.blocked
    }

    func t(_ key: String) -> String { strings.t("hand." + key) }
    var busy: Bool { phase == .reading || phase == .drafting || phase == .inserting }
    private var prompt: HandPrompt? { HandPrompt(instruction: instruction, context: context) }
    var canGenerate: Bool { !blocked && phase == .ready && prompt != nil }
    var tooLong: Bool {
        if instruction.count > HandPrompt.instructionLimit || context.count > HandPrompt.contextLimit { return true }
        return !instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && prompt == nil
    }

    func requestAccess() {
        guard allowed(), !blocked else { return }
        // The SDK imports kAXTrustedCheckOptionPrompt as a mutable global under Swift 6.
        trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        notice = t("repeat")
    }

    func read(_ area: CGRect) {
        guard allowed(), !blocked, phase == .ready else { return }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            notice = t("accessNeeded")
            return
        }
        let center = CGPoint(x: area.midX, y: area.midY)
        guard HandWindow.live(at: center) == window else {
            notice = t("moved")
            return
        }
        phase = .reading
        notice = nil
        work = Task {
            do {
                let hit = await access.inspect(center, window: window, read: false)
                try Task.checkCancellation()
                guard allowed(), !hit.blocked else { throw HandOCR.Failure.unavailable }
                let text = try await HandOCR.read(area: area, from: window, screen: screen)
                try Task.checkCancellation()
                guard allowed(), HandWindow.live(at: center) == window else { throw HandOCR.Failure.moved }
                context = text
                region = nil
                editable = false
                notice = t("checkText")
            } catch {
                guard !Task.isCancelled else { return }
                notice = t("noText")
            }
            phase = .ready
        }
    }

    func generate() {
        guard allowed(), !blocked, phase == .ready, let prompt else { return }
        phase = .drafting
        notice = nil
        work = Task {
            do {
                try Task.checkCancellation()
                guard allowed() else { cancel(); return }
                let text = try await generator(prompt)
                guard !Task.isCancelled, allowed() else { return }
                answer = text
                phase = .result
            } catch {
                guard !Task.isCancelled else { return }
                phase = .ready
                switch error {
                case HandClaude.Failure.missing, HandClaude.Failure.account:
                    notice = t("account")
                case HandClaude.Failure.timedOut:
                    notice = t("timeout")
                default:
                    notice = t("failed")
                }
            }
        }
    }

    func back() {
        guard phase == .result else { return }
        phase = .ready
        notice = nil
    }

    func copy() {
        guard allowed(), phase == .result, !answer.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if pasteboard.setString(answer, forType: .string) {
            notice = t("copied")
        }
    }

    func insert() {
        guard allowed(), editable, phase == .result, !answer.isEmpty else { return }
        phase = .inserting
        work = Task {
            if allowed(), !Task.isCancelled, HandWindow.live(at: point) == window,
               NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid,
               await access.insert(answer, at: point, window: window) {
                close()
            } else if !Task.isCancelled {
                editable = false
                phase = .result
                notice = t("copyInstead")
            }
        }
    }

    func stop() {
        work?.cancel()
        work = nil
        phase = phase == .inserting ? .result : .ready
    }

    func cancel() {
        stop()
        allowed = { false }
        context = ""
        instruction = ""
        answer = ""
    }
}
