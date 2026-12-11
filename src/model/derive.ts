// LEGACY compatibility shim (WP-1). The foundation's v0 derivation is gone; the v1 rules live in the sibling modules
// (classify · families · rank · ears · now · result · requests · settle · stall · transients · view).
//
// Only WP-2's foundation command executor (src/actions/commands.ts) still imports this file, for the three request
// helpers below. They delegate to the v1 implementations in requests.ts, so grants and answer validation have one
// source of truth. Delete this file when src/actions stops importing it.
import type { Question } from '../contract/v1.ts'
import type { PendingInteraction } from '../shared/sdk-types.ts'
import { questionsOf } from './requests.ts'

export { approvalResolution, validateAnswers } from './requests.ts'

/** What the v0 executor needs from an interaction: whether it is a question, and its questions. */
export type MappedInteraction = { kind: 'question'; questions: Question[] } | { kind: 'other' }

/** v0 shape of `mapInteraction` (questions only; `ctx` is ignored). Only pending interactions map. */
export function mapInteraction(pi: PendingInteraction, _ctx?: { lang: 'ru' | 'en' }): MappedInteraction | null {
  if (pi.status !== 'pending') return null
  const payload = pi.payload as unknown as Record<string, unknown>
  if (payload.kind !== 'user_question') return { kind: 'other' }
  return { kind: 'question', questions: questionsOf(payload) }
}
