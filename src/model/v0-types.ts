// LEGACY v0 command types (WP-1 file, kept only for WP-2's foundation command executor). The v0 wire contract and the
// foundation model that used the rest of this file are gone; the wire is src/contract/v1.ts (domovoy.v1).
//
// Importers today: src/actions/commands.ts, src/actions/intents.ts, test/server/commands.test.ts (all WP-2).
// Delete this file when WP-2 executes intents natively.

export type Decision = 'allow_once' | 'allow_for_session' | 'deny'

export type Command =
  | { type: 'open'; threadId: string }
  | { type: 'approve'; threadId: string; interactionId: string; decision: Decision }
  | {
      type: 'answer'
      threadId: string
      interactionId: string
      /** keyed by question id */
      answers: Record<string, { selected: string[]; freeText?: string }>
    }
  /** Deny/keep-planning with feedback: resolves the interaction with 'deny' then sends the text. */
  | { type: 'deny-with-message'; threadId: string; interactionId: string; message: string }
  | { type: 'reply'; threadId: string; text: string; mode: 'auto' | 'steer' | 'queue' }
  | { type: 'stop'; threadId: string }
  | { type: 'mark-read'; threadId: string }
  | { type: 'archive'; threadId: string }
  | { type: 'retry'; threadId: string }
  | { type: 'pong'; at: number }

/**
 * For `open`, `message` is "delivered=<n>": the number of bb windows told to navigate. "delivered=0" means no bb
 * window is connected — launch/activate bb and send `open` again.
 */
export type CommandResult = { ok: true; message?: string } | { ok: false; error: string }
