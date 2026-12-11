import AppKit
import SwiftUI

/// Borderless, non-activating panel above the menu bar.
/// Level statusBar+1 (26): above menu-bar items (24/25), below pop-up menus (101), so menus opened from
/// nearby status items still draw over it. Joins all Spaces, shows beside fullscreen apps, never in Cmd-Tab.
final class NotchPanel: NSPanel {
    /// Esc while key.
    var onEscape: (() -> Void)?
    /// Became / resigned key (keyboard focus without activating the app).
    var onKeyChange: ((Bool) -> Void)?

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false // shadows are drawn by SwiftUI inside the padding
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        animationBehavior = .none
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        isExcludedFromWindowsMenu = true
        // Keep thread titles out of screenshots / recordings where the system honours it
        // (ScreenCaptureKit on macOS 15+ ignores this; a redaction mode belongs to the design layer).
        sharingType = .none
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // kVK_Escape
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

/// Hosting view that takes the first click without the panel being key and reports pointer movement.
final class NotchHostingView: NSHostingView<NotchRootView> {
    var onPointer: (() -> Void)?
    private var trackingArea: NSTrackingArea?

    required init(rootView: NotchRootView) {
        super.init(rootView: rootView)
        sizingOptions = [] // the controller owns the window size, never SwiftUI
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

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

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onPointer?()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onPointer?()
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        onPointer?()
    }
}

/// One panel on one display: resolves its presentation from store + user intent + fullscreen, sizes the window
/// (grow first, shrink after the animation settles, so the drawn body never jumps), makes everything outside
/// the drawn body click-through, and turns hover into peek with enter/exit debounce.
@MainActor
final class NotchWindowController {
    let model: PanelModel
    let panel: NotchPanel
    private let store: AppStore
    private let hosting: NotchHostingView
    private let metrics: NotchMetrics

    private var settleTask: Task<Void, Never>?
    private var pendingSettle: (layout: PanelLayout, frame: CGRect, orderOut: Bool)?
    private var hoverTask: Task<Void, Never>?
    private var hoverTarget = false
    private var passthroughMonitor: Any?
    private var outsideClickMonitor: Any?
    /// Ordered in (tracked by us so the logic also runs headless).
    private(set) var isShown = false
    /// Ear width clamped to the free menu-bar gap (set by the coordinator; nil = metrics default).
    var earWidth: CGFloat?
    /// Never orders the panel on screen, installs no event monitors and ignores the real pointer
    /// (`--selftest` drives the controller logic this way).
    let headless: Bool

    var displayID: CGDirectDisplayID { model.geometry.screen.displayID }

    init(geometry: NotchGeometry, store: AppStore, actions: NotchActions, metrics: NotchMetrics = .standard,
         headless: Bool = false) {
        self.store = store
        self.metrics = metrics
        self.headless = headless
        let initial = PanelLayoutEngine.layout(.hidden, geometry: geometry, content: LayoutContent(), metrics: metrics)
        model = PanelModel(geometry: geometry, layout: initial)
        let frame = geometry.windowFrame(drawnSize: initial.drawnSize, padding: initial.padding)
        panel = NotchPanel(frame: frame)
        hosting = NotchHostingView(rootView: NotchRootView(store: store, panel: model, actions: actions))
        hosting.frame = CGRect(origin: .zero, size: frame.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        model.onIntent = { [weak self] intent in self?.handle(intent) }
        hosting.onPointer = { [weak self] in self?.pointerChanged() }
        panel.onEscape = { [weak self] in self?.escape() }
        panel.onKeyChange = { [weak self] key in self?.model.hasKeyFocus = key }
    }

    func close() {
        settleTask?.cancel()
        hoverTask?.cancel()
        removePassthroughMonitor()
        removeOutsideClickMonitor()
        panel.orderOut(nil)
        panel.close()
        isShown = false
    }

    // MARK: Inputs

    func update(geometry: NotchGeometry, earWidth: CGFloat?) {
        guard geometry != model.geometry || earWidth != self.earWidth else { return }
        model.geometry = geometry
        self.earWidth = earWidth
        refresh(force: true)
    }

    func setFullscreen(_ value: Bool) {
        guard value != model.isFullscreen else { return }
        model.isFullscreen = value
        if value, model.intent == .peek { model.intent = .none }
        refresh()
    }

    func toggleFromHotkey() {
        if model.intent.isExpanded {
            collapse()
        } else {
            if model.selectedInteractionId == nil, let pending = store.pendingInteractions.first {
                model.selectedInteractionId = pending.id
            }
            expand(.hotkey)
        }
    }

    var isExpanded: Bool { model.intent.isExpanded }

    // MARK: Presentation

    /// Re-resolve the presentation and apply the layout if it changed.
    func refresh(force: Bool = false) {
        if let id = model.selectedInteractionId, store.interactions[id] == nil {
            model.selectedInteractionId = nil // answered elsewhere
        }
        let input = PresentationInput(intent: model.intent, hasAmbient: store.hasAmbientContent,
                                      alert: store.alerts.current?.event.kind, fullscreen: model.isFullscreen)
        let presentation = PresentationResolver.resolve(input)
        let content = LayoutContent.make(store: store, panel: model, metrics: metrics)
        let layout = PanelLayoutEngine.layout(presentation, geometry: model.geometry, content: content,
                                              earWidth: earWidth, metrics: metrics)
        let floatingHidden = presentation == .hidden && !model.geometry.hasNotch
        guard force || layout != model.layout || (!isShown && !floatingHidden) else { return }
        apply(layout)
    }

    private func apply(_ layout: PanelLayout) {
        let geometry = model.geometry
        let target = geometry.windowFrame(drawnSize: layout.drawnSize, padding: layout.padding)
        // Floating capsules have no hover zone when hidden: get out of the way entirely.
        let orderOutWhenSettled = layout.presentation == .hidden && !geometry.hasNotch

        settleTask?.cancel()
        pendingSettle = nil
        if !isShown {
            setFrame(target)
            model.layout = layout
            if !orderOutWhenSettled { orderIn() }
        } else {
            // Grow now (the union keeps the old body in place), shrink after the spring settles.
            let current = panel.frame
            let grown = current.union(target)
            if grown != current { setFrame(grown) }
            model.layout = layout
            pendingSettle = (layout, target, orderOutWhenSettled)
            settleTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64((self?.metrics.settleDuration ?? 0.5) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.settleNow()
            }
        }

        if layout.presentation == .expanded || layout.presentation == .peek {
            installOutsideClickMonitor()
        } else {
            removeOutsideClickMonitor()
        }
        if layout.presentation != .expanded, model.hasKeyFocus { relinquishKey() }
        pointerChanged()
    }

    /// Finish a transition: shrink the window to the target (the body is already there).
    func settleNow() {
        settleTask?.cancel()
        guard let pending = pendingSettle else { return }
        pendingSettle = nil
        guard model.layout == pending.layout else { return }
        setFrame(pending.frame)
        if pending.orderOut { orderOut() }
        pointerChanged()
    }

    private func orderIn() {
        isShown = true
        if !headless { panel.orderFrontRegardless() }
    }

    private func orderOut() {
        isShown = false
        panel.orderOut(nil)
    }

    private func setFrame(_ frame: CGRect) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            panel.setFrame(frame, display: true, animate: false)
        }
    }

    // MARK: Intents

    func handle(_ intent: PanelIntent) {
        switch intent {
        case .expand(let source): expand(source)
        case .collapse: collapse()
        case .selectInteraction(let id):
            model.selectedInteractionId = id
            if let id, store.alerts.current?.event.interactionId == id { store.dismissAlert() }
            if id != nil, !model.intent.isExpanded { expand(.alert) } else { refresh() }
        case .dismissAlert:
            store.dismissAlert()
        case .togglePin:
            model.isPinned.toggle()
        }
    }

    /// Every expansion is a user action (click, hotkey, click on an alert), so the panel takes keyboard focus —
    /// without activating the app (non-activating panel). Hover never takes focus.
    func expand(_ source: ExpandSource) {
        model.intent = .expanded(source)
        refresh()
        if !headless { panel.makeKey() }
    }

    func collapse() {
        model.intent = .none
        model.selectedInteractionId = nil
        model.isPinned = false
        relinquishKey()
        refresh()
    }

    func escape() {
        if model.selectedInteractionId != nil {
            model.selectedInteractionId = nil
            refresh()
        } else {
            collapse()
        }
    }

    /// Give keyboard focus back to the frontmost app's key window: order the panel out and straight back in
    /// without making it key (it was never the active app, so focus returns to the previous key window).
    private func relinquishKey() {
        guard panel.isKeyWindow, !headless else { return }
        panel.orderOut(nil)
        panel.orderFrontRegardless()
        model.hasKeyFocus = false
    }

    // MARK: Pointer: click-through and hover

    /// Global pointer position → inside the drawn body (hit area)? Everything else in the window is click-through.
    func bodyContains(_ point: CGPoint) -> Bool {
        let frame = panel.frame
        guard frame.contains(point) else { return false }
        if model.layout.presentation == .hidden { return model.geometry.hasNotch } // whole window = notch hover zone
        let local = CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y) // SwiftUI coordinates (y down)
        return model.layout.shape.contains(local, in: CGRect(origin: .zero, size: frame.size))
    }

    /// Re-evaluate pointer state: toggles click-through for the transparent margins and drives hover.
    func pointerChanged() {
        guard !headless else { return }
        let point = NSEvent.mouseLocation
        let insideWindow = isShown && panel.frame.contains(point)
        let insideBody = insideWindow && bodyContains(point)
        let passThrough = insideWindow && !insideBody
        if panel.ignoresMouseEvents != passThrough { panel.ignoresMouseEvents = passThrough }
        // While the window ignores the mouse it gets no tracking events: watch globally until the pointer
        // re-enters the body or leaves the window.
        if passThrough { installPassthroughMonitor() } else { removePassthroughMonitor() }
        setHoverTarget(insideBody)
    }

    private func installPassthroughMonitor() {
        guard passthroughMonitor == nil else { return }
        passthroughMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerChanged() }
        }
    }

    private func removePassthroughMonitor() {
        if let passthroughMonitor { NSEvent.removeMonitor(passthroughMonitor) }
        passthroughMonitor = nil
    }

    private func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil, !headless else { return }
        // Global monitors only see clicks in other apps' windows, i.e. outside this panel.
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.outsideClick() }
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor { NSEvent.removeMonitor(outsideClickMonitor) }
        outsideClickMonitor = nil
    }

    private func outsideClick() {
        guard !model.isPinned else { return }
        if model.intent != .none { collapse() }
    }

    /// Enter: open after `hoverOpenDelay`. Exit: close after `hoverCloseDelay`. Transitions only.
    private func setHoverTarget(_ inside: Bool) {
        guard inside != hoverTarget else { return }
        hoverTarget = inside
        hoverTask?.cancel()
        let delay = inside ? metrics.hoverOpenDelay : metrics.hoverCloseDelay
        hoverTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled, self.hoverTarget == inside else { return }
            self.commitHover(inside)
        }
    }

    private func commitHover(_ inside: Bool) {
        model.isHovering = inside
        let presentation = model.layout.presentation
        if inside {
            if presentation == .alert { store.pauseAlert() }
            if model.intent == .none, presentation != .alert, store.settings.hoverToOpen, !model.isFullscreen {
                model.intent = .peek
            }
        } else {
            if presentation == .alert { store.resumeAlert() }
            // Hover peeks fold when the pointer leaves; an expanded panel stays until an outside click, Esc or
            // the hotkey (reading a long card must not depend on where the mouse rests).
            if model.intent == .peek { model.intent = .none }
        }
        refresh()
    }
}

/// Owns one controller per selected display, hotkey routing, and screen / fullscreen observation.
@MainActor
final class PanelCoordinator {
    private let store: AppStore
    private let actions: NotchActions
    private let metrics: NotchMetrics
    private var controllers: [CGDirectDisplayID: NotchWindowController] = [:]
    private let fullscreen = FullscreenDetector()
    private var screenObserver: NSObjectProtocol?
    private var policy: DisplayPolicy

    init(store: AppStore, actions: NotchActions, metrics: NotchMetrics = .standard) {
        self.store = store
        self.actions = actions
        self.metrics = metrics
        policy = store.settings.display
    }

    func start() {
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rebuild() }
            }
        fullscreen.onChange = { [weak self] displays in
            guard let self else { return }
            for (id, controller) in self.controllers { controller.setFullscreen(displays.contains(id)) }
        }
        fullscreen.start()
        actions.onCollapse = { [weak self] in self?.collapseAll() }
        rebuild()
    }

    func stop() {
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        fullscreen.stop()
        controllers.values.forEach { $0.close() }
        controllers.removeAll()
    }

    /// Store changed: re-resolve every panel.
    func refreshAll() {
        if store.settings.display != policy {
            policy = store.settings.display
            rebuild()
            return
        }
        controllers.values.forEach { $0.refresh() }
    }

    /// Screens or display policy changed: create / update / close controllers.
    func rebuild() {
        let screens = ScreenInfo.current()
        let selected = ScreenSelection.select(screens, policy: store.settings.display)
        let windows = WindowList.onScreen()
        let primaryHeight = screens.first { $0.isPrimary }?.frame.height ?? 0
        let wanted = Set(selected.map(\.displayID))
        for (id, controller) in controllers where !wanted.contains(id) {
            controller.close()
            controllers[id] = nil
        }
        for screen in selected {
            let geometry = NotchGeometry(screen: screen, metrics: metrics)
            let gaps = MenuBarProbe.freeGaps(geometry: geometry, windows: windows, primaryHeight: primaryHeight,
                                             ownPID: getpid())
            let ear = geometry.maxEarWidth(desired: metrics.earWidth, freeGapRight: gaps.right, freeGapLeft: gaps.left,
                                           clearance: metrics.statusItemClearance, minimum: metrics.minEarWidth)
            if let existing = controllers[screen.displayID] {
                existing.update(geometry: geometry, earWidth: ear)
            } else {
                let controller = NotchWindowController(geometry: geometry, store: store, actions: actions,
                                                       metrics: metrics)
                controller.earWidth = ear
                controllers[screen.displayID] = controller
                controller.setFullscreen(fullscreen.displays.contains(screen.displayID))
                controller.refresh(force: true)
            }
        }
        Log.info("panels: \(controllers.count) display(s), policy \(store.settings.display.rawValue)")
    }

    /// Hotkey: toggle the panel on the display under the pointer (else the first one).
    func toggleFromHotkey() {
        if let open = controllers.values.first(where: { $0.isExpanded }) {
            open.collapse()
            return
        }
        let mouse = NSEvent.mouseLocation
        let target = controllers.values.first { $0.model.geometry.screen.frame.contains(mouse) }
            ?? controllers.values.first
        target?.toggleFromHotkey()
    }

    func collapseAll() {
        controllers.values.forEach { $0.collapse() }
    }
}
