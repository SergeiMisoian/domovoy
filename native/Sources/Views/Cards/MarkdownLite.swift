import SwiftUI

// A small Markdown subset for plans (§6.7; WP-6): headings, bullet and numbered lists (two levels), code fences,
// inline code, bold and italics; links are inert (their text only). At most 32 KB is parsed; no HTML, no images.

enum MarkdownLite {
    static let maxBytes = 32 * 1024

    enum Block: Hashable {
        case heading(level: Int, text: String)
        case paragraph(String)
        case bullet(text: String, depth: Int)
        case ordered(number: String, text: String, depth: Int)
        case code(String)
        case rule
    }

    static func parse(_ source: String) -> [Block] {
        var text = source
        if text.utf8.count > maxBytes {
            text = String(decoding: Array(text.utf8.prefix(maxBytes)), as: UTF8.self) + "\n…"
        }
        var blocks: [Block] = []
        var paragraph: [String] = []
        var fence: [String]?

        func flush() {
            if !paragraph.isEmpty {
                blocks.append(.paragraph(paragraph.joined(separator: " ")))
                paragraph = []
            }
        }

        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.replacingOccurrences(of: "\t", with: "    ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let open = fence {
                    blocks.append(.code(open.joined(separator: "\n")))
                    fence = nil
                } else {
                    flush()
                    fence = []
                }
                continue
            }
            if fence != nil {
                fence?.append(line)
                continue
            }
            if trimmed.isEmpty {
                flush()
                continue
            }
            let indent = line.prefix { $0 == " " }.count
            let depth = indent >= 2 ? 1 : 0
            if let heading = headingLevel(trimmed) {
                flush()
                blocks.append(.heading(level: heading.level, text: heading.text))
            } else if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                flush()
                blocks.append(.rule)
            } else if let item = bullet(trimmed) {
                flush()
                blocks.append(.bullet(text: item, depth: depth))
            } else if let item = ordered(trimmed) {
                flush()
                blocks.append(.ordered(number: item.number, text: item.text, depth: depth))
            } else {
                paragraph.append(trimmed)
            }
        }
        if let open = fence { blocks.append(.code(open.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    private static func headingLevel(_ line: String) -> (level: Int, text: String)? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return (hashes, String(line.dropFirst(hashes + 1)).trimmingCharacters(in: .whitespaces))
    }

    private static func bullet(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ ", "• "] where line.hasPrefix(marker) {
            var item = String(line.dropFirst(marker.count))
            if item.hasPrefix("[ ] ") || item.hasPrefix("[x] ") || item.hasPrefix("[X] ") { item = String(item.dropFirst(4)) }
            return item
        }
        return nil
    }

    private static func ordered(_ line: String) -> (number: String, text: String)? {
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 3 else { return nil }
        let rest = line.dropFirst(digits.count)
        guard let mark = rest.first, mark == "." || mark == ")", rest.dropFirst().first == " " else { return nil }
        return (String(digits), String(rest.dropFirst(2)))
    }

    /// Inline spans: `code`, **bold**, *italic* / _italic_, [text](url) → text.
    static func inline(_ source: String, base: Font, mono: Font, color: Color) -> AttributedString {
        var out = AttributedString()
        var plain = ""
        let chars = Array(source)
        var i = 0

        func emit(_ string: String, font: Font, colour: Color = color) {
            guard !string.isEmpty else { return }
            out += styled(string, colour, font)
        }
        func flushPlain() {
            emit(plain, font: base)
            plain = ""
        }
        func find(_ token: [Character], from start: Int) -> Int? {
            var j = start
            while j + token.count <= chars.count {
                if Array(chars[j..<(j + token.count)]) == token { return j }
                j += 1
            }
            return nil
        }

        while i < chars.count {
            let c = chars[i]
            if c == "`", let end = find(["`"], from: i + 1) {
                flushPlain()
                emit(String(chars[(i + 1)..<end]), font: mono, colour: Tokens.RGBA.white(0.88).color)
                i = end + 1
            } else if c == "*", i + 1 < chars.count, chars[i + 1] == "*", let end = find(["*", "*"], from: i + 2) {
                flushPlain()
                emit(String(chars[(i + 2)..<end]), font: base.weight(.semibold))
                i = end + 2
            } else if (c == "*" || c == "_"), i + 1 < chars.count, chars[i + 1] != " ", let end = find([c], from: i + 1),
                      end > i + 1 {
                flushPlain()
                emit(String(chars[(i + 1)..<end]), font: base.italic())
                i = end + 1
            } else if c == "[", let close = find(["]"], from: i + 1), close + 1 < chars.count, chars[close + 1] == "(",
                      let end = find([")"], from: close + 2) {
                // Links are inert: the text only.
                plain += String(chars[(i + 1)..<close])
                i = end + 1
            } else {
                plain.append(c)
                i += 1
            }
        }
        flushPlain()
        return out
    }
}

/// Renders the parsed blocks.
struct MarkdownView: View {
    let markdown: String

    @Environment(\.stageAccessibility) private var a11y
    private var ink: CompactInk { CompactInk(increaseContrast: a11y.increaseContrast) }

    private static let bodyFont = Tokens.Typography.resultLine.font
    private static let monoFont = Font.system(size: 11.5, weight: .medium, design: .monospaced)

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(Array(MarkdownLite.parse(markdown).enumerated()), id: \.offset) { _, block in
                view(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func view(_ block: MarkdownLite.Block) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(MarkdownLite.inline(text, base: level == 1 ? Tokens.Typography.cardPrompt.font : Tokens.Typography.rowTitle.font,
                                     mono: Self.monoFont,
                                     color: DeckColor.primary))
                .padding(.top, level == 1 ? 0 : 4)
                .fixedSize(horizontal: false, vertical: true)
        case .paragraph(let text):
            line(text)
        case .bullet(let text, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(verbatim: depth == 0 ? "•" : "◦").font(Self.bodyFont).foregroundStyle(ink.tertiary)
                line(text)
            }
            .padding(.leading, CGFloat(depth) * 16)
        case .ordered(let number, let text, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(verbatim: "\(number).")
                    .font(Tokens.Typography.age.font)
                    .foregroundStyle(ink.secondary)
                    .frame(minWidth: 16, alignment: .leading)
                line(text)
            }
            .padding(.leading, CGFloat(depth) * 16)
        case .code(let code):
            Text(verbatim: code)
                .font(Self.monoFont)
                .foregroundStyle(DeckColor.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: Tokens.Radius.codeBox, style: .continuous).fill(Tokens.RGBA.white(0.06).color))
        case .rule:
            DeckSeparator()
        }
    }

    private func line(_ text: String) -> some View {
        Text(MarkdownLite.inline(text, base: Self.bodyFont, mono: Self.monoFont, color: DeckColor.emphasis))
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
    }
}
