// Realistic bb payloads for demos and tests (interaction payloads and timeline items, SDK shapes from sdk.md §3–4).
// Owned by WP-7 (tests/QA). Russian content on purpose: the UI copy and the extraction rules are Russian-first.
import type { FakeItem } from './fake-bb.ts'

const grant = { fileSystem: { read: ['/Users/work/Projects/site'], write: ['/Users/work/Projects/site/src'] }, network: { enabled: true } }

export const ask = {
  question(prompt = 'Какую среду обновить?', options: Array<[string, string]> = [['Staging', 'staging'], ['Прод', 'prod'], ['Обе', 'both']]) {
    return {
      kind: 'user_question',
      questions: [
        {
          id: 'q1',
          prompt,
          shortLabel: 'Среда',
          multiSelect: false,
          allowFreeText: true,
          required: true,
          options: options.map(([label, value]) => ({ label, value, description: null })),
        },
      ],
    }
  },
  multiQuestion() {
    return {
      kind: 'user_question',
      questions: [
        { id: 'q1', prompt: 'Кого уведомить?', shortLabel: 'Кому', multiSelect: true, allowFreeText: false, required: true,
          options: [{ label: 'Ops', value: 'ops' }, { label: 'Продажи', value: 'sales' }, { label: 'Никого', value: 'none' }] },
        { id: 'q2', prompt: 'Добавить комментарий к задаче?', multiSelect: false, allowFreeText: true, required: false,
          options: [{ label: 'Да', value: 'yes' }, { label: 'Нет', value: 'no' }] },
      ],
    }
  },
  command(command: string, cwd = '/Users/work/Projects/site', decisions = ['allow_once', 'allow_for_session', 'deny'], reason: string | null = null) {
    return {
      kind: 'approval',
      availableDecisions: decisions,
      reason,
      subject: {
        kind: 'command', itemId: `item_cmd_${command.length}`, command, cwd,
        actions: [{ type: 'read', command, name: 'README.md', path: `${cwd}/README.md` }],
        sessionGrant: grant,
      },
    }
  },
  fileChange() {
    return {
      kind: 'approval',
      availableDecisions: ['allow_once', 'deny'],
      reason: null,
      subject: { kind: 'file_change', itemId: 'item_files', writeScope: null, sessionGrant: null },
    }
  },
  permission() {
    return {
      kind: 'approval',
      availableDecisions: ['allow_once', 'allow_for_session', 'deny'],
      reason: 'Нужна запись в src и сеть для npm',
      subject: { kind: 'permission_grant', itemId: 'item_perm', toolName: 'Bash', permissions: grant },
    }
  },
  slackSend(channel = '#ops') {
    return {
      kind: 'approval',
      availableDecisions: ['allow_once', 'deny'],
      reason: null,
      subject: {
        kind: 'tool_use', itemId: 'item_slack', tool: 'mcp__slack__chat_postMessage',
        presentation: { label: { pending: `Отправить сообщение в ${channel}`, completed: 'Отправлено' }, icon: { glyph: 'message' }, detail: channel },
      },
    }
  },
  plan(steps = 7) {
    const lines = Array.from({ length: steps }, (_, i) => `${i + 1}. ${['Прочитать текущий бридж', 'Добавить токен-проверку', 'Покрыть тестами', 'Обновить SKILL.md', 'Собрать помощника', 'Прогнать selftest', 'Отчёт'][i % 7]}`)
    return {
      kind: 'approval',
      availableDecisions: ['allow_once', 'deny'],
      reason: null,
      subject: { kind: 'plan', itemId: 'item_plan', plan: `# План: мост помощника\n\n${lines.join('\n')}\n`, planFilePath: '/Users/work/.agents/plans/bridge.md' },
    }
  },
  form() {
    return { kind: 'codex/elicitation', title: 'Заполните параметры выгрузки', data: { fields: ['from', 'to'] } }
  },
}

let itemSeq = 0
const nextId = () => `item_${++itemSeq}`

export const item = {
  mcp(server: string, tool: string, args: Record<string, unknown> = {}): FakeItem {
    return { type: 'toolCall', id: nextId(), server, tool, arguments: args, status: 'inProgress' }
  },
  command(command: string, cwd = '/Users/work/Projects/site'): FakeItem {
    return { type: 'commandExecution', id: nextId(), command, cwd, status: 'inProgress', approvalStatus: null }
  },
  edit(...paths: string[]): FakeItem {
    return { type: 'fileChange', id: nextId(), status: 'inProgress', approvalStatus: null, changes: paths.map((path) => ({ path, kind: 'update', diff: '+x\n-y\n' })) }
  },
  read(path: string): FakeItem {
    return { type: 'fileRead', id: nextId(), path }
  },
  search(query: string): FakeItem {
    return { type: 'search', id: nextId(), query }
  },
  fetch(url: string): FakeItem {
    return { type: 'webFetch', id: nextId(), url }
  },
  think(): FakeItem {
    return { type: 'reasoning', id: nextId() }
  },
  delegate(description: string): FakeItem {
    return { type: 'delegation', id: nextId(), description }
  },
  plan(done: number, total: number): FakeItem {
    return {
      type: 'planSteps',
      id: nextId(),
      steps: Array.from({ length: total }, (_, i) => ({ step: `Шаг ${i + 1}`, status: i < done ? 'completed' : i === done ? 'active' : 'pending' })),
    }
  },
}

/** Final assistant messages with an extractable Итог (SPEC §6.8). */
export const results = {
  pr: 'Готово. Добавил проверку токена в мост и тесты на 401.\n\nИтог: мост помощника принимает только локальные запросы с токеном; 12 новых тестов зелёные. PR #412: https://github.com/example/domovoy/pull/412',
  asana: 'Перенёс 14 просроченных задач на пятницу, «Счёт Kalinka» — на понедельник. Итог: просроченных задач в Asana больше нет.',
  judge: (i: number) => `Судья r${i}: оценка 0.${70 + (i % 25)}, расхождений с эталоном нет.`,
  research: 'Итог: судья r12 отвечает пусто на длинных промптах; остальные 23 прогона согласны с эталоном (κ = 0.81). Нужно ли повторить r12 с другим таймаутом?',
  en: 'Done. Итог: the landing page now loads in 1.2 s (was 3.4 s). PR !88: https://gitlab.com/example/site/-/merge_requests/88',
  short: 'Готово, изменений не потребовалось.',
}
