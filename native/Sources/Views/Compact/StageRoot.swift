import SwiftUI

// SEAM: owned by WP-5 (native-views-compact) — implement here.
// StageRoot composes every presentation inside ONE NotchShape (SPEC §3.2, §10.14): the silhouette morphs, the
// content inside it changes. It reads Store, Presenter and Strings from the environment and the geometry from
// `\.stageGeometry`; the shell (StageLayout) decides the ShapeSpec, views report content height through
// `StageContentHeightKey`. WP-0 ships a placeholder so `--render` and the live stage work from day one:
// the silhouette per presentation, simple ears, and text-only neck content.
// TODO(WP-5): EarsView (all L/R rows, modifiers, fuel line, numeric transitions), NodEffect, AlertView (5 types,
// chips, buttons, pager), PeekView, ToastView (single / batch, fold), DigestView, CapsuleView, detached cards.

struct StageRoot: View {
    @Environment(Store.self) private var store
    @Environment(Presenter.self) private var presenter
    @Environment(Strings.self) private var strings
    @Environment(\.stageGeometry) private var geometry
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        let mode = presenter.mode
        let ear = StageLayout.earWidth(for: store.snap.ears)
        let spec = StageLayout.spec(for: mode, geometry: geometry, ear: ear, content: contentHeight, store: store,
                                    presenter: presenter)
        ZStack(alignment: .top) {
            if mode == .capsule {
                CapsulePlaceholder()
            } else {
                NotchShape(spec: spec)
                    .fill(Tokens.Palette.black.color)
                    .overlay(NotchShape(spec: spec).stroke(rimColor(mode).color, lineWidth: Tokens.Rim.width))
                    .shadow(color: mode.isCompact ? .clear : Tokens.Shadow.color.color,
                            radius: mode.isCompact ? 0 : Tokens.Shadow.blur / 2, y: mode.isCompact ? 0 : Tokens.Shadow.y)
                    .frame(width: Tokens.Geometry.stageWidth, height: spec.height + 1, alignment: .top)
                content(mode, spec: spec, ear: ear)
            }
        }
        .frame(width: Tokens.Geometry.stageWidth, alignment: .top)
        .environment(\.earWidth, ear)
        .onPreferenceChange(StageContentHeightKey.self) { contentHeight = $0 }
        .environment(\.colorScheme, .dark)
    }

    private func rimColor(_ mode: Presentation) -> Tokens.RGBA {
        switch mode {
        case .dormant, .ears, .nod, .capsule: return Tokens.RGBA(0, 0, 0, 0)
        case .alert(let ids, let index):
            let id = ids.indices.contains(index) ? ids[index] : ids.first
            return id.flatMap({ store.request($0) })?.approval?.isDangerous == true ? Tokens.Rim.danger : Tokens.Rim.needsYou
        case .card(.request(let id)):
            return store.request(id)?.approval?.isDangerous == true ? Tokens.Rim.danger : Tokens.Rim.needsYou
        default: return Tokens.Rim.standard
        }
    }

    @ViewBuilder
    private func content(_ mode: Presentation, spec: ShapeSpec, ear: CGFloat) -> some View {
        switch mode {
        case .dormant, .capsule:
            EmptyView()
        case .ears, .nod:
            EarsPlaceholder(ears: store.snap.ears, notch: geometry.notch, ear: ear)
        case .alert, .failure, .toast, .digest, .peek:
            NeckPlaceholder(lines: neckLines(mode))
                .frame(width: spec.bodyW - 2 * Tokens.Space.neckInset, alignment: .leading)
                .background(GeometryReader { proxy in
                    // Content height below the flare: top inset + text + bottom inset (the seam's sizing path).
                    Color.clear.preference(key: StageContentHeightKey.self,
                                           value: Tokens.Geometry.neckContentTopInset + proxy.size.height + Tokens.Space.neckInset)
                })
                .padding(.top, spec.neckBottom + spec.f + Tokens.Geometry.neckContentTopInset)
        case .panel(let lane, let selection):
            PanelView(lane: lane, selection: selection)
                .frame(width: spec.bodyW)
                .padding(.top, geometry.bandHeight)
        case .card(let target):
            CardView(target: target)
                .frame(width: spec.bodyW)
                .padding(.top, geometry.bandHeight)
        }
    }

    private func neckLines(_ mode: Presentation) -> [String] {
        switch mode {
        case .alert(let ids, let index):
            let id = ids.indices.contains(index) ? ids[index] : ids.first
            guard let request = id.flatMap({ store.request($0) }) else { return [] }
            let kind = strings.t(Tokens.State.request(request.kind).key)
            var lines = ["\(kind) · \(request.title.text)"]
            if let crumb = request.breadcrumb.first { lines.append(strings.t("row.from", ["root": crumb.title.text])) }
            if let q = request.question?.questions.first { lines.append(q.prompt) }
            if let command = request.approval?.command { lines.append(command.text) }
            if let danger = request.approval?.danger {
                lines.append(strings.t("card.danger", ["reason": strings.t("danger.\(danger.rawValue)")]))
            }
            if ids.count > 1 { lines.append(strings.t("pager", ["i": index + 1, "n": ids.count])) }
            return lines
        case .failure(let id):
            guard case .failure(let familyId, _, _)? = presenter.transient(id)?.kind, let family = store.family(familyId) else {
                return [strings.t("kind.failed")]
            }
            return ["\(strings.t("kind.failed")) · \(family.title.text)",
                    strings.t("alert.failed", ["reason": family.error?.text ?? ""])]
        case .toast(let id):
            guard case .toast(let items, _)? = presenter.transient(id)?.kind else { return [strings.t("toast.done")] }
            if items.count == 1, let item = items.first { return ["\(strings.t("toast.done")) · \(item.title.text)", item.result.line] }
            return [strings.t("toast.batch", ["n": items.count])] + items.prefix(3).map { "\($0.title.text) — \($0.result.line)" }
        case .digest(let id):
            guard case .digest(let awayMs, let counts, _)? = presenter.transient(id)?.kind else { return [] }
            return [strings.t("digest.title", ["t": strings.t("time.min", ["n": awayMs / 60_000])]),
                    [strings.t("digest.needs", ["n": counts.needs]), strings.t("digest.done", ["n": counts.done]),
                     strings.t("digest.failed", ["n": counts.failed])].joined(separator: " · ")]
        case .peek:
            let requests = store.requests.prefix(3).map { "\($0.title.text)" }
            let families = store.families.filter { $0.lane == .working || $0.lane == .done }.prefix(3 - requests.count)
                .map { $0.title.text }
            return requests + families
        default:
            return []
        }
    }
}

/// Placeholder ears: glyph + count on the left, ring / hourglass + count on the right (WP-5 replaces).
private struct EarsPlaceholder: View {
    let ears: Ears
    let notch: CGSize
    let ear: CGFloat

    var body: some View {
        ZStack {
            left.frame(width: ear, height: notch.height).offset(x: -(notch.width / 2 + ear / 2))
            right.frame(width: ear, height: notch.height).offset(x: notch.width / 2 + ear / 2)
        }
        .frame(width: Tokens.Geometry.stageWidth, height: notch.height)
    }

    @ViewBuilder private var left: some View {
        switch ears.left {
        case .needs(let glyph, let count): EarLabel(symbol: Tokens.State.request(glyph).symbol, count: count, color: Tokens.Palette.amber)
        case .failed(let count): EarLabel(symbol: Tokens.State.failed.symbol, count: count, color: Tokens.Palette.coral)
        case .done(let count): EarLabel(symbol: Tokens.State.done.symbol, count: count, color: Tokens.Palette.mint)
        case .none:
            if ears.right != .none { DomovoyMark(mood: .dozing, dim: true, size: 14) }
        }
    }

    @ViewBuilder private var right: some View {
        switch ears.right {
        case .work(let count, let progress):
            HStack(spacing: Tokens.Geometry.earGlyphGap) {
                if ears.quiet {
                    Image(systemName: "moon.fill").font(.system(size: Tokens.Geometry.moonSize)).foregroundStyle(Tokens.Palette.quietMoon.color)
                } else {
                    ZStack {
                        Circle().stroke(Tokens.Palette.ringTrack.color, lineWidth: Tokens.Geometry.ringStroke)
                        Circle().trim(from: 0, to: progress ?? 0)
                            .stroke(Tokens.Palette.work.color, style: StrokeStyle(lineWidth: Tokens.Geometry.ringStroke, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: Tokens.Geometry.ringSize, height: Tokens.Geometry.ringSize)
                }
                Text("\(count)").font(Tokens.Typography.earCount.font).foregroundStyle(Tokens.Palette.work.color)
            }
        case .stalled(let count): EarLabel(symbol: "hourglass", count: count, color: Tokens.Palette.work)
        case .none:
            if ears.quiet {
                Image(systemName: "moon.fill").font(.system(size: Tokens.Geometry.moonSize)).foregroundStyle(Tokens.Palette.quietMoon.color)
            }
        }
    }
}

private struct EarLabel: View {
    let symbol: String?
    let count: Int
    let color: Tokens.RGBA

    var body: some View {
        HStack(spacing: Tokens.Geometry.earGlyphGap) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: Tokens.Geometry.earGlyphSize, weight: .semibold))
            }
            Text(count > 99 ? "99+" : "\(count)").font(Tokens.Typography.earCount.font)
        }
        .foregroundStyle(color.color)
    }
}

private struct NeckPlaceholder: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                Text(line)
                    .font(index == 0 ? Tokens.Typography.rowTitle.font : Tokens.Typography.meta.font)
                    .foregroundStyle((index == 0 ? Tokens.Palette.textPrimary : Tokens.Palette.textSecondary).color)
                    .lineLimit(2)
            }
        }
    }
}

private struct CapsulePlaceholder: View {
    @Environment(Store.self) private var store
    @Environment(\.stageGeometry) private var geometry

    var body: some View {
        HStack(spacing: 8) {
            if let count = store.snap.ears.left.count { Text("\(count)").foregroundStyle(Tokens.Palette.amber.color) }
            Rectangle().fill(Tokens.Palette.capsuleDivider.color).frame(width: 1, height: 12)
            if let count = store.snap.ears.right.count { Text("\(count)").foregroundStyle(Tokens.Palette.work.color) }
        }
        .font(Tokens.Typography.earCount.font)
        .padding(.horizontal, Tokens.Space.capsuleInset)
        .frame(minWidth: Tokens.Geometry.capsuleMinWidth, minHeight: Tokens.Geometry.capsuleHeight)
        .background(Capsule().fill(Tokens.Palette.detached.color))
        .padding(.top, geometry.menuBar + Tokens.Geometry.capsuleGap)
    }
}
