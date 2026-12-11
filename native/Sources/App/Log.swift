import Foundation

/// Helper logging (SPEC §10.12): one JSON line per entry on stderr, `{"lvl","area","msg"}`; the plugin re-logs them
/// as `[domovoy:helper]`. Never log tokens, answers, or thread text beyond 80 characters.
/// Owned by WP-3 (native-window-shell); WP-0 switched the foundation's stdout lines to the spec's format.
enum Log {
    enum Level: Int, Comparable, Sendable {
        case debug = 0, info, warn, error
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
        var wire: String {
            switch self {
            case .debug: return "debug"
            case .info: return "info"
            case .warn: return "warn"
            case .error: return "error"
            }
        }
    }

    nonisolated(unsafe) static var level: Level =
        ProcessInfo.processInfo.environment[Brand.debugEnvironmentKey] == "1" ? .debug : .info
    /// Offscreen modes (--selftest, --render) keep their own output readable.
    nonisolated(unsafe) static var quiet = false
    /// Also forward entries (e.g. to the bridge as `log` messages). Called on the logging thread.
    nonisolated(unsafe) static var forward: ((Level, String, String) -> Void)?

    static func debug(_ area: String, _ message: @autoclosure () -> String) { write(.debug, area, message) }
    static func info(_ area: String, _ message: @autoclosure () -> String) { write(.info, area, message) }
    static func warn(_ area: String, _ message: @autoclosure () -> String) { write(.warn, area, message) }
    static func error(_ area: String, _ message: @autoclosure () -> String) { write(.error, area, message) }

    /// Cuts free text to 80 characters (thread text must not leak into logs).
    static func redact(_ text: String) -> String { text.count > 80 ? "\(text.prefix(79))…" : text }

    private static func write(_ lvl: Level, _ area: String, _ message: () -> String) {
        guard !quiet, lvl >= level else { return }
        let msg = message()
        let object: [String: String] = ["lvl": lvl.wire, "area": area, "msg": msg]
        if let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) {
            FileHandle.standardError.write(data + Data("\n".utf8))
        }
        forward?(lvl, area, msg)
    }
}
