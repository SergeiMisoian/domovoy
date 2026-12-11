import SwiftUI

// PLACEHOLDER VIEWS. Functional but plain: the design team replaces this file (and may keep the helpers).
// Contract with the core:
// - `NotchContentView` is the single entry point; it receives the store, the per-display `PanelModel`, the action bus
//   and the resolved `PanelLayout` (body size, notch band height, ear width).
// - The top `layout.bandHeight` points of an attached body are the notch band; its middle (`geometry.notchSize.width`)
//   is the hardware camera housing, so nothing may be drawn there.
// - Views ask for presentation changes with `panel.send(...)` and run server actions with `actions.*`.
// - In `--render` (`notchRenderMode`), avoid AppKit-backed controls: use `ScrollIfLive` and `NotchTextField`.

// MARK: - Palette

enum Palette {
    static let amber = Color(red: 1.0, green: 0.72, blue: 0.26)
    static let coral = Color(red: 1.0, green: 0.43, blue: 0.38)
    static let mint = Color(red: 0.46, green: 0.9, blue: 0.68)
    static let working = Color.white.opacity(0.68)
    static let quiet = Color.white.opacity(0.42)
    static let secondary = Color.white.opacity(0.58)
    static let tertiary = Color.white.opacity(0.38)
    static let surface = Color.white.opacity(0.07)
    static let separator = Color.white.opacity(0.09)

    static func color(_ state: RowState) -> Color {
        switch state {
        case .needs: return amber
        case .error: return coral
        case .done: return mint
        case .running: return working
        case .queued, .idle, .unknown: return quiet
        }
    }

    static func symbol(_ state: RowState, kind: InteractionKind? = nil) -> String {
        switch state {
        case .needs:
            switch kind {
            case .question: return "questionmark.circle.fill"
            case .plan: return "list.bullet.clipboard.fill"
            default: return "hand.raised.fill"
            }
        case .error: return "exclamationmark.triangle.fill"
        case .done: return "checkmark.circle.fill"
        case .running: return "circle.dotted.circle"
        case .queued: return "clock"
        case .idle, .unknown: return "moon.zzz"
        }
    }

    static func state(for alert: AlertKind) -> RowState {
        switch alert {
        case .needs: return .needs
        case .error: return .error
        case .done: return .done
        case .unknown: return .idle
        }
    }
}

// MARK: - Entry point

struct NotchContentView: View {
    let store: AppStore
    let panel: PanelModel
    let actions: NotchActions
    let layout: PanelLayout

    var body: some View {
        ZStack(alignment: .top) {
            switch layout.presentation {
            case .hidden:
                Color.clear
            case .compact:
                CompactEarsView(store: store, panel: panel, layout: layout)
            case .peek:
                PeekView(store: store, panel: panel, layout: layout)
            case .alert:
                AlertStripView(store: store, panel: panel, actions: actions, layout: layout)
            case .expanded:
                if let id = panel.selectedInteractionId, let interaction = store.interactions[id] {
                    InteractionCardView(store: store, panel: panel, actions: actions, layout: layout,
                                        interaction: interaction)
                        .id(interaction.id)
                } else {
                    ExpandedListView(store: store, panel: panel, actions: actions, layout: layout)
                }
            }
            if let flash = store.flash, layout.presentation == .expanded || layout.presentation == .alert {
                FlashBadge(flash: flash)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 8)
            }
        }
        .foregroundStyle(Color.white)
        .font(.system(size: 12))
    }
}

// MARK: - Band (notch row)

/// The notch row: leading zone · hardware gap · trailing zone. On floating capsules there is no gap.
struct BandView<Leading: View, Trailing: View>: View {
    let layout: PanelLayout
    let geometry: NotchGeometry
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        let gap = layout.style == .attached ? geometry.notchSize.width : 8
        let side = max(0, (layout.bodySize.width - gap) / 2)
        HStack(spacing: 0) {
            leading
                .padding(.leading, layout.presentation == .compact ? 4 : 14)
                .frame(width: side, alignment: .leading)
            Color.clear.frame(width: gap)
            trailing
                .padding(.trailing, layout.presentation == .compact ? 4 : 14)
                .frame(width: side, alignment: .trailing)
        }
        .frame(height: layout.bandHeight)
    }
}

struct StateGlyph: View {
    var state: RowState
    var kind: InteractionKind? = nil
    var size: CGFloat = 13
    var dimmed = false

    var body: some View {
        Image(systemName: Palette.symbol(state, kind: kind))
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(Palette.color(state))
            .opacity(dimmed ? 0.4 : 1)
    }
}

// MARK: - Compact

struct CompactEarsView: View {
    let store: AppStore
    let panel: PanelModel
    let layout: PanelLayout

    var body: some View {
        let ears = store.ears
        let offline = store.hasSnapshot && !store.connection.isConnected
        Group {
            if layout.style == .floating {
                HStack(spacing: 6) {
                    if let ears {
                        StateGlyph(state: ears.state, kind: ears.interactionKind, size: 12, dimmed: offline)
                        Text("\(ears.count)").font(.system(size: 12, weight: .semibold).monospacedDigit())
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                BandView(layout: layout, geometry: panel.geometry) {
                    if let ears {
                        StateGlyph(state: ears.state, kind: ears.interactionKind, size: 13, dimmed: offline)
                    }
                } trailing: {
                    if let ears {
                        Text("\(ears.count)")
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(ears.state == .running ? Palette.working : Palette.color(ears.state))
                            .opacity(offline ? 0.4 : 1)
                    }
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { panel.send(.expand(.click)) }
    }
}

// MARK: - Peek

struct PeekView: View {
    let store: AppStore
    let panel: PanelModel
    let layout: PanelLayout

    var body: some View {
        let loc = Loc(lang: store.settings.language)
        let rows = Array(store.groups.filter { $0.state != .idle && $0.state != .unknown }
            .prefix(NotchMetrics.standard.peekMaxRows))
        VStack(spacing: 0) {
            BandView(layout: layout, geometry: panel.geometry) {
                if let ears = store.ears {
                    HStack(spacing: 5) {
                        StateGlyph(state: ears.state, kind: ears.interactionKind, size: 11)
                        Text(loc.stateSummary(ears.state, ears.count)).font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                }
            } trailing: {
                ConnectionHint(store: store, loc: loc)
            }
            VStack(spacing: 0) {
                if rows.isEmpty {
                    Text(loc.allClear).foregroundStyle(Palette.secondary)
                        .frame(maxWidth: .infinity, minHeight: NotchMetrics.standard.peekRowHeight)
                }
                ForEach(rows) { group in
                    PeekRow(group: group, store: store, loc: loc, now: panel.now)
                        .frame(height: NotchMetrics.standard.peekRowHeight)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { panel.send(.expand(.click)) }
    }
}

struct PeekRow: View {
    let group: RowGroup
    let store: AppStore
    let loc: Loc
    let now: Date

    var body: some View {
        HStack(spacing: 8) {
            StateGlyph(state: group.state, kind: group.interactions.first?.kind, size: 11)
                .frame(width: 16)
            Text(group.root.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                .frame(maxWidth: 230, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Text(StatusText.line(for: group, store: store, loc: loc))
                .foregroundStyle(Palette.secondary).lineLimit(1)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            Text(loc.age(since: group.latestAttentionAt, now: now))
                .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Palette.tertiary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

// MARK: - Alert strip

struct AlertStripView: View {
    let store: AppStore
    let panel: PanelModel
    let actions: NotchActions
    let layout: PanelLayout

    var body: some View {
        let loc = Loc(lang: store.settings.language)
        if let item = store.alerts.current {
            let event = item.event
            let state = Palette.state(for: event.kind)
            let interaction = event.interactionId.flatMap { store.interactions[$0] }
            VStack(alignment: .leading, spacing: 0) {
                BandView(layout: layout, geometry: panel.geometry) {
                    StateGlyph(state: state, kind: interaction?.kind, size: 12)
                } trailing: {
                    if !store.alerts.waiting.isEmpty {
                        Text("+\(store.alerts.waiting.count)").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        if let tag = store.threads[event.threadId]?.tag { TagChip(tag: tag) }
                        Text(event.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(loc.age(since: event.at, now: panel.now)).font(.system(size: 10.5))
                            .foregroundStyle(Palette.tertiary)
                    }
                    if let body = event.body, !body.isEmpty {
                        Text(body).foregroundStyle(Palette.secondary).lineLimit(1)
                    }
                    AlertActionRow(event: event, interaction: interaction, store: store, panel: panel,
                                   actions: actions, loc: loc)
                        .padding(.top, 5)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if event.kind == .needs, let id = event.interactionId {
                    panel.send(.selectInteraction(id))
                } else {
                    Task { await actions.open(event.threadId) }
                }
            }
        }
    }
}

struct AlertActionRow: View {
    let event: AlertEvent
    let interaction: NotchInteraction?
    let store: AppStore
    let panel: PanelModel
    let actions: NotchActions
    let loc: Loc

    var body: some View {
        HStack(spacing: 6) {
            switch AlertActions.forAlert(event, store: store) {
            case .none:
                EmptyView()
            case .options(let question):
                if let interaction {
                    ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                        Button("\(index + 1)  \(option.label)") {
                            Task { await actions.answer(interaction, question: question, option: option) }
                        }
                        .buttonStyle(PillButtonStyle(kind: .secondary))
                    }
                }
            case .decisions(let decisions):
                if let interaction {
                    Spacer(minLength: 0)
                    ForEach(decisions, id: \.self) { decision in
                        Button(loc.decision(decision, kind: interaction.kind)) {
                            Task { await actions.approve(interaction, decision) }
                        }
                        .buttonStyle(PillButtonStyle(kind: decision == .deny ? .secondary : .primary))
                    }
                }
            case .openOnly:
                Spacer(minLength: 0)
                Button(loc.open) { Task { await actions.open(event.threadId) } }
                    .buttonStyle(PillButtonStyle(kind: .secondary))
            case .retryOpen:
                Spacer(minLength: 0)
                Button(loc.retry) { Task { await actions.retry(event.threadId) } }
                    .buttonStyle(PillButtonStyle(kind: .secondary))
                Button(loc.open) { Task { await actions.open(event.threadId) } }
                    .buttonStyle(PillButtonStyle(kind: .primary))
            }
        }
    }
}

// MARK: - Expanded list

struct ExpandedListView: View {
    let store: AppStore
    let panel: PanelModel
    let actions: NotchActions
    let layout: PanelLayout

    var body: some View {
        let loc = Loc(lang: store.settings.language)
        let counts = store.familyCounts
        let groups = store.visibleGroups()
        VStack(spacing: 0) {
            BandView(layout: layout, geometry: panel.geometry) {
                if let ears = store.ears {
                    HStack(spacing: 5) {
                        StateGlyph(state: ears.state, kind: ears.interactionKind, size: 11)
                        Text(loc.stateSummary(ears.state, ears.count))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Palette.color(ears.state))
                            .lineLimit(1)
                    }
                } else {
                    Text(Brand.productName).font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Palette.secondary)
                }
            } trailing: {
                ConnectionHint(store: store, loc: loc, fallback: counts.running > 0
                               ? loc.stateSummary(.running, counts.running) : nil)
            }
            HStack(spacing: 6) {
                ForEach([RowState.needs, .error, .done, .running, .queued], id: \.self) { state in
                    let n = counts.count(for: state)
                    if n > 0 { CountChip(state: state, count: n, loc: loc) }
                }
                Spacer(minLength: 0)
                if store.groups.count > groups.count {
                    Text("\(groups.count)/\(store.groups.count)").font(.system(size: 10.5))
                        .foregroundStyle(Palette.tertiary)
                }
            }
            .padding(.horizontal, 16)
            .frame(height: NotchMetrics.standard.headerHeight)

            ScrollIfLive {
                if groups.isEmpty {
                    Text(loc.allClear).foregroundStyle(Palette.secondary).frame(maxWidth: .infinity).padding(.top, 12)
                }
                ForEach(groups) { group in
                    GroupRowView(group: group, store: store, panel: panel, actions: actions, loc: loc)
                    Rectangle().fill(Palette.separator).frame(height: 0.5).padding(.leading, 40)
                }
            }
            .padding(.horizontal, 8)

            UsageFooter(store: store, loc: loc)
                .frame(height: NotchMetrics.standard.footerHeight)
                .padding(.horizontal, 16)
        }
    }
}

struct GroupRowView: View {
    let group: RowGroup
    let store: AppStore
    let panel: PanelModel
    let actions: NotchActions
    let loc: Loc

    var body: some View {
        let root = group.root
        HStack(alignment: .top, spacing: 10) {
            StateGlyph(state: group.state, kind: group.interactions.first?.kind, size: 13)
                .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let tag = root.tag { TagChip(tag: tag) }
                    Text(root.title).font(.system(size: 12.5, weight: .semibold)).lineLimit(2)
                    Spacer(minLength: 4)
                    Text(loc.age(since: group.latestAttentionAt, now: panel.now))
                        .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Palette.tertiary)
                        .lineLimit(1)
                        .fixedSize()
                }
                HStack(spacing: 6) {
                    Text(StatusText.line(for: group, store: store, loc: loc))
                        .foregroundStyle(group.state.isAttention ? Palette.color(group.state) : Palette.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let project = root.projectName {
                        Text(project).font(.system(size: 10.5)).foregroundStyle(Palette.tertiary).lineLimit(1)
                    }
                }
                if group.rollup.total > 0 {
                    Text(loc.rollup(group.rollup)).font(.system(size: 10.5)).foregroundStyle(Palette.secondary)
                }
                ForEach(group.children.prefix(NotchMetrics.standard.maxChildLinesPerRow)) { child in
                    ChildLine(child: child, rootDepth: root.depth, loc: loc)
                }
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            if let interaction = group.interactions.first {
                panel.send(.selectInteraction(interaction.id))
            } else {
                Task { await actions.open(group.focusThreadId) }
            }
        }
        .contextMenu {
            Button(loc.open) { Task { await actions.open(root.id) } }
            if root.unread { Button(loc.t("Отметить прочитанным", "Mark read")) { Task { await actions.markRead(root.id) } } }
            if group.state == .running { Button(loc.t("Остановить", "Stop")) { Task { await actions.stop(group.focusThreadId) } } }
            if group.state == .error { Button(loc.retry) { Task { await actions.retry(group.focusThreadId) } } }
            Button(loc.t("В архив", "Archive")) { Task { await actions.archive(root.id) } }
        }
    }
}

struct ChildLine: View {
    let child: NotchThread
    let rootDepth: Int
    let loc: Loc

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(Palette.color(child.state)).frame(width: 5, height: 5)
            Text(child.title).lineLimit(1).foregroundStyle(Palette.secondary)
            if let doing = child.nowDoing, child.state == .running {
                Text("· \(loc.activityVerb(doing.kind))").foregroundStyle(Palette.tertiary).lineLimit(1)
            }
        }
        .font(.system(size: 11))
        .padding(.leading, CGFloat(max(0, child.depth - rootDepth - 1)) * 12)
        .frame(height: NotchMetrics.standard.childLineHeight - 4)
    }
}

// MARK: - Request card

struct InteractionCardView: View {
    let store: AppStore
    let panel: PanelModel
    let actions: NotchActions
    let layout: PanelLayout
    let interaction: NotchInteraction

    @State private var selections: [String: Set<String>] = [:]
    @State private var freeText: [String: String] = [:]
    @State private var feedback = ""

    var body: some View {
        let loc = Loc(lang: store.settings.language)
        let thread = store.threads[interaction.threadId]
        VStack(alignment: .leading, spacing: 0) {
            BandView(layout: layout, geometry: panel.geometry) {
                Button("‹ \(loc.back)") { panel.send(.selectInteraction(nil)) }
                    .buttonStyle(PillButtonStyle(kind: .ghost))
            } trailing: {
                Button("\(loc.open) ↗") { Task { await actions.open(interaction.threadId) } }
                    .buttonStyle(PillButtonStyle(kind: .ghost))
            }
            HStack(spacing: 6) {
                StateGlyph(state: .needs, kind: interaction.kind, size: 12)
                Text(loc.interactionKind(interaction.kind)).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.amber)
                if let thread {
                    Text("· \(thread.title)").foregroundStyle(Palette.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(height: NotchMetrics.standard.headerHeight)

            ScrollIfLive {
                VStack(alignment: .leading, spacing: 8) {
                    if !interaction.title.isEmpty {
                        Text(interaction.title).font(.system(size: 13, weight: .semibold)).lineLimit(3)
                    }
                    if let reason = interaction.reason, !reason.isEmpty {
                        Text(reason).foregroundStyle(Palette.secondary).lineLimit(4)
                    }
                    cardBody(loc: loc)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }

            actionBar(loc: loc)
                .padding(.horizontal, 16)
                .frame(height: NotchMetrics.standard.footerHeight + 12)
        }
    }

    @ViewBuilder
    private func cardBody(loc: Loc) -> some View {
        switch interaction.kind {
        case .question:
            ForEach(interaction.questions) { question in
                QuestionBlock(question: question, selection: binding(for: question.id),
                              freeText: textBinding(for: question.id), loc: loc) { option in
                    if interaction.questions.count == 1 && !question.multiSelect {
                        Task { await actions.answer(interaction, question: question, option: option) }
                    }
                }
            }
        case .plan:
            if let plan = interaction.plan {
                MonoBox(text: plan, markdown: true, maxLines: 40)
            }
            NotchTextField(placeholder: loc.feedbackPlaceholder, text: $feedback) {
                Task { await actions.denyWithMessage(interaction, message: feedback) }
            }
        case .fileChange:
            ForEach(Array(interaction.files.enumerated()), id: \.offset) { _, file in
                HStack(spacing: 6) {
                    Text(file.kind.rawValue.uppercased()).font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Palette.tertiary)
                    Text(file.movePath.map { "\(file.path) → \($0)" } ?? file.path)
                        .font(.system(size: 11, design: .monospaced)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("+\(file.additions)").foregroundStyle(Palette.mint).font(.system(size: 10.5).monospacedDigit())
                    Text("−\(file.deletions)").foregroundStyle(Palette.coral).font(.system(size: 10.5).monospacedDigit())
                }
            }
            if let diff = interaction.files.first(where: { $0.diff != nil })?.diff {
                DiffView(diff: diff, maxLines: 60)
            }
        case .command:
            if let command = interaction.command { MonoBox(text: command, markdown: false, maxLines: 12) }
            if let cwd = interaction.cwd {
                Text(cwd).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Palette.tertiary)
            }
        case .permission:
            if let grant = interaction.grant { GrantSummary(grant: grant, loc: loc) }
            if let command = interaction.command { MonoBox(text: command, markdown: false, maxLines: 6) }
        case .tool, .other:
            if let command = interaction.command { MonoBox(text: command, markdown: false, maxLines: 8) }
        }
    }

    @ViewBuilder
    private func actionBar(loc: Loc) -> some View {
        HStack(spacing: 8) {
            if interaction.isQuestion {
                Spacer(minLength: 0)
                let needsSubmit = interaction.questions.count > 1 || interaction.questions.contains { $0.multiSelect }
                    || interaction.questions.contains { $0.allowFreeText }
                if needsSubmit {
                    Button(loc.submit) { Task { await actions.answer(interaction, answers: collectedAnswers()) } }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                }
            } else {
                if interaction.kind == .plan && !feedback.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button(loc.t("Отправить отзыв", "Send feedback")) {
                        Task { await actions.denyWithMessage(interaction, message: feedback) }
                    }
                    .buttonStyle(PillButtonStyle(kind: .secondary))
                }
                Spacer(minLength: 0)
                if interaction.knownDecisions.isEmpty {
                    Button("\(loc.open) ↗") { Task { await actions.open(interaction.threadId) } }
                        .buttonStyle(PillButtonStyle(kind: .primary))
                }
                ForEach(interaction.displayDecisions, id: \.self) { decision in
                    Button(loc.decision(decision, kind: interaction.kind)) {
                        Task { await actions.approve(interaction, decision) }
                    }
                    .buttonStyle(PillButtonStyle(kind: decision == .deny ? .secondary : .primary))
                }
            }
        }
    }

    private func binding(for id: String) -> Binding<Set<String>> {
        Binding(get: { selections[id] ?? [] }, set: { selections[id] = $0 })
    }

    private func textBinding(for id: String) -> Binding<String> {
        Binding(get: { freeText[id] ?? "" }, set: { freeText[id] = $0 })
    }

    private func collectedAnswers() -> [String: QuestionAnswer] {
        var out: [String: QuestionAnswer] = [:]
        for q in interaction.questions {
            let text = (freeText[q.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let selected = Array(selections[q.id] ?? [])
            if selected.isEmpty && text.isEmpty { continue }
            out[q.id] = QuestionAnswer(selected: q.options.map(\.value).filter(selected.contains),
                                       freeText: text.isEmpty ? nil : text)
        }
        return out
    }
}

struct QuestionBlock: View {
    let question: Question
    @Binding var selection: Set<String>
    @Binding var freeText: String
    let loc: Loc
    var onPick: (QuestionOption) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(question.prompt).font(.system(size: 12.5, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(question.options.enumerated()), id: \.offset) { index, option in
                let picked = selection.contains(option.value)
                Button {
                    if question.multiSelect {
                        if picked { selection.remove(option.value) } else { selection.insert(option.value) }
                    } else {
                        selection = [option.value]
                        onPick(option)
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1)").font(.system(size: 10.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(Palette.tertiary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(option.label).font(.system(size: 12, weight: .medium))
                            if let d = option.description {
                                Text(d).font(.system(size: 10.5)).foregroundStyle(Palette.secondary).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 0)
                        if picked { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)) }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(picked ? Color.white.opacity(0.16) : Palette.surface))
                }
                .buttonStyle(.plain)
            }
            if question.allowFreeText {
                NotchTextField(placeholder: loc.otherAnswer, text: $freeText) {}
            }
        }
    }
}

struct GrantSummary: View {
    let grant: PermissionGrantSummary
    let loc: Loc

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(grant.read, id: \.self) { path in line(loc.t("чтение", "read"), path) }
            ForEach(grant.write, id: \.self) { path in line(loc.t("запись", "write"), path) }
            if grant.network == true { line(loc.t("сеть", "network"), loc.t("доступ в интернет", "internet access")) }
        }
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.tertiary).frame(width: 52, alignment: .leading)
            Text(value).font(.system(size: 11, design: .monospaced)).lineLimit(1)
        }
    }
}

// MARK: - Small pieces

enum StatusText {
    @MainActor
    static func line(for group: RowGroup, store: AppStore, loc: Loc) -> String {
        let thread = group.focusThread
        let prefix = thread.id == group.root.id ? "" : "↳ \(thread.title): "
        switch group.state {
        case .needs:
            guard let interaction = group.interactions.first else { return prefix + loc.stateTitle(.needs) }
            switch interaction.kind {
            case .question: return prefix + (interaction.questions.first?.prompt ?? interaction.title)
            case .plan: return prefix + loc.t("План готов к проверке", "Plan ready for review")
            case .command: return prefix + (interaction.command ?? interaction.title)
            default: return prefix + interaction.title
            }
        case .error:
            return prefix + (thread.error ?? loc.t("Ход прервался", "Turn failed"))
        case .done:
            return prefix + (thread.preview ?? loc.stateTitle(.done))
        case .running:
            if let doing = thread.nowDoing {
                return prefix + "\(loc.activityVerb(doing.kind)) \(doing.subject)"
            }
            if thread.background.total > 0 { return prefix + loc.t("Фоновая работа", "Background work") }
            return prefix + loc.stateTitle(.running)
        case .queued:
            return prefix + loc.stateTitle(.queued)
        case .idle, .unknown:
            return thread.projectName ?? loc.stateTitle(.idle)
        }
    }
}

struct TagChip: View {
    let tag: String
    var body: some View {
        Text(tag).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(Palette.secondary)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(Palette.surface))
            .fixedSize()
    }
}

struct CountChip: View {
    let state: RowState
    let count: Int
    let loc: Loc
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(Palette.color(state)).frame(width: 6, height: 6)
            Text(loc.stateSummary(state, count)).font(.system(size: 10.5, weight: .medium))
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Capsule().fill(Palette.surface))
    }
}

struct ConnectionHint: View {
    let store: AppStore
    let loc: Loc
    var fallback: String? = nil

    var body: some View {
        if store.hasSnapshot && !store.connection.isConnected {
            Label(loc.reconnecting, systemImage: "bolt.horizontal.circle").labelStyle(.titleAndIcon)
                .font(.system(size: 10.5)).foregroundStyle(Palette.tertiary).lineLimit(1)
        } else if !store.live {
            Label(loc.offline, systemImage: "wifi.slash").font(.system(size: 10.5))
                .foregroundStyle(Palette.tertiary).lineLimit(1)
        } else if let fallback {
            Text(fallback).font(.system(size: 11)).foregroundStyle(Palette.secondary).lineLimit(1)
        }
    }
}

struct UsageFooter: View {
    let store: AppStore
    let loc: Loc
    var body: some View {
        HStack(spacing: 10) {
            ForEach(Array(store.usage.prefix(3).enumerated()), id: \.offset) { _, window in
                HStack(spacing: 4) {
                    Text("\(window.provider) \(window.label)").foregroundStyle(Palette.tertiary)
                    Text("\(Int(window.usedPercent.rounded()))%")
                        .foregroundStyle(window.usedPercent >= 85 ? Palette.amber : Palette.secondary)
                        .monospacedDigit()
                }
                .font(.system(size: 10.5))
            }
            Spacer(minLength: 0)
            if case .registered(let spec) = HotKeyCenter.shared.status {
                Text(spec.display).font(.system(size: 10.5)).foregroundStyle(Palette.tertiary)
            }
        }
    }
}

struct FlashBadge: View {
    let flash: Flash
    var body: some View {
        Text(flash.text).font(.system(size: 11.5, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(flash.isError ? Palette.coral.opacity(0.9) : Color.white.opacity(0.18)))
            .lineLimit(2)
    }
}

struct MonoBox: View {
    let text: String
    let markdown: Bool
    let maxLines: Int

    var body: some View {
        Group {
            if markdown, let attributed = try? AttributedString(
                markdown: Self.boldHeadings(text), options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                Text(attributed).font(.system(size: 11.5))
            } else {
                Text(text).font(.system(size: 11, design: .monospaced))
            }
        }
        .lineLimit(maxLines)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.surface))
    }
}

extension MonoBox {
    /// Inline-only markdown keeps line breaks but shows "## " literally: turn headings into bold lines.
    static func boldHeadings(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            let trimmed = line.drop { $0 == " " }
            guard trimmed.hasPrefix("#") else { return String(line) }
            let title = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
            return title.isEmpty ? "" : "**\(title)**"
        }.joined(separator: "\n")
    }
}

struct DiffView: View {
    let diff: String
    let maxLines: Int

    var body: some View {
        let lines = diff.split(separator: "\n", omittingEmptySubsequences: false).prefix(maxLines)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(String(line.prefix(160)))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(color(for: line))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(background(for: line))
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.04)))
    }

    private func color(for line: Substring) -> Color {
        if line.hasPrefix("+++") || line.hasPrefix("---") { return Palette.tertiary }
        if line.hasPrefix("+") { return Palette.mint }
        if line.hasPrefix("-") { return Palette.coral }
        if line.hasPrefix("@@") { return Color(red: 0.55, green: 0.7, blue: 1) }
        return Palette.secondary
    }

    private func background(for line: Substring) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") { return Palette.mint.opacity(0.08) }
        if line.hasPrefix("-") && !line.hasPrefix("---") { return Palette.coral.opacity(0.08) }
        return .clear
    }
}

/// Pure-SwiftUI pill button (renders offscreen too).
struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, ghost }
    var kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, kind == .ghost ? 6 : 11)
            .padding(.vertical, 4)
            .foregroundStyle(kind == .primary ? Color.black : Color.white)
            .background(Capsule().fill(fill.opacity(configuration.isPressed ? 0.7 : 1)))
            .contentShape(Capsule())
    }

    private var fill: Color {
        switch kind {
        case .primary: return Color.white.opacity(0.92)
        case .secondary: return Color.white.opacity(0.14)
        case .ghost: return Color.clear
        }
    }
}

/// ScrollView live; a clipped stack in --render (ImageRenderer cannot draw NSScrollView content).
struct ScrollIfLive<Content: View>: View {
    @Environment(\.notchRenderMode) private var renderMode
    @ViewBuilder var content: Content

    var body: some View {
        if renderMode {
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) { content }
            }
        }
    }
}

/// TextField live; a static look-alike in --render.
struct NotchTextField: View {
    let placeholder: String
    @Binding var text: String
    var onSubmit: () -> Void
    @Environment(\.notchRenderMode) private var renderMode

    var body: some View {
        Group {
            if renderMode {
                Text(text.isEmpty ? placeholder : text)
                    .foregroundStyle(text.isEmpty ? Palette.tertiary : Color.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .onSubmit(onSubmit)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Palette.surface))
    }
}
