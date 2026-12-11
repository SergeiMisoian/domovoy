# native/Legacy — foundation (v0) Swift, NOT compiled

These files are the notchwip foundation's helper code that spoke the v0 thread-level contract. The build compiles
only `native/Sources/**`, so nothing here is built or hashed. They are kept as reference for porting; git history
has them too (commit 9fed721).

| Folder | Reference for | Notes |
|---|---|---|
| `Views/ViewsPlaceholder.swift`, `Views/NotchRootView.swift` | WP-5 (compact views), WP-6 (panel, cards) | v0 ears, peek, alert strip, list, interaction cards (question / command / diff / grant), pill buttons, text field |
| `Shell/NotchPanel.swift`, `Shell/Layout.swift`, `Shell/AlertQueue.swift`, `Shell/NotchShape.swift` | WP-3 | v0 window controller (hover, outside click, key handling), presentation resolver, alert queue with timers |
| `Model/Models.swift`, `Model/AppStore.swift`, `Model/Actions.swift` | WP-4 | v0 store reducers, selectors (family grouping), actions → commands |
| `Audio/SoundEngine.swift` | WP-4 | AVAudioEngine start-on-demand, idle stop, PCM synth (ChimeSynth), sound gates |
| `Strings/Strings.swift` | WP-4 | v0 Russian plurals and verbs |
| `App/Render.swift`, `SelfTest/SelfTest.swift` | WP-3, WP-7 | v0 offscreen renderer and 313-check selftest |
| `Fixtures/*.json` | — | v0 snapshots; the v1 fixtures are `src/contract/fixtures/*.json` |

Rule: each owner deletes its part once ported (or when it is sure it does not need it). Never move a file from here
back into `native/Sources` unchanged — it does not compile against `domovoy.v1`.
