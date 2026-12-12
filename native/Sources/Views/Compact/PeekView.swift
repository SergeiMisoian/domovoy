import AppKit
import SwiftUI

// D5 Взгляд (§4.6). Up to three rows, ordered by store.peekRows().
// The title shares its baseline with the age; the second line is reserved for the status.
// Footer while the fuel line is lit: «Лимит Codex: неделя 91 % · сброс 17 дек.» (plus «Тишина до 09:00» in quiet).
// The strip under the pointer always gets a named row, even outside the first three or the ranked root window.
// The peek never opens bb, never marks read, never takes focus; clicks: a request / failure / done row → its card,
// a running row or the background → the panel with that row selected; ⌘-click → open in bb. The shell reports the
// peek's viewport (StageCoordinator).

struct PeekView: View {
    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(Strings.self) private var strings
    @Environment(\.stageAccessibility) private var a11y
    @Environment(\.displayScale) private var displayScale

    @Environment(\.viewportReporter) private var viewport

    var body: some View {
        let pointed = presenter.pointedID.flatMap(store.signal.strip)
        let peek = Self.rows(store.peekRows(), keeping: pointed, store: store)
        let ink = CompactInk(increaseContrast: a11y.increaseContrast)
        let now = CompactEnv.now(store)
        VStack(alignment: .leading, spacing: 0) {
            if store.flash?.key == "err.offline" {
                AlertFlashRow(fallbackKey: nil, height: Tokens.Geometry.peekFuelFooter)
                    .padding(.horizontal, CompactMetric.peekRowPadding)
            } else if CompactEnv.isStale(store) {
                offlineBanner(ink)
            }
            if peek.rows.isEmpty { calm(ink) }
            ForEach(Array(peek.rows.enumerated()), id: \.element.id) { offset, row in
                PeekRowView(row: row, now: now, pointed: row.id == pointed?.rowID,
                            onTap: { tap(row) }, onOpen: { tap(row, command: true) })
                    .modifier(PeekStagger(index: offset, reduceMotion: CompactEnv.reduceMotion(a11y, presenter)
                                            || a11y.lowPower))
            }
            if peek.more > 0 {
                Text(strings.t("peek.more", ["n": peek.more]))
                    .compactStyle(Tokens.Typography.meta)
                    .foregroundStyle(ink.tertiary)
                    .lineLimit(1)
                    .padding(.leading, CompactMetric.peekRowPadding + CompactMetric.textColumn)
                    .frame(height: CompactMetric.peekMoreHeight)
            }
            footer(ink, now: now)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { presenter.open(.panel(lane: .all, selection: nil), source: .click) }
        .onChange(of: peek.rows, initial: true) { _, rows in
            viewport?.report(surface: .peek, familyIds: rows.map { row in
                switch row {
                case .request(let request): return request.familyId
                case .family(let family): return family.id
                }
            })
        }
        .accessibilityElement(children: .contain)
    }

    /// The family a row belongs to (a request row: the asking thread's family).
    static func familyId(_ row: PeekRow) -> String {
        switch row {
        case .request(let request): return request.familyId
        case .family(let family): return family.id
        }
    }

    /// The peek's rows with the pointed thread among them: when its row did not make the cut it takes the last place.
    @MainActor
    static func rows(_ peek: PeekRows, keeping strip: ThreadStrip?, store: Store) -> PeekRows {
        guard let strip, !peek.rows.contains(where: { $0.id == strip.rowID }) else { return peek }
        let row: PeekRow
        if let request = strip.requestID.flatMap(store.request) { row = .request(request) }
        else if let family = store.family(strip.id) { row = .family(family) }
        else { return peek }
        var rows = peek.rows
        if rows.count == Tokens.Geometry.peekMaxRows { rows.removeLast() }
        rows.append(row)
        return PeekRows(rows: rows, more: peek.more)
    }

    private func tap(_ row: PeekRow, command: Bool = false) {
        if command || NSEvent.modifierFlags.contains(.command) {
            switch row {
            case .request(let r): CompactEnv.open(r.threadId, store: store, presenter: presenter)
            case .family(let f): CompactEnv.open(f.id, store: store, presenter: presenter)
            }
            return
        }
        switch row {
        case .request(let r):
            presenter.open(.card(.request(r.id)), source: .click)
        case .family(let f) where f.state == .failed:
            presenter.open(.card(.failure(f.id)), source: .click)
        case .family(let f) where f.lane == .done:
            presenter.open(.card(.result(f.id)), source: .click)
        case .family(let f):
            presenter.open(.panel(lane: .all, selection: f.id), source: .click)
        }
    }

    // MARK: Pieces

    private func offlineBanner(_ ink: CompactInk) -> some View {
        HStack(spacing: 0) {
            CompactGlyph(symbol: Tokens.State.offline.symbol ?? "wifi.exclamationmark", size: CompactMetric.smallGlyph,
                         color: ink.tertiary)
                .frame(width: CompactMetric.gutter)
            Text(strings.t("conn.stale", ["time": store.dataAt.map { Format.clock($0) } ?? "—"]))
                .compactStyle(Tokens.Typography.meta)
                .foregroundStyle(ink.secondary)
                .lineLimit(1)
                .padding(.leading, CompactMetric.gutterGap)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, CompactMetric.peekRowPadding)
        .frame(height: Tokens.Geometry.peekFuelFooter)
        .accessibilityElement(children: .combine)
    }

    private func calm(_ ink: CompactInk) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: CompactMetric.gutter)
            Text(strings.t("band.calm"))
                .compactStyle(Tokens.Typography.memberTitle)
                .foregroundStyle(ink.tertiary)
                .lineLimit(1)
                .padding(.leading, CompactMetric.gutterGap)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, CompactMetric.peekRowPadding)
        .frame(height: Tokens.Geometry.peekRowHeight)
    }

    /// The fuel / quiet footer (22 pt): the gauge in the gutter and the meter on the text column, «Тишина до …» on
    /// the trailing edge (or on the text column with the moon in the gutter when it is alone); a hairline on top,
    /// inset to the text column like a list separator.
    @ViewBuilder
    private func footer(_ ink: CompactInk, now: Date) -> some View {
        let fuel = store.snap.ears.fuel.flatMap { $0 == .unknown ? nil : $0 }
        let meter = fuel != nil ? store.fuelMeter : nil
        let quietUntil = store.snap.ears.quiet ? store.snap.state.quietUntil?.date : nil
        if meter != nil || quietUntil != nil {
            HStack(spacing: 0) {
                if let meter, let fuel {
                    CompactGlyph(symbol: Tokens.State.limitSymbol, size: CompactMetric.smallGlyph,
                                 color: (fuel == .coral ? Tokens.Palette.coral : Tokens.Palette.amber).color)
                        .frame(width: CompactMetric.gutter)
                    Text(Format.meterPeek(meter, now: now, lang: strings.lang))
                        .compactStyle(Tokens.Typography.meter)
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                        .padding(.leading, CompactMetric.gutterGap)
                    Spacer(minLength: CompactMetric.columnGap)
                    if let quietUntil {
                        HStack(spacing: 4) {
                            moon
                            quietText(quietUntil)
                        }
                        .foregroundStyle(ink.tertiary)
                        .fixedSize()
                    }
                } else if let quietUntil {
                    moon
                        .foregroundStyle(ink.tertiary)
                        .frame(width: CompactMetric.gutter)
                    quietText(quietUntil)
                        .foregroundStyle(ink.tertiary)
                        .padding(.leading, CompactMetric.gutterGap)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, CompactMetric.peekRowPadding)
            .frame(height: Tokens.Geometry.peekFuelFooter)
            .overlay(alignment: .top) { hairline }
            .accessibilityElement(children: .combine)
        }
    }

    private var moon: some View {
        Image(systemName: Tokens.State.quiet.symbol ?? "moon.fill")
            .font(.system(size: Tokens.Geometry.moonSize, weight: .semibold))
            .accessibilityHidden(true)
    }

    private func quietText(_ until: Date) -> some View {
        Text(strings.t("quiet.until", ["time": Format.clock(until)]))
            .compactStyle(Tokens.Typography.meter)
            .lineLimit(1)
    }

    /// One device pixel (white 8 %, Increase Contrast white 30 %) from the text column to the row edge.
    private var hairline: some View {
        Rectangle()
            .fill((a11y.increaseContrast ? Tokens.Rim.highContrast : Tokens.Palette.separator).color)
            .frame(height: 1 / max(1, displayScale))
            .padding(.leading, CompactMetric.peekRowPadding + CompactMetric.textColumn)
            .padding(.trailing, CompactMetric.peekRowPadding)
            .accessibilityHidden(true)
    }
}

// MARK: - One row

private struct PeekRowView: View {
    let row: PeekRow
    let now: Date
    /// The pointer is on this thread's strip.
    var pointed = false
    let onTap: () -> Void
    let onOpen: () -> Void

    @Environment(Store.self) private var store
    @Environment(Strings.self) private var strings
    @Environment(\.stageAccessibility) private var a11y

    /// The pointer is over the row: a quiet row fill (white 7 %) shows what a click will open.
    @State private var hovered = false

    private var presenting: Bool { store.snap.state.presenting }
    private var lang: Lang { strings.lang }

    var body: some View {
        let ink = CompactInk(increaseContrast: a11y.increaseContrast)
        let status = self.status
        CompactSummary(title: title, detail: detail(status.text), mono: status.mono, outbound: status.outbound) {
            glyph
        } metadata: {
            HStack(spacing: 4) {
                if isPinned {
                    Image(systemName: Tokens.Symbol.pin)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(ink.tertiary)
                        .accessibilityHidden(true)
                }
                Text(age)
                    .compactStyle(Tokens.Typography.age)
                    .foregroundStyle(ink.tertiary)
            }
        }
        .padding(.horizontal, CompactMetric.peekRowPadding)
        .background {
            RoundedRectangle(cornerRadius: CompactMetric.rowRadius, style: .continuous)
                .fill(Tokens.Palette.fillRow.color)
                .opacity(hovered || pointed ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(perform: onTap)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(status: status.text))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onTap() }
        .accessibilityAction(named: Text(strings.t("alert.open")), onTap)
        .accessibilityAction(named: Text(strings.t("btn.open")), onOpen)
    }

    // MARK: Fields

    @ViewBuilder private var glyph: some View {
        switch row {
        case .request(let r):
            let style = Tokens.State.request(r.kind)
            CompactGlyph(symbol: style.symbol ?? "", color: style.color.color)
                .modifier(PixelBadge(style: style))
        case .family(let f):
            switch f.state {
            case .running, .needs:
                CompactRing(progress: progress(f), size: CompactMetric.lineGlyph, stroke: 1.8)
            case .failed, .done, .stalled, .queued, .idle, .unknown:
                let style = Tokens.State.family(f.state)
                CompactGlyph(symbol: style.symbol ?? Tokens.State.workingFallbackSymbol, color: style.color.color)
                    .modifier(PixelBadge(style: style))
            }
        }
    }

    private func progress(_ f: Family) -> Double? {
        guard let rollup = f.rollup, rollup.total > 0 else { return nil }
        return Double(rollup.done) / Double(rollup.total)
    }

    /// Pinned in bb.
    private var isPinned: Bool {
        store.family(PeekView.familyId(row))?.pinned ?? false
    }

    private var title: String {
        let title: Title
        let project: ProjectRef
        switch row {
        case .request(let r): (title, project) = (r.title, r.project)
        case .family(let f): (title, project) = (f.title, f.project)
        }
        let name = Format.title(title, project: project, presenting: presenting, lang: lang)
        return pointed && !presenting ? "\(name) · \(project.name)" : name
    }

    /// Colour is supplementary. Keep the state first so it survives truncation; never unmask the body.
    private func detail(_ status: String) -> String {
        guard !presenting else { return status }
        let word = stateWord
        return status.isEmpty || status == word ? word : word + " · " + status
    }

    private var stateWord: String {
        switch row {
        case .request(let request): return strings.t(Tokens.State.request(request.kind).key)
        case .family(let family):
            switch family.state {
            case .queued: return strings.t("strip.queued")
            case .running, .needs: return strings.t("strip.working")
            default: return strings.t(Tokens.State.family(family.state).key, ["n": 1])
            }
        }
    }

    /// The question, the command (mono), the plan / form line, the failure reason, «Сейчас» (+ the roll-up) or Итог.
    private var status: (text: String, mono: Bool, outbound: Bool) {
        if presenting { return (strings.t("row.hidden"), false, false) }
        func line(_ text: String, mono: Bool = false, outbound: Bool = false) -> (String, Bool, Bool) {
            (text, mono, outbound)
        }
        switch row {
        case .request(let r):
            switch r.kind {
            case .question:
                return line(Format.oneLine(r.question?.questions.first?.prompt ?? strings.t("kind.question")))
            case .approval:
                if let command = r.approval?.command {
                    let first = command.text.split(separator: "\n").first.map(String.init) ?? command.text
                    return line(first.trimmingCharacters(in: CharacterSet(charactersIn: " \\")), mono: true,
                                outbound: r.approval?.danger == .send)
                }
                if let tool = r.approval?.tool {
                    return line(strings.t("card.tool", ["service": tool.service ?? "", "tool": tool.label ?? tool.tool]))
                }
                if let files = r.approval?.files { return (strings.t("card.files", ["n": files.count]), false, false) }
                return (strings.t("card.grant"), false, false)
            case .plan:
                return (strings.t("alert.planReady", ["n": r.plan?.steps ?? 0]), false, false)
            case .form, .unknown:
                return (strings.t("card.generic"), false, false)
            }
        case .family(let f):
            switch f.state {
            case .failed:
                if let limit = f.error?.rateLimit, let reset = limit.resetsAt?.date {
                    return (strings.t("card.limit", ["provider": limit.provider, "time": Format.clock(reset)]), false, false)
                }
                return line(Format.oneLine(f.error?.text ?? strings.t("card.failed")))
            case .done:
                return line(f.result?.line ?? "")
            default:
                let line = NowText.render(f.now, lang: lang, presenting: presenting)
                var text = line.text
                if let rollup = f.rollup, rollup.total > 1, !presenting {
                    let ladder = strings.t("rollup", ["done": rollup.done, "total": rollup.total])
                    text = text.isEmpty ? ladder : "\(text) · \(ladder)"
                }
                return (text, false, line.outbound)
            }
        }
    }

    private var age: String {
        switch row {
        case .request(let r):
            return Format.age(since: r.created, now: now, lang: lang)
        case .family(let f):
            let since = f.since.date
            switch f.state {
            case .running, .stalled, .needs: return Format.elapsed(since: since, now: now, lang: lang)
            case .done: return Format.ago(since, now: now, lang: lang)
            default: return Format.age(since: since, now: now, lang: lang)
            }
        }
    }

    /// VoiceOver (§7.9): title, project, state, status, age.
    private func accessibilityText(status: String) -> String {
        let project: String
        switch row {
        case .request(let r): project = r.project.name
        case .family(let f): project = f.project.name
        }
        let pin = isPinned ? strings.t("peek.pinned") : ""
        return [title, pointed || presenting ? "" : project, stateWord, status, pin, age].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}

/// Rows stagger 30 ms (§4.16) when the peek opens live; offscreen (and with Reduce Motion / Low Power) they are
/// simply there.
private struct PeekStagger: ViewModifier {
    let index: Int
    let reduceMotion: Bool
    @State private var shown = true

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : Tokens.Motion.textRise / 2)
            .onAppear {
                guard !CompactEnv.isOffscreen, !reduceMotion, index > 0 else { return }
                shown = false
                DispatchQueue.main.async {
                    withAnimation(Tokens.Motion.earsToPeek.animation.delay(Double(index) * Tokens.Motion.peekStagger)) {
                        shown = true
                    }
                }
            }
    }
}
