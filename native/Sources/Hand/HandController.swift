import AppKit
import SwiftUI

/// Owns the temporary surfaces and the event monitor for a single drag. Never watches other apps while idle.
@MainActor
final class HandController {
    private let overlay = HandOverlay()
    private let store: Store
    private let presenter: Presenter
    private var drag: HandDrag?
    private var origin: CGPoint = .zero
    private var lastWindowRead: TimeInterval = 0
    private var windows: [WindowSample] = []
    private var anchor: (CGPoint, HandWindow)?
    private var area: CGRect?
    private var access: HandAccess?
    private var local: Any?
    private var outside: Any?
    private var watchdog: Timer?
    private var probe: Task<Void, Never>?
    private var panel: HandPanel?
    private var selection: HandPanel?
    private var session: HandSession?
    var tracking: Bool { drag != nil }
    var onArm: () -> Void = {}
    var onRelease: () -> Void = {}

    init(store: Store, presenter: Presenter) {
        self.store = store
        self.presenter = presenter
    }

    var allowed: Bool {
        store.hasLiveSnapshot && !store.presenting && !presenter.away && !presenter.mode.isOpened
    }

    /// Local shortcut in the existing keyboard-armed panel. No additional global hotkey registration.
    func openAtPointer() {
        let point = NSEvent.mouseLocation
        guard store.hasLiveSnapshot, !store.presenting, !presenter.away, presenter.mode.isOpened,
              let target = HandWindow.live(at: point), let primary = NSScreen.screens.first,
              let screen = ScreenInfo.current().first(where: { $0.frame.containsScreenPoint(point) }) else { return }
        dismiss()
        presenter.forceCollapse()
        guard allowed else { return }
        drop(at: point, target: target, screen: screen,
             access: HandAccess(primaryHeight: primary.frame.maxY), region: nil)
    }

    /// Shared by the compact hot zone and the hover peek's frontmost SwiftUI panel.
    func begin(_ event: NSEvent, point: CGPoint, geometry: StageGeometry) -> Bool {
        guard allowed, !event.modifierFlags.contains(.command),
              presenter.mode.isCompact || presenter.mode == .peek,
              HandDrag.canStart(at: point, in: geometry) else { return false }
        dismiss()
        drag = HandDrag(start: point, in: geometry)
        origin = HandDrag.origin(in: geometry)
        access = HandAccess(primaryHeight: NSScreen.screens.first?.frame.maxY ?? geometry.screen.frame.maxY)
        local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp, .keyDown, .flagsChanged, .rightMouseDown]) { [weak self] e in
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.tracking else { return false }
                switch e.type {
                case .keyDown:
                    if e.keyCode == KeyRouter.Code.escape { self.dismiss(); return true }
                case .rightMouseDown:
                    self.dismiss()
                    return true
                case .leftMouseDragged, .leftMouseUp, .flagsChanged:
                    let pt = e.type == .flagsChanged ? NSEvent.mouseLocation :
                        (e.window?.convertPoint(toScreen: e.locationInWindow) ?? NSEvent.mouseLocation)
                    self.move(to: pt, shift: e.modifierFlags.contains(.shift), release: e.type == .leftMouseUp)
                    if e.type != .flagsChanged { return true }
                default: break
                }
                return false
            }
            return consumed ? nil : e
        }
        // Recover if a Space change or another application swallows mouse-up.
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                if NSEvent.pressedMouseButtons & 1 == 0 { self?.dismiss() }
            }
        }
        return true
    }

    private func move(to point: CGPoint, shift: Bool, release: Bool) {
        guard allowed, var gesture = drag, let access else { dismiss(); return }
        let wasDragging = gesture.dragging
        gesture.move(to: point)
        drag = gesture
        guard gesture.dragging else {
            if release {
                endDrag(animated: false)
                presenter.clickCompact(.hero)
            }
            return
        }
        if !wasDragging { onArm() }
        let now = ProcessInfo.processInfo.systemUptime
        if release || now - lastWindowRead > 0.15 {
            windows = WindowList.onScreen()
            lastWindowRead = now
        }
        let onGrip = HandDrag.canStart(at: point, in: gesture.geometry)
        let target = onGrip ? nil : HandWindow.live(at: point, windows: windows)
        if !shift && !release { anchor = nil }
        if shift, anchor == nil, let target { anchor = (point, target) }
        area = nil
        if let (start, window) = anchor, target == window {
            area = HandLayout.area(from: start, to: point, within: window.frame)
        }
        probe?.cancel()
        if release {
            let region = area
            let validArea = anchor == nil || region != nil
            endDrag(animated: target != nil && validArea)
            guard let target, validArea, let screen = ScreenInfo.current().first(where: { $0.frame.containsScreenPoint(point) }) else { return }
            let clipped = region?.intersection(screen.frame)
            drop(at: point, target: target, screen: screen, access: access, region: clipped)
            return
        }

        let reduced = presenter.reduceMotion
        let label = target.map { window in
            area == nil ? Strings.text("hand.refine", lang: store.lang) + " · " + window.app : window.app
        }
        overlay.update(origin: origin, pointer: point, target: area ?? target?.frame, label: label,
                       precise: area != nil, reduceMotion: reduced)
        guard anchor == nil, let target, AXIsProcessTrusted() else { return }
        // Avoid sending accessibility messages for every pixel crossed.
        probe = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 85_000_000) } catch { return }
            let hit = await access.inspect(point, window: target, read: false)
            guard !Task.isCancelled, let self, self.tracking, self.allowed else { return }
            if hit.blocked {
                self.overlay.update(origin: self.origin, pointer: point, target: target.frame,
                                    label: "⊘ " + Strings.text("hand.protected", lang: self.store.lang),
                                    precise: false, reduceMotion: reduced)
                return
            }
            guard let rect = hit.bounds else { return }
            self.overlay.update(origin: self.origin, pointer: point, target: rect, label: target.app,
                                precise: true, reduceMotion: reduced)
        }
    }

    private func endDrag(animated: Bool) {
        if let local { NSEvent.removeMonitor(local) }
        local = nil
        watchdog?.invalidate()
        watchdog = nil
        anchor = nil
        access = nil
        area = nil
        windows = []
        lastWindowRead = 0
        let active = tracking
        drag = nil
        overlay.hide(animated: animated)
        if active { onRelease() }
    }

    private func drop(at point: CGPoint, target: HandWindow, screen: ScreenInfo, access: HandAccess, region: CGRect?) {
        probe = Task { [weak self] in
            let hit = await access.inspect(point, window: target, read: region == nil)
            guard let self, !Task.isCancelled, self.allowed, HandWindow.live(at: point) == target else { return }
            let model = HandSession(window: target, point: point, screen: screen, access: access, hit: hit, lang: self.store.lang)
            model.allowed = { [weak self] in self?.allowed == true }
            model.close = { [weak self] in self?.dismiss() }
            model.selectArea = { [weak self] in self?.chooseArea() }
            self.session = model
            let box = region ?? hit.bounds ?? CGRect(x: point.x - 18, y: point.y - 12, width: 36, height: 24)
            self.show(model, near: point, avoiding: box)
            if let region, !model.blocked {
                if CGPreflightScreenCaptureAccess() { model.read(region) }
                else { model.region = region }
            }
        }
    }

    private func show(_ model: HandSession, near point: CGPoint, avoiding box: CGRect) {
        let frame = HandLayout.card(near: point, avoiding: box, visible: model.screen.visibleFrame)
        let window = HandPanel(frame: frame)
        let host = NSHostingView(rootView: HandCard(model: model))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        window.contentView = host
        window.onCancel = model.close
        panel = window
        window.orderFrontRegardless()
        window.makeKey()
        if outside == nil {
            outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let model = self.session else { return }
                    if self.selection != nil || (!model.busy && model.phase == .ready && model.instruction.isEmpty) {
                        self.dismiss()
                    }
                }
            }
        }
    }

    private func chooseArea() {
        guard allowed, let model = session, !model.blocked, !model.busy, selection == nil else { return }
        guard HandWindow.live(at: model.point) == model.window else {
            model.notice = model.t("changed")
            return
        }
        let bounds = model.screen.visibleFrame.intersection(model.window.frame)
        guard !bounds.isEmpty else { return }
        let selector = HandPanel(frame: bounds)
        selector.hasShadow = false
        let view = HandArea(frame: CGRect(origin: .zero, size: bounds.size))
        view.hint = model.t("hint")
        selector.contentView = view
        selector.onCancel = { [weak view] in view?.finished(nil) }
        view.finished = { [weak self, weak model] rect in
            guard let self, let model, self.selection != nil else { return }
            self.selection?.orderOut(nil)
            self.selection = nil
            guard self.allowed else { self.dismiss(); return }
            guard let rect else { self.panel?.orderFrontRegardless(); self.panel?.makeKey(); return }
            let center = CGPoint(x: rect.midX, y: rect.midY)
            self.show(model, near: center, avoiding: rect)
            model.read(rect)
        }
        panel?.orderOut(nil)
        selection = selector
        selector.orderFrontRegardless()
        selector.makeKey()
        selector.makeFirstResponder(view)
    }

    func dismiss() {
        probe?.cancel()
        probe = nil
        if let outside { NSEvent.removeMonitor(outside) }
        outside = nil
        session?.cancel()
        session = nil
        selection?.orderOut(nil)
        selection = nil
        panel?.orderOut(nil)
        panel = nil
        endDrag(animated: false)
    }
}
