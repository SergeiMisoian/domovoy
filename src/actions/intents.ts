// POST /v1/intent → SDK calls (SPEC §5.4, §10.7, §10.8). Owned by WP-2 (plugin-server).
//
// The bridge has already validated the body with zod. Here every intent becomes exact SDK calls:
//   decide / answer / denyWithReason / revisePlan — `interactions.get` first (pending, not expired), then a
//     resolution rebuilt from the STORED interaction (resolve.ts); deny-with-reason and revise = deny + send(auto);
//   reply — idle → send(auto); running → send(queue-if-active), or send(steer-if-supported) when `steer`;
//   stop — one thread, or every running member of the family, deepest first;
//   retry — only while `failedTurn && !retryQueued`; `at` → retry({sendAt}) after a limit reset;
//   markRead / archive — performed, then an 8 s undo token (undo.ts); `undo` runs markUnread / unarchive;
//   open — threads.open; delivered 0 → three more tries 1.5 s apart (bb is being launched by the helper);
//   quiet / presenting / pin — runtime state in kv (session.ts).
// Never throws: bb refusals become `{ok:false, code}`. Never logs thread text, answers or tokens.
import type { DomovoyModel, Logger } from '../contract/seams.ts'
import { isUnread } from '../model/classify.ts'
import type { AnswerValue, FlashKey, Intent, IntentErrorCode, IntentResult } from '../contract/v1.ts'
import { realTimers, withTimeout, type Timers } from '../shared/schedule.ts'
import type { ListRow, PendingInteraction, Sdk } from '../shared/sdk-types.ts'
import type { RequestMemory } from './requests.ts'
import { answerResolution, checkPending, decisionResolution, storedKind, type Planned, type Refusal } from './resolve.ts'
import { hhmm, type SessionStore } from './session.ts'
import type { UndoLedger } from './undo.ts'

/** Each SDK call gets this long before the intent answers `sdk_error` (the helper keeps the card open). */
const SDK_TIMEOUT_MS = 10_000
/** Informational reads (reply mode, cascade preview, unread filter) give up sooner and fall back safely. */
const READ_TIMEOUT_MS = 2_000
/** §10.8 step 3: bb has no window yet → retry `open` 3 times, 1.5 s apart. */
const OPEN_RETRIES = 3
const OPEN_RETRY_MS = 1_500
/** displayStatus values that mean a turn is in progress (send must not interrupt it). */
const BUSY = new Set(['active', 'starting', 'stopping', 'provisioning', 'pending', 'waiting-for-host'])
/** displayStatus values a stop applies to. */
const STOPPABLE = new Set(['active', 'starting', 'provisioning', 'pending', 'waiting-for-host'])
/** A request this plugin resolved stays "already resolved" here this long, even if bb's read lags behind. */
const RESOLVED_MEMORY_MS = 10 * 60_000

export interface IntentDeps {
  /** bb (a getter, so a demo can route intents to its fake bb; a demo never reaches real threads). */
  readonly sdk: Sdk
  model: Pick<DomovoyModel, 'request' | 'touched'>
  requests: RequestMemory
  undo: UndoLedger
  session: SessionStore
  log: Logger
  timers?: Timers
  /** P1 in-panel hotkey recorder: validates and writes the `hotkey` setting; returns a problem message or null. */
  setHotkey?(chord: string): Promise<string | null>
}

type OkExtra = Omit<Extract<IntentResult, { ok: true }>, 'ok' | 'flash'>

const ok = (flash: FlashKey | null, extra: OkExtra = {}): IntentResult => ({ ok: true, flash, ...extra })
const fail = (code: IntentErrorCode, message?: string): IntentResult =>
  message === undefined ? { ok: false, code } : { ok: false, code, message: message.slice(0, 2_000) }
const refused = (r: Refusal): IntentResult => fail(r.code, r.message)

function errorMessage(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

function statusOf(error: unknown): number {
  const status = (error as { status?: unknown } | null)?.status
  return typeof status === 'number' ? status : 0
}

/** Maps a thrown SDK error to a contract error code. `resolving` = the error came from a resolve call. */
export function sdkFailure(error: unknown, resolving = false): IntentResult {
  const message = errorMessage(error)
  if (/ECONNREFUSED|ECONNRESET|fetch failed|socket hang up|network/i.test(message)) return fail('offline', message)
  const status = statusOf(error)
  if (resolving && (status === 404 || status === 409 || /not pending|already|resolved|resolving|interrupted/i.test(message))) {
    return fail('already_resolved', message)
  }
  if (status === 404) return fail('not_found', message)
  if (status === 400 || status === 422) return fail('invalid', message)
  return fail('sdk_error', message)
}

function isRunning(row: Pick<ListRow, 'runtime' | 'status'> | undefined): boolean {
  if (row === undefined) return false
  return BUSY.has(row.runtime?.displayStatus ?? row.status)
}

export class IntentExecutor {
  private readonly deps: IntentDeps
  private readonly timers: Timers
  private readonly pendingOpens = new Set<unknown>()
  /** Per-request chain: two submits for one request run one after the other, never side by side (P0-32). */
  private readonly requestLocks = new Map<string, Promise<unknown>>()
  private readonly resolvedHere = new Map<string, number>()
  private disposed = false

  constructor(deps: IntentDeps) {
    this.deps = deps
    this.timers = deps.timers ?? realTimers
  }

  /** Executes one validated intent. Never throws. */
  async execute(intent: Intent): Promise<IntentResult> {
    let result: IntentResult
    try {
      result = await this.dispatch(intent)
    } catch (error) {
      result = sdkFailure(error)
    }
    const target = 'requestId' in intent ? intent.requestId : 'threadId' in intent ? intent.threadId : 'rootId' in intent ? intent.rootId : ''
    this.deps.log[result.ok ? 'debug' : 'info'](
      `actions: ${intent.type}${target === '' ? '' : ` ${target}`} → ${result.ok ? (result.flash ?? 'ok') : `${result.code}${result.message ? ` (${result.message.slice(0, 80)})` : ''}`}`,
    )
    return result
  }

  dispose(): void {
    this.disposed = true
    for (const handle of this.pendingOpens) this.timers.clearTimeout(handle)
    this.pendingOpens.clear()
  }

  private call<T>(promise: Promise<T>, what: string): Promise<T> {
    return withTimeout(promise, SDK_TIMEOUT_MS, what)
  }

  /** Runs request intents for the same request one at a time: the second sees the first's resolve (no double resolve). */
  private async serialized(requestId: string, work: () => Promise<IntentResult>): Promise<IntentResult> {
    const previous = this.requestLocks.get(requestId) ?? Promise.resolve()
    const run = previous.catch(() => undefined).then(work)
    const tail = run.catch(() => undefined)
    this.requestLocks.set(requestId, tail)
    try {
      return await run
    } finally {
      if (this.requestLocks.get(requestId) === tail) this.requestLocks.delete(requestId)
    }
  }

  private async dispatch(intent: Intent): Promise<IntentResult> {
    if ('requestId' in intent) return this.serialized(intent.requestId, () => this.dispatchRequest(intent))
    return this.dispatchOther(intent)
  }

  private async dispatchRequest(intent: Extract<Intent, { requestId: string }>): Promise<IntentResult> {
    switch (intent.type) {
      case 'decide':
        return this.decide(intent.requestId, intent.decision)
      case 'denyWithReason':
      case 'revisePlan':
        return this.denyAndSend(intent.requestId, intent.text, intent.type === 'revisePlan')
      case 'answer':
        return this.answer(intent.requestId, intent.answers)
    }
  }

  private async dispatchOther(intent: Exclude<Intent, { requestId: string }>): Promise<IntentResult> {
    const { session } = this.deps
    switch (intent.type) {
      case 'open':
        return this.open(intent.threadId)
      case 'reply':
        return this.reply(intent.threadId, intent.text, intent.steer)
      case 'stop':
        return this.stop(intent.threadId, intent.family)
      case 'retry':
        return this.retry(intent.threadId, intent.at)
      case 'markRead':
        return this.markRead(intent.threadIds)
      case 'archive':
        return this.archive(intent.rootId)
      case 'undo':
        return this.undo(intent.token)
      case 'quiet': {
        const { until } = await session.setQuiet(intent.until)
        return until === null ? ok('quiet.off') : ok('quiet.until', { args: { time: hhmm(until) } })
      }
      case 'presenting':
        await session.update({ presenting: intent.on })
        return ok(intent.on ? 'present.on' : 'present.off')
      case 'pin':
        await session.update({ pinned: intent.on })
        return ok(intent.on ? 'menu.pin' : null)
      case 'setSetting': {
        if (this.deps.setHotkey === undefined) return fail('unsupported', 'setSetting is P1')
        const problem = await this.deps.setHotkey(intent.value)
        return problem === null ? ok(null) : fail('invalid', problem)
      }
      case 'search':
        return fail('unsupported', 'search is P1')
    }
  }

  // ---- open (§10.8)

  private async open(threadId: string): Promise<IntentResult> {
    const { delivered } = await this.call(this.deps.sdk.threads.open({ threadId, file: null }), 'threads.open')
    // Opening does not mark the thread read here: bb marks it read when it shows it (D-8, decided by WP-2).
    this.deps.model.touched(threadId)
    if (delivered === 0) this.retryOpen(threadId, 1)
    return ok(null, { delivered })
  }

  private retryOpen(threadId: string, attempt: number): void {
    if (this.disposed || attempt > OPEN_RETRIES) return
    const handle = this.timers.setTimeout(() => {
      this.pendingOpens.delete(handle)
      if (this.disposed) return
      void this.deps.sdk.threads
        .open({ threadId, file: null })
        .then(({ delivered }) => {
          if (delivered === 0) this.retryOpen(threadId, attempt + 1)
          else this.deps.log.debug(`actions: open ${threadId} delivered on retry ${attempt}`)
        })
        .catch((error: unknown) => this.deps.log.debug(`actions: open retry ${attempt} failed: ${errorMessage(error).slice(0, 200)}`))
    }, OPEN_RETRY_MS)
    this.pendingOpens.add(handle)
  }

  // ---- requests (§5.4 guards)

  /** Finds the request's thread, re-reads the stored interaction and checks it is still answerable. */
  private async stored(requestId: string): Promise<{ threadId: string; interaction: PendingInteraction } | IntentResult> {
    const resolvedAt = this.resolvedHere.get(requestId)
    if (resolvedAt !== undefined && this.timers.now() - resolvedAt < RESOLVED_MEMORY_MS) return fail('already_resolved', 'already answered from the notch')
    const known = this.deps.model.request(requestId) ?? this.deps.requests.get(requestId)
    if (known === undefined) return fail('not_found', 'unknown request')
    let interaction: PendingInteraction
    try {
      interaction = await this.call(
        this.deps.sdk.threads.interactions.get({ threadId: known.threadId, interactionId: requestId }),
        'interactions.get',
      )
    } catch (error) {
      // The model knew this request: if bb no longer has it, it was answered or withdrawn there.
      if (statusOf(error) === 404) return fail('already_resolved', 'request is gone')
      return sdkFailure(error)
    }
    if (interaction.threadId !== known.threadId) return fail('not_found', 'request belongs to another thread')
    const refusal = checkPending(interaction, this.timers.now())
    if (refusal !== null) return refused(refusal)
    return { threadId: known.threadId, interaction }
  }

  private async submit(threadId: string, interactionId: string, plan: Planned): Promise<IntentResult | null> {
    const { interactions } = this.deps.sdk.threads
    try {
      if ('value' in plan) {
        await this.call(interactions.respond({ threadId, interactionId, value: plan.value }), 'interactions.respond')
      } else {
        await this.call(interactions.resolve({ threadId, interactionId, resolution: plan.resolution }), 'interactions.resolve')
      }
    } catch (error) {
      return sdkFailure(error, true)
    }
    const now = this.timers.now()
    this.resolvedHere.set(interactionId, now)
    for (const [id, at] of this.resolvedHere) if (now - at >= RESOLVED_MEMORY_MS) this.resolvedHere.delete(id)
    this.deps.model.touched(threadId)
    return null
  }

  private async decide(requestId: string, decision: 'allow_once' | 'allow_for_session' | 'deny'): Promise<IntentResult> {
    const found = await this.stored(requestId)
    if ('ok' in found) return found
    const kind = storedKind(found.interaction)
    if (kind === 'form') return fail('unsupported', 'open this request in bb')
    const planned = decisionResolution(found.interaction, decision)
    if (!planned.ok) return refused(planned)
    const failed = await this.submit(found.threadId, requestId, planned)
    if (failed !== null) return failed
    if (kind === 'plan') return ok(decision === 'deny' ? 'ok.keepPlanning' : 'ok.planApproved')
    return ok(decision === 'allow_once' ? 'ok.allowed' : decision === 'allow_for_session' ? 'ok.session' : 'ok.denied')
  }

  private async denyAndSend(requestId: string, text: string, revise: boolean): Promise<IntentResult> {
    const found = await this.stored(requestId)
    if ('ok' in found) return found
    const kind = storedKind(found.interaction)
    if (kind === 'form') return fail('unsupported', 'open this request in bb')
    if (revise && kind !== 'plan') return fail('invalid', 'this request is not a plan')
    const planned = decisionResolution(found.interaction, 'deny')
    if (!planned.ok) return refused(planned)
    const failed = await this.submit(found.threadId, requestId, planned)
    if (failed !== null) return failed
    try {
      const sent = await this.call(
        this.deps.sdk.threads.send({ threadId: found.threadId, mode: 'auto', input: [{ type: 'text', text, mentions: [] }] }),
        'threads.send',
      )
      const delivery = sent.delivery === 'queued' ? 'queued' : 'sent'
      const provider = 'providerId' in found.interaction ? found.interaction.providerId : null
      const source = provider === 'claude-code' || provider === 'codex' ? provider : 'other'
      this.deps.log.info(`after deny: provider=${source} mode=auto delivery=${delivery}`)
      return ok(revise ? 'ok.planRevised' : 'ok.deniedReason', { delivery })
    } catch {
      this.deps.log.warn('actions: deny succeeded, sending the reason failed')
      return ok('ok.deniedReasonFailed')
    }
  }

  private async answer(requestId: string, answers: Readonly<Record<string, AnswerValue>>): Promise<IntentResult> {
    const found = await this.stored(requestId)
    if ('ok' in found) return found
    const planned = answerResolution(found.interaction, answers)
    if (!planned.ok) return refused(planned)
    const failed = await this.submit(found.threadId, requestId, planned)
    return failed ?? ok('ok.answered')
  }

  // ---- threads

  private async row(threadId: string): Promise<ListRow | undefined> {
    try {
      const rows = await withTimeout(
        this.deps.sdk.threads.list({ limit: 1, threadIds: [threadId], includeHidden: true }),
        READ_TIMEOUT_MS,
        'threads.list',
      )
      return rows.find((r) => r.id === threadId)
    } catch {
      return undefined
    }
  }

  private async reply(threadId: string, text: string, steer: boolean): Promise<IntentResult> {
    const row = await this.row(threadId)
    // Unknown state → queue-if-active: it sends when idle and never interrupts a running turn.
    const running = row === undefined ? null : isRunning(row)
    const mode = running === false ? 'auto' : steer ? 'steer-if-supported' : 'queue-if-active'
    const sent = await this.call(
      this.deps.sdk.threads.send({ threadId, mode, input: [{ type: 'text', text, mentions: [] }] }),
      'threads.send',
    )
    this.deps.model.touched(threadId)
    const delivery = sent.delivery === 'queued' ? 'queued' : 'sent'
    const flash: FlashKey = delivery === 'queued' ? 'ok.queued' : mode === 'steer-if-supported' ? 'ok.steered' : 'ok.sent'
    return ok(flash, { delivery })
  }

  /** Root + descendants with their depth, from bb (not from the ≤ 8 notable members of the snapshot). */
  private async familyRows(rootId: string): Promise<Array<{ row: ListRow; depth: number }>> {
    const listed = await this.call(
      this.deps.sdk.threads.experimental_listDescendants({ threadIds: [rootId], includeHidden: true }),
      'threads.experimental_listDescendants',
    )
    const ids = [rootId, ...(listed.threads.find((t) => t.threadId === rootId)?.descendantIds ?? [])]
    const rows: ListRow[] = []
    for (let i = 0; i < ids.length; i += 200) {
      const chunk = ids.slice(i, i + 200)
      rows.push(
        ...(await this.call(this.deps.sdk.threads.list({ limit: chunk.length, threadIds: chunk, includeHidden: true }), 'threads.list')),
      )
    }
    const byId = new Map(rows.map((r) => [r.id, r]))
    const depthOf = (id: string, seen = new Set<string>()): number => {
      if (id === rootId) return 0
      const parent = byId.get(id)?.parentThreadId
      if (parent === null || parent === undefined || seen.has(id)) return 1
      seen.add(id)
      return depthOf(parent, seen) + 1
    }
    return rows.map((row) => ({ row, depth: depthOf(row.id) }))
  }

  private async stop(threadId: string, family: boolean): Promise<IntentResult> {
    let targets = [threadId]
    if (family) {
      const members = await this.familyRows(threadId)
      const running = members
        .filter(({ row }) => STOPPABLE.has(row.runtime?.displayStatus ?? row.status))
        .sort((a, b) => b.depth - a.depth)
        .map(({ row }) => row.id)
      targets = running.length > 0 ? running : [threadId]
    }
    let stopped = 0
    let lastError: unknown = null
    for (const id of targets) {
      try {
        await this.call(this.deps.sdk.threads.stop({ threadId: id }), 'threads.stop')
        stopped += 1
        this.deps.model.touched(id)
      } catch (error) {
        lastError = error
      }
    }
    if (stopped === 0 && lastError !== null) return sdkFailure(lastError)
    if (lastError !== null) this.deps.log.warn(`actions: stopped ${stopped} of ${targets.length}: ${errorMessage(lastError).slice(0, 200)}`)
    return ok('ok.stopped', { affected: stopped })
  }

  private async retry(threadId: string, at: string | null): Promise<IntentResult> {
    const thread = (await this.call(this.deps.sdk.threads.get({ threadId }), 'threads.get')) as { failedTurn?: { retryQueued: boolean } | null }
    const failedTurn = thread.failedTurn ?? null
    if (failedTurn === null) return fail('already_resolved', 'nothing to retry')
    if (failedTurn.retryQueued) return ok('ok.retrying')
    if (at === null) {
      await this.call(this.deps.sdk.threads.retry({ threadId }), 'threads.retry')
      this.deps.model.touched(threadId)
      return ok('ok.retrying')
    }
    const sendAt = Date.parse(at)
    await this.call(this.deps.sdk.threads.retry({ threadId, sendAt }), 'threads.retry')
    this.deps.model.touched(threadId)
    return ok('ok.retryAt', { args: { time: hhmm(sendAt) } })
  }

  private async markRead(threadIds: string[]): Promise<IntentResult> {
    const unique = [...new Set(threadIds)]
    let targets = unique
    try {
      const rows = await withTimeout(
        this.deps.sdk.threads.list({ limit: unique.length, threadIds: unique, includeHidden: true }),
        READ_TIMEOUT_MS,
        'threads.list',
      )
      const unread = new Set(rows.filter(isUnread).map((r) => r.id))
      // Only threads that are unread right now: ⌘Z must not make an already-read thread unread.
      targets = unique.filter((id) => unread.has(id))
    } catch {
      // Unknown read state: mark (and later restore) every id the helper named.
    }
    const marked: string[] = []
    let lastError: unknown = null
    for (const threadId of targets) {
      try {
        await this.call(this.deps.sdk.threads.markRead({ threadId }), 'threads.markRead')
        marked.push(threadId)
        this.deps.model.touched(threadId)
      } catch (error) {
        lastError = error
      }
    }
    if (marked.length === 0 && lastError !== null) return sdkFailure(lastError)
    if (marked.length === 0) return ok('ok.read', { affected: 0 })
    const undoToken = this.deps.undo.put({ kind: 'markRead', threadIds: marked })
    return ok('ok.read', { affected: marked.length, undoToken })
  }

  private async archive(rootId: string): Promise<IntentResult> {
    let cascade: string[] = []
    try {
      const preview = await withTimeout(
        this.deps.sdk.threads.experimental_listCascade({ threadIds: [rootId], action: 'archive' }),
        READ_TIMEOUT_MS,
        'threads.experimental_listCascade',
      )
      cascade = preview.threads.find((t) => t.threadId === rootId)?.cascadeThreadIds ?? []
    } catch {
      // The preview is informational; archive reports what it did.
    }
    const result = await this.call(this.deps.sdk.threads.archive({ threadId: rootId }), 'threads.archive')
    const archived = result.archivedThreadIds.length > 0 ? result.archivedThreadIds : [rootId, ...cascade.filter((id) => id !== rootId)]
    // Root first, so its children come back under a visible parent.
    const ordered = [rootId, ...archived.filter((id) => id !== rootId)].filter((id, i, all) => all.indexOf(id) === i)
    for (const id of ordered) this.deps.model.touched(id)
    const undoToken = this.deps.undo.put({ kind: 'archive', rootId, threadIds: ordered })
    return ok('ok.archived', { args: { n: String(ordered.length) }, affected: ordered.length, undoToken })
  }

  private async undo(token: string): Promise<IntentResult> {
    const taken = this.deps.undo.take(token)
    if (!taken.ok) return fail(taken.reason === 'expired' ? 'expired' : 'not_found', taken.reason === 'expired' ? 'undo window passed' : 'unknown undo token')
    const { entry } = taken
    let restored = 0
    let lastError: unknown = null
    for (const threadId of entry.threadIds) {
      try {
        if (entry.kind === 'markRead') await this.call(this.deps.sdk.threads.markUnread({ threadId }), 'threads.markUnread')
        else await this.call(this.deps.sdk.threads.unarchive({ threadId }), 'threads.unarchive')
        restored += 1
        this.deps.model.touched(threadId)
      } catch (error) {
        lastError = error
      }
    }
    if (restored === 0 && lastError !== null) return sdkFailure(lastError)
    if (lastError !== null) this.deps.log.warn(`actions: undo restored ${restored} of ${entry.threadIds.length}: ${errorMessage(lastError).slice(0, 200)}`)
    return ok('ok.restored', { affected: restored })
  }
}
