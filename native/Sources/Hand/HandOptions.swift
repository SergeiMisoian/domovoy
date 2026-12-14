import SwiftUI

private typealias Style = Tokens.Hand

struct HandOptions: View {
    let model: HandSession
    private var route: HandRouting { model.route }

    var body: some View {
        VStack(alignment: .leading, spacing: Style.compact) {
            HStack {
                Text(model.t("destination"))
                Spacer()
                if let hint = model.suggestedProject {
                    Button { route.chooseProject(hint.id) } label: {
                        Label(hint.name, systemImage: "sparkles").lineLimit(1)
                    }.buttonStyle(.plain).foregroundStyle(Style.mint.color)
                } else if let hint = model.suggestedThread {
                    Button { route.chooseThread(hint.id) } label: {
                        Label(hint.title, systemImage: "bubble.left").lineLimit(1)
                    }.buttonStyle(.plain).foregroundStyle(Style.mint.color)
                }
            }
            HStack(spacing: Style.compact) {
                menu(model.t("project"), route.project?.name, "folder") {
                    ForEach(route.projects) { project in
                        let duplicate = route.projects.contains { $0.id != project.id && $0.name == project.name }
                        Button(duplicate ? project.name + " · " + project.id.suffix(5) : project.name) {
                            route.chooseProject(project.id)
                        }
                    }
                }
                menu(model.t("thread"), route.thread?.title ?? model.t("new"), route.thread == nil ? "plus" : "bubble.left") {
                    Button(model.t("new")) { route.chooseThread(nil) }
                    Divider()
                    ForEach(route.threads) { thread in
                        Button(thread.title + " · " + thread.id.suffix(5) + (thread.busy ? " · " + model.t("busy") : "")) {
                            route.chooseThread(thread.id)
                        }
                    }
                }
            }
            HStack {
                Text(model.t("execution"))
                Spacer()
                if route.loading { Image(systemName: Tokens.State.workingFallbackSymbol).accessibilityLabel(model.t("loading")) }
                else if route.failed {
                    Button(model.t("reload"), action: route.reload)
                        .buttonStyle(.plain).foregroundStyle(Tokens.Palette.amber.color)
                } else if route.manual {
                    Button(model.t("auto")) { route.suggest(override: true) }.buttonStyle(.plain).foregroundStyle(Style.ice.color)
                } else if route.model != nil {
                    Label(model.t(route.thread == nil ? "hinted" : "threadModel"), systemImage: "sparkles")
                        .foregroundStyle(Style.mint.color)
                }
            }
            HStack(spacing: Style.compact) {
                menu(model.t("model"), route.model?.name, "cpu") {
                    ForEach(route.models, id: \.key) { item in
                        Button(item.provider + " · " + item.name) { route.chooseModel(item.key) }
                    }
                }.disabled(route.models.isEmpty)
                let levels = route.model?.efforts ?? []
                menu(model.t("effort"), route.effort.isEmpty ? model.t("default") : route.effort.capitalized, "slider.horizontal.3") {
                    ForEach(levels, id: \.self) { level in
                        Button(level.capitalized) { route.chooseEffort(level) }
                    }
                }.disabled(levels.isEmpty)
            }
            if let thread = route.thread {
                Text(model.t(thread.busy ? "willQueue" : "history")).foregroundStyle(Style.ice.color)
            }
        }.font(Style.label)
    }

    private func menu<Content: View>(_ label: String, _ value: String?, _ icon: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) {
            HStack(spacing: Style.compact) {
                Image(systemName: icon).foregroundStyle(Style.ice.color)
                Text(value ?? label).lineLimit(1).truncationMode(.middle)
            }
        }.menuStyle(.borderlessButton).menuIndicator(.visible)
            .padding(.horizontal, Style.gap).frame(maxWidth: .infinity, minHeight: Style.pickerHeight)
            .background(Style.chip.color, in: RoundedRectangle(cornerRadius: Style.buttonRadius))
            .accessibilityLabel(label).accessibilityValue(value ?? "").help(value ?? label)
    }
}
