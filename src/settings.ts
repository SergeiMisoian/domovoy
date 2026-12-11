// Plugin settings (SPEC §9.1): the 12 P0 keys, host-rendered by bb, `bb plugin config domovoy …`, validated by zod
// (errors show under the field). Owned by WP-2 (plugin-server). Runtime state (quietUntil, presenting, pinned) lives
// in plugin kv (src/actions/session.ts), not here.
import type { PluginSettingDescriptors } from '@get-bb/plugin-sdk'
import { z } from 'zod'
import type { HelperSettings, Lang } from './contract/v1.ts'

/** Chords that switch the input source on this Mac (com.apple.symbolichotkeys 60/61) or belong to island. */
const RESERVED_CHORDS: Record<string, 'layout' | 'taken'> = {
  'ctrl+space': 'layout',
  'ctrl+option+space': 'layout',
  'option+space': 'taken',
}

const CHORD_RE = /^(?:(ctrl|option|cmd|shift)\+)+[a-z0-9]$/

/** Normalises modifier order and aliases: "Option+Ctrl+K" → "ctrl+option+k". */
export function normalizeChord(chord: string): string {
  const parts = chord
    .toLowerCase()
    .split('+')
    .map((part) => part.trim())
    .filter(Boolean)
  const key = parts.pop() ?? ''
  const alias: Record<string, string> = { control: 'ctrl', alt: 'option', opt: 'option', command: 'cmd' }
  const order = ['ctrl', 'option', 'shift', 'cmd']
  const mods = [...new Set(parts.map((p) => alias[p] ?? p))].sort((a, b) => order.indexOf(a) - order.indexOf(b))
  return [...mods, key].join('+')
}

/** The validation message for a chord, or null when it is acceptable (SPEC §5.3, copy err.hotkeyReserved). */
export function hotkeyProblem(chord: string): string | null {
  const normalized = normalizeChord(chord)
  const reserved = RESERVED_CHORDS[normalized]
  if (reserved === 'layout') return `${chord.trim()} переключает раскладку — выберите другое`
  if (reserved === 'taken') return `${chord.trim()} занято — выберите другое`
  if (!CHORD_RE.test(normalized)) return 'Формат: модификаторы через «+» и клавиша, например ctrl+option+k'
  if (!/(^|\+)(ctrl|cmd)\+/.test(normalized)) return 'Сочетание должно включать ctrl или cmd'
  return null
}

export const hotkeySchema = z.string().superRefine((value, ctx) => {
  const problem = hotkeyProblem(value)
  if (problem !== null) ctx.addIssue({ code: 'custom', message: problem })
})

/**
 * Descriptors for bb.settings.define (SPEC §9.1). Keys are part of `bb plugin config` and must stay stable.
 * bb renders one label per field, so the RU label is the label and the EN label goes into the description.
 */
export const settingsDescriptors = {
  enabled: { type: 'boolean', label: 'Показывать Домового в чёлке', description: 'Show Domovoy in the notch', default: true },
  language: {
    type: 'select',
    label: 'Язык',
    description: 'Language',
    options: ['ru', 'en'],
    experimental_optionLabels: { ru: 'Русский', en: 'English' },
    default: 'ru',
  },
  hotkey: {
    type: 'string',
    label: 'Горячая клавиша',
    description: 'Например ctrl+option+k; нужен ctrl или cmd. · Shortcut, e.g. ctrl+option+k',
    experimental_schema: hotkeySchema,
    default: 'ctrl+option+k',
  },
  showWork: {
    type: 'select',
    label: 'Показывать работу',
    description: 'Show working threads',
    options: ['always', 'hover'],
    experimental_optionLabels: { always: 'Всегда, приглушённо', hover: 'Только при наведении' },
    default: 'always',
  },
  signals: {
    type: 'select',
    label: 'Сигналы о запросах',
    description: 'Request alerts',
    options: ['all', 'questions', 'off'],
    experimental_optionLabels: { all: 'Все', questions: 'Только вопросы и планы', off: 'Только ушки' },
    default: 'all',
  },
  children: {
    type: 'select',
    label: 'Дочерние треды',
    description: 'Child threads',
    options: ['blockers', 'blockersFailures', 'none'],
    experimental_optionLabels: { blockers: 'Только блокеры', blockersFailures: 'Блокеры и сбои', none: 'Ничего' },
    default: 'blockers',
  },
  sound: { type: 'boolean', label: 'Звуки', description: 'Sounds', default: true },
  volume: {
    type: 'number',
    label: 'Громкость, %',
    description: 'Volume, % (0–100)',
    experimental_schema: z.number().int().min(0).max(100),
    default: 25,
  },
  doneDecayMin: {
    type: 'number',
    label: 'Готовые уходят из ушек через, мин',
    description: 'Done leaves the ears after, min (5–240)',
    experimental_schema: z.number().int().min(5).max(240),
    default: 30,
  },
  stallMinutes: {
    type: 'number',
    label: 'Считать, что тред молчит, через, мин',
    description: 'Mark silent after, min (3–30)',
    experimental_schema: z.number().int().min(3).max(30),
    default: 8,
  },
  meters: {
    type: 'boolean',
    label: 'Лимиты подписок',
    description: 'Нужен плагин provider-usage-local; без него лимиты скрыты. · Subscription limits',
    default: true,
  },
  debugLog: { type: 'boolean', label: 'Подробный журнал помощника', description: 'Verbose helper log', default: false },
} satisfies PluginSettingDescriptors

/** Values as bb hands them to the server (selects arrive as plain strings). */
export interface SettingsValues {
  enabled: boolean
  language: string
  hotkey: string
  showWork: string
  signals: string
  children: string
  sound: boolean
  volume: number
  doneDecayMin: number
  stallMinutes: number
  meters: boolean
  debugLog: boolean
}

export const DEFAULT_SETTINGS: SettingsValues = {
  enabled: true,
  language: 'ru',
  hotkey: 'ctrl+option+k',
  showWork: 'always',
  signals: 'all',
  children: 'blockers',
  sound: true,
  volume: 25,
  doneDecayMin: 30,
  stallMinutes: 8,
  meters: true,
  debugLog: false,
}

function pick<T extends string>(value: string, allowed: readonly T[], fallback: T): T {
  return (allowed as readonly string[]).includes(value) ? (value as T) : fallback
}

export function langOf(v: SettingsValues): Lang {
  return pick(v.language, ['ru', 'en'], 'ru')
}

/** The subset the helper renders with (contract HelperSettings). */
export function toHelperSettings(v: SettingsValues): HelperSettings {
  return {
    hotkey: hotkeyProblem(v.hotkey) === null ? normalizeChord(v.hotkey) : DEFAULT_SETTINGS.hotkey,
    showWork: pick(v.showWork, ['always', 'hover'], 'always'),
    signals: pick(v.signals, ['all', 'questions', 'off'], 'all'),
    sound: v.sound,
    volume: Math.max(0, Math.min(100, Math.round(v.volume))),
    debugLog: v.debugLog,
    meters: v.meters,
  }
}

export function sameHelperSettings(a: HelperSettings, b: HelperSettings): boolean {
  return JSON.stringify(a) === JSON.stringify(b)
}
