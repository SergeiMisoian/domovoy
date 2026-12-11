// POST /v1/intent → SDK calls (SPEC §5.4, §10.7). Owned by WP-2 (plugin-server).
//
// WP-0 skeleton: maps contract intents onto the foundation's v0 command executor (commands.ts), which already does
// the guarded resolve (interactions.get → pending), grants from the stored interaction, answer validation and
// deny + send. Still to do by WP-2 (marked TODO(WP-2)): the undo ledger (markRead / archive tokens, 8 s TTL),
// archive cascade preview + count, family stop deepest-first, reply mode from the thread's live state, the
// "reason not sent" path, search and setSetting (P1).
import type { DomovoyModel, SessionInputs, Sdk } from '../contract/seams.ts'
import type { FlashKey, Intent, IntentErrorCode, IntentResult, Request } from '../contract/v1.ts'
import { executeCommand, parseCommand, type CommandOutcome } from './commands.ts'
import type { Command } from '../model/v0-types.ts'

export interface IntentDeps {
  sdk: Sdk
  model: DomovoyModel
  /** Persists runtime state (plugin kv) and returns the new value. */
  updateSession(patch: Partial<SessionInputs>): Promise<SessionInputs>
  now?(): number
}

function okResult(flash: FlashKey | null, extra: Omit<Extract<IntentResult, { ok: true }>, 'ok' | 'flash'> = {}): IntentResult {
  return { ok: true, flash, ...extra }
}

function failure(code: IntentErrorCode, message?: string): IntentResult {
  return message === undefined ? { ok: false, code } : { ok: false, code, message: message.slice(0, 2_000) }
}

/** v0 outcome → v1 error code. */
function errorOf(outcome: CommandOutcome): IntentResult {
  const message = outcome.result.ok ? undefined : outcome.result.error
  if (outcome.status === 404) return failure('not_found', message)
  if (outcome.status === 400) return failure('invalid', message)
  if (message !== undefined && /\bnot pending\b|resolved|resolving|interrupted/.test(message)) {
    return failure('already_resolved', message)
  }
  return failure('sdk_error', message)
}

async function run(command: Command, deps: IntentDeps): Promise<CommandOutcome> {
  const parsed = parseCommand(command)
  if (!parsed.ok) return { status: 400, result: { ok: false, error: parsed.error } }
  return executeCommand(parsed.command, {
    sdk: deps.sdk,
    onPong: () => undefined,
    touched: (threadId) => deps.model.touched(threadId),
  })
}

function hhmm(ms: number): string {
  const d = new Date(ms)
  return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`
}

/** 09:00 local on the next morning (today, if it is still before 09:00). */
export function nextMorning(now: number): number {
  const d = new Date(now)
  const morning = new Date(d.getFullYear(), d.getMonth(), d.getDate(), 9, 0, 0, 0)
  if (morning.getTime() <= now) morning.setDate(morning.getDate() + 1)
  return morning.getTime()
}

function lookup(deps: IntentDeps, requestId: string): Request | IntentResult {
  const request = deps.model.request(requestId)
  if (request === undefined) return failure('not_found', `no pending request ${requestId}`)
  const now = deps.now?.() ?? Date.now()
  if (request.expiresAt !== null && Date.parse(request.expiresAt) <= now) return failure('expired')
  return request
}

const isRequest = (value: Request | IntentResult): value is Request => 'kind' in value

/** Executes one validated intent. Never throws. */
export async function executeIntent(intent: Intent, deps: IntentDeps): Promise<IntentResult> {
  const now = deps.now?.() ?? Date.now()
  try {
    switch (intent.type) {
      case 'open': {
        const outcome = await run({ type: 'open', threadId: intent.threadId }, deps)
        if (!outcome.result.ok) return errorOf(outcome)
        const delivered = Number(/delivered=(\d+)/.exec(outcome.result.message ?? '')?.[1] ?? '1')
        return okResult(null, { delivered })
      }
      case 'decide': {
        const request = lookup(deps, intent.requestId)
        if (!isRequest(request)) return request
        const outcome = await run(
          { type: 'approve', threadId: request.threadId, interactionId: request.id, decision: intent.decision },
          deps,
        )
        if (!outcome.result.ok) return errorOf(outcome)
        if (request.kind === 'plan') return okResult(intent.decision === 'deny' ? 'ok.keepPlanning' : 'ok.planApproved')
        return okResult(intent.decision === 'allow_once' ? 'ok.allowed' : intent.decision === 'allow_for_session' ? 'ok.session' : 'ok.denied')
      }
      case 'denyWithReason':
      case 'revisePlan': {
        const request = lookup(deps, intent.requestId)
        if (!isRequest(request)) return request
        const outcome = await run(
          { type: 'deny-with-message', threadId: request.threadId, interactionId: request.id, message: intent.text },
          deps,
        )
        if (!outcome.result.ok) return errorOf(outcome)
        // TODO(WP-2): a failed send after a successful deny → ok.deniedReasonFailed (SPEC §10.7).
        return okResult(intent.type === 'revisePlan' ? 'ok.planRevised' : 'ok.deniedReason')
      }
      case 'answer': {
        const request = lookup(deps, intent.requestId)
        if (!isRequest(request)) return request
        const outcome = await run(
          { type: 'answer', threadId: request.threadId, interactionId: request.id, answers: intent.answers },
          deps,
        )
        if (!outcome.result.ok) return errorOf(outcome)
        return okResult('ok.answered')
      }
      case 'reply': {
        // TODO(WP-2): idle → auto, running → queue-if-active, steer → steer-if-supported (SPEC §5.4).
        const outcome = await run({ type: 'reply', threadId: intent.threadId, text: intent.text, mode: intent.steer ? 'steer' : 'queue' }, deps)
        if (!outcome.result.ok) return errorOf(outcome)
        const delivery = outcome.result.message === 'queued' ? 'queued' : 'sent'
        return okResult(intent.steer && delivery === 'sent' ? 'ok.steered' : delivery === 'queued' ? 'ok.queued' : 'ok.sent', { delivery })
      }
      case 'stop': {
        // TODO(WP-2): family → stop every running member, deepest first.
        const outcome = await run({ type: 'stop', threadId: intent.threadId }, deps)
        if (!outcome.result.ok) return errorOf(outcome)
        return okResult('ok.stopped', { affected: 1 })
      }
      case 'retry': {
        if (intent.at === null) {
          const outcome = await run({ type: 'retry', threadId: intent.threadId }, deps)
          if (!outcome.result.ok) return errorOf(outcome)
          return okResult('ok.retrying')
        }
        const sendAt = Date.parse(intent.at)
        await deps.sdk.threads.retry({ threadId: intent.threadId, sendAt })
        deps.model.touched(intent.threadId)
        return okResult('ok.retryAt', { args: { time: hhmm(sendAt) } })
      }
      case 'markRead': {
        for (const threadId of intent.threadIds) {
          const outcome = await run({ type: 'mark-read', threadId }, deps)
          if (!outcome.result.ok) return errorOf(outcome)
        }
        // TODO(WP-2): undo ledger → undoToken (⌘Z → markUnread).
        return okResult('ok.read', { affected: intent.threadIds.length })
      }
      case 'archive': {
        // TODO(WP-2): experimental_listCascade preview, archivedThreadIds count, undo token → unarchive.
        const outcome = await run({ type: 'archive', threadId: intent.rootId }, deps)
        if (!outcome.result.ok) return errorOf(outcome)
        return okResult('ok.archived', { args: { n: '1' }, affected: 1 })
      }
      case 'quiet': {
        const until = intent.until === 'off' ? null : intent.until === '1h' ? now + 3_600_000 : nextMorning(now)
        await deps.updateSession({ quietUntil: until === null ? null : new Date(until).toISOString() })
        return until === null ? okResult('quiet.off') : okResult('quiet.until', { args: { time: hhmm(until) } })
      }
      case 'presenting':
        await deps.updateSession({ presenting: intent.on })
        return okResult(intent.on ? 'present.on' : 'present.off')
      case 'pin':
        await deps.updateSession({ pinned: intent.on })
        return okResult(intent.on ? 'menu.pin' : null)
      case 'undo':
        return failure('unsupported', 'undo ledger not implemented yet')
      case 'search':
      case 'setSetting':
        return failure('unsupported', `${intent.type} is P1`)
    }
  } catch (error) {
    return failure('sdk_error', error instanceof Error ? error.message : String(error))
  }
}
