# Install Domovoy on a Mac

[Home](../README.md) · [Using Domovoy](HAND.md) · [Display geometry](GEOMETRY.md)

Run the commands **on the Mac that hosts BB and will display Domovoy**. This matters when using BB Connect from another device. A person or a BB agent can follow this guide. Installing the plugin by itself starts no agent.

## 1. Check the Mac and the existing installation

You need Apple silicon, macOS 14 or later, BB 0.52 or later with the `bb` CLI, Swift 5.10 or later from Xcode Command Line Tools, and Node.js with npm. The measurement script uses `--experimental-strip-types`. Node.js 22.15.1 is a tested version.

```sh
uname -s
sw_vers -productVersion
sysctl -n hw.model hw.optional.arm64
node --version
npm --version
bb --version
xcode-select -p
xcrun swiftc --version
bb plugin list --json
```

Expect Darwin and an ARM64 support flag of `1`. Stop if the host, architecture or tool versions are incompatible. For a missing compiler, the owner can run `xcode-select --install` and finish the macOS installer. Check the versions again afterward.

Look for the `domovoy` and `island` entries. If Domovoy is installed, check its `source`, `rootDir` and `enabled` values. Preserve the owner’s settings and source. For an active installation, run the measurement and verification in steps 2 and 4. If the installed copy predates the check script, use a newer checkout for both checks without switching BB to it.

Leave a disabled plugin disabled unless the owner asks to enable it. If the separate BB Island plugin is active, agree on which one to keep visible before proceeding. Both draw in the same space.

Use an existing checkout if available. Otherwise clone the repository into a permanent directory. Access to the repository is required. Use your Git credentials through your normal credential manager.

```sh
mkdir -p "$HOME/Projects"
git clone https://github.com/SergeiMisoian/domovoy.git "$HOME/Projects/domovoy"
cd "$HOME/Projects/domovoy"
```

## 2. Measure the display before installing

Keep the usual monitor arrangement, lid position and display scaling. From the repository root, run the read-only check. This works before you install dependencies.

```sh
npm run check:mac
```

It reports the model and chip, software versions, and one AppKit record for each display. It needs no screen capture, Accessibility permission, serial number or chat history.

| Field | How to interpret it |
| --- | --- |
| `screens`, `selected` | Zero-based display list and chosen index. The first display carries the system menu bar. |
| `w`, `h`, `scale` | Size in points and backing scale. Keep the coordinates in points. |
| `mode` | A built-in display with a camera cutout takes priority, even if another display is primary. With no usable cutout, expect a capsule on the primary display. |
| `measuredNotch` | The difference between `rightStart` and `leftEnd`, and the height from `safeTop`. Their horizontal midpoint gives the center. |
| `notch` | Expected dimensions after the helper applies safety bounds. If these differ from the measurements, report both and check the physical fit. |
| `visibleTop`, `lineHeight` | Top margin of the usable desktop and space for the strip. A notch has room for zero to one point. At zero the strip hides and the character stays usable. |

In capsule mode the two notch fields and the strip height are null. If no display appears, try again in a graphical login session on the target Mac. Check display availability, lid and menu bar settings if the result is unexpected. Leave system settings alone unless the owner requests a change.

Tell the owner which display and mode the measurement predicts. Keep the automatic layout. Copying dimensions from another Mac can leave a strip over the top of a window.

## 3. Install from the measured checkout

Run each command only if the previous one succeeded. Skip this step when verifying an existing installation.

```sh
npm ci --ignore-scripts --no-audit --no-fund
bb plugin build
bb plugin install "$PWD"
```

BB may prompt for installation. In a non-interactive terminal, if the owner already authorized this source, use `bb plugin install --yes "$PWD"`. Keep this directory in place. The plugin builds the native helper locally on first launch and supervises it. Manually launching a second copy can cause a lock conflict.

To switch the interface to English, select **English** in Domovoy’s BB settings or run the following optional command.

```sh
bb plugin config domovoy set language en
```

## 4. Verify the running helper

Check `bb plugin list --json` for the expected enabled source. Check `bb domovoy status --json` every few seconds until `helper.phase` is `running` and `bridge.sockets` is `1`. If an error appears or three minutes pass, inspect the first failure instead of repeating the installation.

```sh
bb domovoy doctor
npm run check:mac -- --verify
```

The second command measures the current screen again and compares it with the helper’s last connection report. Exit code zero confirms a connected helper, matching contract and build, correct display dimensions, scale, mode, camera reservation and menu bar height. An automatically hidden menu bar uses a fallback layout height. It grants no extra space for a strip.

| Symptom | What to check |
| --- | --- |
| Build or connection failure | Start with the first failing line in `doctor`. Check the toolchain, source and duplicate instances. Inspect `bb domovoy logs --build` if needed. |
| Mismatched geometry | The last handshake may predate a display change. Wait for a stable display arrangement and measure again. If the owner authorized a restart, run `bb domovoy restart`, wait for the new connection and rerun both checks. Report any remaining mismatch. |
| Hotkey unavailable | Another app may hold **Control + Option + K**. Choose a free shortcut in the plugin settings. |

Keep complete logs, status reports and local paths private. Share only the fields needed for diagnosis.

## 5. Confirm the physical fit

Have the owner hover over the character and click to open the panel. On a MacBook, check that both sides of the camera remain visible and the strip stays above app windows. On an external display, check that the capsule opens its panel. The [display guide](GEOMETRY.md) explains what software can measure.

Report the Mac model, chip, selected display in points, scale, mode, cutout dimensions where applicable, strip space and verification result. Record whether the owner confirmed the physical fit separately. AppKit describes the reserved area. A screenshot cannot show which pixels the camera actually obscures.

The [area tool](HAND.md#permissions-and-data) has its own permissions. You can finish installation without sending a task or an image to a model.
