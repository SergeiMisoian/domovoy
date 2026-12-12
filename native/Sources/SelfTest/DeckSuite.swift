import AppKit
import SwiftUI

final class DeckSuite: SelfTestSuite {
    override class var name: String { "deck" }
    override class var order: Int { 410 }
    override class var summary: String { "P0-05/06/07/09/18/19/20/32 input, privacy, holds and races" }

    override class func run(_ t: SelfTest.Run, _ env: SelfTest.Env) async {
        t.begin("deck")
        guard let busy = SelfTest.load(Snapshot.self, env.fixturesDir, "snapshot-busy"),
              let question = busy.request("req_q_judge"), let danger = busy.request("req_force_push"),
              let plan = busy.requests.first(where: { $0.kind == .plan }),
              let family = busy.families.first(where: { $0.id == question.familyId }),
              let failure = busy.families.first(where: { $0.state == .failed }) else {
            t.check(false, "deck fixtures")
            return
        }
        let store = Store(snapshot: busy)
        let transport = DryRunTransport()
        let bus = IntentBus(store: store, transport: transport)
        let presenter = Presenter(store: store)
        let model = DeckModel.attach(presenter: presenter, store: store, bus: bus, strings: Strings(lang: .ru))
        checkRowLayout(t, request: question, model: model)
        if let approval = busy.request("req_cmd_tests"), let root = store.family(approval.familyId),
           let member = root.members.first(where: { $0.id == approval.threadId }) {
            let row = MemberRow(member: member, family: root, selected: false, model: model,
                                text: DeckText(strings: model.strings, store: store))
            t.equal(row.glyphSubject, .request(.approval), "a child permission keeps the hand glyph")
        } else {
            t.check(false, "hoisted permission fixture")
        }
        func key(_ command: KeyCommand) { _ = model.handle(command) }
        presenter.open(.panel(lane: .all, selection: family.id), source: .hotkey)
        key(.open)
        t.equal(presenter.mode, .card(.request(question.id)), "P0-09 open the hoisted request")
        key(.escape)
        t.equal(presenter.mode, .panel(lane: .all, selection: family.id), "back restores selection")
        model.select(plan.id)
        key(.help)
        key(.yes)
        key(.no)
        key(.option(1))
        key(.escape)
        await ClientTestKit.sleep(20)
        t.check(!model.cheatSheet && transport.sent.isEmpty && bus.held == nil, "help blocks hidden actions")
        model.openCard(.request(plan.id))
        key(.open)
        key(.no)
        let planKey = DeckModel.key(.request(plan.id))
        t.equal(model.draft(planKey).field, .revise, "P0-07 n opens a field")
        t.check(!model.draft(planKey).busy, "Return did not approve the plan")
        model.update(planKey) { $0.text = "уточнить" }
        model.revisePlan(plan)
        _ = await ClientTestKit.waitUntil(2) { !model.draft(planKey).busy }
        t.equal(transport.sent, [.revisePlan(requestId: plan.id, text: "уточнить")], "revise once")
        model.openCard(.request(danger.id))
        let dangerKey = DeckModel.key(.request(danger.id))
        key(.open)
        key(.yes)
        t.check(model.draft(dangerKey).holding, "P0-06 hold starts")
        t.check(model.keyUp(KeyRouter.Code.y), "early key-up handled")
        t.check(model.draft(dangerKey).holdHint, "early release gives a hint")
        key(.yes)
        model.cancelHold()
        key(.yes)
        key(.pageNext)
        await ClientTestKit.sleep(670)
        t.equal(transport.sent.count, 1, "Return, early release, focus loss and paging never approve")
        model.openCard(.request(danger.id))
        key(.yes)
        _ = model.handle(.yes, isRepeat: true)
        t.check(await ClientTestKit.waitUntil(3) { transport.sent.count == 2 }, "completed hold")
        t.equal(transport.sent.last, .decide(requestId: danger.id, decision: .allowOnce), "P0-06 held y approves once")

        model.openCard(.request(question.id))
        let qKey = DeckModel.key(.request(question.id))
        key(.next)
        key(.reply)
        model.update(qKey) { $0.text = "   " }
        model.commitOwnAnswer(question)
        t.check(model.draft(qKey).required, "whitespace cannot satisfy a required question")
        key(.next)
        key(.reply)
        model.update(qKey) { $0.text = "  другой ответ " }
        model.commitOwnAnswer(question)
        _ = await ClientTestKit.waitUntil(1) { bus.held != nil }
        t.equal(bus.held?.intent, .answer(requestId: question.id, answers: ["q1": AnswerValue(selected: [], freeText: "другой ответ")]),
                "focused option is not submitted with free text")
        key(.undo)
        _ = await ClientTestKit.waitUntil(2) { !model.draft(qKey).busy }
        t.check(!model.answered.contains(question.id) && transport.sent.count == 2, "P0-19 unsend leaves the card pending")

        var changed = busy
        changed.state.presenting = true
        store.replace(changed)
        key(.option(1))
        let text = DeckText(strings: model.strings, store: store)
        t.equal(text.requestDetail(question), "Скрыто", "P0-18 redacted prompt")
        t.equal(text.requestDetail(danger), "Скрыто", "P0-18 redacted command")
        t.check(!model.draft(qKey).busy && bus.held == nil, "hidden answer blocked")
        changed.state.presenting = false
        _ = model.request(question.id)
        changed.requests.removeAll { $0.id == question.id }
        store.replace(changed)
        key(.option(1))
        _ = await ClientTestKit.waitUntil(2) { !model.draft(qKey).busy }
        t.equal(model.draft(qKey).error, "Запрос уже решён в bb", "P0-32 resolved elsewhere")
        t.check(await ClientTestKit.waitUntil(3) { presenter.mode != .card(.request(question.id)) }, "resolved card closes")
        t.equal(transport.sent.count, 2, "P0-32 no second resolve")

        model.openCard(.failure(failure.id))
        transport.result = .failed(code: .sdkError, message: "test")
        key(.yes)
        let failureKey = DeckModel.key(.failure(failure.id))
        _ = await ClientTestKit.waitUntil(2) { !model.draft(failureKey).busy }
        t.check(model.draft(failureKey).error != nil && presenter.mode == .card(.failure(failure.id)), "failed retry keeps the card")
        presenter.open(.panel(lane: .working, selection: family.id), source: .hotkey)
        model.beginReply(family.id)
        model.reply(threadId: family.id, text: "черновик", steer: false)
        presenter.peel()
        _ = await ClientTestKit.waitUntil(1) { bus.held != nil }
        _ = bus.undoHeld()
        _ = await ClientTestKit.waitUntil(2) { !model.sendingReply }
        model.beginReply(family.id)
        t.equal(model.replyText, "черновик", "reply restored after leaving the panel")
        let before = transport.sent.count
        model.stop(threadId: family.id, family: true, running: 2)
        _ = await ClientTestKit.waitUntil(1) { store.flash?.key == "confirm.stopFamily" }
        t.equal(transport.sent.count, before, "P0-20 first stop arms")
        model.stop(threadId: family.id, family: true, running: 2)
        t.check(await ClientTestKit.waitUntil(2) { transport.sent.count == before + 1 }, "P0-20 second stop sends")
    }

    private static func checkRowLayout(_ t: SelfTest.Run, request: Request, model: DeckModel) {
        let width = Tokens.Geometry.panelWidthSmallScreenMin - 2 * DeckMetrics.rowOuter
        t.check(PanelList.chipsFit(request, width: width), "quick answers fit under the title on a 520 pt panel")

        guard request.question?.questions.count == 1 else {
            t.check(false, "single-question layout fixture")
            return
        }
        var long = request
        let wide = String(repeating: "Ш", count: 100)
        long.question?.questions[0].options = (1...3).map {
            QuestionOption(label: String(wide.prefix(Tokens.Size.chipMaxCharacters)), value: String($0))
        }
        t.check(!PanelList.chipsFit(long, width: width), "three wide labels require the full question")

        long.title.tag = String(wide.prefix(24))
        long.breadcrumb = [Crumb(threadId: request.familyId, title: Title(text: wide))]
        long.providerName = wide
        long.provider = wide
        let text = DeckText(strings: model.strings, store: model.store)
        let row = RequestRow(request: long, chips: false, selected: true, fresh: false, model: model, text: text)
        t.check(fits(row, width: width), "parent, tag and provider stay inside the request row")

        let state = Tokens.State.question
        let header = NeckHeader(symbol: state.symbol ?? "", color: state.color, word: text.t(state.key),
                                tag: long.title.tag, title: long.title.text, badge: wide) {
            CompactChord(text: "⌃⌥K")
        }
        t.check(fits(header, width: Tokens.Geometry.neckBodyWidth - 2 * Tokens.Space.neckInset),
                "long provider stays inside the alert header")
    }

    /// Transparent margins catch overflowing children even when the outer frame reports the expected size.
    private static func fits<Content: View>(_ view: Content, width: CGFloat) -> Bool {
        let margin = 32
        let renderer = ImageRenderer(content: view.frame(width: width).padding(.horizontal, CGFloat(margin)))
        renderer.scale = 1
        guard let image = renderer.cgImage else { return false }
        let pixels = NSBitmapImageRep(cgImage: image)
        for y in 0..<image.height {
            for x in 0..<margin {
                if pixels.colorAt(x: x, y: y)?.alphaComponent != 0 ||
                    pixels.colorAt(x: image.width - 1 - x, y: y)?.alphaComponent != 0 { return false }
            }
        }
        return true
    }
}
