import Foundation

// Presence reporting (SPEC §4.13, §4.17, §10.6 `presence`). Owned by WP-4 (native-client+models).
// The shell's observers (lock / sleep / wake, frontmost app, Reduce Motion, hotkey registration) set facts here;
// this reporter sends `presence` only when something changed, and delays `away: false` by 1.5 s after unlock or wake
// (a lock again inside that window cancels it, so a flicker never reaches the server). `away: true` goes out at
// once, so the plugin starts counting for the digest immediately. After a reconnect the bridge calls `resend()`.
// It also keeps the latest facts for the helper itself (cue context: away, bb frontmost).

@MainActor
final class PresenceReporter {
    private let send: (Presence) -> Void
    private let wakeDelay: Duration

    /// The facts as the helper knows them now.
    private(set) var current = Presence(away: false, bbFrontmost: false, fullscreen: nil, reduceMotion: false)
    /// What the server was last told (nil before the first report).
    private(set) var lastSent: Presence?
    private var wakeTask: Task<Void, Never>?

    init(wakeDelay: Duration = .milliseconds(Int(Tokens.Timing.wakeDelay * 1000)), send: @escaping (Presence) -> Void) {
        self.wakeDelay = wakeDelay
        self.send = send
    }

    /// Lock / sleep (true) or unlock / wake (false; reported after 1.5 s).
    func setAway(_ away: Bool) { update { $0.away = away } }
    func setBBFrontmost(_ on: Bool) { update { $0.bbFrontmost = on } }
    /// P0 sends nil (not detected).
    func setFullscreen(_ on: Bool?) { update { $0.fullscreen = on } }
    func setReduceMotion(_ on: Bool) { update { $0.reduceMotion = on } }
    /// The hotkey (re)registration result (SPEC §10.11) — status and doctor show clashes from it.
    func setHotkey(_ report: HotkeyReport?) { update { $0.hotkey = report } }

    /// Changes facts; sends when the result differs from what the server knows.
    func update(_ change: (inout Presence) -> Void) {
        var next = current
        change(&next)
        current = next
        schedule()
    }

    /// Sends the current facts again (after a reconnect), unless an un-away is still waiting out its delay.
    func resend() {
        guard wakeTask == nil else { return }
        lastSent = current
        send(current)
    }

    private func schedule() {
        let leavingAway = (lastSent?.away ?? false) && !current.away
        if leavingAway {
            guard wakeTask == nil else { return }
            let delay = wakeDelay
            wakeTask = Task { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self else { return }
                self.wakeTask = nil
                self.flush()
            }
            return
        }
        wakeTask?.cancel()
        wakeTask = nil
        flush()
    }

    private func flush() {
        guard current != lastSent else { return }
        lastSent = current
        send(current)
    }
}
