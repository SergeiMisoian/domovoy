import Foundation
import Observation

// SEAM: owned by WP-4 (native-client+models) — implement here.
// Copy lookup (SPEC §8, §10.14): `strings.t("band.needs", ["n": 2])` → «2 ждут вас». Russian is the default; the
// language follows the snapshot's `state.lang` live. ICU-lite supports `{name}`, `{n, plural, one{…} few{…} many{…}
// other{…}}` with `#`, and `{x, select, 0{} other{…}}`, nested. Plurals follow CLDR (Russian: one / few / many /
// other). WP-0 ships a working formatter and the full §8 table (StringTable.swift);
// TODO(WP-4): Format.swift (durations «1 ч 12», ages «ждёт 3 мин», NBSP before units, decimal comma, «ёлочки» for
// quoted objects), «Сейчас» localisation from NowLine, presenting redaction helpers.

/// CLDR plural categories (SPEC §8).
enum PluralCategory: String, Sendable {
    case zero, one, two, few, many, other
}

enum Plural {
    /// Russian: one n%10=1 ∧ n%100≠11; few n%10∈2…4 ∧ n%100∉12…14; many n%10=0 ∨ n%10∈5…9 ∨ n%100∈11…14;
    /// other: fractions. English: one for exactly 1, else other.
    static func category(_ n: Double, lang: Lang) -> PluralCategory {
        let isInteger = n.rounded() == n && abs(n) < 1e15
        switch lang {
        case .en:
            return isInteger && abs(n) == 1 ? .one : .other
        case .ru:
            guard isInteger else { return .other }
            let i = Int(abs(n))
            let mod10 = i % 10, mod100 = i % 100
            if mod10 == 1 && mod100 != 11 { return .one }
            if (2...4).contains(mod10) && !(12...14).contains(mod100) { return .few }
            return .many
        }
    }
}

/// ICU-lite message formatting. Pure; argument values may be Int, Double, String or anything CustomStringConvertible.
enum MessageFormat {
    static func format(_ pattern: String, _ args: [String: Any], lang: Lang) -> String {
        var parser = Parser(chars: Array(pattern), args: args, lang: lang)
        return parser.parseMessage(until: nil, hash: nil)
    }

    private struct Parser {
        let chars: [Character]
        let args: [String: Any]
        let lang: Lang
        var i = 0

        init(chars: [Character], args: [String: Any], lang: Lang) {
            self.chars = chars; self.args = args; self.lang = lang
        }

        /// Text up to `until` (a closing brace of a branch) or the end. `hash` replaces `#` inside plural branches.
        mutating func parseMessage(until: Character?, hash: String?) -> String {
            var out = ""
            while i < chars.count {
                let c = chars[i]
                if let until, c == until { return out }
                if c == "{" {
                    out += parseArgument(hash: hash)
                } else if c == "#", let hash {
                    out += hash
                    i += 1
                } else {
                    out.append(c)
                    i += 1
                }
            }
            return out
        }

        mutating func parseArgument(hash: String?) -> String {
            i += 1 // {
            let name = readUntil([",", "}"]).trimmingCharacters(in: .whitespaces)
            if i < chars.count, chars[i] == "}" {
                i += 1
                return Self.describe(args[name])
            }
            i += 1 // ,
            let kind = readUntil([",", "}"]).trimmingCharacters(in: .whitespaces)
            if i < chars.count, chars[i] == "}" { i += 1; return Self.describe(args[name]) }
            i += 1 // ,
            var branches: [String: String] = [:]
            let value = args[name]
            let number = Self.number(value)
            let hashText = kind == "plural" ? Self.describe(value) : hash
            while i < chars.count {
                skipSpaces()
                if i < chars.count, chars[i] == "}" { i += 1; break }
                let selector = readUntil(["{"]).trimmingCharacters(in: .whitespaces)
                i += 1 // {
                let text = parseMessage(until: "}", hash: hashText)
                i += 1 // }
                branches[selector] = text
            }
            switch kind {
            case "plural":
                if let number {
                    if let exact = branches["=\(Self.describe(value))"] { return exact }
                    return branches[Plural.category(number, lang: lang).rawValue] ?? branches["other"] ?? ""
                }
                return branches["other"] ?? ""
            case "select":
                return branches[Self.describe(value)] ?? branches["other"] ?? ""
            default:
                return Self.describe(value)
            }
        }

        mutating func readUntil(_ stops: Set<Character>) -> String {
            var out = ""
            while i < chars.count, !stops.contains(chars[i]) {
                out.append(chars[i])
                i += 1
            }
            return out
        }

        mutating func skipSpaces() {
            while i < chars.count, chars[i].isWhitespace { i += 1 }
        }

        static func number(_ value: Any?) -> Double? {
            switch value {
            case let v as Int: return Double(v)
            case let v as Double: return v
            case let v as Float: return Double(v)
            case let v as CGFloat: return Double(v)
            case let v as String: return Double(v)
            default: return nil
            }
        }

        static func describe(_ value: Any?) -> String {
            switch value {
            case nil: return ""
            case let v as String: return v
            case let v as Int: return String(v)
            case let v as Double: return v.rounded() == v && abs(v) < 1e15 ? String(Int(v)) : String(v)
            case let v as CustomStringConvertible: return v.description
            default: return "\(value!)"
            }
        }
    }
}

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
        let table = lang == .en ? StringTable.en : StringTable.ru
        guard let pattern = table[key] ?? StringTable.ru[key] else { return key }
        return MessageFormat.format(pattern, args, lang: lang)
    }

    nonisolated static func has(_ key: String, lang: Lang) -> Bool {
        (lang == .en ? StringTable.en : StringTable.ru)[key] != nil
    }
}
