import AppKit
import SwiftUI

/// A fixture file: either a wrapper `{name, now, snapshot, alerts, selectInteraction}`, a bare `Snapshot`,
/// or a `{type:"snapshot", snapshot}` server message.
struct Fixture: Decodable {
    var name: String?
    var description: String?
    /// Fixed "now" (epoch ms) so ages render deterministically.
    var now: EpochMs?
    var snapshot: Snapshot
    var alerts: [AlertEvent]
    var selectInteraction: String?

    enum CodingKeys: String, CodingKey { case name, description, now, snapshot, alerts, selectInteraction, type, threads }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.optional(.name)
        description = c.optional(.description)
        now = c.optionalNumber(.now)
        alerts = c.lossy(.alerts)
        selectInteraction = c.optional(.selectInteraction)
        if c.contains(.snapshot) {
            snapshot = try c.decode(Snapshot.self, forKey: .snapshot)
        } else if c.contains(.threads) {
            snapshot = try Snapshot(from: decoder)
        } else {
            throw DecodingError.keyNotFound(CodingKeys.snapshot, .init(codingPath: [], debugDescription: "no snapshot"))
        }
    }

    static func load(_ url: URL) throws -> Fixture {
        try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: url))
    }

    var nowDate: Date { Date(epochMs: now ?? snapshot.generatedAt) }
}

/// `--render <fixture.json> <outdir> [--screen notched|external|both]`
/// Renders every presentation of the fixture (plus one card per request and one strip per alert) to PNG at 2x on a
/// wallpaper-like background with a menu bar and the hardware notch, without opening any window.
enum Renderer {
    struct Variant {
        var slug: String
        var presentation: Presentation
        var selectInteraction: String? = nil
        var onlyAlert: AlertEvent? = nil
    }

    @MainActor
    static func run(arguments: [String]) -> Int32 {
        var positional: [String] = []
        var screenMode = "both"
        var index = 0
        while index < arguments.count {
            if arguments[index] == "--screen", index + 1 < arguments.count {
                screenMode = arguments[index + 1]
                index += 2
            } else {
                positional.append(arguments[index])
                index += 1
            }
        }
        guard positional.count == 2 else {
            FileHandle.standardError.write(Data("usage: --render <fixture.json> <outdir> [--screen notched|external|both]\n".utf8))
            return ExitCode.usage.rawValue
        }
        let fixtureURL = URL(fileURLWithPath: positional[0])
        let outDir = URL(fileURLWithPath: positional[1], isDirectory: true)
        let fixture: Fixture
        do {
            fixture = try Fixture.load(fixtureURL)
        } catch {
            FileHandle.standardError.write(Data("cannot load fixture: \(error)\n".utf8))
            return ExitCode.usage.rawValue
        }
        do {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        } catch {
            FileHandle.standardError.write(Data("cannot create \(outDir.path): \(error)\n".utf8))
            return ExitCode.usage.rawValue
        }

        // Offscreen only: no Dock icon, no windows.
        NSApplication.shared.setActivationPolicy(.prohibited)

        let name = fixture.name ?? fixtureURL.deletingPathExtension().lastPathComponent
        var screens: [(String, ScreenInfo)] = []
        if screenMode == "notched" || screenMode == "both" { screens.append(("notched", .sampleNotched)) }
        if screenMode == "external" || screenMode == "both" { screens.append(("external", .sampleExternal)) }

        var written: [String] = []
        for (screenSlug, screen) in screens {
            for variant in variants(for: fixture) {
                guard let image = render(fixture: fixture, screen: screen, variant: variant,
                                         caption: "\(name) · \(screenSlug) · \(variant.slug)") else {
                    FileHandle.standardError.write(Data("render failed: \(variant.slug)\n".utf8))
                    return ExitCode.selfTestFailed.rawValue
                }
                let url = outDir.appendingPathComponent("\(name)-\(screenSlug)-\(variant.slug).png")
                guard writePNG(image, to: url) else { return ExitCode.selfTestFailed.rawValue }
                written.append(url.path)
            }
        }
        for path in written { print(path) }
        return ExitCode.ok.rawValue
    }

    static func variants(for fixture: Fixture) -> [Variant] {
        var out: [Variant] = [
            Variant(slug: "hidden", presentation: .hidden),
            Variant(slug: "compact", presentation: .compact),
            Variant(slug: "peek", presentation: .peek),
            Variant(slug: "expanded", presentation: .expanded),
        ]
        let alerts = fixture.alerts.filter { $0.kind != .unknown }
        for (i, alert) in alerts.enumerated() {
            out.append(Variant(slug: "alert-\(i + 1)-\(alert.kind.rawValue)", presentation: .alert, onlyAlert: alert))
        }
        for interaction in fixture.snapshot.interactions.sorted(by: { $0.createdAt < $1.createdAt }).prefix(8) {
            out.append(Variant(slug: "card-\(interaction.kind.rawValue)-\(interaction.id)", presentation: .expanded,
                               selectInteraction: interaction.id))
        }
        return out
    }

    @MainActor
    static func makeStore(fixture: Fixture, onlyAlert: AlertEvent?) -> AppStore {
        let store = AppStore()
        store.schedulesTimers = false
        let now = fixture.nowDate
        store.clock = { now }
        store.apply(.snapshot(fixture.snapshot))
        store.setConnection(.connected)
        if let onlyAlert {
            store.apply(.alert(onlyAlert))
        } else {
            for alert in fixture.alerts { store.apply(.alert(alert)) }
        }
        return store
    }

    @MainActor
    static func render(fixture: Fixture, screen: ScreenInfo, variant: Variant, caption: String) -> CGImage? {
        let store = makeStore(fixture: fixture, onlyAlert: variant.onlyAlert)
        let geometry = NotchGeometry(screen: screen)
        let panel = PanelModel(geometry: geometry,
                               layout: PanelLayoutEngine.layout(.hidden, geometry: geometry, content: LayoutContent()))
        panel.renderMode = true
        panel.renderNow = fixture.nowDate
        panel.selectedInteractionId = variant.selectInteraction
        panel.intent = variant.presentation == .expanded ? .expanded(.click) : (variant.presentation == .peek ? .peek : .none)
        let content = LayoutContent.make(store: store, panel: panel)
        panel.layout = PanelLayoutEngine.layout(variant.presentation, geometry: geometry, content: content)
        let actions = NotchActions(store: store, sender: DryRunSender(), activator: NoopActivator())
        let scene = RenderScene(geometry: geometry, layout: panel.layout, caption: caption) {
            NotchRootView(store: store, panel: panel, actions: actions)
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
            FileHandle.standardError.write(Data("cannot write \(url.path): \(error)\n".utf8))
            return false
        }
    }
}

/// The top strip of a screen: wallpaper, an app window, the menu bar, the hardware notch, and the panel window
/// exactly where AppKit would place it.
struct RenderScene<Panel: View>: View {
    let geometry: NotchGeometry
    let layout: PanelLayout
    let caption: String
    @ViewBuilder var panel: Panel

    private var window: CGRect { geometry.windowFrame(drawnSize: layout.drawnSize, padding: layout.padding) }
    private var top: CGFloat { geometry.screen.frame.maxY }

    var size: CGSize {
        let width = min(geometry.screen.frame.width, max(900, window.width + 320))
        let height = max(150, top - window.minY + 70)
        return CGSize(width: width.rounded(), height: height.rounded())
    }

    private var cropX: CGFloat {
        let f = geometry.screen.frame
        return min(max(f.minX, geometry.anchorTop.x - size.width / 2), f.maxX - size.width)
    }

    private func local(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX - cropX, y: top - r.maxY, width: r.width, height: r.height)
    }

    var body: some View {
        let menuBar = max(geometry.menuBarHeight, 24)
        let notch = local(geometry.notchRect)
        let win = local(window)
        ZStack(alignment: .topLeading) {
            Wallpaper()
            // A generic app window under the menu bar, to judge shadows and contrast.
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(white: 0.13).opacity(0.94))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.08)))
                .frame(width: size.width * 0.78, height: 400)
                .offset(x: size.width * 0.11, y: menuBar + 28)
            MenuBarMock(height: menuBar, width: size.width, notch: geometry.hasNotch ? notch : nil,
                        cropX: cropX, screenMinX: geometry.screen.frame.minX)
            if geometry.hasNotch {
                NotchShape(topRadius: 0, bottomRadius: 9).fill(Color.black)
                    .frame(width: notch.width, height: notch.height)
                    .offset(x: notch.minX, y: notch.minY)
            }
            panel
                .frame(width: win.width, height: win.height)
                .offset(x: win.minX, y: win.minY)
            Text("\(caption) · body \(Int(layout.bodySize.width))×\(Int(layout.bodySize.height)) pt")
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

private struct Wallpaper: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.10, green: 0.12, blue: 0.24), Color(red: 0.20, green: 0.10, blue: 0.26),
                                    Color(red: 0.05, green: 0.20, blue: 0.25)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(red: 0.45, green: 0.30, blue: 0.75).opacity(0.55), .clear],
                           center: UnitPoint(x: 0.2, y: 0.1), startRadius: 10, endRadius: 420)
            RadialGradient(colors: [Color(red: 0.10, green: 0.55, blue: 0.60).opacity(0.45), .clear],
                           center: UnitPoint(x: 0.85, y: 0.6), startRadius: 10, endRadius: 380)
        }
    }
}

private struct MenuBarMock: View {
    let height: CGFloat
    let width: CGFloat
    let notch: CGRect?
    let cropX: CGFloat
    let screenMinX: CGFloat

    var body: some View {
        let rightStart = (notch?.maxX ?? width * 0.62) + 55 // 55 pt: measured free gap right of the notch
        ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.black.opacity(0.32)).frame(width: width, height: height)
            HStack(spacing: 16) {
                Image(systemName: "apple.logo").font(.system(size: 13, weight: .semibold))
                Text("bb").fontWeight(.bold)
                Text("File"); Text("Edit"); Text("View"); Text("Window"); Text("Help")
            }
            .font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.92))
            .frame(height: height)
            .offset(x: max(12, screenMinX - cropX + 14))
            HStack(spacing: 14) {
                Image(systemName: "wifi"); Image(systemName: "battery.75percent")
                Image(systemName: "magnifyingglass"); Image(systemName: "switch.2")
                Text("Пт 11 дек. 16:40")
            }
            .font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.92))
            .frame(height: height)
            .offset(x: rightStart)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .clipped()
    }
}
