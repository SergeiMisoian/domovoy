import { ReadBudget } from '../src/detail/budget.ts'
import { test } from 'node:test'
import assert from 'node:assert/strict'
import { HandTasks } from '../src/hand/tasks.ts'
import { HandReply } from '../src/contract/v1.ts'
import type { Sdk } from '../src/shared/sdk-types.ts'

const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='
const job = {
  op: 'start',
  id: '8dc43125-8d42-422e-bc0c-1317b4b86e62',
  projectId: 'inbox',
  providerId: 'codex',
  model: 'gpt-6.2-sol',
  effort: 'high',
  instruction: 'Compare',
  context: 'quote',
  images: [png, png],
}
const tiers = [
  { id: 'default', label: 'Default' },
  { id: 'fast', label: 'Fast' },
  { id: 'ultrafast', label: 'Ultrafast', icon: 'bolt' },
]
function fixture(providerTiers?: typeof tiers, modelTiers?: { id: string; label?: string; description?: string }[]) {
  const calls: string[] = []
  let sent: any
  const project = { id: 'inbox', name: 'Входящие' }
  const thread = {
    id: 'thread1',
    projectId: 'inbox',
    providerId: 'codex',
    visibility: 'visible',
    title: 'Draft',
    status: 'idle',
    runtime: {},
  }
  let enabled = true
  const sdk = {
    projects: {
      list: async () => [project],
      newThreadExecution: async () => ({ providerId: 'codex', model: 'gpt-6.2-sol' }),
      attachments: {
        upload: async (p: any) => {
          calls.push('upload')
          assert.equal(p.projectId, 'inbox')
          assert.equal(Buffer.from(p.clientFile).toString('base64'), png)
          return { type: 'localImage', path: 'img/' + calls.length }
        },
      },
    },
    providers: {
      list: async () => [
        { id: 'codex', displayName: 'Codex', available: true, ...(providerTiers ? { serviceTiers: providerTiers } : {}) },
      ],
      models: async ({ providerId }: any) => ({
        models:
          providerId === 'codex'
            ? [
                {
                  id: 'gpt-6.2-sol',
                  model: 'gpt-6.2-sol',
                  displayName: 'GPT-6.2-Sol',
                  supportedReasoningEfforts: [{ reasoningEffort: 'high' }],
                  ...(modelTiers ? { supportedServiceTiers: modelTiers } : {}),
                  defaultReasoningEffort: 'high',
                  isDefault: true,
                },
              ]
            : [],
      }),
    },
    threads: {
      list: async () => [thread],
      get: async () => thread,
      defaultExecutionOptions: async () => null,
      spawn: async (p: any) => {
        calls.push('spawn')
        sent = p
        return thread
      },
      send: async (p: any) => {
        calls.push('send')
        sent = p
        return { delivery: 'queued', queuedMessage: { id: 'row1' } }
      },
      queuedMessages: { list: async (): Promise<any[]> => [] },
      events: { list: async (_: any): Promise<any[]> => [] },
    },
  }
  const api = new HandTasks(sdk as unknown as Sdk, () => enabled, new ReadBudget({ ratePerSec: 100 }))
  return {
    api,
    sdk,
    calls,
    thread,
    sent: () => sent,
    off: () => {
      enabled = false
    },
  }
}

test('one explicit BB task uploads only the selected PNGs in order, even on duplicate submission', async () => {
  const f = fixture()
  const [a, b] = await Promise.all([f.api.handle(job), f.api.handle(job)])
  assert.equal(a.threadId, 'thread1')
  assert.deepEqual(a, b)
  assert.deepEqual(f.calls, ['upload', 'upload', 'spawn'])
  const req = f.sent()
  assert.deepEqual(req.environment, { type: 'project-default' })
  assert.equal(req.reasoningLevel, 'high')
  assert.ok(!('serviceTier' in req))
  assert.equal(req.providerId, 'codex')
  assert.deepEqual(
    req.input.filter((x: any) => x.type === 'localImage').map((x: any) => x.path),
    ['img/1', 'img/2'],
  )
  assert.equal(req.input[0].text, 'Compare')
})

test('model speeds narrow provider options, retain standard, and omit unrelated SDK fields', async () => {
  const f = fixture(tiers, [{ id: 'fast', description: '2x speed' }, { id: 'unlisted' }])
  const get = async (g: ReturnType<typeof fixture>) =>
    HandReply.parse(await g.api.handle({ op: 'catalog', projectId: 'inbox' })).models?.[0]?.serviceTiers
  assert.deepEqual(await get(f), [tiers[0], { id: 'fast', label: 'Fast', description: '2x speed' }])
  assert.deepEqual(await get(fixture(tiers)), [tiers[0], tiers[1], { id: 'ultrafast', label: 'Ultrafast' }])
  assert.equal((await get(fixture(tiers, [])))?.length ?? 0, 0)
  assert.equal((await get(fixture()))?.length ?? 0, 0)
  assert.deepEqual(f.calls, [])
})

test('speed travels independently of reasoning to new and queued BB turns, including an explicit reset', async () => {
  for (const destination of [{}, { threadId: 'thread1' }]) {
    for (const serviceTier of ['default', 'fast', 'ultrafast']) {
      const f = fixture(tiers)
      const request = { ...job, ...destination, serviceTier }
      assert.equal((await f.api.handle(request)).ok, true)
      assert.equal(f.calls.at(-1), 'threadId' in destination ? 'send' : 'spawn')
      assert.equal(f.sent().serviceTier, serviceTier)
      assert.equal(f.sent().reasoningLevel, 'high')
      assert.equal((await f.api.handle({ ...request, serviceTier: 'changed' })).code, 'conflict')
    }
  }
})

test('unsupported or newly unavailable speed is rejected before uploading screenshots', async () => {
  const narrowed = fixture(tiers, [{ id: 'fast' }])
  const previous = await narrowed.api.handle({ op: 'catalog', projectId: 'inbox' })
  assert.equal(previous.models?.[0]?.serviceTiers?.[1]?.id, 'fast')
  narrowed.sdk.providers.models = fixture(tiers, []).sdk.providers.models
  for (const f of [narrowed, fixture(), fixture(tiers.slice(0, 1), [{ id: 'fast' }])]) {
    assert.equal((await f.api.handle({ ...job, serviceTier: 'fast' })).code, 'speed')
    assert.deepEqual(f.calls, [])
  }
})

test('a queued reply belongs to its own accepted turn, even if a different turn finishes first', async () => {
  const f = fixture()
  f.thread.status = 'active'
  assert.deepEqual(await f.api.handle({ ...job, threadId: 'thread1' }), {
    ok: true,
    state: 'queued',
    threadId: 'thread1',
  })
  assert.equal(f.sent().mode, 'queue-if-active')
  const events: any[] = []
  const post = (type: string, data: any, turnId?: string) =>
    events.unshift({
      seq: events.length + 1,
      type,
      data,
      scope: turnId ? { kind: 'turn', turnId } : { kind: 'thread' },
    })
  f.sdk.threads.events.list = async ({ types, beforeSeq }) =>
    events.filter((e) => types.includes(e.type) && (!beforeSeq || e.seq < beforeSeq))
  const poll = () => f.api.handle({ op: 'result', id: job.id })
  post('client/turn/requested', { input: f.sent().input, requestId: 'ours' })
  post('item/completed', { item: { type: 'agentMessage', text: 'private' } }, 'previous')
  post('turn/completed', { status: 'completed' }, 'previous')
  assert.equal((await poll()).state, 'queued')
  post('turn/input/accepted', { clientRequestId: 'ours' }, 'one')
  assert.equal((await poll()).state, 'working')
  post('item/completed', { item: { type: 'agentMessage', text: 'draft' } }, 'one')
  post('turn/completed', { status: 'completed' }, 'one')
  post('item/completed', { item: { type: 'agentMessage', text: 'other' } }, 'later')
  assert.deepEqual(await poll(), { ok: true, state: 'ready', threadId: 'thread1', text: 'draft' })
  f.off()
  assert.equal((await poll()).code, 'disabled')
})

test('invalid destinations, models, paths and disabled sessions never reach uploads', async () => {
  const f = fixture()
  for (const changed of [
    { projectId: 'other' },
    { model: 'gone' },
    { effort: 'max' },
    { images: [png.slice(9)] },
    { path: '/etc/hosts' },
  ]) {
    const g = fixture()
    assert.equal((await g.api.handle({ ...job, ...changed })).ok, false)
    assert.deepEqual(g.calls, [])
  }
  f.thread.visibility = 'hidden'
  assert.equal((await f.api.handle({ ...job, threadId: 'thread1' })).code, 'destination')
  f.off()
  assert.equal((await f.api.handle(job)).code, 'disabled')
  assert.deepEqual(f.calls, [])
})

test('reading catalogs is local and uses no uploads, recheck presenting between uploads', async () => {
  const f = fixture()
  assert.equal((await f.api.handle({ op: 'projects' })).projects?.[0]?.name, 'Входящие')
  const catalog = await f.api.handle({ op: 'catalog', projectId: 'inbox' })
  assert.equal(catalog.models?.[0]?.defaultEffort, 'high')
  assert.equal(catalog.threads?.[0]?.id, 'thread1')
  assert.deepEqual(f.calls, [])
  const upload = f.sdk.projects.attachments.upload
  f.sdk.projects.attachments.upload = async (p) => {
    f.off()
    return upload(p)
  }
  assert.equal((await f.api.handle(job)).code, 'disabled')
  assert.deepEqual(f.calls, ['upload'])
})

test('an ambiguous network outcome is never re-sent under the same receipt', async () => {
  const f = fixture()
  f.sdk.threads.spawn = async () => {
    f.calls.push('spawn')
    throw new Error('disconnected')
  }
  assert.equal((await f.api.handle(job)).code, 'unknown')
  assert.equal((await f.api.handle(job)).code, 'unknown')
  assert.equal((await f.api.handle({ ...job, instruction: 'other' })).code, 'conflict')
  assert.deepEqual(f.calls, ['upload', 'upload', 'spawn'])
})

test('provider drift during upload prevents sending to another environment', async () => {
  const f = fixture()
  const upload = f.sdk.projects.attachments.upload
  f.sdk.projects.attachments.upload = async (p) => {
    f.thread.providerId = 'other'
    return upload(p)
  }
  assert.equal((await f.api.handle({ ...job, threadId: 'thread1' })).code, 'destination')
  assert.equal(f.calls.includes('send'), false)
})

test('absent correlation or deleted thread does not fall back to any message', async () => {
  const f = fixture()
  const poll = () => f.api.handle({ op: 'result', id: job.id })
  assert.equal((await poll()).code, 'unknown')
  await f.api.handle({ ...job, images: [] })
  assert.deepEqual(await poll(), { ok: true, state: 'open', threadId: 'thread1' })
  f.thread.visibility = 'hidden'
  assert.equal((await poll()).code, 'destination')
  assert.deepEqual(f.calls, ['spawn'])
})

test('a held BB queue row is pending even when the previous turn has failed or gone idle', async () => {
  const f = fixture()
  const changed: string[] = []
  const listeners = new Map<string, (payload: any) => void>()
  f.api.connect({ on: (name: string, handler: any) => listeners.set(name, handler) } as any, (id) => changed.push(id))
  await f.api.handle({ ...job, threadId: 'thread1' })
  f.sdk.threads.queuedMessages.list = async () => [{ id: 'row1', state: 'waiting' }]
  const poll = () => f.api.handle({ op: 'result', id: job.id })
  for (const status of ['idle', 'error']) {
    f.thread.status = status
    assert.equal((await poll()).state, 'queued')
  }
  listeners.get('message.dispatched')!({ entry: { threadId: 'other', id: 'row1' } })
  assert.deepEqual(changed, [])
  listeners.get('message.dispatched')!({ entry: { threadId: 'thread1', id: 'row1' } })
  assert.deepEqual(changed, [job.id])
  f.off()
  listeners.get('thread.idle')!({ thread: { id: 'thread1' } })
  assert.deepEqual(changed, [job.id])
})

test('an input merged with a second request, or a nested tool reply, never becomes an editable result', async () => {
  for (const merged of [true, false]) {
    const f = fixture()
    await f.api.handle(job)
    const scope = { kind: 'turn', turnId: 't' }
    const parts = [...f.sent().input]
    if (merged) parts.push({ type: 'text', text: 'another task' })
    f.sdk.threads.events.list = async ({ beforeSeq }) =>
      beforeSeq
        ? [
            {
              seq: 3,
              type: 'item/completed',
              scope,
              data: { item: { type: 'agentMessage', text: 'secret', parentToolCallId: merged ? null : 'tool' } },
            },
          ]
        : [
            { seq: 4, type: 'turn/completed', scope, data: { status: 'completed' } },
            { seq: 2, type: 'turn/input/accepted', scope, data: { clientRequestId: 'r' } },
            {
              seq: 1,
              type: 'client/turn/requested',
              scope: { kind: 'thread' },
              data: { requestId: 'r', input: parts },
            },
          ]
    assert.deepEqual(await f.api.handle({ op: 'result', id: job.id }), { ok: true, threadId: 'thread1', state: 'open' })
  }
})

test('server enforces the cumulative size of PNGs before the first upload', async () => {
  const f = fixture()
  const sample = Buffer.from(png, 'base64')
  const large = Buffer.concat([sample.subarray(0, 40), Buffer.alloc(3 * 1024 * 1024), sample.subarray(40)]).toString(
    'base64',
  )
  assert.equal((await f.api.handle({ ...job, images: Array(6).fill(large) })).code, 'invalid')
  assert.deepEqual(f.calls, [])
})

test('dispatch may precede turn start, only cancellation of the exact row ends the wait', async () => {
  for (const outcome of ['cancelled', 'dispatched']) {
    const f = fixture()
    const listeners = new Map<string, (payload: any) => void>()
    f.api.connect({ on: (name: string, handler: any) => listeners.set(name, handler) } as any, () => {})
    await f.api.handle({ ...job, threadId: 'thread1' })
    const poll = () => f.api.handle({ op: 'result', id: job.id })
    const entry = { threadId: 'thread1', id: 'row1' }
    f.thread.status = 'active'
    listeners.get('message.cancelled')!({ entry: { ...entry, id: 'other' } })
    assert.equal((await poll()).state, 'queued')
    listeners.get('message.' + outcome)!({ entry })
    if (outcome === 'dispatched') {
      f.thread.status = 'idle'
      assert.equal((await poll()).state, 'working')
      listeners.get('thread.active')!({ thread: f.thread })
      assert.equal((await poll()).state, 'open')
    } else assert.equal((await poll()).state, 'cancelled')
  }
})

test('only Sol, Astra and Opus are offered in that order, rechecked against the actual thread provider',async()=>{
  const f=fixture()
  f.sdk.providers.list=async()=>[{id:'claude-code',displayName:'Claude Code',available:true},{id:'codex',displayName:'Codex',available:true}]
  f.sdk.providers.models=async({providerId})=>({models:(providerId==='codex'?
    ['gpt-6.3-astra','unrelated','gpt-6.2-sol','claude-opus-5-5']:['claude-sonnet-5-5','claude-opus-5-5']).map(id=>({
    id,model:id,displayName:id,supportedReasoningEfforts:[{reasoningEffort:'high'}],defaultReasoningEffort:'high',isDefault:id==='unrelated'
  }))})
  const base={op:'catalog',projectId:'inbox'}
  assert.deepEqual((await f.api.handle(base)).models?.map(m=>m.id),['gpt-6.2-sol','gpt-6.3-astra','claude-opus-5-5'])
  f.thread.providerId='claude-code'
  assert.deepEqual((await f.api.handle({...base,threadId:'thread1'})).models?.map(m=>m.id),['claude-opus-5-5'])
  assert.equal((await f.api.handle({...job,model:'unrelated'})).code,'model')
  assert.deepEqual(f.calls,[])
})
