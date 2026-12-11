// The few server-made strings that reach the helper (interaction headlines, the
// untitled fallback). Everything else is localised by the helper from kinds.
export type Lang = 'ru' | 'en'

const STRINGS = {
  untitled: { ru: 'Без названия', en: 'Untitled' },
  planReview: { ru: 'Проверка плана', en: 'Plan review' },
  edit: { ru: 'Правка', en: 'Edit' },
  fileChanges: { ru: 'Изменение файлов', en: 'File changes' },
  permission: { ru: 'Запрос доступа', en: 'Permission request' },
  question: { ru: 'Вопрос', en: 'Question' },
  tool: { ru: 'Инструмент', en: 'Tool' },
  request: { ru: 'Запрос', en: 'Request' },
  more: { ru: 'ещё', en: 'more' },
} as const

export type StringKey = keyof typeof STRINGS

export function t(lang: Lang, key: StringKey): string {
  return STRINGS[key][lang]
}
