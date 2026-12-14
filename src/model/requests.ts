// Requests (attention): bb PendingInteraction → contract `Request` (SPEC §6.7, §10.4, §10.6), with danger detection
// (§5.5, danger.ts). Also the v1-native resolution helpers the intents need (§5.4, §10.7): approval grants rebuilt from
// the STORED interaction and answer validation against the stored questions. Pure. Owned by WP-1.
import { z } from 'zod'
import type { AnswerValue, Approval, CommandAction, Decision, FileChange, ProjectRef, Question, Request, Title } from '../contract/v1.ts'
import type { PendingInteraction, Sdk } from '../shared/sdk-types.ts'
import { commandDanger, toolDanger } from './danger.ts'
import { serviceName, splitMcpTool } from './now.ts'
import { clip, oneLine } from './text.ts'

type Loose = Record<string, unknown>
const str = (value: unknown): string | null => (typeof value === 'string' && value !== '' ? value : null)
const obj = (value: unknown): Loose | null =>
  typeof value === 'object' && value !== null && !Array.isArray(value) ? (value as Loose) : null
const arr = (value: unknown): unknown[] => (Array.isArray(value) ? value : [])

const DECISIONS: readonly Decision[] = ['allow_once', 'allow_for_session', 'deny']
export const MAX_PLAN_CHARS = 32_768

/** Where a request sits: everything `normaliseRequest` cannot know from the interaction alone. */
export interface RequestContext {
  familyId: string
  title: Title
  breadcrumb: Request['breadcrumb']
  project: ProjectRef
  /** display name, only when not the dominant provider */
  provider: string | null
  providerName: string
  model: string | null
  /** file list of a file_change approval, read from its timeline item; null until read */
  files: FileChange[] | null
}

/** Exactly bb's availableDecisions, in a stable order. */
export function decisionsOf(payload: Loose): Decision[] {
  const offered = new Set(arr(payload.availableDecisions))
  return DECISIONS.filter((d) => offered.has(d))
}

const iso = (ms: number) => new Date(ms).toISOString()
const clipOrNull = (text: string | null, max: number): string | null => (text === null ? null : clip(text, max))

/** Counts per action kind: «читает 3 файла» (SPEC §6.7 command body). */
export function commandActions(actions: unknown): CommandAction[] {
  const counts = new Map<CommandAction['kind'], number>()
  for (const raw of arr(actions)) {
    const type = str(obj(raw)?.type)
    const kind: CommandAction['kind'] = type === 'read' ? 'read' : type === 'listFiles' ? 'list' : type === 'search' ? 'search' : 'other'
    counts.set(kind, (counts.get(kind) ?? 0) + 1)
  }
  return (['read', 'list', 'search', 'other'] as const).filter((k) => counts.has(k)).map((kind) => ({ kind, n: counts.get(kind) ?? 0 }))
}

/** Plan steps: numbered items, else top-level bullets («План готов: 7 шагов»). */
export function planSteps(markdown: string): number {
  const lines = markdown.split('\n')
  const numbered = lines.filter((line) => /^\s{0,3}\d+[.)]\s+\S/.test(line)).length
  if (numbered > 0) return numbered
  return lines.filter((line) => /^[-*+]\s+\S/.test(line)).length
}

/**
 * Normalises a bb interaction. Only `pending` ones map; anything bb may add later falls back to the generic form
 * («Этот запрос нужно открыть в bb»), so a request is never lost.
 */
export function normaliseRequest(pi: PendingInteraction, ctx: RequestContext): Request | null {
  if (pi.status !== 'pending') return null
  const payload = obj(pi.payload) ?? {}
  const base = {
    id: pi.id,
    threadId: pi.threadId,
    familyId: ctx.familyId,
    createdAt: iso(pi.createdAt),
    expiresAt: typeof pi.expiresAt === 'number' ? iso(pi.expiresAt) : null,
    title: ctx.title,
    breadcrumb: ctx.breadcrumb,
    project: ctx.project,
    provider: ctx.provider,
    providerName: ctx.providerName,
    model: ctx.model,
  }
  const kind = str(payload.kind) ?? ''
  const form = questionForm(pi)
  if (form !== null) return { ...base, kind: 'question', question: { questions: form.questions.slice(0, 20) } }
  if (kind === 'approval') {
    const subject = obj(payload.subject) ?? {}
    const decisions = decisionsOf(payload)
    const reason = str(payload.reason)
    const approval = (extra: Partial<Approval> & Pick<Approval, 'subject' | 'danger'>): Request => ({
      ...base,
      kind: 'approval',
      approval: {
        decisions: decisions.length > 0 ? decisions : ['deny'],
        reason: reason === null ? null : clip(reason, 4_000),
        ...extra,
      },
    })
    switch (str(subject.kind)) {
      case 'command': {
        const text = str(subject.command) ?? ''
        return approval({
          subject: 'command',
          command: { text: clip(text, 64_000), cwd: clipOrNull(str(subject.cwd), 4_000), actions: commandActions(subject.actions) },
          danger: commandDanger(text),
        })
      }
      case 'file_change':
        return approval({ subject: 'file_change', files: (ctx.files ?? []).slice(0, 200), danger: null })
      case 'permission_grant': {
        const permissions = obj(subject.permissions)
        const fs = obj(permissions?.fileSystem)
        const network = obj(permissions?.network)
        const paths = (value: unknown) => arr(value).filter((p): p is string => typeof p === 'string').slice(0, 100)
        return approval({
          subject: 'permission_grant',
          grant: { read: paths(fs?.read), write: paths(fs?.write), network: network?.enabled === true },
          danger: null,
        })
      }
      case 'tool_use': {
        const raw = str(subject.tool) ?? 'tool'
        const mcp = splitMcpTool(raw)
        const presentation = obj(subject.presentation)
        const label = str(presentation?.title) ?? str(obj(presentation?.label)?.pending)
        const tool = mcp?.tool ?? raw
        return approval({
          subject: 'tool_use',
          tool: {
            service: mcp === null ? null : clip(serviceName(mcp.server), 100),
            tool: clip(tool, 200),
            label: label === null ? null : clip(oneLine(label), 500),
            detail: str(presentation?.detail) === null ? null : clip(str(presentation?.detail) ?? '', 2_000),
          },
          danger: toolDanger(tool),
        })
      }
      case 'plan': {
        const markdown = (str(subject.plan) ?? '').slice(0, MAX_PLAN_CHARS)
        return {
          ...base,
          kind: 'plan',
          plan: { markdown, steps: planSteps(markdown), path: clipOrNull(str(subject.planFilePath), 4_000) },
        }
      }
      default:
        return { ...base, kind: 'form', form: { title: clip(ctx.title.text, 500) } }
    }
  }
  // Unknown plugin forms and provider-defined requests stay in bb.
  return { ...base, kind: 'form', form: { title: clip(oneLine(str(payload.title) ?? ctx.title.text), 500) } }
}

// Codex request_user_input_async is a plugin form. Its renderer assigns one-based ids
// by position. Reject the entire form if it cannot be represented losslessly in v1.
const codexQuestions = z.strictObject({
  questions: z.array(z.strictObject({
    title: z.string().max(64_000).regex(/\S/),
    options: z.array(z.string().max(500).regex(/\S/)).min(1).max(50).nullish(),
  })).min(1).max(20),
})

/** Both the snapshot and the re-read before submission must recognise the same forms. */
export function questionForm(pi: PendingInteraction): { source: 'native' | 'codex'; questions: Question[] } | null {
  if (pi.payload.kind === 'user_question') {
    const questions = questionsOf(pi.payload)
    return questions.length > 0 ? { source: 'native', questions } : null
  }
  const { origin, payload } = pi
  if (payload.kind !== 'plugin' || origin?.kind !== 'plugin' ||
      origin.pluginId !== 'provider-codex' || origin.rendererId !== 'async-question') return null
  const parsed = codexQuestions.safeParse(payload.data)
  if (!parsed.success) return null
  const questions = parsed.data.questions.map(({ title, options }, i) => ({
    id: `question-${i + 1}`,
    prompt: title,
    shortLabel: null,
    multiSelect: false,
    allowFreeText: true,
    required: true,
    options: (options ?? []).map((label, j) => ({ value: `option-${j + 1}`, label, description: null })),
  }))
  return { source: 'codex', questions }
}

export function questionsOf(payload: Loose): Question[] {
  return arr(payload.questions).flatMap((raw): Question[] => {
    const q = obj(raw)
    const id = str(q?.id)
    if (q === null || id === null) return []
    return [
      {
        id: clip(id, 200),
        prompt: clip(str(q.prompt) ?? '', 64_000),
        shortLabel: str(q.shortLabel) === null ? null : clip(str(q.shortLabel) ?? '', 200),
        multiSelect: q.multiSelect === true,
        allowFreeText: q.allowFreeText === true,
        required: q.required !== false,
        options: arr(q.options)
          .flatMap((rawOption) => {
            const o = obj(rawOption)
            const value = str(o?.value)
            if (o === null || value === null) return []
            return [{ label: clip(str(o.label) ?? value, 500), value: clip(value, 2_000), description: str(o.description) === null ? null : clip(str(o.description) ?? '', 2_000) }]
          })
          .slice(0, 50),
      },
    ]
  })
}

/** The timeline item a file_change approval points at (its diff lives there, SPEC §6.7). */
export function fileChangeItemId(pi: PendingInteraction): string | null {
  const payload = obj(pi.payload)
  if (payload?.kind !== 'approval') return null
  const subject = obj(payload.subject)
  return subject?.kind === 'file_change' ? str(subject.itemId) : null
}

function relativePath(path: string, root: string | null): string {
  const base = root?.replace(/\/$/, '') ?? ''
  return base !== '' && path.startsWith(`${base}/`) ? path.slice(base.length + 1) : path
}

/** File list with «+12 −3» per file from a fileChange timeline item (diffStats when bb truncated the diff). */
export function fileChangesFromItem(item: Loose | null, envRoot: string | null): FileChange[] {
  if (item === null) return []
  return arr(item.changes).flatMap((raw): FileChange[] => {
    const change = obj(raw)
    const path = str(change?.path)
    if (change === null || path === null) return []
    const kindRaw = str(change.kind)
    const kind: FileChange['kind'] = kindRaw === 'add' || kindRaw === 'delete' ? kindRaw : 'update'
    const diff = str(change.diff)
    const stats = obj(obj(change.truncation)?.diffStats)
    let plus: number | null = typeof stats?.added === 'number' ? stats.added : null
    let minus: number | null = typeof stats?.removed === 'number' ? stats.removed : null
    if ((plus === null || minus === null) && diff !== null) {
      let added = 0
      let removed = 0
      for (const line of diff.split('\n')) {
        if (line.startsWith('+++') || line.startsWith('---')) continue
        if (line.startsWith('+')) added += 1
        else if (line.startsWith('-')) removed += 1
      }
      plus ??= added
      minus ??= removed
    }
    return [{ path: clip(relativePath(path, envRoot), 4_000), kind, plus, minus }]
  })
}

// ---------------------------------------------------------------------------------------------------------------
// Resolution helpers (SPEC §5.4 guards, §10.7): for src/actions (WP-2). Never trust helper input for grants.

type Resolution = Parameters<Sdk['threads']['interactions']['resolve']>[0]['resolution']

/**
 * The resolution bb expects for an approval decision, rebuilt from the stored interaction: only offered decisions;
 * `allow_for_session` of a command / file change carries `subject.sessionGrant`; a permission grant grants exactly
 * `subject.permissions`; a plan is approved with `allow_once` and kept planning with `deny`.
 */
export function approvalResolution(
  pi: PendingInteraction,
  decision: Decision,
): { ok: true; resolution: Resolution } | { ok: false; error: string } {
  const payload = obj(pi.payload) ?? {}
  if (payload.kind !== 'approval') return { ok: false, error: 'not an approval request' }
  if (!decisionsOf(payload).includes(decision)) return { ok: false, error: `decision ${decision} is not offered` }
  if (decision === 'deny') return { ok: true, resolution: { decision: 'deny' } }
  const subject = obj(payload.subject) ?? {}
  let granted: unknown = null
  if (subject.kind === 'permission_grant') granted = subject.permissions ?? null
  else if (decision === 'allow_for_session' && (subject.kind === 'command' || subject.kind === 'file_change')) {
    granted = subject.sessionGrant ?? null
  }
  return { ok: true, resolution: { decision, grantedPermissions: granted as never } }
}

/** Validates answers against the stored questions: known ids, required, single vs multi, known options, free text. */
export function validateAnswers(questions: readonly Question[], answers: Readonly<Record<string, AnswerValue>>): string | null {
  const byId = new Map(questions.map((q) => [q.id, q]))
  for (const id of Object.keys(answers)) if (!byId.has(id)) return `unknown question ${id}`
  for (const q of questions) {
    const answer = answers[q.id]
    const selected = answer?.selected ?? []
    const freeText = answer?.freeText?.trim() ?? ''
    if (selected.length === 0 && freeText === '') {
      if (q.required) return `question ${q.id} needs an answer`
      continue
    }
    if (!q.multiSelect && selected.length > 1) return `question ${q.id} takes one option`
    const values = new Set(q.options.map((o) => o.value))
    const unknown = selected.find((value) => !values.has(value))
    if (unknown !== undefined) return `question ${q.id} has no option ${unknown}`
    if (freeText !== '' && !q.allowFreeText) return `question ${q.id} does not take free text`
  }
  return null
}
