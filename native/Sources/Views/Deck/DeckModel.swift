import AppKit
import Observation
import SwiftUI

// The deck's view model (WP-6): UI state of the panel (D6) and the cards (D7) that must survive switching between
// them (expanded family, search, drafts of answers, the answered set), plus every action the deck can take. Actions
// leave only as contract `Intent`s through the IntentBus (§5.4, §10.7); lane and selection live in the Presenter's
// `.panel(lane:selection:)`. One model per Presenter (the stage has one; `--render` makes one per variant).

struct DeckConfirm: Hashable {
    enum Kind: Hashable {
        case archive(rootId: String)
    }

    var kind: Kind
    var until: Date
}

/// The text field a card has open.
enum CardField: Hashable {
    /// «Свой ответ…» of the current question.
    case ownAnswer
    /// Deny with a reason (approval).
    case reason
    /// Revise the plan.
    case revise
    /// Reply to the agent (result card).
    case reply
}

/// Card-local state, kept per card target so a half-answered form survives a trip to the panel.
struct CardDraft: Hashable {
    /// Multi-question step.
    var question = 0
    /// Focused option (j / k / ↑ / ↓).
    var focus: Int?
    /// Selected option values per question id, in pick order.
    var selected: [String: [String]] = [:]
    /// Free text per question id.
    var freeText: [String: String] = [:]
    var field: CardField?
    var text = ""
    /// Coral line under the buttons («Не получилось: …», «Запрос уже решён в bb»).
    var error: String?
    /// «Нужен ответ».
    var required = false
    /// «Удерживайте y» after an early release.
    var holdHint = false
    /// A keyboard hold of y / ⇧Y is in progress.
    var holding = false
    var holdDecision: Decision?
    /// The answer went out: the glyph morphs into a mint ✓ and the card squashes 4 pt.
    var confirmed = false
    /// An intent is in flight.
    var busy = false
}

@MainActor
@Observable
final class DeckModel {
    @ObservationIgnored private(set) var presenter: Presenter
    @ObservationIgnored private(set) var store: Store
    @ObservationIgnored private(set) var bus: IntentBus
    @ObservationIgnored private(set) var strings: Strings

    // MARK: Panel state
    /// The family whose members are shown (one at a time).
    var expanded: String?
    /// «ещё N…» was opened for `expanded`.
    var expandedAll = false
    /// «Спят · показать».
    var idleOpen = false
    var searchActive = false
    var query = ""
    var cheatSheet = false
    /// The thread an inline reply field is open under (panel rows).
    var replyThread: String?
    var replyText = ""
    var sendingReply = false
    private var unsentReplies: [String: String] = [:]
    var confirm: DeckConfirm?
    /// Lane and selection to restore when a card returns to the panel.
    var lastLane: Lane = .all
    var lastSelection: String?
    /// Rows that appeared while the panel was open (1.2 s fill highlight).
    var fresh: Set<String> = []

    // MARK: Card state
    var drafts: [String: CardDraft] = [:]
    /// Requests answered from here (hidden at once; restored if the unsend window is used).
    var answered: Set<String> = []
    /// The last copy of each request seen, so a card answered elsewhere can still say so.
    @ObservationIgnored var cache: [String: Request] = [:]
    @ObservationIgnored var lastMove = Date.distantPast
    /// Row width of the panel last laid out (chip fitting when the keyboard rebuilds the list).
    @ObservationIgnored var rowWidth: CGFloat = Tokens.Geometry.panelWidth - 2 * DeckMetrics.rowOuter
    @ObservationIgnored var seenRows: Set<String>?
    @ObservationIgnored private var holdToken = 0

    private init(presenter: Presenter, store: Store, bus: IntentBus, strings: Strings) {
        self.presenter = presenter
        self.store = store
        self.bus = bus
        self.strings = strings
    }

    private static var live: DeckModel?
    private let activator = BBActivator()
    @ObservationIgnored private var heldRequest: Request?

    static func attach(presenter: Presenter, store: Store, bus: IntentBus, strings: Strings) -> DeckModel {
        if let model = live, model.presenter === presenter { return model }
        let model = DeckModel(presenter: presenter, store: store, bus: bus, strings: strings)
        if !DeckEnv.isOffscreen {
            live = model
            presenter.pushKeyResponder("deck") { [weak model] in model?.handle($0) ?? false }
            presenter.onKeyRelease = { [weak model] in model?.keyUp($0) ?? false }
            presenter.onFocusLoss = { [weak model] in model?.cancelHold() }
        }
        return model
    }

    // MARK: Lookups

    var offline: Bool { !store.canAct }

    /// Pending requests not answered from here, in the plugin's order (oldest first).
    var pendingRequests: [Request] { store.requests.filter { !answered.contains($0.id) } }

    var lane: Lane {
        if case .panel(let lane, _) = presenter.mode { return lane }
        return lastLane
    }

    var selection: String? {
        if case .panel(_, let selection) = presenter.mode { return selection }
        return lastSelection
    }

    func request(_ id: String) -> Request? {
        if let request = store.request(id) {
            cache[id] = request
            return request
        }
        return cache[id]
    }

    func draft(_ key: String) -> CardDraft { drafts[key] ?? CardDraft() }

    func update(_ key: String, _ change: (inout CardDraft) -> Void) {
        var draft = drafts[key] ?? CardDraft()
        change(&draft)
        drafts[key] = draft
    }

    // MARK: Navigation

    func select(_ id: String?) {
        lastSelection = id
        presenter.select(id)
    }

    func setLane(_ lane: Lane) {
        lastLane = lane
        lastSelection = nil
        presenter.setLane(lane)
    }

    /// Opens a card from the panel or the deck (Esc returns to the panel when it was open).
    func openCard(_ target: CardTarget, field: CardField? = nil) {
        cancelHold()
        if case .panel(let lane, let selection) = presenter.mode {
            lastLane = lane
            lastSelection = selection
        }
        if let field {
            update(Self.key(target)) { $0.field = field }
        }
        presenter.open(.card(target), source: presenter.keyHints ? .hotkey : .click)
    }

    /// The card for a hoisted family request or a family's state (↩ on a family row).
    func cardTarget(for family: Family) -> CardTarget? {
        if let id = family.requestIds.first(where: { store.request($0) != nil && !answered.contains($0) }) {
            return .request(id)
        }
        switch family.state {
        case .failed: return .failure(family.id)
        case .done: return .result(family.id)
        default: return nil
        }
    }

    /// Back from a card: to the panel (restoring lane and selection) when it came from there, else collapse.
    func leaveCard() {
        cancelHold()
        presenter.peel()
    }

    /// After an answer (§4.8): the next request, else the panel (when opened from it), else collapse.
    func advance(from id: String?) {
        guard case .card(let target) = presenter.mode, target.requestId == id else { return }
        if let next = pendingRequests.first(where: { $0.id != id }) {
            openCard(.request(next.id))
        } else {
            leaveCard()
        }
    }

    /// ← / → in a card.
    func page(_ step: Int, from id: String) {
        let list = pendingRequests
        guard let index = list.firstIndex(where: { $0.id == id }), !list.isEmpty else { return }
        let next = (index + step + list.count) % list.count
        guard next != index else { return }
        openCard(.request(list[next].id))
    }

    static func key(_ target: CardTarget) -> String {
        switch target {
        case .request(let id): return "req:\(id)"
        case .conversation(_, let id): return "chat:\(id)"
        case .result(let id): return "res:\(id)"
        case .failure(let id): return "fail:\(id)"
        }
    }

    // MARK: Intents

    /// Sends one intent; offline it is not sent and the band says so (§4.15).
    func send(_ intent: Intent, hold: Duration? = nil, holdConfirmed: Bool = false, then: ((IntentResult) -> Void)? = nil) {
        guard !offline else {
            store.showFlash("err.offline", isError: true)
            then?(.failed(code: .offline, message: nil))
            return
        }
        Task { @MainActor [bus] in
            let result = await bus.send(intent, hold: hold, holdConfirmed: holdConfirmed)
            then?(result)
        }
    }

    /// Open in bb (§10.8): the plugin navigates bb, the helper brings it forward; the deck collapses unless pinned.
    func openInBb(_ threadId: String) {
        guard !offline else { store.showFlash("err.offline", isError: true); return }
        cancelHold()
        presenter.openInBb(threadId)
    }

    /// «Открыть bb» / «Показать все в bb» (no thread).
    func activateBb() {
        if !bus.isDryRun && !DeckEnv.isOffscreen { activator.activateBB() }
        if !presenter.pinned { presenter.collapse() }
    }

    var bbCLI: URL? {
        guard !bus.isDryRun else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let paths: [String?] = [ProcessInfo.processInfo.environment["BB_CLI"], home.appendingPathComponent(".local/bin/bb").path]
        guard let path = paths.compactMap({ $0 }).first(where: {
            $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0)
        }) else { return nil }
        return URL(fileURLWithPath: path)
    }

    func rebuildHelper() {
        guard !DeckEnv.isOffscreen, !offline, let bbCLI else { return }
        let task = Process()
        task.executableURL = bbCLI
        task.arguments = [Brand.pluginId, "rebuild"]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        task.terminationHandler = { [weak self] task in
            guard task.terminationStatus != 0 else { return }
            Task { @MainActor in self?.store.showFlash("err.offline", isError: true) }
        }
        do { try task.run() } catch { store.showFlash("err.generic", args: ["reason": error.localizedDescription], isError: true) }
    }

    func showLog() {
        guard !bus.isDryRun, !DeckEnv.isOffscreen, HelperMain.buildHash != "dev" else { return }
        let log = HelperMain.filesDirectory.appendingPathComponent("native/build-\(HelperMain.buildHash).log")
        NSWorkspace.shared.activateFileViewerSelecting([log])
    }

    func markRead(_ ids: [String], leaving: CardTarget? = nil) {
        guard !ids.isEmpty else { return }
        perform(.markRead(threadIds: ids), leaving: leaving)
    }

    /// ⇧E: a family with children asks once more («В архив вместе с N дочерними?»), 2 s to confirm.
    func archive(_ family: Family, leaving: CardTarget? = nil) {
        let children = family.rollup?.total ?? 0
        if children > 0 {
            if case .archive(family.id)? = confirm?.kind, let until = confirm?.until, until > Date() {
                confirm = nil
            } else {
                confirm = DeckConfirm(kind: .archive(rootId: family.id), until: Date().addingTimeInterval(Tokens.Timing.stopConfirm))
                store.showFlash("confirm.archive", args: ["n": String(children)])
                return
            }
        }
        perform(.archive(rootId: family.id), leaving: leaving)
    }

    /// ⌘. twice within 2 s (§5.5). A family stops its running members, deepest first (the plugin orders them).
    func stop(threadId: String, family: Bool, running: Int) {
        Task { _ = await bus.stop(threadId: threadId, family: family, running: running) }
    }

    /// ⌘Z: the held intent if any, else the last undo token within 8 s.
    func undo() {
        Task { _ = await bus.undo() }
    }

    func retry(_ family: Family, afterReset: Bool, leaving: CardTarget? = nil) {
        let at = afterReset ? family.error?.rateLimit?.resetsAt : nil
        perform(.retry(threadId: family.id, at: at), leaving: leaving)
    }

    private func perform(_ intent: Intent, leaving target: CardTarget?) {
        guard let target else { send(intent); return }
        let key = Self.key(target)
        guard !draft(key).busy else { return }
        update(key) { $0.busy = true; $0.error = nil }
        send(intent) { result in
            self.update(key) { $0.busy = false }
            switch result {
            case .ok:
                if self.presenter.mode == .card(target) { self.leaveCard() }
            case .failed(let code, let message):
                self.update(key) { $0.error = self.errorText(code, message) }
            }
        }
    }

    func beginReply(_ threadId: String) {
        guard !sendingReply, !store.presenting else { return }
        if replyThread != threadId {
            replyText = unsentReplies.removeValue(forKey: threadId) ?? ""
            replyThread = threadId
        }
    }

    /// Reply / queue / steer (§5.4): held 2 s with «Отправляется… ⌘Z».
    func reply(threadId: String, text: String, steer: Bool, card: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !sendingReply, !store.presenting else { return }
        sendingReply = true
        if let card { update(card) { $0.field = nil; $0.error = nil } }
        else { replyThread = nil }
        send(.reply(threadId: threadId, text: trimmed, steer: steer), hold: bus.replyHold) { result in
            self.sendingReply = false
            if case .ok(let success) = result, success.flash != .cancelled {
                if let card, self.draft(card).text == text { self.update(card) { $0.text = "" } }
                if card == nil && self.replyThread == nil { self.replyText = "" }
                return
            }
            if let card {
                self.update(card) { draft in
                    draft.field = .reply
                    if case .failed(let code, let message) = result { draft.error = self.errorText(code, message) }
                }
            } else {
                self.unsentReplies[threadId] = text
                if self.replyThread == nil, case .panel = self.presenter.mode { self.beginReply(threadId) }
            }
        }
    }

    // MARK: Request intents (cards and needs rows)

    func resolve(_ request: Request, _ intent: Intent, held: Bool, fromCard: Bool, holdConfirmed: Bool = false) {
        let key = Self.key(.request(request.id))
        guard !store.presenting, !draft(key).busy, !answered.contains(request.id) else { return }
        cancelHold()
        let field = draft(key).field
        update(key) { $0.field = nil; $0.error = nil; $0.required = false; $0.busy = true }
        send(intent, hold: held ? IntentBus.answerHold : nil, holdConfirmed: holdConfirmed) { result in
            self.update(key) { $0.busy = false }
            switch result {
            case .ok(let success) where success.flash == .cancelled:
                return
            case .ok:
                self.update(key) { $0.confirmed = true }
                self.answered.insert(request.id)
                if fromCard { self.after(Tokens.Motion.answerTotal) { self.advance(from: request.id) } }
            case .failed(let code, let message):
                let text = self.errorText(code, message)
                self.update(key) { $0.error = text; $0.field = field }
                if code == .alreadyResolved || code == .expired {
                    self.answered.insert(request.id)
                    if fromCard { self.after(Tokens.Motion.flash) { self.advance(from: request.id) } }
                }
            }
        }
    }

    /// Only decisions bb offered (§5.5); plans resolve with allow_once (approve) or deny (keep planning).
    func decide(_ request: Request, _ decision: Decision, fromCard: Bool, holdConfirmed: Bool = false) {
        if holdConfirmed {
            guard presenter.armed, presenter.mode == .card(.request(request.id)),
                  store.request(request.id) == nil || store.request(request.id)?.approval == request.approval else { return }
        }
        switch request.kind {
        case .approval:
            guard let approval = request.approval, approval.offered.contains(decision) else { return }
        case .plan:
            guard decision == .allowOnce || decision == .deny else { return }
        default:
            return
        }
        resolve(request, .decide(requestId: request.id, decision: decision), held: false, fromCard: fromCard, holdConfirmed: holdConfirmed)
    }

    func errorText(_ code: IntentErrorCode, _ message: String?) -> String {
        switch code {
        case .alreadyResolved: return strings.t("err.resolved")
        case .expired: return strings.t("err.expired")
        case .offline: return strings.t("err.offline")
        default: return strings.t("err.generic", ["reason": message ?? code.rawValue])
        }
    }

    // MARK: Danger hold (y held 600 ms)

    func holdStart(_ request: Request, decision: Decision) {
        let key = Self.key(.request(request.id))
        guard !draft(key).holding, !draft(key).busy, !offline, !store.presenting else { return }
        heldRequest = request
        holdToken += 1
        let token = holdToken
        update(key) { $0.holding = true; $0.holdHint = false; $0.holdDecision = decision }
        after(Tokens.Timing.dangerHold) {
            guard self.holdToken == token, self.draft(key).holding else { return }
            self.update(key) { $0.holding = false }
            self.heldRequest = nil
            self.decide(request, decision, fromCard: true, holdConfirmed: true)
        }
    }

    func cancelHold() {
        guard let request = heldRequest else { return }
        heldRequest = nil
        holdToken += 1
        update(Self.key(.request(request.id))) { $0.holding = false; $0.holdDecision = nil }
    }

    /// Released early: «Удерживайте y».
    func holdRelease(_ request: Request) {
        let key = Self.key(.request(request.id))
        guard draft(key).holding else { return }
        cancelHold()
        update(key) { $0.holdHint = true }
        let token = holdToken
        after(1.6) {
            guard self.holdToken == token else { return }
            self.update(key) { $0.holdHint = false }
        }
    }

    // MARK: Utilities

    func after(_ seconds: Double, _ body: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
            body()
        }
    }

    /// Housekeeping when the snapshot changes: forget answered ids the plugin no longer has, mark new rows fresh.
    func refresh(rows: [String]) {
        let live = Set(store.requests.map(\.id))
        if !answered.isSubset(of: live) { answered.formIntersection(live) }
        cache = cache.filter { live.contains($0.key) }
        let targets = Set(live.map { Self.key(.request($0)) } + store.families.flatMap {
            [Self.key(.result($0.id)), Self.key(.failure($0.id))]
        })
        if drafts.keys.contains(where: { !targets.contains($0) }) {
            drafts = drafts.filter { targets.contains($0.key) || $0.value.busy }
        }
        let ids = Set(rows)
        if let seen = seenRows {
            let added = ids.subtracting(seen)
            if !added.isEmpty && !presenter.reduceMotion {
                // New rows slide in with a fill highlight that fades white 7 % → 0 over 1.2 s (§4.4).
                fresh.formUnion(added)
                after(0.05) {
                    withAnimation(.easeOut(duration: Tokens.Motion.rowHighlight)) { self.fresh.subtract(added) }
                }
            }
        }
        seenRows = ids
    }
}

extension CardTarget {
    var requestId: String? {
        if case .request(let id) = self { return id }
        return nil
    }
}

extension DeckModel {
    /// Routes a key command to the open surface.
    func handle(_ command: KeyCommand, isRepeat: Bool = false) -> Bool {
        if isRepeat && !command.allowsRepeat { return true }
        if heldRequest != nil { cancelHold() }
        if cheatSheet, case .panel = presenter.mode, command != .help && command != .escape { return true }
        if store.presenting {
            switch command {
            case .yes, .yesSession, .no, .noReason, .option, .reply, .stop, .archive, .search: return true
            default: break
            }
        }
        switch presenter.mode {
        case .panel: return handlePanel(command, isRepeat: isRepeat)
        case .card(let target): return handleCard(command, target: target, isRepeat: isRepeat)
        default: return false
        }
    }

    /// keyUp: ends a y hold.
    func keyUp(_ code: UInt16) -> Bool {
        guard code == KeyRouter.Code.y, case .card(.request(let id)) = presenter.mode, let request = request(id) else { return false }
        if draft(Self.key(.request(id))).holding {
            holdRelease(request)
            return true
        }
        return false
    }
}
