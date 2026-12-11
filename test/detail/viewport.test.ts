// SPEC §10.5 viewport set (≤ 16 threads, priority order, warm top-3 running) and the DetailScheduler: zero reads
// outside the viewport, per-kind spacing (1 s «Сейчас», 10 s context, 5 s background), reads go through the budget.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { ReadBudget } from '../../src/detail/budget.ts'
import { DetailScheduler, VIEWPORT_MAX_THREADS, viewportThreads, type DetailKind } from '../../src/detail/viewport.ts'
import { FakeTimers } from '../model/_clock.ts'

const families = Array.from({ length: 30 }, (_, i) => ({
  id: `f${i}`,
  live: i % 2 === 0,
  memberIds: [`f${i}.a`, `f${i}.b`, `f${i}.c`, `f${i}.d`, `f${i}.e`, `f${i}.f`],
}))

describe('viewportThreads', () => {
  it('no helper surface: only the top 3 running families (the peek stays warm)', () => {
    assert.deepEqual(viewportThreads({ viewport: null, families, requestThread: () => undefined }), ['f0', 'f2', 'f4'])
  })

  it('card thread, result root, expanded family + ≤ 5 members, visible rows, then warm families; ≤ 16', () => {
    const threads = viewportThreads({
      viewport: {
        type: 'viewport',
        surface: 'panel',
        familyIds: families.map((f) => f.id),
        expanded: 'f7',
        cardRequestId: 'req1',
        resultFamilyId: 'f9',
      },
      families,
      requestThread: (id) => (id === 'req1' ? 'f3.b' : undefined),
    })
    assert.equal(threads.length, VIEWPORT_MAX_THREADS)
    assert.deepEqual(threads.slice(0, 8), ['f3.b', 'f9', 'f7', 'f7.a', 'f7.b', 'f7.c', 'f7.d', 'f7.e'])
    assert.ok(!threads.includes('f7.f'))
  })
})

function scheduler(wanted: (kind: DetailKind, id: string) => boolean = () => true) {
  const timers = new FakeTimers()
  const budget = new ReadBudget({ timers })
  const reads: string[] = []
  const s = new DetailScheduler({
    budget,
    timers,
    wants: wanted,
    read: async (kind, id) => {
      reads.push(`${kind}:${id}`)
    },
  })
  return { timers, budget, reads, s }
}

describe('DetailScheduler', () => {
  it('threads outside the viewport cost zero reads', async () => {
    const { timers, reads, s } = scheduler()
    s.trigger('now', 'outside')
    s.trigger('context', 'outside')
    await timers.advance(5_000)
    assert.deepEqual(reads, [])
  })

  it('a thread entering the viewport gets its wanted reads once', async () => {
    const { timers, reads, s } = scheduler((kind) => kind === 'now' || kind === 'model')
    s.setViewport(['a'])
    s.setViewport(['a'])
    await timers.advance(10)
    assert.deepEqual(reads.sort(), ['model:a', 'now:a'])
  })

  it('«Сейчас» at most once per second per thread (one trailing read collects a burst)', async () => {
    const { timers, reads, s } = scheduler((kind) => kind === 'now')
    s.setViewport(['a'])
    await timers.advance(10)
    for (let i = 0; i < 20; i += 1) {
      s.trigger('now', 'a')
      await timers.advance(50)
    }
    await timers.advance(2_000)
    const nowReads = reads.filter((r) => r === 'now:a').length
    assert.ok(nowReads <= 4, `reads ${nowReads}`)
    assert.ok(nowReads >= 2)
  })

  it('context at most every 10 s, background every 5 s', async () => {
    const { timers, reads, s } = scheduler((kind) => kind === 'context' || kind === 'background')
    s.setViewport(['a'])
    await timers.advance(10)
    for (let t = 0; t < 20_000; t += 500) {
      s.trigger('context', 'a')
      s.trigger('background', 'a')
      await timers.advance(500)
    }
    const context = reads.filter((r) => r === 'context:a').length
    const background = reads.filter((r) => r === 'background:a').length
    assert.ok(context <= 3, `context ${context}`)
    assert.ok(background <= 5, `background ${background}`)
  })

  it('a thread that left the viewport gets no more reads; files are read for any shown request', async () => {
    const { timers, reads, s } = scheduler((kind) => kind === 'now' || kind === 'files')
    s.setViewport(['a'])
    await timers.advance(10)
    s.setViewport([])
    s.trigger('now', 'a')
    s.trigger('files', 'req-thread')
    await timers.advance(2_000)
    assert.deepEqual(reads.sort(), ['files:a', 'files:req-thread', 'now:a'].sort())
  })

  it('wants() = false means no read', async () => {
    const { timers, reads, s } = scheduler(() => false)
    s.setViewport(['a'])
    s.trigger('now', 'a')
    s.refresh()
    await timers.advance(2_000)
    assert.deepEqual(reads, [])
  })
})
