import Foundation

/// Minimal RU/EN strings with correct Russian plurals. Placeholder copy: the design team owns the final wording.
struct Loc: Sendable {
    var lang: Language

    func t(_ ru: String, _ en: String) -> String { lang == .en ? en : ru }

    /// Russian plural category: one (1, 21, 101…), few (2–4, 22–24…), many (0, 5–20, 25…).
    static func russianPlural(_ n: Int, one: String, few: String, many: String) -> String {
        let n10 = abs(n) % 10, n100 = abs(n) % 100
        if n10 == 1 && n100 != 11 { return one }
        if (2...4).contains(n10) && !(12...14).contains(n100) { return few }
        return many
    }

    /// "3 треда" / "3 threads".
    func count(_ n: Int, ru: (String, String, String), en: (String, String)) -> String {
        lang == .en ? "\(n) \(n == 1 ? en.0 : en.1)" : "\(n) \(Loc.russianPlural(n, one: ru.0, few: ru.1, many: ru.2))"
    }

    func stateTitle(_ state: RowState) -> String {
        switch state {
        case .needs: return t("Ждёт тебя", "Needs you")
        case .error: return t("Сбой", "Failed")
        case .done: return t("Готово", "Done")
        case .running: return t("Работает", "Working")
        case .queued: return t("В очереди", "Queued")
        case .idle, .unknown: return t("Спит", "Idle")
        }
    }

    /// Header summary like "2 ждут" / "2 waiting".
    func stateSummary(_ state: RowState, _ n: Int) -> String {
        switch state {
        case .needs: return lang == .en ? "\(n) waiting" : "\(n) \(Loc.russianPlural(n, one: "ждёт", few: "ждут", many: "ждут"))"
        case .error: return lang == .en ? "\(n) failed" : "\(n) \(Loc.russianPlural(n, one: "сбой", few: "сбоя", many: "сбоев"))"
        case .done: return lang == .en ? "\(n) done" : "\(n) готово"
        case .running: return lang == .en ? "\(n) working" : "\(n) \(Loc.russianPlural(n, one: "работает", few: "работают", many: "работают"))"
        case .queued: return lang == .en ? "\(n) queued" : "\(n) в очереди"
        case .idle, .unknown: return t("Всё спокойно", "All quiet")
        }
    }

    func activityVerb(_ kind: ActivityKind) -> String {
        switch kind {
        case .thinking: return t("Думает", "Thinking")
        case .writing: return t("Пишет ответ", "Writing")
        case .editing: return t("Правит", "Editing")
        case .command: return t("Запускает", "Running")
        case .reading: return t("Читает", "Reading")
        case .searching: return t("Ищет", "Searching")
        case .web: return t("Смотрит в сети", "Browsing")
        case .tool: return t("Вызывает", "Using")
        case .delegating: return t("Делегирует", "Delegating")
        case .planning: return t("Планирует", "Planning")
        case .waiting: return t("Ждёт", "Waiting")
        case .other: return t("Работает", "Working")
        }
    }

    func interactionKind(_ kind: InteractionKind) -> String {
        switch kind {
        case .command: return t("Команда", "Command")
        case .fileChange: return t("Правка файлов", "File change")
        case .permission: return t("Доступ", "Permission")
        case .plan: return t("План", "Plan review")
        case .tool: return t("Инструмент", "Tool")
        case .question: return t("Вопрос", "Question")
        case .other: return t("Запрос", "Request")
        }
    }

    func decision(_ d: Decision, kind: InteractionKind) -> String {
        switch (d, kind) {
        case (.allowOnce, .plan): return t("Утвердить план", "Approve plan")
        case (.deny, .plan): return t("Продолжить план", "Keep planning")
        case (.allowOnce, _): return t("Разрешить", "Allow")
        case (.allowForSession, _): return t("На сессию", "For session")
        case (.deny, _): return t("Отклонить", "Deny")
        case (.unknown, _): return "?"
        }
    }

    /// "сейчас", "5 мин", "2 ч", "3 д".
    func age(since epochMs: EpochMs, now: Date) -> String {
        guard epochMs > 0 else { return "" }
        let s = max(0, now.timeIntervalSince(Date(epochMs: epochMs)))
        if s < 45 { return t("сейчас", "now") }
        if s < 3600 { return lang == .en ? "\(Int(s / 60))m" : "\(Int(s / 60)) мин" }
        if s < 86_400 { return lang == .en ? "\(Int(s / 3600))h" : "\(Int(s / 3600)) ч" }
        return lang == .en ? "\(Int(s / 86_400))d" : "\(Int(s / 86_400)) д"
    }

    /// Elapsed clock "4:07" / "1:02:03" for running rows.
    static func elapsed(since epochMs: EpochMs, now: Date) -> String {
        let s = Int(max(0, now.timeIntervalSince(Date(epochMs: epochMs))))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Children roll-up line: "8/12 готово · 1 ждёт · 2 сбоя".
    func rollup(_ r: ChildRollup) -> String {
        guard r.total > 0 else { return "" }
        var parts = [lang == .en ? "\(r.done)/\(r.total) done" : "\(r.done)/\(r.total) готово"]
        if r.needs > 0 { parts.append(stateSummary(.needs, r.needs)) }
        if r.error > 0 { parts.append(stateSummary(.error, r.error)) }
        if r.running > 0 { parts.append(stateSummary(.running, r.running)) }
        return parts.joined(separator: " · ")
    }

    // Flash texts
    var allowed: String { t("Разрешено", "Allowed") }
    var denied: String { t("Отклонено", "Denied") }
    var sent: String { t("Отправлено", "Sent") }
    var opening: String { t("Открываю bb…", "Opening bb…") }
    var stopped: String { t("Остановлено", "Stopped") }
    var markedRead: String { t("Прочитано", "Marked read") }
    var archived: String { t("В архиве", "Archived") }
    var retrying: String { t("Повторяю", "Retrying") }
    var offline: String { t("Нет связи с bb", "bb offline") }
    var reconnecting: String { t("Переподключение…", "Reconnecting…") }
    var allClear: String { t("Всё спокойно", "All clear") }
    var open: String { t("Открыть", "Open") }
    var retry: String { t("Повторить", "Retry") }
    var back: String { t("Назад", "Back") }
    var submit: String { t("Отправить", "Submit") }
    var otherAnswer: String { t("Свой ответ…", "Other answer…") }
    var feedbackPlaceholder: String { t("Что поменять в плане…", "What to change in the plan…") }
}
