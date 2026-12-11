// SPEC §6.4 «Сейчас» (every item type, MCP service + verb map, object, outbound ↗, `bb <plugin>` commands), §6.5 waits
// and stalls, the update-rate rules, and the RU / EN strings the copy table (§8) produces.
import assert from 'node:assert/strict'
import { describe, it } from 'node:test'
import type { NowLine } from '../../src/contract/v1.ts'
import { formatNow, plural } from '../../src/model/format.ts'
import {
  commandLine,
  currentItem,
  lineFromItem,
  serviceName,
  silentLine,
  smooth,
  toolLine,
  toolObject,
  toolVerb,
  unwrapCommand,
  waitLine,
} from '../../src/model/now.ts'
import { NOW, itemEvent, makeRow } from '../support/fixtures.ts'

const ru = (line: NowLine | null) => (line === null ? null : formatNow(line, 'ru'))
const en = (line: NowLine | null) => (line === null ? null : formatNow(line, 'en'))

describe('item types → NowLine', () => {
  it('maps every item type of the table', () => {
    const cases: Array<[Record<string, unknown>, string, string]> = [
      [{ type: 'commandExecution', command: 'pnpm test' }, 'Запускает тесты', 'Running tests'],
      [{ type: 'commandExecution', command: 'npm run build' }, 'Собирает', 'Building'],
      [{ type: 'commandExecution', command: 'git push origin main' }, 'Публикует ветку ↗', 'Pushing branch ↗'],
      [{ type: 'commandExecution', command: 'git status --short' }, 'Смотрит git-статус', 'Checking git status'],
      [{ type: 'commandExecution', command: 'pnpm lint --fix' }, 'Выполняет pnpm lint --fix', 'Running pnpm lint --fix'],
      [
        { type: 'fileChange', changes: [{ path: '/repo/src/keys.ts' }, { path: '/repo/a.ts' }, { path: '/repo/b.ts' }] },
        'Правит keys.ts (+2 файла)',
        'Editing keys.ts (+2 files)',
      ],
      [{ type: 'fileChange', changes: [{ path: '/repo/src/keys.ts' }] }, 'Правит keys.ts', 'Editing keys.ts'],
      [{ type: 'fileRead', path: '/repo/README.md' }, 'Читает README.md', 'Reading README.md'],
      [{ type: 'search', query: 'timeout' }, 'Ищет «timeout»', 'Searching "timeout"'],
      [{ type: 'webSearch', queries: ['x'] }, 'Ищет в сети', 'Searching the web'],
      [{ type: 'webFetch', url: 'https://openrouter.ai/docs' }, 'Открывает openrouter.ai', 'Opening openrouter.ai'],
      [{ type: 'delegation', label: 'проверить тесты' }, 'Поручает субагенту: проверить тесты', 'Delegating: проверить тесты'],
      [{ type: 'backgroundTask', description: 'pnpm dev' }, 'Фоном: pnpm dev', 'In background: pnpm dev'],
      [
        { type: 'planSteps', steps: [{ step: 'a', status: 'completed' }, { step: 'b', status: 'completed' }, { step: 'c', status: 'completed' }, { step: 'd', status: 'active' }, { step: 'e' }, { step: 'f' }] },
        'План · шаг 4/6',
        'Plan · step 4/6',
      ],
      [{ type: 'reasoning', summary: [], content: [] }, 'Думает…', 'Thinking…'],
      [{ type: 'agentMessage', text: 'hi' }, 'Пишет ответ', 'Writing the reply'],
      [{ type: 'contextCompaction' }, 'Сжимает контекст', 'Compacting context'],
      [{ type: 'imageView', path: '/x.png' }, 'Смотрит изображение', 'Viewing an image'],
      [{ type: 'imageGeneration', prompt: 'x' }, 'Рисует изображение', 'Generating an image'],
    ]
    for (const [item, textRu, textEn] of cases) {
      const line = lineFromItem(item)
      assert.equal(ru(line), textRu, JSON.stringify(item))
      assert.equal(en(line), textEn, JSON.stringify(item))
    }
  })

  it('skips user messages and plans; hides plan steps when absent', () => {
    assert.equal(lineFromItem({ type: 'userMessage' }), null)
    assert.equal(lineFromItem({ type: 'plan', text: 'x' }), null)
    assert.equal(lineFromItem({ type: 'planSteps', steps: [] }), null)
  })

  it('cuts a long command to 40 characters on a word boundary', () => {
    const line = commandLine('node scripts/migrate-everything.js --database production --dry-run --verbose')
    assert.equal(line.verb, 'run')
    assert.ok((line.arg ?? '').length <= 40)
    assert.ok((line.arg ?? '').endsWith('…'))
  })

  it('unwraps provider shell wrappers and leading cd', () => {
    assert.equal(unwrapCommand(`/bin/zsh -lc 'pnpm test --filter x'`), 'pnpm test --filter x')
    assert.equal(unwrapCommand(`bash -lc "cd /repo && git push -f"`), 'git push -f')
    assert.equal(commandLine(`/bin/zsh -lc 'cd /repo && npm test'`).verb, 'test')
  })
})

describe('MCP tools (SPEC §6.4 service + verb map)', () => {
  it('maps service ids and prefixes, case-insensitive; others are title-cased', () => {
    assert.equal(serviceName('asana'), 'Asana')
    assert.equal(serviceName('claude_ai_Asana'), 'Asana')
    assert.equal(serviceName('google_calendar'), 'Календарь')
    assert.equal(serviceName('gcal'), 'Календарь')
    assert.equal(serviceName('Gmail'), 'Почта')
    assert.equal(serviceName('google_drive'), 'Диск')
    assert.equal(serviceName('google_docs'), 'Документы')
    assert.equal(serviceName('google_sheets'), 'Таблицы')
    assert.equal(serviceName('aside'), 'Браузер')
    assert.equal(serviceName('n8n'), 'n8n')
    assert.equal(serviceName('github'), 'GitHub')
    assert.equal(serviceName('bb-bridge'), 'Bb Bridge')
  })

  it('maps verb stems on snake_case / camelCase parts, outbound first', () => {
    const cases: Array<[string, string | null]> = [
      ['search_tasks', 'search'], ['list_projects', 'search'], ['find', 'search'], ['query_db', 'search'],
      ['get_task', 'read'], ['readFile', 'read'], ['fetch_page', 'read'], ['view', 'read'],
      ['create_task', 'create'], ['add_tag', 'create'],
      ['update_task', 'update'], ['edit_page', 'update'], ['set_due', 'update'], ['patch', 'update'],
      ['move_task', 'move'], ['reschedule', 'move'],
      ['send_message', 'send'], ['chat_postMessage', 'send'], ['reply_thread', 'send'], ['publish', 'send'],
      ['share_file', 'send'], ['invite_user', 'send'],
      ['add_comment', 'comment'], ['delete_task', 'delete'], ['archive_thread', 'delete'], ['remove_tag', 'delete'],
      ['list_comments', 'search'], ['frobnicate', null],
    ]
    for (const [tool, verb] of cases) assert.equal(toolVerb(tool), verb, tool)
  })

  it('takes the object from the first known string argument, ≤ 36 on a word boundary', () => {
    assert.equal(toolObject({ name: 'Счёт Kalinka', title: 'x' }), 'Счёт Kalinka')
    assert.equal(toolObject({ id: 1, task_name: '', channel: '#ops-alerts' }), '#ops-alerts')
    const long = toolObject({ text: 'Перенести все просроченные задачи проекта на следующую неделю' })
    assert.ok((long ?? '').length <= 36 && (long ?? '').endsWith('…'))
    assert.equal(toolObject(null), null)
  })

  it('renders the spec examples in RU and EN', () => {
    assert.equal(ru(toolLine('asana', 'move_task', { name: 'Счёт Kalinka' })), 'Asana: переносит «Счёт Kalinka»')
    assert.equal(en(toolLine('asana', 'move_task', { name: 'Счёт Kalinka' })), 'Asana: moving "Счёт Kalinka"')
    assert.equal(ru(toolLine('slack', 'read_channel', { channel: '#ops-alerts' })), 'Slack: читает #ops-alerts')
    assert.equal(ru(toolLine('google_calendar', 'find_free_slot', {})), 'Календарь: ищет')
    const send = toolLine('slack', 'chat_postMessage', {})
    assert.equal(send.outbound, true)
    assert.equal(ru(send), 'Slack: отправляет ↗')
    assert.equal(en(send), 'Slack: sending ↗')
    assert.equal(ru(toolLine('asana', 'add_comment', { text: 'Готово' })), 'Asana: комментирует «Готово» ↗')
    assert.equal(ru(toolLine('notion', 'frobnicate', {})), 'Notion: frobnicate')
  })

  it('parses mcp__server__tool names when the item has no server', () => {
    const line = toolLine(null, 'mcp__claude_ai_Asana__search_tasks', { query: 'overdue' })
    assert.deepEqual(line, { verb: 'tool', service: 'Asana', tool: 'search_tasks', toolVerb: 'search', arg: 'overdue' })
    assert.equal(toolLine(null, 'TodoWrite').verb, 'run')
  })

  it('bb <plugin> commands read as the matching service', () => {
    assert.equal(ru(commandLine('bb asana comment 1234 "Готово"')), 'Asana: комментирует ↗')
    assert.equal(ru(commandLine('bb slack post "#ops-alerts" "Трансфер 14:30"')), 'Slack: отправляет #ops-alerts ↗')
    assert.equal(commandLine('bb thread list').verb, 'run', 'bb core commands are not services')
    assert.equal(ru(commandLine('bb fireflies list')), 'Fireflies: ищет')
  })
})

describe('current item', () => {
  it('picks the newest started item without a completion (same item id)', () => {
    const events = [
      itemEvent('item/started', { type: 'fileRead', id: 'a', path: '/r/a.ts' }, NOW - 3_000),
      itemEvent('item/completed', { type: 'fileRead', id: 'a', path: '/r/a.ts' }, NOW - 2_500),
      itemEvent('item/started', { type: 'commandExecution', id: 'b', command: 'pnpm test' }, NOW - 2_000),
      itemEvent('item/started', { type: 'userMessage', id: 'u' }, NOW - 1_000),
    ]
    const current = currentItem(events)
    assert.equal(current?.line.verb, 'test')
    assert.equal(current?.since, NOW - 2_000)
    assert.equal(current?.lastItemAt, NOW - 1_000)
  })

  it('between items the agent thinks since the last completion; no events → null', () => {
    const events = [
      itemEvent('item/started', { type: 'fileRead', id: 'a', path: 'a' }, NOW - 3_000),
      itemEvent('item/completed', { type: 'fileRead', id: 'a', path: 'a' }, NOW - 2_000),
    ]
    assert.deepEqual(currentItem(events)?.line, { verb: 'think' })
    assert.equal(currentItem(events)?.since, NOW - 2_000)
    assert.equal(currentItem([]), null)
  })
})

describe('waits and stalls (SPEC §6.5)', () => {
  const wait = (overrides: Parameters<typeof makeRow>[1], busyChildren = 0, workflow: string | null = null, background: string | null = null) =>
    waitLine({ row: makeRow('t', overrides), busyChildren, workflow, background })

  it('renders every wait phrase', () => {
    assert.equal(ru(wait({ displayStatus: 'pending' })), 'В очереди: лимит параллельности')
    assert.equal(ru(wait({ displayStatus: 'waiting-for-host', environmentName: 'mac-mini' })), 'Ждёт хост «mac-mini»')
    assert.equal(en(wait({ displayStatus: 'waiting-for-host', environmentName: 'mac-mini' })), 'Waiting for host "mac-mini"')
    assert.equal(ru(wait({ displayStatus: 'provisioning' })), 'Готовит окружение')
    assert.equal(ru(wait({ displayStatus: 'starting' })), 'Запускается…')
    assert.equal(ru(wait({ displayStatus: 'stopping' })), 'Останавливается…')
    assert.equal(ru(wait({}, 3)), 'Ждёт 3 дочерних')
    assert.equal(ru(wait({}, 1)), 'Ждёт 1 дочерний')
    assert.equal(en(wait({}, 3)), 'Waiting on 3 children')
    assert.equal(ru(wait({ activity: { activeWorkflowCount: 1 } }, 0, 'judges')), 'Workflow «judges»')
    assert.equal(ru(wait({ activity: { activeBackgroundCommandCount: 1 } }, 0, null, 'pnpm dev')), 'Фоном: pnpm dev')
    assert.equal(wait({ activity: { activeWorkflowCount: 1 } }), null, 'unknown workflow name → no phrase (badge only)')
    assert.equal(wait({ displayStatus: 'active' }), null)
  })

  it('«Молчит N мин · последнее: …»', () => {
    assert.equal(ru(silentLine(9.7, { verb: 'test' })), 'Молчит 9 мин · последнее: Запускает тесты')
    assert.equal(en(silentLine(12, { verb: 'run', arg: 'pnpm import' })), 'Silent 12 min · last: Running pnpm import')
    assert.equal(ru(silentLine(8, null)), 'Молчит 8 мин · последнее: —')
    assert.deepEqual(silentLine(9, { verb: 'silent', minutes: 3, last: { verb: 'build' } }), { verb: 'silent', minutes: 9, last: { verb: 'build' } })
  })

  it('plural rules (0 1 2 5 11 12 21 22 25 111)', () => {
    const forms = [0, 1, 2, 5, 11, 12, 21, 22, 25, 111].map((n) => plural('ru', n))
    assert.deepEqual(forms, ['many', 'one', 'few', 'many', 'many', 'many', 'one', 'few', 'many', 'many'])
    assert.equal(plural('ru', 1.5), 'other')
    assert.deepEqual([0, 1, 2].map((n) => plural('en', n)), ['other', 'one', 'other'])
    assert.equal(ru({ verb: 'edit', arg: 'a.ts', more: 21 }), 'Правит a.ts (+21 файл)')
    assert.equal(ru({ verb: 'edit', arg: 'a.ts', more: 5 }), 'Правит a.ts (+5 файлов)')
    assert.equal(ru({ verb: 'waitChildren', n: 11 }), 'Ждёт 11 дочерних')
  })
})

describe('update-rate rules (SPEC §6.4)', () => {
  const tool = { line: { verb: 'test' } as NowLine, since: NOW, lastItemAt: NOW }
  const think = (since: number) => ({ line: { verb: 'think' } as NowLine, since, lastItemAt: since })

  it('shows the first line at once; then at most one change per 2 s', () => {
    const first = smooth(undefined, tool, NOW)
    assert.equal(first.changed, true)
    const state = { line: first.show, shownAt: NOW }
    const early = smooth(state, { line: { verb: 'build' }, since: NOW + 500, lastItemAt: NOW + 500 }, NOW + 500)
    assert.equal(early.changed, false)
    assert.equal(early.retryAt, NOW + 2_000)
    const later = smooth(state, { line: { verb: 'build' }, since: NOW + 500, lastItemAt: NOW + 500 }, NOW + 2_000)
    assert.equal(later.changed, true)
  })

  it('«Думает…» only after 1.5 s and never replaces a tool line younger than 3 s', () => {
    const state = { line: { verb: 'test' } as NowLine, shownAt: NOW }
    const young = smooth(state, think(NOW + 2_100), NOW + 2_500)
    assert.equal(young.changed, false, 'reasoning started 0.4 s ago')
    assert.equal(young.retryAt, NOW + 3_600)
    const toolFresh = smooth(state, think(NOW), NOW + 2_000)
    assert.equal(toolFresh.changed, false, 'tool line younger than 3 s')
    assert.equal(toolFresh.retryAt, NOW + 3_000)
    assert.equal(smooth(state, think(NOW), NOW + 3_000).changed, true)
  })

  it('an identical line is no change', () => {
    assert.equal(smooth({ line: { verb: 'test' }, shownAt: NOW }, tool, NOW + 100).changed, false)
  })
})
