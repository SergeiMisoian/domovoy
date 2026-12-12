import Foundation

// Russian typography and the composite lines the views need (SPEC §7.4, §6.3, §6.6, §6.8, §6.9, §4.14, §7.9).
// Owned by WP-4 (native-client+models). Pure functions of their inputs and the language; every word comes from the
// StringTable — this file only decides numbers, units, quotes and which parts to show.
// Russian rules: «ёлочки» quotes; a non-breaking space before units («3 мин», «62 %»); the decimal comma; the en
// dash with spaces; CLDR plurals through the table's ICU patterns. Times are 24-hour in both languages.

enum Format {
    /// U+00A0, placed before units («3 мин», «62 %»).
    static let nbsp = "\u{00A0}"

    // MARK: Numbers

    /// 3 → «3»; 2.5 → «2,5» (RU) / "2.5" (EN); at most `fractionDigits` digits, trailing zeros dropped.
    static func number(_ value: Double, lang: Lang, fractionDigits: Int = 1) -> String {
        guard value.isFinite else { return "—" }
        if value.rounded() == value && abs(value) < 1e15 { return String(Int(value)) }
        let scale = pow(10, Double(max(0, fractionDigits)))
        let rounded = (value * scale).rounded() / scale
        if rounded.rounded() == rounded { return String(Int(rounded)) }
        var text = String(format: "%.\(max(0, fractionDigits))f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return lang == .ru ? text.replacingOccurrences(of: ".", with: ",") : text
    }

    /// 62.4 → «62 %» (RU, NBSP) / "62%" (EN). Values are rounded to whole percent.
    static func percent(_ value: Double, lang: Lang) -> String {
        let n = value.isFinite ? Int(value.rounded()) : 0
        return lang == .ru ? "\(n)\(nbsp)%" : "\(n)%"
    }

    // MARK: Durations and ages («мин», «ч», «дн» need no plurals)

    /// «3 мин» · «2 ч» · «1 ч 12 мин» · «2 дн». Under a minute counts as one minute (a duration is never «0 мин»).
    static func duration(_ seconds: TimeInterval, lang: Lang) -> String {
        let s = seconds.isFinite ? max(0, seconds) : 0
        let minutes = max(1, Int(s / 60))
        if minutes < 60 { return Strings.text("time.min", ["n": minutes], lang: lang) }
        let hours = minutes / 60
        if hours < 24 {
            let rest = minutes % 60
            return rest == 0 ? Strings.text("time.h", ["h": hours], lang: lang)
                : Strings.text("time.hm", ["h": hours, "m": rest], lang: lang)
        }
        return Strings.text("time.d", ["n": hours / 24], lang: lang)
    }

    /// «сейчас» under a minute, else `duration`. Empty for an unknown date.
    static func age(since date: Date?, now: Date, lang: Lang) -> String {
        guard let date else { return "" }
        let seconds = now.timeIntervalSince(date)
        return seconds < 60 ? Strings.text("time.now", lang: lang) : duration(seconds, lang: lang)
    }

    /// Needs rows and the card header: «ждёт 3 мин»; a fresh request says «сейчас».
    static func waiting(since date: Date?, now: Date, lang: Lang) -> String {
        guard let date else { return "" }
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return Strings.text("time.now", lang: lang) }
        return Strings.text("row.waiting", ["t": duration(seconds, lang: lang)], lang: lang)
    }

    /// Done rows: «14 мин назад»; under a minute «сейчас».
    static func ago(_ date: Date?, now: Date, lang: Lang) -> String {
        guard let date else { return "" }
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return Strings.text("time.now", lang: lang) }
        return Strings.text("row.ago", ["t": duration(seconds, lang: lang)], lang: lang)
    }

    /// Running rows (SPEC §6.3): «4:07» under an hour, then «1 ч 12» (EN "1 h 12"), then «2 дн».
    static func elapsed(since date: Date?, now: Date, lang: Lang) -> String {
        guard let date else { return "" }
        let total = max(0, Int(now.timeIntervalSince(date)))
        if total < 3_600 { return String(format: "%d:%02d", total / 60, total % 60) }
        if total < 86_400 {
            let unit = lang == .ru ? "ч" : "h"
            return "\(total / 3_600)\(nbsp)\(unit) \(String(format: "%02d", (total % 3_600) / 60))"
        }
        return Strings.text("time.d", ["n": total / 86_400], lang: lang)
    }

    /// Instant (ISO-8601) → Date, nil when absent or unparsable.
    static func date(_ instant: Instant?) -> Date? { instant?.date }

    // MARK: Clock and calendar

    private static let russianMonths = ["янв.", "февр.", "мар.", "апр.", "мая", "июн.", "июл.", "авг.", "сент.",
                                        "окт.", "нояб.", "дек."]
    private static let englishMonths = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov",
                                        "Dec"]

    /// «17:40» (24-hour, local time zone).
    static func clock(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// «17 дек.» / "Dec 17".
    static func dayMonth(_ date: Date, lang: Lang, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.day, .month], from: date)
        let day = c.day ?? 1
        let month = max(1, min(12, c.month ?? 1)) - 1
        return lang == .ru ? "\(day)\(nbsp)\(russianMonths[month])" : "\(englishMonths[month])\(nbsp)\(day)"
    }

    /// A reset or retry moment: «19:10» on the same day, else «17 дек.».
    static func when(_ date: Date, now: Date, lang: Lang, calendar: Calendar = .current) -> String {
        calendar.isDate(date, inSameDayAs: now) ? clock(date, calendar: calendar) : dayMonth(date, lang: lang, calendar: calendar)
    }

    // MARK: Quotes and text

    /// «…» in Russian, "…" in English (as the table does). Already-quoted text is left alone.
    static func quoted(_ text: String, lang: Lang) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("«") || t.hasPrefix("\"") || t.hasPrefix("„") || t.hasPrefix("“") { return t }
        return lang == .ru ? "«\(t)»" : "\"\(t)\""
    }

    /// The object of a tool line (SPEC §6.4): channels and mentions stay bare («Slack: читает #ops-alerts»),
    /// anything else is quoted («Asana: переносит «Счёт Kalinka»»).
    static func object(_ text: String, lang: Lang) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.hasPrefix("#") || t.hasPrefix("@") { return t }
        return quoted(t, lang: lang)
    }

    /// Collapses runs of whitespace (newlines included) to single spaces.
    static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Cuts to `limit` characters on a word boundary when one is near, appending «…».
    static func truncate(_ text: String, _ limit: Int) -> String {
        guard limit > 1, text.count > limit else { return text }
        let head = String(text.prefix(limit - 1))
        if let space = head.lastIndex(of: " "), head.distance(from: head.startIndex, to: space) >= (limit * 2) / 3 {
            return String(head[..<space]).trimmingCharacters(in: .whitespaces) + "…"
        }
        return head.trimmingCharacters(in: .whitespaces) + "…"
    }

    // MARK: Presenting redaction (SPEC §4.14)

    /// «Тред · {tag or project}» while presenting, else the title text.
    static func title(_ title: Title, project: ProjectRef?, presenting: Bool, lang: Lang) -> String {
        guard presenting else { return title.text }
        let tag = title.tag ?? project?.name ?? ""
        let text = Strings.text("row.redacted", ["tag": tag], lang: lang)
        return tag.isEmpty ? String(text.dropLast(3)).trimmingCharacters(in: .whitespaces) : text
    }

    /// Questions, commands, Итог, «Сейчас» lines and breadcrumbs become «Скрыто» while presenting.
    static func body(_ text: String, presenting: Bool, lang: Lang) -> String {
        presenting && !text.isEmpty ? Strings.text("row.hidden", lang: lang) : text
    }

    // MARK: Meters (SPEC §6.9)

    /// «неделя» · «5 ч» · «неделя · gpt-5.5»; unknown labels pass through.
    static func meterWindow(_ meter: Meter, lang: Lang) -> String {
        switch meter.windowKey {
        case .week?: return Strings.text("meter.window.week", lang: lang)
        case .fiveHours?: return Strings.text("meter.window.5h", lang: lang)
        default: break
        }
        let label = meter.window.trimmingCharacters(in: .whitespaces)
        let lower = label.lowercased()
        if lower == "weekly limit" || lower == "weekly" || lower == "week" {
            return Strings.text("meter.window.week", lang: lang)
        }
        if lower == "5-hour" || lower == "5h" || lower == "5 hour" || lower == "5-hour limit" {
            return Strings.text("meter.window.5h", lang: lang)
        }
        for prefix in ["Weekly · ", "Weekly - ", "Weekly: "] where label.hasPrefix(prefix) {
            return Strings.text("meter.window.week", lang: lang) + " · " + label.dropFirst(prefix.count)
        }
        return label
    }

    /// Panel footer: «Codex · неделя 58 % · сброс 17 дек.»; without a reset time the «сброс» part is left out.
    static func meterLine(_ meter: Meter, now: Date, lang: Lang) -> String {
        meterText("meter.line", meter, now: now, lang: lang)
    }

    /// Peek footer: «Лимит Codex: неделя 91 % · сброс 17 дек.».
    static func meterPeek(_ meter: Meter, now: Date, lang: Lang) -> String {
        meterText("meter.limitPeek", meter, now: now, lang: lang)
    }

    private static func meterText(_ key: String, _ meter: Meter, now: Date, lang: Lang) -> String {
        let reset = meter.resetsAt?.date
        let text = Strings.text(key, ["provider": meter.providerName, "window": meterWindow(meter, lang: lang),
                                      "p": Int(meter.usedPercent.rounded()),
                                      "when": reset.map { when($0, now: now, lang: lang) } ?? ""], lang: lang)
        guard reset == nil, let cut = text.range(of: " · ", options: .backwards) else { return text }
        return String(text[..<cut.lowerBound])
    }

    // MARK: Families (SPEC §6.6, §6.8)

    /// «18/24 · 1 ждёт · 1 сбой»; zero parts omitted; «· 3 в работе» only with `includeLive`.
    static func rollup(_ r: Rollup, lang: Lang, includeLive: Bool = false) -> String {
        var parts = [Strings.text("rollup", ["done": r.done, "total": r.total], lang: lang)]
        if r.needs > 0 { parts.append(Strings.text("rollup.needs", ["n": r.needs], lang: lang)) }
        if r.failed > 0 { parts.append(Strings.text("rollup.failed", ["n": r.failed], lang: lang)) }
        if includeLive && r.live > 0 { parts.append(Strings.text("rollup.live", ["n": r.live], lang: lang)) }
        return parts.joined(separator: " · ")
    }

    /// The closing line of an expanded family: «ещё 21: 18 готово, 1 в работе, 2 в очереди» (zero parts omitted).
    static func more(_ m: MoreMembers, lang: Lang) -> String {
        guard let pattern = Strings.pattern("rollup.more", lang: lang),
              let colon = pattern.range(of: ": ") else { return "" }
        let head = MessageFormat.format(String(pattern[..<colon.lowerBound]), ["n": m.n], lang: lang)
        let values: [String: Int] = ["done": m.done, "live": m.live, "queued": m.queued, "failed": m.failed]
        let parts = splitTopLevel(String(pattern[colon.upperBound...]), by: ", ").compactMap { part -> String? in
            let names = MessageFormat.argumentNames(part)
            guard let name = names.first, let value = values[name], value > 0 else { return nil }
            return MessageFormat.format(part, [name: value], lang: lang)
        }
        return parts.isEmpty ? head : head + ": " + parts.joined(separator: ", ")
    }

    /// Splits a pattern at `separator` outside braces (plural branches keep their commas).
    static func splitTopLevel(_ pattern: String, by separator: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        var rest = Substring(pattern)
        while let c = rest.first {
            if depth == 0, rest.hasPrefix(separator) {
                parts.append(current)
                current = ""
                rest = rest.dropFirst(separator.count)
                continue
            }
            if c == "{" { depth += 1 } else if c == "}" { depth = max(0, depth - 1) }
            current.append(c)
            rest = rest.dropFirst()
        }
        parts.append(current)
        return parts
    }

    /// Result facts (SPEC §6.8): «за 41 мин · 24/24 (2 ✕) · PR #412».
    static func facts(_ f: ResultFacts, lang: Lang) -> String {
        var parts: [String] = []
        if let ms = f.durationMs { parts.append(Strings.text("toast.in", ["t": duration(Double(ms) / 1000, lang: lang)], lang: lang)) }
        if let c = f.children {
            parts.append("\(c.done)/\(c.total)" + (c.failed > 0 ? " (\(c.failed)\(nbsp)✕)" : ""))
        }
        if let link = f.link { parts.append(link.label) }
        return parts.joined(separator: " · ")
    }

    /// «Готово за 41 мин» (result card).
    static func doneIn(_ f: ResultFacts, lang: Lang) -> String? {
        f.durationMs.map { Strings.text("card.doneIn", ["t": duration(Double($0) / 1000, lang: lang)], lang: lang) }
    }

    /// «Пока вас не было · 47 мин».
    static func digestTitle(awayMs: Int, lang: Lang) -> String {
        Strings.text("digest.title", ["t": duration(Double(awayMs) / 1000, lang: lang)], lang: lang)
    }

    /// «315 живых · 41 без движения 14+ дн».
    static func hygiene(_ h: Hygiene, lang: Lang) -> String {
        Strings.text("hygiene.line", ["n": h.live, "m": h.stale, "d": h.staleDays], lang: lang)
    }

    // MARK: VoiceOver (SPEC §7.9)

    /// «Домовой: 2 запроса ждут ответа; в работе 3 треда»; quiet and the fuel line are appended when on.
    static func earsAccessibility(_ ears: Ears, quietUntil: Date?, fuelProvider: String?, lang: Lang) -> String {
        var parts: [String] = []
        switch ears.left {
        case .needs(_, let count): parts.append(Strings.text("a11y.ears.needs", ["n": count], lang: lang))
        case .failed(let count): parts.append(Strings.text("a11y.ears.failed", ["n": count], lang: lang))
        case .done(let count): parts.append(Strings.text("a11y.ears.done", ["n": count], lang: lang))
        case .none: break
        }
        switch ears.right {
        case .work(let count, _): parts.append(Strings.text("a11y.ears.work", ["n": count], lang: lang))
        case .stalled: parts.append(Strings.text("a11y.ears.stalled", lang: lang))
        case .none: break
        }
        if ears.quiet {
            parts.append(Strings.text("a11y.ears.quiet", ["time": quietUntil.map { clock($0) } ?? ""], lang: lang)
                .trimmingCharacters(in: .whitespaces))
        }
        if ears.fuel != nil, ears.fuel != .unknown, let fuelProvider {
            parts.append(Strings.text("a11y.ears.fuel", ["provider": fuelProvider], lang: lang))
        }
        let name = Strings.text("app.name", lang: lang)
        guard let first = parts.first else { return name }
        let lead = first.hasPrefix(name + ":") ? first : "\(name): \(first)"
        return ([lead] + parts.dropFirst()).joined(separator: "; ")
    }

    /// The compact signal for VoiceOver, every counter that is not zero, in the sign's priority order:
    /// «Домовой: 1 запрос ждёт ответа; Готово, не прочитано: 1; в работе 2 треда; на поводке закреплено в bb: 1».
    static func signalAccessibility(_ signal: WorkSignal, quietUntil: Date?, fuelProvider: String?, lang: Lang) -> String {
        var parts: [String] = []
        if signal.requests > 0 { parts.append(Strings.text("a11y.ears.needs", ["n": signal.requests], lang: lang)) }
        if signal.failed > 0 { parts.append(Strings.text("a11y.ears.failed", ["n": signal.failed], lang: lang)) }
        if signal.results > 0 { parts.append(Strings.text("a11y.ears.done", ["n": signal.results], lang: lang)) }
        if signal.working > 0 {
            parts.append(Strings.text("a11y.ears.work", ["n": signal.working], lang: lang))
            if signal.sign == .stalled { parts.append(Strings.text("a11y.ears.stalled", lang: lang)) }
        }
        let pinned = signal.leash.pinnedCount
        if pinned > 0 { parts.append(Strings.text("a11y.leash.pinned", ["n": pinned], lang: lang)) }
        if signal.quiet {
            parts.append(Strings.text("a11y.ears.quiet", ["time": quietUntil.map { clock($0) } ?? ""], lang: lang)
                .trimmingCharacters(in: .whitespaces))
        }
        if let fuelProvider { parts.append(Strings.text("a11y.ears.fuel", ["provider": fuelProvider], lang: lang)) }
        let name = Strings.text("app.name", lang: lang)
        guard let first = parts.first else { return name }
        let lead = first.hasPrefix(name + ":") ? first : "\(name): \(first)"
        return ([lead] + parts.dropFirst()).joined(separator: "; ")
    }
}
