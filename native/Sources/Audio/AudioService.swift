import Foundation

// SEAM: owned by WP-4 (native-client+models) — implement here.
// One AudioService owns one AVAudioEngine with one player node (SPEC §7.8): the engine starts only to play and stops
// after 2 s idle; the input node is never touched in P0. Cues come only from server transients (`cue`) — the helper
// never chimes on its own. WP-0 froze the protocol and the pure gate (`CueGate`); the service below records
// decisions without making a sound. TODO(WP-4): synthesise Tokens.Sound.{knock, done, fail} once into PCM buffers
// (see native/Legacy/Audio/SoundEngine.swift for the foundation's synth), play through AVAudioEngine, idle stop.

/// What the gate needs to know at the moment a cue arrives.
struct CueContext: Hashable, Sendable {
    var sound = true
    var volume = Tokens.Sound.defaultVolumePercent
    var quiet = false
    var presenting = false
    var away = false
    /// P1: fullscreen show mode silences everything.
    var showMode = false
}

enum CueDecision: Hashable, Sendable {
    case play(gain: Double)
    case muted(reason: String)
    case dropped(reason: String)

    var plays: Bool { if case .play = self { return true } else { return false } }
}

/// Pure gating rules (SPEC §7.8): muted when sound is off, in Тишина, presenting, away or show mode; ≥ 4 s between any
/// two cues; ≥ 60 s for the same family and cue; excess cues are dropped, never queued.
enum CueGate {
    static func decide(_ cue: Cue, familyId: String?, context: CueContext, now: Date, lastAny: Date?,
                       lastByKey: [String: Date]) -> CueDecision {
        guard cue != .unknown else { return .dropped(reason: "unknown cue") }
        if !context.sound || context.volume == 0 { return .muted(reason: "sound off") }
        if context.quiet { return .muted(reason: "quiet") }
        if context.presenting { return .muted(reason: "presenting") }
        if context.away { return .muted(reason: "away") }
        if context.showMode { return .muted(reason: "show mode") }
        if let lastAny, now.timeIntervalSince(lastAny) < Tokens.Sound.minGap { return .dropped(reason: "gap 4 s") }
        if let familyId, let last = lastByKey[key(cue, familyId)],
           now.timeIntervalSince(last) < Tokens.Sound.sameFamilyGap {
            return .dropped(reason: "same family 60 s")
        }
        let factor = Tokens.Sound.spec(cue)?.gain ?? 1
        return .play(gain: Tokens.Sound.gain(volumePercent: context.volume) * factor)
    }

    static func key(_ cue: Cue, _ familyId: String) -> String { "\(cue.rawValue):\(familyId)" }
}

@MainActor
protocol AudioServing: AnyObject {
    /// Plays a server-sent cue unless the gate says otherwise.
    @discardableResult func play(_ cue: Cue, familyId: String?, context: CueContext) -> CueDecision
    /// Stops the engine (lock, sleep, quit).
    func stop()
}

@MainActor
final class AudioService: AudioServing {
    private var lastAny: Date?
    private var lastByKey: [String: Date] = [:]
    /// Decisions in order (selftest / debug).
    private(set) var history: [(Cue, CueDecision)] = []

    @discardableResult
    func play(_ cue: Cue, familyId: String?, context: CueContext) -> CueDecision {
        let now = Date()
        let decision = CueGate.decide(cue, familyId: familyId, context: context, now: now, lastAny: lastAny,
                                      lastByKey: lastByKey)
        history.append((cue, decision))
        if history.count > 32 { history.removeFirst() }
        guard decision.plays else {
            Log.debug("audio", "\(cue.rawValue) not played: \(decision)")
            return decision
        }
        lastAny = now
        if let familyId { lastByKey[CueGate.key(cue, familyId)] = now }
        lastByKey = lastByKey.filter { now.timeIntervalSince($0.value) < Tokens.Sound.sameFamilyGap }
        // TODO(WP-4): schedule the synthesised buffer on the player node at `gain`.
        Log.debug("audio", "\(cue.rawValue) (silent stub)")
        return decision
    }

    func stop() {}
}
