import Foundation
import Observation

// Every action leaves the helper as a typed contract `Intent` through this bus (SPEC §5.4, §5.5, §10.7).
// Owned by WP-4 (native-client+models). Views and the presenter never talk to BridgeClient directly.
//   - safety first (`IntentSafety`, pure): a stale connection refuses with «Нет связи с bb — действие не выполнено»;
//     a request that left the snapshot is «Запрос уже решён в bb»; an expired one «Запрос истёк»; only offered
//     decisions go out; a dangerous Allow needs the confirmed 600 ms hold; answers are checked against the question
//     ids, option values, single / multi choice, required flags and the free-text permission («Нужен ответ»);
//   - `reply` is HELD 2 s and `answer` 1.5 s with «Отправляется… ⌘Z — отменить»; ⌘Z cancels (never posted); closing
//     the panel does not cancel the send; the safety check runs again when the hold ends;
//   - everything else is sent at once; a second press on the same request / thread while one is in flight (or just
//     succeeded) is swallowed, so key repeat never double-resolves;
//   - stop needs ⌘. twice within 2 s («Остановить? Нажмите ⌘. ещё раз»);
//   - ⌘Z: the held intent first, else the last undo token (mark read / archive) within 8 s → intent `undo`;
//   - the result becomes the band flash (ok.* 1.2 s; err.* 4 s, also kept as `lastFailure` for the card's coral
//     line). The real state then arrives through the stream, which stays the source of truth.

/// SPEC §10.14 seam: anything that can send an intent (the bus, or a fake in previews / tests).
@MainActor
protocol IntentSending: AnyObject {
    func send(_ intent: Intent, hold: Duration?) async -> IntentResult
}

/// The wire under the bus (BridgeClient's POST /v1/intent; a dry-run sink in --render and tests).
@MainActor
protocol IntentTransport: AnyObject {
    func post(_ intent: Intent) async -> IntentResult
}

/// An intent waiting out its unsend window.
struct HeldIntent: Hashable, Sendable, Identifiable {
    let id: UUID
    var intent: Intent
    var until: Date
}

/// What a ⌘. press did.
enum StopOutcome: Hashable, Sendable {
    /// First press: «Остановить? Нажмите ⌘. ещё раз» (2 s).
    case armed
    /// Second press within 2 s: the stop intent went out.
    case sent(IntentResult)
}

/// Pure client-side safety rules (SPEC §5.4 guards, §5.5, §6.7). The plugin re-checks everything against the stored
/// interaction; this layer only refuses early, with the right copy, and never sends what cannot succeed.
enum IntentSafety {
    enum Verdict: Hashable, Sendable {
        case allow
        case refuse(code: IntentErrorCode, flash: String, args: [String: String])

        var allows: Bool { self == .allow }
    }

    static func check(_ intent: Intent, snapshot: Snapshot?, canAct: Bool, holdConfirmed: Bool = false,
                      now: Date = Date()) -> Verdict {
        guard canAct else { return .refuse(code: .offline, flash: "err.offline", args: [:]) }
        guard let snapshot else {
            if intent.requestId != nil { return .refuse(code: .offline, flash: "err.offline", args: [:]) }
            switch intent {
            case .reply(_, let text, _):
                let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                return empty ? .refuse(code: .invalid, flash: "card.required", args: [:]) : .allow
            case .unknown(let type):
                return .refuse(code: .invalid, flash: "err.generic", args: ["reason": type])
            default:
                return .allow
            }
        }
        func invalid(_ why: String) -> Verdict { .refuse(code: .invalid, flash: "err.generic", args: ["reason": why]) }
        /// The live request, or the refusal when it is gone (resolved in bb) or expired.
        func request(_ id: String) -> (Request?, Verdict) {
            guard let r = snapshot.request(id) else {
                return (nil, .refuse(code: .alreadyResolved, flash: "err.resolved", args: [:]))
            }
            if let expires = r.expiresAt?.date, expires <= now {
                return (nil, .refuse(code: .expired, flash: "err.expired", args: [:]))
            }
            return (r, .allow)
        }
        let blank: (String) -> Bool = { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        switch intent {
        case .decide(let id, let decision):
            let (found, verdict) = request(id)
            guard let r = found else { return verdict }
            guard decision != .unknown else { return invalid("decision") }
            switch r.kind {
            case .approval:
                guard let approval = r.approval, approval.offered.contains(decision) else {
                    return invalid("decision not offered")
                }
                if decision != .deny && approval.isDangerous && !holdConfirmed {
                    return .refuse(code: .invalid, flash: "card.hold", args: [:])
                }
                return .allow
            case .plan:
                return decision == .allowOnce || decision == .deny ? .allow : invalid("plan decision")
            case .question, .form, .unknown:
                return invalid("not a decision")
            }
        case .denyWithReason(let id, let text):
            let (found, verdict) = request(id)
            guard let r = found else { return verdict }
            guard r.kind == .approval, r.approval?.offered.contains(.deny) == true else { return invalid("deny not offered") }
            return blank(text) ? .refuse(code: .invalid, flash: "card.required", args: [:]) : .allow
        case .revisePlan(let id, let text):
            let (found, verdict) = request(id)
            guard let r = found else { return verdict }
            guard r.kind == .plan else { return invalid("not a plan") }
            return blank(text) ? .refuse(code: .invalid, flash: "card.required", args: [:]) : .allow
        case .answer(let id, let answers):
            let (found, verdict) = request(id)
            guard let r = found else { return verdict }
            guard r.kind == .question, let questions = r.question?.questions, !questions.isEmpty else {
                return invalid("not a question")
            }
            return checkAnswers(answers, questions)
        case .reply(_, let text, _):
            return blank(text) ? .refuse(code: .invalid, flash: "card.required", args: [:]) : .allow
        case .markRead(let ids):
            return ids.isEmpty ? invalid("nothing to mark") : .allow
        case .unknown(let type):
            return invalid(type)
        case .open, .stop, .retry, .archive, .undo, .quiet, .presenting, .pin, .search, .setSetting:
            return .allow
        }
    }

    /// Answers vs the stored questions: known ids only, values among the options, one value for single choice,
    /// free text only where allowed, every required question answered, and at least one answer at all.
    static func checkAnswers(_ answers: [String: AnswerValue], _ questions: [Question]) -> Verdict {
        let byId = Dictionary(questions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let required = Verdict.refuse(code: .invalid, flash: "card.required", args: [:])
        func invalid(_ why: String) -> Verdict { .refuse(code: .invalid, flash: "err.generic", args: ["reason": why]) }
        for (qid, value) in answers {
            guard let q = byId[qid] else { return invalid("unknown question") }
            let values = Set(q.options.map(\.value))
            if !value.selected.allSatisfy(values.contains) { return invalid("unknown option") }
            if !q.multiSelect && value.selected.count > 1 { return invalid("single choice") }
            let free = value.freeText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !free.isEmpty && !q.allowFreeText { return invalid("free text not allowed") }
        }
        func answered(_ q: Question) -> Bool {
            guard let a = answers[q.id] else { return false }
            return !a.selected.isEmpty || !(a.freeText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        }
        if questions.contains(where: { $0.required && !answered($0) }) { return required }
        return questions.contains(where: answered) ? .allow : required
    }

    /// The duplicate-press key of an intent (nil = never de-duplicated).
    static func guardKey(_ intent: Intent) -> String? {
        if let id = intent.requestId { return "request:\(id)" }
        switch intent {
        case .stop(let id, _): return "stop:\(id)"
        case .retry(let id, _): return "retry:\(id)"
        case .archive(let id): return "archive:\(id)"
        case .markRead(let ids): return "read:" + ids.sorted().joined(separator: ",")
        case .undo(let token): return "undo:\(token)"
        default: return nil
        }
    }
}

@MainActor
@Observable
final class IntentBus: IntentSending {
    /// Unsend windows (SPEC §5.5).
    static let replyHold: Duration = .milliseconds(Int(Tokens.Timing.replyUnsend * 1000))
    static let answerHold: Duration = .milliseconds(Int(Tokens.Timing.answerUnsend * 1000))

    /// The newest intent in its unsend window, if any (views show «Отправляется… ⌘Z»).
    var held: HeldIntent? { heldQueue.last }
    /// Every intent in its unsend window, oldest first.
    private(set) var heldQueue: [HeldIntent] = []
    /// The last undo token the plugin returned (⌘Z within 8 s).
    private(set) var lastUndo: (token: String, until: Date)?
    /// The first ⌘. press, waiting for the second.
    private(set) var stopArm: (threadId: String, family: Bool, until: Date)?
    /// The last refused or failed action (cards show the coral line «Не получилось: …» under their buttons).
    private(set) var lastFailure: (intent: Intent, result: IntentResult)?
    /// Guard keys of intents held or in flight.
    private(set) var inFlight: Set<String> = []

    /// Hold lengths (the selftest shortens them).
    /// The live app also gates replies on presence and an uninterrupted live snapshot.
    @ObservationIgnored var allowReply: () -> Bool = { true }
    @ObservationIgnored var replyHold: Duration = IntentBus.replyHold
    @ObservationIgnored var answerHold: Duration = IntentBus.answerHold
    @ObservationIgnored var stopWindow: TimeInterval = Tokens.Timing.stopConfirm
    @ObservationIgnored var undoWindow: TimeInterval = Tokens.Timing.undoWindow
    /// After a request intent succeeded, further presses for it are swallowed this long (until the stream drops it).
    @ObservationIgnored var settledWindow: TimeInterval = 10
    @ObservationIgnored var now: () -> Date = Date.init

    @ObservationIgnored private let store: Store
    @ObservationIgnored private let transport: IntentTransport
    var isDryRun: Bool { transport is DryRunTransport }
    @ObservationIgnored private var cancelled: Set<UUID> = []
    @ObservationIgnored private var holdTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var settled: [String: Date] = [:]
    @ObservationIgnored private var sendingFlash: UUID?

    init(store: Store, transport: IntentTransport) {
        self.store = store
        self.transport = transport
    }

    /// The hold an intent gets by default: reply 2 s, answer 1.5 s, everything else none (SPEC §10.7).
    func defaultHold(_ intent: Intent) -> Duration? {
        switch intent {
        case .reply: return replyHold
        case .answer: return answerHold
        default: return nil
        }
    }

    /// Request ids an action is pending on (held, in flight, or just succeeded): views may dim or hide them.
    var pendingRequestIds: Set<String> {
        var ids = Set(heldQueue.compactMap(\.intent.requestId))
        for key in inFlight where key.hasPrefix("request:") { ids.insert(String(key.dropFirst("request:".count))) }
        let t = now()
        for (id, at) in settled where t.timeIntervalSince(at) < settledWindow { ids.insert(id) }
        return ids
    }

    // MARK: Sending

    /// Sends with the default hold (reply 2 s, answer 1.5 s).
    @discardableResult
    func submit(_ intent: Intent, holdConfirmed: Bool = false) async -> IntentResult {
        await send(intent, hold: defaultHold(intent), holdConfirmed: holdConfirmed)
    }

    /// SPEC §10.14 seam: sends with an explicit hold (nil = at once).
    func send(_ intent: Intent, hold: Duration? = nil) async -> IntentResult {
        await send(intent, hold: hold, holdConfirmed: false)
    }

    /// `holdConfirmed`: a dangerous Allow came from the completed 600 ms hold (key or mouse).
    @discardableResult
    func send(_ intent: Intent, hold: Duration?, holdConfirmed: Bool) async -> IntentResult {
        if case .stop(let threadId, let family) = intent {
            switch await stop(threadId: threadId, family: family) {
            case .armed: return .failed(code: .invalid, message: nil)
            case .sent(let result): return result
            }
        }
        return await dispatch(intent, hold: hold, holdConfirmed: holdConfirmed)
    }

    private func dispatch(_ intent: Intent, hold: Duration?, holdConfirmed: Bool) async -> IntentResult {
        if let refusal = refuse(intent, holdConfirmed: holdConfirmed) { return refusal }
        let key = IntentSafety.guardKey(intent)
        if let key {
            if inFlight.contains(key) { return .failed(code: .invalid, message: "duplicate") }
            if let id = intent.requestId, let at = settled[id], now().timeIntervalSince(at) < settledWindow,
               store.request(id) != nil {
                return .failed(code: .invalid, message: "duplicate")
            }
            inFlight.insert(key)
        }
        defer { if let key { inFlight.remove(key) } }

        if let hold, hold > .zero {
            let entry = HeldIntent(id: UUID(), intent: intent, until: now().addingTimeInterval(hold.seconds))
            heldQueue.append(entry)
            store.showFlash("ok.sending", duration: .infinity)
            sendingFlash = store.flash?.id
            let wait = Task<Void, Never> { _ = try? await Task.sleep(for: hold) }
            holdTasks[entry.id] = wait
            await wait.value
            holdTasks[entry.id] = nil
            heldQueue.removeAll { $0.id == entry.id }
            if cancelled.remove(entry.id) != nil {
                store.showFlash(FlashKey.cancelled.rawValue)
                return .ok(IntentSuccess(flash: .cancelled))
            }
            // The world may have moved during the hold (answered in bb, connection lost).
            if let refusal = refuse(intent, holdConfirmed: holdConfirmed) { return refusal }
        }
        let result = await transport.post(intent)
        if result.isOK, let id = intent.requestId { settled[id] = now() }
        settled = settled.filter { now().timeIntervalSince($0.value) < settledWindow }
        present(result, for: intent)
        return result
    }

    private func refuse(_ intent: Intent, holdConfirmed: Bool) -> IntentResult? {
        var canAct = store.canAct
        if case .reply = intent { canAct = canAct && !store.presenting && allowReply() }
        let verdict = IntentSafety.check(intent, snapshot: store.hasSnapshot ? store.snap : nil, canAct: canAct,
                                         holdConfirmed: holdConfirmed, now: now())
        guard case .refuse(let code, let flash, let args) = verdict else { return nil }
        let result = IntentResult.failed(code: code, message: args["reason"])
        lastFailure = (intent, result)
        store.showFlash(flash, args: args, isError: true)
        Log.info("intents", "\(intent.type) refused locally: \(code.rawValue)")
        return result
    }

    // MARK: Typed helpers (views and the presenter)

    /// Allow / allow for session / deny. A dangerous Allow needs `holdConfirmed` (the 600 ms hold).
    @discardableResult
    func decide(_ requestId: String, _ decision: Decision, holdConfirmed: Bool = false) async -> IntentResult {
        await send(.decide(requestId: requestId, decision: decision), hold: nil, holdConfirmed: holdConfirmed)
    }

    /// Answers a question, held 1.5 s (one press or «Ответить на всё»).
    @discardableResult
    func answer(_ requestId: String, _ answers: [String: AnswerValue]) async -> IntentResult {
        await submit(.answer(requestId: requestId, answers: answers))
    }

    /// One-press answer of a single-choice question (a digit or a chip).
    @discardableResult
    func pick(_ request: Request, option index: Int) async -> IntentResult {
        guard let q = request.question?.questions.first, q.options.indices.contains(index) else {
            return .failed(code: .invalid, message: "option")
        }
        return await answer(request.id, [q.id: AnswerValue(selected: [q.options[index].value])])
    }

    /// Reply (`steer`: ⌘↩), held 2 s.
    @discardableResult
    func reply(threadId: String, text: String, steer: Bool = false) async -> IntentResult {
        await submit(.reply(threadId: threadId, text: text, steer: steer))
    }

    /// ⌘.: the first press arms for 2 s, the second sends `stop` (a family stops its running members).
    func stop(threadId: String, family: Bool, running: Int = 1) async -> StopOutcome {
        let t = now()
        if let arm = stopArm, arm.threadId == threadId, arm.family == family, arm.until > t {
            stopArm = nil
            return .sent(await dispatch(.stop(threadId: threadId, family: family), hold: nil, holdConfirmed: false))
        }
        guard store.canAct else {
            store.showFlash("err.offline", isError: true)
            return .sent(.failed(code: .offline, message: nil))
        }
        stopArm = (threadId, family, t.addingTimeInterval(stopWindow))
        if family && running > 1 {
            store.showFlash("confirm.stopFamily", args: ["n": String(running)], duration: stopWindow)
        } else {
            store.showFlash("confirm.stop", duration: stopWindow)
        }
        return .armed
    }

    // MARK: Undo (⌘Z)

    /// ⌘Z: cancels the newest held intent, else sends `undo` for the last token within 8 s. False when nothing
    /// could be undone.
    @discardableResult
    func undo() async -> Bool {
        if undoHeld() { return true }
        guard let entry = lastUndo else { return false }
        guard entry.until > now() else {
            lastUndo = nil
            return false
        }
        let result = await send(.undo(token: entry.token), hold: nil)
        if result.isOK, lastUndo?.token == entry.token { lastUndo = nil }
        return result.isOK
    }

    /// ⌘Z while an intent is held: it is never sent. Returns false when nothing was held.
    @discardableResult
    func undoHeld() -> Bool {
        guard let entry = heldQueue.last else { return false }
        cancel(entry)
        return true
    }

    /// Losing the screen or the live connection cancels a pending reply even on a quick reconnect.
    func cancelHeldReplies() {
        for entry in heldQueue {
            if case .reply = entry.intent { cancel(entry) }
        }
    }

    private func cancel(_ entry: HeldIntent) {
        cancelled.insert(entry.id)
        heldQueue.removeAll { $0.id == entry.id }
        holdTasks[entry.id]?.cancel()
    }

    // MARK: Results

    /// Turns a result into the band flash (SPEC §5.4 «Feedback»).
    func present(_ result: IntentResult, for intent: Intent? = nil) {
        switch result {
        case .ok(let success):
            if let token = success.undoToken {
                lastUndo = (token, now().addingTimeInterval(undoWindow))
            }
            if let intent, lastFailure?.intent == intent { lastFailure = nil }
            guard let flash = success.flash, flash != .unknown else {
                if let sendingFlash { store.clearFlash(sendingFlash) }
                sendingFlash = nil
                return
            }
            sendingFlash = nil
            store.showFlash(flash.rawValue, args: success.args ?? [:], undoToken: success.undoToken)
        case .failed(let code, let message):
            sendingFlash = nil
            if let intent { lastFailure = (intent, result) }
            let reason = Log.redact(message ?? code.rawValue)
            switch code {
            case .alreadyResolved: store.showFlash("err.resolved", isError: true)
            case .expired: store.showFlash("err.expired", isError: true)
            case .offline: store.showFlash("err.offline", isError: true)
            case .notFound where intent?.requestId != nil: store.showFlash("err.resolved", isError: true)
            default: store.showFlash("err.generic", args: ["reason": reason], isError: true)
            }
        }
    }
}

extension Duration {
    var seconds: TimeInterval {
        let (s, attoseconds) = components
        return TimeInterval(s) + TimeInterval(attoseconds) / 1e18
    }
}

/// Records intents and answers a fixed result: `--render`, previews and tests.
@MainActor
final class DryRunTransport: IntentTransport {
    private(set) var sent: [Intent] = []
    var result: IntentResult = .ok(IntentSuccess(flash: nil))
    /// Per-intent answers (by `Intent.type`), overriding `result`.
    var results: [String: IntentResult] = [:]

    func post(_ intent: Intent) async -> IntentResult {
        sent.append(intent)
        return results[intent.type] ?? result
    }
}
