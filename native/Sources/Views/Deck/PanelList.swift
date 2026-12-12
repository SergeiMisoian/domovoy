import AppKit
import SwiftUI

// The panel's list as data (WP-6): sections, rows and their fixed heights (§4.7, §6.3). Heights are fixed per row
// kind, so the panel's height follows its content without measuring (the stage shape is sized from it, and offscreen
// renders come out right in one pass), and j / k walk the same rows the user sees.

enum DeckSection: String, Hashable {
    case needs, working, done
}

enum DeckRow: Identifiable {
    case header(DeckSection, count: Int, first: Bool)
    /// A request in «Ждут вас»; `chips` = a chip line with ≤ 3 short options (72 pt).
    case request(Request, chips: Bool)
    /// A failed family in «Ждут вас».
    case failed(Family)
    case family(Family)
    /// An expanded child (40 pt), indented by depth.
    case member(Member, family: Family, last: Bool)
    /// «ещё 21: 18 готово, …» — opens the rest (`all` = everything shown: the line opens bb instead).
    case more(Family, text: String, all: Bool)
    /// Inline reply field under a row.
    case reply(threadId: String, steer: Bool)
    case idleLine
    case idle(Family)
    case empty(key: String)
    /// Nothing anywhere: the dozing mark and «Всё спокойно».
    case calm
    /// More than 60 families: «Показать все в bb».
    case showAll

    var id: String {
        switch self {
        case .header(let section, _, _): return "h:\(section.rawValue)"
        case .request(let request, _): return "r:\(request.id)"
        case .failed(let family): return "x:\(family.id)"
        case .family(let family): return "f:\(family.id)"
        case .member(let member, let family, _): return "m:\(family.id):\(member.id)"
        case .more(let family, _, _): return "more:\(family.id)"
        case .reply(let threadId, _): return "reply:\(threadId)"
        case .idleLine: return "idle-line"
        case .idle(let family): return "i:\(family.id)"
        case .empty(let key): return "empty:\(key)"
        case .calm: return "calm"
        case .showAll: return "show-all"
        }
    }

    var height: CGFloat {
        switch self {
        case .header(_, _, let first): return DeckMetrics.sectionHeader + (first ? 0 : DeckMetrics.sectionLead)
        case .request(_, let chips): return DeckMetrics.requestHeight(chips: chips)
        case .failed, .family, .idle, .empty, .calm: return Tokens.Size.rowHeight
        case .member: return Tokens.Size.memberRowHeight
        case .more: return DeckMetrics.moreLine
        case .reply: return DeckMetrics.inlineReply
        case .idleLine, .showAll: return DeckMetrics.idleLine
        }
    }

    /// The id j / k selects (nil = not selectable).
    var selectId: String? {
        switch self {
        case .request(let request, _): return request.id
        case .failed(let family), .family(let family), .idle(let family): return family.id
        case .member(let member, _, _): return member.id
        case .header(.done, _, _): return Self.doneHeader
        default: return nil
        }
    }

    /// The «Готово» header is selectable so `e` can mark the whole section read.
    static let doneHeader = "§done"

    var isAttached: Bool {
        switch self {
        case .member, .more, .reply: return true
        default: return false
        }
    }
}

struct PanelList {
    /// The needs header and up to 3 needs rows: they never scroll away (§4.7).
    var sticky: [DeckRow] = []
    var scroll: [DeckRow] = []

    var stickyHeight: CGFloat { Self.height(sticky) }
    var scrollHeight: CGFloat { Self.height(scroll) }
    var all: [DeckRow] { sticky + scroll }
    var selectable: [String] { all.compactMap(\.selectId) }

    /// Family ids of the rows, in list order (viewport report).
    var familyIds: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for row in all {
            let id: String?
            switch row {
            case .request(let request, _): id = request.familyId
            case .failed(let family), .family(let family), .idle(let family), .member(_, let family, _): id = family.id
            default: id = nil
            }
            if let id, seen.insert(id).inserted { out.append(id) }
        }
        return out
    }

    /// Space after `row` when `next` follows it: 2 pt between rows, none inside a header / expansion / reply.
    static func gap(after row: DeckRow, before next: DeckRow?) -> CGFloat {
        guard let next else { return 0 }
        if case .header = row { return 0 }
        if case .header = next { return 0 }
        if next.isAttached { return 0 }
        if case .member = row, case .more = next { return 0 }
        return Tokens.Space.rowGap
    }

    static func height(_ rows: [DeckRow]) -> CGFloat {
        var total: CGFloat = 0
        for (index, row) in rows.enumerated() {
            total += row.height + gap(after: row, before: index + 1 < rows.count ? rows[index + 1] : nil)
        }
        return total
    }

    /// The row with this selection id.
    func row(selecting id: String) -> DeckRow? { all.first { $0.selectId == id } }

    // MARK: Building

    @MainActor
    static func build(model: DeckModel, text: DeckText, lane: Lane, rowWidth: CGFloat) -> PanelList {
        let store = model.store
        let query = model.searchActive && !text.presenting ? model.query.trimmingCharacters(in: .whitespaces).lowercased() : ""
        var requests = model.pendingRequests
        var failed = store.families.filter { $0.lane == .needs && $0.state == .failed }
        var working = store.families.filter { $0.lane == .working }
        var done = store.families.filter { $0.lane == .done }
        let idle = store.families.filter { $0.lane == .idle }
        if !query.isEmpty {
            requests = requests.filter { matches(query, request: $0, text: text) }
            failed = failed.filter { matches(query, family: $0, text: text) }
            working = working.filter { matches(query, family: $0, text: text) }
            done = done.filter { matches(query, family: $0, text: text) }
        }

        var rows: [DeckRow] = []
        var first = true
        func header(_ section: DeckSection, _ count: Int) {
            rows.append(.header(section, count: count, first: first))
            first = false
        }
        func reply(_ threadId: String, steer: Bool) {
            if !text.presenting, model.replyThread == threadId, !rows.contains(where: { $0.id == "reply:\(threadId)" }) { rows.append(.reply(threadId: threadId, steer: steer)) }
        }
        func family(_ family: Family, failedRow: Bool) {
            rows.append(failedRow ? .failed(family) : .family(family))
            reply(family.id, steer: family.state.isLive || family.state == .needs)
            guard model.expanded == family.id else { return }
            appendMembers(of: family, into: &rows, model: model, text: text)
        }

        let showNeeds = lane == .all || lane == .needs
        let showWorking = lane == .all || lane == .working
        let showDone = lane == .all || lane == .done

        if showNeeds, !(requests.isEmpty && failed.isEmpty) {
            header(.needs, requests.count + failed.count)
            for request in requests {
                rows.append(.request(request, chips: !text.presenting && chipsFit(request, width: rowWidth)))
                reply(request.threadId, steer: true)
            }
            for item in failed { family(item, failedRow: true) }
        }
        if showWorking, !working.isEmpty {
            header(.working, working.count)
            for item in working { family(item, failedRow: false) }
        }
        if showDone, !done.isEmpty {
            header(.done, done.count)
            for item in done { family(item, failedRow: false) }
        }
        if store.families.filter({ $0.lane != .idle }).count >= Tokens.Size.maxPanelFamilies, query.isEmpty {
            rows.append(.showAll)
        }

        let nothing = rows.isEmpty
        if nothing {
            if !query.isEmpty {
                rows.append(.empty(key: "search.empty"))
            } else {
                switch lane {
                case .all: rows.append(.calm)
                case .needs: rows.append(.empty(key: "empty.needs"))
                case .working: rows.append(.empty(key: "empty.working"))
                case .done: rows.append(.empty(key: "empty.done"))
                }
            }
        }
        if lane == .all, query.isEmpty, store.snap.counts.idle > 0 || !idle.isEmpty || store.snap.hygiene.live > 0 {
            rows.append(.idleLine)
            if model.idleOpen {
                for item in idle.prefix(10) {
                    rows.append(.idle(item))
                    reply(item.id, steer: false)
                }
            }
        }

        // Sticky: the needs header and up to 3 needs rows (with a reply field attached to them).
        var list = PanelList()
        if case .header(.needs, _, _)? = rows.first {
            var taken = 1
            var selectable = 0
            while taken < rows.count {
                let row = rows[taken]
                switch row {
                case .request, .failed:
                    guard selectable < Tokens.Size.stickyNeedsRows else { break }
                    selectable += 1
                    taken += 1
                    continue
                case .reply:
                    taken += 1
                    continue
                default:
                    break
                }
                break
            }
            list.sticky = Array(rows.prefix(taken))
            list.scroll = Array(rows.dropFirst(taken))
        } else {
            list.scroll = rows
        }
        return list
    }

    /// Expanded members (§6.6): not-done first (needs, failed, stalled / live, queued), at most 3, then «ещё N…».
    @MainActor
    private static func appendMembers(of family: Family, into rows: inout [DeckRow], model: DeckModel, text: DeckText) {
        let sorted = family.members.enumerated().sorted { a, b in
            (a.element.state.urgency, a.offset) < (b.element.state.urgency, b.offset)
        }.map(\.element)
        let shown = model.expandedAll ? sorted : Array(sorted.prefix(Tokens.Size.expandedMembers))
        let hidden = sorted.dropFirst(shown.count)
        var done = family.more?.done ?? 0, live = family.more?.live ?? 0
        var queued = family.more?.queued ?? 0, failed = family.more?.failed ?? 0
        for member in hidden {
            switch member.state {
            case .done: done += 1
            case .failed: failed += 1
            case .queued, .idle, .unknown: queued += 1
            case .running, .stalled, .needs: live += 1
            }
        }
        let rest = hidden.count + (family.more?.n ?? 0)
        for (index, member) in shown.enumerated() {
            rows.append(.member(member, family: family, last: index == shown.count - 1 && rest == 0))
            if !text.presenting, model.replyThread == member.id, !rows.contains(where: { $0.id == "reply:\(member.id)" }) { rows.append(.reply(threadId: member.id, steer: member.state.isLive)) }
        }
        if rest > 0 {
            let line = text.moreLine(n: rest, done: done, live: live, queued: queued, failed: failed)
            rows.append(.more(family, text: line, all: hidden.isEmpty))
        }
    }

    /// Chips fit when: one single-choice question, ≤ 3 options of ≤ 24 characters, on one line (§4.4, §6.3).
    static func chipsFit(_ request: Request, width: CGFloat) -> Bool {
        guard request.kind == .question, let questions = request.question?.questions, questions.count == 1,
              let question = questions.first, !question.multiSelect,
              (1...Tokens.Size.chipMaxOptions).contains(question.options.count),
              question.options.allSatisfy({ $0.label.count <= Tokens.Size.chipMaxCharacters }) else { return false }
        let available = width - 2 * DeckMetrics.rowInner - DeckMetrics.glyphColumn - DeckMetrics.glyphGap
        let chips = question.options.reduce(CGFloat(0)) { $0 + chipWidth($1.label) }
        return chips + CGFloat(question.options.count - 1) * DeckMetrics.chipGap <= available
    }

    /// Measure the label itself: equal-length Cyrillic or Latin strings need different widths.
    static func chipWidth(_ label: String) -> CGFloat {
        let font = NSFont.systemFont(ofSize: Tokens.Typography.lanePill.size, weight: .medium)
        let width = (label as NSString).size(withAttributes: [.font: font]).width
        return 2 * DeckMetrics.chipPadding + DeckMetrics.chipDigit + DeckMetrics.chipGap + ceil(width) + 1
    }

    // MARK: Search (§6.11 P0: local, by title, tag, project and «Сейчас»)

    @MainActor
    static func matches(_ query: String, request: Request, text: DeckText) -> Bool {
        var hay = [request.title.text, request.title.tag ?? "", request.project.name]
        hay += request.breadcrumb.map(\.title.text)
        if let q = request.question?.questions.first { hay.append(q.prompt) }
        if let command = request.approval?.command { hay.append(command.text) }
        return hay.contains { $0.lowercased().contains(query) }
    }

    @MainActor
    static func matches(_ query: String, family: Family, text: DeckText) -> Bool {
        let hay = [family.title.text, family.title.tag ?? "", family.project.name, text.status(family)]
        return hay.contains { $0.lowercased().contains(query) }
    }
}
