See and steer your agent threads from the MacBook notch, without switching to bb.

## What you get

- A live strip beside the camera: what needs you, what failed, what finished
  and what is still running, ranked in that order.
- Families instead of noise: child threads roll up under their parent, and a
  task counts as done only when everything below it has settled.
- Answer questions, approve or deny requests, review plans, reply, stop,
  retry, archive or open a thread in bb right from the notch.
- One chime per moment: a new request, a finished task, a failure.
- Russian and English, quiet hours, and settings in bb's settings page.

## How it works

The plugin reads your threads through bb's own events and serves them to a
small native app over an authenticated localhost connection. The app is built
from source on your Mac the first time it starts (Xcode Command Line Tools
are required) and stops when you disable the plugin. Nothing leaves the
machine.

## For agents

`bb notchwip status`, `snapshot` and `doctor` show what the notch sees and why;
`restart` and `rebuild` bounce the native app.
