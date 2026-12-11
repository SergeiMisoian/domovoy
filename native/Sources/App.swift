import AppKit
import Foundation

/// Modes:
///   (no args)                     normal: read the stdin handshake, connect, show the notch UI
///   --selftest [fixturesDir]      offscreen checks (decoding, reducers, geometry, timing…); prints PASS/FAIL
///   --render <fixture.json> <outdir> [--screen notched|external|both]
///                                 offscreen PNGs of every presentation at 2x (designer QA)
///   --brand                       print names from Brand.swift (used by native/build.sh)
///   --version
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
            print("helperName=\(Brand.helperName)")
            print("bundleIdentifier=\(Brand.bundleIdentifier)")
            print("protocolVersion=\(Brand.protocolVersion)")
            exit(ExitCode.ok.rawValue)
        case "--version":
            print("\(Brand.helperName) protocol \(Brand.protocolVersion)")
            exit(ExitCode.ok.rawValue)
        case "--help", "-h":
            print("""
                usage: \(Brand.helperName) [--selftest [fixturesDir] | --render <fixture.json> <outdir> \
                [--screen notched|external|both] | --brand | --version]
                Without arguments, reads {baseUrl, token, pluginId, protocol} as one JSON line on stdin.
                """)
            exit(ExitCode.ok.rawValue)
        case .some(let other):
            FileHandle.standardError.write(Data("unknown argument \(other); see --help\n".utf8))
            exit(ExitCode.usage.rawValue)
        case .none:
            runSupervised()
        }
    }

    @MainActor
    private static func runSupervised() {
        guard let handshake = ProcessLifecycle.readHandshake() else { exit(ExitCode.badHandshake.rawValue) }
        ProcessLifecycle.watchStdinForEOF()
        Log.info("ready pid=\(getpid()) plugin=\(handshake.pluginId) protocol=\(handshake.protocolVersion)")

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory) // no Dock icon, no menu bar
        let delegate = HelperAppDelegate(handshake: handshake)
        app.delegate = delegate
        ProcessLifecycle.installSignalHandlers { delegate.shutdown() }
        withExtendedLifetime(delegate) { app.run() }
    }
}

/// Wires bridge → store → panels / sounds / hotkey in normal mode.
@MainActor
final class HelperAppDelegate: NSObject, NSApplicationDelegate {
    private let handshake: Handshake
    private let store = AppStore()
    private var bridge: BridgeClient?
    private var coordinator: PanelCoordinator?
    private let sound = SoundEngine()
    private let activator = BBActivator()
    private var wakeObserver: NSObjectProtocol?

    init(handshake: Handshake) {
        self.handshake = handshake
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let bridge = BridgeClient(handshake: handshake) else {
            Log.error("cannot build bridge URLs from the handshake")
            exit(ExitCode.badHandshake.rawValue)
        }
        self.bridge = bridge
        let actions = NotchActions(store: store, sender: bridge, activator: activator)
        let coordinator = PanelCoordinator(store: store, actions: actions)
        self.coordinator = coordinator

        bridge.onMessage = { [weak self] message in self?.store.apply(message) }
        bridge.onState = { [weak self] state in self?.store.setConnection(state) }
        store.onChange = { [weak coordinator] in coordinator?.refreshAll() }
        store.onAlert = { [weak self] event in
            guard let self, let kind = ChimeKind(event.kind) else { return }
            self.sound.play(kind, key: "\(event.threadId):\(event.kind.rawValue)", settings: self.store.settings)
        }
        store.onSettingsChange = { [weak self] new, old in
            if new.hotkey != old.hotkey { self?.registerHotKey(new.hotkey) }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.bridge?.probeSoon() }
            }

        sound.startObservingSystem()
        coordinator.start()
        registerHotKey(store.settings.hotkey)
        bridge.start()
    }

    private func registerHotKey(_ chord: String) {
        HotKeyCenter.shared.register(chord) { [weak self] in self?.coordinator?.toggleFromHotkey() }
    }

    func shutdown() {
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        bridge?.stop()
        coordinator?.stop()
        sound.stop()
        HotKeyCenter.shared.unregister()
    }

    func applicationWillTerminate(_ notification: Notification) {
        shutdown()
    }
}
