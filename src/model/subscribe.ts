// Change feeds (SPEC §10.3 `subscribe` + lifecycle): the realtime `thread:changed` / `realtime:connection`
// subscription, with the spec'd fallback when `bb.sdk.subscribe` is unavailable inside a plugin service ([A] S0.1:
// lifecycle `bb.events` + `experimental_thread.events` + the 5-minute sweep), and the mapping of every lifecycle
// event the model listens to. Owned by WP-1.
import type { PluginEvents, Sdk } from '../contract/seams.ts'
import type { PendingInteraction, RealtimeConnectionMessage, ThreadChangedMessage, ThreadResponse } from '../shared/sdk-types.ts'
import { errorText } from './text.ts'

export interface RealtimeHandlers {
  threadChanged(message: ThreadChangedMessage): void
  connection(message: RealtimeConnectionMessage): void
}

/**
 * Subscribes to the realtime feed. Returns the unsubscribe functions and whether the subscription took; on any
 * failure the model runs in fallback mode (events + sweeps) and says so in its counters.
 */
export function subscribeRealtime(
  sdk: Sdk,
  handlers: RealtimeHandlers,
  log: { warn(message: string): void },
): { offs: Array<() => void>; live: boolean } {
  const offs: Array<() => void> = []
  try {
    if (typeof (sdk as { subscribe?: unknown }).subscribe !== 'function') throw new Error('bb.sdk.subscribe is missing')
    offs.push(
      sdk.subscribe({
        event: 'thread:changed',
        callback: (message) => handlers.threadChanged(message as unknown as ThreadChangedMessage),
      }),
    )
    offs.push(
      sdk.subscribe({
        event: 'realtime:connection',
        callback: (message) => handlers.connection(message as unknown as RealtimeConnectionMessage),
      }),
    )
    return { offs, live: true }
  } catch (error) {
    for (const off of offs) safeOff(off)
    log.warn(`realtime subscription unavailable, using lifecycle events and sweeps: ${errorText(error)}`)
    return { offs: [], live: false }
  }
}

export function safeOff(off: () => void): void {
  try {
    off()
  } catch {
    // already gone
  }
}

export interface TurnFailedInfo {
  threadId: string
  category: string | null
  rateLimits: {
    status: string
    providerId: string
    windows: ReadonlyArray<{ resetsAtMs: number | null; status: string }>
  } | null
}

export interface LifecycleHandlers {
  interactionPending(thread: ThreadResponse, interaction: PendingInteraction): void
  created(thread: ThreadResponse): void
  active(thread: ThreadResponse): void
  idle(thread: ThreadResponse, lastAssistantText: string | null): void
  failed(thread: ThreadResponse, error: string | null): void
  turnFailed(info: TurnFailedInfo): void
  removed(thread: ThreadResponse): void
  unarchived(thread: ThreadResponse): void
  read(thread: ThreadResponse): void
  events(thread: ThreadResponse): void
  parentChanged(thread: ThreadResponse): void
  cancelled(thread: ThreadResponse): void
  queue(threadId: string, delta: number): void
}

/** Registers every lifecycle listener the model needs (SPEC §10.3 lifecycle row). */
export function connectLifecycle(events: PluginEvents, h: LifecycleHandlers): void {
  events.on('interaction.pending', ({ thread, interaction }) => h.interactionPending(thread, interaction))
  events.on('thread.created', ({ thread }) => h.created(thread))
  events.on('thread.active', ({ thread }) => h.active(thread))
  events.on('thread.idle', ({ thread, lastAssistantText }) => h.idle(thread, lastAssistantText))
  events.on('thread.failed', ({ thread, error }) => h.failed(thread, error))
  events.on('turn.failed', (event) =>
    h.turnFailed({
      threadId: event.threadId,
      category: event.errorInfo?.category ?? null,
      rateLimits:
        event.rateLimits === null
          ? null
          : {
              status: event.rateLimits.status,
              providerId: event.rateLimits.providerId,
              windows: event.rateLimits.windows.map((w) => ({ resetsAtMs: w.resetsAtMs, status: w.status })),
            },
    }),
  )
  events.on('thread.archived', ({ thread }) => h.removed(thread))
  events.on('thread.deleted', ({ thread }) => h.removed(thread))
  events.on('thread.unarchived', ({ thread }) => h.unarchived(thread))
  events.on('experimental_thread.read', ({ thread }) => h.read(thread))
  events.on('experimental_thread.events', ({ thread }) => h.events(thread))
  events.on('experimental_thread.parentChanged', ({ thread }) => h.parentChanged(thread))
  events.on('experimental_thread.settled', (event) => {
    switch (event.outcome) {
      case 'completed':
        h.idle(event.thread, event.lastAssistantText)
        break
      case 'failed':
        h.failed(event.thread, event.error)
        break
      case 'cancelled':
        h.cancelled(event.thread)
        break
      case 'archived':
      case 'deleted':
        h.removed(event.thread)
        break
    }
  })
  events.on('message.queued', ({ entry }) => h.queue(entry.threadId, +1))
  events.on('message.dispatched', ({ entry }) => h.queue(entry.threadId, -1))
  events.on('message.cancelled', ({ entry }) => h.queue(entry.threadId, -1))
}
