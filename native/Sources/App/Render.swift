import AppKit
import SwiftUI

// `--render <snapshot.json> <outdir> [--geometry thisMac|mbp14|mbp16|external|all] [--modes a,b,…]`
// Offscreen PNGs (2×) of every presentation for a contract snapshot fixture, drawn where AppKit would place the
// stage: wallpaper, menu bar, hardware notch, then StageRoot. Transient fixtures next to the snapshot
// (transient-alert.json, transient-failure.json, transient-toast-single.json, transient-toast-batch.json,
// transient-digest.json) drive the neck presentations. Never opens a window, never needs bb.
// Owned by WP-3 (native-window-shell); WP-0 rebuilt it on the v1 seams so WP-5 / WP-6 can render from minute one.
@MainActor
enum Renderer {
    struct Variant {
        var slug: String
        var mode: Presentation
        var transient: Transient?
    }

    static let allModes = ["dormant", "ears", "nod", "alert", "failure", "toast", "toast-batch", "digest", "peek",
                           "panel", "card", "card-result", "capsule"]

    static func run(arguments: [String]) -> Int32 {
        var positional: [String] = []
        var geometryArg = "mbp14,thisMac,external"
        var modesArg: String?
        var index = 0
        while index < arguments.count {
            switch arguments[index] {
            case "--geometry" where index + 1 < arguments.count:
                geometryArg = arguments[index + 1]
                index += 2
            case "--modes" where index + 1 < arguments.count:
                modesArg = arguments[index + 1]
                index += 2
            default:
                positional.append(arguments[index])
                index += 1
            }
        }
        guard positional.count == 2 else {
            fail("usage: --render <snapshot.json> <outdir> [--geometry thisMac|mbp14|mbp16|external|all] [--modes a,b]")
            return HelperExit.usage.rawValue
        }
        let fixtureURL = URL(fileURLWithPath: positional[0])
        let outDir = URL(fileURLWithPath: positional[1], isDirectory: true)
        let snapshot: Snapshot
        do {
            snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: fixtureURL))
        } catch {
            fail("cannot load snapshot \(fixtureURL.path): \(BridgeClient.describe(error))")
            return HelperExit.usage.rawValue
        }
        do {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        } catch {
            fail("cannot create \(outDir.path): \(error)")
            return HelperExit.usage.rawValue
        }
        NSApplication.shared.setActivationPolicy(.prohibited)

        let named: [String: StageGeometry] = ["thisMac": .thisMac, "mbp14": .mbp14, "mbp16": .mbp16, "external": .external]
        let geometryNames = geometryArg == "all" ? ["thisMac", "mbp14", "mbp16", "external"]
            : geometryArg.split(separator: ",").map(String.init)
        let wanted = Set(modesArg?.split(separator: ",").map(String.init) ?? allModes)
        let name = fixtureURL.deletingPathExtension().lastPathComponent
        let transients = loadTransients(near: fixtureURL)

        var written: [String] = []
        for geometryName in geometryNames {
            guard let geometry = named[geometryName] else {
                fail("unknown geometry \(geometryName)")
                return HelperExit.usage.rawValue
            }
            for variant in variants(snapshot: snapshot, transients: transients, geometry: geometry) where wanted.contains(variant.slug) {
                guard let image = render(snapshot: snapshot, geometry: geometry, variant: variant,
                                         caption: "\(name) · \(geometryName) · \(variant.slug)") else {
                    fail("render failed: \(variant.slug)")
                    return HelperExit.selfTestFailed.rawValue
                }
                let url = outDir.appendingPathComponent("\(name)-\(geometryName)-\(variant.slug).png")
                guard writePNG(image, to: url) else { return HelperExit.selfTestFailed.rawValue }
                written.append(url.path)
            }
        }
        for path in written { print(path) }
        return HelperExit.ok.rawValue
    }

    static func loadTransients(near fixture: URL) -> [String: Transient] {
        let dir = fixture.deletingLastPathComponent()
        var out: [String: Transient] = [:]
        for name in ["transient-alert", "transient-failure", "transient-toast-single", "transient-toast-batch", "transient-digest"] {
            let url = dir.appendingPathComponent("\(name).json")
            if let data = try? Data(contentsOf: url), let t = try? JSONDecoder().decode(Transient.self, from: data) {
                out[name] = t
            }
        }
        return out
    }

    static func variants(snapshot: Snapshot, transients: [String: Transient], geometry: StageGeometry) -> [Variant] {
        var out: [Variant] = [Variant(slug: "dormant", mode: .dormant)]
        if geometry.hasNotch {
            out.append(Variant(slug: "ears", mode: .ears))
            out.append(Variant(slug: "nod", mode: .nod))
        } else {
            out.append(Variant(slug: "capsule", mode: .capsule))
        }
        // Alert: the fixture's alert ids that exist in this snapshot, else the oldest two requests.
        var alertIds: [String] = []
        if case .alert(let ids, _, _, _)? = transients["transient-alert"]?.kind {
            alertIds = ids.filter { snapshot.request($0) != nil }
        }
        if alertIds.isEmpty { alertIds = Array(snapshot.requests.prefix(2).map(\.id)) }
        if !alertIds.isEmpty { out.append(Variant(slug: "alert", mode: .alert(ids: alertIds, index: 0))) }
        if let t = transients["transient-failure"], case .failure(let familyId, _, _) = t.kind, snapshot.family(familyId) != nil {
            out.append(Variant(slug: "failure", mode: .failure(id: t.id), transient: t))
        }
        if let t = transients["transient-toast-single"] { out.append(Variant(slug: "toast", mode: .toast(id: t.id), transient: t)) }
        if let t = transients["transient-toast-batch"] { out.append(Variant(slug: "toast-batch", mode: .toast(id: t.id), transient: t)) }
        if let t = transients["transient-digest"] { out.append(Variant(slug: "digest", mode: .digest(id: t.id), transient: t)) }
        out.append(Variant(slug: "peek", mode: .peek))
        out.append(Variant(slug: "panel", mode: .panel(lane: .all, selection: nil)))
        if let oldest = snapshot.requests.first { out.append(Variant(slug: "card", mode: .card(.request(oldest.id)))) }
        if let done = snapshot.families.first(where: { $0.lane == .done }) {
            out.append(Variant(slug: "card-result", mode: .card(.result(done.id))))
        }
        return out
    }

    static func render(snapshot: Snapshot, geometry: StageGeometry, variant: Variant, caption: String) -> CGImage? {
        let store = Store(snapshot: snapshot)
        let presenter = Presenter(store: store)
        presenter.capsuleMode = !geometry.hasNotch
        if let t = variant.transient { presenter.handle(t) }
        presenter.mode = variant.mode
        let strings = Strings(lang: snapshot.state.lang)
        let bus = IntentBus(store: store, transport: DryRunTransport())
        let ear = StageLayout.earWidth(for: snapshot.ears)
        let spec = StageLayout.spec(for: variant.mode, geometry: geometry, ear: ear, content: 0, store: store,
                                    presenter: presenter)
        let scene = RenderScene(geometry: geometry, stageHeight: spec.height, caption: caption) {
            StageRoot()
                .environment(store)
                .environment(presenter)
                .environment(strings)
                .environment(bus)
                .environment(\.stageGeometry, geometry)
        }
        let renderer = ImageRenderer(content: scene.frame(width: scene.size.width, height: scene.size.height))
        renderer.scale = 2
        return renderer.cgImage
    }

    static func writePNG(_ image: CGImage, to url: URL) -> Bool {
        let rep = NSBitmapImageRep(cgImage: image)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        do {
            try data.write(to: url)
            return true
        } catch {
            fail("cannot write \(url.path): \(error)")
            return false
        }
    }

    private static func fail(_ message: String) {
        FileHandle.standardError.write(Data("\(message)\n".utf8))
    }
}

/// The top strip of a screen: wallpaper, menu bar, the hardware notch, and the stage centred on cx.
struct RenderScene<Stage: View>: View {
    let geometry: StageGeometry
    let stageHeight: CGFloat
    let caption: String
    @ViewBuilder var stage: Stage

    var size: CGSize {
        let width = min(geometry.screen.frame.width, 960)
        let height = max(140, stageHeight + Tokens.Shadow.margin + 70)
        return CGSize(width: width.rounded(), height: height.rounded())
    }

    /// Left edge of the crop in screen coordinates (keeps cx centred).
    private var cropX: CGFloat {
        let f = geometry.screen.frame
        return min(max(f.minX, geometry.cx - size.width / 2), f.maxX - size.width)
    }

    var body: some View {
        let menuBar = geometry.menuBar
        let localCx = geometry.cx - cropX
        ZStack(alignment: .topLeading) {
            RenderWallpaper()
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(white: 0.13).opacity(0.94))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.08)))
                .frame(width: size.width * 0.78, height: 400)
                .offset(x: size.width * 0.11, y: menuBar + 28)
            RenderMenuBar(height: menuBar, width: size.width, notchMinX: geometry.hasNotch ? localCx - geometry.notch.width / 2 : nil,
                          notchMaxX: geometry.hasNotch ? localCx + geometry.notch.width / 2 : nil, gap: geometry.gapRight ?? 55)
            if geometry.hasNotch {
                NotchShape(spec: .dormant(geometry))
                    .fill(Color.black)
                    .frame(width: geometry.notch.width + 2 * Tokens.Geometry.ears.s, height: geometry.notch.height)
                    .offset(x: localCx - geometry.notch.width / 2 - Tokens.Geometry.ears.s)
            }
            stage
                .frame(width: Tokens.Geometry.stageWidth, alignment: .top)
                .offset(x: localCx - Tokens.Geometry.stageWidth / 2)
            Text(caption)
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.55))
                .padding(6)
                .frame(width: size.width, height: size.height, alignment: .bottomTrailing)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .environment(\.colorScheme, .dark)
    }
}

private struct RenderWallpaper: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.08, green: 0.09, blue: 0.16), Color(red: 0.04, green: 0.05, blue: 0.09)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 0.26, green: 0.33, blue: 0.66).opacity(0.46), .clear],
                           center: UnitPoint(x: 0.18, y: 0), startRadius: 10, endRadius: 520)
            RadialGradient(colors: [Color(red: 0.12, green: 0.47, blue: 0.52).opacity(0.32), .clear],
                           center: UnitPoint(x: 0.86, y: 0.08), startRadius: 10, endRadius: 460)
        }
    }
}

private struct RenderMenuBar: View {
    let height: CGFloat
    let width: CGFloat
    let notchMinX: CGFloat?
    let notchMaxX: CGFloat?
    let gap: CGFloat

    var body: some View {
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.black.opacity(0.30)).frame(width: width, height: height)
            HStack(spacing: 16) {
                Text("bb").fontWeight(.bold)
                Text("Файл"); Text("Правка"); Text("Вид")
            }
            .font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.92))
            .frame(height: height)
            .offset(x: 14)
            HStack(spacing: 14) {
                Image(systemName: "wifi"); Image(systemName: "battery.75percent"); Text("Пт 11 дек. 17:42")
            }
            .font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.92))
            .frame(height: height)
            .offset(x: (notchMaxX ?? width * 0.62) + gap)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }
}
