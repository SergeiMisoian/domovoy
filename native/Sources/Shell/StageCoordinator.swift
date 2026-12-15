import AppKit
import Observation
import SwiftUI

// The live shell for one screen (SPEC §3.4, §5.1, §5.2): Stage + HotZone windows, MouseRouter, key routing, the ⋯ menu,
// focus rules and the shell's viewport reports. It reacts to the Presenter (mode, armed) and the Store (ears, conn)
// and keeps the windows honest:
//   - D0–D2: the stage ignores the mouse, the hot zone (notch + visible ears + fitted line) takes it, no monitors;
//   - D3–D9: monitors installed, the stage takes the mouse only inside the visible shape, outside clicks collapse;
//   - opened by click / hotkey: the stage becomes key without activating the app; anything else gives focus back.
// Owned by WP-3. Never used by --render / --selftest (they draw StageHost directly).

@MainActor
final class StageCoordinator {
    let store: Store
    let presenter: Presenter
    let strings: Strings
    let bus: IntentBus
    let viewport: ViewportReporter?
    let mouse: MouseRouter
    let hand: HandController
    let hotZone = HotZoneWindowController()
    var menuActions = ShellMenu.Actions()

    private(set) var geometry: StageGeometry
    private(set) var stage: StageWindowController?
    private(set) var away = false
    private var menu: ShellMenu?
    private var lastConn: ConnState?
    private var lastViewport: Viewport?
    private var requestedFocus = false
    private var loggedDormant = false

    init(store: Store, presenter: Presenter, strings: Strings, bus: IntentBus, geometry: StageGeometry,
         viewport: ViewportReporter?, clock: ShellClock) {
        self.store = store
        self.presenter = presenter
        self.strings = strings
        self.bus = bus
        self.geometry = geometry
        self.viewport = viewport
        hand = HandController(store: store, presenter: presenter)
        mouse = MouseRouter(clock: clock)
    }

    private func root() -> some View {
        StageHost(store: store, presenter: presenter, strings: strings, bus: bus, geometry: geometry,
                  viewport: viewport) {
            StageRoot()
        }
    }

    func start(away: Bool) {
        presenter.capsuleMode = !geometry.hasNotch
        let stage = StageWindowController(geometry: geometry, root: root())
        self.stage = stage
        menu = ShellMenu(store: store, strings: strings, actions: menuActions)
        wire(stage)
        if away { setAway(true) } else { stage.show() }
        hotZone.above = stage.panel
        presenter.factsChanged()
        refresh()
        observe()
        Log.info("stage", "screen \(geometry.screen.name) notch=\(geometry.hasNotch) N=\(Int(geometry.notch.width))×\(Int(geometry.notch.height)) M=\(Int(geometry.menuBar))")
    }

    private func wire(_ stage: StageWindowController) {
        let presenter = presenter
        hand.onArm = { [weak stage] in stage?.makeKey() }
        hand.onRelease = { [weak self] in
            guard let self else { return }
            if !self.away { self.presenter.hoverLeft(); self.refresh() }
        }
        stage.panel.onGrip = { [weak self] event in
            guard let self, let window = event.window else { return false }
            let point = window.convertPoint(toScreen: event.locationInWindow)
            return self.hand.begin(event, point: point, geometry: self.geometry)
        }
        stage.panel.onKey = { [weak hand] event in
            MainActor.assumeIsolated {
                if event.keyCode == KeyRouter.Code.h, event.modifierFlags.intersection([.option, .shift, .command, .control]) == [.option, .shift],
                   presenter.mode.isOpened {
                    if !event.isARepeat { hand?.restoreLatest() }
                    return true
                }
                if event.keyCode == KeyRouter.Code.h, KeyRouter.Modifiers(event.modifierFlags) == .option,
                   presenter.mode.isOpened {
                    if !event.isARepeat { hand?.openAtPointer() }
                    return true
                }
                guard let command = KeyRouter.command(keyCode: event.keyCode, modifiers: KeyRouter.Modifiers(event.modifierFlags),
                                                      context: presenter.keyContext) else { return false }
                if event.isARepeat, !command.allowsRepeat { return true }
                presenter.handle(command)
                return true
            }
        }
        stage.panel.onEscape = { MainActor.assumeIsolated { presenter.handle(.escape) } }
        stage.panel.onKeyRelease = { code in MainActor.assumeIsolated { presenter.onKeyRelease?(code) ?? false } }
        stage.panel.onKeyChange = { [weak hand] key in
            if !key {
                MainActor.assumeIsolated {
                    hand?.lostFocus()
                    presenter.onFocusLoss?()
                }
            }
        }
        stage.panel.onRightClick = { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let view = self.stage?.panel.contentView else { return }
                self.menu?.show(for: event, in: view)
            }
        }
        hotZone.view.onPointer = { [weak self] point in MainActor.assumeIsolated { self?.mouse.pointer(at: point) } }
        hotZone.view.onClick = { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let window = event.window else { return }
                let point = window.convertPoint(toScreen: event.locationInWindow)
                guard self.hotZone.frame?.containsScreenPoint(point) == true else { return }
                if self.hand.begin(event, point: point, geometry: self.geometry) { return }
                let command = event.modifierFlags.contains(.command)
                presenter.clickCompact(self.zone(at: point) ?? .notch, command: command)
            }
        }
        hotZone.view.onRightClick = { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.menu?.show(for: event, in: self.hotZone.view)
            }
        }
        mouse.onInside = { presenter.pointer(inside: $0) }
        mouse.onPoint = { [weak self] point in
            guard let self else { return }
            presenter.pointerMoved(zone: point.flatMap { self.zone(at: $0) })
        }
        mouse.onDwell = { [weak hand] in if hand?.tracking == false { presenter.hoverDwell() } }
        mouse.onLeft = { [weak hand] in if hand?.tracking == false { presenter.hoverLeft() } }
        mouse.onOutsideClick = { presenter.outsideClick() }
        mouse.onShapeInside = { [weak self] inside in
            guard let self, !self.hand.tracking, self.presenter.mode.isInteractive else { return }
            self.stage?.setInteractive(inside)
        }
        presenter.onTransition = { [weak self] _, _ in self?.refresh() }
    }

    private func zone(at global: CGPoint) -> CompactZone? {
        guard presenter.mode.isCompact || presenter.mode == .peek else { return nil }
        return CompactZone.hover(at: geometry.stagePoint(global), geometry: geometry, signal: store.signal)
    }

    /// Screens changed (debounced by SystemObservers): rebuild the geometry, move the stage once.
    func update(geometry g: StageGeometry) {
        hand.dismiss()
        guard g != geometry else {
            refresh()
            return
        }
        geometry = g
        presenter.capsuleMode = !g.hasNotch
        stage?.update(geometry: g, root: root())
        presenter.factsChanged()
        refresh()
        Log.info("stage", "geometry → \(g.screen.name) notch=\(g.hasNotch)")
    }

    /// Lock / sleep (§4.13): no monitors, no rendering, no hot zone. Wake: shown again (the caller waits 1.5 s).
    func setAway(_ value: Bool) {
        guard value != away else { return }
        away = value
        if value {
            hand.reset()
            requestedFocus = false
            viewport?.clear()
            viewport?.flushNow()
            lastViewport = Viewport.none
            mouse.setMonitoring(false)
            mouse.reset()
            presenter.setAway(true)
            stage?.hide()
            hotZone.hide()
        } else {
            presenter.setAway(false)
            stage?.show()
            presenter.factsChanged()
            refresh()
        }
    }

    func close() {
        hand.reset()
        mouse.setMonitoring(false)
        hotZone.hide()
        stage?.close()
    }

    /// Re-applies windows, monitors, hit-testing, key status and the viewport for the current state.
    func refresh() {
        guard let stage else { return }
        if !hand.connected { hand.reset() }
        else if !hand.allowed { hand.dismiss() }
        if hand.tracking { return }
        if away {
            mouse.setMonitoring(false)
            hotZone.hide()
            return
        }
        let mode = presenter.mode
        let g = geometry

        var capsuleWidth: CGFloat?
        if !g.hasNotch, presenter.capsuleVisible {
            capsuleWidth = StageLayout.capsuleSpec(geometry: g, store: store, presenter: presenter).bodyW
        }
        let zone = g.hotZone(ear: StageLayout.hotZoneEar(for: mode), capsuleWidth: capsuleWidth)
        hotZone.setFrame(zone)
        mouse.hotZone = g.hoverArea(zone, mode: mode)

        if mode.isInteractive {
            let specs = StageLayout.hitSpecs(for: mode, geometry: g, store: store, presenter: presenter)
            mouse.shapeContains = { point in
                let local = g.stagePoint(point)
                return specs.contains { $0.contains(local, cx: g.stageCx) }
            }
            mouse.setMonitoring(true)
            mouse.refresh()
            stage.setInteractive(mouse.insideShape)
        } else {
            mouse.shapeContains = { _ in false }
            mouse.setMonitoring(false)
            stage.setInteractive(false)
            if mouse.insideShape { mouse.refresh() }
        }

        let dormant = mode == .dormant && store.hasSnapshot
        if dormant && !loggedDormant {
            Log.info("stage", "dormant mouseMonitors=\(mouse.monitorsInstalled ? "on" : "off")")
        }
        loggedDormant = dormant

        // Focus (§5.2): key only when the user opened the panel / card by click or hotkey; otherwise give it back.
        let wantsFocus = mode.isOpened && presenter.armed
        if wantsFocus && !requestedFocus {
            stage.makeKey()
        } else if !mode.isOpened {
            stage.relinquishKey()
        }
        requestedFocus = wantsFocus
        reportViewport(mode)
    }

    /// The shell's own viewport reports (§10.5): none while compact or for toasts / digests; the alert's or card's
    /// request; defaults for peek and panel rows that the views' own reports replace (last report wins).
    private func reportViewport(_ mode: Presentation) {
        guard let viewport else { return }
        let v: Viewport
        switch mode {
        case .dormant, .ears, .nod, .capsule, .toast, .digest:
            v = .none
        case .failure(let id):
            if case .failure(let familyId, _, _)? = presenter.transient(id)?.kind {
                v = Viewport(surface: .card, familyIds: [familyId], expanded: nil, cardRequestId: nil, resultFamilyId: nil)
            } else {
                v = .none
            }
        case .alert(let ids, let index):
            let id = ids.indices.contains(index) ? ids[index] : ids.first
            let family = id.flatMap { store.request($0)?.familyId }
            v = Viewport(surface: .card, familyIds: family.map { [$0] } ?? [], expanded: nil, cardRequestId: id,
                         resultFamilyId: nil)
        case .card(.request(let id)):
            v = Viewport(surface: .card, familyIds: store.request(id).map { [$0.familyId] } ?? [], expanded: nil,
                         cardRequestId: id, resultFamilyId: nil)
        case .card(.result(let id)):
            v = Viewport(surface: .card, familyIds: [id], expanded: nil, cardRequestId: nil, resultFamilyId: id)
        case .card(.conversation(let id, _)), .card(.failure(let id)):
            v = Viewport(surface: .card, familyIds: [id], expanded: nil, cardRequestId: nil, resultFamilyId: nil)
        case .peek:
            let ids = store.snap.requests.map(\.familyId) + store.snap.families.filter { $0.lane != .idle }.map(\.id)
            v = Viewport(surface: .peek, familyIds: Array(Self.unique(ids).prefix(Tokens.Geometry.peekMaxRows)),
                         expanded: nil, cardRequestId: nil, resultFamilyId: nil)
        case .panel(let lane, _):
            let ids = presenter.selectableIds(lane).map { store.request($0)?.familyId ?? $0 }
            v = Viewport(surface: .panel, familyIds: Array(Self.unique(ids).prefix(10)), expanded: nil,
                         cardRequestId: nil, resultFamilyId: nil)
        }
        guard v != lastViewport else { return }
        lastViewport = v
        viewport.report(v)
    }

    private static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }

    /// Ears / connection / armed / reported sizes changed → refresh (patches arrive ≤ 4 Hz; refresh is cheap).
    private func observe() {
        withObservationTracking {
            _ = store.snap.ears
            _ = store.signal
            _ = store.snap.requests.count
            _ = store.conn
            _ = store.presenting
            _ = store.hasLiveSnapshot
            _ = presenter.armed
            _ = presenter.contentHeights
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.lastConn != self.store.conn {
                    self.lastConn = self.store.conn
                    self.presenter.factsChanged()
                }
                self.refresh()
                self.observe()
            }
        }
    }
}
