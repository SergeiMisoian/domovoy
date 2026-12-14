import { createHash } from 'node:crypto'
import type { HandReply } from '../contract/v1.ts'
import { validThread } from './catalog.ts'
import type { HandReads } from './reads.ts'

export type HandReceipt = {
  id: string
  projectId: string
  threadId: string
  inputDigest: string
  queueId?: string
  delivery?: 'dispatched' | 'cancelled' | 'started'
  finished?: boolean
}

type Part = { type: string; text?: string }
export function inputDigest(input: Part[]) {
  // Ignore uploaded paths, which can be rewritten for the target machine. Detect merged user inputs.
  return createHash('sha256')
    .update(JSON.stringify(input.map((p) => (p.type === 'text' ? p.text?.trim() : 'image'))))
    .digest('hex')
}

interface Event {
  seq: number
  type: string
  scope: { kind: string; turnId?: string; parentToolCallId?: string }
  data: {
    input?: Part[]
    requestId?: string
    clientRequestId?: string
    status?: string
    parentToolCallId?: string
    item?: { type: string; text?: string; parentToolCallId?: string }
  }
}

// Display only the turn accepting this exact request. A held queue row survives an idle or failed preceding turn.
export async function result(reads: HandReads, ticket: HandReceipt): Promise<HandReply> {
  const { threadId } = ticket
  const thread = await reads.get(threadId)
  if (thread.id !== threadId || !validThread(thread, ticket.projectId)) return { ok: false, code: 'destination' }
  const reply = (state: HandReply['state'], text?: string) => ({ ok: true, threadId, state, ...(text ? { text } : {}) })
  if (ticket.delivery === 'cancelled') return reply('cancelled')
  if (ticket.queueId) {
    const row = (await reads.queue(threadId)).find((row) => row.id === ticket.queueId)
    if (row) return reply(row.state === 'failed_exhausted' ? 'failed' : 'queued')
  }
  const events = (await reads.events(threadId)) as unknown as Event[]
  const sent = events.find(
    (e) =>
      e.type === 'client/turn/requested' &&
      e.data.input?.some((item) => item.type === 'text' && item.text?.includes('Domovoy request ' + ticket.id)),
  )
  const requestId = sent?.data.requestId
  const turn =
    requestId &&
    events.find(
      (e) => e.type === 'turn/input/accepted' && e.data.clientRequestId === requestId && e.scope.kind === 'turn',
    )?.scope.turnId
  const complete = turn && events.find((e) => e.type === 'turn/completed' && e.scope.turnId === turn)
  if (!complete) {
    // Dispatch releases a queue row before BB starts its turn. The old idle/error state may still be visible.
    if (ticket.delivery === 'dispatched' && !turn) return reply('working')
    if (thread.status === 'error') return reply('failed')
    if (thread.status === 'idle') return reply('open')
    if (!turn && ticket.queueId) return reply('queued')
    return reply(thread.runtime.displayStatus?.startsWith('waiting') ? 'waiting' : 'working')
  }
  if (
    !sent?.data.input ||
    inputDigest(sent.data.input) !== ticket.inputDigest ||
    events.some(
      (e) => e.type === 'turn/input/accepted' && e.scope.turnId === turn && e.data.clientRequestId !== requestId,
    )
  )
    return reply('open')
  if (complete.data.status !== 'completed') return reply('failed')
  const items = (await reads.events(threadId, complete.seq)) as unknown as Event[]
  const message = items.find(
    (e) =>
      e.scope.kind === 'turn' &&
      e.scope.turnId === turn &&
      e.data.item?.type === 'agentMessage' &&
      !e.data.parentToolCallId &&
      !e.data.item.parentToolCallId &&
      !e.scope.parentToolCallId,
  )
  const text = message?.data.item?.text?.trim()
  return text && text.length <= 64000 ? reply('ready', text) : reply('open')
}
