import type { DemoContext, DemoWiring } from '../../server.ts'
import { IntentExecutor } from '../actions/intents.ts'
import { RequestMemory } from '../actions/requests.ts'
import { SessionStore } from '../actions/session.ts'
import { UndoLedger } from '../actions/undo.ts'
import type { Intent, IntentResult } from '../contract/v1.ts'
import { createDemo } from './player.ts'
import { DEMO_NAMES } from './scenario.ts'
import { SwitchableModel } from './switch.ts'

function prepare(name: string, ctx: DemoContext) {
  const local = new SessionStore({ get: async () => undefined, set: async () => {} })
  const currentSession = () => {
    const real = ctx.session()
    const own = local.get()
    return { ...own, presenting: real.presenting || own.presenting, quietUntil: real.quietUntil ?? own.quietUntil }
  }
  const controller = new AbortController()
  const demo = createDemo(name, {
    createModel: ctx.createModel, log: ctx.log, config: ctx.config(), session: currentSession(), currentSession,
    executeIntent: (intent) => execute(intent),
  })
  if (!demo) return null
  const requests = new RequestMemory()
  const undo = new UndoLedger()
  const executor = new IntentExecutor({
    sdk: demo.sdk, model: demo.model, session: local, requests, undo, log: ctx.log,
  })
  function execute(intent: Intent): Promise<IntentResult> {
    if (controller.signal.aborted) return Promise.resolve({ ok: false, code: 'expired' })
    return executor.execute(intent)
  }
  local.onChange(() => demo.refreshSession())
  return {
    name, demo, execute, requests, controller,
    dispose() {
      controller.abort()
      executor.dispose()
      local.dispose()
      undo.clear()
    },
  }
}

export const demoWiring: DemoWiring = {
  wrap: (primary) => new SwitchableModel(primary),
  control(model, ctx) {
    if (!(model instanceof SwitchableModel)) throw new TypeError('Expected SwitchableModel')
    let active: ReturnType<typeof prepare> = null
    const retired = new Set<string>()
    const swap = (next: typeof active) => {
      if (active) {
        for (const id of active.demo.fake.threads.keys()) retired.add(id)
        active.dispose()
      }
      active = next
      model.switchTo(next?.demo.model ?? null, next?.demo.sdk ?? null)
    }
    return {
      refreshSession: () => active?.demo.refreshSession(),
      scenarios: async () => DEMO_NAMES,
      current: () => active?.name ?? null,
      actions: () => active?.demo.fake.calls.flatMap(({ path, args }) => {
        const data = args as { mode?: string; resolution?: { decision?: string } }
        if (path === 'threads.send') return ['send/' + data.mode]
        if (path === 'threads.interactions.resolve') return ['resolve/' + (data.resolution?.decision ?? 'answer')]
        return ['threads.stop', 'threads.open', 'threads.archive', 'threads.unarchive', 'threads.markRead', 'threads.markUnread'].includes(path) ? [path] : []
      }).slice(-20) ?? [],
      get requests() { return active?.requests ?? null },
      execute(intent) {
        if ('requestId' in intent && intent.requestId.startsWith('int_demo_') &&
          !active?.demo.fake.interactionsById.has(intent.requestId)) return Promise.resolve({ ok: false, code: 'expired' })
        if (active) return active.execute(intent)
        const targets = 'threadIds' in intent ? intent.threadIds
          : 'threadId' in intent ? [intent.threadId] : 'rootId' in intent ? [intent.rootId]
          : 'requestId' in intent ? [intent.requestId] : []
        if (targets.some((id) => retired.has(id))) return Promise.resolve({ ok: false, code: 'expired' })
        return undefined
      },
      stop: () => swap(null),
      async start(name) {
        const next = prepare(name, ctx)
        if (!next) return false
        swap(next)
        void next.demo.run(next.controller.signal).catch(() => {
          ctx.log.warn('demo failed: ' + name)
        }).finally(() => {
          if (active === next) swap(null)
        })
        return true
      },
    }
  },
}
