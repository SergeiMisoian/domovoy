// Итог (result line) and facts (SPEC §6.8): deterministic extraction from the last assistant message. No AI. Pure.
// Owned by WP-1.
import type { Result } from '../contract/v1.ts'
import { cutWords, oneLine, stripMarkdown } from './text.ts'

export const RESULT_MAX = 160

/** A paragraph that is the agent's own summary: «Итог…», «Итого…», «Результат…», «Готово…», Summary, Result, Done. */
const LEAD_RE = /^(?:итог|итого|результат|готово|summary|result|done)(?![\p{L}\p{N}])/iu
/** Headings / list titles that mean "the agent needs something from you". */
const ASK_RE = /^(?:нужно от вас|вопрос(?:ы)?|questions?|next steps|нужно решение)(?![\p{L}\p{N}])/iu

/** Paragraphs of a Markdown text, code fences removed, blank-line separated. */
function paragraphs(text: string): string[] {
  return text
    .replace(/```[\s\S]*?(?:```|$)/g, '\n\n')
    .split(/\n\s*\n/)
    .map((p) => p.trim())
    .filter((p) => p !== '' && !/^(?:\||-{3,}$|\*{3,}$|_{3,}$)/.test(p))
}

/** A paragraph's first line without heading / bold / list markers, for the lead-word check. */
function leadOf(paragraph: string): string {
  return oneLine(stripMarkdown(paragraph.split('\n')[0] ?? '')).replace(/^[*_\s]+/, '')
}

/** The first sentence of a plain-text paragraph. */
function firstSentence(text: string): string {
  const match = /^[\s\S]*?[.!?…](?=\s|$)/u.exec(text)
  return (match?.[0] ?? text).trim()
}

/**
 * The Итог line (SPEC §6.8): the first paragraph that starts with Итог|Итого|Результат|Готово|Summary|Result|Done
 * (heading or bold allowed; when the heading stands alone, the paragraph under it); otherwise the first sentence of
 * the last paragraph. Markdown stripped, whitespace collapsed, ≤ 160 characters on a word boundary with «…».
 */
export function resultLine(text: string | null | undefined): string {
  if (text === null || text === undefined) return ''
  const paras = paragraphs(text)
  for (let i = 0; i < paras.length; i += 1) {
    const para = paras[i] ?? ''
    if (!LEAD_RE.test(leadOf(para))) continue
    let body = oneLine(stripMarkdown(para))
    // «## Итог» alone → the paragraph under it carries the content
    if (/^(?:итог|итого|результат|готово|summary|result|done)[\s:.—-]*$/iu.test(body) && paras[i + 1] !== undefined) {
      body = oneLine(stripMarkdown(paras[i + 1] ?? ''))
    }
    if (body !== '') return cutWords(body, RESULT_MAX)
  }
  const last = paras.at(-1)
  if (last === undefined) return ''
  return cutWords(firstSentence(oneLine(stripMarkdown(last))), RESULT_MAX)
}

/** «В ответе есть вопрос»: the last paragraph ends with «?», or a heading / list title asks for something. */
export function hasQuestion(text: string | null | undefined): boolean {
  if (text === null || text === undefined) return false
  const paras = paragraphs(text)
  const last = paras.at(-1)
  if (last !== undefined && /\?\s*$/.test(oneLine(stripMarkdown(last)))) return true
  for (const line of text.split('\n')) {
    const title = oneLine(stripMarkdown(line)).replace(/[:：]\s*$/, '')
    if (/^\s{0,3}(?:#{1,6}\s|\*\*|__|[-*+]\s)/.test(line) || /[:：]\s*$/.test(line)) {
      if (ASK_RE.test(title)) return true
    }
  }
  return false
}

/** The first PR / MR link: github.com/…/pull/N → «PR #N», gitlab…/merge_requests/N → «MR !N». */
export function prLink(text: string | null | undefined): { label: string; url: string } | null {
  if (text === null || text === undefined) return null
  const re = /https?:\/\/[^\s)>\]"'`]+/g
  for (const match of text.matchAll(re)) {
    const url = match[0].replace(/[.,;:!?]+$/, '')
    const pr = /^https?:\/\/(?:www\.)?github\.com\/[^/\s]+\/[^/\s]+\/pull\/(\d+)/.exec(url)
    if (pr !== null) return { label: `PR #${pr[1]}`, url: url.slice(0, 2_000) }
    const mr = /^https?:\/\/[^/\s]*gitlab[^/\s]*\/.+?\/(?:-\/)?merge_requests\/(\d+)/.exec(url)
    if (mr !== null) return { label: `MR !${mr[1]}`, url: url.slice(0, 2_000) }
  }
  return null
}

export interface ResultFacts {
  durationMs: number | null
  children: { done: number; total: number; failed: number } | null
}

/** The full Result for a settled family. */
export function extractResult(text: string | null | undefined, facts: ResultFacts): Result {
  return {
    line: resultLine(text),
    facts: { durationMs: facts.durationMs, children: facts.children, link: prLink(text) },
    hasQuestion: hasQuestion(text),
  }
}
