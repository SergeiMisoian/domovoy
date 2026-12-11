import AppKit
import Foundation
import Observation
import SwiftUI

// «Домовой» helper entry (SPEC §10.1, §10.14). Owned by WP-3 (native-window-shell).
// Modes:
//   (no args)                         supervised: stdin handshake, lock, bridge, stage — NEVER run by hand while
//                                     the user works; the plugin's helper service launches it
//   --selftest [fixturesDir]          offscreen checks (contract fixtures, geometry, keys, strings, tokens, bridge)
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
            SelfTest.runAndExit(arguments: Array(args.dropFirst()))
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
                usage: \(Brand.helperName) [--selftest [fixturesDir] | --render <snapshot.json> <outdir> \
                [--geometry thisMac|mbp14|mbp16|external|all] [--modes a,b] | --brand | --version]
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

/// Wires bridge → store → presenter / audio / stage / hotkey in supervised mode.
/// TODO(WP-3): observers (lock / sleep / wake / screens / frontmost → presence), HotZone, MouseRouter, KeyRouter.
@MainActor
final class HelperAppDelegate: NSObject, NSApplicationDelegate {
    private let handshake: Handshake
    private let store = Store()
    private let strings: Strings
    private lazy var presenter = Presenter(store: store)
    private let audio = AudioService()
    private var bridge: BridgeClient?
    private var bus: IntentBus?
    private var viewport: ViewportReporter?
    private var stage: StageWindowController?
    private var geometry = StageGeometry.mbp14
    private var hotkeyChord = ""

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
        viewport = ViewportReporter { [weak bridge] in bridge?.send(.viewport($0)) }

        geometry = StageGeometry.choose(ScreenInfo.current()) ?? .mbp14
        presenter.capsuleMode = !geometry.hasNotch

        bridge.onMessage = { [weak self] in self?.store.handle($0) }
        bridge.helloInfo = { [weak self] in
            guard let self else { return (nil, nil) }
            return (self.geometry.report(ear: StageLayout.earWidth(for: self.store.snap.ears)), HotKeyCenter.shared.report)
        }
        bridge.onConnected = { [weak self] in
            self?.sendPresence()
            self?.viewport?.resend()
        }
        store.onResync = { [weak bridge] rev in bridge?.resync(from: rev) }
        store.onTransient = { [weak self] transient in
            guard let self else { return }
            self.presenter.handle(transient)
            if let cue = transient.kind.cue {
                self.audio.play(cue, familyId: nil, context: self.cueContext())
            }
        }
        store.onFactsChanged = { [weak self] in self?.factsChanged() }

        let root = StageRoot()
            .environment(store)
            .environment(presenter)
            .environment(strings)
            .environment(bus)
        let stage = StageWindowController(geometry: geometry, root: root)
        self.stage = stage
        stage.show()
        observePresenter()
        registerHotKey(store.settings.hotkey)
        bridge.start()
    }

    private func cueContext() -> CueContext {
        let state = store.snap.state
        return CueContext(sound: state.settings.sound, volume: state.settings.volume, quiet: state.isQuiet(at: Date()),
                          presenting: state.presenting, away: false, showMode: false)
    }

    private func factsChanged() {
        presenter.factsChanged()
        if strings.lang != store.lang { strings.lang = store.lang }
        if store.settings.hotkey != hotkeyChord { registerHotKey(store.settings.hotkey) }
    }

    private func registerHotKey(_ chord: String) {
        hotkeyChord = chord
        HotKeyCenter.shared.register(chord) { [weak self] in
            guard let self else { return }
            if self.presenter.mode.isOpened {
                self.presenter.collapse()
            } else {
                self.presenter.open(.oldestRequestOrPanel, source: .hotkey)
                self.stage?.makeKey()
            }
        }
        sendPresence()
    }

    private func sendPresence() {
        bridge?.send(.presence(Presence(away: false, bbFrontmost: false, fullscreen: nil,
                                        reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                                        hotkey: HotKeyCenter.shared.report)))
    }

    /// Re-runs whenever the presenter's mode changes: click-through only while compact.
    private func observePresenter() {
        withObservationTracking {
            _ = presenter.mode
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.stage?.setInteractive(!self.presenter.mode.isCompact)
                self.observePresenter()
            }
        }
    }

    func shutdown() {
        bridge?.stop()
        stage?.close()
        audio.stop()
        HotKeyCenter.shared.unregister()
    }

    func applicationWillTerminate(_ notification: Notification) {
        shutdown()
    }
}
