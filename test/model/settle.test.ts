// SPEC §10.4 completion settle: 2.5 s, root + every descendant (hidden too), cancel on active / read / new child,
// unknown → silent, once per settle key; and the 30 s stall tick that only runs while something is active.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { SETTLE_MS, SettleWatcher, settleVerdict, type SettleRow, type Verdict } from '../../src/model/settle.ts'
import { STALL_TICK_MS, StallTicker } from '../../src/model/stall.ts'
import { NOW, makeRow, unread } from '../support/fixtures.ts'
import { FakeTimers } from './_clock.ts'

function watcher(verdict: () => { verdict: Verdict; key: string | null }, looks = () => true) {
  const timers = new FakeTimers()
  const settled: string[] = []
  const verified: string[] = []
  const w = new SettleWatcher({
    timers,
    looksSettled: looks,
    verify: async (rootId) => {
      verified.push(rootId)
      return verdict()
    },
    settled: (rootId, key) => settled.push(`${rootId}@${key}`),
  })
  return { timers, w, settled, verified }
}

describe('SettleWatcher', () => {
  it('announces after 2.5 s when bb confirms, once per settle key', async () => {
    const { timers, w, settled } = watcher(() => ({ verdict: 'settled', key: 'k1' }))
    w.completed('root')
    await timers.advance(SETTLE_MS - 1)
    assert.deepEqual(settled, [])
    await timers.advance(1)
    assert.deepEqual(settled, ['root@k1'])
    w.completed('root')
    await timers.advance(SETTLE_MS)
    assert.deepEqual(settled, ['root@k1'], 'same key never fires twice')
  })

  it('a member going active, a new child or a read of the root cancels the timer', async () => {
    const { timers, w, settled, verified } = watcher(() => ({ verdict: 'settled', key: 'k' }))
    w.completed('root')
    await timers.advance(1_000)
    w.cancel('root')
    await timers.advance(SETTLE_MS)
    assert.deepEqual(verified, [])
    assert.deepEqual(settled, [])
    assert.equal(w.stats.cancelled, 1)
  })

  it('another completion re-arms (the last member settles the family)', async () => {
    const { timers, w, verified } = watcher(() => ({ verdict: 'busy', key: 'k' }))
    w.completed('root')
    await timers.advance(2_000)
    w.completed('root')
    await timers.advance(2_000)
    assert.deepEqual(verified, [])
    await timers.advance(500)
    assert.deepEqual(verified, ['root'])
  })

  it('unknown (a read failed or timed out) and busy stay silent', async () => {
    for (const verdict of ['unknown', 'busy'] as const) {
      const { timers, w, settled } = watcher(() => ({ verdict, key: verdict === 'unknown' ? null : 'k' }))
      w.completed('root')
      await timers.advance(SETTLE_MS)
      assert.deepEqual(settled, [], verdict)
    }
  })

  it('does not arm while the family still looks busy in memory', async () => {
    const { timers, w, verified } = watcher(() => ({ verdict: 'settled', key: 'k' }), () => false)
    w.completed('root')
    await timers.advance(SETTLE_MS * 2)
    assert.deepEqual(verified, [])
  })
})

describe('settleVerdict', () => {
  const row = (id: string, overrides: Parameters<typeof makeRow>[1] = {}): SettleRow => makeRow(id, overrides)
  const root = unread(makeRow('root'))

  it('settled: root idle + unread, every member idle or errored, nothing queued / pending / in the background', () => {
    assert.equal(settleVerdict('root', ['c1', 'c2'], [root, row('c1'), row('c2', { displayStatus: 'error' })]), 'settled')
  })

  it('busy: any member live, queued, waiting for you or with background work (hidden workers included)', () => {
    assert.equal(settleVerdict('root', ['w'], [root, row('w', { visibility: 'hidden', displayStatus: 'active' })]), 'busy')
    assert.equal(settleVerdict('root', ['c'], [root, row('c', { displayStatus: 'pending' })]), 'busy')
    assert.equal(settleVerdict('root', ['c'], [root, row('c', { hasPendingInteraction: true })]), 'busy')
    assert.equal(settleVerdict('root', ['c'], [root, row('c', { queuedWork: 'waiting' })]), 'busy')
    assert.equal(settleVerdict('root', ['c'], [root, row('c', { activity: { activeWorkflowCount: 1 } })]), 'busy')
    assert.equal(settleVerdict('root', [], [{ ...root, lastReadAt: NOW }]), 'busy', 'root already read')
    assert.equal(settleVerdict('root', [], [unread(makeRow('root', { displayStatus: 'error' }))]), 'busy', 'root failed')
  })

  it('unknown when the root row is missing; a vanished member no longer blocks', () => {
    assert.equal(settleVerdict('root', [], []), 'unknown')
    assert.equal(settleVerdict('root', ['gone'], [root]), 'settled')
  })
})

describe('StallTicker', () => {
  it('ticks every 30 s only while something is active, no timer otherwise', async () => {
    const timers = new FakeTimers()
    let ticks = 0
    const ticker = new StallTicker(timers, () => (ticks += 1))
    ticker.update(false)
    assert.equal(timers.pending, 0)
    ticker.update(true)
    await timers.advance(STALL_TICK_MS)
    assert.equal(ticks, 1)
    ticker.update(true)
    await timers.advance(STALL_TICK_MS)
    assert.equal(ticks, 2)
    ticker.update(false)
    await timers.advance(STALL_TICK_MS * 3)
    assert.equal(ticks, 2)
    assert.equal(timers.pending, 0)
  })
})
