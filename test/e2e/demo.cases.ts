// Every demo scenario (src/demo/scenario.ts) through the real plugin: the stream the helper receives is valid, consistent
// and inside its budgets (SPEC §10.6), and the demo machinery (`bb domovoy demo`) works on the real model.
import assert from 'node:assert/strict'
import { mkdtempSync, readFileSync, readdirSync, rmSync, existsSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { after, before, describe, it } from 'node:test'
import { Snapshot } from '../../src/contract/v1.ts'
import { createModel } from '../../src/model/v1.ts'
import { demoWiring } from '../../src/demo/wiring.ts'
import { stubModel } from '../server/support.ts'
import { createDemo } from '../../src/demo/player.ts'
import { ALL_SCENARIOS, DEMO_NAMES } from '../../src/demo/scenario.ts'
import { SwitchableModel, transition } from '../../src/demo/switch.ts'
import { evidenceFile } from './criteria.ts'
import { recordAll, type ScenarioRecord } from './record.ts'

const criterion = evidenceFile(import.meta.filename)

describe('demo recordings through the real plugin', () => {
  let out: string
  let records: ScenarioRecord[] = []
  before(async () => {
    out = mkdtempSync(join(tmpdir(), 'domovoy-demo-'))
    records = await recordAll(out)
  })
  after(() => {
    rmSync(out, { recursive: true, force: true })
  })

  it('records every scenario of SPEC §10.10', () => {
    for (const name of ['fan-out-6', 'fanout-24', 'question', 'approval-danger', 'plan', 'failure', 'toast-batch', 'away']) {
      assert.ok(DEMO_NAMES.includes(name), `scenario ${name}`)
    }
    assert.deepEqual(records.map((r) => r.name), ALL_SCENARIOS.map((s) => s.name))
    assert.ok(existsSync(join(out, 'manifest.json')))
  })

  criterion('P0-23', 'every frame of every scenario validates against the strict contract', async ({ note }) => {
    const bad = records.filter((r) => r.violations.length > 0)
    note(`${records.reduce((n, r) => n + r.frames, 0)} frames in ${records.length} scenarios; violations: ${bad.map((r) => `${r.name}: ${r.violations[0]}`).join('; ') || 'none'}`)
    assert.deepEqual(bad.map((r) => r.name), [])
  })

  criterion('§10.6', 'patches apply cleanly: revs consecutive, the patched mirror equals the server snapshot at every capture', async ({ note }) => {
    const problems = records.flatMap((r) => [
      ...(r.resyncs > 0 ? [`${r.name}: ${r.resyncs} rev gap(s)`] : []),
      ...r.captures.flatMap((c) => c.mirror.map((m) => `${r.name}@${c.name}: ${m}`)),
    ])
    note(problems.slice(0, 6).join('; ') || 'consistent')
    assert.deepEqual(problems, [])
  })

  criterion('§10.6', 'snapshots keep their semantic invariants (ranks, hoisting, ladders, ears, lanes)', async ({ note }) => {
    const problems = records.flatMap((r) => r.captures.flatMap((c) => c.invariants.map((m) => `${r.name}@${c.name}: ${m}`)))
    note(problems.slice(0, 6).join('; ') || 'all invariants hold')
    assert.deepEqual(problems, [])
  })

  criterion('§4.17', 'transients only name what the helper already has; ids never repeat', async ({ note }) => {
    const problems = records.flatMap((r) => [...r.refProblems.map((p) => `${r.name}: ${p}`), ...r.repeats.map((id) => `${r.name}: repeated ${id}`)])
    note(problems.slice(0, 6).join('; ') || 'ok')
    assert.deepEqual(problems, [])
  })

  criterion('§10.6', 'size budget: snapshot < 200 KB, typical patch < 4 KB', async ({ note }) => {
    const maxSnap = Math.max(...records.map((r) => r.maxSnapshotBytes))
    const day = records.find((r) => r.name === 'day')!
    note(`largest snapshot ${maxSnap} B; largest patch ${Math.max(...records.map((r) => r.maxPatchBytes))} B`)
    assert.ok(maxSnap < 200_000)
    assert.ok(day.patches > 0)
    note(`median day patch ${day.medianPatchBytes} B`)
    assert.ok(day.medianPatchBytes < 4_000)
  })

  criterion('§10.10', 'the realistic day produces every kind of transient', async ({ note }) => {
    const day = records.find((r) => r.name === 'day')!
    note(`day: ${JSON.stringify(day.transients)}; captures ${day.captures.length}`)
    for (const kind of ['alert', 'failure', 'toast', 'digest']) assert.ok((day.transients[kind] ?? 0) > 0, `a ${kind}`)
  })

  it('writes render-ready directories (snapshot + transients + index.json per capture)', () => {
    const dir = join(out, 'day', '06-toast')
    assert.ok(existsSync(join(dir, 'snapshot.json')))
    const index = JSON.parse(readFileSync(join(dir, 'index.json'), 'utf8')) as { fixtures: Array<{ file: string; schema: string }> }
    for (const entry of index.fixtures) assert.ok(existsSync(join(dir, entry.file)), entry.file)
    assert.equal(Snapshot.safeParse(JSON.parse(readFileSync(join(dir, 'snapshot.json'), 'utf8'))).success, true)
    const files = readdirSync(dir).filter((f) => f.endsWith('.json') && f !== 'index.json').sort()
    assert.deepEqual(files, index.fixtures.map((f) => f.file).sort(), 'index lists every file (the Swift decoder checks this)')
  })
})

describe('bb domovoy demo: the real model on a fake bb, swapped in without a gap', () => {
  const log = { debug() {}, info() {}, warn() {}, error() {} }
  const config = {
    lang: 'ru' as const, signals: 'all' as const, children: 'blockers' as const, doneDecayMin: 60, stallMinutes: 8, meters: true,
    helper: { hotkey: 'ctrl+option+k', showWork: 'always' as const, signals: 'all' as const, sound: true, volume: 25, debugLog: false, meters: true },
  }
  const session = { quietUntil: null, presenting: false, pinned: false }

  it('keeps the real workspace out of the stream when a demo fails', async () => {
    const model = new SwitchableModel(stubModel())
    const control = demoWiring.control(model, {
      config: () => config, session: () => session, log,
      createModel: () => ({ ...stubModel(), run: async () => { throw new Error('test failure') } }),
    })
    assert.ok(await control.start('question'))
    await new Promise<void>((done) => setImmediate(done))
    assert.ok(model.demoActive)
    assert.equal(control.current(), 'question')
    assert.deepEqual(await control.execute({ type: 'open', threadId: 'old' }), { ok: false, code: 'expired' })
    control.stop()
    assert.ok(!model.demoActive)
    model.dispose()
  })

  it('createDemo runs a scenario in real time and SwitchableModel emits one transition patch each way', async () => {
    const primaryDemo = createDemo('question', { createModel, log, config, session, speed: 1_000 })
    assert.ok(primaryDemo, 'question scenario exists')
    const primary = new SwitchableModel(primaryDemo.model)
    const patches: number[] = []
    primary.onPatch((p) => patches.push(p.rev))
    const demo = createDemo('fan-out-6', { createModel, log, config, session, speed: 1_000 })!
    const abort = new AbortController()
    const running = demo.run(abort.signal)
    try {
      const deadline = performance.now() + 10_000
      while (!demo.model.snapshot().families.length && performance.now() < deadline) {
        await new Promise((resolve) => setTimeout(resolve, 25))
      }
      const before = primary.rev
      const swap = primary.switchTo(demo.model, demo.sdk)
      assert.ok(swap && swap.rev === before + 1, 'one transition patch, rev + 1')
      assert.equal(primary.demoActive, true)
      assert.equal(primary.demoSdk, demo.sdk, 'intents go to the fake bb while the demo runs')
      assert.ok(primary.snapshot().families.some((f) => f.id === demo.fake.threadId('thr_ocr')), 'the demo families are visible')
      const back = primary.switchTo(null)
      assert.ok(back && back.ops.some((o) => o.op === 'familyRemove'), 'switching off removes the demo families')
      assert.deepEqual(patches, patches.slice().sort((a, b) => a - b), 'outer revisions only grow')
      assert.ok(patches.every((rev, i) => i === 0 || rev === patches[i - 1]! + 1), 'and never skip')
    } finally {
      abort.abort()
      primary.dispose()
      await running
    }
  })

  it('a transition patch turns any snapshot into any other', () => {
    const fixtures = join(import.meta.dirname, '..', '..', 'src', 'contract', 'fixtures')
    const busy = Snapshot.parse(JSON.parse(readFileSync(join(fixtures, 'snapshot-busy.json'), 'utf8')))
    const calm = Snapshot.parse(JSON.parse(readFileSync(join(fixtures, 'snapshot-calm.json'), 'utf8')))
    const patch = transition(busy, calm, busy.rev + 1)
    assert.ok(patch.ops.length <= 200)
    const removed = new Set(patch.ops.flatMap((o) => (o.op === 'familyRemove' ? [o.id] : [])))
    assert.deepEqual([...removed].sort(), busy.families.filter((f) => !calm.families.some((c) => c.id === f.id)).map((f) => f.id).sort())
  })
})
