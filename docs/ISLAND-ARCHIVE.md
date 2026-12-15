# The earlier BB Island plugin

[BB Island 0.1.0](https://github.com/nikushiks/bb-plugin-island/tree/07ebc7046b52d72a360659aa07378aa2f80bdf0c) is a separate project with the ID `island`. Domovoy uses `domovoy`. They have different sources, data directories and histories. See the [original comparison](research/island-study.md).

Run `bb plugin list --json` and inspect both entries before changing anything. A previous Island installation may still exist in BB’s Git plugin cache, with its settings under `~/.bb/plugins/island/`.

Only switch plugins at the owner’s request. If the target plugin is already installed, disable the active plugin, wait for its window to disappear, then enable the other one. Check its status. Keeping both active can put two panels in the same space.

| Target | Disable | Enable after shutdown | Verify |
| --- | --- | --- | --- |
| BB Island | `bb plugin disable domovoy` | `bb plugin enable island` | `bb island status --json` |
| Domovoy | `bb plugin disable island` | `bb plugin enable domovoy` | `bb domovoy status --json` |
