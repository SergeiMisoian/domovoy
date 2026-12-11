// Shared timing primitives the model relies on (src/shared/schedule.ts): the per-key Coalescer and KeyedThrottle.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { Coalescer, KeyedThrottle } from '../../src/shared/schedule.ts'
import { FakeTimers as BaseTimers } from './_clock.ts'

class FakeTimers extends BaseTimers {
  constructor() {
    super(0)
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
