// Type aliases derived from the public SDK surface (most response types are not
// exported by name). Type-only: nothing here exists at runtime.
import type { BbPluginApi, PluginThreadEventPayloads } from '@get-bb/plugin-sdk'

export type Sdk = BbPluginApi['sdk']
/** One row of `threads.list` (the sidebar-level thread summary). */
export type ListRow = Awaited<ReturnType<Sdk['threads']['list']>>[number]
export type DisplayStatus = ListRow['runtime']['displayStatus']
export type ThreadResponse = PluginThreadEventPayloads['thread.created']['thread']
export type PendingInteraction = Awaited<ReturnType<Sdk['threads']['interactions']['get']>>
export type InteractionPayload = PendingInteraction['payload']
export type EventRow = Awaited<ReturnType<Sdk['threads']['events']['list']>>[number]
export type ProjectRow = Awaited<ReturnType<Sdk['projects']['list']>>[number]
export type ProviderRow = Awaited<ReturnType<Sdk['providers']['list']>>[number]
export type UsageLimits = Awaited<ReturnType<Sdk['system']['usageLimits']>>

/** The `thread:changed` realtime message, reduced to the fields the model reads. */
export interface ThreadChangedMessage {
  readonly id?: string | undefined
  readonly changes: readonly string[]
  readonly metadata?:
    | {
        readonly hasPendingInteraction?: boolean | undefined
        readonly eventTypes?: readonly string[] | undefined
        readonly backgroundActivityChanged?: boolean | undefined
        readonly statusChange?:
          | {
              readonly status: ListRow['status']
              readonly runtime: ListRow['runtime']
              readonly activity: ListRow['activity']
              readonly latestAttentionAt: number
              readonly statusChangedAt: number
              readonly updatedAt: number
            }
          | undefined
      }
    | undefined
}

export interface RealtimeConnectionMessage {
  readonly state: 'connected' | 'connecting' | 'disconnected'
  readonly reconnected: boolean
}
