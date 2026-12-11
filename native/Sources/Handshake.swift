import AppKit
import Foundation

/// Process lifecycle glue for normal (supervised) mode:
/// - read the first stdin line as the JSON handshake `{baseUrl, token, pluginId, protocol}`;
/// - watch stdin on a background thread; EOF means the plugin server is gone → exit 0
///   (this is the orphan guarantee when bb is killed hard);
/// - SIGTERM / SIGINT → clean exit 0.
enum ProcessLifecycle {
    /// Blocks until the first stdin line arrives. Returns nil (after logging why) when stdin closes first or the
    /// line is not a valid handshake.
    static func readHandshake() -> Handshake? {
        guard let line = readLine(strippingNewline: true) else {
            Log.error("stdin closed before the handshake")
            return nil
        }
        return parseHandshake(line)
    }

    static func parseHandshake(_ line: String) -> Handshake? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let handshake = try? JSONDecoder().decode(Handshake.self, from: data) else {
            Log.error("malformed handshake line (\(trimmed.count) chars)")
            return nil
        }
        guard let url = URL(string: handshake.baseUrl), let scheme = url.scheme, ["http", "https"].contains(scheme),
              url.host != nil else {
            Log.error("handshake baseUrl is not an http(s) URL")
            return nil
        }
        guard !handshake.token.isEmpty else {
            Log.error("handshake token is empty")
            return nil
        }
        if handshake.protocolVersion != Brand.protocolVersion {
            // Decoding is tolerant, so keep going; the supervisor builds helper and server from one tree anyway.
            Log.warn("protocol mismatch: server \(handshake.protocolVersion), helper \(Brand.protocolVersion)")
        }
        return handshake
    }

    /// Exits the process when stdin reaches EOF (the parent closed the pipe or died).
    static func watchStdinForEOF() {
        let thread = Thread {
            // Drain any further lines; the protocol sends nothing after the handshake today.
            while readLine(strippingNewline: true) != nil {}
            Log.info("stdin closed; exiting")
            exit(ExitCode.ok.rawValue)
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
                    Log.info("signal \(sig); exiting")
                    onTerminate()
                    exit(ExitCode.ok.rawValue)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    /// Exit used when the bridge rejects the token. The supervisor should respawn with a fresh handshake.
    static func exitUnauthorized() -> Never {
        Log.error("bridge rejected the token (401); exiting with \(ExitCode.unauthorized.rawValue)")
        exit(ExitCode.unauthorized.rawValue)
    }
}
