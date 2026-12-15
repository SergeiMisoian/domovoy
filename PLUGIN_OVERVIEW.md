# Domovoy for BB

Keep track of BB agents from the MacBook notch or a small capsule on an external display.

[First installation and display check](docs/INSTALL.md) · [24-second demo](docs/media/domovoy.mp4?raw=true)

## Everyday controls

- Hover for recent threads. Click a row to read final answers, send a follow-up or open the full thread in BB.
- Press **Control + Option + K** for the oldest pending request. Answer a question, review a plan or inspect a permission request. Sensitive approvals require a hold.
- Drag the character to capture an element. Hold **Shift** to draw an area. Review the image and prompt, choose a project or thread, and start a task.
- Watch one strip segment per parent thread. A question from a child agent appears under its parent. You can stop, retry, mark read or archive from the panel.
- Use Quiet to silence cues and Presenting to hide thread text. The optional `provider-usage-local` plugin supplies usage meters.
- Choose English or Russian in the plugin settings. Russian is the initial language.

## How it works

BB events keep the native Swift helper up to date over an authenticated local connection. The first launch builds the helper on your Mac with Xcode Command Line Tools. Disabling the plugin stops it.

AppKit can measure the display without capturing the screen. The optional [area tool](docs/HAND.md) uses Accessibility for element boundaries and Screen Recording for screenshots. Starting an area task sends the selected context to BB and your chosen model provider.

## Diagnostics

Start with `bb domovoy status` and `bb domovoy doctor`. The CLI also provides logs, an on-demand snapshot, quiet and presentation controls, restart, rebuild and scripted demo scenarios. Treat snapshots and logs as private.
