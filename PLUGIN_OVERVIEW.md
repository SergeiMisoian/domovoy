«Домовой» (Domovoy) lives in your MacBook's notch: invisible while all is well, it knocks quietly when your agents
need you — and you answer with one key, without switching to bb.

## What you get

- Two static ears beside the camera: the left says what needs **you** (a request, a failure, an unread result),
  the right how much is **working**. Only three colours carry meaning: amber, coral, mint.
- One nod and one quiet knock for a new request; the request stays in the ear until it is answered.
- Answer questions, approve or deny requests (dangerous ones need a hold), review plans, reply, stop, retry, mark
  read or archive (⌘Z undoes for 8 s) or open a thread in bb — from the notch, by key (works in the Russian layout)
  or click.
- Families instead of noise: a fan-out of 24 children is one row with a ladder; children never chime.
- Тишина, presenting mode and a single «Пока вас не было» summary after you come back.
- Subscription limits from provider-usage-local, when that plugin is installed.
- Russian by default, English available; settings on bb's settings page.
- Drag the hero to an app to draft a reply, suggest a field value, explain or translate selected text.
  Review and edit the result before copying it or inserting it into a supported empty TextEdit document.

## How it works

The plugin reads your threads through bb's own events and serves them to a small native app over an authenticated
localhost connection (contract `domovoy.v1`). The app is built from source on your Mac the first time it starts
(Xcode Command Line Tools are required) and stops when you disable the plugin.

The optional hand gesture uses macOS Accessibility for text or Screen Recording for an explicitly selected
area. You can also paste text manually. Image recognition runs locally. **Ask Claude** (⌘ Return) sends the
two editable text fields to Claude through your signed-in Claude Code subscription. The helper sends no
image and never submits a message or form. See [the hand guide](docs/HAND.md) for privacy and limitations.

## For agents

`bb domovoy status`, `snapshot`, `doctor` and `logs` show what the notch sees and why; `quiet` and `present` set the
quiet and presenting states; `restart` and `rebuild` bounce the native app; `demo` plays a scripted scenario for
visual checks without touching real threads.
