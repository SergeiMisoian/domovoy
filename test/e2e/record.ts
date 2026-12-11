// Demo recorder (SPEC §10.10 visual QA): plays scenarios through the REAL plugin in virtual time and writes what the
// helper received, for the views (`Domovoy --render`), the Swift decoder (`Domovoy --selftest --decode`) and tests.
// Owned by WP-7 (tests/QA).
//
//   node --experimental-strip-types --no-warnings test/e2e/record.ts [outDir] [scenario …]   (scripts/demo-record.sh)
//
// Layout (every directory with JSON has an index.json in the fixtures format of src/contract/fixtures/index.json):
//   <out>/manifest.json                       scenarios, captures, transient counts, mirror check
//   <out>/<scenario>/stream.json              every ServerMessage the fake helper received, in order
//   <out>/<scenario>/<capture>/snapshot.json  GET /v1/snapshot at the capture (the server's truth)
//   <out>/<scenario>/<capture>/transient-{alert,failure,toast-single,toast-batch,digest}.json
//                                              the latest transient of each kind so far (what --render shows)
import { mkdirSync, writeFileSync } from 'node:fs'
import { join, resolve } from 'node:path'
import { CONTRACT, type ServerMessage, type Snapshot, type Transient } from '../../src/contract/v1.ts'
import { ALL_SCENARIOS, type Scenario } from '../../src/demo/scenario.ts'
import { E2E } from './harness.ts'
import { snapshotInvariants } from './invariants.ts'

export interface CaptureRecord {
  name: string
  at: number
  families: number
  requests: number
  ears: Snapshot['ears']
  transientsSoFar: number
  /** differences between the helper's patched mirror and a fresh GET /v1/snapshot (empty = consistent) */
  mirror: string[]
  /** semantic invariants broken by the server's snapshot (test/e2e/invariants.ts) */
  invariants: string[]
}

export interface ScenarioRecord {
  name: string
  title: string
  criteria: string[]
  frames: number
  patches: number
  transients: Record<string, number>
  violations: string[]
  repeats: string[]
  refProblems: string[]
  resyncs: number
  maxPatchBytes: number
  medianPatchBytes: number
  maxSnapshotBytes: number
  captures: CaptureRecord[]
}

function json(value: unknown): string {
  return `${JSON.stringify(value, null, 2)}\n`
}

type IndexEntry = { name: string; file: string; schema: string; many: boolean; count: number; note: string }

function writeIndex(dir: string, entries: IndexEntry[]): void {
  writeFileSync(join(dir, 'index.json'), json({ contract: CONTRACT, fixtures: entries }))
}

/** Compares the helper's mirror with the server's snapshot (families by id; `now` and `rev` ignored). */
export function mirrorDiff(mirror: Snapshot | null, truth: Snapshot): string[] {
  if (mirror === null) return ['no snapshot on the helper']
  const out: string[] = []
  for (const key of ['ears', 'counts', 'requests', 'usage', 'hygiene', 'state'] as const) {
    if (JSON.stringify(mirror[key]) !== JSON.stringify(truth[key])) out.push(`${key} differs`)
  }
  const byId = (s: Snapshot) => new Map(s.families.map((f) => [f.id, JSON.stringify(f)]))
  const a = byId(mirror)
  const b = byId(truth)
  for (const [id, text] of b) {
    if (!a.has(id)) out.push(`family ${id} missing on the helper`)
    else if (a.get(id) !== text) out.push(`family ${id} differs`)
  }
  for (const id of a.keys()) if (!b.has(id)) out.push(`family ${id} only on the helper`)
  const order = (s: Snapshot) => s.families.map((f) => f.id).join(',')
  if (out.length === 0 && order(mirror) !== order(truth)) out.push('family order differs')
  return out
}

function transientFiles(transients: Transient[]): Record<string, Transient> {
  const out: Record<string, Transient> = {}
  for (const t of transients) {
    if (t.kind === 'alert') out['transient-alert'] = t
    if (t.kind === 'failure') out['transient-failure'] = t
    if (t.kind === 'digest') out['transient-digest'] = t
    if (t.kind === 'toast') out[t.items.length > 1 ? 'transient-toast-batch' : 'transient-toast-single'] = t
  }
  return out
}

/** Plays one scenario on a fresh plugin and writes its recording under `<out>/<scenario.name>/`. */
export async function recordScenario(scenario: Scenario, out: string | null): Promise<ScenarioRecord> {
  const e2e = await E2E.boot({ ...(scenario.seed === undefined ? {} : { seed: scenario.seed }) })
  const dir = out === null ? null : join(out, scenario.name)
  if (dir !== null) {
    mkdirSync(dir, { recursive: true })
  }
  const captures: CaptureRecord[] = []
  let maxSnapshotBytes = 0
  try {
    await e2e.play(scenario, async (step) => {
      if (step.capture === undefined) return
      await e2e.advance(300)
      const truth = await e2e.snapshotNow()
      const helper = e2e.helper!
      const text = JSON.stringify(truth)
      maxSnapshotBytes = Math.max(maxSnapshotBytes, Buffer.byteLength(text))
      captures.push({
        name: step.capture,
        at: e2e.elapsed,
        families: truth.families.length,
        requests: truth.requests.length,
        ears: truth.ears,
        transientsSoFar: helper.transients.length,
        mirror: mirrorDiff(helper.snapshot, truth),
        invariants: snapshotInvariants(truth),
      })
      if (dir === null) return
      const capDir = join(dir, step.capture)
      mkdirSync(capDir, { recursive: true })
      writeFileSync(join(capDir, 'snapshot.json'), json(truth))
      const entries: IndexEntry[] = [
        { name: 'snapshot', file: 'snapshot.json', schema: 'Snapshot', many: false, count: truth.families.length + truth.requests.length, note: `${scenario.name} @ ${step.capture}` },
      ]
      for (const [name, t] of Object.entries(transientFiles(helper.transients.map((r) => r.value)))) {
        writeFileSync(join(capDir, `${name}.json`), json(t))
        entries.push({ name, file: `${name}.json`, schema: 'Transient', many: false, count: 1, note: `latest ${t.kind} before ${step.capture}` })
      }
      writeIndex(capDir, entries)
    })
    await e2e.advance(1_000)
    const helper = e2e.helper!
    const frames: ServerMessage[] = helper.frames.map((f) => f.value)
    if (dir !== null) {
      writeFileSync(join(dir, 'stream.json'), json(frames))
      writeIndex(dir, [{ name: 'stream', file: 'stream.json', schema: 'ServerMessage', many: true, count: frames.length, note: `everything the helper received in ${scenario.name}` }])
    }
    const sizes = helper.patches.map((p) => Buffer.byteLength(JSON.stringify(p.value))).sort((a, b) => a - b)
    const kinds: Record<string, number> = {}
    for (const t of helper.transients) kinds[t.value.kind] = (kinds[t.value.kind] ?? 0) + 1
    return {
      name: scenario.name,
      title: scenario.title,
      criteria: scenario.criteria,
      frames: frames.length,
      patches: helper.patches.length,
      transients: kinds,
      violations: helper.violations,
      repeats: helper.repeats,
      refProblems: helper.refProblems,
      resyncs: helper.resyncs,
      maxPatchBytes: sizes.at(-1) ?? 0,
      medianPatchBytes: sizes[Math.floor(sizes.length / 2)] ?? 0,
      maxSnapshotBytes,
      captures,
    }
  } finally {
    await e2e.close()
  }
}

export async function recordAll(out: string | null, names: string[] = []): Promise<ScenarioRecord[]> {
  const chosen = names.length === 0 ? ALL_SCENARIOS : ALL_SCENARIOS.filter((s) => names.includes(s.name))
  for (const name of names) if (!chosen.some((s) => s.name === name)) throw new Error(`Unknown scenario: ${name}`)
  const records: ScenarioRecord[] = []
  for (const scenario of chosen) records.push(await recordScenario(scenario, out))
  if (out !== null) writeFileSync(join(out, 'manifest.json'), json({ contract: CONTRACT, scenarios: records }))
  return records
}

if (process.argv[1] !== undefined && resolve(process.argv[1]) === import.meta.filename) {
  const [outArg, ...names] = process.argv.slice(2)
  const out = resolve(outArg ?? join(import.meta.dirname, '..', '..', '.build', 'demo'))
  mkdirSync(out, { recursive: true })
  const records = await recordAll(out, names)
  for (const r of records) {
    const bad = r.violations.length + r.refProblems.length + r.repeats.length + r.resyncs + r.captures.reduce((n, c) => n + c.mirror.length + c.invariants.length, 0)
    if (bad) process.exitCode = 1
    console.log(`${bad === 0 ? 'ok  ' : 'WARN'} ${r.name.padEnd(16)} ${String(r.frames).padStart(5)} frames · ${String(r.patches).padStart(4)} patches · transients ${JSON.stringify(r.transients)} · captures ${r.captures.map((c) => c.name).join(', ')}${bad ? ` · ${bad} issue(s)` : ''}`)
  }
  console.log(out)
}
