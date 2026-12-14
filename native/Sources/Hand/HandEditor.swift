import SwiftUI

private typealias Style = Tokens.Hand

struct HandEditor: View {
    let frame: HandFrame
    let model: HandSession
    @State private var tool = HandTool.mask
    @State private var marks: [HandMark] = []
    @GestureState private var drag: HandMark?
    @State private var keyboard: HandMark?
    @FocusState private var canvasFocused: Bool
    private var staged: [HandMark] { marks + (keyboard.map { [$0] } ?? []) }

    var body: some View {
        HStack(spacing: Style.compact) {
            ForEach(HandTool.allCases, id: \.self) { item in
                Button {
                    if let keyboard { marks.append(keyboard); self.keyboard = nil }
                    tool = item
                    canvasFocused = true
                } label: {
                    Label(model.t(item.rawValue), systemImage: item.symbol)
                        .font(Style.chipText).lineLimit(1)
                        .padding(Style.padding)
                        .background(tool == item ? Style.mint.color : Style.chip.color, in: Capsule())
                        .foregroundStyle(tool == item ? .black : .white)
                }.buttonStyle(.plain)
            }
        }
        GeometryReader { geo in
            let ratio = CGFloat(frame.image.width) / CGFloat(frame.image.height)
            let w = min(geo.size.width, geo.size.height * ratio)
            let size = CGSize(width: w, height: w / ratio)
            Image(decorative: frame.image, scale: 1)
                .resizable()
                .frame(width: size.width, height: size.height)
                .overlay {
                    Canvas { context, bounds in
                        context.withCGContext { cg in
                            cg.translateBy(x: 0, y: bounds.height)
                            cg.scaleBy(x: 1, y: -1)
                            let source = CGSize(width: frame.image.width, height: frame.image.height)
                            for mark in staged { mark.draw(in: cg, size: bounds, original: source) }
                            drag?.draw(in: cg, size: bounds, original: source)
                        }
                    }
                }
                .contentShape(Rectangle())
                .gesture(gesture(size))
                .focusable().focused($canvasFocused)
                .accessibilityLabel(model.t("markKeys"))
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return],
                            phases: [.down, .repeat], action: move)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .background(Style.input.color, in: RoundedRectangle(cornerRadius: Style.fieldRadius))
        .onAppear { canvasFocused = true }
        Text(model.t("markKeys")).font(Style.small).foregroundStyle(Style.ice.color)
        Text(model.notice ?? model.t(tool == .mask ? "maskHint" : "drawHint"))
            .font(Style.label).foregroundStyle(Style.caption.color)
        HStack {
            Button(model.t("back")) { model.editing = nil }.keyboardShortcut(.cancelAction)
            Spacer()
            Button(model.t("undo")) {
                if keyboard != nil { keyboard = nil } else if !marks.isEmpty { marks.removeLast() }
            }.keyboardShortcut("z").disabled(staged.isEmpty)
            Button(model.t("save")) { model.save(staged) }
                .buttonStyle(HandPrimary(color: Style.mint.color)).disabled(staged.isEmpty)
        }
    }

    private func move(_ key: KeyPress) -> KeyPress.Result {
        if key.key == .return {
            guard let keyboard else { return .ignored }
            marks.append(keyboard)
            self.keyboard = nil
            return .handled
        }
        let mark = keyboard ?? HandMark(tool: tool, start: CGPoint(x: 0.35, y: 0.42), end: CGPoint(x: 0.65, y: 0.58))
        let step: CGFloat = key.modifiers.contains(.option) ? 1 : 12
        let dx = (key.key == .leftArrow ? -step : key.key == .rightArrow ? step : 0) / CGFloat(frame.image.width)
        let dy = (key.key == .upArrow ? -step : key.key == .downArrow ? step : 0) / CGFloat(frame.image.height)
        func moved(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(1, max(0, p.x + dx)), y: min(1, max(0, p.y + dy)))
        }
        let start = key.modifiers.contains(.shift) ? mark.start : moved(mark.start)
        keyboard = HandMark(tool: tool, start: start, end: moved(mark.end))
        return .handled
    }

    private func gesture(_ size: CGSize) -> some Gesture {
        func unit(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(max(0, p.x / size.width), 1), y: min(max(0, p.y / size.height), 1))
        }
        func mark(_ value: DragGesture.Value) -> HandMark {
            HandMark(tool: tool, start: unit(value.startLocation), end: unit(value.location))
        }
        return DragGesture(minimumDistance: 1)
            .updating($drag) { value, state, _ in state = mark(value) }
            .onEnded { value in
                if let keyboard { marks.append(keyboard); self.keyboard = nil }
                marks.append(mark(value))
            }
    }
}
