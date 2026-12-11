import AppKit
import SwiftUI

// SEAM: owned by WP-3 (native-window-shell) — implement here.
// StageWindow (SPEC §3.4): one borderless non-activating panel sized ONCE to 720 × min(screen.h, 720), centred on the
// notch, top-aligned; only the Shape animates inside it. WP-0 kept the foundation's panel flags and a minimal
// controller so the supervised mode shows the stage. TODO(WP-3): HotZoneWindow (tracking area; no global monitors
// while dormant / compact), MouseRouter (dwell 150 ms, velocity gate, grace 350 ms, outside click), click-through
// outside the visible shape, KeyRouter wiring in keyDown, capsule placement, occlusion / lock pauses.

/// Borderless, non-activating panel at level statusBar + 1 (26): above status items, below pop-up menus (101).
final class StagePanel: NSPanel {
    var onEscape: (() -> Void)?
    var onKey: ((NSEvent) -> Bool)?

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false // shadows are drawn in SwiftUI
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        isExcludedFromWindowsMenu = true
        // Best effort only (ScreenCaptureKit ignores it on macOS 15+); presenting mode is the real protection.
        sharingType = .none
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if onKey?(event) == true { return }
        if event.keyCode == KeyRouter.Code.escape {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }
}

/// Hosts StageRoot in the stage panel for one screen.
@MainActor
final class StageWindowController {
    let panel: StagePanel
    private(set) var geometry: StageGeometry
    private let hosting: NSHostingView<AnyView>

    init<Root: View>(geometry: StageGeometry, root: Root) {
        self.geometry = geometry
        panel = StagePanel(frame: geometry.stageFrame)
        hosting = NSHostingView(rootView: AnyView(root.environment(\.stageGeometry, geometry)))
        hosting.frame = CGRect(origin: .zero, size: geometry.stageFrame.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
    }

    func update<Root: View>(geometry: StageGeometry, root: Root) {
        self.geometry = geometry
        panel.setFrame(geometry.stageFrame, display: false)
        hosting.rootView = AnyView(root.environment(\.stageGeometry, geometry))
    }

    /// D0–D2 pass the mouse through; D3–D9 take it (WP-3 refines this to the visible shape only).
    func setInteractive(_ interactive: Bool) {
        panel.ignoresMouseEvents = !interactive
    }

    func show() {
        panel.orderFrontRegardless()
    }

    /// Key status only after a click or the hotkey; never `NSApp.activate` (SPEC §3.4, §5.2).
    func makeKey() {
        panel.makeKey()
    }

    func close() {
        panel.orderOut(nil)
    }
}
