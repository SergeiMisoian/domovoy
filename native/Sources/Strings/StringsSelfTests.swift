import Foundation

// Self-test suites of the copy layer (SPEC §8, §7.4, §6.4, §6.5, §4.14, §7.9). Owned by WP-4 (native-client+models).
// Run by `ClientSelfTests` (Model/ClientSelfTests.swift) from `Domovoy --selftest`.
//   client.copy    every §8 key in RU and EN, compared with docs/SPEC.md itself; plurals 0…111; NBSP; register
//   client.format  durations, ages, clock, percent, decimal comma, quotes, meters, roll-ups, facts, VoiceOver, redaction
//   client.now     every «Сейчас» / wait verb of the now-lines fixture, RU and EN, presenting

final class ClientCopySuite: ClientSuite {
    override class var name: String { "client.copy" }
    override class var order: Int { 260 }
    override class var summary: String { "every §8 key RU/EN equals docs/SPEC.md; CLDR plurals 0…111; NBSP units; no caps, no «!» (P0-21)" }

    /// SPEC §8 rows: key → (RU, EN), group rows («`lane.all` / `.needs`») expanded. nil when the section is missing.
    static func specCopy(_ text: String) -> [String: (ru: String, en: String)]? {
        guard let start = text.range(of: "## 8. Copy"),
              let end = text.range(of: "\n## 9.", range: start.upperBound..<text.endIndex) else { return nil }
        var rows: [String: (ru: String, en: String)] = [:]
        for raw in text[start.upperBound..<end.lowerBound].split(separator: "\n") where raw.hasPrefix("| `") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("|") { line.removeFirst() }
            if line.hasSuffix("|") { line.removeLast() }
            let cells = line.components(separatedBy: " | ").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count == 3 else { continue }
            let pieces = cells[0].components(separatedBy: "`")
            var keys: [String] = []
            var base = ""
            for (i, piece) in pieces.enumerated() where i % 2 == 1 {
                if piece.hasPrefix(".") {
                    keys.append(base + piece)
                } else {
                    keys.append(piece)
                    base = piece.split(separator: ".").dropLast().joined(separator: ".")
                }
            }
            let ru = cells[1].replacingOccurrences(of: " (zero parts omitted)", with: "")
            let en = cells[2]
            if keys.count == 1 {
                rows[keys[0]] = (ru, en)
            } else {
                let rus = ru.components(separatedBy: " / "), ens = en.components(separatedBy: " / ")
                guard rus.count == keys.count, ens.count == keys.count else { continue }
                for (i, key) in keys.enumerated() { rows[key] = (rus[i], ens[i]) }
            }
        }
        return rows
    }

    /// docs/SPEC.md of this plugin: next to the fixtures' plugin root, else found by walking up from this file.
    static func specURL(_ env: ClientSuite.Env) -> URL? {
        let fromFixtures = env.fixturesDir.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("docs/SPEC.md")
        if FileManager.default.fileExists(atPath: fromFixtures.path) { return fromFixtures }
        var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<8 {
            let candidate = url.appendingPathComponent("docs/SPEC.md")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
            url.deleteLastPathComponent()
        }
        return nil
    }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("client.copy")
        let nbsp = Format.nbsp
        func plain(_ s: String) -> String { s.replacingOccurrences(of: nbsp, with: " ") }

        // 1. Every key of SPEC §8, RU and EN, against the spec text itself.
        guard let url = specURL(env), let text = try? String(contentsOf: url, encoding: .utf8),
              let spec = specCopy(text) else {
            t.check(false, "docs/SPEC.md §8 found and parsed")
            return
        }
        let specKeys = spec.keys.filter { !$0.hasPrefix("cli.") }
        t.equal(specKeys.count, 211, "§8 has 211 helper keys (+ 6 cli.* on the TS side)")
        var missing: [String] = [], different: [String] = []
        for key in specKeys.sorted() {
            guard let (ruSpec, enSpec) = spec[key] else { continue }
            for (lang, expected) in [(Lang.ru, ruSpec), (Lang.en, enSpec)] {
                guard let ours = Strings.has(key, lang: lang) ? Strings.pattern(key, lang: lang) : nil else {
                    missing.append("\(lang.rawValue):\(key)")
                    continue
                }
                if plain(ours) == expected { continue }
                if let sample = StringTable.pluralUpgrades[key] {
                    let a = plain(MessageFormat.format(ours, sample, lang: lang))
                    let b = MessageFormat.format(expected, sample, lang: lang)
                    if a == b { continue }
                    different.append("\(lang.rawValue):\(key) «\(a)» ≠ «\(b)»")
                } else {
                    different.append("\(lang.rawValue):\(key) «\(ours)» ≠ «\(expected)»")
                }
            }
        }
        t.check(missing.isEmpty, "every §8 key exists in RU and EN", missing.prefix(8).joined(separator: ", "))
        t.check(different.isEmpty, "every pattern equals §8 (NBSP-normalised; plural upgrades at their samples)",
                different.prefix(6).joined(separator: " | "))
        let extra = Set(StringTable.ru.keys).subtracting(specKeys).subtracting(StringTable.additions)
        t.check(extra.isEmpty, "no keys beyond §8 except the documented additions", extra.sorted().joined(separator: ", "))
        t.equal(Set(StringTable.ru.keys), Set(StringTable.en.keys), "RU and EN carry the same keys")
        t.check(StringTable.pluralUpgrades.keys.allSatisfy { spec[$0] != nil }, "every plural upgrade is a §8 key")

        // 2. Well-formed patterns: balanced braces, nothing left unformatted with sample arguments, both languages.
        var broken: [String] = []
        for lang in [Lang.ru, Lang.en] {
            let table = lang == .ru ? StringTable.ru : StringTable.en
            for (key, pattern) in table {
                guard MessageFormat.isBalanced(pattern) else { broken.append("\(key) braces"); continue }
                var args: [String: Any] = [:]
                for name in MessageFormat.argumentNames(pattern) { args[name] = 2 }
                let out = MessageFormat.format(pattern, args, lang: lang)
                if out.contains("{") || out.contains("}") || out.isEmpty { broken.append("\(lang.rawValue):\(key) → \(out)") }
            }
        }
        t.check(broken.isEmpty, "every pattern formats cleanly", broken.prefix(6).joined(separator: ", "))

        // 3. Register: no uppercase Cyrillic words, no exclamation marks, sentence case for section headers.
        let shouting = StringTable.ru.filter { _, v in
            v.split(whereSeparator: { !$0.isLetter }).contains { w in
                w.count >= 2 && w.allSatisfy { ("А"..."Я").contains($0) || $0 == "Ё" }
            }
        }
        t.check(shouting.isEmpty, "no uppercase Cyrillic", shouting.keys.sorted().joined(separator: ", "))
        let bangs = (StringTable.ru.merging(StringTable.en.mapKeys { "en:" + $0 }) { a, _ in a }).filter { $0.value.contains("!") }
        t.check(bangs.isEmpty, "no exclamation marks", bangs.keys.sorted().joined(separator: ", "))
        for key in ["section.needs", "section.working", "section.done", "section.idle"] {
            let s = Strings.text(key, lang: .ru)
            t.check(s.first?.isUppercase == true && s.dropFirst().allSatisfy { !$0.isUppercase }, "sentence case: \(key)", s)
        }

        // 4. CLDR plurals in real keys for 0 1 2 5 11 12 21 22 25 111 (one / few / many).
        let ns = [0, 1, 2, 5, 11, 12, 21, 22, 25, 111]
        let forms: [(key: String, one: String, few: String, many: String)] = [
            ("a11y.ears.needs", "запрос ждёт ответа", "запроса ждут ответа", "запросов ждут ответа"),
            ("a11y.ears.work", "тред", "треда", "тредов"),
            ("card.files", "файл", "файла", "файлов"),
            ("alert.planReady", "шаг", "шага", "шагов"),
            ("card.planSteps", "шаг", "шага", "шагов"),
            ("band.failed", "сбой", "сбоя", "сбоев"),
            ("rollup.failed", "сбой", "сбоя", "сбоев"),
            ("digest.failed", "сбой", "сбоя", "сбоев"),
            ("a11y.ears.failed", "сбой", "сбоя", "сбоев"),
            ("band.needs", "ждёт вас", "ждут вас", "ждут вас"),
            ("rollup.needs", "ждёт", "ждут", "ждут"),
            ("digest.needs", "ждёт", "ждут", "ждут"),
            ("wait.children", "дочерний", "дочерних", "дочерних"),
            ("confirm.archive", "дочерним", "дочерними", "дочерними"),
            ("section.idle.line", "тред", "треда", "тредов"),
            ("card.actions.read", "файл", "файла", "файлов"),
        ]
        var wrong: [String] = []
        for f in forms {
            for n in ns {
                let category = Plural.category(Double(n), lang: .ru)
                let word = category == .one ? f.one : category == .few ? f.few : f.many
                let out = plain(Strings.text(f.key, ["n": n], lang: .ru))
                if !out.contains("\(n) \(word)") { wrong.append("\(f.key) \(n) → \(out)") }
            }
        }
        t.check(wrong.isEmpty, "Russian plurals in 16 keys × 10 counts", wrong.prefix(5).joined(separator: " | "))
        t.equal(plain(Strings.text("hygiene.line", ["n": 1, "m": 0, "d": 14], lang: .ru)), "1 живой · 0 без движения 14+ дн",
                "hygiene.line one")
        t.equal(Strings.text("a11y.ears.needs", ["n": 1], lang: .en), "Domovoy: 1 request waiting", "EN plural one")
        t.equal(Strings.text("a11y.ears.needs", ["n": 2], lang: .en), "Domovoy: 2 requests waiting", "EN plural other")
        t.equal(Strings.text("section.idle.line", ["n": 1], lang: .en), "Idle: 1 thread · show", "EN idle line one")
        t.equal(MessageFormat.format("{n, plural, =0{нет} one{# тред} other{# тредов}}", ["n": 0], lang: .ru), "нет",
                "exact =0 branch wins")
        t.equal(MessageFormat.format("{x, select, a{A} other{O}}", ["x": "b"], lang: .ru), "O", "select falls back to other")
        t.equal(MessageFormat.format("{p}", ["p": 1.5], lang: .ru), "1,5", "decimal comma inside a pattern")
        t.equal(MessageFormat.format("{oops", ["oops": 1], lang: .ru), "1", "an unterminated argument never crashes")

        t.equal(Strings.text("peek.more", ["n": 4], lang: .ru), "ещё 4", "peek «ещё N» (addition)")
        t.equal(Strings.text("a11y.alert.pager", ["i": 1, "n": 3], lang: .en), "request 1 of 3", "pager a11y (addition)")

        // 5. NBSP before units (SPEC §7.4).
        t.equal(Strings.text("time.min", ["n": 3], lang: .ru), "3\(nbsp)мин", "«3 мин» with NBSP")
        t.equal(Strings.text("time.hm", ["h": 1, "m": 12], lang: .ru), "1\(nbsp)ч 12\(nbsp)мин", "«1 ч 12 мин» with NBSP")
        t.equal(Strings.text("row.context", ["p": 71], lang: .ru), "контекст 71\(nbsp)%", "«71 %» with NBSP")
        t.check(Strings.text("meter.line", ["provider": "Codex", "window": "неделя", "p": 58, "when": "17 дек."], lang: .ru)
                    .contains("58\(nbsp)%"), "meter percent with NBSP")
    }
}

final class ClientFormatSuite: ClientSuite {
    override class var name: String { "client.format" }
    override class var order: Int { 270 }
    override class var summary: String { "durations, ages, clock, %, decimal comma, «ёлочки», meters, roll-ups, facts, VoiceOver, redaction" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("client.format")
        let n = Format.nbsp
        let ru = Lang.ru, en = Lang.en
        // Durations and ages.
        t.equal(Format.duration(30, lang: ru), "1\(n)мин", "a duration is never «0 мин»")
        t.equal(Format.duration(41 * 60 + 20, lang: ru), "41\(n)мин", "41 мин")
        t.equal(Format.duration(3_600, lang: ru), "1\(n)ч", "whole hours: «1 ч»")
        t.equal(Format.duration(72 * 60, lang: ru), "1\(n)ч 12\(n)мин", "1 ч 12 мин")
        t.equal(Format.duration(3 * 86_400 + 5, lang: ru), "3\(n)дн", "days: «3 дн»")
        t.equal(Format.duration(72 * 60, lang: en), "1\(n)h 12\(n)min", "EN 1 h 12 min")
        let now = Date(timeIntervalSince1970: 1_797_000_000)
        t.equal(Format.age(since: now.addingTimeInterval(-20), now: now, lang: ru), "сейчас", "age under a minute")
        t.equal(Format.waiting(since: now.addingTimeInterval(-180), now: now, lang: ru), "ждёт 3\(n)мин", "«ждёт 3 мин»")
        t.equal(Format.ago(now.addingTimeInterval(-14 * 60), now: now, lang: ru), "14\(n)мин назад", "«14 мин назад»")
        t.equal(Format.ago(now.addingTimeInterval(-10), now: now, lang: ru), "сейчас", "no «сейчас назад»")
        t.equal(Format.elapsed(since: now.addingTimeInterval(-247), now: now, lang: ru), "4:07", "running clock m:ss")
        t.equal(Format.elapsed(since: now.addingTimeInterval(-72 * 60), now: now, lang: ru), "1\(n)ч 12", "running ≥ 1 h: «1 ч 12»")
        t.equal(Format.age(since: nil, now: now, lang: ru), "", "unknown date → empty")
        // Numbers.
        t.equal(Format.percent(62.4, lang: ru), "62\(n)%", "«62 %» with NBSP")
        t.equal(Format.percent(62.6, lang: en), "63%", "EN 63%")
        t.equal(Format.number(1.5, lang: ru), "1,5", "decimal comma")
        t.equal(Format.number(1.5, lang: en), "1.5", "EN decimal point")
        t.equal(Format.number(3, lang: ru), "3", "integers stay integers")
        t.equal(Format.number(2.04, lang: ru), "2", "one fraction digit, trailing zero dropped")
        // Quotes and text.
        t.equal(Format.quoted("Счёт Kalinka", lang: ru), "«Счёт Kalinka»", "«ёлочки»")
        t.equal(Format.quoted("timeout", lang: en), "\"timeout\"", "EN quotes as in the table")
        t.equal(Format.quoted("«уже»", lang: ru), "«уже»", "already quoted text is left alone")
        t.equal(Format.object("#ops", lang: ru), "#ops", "channels stay bare")
        t.equal(Format.object("Счёт", lang: ru), "«Счёт»", "objects are quoted")
        let long = "Перенести просроченные задачи Asana на следующую неделю и сообщить в канал"
        let cut = Format.truncate(long, 36)
        t.check(cut.count <= 36 && cut.hasSuffix("…") && !cut.contains("  "), "truncate on a word boundary", cut)
        t.equal(Format.truncate("короткий", 36), "короткий", "short text untouched")
        t.equal(Format.oneLine("a\n  b\tc"), "a b c", "whitespace collapsed")
        // Clock and calendar (local time zone, as the UI shows).
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let evening = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 17, minute: 40))!
        let reset = cal.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 9, minute: 0))!
        let later = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 19, minute: 10))!
        t.equal(Format.clock(evening), "17:40", "24-hour clock")
        t.equal(Format.dayMonth(reset, lang: ru), "17\(n)дек.", "«17 дек.»")
        t.equal(Format.dayMonth(reset, lang: en), "Dec\(n)17", "EN Dec 17")
        t.equal(Format.when(later, now: evening, lang: ru), "19:10", "same day → time")
        t.equal(Format.when(reset, now: evening, lang: ru), "17\(n)дек.", "another day → date")
        // Meters (SPEC §6.9).
        func decode<T: Decodable>(_ type: T.Type, _ json: String) -> T? { SelfTest.decode(type, json) }
        guard let codex = decode(Meter.self, """
            {"provider":"codex","providerName":"Codex","window":"Weekly limit","windowKey":"week","usedPercent":58,
             "resetsAt":"\(InstantFormat.string(reset))","observedAt":null}
            """) else {
            t.check(false, "meter decodes")
            return
        }
        t.equal(Format.meterLine(codex, now: evening, lang: ru), "Codex · неделя 58\(n)% · сброс 17\(n)дек.", "footer meter line")
        t.equal(Format.meterPeek(codex, now: evening, lang: ru), "Лимит Codex: неделя 58\(n)% · сброс 17\(n)дек.", "peek meter line")
        var noReset = codex
        noReset.resetsAt = nil
        t.equal(Format.meterLine(noReset, now: evening, lang: ru), "Codex · неделя 58\(n)%", "no reset → no «сброс»")
        var model = codex
        model.windowKey = nil
        model.window = "Weekly · gpt-5.5"
        t.equal(Format.meterWindow(model, lang: ru), "неделя · gpt-5.5", "«Weekly · {model}» → «неделя · {model}»")
        model.window = "5-hour"
        t.equal(Format.meterWindow(model, lang: ru), "5\(n)ч", "«5-hour» → «5 ч»")
        model.window = "Monthly credits"
        t.equal(Format.meterWindow(model, lang: ru), "Monthly credits", "unknown labels pass through")
        // Families.
        func rollupOf(_ total: Int, _ done: Int, _ live: Int, _ needs: Int, _ failed: Int) -> Rollup {
            decode(Rollup.self, #"{"total":\#(total),"done":\#(done),"live":\#(live),"needs":\#(needs),"failed":\#(failed),"queued":0}"#)!
        }
        func moreOf(_ n: Int, _ done: Int, _ live: Int, _ queued: Int, _ failed: Int) -> MoreMembers {
            decode(MoreMembers.self, #"{"n":\#(n),"done":\#(done),"live":\#(live),"queued":\#(queued),"failed":\#(failed)}"#)!
        }
        let rollup = rollupOf(24, 18, 3, 1, 1)
        t.equal(Format.rollup(rollup, lang: ru), "18/24 · 1 ждёт · 1 сбой", "roll-up «18/24 · 1 ждёт · 1 сбой»")
        t.equal(Format.rollup(rollup, lang: ru, includeLive: true), "18/24 · 1 ждёт · 1 сбой · 3 в работе", "roll-up with live")
        t.equal(Format.rollup(rollupOf(6, 6, 0, 0, 0), lang: ru), "6/6",
                "zero parts omitted")
        t.equal(Format.rollup(rollupOf(6, 2, 0, 2, 3), lang: ru), "2/6 · 2 ждут · 3 сбоя",
                "plural roll-up parts")
        t.equal(Format.more(moreOf(21, 18, 1, 2, 0), lang: ru),
                "ещё 21: 18 готово, 1 в работе, 2 в очереди", "«ещё 21: …» (SPEC §6.6 example)")
        t.equal(Format.more(moreOf(3, 0, 0, 0, 3), lang: ru), "ещё 3: 3 сбоя",
                "only non-zero parts, pluralised")
        t.equal(Format.more(moreOf(2, 2, 0, 0, 0), lang: en), "2 more: 2 done", "EN more")
        let facts = decode(ResultFacts.self, #"{"durationMs":2460000,"children":{"done":24,"total":24,"failed":2},"link":{"label":"PR #412","url":"https://github.com/x/y/pull/412"}}"#)!
        t.equal(Format.facts(facts, lang: ru), "за 41\(n)мин · 24/24 (2\(n)✕) · PR #412", "facts «за 41 мин · 24/24 (2 ✕) · PR #412»")
        t.equal(Format.doneIn(facts, lang: ru), "Готово за 41\(n)мин", "«Готово за 41 мин»")
        t.equal(Format.digestTitle(awayMs: 47 * 60_000, lang: ru), "Пока вас не было · 47\(n)мин", "digest title")
        t.equal(Format.hygiene(Hygiene(live: 315, stale: 41, staleDays: 14), lang: ru), "315 живых · 41 без движения 14+\(n)дн",
                "hygiene line (SPEC §6.10)")
        // VoiceOver (SPEC §7.9, P0-29).
        let busy = Ears(left: .needs(glyph: .question, count: 2), right: .work(count: 3, progress: 0.4), fuel: nil, quiet: false)
        t.equal(Format.earsAccessibility(busy, quietUntil: nil, fuelProvider: nil, lang: ru),
                "Домовой: 2 запроса ждут ответа; в работе 3 треда", "P0-29 VoiceOver sentence")
        let failedOnly = Ears(left: .failed(count: 1), right: .none, fuel: nil, quiet: false)
        t.equal(Format.earsAccessibility(failedOnly, quietUntil: nil, fuelProvider: nil, lang: ru), "Домовой: 1 сбой", "failed ears")
        let quiet = Ears(left: .none, right: .stalled(count: 2), fuel: .coral, quiet: true)
        t.equal(Format.earsAccessibility(quiet, quietUntil: evening, fuelProvider: "Codex", lang: ru),
                "Домовой: все работающие молчат; тишина до 17:40; лимит Codex почти исчерпан", "stalled + quiet + fuel")
        t.equal(Format.earsAccessibility(.none, quietUntil: nil, fuelProvider: nil, lang: en), "Domovoy", "nothing → the name")
        // Presenting redaction (SPEC §4.14, P0-18).
        let project = ProjectRef(id: "p", name: "Рабочий хаб", mark: 2)
        t.equal(Format.title(Title(tag: "ops", text: "Перенести задачи"), project: project, presenting: true, lang: ru), "Тред · ops",
                "title → «Тред · {tag}»")
        t.equal(Format.title(Title(tag: nil, text: "Перенести задачи"), project: project, presenting: true, lang: ru),
                "Тред · Рабочий хаб", "no tag → the project")
        t.equal(Format.title(Title(tag: nil, text: "x"), project: nil, presenting: true, lang: ru), "Тред", "nothing → «Тред»")
        t.equal(Format.title(Title(tag: "ops", text: "Перенести задачи"), project: project, presenting: false, lang: ru),
                "Перенести задачи", "not presenting → the title")
        t.equal(Format.body("git push --force", presenting: true, lang: ru), "Скрыто", "commands hidden")
        t.equal(Format.body("git push --force", presenting: false, lang: ru), "git push --force", "…only while presenting")
    }
}

final class ClientNowSuite: ClientSuite {
    override class var name: String { "client.now" }
    override class var order: Int { 280 }
    override class var summary: String { "every «Сейчас» / wait verb of the now-lines fixture localised in RU and EN (P0-13)" }

    override class func run(_ t: SelfTest.Run, _ env: ClientSuite.Env) async {
        t.begin("client.now")
        let n = Format.nbsp
        guard let lines = SelfTest.load([NowLine].self, env.fixturesDir, "now-lines"), !lines.isEmpty else {
            t.check(false, "now-lines fixture loads")
            return
        }
        let verbs = Set(lines.map(\.verb))
        t.check(NowVerb.known.allSatisfy(verbs.contains), "the fixture covers every NowVerb",
                NowVerb.known.filter { !verbs.contains($0) }.map(\.rawValue).joined(separator: ", "))
        for lang in [Lang.ru, Lang.en] {
            let bad = lines.map { NowText.render($0, lang: lang) }.filter { $0.isEmpty || $0.text.contains("{") || $0.text.contains("}") }
            t.check(bad.isEmpty, "\(lang.rawValue): every line renders", bad.map(\.text).joined(separator: " | "))
        }
        func ru(_ line: NowLine) -> NowText { NowText.render(line, lang: .ru) }
        func line(_ json: String) -> NowLine? { try? JSONDecoder().decode(NowLine.self, from: Data(json.utf8)) }
        let expected: [(String, String)] = [
            (#"{"verb":"test"}"#, "Запускает тесты"),
            (#"{"verb":"push","outbound":true}"#, "Публикует ветку"),
            (#"{"verb":"run","arg":"pnpm lint --fix"}"#, "Выполняет pnpm lint --fix"),
            (#"{"verb":"edit","arg":"keys.ts","more":2}"#, "Правит keys.ts (+2 файла)"),
            (#"{"verb":"edit","arg":"README.md","more":0}"#, "Правит README.md"),
            (#"{"verb":"edit","arg":"a.ts","more":5}"#, "Правит a.ts (+5 файлов)"),
            (#"{"verb":"read","arg":"README.md"}"#, "Читает README.md"),
            (#"{"verb":"search","arg":"timeout"}"#, "Ищет «timeout»"),
            (#"{"verb":"web"}"#, "Ищет в сети"),
            (#"{"verb":"fetch","arg":"openrouter.ai"}"#, "Открывает openrouter.ai"),
            (#"{"verb":"tool","service":"Asana","toolVerb":"move","tool":"update_task","arg":"Счёт Kalinka"}"#,
             "Asana: переносит «Счёт Kalinka»"),
            (##"{"verb":"tool","service":"Slack","toolVerb":"read","arg":"#ops-alerts"}"##, "Slack: читает #ops-alerts"),
            (#"{"verb":"tool","service":"Календарь","toolVerb":"search","tool":"find_free_slot"}"#, "Календарь: ищет"),
            (#"{"verb":"tool","service":"Fireflies","tool":"transcribe_magic"}"#, "Fireflies: transcribe_magic"),
            (#"{"verb":"tool","toolVerb":"search","arg":"счета"}"#, "Ищет «счета»"),
            (#"{"verb":"delegate","arg":"проверить тесты судьи r7"}"#, "Поручает субагенту: проверить тесты судьи r7"),
            (#"{"verb":"bg","arg":"pnpm build --watch"}"#, "Фоном: pnpm build --watch"),
            (#"{"verb":"plan","step":{"i":4,"n":6}}"#, "План · шаг 4/6"),
            (#"{"verb":"plan"}"#, "План"),
            (#"{"verb":"think"}"#, "Думает…"),
            (#"{"verb":"waitChildren","n":3}"#, "Ждёт 3 дочерних"),
            (#"{"verb":"waitChildren","n":1}"#, "Ждёт 1 дочерний"),
            (#"{"verb":"workflow","arg":"judge-eval"}"#, "Workflow «judge-eval»"),
            (#"{"verb":"limit"}"#, "В очереди: лимит параллельности"),
            (#"{"verb":"host","arg":"mac-studio"}"#, "Ждёт хост «mac-studio»"),
            (#"{"verb":"starting"}"#, "Запускается…"),
            (#"{"verb":"silent","minutes":9,"last":{"verb":"test"}}"#, "Молчит 9 мин · последнее: Запускает тесты"),
            (#"{"verb":"silent","minutes":4}"#, "Молчит 4 мин"),
        ]
        for (json, text) in expected {
            guard let l = line(json) else { t.check(false, "decode \(json)"); continue }
            t.equal(ru(l).text, text, "RU \(text)")
        }
        let slack = line(##"{"verb":"tool","service":"Slack","toolVerb":"send","tool":"chat_postMessage","arg":"#ops","outbound":true}"##)!
        t.equal(ru(slack).text, "Slack: отправляет #ops", "Slack send line")
        t.check(ru(slack).outbound, "Slack send carries the outbound ↗ (P0-13)")
        let comment = line(#"{"verb":"tool","service":"Asana","toolVerb":"comment","arg":"Счёт Kalinka"}"#)!
        t.check(ru(comment).outbound, "a comment counts as outbound even without the flag")
        let silentOut = line(#"{"verb":"silent","minutes":31,"last":{"verb":"tool","service":"Asana","toolVerb":"comment","arg":"Счёт Kalinka","outbound":true}}"#)!
        t.equal(ru(silentOut).text, "Молчит 31 мин · последнее: Asana: комментирует «Счёт Kalinka»", "silence keeps the last line")
        t.check(ru(silentOut).outbound, "…and its outbound arrow")
        let run = ru(line(#"{"verb":"run","arg":"pnpm lint --fix"}"#)!)
        t.equal(run.mono, "pnpm lint --fix", "commands are set in mono")
        let longCmd = ru(line(#"{"verb":"run","arg":"pnpm import:bookings --dry-run --since 2026-01-01 --verbose"}"#)!)
        t.check((longCmd.mono?.count ?? 99) <= 40, "commands are cut to 40 characters", longCmd.mono ?? "")
        t.check(!ru(line(#"{"verb":"test"}"#)!).outbound, "tests are not outbound")
        // English.
        func en(_ json: String) -> String { NowText.render(line(json), lang: .en).text }
        t.equal(en(#"{"verb":"tool","service":"Asana","toolVerb":"move","arg":"Счёт Kalinka"}"#), "Asana: moving \"Счёт Kalinka\"",
                "EN tool line")
        t.equal(en(#"{"verb":"silent","minutes":9,"last":{"verb":"test"}}"#), "Silent 9 min · last: Running tests", "EN silence")
        t.equal(en(#"{"verb":"waitChildren","n":1}"#), "Waiting on 1 child", "EN children one")
        t.equal(en(#"{"verb":"edit","arg":"keys.ts","more":2}"#), "Editing keys.ts (+2 files)", "EN edit")
        // Presenting and nothing.
        t.equal(NowText.render(slack, lang: .ru, presenting: true).text, "Скрыто", "presenting hides «Сейчас» (P0-18)")
        t.check(!NowText.render(slack, lang: .ru, presenting: true).outbound, "…and its arrow")
        t.check(NowText.render(nil, lang: .ru).isEmpty, "no line → empty")
        t.check(NowText.render(line(#"{"verb":"teleport"}"#), lang: .ru).isEmpty, "an unknown verb → empty, never a raw key")
        _ = n
    }
}

private extension Dictionary where Key == String {
    func mapKeys(_ transform: (String) -> String) -> [String: Value] {
        Dictionary(uniqueKeysWithValues: map { (transform($0.key), $0.value) })
    }
}
