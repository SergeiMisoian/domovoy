import Foundation

// Self-test suite of the audio service (SPEC §7.8). Owned by WP-4 (native-client+models).
// Measures the synthesised cues (no audio hardware is touched: the service plays into a recorder) and the gate.

final class ClientAudioSuite: ClientSuite {
    override class var name: String { "client.audio" }
    override class var order: Int { 250 }
    override class var summary: String { "3 original cues measured (pitch, onsets, length, edges); gate: quiet / away / bb frontmost / 4 s / 60 s" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("client.audio")
        let rate = CueSynth.sampleRate
        func idx(_ seconds: Double) -> Int { Int(seconds * rate) }
        func clean(_ s: [Float]) -> Bool { s.allSatisfy { $0.isFinite && abs($0) <= 1 } }

        // «Тук-тук»: two knocks 110 ms apart, 180 Hz body, ≈ 0.22 s.
        let knock = CueSynth.render(.knock)
        let knockLength = Double(knock.count) / rate
        t.check(knockLength > 0.2 && knockLength < 0.26, "knock lasts ≈ 0.22 s", "\(knockLength)")
        t.check(clean(knock), "knock samples finite and within ±1")
        t.check(abs((knock.map { abs($0) }.max() ?? 0) - CueSynth.peak) < 0.01, "knock peak-normalised to 0.7")
        t.check(knock.first == 0 && abs(knock.last ?? 1) < 0.01, "knock starts and ends at silence (no click)")
        t.equal(CueSynth.onsets(.knock), [0, 0.11], "two knocks 110 ms apart")
        let firstHit = CueSynth.rms(knock, idx(0.002)..<idx(0.03))
        let between = CueSynth.rms(knock, idx(0.085)..<idx(0.105))
        let secondHit = CueSynth.rms(knock, idx(0.112)..<idx(0.14))
        t.check(firstHit > 3 * between && secondHit > 3 * between, "two distinct hits (energy dips between them)",
                "\(firstHit) \(between) \(secondHit)")
        t.check(CueSynth.power(knock, frequency: 175) > 4 * CueSynth.power(knock, frequency: 2_400), "the wooden body dominates the click")
        t.check(CueSynth.power(knock, frequency: 175) > 4 * CueSynth.power(knock, frequency: 700), "knock is low (≈ 180 Hz)")

        // «Готово»: one bell C6 1047 Hz with a quiet 2.76× partial, ≈ 0.47 s.
        let done = CueSynth.render(.done)
        let doneLength = Double(done.count) / rate
        t.check(doneLength > 0.44 && doneLength < 0.5, "done lasts ≈ 0.47 s", "\(doneLength)")
        t.check(clean(done) && done.first == 0 && abs(done.last ?? 1) < 0.01, "done clean, silent edges")
        let c6 = CueSynth.power(done, frequency: 1_047)
        t.check(c6 > 20 * CueSynth.power(done, frequency: 523), "done rings at C6, not C5")
        t.check(c6 > 20 * CueSynth.power(done, frequency: 1_047 * 2.76), "the 2.76× partial is far below the fundamental (−24 dB)")
        t.check(CueSynth.power(done, frequency: 1_047 * 2.76) > CueSynth.power(done, frequency: 2_000), "…but present")

        // «Сбой»: A3 → F3, 140 ms each, low-passed at 1.5 kHz.
        let fail = CueSynth.render(.fail)
        let failLength = Double(fail.count) / rate
        t.check(failLength > 0.28 && failLength < 0.33, "fail lasts ≈ 0.3 s", "\(failLength)")
        t.check(clean(fail) && fail.first == 0 && abs(fail.last ?? 1) < 0.01, "fail clean, silent edges")
        let firstNote = idx(0.01)..<idx(0.13), secondNote = idx(0.15)..<idx(0.27)
        t.check(CueSynth.power(fail, frequency: 220, range: firstNote) > 2 * CueSynth.power(fail, frequency: 175, range: firstNote),
                "first note A3 (220 Hz)")
        t.check(CueSynth.power(fail, frequency: 175, range: secondNote) > 2 * CueSynth.power(fail, frequency: 220, range: secondNote),
                "second note F3 (175 Hz)")
        t.check(CueSynth.power(fail, frequency: 220, range: firstNote) > 50 * CueSynth.power(fail, frequency: 3_300, range: firstNote),
                "triangle harmonics above 1.5 kHz are filtered")
        t.check(CueSynth.render(.unknown).isEmpty, "an unknown cue renders nothing")

        // The service: plays into a recorder, never into the hardware here.
        var clock = Date(timeIntervalSince1970: 1_797_000_000)
        let recorder = RecordingCueOutput()
        let audio = AudioService(output: recorder)
        audio.now = { clock }
        t.check(audio.buffers.count == 3 && audio.buffers.values.allSatisfy { !$0.isEmpty }, "three cues synthesised at launch")
        let ctx = CueContext()
        t.check(audio.play(.knock, familyId: "f1", context: ctx).plays, "knock plays")
        t.equal(recorder.played.last?.gain, Float(0.0625), "volume 25 % → gain 0.0625 (v²)")
        t.equal(audio.play(.done, familyId: "f2", context: ctx), .dropped(reason: "gap 4 s"), "≥ 4 s between any two cues")
        clock = clock.addingTimeInterval(5)
        t.check(audio.play(.done, familyId: "f2", context: ctx).plays, "after 4 s the next cue plays")
        t.check(abs((recorder.played.last?.gain ?? 0) - Float(0.0625 * 0.8)) < 1e-6, "«Готово» at 0.8 × volume")
        clock = clock.addingTimeInterval(5)
        t.equal(audio.play(.knock, familyId: "f1", context: ctx), .dropped(reason: "same family 60 s"), "≥ 60 s per family and cue")
        t.check(audio.play(.fail, familyId: "f1", context: ctx).plays, "another cue of the same family is fine")
        clock = clock.addingTimeInterval(61)
        t.check(audio.play(.knock, familyId: "f1", context: ctx).plays, "after 60 s the family may knock again")
        let played = recorder.played.count
        clock = clock.addingTimeInterval(10)
        var muted = ctx
        muted.quiet = true
        t.equal(audio.play(.knock, familyId: "f3", context: muted), .muted(reason: "quiet"), "Тишина mutes")
        muted = ctx
        muted.away = true
        t.equal(audio.play(.knock, familyId: "f3", context: muted), .muted(reason: "away"), "lock / sleep mutes")
        muted = ctx
        muted.presenting = true
        t.equal(audio.play(.knock, familyId: "f3", context: muted), .muted(reason: "presenting"), "presenting mutes")
        muted = ctx
        muted.sound = false
        t.equal(audio.play(.knock, familyId: "f3", context: muted), .muted(reason: "sound off"), "setting sound off mutes")
        muted = ctx
        muted.volume = 0
        t.equal(audio.play(.knock, familyId: "f3", context: muted), .muted(reason: "sound off"), "volume 0 mutes")
        muted = ctx
        muted.bbFrontmost = true
        t.equal(audio.play(.done, familyId: "f3", context: muted), .muted(reason: "bb frontmost"), "completions are silent while bb is frontmost")
        t.equal(recorder.played.count, played, "muted cues never reach the output (and are not queued)")
        t.check(audio.play(.knock, familyId: "f3", context: muted).plays, "a request still knocks while bb is frontmost")
        clock = clock.addingTimeInterval(10)
        var full = ctx
        full.fullscreen = true
        t.check(audio.play(.knock, familyId: "f4", context: full).plays, "fullscreen knock plays (P1)")
        t.check(abs((recorder.played.last?.gain ?? 0) - Float(0.0625 * 0.5)) < 1e-6, "…at 50 %")
        t.equal(audio.play(.unknown, familyId: nil, context: ctx), .dropped(reason: "unknown cue"), "unknown cue dropped")
        audio.stop()
        t.equal(recorder.stops, 1, "stop reaches the output")
        t.check(AudioService().output == nil, "no engine exists until the first cue really plays")

        // Transients carry the family for the per-family rule.
        if let busy = SelfTest.load(Snapshot.self, env.fixturesDir, "snapshot-busy"),
           let alert = SelfTest.load(Transient.self, env.fixturesDir, "transient-alert"),
           let failure = SelfTest.load(Transient.self, env.fixturesDir, "transient-failure") {
            let store = Store(snapshot: busy)
            if case .alert(let ids, _, _, _) = alert.kind, let first = ids.first {
                t.equal(CueGate.familyIds(of: alert, in: store).first, busy.request(first)?.familyId, "an alert's cue belongs to its request's family")
            }
            if case .failure(let familyId, _, _) = failure.kind {
                t.equal(CueGate.familyIds(of: failure, in: store), [familyId], "a failure's cue belongs to its family")
            }
            clock = clock.addingTimeInterval(10)
            let decision = audio.play(alert, store: store, context: ctx)
            t.equal(decision?.plays, alert.kind.cue.map { $0 != .unknown }, "play(transient:) plays its cue")
            if let batch = SelfTest.load(Transient.self, env.fixturesDir, "transient-toast-batch") {
                clock = clock.addingTimeInterval(5)
                t.check(audio.play(batch, store: store, context: ctx)?.plays == true, "one cue for a batch")
                clock = clock.addingTimeInterval(5)
                t.equal(audio.play(.done, familyId: "thr_merge", context: ctx), .dropped(reason: "same family 60 s"),
                        "every member of the batch observes the cooldown")
            } else { t.check(false, "batch fixture loads") }
        } else { t.check(false, "fixtures for transients load") }
    }
}
