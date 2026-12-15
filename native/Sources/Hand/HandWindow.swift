import AppKit

/// A normal window behind our own panels. Never read window titles, even while aiming.
struct HandWindow: Equatable, Sendable {
    let pid: pid_t
    let number: CGWindowID
    let frame: CGRect
    let app: String

    static func at(_ point: CGPoint, in windows: [WindowSample], ownPID: pid_t, primaryHeight: CGFloat) -> Self? {
        let cg = CGPoint(x: point.x, y: primaryHeight - point.y)
        guard let win = windows.first(where: { $0.pid != ownPID && $0.layer >= 0 && $0.bounds.contains(cg) }),
              win.layer == 0, win.number != 0, win.pid > 0 else { return nil }
        return Self(pid: win.pid, number: win.number, frame: WindowList.toCG(win.bounds, primaryHeight: primaryHeight),
                    app: win.owner)
    }

    @MainActor
    static func live(at point: CGPoint, windows: [WindowSample] = WindowList.onScreen()) -> Self? {
        guard let primary = NSScreen.screens.first else { return nil }
        return at(point, in: windows, ownPID: getpid(), primaryHeight: primary.frame.maxY)
    }

    /// A window-only filter can reveal pixels behind a different window. Reject overlapping selections.
    @MainActor static func clear(_ area: CGRect, on window: HandWindow) -> Bool {
        guard let height = NSScreen.screens.first?.frame.maxY else { return false }
        return window.uncovered(area, windows: WindowList.onScreen(), ownPID: getpid(), primaryHeight: height)
    }

    func uncovered(_ area: CGRect, windows: [WindowSample], ownPID: pid_t, primaryHeight: CGFloat) -> Bool {
        guard frame.contains(area), !area.isEmpty else { return false }
        let rect = WindowList.toCG(area, primaryHeight: primaryHeight)
        guard let front = windows.first(where: {
            $0.pid != ownPID && $0.layer >= 0 && $0.bounds.intersects(rect)
        }) else { return false }
        return front.pid == pid && front.number == number && front.layer == 0 &&
            WindowList.toCG(front.bounds, primaryHeight: primaryHeight) == frame
    }
}

/// The outline on one display. A single accessibility element can span more than one screen.
struct HandOutline {
    let window: HandWindow
    let screen: ScreenInfo
    var hit: HandHit?

    var area: CGRect { (hit?.bounds ?? window.frame).intersection(screen.visibleFrame) }

    func contains(_ point: CGPoint, window: HandWindow?, screen: ScreenInfo?) -> Bool {
        self.window == window && self.screen == screen && area.contains(point)
    }
}

enum HandLayout {
    /// Prefer the nearest gap below or above the selection. On small displays fall back to a clamped frame.
    static func card(near p: CGPoint, avoiding target: CGRect, visible: CGRect, expanded: Bool = false) -> CGRect {
        let safe = visible.insetBy(dx: 10, dy: 10)
        let w = min(Tokens.Hand.frame.width, safe.width)
        let h = min(expanded ? Tokens.Hand.expandedHeight : Tokens.Hand.frame.height, safe.height)
        func fit(_ x: CGFloat, _ y: CGFloat) -> CGRect {
            CGRect(x: max(safe.minX, min(x, safe.maxX - w)), y: max(safe.minY, min(y, safe.maxY - h)),
                   width: w, height: h).integral
        }
        let x = p.x - w * 0.36, y = p.y - h * 0.6
        let candidates = [fit(x, target.minY - 14 - h), fit(x, target.maxY + 14),
                          fit(target.maxX + 14, y), fit(target.minX - 14 - w, y)]
        if let clear = candidates.first(where: { !$0.intersects(target.insetBy(dx: -4, dy: -4)) }) { return clear }
        // A large text area may consume the full display. Keep at least the indicated line in view.
        let adjacent = [fit(x, p.y - 20 - h), fit(x, p.y + 20), fit(p.x + 20, y), fit(p.x - 20 - w, y)]
        let visiblePoint = (candidates + adjacent).filter { !$0.insetBy(dx: -10, dy: -10).contains(p) }
        return visiblePoint.min { a, b in
            let s = a.intersection(target), t = b.intersection(target)
            return s.width * s.height < t.width * t.height
        } ?? candidates[0]
    }

    static func area(from start: CGPoint, to end: CGPoint, within box: CGRect) -> CGRect? {
        let selection = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                               width: abs(end.x - start.x), height: abs(end.y - start.y)).intersection(box)
        guard selection.width >= 12, selection.height >= 10 else { return nil }
        return selection
    }
}
