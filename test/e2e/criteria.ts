// P0 acceptance criteria as tests (SPEC §11.4) with an evidence log. Owned by WP-7 (tests/QA).
//
// `criterion("P0-15", "…", fn)` runs like `it()`, and records pass / fail with the error in
// .build/acceptance/e2e/<file>.json (docs/ACCEPTANCE.md points there).
import { mkdirSync, writeFileSync } from 'node:fs'
import { basename, join } from 'node:path'
import { it, type TestContext } from 'node:test'

const OUT_DIR = join(import.meta.dirname, '..', '..', '.build', 'acceptance', 'e2e')

interface Evidence {
  id: string
  title: string
  status: 'pass' | 'fail'
  error: string | null
  ms: number
  notes: string[]
}

export interface CriterionContext {
  t: TestContext
  /** A line of evidence (numbers) for the report. */
  note(line: string): void
}

export function evidenceFile(path: string) {
  const file = basename(path).replace(/\.cases\.ts$/, '')
  const evidence: Evidence[] = []
  function save() {
    mkdirSync(OUT_DIR, { recursive: true })
    const at = new Date(performance.timeOrigin + performance.now()).toISOString()
    writeFileSync(join(OUT_DIR, file + '.json'), JSON.stringify({ file, strict: true, at, criteria: evidence }, null, 2) + '\n')
  }
  return function criterion(id: string, title: string, fn: (c: CriterionContext) => Promise<void>, options: { timeout?: number } = {}): void {
    it(`${id} ${title}`, { timeout: options.timeout ?? 120_000 }, async (t) => {
      const started = performance.now()
      const notes: string[] = []
      try {
        await fn({ t, note: (line) => notes.push(line) })
        evidence.push({ id, title, status: 'pass', error: null, ms: Math.round(performance.now() - started), notes })
        save()
      } catch (error) {
        const message = error instanceof Error ? error.message.split('\n')[0] ?? String(error) : String(error)
        evidence.push({ id, title, status: 'fail', error: message, ms: Math.round(performance.now() - started), notes })
        save()
        throw error
      }
    })
  }
}
