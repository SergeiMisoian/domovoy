import AppKit
import AVFoundation
import Intents

enum ChimeKind: String, CaseIterable, Sendable {
    case needs, done, error

    init?(_ alert: AlertKind) {
        switch alert {
        case .needs: self = .needs
        case .done: self = .done
        case .error: self = .error
        case .unknown: return nil
        }
    }

    /// Built-in macOS sound for `sounds = system`.
    var systemSoundName: String {
        switch self {
        case .needs: return "Glass"
        case .done: return "Hero"
        case .error: return "Basso"
        }
    }
}

/// System conditions that mute chimes.
struct SoundContext: Equatable, Sendable {
    var locked = false
    var displayAsleep = false
    /// Chimes stay quiet until this time (set to now + 5 s after wake / unlock).
    var suppressedUntil: Date?
    /// macOS Focus is on (only known when the helper is authorised to read Focus status; nil = unknown).
    var focusActive: Bool?
}

/// Pure gate deciding whether a chime may play.
enum SoundGate {
    static let wakeGrace: TimeInterval = 5
    static let repeatWindow: TimeInterval = 1.5
    static let minGapBetweenChimes: TimeInterval = 0.4

    struct Decision: Equatable, Sendable {
        var play: Bool
        var reason: String
    }

    /// "HH:MM" → minutes after midnight.
    static func minutes(_ text: String) -> Int? {
        let parts = text.split(separator: ":")
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]), (0..<24).contains(h), (0..<60).contains(m)
        else { return nil }
        return h * 60 + m
    }

    /// True inside [from, to); the window may wrap midnight (22:00 → 08:00). from == to means "never".
    static func inQuietHours(_ q: QuietHours, now: Date, calendar: Calendar = .current) -> Bool {
        guard q.enabled, let from = minutes(q.from), let to = minutes(q.to), from != to else { return false }
        let c = calendar.dateComponents([.hour, .minute], from: now)
        let t = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return from < to ? (t >= from && t < to) : (t >= from || t < to)
    }

    static func decide(key: String, settings: ClientSettings, context: SoundContext, now: Date,
                       lastPlayed: [String: Date], lastAny: Date?, calendar: Calendar = .current) -> Decision {
        if settings.sounds == .off { return Decision(play: false, reason: "sounds off") }
        if settings.volume <= 0 { return Decision(play: false, reason: "volume 0") }
        if context.locked { return Decision(play: false, reason: "screen locked") }
        if context.displayAsleep { return Decision(play: false, reason: "display asleep") }
        if let until = context.suppressedUntil, now < until { return Decision(play: false, reason: "wake grace") }
        if context.focusActive == true { return Decision(play: false, reason: "focus") }
        if inQuietHours(settings.quietHours, now: now, calendar: calendar) {
            return Decision(play: false, reason: "quiet hours")
        }
        if let last = lastPlayed[key], now.timeIntervalSince(last) < repeatWindow {
            return Decision(play: false, reason: "repeat")
        }
        if let lastAny, now.timeIntervalSince(lastAny) < minGapBetweenChimes {
            return Decision(play: false, reason: "too soon")
        }
        return Decision(play: true, reason: "ok")
    }

    /// Perceptual volume curve: percent → linear gain.
    static func gain(volumePercent: Double) -> Float {
        let v = min(max(volumePercent, 0), 100) / 100
        return Float(v * v)
    }
}

/// Soft sine chimes with a warm second partial, quick attack and an exponential tail.
enum ChimeSynth {
    static let sampleRate: Double = 44_100

    struct Note: Sendable {
        var frequency: Double
        var start: TimeInterval
        var duration: TimeInterval
        var gain: Double
        /// -1 (left) … 1 (right).
        var pan: Double
    }

    static func notes(for kind: ChimeKind) -> [Note] {
        switch kind {
        case .needs: // rising fourth, E5 → A5: "look here"
            return [Note(frequency: 659.25, start: 0, duration: 0.42, gain: 0.9, pan: -0.15),
                    Note(frequency: 880.00, start: 0.11, duration: 0.55, gain: 1.0, pan: 0.15)]
        case .done: // gentle major arpeggio C5 E5 G5: "finished"
            return [Note(frequency: 523.25, start: 0, duration: 0.45, gain: 0.75, pan: -0.2),
                    Note(frequency: 659.25, start: 0.075, duration: 0.45, gain: 0.8, pan: 0),
                    Note(frequency: 783.99, start: 0.15, duration: 0.6, gain: 0.9, pan: 0.2)]
        case .error: // falling major third A4 → F4, darker: "something broke"
            return [Note(frequency: 440.00, start: 0, duration: 0.5, gain: 0.9, pan: 0.1),
                    Note(frequency: 349.23, start: 0.13, duration: 0.65, gain: 1.0, pan: -0.1)]
        }
    }

    /// Renders a stereo chime; peak-normalised to `peak`.
    static func render(_ kind: ChimeKind, peak: Float = 0.6) -> (left: [Float], right: [Float]) {
        let notes = notes(for: kind)
        let total = (notes.map { $0.start + $0.duration }.max() ?? 0.5) + 0.02
        let count = Int(total * sampleRate)
        var left = [Float](repeating: 0, count: count)
        var right = [Float](repeating: 0, count: count)
        let attack = 0.012
        let darker = kind == .error
        for note in notes {
            let begin = Int(note.start * sampleRate)
            let length = Int(note.duration * sampleRate)
            let tau = note.duration / 4.5
            let lGain = note.gain * sqrt(0.5 * (1 - note.pan))
            let rGain = note.gain * sqrt(0.5 * (1 + note.pan))
            let w = 2 * Double.pi * note.frequency / sampleRate
            for i in 0..<length where begin + i < count {
                let t = Double(i) / sampleRate
                let env = t < attack ? t / attack : exp(-(t - attack) / tau)
                let release = min(1, Double(length - i) / (0.01 * sampleRate))
                let x = Double(i) * w
                let s = sin(x) + (darker ? 0.18 : 0.28) * sin(2 * x) + 0.05 * sin(3 * x)
                let v = s * env * release
                left[begin + i] += Float(v * lGain)
                right[begin + i] += Float(v * rGain)
            }
        }
        let maxAbs = max(left.map(abs).max() ?? 0, right.map(abs).max() ?? 0)
        if maxAbs > 0 {
            let k = peak / maxAbs
            for i in 0..<count {
                left[i] *= k
                right[i] *= k
            }
        }
        return (left, right)
    }
}

/// The helper's only audio owner (future voice I/O should go through here too, not a second engine).
/// Plays `soft` synthesized chimes through one lazily started AVAudioEngine (stopped again after a short idle
/// period so the audio device can sleep) or `system` NSSounds; honours lock, wake grace, quiet hours and Focus.
@MainActor
final class SoundEngine {
    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var buffers: [ChimeKind: AVAudioPCMBuffer] = [:]
    private let format = AVAudioFormat(standardFormatWithSampleRate: ChimeSynth.sampleRate, channels: 2)
    private(set) var context = SoundContext()
    private var lastPlayed: [String: Date] = [:]
    private var lastAny: Date?
    private var idleStop: Task<Void, Never>?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    func startObservingSystem() {
        let dnc = DistributedNotificationCenter.default()
        let wnc = NSWorkspace.shared.notificationCenter
        func on(_ center: NotificationCenter, _ name: String, _ body: @escaping @MainActor (SoundEngine) -> Void) {
            let token = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    body(self)
                }
            }
            observers.append((center, token))
        }
        on(dnc, "com.apple.screenIsLocked") { $0.context.locked = true }
        on(dnc, "com.apple.screenIsUnlocked") { $0.context.locked = false; $0.graceAfterWake() }
        on(wnc, NSWorkspace.screensDidSleepNotification.rawValue) { $0.context.displayAsleep = true }
        on(wnc, NSWorkspace.screensDidWakeNotification.rawValue) { $0.context.displayAsleep = false; $0.graceAfterWake() }
        on(wnc, NSWorkspace.didWakeNotification.rawValue) { $0.graceAfterWake() }
        on(wnc, NSWorkspace.sessionDidResignActiveNotification.rawValue) { $0.context.locked = true }
        on(wnc, NSWorkspace.sessionDidBecomeActiveNotification.rawValue) { $0.context.locked = false; $0.graceAfterWake() }
    }

    func stop() {
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        stopEngine()
    }

    private func graceAfterWake() {
        context.suppressedUntil = Date().addingTimeInterval(SoundGate.wakeGrace)
    }

    /// Focus is only readable when the user authorised Focus status sharing; we never prompt for it.
    private func readFocus() -> Bool? {
        let center = INFocusStatusCenter.default
        guard center.authorizationStatus == .authorized else { return nil }
        return center.focusStatus.isFocused
    }

    /// Plays the chime for an alert unless gated. `key` de-duplicates repeats (thread + kind).
    @discardableResult
    func play(_ kind: ChimeKind, key: String, settings: ClientSettings) -> SoundGate.Decision {
        context.focusActive = readFocus()
        let now = Date()
        let decision = SoundGate.decide(key: key, settings: settings, context: context, now: now,
                                        lastPlayed: lastPlayed, lastAny: lastAny)
        guard decision.play else {
            Log.debug("sound: \(kind.rawValue) muted (\(decision.reason))")
            return decision
        }
        lastPlayed[key] = now
        lastAny = now
        lastPlayed = lastPlayed.filter { now.timeIntervalSince($0.value) < 60 }
        let gain = SoundGate.gain(volumePercent: settings.volume)
        switch settings.sounds {
        case .soft: playSoft(kind, gain: gain)
        case .system: playSystem(kind, gain: gain)
        case .off: break
        }
        return decision
    }

    /// Preview regardless of gates (settings UI).
    func preview(_ kind: ChimeKind, settings: ClientSettings) {
        let gain = SoundGate.gain(volumePercent: max(settings.volume, 10))
        settings.sounds == .system ? playSystem(kind, gain: gain) : playSoft(kind, gain: gain)
    }

    private func playSystem(_ kind: ChimeKind, gain: Float) {
        guard let sound = NSSound(named: NSSound.Name(kind.systemSoundName))?.copy() as? NSSound else { return }
        sound.volume = gain
        sound.play()
    }

    private func playSoft(_ kind: ChimeKind, gain: Float) {
        guard let format, let buffer = buffer(for: kind, format: format) else { return }
        do {
            let (engine, player) = try ensureEngine(format: format)
            player.volume = gain
            player.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            if !player.isPlaying { player.play() }
            _ = engine
        } catch {
            Log.warn("sound: audio engine unavailable: \(error.localizedDescription)")
            return
        }
        idleStop?.cancel()
        idleStop = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            self?.stopEngine()
        }
    }

    private func ensureEngine(format: AVAudioFormat) throws -> (AVAudioEngine, AVAudioPlayerNode) {
        if let engine, let player, engine.isRunning { return (engine, player) }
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
        return (engine, player)
    }

    private func stopEngine() {
        player?.stop()
        engine?.stop()
    }

    private func buffer(for kind: ChimeKind, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        if let cached = buffers[kind] { return cached }
        let (left, right) = ChimeSynth.render(kind)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(left.count)),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(left.count)
        left.withUnsafeBufferPointer { channels[0].update(from: $0.baseAddress!, count: left.count) }
        right.withUnsafeBufferPointer { channels[1].update(from: $0.baseAddress!, count: right.count) }
        buffers[kind] = buffer
        return buffer
    }
}
