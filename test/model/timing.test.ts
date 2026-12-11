// Coalescing (≤ 10 msgs/s per key), throttling and the alert settle rules, on fake timers.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { AlertTracker, DONE_SETTLE_MS, ERROR_SETTLE_MS, type ObservedThread } from '../../src/model/alerts.ts'
import type { AlertEvent, RowState } from '../../src/model/v0-types.ts'
import { Coalescer, KeyedThrottle, type Timers } from '../../src/shared/schedule.ts'

class FakeTimers implements Timers {
  time = 0
  private nextId = 1
  private readonly tasks = new Map<number, { at: number; fn: () => void }>()
  now(): number {
    return this.time
  }
  setTimeout(fn: () => void, ms: number): unknown {
    const id = this.nextId++
    this.tasks.set(id, { at: this.time + ms, fn })
    return id
  }
  clearTimeout(handle: unknown): void {
    this.tasks.delete(handle as number)
  }
  /** Advances time, running due timers in order. */
  async advance(ms: number): Promise<void> {
    const target = this.time + ms
    for (;;) {
      const due = [...this.tasks.entries()].filter(([, t]) => t.at <= target).sort((a, b) => a[1].at - b[1].at)[0]
      if (due === undefined) break
      this.tasks.delete(due[0])
      this.time = due[1].at
      due[1].fn()
      await Promise.resolve()
      await new Promise((resolve) => setImmediate(resolve))
    }
    this.time = target
    await new Promise((resolve) => setImmediate(resolve))
  }
}

describe('Coalescer', () => {
  it('sends the first message at once and only the newest per 100 ms window', async () => {
    const timers = new FakeTimers()
    const sent: Array<{ at: number; value: string }> = []
    const coalescer = new Coalescer<string>((value) => sent.push({ at: timers.now(), value }), 100, timers)
    for (let i = 0; i < 50; i += 1) {
      coalescer.push('t:a', `a${i}`)
      await timers.advance(10) // 100 updates per second
    }
    await timers.advance(200)
    // 500 ms of updates → at most one message per 100 ms window (+ the trailing one).
    assert.ok(sent.length <= 7, `sent ${sent.length}`)
    assert.equal(sent[0]?.value, 'a0')
    assert.equal(sent.at(-1)?.value, 'a49')
    for (let i = 1; i < sent.length; i += 1) {
      assert.ok((sent[i]?.at ?? 0) - (sent[i - 1]?.at ?? 0) >= 100, 'spacing ≥ 100 ms')
    }
  })
  it('keeps keys independent and never delays unkeyed messages', async () => {
    const timers = new FakeTimers()
    const sent: string[] = []
    const coalescer = new Coalescer<string>((value) => sent.push(value), 100, timers)
    coalescer.push('t:a', 'a1')
    coalescer.push('t:a', 'a2')
    coalescer.push('t:b', 'b1')
    coalescer.push(null, 'alert')
    assert.deepEqual(sent, ['a1', 'b1', 'alert'])
    coalescer.flush()
    assert.deepEqual(sent, ['a1', 'b1', 'alert', 'a2'])
  })
})

describe('KeyedThrottle', () => {
  it('runs at most once per interval per key, with one trailing run', async () => {
    const timers = new FakeTimers()
    const throttle = new KeyedThrottle(timers)
    let runs = 0
    for (let i = 0; i < 10; i += 1) {
      throttle.request('now:a', 700, () => {
        runs += 1
      })
      await timers.advance(50)
    }
    assert.equal(runs, 1)
    await timers.advance(700)
    assert.equal(runs, 2)
    await timers.advance(2_000)
    assert.equal(runs, 2)
  })
})

function observed(entries: Array<[string, RowState, boolean?, number?]>): Map<string, ObservedThread> {
  return new Map(entries.map(([id, state, root = true, key = 1]) => [id, { state, root, attentionKey: key }]))
}

function tracker(timers: FakeTimers, verdict: { done?: boolean; error?: boolean } = {}) {
  const alerts: AlertEvent[] = []
  const checks: string[] = []
  const t = new AlertTracker({
    timers,
    verifyDone: async (id) => {
      checks.push(`done:${id}`)
      return verdict.done === false ? null : { kind: 'done', threadId: id, interactionId: null, title: id, body: null, at: timers.now() }
    },
    verifyError: async (id) => {
      checks.push(`error:${id}`)
      return verdict.error === false ? null : { kind: 'error', threadId: id, interactionId: null, title: id, body: 'boom', at: timers.now() }
    },
    emit: (alert) => alerts.push(alert),
  })
  return { t, alerts, checks }
}

describe('AlertTracker', () => {
  it('is quiet for the startup baseline', async () => {
    const timers = new FakeTimers()
    const { t, alerts } = tracker(timers)
    t.observe(observed([['a', 'done'], ['b', 'error']]))
    await timers.advance(10_000)
    assert.deepEqual(alerts, [])
  })

  it('announces a root done after the 2.5 s settle, once', async () => {
    const timers = new FakeTimers()
    const { t, alerts } = tracker(timers)
    t.observe(observed([['a', 'running']]))
    t.observe(observed([['a', 'done']]))
    await timers.advance(DONE_SETTLE_MS - 100)
    assert.equal(alerts.length, 0)
    await timers.advance(200)
    assert.deepEqual(alerts.map((a) => [a.kind, a.threadId]), [['done', 'a']])
    // The same completion (same attention key) does not chime again.
    t.observe(observed([['a', 'idle']]))
    t.observe(observed([['a', 'done']]))
    await timers.advance(5_000)
    assert.equal(alerts.length, 1)
  })

  it('does not announce children, nor a completion that resumed or was read within the settle', async () => {
    const timers = new FakeTimers()
    const { t, alerts } = tracker(timers)
    t.observe(observed([['child', 'running', false], ['a', 'running'], ['b', 'running']]))
    t.observe(observed([['child', 'done', false], ['a', 'done'], ['b', 'done']]))
    await timers.advance(1_000)
    t.observe(observed([['child', 'done', false], ['a', 'running'], ['b', 'idle']]))
    await timers.advance(5_000)
    assert.deepEqual(alerts, [])
  })

  it('fails closed when the re-check says it is no longer done', async () => {
    const timers = new FakeTimers()
    const { t, alerts, checks } = tracker(timers, { done: false })
    t.observe(observed([['a', 'running']]))
    t.observe(observed([['a', 'done']]))
    await timers.advance(3_000)
    assert.deepEqual(checks, ['done:a'])
    assert.deepEqual(alerts, [])
  })

  it('announces an error after 1.5 s unless it cleared (retry) first', async () => {
    const timers = new FakeTimers()
    const { t, alerts } = tracker(timers)
    t.observe(observed([['a', 'running'], ['b', 'running', false]]))
    t.observe(observed([['a', 'error'], ['b', 'error', false]]))
    await timers.advance(ERROR_SETTLE_MS - 100)
    t.observe(observed([['a', 'running'], ['b', 'error', false]])) // a: retry started
    await timers.advance(500)
    assert.deepEqual(alerts.map((a) => [a.kind, a.threadId]), [['error', 'b']])
  })

  it('skips an error the re-check rejects (retry queued)', async () => {
    const timers = new FakeTimers()
    const { t, alerts } = tracker(timers, { error: false })
    t.observe(observed([['a', 'running']]))
    t.observe(observed([['a', 'error']]))
    await timers.advance(2_000)
    assert.deepEqual(alerts, [])
  })
})
