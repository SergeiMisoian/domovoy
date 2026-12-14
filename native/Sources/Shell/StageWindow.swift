import AppKit
import SwiftUI

// SEAM: owned by WP-3 (native-window-shell).
// StageWindow (SPEC §3.4): one borderless non-activating panel sized ONCE to 720 × min(screen.h, 720), centred on the
// notch, top-aligned; only the Shape animates inside it. Click-through: the whole window ignores the mouse in D0–D2;
// in D3–D9 MouseRouter flips `ignoresMouseEvents` as the pointer crosses the visible shape (StageCoordinator).
// Keys: while key, every keyDown is matched by PHYSICAL key code (KeyRouter) before SwiftUI sees it — except while a
// text field has focus (letters type; Esc reaches the field's cancel and then the presenter's responders).

/// Borderless, non-activating panel at level statusBar + 1 (26): above status items, below pop-up menus (101).
final class StagePanel: NSPanel {
    /// The hover peek can cover the small hot zone. Give the same drag recognizer first refusal there.
    var onGrip: ((NSEvent) -> Bool)?
    var onEscape: (() -> Void)?
    /// Panel shortcuts outside the editor, including unsend while selecting a read-only message.
    var onKey: ((NSEvent) -> Bool)?
    var onKeyRelease: ((UInt16) -> Bool)?
    /// Right-click anywhere on the stage: the ⋯ menu (§5.1).
    var onRightClick: ((NSEvent) -> Void)?
    /// Became / resigned key (keyboard focus without activating the app).
    var onKeyChange: ((Bool) -> Void)?

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        StagePanel.applyFlags(self)
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = true
    }

    /// §3.4 flags shared by the stage and the hot zone.
    static func applyFlags(_ panel: NSPanel) {
        panel.isFloatingPanel = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // shadows are drawn in SwiftUI
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.isExcludedFromWindowsMenu = true
        // Best effort only (ScreenCaptureKit ignores it on macOS 15+); presenting mode is the real protection.
        panel.sharingType = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// A text view (SwiftUI TextField's field editor, TextEditor) has keyboard focus.
    var textInputFocused: Bool {
        guard let responder = firstResponder else { return false }
        return responder is NSTextView || responder is NSTextField
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        KeyRouter.performEdit(event, in: firstResponder) || super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            if onGrip?(event) == true { return }
        case .keyDown:
            let undoWhileSelecting = event.keyCode == KeyRouter.Code.z && KeyRouter.Modifiers(event.modifierFlags) == .command
                && (firstResponder as? NSTextView)?.isEditable == false
            if !textInputFocused || undoWhileSelecting, onKey?(event) == true { return }
        case .keyUp:
            if onKeyRelease?(event.keyCode) == true { return }
        case .rightMouseDown:
            if let onRightClick {
                onRightClick(event)
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == KeyRouter.Code.escape {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }

    override func becomeKey() {
        super.becomeKey()
        onKeyChange?(true)
    }

    override func resignKey() {
        super.resignKey()
        onKeyChange?(false)
    }
}

/// Buttons and chips act on the first click without the panel being key (§4.4 `acceptsFirstMouse`); the controller,
/// not SwiftUI, owns the window size.
final class StageHostingView: NSHostingView<AnyView> {
    required init(rootView: AnyView) {
        super.init(rootView: rootView)
        sizingOptions = []
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Hosts StageRoot in the stage panel for one screen.
@MainActor
final class StageWindowController {
    let panel: StagePanel
    private(set) var geometry: StageGeometry
    private let hosting: StageHostingView
    private var occlusion: NSObjectProtocol?
    private(set) var isShown = false

    init<Root: View>(geometry: StageGeometry, root: Root) {
        self.geometry = geometry
        panel = StagePanel(frame: geometry.stageFrame)
        hosting = StageHostingView(rootView: AnyView(root.environment(\.stageGeometry, geometry)))
        hosting.frame = CGRect(origin: .zero, size: geometry.stageFrame.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting
        occlusion = NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                           object: panel, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hosting.isHidden = !self.panel.occlusionState.contains(.visible)
            }
        }
    }

    /// Screens changed (debounced 300 ms): move / resize once, never during an animation.
    func update<Root: View>(geometry: StageGeometry, root: Root) {
        self.geometry = geometry
        panel.setFrame(geometry.stageFrame, display: false)
        hosting.rootView = AnyView(root.environment(\.stageGeometry, geometry))
    }

    /// D0–D2 pass the mouse through; D3–D9 take it only inside the visible shape (MouseRouter flips this).
    func setInteractive(_ interactive: Bool) {
        if panel.ignoresMouseEvents == interactive { panel.ignoresMouseEvents = !interactive }
    }

    func show() {
        isShown = true
        panel.orderFrontRegardless()
    }

    /// Lock / sleep: nothing is drawn (§4.13).
    func hide() {
        isShown = false
        relinquishKey()
        panel.orderOut(nil)
    }

    /// Key status only after a click or the hotkey; never `NSApp.activate` (SPEC §3.4, §5.2).
    func makeKey() {
        guard isShown, !panel.isKeyWindow else { return }
        panel.makeKey()
    }

    /// Give keyboard focus back to the frontmost app's key window: order the panel out and straight back in without
    /// making it key (the helper was never the active app, so focus returns where it was).
    func relinquishKey() {
        guard panel.isKeyWindow else { return }
        if panel.textInputFocused { panel.makeFirstResponder(nil) }
        panel.orderOut(nil)
        if isShown { panel.orderFrontRegardless() }
    }

    func close() {
        if let occlusion { NotificationCenter.default.removeObserver(occlusion) }
        occlusion = nil
        isShown = false
        panel.orderOut(nil)
    }
}
