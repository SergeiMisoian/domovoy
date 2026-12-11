// Entry point of the plugin-side model (WP-1). server.ts imports `createModel` from here; the implementation lives in
// model.ts (the `DomovoyModel` seam of src/contract/seams.ts) and its pure rules in the sibling modules:
//   classify · families · rank · ears · now · result · requests · danger · settle · stall · transients · view
//   store · sweep · subscribe — and src/detail/{viewport,budget}.ts for the viewport-driven read budget.
// (This file was WP-0's temporary v0 → v1 adapter; the foundation model behind it is gone.)
export { Model, createModel, PATCH_FLUSH_MS } from './model.ts'
export { projectMark } from './text.ts'
export { ladderOf as ladder } from './families.ts'
