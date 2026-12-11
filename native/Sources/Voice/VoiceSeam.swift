import Foundation

// Voice extension point (SPEC §10.16) — protocols and pure policy only; NOTHING here is implemented or used in
// P0 / P1. Owned by WP-4 (native-client+models).
// - Voice attaches to the presenter's overlay channel (`Presenter.overlay`: listening / thinking / speaking); the HUD
//   slot is the left ear (3-bar level meter + the mark's *listening* frame) plus the neck (partial transcript or
//   caption), and counts as unsolicited (the neck rule applies).
// - Capture goes through the single AudioService engine's input node — which P0 never touches — with cues ducked
//   while listening. No NSMicrophoneUsageDescription in P0; a stable signing identity comes first.
// - The plugin side (P2) is `POST /v1/voice/utterance` → `bb.sdk.system.transcribeVoice` → a deterministic grammar
//   («ответь да», «вариант два», «открой …», «что ждёт», «прочитано», «тишина на час») → the same `Intent` union,
//   plus a short spoken reply.

/// Microphone capture (P2): levels for the 3-bar meter and audio for the plugin.
@MainActor
protocol VoiceInput: AnyObject {
    var isCapturing: Bool { get }
    /// 0…1 level for the HUD meter (a static dot under Reduce Motion).
    var level: Float { get }
    func start() throws
    /// Stops capture and returns the recorded audio (for POST /v1/voice/utterance).
    func stop() -> Data?
}

/// On-device wake phrase («Домовой», stricter «Слушай, Домовой»), opt-in, after measuring false accepts.
@MainActor
protocol WakeWordDetector: AnyObject {
    var phrases: [String] { get }
    var onWake: (() -> Void)? { get set }
    func start() throws
    func stop()
}

/// Push-to-talk on the Carbon hotkey's kEventHotKeyReleased (comes before the wake word).
@MainActor
protocol PushToTalk: AnyObject {
    var onPress: (() -> Void)? { get set }
    var onRelease: (() -> Void)? { get set }
}

/// Short spoken replies (AVSpeechSynthesizer, ru-RU voice).
@MainActor
protocol SpeechOutput: AnyObject {
    var isSpeaking: Bool { get }
    func say(_ text: String, lang: Lang)
    func stopSpeaking()
}

/// What the plugin answers to an utterance (P2): an intent to run (through IntentBus, with the same safety rules)
/// and / or a short text to say.
struct VoiceReply: Hashable, Sendable {
    var intent: Intent?
    var say: String?
    /// The parsed command needs the user's explicit confirmation phrase and the visual card first.
    var needsConfirmation: Bool
}

/// Reserved route `POST /v1/voice/utterance` (P2): audio or a transcript in, a reply out.
@MainActor
protocol VoiceUtteranceSending: AnyObject {
    func send(audio: Data?, transcript: String?, lang: Lang) async -> VoiceReply?
}

/// Policy the voice layer must enforce (SPEC §10.16).
enum VoicePolicy {
    /// Wake phrases, strict variant last; «домовой чат» must be measured for false accepts before shipping.
    static let wakePhrases = ["Домовой", "Слушай, Домовой"]
    /// The microphone pauses on battery below this level.
    static let minimumBatteryPercent = 20.0

    /// Approvals by voice need a confirmation phrase plus the card; dangerous approvals and external sends are never
    /// approved by voice. Questions and plans may be answered; forms need bb.
    static func mayApproveByVoice(_ request: Request) -> Bool {
        guard let approval = request.approval else { return request.kind == .question || request.kind == .plan }
        return approval.danger == nil
    }

    /// Whether a voice-parsed intent may run, and whether it first needs the confirmation phrase with the card shown.
    static func gate(_ intent: Intent, request: Request?) -> (allowed: Bool, needsConfirmation: Bool) {
        switch intent {
        case .decide(_, let decision):
            guard let request else { return (false, false) }
            if decision == .deny { return (true, true) }
            return (mayApproveByVoice(request), true)
        case .denyWithReason, .revisePlan:
            return (true, true)
        case .answer:
            guard let request else { return (false, false) }
            return (mayApproveByVoice(request), false)
        case .stop, .archive:
            return (true, true)
        case .open, .markRead, .quiet, .presenting, .pin, .search, .reply, .retry, .undo:
            return (true, false)
        case .setSetting, .unknown:
            return (false, false)
        }
    }

    /// The always-on microphone is opt-in; it pauses on lock and on battery below 20 %. Push-to-talk works whenever
    /// the screen is unlocked.
    static func microphoneAllowed(locked: Bool, alwaysOnOptIn: Bool, pushToTalkHeld: Bool, onBattery: Bool,
                                  batteryPercent: Double?) -> Bool {
        if locked { return false }
        if onBattery, let level = batteryPercent, level < minimumBatteryPercent { return false }
        return pushToTalkHeld || alwaysOnOptIn
    }
}
