import AppKit

// Bring bb to the front after `open` navigated it (SPEC §10.8) [A: S0.3 — yieldActivation + activate from an
// accessory app after a click in a non-activating panel; fallback: Launch Services openApplication(activates:true)].
// Owned by WP-3 (native-window-shell). Primary path and fallback both live here; every attempt is logged with the
// path that won, so the integrator's Slice 0.3 run reads the result from the log.
//
//   if bb runs: NSApp.yieldActivation(to: dev.bb.desktop); bb.activate(from: current)  (macOS 14 cooperative)
//               → after 300 ms: frontmost ≠ bb → openApplication(at: url(for: dev.bb.desktop), activates: true)
//   else:       openApplication(…, activates: true) (launches bb; the plugin retries `open` 3 × 1.5 s)

/// Brings bb.app to the front (after the server's `open` command navigated it to the thread).
@MainActor
protocol BBActivating: AnyObject {
    /// Returns true when activation (or launch) was requested.
    @discardableResult func activateBB() -> Bool
    var isBBRunning: Bool { get }
}

@MainActor
final class BBActivator: BBActivating {
    let bundleIdentifier: String
    let clock: ShellClock
    /// How long the cooperative path gets before the Launch Services fallback (§10.8: 300 ms).
    var verifyAfter: TimeInterval = 0.3
    /// Which path brought bb forward last (selftest / log / doctor).
    private(set) var lastPath = "none"
    private var verifyTimer: ShellTimer?

    init(bundleIdentifier: String = Brand.bbBundleIdentifier, clock: ShellClock? = nil) {
        self.bundleIdentifier = bundleIdentifier
        self.clock = clock ?? LiveClock.shared
    }

    var isBBRunning: Bool { runningApp != nil }

    private var runningApp: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .first { !$0.isTerminated }
    }

    var isBBFrontmost: Bool { NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleIdentifier }

    /// Cooperative activation (macOS 14+), verified after 300 ms, falling back to Launch Services (which also
    /// launches bb when it is not running). bb is found by bundle id, never by a hard-coded path.
    @discardableResult
    func activateBB() -> Bool {
        verifyTimer?.cancel()
        guard let app = runningApp else {
            lastPath = "launch"
            return openWithLaunchServices(reason: "not running")
        }
        NSApp.yieldActivation(toApplicationWithBundleIdentifier: bundleIdentifier)
        let accepted = app.activate(from: NSRunningApplication.current, options: [.activateAllWindows])
            || app.activate(options: [.activateAllWindows])
        lastPath = accepted ? "cooperative" : "refused"
        verifyTimer = clock.schedule(after: verifyAfter) { [weak self] in
            guard let self else { return }
            self.verifyTimer = nil
            if self.isBBFrontmost {
                Log.info("activate", "bb frontmost via \(self.lastPath)")
            } else {
                self.lastPath = "launchServices"
                _ = self.openWithLaunchServices(reason: accepted ? "not frontmost after 300 ms" : "activation refused")
            }
        }
        return true
    }

    /// `open` reported `delivered = 0` (no bb window connected): launch / activate bb through Launch Services.
    @discardableResult
    func launchBB() -> Bool {
        lastPath = "launch"
        return openWithLaunchServices(reason: "delivered=0")
    }

    private func openWithLaunchServices(reason: String) -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            Log.warn("activate", "no application registered for \(bundleIdentifier)")
            return false
        }
        Log.info("activate", "Launch Services fallback (\(reason))")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            if let error { Log.warn("activate", "openApplication failed: \(error.localizedDescription)") }
        }
        return true
    }

    /// Waits (≤ timeout) until bb is running, for the "delivered=0 → launch bb → send open again" flow.
    func waitUntilRunning(timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isBBRunning { return true }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        return isBBRunning
    }
}

/// No-op activator for --render and tests.
@MainActor
final class NoopActivator: BBActivating {
    private(set) var activations = 0
    var isBBRunning = true
    func activateBB() -> Bool {
        activations += 1
        return true
    }
}
