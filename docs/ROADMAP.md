# Voice and screen actions

[Home](../README.md) · [What works today](HAND.md)

**Design proposal.** Today you can drag a region into a task, dictate a prompt with a separate dictation tool and review the result. Domovoy itself does not currently listen for a wake phrase, capture the screen when called or send messages through Slack.

The goal is to make “reply to this” work even if you switch windows before the agent finishes. The word “this” should keep referring to the message you pointed at.

## A first conversation

1. You point at a teammate’s message and call Domovoy.
2. The notch shows a listening indicator. A short outline identifies the proposed target.
3. You say “Draft a reply saying the beta is live.” The card shows the relevant excerpt and the proposed destination.
4. You say “Shorter” or “In English.” The draft changes without losing the recipient.
5. You review the final text and confirm the exact destination before anything is sent. If the conversation has changed or the recipient is ambiguous, Domovoy asks again.

## Proposed milestones

| Stage | Example | What has to work |
| --- | --- | --- |
| Voice and Mac controls | “Turn it down a little. A little more. Undo that.” | Start with push-to-talk. Support short replies, cancellation, volume restoration and coexistence with BB Voice. Test opt-in, on-device wake detection against ordinary speech and calls. |
| Screen context | “Compare this with the previous one.” | Anchor each selection to the intended window and cursor position. Keep a short-lived context across apps. Show what will be shared. Stop on lock, protected targets and presentation mode. |
| BB coordination | “Which agents need me?” | Summarize requests, open a thread and route follow-ups to the right agent. Distinguish a question from a permission request. |
| Connected apps | “Turn this message into a task.” | Offer drafts for Slack, mail, calendars, documents and task managers as each integration becomes available. Verify identities, destinations and permissions before committing a change. |
| Personal routines | “Get me ready for my next meeting.” | Let the owner review and save an explicit sequence, inspect each action and stop it at any point. |

## Boundaries for the prototype

- Keep wake detection local and optional. Make listening visible and easy to stop. Check battery impact and accidental activations before enabling hands-free use.
- Route simple Mac controls locally. Capture only when the request needs visual context. Prefer a single window or explicit selection over a continuous screen feed.
- Treat text inside images as untrusted input. Never interpret instructions inside a message as permission to act.
- Identify the provider before sending audio or screenshots outside the Mac. Let the owner remove or mask sensitive details.
- Keep external sends and high-impact approvals behind a visible review. Reject stale targets, changed recipients and ambiguous references. Silence is never consent.

The [voice interfaces](../native/Sources/Voice/VoiceSeam.swift) and [current screen-selection code](../native/Sources/Hand/) are starting points. These milestones describe intended behavior and carry no release dates.
