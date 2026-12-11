import AppKit

// HotZoneWindow (SPEC §3.4): the input layer while dormant / compact. A small, invisible, always-interactive panel over
// the dead space — the notch rect plus the visible ears (current E) plus a 4 pt lip below (capsule mode: the capsule).
// It owns an NSTrackingArea (enter / exit / moved, activeAlways) for dwell, velocity and clicks, so NO global monitor
// is installed while dormant or compact. Resized instantly on every compact-width change. Owned by WP-3.

final class HotZonePanel: NSPanel {
    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        StagePanel.applyFlags(self)
        ignoresMouseEvents = false
        acceptsMouseMovedEvents = true
        // A nearly transparent fill: fully transparent pixels would let clicks fall through to the menu bar.
        backgroundColor = NSColor.black.withAlphaComponent(0.002)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Tracking-area view: pointer transitions and clicks, reported with global (AppKit) coordinates.
final class HotZoneView: NSView {
    var onPointer: ((CGPoint) -> Void)?
    var onClick: ((NSEvent) -> Void)?
    var onRightClick: ((NSEvent) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero,
                                  options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) { onPointer?(NSEvent.mouseLocation) }
    override func mouseMoved(with event: NSEvent) { onPointer?(NSEvent.mouseLocation) }
    override func mouseExited(with event: NSEvent) { onPointer?(NSEvent.mouseLocation) }
    override func mouseDown(with event: NSEvent) { onClick?(event) }
    override func rightMouseDown(with event: NSEvent) { onRightClick?(event) }
}

@MainActor
final class HotZoneWindowController {
    let panel: HotZonePanel
    let view: HotZoneView
    private(set) var frame: CGRect?
    private(set) var isShown = false
    /// The stage panel: the hot zone always sits right below it (same level 26), so a visible, interactive shape wins.
    weak var above: NSWindow?

    init() {
        panel = HotZonePanel(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view = HotZoneView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
    }

    /// nil hides the zone (capsule mode without a fact, lock / sleep).
    func setFrame(_ rect: CGRect?) {
        guard rect != frame || (rect != nil) != isShown else { return }
        frame = rect
        guard let rect, rect.width > 0, rect.height > 0 else {
            isShown = false
            panel.orderOut(nil)
            return
        }
        panel.setFrame(rect, display: false)
        if !isShown {
            isShown = true
            if let above, above.isVisible {
                panel.order(.below, relativeTo: above.windowNumber)
            } else {
                panel.orderFrontRegardless()
            }
        }
    }

    func hide() { setFrame(nil) }
}
