import SwiftUI

private typealias Style = Tokens.Hand

/// Keep both destinations visible before sending. The large lists only exist during a search.
struct HandDestinationBar: View {
    let model: HandSession
    private var route: HandRouting { model.route }

    var body: some View {
        HStack(spacing: Style.fieldX) {
            choice(.project, title: route.project?.name ?? model.t("project"), icon: "folder")
                .disabled(route.projects.isEmpty)
            Text("/").font(Style.body)
                .foregroundStyle(Style.subtle.color).accessibilityHidden(true)
            choice(.thread, title: route.thread?.title ?? model.t("new"),
                   icon: route.thread == nil ? "plus.bubble" : "bubble.left")
                .disabled(route.project == nil || route.loading)
        }
    }

    private func choice(_ target: HandDestination, title: String, icon: String) -> some View {
        Button { model.picker = target } label: {
            HStack(spacing: Style.compact) {
                Image(systemName: icon).foregroundStyle(Style.subtle.color)
                Text(title).font(Style.destination).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.down").font(Style.chevron)
                    .foregroundStyle(Style.subtle.color)
            }.padding(.horizontal, Style.fieldX).frame(minHeight: Style.toolSize).contentShape(Rectangle())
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
        HStack(spacing: Style.padding) {
            Button { model.picker = nil } label: {
                Image(systemName: "chevron.left").frame(width: Style.toolSize, height: Style.toolSize)
            }.buttonStyle(HandHover()).accessibilityLabel(model.t("back"))
            HStack(spacing: Style.padding) {
                Image(systemName: "magnifyingglass").foregroundStyle(Style.subtle.color)
                TextField(model.t(projects ? "findProject" : "findThread"), text: $query)
                    .textFieldStyle(.plain).focused($focused)
                    .onSubmit { if items.count == 1 { choose(items[0].id) } }
            }.padding(Style.padding).background(Style.well.color, in: RoundedRectangle(cornerRadius: Style.buttonRadius))
        }.onAppear { focused = true }
        if !projects {
            Button { choose(nil) } label: {
                HStack {
                    Label(model.t("new"), systemImage: "plus")
                    Spacer()
                    if selected == nil { Image(systemName: "checkmark") }
                }.padding(Style.padding).contentShape(Rectangle())
            }.buttonStyle(HandHover()).foregroundStyle(Style.ice.color)
        }
        Divider()
        ScrollView {
            LazyVStack(spacing: Style.border) {
                if items.isEmpty {
                    Text(model.t("noMatch")).foregroundStyle(Style.subtle.color).padding()
                }
                ForEach(items) { item in
                    Button { choose(item.id) } label: {
                        HStack(spacing: Style.header) {
                            Image(systemName: projects ? "folder" : "bubble.left").foregroundStyle(Style.subtle.color)
                            Text(item.title).lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            if item.busy { Text(model.t("busy")).font(Style.small).foregroundStyle(Style.ice.color) }
                            if names[item.title, default: []].count > 1 {
                                Text(item.id.suffix(5)).font(Style.small).monospacedDigit().foregroundStyle(Style.subtle.color)
                            }
                            if selected == item.id { Image(systemName: "checkmark").foregroundStyle(Style.mint.color) }
                        }.padding(Style.padding).contentShape(Rectangle())
                    }.buttonStyle(HandHover()).help(item.title)
                }
            }
        }.scrollBounceBehavior(.basedOnSize)
    }
}

struct HandOptions: View {
    let model: HandSession
    private var route: HandRouting { model.route }

    var body: some View {
        if route.loading {
            Label(model.t("loading"), systemImage: Tokens.State.workingFallbackSymbol)
                .font(Style.label).foregroundStyle(Style.subtle.color)
        } else if route.failed {
            Button { route.reload() } label: {
                Label(model.t("reload"), systemImage: "arrow.clockwise")
            }.buttonStyle(.plain).foregroundStyle(Tokens.Palette.amber.color)
        } else if route.project == nil {
            Button(model.t("project")) { model.picker = .project }.buttonStyle(.plain).foregroundStyle(Style.ice.color)
        } else {
            menu(model.t("model"), route.model?.name ?? model.t("model"), "sparkles") {
                ForEach(route.models, id: \.key) { item in
                    Button { if route.modelKey != item.key { route.chooseModel(item.key) } } label: {
                        let name = item.provider + " · " + item.name
                        if route.modelKey == item.key { Label(name, systemImage: "checkmark") }
                        else { Text(name) }
                    }
                }
                if route.manual {
                    Divider()
                    Button(model.t("auto")) { route.suggest(override: true) }
                }
            }
            if let choices = route.model?.efforts, !choices.isEmpty {
                menu(model.t("effort"), route.effort.capitalized, "slider.horizontal.3") {
                    ForEach(choices, id: \.self) { level in
                        Button { route.chooseEffort(level) } label: {
                            if route.effort == level { Label(level.capitalized, systemImage: "checkmark") }
                            else { Text(level.capitalized) }
                        }
                    }
                }
            }
        }
    }

    private func menu<Content: View>(_ label: String, _ value: String, _ icon: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) {
            HStack(spacing: Style.fieldX) {
                Image(systemName: icon).foregroundStyle(Style.subtle.color)
                Text(value).font(Style.action).lineLimit(1).truncationMode(.middle)
            }.padding(.horizontal, Style.menuInset).frame(minHeight: Style.menuHeight).contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.visible)
            .accessibilityLabel(label).accessibilityValue(value).help(label + " · " + value)
    }
}

struct HandHover: ButtonStyle {
    @State private var hovered = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Style.chip.color.opacity(hovered && enabled ? 1 : 0), in: RoundedRectangle(cornerRadius: Style.hoverRadius))
            .opacity(enabled ? (configuration.isPressed ? 0.65 : 1) : 0.55)
            .onHover { hovered = $0 }
    }
}
