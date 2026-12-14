import { ReadBudget } from '../detail/budget.ts'
import type { Sdk } from '../shared/sdk-types.ts'

// The same queue as viewport details. A dropped read must not masquerade as an empty result or a missing target.
export class HandReads {
  private readonly sdk: Sdk
  private readonly budget: ReadBudget

  constructor(sdk: Sdk, budget: ReadBudget) {
    this.sdk = sdk
    this.budget = budget
  }

  async run<T>(key: string, read: (signal: AbortSignal) => Promise<T>) {
    const value = await this.budget.run('hand:' + key, 1, read)
    if (value === undefined) throw new Error('detail unavailable')
    return value
  }

  get(threadId: string) {
    return this.run('get:' + threadId, (signal) => this.sdk.threads.get({ threadId, signal }))
  }

  queue(threadId: string) {
    return this.run('queue:' + threadId, (signal) => this.sdk.threads.queuedMessages.list({ threadId, signal }))
  }

  events(threadId: string, beforeSeq?: number) {
    return this.run('events:' + threadId + ':' + (beforeSeq ?? 'turns'), (signal) =>
      this.sdk.threads.events.list({
        threadId,
        order: 'desc',
        limit: beforeSeq ? 48 : 96,
        signal,
        beforeSeq,
        types: beforeSeq ? ['item/completed'] : ['client/turn/requested', 'turn/input/accepted', 'turn/completed'],
      }),
    )
  }
}
