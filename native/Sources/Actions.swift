import Foundation

/// Typed intents shared by mouse, keyboard and (later) voice front-ends. Every server-side action goes through here:
/// it sends the `Command`, shows feedback in the store, and handles follow-ups (activating bb after `open`).
@MainActor
final class NotchActions {
    let store: AppStore
    let sender: CommandSending
    let activator: BBActivating

    /// Called after an action that should fold the panel (e.g. bb was brought to the front).
    var onCollapse: (() -> Void)?

    init(store: AppStore, sender: CommandSending, activator: BBActivating) {
        self.store = store
        self.sender = sender
        self.activator = activator
    }

    private var loc: Loc { Loc(lang: store.settings.language) }

    @discardableResult
    private func run(_ command: Command, success: String?) async -> CommandResult {
        let result = await sender.send(command)
        if result.ok {
            if let success { store.showFlash(success) }
        } else {
            Log.warn("command \(command.typeName) failed: \(result.error ?? "?")")
            store.showFlash(result.error ?? "error", isError: true, duration: 4)
        }
        return result
    }

    // MARK: Thread actions

    /// Navigate bb to the thread, then bring bb to the front. "delivered=0" means no bb window is connected:
    /// activate / launch bb, wait for it, and send `open` again.
    func open(_ threadId: String) async {
        let result = await run(.open(threadId: threadId), success: nil)
        guard result.ok else { return }
        activator.activateBB()
        onCollapse?()
        guard result.delivered == 0 else { return }
        store.showFlash(loc.opening)
        if let real = activator as? BBActivator {
            _ = await real.waitUntilRunning(timeout: 15)
        }
        for _ in 0..<5 {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            let retry = await sender.send(.open(threadId: threadId))
            if !retry.ok || (retry.delivered ?? 1) > 0 { break }
        }
    }

    func stop(_ threadId: String) async { await run(.stop(threadId: threadId), success: loc.stopped) }
    func markRead(_ threadId: String) async { await run(.markRead(threadId: threadId), success: loc.markedRead) }
    func archive(_ threadId: String) async { await run(.archive(threadId: threadId), success: loc.archived) }
    func retry(_ threadId: String) async { await run(.retry(threadId: threadId), success: loc.retrying) }

    func reply(_ threadId: String, text: String, mode: ReplyMode = .auto) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await run(.reply(threadId: threadId, text: trimmed, mode: mode), success: loc.sent)
    }

    // MARK: Requests

    func approve(_ interaction: NotchInteraction, _ decision: Decision) async {
        guard decision != .unknown, interaction.knownDecisions.contains(decision) else { return }
        let text = decision == .deny ? loc.denied : loc.allowed
        let result = await run(.approve(threadId: interaction.threadId, interactionId: interaction.id,
                                        decision: decision), success: text)
        if result.ok { store.resolveInteractionLocally(interaction.id) }
    }

    func answer(_ interaction: NotchInteraction, answers: [String: QuestionAnswer]) async {
        let result = await run(.answer(threadId: interaction.threadId, interactionId: interaction.id,
                                       answers: answers), success: loc.sent)
        if result.ok { store.resolveInteractionLocally(interaction.id) }
    }

    /// Single-question, single-select shortcut (option chips in the alert strip / card).
    func answer(_ interaction: NotchInteraction, question: Question, option: QuestionOption) async {
        await answer(interaction, answers: [question.id: QuestionAnswer(selected: [option.value], freeText: nil)])
    }

    /// Deny / keep planning with feedback text: resolves the request, then sends the text to the thread.
    func denyWithMessage(_ interaction: NotchInteraction, message: String) async {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let result = await run(.denyWithMessage(threadId: interaction.threadId, interactionId: interaction.id,
                                                message: trimmed), success: loc.sent)
        if result.ok { store.resolveInteractionLocally(interaction.id) }
    }

    // MARK: Settings

    func setSettings(_ patch: ClientSettingsPatch) async {
        store.applySettingsPatchLocally(patch)
        await run(.setSettings(patch), success: nil)
    }
}
