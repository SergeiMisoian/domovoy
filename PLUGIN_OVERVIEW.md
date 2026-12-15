«Домовой» (Domovoy) brings bb threads and questions to the sides of the MacBook camera or a small capsule on a display without a notch.

[Первая установка с агентом и проверка экрана](docs/INSTALL.md)

## What you get

- The character and status icons show activity, questions, results and failures. The strip below the camera
  lets you pick a thread. Hover over the character for a quick overview.
- Answer questions, approve or deny requests (dangerous ones need a hold), review plans, reply, stop, retry, mark
  read or archive (⌘Z undoes for 8 s) or open a thread in bb — from the notch, by key (works in the Russian layout)
  or click.
- Families instead of noise: a fan-out of 24 children is one row with a ladder; children never chime.
- Тишина, presenting mode and a single «Пока вас не было» summary after you come back.
- Subscription limits from provider-usage-local, when that plugin is installed.
- Russian by default, English available; settings on bb's settings page.
- Drag the character to an app to capture an element. Hold Shift to select a rectangle. Review the
  screenshot and prompt, choose a thread or project and model, then start the task in bb.

## How it works

The plugin reads your threads through bb's own events and serves them to a small native app over an authenticated
localhost connection (contract `domovoy.v1`). The app is built from source on your Mac the first time it starts
(Xcode Command Line Tools are required) and stops when you disable the plugin.

Checking the display uses AppKit without screen capture. The optional hand gesture can use macOS Accessibility
to locate elements and Screen Recording to capture the selection. Starting a task sends the prompt and selected
images to bb and the chosen model provider. See [the hand guide](docs/HAND.md) for privacy and limitations.

## For agents

`bb domovoy status`, `snapshot`, `doctor` and `logs` show what the notch sees and why; `quiet` and `present` set the
quiet and presenting states; `restart` and `rebuild` bounce the native app; `demo` plays a scripted scenario for
visual checks without touching real threads.
