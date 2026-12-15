import AppKit
import SwiftUI

private typealias Style = Tokens.Hand

/// Keep both destinations visible before sending. The large lists only exist during a search.
struct HandDestinationBar: View {
    let model: HandSession
    private var route: HandRouting { model.route }

    var body: some View {
        HStack(spacing: 0) {
            choice(.project, title: route.project?.name ?? model.t("project"), tone: Style.subtle)
                .disabled(route.projects.isEmpty)
            Text("/").font(Style.destination)
                .foregroundStyle(Style.faint.color).accessibilityHidden(true)
            choice(.thread, title: route.thread?.title ?? model.t("new"), tone: Style.silver)
                .disabled(route.project == nil || route.loading)
        }
    }

    // The thread is where the request lands, so it carries the weight. The project only locates it.
    private func choice(_ target: HandDestination, title: String, tone: Tokens.RGBA) -> some View {
        Button { model.picker = target } label: {
            HStack(spacing: Style.menuInset) {
                Text(title).font(Style.destination).foregroundStyle(tone.color)
                    .lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(Style.chevron)
                    .foregroundStyle(Style.faint.color)
            }.padding(.horizontal, Style.fieldX).frame(height: Style.toolSize).contentShape(Rectangle())
        }.buttonStyle(HandHover()).help(title)
            .accessibilityLabel(model.t(target == .project ? "project" : "thread")).accessibilityValue(title)
    }
}

struct HandDestinationPicker: View {
    let model: HandSession
    let target: HandDestination
    @State private var query = ""
    @FocusState private var focused: Bool
    private var route: HandRouting { model.route }
    private var projects: Bool { target == .project }

    private struct Item: Identifiable {
        let id: String
        let title: String
        let busy: Bool
    }

    private var matches: [Item] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        func include(_ title: String, _ id: String) -> Bool {
            term.isEmpty || title.localizedStandardContains(term) || id.localizedStandardContains(term)
        }
        if projects {
            return route.projects.compactMap {
                include($0.name, $0.id) ? Item(id: $0.id, title: $0.name, busy: false) : nil
            }
        }
        return route.threads.compactMap {
            include($0.title, $0.id) ? Item(id: $0.id, title: $0.title, busy: $0.busy) : nil
        }
    }

    private func choose(_ id: String?) {
        if projects {
            if let id, id != route.projectId { route.chooseProject(id) }
        } else if id != route.threadId { route.chooseThread(id) }
        model.picker = nil
    }

    var body: some View {
        let items = matches
        let selected = projects ? route.projectId : route.threadId
        let names = Dictionary(grouping: items, by: \.title)
        HStack(spacing: Style.compact) {
            Button { model.picker = nil } label: {
                Image(systemName: "chevron.left").font(Style.option)
                    .frame(width: Style.toolSize, height: Style.toolSize).contentShape(Rectangle())
            }.buttonStyle(HandHover()).foregroundStyle(Style.subtle.color).accessibilityLabel(model.t("back"))
            HStack(spacing: Style.padding) {
                Image(systemName: "magnifyingglass").font(Style.option).foregroundStyle(Style.faint.color)
                TextField(model.t(projects ? "findProject" : "findThread"), text: $query)
                    .textFieldStyle(.plain).focused($focused)
                    .onSubmit { if items.count == 1 { choose(items[0].id) } }
            }.padding(.horizontal, Style.gap).frame(height: Style.keyHeight)
                .background(Style.dock.color, in: RoundedRectangle(cornerRadius: Style.fieldRadius, style: .continuous))
        }.onAppear { focused = true }
        if !projects {
            Button { choose(nil) } label: {
                HStack(spacing: Style.padding) {
                    Image(systemName: "plus").font(Style.option)
                    Text(model.t("new"))
                    Spacer(minLength: 0)
                    if selected == nil { Image(systemName: "checkmark").font(Style.option) }
                }.padding(Style.padding).contentShape(Rectangle())
            }.buttonStyle(HandHover()).foregroundStyle(Style.ice.color)
        }
        Rectangle().fill(Style.hairline.color).frame(height: Style.hairlineWidth).accessibilityHidden(true)
        ScrollView {
            LazyVStack(spacing: Style.border) {
                if items.isEmpty {
                    Text(model.t("noMatch")).foregroundStyle(Style.subtle.color).padding()
                }
                ForEach(items) { item in
                    Button { choose(item.id) } label: {
                        HStack(spacing: Style.padding) {
                            Text(item.title).lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            if item.busy { Text(model.t("busy")).font(Style.small).foregroundStyle(Style.ice.color) }
                            if names[item.title, default: []].count > 1 {
                                Text(item.id.suffix(5)).font(Style.counter).foregroundStyle(Style.faint.color)
                            }
                            if selected == item.id {
                                Image(systemName: "checkmark").font(Style.option).foregroundStyle(Style.mint.color)
                            }
                        }.padding(Style.padding).contentShape(Rectangle())
                    }.buttonStyle(HandHover()).help(item.title)
                }
            }
        }.scrollBounceBehavior(.basedOnSize)
    }
}

/// Model, reasoning and speed read as one line of pixel meters. Labels drop before the model name is cut.
struct HandOptions: View {
    let model: HandSession
    private var route: HandRouting { model.route }

    var body: some View {
        if route.loading {
            Label(model.t("loading"), systemImage: Tokens.State.workingFallbackSymbol)
                .font(Style.label).foregroundStyle(Style.subtle.color).lineLimit(1)
                .padding(.horizontal, Style.optionInset)
        } else if route.failed {
            Button { route.reload() } label: {
                Label(model.t("reload"), systemImage: "arrow.clockwise").font(Style.option).lineLimit(1)
            }.buttonStyle(.plain).foregroundStyle(Tokens.Palette.amber.color)
                .padding(.horizontal, Style.optionInset)
        } else if route.project == nil {
            Button(model.t("project")) { model.picker = .project }
                .buttonStyle(.plain).font(Style.option).foregroundStyle(Style.ice.color)
                .padding(.horizontal, Style.optionInset)
        } else {
            ViewThatFits(in: .horizontal) {
                choices(indicators: true).fixedSize()
                choices().fixedSize()
                choices(effortLabel: false).fixedSize()
                choices(effortLabel: false, speedLabel: false)
            }
        }
    }

    private func name(_ speed: HandSpeed) -> String {
        speed.id == HandSpeed.standardID ? model.t("normalSpeed") : speed.label
    }

    private func choices(indicators: Bool = false, effortLabel: Bool = true, speedLabel: Bool = true) -> some View {
        HStack(spacing: Style.border) {
            HandChoice(title: model.t("model"), value: route.model?.name ?? model.t("model"),
                       indicator: indicators, meter: HandMeter(kind: .mark, tint: Style.subtle), items: { modelItems() })
            if let levels = route.model?.efforts, !levels.isEmpty {
                HandChoice(title: model.t("effort"), value: route.effort.capitalized, showsValue: effortLabel,
                           indicator: indicators, meter: HandMeter(kind: .steps, count: levels.count,
                                            lit: (levels.firstIndex(of: route.effort) ?? -1) + 1),
                           items: { effortItems(levels) })
            }
            let speeds = route.speeds
            if !speeds.isEmpty {
                let current = route.speed
                let value = current.map { name($0) } ?? model.t("speed")
                let level = (speeds.firstIndex(where: { $0.id == current?.id }) ?? -1) + 1
                // Mint only marks a tier above the standard one. The pips alone carry the level.
                HandChoice(title: model.t("speed"), value: value, showsValue: speedLabel,
                           indicator: indicators, tip: model.t("speed") + " · " + value + "\n" + model.t("speedHelp"),
                           meter: HandMeter(kind: .pace, count: speeds.count, lit: level,
                                            tint: level > 1 ? Style.mint : Style.silver),
                           items: { speedItems() })
            }
        }
    }

    private func modelItems() -> [HandMenuItem] {
        var items = route.models.map { item in
            HandMenuItem(title: item.provider + " · " + item.name, checked: route.modelKey == item.key) {
                if route.modelKey != item.key { route.chooseModel(item.key) }
            }
        }
        if route.manual {
            items.append(HandMenuItem.divider)
            items.append(HandMenuItem(title: model.t("auto")) { route.suggest(override: true) })
        }
        return items
    }

    private func effortItems(_ levels: [String]) -> [HandMenuItem] {
        levels.map { level in
            HandMenuItem(title: level.capitalized, checked: route.effort == level) {
                if route.effort != level { route.chooseEffort(level) }
            }
        }
    }

    func speedItems() -> [HandMenuItem] {
        let selected = route.speed?.id
        var items = route.speeds.map { speed in
            HandMenuItem(title: name(speed), checked: selected == speed.id, hint: speed.description) {
                if route.speed?.id != speed.id { route.chooseSpeed(speed.id) }
            }
        }
        items.append(HandMenuItem.divider)
        // An inactive line keeps the cost of a faster tier next to the choice itself.
        items.append(HandMenuItem(title: model.t("speedHelp")))
        return items
    }
}

/// Pixel meters light up from the leading edge, like the strip below the notch.
struct HandMeter: View {
    enum Kind {
        /// An aiming mark for the model.
        case mark
        /// Rising columns, one per reasoning level.
        case steps
        /// Chevrons, one per speed tier.
        case pace
    }

    let kind: Kind
    var count = 1
    var lit = 0
    var tint: Tokens.RGBA = Tokens.Hand.silver
    @Environment(\.colorSchemeContrast) private var contrast

    private var size: CGSize {
        let p = Style.pixel, n = CGFloat(max(count, 1))
        switch kind {
        case .mark: return CGSize(width: 5 * p, height: 5 * p)
        case .steps: return CGSize(width: (2 * n - 1) * p, height: Style.meterHeight)
        case .pace: return CGSize(width: (3 * n - 1) * p, height: 3 * p)
        }
    }

    var body: some View {
        let on = tint.color
        let off = (contrast == .increased ? Style.pixelOffContrast : Style.pixelOff).color
        Canvas { context, bounds in
            let p = Style.pixel
            func cell(_ x: CGFloat, _ y: CGFloat, _ height: CGFloat, _ active: Bool) {
                context.fill(Path(CGRect(x: x, y: y, width: p, height: height)), with: .color(active ? on : off))
            }
            switch kind {
            case .mark:
                for (x, y) in [(2, 0), (2, 1), (0, 2), (1, 2), (3, 2), (4, 2), (2, 3), (2, 4)] {
                    cell(CGFloat(x) * p, CGFloat(y) * p, p, true)
                }
            case .steps:
                // Half points stay crisp on Retina when a provider offers more levels than the meter is tall.
                let unit = min(2 * p, (2 * bounds.height / CGFloat(max(count, 1))).rounded(.down) / 2)
                for index in 0..<max(count, 0) {
                    let height = unit * CGFloat(index + 1)
                    cell(CGFloat(index) * 2 * p, bounds.height - height, height, index < lit)
                }
            case .pace:
                for index in 0..<max(count, 0) {
                    let x = CGFloat(index) * 3 * p
                    cell(x, 0, p, index < lit)
                    cell(x + p, p, p, index < lit)
                    cell(x, 2 * p, p, index < lit)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }
}

struct HandMenuItem {
    let title: String
    let checked: Bool
    let hint: String?
    let action: (@MainActor () -> Void)?

    init(title: String, checked: Bool = false, hint: String? = nil, action: (@MainActor () -> Void)? = nil) {
        self.title = title
        self.checked = checked
        self.hint = hint
        self.action = action
    }

    static var divider: HandMenuItem { HandMenuItem(title: "") }
}

/// SwiftUI's borderless Menu flattens its label to a title and an image. A pixel-labelled chooser presents AppKit's menu.
@MainActor
final class HandMenuHost: NSObject {
    weak var anchor: NSView?
    private var actions: [@MainActor () -> Void] = []

    func present(_ items: [HandMenuItem]) {
        guard let anchor, anchor.window != nil else { return }
        let menu = build(items)
        defer { actions.removeAll() }
        let y = anchor.isFlipped ? anchor.bounds.maxY + Style.menuGap : anchor.bounds.minY - Style.menuGap
        menu.popUp(positioning: nil, at: CGPoint(x: anchor.bounds.minX, y: y), in: anchor)
    }

    func build(_ items: [HandMenuItem]) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.appearance = NSAppearance(named: .darkAqua)
        actions = []
        for item in items {
            guard !item.title.isEmpty else {
                menu.addItem(NSMenuItem.separator())
                continue
            }
            let entry = NSMenuItem(title: item.title, action: nil, keyEquivalent: "")
            entry.state = item.checked ? .on : .off
            entry.toolTip = item.hint
            if let action = item.action {
                entry.target = self
                entry.action = #selector(pick(_:))
                entry.tag = actions.count
                actions.append(action)
            } else {
                entry.isEnabled = false
            }
            menu.addItem(entry)
        }
        return menu
    }

    @objc private func pick(_ sender: NSMenuItem) {
        guard actions.indices.contains(sender.tag) else { return }
        actions[sender.tag]()
    }
}

private struct HandMenuAnchor: NSViewRepresentable {
    let host: HandMenuHost

    /// Only a position for the menu. Clicks belong to the SwiftUI button above it.
    final class Spot: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Spot {
        let view = Spot()
        host.anchor = view
        return view
    }

    func updateNSView(_ view: Spot, context: Context) { host.anchor = view }
}

private struct HandChoice: View {
    let title: String
    let value: String
    var showsValue = true
    var indicator = false
    var tip: String?
    let meter: HandMeter
    let items: @MainActor () -> [HandMenuItem]
    @State private var host = HandMenuHost()

    var body: some View {
        Button { host.present(items()) } label: {
            HStack(spacing: Style.fieldX) {
                meter
                if showsValue {
                    Text(value).font(Style.option).lineLimit(1).truncationMode(.middle)
                }
                if indicator {
                    Image(systemName: "chevron.down").font(Style.chevron).foregroundStyle(Style.faint.color)
                }
            }
            .padding(.horizontal, Style.optionInset).frame(height: Style.menuHeight)
            .contentShape(Rectangle())
            .background(HandMenuAnchor(host: host).allowsHitTesting(false))
        }
        .buttonStyle(HandHover())
        .accessibilityLabel(title).accessibilityValue(value)
        .help(tip ?? title + " · " + value)
    }
}

struct HandHover: ButtonStyle {
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Style.chip.color.opacity(hovered && enabled ? 1 : 0),
                        in: RoundedRectangle(cornerRadius: Style.hoverRadius, style: .continuous))
            .opacity(enabled ? (configuration.isPressed ? Style.pressed : 1) : Style.disabled)
            .onHover { hovered = $0 }
    }
}
