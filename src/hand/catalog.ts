import type { ProviderRow, Sdk, ThreadResponse } from '../shared/sdk-types.ts'

// Both providers expose image inputs in the installed BB. Keep their catalogs live and scoped to the target.
const choices = [
  { providerId: 'codex', id: 'gpt-6.2-sol' },
  { providerId: 'codex', id: 'gpt-6.3-astra' },
  { providerId: 'claude-code', id: 'claude-opus-5-5' },
]
const imageProviders = new Set(choices.map(choice => choice.providerId))

export async function projects(sdk: Sdk) {
  return (await sdk.projects.list({ includePersonal: true })).map(({ id, name }) => ({ id, name }))
}

export function validThread(
  row: Pick<ThreadResponse, 'projectId' | 'visibility' | 'deletedAt' | 'archivedAt'>,
  projectId: string,
) {
  return row.projectId === projectId && row.visibility === 'visible' && !row.deletedAt && !row.archivedAt
}

export async function threads(sdk: Sdk, projectId: string) {
  const rows: Array<{ id: string; title: string; providerId: string; busy: boolean }> = []
  for (let offset = 0; offset < 2000; offset += 200) {
    const page = await sdk.threads.list({ projectId, archived: false, limit: 200, offset })
    for (const row of page) {
      if (!validThread(row, projectId) || !imageProviders.has(row.providerId)) continue
      rows.push({
        id: row.id,
        title: (row.title || row.titleFallback || row.id).slice(0, 110),
        providerId: row.providerId,
        busy: row.status !== 'idle' && row.status !== 'error',
      })
    }
    if (page.length < 200) break
  }
  return rows
}

type ProviderModel = Awaited<ReturnType<Sdk['providers']['models']>>['models'][number]

// BB lists the standard tier on the provider. A model may narrow the accelerators,
// and an absent restriction (e.g. Opus) differs from an explicitly empty list.
function speeds(provider: ProviderRow, model: ProviderModel) {
  const tiers = provider.serviceTiers ?? []
  const allowed = model.supportedServiceTiers
  const options = tiers.flatMap((tier) => {
    const detail = allowed?.find((t) => t.id === tier.id)
    if (tier.id !== 'default' && allowed && !detail) return []
    const description = detail?.description ?? tier.description
    return [{ id: tier.id, label: detail?.label ?? tier.label, ...(description ? { description } : {}) }]
  })
  return options.length > 1 && options.some((t) => t.id === 'default') ? options : []
}

export async function models(sdk: Sdk, projectId: string, thread?: ThreadResponse) {
  const scope = thread?.environmentId ? { environmentId: thread.environmentId } : { projectId }
  const providers = (
    await sdk.providers.list(thread?.environmentId ? { environmentId: thread.environmentId } : {})
  ).filter((p) => p.available && imageProviders.has(p.id) && (!thread || p.id === thread.providerId))
  const catalogs = await Promise.all(
    providers.map(async (p) => {
      try {
        const list = await sdk.providers.models({ ...scope, providerId: p.id, preferCached: true })
        return list.models.map((m) => {
          const efforts = [...new Set(m.supportedReasoningEfforts.map((e) => e.reasoningEffort))]
          return {
            providerId: p.id,
            provider: p.displayName,
            id: m.model || m.id,
            name: m.displayName,
            efforts,
            serviceTiers: speeds(p, m),
            defaultEffort: efforts.includes(m.defaultReasoningEffort) ? m.defaultReasoningEffort : (efforts[0] ?? ''),
            isDefault: m.isDefault,
          }
        })
      } catch {
        return []
      }
    }),
  )
  const available = catalogs.flat()
  return choices.flatMap(({ providerId, id }) => {
    const item = available.find(m => m.providerId === providerId && m.id === id)
    return item ? [{ ...item, isDefault: id === choices[0]!.id }] : []
  })
}
