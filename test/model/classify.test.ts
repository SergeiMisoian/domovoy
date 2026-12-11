// SPEC §6.1 thread classification (first match wins), §6.2 family state rules and lanes.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import {
  allLiveStalled,
  classifyThread,
  familyLane,
  familyState,
  isUnread,
  STATE_ORDER,
  type ClassifyInput,
} from '../../src/model/classify.ts'
import { NOW, makeRow, type RowOverrides } from '../support/fixtures.ts'

const STALL = 8 * 60_000

function input(overrides: RowOverrides = {}, extra: Partial<Omit<ClassifyInput, 'row'>> = {}): ClassifyInput {
  return {
    row: makeRow('thr', overrides),
    requests: 0,
    lastSettle: null,
    retryQueued: false,
    lastItemAt: NOW,
    now: NOW,
    stallMs: STALL,
    ...extra,
  }
}

const unreadRow = { lastReadAt: null } as const

describe('unread (bb rule)', () => {
  it('is unread when never read or read before the latest attention', () => {
    assert.equal(isUnread({ lastReadAt: null, latestAttentionAt: 5 }), true)
    assert.equal(isUnread({ lastReadAt: 4, latestAttentionAt: 5 }), true)
    assert.equal(isUnread({ lastReadAt: 5, latestAttentionAt: 5 }), false)
    assert.equal(isUnread({ lastReadAt: 6, latestAttentionAt: 5 }), false)
  })
})

describe('classifyThread ladder (SPEC §6.1)', () => {
  it('needs beats everything (normalised requests exist)', () => {
    assert.equal(classifyThread(input({ displayStatus: 'error', ...unreadRow }, { requests: 1 })), 'needs')
    assert.equal(classifyThread(input({ displayStatus: 'active' }, { requests: 2 })), 'needs')
    // hasPendingInteraction alone (not yet normalised) is not needs
    assert.equal(classifyThread(input({ hasPendingInteraction: true })), 'idle')
  })

  it('failed: error display or last settle failed, unread, no retry queued', () => {
    assert.equal(classifyThread(input({ displayStatus: 'error', ...unreadRow })), 'failed')
    assert.equal(classifyThread(input({ ...unreadRow }, { lastSettle: 'failed' })), 'failed')
    assert.equal(classifyThread(input({ displayStatus: 'error', ...unreadRow }, { retryQueued: true })), 'idle')
    assert.equal(classifyThread(input({ displayStatus: 'error' })), 'idle', 'read failure is idle')
  })

  it('queued: pending, provisioning, waiting-for-host', () => {
    for (const displayStatus of ['pending', 'provisioning', 'waiting-for-host'] as const) {
      assert.equal(classifyThread(input({ displayStatus })), 'queued', displayStatus)
    }
  })

  it('stalled: active, silent ≥ stallMinutes and no activity at all', () => {
    const silent = { lastItemAt: NOW - STALL }
    assert.equal(classifyThread(input({ displayStatus: 'active' }, silent)), 'stalled')
    assert.equal(classifyThread(input({ displayStatus: 'active' }, { lastItemAt: NOW - STALL + 1 })), 'running')
    assert.equal(
      classifyThread(input({ displayStatus: 'active', activity: { activeBackgroundCommandCount: 1 } }, silent)),
      'running',
      'any activity.* > 0 is never stalled',
    )
  })

  it('running: active / starting / stopping, idle with activity, queued messages waiting', () => {
    for (const displayStatus of ['active', 'starting', 'stopping'] as const) {
      assert.equal(classifyThread(input({ displayStatus })), 'running', displayStatus)
    }
    assert.equal(classifyThread(input({ ...unreadRow, activity: { activeWorkflowCount: 1 } })), 'running')
    assert.equal(classifyThread(input({ ...unreadRow, activity: { activeBackgroundAgentCount: 1 } })), 'running')
    assert.equal(classifyThread(input({ ...unreadRow, queuedWork: 'waiting' })), 'running')
  })

  it('done: idle, settled, unread; idle otherwise', () => {
    assert.equal(classifyThread(input({ ...unreadRow })), 'done')
    assert.equal(classifyThread(input()), 'idle')
  })
})

describe('familyState (SPEC §6.2)', () => {
  it('orders needs > failed > stalled > running > queued > done > idle', () => {
    assert.deepEqual(STATE_ORDER, ['needs', 'failed', 'stalled', 'running', 'queued', 'done', 'idle'])
    assert.equal(familyState({ root: 'running', descendants: ['needs'], children: ['needs'] }), 'needs')
    assert.equal(familyState({ root: 'failed', descendants: ['running'], children: ['running'] }), 'failed')
    assert.equal(familyState({ root: 'idle', descendants: ['running', 'queued'], children: ['running', 'queued'] }), 'running')
    assert.equal(familyState({ root: 'idle', descendants: ['queued', 'done'], children: ['queued', 'done'] }), 'queued')
    assert.equal(familyState({ root: 'done', descendants: ['done', 'idle'], children: ['done', 'idle'] }), 'done')
    assert.equal(familyState({ root: 'idle', descendants: ['done'], children: ['done'] }), 'idle')
  })

  it('a partial child failure is silent: the family follows the rest (done / running)', () => {
    assert.equal(familyState({ root: 'done', descendants: ['done', 'failed'], children: ['done', 'failed'] }), 'done')
    assert.equal(familyState({ root: 'idle', descendants: ['running', 'failed'], children: ['running', 'failed'] }), 'running')
  })

  it('every child failed while the root is idle → failed; not while the root runs', () => {
    assert.equal(familyState({ root: 'idle', descendants: ['failed', 'failed'], children: ['failed', 'failed'] }), 'failed')
    assert.equal(familyState({ root: 'done', descendants: ['failed'], children: ['failed'] }), 'failed')
    assert.equal(familyState({ root: 'running', descendants: ['failed'], children: ['failed'] }), 'running')
  })

  it('stalled only if every running member is stalled', () => {
    assert.equal(familyState({ root: 'idle', descendants: ['stalled', 'stalled'], children: ['stalled', 'stalled'] }), 'stalled')
    assert.equal(familyState({ root: 'idle', descendants: ['stalled', 'running'], children: ['stalled', 'running'] }), 'running')
    assert.equal(familyState({ root: 'stalled', descendants: ['queued'], children: ['queued'] }), 'stalled')
    assert.equal(allLiveStalled(['stalled', 'queued', 'done']), true)
    assert.equal(allLiveStalled(['stalled', 'running']), false)
    assert.equal(allLiveStalled(['queued']), false)
  })

  it('quiet completion: never done while any member is busy (any depth)', () => {
    assert.equal(familyState({ root: 'done', descendants: ['done', 'running'], children: ['done'] }), 'running')
    assert.equal(familyState({ root: 'done', descendants: ['queued'], children: ['queued'] }), 'queued')
  })
})

describe('familyLane (contract Family.lane)', () => {
  it('failed → needs; any live member → working (also with a hoisted request); request-only → needs', () => {
    assert.equal(familyLane('failed', ['failed', 'running']), 'needs')
    assert.equal(familyLane('needs', ['idle', 'running', 'needs']), 'working')
    assert.equal(familyLane('needs', ['needs']), 'needs')
    assert.equal(familyLane('needs', ['done', 'needs']), 'needs')
    assert.equal(familyLane('queued', ['idle', 'queued']), 'working')
    assert.equal(familyLane('stalled', ['stalled']), 'working')
    assert.equal(familyLane('done', ['done', 'done']), 'done')
    assert.equal(familyLane('idle', ['idle']), 'idle')
  })
})
