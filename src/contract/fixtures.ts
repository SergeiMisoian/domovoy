// Contract fixtures: realistic, complete examples of every `domovoy.v1` payload.
//
// Owned by WP-0 (lead) with the contract. test/contract.test.ts writes each entry to src/contract/fixtures/<name>.json
// (plus index.json), validates it with the zod schema it names, and the Swift selftest decodes and re-encodes every
// file. Views, the renderer and the demo player use these files as their reference data (SPEC §10.6).
//
// The scene is the user's real afternoon (SPEC §0, final-mockup.html): a 24-child judge fan-out with a hoisted
// grandchild question, approvals of all four subjects (incl. a dangerous Slack send and a force push), a plan, a form,
// a rate-limited failure, a silent import, a concurrency-queued README, an unread Fireflies digest.
import type {
  ClientMessage,
  Family,
  Handshake,
  Health,
  HelperSettings,
  Intent,
  IntentResult,
  Meter,
  NowLine,
  Patch,
  ProjectRef,
  Request,
  Result,
  SchemaName,
  Seg,
  ServerMessage,
  Snapshot,
  Title,
  Transient,
} from './v1.ts'

/** Fixture clock: Fri 11 Dec 2026, 17:42 (the mockup's menu-bar time). */
export const FIXTURE_NOW = Date.UTC(2026, 11, 11, 17, 42, 0)
const iso = (ms: number) => new Date(ms).toISOString()
/** Minutes before FIXTURE_NOW. */
const ago = (minutes: number) => iso(FIXTURE_NOW - Math.round(minutes * 60_000))
const NOW = iso(FIXTURE_NOW)

const title = (tag: string | null, text: string): Title => ({ tag, text })

const P = {
  alpina: { id: 'prj_alpina', name: 'Alpina AI', mark: 0 },
  hub: { id: 'prj_hub', name: 'Рабочий хаб', mark: 1 },
  plugins: { id: 'prj_bbplugins', name: 'bb-plugins', mark: 2 },
  alps: { id: 'prj_alps2alps', name: 'Alps2Alps', mark: 3 },
} satisfies Record<string, ProjectRef>

const SETTINGS: HelperSettings = {
  hotkey: 'ctrl+option+k',
  showWork: 'always',
  signals: 'all',
  sound: true,
  volume: 25,
  debugLog: false,
  meters: true,
}

const CODEX = { provider: null, providerName: 'Codex', model: 'gpt-5.5 high' } as const

// ---------------------------------------------------------------------------------------------------------------
// Requests (oldest first)

const REQ_QUESTION: Request = {
  id: 'req_q_judge',
  kind: 'question',
  threadId: 'thr_judge_r1',
  familyId: 'thr_judge',
  createdAt: ago(3),
  expiresAt: null,
  title: title(null, 'Судья r1 · таймаут'),
  breadcrumb: [
    { threadId: 'thr_judge', title: title('research', 'Judge eval harness') },
    { threadId: 'thr_judge_batch', title: title(null, 'Прогон судей · партия 1') },
  ],
  project: P.alpina,
  ...CODEX,
  question: {
    questions: [
      {
        id: 'q1',
        prompt: 'Кейс 19 упирается в таймаут 60 с у судьи. Поднять таймаут до 120 с или пропустить кейс и продолжить прогон?',
        shortLabel: 'Таймаут судьи',
        multiSelect: false,
        allowFreeText: true,
        required: true,
        options: [
          { label: 'Поднять до 120 с', value: 'raise', description: 'Прогон станет дольше примерно на 6 мин' },
          { label: 'Оставить 60 с', value: 'keep', description: 'Кейс 19 снова упадёт по таймауту' },
          { label: 'Пропустить кейс 19', value: 'skip', description: 'Итог будет по 23 кейсам' },
        ],
      },
    ],
  },
}

const REQ_SEND: Request = {
  id: 'req_send_slack',
  kind: 'approval',
  threadId: 'thr_slack',
  familyId: 'thr_slack',
  createdAt: ago(2.67),
  expiresAt: null,
  title: title('ops', 'Ответы в #ops-alerts'),
  breadcrumb: [],
  project: P.hub,
  provider: 'Claude',
  providerName: 'Claude',
  model: 'Sonnet 4.5',
  approval: {
    subject: 'command',
    decisions: ['allow_once', 'allow_for_session', 'deny'],
    reason: 'Подтвердить трансфер в канале',
    command: {
      text: 'bb slack post "#ops-alerts" \\\n  "Трансфер 14:30 Kalinka → аэропорт"',
      cwd: '~/Documents/Codex/Amitours',
      actions: [{ kind: 'other', n: 1 }],
    },
    danger: 'send',
  },
}

const REQ_FORCE_PUSH: Request = {
  id: 'req_force_push',
  kind: 'approval',
  threadId: 'thr_merge',
  familyId: 'thr_merge',
  createdAt: ago(2.33),
  expiresAt: null,
  title: title('fix', 'worktree merge conflict'),
  breadcrumb: [],
  project: P.plugins,
  ...CODEX,
  approval: {
    subject: 'command',
    decisions: ['allow_once', 'deny'],
    reason: 'Ветка переписана после rebase на main',
    command: {
      text: 'git push --force-with-lease origin fix/worktree-merge',
      cwd: '~/Projects/bb-worktrees/fix-merge',
      actions: [],
    },
    danger: 'forcePush',
  },
}

const PLAN_MD = `# Перевести судей на OpenRouter

1. Вынести ключ OpenRouter в \`.env.local\` и \`config/judges.ts\`
2. Добавить провайдер \`openrouter\` в \`src/judges/client.ts\`
3. Переключить r1–r24 на \`anthropic/claude-sonnet-4.5\` через OpenRouter
4. Добавить fallback на прямой API при 429
5. Прогнать \`pnpm eval --judges --cases 1-24\`
6. Сравнить итог с прошлым прогоном
7. Открыть MR \`feat/openrouter-judges\` в GitLab

## Риски
- Лимиты OpenRouter на параллельность: 8 запросов
`

const REQ_PLAN: Request = {
  id: 'req_plan_openrouter',
  kind: 'plan',
  threadId: 'thr_openrouter',
  familyId: 'thr_openrouter',
  createdAt: ago(2),
  expiresAt: null,
  title: title(null, 'Alpina AI · OpenRouter → MR'),
  breadcrumb: [],
  project: P.alpina,
  ...CODEX,
  plan: { markdown: PLAN_MD, steps: 7, path: '~/.codex/plans/openrouter-mr.md' },
}

const REQ_FILES: Request = {
  id: 'req_files_ladder',
  kind: 'approval',
  threadId: 'thr_ladder',
  familyId: 'thr_ladder',
  createdAt: ago(1.67),
  expiresAt: null,
  title: title('feat', 'Лесенка в панели Домового'),
  breadcrumb: [],
  project: P.plugins,
  ...CODEX,
  approval: {
    subject: 'file_change',
    decisions: ['allow_once', 'allow_for_session', 'deny'],
    reason: null,
    files: [
      { path: 'native/Sources/Views/Deck/Ladder.swift', kind: 'add', plus: 84, minus: 0 },
      { path: 'native/Sources/Views/Deck/FamilyRow.swift', kind: 'update', plus: 12, minus: 3 },
      { path: 'native/Sources/Views/Deck/OldLadder.swift', kind: 'delete', plus: null, minus: null },
    ],
    danger: null,
  },
}

const REQ_GRANT: Request = {
  id: 'req_grant_n8n',
  kind: 'approval',
  threadId: 'thr_n8n',
  familyId: 'thr_n8n',
  createdAt: ago(1.33),
  expiresAt: iso(FIXTURE_NOW + 10 * 60_000),
  title: title('study', 'Разобрать логи n8n'),
  breadcrumb: [],
  project: P.hub,
  ...CODEX,
  approval: {
    subject: 'permission_grant',
    decisions: ['allow_once', 'allow_for_session', 'deny'],
    reason: 'Нужно прочитать журналы и сходить в API n8n',
    grant: { read: ['~/Library/Logs/n8n'], write: [], network: true },
    danger: null,
  },
}

const REQ_TOOL: Request = {
  id: 'req_tool_calendar',
  kind: 'approval',
  threadId: 'thr_calendar',
  familyId: 'thr_calendar',
  createdAt: ago(1),
  expiresAt: null,
  title: title('ops', 'Окно для созвона с Kalinka'),
  breadcrumb: [],
  project: P.hub,
  ...CODEX,
  approval: {
    subject: 'tool_use',
    decisions: ['allow_once', 'deny'],
    reason: null,
    tool: {
      service: 'Календарь',
      tool: 'create_event',
      label: 'Создать событие',
      detail: 'Пт 12 дек., 15:00–15:30 · Созвон с Kalinka',
    },
    danger: null,
  },
}

const REQ_FORM: Request = {
  id: 'req_form_notion',
  kind: 'form',
  threadId: 'thr_notion',
  familyId: 'thr_notion',
  createdAt: ago(0.67),
  expiresAt: null,
  title: title('ops', 'Импорт базы Notion'),
  breadcrumb: [],
  project: P.hub,
  provider: 'OpenCode',
  providerName: 'OpenCode',
  model: null,
  form: { title: 'Настройки импорта Notion' },
}

const REQ_COMMAND: Request = {
  id: 'req_cmd_tests',
  kind: 'approval',
  threadId: 'thr_kalinka_tests',
  familyId: 'thr_kalinka',
  createdAt: ago(0.33),
  expiresAt: null,
  title: title(null, 'Тесты синхронизации'),
  breadcrumb: [{ threadId: 'thr_kalinka', title: title('feat', 'Счета Kalinka → Notion') }],
  project: P.hub,
  ...CODEX,
  approval: {
    subject: 'command',
    decisions: ['allow_once', 'allow_for_session', 'deny'],
    reason: null,
    command: { text: 'pnpm test --filter notion-sync', cwd: '~/Projects/notion-sync', actions: [{ kind: 'read', n: 3 }] },
    danger: null,
  },
}

const BUSY_REQUESTS: Request[] = [
  REQ_QUESTION,
  REQ_SEND,
  REQ_FORCE_PUSH,
  REQ_PLAN,
  REQ_FILES,
  REQ_GRANT,
  REQ_TOOL,
  REQ_FORM,
  REQ_COMMAND,
]

// ---------------------------------------------------------------------------------------------------------------
// Families

const repeat = (seg: Seg, n: number): Seg[] => Array.from({ length: n }, () => seg)

const base = (
  id: string,
  t: Title,
  project: ProjectRef,
  since: string,
): Omit<Family, 'rank' | 'state' | 'lane'> => ({
  id,
  title: t,
  project,
  ...CODEX,
  since,
  unread: false,
  pinned: false,
  now: null,
  result: null,
  error: null,
  rollup: null,
  ladder: null,
  members: [],
  more: null,
  context: null,
  queued: 0,
  background: null,
  requestIds: [],
})

const ASANA_NOW: NowLine = {
  verb: 'tool',
  service: 'Asana',
  toolVerb: 'comment',
  tool: 'add_comment',
  arg: 'Счёт Kalinka',
  outbound: true,
}

const FIREFLIES_RESULT: Result = {
  line: 'Итог: 6 встреч, 3 решения и 2 новые задачи в Asana; письмо Kalinka ждёт вашего согласования.',
  facts: { durationMs: 6 * 60_000, children: { done: 3, total: 3, failed: 0 }, link: null },
  hasQuestion: true,
}

const MERGE_RESULT: Result = {
  line: 'Конфликт в worktree-pool.ts разрешён, ветка пересобрана, тесты зелёные.',
  facts: {
    durationMs: 17 * 60_000,
    children: null,
    link: { label: 'PR #412', url: 'https://github.com/example/bb-plugins/pull/412' },
  },
  hasQuestion: false,
}

const JUDGE_RESULT: Result = {
  line: 'Прогон 24 судей завершён: 22 зелёных, r12 и r19 вернули пустой ответ.',
  facts: { durationMs: 63 * 60_000, children: { done: 22, total: 24, failed: 2 }, link: null },
  hasQuestion: false,
}

const FAM_JUDGE: Family = {
  ...base('thr_judge', title('research', 'Judge eval harness'), P.alpina, ago(41.2)),
  rank: 0,
  state: 'needs',
  rootState: 'running',
  rootSince: ago(6),
  lane: 'working',
  now: { verb: 'waitChildren', n: 3 },
  rollup: { total: 24, done: 18, live: 2, needs: 1, failed: 1, queued: 2 },
  ladder: [...repeat('done', 18), ...repeat('live', 2), ...repeat('queued', 2), 'needs', 'failed'],
  members: [
    {
      id: 'thr_judge_r1',
      depth: 2,
      title: title(null, 'Судья r1 · таймаут'),
      state: 'needs',
      now: null,
      since: ago(3),
      error: null,
    },
    {
      id: 'thr_judge_r12',
      depth: 1,
      title: title(null, 'Судья r12 · пустой ответ'),
      state: 'failed',
      now: null,
      since: ago(12),
      error: { text: 'модель вернула пустой ответ', rateLimit: null },
    },
    {
      id: 'thr_judge_r7',
      depth: 1,
      title: title(null, 'Судья r7 · OpenRouter fallback'),
      state: 'stalled',
      now: { verb: 'silent', minutes: 9, last: { verb: 'test' } },
      since: ago(9.68),
      error: null,
    },
    {
      id: 'thr_judge_batch',
      depth: 1,
      title: title(null, 'Прогон судей · партия 1'),
      state: 'running',
      now: { verb: 'waitChildren', n: 1 },
      since: ago(40),
      error: null,
      project: P.plugins,
    },
  ],
  more: { n: 20, done: 18, live: 0, queued: 2, failed: 0 },
  requestIds: ['req_q_judge'],
}

const needsFamily = (
  rank: number,
  req: Request,
  project: ProjectRef,
  extra: Partial<Family> = {},
): Family => ({
  ...base(req.threadId, req.title, project, req.createdAt),
  provider: req.provider,
  providerName: req.providerName,
  model: req.model,
  rank,
  state: 'needs',
  lane: 'needs',
  requestIds: [req.id],
  ...extra,
})

const FAM_ASANA: Family = {
  ...base('thr_asana', title('ops', 'Перенести просроченные задачи Asana'), P.hub, ago(3.08)),
  rank: 11,
  state: 'running',
  lane: 'working',
  now: ASANA_NOW,
  context: 71,
  queued: 1,
}

const FAM_FIREFLIES: Family = {
  ...base('thr_fireflies', title('ops', 'Сводка встреч Fireflies за неделю'), P.hub, ago(14)),
  rank: 13,
  state: 'done',
  lane: 'done',
  unread: true,
  result: FIREFLIES_RESULT,
  rollup: { total: 3, done: 3, live: 0, needs: 0, failed: 0, queued: 0 },
  ladder: repeat('done', 3),
}

const idleFamily = (rank: number, id: string, t: Title, project: ProjectRef, hoursAgo: number): Family => ({
  ...base(id, t, project, ago(hoursAgo * 60)),
  rank,
  state: 'idle',
  lane: 'idle',
})

const BUSY_FAMILIES: Family[] = [
  FAM_JUDGE,
  needsFamily(1, REQ_SEND, P.hub),
  needsFamily(2, REQ_FORCE_PUSH, P.plugins),
  needsFamily(3, REQ_PLAN, P.alpina, { context: 83 }),
  needsFamily(4, REQ_FILES, P.plugins),
  needsFamily(5, REQ_GRANT, P.hub),
  needsFamily(6, REQ_TOOL, P.hub),
  needsFamily(7, REQ_FORM, P.hub),
  {
    ...base('thr_kalinka', title('feat', 'Счета Kalinka → Notion'), P.hub, ago(7.5)),
    rank: 8,
    state: 'needs',
    lane: 'working',
    now: { verb: 'edit', arg: 'sync.ts', more: 2 },
    rollup: { total: 1, done: 0, live: 0, needs: 1, failed: 0, queued: 0 },
    ladder: ['needs'],
    members: [
      {
        id: 'thr_kalinka_tests',
        depth: 1,
        title: title(null, 'Тесты синхронизации'),
        state: 'needs',
        now: null,
        since: ago(0.33),
        error: null,
      },
    ],
    requestIds: ['req_cmd_tests'],
  },
  {
    ...base('thr_models', title('research', 'Сравнить модели для Итога'), P.alpina, ago(5)),
    rank: 9,
    state: 'failed',
    lane: 'needs',
    unread: true,
    error: {
      text: 'Достигнут недельный лимит Codex',
      rateLimit: { provider: 'Codex', resetsAt: iso(Date.UTC(2026, 11, 11, 19, 10)) },
    },
  },
  {
    ...base('thr_import', title('feat', 'Импорт броней Alps2Alps'), P.alps, ago(23)),
    rank: 10,
    state: 'stalled',
    lane: 'working',
    now: { verb: 'silent', minutes: 12, last: { verb: 'run', arg: 'pnpm import:bookings --dry-run' } },
    context: 64,
  },
  FAM_ASANA,
  {
    ...base('thr_readme', title('docs', 'README плагина Домовой'), P.plugins, ago(2)),
    rank: 12,
    state: 'queued',
    lane: 'working',
    now: { verb: 'limit' },
  },
  FAM_FIREFLIES,
  idleFamily(14, 'thr_swift', title('study', 'Заметки по Swift Observation'), P.plugins, 26),
  idleFamily(15, 'thr_invoice', title('ops', 'Счёт Kalinka за ноябрь'), P.hub, 30),
  idleFamily(16, 'thr_trip', title(null, 'Маршрут Церматт → Милан'), P.alps, 50),
]

const METERS_HIGH: Meter[] = [
  {
    provider: 'codex',
    providerName: 'Codex',
    window: 'Weekly limit',
    windowKey: 'week',
    usedPercent: 91,
    resetsAt: iso(Date.UTC(2026, 11, 17, 9, 0)),
    observedAt: FIXTURE_NOW - 120_000,
  },
  {
    provider: 'claude-code',
    providerName: 'Claude',
    window: '5-hour',
    windowKey: '5h',
    usedPercent: 41,
    resetsAt: iso(Date.UTC(2026, 11, 11, 20, 0)),
    observedAt: FIXTURE_NOW - 120_000,
  },
]

const METERS_CALM: Meter[] = [
  { ...(METERS_HIGH[0] as Meter), usedPercent: 58 },
  { ...(METERS_HIGH[1] as Meter), window: 'Weekly · Opus', windowKey: null, usedPercent: 12 },
]

const HYGIENE = { live: 315, stale: 41, staleDays: 14 }

export const snapshotBusy: Snapshot = {
  type: 'snapshot',
  rev: 41,
  now: NOW,
  ears: { left: { kind: 'needs', glyph: 'question', count: 9 }, right: { kind: 'work', count: 5, progress: 0.72 }, fuel: 'amber', quiet: false },
  requests: BUSY_REQUESTS,
  families: BUSY_FAMILIES,
  counts: {
    requests: 9,
    failed: 1,
    done: 1,
    working: 5,
    stalled: 1,
    idle: 12,
    lanes: { all: 16, needs: 10, working: 5, done: 1 },
  },
  usage: METERS_HIGH,
  hygiene: HYGIENE,
  state: { quietUntil: null, presenting: false, pinned: false, lang: 'ru', settings: SETTINGS },
}

export const snapshotCalm: Snapshot = {
  type: 'snapshot',
  rev: 7,
  now: NOW,
  ears: { left: { kind: 'none' }, right: { kind: 'work', count: 1, progress: null }, fuel: null, quiet: false },
  requests: [],
  families: [
    { ...FAM_ASANA, rank: 0, queued: 0 },
    idleFamily(1, 'thr_swift', title('study', 'Заметки по Swift Observation'), P.plugins, 26),
    idleFamily(2, 'thr_invoice', title('ops', 'Счёт Kalinka за ноябрь'), P.hub, 30),
  ],
  counts: { requests: 0, failed: 0, done: 0, working: 1, stalled: 0, idle: 12, lanes: { all: 1, needs: 0, working: 1, done: 0 } },
  usage: METERS_CALM,
  hygiene: HYGIENE,
  state: { quietUntil: null, presenting: false, pinned: false, lang: 'ru', settings: SETTINGS },
}

export const snapshotEmpty: Snapshot = {
  type: 'snapshot',
  rev: 0,
  now: NOW,
  ears: { left: { kind: 'none' }, right: { kind: 'none' }, fuel: null, quiet: false },
  requests: [],
  families: [],
  counts: { requests: 0, failed: 0, done: 0, working: 0, stalled: 0, idle: 0, lanes: { all: 0, needs: 0, working: 0, done: 0 } },
  usage: null,
  hygiene: { live: 0, stale: 0, staleDays: 14 },
  state: { quietUntil: null, presenting: false, pinned: false, lang: 'ru', settings: SETTINGS },
}

export const snapshotQuiet: Snapshot = {
  type: 'snapshot',
  rev: 88,
  now: NOW,
  ears: { left: { kind: 'needs', glyph: 'approval', count: 1 }, right: { kind: 'work', count: 1, progress: null }, fuel: null, quiet: true },
  requests: [REQ_SEND],
  families: [
    needsFamily(0, REQ_SEND, P.hub),
    { ...FAM_ASANA, rank: 1 },
    { ...FAM_FIREFLIES, rank: 2 },
  ],
  counts: { requests: 1, failed: 0, done: 1, working: 1, stalled: 0, idle: 12, lanes: { all: 3, needs: 1, working: 1, done: 1 } },
  usage: METERS_CALM,
  hygiene: HYGIENE,
  state: {
    quietUntil: iso(Date.UTC(2026, 11, 12, 6, 0)),
    presenting: true,
    pinned: true,
    lang: 'ru',
    settings: { ...SETTINGS, showWork: 'hover', signals: 'questions', sound: false },
  },
}

const REQ_QUESTION_EN: Request = {
  ...REQ_QUESTION,
  title: title(null, 'Judge r1 · timeout'),
  breadcrumb: [
    { threadId: 'thr_judge', title: title('research', 'Judge eval harness') },
    { threadId: 'thr_judge_batch', title: title(null, 'Judge run · batch 1') },
  ],
  question: {
    questions: [
      {
        id: 'q1',
        prompt: 'Case 19 hits the 60 s judge timeout. Raise it to 120 s or skip the case and continue the run?',
        shortLabel: 'Judge timeout',
        multiSelect: false,
        allowFreeText: true,
        required: true,
        options: [
          { label: 'Raise to 120 s', value: 'raise', description: 'The run takes about 6 min longer' },
          { label: 'Keep 60 s', value: 'keep', description: 'Case 19 times out again' },
          { label: 'Skip case 19', value: 'skip', description: 'The result covers 23 cases' },
        ],
      },
      {
        id: 'q2',
        prompt: 'Which judges should rerun?',
        shortLabel: 'Reruns',
        multiSelect: true,
        allowFreeText: false,
        required: false,
        options: [
          { label: 'r12', value: 'r12', description: null },
          { label: 'r19', value: 'r19', description: null },
          { label: 'All failed', value: 'failed', description: 'r12, r19 and any new failures' },
        ],
      },
    ],
  },
}

export const snapshotEn: Snapshot = {
  type: 'snapshot',
  rev: 12,
  now: NOW,
  ears: { left: { kind: 'needs', glyph: 'question', count: 1 }, right: { kind: 'work', count: 2, progress: 0.75 }, fuel: null, quiet: false },
  requests: [REQ_QUESTION_EN],
  families: [
    {
      ...FAM_JUDGE,
      members: [
        { ...(FAM_JUDGE.members[0] as Family['members'][number]), title: title(null, 'Judge r1 · timeout') },
        {
          ...(FAM_JUDGE.members[1] as Family['members'][number]),
          title: title(null, 'Judge r12 · empty reply'),
          error: { text: 'the model returned an empty reply', rateLimit: null },
        },
      ],
      more: { n: 22, done: 18, live: 2, queued: 2, failed: 0 },
    },
    { ...FAM_ASANA, rank: 1, title: title('ops', 'Reschedule overdue Asana tasks'), now: { ...ASANA_NOW, arg: 'Kalinka invoice' } },
    {
      ...FAM_FIREFLIES,
      rank: 2,
      title: title('ops', 'Weekly Fireflies meeting digest'),
      result: {
        ...FIREFLIES_RESULT,
        line: 'Summary: 6 meetings, 3 decisions and 2 new Asana tasks; the Kalinka email awaits your approval.',
      },
    },
    idleFamily(3, 'thr_swift', title('study', 'Swift Observation notes'), P.plugins, 26),
  ],
  counts: { requests: 1, failed: 0, done: 1, working: 2, stalled: 0, idle: 4, lanes: { all: 3, needs: 1, working: 2, done: 1 } },
  usage: [{ ...(METERS_HIGH[0] as Meter), usedPercent: 58 }],
  hygiene: HYGIENE,
  state: { quietUntil: null, presenting: false, pinned: false, lang: 'en', settings: SETTINGS },
}

// ---------------------------------------------------------------------------------------------------------------
// Transients

export const transientAlert: Transient = {
  type: 'transient',
  id: 'tr_alert_0001',
  at: NOW,
  kind: 'alert',
  requestIds: ['req_q_judge', 'req_send_slack'],
  nod: true,
  signal: true,
  cue: 'knock',
}

/** Rate-limited root: alert without the «Сбой» cue (SPEC §6.7). */
export const transientFailure: Transient = {
  type: 'transient',
  id: 'tr_fail_0002',
  at: NOW,
  kind: 'failure',
  familyId: 'thr_models',
  signal: true,
  cue: null,
}

export const transientToastSingle: Transient = {
  type: 'transient',
  id: 'tr_toast_0003',
  at: NOW,
  kind: 'toast',
  items: [{ familyId: 'thr_fireflies', title: FAM_FIREFLIES.title, result: FIREFLIES_RESULT }],
  cue: 'done',
}

export const transientToastBatch: Transient = {
  type: 'transient',
  id: 'tr_toast_0004',
  at: NOW,
  kind: 'toast',
  items: [
    { familyId: 'thr_fireflies', title: FAM_FIREFLIES.title, result: FIREFLIES_RESULT },
    { familyId: 'thr_merge', title: title('fix', 'worktree merge conflict'), result: MERGE_RESULT },
    { familyId: 'thr_judge', title: FAM_JUDGE.title, result: JUDGE_RESULT },
  ],
  cue: 'done',
}

export const transientDigest: Transient = {
  type: 'transient',
  id: 'tr_digest_0005',
  at: NOW,
  kind: 'digest',
  awayMs: 47 * 60_000,
  counts: { needs: 2, done: 3, failed: 1 },
  cue: 'knock',
}

// ---------------------------------------------------------------------------------------------------------------
// Patches (rev 42, 43 follow snapshot-busy rev 41)

export const patchBusy: Patch = {
  type: 'patch',
  rev: 42,
  ops: [
    {
      op: 'family',
      family: {
        ...FAM_ASANA,
        now: { verb: 'tool', service: 'Asana', toolVerb: 'move', tool: 'update_task', arg: 'Счёт Kalinka на пт' },
        queued: 0,
      },
    },
    {
      op: 'family',
      family: { ...(BUSY_FAMILIES[3] as Family), now: { verb: 'plan', step: { i: 4, n: 7 } } },
    },
    { op: 'order', ids: BUSY_FAMILIES.map((f) => f.id) },
    { op: 'requests', requests: BUSY_REQUESTS.slice(1) },
    {
      op: 'ears',
      ears: { left: { kind: 'needs', glyph: 'approval', count: 8 }, right: { kind: 'work', count: 5, progress: 0.72 }, fuel: 'coral', quiet: false },
    },
    {
      op: 'counts',
      counts: { requests: 8, failed: 1, done: 1, working: 5, stalled: 1, idle: 12, lanes: { all: 15, needs: 9, working: 5, done: 1 } },
    },
  ],
}

export const patchMisc: Patch = {
  type: 'patch',
  rev: 43,
  ops: [
    { op: 'familyRemove', id: 'thr_readme' },
    { op: 'usage', usage: [{ ...(METERS_HIGH[0] as Meter), usedPercent: 96 }] },
    { op: 'usage', usage: null },
    { op: 'hygiene', hygiene: { live: 314, stale: 41, staleDays: 14 } },
    {
      op: 'state',
      state: { quietUntil: iso(FIXTURE_NOW + 3_600_000), presenting: false, pinned: false, lang: 'ru', settings: SETTINGS },
    },
    { op: 'ears', ears: { left: { kind: 'failed', count: 1 }, right: { kind: 'stalled', count: 1 }, fuel: null, quiet: true } },
    { op: 'ears', ears: { left: { kind: 'done', count: 3 }, right: { kind: 'none' }, fuel: null, quiet: false } },
  ],
}

// ---------------------------------------------------------------------------------------------------------------
// Other messages

const handID = '8dc43125-8d42-422e-bc0c-1317b4b86e62'
export const serverMessages: ServerMessage[] = [
  { type: 'handChanged', id: handID },
  { type: 'hello', contract: 'domovoy.v1', plugin: '0.1.0', rev: 41 },
  { type: 'bye', reason: 'contract' },
  { type: 'bye', reason: 'shutdown' },
  { type: 'pong', at: FIXTURE_NOW },
  { type: 'transient', id: 'tr_fail_0006', at: NOW, kind: 'failure', familyId: 'thr_judge', signal: true, cue: 'fail' },
]

export const clientMessages: ClientMessage[] = [
  {
    type: 'hello',
    contract: 'domovoy.v1',
    helper: '3f9c2a71d04e88b1',
    geometry: {
      mode: 'notch',
      screen: { w: 1352, h: 878, scale: 2.237 },
      notch: { w: 166, h: 29 },
      menuBar: 30,
      gap: null,
      ear: 28,
    },
    hotkey: { chord: 'ctrl+option+k', ok: true, error: null },
  },
  { type: 'hello', contract: 'domovoy.v1', helper: '3f9c2a71d04e88b1', geometry: null, hotkey: null },
  {
    type: 'viewport',
    surface: 'panel',
    familyIds: ['thr_judge', 'thr_asana', 'thr_import', 'thr_fireflies'],
    expanded: 'thr_judge',
    cardRequestId: null,
    resultFamilyId: null,
  },
  { type: 'viewport', surface: 'card', familyIds: [], expanded: null, cardRequestId: 'req_q_judge', resultFamilyId: null },
  { type: 'presence', away: false, bbFrontmost: false, fullscreen: null, reduceMotion: false },
  {
    type: 'presence',
    away: true,
    bbFrontmost: false,
    fullscreen: false,
    reduceMotion: true,
    hotkey: { chord: 'ctrl+option+k', ok: false, error: 'taken' },
  },
  { type: 'resync', rev: 40 },
  { type: 'log', lvl: 'warn', area: 'bridge', msg: 'socket ended (close=1012); retry in 0.25 s' },
  { type: 'ping', at: FIXTURE_NOW },
]

export const intents: Intent[] = [
  { type: 'open', threadId: 'thr_judge_r1' },
  { type: 'decide', requestId: 'req_files_ladder', decision: 'allow_once' },
  { type: 'decide', requestId: 'req_cmd_tests', decision: 'allow_for_session' },
  { type: 'decide', requestId: 'req_send_slack', decision: 'deny' },
  { type: 'denyWithReason', requestId: 'req_force_push', text: 'Сначала покажи дифф с origin' },
  { type: 'answer', requestId: 'req_q_judge', answers: { q1: { selected: ['raise'] } } },
  {
    type: 'answer',
    requestId: 'req_q_judge',
    answers: { q1: { selected: [], freeText: 'Поднять до 90 с' }, q2: { selected: ['r12', 'r19'] } },
  },
  { type: 'revisePlan', requestId: 'req_plan_openrouter', text: 'Добавь шаг с откатом на прямой API' },
  { type: 'reply', threadId: 'thr_asana', text: 'Счёт Kalinka перенеси на понедельник', steer: false },
  { type: 'reply', threadId: 'thr_asana', text: 'Не трогай задачи с меткой VIP', steer: true },
  { type: 'stop', threadId: 'thr_import', family: false },
  { type: 'stop', threadId: 'thr_judge', family: true },
  { type: 'retry', threadId: 'thr_judge_r12', at: null },
  { type: 'retry', threadId: 'thr_models', at: iso(Date.UTC(2026, 11, 11, 19, 10)) },
  { type: 'markRead', threadIds: ['thr_fireflies'] },
  { type: 'archive', rootId: 'thr_judge' },
  { type: 'undo', token: 'undo_7d1e' },
  { type: 'quiet', until: '1h' },
  { type: 'quiet', until: 'morning' },
  { type: 'quiet', until: 'off' },
  { type: 'presenting', on: true },
  { type: 'pin', on: true },
  { type: 'search', query: 'Kalinka' },
  { type: 'setSetting', key: 'hotkey', value: 'ctrl+option+j' },
]

export const intentResults: IntentResult[] = [
  { ok: true, flash: null, delivered: 1 },
  { ok: true, flash: null, delivered: 0 },
  { ok: true, flash: 'ok.allowed' },
  { ok: true, flash: 'ok.session' },
  { ok: true, flash: 'ok.denied' },
  { ok: true, flash: 'ok.deniedReason' },
  { ok: true, flash: 'ok.deniedReasonFailed' },
  { ok: true, flash: 'ok.answered' },
  { ok: true, flash: 'ok.planApproved' },
  { ok: true, flash: 'ok.planRevised' },
  { ok: true, flash: 'ok.keepPlanning' },
  { ok: true, flash: 'ok.sent', delivery: 'sent' },
  { ok: true, flash: 'ok.queued', delivery: 'queued' },
  { ok: true, flash: 'ok.steered', delivery: 'sent' },
  { ok: true, flash: 'ok.stopped', affected: 3 },
  { ok: true, flash: 'ok.retrying' },
  { ok: true, flash: 'ok.retryAt', args: { time: '19:10' } },
  { ok: true, flash: 'ok.read', undoToken: 'undo_51aa', affected: 1 },
  { ok: true, flash: 'ok.archived', args: { n: '25' }, undoToken: 'undo_7d1e', affected: 25 },
  { ok: true, flash: 'ok.restored', affected: 25 },
  { ok: true, flash: 'ok.cancelled' },
  { ok: true, flash: 'quiet.until', args: { time: '09:00' } },
  { ok: true, flash: 'quiet.off' },
  { ok: true, flash: 'present.on' },
  { ok: true, flash: 'present.off' },
  { ok: true, flash: 'menu.pin' },
  { ok: false, code: 'already_resolved' },
  { ok: false, code: 'expired' },
  { ok: false, code: 'not_found', message: 'no pending request req_x' },
  { ok: false, code: 'offline' },
  { ok: false, code: 'invalid', message: 'question q1 needs an answer' },
  { ok: false, code: 'sdk_error', message: 'thread is busy' },
  { ok: false, code: 'unsupported', message: 'search is P1' },
]

/** One «Сейчас» / wait line per verb (SPEC §6.4, §6.5), in NowVerb order. */
export const nowLines: NowLine[] = [
  { verb: 'test' },
  { verb: 'build' },
  { verb: 'push', outbound: true },
  { verb: 'git' },
  { verb: 'run', arg: 'pnpm lint --fix' },
  { verb: 'edit', arg: 'keys.ts', more: 2 },
  { verb: 'edit', arg: 'README.md', more: 0 },
  { verb: 'read', arg: 'README.md' },
  { verb: 'search', arg: 'timeout' },
  { verb: 'web' },
  { verb: 'fetch', arg: 'openrouter.ai' },
  { verb: 'tool', service: 'Asana', toolVerb: 'move', tool: 'update_task', arg: 'Счёт Kalinka' },
  { verb: 'tool', service: 'Slack', toolVerb: 'send', tool: 'chat_postMessage', arg: '#ops', outbound: true },
  { verb: 'tool', service: 'Slack', toolVerb: 'read', tool: 'conversations_history', arg: '#ops-alerts' },
  { verb: 'tool', service: 'Календарь', toolVerb: 'search', tool: 'find_free_slot' },
  { verb: 'tool', service: 'Fireflies', tool: 'transcribe_magic' },
  { verb: 'delegate', arg: 'проверить тесты судьи r7' },
  { verb: 'bg', arg: 'pnpm build --watch' },
  { verb: 'plan', step: { i: 4, n: 6 } },
  { verb: 'think' },
  { verb: 'write' },
  { verb: 'compact' },
  { verb: 'image' },
  { verb: 'imageGen' },
  { verb: 'waitChildren', n: 3 },
  { verb: 'workflow', arg: 'judge-eval' },
  { verb: 'limit' },
  { verb: 'host', arg: 'mac-studio' },
  { verb: 'provisioning' },
  { verb: 'starting' },
  { verb: 'stopping' },
  { verb: 'silent', minutes: 9, last: { verb: 'test' } },
  { verb: 'silent', minutes: 31, last: { verb: 'tool', service: 'Asana', toolVerb: 'comment', arg: 'Счёт Kalinka', outbound: true } },
]

export const handshake: Handshake = {
  baseUrl: 'http://127.0.0.1:38886/api/v1/plugins/domovoy/http',
  token: 'fixture-token-not-a-secret',
  pluginId: 'domovoy',
  contract: 'domovoy.v1',
  lang: 'ru',
  logLevel: 'info',
}

export const health: Health = { ok: true, rev: 43, helper: { pid: 4242, uptimeMs: 600_000, contract: 'domovoy.v1' } }

// ---------------------------------------------------------------------------------------------------------------
// Manifest

export interface FixtureEntry {
  /** file name without .json */
  name: string
  /** schema in SCHEMAS; `many` = the file is a JSON array of that schema */
  schema: SchemaName
  many: boolean
  /** what it shows, for people picking a fixture to render */
  note: string
  value: unknown
}

export const FIXTURES: FixtureEntry[] = [
  { name: 'conversation-request', schema: 'ConversationRequest', many: false, note: 'earlier messages',
    value: { threadId: 'thread1', cursor: { anchorId: 'item', anchorSeq: 42 } } },
  { name: 'conversation-page', schema: 'ConversationPage', many: false, note: 'messages with an earlier page',
    value: { ok: true, threadId: 'thread1', older: { anchorId: 'old', anchorSeq: 10 }, messages: [
      { id: 'q', role: 'user', text: 'Что изменилось?', files: 1, truncated: false, createdAt: '2026-12-11T17:01:00.000Z' },
      { id: 'a', role: 'assistant', text: 'Добавлен просмотр переписки.', files: 0, truncated: false, createdAt: '2026-12-11T17:02:00.000Z' },
    ] } },
  { name: 'hand-requests', schema: 'HandRequest', many: true, note: 'explicit image submission and metadata', value: [
    { op: 'projects' }, { op: 'catalog', projectId: 'inbox', threadId: 'thread1' },
    { op: 'start', id: handID, projectId: 'inbox', providerId: 'codex', model: 'visual', effort: 'high', serviceTier: 'fast',
      instruction: 'Compare', context: '', images: ['iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII='] },
    { op: 'result', id: handID },
  ] },
  { name: 'hand-replies', schema: 'HandReply', many: true, note: 'catalog, accepted, ready, denied', value: [
    { ok: true, projects: [{ id: 'inbox', name: 'Входящие' }] },
    { ok: true, threads: [{ id: 'thread1', title: 'Draft', providerId: 'codex', busy: true }],
      models: [{ id: 'visual', provider: 'Codex', providerId: 'codex', name: 'Visual', efforts: ['high'],
        defaultEffort: 'high', isDefault: true,
        serviceTiers: [{ id: 'default', label: 'Default' }, { id: 'fast', label: 'Fast', description: '2x speed' }] }],
      preferredModel: 'visual', preferredProvider: 'codex', preferredEffort: 'high' },
    { ok: true, threadId: 'thread1', state: 'queued' }, { ok: true, threadId: 'thread1', state: 'ready', text: 'Draft' },
    { ok: false, code: 'disabled' },
  ] },
  { name: 'snapshot-busy', schema: 'Snapshot', many: false, note: 'peak afternoon: 17 families, 9 requests of every kind', value: snapshotBusy },
  { name: 'snapshot-calm', schema: 'Snapshot', many: false, note: 'one running family, meters below the fuel line', value: snapshotCalm },
  { name: 'snapshot-empty', schema: 'Snapshot', many: false, note: 'Покой: nothing at all', value: snapshotEmpty },
  { name: 'snapshot-quiet', schema: 'Snapshot', many: false, note: 'Тишина до утра + режим показа + pinned', value: snapshotQuiet },
  { name: 'snapshot-en', schema: 'Snapshot', many: false, note: 'English UI, multi-question request', value: snapshotEn },
  { name: 'transient-alert', schema: 'Transient', many: false, note: 'question + dangerous send, one nod, pager 1 of 2', value: transientAlert },
  { name: 'transient-failure', schema: 'Transient', many: false, note: 'rate-limited root failure (no cue)', value: transientFailure },
  { name: 'transient-toast-single', schema: 'Transient', many: false, note: 'one Итог with «В ответе есть вопрос»', value: transientToastSingle },
  { name: 'transient-toast-batch', schema: 'Transient', many: false, note: 'three completions within 20 s', value: transientToastBatch },
  { name: 'transient-digest', schema: 'Transient', many: false, note: '«Пока вас не было · 47 мин»', value: transientDigest },
  { name: 'patch-busy', schema: 'Patch', many: false, note: 'rev 42 after snapshot-busy: family, order, requests, ears, counts', value: patchBusy },
  { name: 'patch-misc', schema: 'Patch', many: false, note: 'rev 43: familyRemove, usage, hygiene, state, ears variants', value: patchMisc },
  { name: 'server-messages', schema: 'ServerMessage', many: true, note: 'hello, bye, pong, failure with cue', value: serverMessages },
  { name: 'client-messages', schema: 'ClientMessage', many: true, note: 'hello, viewport, presence, resync, log, ping', value: clientMessages },
  { name: 'intents', schema: 'Intent', many: true, note: 'every intent type', value: intents },
  { name: 'intent-results', schema: 'IntentResult', many: true, note: 'every flash key and error code', value: intentResults },
  { name: 'now-lines', schema: 'NowLine', many: true, note: 'every «Сейчас» / wait verb', value: nowLines },
  { name: 'handshake', schema: 'Handshake', many: false, note: 'stdin line 1', value: handshake },
  { name: 'health', schema: 'Health', many: false, note: 'GET /v1/health', value: health },
]
