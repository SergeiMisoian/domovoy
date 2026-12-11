// SPEC §6.2 / §6.6: the family tree (orphans, depth, cycles), roll-up, the ladder (≤ 24, proportional groups beyond),
// notable members and «ещё N».
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import { buildTree, ladderOf, pickMembers, rollupOf, segmentOf } from '../../src/model/families.ts'

describe('buildTree', () => {
  it('computes roots, depth, members (any depth) and the breadcrumb', () => {
    const tree = buildTree([
      { id: 'root', parentId: null },
      { id: 'batch', parentId: 'root' },
      { id: 'r1', parentId: 'batch' },
      { id: 'r2', parentId: 'root' },
      { id: 'solo', parentId: null },
    ])
    assert.deepEqual(tree.roots, ['root', 'solo'])
    assert.equal(tree.rootOf.get('r1'), 'root')
    assert.equal(tree.depthOf.get('r1'), 2)
    assert.equal(tree.depthOf.get('batch'), 1)
    assert.deepEqual(tree.membersOf.get('root'), ['batch', 'r1', 'r2'])
    assert.deepEqual(tree.childrenOf.get('root'), ['batch', 'r2'])
    assert.deepEqual(tree.ancestorsOf('r1'), ['root', 'batch'])
    assert.deepEqual(tree.ancestorsOf('root'), [])
  })

  it('an orphan whose parent is archived / hidden / deleted becomes a root', () => {
    const tree = buildTree([
      { id: 'child', parentId: 'gone' },
      { id: 'grandchild', parentId: 'child' },
    ])
    assert.deepEqual(tree.roots, ['child'])
    assert.equal(tree.rootOf.get('grandchild'), 'child')
    assert.equal(tree.depthOf.get('grandchild'), 1)
  })

  it('survives a parent cycle (cut at its smallest id) and a self-parent', () => {
    const tree = buildTree([
      { id: 'b', parentId: 'a' },
      { id: 'a', parentId: 'b' },
      { id: 'c', parentId: 'a' },
      { id: 'self', parentId: 'self' },
    ])
    assert.deepEqual(tree.roots.sort(), ['a', 'self'])
    assert.equal(tree.rootOf.get('b'), 'a')
    assert.equal(tree.rootOf.get('c'), 'a')
    assert.deepEqual(tree.membersOf.get('a')?.sort(), ['b', 'c'])
  })

  it('supports any depth', () => {
    const nodes = Array.from({ length: 30 }, (_, i) => ({ id: `t${i}`, parentId: i === 0 ? null : `t${i - 1}` }))
    const tree = buildTree(nodes)
    assert.equal(tree.depthOf.get('t29'), 29)
    assert.equal(tree.membersOf.get('t0')?.length, 29)
  })
})

describe('roll-up and ladder (SPEC §6.6)', () => {
  it('maps states to segments: idle/done → done, running/stalled → live', () => {
    assert.deepEqual(
      (['done', 'idle', 'running', 'stalled', 'queued', 'needs', 'failed'] as const).map(segmentOf),
      ['done', 'done', 'live', 'live', 'queued', 'needs', 'failed'],
    )
  })

  it('a 6-child fan-out: 6 segments sorted done → live → queued → needs → failed', () => {
    const r = rollupOf(['failed', 'running', 'done', 'needs', 'queued', 'done'])
    assert.deepEqual(r, { total: 6, done: 2, live: 1, needs: 1, failed: 1, queued: 1 })
    assert.deepEqual(ladderOf(r), ['done', 'done', 'live', 'queued', 'needs', 'failed'])
  })

  it('the 24-child fan-out of the mockup: one segment per child', () => {
    const states = [
      ...Array(18).fill('done'),
      ...Array(2).fill('running'),
      ...Array(2).fill('queued'),
      'needs',
      'failed',
    ] as const
    const r = rollupOf(states)
    assert.deepEqual(r, { total: 24, done: 18, live: 2, needs: 1, failed: 1, queued: 2 })
    const ladder = ladderOf(r)
    assert.equal(ladder.length, 24)
    assert.deepEqual(ladder.slice(18), ['live', 'live', 'queued', 'queued', 'needs', 'failed'])
  })

  it('more than 24 children: 24 proportional segments, every non-empty group keeps one', () => {
    const r = { total: 100, done: 90, live: 5, queued: 3, needs: 1, failed: 1 }
    const ladder = ladderOf(r)
    assert.equal(ladder.length, 24)
    for (const seg of ['done', 'live', 'queued', 'needs', 'failed'] as const) assert.ok(ladder.includes(seg), seg)
    // order kept
    const order = ['done', 'live', 'queued', 'needs', 'failed']
    for (let i = 1; i < ladder.length; i += 1) {
      assert.ok(order.indexOf(ladder[i] as string) >= order.indexOf(ladder[i - 1] as string))
    }
    assert.ok(ladder.filter((s) => s === 'done').length >= 18)
    assert.deepEqual(ladderOf({ total: 0, done: 0, live: 0, queued: 0, needs: 0, failed: 0 }), [])
  })

  it('≥ 24 children of a single state fill all 24 segments', () => {
    assert.deepEqual(ladderOf({ total: 40, done: 40, live: 0, queued: 0, needs: 0, failed: 0 }), Array(24).fill('done'))
  })
})

describe('pickMembers (expansion)', () => {
  it('notable first: needs, failed, stalled, running, queued; done never; rest in more', () => {
    const candidates = [
      { id: 'd1', state: 'done' as const, sortKey: 0 },
      { id: 'q1', state: 'queued' as const, sortKey: 0 },
      { id: 'r1', state: 'running' as const, sortKey: 0 },
      { id: 'n1', state: 'needs' as const, sortKey: 5 },
      { id: 'n0', state: 'needs' as const, sortKey: 1 },
      { id: 's1', state: 'stalled' as const, sortKey: 0 },
      { id: 'f1', state: 'failed' as const, sortKey: 0 },
      { id: 'i1', state: 'idle' as const, sortKey: 0 },
    ]
    const { members, more } = pickMembers(candidates)
    assert.deepEqual(members.map((m) => m.id), ['n0', 'n1', 'f1', 's1', 'r1', 'q1'])
    assert.deepEqual(more, { n: 2, done: 2, live: 0, queued: 0, failed: 0 })
  })

  it('caps at 8 and counts the remainder', () => {
    const candidates = Array.from({ length: 12 }, (_, i) => ({ id: `r${i}`, state: 'running' as const, sortKey: i }))
    const { members, more } = pickMembers(candidates)
    assert.equal(members.length, 8)
    assert.deepEqual(more, { n: 4, done: 0, live: 4, queued: 0, failed: 0 })
  })

  it('no rest → more is null', () => {
    assert.equal(pickMembers([{ id: 'a', state: 'running', sortKey: 0 }]).more, null)
  })
})
