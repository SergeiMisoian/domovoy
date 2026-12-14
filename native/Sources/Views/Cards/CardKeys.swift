import SwiftUI

// The card key grammar (§5.3; WP-6). ↩ never approves anything: on an approval it does nothing unless a field is
// open (the field handles its own ↩). Dangerous approvals start a 600 ms hold on y / ⇧Y; the key-up before that
// cancels with «Удерживайте y». Auto-repeat only moves (j / k / ← / →) — a held key never answers twice.

extension DeckModel {
    func handleCard(_ command: KeyCommand, target: CardTarget, isRepeat: Bool) -> Bool {
        if isRepeat && !command.allowsRepeat { return true }
        let key = Self.key(target)
        switch command {
        case .escape:
            // The conversation always shows its composer, even after restoring a cancelled reply.
            if case .conversation = target {
                leaveCard()
            } else if draft(key).field != nil {
                update(key) { $0.field = nil }
            } else {
                leaveCard()
            }
            return true
        case .undo:
            undo()
            return true
        case .help, .search, .laneNext, .lanePrev:
            return true
        default:
            break
        }
        switch target {
        case .request(let id):
            guard let request = request(id) else { return true }
            switch command {
            case .pagePrev, .collapse: page(-1, from: id)
            case .pageNext, .expand: page(1, from: id)
            case .openInBb: openInBb(request.threadId)
            case .stop: stop(threadId: request.threadId, family: false, running: 1)
            case .markRead: markRead([request.threadId])
            default:
                switch request.kind {
                case .question: questionKey(command, request)
                case .approval: approvalKey(command, request)
                case .plan: planKey(command, request)
                case .form, .unknown:
                    if command == .no { later(request) }
                }
            }
        case .conversation(_, let id):
            switch command {
            case .openInBb: openInBb(id)
            case .markRead: markRead([id])
            default: break
            }
        case .result(let id):
            guard let family = store.family(id) else { return true }
            switch command {
            case .reply: if !sendingReply { update(key) { $0.field = .reply } }
            case .openInBb, .open: openInBb(family.id)
            case .markRead: readAndLeave(family)
            case .archive: archiveAndLeave(family)
            case .no: leaveCard()
            case .stop: stop(threadId: family.id, family: (family.rollup?.total ?? 0) > 0, running: family.rollup?.live ?? 0)
            default: break
            }
        case .failure(let id):
            guard let family = store.family(id) else { return true }
            switch command {
            case .yes: retryAndLeave(family, afterReset: family.error?.rateLimit?.resetsAt != nil)
            case .openInBb: openInBb(family.id)
            case .markRead: readAndLeave(family)
            case .archive: archiveAndLeave(family)
            case .no: leaveCard()
            case .reply:
                guard !sendingReply else { return true }
                beginReply(family.id)
                if presenter.cardFromPanel { leaveCard() }
                else { presenter.open(.panel(lane: .all, selection: family.id), source: .hotkey) }
            default: break
            }
        }
        return true
    }

    private func questionKey(_ command: KeyCommand, _ request: Request) {
        let key = Self.key(.request(request.id))
        switch command {
        case .next: focusOption(request, step: 1)
        case .prev: focusOption(request, step: -1)
        case .option(let n): chooseOption(request, index: n - 1)
        case .open: submitStep(request)
        case .reply:
            guard let questions = request.question?.questions, !questions.isEmpty else { return }
            let question = questions[min(draft(key).question, questions.count - 1)]
            if question.allowFreeText {
                update(key) { $0.field = .ownAnswer; $0.text = $0.freeText[question.id] ?? "" }
            }
        case .no: later(request)
        default: break
        }
    }

    private func approvalKey(_ command: KeyCommand, _ request: Request) {
        guard let approval = request.approval else { return }
        let key = Self.key(.request(request.id))
        switch command {
        case .yes:
            guard approval.offered.contains(.allowOnce) else { return }
            if approval.isDangerous { holdStart(request, decision: .allowOnce) } else { decide(request, .allowOnce, fromCard: true) }
        case .yesSession:
            guard approval.offered.contains(.allowForSession) else { return }
            if approval.isDangerous {
                holdStart(request, decision: .allowForSession)
            } else {
                decide(request, .allowForSession, fromCard: true)
            }
        case .no:
            if approval.offered.contains(.deny) { decide(request, .deny, fromCard: true) }
        case .noReason:
            if approval.offered.contains(.deny) { update(key) { $0.field = .reason; $0.text = "" } }
        case .open:
            break // ⏎ never approves.
        default:
            break
        }
    }

    private func planKey(_ command: KeyCommand, _ request: Request) {
        let key = Self.key(.request(request.id))
        switch command {
        case .yes: decide(request, .allowOnce, fromCard: true)
        case .no, .noReason: update(key) { $0.field = .revise; $0.text = "" }
        default: break
        }
    }
}
