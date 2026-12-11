// Derivation rules: state ladder, quiet completion, roll-up, tags, unread, visibility,
// counts, "doing now", previews and error text.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import type { NotchThread } from '../../src/model/v0-types.ts'
import {
  activityFromItem,
  compareThreads,
  contextPercent,
  countThreads,
  currentActivity,
  deriveFamilies,
  errorFromEvents,
  isUnread,
  parseTitle,
  previewText,
  providerLabel,
  visibleIds,
} from '../../src/model/derive.ts'
import type { ListRow } from '../../src/shared/sdk-types.ts'
import { NOW, itemEvent, makeRow, unread } from '../support/fixtures.ts'

function families(rows: ListRow[], pending: Record<string, number> = {}) {
  return deriveFamilies(new Map(rows.map((row) => [row.id, row])), new Map(Object.entries(pending)))
}
function stateOf(rows: ListRow[], id: string, pending: Record<string, number> = {}) {
  return families(rows, pending).get(id)?.state
}

describe('parseTitle', () => {
  it('splits "tag: Title" and lowercases the tag', () => {
    assert.deepEqual(parseTitle('ops: Reschedule overdue Asana tasks'), { tag: 'ops', title: 'Reschedule overdue Asana tasks' })
    assert.deepEqual(parseTitle('Feat:  Add notch'), { tag: 'feat', title: 'Add notch' })
    assert.deepEqual(parseTitle('ресёрч: Сравнить чёлки'), { tag: 'ресёрч', title: 'Сравнить чёлки' })
  })
  it('leaves titles without a tag alone', () => {
    assert.deepEqual(parseTitle('Fix the flaky test'), { tag: null, title: 'Fix the flaky test' })
    assert.deepEqual(parseTitle('see https://example.com'), { tag: null, title: 'see https://example.com' })
    assert.deepEqual(parseTitle('http://example.com: down'), { tag: null, title: 'http://example.com: down' })
    assert.deepEqual(parseTitle('two words: no tag'), { tag: null, title: 'two words: no tag' })
  })
  it('falls back to titleFallback, then a localised placeholder', () => {
    assert.deepEqual(parseTitle(null, 'docs: Write README'), { tag: 'docs', title: 'Write README' })
    assert.deepEqual(parseTitle('  ', null, 'ru'), { tag: null, title: 'Без названия' })
    assert.deepEqual(parseTitle(null, null, 'en'), { tag: null, title: 'Untitled' })
  })
})

describe('unread', () => {
  it('is unread when never read or read before the latest attention', () => {
    assert.equal(isUnread({ lastReadAt: null, latestAttentionAt: 5 }), true)
    assert.equal(isUnread({ lastReadAt: 4, latestAttentionAt: 5 }), true)
    assert.equal(isUnread({ lastReadAt: 5, latestAttentionAt: 5 }), false)
    assert.equal(isUnread({ lastReadAt: 6, latestAttentionAt: 5 }), false)
  })
})

describe('state ladder', () => {
  it('needs beats everything', () => {
    const row = unread(makeRow('a', { displayStatus: 'error', hasPendingInteraction: true }))
    assert.equal(stateOf([row], 'a'), 'needs')
    assert.equal(stateOf([makeRow('a')], 'a', { a: 1 }), 'needs')
  })
  it('unread error beats done and running; read error is idle', () => {
    assert.equal(stateOf([unread(makeRow('a', { displayStatus: 'error' }))], 'a'), 'error')
    assert.equal(stateOf([makeRow('a', { displayStatus: 'error' })], 'a'), 'idle')
    const child = makeRow('c', { displayStatus: 'active', parentThreadId: 'a' })
    assert.equal(stateOf([unread(makeRow('a', { displayStatus: 'error' })), child], 'a'), 'error')
  })
  it('done = idle + unread + nothing busy', () => {
    assert.equal(stateOf([unread(makeRow('a'))], 'a'), 'done')
    assert.equal(stateOf([makeRow('a')], 'a'), 'idle')
  })
  it('running for active/starting/stopping/provisioning', () => {
    for (const displayStatus of ['active', 'starting', 'stopping', 'provisioning'] as const) {
      assert.equal(stateOf([makeRow('a', { displayStatus })], 'a'), 'running', displayStatus)
      assert.equal(stateOf([unread(makeRow('a', { displayStatus }))], 'a'), 'running', `${displayStatus} unread`)
    }
  })
  it('queued for pending / waiting-for-host / queued messages', () => {
    assert.equal(stateOf([makeRow('a', { displayStatus: 'pending' })], 'a'), 'queued')
    assert.equal(stateOf([makeRow('a', { displayStatus: 'waiting-for-host' })], 'a'), 'queued')
    assert.equal(stateOf([makeRow('a', { queuedWork: 'waiting' })], 'a'), 'queued')
  })
  it('ranks needs > error > done > running > queued > idle', () => {
    const order = ['idle', 'queued', 'running', 'done', 'error', 'needs'] as const
    const threads = order.map((state, i) => ({ id: state, state, latestAttentionAt: i }) as NotchThread)
    assert.deepEqual(
      threads.sort(compareThreads).map((t) => t.state),
      ['needs', 'error', 'done', 'running', 'queued', 'idle'],
    )
  })
})

describe('quiet completion', () => {
  it('is not done while background work runs (reads as running)', () => {
    for (const key of ['activeBackgroundAgentCount', 'activeBackgroundCommandCount', 'activeWorkflowCount', 'activePlanModeCount'] as const) {
      assert.equal(stateOf([unread(makeRow('a', { activity: { [key]: 1 } }))], 'a'), 'running', key)
    }
  })
  it('is not done while a queued message waits (reads as queued)', () => {
    assert.equal(stateOf([unread(makeRow('a', { queuedWork: 'waiting' }))], 'a'), 'queued')
  })
  it('is not done while any descendant is busy, at any depth', () => {
    const root = unread(makeRow('root'))
    const child = makeRow('child', { parentThreadId: 'root' })
    const grandchild = makeRow('grand', { parentThreadId: 'child', displayStatus: 'active' })
    assert.equal(stateOf([root, child, grandchild], 'root'), 'running')
    assert.equal(stateOf([root, child, grandchild], 'child'), 'running')
    // A child waiting for the user also holds the parent.
    assert.equal(stateOf([root, makeRow('child', { parentThreadId: 'root', hasPendingInteraction: true })], 'root'), 'running')
    // A queued child holds it too.
    assert.equal(stateOf([root, makeRow('child', { parentThreadId: 'root', displayStatus: 'pending' })], 'root'), 'running')
  })
  it('becomes done once every descendant settled (finished or failed)', () => {
    const root = unread(makeRow('root'))
    const done = unread(makeRow('c1', { parentThreadId: 'root' }))
    const failed = unread(makeRow('c2', { parentThreadId: 'root', displayStatus: 'error' }))
    assert.equal(stateOf([root, done, failed], 'root'), 'done')
  })
})

describe('family roll-up', () => {
  const rows = [
    makeRow('root', { displayStatus: 'active' }),
    makeRow('c1', { parentThreadId: 'root', displayStatus: 'active' }),
    makeRow('c2', { parentThreadId: 'root', hasPendingInteraction: true }),
    unread(makeRow('c3', { parentThreadId: 'root', displayStatus: 'error' })),
    makeRow('c4', { parentThreadId: 'root', displayStatus: 'error' }),
    unread(makeRow('c5', { parentThreadId: 'root' })),
    makeRow('g1', { parentThreadId: 'c5' }),
    makeRow('g2', { parentThreadId: 'c1', displayStatus: 'pending' }),
    makeRow('orphan', { parentThreadId: 'archived_parent' }),
  ]
  const fam = families(rows)
  it('counts all descendants in disjoint buckets', () => {
    assert.deepEqual(fam.get('root')?.children, { total: 7, running: 2, needs: 1, error: 2, done: 2 })
    assert.deepEqual(fam.get('c1')?.children, { total: 1, running: 1, needs: 0, error: 0, done: 0 })
    assert.deepEqual(fam.get('g1')?.children, { total: 0, running: 0, needs: 0, error: 0, done: 0 })
  })
  it('computes rootId and depth', () => {
    assert.equal(fam.get('root')?.rootId, 'root')
    assert.equal(fam.get('root')?.depth, 0)
    assert.equal(fam.get('g1')?.rootId, 'root')
    assert.equal(fam.get('g1')?.depth, 2)
    assert.deepEqual(new Set(fam.get('root')?.descendantIds), new Set(['c1', 'c2', 'c3', 'c4', 'c5', 'g1', 'g2']))
  })
  it('treats a child of an unknown (archived/hidden) parent as a root', () => {
    assert.equal(fam.get('orphan')?.rootId, 'orphan')
    assert.equal(fam.get('orphan')?.depth, 0)
  })
  it('survives a parent cycle', () => {
    const cyc = families([makeRow('x', { parentThreadId: 'y' }), makeRow('y', { parentThreadId: 'x' })])
    assert.ok(cyc.get('x'))
    assert.ok(cyc.get('y'))
  })
})

describe('visibility', () => {
  const thread = (id: string, state: NotchThread['state'], ageHours: number, extra: Partial<NotchThread> = {}) =>
    ({
      id,
      state,
      pinned: false,
      parentId: null,
      updatedAt: NOW - ageHours * 3_600_000,
      latestAttentionAt: NOW - ageHours * 3_600_000,
      ...extra,
    }) as NotchThread
  it('drops idle+read threads older than the window unless pinned; keeps families whole', () => {
    const threads = new Map(
      [
        thread('fresh-idle', 'idle', 2),
        thread('old-idle', 'idle', 30),
        thread('old-pinned', 'idle', 300, { pinned: true }),
        thread('old-running', 'running', 300),
        thread('old-parent', 'idle', 300),
        thread('old-child-done', 'done', 300, { parentId: 'old-parent' }),
      ].map((t) => [t.id, t]),
    )
    const visible = visibleIds(threads, NOW, 24)
    assert.deepEqual([...visible].sort(), ['fresh-idle', 'old-child-done', 'old-parent', 'old-pinned', 'old-running'])
    assert.equal(visibleIds(threads, NOW, 0).has('fresh-idle'), false)
  })
})

describe('counts', () => {
  it('counts needs/error per thread and done/running/queued per family root', () => {
    const counts = countThreads([
      { state: 'needs', depth: 1 },
      { state: 'needs', depth: 0 },
      { state: 'error', depth: 2 },
      { state: 'done', depth: 0 },
      { state: 'done', depth: 1 },
      { state: 'running', depth: 0 },
      { state: 'running', depth: 1 },
      { state: 'queued', depth: 0 },
      { state: 'idle', depth: 0 },
    ])
    assert.deepEqual(counts, { needs: 2, error: 1, done: 1, running: 1, queued: 1 })
  })
})

describe('doing now', () => {
  it('maps item types to kinds and raw subjects', () => {
    const cases: Array<[Record<string, unknown>, string, string]> = [
      [{ type: 'reasoning' }, 'thinking', ''],
      [{ type: 'agentMessage' }, 'writing', ''],
      [{ type: 'fileChange', changes: [{ path: '/repo/src/x.ts' }, { path: '/repo/y.ts' }] }, 'editing', 'src/x.ts +1'],
      [{ type: 'commandExecution', command: 'npm   test\n -- --watch' }, 'command', 'npm test -- --watch'],
      [{ type: 'fileRead', path: '/repo/README.md' }, 'reading', 'README.md'],
      [{ type: 'search', query: 'notch geometry' }, 'searching', 'notch geometry'],
      [{ type: 'webSearch', queries: ['swift notch'] }, 'web', 'swift notch'],
      [{ type: 'webFetch', url: 'https://developer.apple.com/docs/x' }, 'web', 'developer.apple.com'],
      [{ type: 'toolCall', server: 'asana', tool: 'search_tasks' }, 'tool', 'asana · search_tasks'],
      [{ type: 'toolCall', tool: 'mcp__google_calendar__search_events' }, 'tool', 'google_calendar · search_events'],
      [{ type: 'delegation', label: 'Research the SDK' }, 'delegating', 'Research the SDK'],
      [{ type: 'backgroundTask', description: 'npm run build' }, 'waiting', 'npm run build'],
      [{ type: 'planSteps', steps: [{ step: 'a', status: 'completed' }, { step: 'b', status: 'active' }] }, 'planning', 'b'],
      [{ type: 'somethingNew' }, 'other', 'somethingNew'],
    ]
    for (const [item, kind, subject] of cases) {
      assert.deepEqual(activityFromItem(item, '/repo'), { kind, subject }, String(item.type))
    }
    assert.equal(activityFromItem({ type: 'userMessage' }), null)
  })
  it('picks the newest started item that has not completed', () => {
    const events = [
      itemEvent('item/started', { type: 'commandExecution', id: 'i1', command: 'ls' }, NOW - 5_000),
      itemEvent('item/completed', { type: 'commandExecution', id: 'i1', command: 'ls' }, NOW - 4_000),
      itemEvent('item/started', { type: 'fileChange', id: 'i2', changes: [{ path: 'a.ts' }] }, NOW - 3_000),
      itemEvent('item/started', { type: 'reasoning', id: 'i3' }, NOW - 2_000),
      itemEvent('item/completed', { type: 'reasoning', id: 'i3' }, NOW - 1_000),
    ]
    assert.deepEqual(currentActivity(events), { kind: 'editing', subject: 'a.ts', since: NOW - 3_000 })
  })
  it('reports thinking between items and null without events', () => {
    const events = [
      itemEvent('item/started', { type: 'reasoning', id: 'i3' }, NOW - 2_000),
      itemEvent('item/completed', { type: 'reasoning', id: 'i3' }, NOW - 1_000),
    ]
    assert.deepEqual(currentActivity(events), { kind: 'thinking', subject: '', since: NOW - 1_000 })
    assert.equal(currentActivity([]), null)
  })
})

describe('preview and error text', () => {
  it('takes the first prose paragraph, strips markdown, caps at 280 chars', () => {
    const text = '## Итог\n\n**Готово**: перенёс [3 задачи](https://x) в `Asana`.\n\n- деталь\n\n```ts\ncode\n```'
    assert.equal(previewText(text), 'Готово: перенёс 3 задачи в Asana.')
    const long = 'слово '.repeat(100)
    const preview = previewText(long) ?? ''
    assert.ok(preview.length <= 280)
    assert.ok(preview.endsWith('…'))
    assert.equal(previewText(null), null)
    assert.equal(previewText('```\nonly code\n```'), null)
  })
  it('reads the newest failure message', () => {
    const events = [
      { type: 'system/error', createdAt: 1, data: { message: 'old' } },
      { type: 'turn/completed', createdAt: 3, data: { status: 'failed', error: { message: 'Rate limit reached' } } },
      { type: 'turn/completed', createdAt: 2, data: { status: 'completed' } },
    ]
    assert.equal(errorFromEvents(events), 'Rate limit reached')
    assert.equal(errorFromEvents([]), null)
  })
})

describe('labels', () => {
  it('uses provider display names, then known ids, then a readable id', () => {
    assert.equal(providerLabel('codex', new Map([['codex', 'OpenAI Codex']])), 'OpenAI Codex')
    assert.equal(providerLabel('claude-code', new Map()), 'Claude')
    assert.equal(providerLabel('acp-open-code', new Map()), 'Open Code')
  })
  it('computes context percent', () => {
    assert.equal(contextPercent({ usedTokens: 374_966, modelContextWindow: 1_000_000 }), 37)
    assert.equal(contextPercent({ usedTokens: 10, modelContextWindow: 0 }), null)
    assert.equal(contextPercent(null), null)
  })
})
