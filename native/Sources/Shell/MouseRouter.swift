import AppKit

// MouseRouter (SPEC §3.4, §4.6, §5.1): one place that turns pointer samples into presenter input.
//   - dwell 150 ms inside the hot zone (or the visible shape) → `onDwell` (peek); the dwell restarts on every sample
//     faster than 1000 pt/s, so a pointer that only passes through never peeks;
//   - leaving → `onInside(false)` at once (timers resume), then `onLeft` after the 350 ms exit grace;
//   - the visible shape: `onShapeInside` flips the stage's click-through;
//   - a click outside (global monitor) → `onOutsideClick`.
// Sources: the HotZone tracking area always; global + local monitors ONLY while D3–D9 is visible (`setMonitoring`),
// removed on collapse. Monitors publish transitions only. Timers come from the injected ShellClock (selftest).

@MainActor
final class MouseRouter {
    let clock: ShellClock
    var dwell = Tokens.Timing.hoverDwell
    var velocityGate = Tokens.Timing.hoverVelocityGate
    var grace = Tokens.Timing.exitGrace

    /// Global AppKit rect of the hot zone (nil = none).
    var hotZone: CGRect?
    /// Global point → inside the visible shape (only while D3–D9 is visible).
    var shapeContains: (CGPoint) -> Bool = { _ in false }

    var onInside: (Bool) -> Void = { _ in }
    /// Every sample while the pointer is inside (global AppKit coordinates), then `nil` once when it leaves.
    /// Барон's pupils and the leash highlight follow it; no monitor or timer is added for this.
    var onPoint: (CGPoint?) -> Void = { _ in }
    var onDwell: () -> Void = {}
    var onLeft: () -> Void = {}
    var onShapeInside: (Bool) -> Void = { _ in }
    var onOutsideClick: () -> Void = {}

    private(set) var inside = false
    private(set) var insideShape = false
    /// Last measured pointer speed, pt/s.
    private(set) var velocity: CGFloat = 0
    private(set) var monitorsInstalled = false

    private var lastSample: (point: CGPoint, at: Date)?
    private var dwellTimer: ShellTimer?
    private var dwellFired = false
    private var graceTimer: ShellTimer?
    private var globalMonitor: Any?
    private var localMonitor: Any?

    init(clock: ShellClock) {
        self.clock = clock
    }

    /// Timers pending (selftest: nothing waits while the pointer is away and idle).
    var isIdle: Bool { dwellTimer == nil && graceTimer == nil }

    /// A pointer sample from any source (global AppKit coordinates).
    func pointer(at point: CGPoint) {
        let now = clock.now
        if let last = lastSample {
            let dt = now.timeIntervalSince(last.at)
            if dt >= 0.004 {
                let distance = hypot(point.x - last.point.x, point.y - last.point.y)
                // A pointer that rested for a while starts slow.
                velocity = dt > 0.25 ? 0 : distance / CGFloat(dt)
                lastSample = (point, now)
            }
        } else {
            velocity = 0
            lastSample = (point, now)
        }

        let inShape = shapeContains(point)
        if inShape != insideShape {
            insideShape = inShape
            onShapeInside(inShape)
        }
        let isInside = inShape || (hotZone?.contains(point) ?? false)
        if isInside != inside {
            inside = isInside
            if isInside {
                graceTimer?.cancel()
                graceTimer = nil
            } else {
                dwellTimer?.cancel()
                dwellTimer = nil
                dwellFired = false
                graceTimer?.cancel()
                graceTimer = clock.schedule(after: grace) { [weak self] in
                    guard let self else { return }
                    self.graceTimer = nil
                    if !self.inside { self.onLeft() }
                }
            }
            onInside(isInside)
            if !isInside { onPoint(nil) }
        }
        if inside {
            onPoint(point)
            considerDwell()
        }
    }

    private func considerDwell() {
        guard !dwellFired else { return }
        if velocity > velocityGate {
            // Passing through: restart the dwell from this sample.
            dwellTimer?.cancel()
            dwellTimer = nil
        }
        guard dwellTimer == nil else { return }
        dwellTimer = clock.schedule(after: dwell) { [weak self] in
            guard let self else { return }
            self.dwellTimer = nil
            guard self.inside else { return }
            self.dwellFired = true
            self.onDwell()
        }
    }

    /// Re-evaluate at the current pointer location (after a presentation or geometry change).
    func refresh() {
        pointer(at: NSEvent.mouseLocation)
    }

    /// The presentation changed under a resting pointer: allow a new dwell (e.g. after an alert folded).
    func resetDwell() {
        dwellFired = false
    }

    /// Forget everything (lock / sleep): no timers, nothing inside.
    func reset() {
        dwellTimer?.cancel()
        dwellTimer = nil
        graceTimer?.cancel()
        graceTimer = nil
        dwellFired = false
        lastSample = nil
        if insideShape {
            insideShape = false
            onShapeInside(false)
        }
        if inside {
            inside = false
            onInside(false)
            onPoint(nil)
        }
    }

    /// A global mouse-down (another app's window, the menu bar, or our click-through margin).
    func globalMouseDown(at point: CGPoint) {
        if shapeContains(point) { return }
        onOutsideClick()
    }

    /// Monitors only while D3–D9 is visible (§3.4): global moves / drags / clicks, local moves.
    func setMonitoring(_ on: Bool) {
        guard on != monitorsInstalled else { return }
        monitorsInstalled = on
        if on {
            globalMonitor = NSEvent.addGlobalMonitorForEvents(
                matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown]) { [weak self] event in
                    let type = event.type
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        let point = NSEvent.mouseLocation
                        if type == .leftMouseDown || type == .rightMouseDown {
                            self.globalMouseDown(at: point)
                        } else {
                            self.pointer(at: point)
                        }
                    }
                }
            localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
                MainActor.assumeIsolated { self?.pointer(at: NSEvent.mouseLocation) }
                return event
            }
            Log.debug("mouse", "monitors installed")
        } else {
            if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
            if let localMonitor { NSEvent.removeMonitor(localMonitor) }
            globalMonitor = nil
            localMonitor = nil
            Log.debug("mouse", "monitors removed")
        }
    }
}
