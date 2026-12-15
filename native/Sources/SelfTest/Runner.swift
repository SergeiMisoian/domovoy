import AppKit
import Foundation

// Command line (after `--selftest`):
//   [fixturesDir]          contract fixtures (default: src/contract/fixtures of this plugin)
//   --only a,b             run only these suites (suite names, prefix match: "shell" runs "shell.*")
//   --skip a,b             skip these suites (e.g. --skip bridge,render for a quick run)
//   --list                 print the registered suites and exit
//   --decode <dir>         decode-only mode: decode + re-encode every file listed in <dir>/index.json (demo recordings);
//                          repeatable, and a directory without index.json is searched recursively for index.json files
//   --emit <dir>           also write what the helper itself encodes (intents, client messages) for zod validation
//   --json <file>          write a machine-readable report (acceptance evidence)
//   --verbose              print every passing check too

@MainActor
class SelfTestSuite {
    class var name: String { String(describing: self) }
    /// Run order; ties are broken by name. Core suites use 10…190; package suites should use 200+.
    class var order: Int { 500 }
    /// What the suite proves (printed by `--list`).
    class var summary: String { "" }
    /// The checks. Call `t.begin(section)` first; a suite may open several sections.
    @MainActor class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async {}
}

extension SelfTest {
    /// Inputs every suite may use.
    struct Env {
        /// Contract fixtures (index.json + *.json).
        var fixturesDir: URL
        /// When set, suites may write helper-encoded payloads here (`--emit`).
        var emitDir: URL?
        var verbose: Bool
    }

    struct Options {
        var fixturesDir: URL?
        var only: [String] = []
        var skip: [String] = []
        var list = false
        var decodeDirs: [URL] = []
        var emitDir: URL?
        var jsonReport: URL?
        var verbose = false
        var problem: String?

        init(arguments: [String]) {
            var index = 0
            func value(_ flag: String) -> String? {
                guard index + 1 < arguments.count else {
                    problem = "\(flag) needs a value"
                    return nil
                }
                index += 1
                return arguments[index]
            }
            func names(_ raw: String?) -> [String] {
                (raw ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }
            while index < arguments.count {
                let arg = arguments[index]
                switch arg {
                case "--only": only = names(value(arg))
                case "--skip": skip = names(value(arg))
                case "--list": list = true
                case "--verbose", "-v": verbose = true
                case "--decode": if let dir = value(arg) { decodeDirs.append(URL(fileURLWithPath: dir, isDirectory: true)) }
                case "--emit": emitDir = value(arg).map { URL(fileURLWithPath: $0, isDirectory: true) }
                case "--json": jsonReport = value(arg).map { URL(fileURLWithPath: $0) }
                default:
                    if arg.hasPrefix("-") {
                        problem = "unknown option \(arg)"
                    } else if fixturesDir == nil {
                        fixturesDir = URL(fileURLWithPath: arg, isDirectory: true)
                    } else {
                        problem = "unexpected argument \(arg)"
                    }
                }
                index += 1
            }
        }

        /// Prefix match on dotted names: "shell" selects "shell" and "shell.presenter".
        static func matches(_ name: String, _ patterns: [String]) -> Bool {
            patterns.contains { name == $0 || name.hasPrefix("\($0).") }
        }

        func selects(_ name: String) -> Bool {
            if !only.isEmpty && !Self.matches(name, only) { return false }
            return !Self.matches(name, skip)
        }
    }

    struct Suite {
        let name: String
        let order: Int
        let summary: String
        let run: @MainActor (Run, Env) async -> Void
    }

    static func registeredSuites() -> [Suite] {
        let core: [SelfTestSuite.Type] = [
            FixturesSuite.self, ToleranceSuite.self, OutgoingSuite.self, ContractSuite.self, GeometrySuite.self,
            ShapeSuite.self, KeysSuite.self, HotkeySuite.self, StringsSuite.self, TokensSuite.self, StoreSuite.self,
            PresenterSuite.self, AudioSuite.self, RenderSuite.self, BridgeSuite.self, AcceptanceSuite.self,
            EmitSuite.self, DeckSuite.self, ConversationSuite.self, HandSuite.self, HandOverlaySuite.self, CharacterSuite.self
        ]
        let packages = ClientSelfTests.suites + ShellFixtures.suites
        var entries = core.map { Suite(name: $0.name, order: $0.order, summary: $0.summary, run: $0.run) }
        for suite in packages {
            entries.append(Suite(name: suite.name, order: suite.order, summary: suite.summary) { run, env in
                await suite.run(run, ClientSuite.Env(fixturesDir: env.fixturesDir))
            })
        }
        return entries.sorted { ($0.order, $0.name) < ($1.order, $1.name) }
    }

    static func runAndExit(arguments: [String]) -> Never {
        let options = Options(arguments: arguments)
        if let problem = options.problem {
            FileHandle.standardError.write(Data("selftest: \(problem)\n".utf8))
            exit(HelperExit.usage.rawValue)
        }
        NSApplication.shared.setActivationPolicy(.prohibited)
        let suites = registeredSuites()
        if options.list {
            for suite in suites {
                let note = suite.summary.isEmpty ? "" : "  \(suite.summary)"
                print("\(String(suite.order).padding(toLength: 5, withPad: " ", startingAt: 0)) \(suite.name)\(note)")
            }
            exit(HelperExit.ok.rawValue)
        }
        let run = Run()
        run.verbose = options.verbose
        if !options.decodeDirs.isEmpty {
            // Decode-only: directories of contract payloads with an index.json (demo recordings, captured streams).
            let roots = options.decodeDirs.map { $0.resolvingSymlinksInPath() }
            let dirs = roots.flatMap(indexDirectories)
            if dirs.isEmpty { run.begin("decode"); run.check(false, "an index.json under \(options.decodeDirs.map(\.path))") }
            for dir in dirs {
                let base = roots.first { dir.resolvingSymlinksInPath().path.hasPrefix($0.path) }?.path ?? ""
                let rel = String(dir.resolvingSymlinksInPath().path.dropFirst(base.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                fixtures(run, dir: dir, spotChecks: false, label: rel.isEmpty ? "decode" : "decode \(rel)")
            }
            finish(run, options: options, suites: ["decode"])
        }
        let env = Env(fixturesDir: options.fixturesDir ?? defaultFixturesDir(), emitDir: options.emitDir,
                      verbose: options.verbose)
        let selected = suites.filter { options.selects($0.name) }
        if selected.isEmpty {
            FileHandle.standardError.write(Data("selftest: no suite matches --only/--skip (see --list)\n".utf8))
            exit(HelperExit.usage.rawValue)
        }
        Task { @MainActor in
            for suite in selected {
                run.begin(suite.name)
                let started = Date()
                await suite.run(run, env)
                run.timings[suite.name] = Date().timeIntervalSince(started)
            }
            finish(run, options: options, suites: selected.map(\.name))
        }
        CFRunLoopRun()
        exit(HelperExit.selfTestFailed.rawValue)
    }

    /// `dir` itself when it has an index.json, else every directory below it that has one (sorted).
    static func indexDirectories(_ dir: URL) -> [URL] {
        let fm = FileManager.default
        if fm.fileExists(atPath: dir.appendingPathComponent("index.json").path) { return [dir] }
        guard let walker = fm.enumerator(at: dir, includingPropertiesForKeys: nil) else { return [] }
        var out: [URL] = []
        for case let url as URL in walker where url.lastPathComponent == "index.json" {
            out.append(url.deletingLastPathComponent())
        }
        return out.sorted { $0.path < $1.path }
    }

    /// Prints per-section counts, every failure and the summary line (last line: "PASS …" or "FAIL …"); exits.
    static func finish(_ run: Run, options: Options, suites: [String]) -> Never {
        let names = Set(run.sections.keys).union(run.failedSections.keys).sorted()
        let width = max(12, names.map(\.count).max() ?? 0)
        for name in names {
            let passed = run.sections[name] ?? 0
            let failed = run.failedSections[name] ?? 0
            let padded = name.padding(toLength: width, withPad: " ", startingAt: 0)
            print("  \(failed == 0 ? "ok  " : "FAIL") \(padded) \(passed) pass\(failed > 0 ? ", \(failed) fail" : "")")
        }
        for failure in run.failures { print("FAIL \(failure)") }
        if let url = options.jsonReport { writeReport(run, to: url, suites: suites) }
        if run.failures.isEmpty {
            print("PASS \(run.passed) checks in \(names.count) sections (\(suites.count) suites)")
            exit(HelperExit.ok.rawValue)
        }
        print("FAIL \(run.failures.count) of \(run.total) checks (\(run.failedSections.count) sections failing)")
        exit(HelperExit.selfTestFailed.rawValue)
    }

    static func writeReport(_ run: Run, to url: URL, suites: [String]) {
        var sections: [String: Any] = [:]
        for name in Set(run.sections.keys).union(run.failedSections.keys) {
            sections[name] = ["passed": run.sections[name] ?? 0, "failed": run.failedSections[name] ?? 0]
        }
        let report: [String: Any] = [
            "ok": run.failures.isEmpty,
            "contract": Contract.id,
            "passed": run.passed,
            "failed": run.failures.count,
            "suites": suites,
            "sections": sections,
            "seconds": run.timings,
            "failures": run.failures,
            "at": ISO8601DateFormatter().string(from: Date()),
        ]
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: url)
        } catch {
            run.begin("report")
            run.check(false, "write report", String(describing: error))
            FileHandle.standardError.write(Data("selftest: cannot write \(url.path): \(error)\n".utf8))
        }
    }
}
