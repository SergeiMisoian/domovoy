import Foundation

// WP-4's self-test entry (native-client+models). `Domovoy --selftest` calls `ClientSelfTests.run` once, after the
// core sections; each suite lives next to the code it checks (Model/, Audio/, Strings/, Voice/) and reports under
// its own section name (`client.store`, `client.intents`, …), so a failure names the package that owns it.
// Suites are plain subclasses of `ClientSuite`, listed below in run order; nothing here touches audio hardware,
// the network beyond loopback, or a window.

@MainActor
class ClientSuite {
    /// What every suite gets: the contract fixtures directory (src/contract/fixtures).
    struct Env {
        var fixturesDir: URL
    }

    class var name: String { "client" }
    /// Run order (lower first).
    class var order: Int { 0 }
    /// One line for humans (printed nowhere today; kept for a future runner listing).
    class var summary: String { "" }

    class func run(_ t: SelfTest.Run, _ env: Env) async {}
}

@MainActor
enum ClientSelfTests {
    static let suites: [ClientSuite.Type] = [
        ClientStoreSuite.self, ClientIntentsSuite.self, ClientBridgeSuite.self, ClientReportersSuite.self,
        ClientAudioSuite.self, ClientCopySuite.self, ClientFormatSuite.self, ClientNowSuite.self, ClientVoiceSuite.self,
    ]

    static func run(_ t: SelfTest.Run, fixturesDir: URL) async {
        let env = ClientSuite.Env(fixturesDir: fixturesDir)
        for suite in suites.sorted(by: { $0.order < $1.order }) {
            await suite.run(t, env)
        }
    }
}
