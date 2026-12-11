// Server-side rendering of a structured «Сейчас» line with the SPEC §8 copy (now.* / wait.* / verb.* keys), RU and
// EN, with CLDR plurals. The helper localises lines itself (Strings/NowText.swift); this mirror exists for the CLI
// (`bb domovoy snapshot`), logs and the model's tests, which pin the spec's example strings. Pure. Owned by WP-1.
import type { Lang, NowLine, NowLineCore, ToolVerb } from '../contract/v1.ts'

/** CLDR plural category: RU one / few / many / other (fractions), EN one / other. */
export function plural(lang: Lang, n: number): 'one' | 'few' | 'many' | 'other' {
  if (!Number.isInteger(n)) return 'other'
  if (lang === 'en') return n === 1 ? 'one' : 'other'
  const mod10 = n % 10
  const mod100 = n % 100
  if (mod10 === 1 && mod100 !== 11) return 'one'
  if (mod10 >= 2 && mod10 <= 4 && !(mod100 >= 12 && mod100 <= 14)) return 'few'
  return 'many'
}

const pick = (lang: Lang, n: number, forms: Partial<Record<'one' | 'few' | 'many' | 'other', string>>): string =>
  (forms[plural(lang, n)] ?? forms.other ?? '').replace('#', String(n))

const VERBS: Record<Lang, Record<ToolVerb, string>> = {
  ru: {
    search: 'ищет', read: 'читает', create: 'создаёт', update: 'обновляет', move: 'переносит', send: 'отправляет',
    comment: 'комментирует', delete: 'удаляет',
  },
  en: {
    search: 'searching', read: 'reading', create: 'creating', update: 'updating', move: 'moving', send: 'sending',
    comment: 'commenting', delete: 'deleting',
  },
}

const quote = (lang: Lang, text: string) => (lang === 'ru' ? `«${text}»` : `"${text}"`)
const OUT = ' ↗'

function core(line: NowLineCore, lang: Lang): string {
  const ru = lang === 'ru'
  const arg = line.arg ?? ''
  switch (line.verb) {
    case 'test':
      return ru ? 'Запускает тесты' : 'Running tests'
    case 'build':
      return ru ? 'Собирает' : 'Building'
    case 'push':
      return ru ? 'Публикует ветку' : 'Pushing branch'
    case 'git':
      return ru ? 'Смотрит git-статус' : 'Checking git status'
    case 'run':
      return ru ? `Выполняет ${arg}` : `Running ${arg}`
    case 'edit': {
      const more = line.more ?? 0
      if (more === 0) return ru ? `Правит ${arg}` : `Editing ${arg}`
      return ru
        ? `Правит ${arg} (+${pick(lang, more, { one: '# файл', few: '# файла', many: '# файлов', other: '# файла' })})`
        : `Editing ${arg} (+${more} files)`
    }
    case 'read':
      return ru ? `Читает ${arg}`.trim() : `Reading ${arg}`.trim()
    case 'search':
      return ru ? `Ищет ${quote(lang, arg)}` : `Searching ${quote(lang, arg)}`
    case 'web':
      return ru ? 'Ищет в сети' : 'Searching the web'
    case 'fetch':
      return ru ? `Открывает ${arg}` : `Opening ${arg}`
    case 'tool': {
      const service = line.service ?? ''
      if (line.toolVerb === undefined) return `${service}: ${line.tool ?? ''}`
      const object = arg === '' ? '' : ` ${arg.startsWith('#') || arg.startsWith('@') ? arg : quote(lang, arg)}`
      return `${service}: ${VERBS[lang][line.toolVerb]}${object}`
    }
    case 'delegate':
      return ru ? `Поручает субагенту: ${arg}` : `Delegating: ${arg}`
    case 'bg':
      return ru ? `Фоном: ${arg}` : `In background: ${arg}`
    case 'plan':
      return line.step === undefined
        ? ru ? 'План' : 'Plan'
        : ru ? `План · шаг ${line.step.i}/${line.step.n}` : `Plan · step ${line.step.i}/${line.step.n}`
    case 'think':
      return ru ? 'Думает…' : 'Thinking…'
    case 'write':
      return ru ? 'Пишет ответ' : 'Writing the reply'
    case 'compact':
      return ru ? 'Сжимает контекст' : 'Compacting context'
    case 'image':
      return ru ? 'Смотрит изображение' : 'Viewing an image'
    case 'imageGen':
      return ru ? 'Рисует изображение' : 'Generating an image'
    case 'waitChildren': {
      const n = line.n ?? 0
      return ru
        ? `Ждёт ${pick(lang, n, { one: '# дочерний', few: '# дочерних', many: '# дочерних', other: '# дочернего' })}`
        : `Waiting on ${pick(lang, n, { one: '# child', other: '# children' })}`
    }
    case 'workflow':
      return `Workflow ${quote(lang, arg)}`
    case 'limit':
      return ru ? 'В очереди: лимит параллельности' : 'Queued: concurrency limit'
    case 'host':
      return ru ? `Ждёт хост ${quote(lang, arg)}` : `Waiting for host ${quote(lang, arg)}`
    case 'provisioning':
      return ru ? 'Готовит окружение' : 'Preparing the environment'
    case 'starting':
      return ru ? 'Запускается…' : 'Starting…'
    case 'stopping':
      return ru ? 'Останавливается…' : 'Stopping…'
    case 'silent':
      return ru ? 'Молчит' : 'Silent'
  }
}

/** «Asana: переносит «Счёт Kalinka»», «Slack: отправляет ↗», «Молчит 9 мин · последнее: Запускает тесты». */
export function formatNow(line: NowLine, lang: Lang): string {
  if (line.verb === 'silent') {
    const minutes = line.minutes ?? 0
    const last = line.last === undefined ? (lang === 'ru' ? '—' : '—') : formatCore(line.last, lang)
    return lang === 'ru' ? `Молчит ${minutes} мин · последнее: ${last}` : `Silent ${minutes} min · last: ${last}`
  }
  return formatCore(line, lang)
}

function formatCore(line: NowLineCore, lang: Lang): string {
  return `${core(line, lang)}${line.outbound === true ? OUT : ''}`
}
