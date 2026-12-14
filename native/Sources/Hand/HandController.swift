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
    private var outline: HandOutline?
    private var access: HandAccess?
    private var local: Any?
    private var outside: Any?
    private var watchdog: Timer?
    private var probe: Task<Void, Never>?
    private var panel: HandPanel?
    private var selectors: [HandPanel] = []
    private var session: HandSession?
    private var jobs: [HandSession] = []
    var call: HandCall = { _ in throw URLError(.notConnectedToInternet) }
    var tracking: Bool { drag != nil }
    var onArm: () -> Void = {}
    var onRelease: () -> Void = {}

    init(store: Store, presenter: Presenter) {
        self.store = store
        self.presenter = presenter
    }

    var connected: Bool { store.hasLiveSnapshot && !store.presenting && !presenter.away }
    var allowed: Bool { connected && !presenter.mode.isOpened }

    /// Local shortcut in the existing keyboard-armed panel. No additional global hotkey registration.
    func openAtPointer() {
        let point = NSEvent.mouseLocation
        guard store.hasLiveSnapshot, !store.presenting, !presenter.away, presenter.mode.isOpened,
              let target = HandWindow.live(at: point), let primary = NSScreen.screens.first,
              let screen = ScreenInfo.current().first(where: { $0.frame.containsScreenPoint(point) }) else { return }
        guard session?.phase != .sending else { return }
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
        if session?.busy == true || session?.editing != nil || !selectors.isEmpty { return true }
        if event.modifierFlags.contains(.option), let last = jobs.last {
            if session?.phase == .ready { return true }
            dismiss()
            restore(last, focus: true)
            return true
        }
        if let draft = session, draft.phase == .ready,
           !draft.frames.isEmpty || !draft.instruction.isEmpty {
            guard draft.canAdd else { return true }
            panel?.orderOut(nil)
        } else { dismiss() }
        drag = HandDrag(start: point, in: geometry)
        origin = HandDrag.origin(in: geometry)
        access = HandAccess(primaryHeight: NSScreen.screens.first?.frame.maxY ?? geometry.screen.frame.maxY)
        local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDragged, .leftMouseUp, .keyDown, .flagsChanged, .rightMouseDown]) { [weak self] e in
            let consumed = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.tracking else { return false }
                switch e.type {
                case .keyDown:
                    if e.keyCode == KeyRouter.Code.escape { self.abortDrag(); return true }
                case .rightMouseDown:
                    self.abortDrag()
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
                if NSEvent.pressedMouseButtons & 1 == 0 { self?.abortDrag() }
            }
        }
        return true
    }

    private func abortDrag() {
        endDrag(animated: false)
        panel?.orderFrontRegardless()
        panel?.makeKey()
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
        let screen = ScreenInfo.current().first { $0.frame.containsScreenPoint(point) }
        // Mouse-up can arrive before the last drag event. Only accept the part actually shown.
        let inside = outline?.contains(point, window: target, screen: screen) == true
        if release, anchor == nil, !shift, !inside {
            abortDrag()
            return
        }
        let marked = inside && !shift ? outline?.hit : nil
        if !shift && !release { anchor = nil }
        if shift, anchor == nil, let target { anchor = (point, target) }
        area = nil
        if let (start, window) = anchor, target == window {
            area = HandLayout.area(from: start, to: point, within: window.frame)
        }
        probe?.cancel()
        if release {
            let region = area
            let validArea = region != nil || (anchor == nil && !shift)
            endDrag(animated: target != nil && validArea)
            guard let target, validArea, let screen,
                  region.map({ screen.frame.contains($0) }) ?? true else { abortDrag(); return }
            drop(at: point, target: target, screen: screen, access: access, region: region, marked: marked)
            return
        }

        let reduced = presenter.reduceMotion
        let label = target.map { window in
            area == nil ? Strings.text("hand.refine", lang: store.lang) + " · " + window.app : window.app
        }
        if let target, let screen { outline = HandOutline(window: target, screen: screen, hit: marked) }
        else { outline = nil }
        overlay.update(origin: origin, pointer: point, target: area ?? outline?.area, label: label,
                       precise: area != nil || marked?.bounds != nil, reduceMotion: reduced)
        guard anchor == nil, let target, outline != nil, AXIsProcessTrusted() else { return }
        // Avoid sending accessibility messages for every pixel crossed.
        probe = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 85_000_000) } catch { return }
            let hit = await access.inspect(point, window: target)
            guard !Task.isCancelled, let self, self.tracking, self.allowed else { return }
            self.outline?.hit = hit
            if hit.blocked {
                self.overlay.update(origin: self.origin, pointer: point, target: target.frame,
                                    label: "⊘ " + Strings.text("hand.protected", lang: self.store.lang),
                                    precise: false, reduceMotion: reduced)
                return
            }
            self.overlay.update(origin: self.origin, pointer: point, target: self.outline?.area,
                                label: hit.bounds == nil ? label : target.app, precise: hit.bounds != nil, reduceMotion: reduced)
        }
    }

    private func endDrag(animated: Bool) {
        if let local { NSEvent.removeMonitor(local) }
        local = nil
        watchdog?.invalidate()
        watchdog = nil
        anchor = nil
        outline = nil
        access = nil
        area = nil
        windows = []
        lastWindowRead = 0
        let active = tracking
        drag = nil
        overlay.hide(animated: animated)
        if active { onRelease() }
    }

    private func drop(at point: CGPoint, target: HandWindow, screen: ScreenInfo, access: HandAccess, region: CGRect?, marked: HandHit? = nil) {
        probe = Task { [weak self] in
            let current = await access.inspect(point, window: target, prepareInsert: region == nil && self?.session == nil)
            guard let self, !Task.isCancelled, self.allowed else { return }
            guard HandWindow.live(at: point) == target else { self.abortDrag(); return }
            let hit = current.preservingOutline(marked)
            let box = region ?? HandOutline(window: target, screen: screen, hit: hit).area
            // A quick release can beat the debounced probe. Confirm the final, narrower outline before capture.
            if region == nil, marked?.bounds == nil, hit.bounds != nil, !hit.blocked {
                self.overlay.update(origin: self.origin, pointer: point, target: box, label: target.app,
                                    precise: true, reduceMotion: self.presenter.reduceMotion)
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                self.overlay.hide(animated: true)
                guard self.allowed else { return }
                guard HandWindow.live(at: point) == target else { self.abortDrag(); return }
            }
            let selection = HandRegion(area: box, window: target, screen: screen, automaticPoint: region == nil ? point : nil)
            if let draft = self.session {
                self.show(draft, near: point, avoiding: box, display: screen)
                guard !hit.blocked else { draft.rejectProtected(); return }
                draft.read(selection)
                return
            }
            let model = HandSession(window: target, point: point, screen: screen, access: access, hit: hit,
                                    lang: self.store.lang, call: self.call)
            self.bind(model)
            self.show(model, near: point, avoiding: box)
            guard !model.blocked else { return }
            model.route.reload()
            model.read(selection, promptForAccess: false)
        }
    }

    private func bind(_ model: HandSession) {
        model.allowed = { [weak self] in self?.allowed == true }
        model.close = { [weak self, weak model] in
            guard let self, let model, self.session === model else { return }
            if model.editing != nil { model.editing = nil; return }
            guard model.phase != .sending else { return }
            self.dismiss()
        }
        model.selectArea = { [weak self] in self?.chooseArea() }
        model.open = { [weak self] id in
            guard let self, self.allowed else { return }
            self.dismiss()
            self.presenter.openInBb(id)
        }
        model.accepted = { [weak self, weak model] in
            guard let self, let model, self.connected else { return }
            self.jobs.append(model)
            if self.jobs.count > 12 { self.jobs.removeFirst().cancel() }
        }
        model.finished = { [weak self, weak model] in
            guard let self, let model, self.allowed, self.session == nil, !self.tracking,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == model.window.pid,
                  HandWindow.live(at: model.point) == model.window else { return }
            self.restore(model, focus: false)
        }
    }

    func changed(_ id: String) {
        guard connected else { return }
        jobs.first { $0.receipt == id }?.refreshResult()
    }

    func restoreLatest() {
        guard connected, let latest = jobs.last else { return }
        if presenter.mode.isOpened { presenter.forceCollapse() }
        guard allowed else { return }
        restore(latest, focus: true)
    }

    private func restore(_ model: HandSession, focus: Bool) {
        guard allowed, let display = ScreenInfo.current().first(where: { $0.displayID == model.screen.displayID })
                ?? ScreenInfo.current().first else { return }
        let box = CGRect(x: model.point.x - 18, y: model.point.y - 12, width: 36, height: 24)
        show(model, near: model.point, avoiding: box, display: display, focus: focus)
    }

    private func show(_ model: HandSession, near point: CGPoint, avoiding box: CGRect,
                      display: ScreenInfo? = nil, focus: Bool = true) {
        panel?.orderOut(nil)
        session = model
        let frame = HandLayout.card(near: point, avoiding: box, visible: (display ?? model.screen).visibleFrame)
        let window = HandPanel(frame: frame)
        let host = NSHostingView(rootView: HandCard(model: model))
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        window.contentView = host
        window.onCancel = model.close
        window.onRun = { [weak model] in model?.start() }
        panel = window
        window.orderFrontRegardless()
        if focus { window.makeKey() }
        if outside == nil {
            outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let model = self.session else { return }
                    if model.phase == .tracking || model.phase == .result ||
                        (model.phase == .ready && model.frames.isEmpty && model.instruction.isEmpty && model.region == nil) {
                        self.dismiss()
                    }
                }
            }
        }
    }

    private func chooseArea() {
        guard allowed, let model = session, model.canAdd, selectors.isEmpty else { return }
        panel?.orderOut(nil)
        for screen in ScreenInfo.current() {
            let bounds = screen.visibleFrame
            let selector = HandPanel(frame: bounds)
            selector.hasShadow = false
            let view = HandArea(frame: CGRect(origin: .zero, size: bounds.size))
            view.hint = model.t("hint")
            selector.contentView = view
            selector.onCancel = { [weak view] in view?.finished(nil) }
            view.finished = { [weak self, weak model] rect in
                guard let self, let model, !self.selectors.isEmpty else { return }
                self.hideSelectors()
                guard self.allowed else { self.dismiss(); return }
                guard let rect else { self.panel?.orderFrontRegardless(); self.panel?.makeKey(); return }
                let center = CGPoint(x: rect.midX, y: rect.midY)
                self.show(model, near: center, avoiding: rect, display: screen)
                guard let target = HandWindow.live(at: center) else { model.notice = model.t("moved"); return }
                model.read(HandRegion(area: rect, window: target, screen: screen, automaticPoint: nil))
            }
            selectors.append(selector)
            selector.orderFrontRegardless()
            if screen.displayID == model.screen.displayID { selector.makeKey() }
            selector.makeFirstResponder(view)
        }
    }

    private func hideSelectors() {
        for selector in selectors { selector.orderOut(nil) }
        selectors = []
    }

    func reset() {
        for job in jobs { job.cancel() }
        jobs = []
        dismiss()
    }

    func dismiss() {
        probe?.cancel()
        probe = nil
        if let outside { NSEvent.removeMonitor(outside) }
        outside = nil
        if let model = session, model.receipt == nil { model.cancel() }
        session = nil
        hideSelectors()
        panel?.orderOut(nil)
        panel = nil
        endDrag(animated: false)
    }
}
