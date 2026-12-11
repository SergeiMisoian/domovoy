import Foundation

// The three original cues of SPEC §7.8, synthesised once into PCM (mono Float32, 44.1 kHz) from Tokens.Sound.
// Owned by WP-4 (native-client+models). Pure: no AVFoundation here, so `--selftest` can measure every buffer
// without touching the audio hardware. No assets, nothing licensed.
//   «Тук-тук»  two soft wooden knocks 110 ms apart: 180 Hz body (6 ms attack, 90 ms decay) + 2.4 kHz click −20 dB
//              for 8 ms, low-passed at 4 kHz
//   «Готово»   one soft mallet bell C6 1047 Hz with a 2.76× partial at −24 dB; 5 ms attack, 450 ms decay
//   «Сбой»     two muted triangle notes A3 → F3 (220 → 175 Hz), 140 ms each, low-passed at 1.5 kHz

enum CueSynth {
    static let sampleRate = Tokens.Sound.sampleRate
    /// Peak level of a rendered cue before the volume gain (headroom for the mixer).
    static let peak: Float = 0.7
    /// Release after a tone's decay window, so no cue ends on a click.
    static let release = 0.012

    /// Onsets (seconds) of the note groups of a cue: the knock repeats its single group `knockRepeats` times.
    static func onsets(_ cue: Cue) -> [Double] {
        guard let spec = Tokens.Sound.spec(cue) else { return [] }
        let groups = cue == .knock ? Tokens.Sound.knockRepeats : spec.notes.count
        return (0..<groups).map { Double($0) * spec.spacing }
    }

    /// Renders a cue to mono samples, peak-normalised to `peak`. Empty for `.unknown`.
    static func render(_ cue: Cue) -> [Float] {
        guard let spec = Tokens.Sound.spec(cue) else { return [] }
        let onsets = onsets(cue)
        let groups: [[Tokens.ToneSpec]] = cue == .knock
            ? Array(repeating: spec.notes.first ?? [], count: onsets.count)
            : spec.notes
        var end = 0.0
        for (group, onset) in zip(groups, onsets) {
            for tone in group { end = max(end, onset + tone.attack + tone.decay + release) }
        }
        let count = Int((end + 0.005) * sampleRate)
        guard count > 0 else { return [] }
        var out = [Float](repeating: 0, count: count)
        for (group, onset) in zip(groups, onsets) {
            for tone in group { add(tone, at: onset, into: &out, wooden: cue == .knock) }
        }
        lowPass(&out, cutoff: spec.lowPassHz)
        normalise(&out, to: peak)
        // Edges: start and end exactly at zero (no click on schedule or stop).
        let fade = min(count / 2, Int(0.002 * sampleRate))
        for i in 0..<fade {
            let k = Float(i) / Float(max(1, fade))
            out[count - 1 - i] *= k
        }
        out[0] = 0
        return out
    }

    /// Adds one tone: linear attack, exponential decay over `decay`, then a short release to silence.
    private static func add(_ tone: Tokens.ToneSpec, at onset: Double, into out: inout [Float], wooden: Bool) {
        let amplitude = pow(10, tone.levelDB / 20)
        let start = Int(onset * sampleRate)
        let attack = max(tone.attack, 1 / sampleRate)
        let length = Int((tone.attack + tone.decay + release) * sampleRate)
        // A wooden body sags slightly in pitch and decays fast; bells and triangles ring at a steady pitch.
        let tau = tone.decay / (wooden ? 4.0 : (tone.waveform == .triangle ? 2.5 : 3.0))
        var phase = 0.0
        for i in 0..<length {
            let index = start + i
            guard index < out.count else { break }
            let t = Double(i) / sampleRate
            var env: Double
            if t < attack {
                env = t / attack
            } else {
                env = exp(-(t - attack) / tau)
            }
            let tail = t - attack - tone.decay
            if tail > 0 { env *= max(0, 1 - tail / release) }
            let freq = wooden && tone.frequency < 1_000 ? tone.frequency * (1 - 0.06 * min(1, t / 0.08)) : tone.frequency
            phase += 2 * Double.pi * freq / sampleRate
            let wave: Double
            switch tone.waveform {
            case .sine: wave = sin(phase)
            case .triangle: wave = 2 / Double.pi * asin(sin(phase))
            }
            out[index] += Float(amplitude * env * wave)
        }
    }

    /// Two cascaded one-pole low-pass sections (12 dB/oct): soft, no ringing, stable for any cutoff.
    static func lowPass(_ samples: inout [Float], cutoff: Double) {
        guard cutoff > 0, cutoff < sampleRate / 2 else { return }
        let a = Float(1 - exp(-2 * Double.pi * cutoff / sampleRate))
        for _ in 0..<2 {
            var y: Float = 0
            for i in samples.indices {
                y += a * (samples[i] - y)
                samples[i] = y
            }
        }
    }

    static func normalise(_ samples: inout [Float], to peak: Float) {
        let maxAbs = samples.reduce(Float(0)) { max($0, abs($1)) }
        guard maxAbs > 0 else { return }
        let k = peak / maxAbs
        for i in samples.indices { samples[i] *= k }
    }

    // MARK: Analysis helpers (selftest)

    /// Power of `frequency` in `samples[range]` (Goertzel).
    static func power(_ samples: [Float], frequency: Double, range: Range<Int>? = nil) -> Double {
        let r = range ?? samples.indices
        guard !r.isEmpty else { return 0 }
        let k = 2 * cos(2 * Double.pi * frequency / sampleRate)
        var s1 = 0.0, s2 = 0.0
        for i in r where i < samples.count {
            let s0 = Double(samples[i]) + k * s1 - s2
            s2 = s1
            s1 = s0
        }
        return (s1 * s1 + s2 * s2 - k * s1 * s2) / Double(r.count * r.count)
    }

    /// RMS of a window.
    static func rms(_ samples: [Float], _ range: Range<Int>) -> Double {
        let r = range.clamped(to: samples.indices)
        guard !r.isEmpty else { return 0 }
        return sqrt(r.reduce(0.0) { $0 + Double(samples[$1] * samples[$1]) } / Double(r.count))
    }
}
