// SPEC §10.5 detail-read budget: ≤ 8 reads started per second, ≤ 2 in flight, 2 s timeout (fail silent), de-dup by
// key, priority order, bounded queue with a dropped counter.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { READ_CONCURRENCY, READ_RATE_PER_SEC, READ_TIMEOUT_MS, ReadBudget } from '../../src/detail/budget.ts'
import { FakeTimers, settle } from '../model/_clock.ts'

function deferred<T>() {
  let resolve!: (value: T) => void
  let reject!: (error: unknown) => void
  const promise = new Promise<T>((res, rej) => {
    resolve = res
    reject = rej
  })
  return { promise, resolve, reject }
}

describe('ReadBudget', () => {
  it('starts at most 8 reads per second (P0-24)', async () => {
    const timers = new FakeTimers()
    const budget = new ReadBudget({ timers, concurrency: 100 })
    const starts: number[] = []
    const results = Array.from({ length: 30 }, (_, i) =>
      budget.run(`k${i}`, 2, async () => {
        starts.push(timers.now())
        return i
      }),
    )
    await settle()
    assert.equal(starts.length, READ_RATE_PER_SEC)
    await timers.advance(1_000)
    assert.equal(starts.length, 16)
    await timers.advance(3_000)
    assert.equal(starts.length, 30)
    for (let i = 0; i < starts.length; i += 1) {
      const windowStarts = starts.filter((t) => t >= (starts[i] ?? 0) && t < (starts[i] ?? 0) + 1_000)
      assert.ok(windowStarts.length <= READ_RATE_PER_SEC, `window at ${starts[i]}: ${windowStarts.length}`)
    }
    assert.deepEqual(await Promise.all(results), Array.from({ length: 30 }, (_, i) => i))
  })

  it('keeps at most 2 reads in flight', async () => {
    const timers = new FakeTimers()
    const budget = new ReadBudget({ timers })
    let inFlight = 0
    let peak = 0
    const gates = Array.from({ length: 5 }, () => deferred<void>())
    const runs = gates.map((gate, i) =>
      budget.run(`k${i}`, 2, async () => {
        inFlight += 1
        peak = Math.max(peak, inFlight)
        await gate.promise
        inFlight -= 1
      }),
    )
    await settle()
    assert.equal(inFlight, READ_CONCURRENCY)
    for (const gate of gates) {
      gate.resolve()
      await settle()
    }
    await Promise.all(runs)
    assert.equal(peak, READ_CONCURRENCY)
  })

  it('times out after 2 s and fails silent (undefined), freeing the slot', async () => {
    const timers = new FakeTimers()
    const budget = new ReadBudget({ timers, concurrency: 1 })
    let aborted = false
    const hung = budget.run('hung', 0, (signal) => {
      signal.addEventListener('abort', () => (aborted = true))
      return new Promise<string>(() => undefined)
    })
    const next = budget.run('next', 0, async () => 'ok')
    await timers.advance(READ_TIMEOUT_MS)
    assert.equal(await hung, undefined)
    assert.equal(aborted, true)
    assert.equal(await next, 'ok')
    assert.equal(budget.counters().timeouts, 1)
  })

  it('a failing read resolves undefined and counts a failure', async () => {
    const budget = new ReadBudget({ timers: new FakeTimers() })
    assert.equal(await budget.run('bad', 0, async () => Promise.reject(new Error('boom'))), undefined)
    assert.equal(budget.counters().failures, 1)
  })

  it('de-duplicates a queued key and runs higher priority first', async () => {
    const timers = new FakeTimers()
    const budget = new ReadBudget({ timers, concurrency: 1 })
    const order: string[] = []
    const gate = deferred<void>()
    const first = budget.run('busy', 0, async () => {
      await gate.promise
      order.push('busy')
    })
    const low = budget.run('ctx', 3, async () => order.push('ctx'))
    const dup = budget.run('ctx', 3, async () => order.push('ctx-dup'))
    const high = budget.run('now', 1, async () => order.push('now'))
    assert.equal(budget.isQueued('ctx'), true)
    gate.resolve()
    await Promise.all([first, low, dup, high])
    assert.deepEqual(order, ['busy', 'now', 'ctx'])
  })

  it('drops the least important reads beyond the queue bound', async () => {
    const timers = new FakeTimers()
    const budget = new ReadBudget({ timers, concurrency: 1, maxQueue: 3 })
    const gate = deferred<void>()
    void budget.run('hold', 0, () => gate.promise)
    const queued = [3, 3, 2, 1, 0].map((p, i) => budget.run(`q${i}`, p as 0 | 1 | 2 | 3, async () => `q${i}`))
    assert.equal(budget.counters().dropped, 2)
    gate.resolve()
    const results = await Promise.all(queued)
    assert.deepEqual(results, [undefined, undefined, 'q2', 'q3', 'q4'])
    assert.equal(budget.counters().queued, 0)
  })

  it('reports reads per second over the last 10 s', async () => {
    const timers = new FakeTimers()
    const budget = new ReadBudget({ timers })
    for (let i = 0; i < 20; i += 1) void budget.run(`k${i}`, 2, async () => i)
    await timers.advance(5_000)
    const c = budget.counters()
    assert.equal(c.reads, 20)
    assert.equal(c.readsPerSec, 2)
    assert.equal(c.readsLastSecond, 0)
  })
})
