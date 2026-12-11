import Foundation

/// Every product / system-visible name of the helper (SPEC §1.2): the Swift mirror of `src/shared/brand.ts`.
/// Owned by WP-0 (lead). test/server/brand.test.ts keeps both in step. `native/build.sh` asks the compiled binary
/// (`--brand`) for these values instead of duplicating them. Contract ids and exit codes live in Model/Contract.swift.
enum Brand {
    // MARK: Mirror of src/shared/brand.ts — keep identical.

    /// DISPLAY_NAME / DISPLAY_NAME_EN
    static let productName = "Домовой"
    static let productNameLatin = "Domovoy"
    /// PLUGIN_ID: bb plugin id (package `bb-plugin-<id>`).
    static let pluginId = "domovoy"
    /// HELPER_NAME: `.app` bundle and executable name.
    static let helperName = "Domovoy"
    /// HELPER_BUNDLE_ID: CFBundleIdentifier of the helper.
    static let bundleIdentifier = "local.domovoy.helper"
    /// BB_APP_BUNDLE_ID: bb desktop app.
    static let bbBundleIdentifier = "dev.bb.desktop"

    // MARK: Helper-only

    /// Default global hotkey until the snapshot's settings arrive (SPEC §5.3).
    static let defaultHotKey = "ctrl+option+k"
    /// Four-char code for Carbon hotkey ids ('DMVY').
    static let hotKeySignature: UInt32 = 0x444D_5659
    /// Environment variable that enables debug logging outside the handshake's logLevel.
    static let debugEnvironmentKey = "DOMOVOY_HELPER_DEBUG"
    /// Lock file name next to the pid file (the plugin passes the files dir; P0 uses the binary's cache dir).
    static let lockFileName = "helper.lock"
}
