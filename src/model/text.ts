// Text helpers shared by the model's pure rules: titles (SPEC §6.3), word-boundary cuts, Markdown stripping,
// provider labels and project marks. No I/O. Owned by WP-1.
import type { Lang, ProjectRef, Title } from '../contract/v1.ts'

/** The user's thread-names prefixes: «ops: …», «fix: …», «research: …» (SPEC §6.3 «Category tag»). */
const TAG_RE = /^([a-zа-яё]{2,12}):\s+(\S[\s\S]*)$/u

const UNTITLED: Record<Lang, string> = { ru: 'Без названия', en: 'Untitled' }

/** "ops: Перенести задачи" → { tag: "ops", text: "Перенести задачи" }; falls back to titleFallback, then «Без названия». */
export function parseTitle(title: string | null | undefined, fallback: string | null | undefined, lang: Lang): Title {
  const raw = oneLine(title ?? '') || oneLine(fallback ?? '')
  if (raw === '') return { tag: null, text: UNTITLED[lang] }
  const match = TAG_RE.exec(raw)
  if (match === null) return { tag: null, text: clip(raw, 2_000) }
  return { tag: match[1] ?? null, text: clip((match[2] ?? '').trim(), 2_000) }
}

/** Collapses whitespace to single spaces and trims. */
export function oneLine(text: string): string {
  return text.replace(/\s+/g, ' ').trim()
}

/** Hard cut (no ellipsis) for contract length limits. */
export function clip(text: string, max: number): string {
  return text.length <= max ? text : text.slice(0, max)
}

/**
 * Cuts to at most `max` characters on a word boundary and appends «…» when cut (the ellipsis counts towards `max`).
 * A boundary is used only when it keeps at least 60 % of the budget; otherwise the word is split.
 */
export function cutWords(text: string, max: number): string {
  const line = oneLine(text)
  if (line.length <= max) return line
  const slice = line.slice(0, Math.max(1, max - 1))
  const space = slice.lastIndexOf(' ')
  const kept = space >= max * 0.6 ? slice.slice(0, space) : slice
  return `${kept.replace(/[\s,;:.–—-]+$/u, '')}…`
}

/** Last path component: "/repo/src/keys.ts" → "keys.ts". */
export function basename(path: string): string {
  const trimmed = path.replace(/\/+$/, '')
  const index = trimmed.lastIndexOf('/')
  return index < 0 ? trimmed : trimmed.slice(index + 1)
}

/** URL host, or the input when it is not a URL. */
export function urlHost(url: string): string {
  try {
    return new URL(url).host || url
  } catch {
    return url
  }
}

/** Removes Markdown markers so a paragraph reads as plain text (links keep their label, images their alt). */
export function stripMarkdown(text: string): string {
  return text
    .replace(/```[\s\S]*?(?:```|$)/g, ' ')
    .replace(/!\[([^\]]*)\]\([^)]*\)/g, '$1')
    .replace(/\[([^\]]+)\]\([^)]*\)/g, '$1')
    .replace(/^\s{0,3}#{1,6}\s+/gm, '')
    .replace(/^\s*(?:[-*+]|\d+[.)])\s+/gm, '')
    .replace(/^\s*>\s?/gm, '')
    .replace(/(\*\*|__)(.+?)\1/g, '$2')
    .replace(/(^|[\s(«"])[*_]([^*_\n]+)[*_](?=$|[\s).,;:!?»"])/g, '$1$2')
    .replace(/~~(.+?)~~/g, '$1')
    .replace(/`([^`]+)`/g, '$1')
}

/** Stable dusty-colour index (0…7) for a project id (SPEC §6.3, Tokens.projectMarks). FNV-1a. */
export function projectMark(projectId: string): number {
  let h = 2166136261
  for (let i = 0; i < projectId.length; i += 1) h = Math.imul(h ^ projectId.charCodeAt(i), 16777619)
  return (h >>> 0) % 8
}

export function projectRef(projectId: string, names: ReadonlyMap<string, string>): ProjectRef {
  return { id: projectId, name: clip(names.get(projectId) ?? projectId, 200), mark: projectMark(projectId) }
}

const PROVIDER_LABELS: Readonly<Record<string, string>> = {
  codex: 'Codex',
  'claude-code': 'Claude',
  claude: 'Claude',
  pi: 'Pi',
  opencode: 'OpenCode',
}

/** Provider display name: bb's own label, then a known id, then a readable id ("acp-foo-bar" → "Foo Bar"). */
export function providerLabel(providerId: string, displayNames: ReadonlyMap<string, string>): string {
  const known = displayNames.get(providerId)
  if (known !== undefined && known !== '') return clip(known, 100)
  const fixed = PROVIDER_LABELS[providerId]
  if (fixed !== undefined) return fixed
  return clip(titleCase(providerId.replace(/^acp-/, '')), 100) || providerId
}

/** "google_drive-sync" → "Google Drive Sync". */
export function titleCase(id: string): string {
  return id
    .split(/[-_\s.]+/)
    .filter(Boolean)
    .map((part) => part.charAt(0).toUpperCase() + part.slice(1))
    .join(' ')
}

/** FNV-1a over a string, as 8 hex chars (cheap structural hash for patch diffs and transient ids). */
export function hash32(text: string): string {
  let h = 2166136261
  for (let i = 0; i < text.length; i += 1) h = Math.imul(h ^ text.charCodeAt(i), 16777619)
  return (h >>> 0).toString(16).padStart(8, '0')
}

export function errorText(error: unknown): string {
  return error instanceof Error ? error.message : String(error)
}

export const iso = (ms: number): string => new Date(ms).toISOString()
