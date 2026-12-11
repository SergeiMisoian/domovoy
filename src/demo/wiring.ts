import type { DemoWiring } from '../../server.ts'
import { createDemo } from './player.ts'
import { DEMO_NAMES } from './scenario.ts'
import { SwitchableModel } from './switch.ts'

export const demoWiring: DemoWiring = {
  wrap: (primary) => new SwitchableModel(primary),
  control(model, ctx) {
    if (!(model instanceof SwitchableModel)) throw new TypeError('Expected SwitchableModel')
    let active: { name: string; controller: AbortController } | undefined
    const stop = () => {
      const current = active
      active = undefined
      model.switchTo(null)
      current?.controller.abort()
    }
    return {
      scenarios: async () => DEMO_NAMES,
      current: () => active?.name ?? null,
      stop,
      async start(name) {
        const demo = createDemo(name, {
          createModel: ctx.createModel, log: ctx.log, config: ctx.config(), session: ctx.session(), currentSession: ctx.session,
          executeIntent: (intent, sdk) => sdk === model.demoSdk
            ? ctx.executeIntent(intent, sdk)
            : Promise.resolve({ ok: false, code: 'expired' }),
        })
        if (!demo) return false
        const previous = active
        const controller = new AbortController()
        active = { name, controller }
        model.switchTo(demo.model, demo.sdk)
        previous?.controller.abort()
        void demo.run(controller.signal).catch(() => {
          ctx.log.warn('demo failed: ' + name)
        }).finally(() => {
          if (active?.controller === controller) stop()
        })
        return true
      },
    }
  },
}
