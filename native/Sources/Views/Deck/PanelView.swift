import SwiftUI

// D6 Панель (SPEC §4.7) — owned by WP-6 (native-views-deck+cards). Entry point used by StageRoot:
// `PanelView(lane:selection:)`, laid out below the band (`\.stageGeometry.bandHeight`), width = the shoulders.
// Top to bottom: the band (drawn up into the shoulders beside the camera), the toolbar (lanes, search), the sticky
// «Ждут вас» rows, the scrolling sections (В работе, Готово, Спят), the footer (meters, key hints). The height
// follows the content (fixed row heights, `PanelList`), capped at min(640, visibleFrame.h − 80), and is reported
// through `StageContentHeightKey` (band excluded).

struct PanelView: View {
    let lane: Lane
    let selection: String?

    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(Strings.self) private var strings
    @Environment(IntentBus.self) private var bus
    @Environment(\.stageAccessibility) private var accessibility
    @Environment(\.stageGeometry) private var geometry

    var body: some View {
        let model = DeckModel.attach(presenter: presenter, store: store, bus: bus, strings: strings)
        let text = DeckText(strings: strings, store: store, increaseContrast: accessibility.increaseContrast)
        let layout = PanelLayout(geometry: geometry, model: model, text: text, lane: lane, hints: presenter.keyHints)
        PanelBody(model: model, text: text, layout: layout, lane: lane, selection: selection)
            .environment(\.deckKeyHints, presenter.keyHints)
            .environment(\.deckOffline, model.offline)
    }
}

/// Every height of the panel, computed from the data (no measuring).
@MainActor
struct PanelLayout {
    let width: CGFloat
    /// The notch band drawn above the content (0 in capsule mode).
    let band: CGFloat
    /// Capsule mode: the band becomes an inline row.
    let inlineBand: CGFloat
    let notchWidth: CGFloat
    let list: PanelList
    let banner: Bool
    let hints: Bool
    let footer: CGFloat
    /// Height of the scrolling region (or of the cheat sheet).
    let region: CGFloat
    let cheatSheet: Bool

    /// Content height below the band — what the shell sizes the shoulders with.
    var contentHeight: CGFloat {
        inlineBand + Tokens.Geometry.toolbarHeight + (banner ? DeckMetrics.banner : 0)
            + (cheatSheet ? 0 : list.stickyHeight) + region + footer
    }

    init(geometry: StageGeometry, model: DeckModel, text: DeckText, lane: Lane, hints: Bool) {
        width = geometry.panelWidth
        band = geometry.hasNotch ? geometry.bandHeight : 0
        inlineBand = geometry.hasNotch ? 0 : DeckMetrics.buttonLarge
        notchWidth = geometry.hasNotch ? geometry.notch.width : 0
        model.rowWidth = width - 2 * DeckMetrics.rowOuter
        list = PanelList.build(model: model, text: text, lane: lane, rowWidth: model.rowWidth)
        if case .stale = model.store.conn { banner = true } else { banner = false }
        self.hints = hints
        footer = FooterView.height(meters: !FooterView.meters(model.store).isEmpty, hints: hints || model.presenter.hotkeyReport?.ok == false)
        cheatSheet = model.cheatSheet
        let maxContent = max(0, geometry.panelMaxHeight - band)
        let fixed = inlineBand + Tokens.Geometry.toolbarHeight + (banner ? DeckMetrics.banner : 0) + footer
        if cheatSheet {
            let wanted = max(list.stickyHeight + list.scrollHeight, CheatSheet.height(text))
            region = min(max(0, maxContent - fixed), wanted)
        } else {
            region = min(max(0, maxContent - fixed - list.stickyHeight), list.scrollHeight)
        }
    }
}

private struct PanelBody: View {
    @Environment(\.viewportReporter) private var viewport
    @State private var visible = Set<String>()
    let model: DeckModel
    let text: DeckText
    let layout: PanelLayout
    let lane: Lane
    let selection: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BandView(model: model, text: text, width: layout.width, notchWidth: layout.notchWidth,
                     height: layout.band > 0 ? layout.band : layout.inlineBand)
            ToolbarView(model: model, text: text, lane: lane)
            if layout.banner { StaleBanner(store: model.store, text: text) }
            if layout.cheatSheet {
                CheatSheet(text: text)
                    .frame(height: layout.region, alignment: .top)
                    .clipped()
            } else {
                RowStack(rows: layout.list.sticky, model: model, text: text, selection: selection)
                    .padding(.horizontal, DeckMetrics.rowOuter)
                ScrollRegion(rows: layout.list.scroll, height: layout.region, model: model, text: text, selection: selection)
            }
            if layout.footer > DeckMetrics.listTail {
                FooterView(model: model, text: text, hints: layout.hints)
            } else {
                Color.clear.frame(height: layout.footer)
            }
        }
        .frame(width: layout.width, alignment: .topLeading)
        .padding(.top, -layout.band)
        .preference(key: StageContentHeightKey.self, value: layout.contentHeight)
        .onAppear {
            if model.store.presenting { model.closeSearch(); model.replyThread = nil }
            model.lastLane = lane
            model.refresh(rows: layout.list.all.map(\.id))
        }
        .onPreferenceChange(VisibleDeckRows.self) { visible = $0 }
        .onChange(of: model.store.presenting) {
            if model.store.presenting { model.closeSearch(); model.replyThread = nil }
        }
        .onChange(of: model.store.snap.rev) {
            if selection == nil, let id = model.lastSelection, layout.list.row(selecting: id) != nil { model.select(id) }
            model.refresh(rows: layout.list.all.map(\.id))
        }
        .task(id: viewportKey) {
            viewport?.report(Viewport(surface: .panel, familyIds: visibleFamilies, expanded: model.expanded,
                                         cardRequestId: nil, resultFamilyId: nil))
        }
    }

    private var visibleFamilies: [String] {
        var list = layout.list
        list.scroll = list.scroll.filter { visible.contains($0.id) }
        var ids = list.familyIds
        if let expanded = model.expanded, !ids.contains(expanded) { ids.append(expanded) }
        return ids
    }

    private var viewportKey: String { visibleFamilies.joined(separator: ",") + "|" + (model.expanded ?? "") }
}

/// Rows with their gaps (2 pt between rows; none inside headers, expansions and reply fields).
private struct VisibleDeckRows: PreferenceKey {
    static let defaultValue = Set<String>()
    static func reduce(value: inout Set<String>, nextValue: () -> Set<String>) { value.formUnion(nextValue()) }
}

struct RowStack: View {
    let rows: [DeckRow]
    let model: DeckModel
    let text: DeckText
    let selection: String?
    var viewportHeight: CGFloat? = nil

    @ViewBuilder var body: some View {
        if viewportHeight != nil {
            LazyVStack(alignment: .leading, spacing: 0) { items }
        } else {
            VStack(alignment: .leading, spacing: 0) { items }
        }
    }

    private var items: some View {
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
            DeckRowView(row: row, model: model, text: text, selection: selection)
                .padding(.bottom, PanelList.gap(after: row, before: index + 1 < rows.count ? rows[index + 1] : nil))
                .background {
                    if let viewportHeight {
                        GeometryReader { geo in
                            let frame = geo.frame(in: .named("deckScroll"))
                            Color.clear.preference(key: VisibleDeckRows.self,
                                                   value: frame.minY < viewportHeight && frame.maxY > 0 ? [row.id] : [])
                        }
                    }
                }
                .id(row.id)
        }
    }
}

/// The scrolling sections. Live: a ScrollView that keeps the selection in view; offscreen: the same rows clipped.
private struct ScrollRegion: View {
    let rows: [DeckRow]
    let height: CGFloat
    let model: DeckModel
    let text: DeckText
    let selection: String?

    var body: some View {
        if DeckEnv.isOffscreen {
            RowStack(rows: rows, model: model, text: text, selection: selection)
                .padding(.horizontal, DeckMetrics.rowOuter)
                .frame(height: height, alignment: .top)
                .clipped()
        } else {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    RowStack(rows: rows, model: model, text: text, selection: selection, viewportHeight: height)
                        .padding(.horizontal, DeckMetrics.rowOuter)
                }
                .coordinateSpace(name: "deckScroll")
                .scrollIndicators(.never)
                .frame(height: height)
                .onChange(of: selection, initial: true) {
                    guard let selection, let row = rows.first(where: { $0.selectId == selection }) else { return }
                    withAnimation(model.presenter.fastKeyRepeat || model.presenter.reduceMotion ? nil : Tokens.Motion.selection.animation) { proxy.scrollTo(row.id) }
                }
            }
        }
    }
}

/// One row of the list.
struct DeckRowView: View {
    let row: DeckRow
    let model: DeckModel
    let text: DeckText
    let selection: String?

    var body: some View {
        let fresh = model.fresh.contains(row.id)
        switch row {
        case .header(let section, let count, let first):
            SectionHeader(section: section, count: count, first: first,
                          selected: section == .done && selection == DeckRow.doneHeader, model: model, text: text)
        case .request(let request, let chips):
            RequestRow(request: request, chips: chips, selected: selection == request.id, fresh: fresh, model: model, text: text)
        case .failed(let family):
            FailedRow(family: family, selected: selection == family.id, fresh: fresh, model: model, text: text)
        case .family(let family), .idle(let family):
            FamilyRow(family: family, selected: selection == family.id, fresh: fresh, expanded: model.expanded == family.id,
                      model: model, text: text)
        case .member(let member, let family, _):
            MemberRow(member: member, family: family, selected: selection == member.id, model: model, text: text)
        case .more(let family, let line, let all):
            MoreLine(family: family, line: line, all: all, model: model)
        case .reply(let threadId, let steer):
            InlineReply(threadId: threadId, steer: steer, model: model, text: text)
        case .idleLine:
            IdleLine(model: model, text: text)
        case .empty(let key):
            EmptyRow(key: key, text: text)
        case .calm:
            CalmRow(text: text)
        case .showAll:
            ShowAllRow(model: model, text: text)
        }
    }
}

/// «Нет связи с bb — данные от 17:40» (§4.15).
private struct StaleBanner: View {
    let store: Store
    let text: DeckText

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: Tokens.State.offline.symbol ?? "wifi.exclamationmark")
                .font(.system(size: 11))
            Text(verbatim: text.t("conn.stale", ["time": store.dataAt.map { text.time($0) } ?? "—"]))
                .font(.system(size: 11.5))
                .lineLimit(1)
        }
        .foregroundStyle(text.ink.tertiary)
        .padding(.horizontal, Tokens.Space.panelInset)
        .frame(maxWidth: .infinity, minHeight: DeckMetrics.banner, maxHeight: DeckMetrics.banner, alignment: .leading)
    }
}

// MARK: - Panel key grammar (§5.3)

extension DeckModel {
    func currentList() -> PanelList {
        PanelList.build(model: self, text: DeckText(strings: strings, store: store), lane: lane, rowWidth: rowWidth)
    }

    func handlePanel(_ command: KeyCommand, isRepeat: Bool) -> Bool {
        if isRepeat && !command.allowsRepeat { return true }
        let list = currentList()
        let row = selection.flatMap { list.row(selecting: $0) }
        switch command {
        case .next: moveSelection(1, list: list)
        case .prev: moveSelection(-1, list: list)
        case .expand:
            switch row {
            case .family(let family)?, .failed(let family)?, .idle(let family)?:
                if !family.members.isEmpty || (family.more?.n ?? 0) > 0 {
                    expanded = family.id
                    expandedAll = false
                }
            default: break
            }
        case .collapse:
            switch row {
            case .member(_, let family, _)?:
                expanded = nil
                select(family.id)
            case .family(let family)?, .failed(let family)?, .idle(let family)?:
                if expanded == family.id { expanded = nil }
            default: break
            }
        case .laneNext, .lanePrev:
            let lanes = ToolbarView.visibleLanes(store)
            if let index = lanes.firstIndex(of: lane), !lanes.isEmpty {
                let step = command == .laneNext ? 1 : -1
                setLane(lanes[(index + step + lanes.count) % lanes.count])
            }
        case .pagePrev, .pageNext:
            return false
        case .open:
            guard let row else { moveSelection(1, list: list); return true }
            activate(row)
        case .yes: rowYes(row, session: false)
        case .yesSession: rowYes(row, session: true)
        case .no: rowNo(row, reason: false)
        case .noReason: rowNo(row, reason: true)
        case .option(let n):
            guard (1...9).contains(n), case .request(let request, true)? = row, let question = request.question?.questions.first,
                  request.question?.questions.count == 1, !question.multiSelect, n <= question.options.count else { return true }
            answerOption(request, index: n - 1, fromCard: false)
        case .reply: rowReply(row)
        case .openInBb:
            if let thread = row.flatMap(Self.thread(of:)) { openInBb(thread) }
        case .markRead: rowMarkRead(row)
        case .archive:
            switch row {
            case .family(let family)?, .failed(let family)?, .idle(let family)?: archive(family)
            case .header(.done, _, _)?: rowMarkRead(row)
            default: break
            }
        case .undo: undo()
        case .stop: rowStop(row)
        case .search: searchActive = true
        case .help: cheatSheet.toggle()
        case .escape: escapePanel()
        }
        return true
    }

    /// j / k: no animation when the key repeats faster than 8 Hz (§4.16).
    func moveSelection(_ step: Int, list: PanelList? = nil) {
        let ids = (list ?? currentList()).selectable
        guard !ids.isEmpty else { return }
        let next: String
        if let current = selection, let index = ids.firstIndex(of: current) {
            next = ids[max(0, min(ids.count - 1, index + step))]
        } else {
            next = step >= 0 ? ids[0] : ids[ids.count - 1]
        }
        let now = Date()
        let fast = now.timeIntervalSince(lastMove) < 1 / Tokens.Motion.selectionMaxRepeatHz
        lastMove = now
        if fast || presenter.reduceMotion {
            select(next)
        } else {
            withAnimation(Tokens.Motion.selection.animation) { select(next) }
        }
    }

    /// ↩ on a row: the card (answer, or read the result); a running family expands.
    func activate(_ row: DeckRow) {
        switch row {
        case .request(let request, _): openCard(.request(request.id))
        case .failed(let family): openCard(.failure(family.id))
        case .family(let family), .idle(let family): activate(family)
        case .member(let member, _, _): activate(member)
        case .header(.done, _, _): markRead(store.families(in: .done).flatMap { [$0.id] + $0.members.map(\.id) })
        default: break
        }
    }

    /// Search ↩: the selected row, else the first one.
    func openSelectedOrFirst() {
        let list = currentList()
        if let id = selection ?? list.selectable.first, let row = list.row(selecting: id) {
            searchActive = false
            activate(row)
        }
    }

    func closeSearch() {
        searchActive = false
        query = ""
    }

    func escapePanel() {
        if replyThread != nil {
            replyThread = nil
        } else if cheatSheet {
            cheatSheet = false
        } else if searchActive || !query.isEmpty {
            closeSearch()
        } else {
            presenter.peel()
        }
    }

    static func thread(of row: DeckRow) -> String? {
        switch row {
        case .request(let request, _): return request.threadId
        case .failed(let family), .family(let family), .idle(let family): return family.id
        case .member(let member, _, _): return member.id
        default: return nil
        }
    }

    private func rowYes(_ row: DeckRow?, session: Bool) {
        switch row {
        case .request(let request, _)?:
            switch request.kind {
            case .approval:
                guard let approval = request.approval else { return }
                if approval.isDangerous {
                    openCard(.request(request.id))
                } else {
                    decide(request, session ? .allowForSession : .allowOnce, fromCard: false)
                }
            case .plan:
                if !session { decide(request, .allowOnce, fromCard: false) }
            case .question:
                openCard(.request(request.id))
            default:
                break
            }
        case .failed(let family)?:
            if !session { retry(family, afterReset: family.error?.rateLimit?.resetsAt != nil) }
        default:
            break
        }
    }

    private func rowNo(_ row: DeckRow?, reason: Bool) {
        guard case .request(let request, _)? = row else { return }
        switch request.kind {
        case .approval:
            guard request.approval?.offered.contains(.deny) == true else { return }
            if reason {
                openCard(.request(request.id), field: .reason)
            } else {
                decide(request, .deny, fromCard: false)
            }
        case .plan:
            openCard(.request(request.id), field: .revise)
        case .question:
            if !reason { moveSelection(1) }
        default:
            break
        }
    }

    private func rowReply(_ row: DeckRow?) {
        guard let row, !sendingReply else { return }
        if case .request(let request, _) = row, request.kind == .question,
           request.question?.questions.first?.allowFreeText == true {
            openCard(.request(request.id), field: .ownAnswer)
            return
        }
        guard let thread = Self.thread(of: row) else { return }
        beginReply(thread)
    }

    private func rowMarkRead(_ row: DeckRow?) {
        switch row {
        case .family(let family)?, .failed(let family)?, .idle(let family)?:
            markRead([family.id] + family.members.map(\.id))
        case .member(let member, _, _)?:
            markRead([member.id])
        case .request(let request, _)?:
            markRead([request.threadId])
        case .header(.done, _, _)?:
            markRead(store.families(in: .done).flatMap { [$0.id] + $0.members.map(\.id) })
        default:
            break
        }
    }

    private func rowStop(_ row: DeckRow?) {
        switch row {
        case .request(let request, _)?:
            stop(threadId: request.threadId, family: false, running: 1)
        case .family(let family)?, .failed(let family)?, .idle(let family)?:
            let children = (family.rollup?.total ?? 0) > 0
            stop(threadId: family.id, family: children, running: (family.rollup?.live ?? 0) + (family.state.isLive ? 1 : 0))
        case .member(let member, _, _)?:
            stop(threadId: member.id, family: false, running: 1)
        default:
            break
        }
    }
}
