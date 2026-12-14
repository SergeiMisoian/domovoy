import AppKit
import SwiftUI

private typealias Style = Tokens.Hand

/// A non-activating panel still needs edit shortcuts when the accessory application has no main menu.
final class HandPanel: NSPanel {
    var onCancel: () -> Void = {}
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        StagePanel.applyFlags(self)
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
        becomesKeyOnlyIfNeeded = false
        isMovable = false
        hasShadow = true
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == KeyRouter.Code.escape {
            if let editor = firstResponder as? NSTextView, editor.hasMarkedText() {
                super.sendEvent(event)
            } else { onCancel() }
            return
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags == .command, let editor = firstResponder as? NSTextView {
            switch event.keyCode {
            case 0: editor.selectAll(nil)
            case 6: editor.undoManager?.undo()
            case 7: editor.cut(nil)
            case 8: editor.copy(nil)
            case 9: editor.pasteAsPlainText(nil)
            default: return super.performKeyEquivalent(with: event)
            }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

struct HandCard: View {
    @Bindable var model: HandSession
    @Environment(\.colorSchemeContrast) private var contrast
    private var rim: Color { Style.rim(increased: contrast == .increased) }
    private let ice = Style.ice.color
    private let mint = Style.mint.color
    private enum Field { case context, instruction, answer }
    @FocusState private var focus: Field?

    var body: some View {
        VStack(alignment: .leading, spacing: Style.gap) {
            HStack(spacing: Style.header) {
                Image(systemName: model.blocked ? "lock.fill" : "cursorarrow.rays").foregroundStyle(mint)
                Text(model.window.app).fontWeight(.semibold).lineLimit(1)
                if model.editable {
                    Text(model.t("empty")).font(.caption).foregroundStyle(mint)
                }
                Spacer()
                Button(action: model.close) { Image(systemName: "xmark.circle.fill").font(Style.prominent) }
                    .buttonStyle(.plain).foregroundStyle(Style.caption.color).accessibilityLabel(model.t("close"))
            }
            if model.blocked {
                Spacer()
                Label(model.t("protected"), systemImage: "lock.shield").foregroundStyle(.orange)
                Text(model.t("noRead")).foregroundStyle(Style.caption.color)
                Spacer()
            } else if model.busy {
                Spacer()
                HStack(spacing: Style.gap) {
                    ProgressView().controlSize(.small)
                    Text(model.phase == .drafting ? model.t("drafting") :
                            model.phase == .reading ? model.t("reading") :
                            model.t("checking"))
                }
                Spacer()
                if model.phase != .inserting {
                    Button(model.t("stop"), action: model.stop)
                }
            } else if model.phase == .result {
                result
            } else {
                compose
            }
        }
        .padding(Style.edge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(.white).font(Style.body)
        .background(Style.background.color)
        .clipShape(RoundedRectangle(cornerRadius: Style.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Style.radius, style: .continuous).strokeBorder(rim))
        .environment(\.colorScheme, .dark)
        .onAppear { focus = .instruction }
        .onChange(of: model.phase) { _, phase in focus = phase == .result ? .answer : .instruction }
    }

    private func editor(_ value: Binding<String>, _ placeholder: String, field: Field) -> some View {
        TextEditor(text: value)
            .font(Style.body).scrollContentBackground(.hidden)
            .focused($focus, equals: field).accessibilityLabel(placeholder)
            .overlay(alignment: .topLeading) {
                if value.wrappedValue.isEmpty {
                    Text(placeholder).foregroundStyle(Style.caption.color).padding(.horizontal, Style.fieldX).allowsHitTesting(false)
                }
            }
            .padding(.vertical, Style.fieldY).padding(.horizontal, Style.fieldX)
            .background(Style.input.color, in: RoundedRectangle(cornerRadius: Style.fieldRadius))
            .overlay(RoundedRectangle(cornerRadius: Style.fieldRadius).strokeBorder(focus == field ? ice : rim))
    }

    private var compose: some View {
        Group {
            HStack {
                Text(model.t("fragment")).foregroundStyle(Style.caption.color)
                Spacer()
                if !model.trusted {
                    Button(model.t("access"), action: model.requestAccess)
                        .help(model.t("accessHelp"))
                }
                Button {
                    if let area = model.region { model.read(area) } else { model.selectArea() }
                } label: {
                    Label(model.region == nil ? model.t("area") : model.t("readArea"),
                          systemImage: "viewfinder")
                }.help(model.t("areaHelp"))
            }
            .font(Style.label).buttonStyle(.plain).foregroundStyle(ice)
            editor($model.context, model.t("placeholder"), field: .context)
                .frame(height: Style.fragmentHeight)
            Text(model.t("task")).font(Style.title)
            editor($model.instruction, model.t("example"), field: .instruction)
                .frame(height: Style.taskHeight)
            HStack(spacing: Style.compact) {
                suggestion("reply")
                suggestion("fill")
                suggestion("explain")
                suggestion("translate")
            }
            Spacer(minLength: 0)
            if let message = model.notice {
                Text(message).font(Style.small).foregroundStyle(.yellow).lineLimit(2)
            }
            HStack(spacing: Style.compact) {
                let long = model.tooLong
                Text(long ? model.t("shorten") :
                        model.t("disclosure"))
                    .font(Style.small).foregroundStyle(long ? Color.orange : Style.caption.color).lineLimit(2)
                Spacer(minLength: 0)
                Button(model.t("ask"), action: model.generate)
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(HandPrimary(color: ice)).disabled(!model.canGenerate)
            }
        }
    }

    private func suggestion(_ key: String) -> some View {
        Button {
            model.instruction = model.t(key + "Task")
            focus = .instruction
        } label: {
            Text(model.t(key)).font(Style.chipText).lineLimit(1)
                .padding(.horizontal, Style.padding).padding(.vertical, Style.fieldX)
                .background(Style.chip.color, in: Capsule())
        }.buttonStyle(.plain)
    }

    private var result: some View {
        Group {
            Text(model.t("draft")).font(Style.prominent).foregroundStyle(mint)
            editor($model.answer, model.t("response"), field: .answer)
            Text(model.notice ?? model.t("review"))
                .font(Style.label).foregroundStyle(Style.caption.color).lineLimit(2)
            HStack {
                Button(model.t("back"), action: model.back).buttonStyle(.plain)
                Spacer()
                Button(model.t("copy"), action: model.copy)
                    .buttonStyle(HandPrimary(color: model.editable ? Style.caption.color : mint))
                    .disabled(model.answer.isEmpty)
                if model.editable {
                    Button(model.t("insert"), action: model.insert)
                        .buttonStyle(HandPrimary(color: mint)).disabled(model.answer.isEmpty)
                }
            }
        }
    }
}

private struct HandPrimary: ButtonStyle {
    let color: Color
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Style.action).lineLimit(1)
            .foregroundStyle(.black).padding(.vertical, Style.padding).padding(.horizontal, Style.buttonX)
            .background(color, in: RoundedRectangle(cornerRadius: Style.buttonRadius))
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.42)
    }
}
