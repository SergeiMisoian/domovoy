import Foundation

// «Сейчас» one-liners and wait phrases (SPEC §6.4, §6.5): the plugin sends a structured `NowLine`, the helper
// localises it here. Owned by WP-4 (native-client+models). Pure; every word comes from the StringTable.
//   tool lines: «Asana: переносит «Счёт Kalinka»», «Slack: читает #ops-alerts», unknown stem «Fireflies: transcribe»
//   silence:    «Молчит 9 мин · последнее: Запускает тесты»
// `mono` names the part views set in SF Mono (a command, a file, a host); `outbound` asks for the amber ↗ glyph after
// the line (display only, SPEC §6.3). While presenting the whole line is «Скрыто».

struct NowText: Hashable, Sendable {
    /// The localised line; empty when there is nothing to say.
    var text: String
    /// The substring of `text` to set in SF Mono (command, file, host), if any.
    var mono: String?
    /// External send: views add the amber `arrow.up.right` after the line.
    var outbound: Bool

    static let empty = NowText(text: "", mono: nil, outbound: false)

    var isEmpty: Bool { text.isEmpty }

    /// Renders a «Сейчас» / wait line. nil or an unknown verb → empty.
    static func render(_ line: NowLine?, lang: Lang, presenting: Bool = false) -> NowText {
        guard let line else { return .empty }
        let rendered = core(line, lang: lang)
        guard presenting, !rendered.isEmpty else { return rendered }
        return NowText(text: Strings.text("row.hidden", lang: lang), mono: nil, outbound: false)
    }

    private static func core(_ line: NowLine, lang: Lang) -> NowText {
        func t(_ key: String, _ args: [String: Any] = [:]) -> String { Strings.text(key, args, lang: lang) }
        let arg = line.arg.map(Format.oneLine) ?? ""
        let outbound = line.isOutbound
        switch line.verb {
        case .test: return NowText(text: t("now.test"), mono: nil, outbound: outbound)
        case .build: return NowText(text: t("now.build"), mono: nil, outbound: outbound)
        case .push: return NowText(text: t("now.push"), mono: nil, outbound: true)
        case .git: return NowText(text: t("now.git"), mono: nil, outbound: outbound)
        case .run:
            let cmd = Format.truncate(arg, 40)
            return NowText(text: t("now.run", ["cmd": cmd]), mono: cmd.isEmpty ? nil : cmd, outbound: outbound)
        case .edit:
            return NowText(text: t("now.edit", ["file": arg, "more": line.more ?? 0]), mono: arg.isEmpty ? nil : arg,
                           outbound: outbound)
        case .read: return NowText(text: t("now.read", ["file": arg]), mono: arg.isEmpty ? nil : arg, outbound: outbound)
        case .search: return NowText(text: t("now.search", ["q": arg]), mono: nil, outbound: outbound)
        case .web: return NowText(text: t("now.web"), mono: nil, outbound: outbound)
        case .fetch: return NowText(text: t("now.fetch", ["host": arg]), mono: arg.isEmpty ? nil : arg, outbound: outbound)
        case .tool: return tool(line, arg: arg, lang: lang)
        case .delegate: return NowText(text: t("now.delegate", ["d": arg]), mono: nil, outbound: outbound)
        case .bg: return NowText(text: t("now.bg", ["d": arg]), mono: nil, outbound: outbound)
        case .plan:
            guard let step = line.step, step.n > 0 else { return NowText(text: t("card.plan"), mono: nil, outbound: false) }
            return NowText(text: t("now.plan", ["i": step.i, "n": step.n]), mono: nil, outbound: false)
        case .think: return NowText(text: t("now.think"), mono: nil, outbound: false)
        case .write: return NowText(text: t("now.write"), mono: nil, outbound: false)
        case .compact: return NowText(text: t("now.compact"), mono: nil, outbound: false)
        case .image: return NowText(text: t("now.image"), mono: nil, outbound: false)
        case .imageGen: return NowText(text: t("now.imageGen"), mono: nil, outbound: false)
        case .waitChildren: return NowText(text: t("wait.children", ["n": line.n ?? 0]), mono: nil, outbound: false)
        case .workflow: return NowText(text: t("wait.workflow", ["name": arg]), mono: nil, outbound: false)
        case .limit: return NowText(text: t("wait.limit"), mono: nil, outbound: false)
        case .host: return NowText(text: t("wait.host", ["name": arg]), mono: nil, outbound: false)
        case .provisioning: return NowText(text: t("wait.provisioning"), mono: nil, outbound: false)
        case .starting: return NowText(text: t("wait.starting"), mono: nil, outbound: false)
        case .stopping: return NowText(text: t("wait.stopping"), mono: nil, outbound: false)
        case .silent:
            let last = line.last.map { core($0, lang: lang) } ?? .empty
            let text = t("wait.silent", ["n": line.minutes ?? 0, "last": last.text])
            if last.isEmpty, let cut = text.range(of: " · ", options: .backwards) {
                return NowText(text: String(text[..<cut.lowerBound]), mono: nil, outbound: false)
            }
            return NowText(text: text, mono: last.mono, outbound: last.outbound)
        case .unknown: return .empty
        }
    }

    /// «{Сервис}: {глагол} {объект}»; an unknown stem gives «{Сервис}: {tool}».
    private static func tool(_ line: NowLine, arg: String, lang: Lang) -> NowText {
        let service = line.service?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        let tool = line.tool?.trimmingCharacters(in: .whitespaces).nilIfEmpty
        let outbound = line.isOutbound || line.toolVerb == .send || line.toolVerb == .comment
        if let verb = line.toolVerb, verb != .unknown {
            let verbText = Strings.text("verb.\(verb.rawValue)", lang: lang)
            let object = Format.object(Format.truncate(arg, 38), lang: lang)
            guard let service else {
                // No server id: «Ищет «x»» (the verb leads, capitalised).
                let lead = verbText.prefix(1).uppercased() + verbText.dropFirst()
                return NowText(text: object.isEmpty ? lead : "\(lead) \(object)", mono: nil, outbound: outbound)
            }
            let text = Strings.text("now.tool", ["service": service, "verb": verbText, "object": object], lang: lang)
            return NowText(text: text.trimmingCharacters(in: .whitespaces), mono: nil, outbound: outbound)
        }
        guard let service else { return NowText(text: tool ?? "", mono: tool, outbound: outbound) }
        guard let tool else { return NowText(text: service, mono: nil, outbound: outbound) }
        let text = Strings.text("now.tool.unknown", ["service": service, "tool": tool], lang: lang)
        return NowText(text: text, mono: tool, outbound: outbound)
    }

}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
