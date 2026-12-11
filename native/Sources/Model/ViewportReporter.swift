import Foundation

// Tells the plugin what is on screen so it reads detail only for those rows (SPEC §10.5): the panel rows on screen,
// peek rows, the open card, the expanded family. Owned by WP-4 (native-client+models).
// Debounced 200 ms (the last report in the window wins); identical reports are not re-sent; ids are de-duplicated
// and capped at the contract's 40. Views call `report(_:)` from `.onAppear` / scroll changes; the shell reports
// `.none` on collapse (`clear()`); after a reconnect the bridge calls `resend()` (the server forgot the viewport).

@MainActor
final class ViewportReporter {
    /// The contract's `familyIds` limit (src/contract/v1.ts Viewport).
    static let maxFamilies = 40

    private let send: (Viewport) -> Void
    private let debounce: Duration
    private var pending: Viewport?
    private(set) var lastSent: Viewport?
    private var task: Task<Void, Never>?

    init(debounce: Duration = .milliseconds(Int(Tokens.Timing.viewportDebounce * 1000)),
         send: @escaping (Viewport) -> Void) {
        self.debounce = debounce
        self.send = send
    }

    /// Schedules a report; the last one within the debounce window wins.
    func report(_ viewport: Viewport) {
        pending = Self.normalised(viewport)
        task?.cancel()
        task = Task { [weak self, debounce] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            self?.flushNow()
        }
    }

    /// Convenience for views: what a surface shows.
    func report(surface: ViewportSurface, familyIds: [String], expanded: String? = nil, cardRequestId: String? = nil,
                resultFamilyId: String? = nil) {
        report(Viewport(surface: surface, familyIds: familyIds, expanded: expanded, cardRequestId: cardRequestId,
                        resultFamilyId: resultFamilyId))
    }

    /// Nothing is visible any more (collapse to ears / dormant).
    func clear() { report(.none) }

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

    /// Order-preserving de-duplication and the 40-id cap.
    static func normalised(_ viewport: Viewport) -> Viewport {
        var seen: Set<String> = []
        var v = viewport
        v.familyIds = Array(viewport.familyIds.filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(maxFamilies))
        return v
    }
}
