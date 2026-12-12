import Foundation

// Widget state is bounded to one letter per root. No message content, names or BB identifiers.
struct Signal: Hashable, Codable {
    let codes: String
    let quiet: Bool

    init?(_ message: Any) {
        guard let dict = message as? [String: Any], dict["hidden"] as? Bool != true,
              let states = dict["states"] as? [String], states.count <= 580,
              let quiet = dict["quiet"] as? Bool else { return nil }
        var result = ""
        for state in states {
            switch state {
            case "work": result.append("w")
            case "request": result.append("q")
            case "fail": result.append("f")
            case "done": result.append("d")
            default: return nil
            }
        }
        self.codes = result
        self.quiet = quiet
    }

    var alert: Bool { codes.contains("q") || codes.contains("f") }
    var summary: String {
        if codes.isEmpty { return "Пока всё спокойно" }
        return [("q", "Ждут ответа"), ("f", "Ошибки"), ("w", "В работе"), ("d", "Готово")]
            .compactMap { (code: String, title: String) -> String? in
                let n = codes.filter { String($0) == code }.count
                return n > 0 ? title + " " + String(n) : nil
            }.joined(separator: " · ")
    }
}

enum Delivery: Equatable {
    case live(Signal)
    case offline
    case hidden

    init(_ body: Any) {
        if let message = body as? [String: Any], message["hidden"] as? Bool == true {
            self = .hidden
        } else if let frame = Signal(body) {
            self = .live(frame)
        } else {
            self = .offline
        }
    }
}
