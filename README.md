# Domovoy

**Your BB agents, one glance away.** Domovoy puts live thread status on either side of your MacBook camera. Answer an agent’s question, check a result or drag a piece of your screen into a new task without leaving the app you’re in.

[![Watch the 24-second Domovoy demo. A BB agent asks whether to include a preview link in a draft.](docs/media/cover.png)](docs/media/domovoy.mp4?raw=true)

[Watch in widescreen](docs/media/domovoy.mp4?raw=true) · [Get the phone version](docs/media/domovoy-vertical.mp4?raw=true) · [Install on your Mac](docs/INSTALL.md) · [MIT license](LICENSE)

## Try it with your own Mac

You’ll need an Apple silicon Mac running macOS 14 or later, BB 0.52+, Xcode Command Line Tools and Node.js with npm. A display without a notch gets a small floating capsule.

**Ask your BB agent to install it.** Paste the following into a thread that can access the repository and run commands on the Mac.

> Install Domovoy from https://github.com/SergeiMisoian/domovoy on this Mac. Read docs/INSTALL.md first. Check the toolchain and measure the displays with AppKit. Preserve my existing plugin settings. Start Domovoy and verify the live geometry against this Mac. Tell me which display it picked and what I should check around the camera.

Prefer the terminal? Follow the [manual installation and verification guide](docs/INSTALL.md). To use the English interface, choose **English** in the plugin settings or run `bb plugin config domovoy set language en`.

## Take a message from screen to draft

**1. Point to the message.** Drag the character from the camera to a message, error or document. Hold **Shift** to draw your own rectangle.

![A pixel glove highlights a message from Maya asking if she can share the beta.](docs/media/capture.png)

**2. Tell the agent what to do.** Review the screenshot, mask anything private and type a request. Choose a project or existing thread. Pick the model and, where available, reasoning effort and speed. Press **⌘ Return**.

![The composer shows the selected message, a request to draft a reply and the model settings.](docs/media/compose.png)

**3. Answer the follow-up.** If the agent needs a decision, choose an option right under the camera. The finished draft comes back for you to edit and copy. You decide when to send it.

![Domovoy offers two answers to the question about including the preview link.](docs/media/ask.png)

[Explore screen capture, markup and replies →](docs/HAND.md)

## See what needs you

Hover over the character for a quick look. Click a row to read the conversation. Press **Control + Option + K** to open the oldest pending request, or the panel when nothing is waiting.

![The panel separates requests, active tasks and finished work.](docs/media/threads.png)

| Signal | Meaning |
| --- | --- |
| Yellow question mark | An agent needs your input |
| Red warning | A task failed |
| Green check | A result is waiting to be read |
| Silver dots | Work is in progress |

Each strip segment represents one parent thread and its agents. Right-click the character to change its appearance, silence cues or hide thread text while presenting.

[Characters and controls](docs/PIXEL.md) · [How the notch fits](docs/GEOMETRY.md) · [Experimental iPhone companion](mobile/README.md)

## What leaves your Mac

Checking the display uses AppKit and takes no screenshots. Screen capture is optional. When you start an area task, BB and the selected model provider receive your request and the context shown in the composer. Provider limits and data policies apply. [Read the permission details](docs/HAND.md#permissions-and-data).

The film and screenshots use native Domovoy views with fictional data on a staged desktop. The sequence is edited for time. The proposed voice assistant is [on the roadmap](docs/ROADMAP.md).

## Build and test

Domovoy pairs a TypeScript plugin with a SwiftUI and AppKit helper. The plugin compiles the helper locally on first launch.

[Development guide](docs/DEVELOPMENT.md) · [Verification](docs/ACCEPTANCE.md) · [Documentation index](docs/README.md)

## License

[MIT](LICENSE) © 2026 Sergei Misoian. Third-party characters, names and trademarks belong to their respective owners.
