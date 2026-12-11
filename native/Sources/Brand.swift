import Foundation

/// Every product / system-visible name of the helper lives here: the Swift mirror of `src/brand.ts`.
/// A rename edits this block (and src/brand.ts). `native/build.sh` asks the compiled binary (`--brand`) for these
/// values instead of duplicating them.
enum Brand {
    // MARK: Mirror of src/brand.ts — keep identical.

    /// DISPLAY_NAME: human-facing product name (placeholder).
    static let productName = "Notchwip"
    /// PLUGIN_ID: bb plugin id (package `bb-plugin-<id>`).
    static let pluginId = "notchwip"
    /// HELPER_NAME: `.app` bundle and executable name.
    static let helperName = "NotchWIP"
    /// HELPER_BUNDLE_ID: CFBundleIdentifier of the helper.
    static let bundleIdentifier = "app.local.notchwip.helper"
    /// BB_APP_BUNDLE_ID: bb desktop app.
    static let bbBundleIdentifier = "dev.bb.desktop"

    // MARK: Derived / helper-only

    /// Prefix for log lines written to stdout (the plugin supervisor pipes them into `bb plugin logs`).
    static let logTag = "\(pluginId)-helper"
    /// Must match `PROTOCOL_VERSION` in src/contract.ts.
    static let protocolVersion = 1
    /// Header carrying the plugin token on every bridge request.
    static let tokenHeader = "x-bb-plugin-token"
    /// Default global hotkey until settings arrive (contract `ClientSettings.hotkey` overrides it; "" = off).
    static let defaultHotKey = "opt+space"
    /// Four-char code used for Carbon hotkey ids ('NWPH'); any value unique to this app works.
    static let hotKeySignature: UInt32 = 0x4E57_5048
    /// Environment variable that enables debug logging.
    static let debugEnvironmentKey = "\(pluginId.uppercased())_HELPER_DEBUG"
}

/// Process exit codes the plugin supervisor relies on (src/helper.ts).
enum ExitCode: Int32 {
    /// Normal shutdown: stdin EOF, SIGTERM, or an explicit quit.
    case ok = 0
    /// No or malformed handshake on stdin (BSD EX_USAGE).
    case badHandshake = 64
    /// The bridge answered 401: the token is stale. Respawn with a fresh handshake (EXIT_UNAUTHORIZED, BSD EX_NOPERM).
    case unauthorized = 77
    /// `--selftest` found a failure.
    case selfTestFailed = 1
    /// Bad command line for `--render` etc.
    case usage = 2
}
