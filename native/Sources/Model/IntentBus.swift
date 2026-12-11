import Foundation
import Observation

// SEAM: owned by WP-4 (native-client+models) — implement here.
// Every action leaves the helper as a typed contract `Intent` through this bus (SPEC §5.4, §10.7):
//   - `reply` and one-press `answer` are HELD (2 s / 1.5 s) with «Отправляется… ⌘Z — отменить»; ⌘Z cancels;
//   - everything else is sent at once;
//   - the result becomes the band flash (ok.* / err.*); the real state arrives through the stream.
// Views never talk to BridgeClient directly. WP-0 ships a minimal working bus (hold + undo of the held intent +
// flash); TODO(WP-4): undo tokens (⌘Z → intent undo within 8 s), offline press feedback, double-send guard.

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

@MainActor
@Observable
final class IntentBus: IntentSending {
    /// Unsend windows (SPEC §5.5).
    static let replyHold: Duration = .milliseconds(Int(Tokens.Timing.replyUnsend * 1000))
    static let answerHold: Duration = .milliseconds(Int(Tokens.Timing.answerUnsend * 1000))

    /// The intent in its unsend window, if any (views show «Отправляется… ⌘Z»).
    private(set) var held: HeldIntent?
    /// The last undo token the plugin returned (⌘Z within 8 s).
    private(set) var lastUndo: (token: String, until: Date)?

    @ObservationIgnored private let store: Store
    @ObservationIgnored private let transport: IntentTransport
    @ObservationIgnored private var cancelled: Set<UUID> = []

    init(store: Store, transport: IntentTransport) {
        self.store = store
        self.transport = transport
    }

    func send(_ intent: Intent, hold: Duration? = nil) async -> IntentResult {
        if let hold {
            let entry = HeldIntent(id: UUID(), intent: intent, until: Date().addingTimeInterval(hold.seconds))
            held = entry
            store.showFlash("ok.sending")
            try? await Task.sleep(for: hold)
            if held?.id == entry.id { held = nil }
            if cancelled.remove(entry.id) != nil {
                store.showFlash(FlashKey.cancelled.rawValue)
                return .ok(IntentSuccess(flash: .cancelled))
            }
        }
        let result = await transport.post(intent)
        present(result)
        return result
    }

    /// ⌘Z while an intent is held: it is never sent. Returns false when nothing was held.
    @discardableResult
    func undoHeld() -> Bool {
        guard let held else { return false }
        cancelled.insert(held.id)
        self.held = nil
        return true
    }

    /// Turns a result into the band flash (SPEC §5.4 «Feedback»).
    func present(_ result: IntentResult) {
        switch result {
        case .ok(let success):
            if let token = success.undoToken {
                lastUndo = (token, Date().addingTimeInterval(Tokens.Timing.undoWindow))
            }
            guard let flash = success.flash, flash != .unknown else { return }
            store.showFlash(flash.rawValue, args: success.args ?? [:], undoToken: success.undoToken)
        case .failed(let code, let message):
            switch code {
            case .alreadyResolved: store.showFlash("err.resolved", isError: true)
            case .expired: store.showFlash("err.expired", isError: true)
            case .offline: store.showFlash("err.offline", isError: true)
            default: store.showFlash("err.generic", args: ["reason": message ?? code.rawValue], isError: true)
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

    func post(_ intent: Intent) async -> IntentResult {
        sent.append(intent)
        return result
    }
}
