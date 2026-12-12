import AppKit
import SwiftUI

// D4 Итог (SPEC §4.5): a root or a whole family settled; the server batches completions within 20 s.
// Single results put facts and actions on the same baseline. Batches follow the peek layout.
// A click on the body opens the Result card. On exit the ✓ travels to the left ear (matchedGeometry in StageRoot).

struct ToastView: View {
    let transientId: String
    var namespace: Namespace.ID?

    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(Strings.self) private var strings
    @Environment(IntentBus.self) private var bus
    @Environment(\.stageAccessibility) private var a11y

    @State private var acted = false

    var body: some View {
        let items = self.items
        Group {
            if items.count == 1, let item = items.first {
                single(item)
            } else if !items.isEmpty {
                batch(Array(items.prefix(Tokens.Geometry.toastMaxItems)), total: items.count)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var items: [ToastItem] {
        guard case .toast(let items, _)? = presenter.transient(transientId)?.kind else { return [] }
        return items
    }

    private var presenting: Bool { store.snap.state.presenting }
    private var ink: CompactInk { CompactInk(increaseContrast: a11y.increaseContrast) }

    // MARK: Single

    private func single(_ item: ToastItem) -> some View {
        let project = store.family(item.familyId)?.project
        return VStack(alignment: .leading, spacing: 0) {
            NeckHeader(symbol: Tokens.State.done.symbol ?? "", color: Tokens.Palette.mint, word: strings.t("toast.done"),
                       tag: presenting ? nil : item.title.tag,
                       title: CompactCopy.title(item.title, project: project, presenting: presenting, strings: strings),
                       glyphID: CompactMetric.foldCheckID, namespace: namespace) {
                if presenting { CompactPresentingMark() }
            }
            .accessibilityElement(children: .combine)
            Text(CompactCopy.content(item.result.line, presenting: presenting, strings: strings))
                .compactStyle(Tokens.Typography.resultLine)
                .foregroundStyle(ink.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, CompactMetric.leadGap)
            bottomRow(item)
                .padding(.top, CompactMetric.leadGap)
        }
        .contentShape(Rectangle())
        .onTapGesture { open(item) }
        .accessibilityElement(children: .contain)
    }

    /// Facts bottom-left, the text buttons bottom-right; after an action (or offline) the flash takes the row.
    @ViewBuilder private func bottomRow(_ item: ToastItem) -> some View {
        if (acted && store.flash != nil) || store.flash?.key == "err.offline" {
            AlertFlashRow(fallbackKey: nil, height: CompactMetric.textButtonRow)
        } else {
            HStack(spacing: CompactMetric.actionGap) {
                Group {
                    if presenting { Color.clear } else { facts(item.result) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                textButtons(item)
            }
            .frame(height: CompactMetric.textButtonRow)
        }
    }

    private func textButtons(_ item: ToastItem) -> some View {
        let offline = CompactEnv.isStale(store)
        return HStack(spacing: 6) {
            CompactTextButton(title: strings.t("toast.open"), enabled: !offline) {
                CompactEnv.open(item.familyId, store: store, presenter: presenter)
            }
            Text("·")
                .compactStyle(Tokens.Typography.toastAction)
                .foregroundStyle(ink.tertiary)
                .accessibilityHidden(true)
            CompactTextButton(title: strings.t("toast.read"), enabled: !offline) {
                if NSEvent.modifierFlags.contains(.command) { open(item) }
                else { perform(.markRead(threadIds: threadIds(item.familyId))) }
            }
        }
        .fixedSize()
    }

    /// «за 6 мин · 3/3 · PR #412»  ❓ «В ответе есть вопрос»; the facts give way first.
    private func facts(_ result: FamilyResult) -> some View {
        let parts = Self.factParts(result, strings: strings)
        return HStack(spacing: 8) {
            if !parts.isEmpty {
                Text(parts.joined(separator: " · "))
                    .compactStyle(Tokens.Typography.mono)
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if result.hasQuestion && !presenting {
                HStack(spacing: 4) {
                    Image(systemName: Tokens.Symbol.questionInReply)
                        .font(.system(size: CompactMetric.smallGlyph, weight: .medium))
                    Text(strings.t("card.hasQuestion")).compactStyle(Tokens.Typography.meta).lineLimit(1)
                }
                .foregroundStyle(ink.primary)
                .fixedSize()
            }
        }
    }

    @MainActor
    static func factParts(_ result: FamilyResult, strings: Strings) -> [String] {
        let text = Format.facts(result.facts, lang: strings.lang)
        return text.isEmpty ? [] : [text]
    }

    // MARK: Batch

    private func batch(_ items: [ToastItem], total: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            NeckHeader(symbol: Tokens.State.done.symbol ?? "", color: Tokens.Palette.mint,
                       word: strings.t("toast.batch", ["n": total]), title: "",
                       glyphID: CompactMetric.foldCheckID, namespace: namespace) {
                if presenting { CompactPresentingMark() }
            }
            .accessibilityElement(children: .combine)
            .padding(.bottom, 2)
            if store.flash?.key == "err.offline" {
                AlertFlashRow(fallbackKey: nil, height: Tokens.Geometry.toastExtraItemHeight)
            }
            ForEach(items, id: \.familyId) { item in
                batchLine(item)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if let first = items.first { open(first) } }
        .accessibilityElement(children: .contain)
    }

    private func batchLine(_ item: ToastItem) -> some View {
        let title = CompactCopy.title(item.title, project: store.family(item.familyId)?.project,
                                      presenting: presenting, strings: strings)
        return CompactSummary(title: title, detail: CompactCopy.content(item.result.line,
                                                                        presenting: presenting, strings: strings)) {
            Circle().fill(Tokens.Palette.mint.color).frame(width: 5, height: 5)
                .accessibilityHidden(true)
        } metadata: {
            if let tag = item.title.tag, !tag.isEmpty, !presenting {
                CompactTag(tag: tag, ink: ink.tertiary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { open(item) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Actions

    private func open(_ item: ToastItem) {
        if NSEvent.modifierFlags.contains(.command) {
            CompactEnv.open(item.familyId, store: store, presenter: presenter)
            return
        }
        presenter.open(.card(.result(item.familyId)), source: .click)
    }

    /// Mark read covers the root and every member the snapshot lists (§5.4: every unread member).
    private func threadIds(_ familyId: String) -> [String] {
        [familyId] + (store.family(familyId)?.members.map(\.id) ?? [])
    }

    private func perform(_ intent: Intent) {
        acted = true
        presenter.noteAction()
        guard !CompactEnv.isStale(store) else {
            store.showFlash("err.offline", isError: true)
            return
        }
        Task { _ = await bus.send(intent, hold: nil) }
    }
}
