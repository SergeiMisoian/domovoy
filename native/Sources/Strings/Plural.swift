import Foundation

// CLDR plural rules and the ICU-lite message formatter (SPEC §8, §10.14). Owned by WP-4 (native-client+models).
// Pure and nonisolated: the selftest, views and the voice layer may call it from anywhere.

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

/// ICU-lite message formatting: `{name}`, `{n, plural, =0{…} one{…} few{…} many{…} other{…}}` with `#`,
/// `{x, select, a{…} other{…}}`, nested to any depth. Argument values may be Int, Double, String or anything
/// CustomStringConvertible. Non-integer numbers use the decimal comma in Russian («1,5»).
/// Malformed patterns never crash: an unterminated argument renders what was parsed so far.
enum MessageFormat {
    static func format(_ pattern: String, _ args: [String: Any], lang: Lang) -> String {
        guard pattern.contains("{") || pattern.contains("#") else { return pattern }
        var parser = Parser(chars: Array(pattern), args: args, lang: lang)
        return parser.parseMessage(until: nil, hash: nil)
    }

    /// Placeholder names a pattern uses (top level and inside every branch), e.g. ["n"] for a plural.
    static func argumentNames(_ pattern: String) -> Set<String> {
        var parser = Parser(chars: Array(pattern), args: [:], lang: .ru)
        _ = parser.parseMessage(until: nil, hash: nil)
        return parser.names
    }

    /// Balanced braces (a cheap well-formedness check for the selftest).
    static func isBalanced(_ pattern: String) -> Bool {
        var depth = 0
        for c in pattern {
            if c == "{" { depth += 1 }
            if c == "}" { depth -= 1; if depth < 0 { return false } }
        }
        return depth == 0
    }

    private struct Parser {
        let chars: [Character]
        let args: [String: Any]
        let lang: Lang
        var i = 0
        /// Every argument name met while parsing (all branches are parsed, whichever is chosen).
        var names: Set<String> = []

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
            names.insert(name)
            if i < chars.count, chars[i] == "}" {
                i += 1
                return describe(args[name])
            }
            i += 1 // ,
            let kind = readUntil([",", "}"]).trimmingCharacters(in: .whitespaces)
            if i < chars.count, chars[i] == "}" { i += 1; return describe(args[name]) }
            i += 1 // ,
            var branches: [String: String] = [:]
            let value = args[name]
            let number = Self.number(value)
            let hashText = kind == "plural" ? describe(value) : hash
            while i < chars.count {
                skipSpaces()
                if i < chars.count, chars[i] == "}" { i += 1; break }
                let selector = readUntil(["{", "}"]).trimmingCharacters(in: .whitespaces)
                guard i < chars.count, chars[i] == "{" else { continue }
                i += 1 // {
                let text = parseMessage(until: "}", hash: hashText)
                i += 1 // }
                branches[selector] = text
            }
            switch kind {
            case "plural":
                if let number {
                    if let exact = branches["=\(Self.plain(number))"] { return exact }
                    return branches[Plural.category(number, lang: lang).rawValue] ?? branches["other"] ?? ""
                }
                return branches["other"] ?? ""
            case "select":
                let key = number.map(Self.plain) ?? describe(value)
                return branches[key] ?? branches["other"] ?? ""
            default:
                return describe(value)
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

        /// 3 → "3", 2.5 → "2.5" (selector keys and exact matches; never localised).
        static func plain(_ n: Double) -> String {
            n.rounded() == n && abs(n) < 1e15 ? String(Int(n)) : String(n)
        }

        func describe(_ value: Any?) -> String {
            switch value {
            case nil: return ""
            case let v as String: return v
            case let v as Int: return String(v)
            case let v as Double: return Format.number(v, lang: lang)
            case let v as Float: return Format.number(Double(v), lang: lang)
            case let v as CGFloat: return Format.number(Double(v), lang: lang)
            case let v as CustomStringConvertible: return v.description
            default: return "\(value!)"
            }
        }
    }
}
