import Foundation

/// Line-oriented logging to stdout. The plugin supervisor forwards helper stdout into the plugin log,
/// so every line must be self-contained. Never log the token.
enum Log {
    nonisolated(unsafe) static var debugEnabled: Bool =
        ProcessInfo.processInfo.environment[Brand.debugEnvironmentKey] == "1"
    /// Set by `--selftest` / `--render` (offscreen modes) to keep their output readable; their results go to stdout via print.
    nonisolated(unsafe) static var quiet = false

    static func debug(_ message: @autoclosure () -> String) {
        guard debugEnabled, !quiet else { return }
        write("debug", message())
    }

    static func info(_ message: @autoclosure () -> String) {
        guard !quiet else { return }
        write("info", message())
    }

    static func warn(_ message: @autoclosure () -> String) {
        guard !quiet else { return }
        write("warn", message())
    }

    static func error(_ message: @autoclosure () -> String) {
        guard !quiet else { return }
        write("error", message())
    }

    private static func write(_ level: String, _ message: String) {
        let flat = message.replacingOccurrences(of: "\n", with: " ⏎ ")
        let line = "[\(Brand.logTag)] \(level) \(flat)\n"
        FileHandle.standardOutput.write(Data(line.utf8))
    }
}
