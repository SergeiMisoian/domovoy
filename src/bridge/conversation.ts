import { createHash } from 'node:crypto'
import { CONVERSATION_TEXT_LIMIT, type ConversationPage, type ConversationRequest } from '../contract/v1.ts'
import { ReadBudget } from '../detail/budget.ts'
import type { Sdk } from '../shared/sdk-types.ts'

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

    const messages: ConversationPage['messages'] = []
    for (const row of page.rows) {
      if (row.kind !== 'conversation' || row.threadId !== threadId) continue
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
