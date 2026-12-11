// Sweeps (SPEC §10.3 `sweep`): the full read of bb at start, on a realtime reconnect and every 5 min as a safety net.
// `threads.list({limit:200, offset})` paged until short (≈ 2 pages / 480 KB / 12 ms for 315 threads),
// `projects.list({includePersonal:true})` and `providers.list()`. Never `threads.timeline` or `experimental_headState`.
// Owned by WP-1.
import type { ListRow, Sdk } from '../shared/sdk-types.ts'
import type { ThreadStore } from './store.ts'
import { errorText } from './text.ts'

export const PAGE = 200
export const SWEEP_INTERVAL_MS = 5 * 60_000

export interface SweepResult {
  rows: ListRow[]
  /** ids the store had that no page returned (moved between pages, archived, deleted): confirm by id */
  missing: string[]
  /** threads with `hasPendingInteraction` (their interactions are listed next) */
  pending: string[]
  /** threads with pending interactions in the store whose row no longer says so */
  cleared: string[]
}

/** Every visible, unarchived thread, paged until a short page. */
export async function listAllRows(sdk: Sdk, signal?: AbortSignal): Promise<ListRow[]> {
  const rows: ListRow[] = []
  for (let offset = 0; ; offset += PAGE) {
    const page = await sdk.threads.list({ limit: PAGE, offset, archived: false, ...(signal === undefined ? {} : { signal }) })
    rows.push(...page)
    if (page.length < PAGE || offset > 50_000) return rows
  }
}

/** Project and provider names (each failure is non-fatal: names fall back to ids). */
export async function readNames(
  sdk: Sdk,
  store: ThreadStore,
  log: { debug(message: string): void },
): Promise<void> {
  const [projects, providers] = await Promise.all([
    sdk.projects.list({ includePersonal: true }).catch((error: unknown) => {
      log.debug(`projects.list failed: ${errorText(error)}`)
      return null
    }),
    sdk.providers.list().catch((error: unknown) => {
      log.debug(`providers.list failed: ${errorText(error)}`)
      return null
    }),
  ])
  if (projects !== null) {
    store.projects.clear()
    for (const project of projects as Array<{ id: string; name: string }>) store.projects.set(project.id, project.name)
  }
  if (providers !== null) {
    store.providers.clear()
    for (const provider of providers as Array<{ id: string; displayName: string }>) store.providers.set(provider.id, provider.displayName)
  }
}

/**
 * Applies one sweep's rows. Rows touched by an event after the sweep started (`seqAtStart`) keep the event's data
 * (a stale page never overwrites a newer event or resurrects an archived / deleted thread).
 */
export function applySweep(store: ThreadStore, rows: readonly ListRow[], seqAtStart: number): SweepResult {
  const seen = new Set<string>()
  for (const row of rows) {
    seen.add(row.id)
    if (store.touchedSince(row.id, seqAtStart)) continue
    store.applyRow(row)
  }
  const missing = [...store.rows.keys()].filter((id) => !seen.has(id) && !store.touchedSince(id, seqAtStart))
  const pending = rows.filter((row) => row.hasPendingInteraction && store.rows.has(row.id)).map((row) => row.id)
  const pendingSet = new Set(pending)
  const cleared = new Set<string>()
  for (const entry of store.interactions.values()) {
    const threadId = entry.raw.threadId
    if (!pendingSet.has(threadId) && !store.touchedSince(threadId, seqAtStart)) cleared.add(threadId)
  }
  return { rows: [...rows], missing, pending, cleared: [...cleared] }
}
