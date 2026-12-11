import AppKit

// Bring bb to the front after `open` navigated it (SPEC §10.8) [A: S0.3 — yieldActivation + activate from an
// accessory app after a click in a non-activating panel; fallback: Launch Services openApplication(activates:true)].
// Owned by WP-3 (native-window-shell); kept from the foundation.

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

    init(bundleIdentifier: String = Brand.bbBundleIdentifier) {
        self.bundleIdentifier = bundleIdentifier
    }

    var isBBRunning: Bool { runningApp != nil }

    private var runningApp: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .first { !$0.isTerminated }
    }

    /// Cooperative activation (macOS 14+): yield our activation to bb, then ask bb to activate from us.
    /// Falls back to plain `activate(options:)`, then to Launch Services (`openApplication`, activates: true),
    /// which also launches bb when it is not running. bb is found by bundle id, never by a hard-coded path.
    @discardableResult
    func activateBB() -> Bool {
        if let app = runningApp {
            NSApp.yieldActivation(toApplicationWithBundleIdentifier: bundleIdentifier)
            if app.activate(from: NSRunningApplication.current, options: [.activateAllWindows]) {
                return true
            }
            if app.activate(options: [.activateAllWindows]) {
                return true
            }
            Log.warn("activate", "bb declined activation; falling back to Launch Services")
        }
        return openWithLaunchServices()
    }

    private func openWithLaunchServices() -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            Log.warn("activate", "no application registered for \(bundleIdentifier)")
            return false
        }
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
