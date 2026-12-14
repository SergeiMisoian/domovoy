import AppKit
import SwiftUI

// Text input of the deck (WP-6): the reply field (↩ send or queue, ⌘↩ steer now, ⇧↩ new line, Esc cancel — §5.3,
// §5.4), the «Свой ответ…» field, the reason / revise fields and the toolbar search. The editor is a real NSTextView,
// so the Russian IME, paste and undo work, and keys are handled before the deck's key map sees them (letters never
// reach the deck while a field edits). Offscreen (ImageRenderer cannot draw AppKit views) only the chrome and the
// placeholder are drawn. [A: S0.2 — key focus in the non-activating stage panel; fallback: «Открыть в bb».]

/// The editor: ↩ submits (⌘↩ = steer), ⇧↩ inserts a line break (multi-line), Esc cancels, ↑ / ↓ go to `onArrow`.
final class DeckNSTextView: NSTextView {
    var onSubmit: ((_ steer: Bool) -> Void)?
    var onCancel: (() -> Void)?
    var onArrow: ((_ step: Int) -> Void)?
    var multiline = true
    // Request focus once per opening so updates preserve a selection in the transcript.
    var wantsFocus = false {
        didSet { if wantsFocus && !oldValue { scheduleFocus() } }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if wantsFocus { scheduleFocus() }
    }

    private func scheduleFocus() {
        guard let window, window.firstResponder !== self else { return }
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.window === window, self.wantsFocus else { return }
            window.makeFirstResponder(self)
        }
    }

    override func keyDown(with event: NSEvent) {
        if hasMarkedText() {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 36, 76: // return, keypad enter
            let flags = KeyRouter.Modifiers(event.modifierFlags)
            switch flags {
            case .shift:
                if multiline { insertNewlineIgnoringFieldEditor(nil) }
            case [], .command:
                if !event.isARepeat { onSubmit?(flags == .command) }
            default:
                super.keyDown(with: event)
            }
            return
        case 53: // esc
            onCancel?()
            return
        case 125:
            if let onArrow { onArrow(1); return }
        case 126:
            if let onArrow { onArrow(-1); return }
        default:
            break
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

struct DeckTextInput: NSViewRepresentable {
    @Binding var text: String
    var multiline = true
    var focused = true
    var fontSize: CGFloat = 12.5
    var onSubmit: (_ steer: Bool) -> Void
    var onCancel: () -> Void
    var onArrow: ((_ step: Int) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        let view = DeckNSTextView()
        view.drawsBackground = false
        view.isRichText = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.font = .systemFont(ofSize: fontSize)
        view.textColor = Tokens.Palette.textPrimary.nsColor
        view.insertionPointColor = .white
        view.textContainerInset = NSSize(width: 0, height: 2)
        view.textContainer?.lineFragmentPadding = 0
        view.isVerticallyResizable = true
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        if multiline {
            view.isHorizontallyResizable = false
            view.autoresizingMask = [.width]
            view.textContainer?.widthTracksTextView = true
        } else {
            view.isHorizontallyResizable = true
            view.textContainer?.widthTracksTextView = false
            view.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        }
        view.delegate = context.coordinator
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? DeckNSTextView else { return }
        context.coordinator.text = $text
        if view.string != text { view.string = text }
        view.multiline = multiline
        view.onSubmit = onSubmit
        view.onCancel = onCancel
        view.onArrow = onArrow
        view.wantsFocus = focused
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            text.wrappedValue = view.string
        }
    }
}

/// A 34 pt field with a rim (§6.7): glyph, placeholder, the editor; a hint line under it when given.
struct ReplyField: View {
    let placeholder: String
    var symbol = Tokens.Symbol.reply
    var hint: String?
    var note: String?
    var keycap: String?
    @Binding var text: String
    var focused = true
    var onSubmit: (_ steer: Bool) -> Void
    var onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(DeckColor.tertiary)
                ZStack(alignment: .leading) {
                    if text.isEmpty {
                        Text(verbatim: placeholder)
                            .font(.system(size: 12.5))
                            .foregroundStyle(DeckColor.tertiary)
                            .lineLimit(1)
                            .allowsHitTesting(false)
                    }
                    if !DeckEnv.isOffscreen {
                        DeckTextInput(text: $text, multiline: true, focused: focused, onSubmit: onSubmit, onCancel: onCancel)
                    } else if !text.isEmpty {
                        Text(verbatim: text).font(.system(size: 12.5)).foregroundStyle(DeckColor.primary).lineLimit(1)
                    }
                }
                .frame(height: 18)
                if let keycap { Keycap(label: keycap) }
            }
            .padding(.horizontal, 10)
            .frame(height: Tokens.Size.fieldHeight)
            .background(
                RoundedRectangle(cornerRadius: Tokens.Radius.button, style: .continuous)
                    .fill(Tokens.RGBA.white(0.035).color)
                    .overlay(RoundedRectangle(cornerRadius: Tokens.Radius.button, style: .continuous)
                        .strokeBorder(Tokens.RGBA.white(focused ? 0.16 : 0.10).color, lineWidth: 1))
            )
            if let hint {
                Text(verbatim: hint)
                    .font(.system(size: 10.5))
                    .foregroundStyle(DeckColor.tertiary)
                    .lineLimit(1)
                    .padding(.leading, 2)
            }
            if let note {
                Text(verbatim: note)
                    .font(.system(size: 11))
                    .foregroundStyle(DeckColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 2)
            }
        }
    }
}

/// The inline reply under a panel row: `r` on a row (§5.3).
struct InlineReply: View {
    let threadId: String
    let steer: Bool
    let model: DeckModel
    let text: DeckText

    var body: some View {
        ReplyField(placeholder: text.t(steer ? "reply.placeholderSteer" : "reply.placeholder"),
                   hint: text.t(steer ? "reply.hintActive" : "reply.hintIdle"),
                   text: Binding(get: { model.replyText }, set: { model.replyText = $0 }),
                   onSubmit: { steerNow in
                       model.reply(threadId: threadId, text: model.replyText, steer: steer && steerNow)
                   },
                   onCancel: {
                       model.replyThread = nil
                   })
            .padding(.leading, DeckMetrics.rowInner + DeckMetrics.glyphColumn + DeckMetrics.glyphGap)
            .padding(.trailing, DeckMetrics.rowInner)
            .frame(height: DeckMetrics.inlineReply, alignment: .top)
    }
}
