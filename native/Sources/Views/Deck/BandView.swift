import SwiftUI

// The band (§4.7.1; WP-6): the M-tall strip of the panel / card beside the camera. Left of the notch, the «вам»
// summary («? 2 ждут вас», or the dozing mark and «Всё спокойно»), replaced for 1.2 s by an action's flash
// («Ответ отправлен», «Отправляется… ⌘Z — отменить»). Right of the notch, «3 в работе» with the static ring, the
// quiet moon, the presenting eye, then the `⋯` menu. Without a notch (capsule mode) the band is an inline row.

struct BandView: View {
    let model: DeckModel
    let text: DeckText
    let width: CGFloat
    let notchWidth: CGFloat
    let height: CGFloat

    private var store: Store { model.store }

    var body: some View {
        let side = max(0, (width - notchWidth) / 2)
        HStack(spacing: 0) {
            left
                .padding(.leading, Tokens.Space.panelInset)
                .padding(.trailing, DeckMetrics.bandNotchGap)
                .frame(width: side, height: height, alignment: .trailing)
            Color.clear.frame(width: notchWidth, height: height)
            right
                .padding(.leading, DeckMetrics.bandNotchGap)
                .padding(.trailing, Tokens.Space.panelInset - 4)
                .frame(width: side, height: height, alignment: .leading)
        }
        .frame(width: width, height: height)
    }

    // MARK: Left: «вам»

    @ViewBuilder private var left: some View {
        if let flash = store.flash {
            Text(verbatim: text.presenting && flash.isError ? text.t("row.hidden") : text.t(flash.key, flash.args))
                .font(Tokens.Typography.bandLabel.font)
                .foregroundStyle(flash.isError ? DeckColor.coral : DeckColor.primary)
                .lineLimit(1)
                .minimumScaleFactor(Tokens.Typography.minimumSize / Tokens.Typography.bandLabel.size)
                .transition(.opacity)
        } else {
            summary
        }
    }

    @ViewBuilder private var summary: some View {
        let counts = store.snap.counts
        HStack(spacing: 6) {
            if counts.requests > 0 {
                Image(systemName: Tokens.State.request(oldestKind).symbol ?? "questionmark.circle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(DeckColor.amber)
                label(text.t("band.needs", ["n": counts.requests]), DeckColor.amber)
            } else if counts.failed > 0 {
                Image(systemName: Tokens.State.failed.symbol ?? "")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(DeckColor.coral)
                label(text.t("band.failed", ["n": counts.failed]), DeckColor.coral)
            } else if counts.done > 0 {
                Image(systemName: Tokens.State.done.symbol ?? "")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(DeckColor.mint)
                label(text.t("band.done", ["n": counts.done]), text.ink.secondary)
            } else {
                DomovoyMark(mood: .dozing, dim: true, size: 14)
                label(text.t("band.calm"), text.ink.tertiary)
            }
        }
    }

    private var oldestKind: RequestKind {
        if case .needs(let glyph, _) = store.snap.ears.left { return glyph }
        return model.pendingRequests.first?.kind ?? .question
    }

    private func label(_ string: String, _ color: Color) -> some View {
        Text(verbatim: string)
            .font(Tokens.Typography.bandLabel.font)
            .foregroundStyle(color)
            .lineLimit(1)
            .contentTransition(.numericText())
    }

    // MARK: Right: «работа», moon, eye, ⋯

    private var right: some View {
        HStack(spacing: 6) {
            switch store.snap.ears.right {
            case .work(let count, let progress):
                FamilyRing(progress: progress ?? 0.3, size: Tokens.Geometry.ringSize, stroke: Tokens.Geometry.ringStroke)
                label(text.t("band.working", ["n": count]), text.ink.secondary)
            case .stalled(let count):
                Image(systemName: Tokens.State.stalled.symbol ?? "hourglass")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DeckColor.work)
                label(text.t("band.working", ["n": count]) + " · " + text.t("band.stalled"), text.ink.secondary)
            case .none:
                if store.snap.counts.working > 0 {
                    FamilyRing(progress: 0.3, size: Tokens.Geometry.ringSize, stroke: Tokens.Geometry.ringStroke)
                    label(text.t("band.working", ["n": store.snap.counts.working]), text.ink.secondary)
                }
            }
            if store.snap.ears.quiet || store.snap.state.isQuiet(at: text.now) {
                Image(systemName: Tokens.State.quiet.symbol ?? "moon.fill")
                    .font(.system(size: Tokens.Geometry.moonSize))
                    .foregroundStyle(Tokens.Palette.quietMoon.color)
            }
            if store.snap.state.presenting {
                Image(systemName: Tokens.Symbol.presenting)
                    .font(.system(size: 9))
                    .foregroundStyle(text.ink.tertiary)
            }
            if model.presenter.pinned {
                Image(systemName: Tokens.Symbol.pin)
                    .font(.system(size: 9))
                    .foregroundStyle(text.ink.tertiary)
            }
            Spacer(minLength: 4)
            DeckMenu(model: model, text: text)
        }
    }
}

/// The `⋯` menu: Тишина ▸ (на 1 час · до утра · выключить) · Режим показа · Не закрывать · Пересобрать помощник ·
/// Журнал · Открыть bb. Offscreen it is drawn as the glyph only (menus are AppKit-backed).
struct DeckMenu: View {
    let model: DeckModel
    let text: DeckText

    var body: some View {
        if DeckEnv.isOffscreen {
            glyph
        } else {
            Menu {
                Menu(text.t("menu.quiet")) {
                    Button(text.t("quiet.hour")) { model.send(.quiet(until: .oneHour)) }
                    Button(text.t("quiet.morning")) { model.send(.quiet(until: .morning)) }
                    Button(text.t("quiet.off")) { model.send(.quiet(until: .off)) }
                }
                Toggle(text.t("menu.present"), isOn: Binding(
                    get: { model.store.snap.state.presenting },
                    set: { model.send(.presenting(on: $0)) }))
                Toggle(text.t("menu.pin"), isOn: Binding(
                    get: { model.presenter.pinned },
                    set: { on in
                        model.presenter.pinned = on
                        model.send(.pin(on: on))
                    }))
                Divider()
                Picker(text.t("menu.character"), selection: Binding(
                    get: { model.store.character }, set: { model.store.character = $0 })) {
                    ForEach(IslandCharacter.allCases, id: \.self) { character in
                        Text(text.t(character.titleKey)).tag(character)
                    }
                }
                .pickerStyle(.menu)
                Divider()
                Button(text.t("menu.rebuild")) { model.rebuildHelper() }
                    .disabled(model.bbCLI == nil || model.offline)
                Button(text.t("menu.log")) { model.showLog() }
                Divider()
                Button(text.t("menu.openBb")) { model.activateBb() }
            } label: {
                glyph
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private var glyph: some View {
        Image(systemName: Tokens.Symbol.menu)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(text.ink.secondary)
            .frame(width: 22, height: 18)
            .contentShape(Rectangle())
    }
}
