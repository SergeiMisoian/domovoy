// Scripted demo scenarios (SPEC §10.10 `bb domovoy demo <scenario>`, §10.13 visual QA). Owned by WP-7 (tests/QA).
//
// A scenario is a timeline of steps on a FakeBb (src/demo/fake-bb.ts) plus what the helper would do (presence, quiet,
// presenting, intents). The same scripts drive:
//   - `bb domovoy demo <name>` in the live plugin (src/demo/player.ts, real time; the helper shows it),
//   - the recorder (test/e2e/record.ts → .build/demo/<name>/: snapshots, the stream, transients, for --render),
//   - the end-to-end acceptance tests (test/e2e/*.test.ts, virtual time).
// Steps never assert; tests assert on what the plugin produced.
import type { Intent, IntentResult, Viewport } from '../contract/v1.ts'
import type { FakeBb, ThreadSpec } from './fake-bb.ts'
import { ask, item, results } from './payloads.ts'

export const S = 1_000
export const M = 60_000

/** What the helper (or the user at the helper) does in a scenario. */
export interface HelperPort {
  presence(p: { away?: boolean; bbFrontmost?: boolean }): Promise<void>
  quiet(until: '1h' | 'morning' | 'off'): Promise<void>
  presenting(on: boolean): Promise<void>
  /** null when the context has no intent path (live demo without actions). */
  intent(intent: Intent): Promise<IntentResult | null>
  viewport(viewport: Viewport): Promise<void>
}

export interface StepContext {
  bb: FakeBb
  helper: HelperPort
}

export interface Step {
  /** ms after the scenario start */
  at: number
  label: string
  run(ctx: StepContext): Promise<void>
  /** capture the plugin's snapshot after this step under this name (recorder, views) */
  capture?: string
}

export interface Scenario {
  name: string
  title: string
  summary: string
  /** P0 criteria this scenario is evidence for */
  criteria: string[]
  steps: Step[]
  /** ms to keep running after the last step (settle windows, batching) */
  tail: number
  /** state that exists before the plugin starts (found by the first sweep, no announcements) */
  seed?: (bb: FakeBb) => void
}

class Script {
  readonly steps: Step[] = []
  at(at: number, label: string, run: (ctx: StepContext) => Promise<void> | void, capture?: string): this {
    this.steps.push({ at, label, run: async (ctx) => { await run(ctx) }, ...(capture === undefined ? {} : { capture }) })
    return this
  }
  capture(at: number, name: string): this {
    return this.at(at, `capture ${name}`, () => undefined, name)
  }
}

function scenario(name: string, title: string, summary: string, criteria: string[], tail: number, build: (s: Script) => void, seed?: (bb: FakeBb) => void): Scenario {
  const script = new Script()
  build(script)
  script.steps.sort((a, b) => a.at - b.at)
  return { name, title, summary, criteria, steps: script.steps, tail, ...(seed === undefined ? {} : { seed }) }
}

// ---------------------------------------------------------------------------------------------------------------
// Building blocks

const running = (id: string, title: string, extra: Partial<ThreadSpec> = {}): ThreadSpec => ({ id, title, status: 'active', createdAgoMs: 5 * M, ...extra })

/** Idle history: `n` threads, `stale` of them untouched for 15–40 days (hygiene, «Спят»). */
function history(bb: FakeBb, n: number, stale: number): void {
  const titles = ['fix: Опечатка в футере', 'ops: Сверка счетов', 'research: Конкуренты Q4', 'feat: Фильтр по датам', 'docs: README бриджа', 'chore: Обновить зависимости']
  const specs: ThreadSpec[] = []
  for (let i = 0; i < n; i += 1) {
    const old = i < stale
    const ago = old ? (15 + (i % 25)) * 24 * 60 * M : (1 + (i % 12)) * 60 * M
    specs.push({ id: `thr_idle_${String(i).padStart(3, '0')}`, title: `${titles[i % titles.length]} ${i + 1}`, projectId: i % 3 === 0 ? 'proj_site' : 'proj_hub', createdAgoMs: ago + 30 * M, updatedAgoMs: ago })
  }
  bb.seed(specs)
}

async function fanOut(bb: FakeBb, root: string, n: number, title: (i: number) => string, opts: { project?: string } = {}): Promise<string[]> {
  const ids: string[] = []
  for (let i = 1; i <= n; i += 1) {
    const id = `${root}_c${String(i).padStart(2, '0')}`
    ids.push(id)
    await bb.spawn({ id, title: title(i), parent: root, status: 'active', projectId: opts.project ?? bb.row(root).projectId, createdAgoMs: 0 })
  }
  return ids
}

// ---------------------------------------------------------------------------------------------------------------
// Scenarios

export const SCENARIOS: Scenario[] = [
  scenario('empty', 'Покой', 'No visible threads, requests or meters. Leave running to measure the dormant helper.', ['P0-01'], S,
    (s) => s.capture(S, 'dormant'), (bb) => { bb.usage = null }),
  scenario('question', 'Вопрос', 'One thread asks a 3-option question; nod, alert, knock; answerable with 1.', ['P0-04', 'P0-08'], 5 * S, (s) => s
    .at(0, 'a running thread', ({ bb }) => bb.spawn(running('thr_deploy', 'ops: Выкатить лендинг', { projectId: 'proj_site' })))
    .at(1 * S, 'it works', ({ bb }) => bb.work('thr_deploy', item.command('npm run build')))
    .at(3 * S, 'it asks', ({ bb }) => bb.ask('thr_deploy', ask.question(), { id: 'int_env' }).then(() => undefined))
    .capture(8 * S, 'question')),

  scenario('approval-danger', 'Опасное разрешение', 'A force push and an external Slack send: no inline Allow, 600 ms hold.', ['P0-06'], 5 * S, (s) => s
    .at(0, 'two running threads', async ({ bb }) => {
      await bb.spawn(running('thr_release', 'feat: Релиз 0.52', { projectId: 'proj_notch' }))
      await bb.spawn(running('thr_digest', 'ops: Сводка для команды', { providerId: 'claude-code' }))
    })
    .at(2 * S, 'force push approval', ({ bb }) => bb.ask('thr_release', ask.command('git push --force origin main'), { id: 'int_push' }).then(() => undefined))
    .at(3 * S, 'slack send approval', ({ bb }) => bb.ask('thr_digest', ask.slackSend('#ops'), { id: 'int_slack' }).then(() => undefined))
    .at(4 * S, 'a plain command approval', ({ bb }) => bb.spawn(running('thr_tests', 'fix: Падающие тесты')).then(() => bb.ask('thr_tests', ask.command('npm test -- --watch=false'), { id: 'int_npm' })).then(() => undefined))
    .capture(10 * S, 'approvals')),

  ...(['codex', 'claude-code'] as const).map((providerId) => scenario(
    providerId === 'codex' ? 'plan' : 'plan-claude', providerId === 'codex' ? 'План' : 'План Claude Code', 'A plan approval with 7 steps: y approves, ⇧N revises (deny + send).', ['P0-07'], 5 * S, (s) => s
    .at(0, 'a planning thread', ({ bb }) => bb.spawn(running('thr_plan', 'feat: Мост помощника', { providerId, projectId: 'proj_notch', activity: { activePlanModeCount: 1 } })))
    .at(2 * S, 'plan ready', ({ bb }) => bb.ask('thr_plan', ask.plan(7), { id: 'int_plan' }).then(() => undefined))
    .capture(6 * S, 'plan'))),

  scenario('failure', 'Сбой', 'A root turn dies (failure alert + cue) and another hits the rate limit (no cue).', ['P0-09'], 5 * S, (s) => s
    .at(0, 'two running threads', async ({ bb }) => {
      await bb.spawn(running('thr_crawl', 'research: Цены конкурентов', { projectId: 'proj_alpina' }))
      await bb.spawn(running('thr_limit', 'feat: Импорт заказов'))
    })
    .at(2 * S, 'stream breaks', ({ bb }) => bb.fail('thr_crawl', 'stream disconnected before completion'))
    .at(4 * S, 'rate limit', ({ bb }) => bb.fail('thr_limit', 'Weekly limit reached', { rateLimit: { resetsAtMs: bb.now() + 45 * M } }))
    .capture(10 * S, 'failures')),

  scenario('fan-out-6', 'Семья из 6', 'A root with 6 children: one row, a 6-segment ladder, a hoisted grandchild question, a silent child failure, one toast and one cue.', ['P0-09'], 30 * S, (s) => s
    .at(0, 'root starts', async ({ bb }) => {
      await bb.spawn(running('thr_ocr', 'research: Сравнить 6 OCR-провайдеров', { projectId: 'proj_alpina' }))
      await bb.work('thr_ocr', item.delegate('Сравнить провайдеров на 40 сканах'))
    })
    .at(1 * S, '6 children', async ({ bb }) => {
      const kids = await fanOut(bb, 'thr_ocr', 6, (i) => `Провайдер ${i}: прогон на 40 сканах`)
      for (const [i, kid] of kids.entries()) await bb.work(kid, i % 2 === 0 ? item.fetch('api.ocr.example') : item.search('точность на рукописных'))
    })
    .at(4 * S, 'root waits on children', ({ bb }) => bb.finish('thr_ocr', null).then(() => bb.setActivity('thr_ocr', { activeBackgroundAgentCount: 6 })))
    .capture(5 * S, 'six')
    .at(6 * S, 'a grandchild', ({ bb }) => bb.spawn({ id: 'thr_ocr_c03_g1', title: 'Лицензии провайдера 3', parent: 'thr_ocr_c03', status: 'active', projectId: 'proj_alpina', createdAgoMs: 0 }))
    .at(8 * S, 'the grandchild asks', ({ bb }) => bb.ask('thr_ocr_c03_g1', ask.question('Брать платный тариф провайдера 3?', [['Да', 'yes'], ['Нет', 'no']]), { id: 'int_license' }).then(() => undefined))
    .capture(12 * S, 'hoisted')
    .at(14 * S, 'child 5 fails (silent)', ({ bb }) => bb.fail('thr_ocr_c05', 'пустой ответ'))
    .capture(18 * S, 'child-failed')
    .at(20 * S, 'the user answers in bb', ({ bb }) => bb.resolveInBb('int_license', { kind: 'user_answer', answers: { q1: { selected: ['no'] } } }))
    .at(22 * S, 'grandchild done', ({ bb }) => bb.finish('thr_ocr_c03_g1', 'Тариф не нужен.'))
    .at(24 * S, 'children finish', async ({ bb }) => {
      for (const i of [1, 2, 3, 4, 6]) await bb.finish(`thr_ocr_c0${i}`, `Провайдер ${i}: точность 9${i} %`)
    })
    .at(26 * S, 'root resumes and finishes', async ({ bb }) => {
      await bb.setActivity('thr_ocr', { activeBackgroundAgentCount: 0 })
      await bb.start('thr_ocr')
      await bb.work('thr_ocr', item.edit('report.md'))
    })
    .at(30 * S, 'root done', ({ bb }) => bb.finish('thr_ocr', 'Итог: лучший — провайдер 4 (94 %), провайдер 5 не ответил. Отчёт в report.md.'))
    .capture(60 * S, 'done')),

  scenario('fanout-24', 'Семья из 24', '9 running threads plus a 24-child fan-out: ≤ 10 rows in «В работе», no child as a top-level row.', ['P0-10', 'P0-13'], 5 * S, (s) => s
    .at(0, '9 running threads', async ({ bb }) => {
      const nine: Array<[string, string, Parameters<FakeBb['work']>[1]]> = [
        ['thr_asana', 'ops: Перенести просроченные задачи Asana', item.mcp('asana', 'update_task', { name: 'Счёт Kalinka', due_on: 'пт' })],
        ['thr_slack', 'ops: Сводка в #ops', item.mcp('slack', 'chat_postMessage', { channel: '#ops', text: 'Сводка за день' })],
        ['thr_keys', 'feat: Клавиши по кодам', item.edit('KeyRouter.swift', 'Tokens.swift', 'SPEC.md')],
        ['thr_tests', 'fix: Падающие e2e', item.command('npm test')],
        ['thr_push', 'chore: Публикация ветки', item.command('git push origin feat/keys')],
        ['thr_calendar', 'ops: Найти окно для встречи', item.mcp('google_calendar', 'find_free_slots', { summary: 'Созвон с Alpina' })],
        ['thr_docs', 'docs: README помощника', item.read('README.md')],
        ['thr_web', 'research: Цены OCR', item.fetch('openrouter.ai')],
        ['thr_plan', 'feat: Импорт заказов', item.plan(3, 6)],
      ]
      for (const [i, [id, title, work]] of nine.entries()) {
        await bb.spawn(running(id, title, { providerId: i === 0 ? 'claude-code' : 'codex', projectId: i % 2 === 0 ? 'proj_hub' : 'proj_site' }))
        await bb.work(id, work)
      }
    })
    .at(1 * S, 'a 24-child fan-out', async ({ bb }) => {
      await bb.spawn(running('thr_judge', 'research: Judge eval harness', { projectId: 'proj_alpina' }))
      const kids = await fanOut(bb, 'thr_judge', 24, (i) => `Судья r${i}`)
      for (const kid of kids) await bb.work(kid, item.fetch('api.openai.com'))
      await bb.finish('thr_judge', null)
      await bb.setActivity('thr_judge', { activeBackgroundAgentCount: 24 })
      for (const [i, kid] of kids.entries()) if (i < 18) await bb.finish(kid, results.judge(i + 1))
      await bb.fail(kids[18] ?? 'thr_judge_c19', 'таймаут')
    })
    .capture(6 * S, 'busy'), (bb) => history(bb, 30, 8)),

  scenario('toast-batch', 'Итоги пачкой', '3 completions within 20 s: one toast with 3 items and one cue; it folds into the ✓ count.', ['P0-14'], 30 * S, (s) => s
    .at(0, '3 running threads', async ({ bb }) => {
      await bb.spawn(running('thr_bridge', 'feat: Токен в мосте', { projectId: 'proj_notch' }))
      await bb.spawn(running('thr_overdue', 'ops: Просроченные задачи', { providerId: 'claude-code' }))
      await bb.spawn(running('thr_landing', 'perf: Ускорить лендинг', { projectId: 'proj_site' }))
    })
    .at(2 * S, 'first done', ({ bb }) => bb.finish('thr_bridge', results.pr))
    .at(8 * S, 'second done', ({ bb }) => bb.finish('thr_overdue', results.asana))
    .at(14 * S, 'third done', ({ bb }) => bb.finish('thr_landing', results.en))
    .capture(45 * S, 'toasted')),

  scenario('away', 'Пока вас не было', 'Lock ≥ 60 s while 2 requests and 3 completions happen: one digest, ≤ 1 cue, no replays.', ['P0-16'], 10 * S, (s) => s
    .at(0, '5 running threads', async ({ bb }) => {
      for (const [id, title] of [['thr_a1', 'feat: Фильтры'], ['thr_a2', 'fix: Таймзоны'], ['thr_a3', 'ops: Счета'], ['thr_a4', 'research: Отзывы'], ['thr_a5', 'docs: Онбординг']]) {
        await bb.spawn(running(id as string, title as string))
      }
    })
    .at(2 * S, 'the screen locks', ({ helper }) => helper.presence({ away: true }))
    .at(20 * S, 'a question', ({ bb }) => bb.ask('thr_a1', ask.question('Включить фильтр по умолчанию?', [['Да', 'yes'], ['Нет', 'no']]), { id: 'int_away_q' }).then(() => undefined))
    .at(40 * S, 'an approval', ({ bb }) => bb.ask('thr_a2', ask.command('npm run migrate'), { id: 'int_away_cmd' }).then(() => undefined))
    .at(60 * S, 'three completions', async ({ bb }) => {
      await bb.finish('thr_a3', results.asana)
      await bb.finish('thr_a4', results.short)
      await bb.finish('thr_a5', 'Итог: онбординг описан в 5 шагах.')
    })
    .at(3 * M, 'unlock', ({ helper }) => helper.presence({ away: false }))
    .capture(3 * M + 6 * S, 'digest')),

  scenario('quiet', 'Тишина', 'Quiet for an hour: no sound, nod, alert or toast; the ears keep counting; quiet off → digest.', ['P0-17'], 10 * S, (s) => s
    .at(0, 'two running threads', async ({ bb }) => {
      await bb.spawn(running('thr_q1', 'feat: Поиск по тредам'))
      await bb.spawn(running('thr_q2', 'ops: Отчёт за неделю', { providerId: 'claude-code' }))
    })
    .at(1 * S, 'quiet for 1 h', ({ helper }) => helper.quiet('1h'))
    .at(10 * S, 'a question in quiet', ({ bb }) => bb.ask('thr_q1', ask.question(), { id: 'int_quiet_q' }).then(() => undefined))
    .at(30 * S, 'a completion in quiet', ({ bb }) => bb.finish('thr_q2', results.asana))
    .capture(60 * S, 'quiet')
    .at(2 * M, 'quiet off', ({ helper }) => helper.quiet('off'))
    .capture(2 * M + 5 * S, 'after-quiet')),

  scenario('stall', 'Молчит', 'Every running family goes silent past stallMinutes: «Молчит N мин · последнее: …», hourglass ear.', ['P0-13'], 10 * S, (s) => s
    .at(0, 'three running threads', async ({ bb }) => {
      await bb.spawn(running('thr_s1', 'research: Длинный краулинг'))
      await bb.work('thr_s1', item.fetch('example.com'))
      await bb.spawn(running('thr_s2', 'fix: Зависший билд'))
      await bb.work('thr_s2', item.command('swift build'))
      await bb.spawn(running('thr_s3', 'ops: Сверка Asana', { providerId: 'claude-code' }))
      await bb.work('thr_s3', item.mcp('asana', 'search_tasks', { query: 'просрочено' }))
    })
    .capture(2 * M, 'working')
    .capture(10 * M, 'stalled')),

  scenario('presenting', 'Режим показа', 'Presenting hides titles, questions, commands, Итог and «Сейчас»; ears unaffected; cues muted.', ['P0-18'], 5 * S, (s) => s
    .at(0, 'work and a question', async ({ bb }) => {
      await bb.spawn(running('thr_p1', 'ops: Зарплаты за ноябрь'))
      await bb.work('thr_p1', item.mcp('google_sheets', 'update_values', { title: 'Зарплаты 11.2026' }))
      await bb.spawn(running('thr_p2', 'fix: Пароль в конфиге'))
    })
    .at(1 * S, 'presenting on', ({ helper }) => helper.presenting(true))
    .at(3 * S, 'a question while presenting', ({ bb }) => bb.ask('thr_p2', ask.command('cat .env.production'), { id: 'int_secret' }).then(() => undefined))
    .capture(8 * S, 'presenting')),

  scenario('meters', 'Лимиты', 'provider-usage-local meters: footer %, fuel line amber at ≥ 85 % and coral at ≥ 95 %.', ['P0-27'], 5 * S, (s) => s
    .at(0, 'work at 91 % weekly', async ({ bb }) => {
      bb.usage = [{ providerId: 'codex', displayName: 'Codex', windows: [{ label: 'Weekly limit', usedPercent: 91, resetsAt: '2026-12-17T09:00:00.000Z' }, { label: '5h', usedPercent: 40, resetsAt: null }] }]
      await bb.spawn(running('thr_m1', 'feat: Метры в подвале'))
    })
    .capture(3 * S, 'amber')),
]

/** The realistic day (SPEC §10.10 "replays a realistic day"): everything above in one 75-minute timeline. */
export const DAY: Scenario = scenario('day', 'День', 'A realistic day: morning work, a 24-child fan-out, questions, approvals, a plan, failures, batched completions, lock → digest, quiet → digest, presenting.', ['P0-09', 'P0-10', 'P0-13', 'P0-14', 'P0-16', 'P0-17', 'P0-28'], 30 * S, (s) => s
  .at(0, 'morning: two running threads', async ({ bb }) => {
    await bb.spawn(running('thr_asana', 'ops: Перенести просроченные задачи Asana', { providerId: 'claude-code' }))
    await bb.work('thr_asana', item.mcp('asana', 'update_task', { name: 'Счёт Kalinka' }))
    await bb.spawn(running('thr_keys', 'feat: Клавиши по кодам', { projectId: 'proj_notch' }))
    await bb.work('thr_keys', item.edit('KeyRouter.swift', 'Tokens.swift'))
  })
  .capture(10 * S, '01-morning')
  .at(30 * S, 'research fan-out of 24', async ({ bb }) => {
    await bb.spawn(running('thr_judge', 'research: Judge eval harness', { projectId: 'proj_alpina' }))
    const kids = await fanOut(bb, 'thr_judge', 24, (i) => `Судья r${i}`)
    for (const kid of kids) await bb.work(kid, item.fetch('api.openai.com'))
    await bb.finish('thr_judge', null)
    await bb.setActivity('thr_judge', { activeBackgroundAgentCount: 24 })
  })
  .at(60 * S, 'slack send', async ({ bb }) => {
    await bb.spawn(running('thr_slack', 'ops: Сводка в #ops'))
    await bb.work('thr_slack', item.mcp('slack', 'chat_postMessage', { channel: '#ops', text: 'Сводка за утро' }))
  })
  .capture(70 * S, '02-fanout')
  .at(2 * M, 'a grandchild question (hoisted)', async ({ bb }) => {
    await bb.spawn({ id: 'thr_judge_c07_g1', title: 'Судья r7 · таймаут', parent: 'thr_judge_c07', status: 'active', projectId: 'proj_alpina', createdAgoMs: 0 })
    await bb.ask('thr_judge_c07_g1', ask.question('Повторить r7 с таймаутом 120 с?', [['Да', 'yes'], ['Нет', 'no'], ['Пропустить', 'skip']]), { id: 'int_judge' })
  })
  .capture(2 * M + 5 * S, '03-question')
  .at(3 * M, 'approvals: npm test, force push', async ({ bb }) => {
    await bb.spawn(running('thr_tests', 'fix: Падающие тесты'))
    await bb.ask('thr_tests', ask.command('npm test -- --watch=false'), { id: 'int_npm' })
    await bb.spawn(running('thr_release', 'feat: Релиз 0.52', { projectId: 'proj_notch' }))
    await bb.ask('thr_release', ask.command('git push --force origin main'), { id: 'int_push' })
  })
  .at(4 * M, 'a plan', async ({ bb }) => {
    await bb.spawn(running('thr_plan', 'feat: Мост помощника', { projectId: 'proj_notch', activity: { activePlanModeCount: 1 } }))
    await bb.ask('thr_plan', ask.plan(7), { id: 'int_plan' })
  })
  .capture(4 * M + 5 * S, '04-needs')
  .at(5 * M, 'the user answers the judge question', ({ helper }) => helper.intent({ type: 'answer', requestId: 'int_judge', answers: { q1: { selected: ['yes'] } } }).then(() => undefined))
  .at(6 * M, '18 judges done, one fails (silent)', async ({ bb }) => {
    for (let i = 1; i <= 18; i += 1) await bb.finish(`thr_judge_c${String(i).padStart(2, '0')}`, results.judge(i))
    await bb.fail('thr_judge_c19', 'таймаут')
  })
  .at(7 * M, 'a root failure and a rate limit', async ({ bb }) => {
    await bb.spawn(running('thr_crawl', 'research: Цены конкурентов'))
    await bb.fail('thr_crawl', 'stream disconnected before completion')
    await bb.spawn(running('thr_import', 'feat: Импорт заказов'))
    await bb.fail('thr_import', 'Weekly limit reached', { rateLimit: { resetsAtMs: bb.now() + 45 * M } })
  })
  .capture(7 * M + 5 * S, '05-failures')
  .at(8 * M, 'three completions within 20 s', async ({ bb }) => {
    await bb.finish('thr_asana', results.asana)
  })
  .at(8 * M + 8 * S, 'second', ({ bb }) => bb.finish('thr_keys', results.pr))
  .at(8 * M + 15 * S, 'third', ({ bb }) => bb.finish('thr_slack', 'Итог: сводка отправлена в #ops.'))
  .capture(9 * M, '06-toast')
  .at(10 * M, 'lunch: the screen locks', ({ helper }) => helper.presence({ away: true }))
  .at(15 * M, 'while away: a question and an approval', async ({ bb }) => {
    await bb.spawn(running('thr_menu', 'ops: Меню на пятницу', { providerId: 'claude-code' }))
    await bb.ask('thr_menu', ask.question('Заказать на 12 человек?', [['Да', 'yes'], ['Нет', 'no']]), { id: 'int_menu' })
    await bb.ask('thr_tests', ask.fileChange(), { id: 'int_files' })
  })
  .at(20 * M, 'while away: three completions', async ({ bb }) => {
    await bb.spawn(running('thr_w1', 'docs: Онбординг'))
    await bb.spawn(running('thr_w2', 'fix: Таймзоны'))
    await bb.spawn(running('thr_w3', 'chore: Зависимости'))
    await bb.finish('thr_w1', 'Итог: онбординг описан в 5 шагах.')
    await bb.finish('thr_w2', results.short)
    await bb.finish('thr_w3', 'Обновил 14 пакетов. Итог: всё зелёное.')
  })
  .at(47 * M, 'back from lunch', ({ helper }) => helper.presence({ away: false }))
  .capture(47 * M + 6 * S, '07-digest')
  .at(50 * M, 'quiet for an hour', ({ helper }) => helper.quiet('1h'))
  .at(52 * M, 'a request in quiet', async ({ bb }) => {
    await bb.spawn(running('thr_q', 'ops: Счета за декабрь'))
    await bb.ask('thr_q', ask.question('Отправить счета сегодня?', [['Да', 'yes'], ['Завтра', 'tomorrow']]), { id: 'int_quiet' })
  })
  .capture(53 * M, '08-quiet')
  .at(60 * M, 'quiet off', ({ helper }) => helper.quiet('off'))
  .capture(60 * M + 6 * S, '09-after-quiet')
  .at(62 * M, 'the fan-out completes', async ({ bb }) => {
    for (let i = 20; i <= 24; i += 1) await bb.finish(`thr_judge_c${i}`, results.judge(i))
    await bb.finish('thr_judge_c07_g1', 'r7 повторён: 0.88')
    await bb.finish('thr_judge_c07', results.judge(7))
    await bb.setActivity('thr_judge', { activeBackgroundAgentCount: 0 })
    await bb.start('thr_judge')
    await bb.finish('thr_judge', results.research)
  })
  .capture(63 * M, '10-family-done')
  .at(64 * M, 'presenting on', ({ helper }) => helper.presenting(true))
  .capture(64 * M + 5 * S, '11-presenting')
  .at(65 * M, 'presenting off', ({ helper }) => helper.presenting(false))
  .capture(75 * M, '12-evening'), (bb) => history(bb, 60, 12))

export const ALL_SCENARIOS: Scenario[] = [...SCENARIOS, DAY]

export function findScenario(name: string): Scenario | undefined {
  return ALL_SCENARIOS.find((s) => s.name === name)
}

/** `bb domovoy demo` names (SPEC §10.10). */
export const DEMO_NAMES: string[] = ALL_SCENARIOS.map((s) => s.name)
