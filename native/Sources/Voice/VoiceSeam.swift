import Foundation

// SEAM: owned by WP-4 (native-client+models) — protocols only, nothing implemented in P0 / P1 (SPEC §10.16).
// Voice attaches to the presenter's overlay channel (Presenter.overlay: listening / thinking / speaking); the HUD
// slot is the left ear plus the neck, and counts as unsolicited (the neck rule applies). Capture goes through the
// single AudioService engine's input node — which P0 never touches. No NSMicrophoneUsageDescription in P0.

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

/// Policy the voice layer must enforce (SPEC §10.16): approvals by voice need a confirmation phrase plus the card;
/// dangerous approvals and external sends are never approved by voice.
enum VoicePolicy {
    static func mayApproveByVoice(_ request: Request) -> Bool {
        guard let approval = request.approval else { return request.kind == .question || request.kind == .plan }
        return approval.danger == nil
    }
}
