import Foundation
import SwiftUI

// Copy helpers of the panel and the cards (WP-6): «Сейчас» lines, ages, dates, meters, roll-ups and presenting-mode
// redaction, all built from the §8 keys through `Strings` — no visible string is invented here.

@MainActor
struct DeckText {
    let strings: Strings
    let ink: CompactInk
    /// Режим показа (§4.14): titles become «Тред · {tag}», texts «Скрыто».
    let presenting: Bool
    /// Reference time for ages (DeckEnv.now).
    private(set) var now: Date

    init(strings: Strings, store: Store, increaseContrast: Bool = false) {
        ink = CompactInk(increaseContrast: increaseContrast)
        self.strings = strings
        presenting = store.snap.state.presenting
        now = DeckEnv.now(store)
    }

    var lang: Lang { strings.lang }

    /// The same helpers at another moment (age labels tick at 1 Hz live; offscreen they keep the snapshot's clock).
    func at(_ date: Date) -> DeckText {
        guard !DeckEnv.isOffscreen else { return self }
        var copy = self
        copy.now = date
        return copy
    }

    func t(_ key: String, _ args: [String: Any] = [:]) -> String { strings.t(key, args) }

    /// The copy key exists in the table (optional keys such as the cheat-sheet labels).
    func has(_ key: String) -> Bool { Strings.has(key, lang: lang) }

    // MARK: Titles and redaction

    /// A row / card title; «Тред · {tag or project}» while presenting.
    func title(_ title: Title, project: ProjectRef?) -> String {
        Format.title(title, project: project, presenting: presenting, lang: lang)
    }

    /// The category tag beside a title (hidden while presenting: the redacted title carries it).
    func tag(_ title: Title) -> String? {
        presenting ? nil : title.tag.flatMap { $0.isEmpty ? nil : $0.lowercased() }
    }

    /// Questions, commands, Итог, «Сейчас», breadcrumbs: «Скрыто» while presenting.
    func secret(_ text: String) -> String { presenting ? t("row.hidden") : text }

    /// A breadcrumb crumb «research: Judge eval harness».
    func crumb(_ title: Title) -> String {
        if presenting { return t("row.hidden") }
        if let tag = title.tag, !tag.isEmpty { return "\(tag.lowercased()): \(title.text)" }
        return title.text
    }

    /// Russian «ёлочки», English curly quotes.
    func quote(_ text: String) -> String { Format.quoted(text, lang: lang) }
    func clock(since instant: Instant) -> String { Format.elapsed(since: instant.date, now: now, lang: lang) }
    func minutes(since instant: Instant) -> String { Format.age(since: instant.date, now: now, lang: lang) }
    func waiting(since instant: Instant) -> String { Format.waiting(since: instant.date, now: now, lang: lang) }
    func ago(since instant: Instant) -> String { Format.ago(instant.date, now: now, lang: lang) }
    func duration(ms: Int) -> String { Format.duration(TimeInterval(ms) / 1000, lang: lang) }
    func time(_ date: Date) -> String { Format.clock(date) }
    func when(_ date: Date) -> String { Format.when(date, now: now, lang: lang) }
    func nowPlain(_ line: NowLine) -> String { NowText.render(line, lang: lang, presenting: presenting).text }

    func nowAttributed(_ line: NowLine, mono: Font?) -> AttributedString {
        let rendered = NowText.render(line, lang: lang, presenting: presenting)
        var value = AttributedString(rendered.text)
        if let mono, let argument = rendered.mono, let range = value.range(of: argument) { value[range].font = mono }
        return value
    }

    /// Cuts on a word boundary and appends «…».
    static func cut(_ text: String, _ limit: Int) -> String {
        guard text.count > limit else { return text }
        let prefix = String(text.prefix(limit))
        if let space = prefix.lastIndex(of: " "), prefix.distance(from: prefix.startIndex, to: space) > limit / 2 {
            return String(prefix[..<space]) + "…"
        }
        return prefix + "…"
    }

    // MARK: Family facts

    /// The status phrase of a family row (§6.3 «Сейчас» / status).
    func status(_ family: Family) -> String {
        switch family.state {
        case .done:
            return secret(family.result?.line ?? "")
        case .failed:
            return secret(failureLine(family.error))
        default:
            return family.now.map { nowPlain($0) } ?? ""
        }
    }

    /// «Ход прервался: …», or the rate-limit text «Лимит Codex — сброс в 19:10».
    func failureLine(_ error: TurnError?) -> String {
        guard let error else { return t("card.failed") }
        if let limit = error.rateLimit {
            return limitLine(limit) ?? error.text
        }
        return t("alert.failed", ["reason": error.text])
    }

    /// «Лимит Codex — сброс в 19:10» (nil when the reset time is unknown).
    func limitLine(_ limit: RateLimit) -> String? {
        guard let date = limit.resetsAt?.date else { return nil }
        return t("card.limit", ["provider": limit.provider, "time": when(date)])
    }

    /// Roll-up parts «18/24», «1 ждёт ↑», «1 сбой», «2 в работе» (zero parts omitted). `hoisted`: requests of children.
    func rollupParts(_ rollup: Rollup, hoisted: Bool, withLive: Bool) -> [(text: String, color: Color)] {
        var parts: [(String, Color)] = [(t("rollup", ["done": rollup.done, "total": rollup.total]), ink.secondary)]
        if rollup.needs > 0 {
            parts.append((t(hoisted ? "row.waitsUp" : "rollup.needs", ["n": rollup.needs]), DeckColor.amber))
        }
        if rollup.failed > 0 { parts.append((t("rollup.failed", ["n": rollup.failed]), DeckColor.coral)) }
        if withLive && rollup.live > 0 { parts.append((t("rollup.live", ["n": rollup.live]), ink.secondary)) }
        return parts
    }

    /// «ещё 21: 18 готово, 1 в работе, 2 в очереди» — the §8 template with its zero parts omitted.
    func moreLine(n: Int, done: Int, live: Int, queued: Int, failed: Int) -> String {
        let full = t("rollup.more", ["n": n, "done": done, "live": live, "queued": queued, "failed": failed])
        guard let colon = full.range(of: ": ") else { return full }
        let head = full[..<colon.upperBound]
        let parts = full[colon.upperBound...].components(separatedBy: ", ")
        let values = [done, live, queued, failed]
        guard parts.count == values.count else { return full }
        let kept = zip(parts, values).filter { $0.1 > 0 }.map(\.0)
        return kept.isEmpty ? String(full[..<colon.lowerBound]) : String(head) + kept.joined(separator: ", ")
    }

    /// Result facts «за 41 мин · 24/24 (2 ✕) · PR #412».
    func facts(_ facts: ResultFacts, includeChildren: Bool) -> String {
        var parts: [String] = []
        if let ms = facts.durationMs { parts.append(t("toast.in", ["t": duration(ms: ms)])) }
        if includeChildren, let children = facts.children {
            var text = "\(children.done)/\(children.total)"
            if children.failed > 0 { text += " (\(children.failed) ✕)" }
            parts.append(text)
        }
        if let link = facts.link { parts.append(link.label) }
        return parts.joined(separator: " · ")
    }

    // MARK: Meters (§6.9)

    /// «неделя» / «5 ч» / «неделя · {model}»; unknown labels pass through.
    func window(_ meter: Meter) -> String {
        switch meter.windowKey {
        case .week?: return t("meter.window.week")
        case .fiveHours?: return t("meter.window.5h")
        default:
            let weekly = "Weekly · "
            if meter.window.hasPrefix(weekly) {
                return t("meter.window.week") + " · " + meter.window.dropFirst(weekly.count)
            }
            return meter.window
        }
    }

    /// `meter.line` split around the percentage so the bar can sit before it: (before, percent, after).
    func meterPieces(_ meter: Meter) -> (before: String, percent: String, after: String) {
        let sentinel = "\u{E001}"
        let when = meter.resetsAt?.date.map { self.when($0) } ?? ""
        let text = t("meter.line", ["provider": meter.providerName, "window": window(meter), "p": sentinel, "when": when])
        let pieces = text.components(separatedBy: sentinel)
        let percent = String(Int(meter.usedPercent.rounded()))
        guard pieces.count == 2 else { return (text, "", "") }
        var after = pieces[1]
        if when.isEmpty, let cut = after.range(of: " · ") { after = String(after[..<cut.lowerBound]) }
        return (pieces[0], percent, after)
    }
}
