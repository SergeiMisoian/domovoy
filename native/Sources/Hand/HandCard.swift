import AppKit
import Carbon.HIToolbox
import SwiftUI

private typealias Style = Tokens.Hand

/// A non-activating panel still needs edit shortcuts when the accessory application has no main menu.
final class HandPanel: NSPanel {
    var onCancel: () -> Void = {}
    var onRun: (() -> Void)?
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
            } else if !event.isARepeat { onCancel() }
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
            if flags == [.command, .shift], event.keyCode == kVK_ANSI_A, let onAddArea {
                if !event.isARepeat { onAddArea() }
                return true
            }
        }
        return KeyRouter.performEdit(event, in: firstResponder) || super.performKeyEquivalent(with: event)
    }
}

/// Keep the destination and execution settings visible while editing a request.
struct HandCard: View {
    @Bindable var model: HandSession
    var resize: (Bool) -> Void = { _ in }
    @Environment(\.colorSchemeContrast) private var contrast
    private var increased: Bool { contrast == .increased }
    private var rim: Color { Style.rim(increased: increased) }
    private var faint: Color { (increased ? Style.caption : Style.faint).color }
    private let ice = Style.ice.color
    private let mint = Style.mint.color
    private enum Field { case context, instruction, answer }
    @FocusState private var focus: Field?

    var body: some View {
        GeometryReader { proxy in
            content(narrow: proxy.size.width < Style.narrowWidth)
        }
        .foregroundStyle(Style.silver.color).font(Style.body)
        .background(Style.background.color)
        .clipShape(RoundedRectangle(cornerRadius: Style.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Style.radius, style: .continuous)
            .strokeBorder(Style.outline(increased: increased)))
        .environment(\.colorScheme, .dark)
        .onChange(of: model.composing, initial: true) { _, ready in focus = ready ? .instruction : nil }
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
                    Label(model.t("protected"), systemImage: Style.Symbol.protectedField).foregroundStyle(Tokens.Palette.amber.color)
                        .padding(.horizontal, Style.fieldX)
                    Text(model.t("noRead")).foregroundStyle(Style.caption.color)
                        .padding(.horizontal, Style.fieldX)
                    Spacer()
                } else if model.busy {
                    Spacer()
                    HStack(spacing: Style.padding) {
                        Image(systemName: Tokens.State.workingFallbackSymbol)
                        Text(model.t(model.phase == .sending ? "sending" : model.phase == .reading ? "reading" : "checking"))
                    }.foregroundStyle(Style.caption.color).padding(.horizontal, Style.fieldX)
                    Spacer()
                } else if model.phase == .ready {
                    compose(narrow: narrow)
                } else {
                    result
                }
            }
        }
        .padding(.horizontal, narrow ? Style.gap : Style.cardInset)
        .padding(.vertical, narrow ? Style.gap : Style.cardEdge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func header(narrow: Bool) -> some View {
        HStack(spacing: Style.menuInset) {
            if model.composing {
                if !narrow { DomovoyMark(mood: .looking).padding(.leading, Style.fieldX) }
                HandDestinationBar(model: model)
                Spacer(minLength: Style.border)
                if !model.trusted {
                    Button(action: model.requestAccess) {
                        Image(systemName: Style.Symbol.accessibility).font(Style.option)
                            .frame(width: Style.toolSize, height: Style.toolSize).contentShape(Rectangle())
                    }.buttonStyle(HandHover()).foregroundStyle(ice)
                        .help(model.t("accessHelp")).accessibilityLabel(model.t("access"))
                }
                // A pending capture is the next step, so only then does the tool take the accent.
                Button(action: model.addArea) {
                    HStack(spacing: Style.fieldX) {
                        Image(systemName: model.region == nil ? Style.Symbol.addArea : Style.Symbol.capture)
                        if model.region != nil || !narrow { Text(model.t(model.region == nil ? "add" : "readArea")) }
                    }.font(Style.option).lineLimit(1).padding(.horizontal, Style.compact)
                        .frame(height: Style.toolSize).contentShape(Rectangle())
                }.buttonStyle(HandHover()).foregroundStyle(model.region == nil ? Style.subtle.color : mint).fixedSize()
                    .disabled(!model.canAdd).help(model.t("areaHelp") + "  ⇧⌘A")
                    .accessibilityLabel(model.t(model.region == nil ? "area" : "readArea"))
            } else {
                Image(systemName: model.blocked ? Style.Symbol.locked : Style.Symbol.capture).font(Style.option)
                    .foregroundStyle(Style.subtle.color).padding(.leading, Style.fieldX)
                Text(model.frames.first(where: { $0.id == model.editing })?.app ?? model.window.app)
                    .font(Style.destination).lineLimit(1)
                Spacer()
            }
            Button(action: model.close) {
                Image(systemName: Style.Symbol.close).font(Style.option)
                    .frame(width: Style.toolSize, height: Style.toolSize).contentShape(Rectangle())
            }.buttonStyle(HandHover()).foregroundStyle(Style.subtle.color)
                .accessibilityLabel(model.t(model.editing == nil ? "close" : "back")).disabled(model.phase == .sending)
        }
    }

    private func editor(_ value: Binding<String>, _ placeholder: String, field: Field) -> some View {
        let font = field == .instruction ? Style.taskFont : Style.body
        return TextEditor(text: value)
            .font(font).foregroundStyle((field == .context ? Style.caption : Style.silver).color)
            .scrollContentBackground(.hidden).tint(ice)
            .focused($focus, equals: field).accessibilityLabel(placeholder)
            .overlay(alignment: .topLeading) {
                if value.wrappedValue.isEmpty {
                    Text(placeholder).foregroundStyle(faint).font(font)
                        .padding(.horizontal, Style.fieldX).allowsHitTesting(false)
                }
            }
    }

    @ViewBuilder private func compose(narrow: Bool) -> some View {
        GeometryReader { bounds in
            // The draft scrolls on its own, keeping attachments and the dock within reach on long prompts.
            // Only the smallest windows scroll the attachments together with it.
            let beside = model.frames.count == 1 && !narrow
            let layout = beside ? AnyLayout(HStackLayout(alignment: .top, spacing: Style.gap))
                                : AnyLayout(VStackLayout(alignment: .leading, spacing: Style.gap))
            let minimum = beside ? Style.fragmentHeight + Style.previewCaption :
                (model.frames.isEmpty ? Style.minTextArea : Style.minImageArea)
            ScrollView {
                layout {
                    context(beside: beside, height: bounds.size.height).fixedSize(horizontal: false, vertical: true)
                    editor($model.instruction, model.t("task"), field: .instruction)
                        .frame(minHeight: Style.minPrompt, maxHeight: .infinity)
                }.frame(height: max(minimum, bounds.size.height), alignment: .topLeading)
            }.scrollBounceBehavior(.basedOnSize)
        }
        if let notice = model.notice {
            Text(notice).font(Style.label).foregroundStyle(Tokens.Palette.amber.color).lineLimit(2)
                .padding(.horizontal, Style.fieldX)
        }
        routingHint
        VStack(alignment: .leading, spacing: Style.compact) {
            dock(narrow: narrow)
            Text(model.t(model.tooLong ? "shorten" : model.frames.isEmpty ? "textDisclosure" : "disclosure"))
                .font(Style.small).foregroundStyle(model.tooLong ? Tokens.Palette.amber.color : faint)
                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, Style.fieldX)
        }
    }

    private func dock(narrow: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: Style.dockRadius, style: .continuous)
        return HStack(spacing: Style.compact) {
            HandOptions(model: model)
            Spacer(minLength: 0)
            Button(action: model.start) {
                HStack(spacing: Style.compact) {
                    if narrow {
                        Image(systemName: Style.Symbol.send).font(Style.sendIcon)
                    } else {
                        Text(model.t("launch"))
                        Text("⌘↩").font(Style.keyCaps).opacity(Style.keyHint)
                    }
                }
            }.buttonStyle(HandKey(color: mint)).disabled(!model.canStart)
                .accessibilityLabel(model.t("ask")).help(model.t("ask")).fixedSize()
        }
        .padding(Style.dockInset)
        .background(Style.dock.color, in: shape)
        .overlay(shape.strokeBorder(increased ? rim : Style.hairline.color))
    }

    @ViewBuilder private var routingHint: some View {
        let project = model.suggestedProject
        let hint = project == nil ? model.suggestedThread : nil
        let thread = model.route.thread
        if thread != nil || project != nil || hint != nil {
            HStack(spacing: Style.gap) {
                if let thread {
                    Label(model.t(thread.busy ? "willQueue" : "history"), systemImage: thread.busy ? Style.Symbol.queue : Style.Symbol.thread)
                        .foregroundStyle(ice).lineLimit(2).layoutPriority(1)
                }
                if let project {
                    Button { model.route.chooseProject(project.id) } label: {
                        Label(project.name, systemImage: Style.Symbol.project).lineLimit(1)
                    }.help(model.t("project") + " · " + project.name)
                } else if let hint {
                    Button { model.route.chooseThread(hint.id) } label: {
                        Label(hint.title, systemImage: Style.Symbol.thread).lineLimit(1)
                    }.help(model.t("thread") + " · " + hint.title)
                }
            }.buttonStyle(.plain).foregroundStyle(mint).font(Style.label).padding(.horizontal, Style.fieldX)
        }
    }

    @ViewBuilder private func context(beside: Bool, height: CGFloat) -> some View {
        if model.region != nil {
            VStack(alignment: .leading, spacing: Style.compact) {
                if model.notice == nil { Text(model.t("permission")).foregroundStyle(Style.caption.color) }
                Button(model.t("manual")) { model.region = nil; model.notice = nil; focus = .context }
                    .buttonStyle(.plain).foregroundStyle(ice)
            }.padding(.horizontal, Style.fieldX)
        } else if model.frames.isEmpty {
            // Pasted text reads as a quote of the source. The pixel bar lights while it has the caret.
            HStack(spacing: Style.border) {
                Rectangle().fill(focus == .context ? ice : (increased ? Style.pixelOffContrast : Style.pixelOff).color)
                    .frame(width: Style.pixel).accessibilityHidden(true)
                editor($model.context, model.t("placeholder"), field: .context)
            }.frame(height: Style.quoteHeight).padding(.leading, Style.fieldX)
        } else if beside, let frame = model.frames.first {
            let available = max(Style.fragmentHeight, height - Style.previewCaption)
            VStack(spacing: 0) {
                thumbnail(frame).frame(height: min(available, Style.previewHeight))
                Button { model.editing = frame.id } label: {
                    HStack(spacing: Style.menuInset) {
                        Text(frame.app).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        if model.editable { Text(model.t("empty")).font(Style.small).foregroundStyle(mint).lineLimit(1) }
                        Image(systemName: Tokens.Symbol.edit)
                    }.font(Style.option).frame(height: Style.previewCaption).contentShape(Rectangle())
                }.buttonStyle(HandHover()).foregroundStyle(Style.subtle.color)
                    .help(model.t("editHint") + " · " + frame.app)
                    .accessibilityLabel(model.t("markup") + " " + frame.app)
            }.frame(width: Style.previewWidth).padding(.leading, Style.fieldX)
        } else {
            HStack(spacing: Style.padding) {
                ForEach(model.frames) { frame in
                    thumbnail(frame).frame(maxWidth: Style.thumbnailWidth).frame(height: Style.fragmentHeight)
                }
                if model.frames.count == 1, let frame = model.frames.first {
                    Button { model.editing = frame.id } label: {
                        VStack(alignment: .leading, spacing: Style.border) {
                            HStack(spacing: Style.compact) {
                                Text(frame.app).font(Style.destination).lineLimit(1)
                                if model.editable {
                                    Text(model.t("empty")).font(Style.small).foregroundStyle(mint).lineLimit(1)
                                }
                            }
                            Label(model.t("markup"), systemImage: Tokens.Symbol.edit)
                                .font(Style.label).foregroundStyle(Style.subtle.color).lineLimit(1)
                        }.padding(.horizontal, Style.fieldX).frame(height: Style.fragmentHeight).contentShape(Rectangle())
                    }.buttonStyle(HandHover()).help(model.t("editHint"))
                    Spacer(minLength: 0)
                } else {
                    Spacer(minLength: 0)
                    Text(verbatim: "\(model.frames.count)/\(HandRequest.maxImages)")
                        .font(Style.counter).foregroundStyle(faint)
                }
            }.padding(.horizontal, Style.fieldX)
        }
    }

    private func thumbnail(_ frame: HandFrame) -> some View {
        let shape = RoundedRectangle(cornerRadius: Style.thumbnailRadius, style: .continuous)
        let flashing = model.flashingFrame == frame.id
        return Button { model.editing = frame.id } label: {
            Image(decorative: frame.image, scale: 1)
                .resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Style.chip.color).clipShape(shape)
                .overlay(shape.strokeBorder(flashing ? mint : rim,
                                            lineWidth: flashing ? Style.selectionWidth : Style.selectionCore))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(model.t("editHint") + " · " + frame.app)
            .accessibilityLabel(model.t("markup") + " " + frame.app)
            // The badge stays inside the image, so the scrolling draft never clips it.
            .overlay(alignment: .topTrailing) {
                Button { model.remove(frame.id) } label: {
                    Image(systemName: Style.Symbol.close).font(Style.removeIcon)
                        .frame(width: Style.removeSize, height: Style.removeSize).foregroundStyle(Style.silver.color)
                        .background(Style.background.color, in: Circle()).overlay(Circle().strokeBorder(rim))
                        .padding(Style.removeInset).contentShape(Rectangle())
                }.buttonStyle(.plain).help(model.t("remove"))
                    .accessibilityLabel(model.t("remove") + " " + frame.app)
            }
    }

    @ViewBuilder private var result: some View {
        let tracking = model.phase == .tracking
        let failed = model.phase == .unknown || model.status == .failed
        let state = failed ? Tokens.State.failed : model.status.style
        Text(model.label).font(Style.label).foregroundStyle(Style.subtle.color).lineLimit(1)
            .padding(.horizontal, Style.fieldX)
        if model.status != .ready { Spacer() }
        HStack(spacing: Style.compact) {
            Image(systemName: state.symbol ?? Tokens.State.workingFallbackSymbol)
            Text(model.t(model.phase == .unknown ? "verify" : failed ? "taskFailed" : model.status.rawValue))
                .font(Style.prominent)
        }.foregroundStyle(state.color.color).padding(.horizontal, Style.fieldX)
        if model.status == .ready {
            editor($model.answer, model.t("response"), field: .answer)
                .padding(Style.padding)
                .background(Style.dock.color, in: RoundedRectangle(cornerRadius: Style.fieldRadius, style: .continuous))
        } else { Spacer() }
        Text(model.notice ?? model.t(tracking ? "background" : model.status == .ready ? "review" : "seeThread"))
            .font(Style.label).foregroundStyle(Style.caption.color).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Style.fieldX)
        HStack(spacing: Style.compact) {
            if let id = model.threadId {
                Button(model.t("openThread")) { model.open(id) }.buttonStyle(.plain).foregroundStyle(ice)
                    .padding(.horizontal, Style.fieldX)
            }
            Spacer()
            if model.status == .ready {
                Button(model.t("copy"), action: model.copy)
                    .buttonStyle(HandKey(color: model.editable ? Style.caption.color : mint))
                    .disabled(model.answer.isEmpty)
                if model.editable {
                    Button(model.t("insert"), action: model.insert)
                        .buttonStyle(HandKey(color: mint)).disabled(model.answer.isEmpty)
                }
            } else {
                Button(model.t(tracking ? "hide" : "close"), action: model.close).buttonStyle(HandKey(color: ice))
            }
        }
    }
}

/// The stepped corners and darker bottom edge echo the pixel controls on the island.
struct HandKey: ButtonStyle {
    let color: Color
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    func makeBody(configuration: Configuration) -> some View {
        let fill = enabled ? color : Style.chip.color
        configuration.label.font(Style.action).lineLimit(1)
            .foregroundStyle((enabled ? Style.keyInk : Style.subtle).color)
            .padding(.horizontal, Style.buttonX).frame(height: Style.keyHeight)
            .background {
                // Increase Contrast keeps the plain system shape without decorative pixels.
                if contrast == .increased {
                    RoundedRectangle(cornerRadius: Style.buttonRadius).fill(fill)
                } else {
                    HandKeyFace(color: fill, lip: enabled)
                }
            }
            .opacity(configuration.isPressed ? Style.pressed : 1)
            .contentShape(Rectangle())
    }
}

private struct HandKeyFace: View {
    let color: Color
    let lip: Bool

    var body: some View {
        Canvas { context, size in
            let p = Style.pixel
            func band(_ inset: CGFloat, _ y: CGFloat, _ height: CGFloat, _ fill: Color) {
                let rect = CGRect(x: inset, y: y, width: size.width - 2 * inset, height: height)
                context.fill(Path(rect), with: .color(fill))
            }
            band(2 * p, 0, p, color)
            band(p, p, p, color)
            band(0, 2 * p, size.height - 4 * p, color)
            band(p, size.height - 2 * p, p, color)
            band(2 * p, size.height - p, p, color)
            if lip { band(2 * p, size.height - p, p, Style.keyLip.color) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
            .opacity(configuration.isPressed ? Style.pressed : 1)
    }
}
