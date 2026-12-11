import AppKit
import Foundation

/// Process lifecycle for normal (supervised) mode (SPEC §10.6, §10.9). Owned by WP-3 (native-window-shell).
/// - read stdin line 1 as the contract `Handshake`; refuse non-loopback URLs and other contracts;
/// - take `flock(helper.lock)` or exit 73;
/// - watch stdin on a background thread: EOF means the plugin server is gone → exit 0 (the orphan guarantee);
/// - SIGTERM / SIGINT → clean exit 0.
enum ProcessLifecycle {
    /// Blocks until the first stdin line arrives; nil (after logging why) when stdin closes first or it is invalid.
    static func readHandshake() -> Handshake? {
        guard let line = readLine(strippingNewline: true) else {
            Log.error("lifecycle", "stdin closed before the handshake")
            return nil
        }
        switch validate(line) {
        case .success(let handshake): return handshake
        case .failure(.contract): terminate(.contractMismatch, "incompatible handshake contract")
        case .failure: return nil
        }
    }

    enum HandshakeProblem: Error, Equatable {
        case malformed, notLoopback, emptyToken, contract(String)
    }

    static func validate(_ line: String) -> Result<Handshake, HandshakeProblem> {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let handshake = try? JSONDecoder().decode(Handshake.self, from: data) else { return .failure(.malformed) }
        guard isLoopback(handshake.baseUrl) else { return .failure(.notLoopback) }
        guard !handshake.token.isEmpty else { return .failure(.emptyToken) }
        guard Contract.sameMajor(handshake.contract) else { return .failure(.contract(handshake.contract)) }
        return .success(handshake)
    }

    static func parseHandshake(_ line: String) -> Handshake? {
        switch validate(line) {
        case .success(let handshake): return handshake
        case .failure(let problem):
            Log.error("lifecycle", "bad handshake: \(problem)")
            return nil
        }
    }

    /// http(s) to 127.0.0.1 / ::1 / localhost only (SPEC §10.6).
    static func isLoopback(_ text: String) -> Bool {
        guard let url = URL(string: text), let scheme = url.scheme, ["http", "https"].contains(scheme),
              let host = url.host?.lowercased() else { return false }
        return host == "127.0.0.1" || host == "::1" || host == "[::1]" || host == "localhost"
    }

    nonisolated(unsafe) private static var lockFD: Int32 = -1

    /// Takes an exclusive, non-blocking flock; false when another helper holds it.
    static func takeLock(at url: URL) -> Bool {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(url.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return false }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        lockFD = fd
        return true
    }

    /// Exits the process when stdin reaches EOF (the parent closed the pipe or died).
    static func watchStdinForEOF() {
        let thread = Thread {
            while readLine(strippingNewline: true) != nil {}
            Log.info("lifecycle", "stdin closed; exiting")
            Foundation.exit(HelperExit.ok.rawValue)
        }
        thread.name = "stdin-eof-watch"
        thread.qualityOfService = .utility
        thread.start()
    }

    nonisolated(unsafe) private static var signalSources: [DispatchSourceSignal] = []

    /// SIGTERM / SIGINT → run `onTerminate` on the main queue, then exit 0.
    static func installSignalHandlers(onTerminate: @escaping @MainActor () -> Void) {
        for sig in [SIGTERM, SIGINT] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                MainActor.assumeIsolated {
                    Log.info("lifecycle", "signal \(sig); exiting")
                    onTerminate()
                    Foundation.exit(HelperExit.ok.rawValue)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    static func terminate(_ code: HelperExit, _ why: String) -> Never {
        Log.error("lifecycle", "\(why); exiting with \(code.rawValue)")
        Foundation.exit(code.rawValue)
    }
}
