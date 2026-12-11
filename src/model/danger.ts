// Dangerous approvals (SPEC §6.7): irreversible commands and external sends need a 600 ms hold and get no inline
// Allow. Owned by WP-1 (the request normaliser sets Request.approval.danger). Pure.
//
// Placed in src/model/ rather than §10.2's src/actions/danger.ts because WP-1 owns "requests (normalise + danger)"
// (§11.2); src/actions/ may import it. See docs/DECISIONS.md.
import type { Danger } from '../contract/v1.ts'

const RULES: ReadonlyArray<readonly [Danger, RegExp]> = [
  ['rm', /\brm\s+(?:-[a-z]*r[a-z]*f[a-z]*|-[a-z]*f[a-z]*r[a-z]*|-r\s+-f|-f\s+-r)\b/i],
  ['sudo', /(?:^|[;&|(]\s*|\s)sudo\b/],
  ['forcePush', /\bgit\s+push\b[^\n;&|]*\s(?:--force(?:-with-lease)?\b|-f\b)/],
  ['reset', /\bgit\s+reset\b[^\n;&|]*\s--hard\b/],
  ['drop', /\bDROP\s+(?:TABLE|DATABASE)\b/i],
  ['drop', /\bmkfs(?:\.\w+)?\b/],
  ['drop', /\bdd\s+[^\n]*\bif=/],
  ['sudo', /\bchmod\s+-R\s+777\b/],
  // running a downloaded script: closest copy is «права администратора»
  ['sudo', /\bcurl\b[^\n|]*\|\s*(?:sudo\s+)?(?:ba|z)?sh\b/],
]

/** Outbound sends by command (SPEC §6.4 outbound ↗): `bb slack post`, `bb asana comment`, `git push`, … */
const OUTBOUND_COMMAND = /\bbb\s+[\w-]+\s+(?:send|post|reply|comment|publish|share|invite)\b|\bgit\s+push\b/

/** The danger class of a shell command, or null. */
export function commandDanger(command: string): Danger | null {
  for (const [danger, re] of RULES) if (re.test(command)) return danger
  if (OUTBOUND_COMMAND.test(command)) return 'send'
  return null
}

/** Tool stems that send something out of the machine (SPEC §6.4 verb map). */
const OUTBOUND_TOOL = /(?:^|[_\W])(?:send|post|reply|publish|share|invite|comment)(?:$|[_\W])|chat_?postMessage/i

/** The danger class of an MCP / provider tool call, or null. */
export function toolDanger(tool: string): Danger | null {
  return OUTBOUND_TOOL.test(tool) ? 'send' : null
}
