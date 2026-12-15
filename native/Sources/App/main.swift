import AppKit
import Foundation
import Observation
import SwiftUI

// «Домовой» helper entry (SPEC §10.1, §10.14). Owned by WP-3 (native-window-shell).
// Modes:
//   (no args)                         supervised: stdin handshake, lock, bridge, stage — NEVER run by hand while
//                                     the user works; the plugin's helper service launches it
//   --selftest [fixturesDir]          offscreen checks (WP-7's runner; the shell registers ShellSelfTest)
//   --selftest-shell [fixturesDir]    = --selftest --only shell (the shell's suites in Shell/ShellSelfTests.swift)
//   --render <snapshot.json> <outdir> [--geometry thisMac|mbp14|mbp16|external|all] [--modes a,b]
//                                     offscreen PNGs of every presentation (designer QA)
//   --brand / --version               names for native/build.sh
@main
enum HelperMain {
    @MainActor
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        switch args.first {
        case "--selftest":
            Log.quiet = true
            if args.dropFirst().starts(with: ["--only", "shell"]) { ShellFixtures.runAndExit(args.dropFirst(3).first) }
            SelfTest.runAndExit(arguments: Array(args.dropFirst()))
        case "--selftest-shell":
            Log.quiet = true
            ShellFixtures.runAndExit(args.dropFirst().first)
        case "--render":
            Log.quiet = true
            exit(Renderer.run(arguments: Array(args.dropFirst())))
        case "--brand":
            print("productName=\(Brand.productName)")
            print("productNameLatin=\(Brand.productNameLatin)")
            print("helperName=\(Brand.helperName)")
            print("bundleIdentifier=\(Brand.bundleIdentifier)")
            print("contract=\(Contract.id)")
            exit(HelperExit.ok.rawValue)
        case "--version":
            print("\(Brand.helperName) \(Contract.id)")
            exit(HelperExit.ok.rawValue)
        case "--help", "-h":
            print("""
                usage: \(Brand.helperName) [--selftest [fixturesDir] | --selftest-shell [fixturesDir] | \
                --render <snapshot.json> <outdir> [--geometry thisMac|mbp14|mbp16|external|all] [--modes a,b] | \
                --brand | --version]
                Without arguments, reads the \(Contract.id) handshake as one JSON line on stdin (plugin-supervised).
                """)
            exit(HelperExit.ok.rawValue)
        case .some(let other):
            FileHandle.standardError.write(Data("unknown argument \(other); see --help\n".utf8))
            exit(HelperExit.usage.rawValue)
        case .none:
            runSupervised()
        }
    }

    /// files/native/<hash>/Domovoy.app/Contents/MacOS/Domovoy → files/ (lock next to the plugin's pid file).
    static var filesDirectory: URL {
        var url = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        for _ in 0..<6 { url.deleteLastPathComponent() }
        return url
    }

    /// The build hash directory name (files/native/<hash>/…), or "dev" for local builds.
    static var buildHash: String {
        var url = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        for _ in 0..<4 { url.deleteLastPathComponent() }
        let name = url.lastPathComponent
        return name.count == 16 && name.allSatisfy(\.isHexDigit) ? name : "dev"
    }

    @MainActor
    private static func runSupervised() {
        guard let handshake = ProcessLifecycle.readHandshake() else {
            ProcessLifecycle.terminate(.badHandshake, "no valid handshake")
        }
        if handshake.logLevel == .debug { Log.level = .debug }
        guard ProcessLifecycle.takeLock(at: filesDirectory.appendingPathComponent(Brand.lockFileName)) else {
            ProcessLifecycle.terminate(.alreadyRunning, "another helper holds the lock")
        }
        ProcessLifecycle.watchStdinForEOF()
        Log.info("lifecycle", "ready pid=\(getpid()) plugin=\(handshake.pluginId) contract=\(handshake.contract)")

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory) // no Dock icon, no menu bar; never NSApp.activate
        let delegate = HelperAppDelegate(handshake: handshake)
        app.delegate = delegate
        ProcessLifecycle.installSignalHandlers { delegate.shutdown() }
        withExtendedLifetime(delegate) { app.run() }
    }
}

/// Wires bridge → store → presenter / audio / stage / hotkey / observers in supervised mode.
@MainActor
final class HelperAppDelegate: NSObject, NSApplicationDelegate {
    private let handshake: Handshake
    private let clock = LiveClock.shared
    private let store = Store(characterDefaults: .standard)
    private let strings: Strings
    private lazy var presenter = Presenter(store: store, clock: clock)
    private let audio = AudioService()
    private let observers = SystemObservers(clock: LiveClock.shared)
    private lazy var activator = BBActivator(clock: clock)
    private var bridge: BridgeClient?
    private var bus: IntentBus?
    private var viewport: ViewportReporter?
    private var coordinator: StageCoordinator?
    private var geometry = StageGeometry.mbp14
    private var hotkeyChord = ""
    private var away = false
    private var bbFrontmost = false
    private var presence: PresenceReporter?
    private var wakeTimer: ShellTimer?

    init(handshake: Handshake) {
        self.handshake = handshake
        strings = Strings(lang: handshake.lang)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let bridge = BridgeClient(handshake: handshake) else {
            ProcessLifecycle.terminate(.badHandshake, "cannot build bridge URLs from the handshake")
        }
        self.bridge = bridge
        bridge.helperHash = HelperMain.buildHash
        let bus = IntentBus(store: store, transport: bridge)
        self.bus = bus
        bus.allowReply = { [weak self] in
            guard let self else { return false }
            return !self.away && self.store.hasLiveSnapshot
        }
        bridge.onState = { [weak bus] state in if !state.isConnected { bus?.cancelHeldReplies() } }
        let viewport = ViewportReporter { [weak bridge] in bridge?.send(.viewport($0)) }
        self.viewport = viewport
        let presence = PresenceReporter(wakeDelay: .zero) { [weak bridge] in bridge?.send(.presence($0)) }
        self.presence = presence
        bridge.bind(store: store, viewport: viewport, presence: presence)

        geometry = StageGeometry.choose(ScreenInfo.current()) ?? .mbp14
        let accessibility = SystemObservers.accessibilityNow()
        presenter.accessibility = accessibility
        presenter.reduceMotion = accessibility.reduceMotion
        bbFrontmost = SystemObservers.frontmostBundleId == Brand.bbBundleIdentifier
        presenter.actions = ShellActions(
            openThread: { [weak self] in self?.openThread($0) },
            undo: { [weak self] in self?.undo() },
            stop: { [weak self] id, family in
                guard let self, let bus = self.bus else { return }
                let running = self.store.family(id)?.rollup?.live ?? 1
                Task { _ = await bus.stop(threadId: id, family: family, running: running) }
            })

        bridge.helloInfo = { [weak self] in
            guard let self else { return (nil, nil) }
            return (self.geometry.report(ear: Tokens.Pixel.ear), HotKeyCenter.shared.report)
        }
        store.onTransient = { [weak self] transient in self?.transient(transient) }
        store.onFactsChanged = { [weak self] in self?.factsChanged() }

        let coordinator = StageCoordinator(store: store, presenter: presenter, strings: strings, bus: bus,
                                           geometry: geometry, viewport: viewport, clock: clock)
        presenter.loadConversation = { [weak bridge] request in
            guard let bridge else { throw URLError(.notConnectedToInternet) }
            return try await bridge.conversation(request)
        }
        bridge.onHandChanged = { [weak coordinator] id in coordinator?.hand.changed(id) }
        coordinator.hand.call = { [weak bridge] request in
            guard let bridge else { throw URLError(.notConnectedToInternet) }
            return try await bridge.hand(request)
        }
        coordinator.menuActions = ShellMenu.Actions(send: { [weak self] in self?.send($0) },
                                                    openBB: { [weak self] in self?.activator.activateBB() })
        self.coordinator = coordinator

        observers.onAway = { [weak self] in self?.setAway($0) }
        observers.onScreensChanged = { [weak self] in self?.screensChanged() }
        observers.onFrontmost = { [weak self] id in
            guard let self else { return }
            let front = id == Brand.bbBundleIdentifier
            if front != self.bbFrontmost {
                self.bbFrontmost = front
                self.sendPresence()
            }
        }
        observers.onAccessibility = { [weak self] value in
            guard let self else { return }
            self.presenter.accessibility = value
            if self.presenter.reduceMotion != value.reduceMotion { self.presenter.reduceMotion = value.reduceMotion }
            self.sendPresence()
        }
        observers.start()
        away = observers.isAway
        coordinator.start(away: away)

        registerHotKey(store.settings.hotkey)
        bridge.start()
    }

    // MARK: Transients and facts

    private func transient(_ t: Transient) {
        presenter.handle(t)
        audio.play(t, store: store, context: CueContext(store: store, away: away, bbFrontmost: bbFrontmost))
    }

    private func factsChanged() {
        if store.presenting { bus?.cancelHeldReplies() }
        presenter.factsChanged()
        if strings.lang != store.lang { strings.lang = store.lang }
        if store.settings.hotkey != hotkeyChord { registerHotKey(store.settings.hotkey) }
    }

    // MARK: Hotkey (§5.3, §10.11)

    private func registerHotKey(_ chord: String) {
        hotkeyChord = chord
        HotKeyCenter.shared.register(chord) { [weak self] in
            guard let self, !self.away else { return }
            self.presenter.hotkey()
        }
        presenter.hotkeyReport = HotKeyCenter.shared.report
        if let report = presenter.hotkeyReport, !report.ok {
            let key = report.error == "taken" ? "err.hotkeyTaken" : "err.hotkeyReserved"
            Log.warn("hotkey", Strings.text(key, ["chord": HotKeyParser.parse(chord)?.display ?? chord], lang: .ru))
        }
        sendPresence()
    }

    // MARK: Presence (§4.13, §4.17)

    private func sendPresence() {
        presence?.update {
            $0.away = away
            $0.bbFrontmost = bbFrontmost
            $0.reduceMotion = presenter.reduceMotion
            $0.hotkey = HotKeyCenter.shared.report
        }
    }

    /// Lock / sleep: hide at once, presence away; unlock / wake: wait 1.5 s, then show and report back (§4.13).
    private func setAway(_ value: Bool) {
        wakeTimer?.cancel()
        wakeTimer = nil
        if value {
            away = true
            bus?.cancelHeldReplies()
            coordinator?.setAway(true)
            audio.stop()
            sendPresence()
        } else {
            wakeTimer = clock.schedule(after: Tokens.Timing.wakeDelay) { [weak self] in
                guard let self else { return }
                self.wakeTimer = nil
                self.away = false
                self.screensChanged()
                self.coordinator?.setAway(false)
                self.sendPresence()
            }
        }
    }

    private func screensChanged() {
        guard let next = StageGeometry.choose(ScreenInfo.current()) else { return }
        geometry = next
        coordinator?.update(geometry: next)
    }

    // MARK: Actions the shell performs (§10.8, §5.5)

    private func send(_ intent: Intent) {
        guard let bus else { return }
        Task { _ = await bus.send(intent, hold: nil) }
    }

    /// `open` → bb navigates; bb comes forward at once (the click's activation is fresh); `delivered = 0` → launch.
    private func openThread(_ threadId: String) {
        activator.activateBB()
        guard let bus else { return }
        Task { [weak self] in
            let result = await bus.send(.open(threadId: threadId), hold: nil)
            if case .ok(let success) = result, success.delivered == 0 { self?.activator.launchBB() }
        }
    }

    /// ⌘Z: the intent still in its unsend window, else the last undo token within 8 s.
    private func undo() {
        guard let bus else { return }
        Task { _ = await bus.undo() }
    }

    func shutdown() {
        observers.stop()
        bridge?.stop()
        coordinator?.close()
        audio.stop()
        HotKeyCenter.shared.unregister()
    }

    func applicationWillTerminate(_ notification: Notification) {
        shutdown()
    }
}
