import AVFoundation
import Foundation

// The helper's single audio owner (SPEC §7.8, §10.14). Owned by WP-4 (native-client+models).
// - Cues come only from server transients (`cue`); the helper never chimes on its own.
// - The three cues are synthesised once at launch (CueSynth) into PCM.
// - One AVAudioEngine with one AVAudioPlayerNode, created on the first cue that actually plays, started only to play
//   and stopped 2 s after the last cue ends, so the audio device can sleep. The input node is never touched (no
//   microphone path in P0); the future voice layer goes through this service, not a second engine (§10.16).
// - `CueGate` decides: muted when sound is off, in Тишина, presenting, away (lock / sleep), show mode, and for
//   completions while bb is frontmost; ≥ 4 s between any two cues; ≥ 60 s for the same family and cue; excess cues
//   are dropped, never queued. Volume follows the v² curve; «Готово» plays at 0.8 × volume.

/// What the gate needs to know at the moment a cue arrives.
struct CueContext: Hashable, Sendable {
    var sound = true
    var volume = Tokens.Sound.defaultVolumePercent
    var quiet = false
    var presenting = false
    var away = false
    /// P1: fullscreen show mode silences everything.
    var showMode = false
    /// bb is the frontmost app: completion cues are silent (requests still knock; SPEC §7.8).
    var bbFrontmost = false
    /// P1: bb in fullscreen — «Тук-тук» plays at 50 %.
    var fullscreen = false

    init(sound: Bool = true, volume: Int = Tokens.Sound.defaultVolumePercent, quiet: Bool = false,
         presenting: Bool = false, away: Bool = false, showMode: Bool = false, bbFrontmost: Bool = false,
         fullscreen: Bool = false) {
        self.sound = sound; self.volume = volume; self.quiet = quiet; self.presenting = presenting; self.away = away
        self.showMode = showMode; self.bbFrontmost = bbFrontmost; self.fullscreen = fullscreen
    }

    /// The context from the plugin's state (settings, quiet, presenting) plus the helper's own facts.
    @MainActor
    init(store: Store, away: Bool = false, bbFrontmost: Bool = false, fullscreen: Bool = false, now: Date = Date()) {
        let state = store.snap.state
        self.init(sound: state.settings.sound, volume: state.settings.volume, quiet: state.isQuiet(at: now),
                  presenting: state.presenting, away: away, showMode: false, bbFrontmost: bbFrontmost,
                  fullscreen: fullscreen)
    }
}

enum CueDecision: Hashable, Sendable {
    case play(gain: Double)
    case muted(reason: String)
    case dropped(reason: String)

    var plays: Bool { if case .play = self { return true } else { return false } }
}

/// Pure gating rules (SPEC §7.8, §4.17).
enum CueGate {
    static func decide(_ cue: Cue, familyId: String?, context: CueContext, now: Date, lastAny: Date?,
                       lastByKey: [String: Date]) -> CueDecision {
        guard cue != .unknown else { return .dropped(reason: "unknown cue") }
        if !context.sound || context.volume <= 0 { return .muted(reason: "sound off") }
        if context.quiet { return .muted(reason: "quiet") }
        if context.presenting { return .muted(reason: "presenting") }
        if context.away { return .muted(reason: "away") }
        if context.showMode { return .muted(reason: "show mode") }
        if context.bbFrontmost && cue == .done { return .muted(reason: "bb frontmost") }
        if let lastAny, now.timeIntervalSince(lastAny) < Tokens.Sound.minGap { return .dropped(reason: "gap 4 s") }
        if let familyId, let last = lastByKey[key(cue, familyId)],
           now.timeIntervalSince(last) < Tokens.Sound.sameFamilyGap {
            return .dropped(reason: "same family 60 s")
        }
        var factor = Tokens.Sound.spec(cue)?.gain ?? 1
        if context.fullscreen && cue == .knock { factor *= Tokens.Sound.fullscreenFactor }
        return .play(gain: Tokens.Sound.gain(volumePercent: context.volume) * factor)
    }

    static func key(_ cue: Cue, _ familyId: String) -> String { "\(cue.rawValue):\(familyId)" }

    @MainActor
    static func familyIds(of transient: Transient, in store: Store?) -> [String] {
        switch transient.kind {
        case .alert(let ids, _, _, _):
            return ids.map { store?.request($0)?.familyId ?? $0 }
        case .failure(let familyId, _, _): return [familyId]
        case .toast(let items, _): return items.map(\.familyId)
        case .digest, .unknown: return []
        }
    }
}

@MainActor
protocol AudioServing: AnyObject {
    /// Plays a server-sent cue unless the gate says otherwise.
    @discardableResult func play(_ cue: Cue, familyId: String?, context: CueContext) -> CueDecision
    /// Stops the engine (lock, sleep, quit).
    func stop()
}

/// Where rendered cues go: the real engine, or a recorder in the selftest.
@MainActor
protocol CueOutput: AnyObject {
    /// Plays mono samples at `gain` (0…1). Must return at once.
    func play(_ samples: [Float], cue: Cue, gain: Float)
    /// Stops playback and releases the audio device.
    func stop()
    /// The audio device is held (engine running).
    var isRunning: Bool { get }
}

@MainActor
final class AudioService: AudioServing {
    private var lastAny: Date?
    private var lastByKey: [String: Date] = [:]
    /// Rendered once at launch.
    let buffers: [Cue: [Float]]
    /// Decisions in order (selftest / debug), the last 32.
    private(set) var history: [(Cue, CueDecision)] = []
    private var outputStorage: CueOutput?
    private let makeOutput: @MainActor () -> CueOutput
    /// Injectable clock (selftest).
    var now: () -> Date = Date.init

    /// - Parameter output: nil → the real AVAudioEngine output, created lazily on the first cue that plays.
    init(output: CueOutput? = nil) {
        var rendered: [Cue: [Float]] = [:]
        for cue in Cue.known { rendered[cue] = CueSynth.render(cue) }
        buffers = rendered
        outputStorage = output
        makeOutput = { EngineCueOutput() }
    }

    /// The output if it exists (nil until the first real cue in supervised mode).
    var output: CueOutput? { outputStorage }

    @discardableResult
    func play(_ cue: Cue, familyId: String?, context: CueContext) -> CueDecision {
        play(cue, families: familyId.map { [$0] } ?? [], context: context)
    }

    private func play(_ cue: Cue, families: [String], context: CueContext) -> CueDecision {
        let now = now()
        let latest = families.max { first, second in
            (lastByKey[CueGate.key(cue, first)] ?? .distantPast) < (lastByKey[CueGate.key(cue, second)] ?? .distantPast)
        }
        let decision = CueGate.decide(cue, familyId: latest, context: context, now: now, lastAny: lastAny,
                                      lastByKey: lastByKey)
        history.append((cue, decision))
        if history.count > 32 { history.removeFirst() }
        guard case .play(let gain) = decision, let samples = buffers[cue], !samples.isEmpty else {
            Log.debug("audio", "\(cue.rawValue) not played: \(decision)")
            return decision
        }
        lastAny = now
        for family in families { lastByKey[CueGate.key(cue, family)] = now }
        lastByKey = lastByKey.filter { now.timeIntervalSince($0.value) < Tokens.Sound.sameFamilyGap }
        let output = outputStorage ?? makeOutput()
        outputStorage = output
        output.play(samples, cue: cue, gain: Float(min(1, max(0, gain))))
        Log.debug("audio", "\(cue.rawValue) at gain \(String(format: "%.3f", gain))")
        return decision
    }

    /// The cue of a server transient, with its family for the per-family limit.
    @discardableResult
    func play(_ transient: Transient, store: Store?, context: CueContext) -> CueDecision? {
        guard let cue = transient.kind.cue else { return nil }
        return play(cue, families: CueGate.familyIds(of: transient, in: store), context: context)
    }

    func stop() {
        outputStorage?.stop()
    }
}

/// The real output: one engine, one player node, started only to play, stopped 2 s after the last cue ends.
@MainActor
final class EngineCueOutput: CueOutput {
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var pcm: [Cue: AVAudioPCMBuffer] = [:]
    private var idleStop: Task<Void, Never>?
    private let format = AVAudioFormat(standardFormatWithSampleRate: Tokens.Sound.sampleRate, channels: 1)

    var isRunning: Bool { engine?.isRunning == true }

    func play(_ samples: [Float], cue: Cue, gain: Float) {
        guard let format, let buffer = buffer(samples, cue: cue, format: format) else { return }
        do {
            let player = try start(format: format)
            player.volume = gain
            player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            if !player.isPlaying { player.play() }
        } catch {
            Log.warn("audio", "engine unavailable: \(error.localizedDescription)")
            return
        }
        let seconds = Double(samples.count) / Tokens.Sound.sampleRate + Tokens.Sound.engineIdleStop
        idleStop?.cancel()
        idleStop = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop() {
        idleStop?.cancel()
        idleStop = nil
        player?.stop()
        engine?.stop()
    }

    /// Builds the graph once (player → main mixer → output). `inputNode` is never referenced.
    private func start(format: AVAudioFormat) throws -> AVAudioPlayerNode {
        if let engine, let player, engine.isRunning { return player }
        let engine = self.engine ?? AVAudioEngine()
        let player = self.player ?? AVAudioPlayerNode()
        if self.engine == nil {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: format)
            self.engine = engine
            self.player = player
        }
        engine.prepare()
        try engine.start()
        return player
    }

    private func buffer(_ samples: [Float], cue: Cue, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if let cached = pcm[cue] { return cached }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { channel.update(from: $0.baseAddress!, count: samples.count) }
        pcm[cue] = buffer
        return buffer
    }
}

/// Records what would have played (selftest, previews). Never touches audio hardware.
@MainActor
final class RecordingCueOutput: CueOutput {
    private(set) var played: [(cue: Cue, gain: Float, samples: Int)] = []
    private(set) var stops = 0
    var isRunning: Bool { false }

    func play(_ samples: [Float], cue: Cue, gain: Float) { played.append((cue, gain, samples.count)) }
    func stop() { stops += 1 }
}
