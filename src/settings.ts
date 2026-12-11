// Plugin settings: one flat bb settings form (Russian labels) that is the single
// source of truth. ClientSettings (contract.ts) is the subset the helper renders;
// helperEnabled and idleWindowHours stay on the server.
import type { PluginSettingDescriptors } from '@get-bb/plugin-sdk'
import { z } from 'zod'
import type { ClientSettings } from './contract.ts'

const TIME = /^(?:[01]\d|2[0-3]):[0-5]\d$/
const HOTKEY =
  /^(?:(?:(?:cmd|ctrl|opt|shift)\+){1,4}(?:[a-z0-9]|space|return|tab|escape|up|down|left|right|f(?:[1-9]|1\d|20)|[.,/;'[\]\-=`]))?$/

export const hotkeySchema = z.string().regex(HOTKEY, 'Формат: модификаторы через "+" и клавиша, например ctrl+opt+space')
export const timeSchema = z.string().regex(TIME, 'Время в формате ЧЧ:ММ, например 22:00')

/** Descriptors for bb.settings.define. Keys are part of `bb plugin config` and must stay stable. */
export const settingsDescriptors = {
  helperEnabled: {
    type: 'boolean',
    label: 'Показывать чёлку',
    description: 'Запускать нативное приложение, которое рисует чёлку. Выключите, чтобы остановить его.',
    default: true,
  },
  language: {
    type: 'select',
    label: 'Язык интерфейса',
    options: ['ru', 'en'],
    experimental_optionLabels: { ru: 'Русский', en: 'English' },
    default: 'ru',
  },
  appearance: {
    type: 'select',
    label: 'Оформление',
    options: ['black', 'glass'],
    experimental_optionLabels: { black: 'Чёрное', glass: 'Стекло' },
    default: 'black',
  },
  display: {
    type: 'select',
    label: 'Экран',
    options: ['notch', 'main', 'all'],
    experimental_optionLabels: { notch: 'Экран с вырезом', main: 'Основной экран', all: 'Все экраны' },
    default: 'notch',
  },
  showCompanion: {
    type: 'boolean',
    label: 'Показывать компаньона',
    description: 'Живой значок состояния рядом с вырезом.',
    default: true,
  },
  hoverToOpen: {
    type: 'boolean',
    label: 'Раскрывать при наведении',
    default: true,
  },
  openDoneOnHover: {
    type: 'boolean',
    label: 'Открывать готовый тред при наведении',
    description: 'Наведение на готовую строку открывает тред в bb. Выключено, чтобы не перехватывать фокус.',
    default: false,
  },
  hotkey: {
    type: 'string',
    label: 'Горячая клавиша',
    description: 'Например ctrl+opt+space. Пусто — без горячей клавиши.',
    experimental_schema: hotkeySchema,
    default: 'ctrl+opt+space',
  },
  maxRows: {
    type: 'number',
    label: 'Строк в обзоре',
    experimental_schema: z.number().int().min(1).max(50),
    default: 8,
  },
  sounds: {
    type: 'select',
    label: 'Звуки',
    options: ['soft', 'system', 'off'],
    experimental_optionLabels: { soft: 'Мягкие', system: 'Системные', off: 'Выключены' },
    default: 'soft',
  },
  volume: {
    type: 'number',
    label: 'Громкость, %',
    experimental_schema: z.number().int().min(0).max(100),
    default: 35,
  },
  quietHoursEnabled: {
    type: 'boolean',
    label: 'Тихие часы',
    description: 'Без звуков и всплывающих карточек в заданный промежуток.',
    default: false,
  },
  quietHoursFrom: {
    type: 'string',
    label: 'Тихие часы: с',
    experimental_schema: timeSchema,
    default: '22:00',
  },
  quietHoursTo: {
    type: 'string',
    label: 'Тихие часы: до',
    experimental_schema: timeSchema,
    default: '08:00',
  },
  idleWindowHours: {
    type: 'number',
    label: 'Прочитанные треды без работы, часов',
    description: 'Сколько часов показывать прочитанный тред без работы. 0 — скрывать сразу. Закреплённые видны всегда.',
    experimental_schema: z.number().int().min(0).max(720),
    default: 24,
  },
} satisfies PluginSettingDescriptors

/** Values as bb hands them to the server (selects arrive as plain strings). */
export interface SettingsValues {
  helperEnabled: boolean
  language: string
  appearance: string
  display: string
  showCompanion: boolean
  hoverToOpen: boolean
  openDoneOnHover: boolean
  hotkey: string
  maxRows: number
  sounds: string
  volume: number
  quietHoursEnabled: boolean
  quietHoursFrom: string
  quietHoursTo: string
  idleWindowHours: number
}

function pick<T extends string>(value: string, allowed: readonly T[], fallback: T): T {
  return (allowed as readonly string[]).includes(value) ? (value as T) : fallback
}

export function toClientSettings(v: SettingsValues): ClientSettings {
  return {
    language: pick(v.language, ['ru', 'en'], 'ru'),
    appearance: pick(v.appearance, ['black', 'glass'], 'black'),
    sounds: pick(v.sounds, ['soft', 'system', 'off'], 'soft'),
    volume: v.volume,
    showCompanion: v.showCompanion,
    hoverToOpen: v.hoverToOpen,
    openDoneOnHover: v.openDoneOnHover,
    hotkey: v.hotkey,
    maxRows: v.maxRows,
    quietHours: { enabled: v.quietHoursEnabled, from: v.quietHoursFrom, to: v.quietHoursTo },
    display: pick(v.display, ['notch', 'main', 'all'], 'notch'),
  }
}

/** Validates a `set-settings` patch from the helper. Unknown keys are rejected. */
export const clientSettingsPatchSchema = z
  .object({
    language: z.enum(['ru', 'en']),
    appearance: z.enum(['black', 'glass']),
    sounds: z.enum(['soft', 'system', 'off']),
    volume: z.number().int().min(0).max(100),
    showCompanion: z.boolean(),
    hoverToOpen: z.boolean(),
    openDoneOnHover: z.boolean(),
    hotkey: hotkeySchema,
    maxRows: z.number().int().min(1).max(50),
    quietHours: z.object({ enabled: z.boolean(), from: timeSchema, to: timeSchema }).partial().strict(),
    display: z.enum(['notch', 'main', 'all']),
  })
  .partial()
  .strict()

export type ClientSettingsPatch = z.infer<typeof clientSettingsPatchSchema>

/** Maps a validated helper patch onto the flat bb setting keys. */
export function patchToSettingValues(patch: ClientSettingsPatch): Partial<SettingsValues> {
  const out: Partial<SettingsValues> = {}
  if (patch.language !== undefined) out.language = patch.language
  if (patch.appearance !== undefined) out.appearance = patch.appearance
  if (patch.sounds !== undefined) out.sounds = patch.sounds
  if (patch.volume !== undefined) out.volume = patch.volume
  if (patch.showCompanion !== undefined) out.showCompanion = patch.showCompanion
  if (patch.hoverToOpen !== undefined) out.hoverToOpen = patch.hoverToOpen
  if (patch.openDoneOnHover !== undefined) out.openDoneOnHover = patch.openDoneOnHover
  if (patch.hotkey !== undefined) out.hotkey = patch.hotkey
  if (patch.maxRows !== undefined) out.maxRows = patch.maxRows
  if (patch.display !== undefined) out.display = patch.display
  if (patch.quietHours?.enabled !== undefined) out.quietHoursEnabled = patch.quietHours.enabled
  if (patch.quietHours?.from !== undefined) out.quietHoursFrom = patch.quietHours.from
  if (patch.quietHours?.to !== undefined) out.quietHoursTo = patch.quietHours.to
  return out
}

export function sameClientSettings(a: ClientSettings, b: ClientSettings): boolean {
  return JSON.stringify(a) === JSON.stringify(b)
}
