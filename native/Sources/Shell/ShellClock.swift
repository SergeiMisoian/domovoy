import Foundation

// Timers of the shell (presenter queue and timeouts, nod sequence, hover dwell / grace, wake delay) go through one
// injectable clock, so `--selftest` drives the whole state machine in virtual time and the live helper uses the main
// queue. Owned by WP-3 (native-window-shell). Nothing here ticks while idle: a timer exists only while something waits.

/// A scheduled one-shot action. Cancelling an already fired or cancelled timer is a no-op.
@MainActor
final class ShellTimer {
    private var cancelHandler: (() -> Void)?
    private(set) var isCancelled = false

    init(cancel: @escaping () -> Void) { cancelHandler = cancel }

    func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        cancelHandler?()
        cancelHandler = nil
    }
}

@MainActor
protocol ShellClock: AnyObject {
    var now: Date { get }
    /// Runs `action` on the main actor after `seconds` (≥ 0), unless the returned timer is cancelled first.
    func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> ShellTimer
}

/// The real clock: `DispatchQueue.main.asyncAfter` with a cancellable work item.
@MainActor
final class LiveClock: ShellClock {
    static let shared = LiveClock()

    var now: Date { Date() }

    func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> ShellTimer {
        let item = DispatchWorkItem {
            MainActor.assumeIsolated { action() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, seconds), execute: item)
        return ShellTimer { item.cancel() }
    }
}

/// Virtual time for the selftest: `advance(by:)` fires due actions in time order (ties in scheduling order).
@MainActor
final class ManualClock: ShellClock {
    private struct Entry {
        var at: Date
        var seq: Int
        var action: @MainActor () -> Void
        var timer: ShellTimer
    }

    private(set) var now: Date
    private var entries: [Entry] = []
    private var seq = 0

    init(start: Date = Date(timeIntervalSince1970: 1_800_000_000)) { now = start }

    /// Timers waiting to fire (the "nothing ticks while idle" check).
    var pending: Int { entries.filter { !$0.timer.isCancelled }.count }

    func schedule(after seconds: TimeInterval, _ action: @escaping @MainActor () -> Void) -> ShellTimer {
        seq += 1
        let id = seq
        let timer = ShellTimer { [weak self] in self?.entries.removeAll { $0.seq == id } }
        entries.append(Entry(at: now.addingTimeInterval(max(0, seconds)), seq: id, action: action, timer: timer))
        return timer
    }

    func advance(_ seconds: TimeInterval) { advance(by: seconds) }

    /// Moves time forward, firing every action that falls due (actions may schedule more).
    func advance(by seconds: TimeInterval) {
        let end = now.addingTimeInterval(seconds)
        while true {
            let due = entries.filter { !$0.timer.isCancelled && $0.at <= end }
                .min { ($0.at, $0.seq) < ($1.at, $1.seq) }
            guard let next = due else { break }
            entries.removeAll { $0.seq == next.seq }
            if next.at > now { now = next.at }
            next.timer.cancel()
            next.action()
        }
        now = end
    }
}
