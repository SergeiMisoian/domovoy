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
  let lastDelivery: string | null = null
  async function execute(intent: Intent): Promise<IntentResult> {
    if (controller.signal.aborted) return Promise.resolve({ ok: false, code: 'expired' })
    const result = await executor.execute(intent)
    if (result.ok && result.delivery) lastDelivery = result.delivery
    return result
  }
  local.onChange(() => demo.refreshSession())
  return {
    name, demo, execute, requests, controller,
    get lastDelivery() { return lastDelivery },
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
    const swap = (next: typeof active) => {
      active?.dispose()
      active = next
      model.switchTo(next?.demo.model ?? null, next?.demo.sdk ?? null, next?.demo.setLivePresence)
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
      }).slice(-20).concat(active.lastDelivery ? ['lastDelivery/' + active.lastDelivery] : []) ?? [],
      get requests() { return active?.requests ?? null },
      execute(intent) {
        if ('requestId' in intent && intent.requestId.startsWith('int_demo_') &&
          !active?.demo.fake.interactionsById.has(intent.requestId)) return Promise.resolve({ ok: false, code: 'expired' })
        const targets = 'threadIds' in intent ? intent.threadIds
          : 'threadId' in intent ? [intent.threadId] : 'rootId' in intent ? [intent.rootId]
          : []
        if (targets.some((id) => id.startsWith('thr_demo_') && !active?.demo.fake.threads.has(id))) {
          return Promise.resolve({ ok: false, code: 'expired' })
        }
        return active?.execute(intent)
      },
      stop: () => swap(null),
      async start(name) {
        const next = prepare(name, ctx)
        if (!next) return false
        swap(next)
        void next.demo.run(next.controller.signal).catch(() => {
          ctx.log.warn('demo failed: ' + name)
        }).finally(() => {
          if (active === next) next.controller.abort()
        })
        return true
      },
    }
  },
}
