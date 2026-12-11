import Foundation
import Observation

// Copy lookup (SPEC §8, §10.14). Owned by WP-4 (native-client+models).
// `strings.t("band.needs", ["n": 2])` → «2 ждут вас». Russian is the default; the language follows the snapshot's
// `state.lang` live (the app delegate assigns `strings.lang`). Patterns live in StringTable.swift (every key of §8,
// RU and EN); the ICU-lite formatter and CLDR plurals are in Plural.swift; numbers, times, quotes, meters, roll-ups,
// redaction and the ears' VoiceOver label in Format.swift; «Сейчас» lines in NowText.swift.
// A missing key renders as the key itself, so it is visible in screenshots and caught by the selftest.

/// The copy the views read from the environment (`@Environment(Strings.self)`).
@MainActor
@Observable
final class Strings {
    var lang: Lang

    init(lang: Lang = .ru) {
        self.lang = lang
    }

    /// The localised text for `key`; a missing key returns the key itself (visible in screenshots, caught by tests).
    func t(_ key: String, _ args: [String: Any] = [:]) -> String {
        Self.text(key, args, lang: lang)
    }

    nonisolated static func text(_ key: String, _ args: [String: Any] = [:], lang: Lang) -> String {
        guard let pattern = pattern(key, lang: lang) else { return key }
        return MessageFormat.format(pattern, args, lang: lang)
    }

    /// The raw pattern (EN falls back to RU for a key only Russian has; nil when neither has it).
    nonisolated static func pattern(_ key: String, lang: Lang) -> String? {
        let table = lang == .en ? StringTable.en : StringTable.ru
        return table[key] ?? StringTable.ru[key]
    }

    nonisolated static func has(_ key: String, lang: Lang) -> Bool {
        (lang == .en ? StringTable.en : StringTable.ru)[key] != nil
    }

    // MARK: Conveniences for views (all delegate to the pure `Format` / `NowText` functions)

    /// «3 мин», «1 ч 12 мин», «2 дн».
    func duration(_ seconds: TimeInterval) -> String { Format.duration(seconds, lang: lang) }
    /// «сейчас» under a minute, else a duration.
    func age(since date: Date?, now: Date = Date()) -> String { Format.age(since: date, now: now, lang: lang) }
    /// «ждёт 3 мин» (needs rows, card header).
    func waiting(since date: Date?, now: Date = Date()) -> String { Format.waiting(since: date, now: now, lang: lang) }
    /// «14 мин назад» (done rows).
    func ago(_ date: Date?, now: Date = Date()) -> String { Format.ago(date, now: now, lang: lang) }
    /// Running rows: «4:07», then «1 ч 12».
    func elapsed(since date: Date?, now: Date = Date()) -> String { Format.elapsed(since: date, now: now, lang: lang) }
    /// «17:40».
    func clock(_ date: Date) -> String { Format.clock(date) }
    /// «19:10» today, else «17 дек.».
    func when(_ date: Date, now: Date = Date()) -> String { Format.when(date, now: now, lang: lang) }
    /// «62 %» (NBSP) / "62%".
    func percent(_ value: Double) -> String { Format.percent(value, lang: lang) }
    /// «Счёт Kalinka» / "Счёт Kalinka".
    func quoted(_ text: String) -> String { Format.quoted(text, lang: lang) }
    /// The «Сейчас» / wait phrase of a row (redacted while presenting).
    func now(_ line: NowLine?, presenting: Bool = false) -> NowText {
        NowText.render(line, lang: lang, presenting: presenting)
    }
    /// A row or card title, redacted to «Тред · {tag}» while presenting (SPEC §4.14).
    func title(_ title: Title, project: ProjectRef? = nil, presenting: Bool) -> String {
        Format.title(title, project: project, presenting: presenting, lang: lang)
    }
    /// Questions, commands, Итог, «Сейчас», breadcrumbs: «Скрыто» while presenting.
    func body(_ text: String, presenting: Bool) -> String { Format.body(text, presenting: presenting, lang: lang) }
}
