// Resolutions built from the STORED interaction (SPEC §5.4 guards, §10.7 step 2). Pure: no SDK calls, no clock.
// Owned by WP-2 (plugin-server).
//
// The helper only names a request id and a choice. Everything that reaches bb — the decision, the granted
// permissions, the answer values — is checked against what `interactions.get` returned just now:
//   - the interaction must still be `pending` and not past `expiresAt`;
//   - a decision must be one of `availableDecisions`;
//   - grants come from the subject (`permissions` for a permission grant, `sessionGrant` for a session allow),
//     never from helper input;
//   - answers must name known questions and options, honour single choice, `required` and `allowFreeText`.
// The grant and answer rules themselves live in WP-1's src/model/requests.ts (one source of truth with the
// normalisation that produced the request the helper shows); this module adapts them to intent results.
import type { AnswerValue, Decision, IntentErrorCode } from '../contract/v1.ts'
import { approvalResolution, questionForm, validateAnswers } from '../model/requests.ts'
import type { PendingInteraction, Sdk } from '../shared/sdk-types.ts'

type Resolution = Parameters<Sdk['threads']['interactions']['resolve']>[0]['resolution']
type FormValue = Parameters<Sdk['threads']['interactions']['respond']>[0]['value']

export type Refusal = { ok: false; code: IntentErrorCode; message: string }
export type Planned = { ok: true; resolution: Resolution } | { ok: true; value: FormValue }

/** What the stored interaction is, in contract terms. Unsupported forms open in bb. */
export type StoredKind = 'approval' | 'plan' | 'question' | 'form'

type Loose = Record<string, unknown>
const obj = (value: unknown): Loose | null =>
  typeof value === 'object' && value !== null && !Array.isArray(value) ? (value as Loose) : null

export function storedKind(interaction: PendingInteraction): StoredKind {
  const payload = obj(interaction.payload) ?? {}
  if (payload.kind === 'approval') return obj(payload.subject)?.kind === 'plan' ? 'plan' : 'approval'
  return questionForm(interaction) === null ? 'form' : 'question'
}

/** Guard 1: still pending and not expired (SPEC §5.4 «Запрос уже решён в bb» / «Запрос истёк»). */
export function checkPending(interaction: PendingInteraction, now: number): Refusal | null {
  if (interaction.status !== 'pending') {
    return { ok: false, code: 'already_resolved', message: `request is ${interaction.status}` }
  }
  const expiresAt = (interaction as { expiresAt?: number | null }).expiresAt
  if (typeof expiresAt === 'number' && expiresAt <= now) return { ok: false, code: 'expired', message: 'request expired' }
  return null
}

/** Guard 2: the decision for an approval or plan, with grants rebuilt from the stored subject. */
export function decisionResolution(interaction: PendingInteraction, decision: Decision): Planned | Refusal {
  const planned = approvalResolution(interaction, decision)
  return planned.ok ? planned : { ok: false, code: 'invalid', message: planned.error }
}

/** Guard 3: answers validated against the stored questions; free text trimmed, empty free text dropped. */
export function answerResolution(interaction: PendingInteraction, answers: Readonly<Record<string, AnswerValue>>): Planned | Refusal {
  if (interaction.payload.kind === 'approval') return { ok: false, code: 'invalid', message: 'this request is not a question' }
  const form = questionForm(interaction)
  if (form === null) return { ok: false, code: 'unsupported', message: 'open this request in bb' }
  const { questions } = form
  const clean: Record<string, { selected: string[]; freeText?: string }> = Object.create(null)
  for (const [id, value] of Object.entries(answers)) {
    const selected = [...new Set(value.selected)]
    const freeText = value.freeText?.trim() ?? ''
    if (form.source === 'codex' && selected.length > 0 && freeText !== '') {
      return { ok: false, code: 'invalid', message: `question ${id} takes either a choice or free text` }
    }
    clean[id] = freeText === '' ? { selected } : { selected, freeText }
  }
  const problem = validateAnswers(questions, clean)
  if (problem !== null) return { ok: false, code: 'invalid', message: problem }
  // Unanswered optional questions are left out, as bb's own answer form does.
  const out: Record<string, { selected: string[]; freeText?: string }> = {}
  for (const q of questions) {
    const answer = clean[q.id]
    if (answer !== undefined && (answer.selected.length > 0 || answer.freeText !== undefined)) out[q.id] = answer
  }
  if (form.source === 'codex') return { ok: true, value: { answers: out } }
  return { ok: true, resolution: { kind: 'user_answer', answers: out } }
}
