import Foundation

// SEAM: owned by WP-4 (native-client+models) — implement here.
// Tells the plugin what is on screen so it reads detail only for those rows (SPEC §10.5): the panel rows on screen,
// peek rows, the open card, the expanded family. Debounced 200 ms; identical reports are not re-sent.
// Views call `report(_:)` from `.onAppear` / scroll position changes; the shell reports `.none` on collapse.

@MainActor
final class ViewportReporter {
    private let send: (Viewport) -> Void
    private let debounce: Duration
    private var pending: Viewport?
    private var lastSent: Viewport?
    private var task: Task<Void, Never>?

    init(debounce: Duration = .milliseconds(Int(Tokens.Timing.viewportDebounce * 1000)),
         send: @escaping (Viewport) -> Void) {
        self.debounce = debounce
        self.send = send
    }

    /// Schedules a report; the last one within the debounce window wins.
    func report(_ viewport: Viewport) {
        pending = viewport
        task?.cancel()
        task = Task { [weak self, debounce] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            self?.flushNow()
        }
    }

    /// Sends the pending report at once (e.g. before the panel closes).
    func flushNow() {
        task?.cancel()
        task = nil
        guard let viewport = pending else { return }
        pending = nil
        guard viewport != lastSent else { return }
        lastSent = viewport
        send(viewport)
    }

    /// After a reconnect the server has forgotten the viewport: send the last one again.
    func resend() {
        if let lastSent { send(lastSent) }
    }
}
