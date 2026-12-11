// Contract domovoy.v1: zod → JSON Schema, fixtures written and validated (SPEC §10.6, §10.13).
//
// Writes (deterministically, every run):
//   src/contract/v1.schema.json        one JSON Schema document, every top-level schema under $defs
//   src/contract/fixtures/<name>.json  every entry of src/contract/fixtures.ts
//   src/contract/fixtures/index.json   manifest read by `Domovoy --selftest` (name, schema, many, count)
// The Swift selftest decodes every listed file with native/Sources/Model/Contract.swift and re-encodes it.
import assert from 'node:assert/strict'
import { readdirSync, readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'
import { describe, it } from 'node:test'
import { z } from 'zod'
import { FIXTURES, type FixtureEntry } from '../src/contract/fixtures.ts'
import * as C from '../src/contract/v1.ts'

const contractDir = join(import.meta.dirname, '..', 'src', 'contract')
const fixturesDir = join(contractDir, 'fixtures')

function schemaOf(entry: FixtureEntry): z.ZodType {
  const one = C.SCHEMAS[entry.schema] as z.ZodType
  return entry.many ? z.array(one) : one
}

/** Top-level item count the Swift selftest compares after decoding (catches silently dropped items). */
function countOf(entry: FixtureEntry): number {
  const value = entry.value as Record<string, unknown> | unknown[]
  if (Array.isArray(value)) return value.length
  if (entry.schema === 'Snapshot') return (value.families as unknown[]).length + (value.requests as unknown[]).length
  if (entry.schema === 'Patch') return (value.ops as unknown[]).length
  return 1
}

function json(value: unknown): string {
  return `${JSON.stringify(value, null, 2)}\n`
}

function writeIfChanged(path: string, text: string): void {
  let current: string | null = null
  try {
    current = readFileSync(path, 'utf8')
  } catch {
    current = null
  }
  if (process.env.DOMOVOY_CHECK_FIXTURES === '1') assert.equal(current, text, path)
  else if (current !== text) writeFileSync(path, text)
}

const emitted = process.env.DOMOVOY_SWIFT_EMIT
if (emitted) {
  it('validates the Swift encoder with the production Zod schemas', () => {
    const read = (file: string) => JSON.parse(readFileSync(join(emitted, file), 'utf8'))
    const intents = C.Intent.array().nonempty().parse(read('helper-intents.json'))
    assert.deepEqual(new Set(intents.map((intent) => intent.type)), new Set(C.Intent.options.map((o) => o.shape.type.value)))
    C.ClientMessage.array().nonempty().parse(read('helper-client-messages.json'))
  })
}

function all<T>(entries: readonly FixtureEntry[], schema: string, pick: (value: unknown) => T[]): T[] {
  return entries.filter((e) => e.schema === schema).flatMap((e) => (e.many ? (e.value as unknown[]) : [e.value]).flatMap(pick))
}

describe('contract domovoy.v1', () => {
  it('writes the JSON Schema with every top-level schema', () => {
    const registry = z.registry<{ id: string }>()
    for (const [name, schema] of Object.entries(C.SCHEMAS)) registry.add(schema as z.ZodType, { id: name })
    const out = z.toJSONSchema(registry, { uri: (id) => `#/$defs/${id}` }) as { schemas: Record<string, Record<string, unknown>> }
    const defs: Record<string, unknown> = {}
    for (const [name, schema] of Object.entries(out.schemas)) {
      const { $schema: _s, $id: _i, ...rest } = schema
      defs[name] = rest
    }
    const document = {
      $schema: 'https://json-schema.org/draft/2020-12/schema',
      $id: C.CONTRACT,
      title: `Domovoy contract ${C.CONTRACT} (generated from src/contract/v1.ts by test/contract.test.ts; do not edit)`,
      $defs: defs,
    }
    writeIfChanged(join(contractDir, 'v1.schema.json'), json(document))
    assert.deepEqual(Object.keys(defs).sort(), Object.keys(C.SCHEMAS).sort())
    assert.match(JSON.stringify(defs.Snapshot), /#\/\$defs\/Request/, 'Snapshot references Request by $ref')
  })

  it('validates, round-trips and writes every fixture', () => {
    const names = new Set<string>()
    for (const entry of FIXTURES) {
      assert.ok(!names.has(entry.name), `duplicate fixture ${entry.name}`)
      names.add(entry.name)
      const parsed = schemaOf(entry).safeParse(entry.value)
      assert.ok(parsed.success, `${entry.name}: ${parsed.success ? '' : z.prettifyError(parsed.error)}`)
      // Strict schemas strip nothing, so the parsed value equals the source, also after a JSON round trip.
      assert.deepEqual(parsed.data, entry.value, `${entry.name} parses to itself`)
      const text = json(entry.value)
      assert.deepEqual(schemaOf(entry).parse(JSON.parse(text)), entry.value, `${entry.name} survives JSON`)
      writeIfChanged(join(fixturesDir, `${entry.name}.json`), text)
    }
    const index = FIXTURES.map((e) => ({ name: e.name, file: `${e.name}.json`, schema: e.schema, many: e.many, count: countOf(e), note: e.note }))
    writeIfChanged(join(fixturesDir, 'index.json'), json({ contract: C.CONTRACT, fixtures: index }))
    const onDisk = readdirSync(fixturesDir).filter((f) => f.endsWith('.json') && f !== 'index.json')
    assert.deepEqual(onDisk.sort(), [...names].map((n) => `${n}.json`).sort(), 'no stale fixture files')
  })

  it('covers every variant of the contract', () => {
    const intents = all(FIXTURES, 'Intent', (v) => [(v as C.Intent).type])
    assert.deepEqual(new Set(intents), new Set(C.Intent.options.map((o) => o.shape.type.value)), 'every intent type')
    const results = all(FIXTURES, 'IntentResult', (v) => [v as C.IntentResult])
    assert.deepEqual(
      new Set(results.flatMap((r) => (r.ok && r.flash !== null ? [r.flash] : []))),
      new Set(C.FlashKey.options),
      'every flash key',
    )
    assert.deepEqual(new Set(results.flatMap((r) => (r.ok ? [] : [r.code]))), new Set(C.IntentErrorCode.options), 'every error code')

    const transients = [
      ...all(FIXTURES, 'Transient', (v) => [v as C.Transient]),
      ...all(FIXTURES, 'ServerMessage', (v) => ((v as C.ServerMessage).type === 'transient' ? [v as C.Transient] : [])),
    ]
    assert.deepEqual(new Set(transients.map((t) => t.kind)), new Set(['alert', 'failure', 'toast', 'digest']))
    assert.ok(transients.some((t) => t.kind === 'toast' && t.items.length > 1), 'a toast batch')
    assert.ok(transients.some((t) => t.kind === 'failure' && t.cue === 'fail'), 'a failure cue')

    const ops = all(FIXTURES, 'Patch', (v) => (v as C.Patch).ops.map((o) => o.op))
    assert.deepEqual(new Set(ops), new Set(C.PatchOp.options.map((o) => o.shape.op.value)), 'every patch op')
    const server = all(FIXTURES, 'ServerMessage', (v) => [(v as C.ServerMessage).type])
    assert.ok(['hello', 'bye', 'pong'].every((t) => server.includes(t as never)), 'server hello, bye, pong')
    const client = all(FIXTURES, 'ClientMessage', (v) => [(v as C.ClientMessage).type])
    assert.deepEqual(new Set(client), new Set(['hello', 'viewport', 'presence', 'resync', 'log', 'ping']), 'every client message')

    const snapshots = all(FIXTURES, 'Snapshot', (v) => [v as C.Snapshot])
    const requests = snapshots.flatMap((s) => s.requests)
    assert.deepEqual(new Set(requests.map((r) => r.kind)), new Set(C.RequestKind.options), 'every request kind')
    const approvals = requests.flatMap((r) => (r.kind === 'approval' ? [r.approval] : []))
    assert.deepEqual(new Set(approvals.map((a) => a.subject)), new Set(C.ApprovalSubject.options), 'every approval subject')
    assert.ok(approvals.some((a) => a.danger === 'send') && approvals.some((a) => a.danger === 'forcePush'), 'dangerous send and force push')
    assert.ok(requests.some((r) => r.breadcrumb.length >= 2), 'a hoisted grandchild request')
    const families = snapshots.flatMap((s) => s.families)
    assert.deepEqual(new Set(families.map((f) => f.state)), new Set(C.FamilyState.options), 'every family state')
    assert.deepEqual(new Set(families.map((f) => f.lane)), new Set(C.Lane.options), 'every lane')
    assert.ok(families.some((f) => (f.rollup?.total ?? 0) >= 24 && f.ladder?.length === 24), 'a 24-child fan-out with ladder')
    assert.ok(families.some((f) => f.error?.rateLimit), 'a rate-limited failure')
    assert.ok(families.some((f) => f.result !== null), 'a done family with Итог')
    assert.deepEqual(new Set(snapshots.map((s) => s.state.lang)), new Set(['ru', 'en']), 'both languages')
    const verbs = all(FIXTURES, 'NowLine', (v) => [(v as C.NowLine).verb])
    assert.deepEqual(new Set(verbs), new Set(C.NowVerb.options), 'every «Сейчас» verb')
    const ears = [
      ...snapshots.map((s) => s.ears),
      ...all(FIXTURES, 'Patch', (v) => (v as C.Patch).ops.flatMap((o) => (o.op === 'ears' ? [o.ears] : []))),
    ]
    assert.deepEqual(new Set(ears.map((e) => e.left.kind)), new Set(['needs', 'failed', 'done', 'none']), 'every left ear')
    assert.deepEqual(new Set(ears.map((e) => e.right.kind)), new Set(['work', 'stalled', 'none']), 'every right ear')
  })

  it('keeps the snapshot inside its size budget', () => {
    for (const entry of FIXTURES.filter((e) => e.schema === 'Snapshot')) {
      assert.ok(JSON.stringify(entry.value).length < 200_000, `${entry.name} < 200 KB`)
    }
  })

  it('is strict on the server side', () => {
    const intent = { type: 'open', threadId: 'thr_a' }
    assert.ok(C.Intent.safeParse(intent).success)
    assert.equal(C.Intent.safeParse({ ...intent, extra: true }).success, false, 'unknown key rejected')
    assert.equal(C.Intent.safeParse({ type: 'approve', threadId: 'x' }).success, false, 'unknown intent rejected')
    assert.equal(C.Intent.safeParse({ type: 'reply', threadId: 't', text: '   ', steer: false }).success, false, 'blank reply')
    assert.equal(C.Instant.safeParse('17:42').success, false, 'timestamps are ISO')
    assert.equal(C.Instant.safeParse('2026-12-11T17:42:00.000Z').success, true)
  })

  it('compares contract majors', () => {
    assert.equal(C.sameMajor('domovoy.v1'), true)
    assert.equal(C.sameMajor('domovoy.v1.3'), true)
    assert.equal(C.sameMajor('domovoy.v2'), false)
    assert.equal(C.sameMajor('notchwip'), false)
  })
})
