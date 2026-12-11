import Foundation

// The core sections of SelfTest.swift / SelfTestBridge.swift registered as suites (orders 10…190).
// Owned by WP-7 (tests/QA). Packages add their own suites (order 200+) in their own folders; see Runner.swift.

final class FixturesSuite: SelfTestSuite {
    override class var name: String { "fixtures" }
    override class var order: Int { 10 }
    override class var summary: String { "every contract fixture decodes, keeps its item count and re-encodes to the same JSON (P0-23)" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async { SelfTest.fixtures(t, dir: env.fixturesDir) }
}

final class ToleranceSuite: SelfTestSuite {
    override class var name: String { "tolerance" }
    override class var order: Int { 20 }
    override class var summary: String { "unknown enums, broken items and missing fields never break decoding" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async { SelfTest.tolerance(t) }
}

final class OutgoingSuite: SelfTestSuite {
    override class var name: String { "outgoing" }
    override class var order: Int { 30 }
    override class var summary: String { "what the helper sends has exactly the keys the strict server schemas expect" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async { SelfTest.outgoing(t) }
}

final class ContractSuite: SelfTestSuite {
    override class var name: String { "contract" }
    override class var order: Int { 40 }
    override class var summary: String { "contract majors, handshake validation, exit codes 64/65/66/73 (P0-23)" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async { SelfTest.contract(t) }
}

final class GeometrySuite: SelfTestSuite {
    override class var name: String { "geometry" }
    override class var order: Int { 50 }
    override class var summary: String { "4 reference geometries, ear widths, neck rule, status items uncovered (P0-02, P0-03)" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async { SelfTest.geometry(t) }
}

final class ShapeSuite: SelfTestSuite {
    override class var name: String { "shape" }
    override class var order: Int { 60 }
    override class var summary: String { "NotchShape paths are finite, centred, and bandWidth matches §3.2" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async { SelfTest.shape(t) }
}

final class KeysSuite: SelfTestSuite {
    override class var name: String { "keys" }
    override class var order: Int { 70 }
    override class var summary: String { "physical key codes y/n/r/o/e/digits work in any layout; ⏎ never approves (P0-05)" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async { SelfTest.keys(t) }
}

final class HotkeySuite: SelfTestSuite {
    override class var name: String { "hotkey" }
    override class var order: Int { 80 }
    override class var summary: String { "⌃⌥K default; layout-switching chords rejected (P0-25)" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async { SelfTest.hotkeys(t) }
}

final class StringsSuite: SelfTestSuite {
    override class var name: String { "strings" }
    override class var order: Int { 90 }
    override class var summary: String { "RU/EN tables complete, CLDR plurals, no uppercase Cyrillic (P0-21)" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async { SelfTest.strings(t) }
}

final class TokensSuite: SelfTestSuite {
    override class var name: String { "tokens" }
    override class var order: Int { 100 }
    override class var summary: String { "contrast ≥ 4.5:1, no text < 10.5 pt, every transition ≤ 0.5 s (P0-21)" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async { SelfTest.tokens(t) }
}

final class StoreSuite: SelfTestSuite {
    override class var name: String { "store" }
    override class var order: Int { 110 }
    override class var summary: String { "snapshot / patch / rev gap → resync / 64-id transient ring" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async { SelfTest.store(t, dir: env.fixturesDir) }
}

final class PresenterSuite: SelfTestSuite {
    override class var name: String { "presenter" }
    override class var order: Int { 120 }
    override class var summary: String { "ladder transitions, ⌃⌥K → oldest request, open panel never interrupted (P0-08)" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async { SelfTest.presenter(t, dir: env.fixturesDir) }
}

final class AudioSuite: SelfTestSuite {
    override class var name: String { "audio" }
    override class var order: Int { 130 }
    override class var summary: String { "cue gate: quiet mutes, 4 s global gap, 60 s per family, v² volume" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async { SelfTest.audio(t) }
}

final class RenderSuite: SelfTestSuite {
    override class var name: String { "render" }
    override class var order: Int { 140 }
    override class var summary: String { "every presentation renders offscreen (notch + capsule)" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async { SelfTest.renderSmoke(t, dir: env.fixturesDir) }
}

final class BridgeSuite: SelfTestSuite {
    override class var name: String { "bridge" }
    override class var order: Int { 150 }
    override class var summary: String { "BridgeClient over a loopback WS: token, hello, 1012 reconnect, 401, fallback (P0-26)" }
    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async {
        await BridgeSelfTest.run(t, fixturesDir: env.fixturesDir)
    }
}
