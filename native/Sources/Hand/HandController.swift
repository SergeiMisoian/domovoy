import AppKit
import SwiftUI

/// Owns the temporary surfaces and the event monitor for a single drag. Never watches other apps while idle.
@MainActor
final class HandController {
    private let overlay = HandOverlay()
    private var character = IslandCharacter.mario
    private let store: Store
    private let presenter: Presenter
    private var drag: HandDrag?
    private var origin: CGPoint = .zero
    private var lastWindowRead: TimeInterval = 0
    private var windows: [WindowSample] = []
    private var anchor: (CGPoint, HandWindow)?
    private var shownArea: CGRect?
    private var aim: HandAim?
    private var screens: [ScreenInfo] = []
    private var access: HandAccess?
    private var local: Any?
    private var outside: Any?
    private var watchdog: Timer?
    private var probe: Task<Void, Never>?
    private var nextInspection: TimeInterval = 0
    private var pendingDrop: Task<Void, Never>?
    private var panel: HandPanel?
    private var selectors: [HandPanel] = []
    private var session: HandSession?
    private var jobs: [HandSession] = []
    var call: HandCall = { _ in throw URLError(.notConnectedToInternet) }
    var tracking: Bool { drag != nil || local != nil }
    var onArm: () -> Void = {}
    var onRelease: () -> Void = {}

    init(store: Store, presenter: Presenter) {
        self.store = store
        self.presenter = presenter
        overlay.gestureChanged = { [weak presenter] gesture in presenter?.showVenomGesture(gesture) }
    }

    private func prepareOverlay(_ geometry: StageGeometry) {
        character = store.character
        origin = HandDrag.origin(in: geometry, character: character)
        overlay.begin(character, mouth: origin, faceScale: geometry.venomScale, contrast: presenter.accessibility.increaseContrast)
    }

    private var reduceOverlayMotion: Bool {
        character == .venom ? !presenter.motionAllowed : presenter.reduceMotion
    }

    var connected: Bool { store.hasLiveSnapshot && !store.presenting && !presenter.away }
    var allowed: Bool { connected && !presenter.mode.isOpened }

    /// Local shortcut in the existing keyboard-armed panel. No additional global hotkey registration.
    func openAtPointer(_ point: CGPoint = NSEvent.mouseLocation) {
        let displays = ScreenInfo.current()
        guard store.hasLiveSnapshot, !store.presenting, !presenter.away, presenter.mode.isOpened,
              let target = HandWindow.live(at: point), let primary = NSScreen.screens.first,
              let screen = displays.first(where: { $0.frame.containsScreenPoint(point) }),
              let geometry = StageGeometry.choose(displays) else { return }
        guard session?.phase != .sending else { return }
        dismiss()
        presenter.forceCollapse()
        guard allowed else { return }
        prepareOverlay(geometry)
        monitorInput()
        onArm()
        drop(at: point, target: target, screen: screen,
             access: HandAccess(primaryHeight: primary.frame.maxY), region: nil)
    }

    /// Shared by the compact hot zone and the hover peek's frontmost SwiftUI panel.
    func begin(_ event: NSEvent, point: CGPoint, geometry: StageGeometry) -> Bool {
        guard allowed, !event.modifierFlags.contains(.command),
              presenter.mode.isCompact || presenter.mode == .peek,
              HandDrag.canStart(at: point, in: geometry) else { return false }
        if tracking { abortDrag() }
        if session?.busy == true || session?.editing != nil || session?.picker != nil || !selectors.isEmpty { return true }
        if event.modifierFlags.contains(.option), let last = jobs.last {
            if session?.phase == .ready { return true }
            dismiss()
            restore(last, focus: true)
            return true
        }
        if let draft = session, draft.phase == .ready,
           !draft.frames.isEmpty || !draft.instruction.isEmpty || !draft.context.isEmpty {
            guard draft.canAdd else { return true }
            panel?.orderOut(nil)
        } else { dismiss() }
        drag = HandDrag(start: point, in: geometry)
        prepareOverlay(geometry)
        screens = ScreenInfo.current()
        access = HandAccess(primaryHeight: screens.first?.frame.maxY ?? geometry.screen.frame.maxY)
        monitorInput()
        // Recover if a Space change or another application swallows mouse-up.
        watchdog = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                if NSEvent.pressedMouseButtons & 1 == 0 { self?.abortDrag() }
            }
        }
        return true
    }

    /// Both keyboard and mouse selections remain cancellable until the final outline is confirmed.
    private func monitorInput() {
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
                    guard self.drag != nil, self.pendingDrop == nil else { return false }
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
    }

    func lostFocus() {
        guard character == .venom, tracking else { return }
        endDrag(animated: true, cancelled: true)
        // Restore a previous draft without taking focus back from the user's new window.
        panel?.orderFrontRegardless()
    }

    private func abortDrag() {
        endDrag(animated: character == .venom, cancelled: true)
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
        let screen = (release ? ScreenInfo.current() : screens).first { $0.frame.containsScreenPoint(point) }
        let wasManual = anchor != nil
        if !shift && !release { anchor = nil }
        if shift, anchor == nil, let target { anchor = (point, target) }
        if release {
            guard let target, let screen else { abortDrag(); return }
            let area = manualArea(at: point, target: target)
            if anchor != nil || shift {
                guard let area, screen.frame.contains(area) else { abortDrag(); return }
            } else if aim?.canRelease(at: point, window: target, screen: screen) != true {
                abortDrag()
                return
            }
            stopProbe()
            let changed = area.map { $0 != shownArea } ?? (shownArea?.contains(point) != true)
            if aim?.point != point, changed, drag?.coversProtectedPoint(area, in: target) != true {
                overlay.update(origin: origin, pointer: point, target: area, precise: area != nil,
                               reduceMotion: reduceOverlayMotion, following: true, app: target.app, anchor: anchor?.0)
                shownArea = area
            }
            drop(at: point, target: target, screen: screen, access: access, region: area, marked: aim)
            return
        }

        if let target, let screen {
            if aim?.outline.window != target || aim?.outline.screen != screen || shift != wasManual {
                stopProbe()
                let dwell = character == .venom && !reduceOverlayMotion ? Tokens.Venom.elementDwell : 0
                aim = HandAim(point: point, window: target, screen: screen, now: now, elementDwell: dwell)
            } else {
                aim?.move(to: point, now: now)
            }
        } else {
            stopProbe()
            aim = nil
        }
        drawSelection(at: point, now: now)
        if aim != nil && probe == nil { startProbe(access) }
    }

    private func manualArea(at point: CGPoint, target: HandWindow?) -> CGRect? {
        guard let (start, window) = anchor, target == window else { return nil }
        return HandLayout.area(from: start, to: point, within: window.frame)
    }

    /// One outstanding AX request, with the next sample taken from the latest mouse event.
    /// A stream of events neither restarts a debounce nor builds a queue in a slow application.
    private func startProbe(_ access: HandAccess) {
        probe = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.probe = nil } }
            while !Task.isCancelled, self.allowed, let request = self.aim {
                let started = ProcessInfo.processInfo.systemUptime
                if self.anchor == nil && request.needsInspection && started >= self.nextInspection {
                    self.nextInspection = started + 1.0 / 30
                    let hit = try? await access.inspect(request.point, window: request.outline.window)
                    guard !Task.isCancelled, self.allowed else { return }
                    if hit?.blocked == true { self.drag?.protect(request.point, in: request.outline.window) }
                    self.aim?.accept(hit, from: request)
                }
                guard let latest = self.aim else { return }
                let now = ProcessInfo.processInfo.systemUptime
                self.drawSelection(at: latest.point, now: now)
                let remaining = latest.gripTime - now
                if remaining <= 0 && (self.anchor != nil || !latest.needsInspection) { return }
                let interval = latest.needsInspection && self.anchor == nil ? max(0, self.nextInspection - now) : 1.0 / 30
                let delay = remaining > 0 ? min(interval, remaining) : interval
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
        }
    }

    private func stopProbe() {
        probe?.cancel()
        probe = nil
        nextInspection = 0
    }

    private func drawSelection(at point: CGPoint, now: TimeInterval) {
        let following = aim.map { now < $0.gripTime } ?? true
        let hit = aim?.outline.hit
        let target = aim?.outline.window
        let box = anchor == nil ? aim?.preview(at: now) : manualArea(at: point, target: target)
        let blocked = hit?.blocked == true || drag?.coversProtectedPoint(box, in: target) == true
        shownArea = blocked ? nil : box
        let highlighted = blocked && character == .venom ? target?.frame : shownArea
        overlay.update(origin: origin, pointer: point, target: highlighted,
                       warning: blocked ? "⊘ " + Strings.text("hand.protected", lang: store.lang) : nil,
                       precise: !blocked && (anchor != nil || hit?.bounds != nil), reduceMotion: reduceOverlayMotion,
                       following: following || anchor != nil, app: target?.app, anchor: anchor?.0)
    }

    private func endDrag(animated: Bool, cancelled: Bool = false, pendingImage: Bool = false) {
        let active = tracking
        stopProbe()
        pendingDrop?.cancel()
        pendingDrop = nil
        if let local { NSEvent.removeMonitor(local) }
        local = nil
        watchdog?.invalidate()
        watchdog = nil
        anchor = nil
        aim = nil
        screens = []
        access = nil
        shownArea = nil
        windows = []
        lastWindowRead = 0
        drag = nil
        if !pendingImage { overlay.hide(animated: animated, cancelled: cancelled) }
        if active { onRelease() }
    }

    private func drop(at point: CGPoint, target: HandWindow, screen: ScreenInfo, access: HandAccess,
                      region: CGRect?, marked: HandAim? = nil) {
        // Keep a stalled target app from leaving our surface visible indefinitely.
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.abortDrag() }
        }
        pendingDrop = Task { [weak self] in
            let current = try? await access.inspect(point, window: target, prepareInsert: region == nil && self?.session == nil)
            guard let self, !Task.isCancelled else { return }
            guard self.allowed, HandWindow.live(at: point) == target else { self.abortDrag(); return }
            let resolved: HandHit?
            if let marked, let current, region == nil {
                resolved = marked.resolved(at: point, hit: current, shown: self.shownArea)
            } else { resolved = current }
            let box = region ?? HandOutline(window: target, screen: screen, hit: resolved).area
            // A hidden protected preview should explain the refusal in the card, even if a plain
            // miss at this location would have cancelled the drag without opening one.
            let protected = self.drag?.coversProtectedPoint(box, in: target) == true
            guard resolved != nil || current == nil || protected else { self.abortDrag(); return }
            let hit = protected ? HandHit(blocked: true) : (resolved ?? HandHit())
            // Show a late target once, then retract once. Keep Escape active throughout the hand-off.
            if current != nil, region == nil, self.shownArea != box, !hit.blocked {
                self.overlay.update(origin: self.origin, pointer: point, target: box,
                                    precise: hit.bounds != nil, reduceMotion: self.reduceOverlayMotion, app: target.app)
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                guard self.allowed, HandWindow.live(at: point) == target else { self.abortDrag(); return }
            }
            self.pendingDrop = nil
            if self.character == .venom, !hit.blocked, current != nil {
                // The last drag event may precede mouse-up. Anchor both tongue and feedback to the final crop.
                self.overlay.update(origin: self.origin, pointer: point, target: box,
                                    precise: region != nil || hit.bounds != nil, reduceMotion: self.reduceOverlayMotion,
                                    app: target.app, anchor: self.anchor?.0)
            }
            let confirm = hit.blocked || current == nil ? nil : self.overlay.captureConfirmation { [weak self] in
                self?.session?.flashCapture()
            }
            self.endDrag(animated: true, cancelled: confirm == nil, pendingImage: confirm != nil)
            guard self.allowed else { return }
            let selection = HandRegion(area: box, window: target, screen: screen,
                                       automaticPoint: region == nil ? point : nil, verifier: access)
            let adding = self.session != nil
            let model = self.session ?? HandSession(window: target, point: point, screen: screen, access: access,
                                                   hit: hit, lang: self.store.lang, call: self.call)
            if !adding { self.bind(model) }
            self.show(model, near: point, avoiding: box, display: screen)
            guard !hit.blocked else { model.rejectProtected(); return }
            if !adding { model.route.reload() }
            guard current != nil else {
                model.region = nil
                model.notice = model.t("captureFailed")
                return
            }
            model.read(selection, promptForAccess: adding, completion: confirm)
        }
    }

    private func bind(_ model: HandSession) {
        model.allowed = { [weak self] in self?.allowed == true }
        model.close = { [weak self, weak model] in
            guard let self, let model, self.session === model else { return }
            if model.editing != nil { model.editing = nil; return }
            if model.picker != nil { model.picker = nil; return }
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
        let visible = (display ?? model.screen).visibleFrame
        let frame = HandLayout.card(near: point, avoiding: box, visible: visible)
        let window = HandPanel(frame: frame)
        let host = NSHostingView(rootView: HandCard(model: model) { [weak window] expanded in
            let next = HandLayout.card(near: point, avoiding: box, visible: visible, expanded: expanded)
            if window?.frame != next { window?.setFrame(next, display: true) }
        })
        host.sizingOptions = []
        host.frame = CGRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        window.contentView = host
        window.onCancel = model.close
        window.onRun = { [weak model] in model?.start() }
        window.onQuickAction = { [weak model] in model?.apply($0) }
        window.onAddArea = { [weak model] in model?.addArea() }
        panel = window
        window.orderFrontRegardless()
        if focus { window.makeKey() }
        if outside == nil {
            outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let model = self.session else { return }
                    if model.phase == .tracking || model.phase == .result ||
                        (model.phase == .ready && model.picker == nil && model.editing == nil &&
                         model.frames.isEmpty && model.instruction.isEmpty && model.context.isEmpty && model.region == nil) {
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
