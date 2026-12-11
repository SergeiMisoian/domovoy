// A DomovoyModel that can swap its source at runtime (SPEC §10.10 `bb domovoy demo <scenario|off>`).
// Owned by WP-7 (tests/QA); WP-2 wires it in server.ts:
//
//   const model = new SwitchableModel(createModel({...}))           // Bridge, CLI and actions use `model` as before
//   demo:  const d = createDemo(name, {...}); model.switchTo(d.model, d.sdk); d.run(abort.signal)
//   off:   abort.abort(); model.switchTo(null)
//   intents: executeIntent(intent, { sdk: model.demoSdk ?? bb.sdk, … })   // a demo never reaches real threads
//
// The helper sees one continuous stream: the swap is ONE patch (rev + 1) that turns the old snapshot into the new one
// (familyRemove / family / order / requests / ears / counts / usage / hygiene / state), and every later patch of the
// inner model is re-numbered onto the outer revision. Transients of the inner model pass through.
import type { DomovoyModel, ModelConfig, ModelCounters, PluginEvents, SessionInputs, Sdk } from '../contract/seams.ts'
import type { Patch, PatchOp, Presence, Request, Snapshot, Transient, Viewport } from '../contract/v1.ts'

export class SwitchableModel implements DomovoyModel {
  readonly primary: DomovoyModel
  private inner: DomovoyModel
  private outerRev: number
  private sdk: Sdk | null = null
  private demoPresence?: (value: Presence) => void
  private readonly patchListeners = new Set<(patch: Patch) => void>()
  private readonly transientListeners = new Set<(transient: Transient) => void>()
  private offs: Array<() => void> = []

  constructor(primary: DomovoyModel) {
    this.primary = primary
    this.inner = primary
    this.outerRev = primary.rev
    this.bind()
  }

  get ready(): Promise<void> {
    return this.inner.ready
  }

  get rev(): number {
    return this.outerRev
  }

  /** True while a demo model is shown. */
  get demoActive(): boolean {
    return this.inner !== this.primary
  }

  /** The fake SDK of the running demo (route intents there), or null. */
  get demoSdk(): Sdk | null {
    return this.sdk
  }

  /** Shows `model` (a demo) or, with null, the primary model again. Emits one transition patch. */
  switchTo(model: DomovoyModel | null, sdk: Sdk | null = null, demoPresence?: (value: Presence) => void): Patch | null {
    const next = model ?? this.primary
    if (next === this.inner) return null
    const before = this.snapshot()
    this.unbind()
    this.inner = next
    this.demoPresence = demoPresence
    this.sdk = model === null ? null : sdk
    this.bind()
    const after = this.inner.snapshot()
    const patch = transition(before, after, this.outerRev + 1)
    this.outerRev = patch.rev
    this.emitPatch(patch)
    return patch
  }

  snapshot(): Snapshot {
    return { ...this.inner.snapshot(), rev: this.outerRev }
  }

  onPatch(listener: (patch: Patch) => void): () => void {
    this.patchListeners.add(listener)
    return () => this.patchListeners.delete(listener)
  }

  onTransient(listener: (transient: Transient) => void): () => void {
    this.transientListeners.add(listener)
    return () => this.transientListeners.delete(listener)
  }

  setViewport(viewport: Viewport): void {
    this.inner.setViewport(viewport)
  }

  setPresence(presence: Presence): void {
    this.primary.setPresence(presence)
    if (this.demoPresence) this.demoPresence(presence)
    else if (this.inner !== this.primary) this.inner.setPresence(presence)
  }

  configure(config: ModelConfig): void {
    this.primary.configure(config)
    if (this.inner !== this.primary) this.inner.configure(config)
  }

  setSession(session: SessionInputs): void {
    this.primary.setSession(session)
    if (this.inner !== this.primary) this.inner.setSession(session)
  }

  request(requestId: string): Request | undefined {
    return this.inner.request(requestId)
  }

  touched(threadId: string): void {
    this.inner.touched(threadId)
  }

  connectEvents(events: PluginEvents): void {
    this.primary.connectEvents(events)
  }

  run(signal: AbortSignal): Promise<void> {
    return this.primary.run(signal)
  }

  counters(): ModelCounters {
    return { ...this.inner.counters(), rev: this.outerRev }
  }

  dispose(): void {
    this.unbind()
    if (this.inner !== this.primary) this.inner.dispose()
    this.primary.dispose()
  }

  private bind(): void {
    this.offs.push(
      this.inner.onPatch((patch) => {
        this.outerRev += 1
        this.emitPatch({ ...patch, rev: this.outerRev })
      }),
      this.inner.onTransient((transient) => {
        for (const listener of [...this.transientListeners]) listener(transient)
      }),
    )
  }

  private unbind(): void {
    for (const off of this.offs.splice(0)) off()
  }

  private emitPatch(patch: Patch): void {
    for (const listener of [...this.patchListeners]) listener(patch)
  }
}

/** One patch that turns `before` into `after` (≤ 60 + 10 families each way + 7 ops < the 200-op cap). */
export function transition(before: Snapshot, after: Snapshot, rev: number): Patch {
  const keep = new Set(after.families.map((f) => f.id))
  const ops: PatchOp[] = []
  for (const family of before.families) if (!keep.has(family.id)) ops.push({ op: 'familyRemove', id: family.id })
  for (const family of after.families) ops.push({ op: 'family', family })
  ops.push(
    { op: 'order', ids: after.families.map((f) => f.id) },
    { op: 'requests', requests: after.requests },
    { op: 'ears', ears: after.ears },
    { op: 'counts', counts: after.counts },
    { op: 'usage', usage: after.usage },
    { op: 'hygiene', hygiene: after.hygiene },
    { op: 'state', state: after.state },
  )
  return { type: 'patch', rev, ops }
}
