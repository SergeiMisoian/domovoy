// The undo ledger (8 s TTL, single-use, unguessable) and the runtime session in kv (quiet ends by itself).
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { SessionStore, hhmm, nextMorning, quietEnd } from '../../src/actions/session.ts'
import { UNDO_TTL_MS, UndoLedger } from '../../src/actions/undo.ts'
import { manualTimers, memoryKv } from './support.ts'

describe('UndoLedger', () => {
  it('returns the inverse once within 8 s; expired tokens say so; unknown tokens are not found', () => {
    const timers = manualTimers()
    const ledger = new UndoLedger(timers)
    const a = ledger.put({ kind: 'markRead', threadIds: ['t1'] })
    const b = ledger.put({ kind: 'archive', rootId: 'r', threadIds: ['r', 'c'] })
    assert.notEqual(a, b)
    assert.match(a, /^undo_[0-9a-f]{24}$/)
    timers.advance(UNDO_TTL_MS - 1)
    assert.deepEqual(ledger.take(a), { ok: true, entry: { kind: 'markRead', threadIds: ['t1'] } })
    assert.deepEqual(ledger.take(a), { ok: false, reason: 'not_found' })
    timers.advance(2)
    assert.deepEqual(ledger.take(b), { ok: false, reason: 'expired' })
    assert.deepEqual(ledger.take('undo_nope'), { ok: false, reason: 'not_found' })
  })

  it('forgets expired entries and caps its size', () => {
    const timers = manualTimers()
    const ledger = new UndoLedger(timers)
    for (let i = 0; i < 100; i += 1) ledger.put({ kind: 'markRead', threadIds: [`t${i}`] })
    assert.equal(ledger.size(), 64)
    timers.advance(UNDO_TTL_MS * 2 + 1)
    assert.equal(ledger.size(), 0)
  })
})

describe('SessionStore', () => {
  it('keeps quietUntil / presenting / pinned as separate kv keys and notifies on change', async () => {
    const timers = manualTimers(Date.UTC(2026, 11, 11, 15, 0))
    const kv = memoryKv()
    const store = new SessionStore(kv, timers)
    const seen: unknown[] = []
    store.onChange((s) => seen.push(s))
    await store.load()
    await store.update({ presenting: true })
    await store.update({ presenting: true })
    await store.update({ pinned: true })
    assert.deepEqual([...kv.data.entries()], [['presenting', true], ['pinned', true]])
    assert.equal(seen.length, 2, 'no event without a change')
  })

  it('ends Тишина by itself when quietUntil passes (the model sees the end → digest)', async () => {
    const start = Date.UTC(2026, 11, 11, 15, 0)
    const timers = manualTimers(start)
    const kv = memoryKv()
    const store = new SessionStore(kv, timers)
    await store.load()
    const seen: Array<string | null> = []
    store.onChange((s) => seen.push(s.quietUntil))
    const { until } = await store.setQuiet('1h')
    assert.equal(until, start + 3_600_000)
    timers.advance(3_600_000)
    await new Promise((resolve) => setImmediate(resolve))
    assert.deepEqual(seen, [new Date(start + 3_600_000).toISOString(), null])
    assert.equal(kv.data.get('quietUntil'), null)
  })

  it('drops an expired quietUntil on load and restores a future one', async () => {
    const now = Date.UTC(2026, 11, 11, 15, 0)
    const kv = memoryKv()
    kv.data.set('quietUntil', new Date(now - 1).toISOString())
    kv.data.set('presenting', true)
    const store = new SessionStore(kv, manualTimers(now))
    assert.deepEqual(await store.load(), { quietUntil: null, presenting: true, pinned: false })
    kv.data.set('quietUntil', new Date(now + 60_000).toISOString())
    const again = new SessionStore(kv, manualTimers(now))
    assert.equal((await again.load()).quietUntil, new Date(now + 60_000).toISOString())
    again.dispose()
  })

  it('«до утра» is 09:00 local next morning (today before 09:00)', () => {
    const evening = new Date(2026, 11, 11, 22, 30).getTime()
    assert.equal(nextMorning(evening), new Date(2026, 11, 12, 9, 0).getTime())
    const early = new Date(2026, 11, 11, 7, 0).getTime()
    assert.equal(nextMorning(early), new Date(2026, 11, 11, 9, 0).getTime())
    assert.equal(hhmm(nextMorning(evening)), '09:00')
    assert.equal(quietEnd('off', evening), null)
  })
})
