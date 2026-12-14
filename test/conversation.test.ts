import assert from 'node:assert/strict'
import { it } from 'node:test'
import { conversation } from '../src/bridge/conversation.ts'
import { ConversationPage, ConversationRequest } from '../src/contract/v1.ts'
import { ReadBudget } from '../src/detail/budget.ts'
import type { Sdk } from '../src/shared/sdk-types.ts'

const cursor = { anchorId: 'cursor'.repeat(240), anchorSeq: 52 }
const user = { threadId: 'a', id: 'q', createdAt: 123, kind: 'conversation', role: 'user', initiator: 'user', systemMessageKind: 'unlabeled', text: 'Hi' }
function mock(rows: unknown[], hidden = false) {
  const calls: Record<string, unknown>[] = []
  const sdk = { threads: {
    async get() { return { id: 'a', visibility: hidden ? 'hidden' : 'visible' } },
    async timeline(args: Record<string, unknown>) {
      calls.push(args)
      return { rows, timelinePage: { olderCursor: cursor } }
    },
  } } as unknown as Sdk
  return { calls, read: conversation(sdk, new ReadBudget(), () => true) }
}

it('pages the selected conversation and sends only message content, timestamps and attachment counts', async () => {
  const { read, calls } = mock([
    { ...user, text: '', attachments: { localImages: 1, localFiles: 0, webImages: 0, localImagePaths: ['SECRET'] } },
    { ...user, role: 'assistant', id: 'answer', text: 'Ok', metadata: 'SECRET' },
    ...[{ threadId: 'b' }, { initiator: 'agent' }, { initiator: 'system' }, { systemMessageKind: 'child-completed' },
      { kind: 'work' }, { kind: 'turn' }, { kind: 'system' }].map(fields => ({ ...user, ...fields, text: 'SECRET' })),
  ])
  const page = await read({ threadId: 'a' })
  assert.deepEqual(page, { ok: true, threadId: 'a', older: cursor, messages: [
    { id: 'q', role: 'user', text: '', createdAt: '1970-01-01T00:00:00.123Z', files: 1, truncated: false },
    { id: 'answer', role: 'assistant', text: 'Ok', createdAt: '1970-01-01T00:00:00.123Z', files: 0, truncated: false },
  ] })
  const decoded = ConversationPage.parse(page)
  await read(ConversationRequest.parse({ threadId: 'a', cursor: decoded.older }))
  assert.equal(calls[1]?.beforeAnchorId, cursor.anchorId)
  assert.equal(calls[1]?.beforeAnchorSeq, 52)
  assert.equal(calls[1]?.includeNestedRows, false)
  assert.ok(calls[1]?.signal instanceof AbortSignal)
})

it('limits large messages without splitting a Unicode character', async () => {
  const { read } = mock([{ ...user, text: 'a'.repeat(15999) + '🙌' }])
  const page = await read({ threadId: 'a' })
  assert.equal(page.messages[0]?.truncated, true)
  assert.equal(page.messages[0]?.text, 'a'.repeat(15999))
})

it('prevents late disclosure when locked, unavailable or hidden', async () => {
  const { read, calls } = mock([user], true)
  assert.equal((await read({ threadId: 'a' })).ok, false)
  assert.equal(calls.length, 0)
  const denied = conversation({} as Sdk, new ReadBudget(), () => false)
  assert.equal((await denied({ threadId: 'a' })).ok, false)
  let allowed = true
  const sdk = { threads: {
    async get() { return { id: 'a', visibility: 'visible' } },
    async timeline() { allowed = false; return { rows: [user] } },
  } } as unknown as Sdk
  const late = conversation(sdk, new ReadBudget(), () => allowed)
  assert.deepEqual(await late({ threadId: 'a' }), { ok: false, threadId: 'a', messages: [] })
})

it('does not start a queued read when the card was closed', async () => {
  const controller = new AbortController()
  const budget = new ReadBudget({ concurrency: 1 })
  let release!: () => void
  const occupied = budget.run('busy', 0, async () => new Promise<void>(resolve => { release = resolve }))
  let calls = 0
  const sdk = { threads: { async get() { calls++; return {} } } } as unknown as Sdk
  const read = conversation(sdk, budget, () => true)
  const pending = read({ threadId: 'a' }, controller.signal)
  controller.abort()
  await Promise.resolve()
  release()
  await occupied
  assert.equal((await pending).ok, false)
  assert.equal(calls, 0)
})
