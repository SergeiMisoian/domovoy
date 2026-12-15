# Original engineering handoff

[Current installation](INSTALL.md) · [Build and test](DEVELOPMENT.md) · [Verification](ACCEPTANCE.md)

**Historical record.** This was the plan for completing the first Mac version. Its branches and installation sequence describe that development session. Use the current guides for a new installation.

Domovoy was designed as an independent BB companion with a TypeScript server and a native AppKit and SwiftUI helper. The project took its own approach to the camera cutout and retained a reversible migration path from the previous plugin.

## Starting point

The original `wp0-lead` branch had the contract, fixtures, design tokens, interface boundaries, plugin model and server (WP-0 through WP-2). The [specification](SPEC.md), [static mockup](final-mockup.html), [decisions](DECISIONS.md), [base report](WP0-REPORT.md), [SDK research](research/sdk.md) and [pause record](HANDOFF.md) supplied the design and engineering context.

## Work order

The [work packages](WORK-PACKAGES.md) divided file ownership. The intended order was WP-4 for native client and models, WP-3 for the window shell, WP-5 for compact views, WP-6 for the deck and cards, then WP-7 for integration tests and QA. The unfinished `wip-wp4` and `wip-parallel-2` branches contained candidate changes to review individually.

The completion checks for each package were TypeScript validation, npm tests, BB plugin build, native build, native self-tests and, for UI changes, visual inspection of rendered PNGs. Each package had its own commit and a short report covering results and open items. Initial development used offline modes only.

## First integration

The original plan called for a notice before switching companions, a reversible disable of the other plugin and a local install. Live validation covered SDK event delivery, Russian keyboard input in a nonactivating panel, foreground activation, token handling and reconnection after reload, and comment routing after denial. The [acceptance log](ACCEPTANCE.md) covers the seven experiments and P0-01 through P0-32.

The final report was to distinguish verified behavior from open checks and describe rollback. The [original handoff](https://github.com/SergeiMisoian/domovoy/blob/cc403cad9e8f5eba7e289ddeb59e39dcfaae0e74/docs/CODEX-HANDOFF.md) preserves the initial branch and machine-specific instructions.
