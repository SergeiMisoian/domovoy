// Shared test fixtures: bb list rows, pending interactions, event rows and a
// scriptable fake SDK for the model.
import type { ListRow, PendingInteraction, Sdk } from '../../src/shared/sdk-types.ts'

export const NOW = 1_800_000_000_000

export interface RowOverrides extends Partial<Omit<ListRow, 'runtime' | 'activity'>> {
  displayStatus?: ListRow['runtime']['displayStatus']
  activity?: Partial<ListRow['activity']>
}

/** A list row: idle, read, root, in project proj_1, provider codex. */
export function makeRow(id: string, overrides: RowOverrides = {}): ListRow {
  const { displayStatus, activity, ...rest } = overrides
  const status =
    rest.status ??
    (displayStatus === 'active' || displayStatus === 'starting' || displayStatus === 'stopping'
      ? displayStatus
      : displayStatus === 'error'
        ? 'error'
        : 'idle')
  return {
    id,
    projectId: 'proj_1',
    environmentId: null,
    providerId: 'codex',
    title: `Thread ${id}`,
    titleFallback: null,
    sectionId: null,
    status,
    parentThreadId: null,
    sourceThreadId: null,
    lifecycleOwnerThreadId: null,
    originKind: null,
    originPluginId: null,
    visibility: 'visible',
    parentNotifications: 'auto',
    archivedAt: null,
    pinnedAt: null,
    pinSortKey: null,
    deletedAt: null,
    lastReadAt: NOW - 1_000,
    latestAttentionAt: NOW - 2_000,
    createdAt: NOW - 60_000,
    updatedAt: NOW - 2_000,
    statusChangedAt: NOW - 2_000,
    activity: {
      activeBackgroundAgentCount: 0,
      activeBackgroundCommandCount: 0,
      activePlanModeCount: 0,
      activeWorkflowCount: 0,
      ...activity,
    },
    queuedWork: 'none',
    hasPendingInteraction: false,
    runtime: { displayStatus: displayStatus ?? 'idle', failure: null },
    environmentBranchName: null,
    environmentHostId: null,
    environmentName: null,
    environmentPath: null,
    environmentStatus: null,
    environmentHostLifecycle: null,
    environmentProviderId: null,
    environmentIsWorktree: null,
    environmentWorkspaceDisplayKind: 'other',
    workEnvironmentIds: [],
    ...rest,
  } as ListRow
}

/** Unread done-ish row helper. */
export function unread(row: ListRow): ListRow {
  return { ...row, lastReadAt: null, latestAttentionAt: Math.max(row.latestAttentionAt, NOW - 500) }
}

const base = {
  turnId: 'turn_1',
  createdAt: NOW - 3_000,
  expiresAt: null,
  status: 'pending',
  statusReason: null,
  resolution: null,
  resolvedAt: null,
  providerId: 'codex',
  providerRequestId: 'req_1',
  providerThreadId: 'pthr_1',
}

const grant = { fileSystem: { read: ['/repo'], write: ['/repo/src'] }, network: { enabled: true } }

type PluginForm = Extract<PendingInteraction, { origin: { kind: 'plugin' } }>

export const interactions = {
  command: (id = 'int_cmd', threadId = 'thr_a'): PendingInteraction =>
    ({
      ...base,
      id,
      threadId,
      payload: {
        kind: 'approval',
        availableDecisions: ['allow_once', 'allow_for_session', 'deny'],
        reason: 'needs network',
        subject: { kind: 'command', itemId: 'item_cmd', command: 'npm test\n--watch', cwd: '/repo', actions: [], sessionGrant: grant },
      },
    }) as unknown as PendingInteraction,
  fileChange: (id = 'int_file', threadId = 'thr_a'): PendingInteraction =>
    ({
      ...base,
      id,
      threadId,
      payload: {
        kind: 'approval',
        availableDecisions: ['allow_once', 'deny'],
        reason: null,
        subject: { kind: 'file_change', itemId: 'item_file', writeScope: null, sessionGrant: null },
      },
    }) as unknown as PendingInteraction,
  permission: (id = 'int_perm', threadId = 'thr_a'): PendingInteraction =>
    ({
      ...base,
      id,
      threadId,
      payload: {
        kind: 'approval',
        availableDecisions: ['allow_once', 'allow_for_session', 'deny'],
        reason: 'wants to write',
        subject: { kind: 'permission_grant', itemId: 'item_perm', toolName: 'Bash', permissions: grant },
      },
    }) as unknown as PendingInteraction,
  plan: (id = 'int_plan', threadId = 'thr_a'): PendingInteraction =>
    ({
      ...base,
      id,
      threadId,
      payload: {
        kind: 'approval',
        availableDecisions: ['allow_once', 'deny'],
        reason: null,
        subject: { kind: 'plan', itemId: 'item_plan', plan: '# Plan\n\n1. Read\n2. Write', planFilePath: null },
      },
    }) as unknown as PendingInteraction,
  tool: (id = 'int_tool', threadId = 'thr_a'): PendingInteraction =>
    ({
      ...base,
      id,
      threadId,
      payload: {
        kind: 'approval',
        availableDecisions: ['allow_once', 'deny'],
        reason: null,
        subject: {
          kind: 'tool_use',
          itemId: 'item_tool',
          tool: 'mcp__asana__create_task',
          presentation: { label: { pending: 'Create Asana task', completed: 'Created' }, icon: { glyph: 'check' }, detail: 'in Ops' },
        },
      },
    }) as unknown as PendingInteraction,
  question: (id = 'int_q', threadId = 'thr_a'): PendingInteraction =>
    ({
      ...base,
      id,
      threadId,
      payload: {
        kind: 'user_question',
        questions: [
          {
            id: 'q1',
            prompt: 'Which environment?',
            shortLabel: 'Env',
            multiSelect: false,
            allowFreeText: true,
            required: true,
            options: [
              { label: 'Staging', value: 'staging', description: 'safe' },
              { label: 'Prod', value: 'prod' },
            ],
          },
          { id: 'q2', prompt: 'Notify whom?', multiSelect: true, allowFreeText: false, required: false, options: [{ label: 'Ops', value: 'ops' }, { label: 'Dev', value: 'dev' }] },
        ],
      },
    }) as unknown as PendingInteraction,
  codexQuestion: (id = 'int_async', threadId = 'thr_a'): PluginForm => ({
    ...interactions.pluginForm(id, threadId),
    origin: { kind: 'plugin', pluginId: 'provider-codex', rendererId: 'async-question' },
    payload: {
      kind: 'plugin',
      title: 'Что видно под островком?',
      data: { questions: [{ title: 'Что видно под островком?', options: ['3 кнопки', 'Ответить', 'Ничего'] }] },
    },
  }),
  providerRequest: (id = 'int_other', threadId = 'thr_a'): PendingInteraction =>
    ({ ...base, id, threadId, payload: { kind: 'codex/elicitation', title: 'Fill the form', data: {} } }) as unknown as PendingInteraction,
  pluginForm: (id = 'int_plugin', threadId = 'thr_a'): PluginForm =>
    ({
      id,
      threadId,
      turnId: null,
      createdAt: NOW - 3_000,
      expiresAt: null,
      status: 'pending',
      statusReason: null,
      resolution: null,
      resolvedAt: null,
      origin: { kind: 'plugin', pluginId: 'forms', rendererId: 'form' },
      payload: { kind: 'plugin', title: 'Pick a date', data: {} },
    }),
}

export function itemEvent(
  type: 'item/started' | 'item/completed',
  item: Record<string, unknown>,
  createdAt: number,
  seq = createdAt,
) {
  return {
    id: `evt_${seq}`,
    scope: { kind: 'turn', turnId: 'turn_1' },
    threadId: 'thr_a',
    seq,
    createdAt,
    type,
    data: { providerThreadId: 'pthr_1', item },
  }
}

export const FILE_ITEM = {
  type: 'fileChange',
  id: 'item_file',
  status: 'pending',
  approvalStatus: 'waiting_for_approval',
  changes: [
    { path: '/repo/src/a.ts', kind: 'update', diff: '--- a/src/a.ts\n+++ b/src/a.ts\n@@ -1,2 +1,2 @@\n-old\n+new\n+more\n' },
    { path: '/repo/src/b.ts', kind: 'add', diff: '+x\n' },
  ],
}

/** Records SDK calls; every area used by the model/commands has a scriptable default. */
export interface FakeSdkState {
  rows: Map<string, ListRow>
  interactions: Map<string, PendingInteraction[]>
  events: Map<string, unknown[]>
  outputs: Map<string, string | null>
  calls: Array<{ path: string; args: unknown }>
  failedTurns: Map<string, { retryQueued: boolean }>
}

export function fakeSdk(initial: { rows?: ListRow[]; interactions?: PendingInteraction[] } = {}): {
  sdk: Sdk
  state: FakeSdkState
} {
  const state: FakeSdkState = {
    rows: new Map((initial.rows ?? []).map((row) => [row.id, row])),
    interactions: new Map(),
    events: new Map(),
    outputs: new Map(),
    calls: [],
    failedTurns: new Map(),
  }
  for (const interaction of initial.interactions ?? []) {
    const list = state.interactions.get(interaction.threadId) ?? []
    list.push(interaction)
    state.interactions.set(interaction.threadId, list)
  }
  const record = (path: string, args: unknown) => state.calls.push({ path, args })
  const visible = (row: ListRow) => row.archivedAt === null && row.visibility === 'visible'
  const sdk = {
    threads: {
      list: async (args: { limit: number; offset?: number; threadIds?: readonly string[]; includeHidden?: boolean }) => {
        record('threads.list', args)
        let rows = [...state.rows.values()].filter((row) => visible(row) || (args.includeHidden === true && row.archivedAt === null))
        if (args.threadIds !== undefined) rows = rows.filter((row) => args.threadIds?.includes(row.id))
        const offset = args.offset ?? 0
        return rows.slice(offset, offset + args.limit)
      },
      get: async (args: { threadId: string }) => {
        record('threads.get', args)
        const row = state.rows.get(args.threadId)
        if (row === undefined) throw Object.assign(new Error('thread not found'), { status: 404 })
        return { ...row, failedTurn: state.failedTurns.has(row.id) ? { inputAccepted: true, turnRequestId: 'tr', ...state.failedTurns.get(row.id) } : null }
      },
      // added by WP-1: the settle check reads every descendant (hidden workers included) — SPEC §10.4
      experimental_listDescendants: async (args: { threadIds: readonly string[]; includeHidden?: boolean }) => {
        record('threads.experimental_listDescendants', args)
        const childrenOf = (id: string) =>
          [...state.rows.values()].filter(
            (row) => row.parentThreadId === id && row.archivedAt === null && (args.includeHidden === true || row.visibility === 'visible'),
          )
        const walk = (id: string, out: string[]) => {
          for (const child of childrenOf(id)) {
            out.push(child.id)
            walk(child.id, out)
          }
          return out
        }
        return { threads: args.threadIds.map((threadId) => ({ threadId, descendantIds: walk(threadId, []) })) }
      },
      experimental_backgroundTasks: {
        list: async (args: { threadId: string }) => {
          record('threads.experimental_backgroundTasks.list', args)
          return { backgroundTasks: [] }
        },
      },
      interactions: {
        list: async (args: { threadId: string }) => {
          record('threads.interactions.list', args)
          return state.interactions.get(args.threadId) ?? []
        },
        get: async (args: { threadId: string; interactionId: string }) => {
          record('threads.interactions.get', args)
          for (const list of state.interactions.values()) {
            const found = list.find((i) => i.id === args.interactionId)
            if (found !== undefined) return found
          }
          throw Object.assign(new Error('interaction not found'), { status: 404 })
        },
        resolve: async (args: unknown) => {
          record('threads.interactions.resolve', args)
          return {}
        },
        respond: async (args: unknown) => {
          record('threads.interactions.respond', args)
          return {}
        },
      },
      events: {
        list: async (args: { threadId: string; types?: readonly string[] }) => {
          record('threads.events.list', args)
          const all = (state.events.get(args.threadId) ?? []) as Array<{ type: string }>
          return args.types === undefined ? all : all.filter((event) => args.types?.includes(event.type))
        },
      },
      output: async (args: { threadId: string }) => {
        record('threads.output', args)
        return { output: state.outputs.get(args.threadId) ?? null }
      },
      context: async (args: { threadId: string }) => {
        record('threads.context', args)
        return { usage: { usedTokens: 420_000, modelContextWindow: 1_000_000, estimated: false } }
      },
      defaultExecutionOptions: async (args: { threadId: string }) => {
        record('threads.defaultExecutionOptions', args)
        return { model: 'gpt-test', permissionMode: 'full', reasoningLevel: 'high', serviceTier: null, source: 'thread' }
      },
      open: async (args: unknown) => {
        record('threads.open', args)
        return { delivered: 1 }
      },
      markRead: async (args: unknown) => {
        record('threads.markRead', args)
        return {}
      },
      send: async (args: unknown) => {
        record('threads.send', args)
        return { ok: true, delivery: 'sent', messageSequence: 1 }
      },
      stop: async (args: unknown) => {
        record('threads.stop', args)
        return { ok: true, status: 'stopping' }
      },
      archive: async (args: unknown) => {
        record('threads.archive', args)
        return { archivedThreadIds: [] }
      },
      retry: async (args: unknown) => {
        record('threads.retry', args)
        return { ok: true, delivery: 'sent', attempt: 2, turnRequestId: 'tr' }
      },
    },
    projects: {
      list: async () => {
        record('projects.list', {})
        return [{ id: 'proj_1', name: 'Рабочий хаб' }]
      },
    },
    providers: {
      list: async () => {
        record('providers.list', {})
        return [{ id: 'codex', displayName: 'Codex' }]
      },
    },
    system: {
      usageLimits: async () => {
        record('system.usageLimits', {})
        return { codex: { status: 'ok', accountEmail: null, planLabel: null, windows: [{ label: '5h', usedPercent: 12, resetsAt: null }] } }
      },
      version: async () => ({ currentVersion: '0.52.0' }),
    },
    plugins: {
      token: async () => ({ ok: true, token: 'tok-123' }),
    },
  }
  return { sdk: sdk as unknown as Sdk, state }
}

export function callsTo(state: FakeSdkState, path: string): unknown[] {
  return state.calls.filter((call) => call.path === path).map((call) => call.args)
}

export function delay(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms))
}

/** Polls until `check` returns true (or fails after `timeoutMs`). */
export async function until(check: () => boolean | Promise<boolean>, timeoutMs = 3_000, what = 'condition'): Promise<void> {
  const started = Date.now()
  while (!(await check())) {
    if (Date.now() - started > timeoutMs) throw new Error(`timed out waiting for ${what}`)
    await delay(10)
  }
}
