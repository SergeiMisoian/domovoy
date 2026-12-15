# Turn part of your screen into a BB task

[Home](../README.md) · [Installation](INSTALL.md) · [Status signals](PIXEL.md)

A teammate asks if they can share a beta. Drag the character over the message, write “Draft a reply. The beta is live.” and start a BB task. The answer comes back as an editable draft. You can keep working while the agent prepares it.

![An example message selected with the drag gesture](media/capture.png)

## Select the right area

Start at the character to the left of the camera, or in the middle of the capsule. A drag starts after six points of movement, so a small shift during a click still opens the panel.

| Gesture | Result |
| --- | --- |
| Drag and release over an element | Capture the outlined element as an image. A dashed outline indicates the visible portion of a window when element bounds are unavailable. Check the outline before releasing. |
| Drag to one corner, hold Shift, drag to the opposite corner and release with Shift held | Capture the rectangle in one visible window on one display. Domovoy excludes its own panels and the pointer. |
| Drag again | Add another capture to the current task and keep the text you typed. You can switch apps and displays between captures. |
| Click **Add area** or press **⇧⌘A** | Add a rectangle from the open composer. |
| Press **Esc**, right-click or leave selection mode | Cancel the gesture. |

Automatic selection uses Accessibility for bounds and protected-field information. It does not read the element’s value or transcribe the screenshot. A quick move to a nearby element in the same window triggers a final check at release. If the element resized under the pointer, Domovoy keeps the displayed bounds. A window change or an obstruction can cancel capture.

With the default character, the glove follows your pointer and can settle on the upper-left corner of a nearby target. It stays with the pointer if that corner is far away, the grip would obscure a small target, Shift is held or Reduce Motion is on. The alternate character uses a tether with the same selection rules.

For keyboard selection, open the panel, leave the pointer over the target and press **⌥H** outside a text field. Move the frame with the arrow keys, hold **Shift** to resize and use **⌥** for finer steps. Return confirms the rectangle.

## Review the composer

![A captured Slack message, prompt and model controls in the area composer](media/compose.png)

The prompt field is ready for typing. You can also dictate into it with a separate tool such as BB Voice. Plain Return starts a new line.

- **Images.** Attach up to six PNGs totaling 17 MiB. Remove an image with the × in its thumbnail. Click a thumbnail to open the markup editor.
- **Privacy.** Circles, arrows and strikeouts draw attention. Use **Mask** to replace private pixels with an opaque fill. You can undo edits before saving. Only the edited PNG goes to BB after saving.
- **Text.** Select **Continue with text** when capture is unavailable, or remove all images and paste context manually. The first new capture replaces that text fragment and keeps your request.
- **Destination.** Click the project or thread name and type to filter. Click a result or press Return when only one remains. Escape closes the search.
- **Model.** New tasks prefer GPT-6.2-Sol. GPT-6.3-Astra and Claude Opus 5.5 also appear when available. Existing threads use models from their provider. Reasoning options depend on the model.
- **Speed.** Click **Standard** next to the chevrons. BB supplies the available tiers. Faster tiers can use more of your allowance. The control disappears when there is no speed choice. A choice applies to this request, including a queued one. Changing the model, project or thread resets speed.

## Choose where the work goes

Domovoy starts with Inbox when available. Otherwise it looks for the personal project or waits for you to choose. A unique project name in the prompt can suggest a destination. A unique thread title can suggest a continuation in the chosen project. A manual rectangle can also supply a routing hint through local Vision recognition. Recognized text is never attached separately. Click a suggestion to accept it.

New threads use the project’s default environment. Existing threads keep their context. A busy thread queues the request. The picker lists up to 2,000 visible, unarchived threads in the selected project.

Review the destination and the images, then click **Start** or press **⌘ Return**. Before this step, the composer requests the available projects, threads and models from BB. Starting a task transmits the prompt and reviewed context. If a transfer fails, some uploads may already be in BB. Check the thread before retrying when a receipt is missing.

## Answer a question or collect the draft

![A follow-up question with two answer buttons under the camera](media/ask.png)

Hide the card to continue working. Closing it leaves the task running. Click an option when the agent needs a decision. **Option-click** the character to reopen the latest task.

A matching result can appear near the original selection without taking keyboard focus if the original window is still active and accessible. When the match is uncertain, open the thread in BB. After a restart, lock, presentation or disconnection, look in BB for the result.

Edit the draft and copy it. Paste it yourself in Slack and web forms. Direct insertion is limited to a writable, empty TextEdit document selected without Shift. Domovoy rechecks the app, window, position, element reference and empty value. It never presses Return for you. The receiving application may process or save inserted text.

## Read a thread in place

Hover over the character and click a row. Active threads appear by start time, newest first. Questions and failures take priority. Intermediate tool updates and child activity leave the order stable.

The conversation shows your messages and the final answer from each completed turn. A short thinking status covers work in progress. Pending questions remain visible. Open the request card to make a decision. Scroll back, load earlier messages, jump to the bottom or refresh. Long entries and attachments can be opened in BB. Hovering alone does not fetch history, and opening the small card leaves read status unchanged.

| Key or gesture | In the conversation card |
| --- | --- |
| Return | Send, or queue a follow-up while the agent is busy |
| ⌘ Return | Steer the running agent immediately when the provider supports it |
| ⇧ Return | Insert a line break |
| ⌘Z | Cancel within the two-second send window |
| Esc | Close the card or return to the panel |
| ⌘-click a preview row, or click the arrow | Open the full thread in BB |

## Permissions and data

Screen Recording is required for screenshots. Accessibility helps locate elements and enables the limited insertion path. A local rebuild may cause macOS to ask again. Manual text entry needs neither permission.

Domovoy blocks captures that include a protected point it detected during the gesture. Detection checks a target, so review the entire rectangle for other sensitive content. Use **Mask** before starting a task. Presenting hides thread text and disables area submission.

BB and the chosen provider receive the material you submit. Their storage, billing and access rules apply. The request tells the agent to treat screen content as data, prepare drafts and avoid sending messages or submitting forms. The agent’s actual permissions still come from BB.

Conversation pages travel over the authenticated local bridge while the card is open. Domovoy keeps their content out of settings, logs and shared status updates.

For offline verification see [development](DEVELOPMENT.md). The native hand checks use sample data. The TypeScript tests exercise uploads, queueing, disconnection, presenting and receipt matching with a fake SDK.
