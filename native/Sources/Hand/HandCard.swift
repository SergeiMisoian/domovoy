import AppKit
import SwiftUI

private typealias Style = Tokens.Hand

/// A non-activating panel still needs edit shortcuts when the accessory application has no main menu.
final class HandPanel: NSPanel {
    var onCancel: () -> Void = {}
    var onRun: (() -> Void)?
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
        if flags == .command, event.keyCode == KeyRouter.Code.ret, let onRun,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            if !event.isARepeat { onRun() }
            return true
        }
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
                if model.editable { Text(model.t("empty")).font(Style.label).foregroundStyle(mint) }
                Spacer()
                if model.phase == .ready && !model.blocked && model.editing == nil {
                    Button {
                        if let area = model.region { model.read(area) } else { model.selectArea() }
                    } label: {
                        Label(model.t(model.region == nil ? "area" : "readArea"), systemImage: "viewfinder")
                    }.font(Style.action).buttonStyle(.plain).foregroundStyle(ice)
                        .disabled(!model.canAdd).help(model.t("areaHelp"))
                }
                Button(action: model.close) { Image(systemName: "xmark.circle.fill").font(Style.prominent) }
                    .buttonStyle(.plain).foregroundStyle(Style.caption.color).accessibilityLabel(model.t("close"))
                    .disabled(model.phase == .sending)
            }
            if let frame = model.frames.first(where: { $0.id == model.editing }) {
                HandEditor(frame: frame, model: model)
            } else if model.blocked {
                Spacer()
                Label(model.t("protected"), systemImage: "lock.shield").foregroundStyle(Tokens.Palette.amber.color)
                Text(model.t("noRead")).foregroundStyle(Style.caption.color)
                Spacer()
            } else if model.busy {
                Spacer()
                HStack(spacing: Style.gap) {
                    Image(systemName: Tokens.State.workingFallbackSymbol)
                    Text(model.t(model.phase == .sending ? "sending" : model.phase == .reading ? "reading" : "checking"))
                }
                Spacer()
            } else if model.phase == .ready {
                compose
            } else {
                result
            }
        }
        .padding(Style.edge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(Style.silver.color).font(Style.body)
        .background(Style.background.color)
        .clipShape(RoundedRectangle(cornerRadius: Style.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Style.radius, style: .continuous).strokeBorder(rim))
        .environment(\.colorScheme, .dark)
        .onAppear { if model.phase == .ready { focus = .instruction } }
        .onChange(of: model.phase) { _, phase in focus = phase == .ready ? .instruction : nil }
    }

    private func editor(_ value: Binding<String>, _ placeholder: String, field: Field) -> some View {
        TextEditor(text: value)
            .font(Style.body).scrollContentBackground(.hidden)
            .focused($focus, equals: field).accessibilityLabel(placeholder)
            .overlay(alignment: .topLeading) {
                if value.wrappedValue.isEmpty {
                    Text(placeholder).foregroundStyle(Style.caption.color)
                        .padding(.horizontal, Style.fieldX).allowsHitTesting(false)
                }
            }
            .padding(.vertical, Style.fieldY).padding(.horizontal, Style.fieldX)
            .background(Style.input.color, in: RoundedRectangle(cornerRadius: Style.fieldRadius))
            .overlay(RoundedRectangle(cornerRadius: Style.fieldRadius).strokeBorder(focus == field ? ice : rim))
    }

    @ViewBuilder private var compose: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Style.gap) {
                if model.region != nil {
                    Text(model.t("permission")).foregroundStyle(Style.caption.color)
                    Button(model.t("manual")) { model.region = nil; model.notice = nil }
                } else if model.frames.isEmpty {
                    HStack {
                        Text(model.t("fragment"))
                        Spacer()
                        if !model.trusted {
                            Button(model.t("access"), action: model.requestAccess).help(model.t("accessHelp"))
                                .buttonStyle(.plain).foregroundStyle(ice)
                        }
                    }.font(Style.label)
                    editor($model.context, model.t("placeholder"), field: .context).frame(height: Style.fragmentHeight)
                } else {
                    thumbnails
                }
                Text(model.t("task")).font(Style.title)
                editor($model.instruction, model.t("example"), field: .instruction).frame(height: Style.taskHeight)
                HStack(spacing: Style.compact) {
                    suggestion("reply")
                    suggestion("fill")
                    suggestion("explain")
                    suggestion("translate")
                }
                HandOptions(model: model)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        if let message = model.notice {
            Text(message).font(Style.label).foregroundStyle(Tokens.Palette.amber.color).lineLimit(2)
        }
        HStack(spacing: Style.gap) {
            Text(model.t(model.tooLong ? "shorten" : model.frames.isEmpty ? "textDisclosure" : "disclosure"))
                .font(Style.small).foregroundStyle(model.tooLong ? Tokens.Palette.amber.color : Style.caption.color)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(model.t("ask"), action: model.start)
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(HandPrimary(color: mint)).disabled(!model.canStart)
        }
    }

    private var thumbnails: some View {
        VStack(alignment: .leading, spacing: Style.compact) {
            HStack {
                Text(model.t("screens") + " · \(model.frames.count)/\(HandRequest.maxImages)")
                Spacer()
                Text(model.t("editHint")).foregroundStyle(ice)
            }.font(Style.label)
            ScrollView(.horizontal) {
                HStack(spacing: Style.padding) {
                    ForEach(model.frames) { frame in
                        VStack(spacing: Style.fieldX) {
                            Button { model.editing = frame.id } label: {
                                Image(decorative: frame.image, scale: 1)
                                    .resizable().scaledToFit()
                                    .frame(width: Style.thumbnailWidth, height: Style.fragmentHeight)
                                    .background(Style.input.color, in: RoundedRectangle(cornerRadius: Style.buttonRadius))
                            }.accessibilityLabel(model.t("editHint") + " " + frame.app)
                            HStack {
                                Text(frame.app).font(Style.label).lineLimit(1)
                                Spacer()
                                Button { model.remove(frame.id) } label: {
                                    Image(systemName: "minus.circle").foregroundStyle(Style.caption.color)
                                }.accessibilityLabel(model.t("remove") + " " + frame.app)
                            }.frame(width: Style.thumbnailWidth)
                        }
                    }
                }.buttonStyle(.plain)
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

    @ViewBuilder private var result: some View {
        let tracking = model.phase == .tracking
        let failed = model.phase == .unknown || model.status == .failed
        Text(model.label).font(Style.label).foregroundStyle(Style.caption.color)
        if model.status != .ready { Spacer() }
        HStack {
            Image(systemName: (failed ? Tokens.State.failed : model.status.style).symbol ?? Tokens.State.workingFallbackSymbol)
            Text(model.t(model.phase == .unknown ? "verify" : failed ? "taskFailed" : model.status.rawValue))
                .font(Style.prominent)
        }.foregroundStyle((failed ? Tokens.State.failed : model.status.style).color.color)
        if model.status == .ready {
            editor($model.answer, model.t("response"), field: .answer)
        } else { Spacer() }
        Text(model.notice ?? model.t(tracking ? "background" : model.status == .ready ? "review" : "seeThread"))
            .font(Style.label).foregroundStyle(Style.caption.color).fixedSize(horizontal: false, vertical: true)
        HStack {
            if let id = model.threadId {
                Button(model.t("openThread")) { model.open(id) }.buttonStyle(.plain).foregroundStyle(ice)
            }
            Spacer()
            if model.status == .ready {
                Button(model.t("copy"), action: model.copy)
                    .buttonStyle(HandPrimary(color: model.editable ? Style.caption.color : mint))
                    .disabled(model.answer.isEmpty)
                if model.editable {
                    Button(model.t("insert"), action: model.insert)
                        .buttonStyle(HandPrimary(color: mint)).disabled(model.answer.isEmpty)
                }
            } else {
                Button(model.t(tracking ? "hide" : "close"), action: model.close).buttonStyle(HandPrimary(color: ice))
            }
        }
    }
}

struct HandPrimary: ButtonStyle {
    let color: Color
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(Style.action).lineLimit(1)
            .foregroundStyle(.black).padding(.vertical, Style.padding).padding(.horizontal, Style.buttonX)
            .background(color, in: RoundedRectangle(cornerRadius: Style.buttonRadius))
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.42)
    }
}
