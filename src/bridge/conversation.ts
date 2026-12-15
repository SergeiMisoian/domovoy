import { createHash } from 'node:crypto'
import { CONVERSATION_TEXT_LIMIT, type ConversationPage, type ConversationRequest } from '../contract/v1.ts'
import { ReadBudget } from '../detail/budget.ts'
import type { EventRow, Sdk } from '../shared/sdk-types.ts'

// BB gives progress and final messages the same role. Only the last message of a
// turn completed by this page's snapshot belongs in the compact conversation.
function finalReplies(threadId: string, last: ReadonlyMap<string, number>, events: EventRow[], maxSeq: number) {
  const replies = new Map<string, number>()
  const continued = new Set<string>()
  for (const event of events) {
    if (event.threadId !== threadId || event.scope.kind !== 'turn' || event.seq > maxSeq) continue
    const turn = event.scope.turnId
    const seq = last.get(turn)
    if (seq === undefined || event.seq <= seq) continue
    // A later steer may belong to the next page of the same turn.
    if (event.type === 'turn/input/accepted') continued.add(turn)
    if (event.type === 'turn/completed' && event.data.status === 'completed' && !continued.has(turn)) {
      replies.set(turn, seq)
    }
  }
  return replies
}

// Project only the public message rows. In particular a timeline turn can contain private work and tool rows.
export function conversation(sdk: Sdk, budget: ReadBudget = new ReadBudget(), allowed: () => boolean) {
  // The lifetime of this explicit HTTP read follows SwiftUI's card task, independent of the debounced viewport.
  return async ({ threadId, cursor }: ConversationRequest, closed?: AbortSignal): Promise<ConversationPage> => {
    const visible = () => !closed?.aborted && allowed()
    const whileVisible = (signal: AbortSignal) => closed ? AbortSignal.any([signal, closed]) : signal
    const unavailable = { ok: false, threadId, messages: [] }
    if (!visible()) return unavailable
    const thread = await budget.run('conversation:thread:' + threadId, 1, async signal =>
      visible() ? sdk.threads.get({ threadId, signal: whileVisible(signal) }) : undefined)
    if (!visible() || thread?.id !== threadId || thread.visibility !== 'visible' || thread.deletedAt || thread.archivedAt) {
      return unavailable
    }
    // Budget keys can appear in debug logs. Keep the opaque cursor out of them.
    const pageKey = cursor ? createHash('sha256').update(JSON.stringify(cursor)).digest('hex') : 'latest'
    const key = 'conversation:page:' + threadId + ':' + pageKey
    const page = await budget.run(key, 1, async signal => {
      if (!visible()) return undefined
      return sdk.threads.timeline({
        threadId, signal: whileVisible(signal), segmentLimit: 8, includeNestedRows: false, deferContent: false,
        ...(cursor && { beforeAnchorId: cursor.anchorId, beforeAnchorSeq: cursor.anchorSeq }),
      })
    })
    if (!visible() || !page || !('rows' in page)) return unavailable

    const last = new Map<string, number>()
    for (const row of page.rows) {
      if (row.kind === 'conversation' && row.threadId === threadId && row.role === 'assistant' && row.turnId) {
        last.set(row.turnId, Math.max(last.get(row.turnId) ?? 0, row.messageSeq))
      }
    }
    let replies = new Map<string, number>()
    if (last.size) {
      const afterSeq = Math.min(...last.values())
      // One bounded metadata read for the whole page. No work items, tool data or message bodies.
      const events = await budget.run(key + ':turns:' + afterSeq, 1, async signal =>
        visible() ? sdk.threads.events.list({
          threadId, signal: whileVisible(signal), types: ['turn/completed', 'turn/input/accepted'],
          afterSeq, order: 'asc', limit: 100,
        }) : undefined)
      if (!visible() || !events) return unavailable
      replies = finalReplies(threadId, last, events, page.maxSeq)
    }

    const messages: ConversationPage['messages'] = []
    for (const row of page.rows) {
      if (row.kind !== 'conversation' || row.threadId !== threadId) continue
      if (row.role === 'assistant' && (!row.turnId || replies.get(row.turnId) !== row.messageSeq)) continue
      if (row.role === 'user' && (row.initiator !== 'user' || row.systemMessageKind !== 'unlabeled')) continue
      const files = row.attachments
        ? row.attachments.localFiles + row.attachments.localImages + row.attachments.webImages : 0
      if (!row.text.trim() && !files) continue
      const text = row.text.slice(0, CONVERSATION_TEXT_LIMIT).replace(/[\uD800-\uDBFF]$/, '')
      messages.push({ id: row.id, role: row.role, createdAt: new Date(row.createdAt).toISOString(), text, files, truncated: text !== row.text })
    }
    const older = page.timelinePage?.olderCursor
    return { ok: true, threadId, messages, ...(older && { older }) }
  }
}
