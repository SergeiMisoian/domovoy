import AppKit
import Carbon.HIToolbox
import SwiftUI

private typealias Style = Tokens.Hand

/// A non-activating panel still needs edit shortcuts when the accessory application has no main menu.
final class HandPanel: NSPanel {
    var onCancel: () -> Void = {}
    var onRun: (() -> Void)?
    var onQuickAction: ((HandQuickAction) -> Void)?
    var onAddArea: (() -> Void)?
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
        if event.type == .keyDown, (firstResponder as? NSTextView)?.hasMarkedText() != true {
            if flags == .command, event.keyCode == KeyRouter.Code.ret, let onRun {
                if !event.isARepeat { onRun() }
                return true
            }
            if flags == .command, let i = KeyRouter.Code.digits.firstIndex(of: event.keyCode),
               HandQuickAction.allCases.indices.contains(i), let onQuickAction {
                if !event.isARepeat { onQuickAction(HandQuickAction.allCases[i]) }
                return true
            }
            if flags == [.command, .shift], event.keyCode == kVK_ANSI_A, let onAddArea {
                if !event.isARepeat { onAddArea() }
                return true
            }
        }
        return KeyRouter.performEdit(event, in: firstResponder) || super.performKeyEquivalent(with: event)
    }
}

struct HandCard: View {
    @Bindable var model: HandSession
    var resize: (Bool) -> Void = { _ in }
    @Environment(\.colorSchemeContrast) private var contrast
    private var rim: Color { Style.rim(increased: contrast == .increased) }
    private let ice = Style.ice.color
    private let mint = Style.mint.color
    private enum Field { case context, instruction, answer }
    @FocusState private var focus: Field?

    var body: some View {
        GeometryReader { proxy in
            content(narrow: proxy.size.width < 420)
        }
        .foregroundStyle(Style.silver.color).font(Style.body)
        .background(Style.surface.color)
        .clipShape(RoundedRectangle(cornerRadius: Style.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Style.radius, style: .continuous).strokeBorder(rim))
        .environment(\.colorScheme, .dark)
        .onChange(of: model.composing, initial: true) { _, ready in focus = ready ? .instruction : nil }
        .onChange(of: model.activeAction) { _, _ in if model.composing { focus = .instruction } }
        .onChange(of: model.editing != nil || model.status == .ready, initial: true) { _, expanded in
            resize(expanded)
        }
    }

    private func content(narrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: Style.gap) {
            if let picker = model.picker {
                HandDestinationPicker(model: model, target: picker)
            } else {
                header(narrow: narrow)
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
                    compose(narrow: narrow)
                } else {
                    result
                }
            }
        }
        .padding(narrow ? 10 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(narrow: Bool) -> some View {
        HStack(spacing: 5) {
            if model.composing {
                HandDestinationBar(model: model)
                Spacer(minLength: 2)
                if !model.trusted {
                    Button(action: model.requestAccess) {
                        Image(systemName: "accessibility").frame(width: 25, height: 26)
                    }.buttonStyle(HandHover()).foregroundStyle(ice)
                        .help(model.t("accessHelp")).accessibilityLabel(model.t("access"))
                }
                Button(action: model.addArea) {
                    HStack(spacing: 5) {
                        Image(systemName: model.region == nil ? "plus" : "viewfinder")
                        if model.region != nil || !narrow { Text(model.t(model.region == nil ? "add" : "readArea")) }
                    }.font(Style.action).lineLimit(1).padding(.horizontal, 6)
                        .frame(height: 26).contentShape(Rectangle())
                }.buttonStyle(HandHover()).foregroundStyle(Style.silver.color).fixedSize()
                    .disabled(!model.canAdd).help(model.t("areaHelp") + "  ⇧⌘A")
                    .accessibilityLabel(model.t(model.region == nil ? "area" : "readArea"))
            } else {
                Image(systemName: model.blocked ? "lock.fill" : "viewfinder").foregroundStyle(Style.subtle.color)
                Text(model.frames.first(where: { $0.id == model.editing })?.app ?? model.window.app)
                    .fontWeight(.semibold).lineLimit(1)
                Spacer()
            }
            Button(action: model.close) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }.buttonStyle(HandHover()).foregroundStyle(Style.subtle.color)
                .accessibilityLabel(model.t(model.editing == nil ? "close" : "back")).disabled(model.phase == .sending)
        }
    }

    private func editor(_ value: Binding<String>, _ placeholder: String, field: Field) -> some View {
        TextEditor(text: value)
            .font(field == .instruction ? Style.taskFont : Style.body)
            .scrollContentBackground(.hidden).tint(ice)
            .focused($focus, equals: field).accessibilityLabel(placeholder)
            .overlay(alignment: .topLeading) {
                if value.wrappedValue.isEmpty {
                    Text(placeholder).foregroundStyle(Style.subtle.color)
                        .font(field == .instruction ? Style.taskFont : Style.body)
                        .padding(.horizontal, Style.fieldX).allowsHitTesting(false)
                }
            }
    }

    @ViewBuilder private func compose(narrow: Bool) -> some View {
        GeometryReader { bounds in
            let tight = bounds.size.height < 184
            ScrollView {
                VStack(alignment: .leading, spacing: tight ? 6 : 11) {
                    context
                    editor($model.instruction, model.t("task"), field: .instruction)
                        .frame(minHeight: tight ? 36 : 46, maxHeight: .infinity)
                    quickActions
                }.padding(.horizontal, 12).padding(.vertical, tight ? 8 : 12).frame(minHeight: bounds.size.height)
            }.scrollBounceBehavior(.basedOnSize)
        }
        .background(Style.well.color, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(
            contrast == .increased ? rim : Color.white.opacity(focus == nil ? 0.06 : 0.15)))
        if let notice = model.notice {
            Text(notice).font(Style.label).foregroundStyle(Tokens.Palette.amber.color).lineLimit(2)
        } else {
            routingHint
        }
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                HandOptions(model: model)
                Spacer(minLength: 0)
                Button(action: model.start) {
                    HStack(spacing: 7) {
                        Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold))
                        if !narrow {
                            Text(model.t("launch"))
                            Text("⌘↩").font(Style.label).opacity(0.76)
                        }
                    }
                }.buttonStyle(HandPrimary(color: mint)).disabled(!model.canStart)
                    .accessibilityLabel(model.t("ask")).help(model.t("ask")).fixedSize()
            }
            Text(model.t(model.tooLong ? "shorten" : model.frames.isEmpty ? "textDisclosure" : "disclosure"))
                .font(Style.small).foregroundStyle(model.tooLong ? Tokens.Palette.amber.color : Style.subtle.color)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
        }
    }

    @ViewBuilder private var routingHint: some View {
        if let thread = model.route.thread {
            Label(model.t(thread.busy ? "willQueue" : "history"), systemImage: thread.busy ? "clock" : "bubble.left")
                .foregroundStyle(ice).font(Style.label).lineLimit(2)
        } else if let project = model.suggestedProject {
            Button { model.route.chooseProject(project.id) } label: {
                Label(project.name, systemImage: "folder").lineLimit(1)
            }.buttonStyle(.plain).foregroundStyle(ice).font(Style.label)
        } else if let hint = model.suggestedThread {
            Button { model.route.chooseThread(hint.id) } label: {
                Label(hint.title, systemImage: "bubble.left").lineLimit(1)
            }.buttonStyle(.plain).foregroundStyle(ice).font(Style.label)
        }
    }

    @ViewBuilder private var context: some View {
        if model.region != nil {
            if model.notice == nil { Text(model.t("permission")).foregroundStyle(Style.caption.color) }
            Button(model.t("manual")) { model.region = nil; model.notice = nil; focus = .context }
                .buttonStyle(.plain).foregroundStyle(ice)
        } else if model.frames.isEmpty {
            editor($model.context, model.t("placeholder"), field: .context)
                .frame(height: Style.fragmentHeight).padding(.vertical, 4)
                .background(Style.surface.color, in: RoundedRectangle(cornerRadius: Style.buttonRadius))
        } else {
            HStack(spacing: 8) {
                ForEach(model.frames) { frame in
                    thumbnail(frame)
                }
                if model.frames.count == 1, let frame = model.frames.first {
                    Button { model.editing = frame.id } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(frame.app).fontWeight(.semibold).lineLimit(1)
                                if model.editable { Text(model.t("empty")).font(Style.small).foregroundStyle(mint) }
                            }
                            Label(model.t("markup"), systemImage: "pencil")
                                .font(Style.label).foregroundStyle(Style.subtle.color)
                        }.padding(5).contentShape(Rectangle())
                    }.buttonStyle(HandHover()).help(model.t("editHint"))
                    Spacer(minLength: 0)
                }
            }.padding(.top, 2)
        }
    }

    private func thumbnail(_ frame: HandFrame) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return VStack(alignment: .leading, spacing: 3) {
            Button { model.editing = frame.id } label: {
                Image(decorative: frame.image, scale: 1)
                    .resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Style.surface.color).clipShape(shape)
                    .overlay(shape.strokeBorder(model.flashingFrame == frame.id ? mint : rim,
                                                lineWidth: model.flashingFrame == frame.id ? 2 : 1))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help(model.t("editHint") + " · " + frame.app)
                .accessibilityLabel(model.t("markup") + " " + frame.app)
                .overlay(alignment: .topTrailing) {
                    Button { model.remove(frame.id) } label: {
                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                            .frame(width: 16, height: 16).foregroundStyle(.white)
                            .background(Style.surface.color, in: Circle()).overlay(Circle().strokeBorder(rim))
                            .padding(3).contentShape(Rectangle())
                    }.buttonStyle(.plain).offset(x: 7, y: -7).help(model.t("remove"))
                        .accessibilityLabel(model.t("remove") + " " + frame.app)
                }
            if model.frames.count > 1 {
                Text(frame.app).lineLimit(1).font(Style.small).foregroundStyle(Style.subtle.color)
            }
        }.frame(maxWidth: Style.thumbnailWidth).frame(height: Style.fragmentHeight)
    }

    private var quickActions: some View {
        ViewThatFits(in: .horizontal) {
            actions(icons: true).fixedSize()
            actions(icons: false).fixedSize()
            actions(icons: true, labels: false)
        }
    }

    private func actions(icons: Bool, labels: Bool = true) -> some View {
        HStack(spacing: 6) {
            ForEach(Array(HandQuickAction.allCases.enumerated()), id: \.offset) { index, action in
                let active = model.activeAction == action
                let label = model.t(action.rawValue)
                Button { model.apply(action); focus = .instruction } label: {
                    HStack(spacing: 4) {
                        if icons { Image(systemName: action.symbol).font(labels ? Style.small : Style.body) }
                        if labels { Text(label).font(Style.chipText) }
                    }.lineLimit(1).padding(.horizontal, icons ? 9 : 5).frame(height: 27)
                        .foregroundStyle(active ? mint : Style.silver.color)
                        .background(active ? mint.opacity(0.11) : Style.chip.color, in: Capsule())
                }.buttonStyle(HandHover()).help(model.t(action.rawValue + "Task") + "  ⌘" + String(index + 1))
                    .accessibilityLabel(label).accessibilityAddTraits(active ? .isSelected : [])
            }
        }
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
                .padding(8).background(Style.well.color, in: RoundedRectangle(cornerRadius: 12))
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
            .foregroundStyle(enabled ? .black : Style.subtle.color)
            .padding(.vertical, Style.padding).padding(.horizontal, Style.buttonX)
            .background(enabled ? color : Style.chip.color, in: RoundedRectangle(cornerRadius: Style.buttonRadius))
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}
