import AppKit

// System observers (SPEC §3.1, §4.13, §7.7, §7.9, §10.11) → presence and the shell. Owned by WP-3.
//   - lock / sleep / session switch: `com.apple.screenIsLocked` / `…Unlocked` (distributed), NSWorkspace
//     screensDidSleep / screensDidWake, willSleep / didWake, sessionDidResignActive / sessionDidBecomeActive;
//   - screens: NSApplication.didChangeScreenParametersNotification, debounced 300 ms;
//   - frontmost app (bbFrontmost for completion-cue gating, §4.17);
//   - Reduce Motion / Increase Contrast / Reduce Transparency, Low Power Mode.
// Notification-driven only: nothing polls.

@MainActor
final class SystemObservers {
    var onAway: (Bool) -> Void = { _ in }
    var onScreensChanged: () -> Void = {}
    var onFrontmost: (String?) -> Void = { _ in }
    var onAccessibility: (StageAccessibility) -> Void = { _ in }

    private let clock: ShellClock
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var screenTimer: ShellTimer?
    private(set) var locked = false
    private(set) var screensAsleep = false
    private(set) var systemAsleep = false
    private(set) var sessionInactive = false

    init(clock: ShellClock) {
        self.clock = clock
    }

    /// Locked, asleep, or the user switched away (fast user switching).
    var isAway: Bool { locked || screensAsleep || systemAsleep || sessionInactive }

    static func accessibilityNow() -> StageAccessibility {
        let ws = NSWorkspace.shared
        return StageAccessibility(reduceMotion: ws.accessibilityDisplayShouldReduceMotion,
                                  increaseContrast: ws.accessibilityDisplayShouldIncreaseContrast,
                                  reduceTransparency: ws.accessibilityDisplayShouldReduceTransparency,
                                  lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    static var frontmostBundleId: String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }

    func start() {
        let ws = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        let local = NotificationCenter.default
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any] {
            locked = session["CGSSessionScreenIsLocked"] as? Bool == true
            sessionInactive = session[kCGSessionOnConsoleKey as String] as? Bool == false
        }

        observe(distributed, "com.apple.screenIsLocked") { $0.set(\.locked, true) }
        observe(distributed, "com.apple.screenIsUnlocked") { $0.set(\.locked, false) }
        observe(ws, NSWorkspace.screensDidSleepNotification.rawValue) { $0.set(\.screensAsleep, true) }
        observe(ws, NSWorkspace.screensDidWakeNotification.rawValue) { $0.set(\.screensAsleep, false) }
        observe(ws, NSWorkspace.willSleepNotification.rawValue) { $0.set(\.systemAsleep, true) }
        observe(ws, NSWorkspace.didWakeNotification.rawValue) { $0.set(\.systemAsleep, false) }
        observe(ws, NSWorkspace.sessionDidResignActiveNotification.rawValue) { $0.set(\.sessionInactive, true) }
        observe(ws, NSWorkspace.sessionDidBecomeActiveNotification.rawValue) { $0.set(\.sessionInactive, false) }

        observe(local, NSApplication.didChangeScreenParametersNotification.rawValue) { observers in
            observers.screenTimer?.cancel()
            observers.screenTimer = observers.clock.schedule(after: Tokens.Timing.screenDebounce) { [weak observers] in
                observers?.screenTimer = nil
                observers?.onScreensChanged()
            }
        }
        observe(ws, NSWorkspace.didActivateApplicationNotification.rawValue) { observers in
            observers.onFrontmost(Self.frontmostBundleId)
        }
        observe(ws, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification.rawValue) { observers in
            observers.onAccessibility(Self.accessibilityNow())
        }
        observe(local, Notification.Name.NSProcessInfoPowerStateDidChange.rawValue) { observers in
            observers.onAccessibility(Self.accessibilityNow())
        }
    }

    func stop() {
        for (center, token) in tokens { center.removeObserver(token) }
        tokens.removeAll()
        screenTimer?.cancel()
        screenTimer = nil
    }

    private func set(_ key: ReferenceWritableKeyPath<SystemObservers, Bool>, _ value: Bool) {
        let before = isAway
        self[keyPath: key] = value
        let after = isAway
        Log.info("observers", "\(key == \SystemObservers.locked ? "lock" : "power") → away=\(after)")
        if before != after { onAway(after) }
    }

    private func observe(_ center: NotificationCenter, _ name: String,
                         _ handler: @escaping @MainActor (SystemObservers) -> Void) {
        // Distributed and workspace notifications arrive on the main thread with queue: .main.
        let token = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                handler(self)
            }
        }
        tokens.append((center, token))
    }
}
