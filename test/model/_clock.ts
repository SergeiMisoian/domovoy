// Fake clock for the model's timing tests (not a test file: the glob runs *.test.ts only).
import type { Timers } from '../../src/shared/schedule.ts'

export class FakeTimers implements Timers {
  time: number
  private nextId = 1
  private readonly tasks = new Map<number, { at: number; fn: () => void }>()

  constructor(start = 1_800_000_000_000) {
    this.time = start
  }

  now(): number {
    return this.time
  }

  setTimeout(fn: () => void, ms: number): unknown {
    const id = this.nextId++
    this.tasks.set(id, { at: this.time + Math.max(0, ms), fn })
    return id
  }

  clearTimeout(handle: unknown): void {
    this.tasks.delete(handle as number)
  }

  get pending(): number {
    return this.tasks.size
  }

  /** Advances time, running due timers in order and letting promises settle between them. */
  async advance(ms: number): Promise<void> {
    const target = this.time + ms
    for (;;) {
      await settle()
      const due = [...this.tasks.entries()].filter(([, t]) => t.at <= target).sort((a, b) => a[1].at - b[1].at || a[0] - b[0])[0]
      if (due === undefined) break
      this.tasks.delete(due[0])
      this.time = due[1].at
      due[1].fn()
    }
    this.time = target
    await settle()
  }
}

/** Lets queued microtasks and immediates (incl. resolved SDK fakes) run. */
export async function settle(rounds = 4): Promise<void> {
  for (let i = 0; i < rounds; i += 1) {
    await Promise.resolve()
    await new Promise((resolve) => setImmediate(resolve))
  }
}
