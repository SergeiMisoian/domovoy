// POST /command: validation (zod) and execution against bb.
import { z } from 'zod'
import type { Command, CommandResult } from './contract.ts'
import * as D from './derive.ts'
import { clientSettingsPatchSchema, patchToSettingValues, type SettingsValues } from './settings.ts'
import type { PendingInteraction, Sdk } from './sdk-types.ts'

const id = z.string().min(1).max(200)
const text = z.string().max(64_000)
const decision = z.enum(['allow_once', 'allow_for_session', 'deny'])

export const commandSchema = z.discriminatedUnion('type', [
  z.object({ type: z.literal('open'), threadId: id }).strict(),
  z.object({ type: z.literal('approve'), threadId: id, interactionId: id, decision }).strict(),
  z
    .object({
      type: z.literal('answer'),
      threadId: id,
      interactionId: id,
      answers: z.record(
        z.string().min(1).max(200),
        z.object({ selected: z.array(z.string().max(2_000)).max(100), freeText: text.optional() }).strict(),
      ),
    })
    .strict(),
  z
    .object({ type: z.literal('deny-with-message'), threadId: id, interactionId: id, message: text.trim().min(1) })
    .strict(),
  z.object({ type: z.literal('reply'), threadId: id, text: text.trim().min(1), mode: z.enum(['auto', 'steer', 'queue']) }).strict(),
  z.object({ type: z.literal('stop'), threadId: id }).strict(),
  z.object({ type: z.literal('mark-read'), threadId: id }).strict(),
  z.object({ type: z.literal('archive'), threadId: id }).strict(),
  z.object({ type: z.literal('retry'), threadId: id }).strict(),
  z.object({ type: z.literal('set-settings'), patch: clientSettingsPatchSchema }).strict(),
  z.object({ type: z.literal('pong'), at: z.number().finite() }).strict(),
])

// Compile-time check that the schema and the contract describe the same commands.
type SchemaCommand = z.infer<typeof commandSchema>
type _CommandTypesMatch = [SchemaCommand['type']] extends [Command['type']]
  ? [Command['type']] extends [SchemaCommand['type']]
    ? true
    : never
  : never
const _commandTypesMatch: _CommandTypesMatch = true
void _commandTypesMatch

export type ParsedCommand = SchemaCommand

export function parseCommand(body: unknown): { ok: true; command: ParsedCommand } | { ok: false; error: string } {
  const parsed = commandSchema.safeParse(body)
  if (parsed.success) return { ok: true, command: parsed.data }
  const issue = parsed.error.issues[0]
  const where = issue?.path.length ? ` at ${issue.path.join('.')}` : ''
  return { ok: false, error: `invalid command${where}: ${issue?.message ?? 'unknown error'}` }
}

/** What command execution needs from the plugin; injected so tests can fake it. */
export interface CommandDeps {
  sdk: Sdk
  /** Saves bb plugin settings (bb validates against the declared schemas). */
  setSettings(values: Partial<SettingsValues>): Promise<void>
  /** Records a helper heartbeat. */
  onPong(at: number): void
  /** Optional hint to the model that a thread changed because of a command. */
  touched?(threadId: string): void
}

export interface CommandOutcome {
  status: 200 | 400 | 404 | 409
  result: CommandResult
}

const SEND_MODES = { auto: 'auto', steer: 'steer-if-active', queue: 'queue-if-active' } as const

function ok(message?: string): CommandOutcome {
  return { status: 200, result: message === undefined ? { ok: true } : { ok: true, message } }
}
function fail(status: 400 | 404 | 409, error: string): CommandOutcome {
  return { status, result: { ok: false, error } }
}

function bbError(error: unknown): CommandOutcome {
  const status = typeof (error as { status?: unknown })?.status === 'number' ? (error as { status: number }).status : 0
  const message = error instanceof Error ? error.message : String(error)
  if (status === 404) return fail(404, message)
  return fail(409, message)
}

async function pendingInteraction(
  sdk: Sdk,
  threadId: string,
  interactionId: string,
): Promise<{ ok: true; interaction: PendingInteraction } | { ok: false; outcome: CommandOutcome }> {
  let interaction: PendingInteraction
  try {
    interaction = await sdk.threads.interactions.get({ threadId, interactionId })
  } catch (error) {
    return { ok: false, outcome: bbError(error) }
  }
  if (interaction.threadId !== threadId) {
    return { ok: false, outcome: fail(404, 'interaction belongs to another thread') }
  }
  if (interaction.status !== 'pending') {
    return { ok: false, outcome: fail(409, `interaction is ${interaction.status}, not pending`) }
  }
  return { ok: true, interaction }
}

function textInput(value: string) {
  return [{ type: 'text' as const, text: value, mentions: [] }]
}

/** Executes one validated command. Never throws: bb refusals become ok:false. */
export async function executeCommand(command: ParsedCommand, deps: CommandDeps): Promise<CommandOutcome> {
  const { sdk } = deps
  try {
    switch (command.type) {
      case 'open': {
        const { delivered } = await sdk.threads.open({ threadId: command.threadId, file: null })
        try {
          await sdk.threads.markRead({ threadId: command.threadId })
        } catch {
          // Opening matters more than the read mark.
        }
        deps.touched?.(command.threadId)
        return ok(`delivered=${delivered}`)
      }
      case 'approve': {
        const found = await pendingInteraction(sdk, command.threadId, command.interactionId)
        if (!found.ok) return found.outcome
        const resolution = D.approvalResolution(found.interaction, command.decision)
        if (!resolution.ok) return fail(400, resolution.error)
        await sdk.threads.interactions.resolve({
          threadId: command.threadId,
          interactionId: command.interactionId,
          resolution: resolution.resolution,
        })
        deps.touched?.(command.threadId)
        return ok()
      }
      case 'answer': {
        const found = await pendingInteraction(sdk, command.threadId, command.interactionId)
        if (!found.ok) return found.outcome
        const mapped = D.mapInteraction(found.interaction, { lang: 'en' })
        if (mapped === null || mapped.kind !== 'question') {
          return fail(400, 'this request is not a question; answer it in bb')
        }
        const problem = D.validateAnswers(mapped.questions, command.answers)
        if (problem !== null) return fail(400, problem)
        const answers: Record<string, { selected: string[]; freeText?: string }> = {}
        for (const [questionId, answer] of Object.entries(command.answers)) {
          const freeText = answer.freeText?.trim()
          answers[questionId] =
            freeText === undefined || freeText === '' ? { selected: answer.selected } : { selected: answer.selected, freeText }
        }
        await sdk.threads.interactions.resolve({
          threadId: command.threadId,
          interactionId: command.interactionId,
          resolution: { kind: 'user_answer', answers },
        })
        deps.touched?.(command.threadId)
        return ok()
      }
      case 'deny-with-message': {
        const found = await pendingInteraction(sdk, command.threadId, command.interactionId)
        if (!found.ok) return found.outcome
        const resolution = D.approvalResolution(found.interaction, 'deny')
        if (!resolution.ok) return fail(400, resolution.error)
        await sdk.threads.interactions.resolve({
          threadId: command.threadId,
          interactionId: command.interactionId,
          resolution: resolution.resolution,
        })
        const sent = await sdk.threads.send({ threadId: command.threadId, mode: 'auto', input: textInput(command.message) })
        deps.touched?.(command.threadId)
        return ok(sent.delivery === 'queued' ? 'denied; message queued' : 'denied; message sent')
      }
      case 'reply': {
        const sent = await sdk.threads.send({
          threadId: command.threadId,
          mode: SEND_MODES[command.mode],
          input: textInput(command.text),
        })
        deps.touched?.(command.threadId)
        return ok(sent.delivery)
      }
      case 'stop': {
        const result = await sdk.threads.stop({ threadId: command.threadId })
        deps.touched?.(command.threadId)
        return ok(result.status)
      }
      case 'mark-read':
        await sdk.threads.markRead({ threadId: command.threadId })
        deps.touched?.(command.threadId)
        return ok()
      case 'archive':
        await sdk.threads.archive({ threadId: command.threadId })
        deps.touched?.(command.threadId)
        return ok()
      case 'retry': {
        const result = await sdk.threads.retry({ threadId: command.threadId })
        deps.touched?.(command.threadId)
        return ok(result.delivery)
      }
      case 'set-settings': {
        const values = patchToSettingValues(command.patch)
        if (Object.keys(values).length === 0) return ok('nothing to change')
        try {
          await deps.setSettings(values)
        } catch (error) {
          return fail(400, error instanceof Error ? error.message : String(error))
        }
        return ok()
      }
      case 'pong':
        deps.onPong(command.at)
        return ok()
    }
  } catch (error) {
    return bbError(error)
  }
}
