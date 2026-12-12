import AppKit
import Observation
import SwiftUI

// This entry point replaces the entire supervised helper launch path.
enum HelperMain {
    static let buildHash = "dev"
    static var filesDirectory: URL { Bundle.main.bundleURL }
}

@MainActor @Observable
final class PixelDemo {
    struct Scene {
        let name: String
        let caption: String
        let states: [ThreadStrip.Status]
    }

    static let scenes = [
        Scene(name: "Работа", caption: "Слева идёт сборка, справа проверяют макет.", states: [.working, .working]),
        Scene(name: "Вопрос", caption: "Герой прыгает, пока проверяющий ждёт ответа.", states: [.working, .request]),
        Scene(name: "Сбой", caption: "Сборка остановилась. Вопрос ещё открыт. Ритм прыжков тот же.", states: [.failed, .request]),
        Scene(name: "Ответили", caption: "Макет готов. Прыжки продолжаются из-за ошибки сборки.", states: [.failed, .done]),
        Scene(name: "Исправили", caption: "Сборка снова идёт. Герой остановился. Макет готов к просмотру.", states: [.working, .done]),
        Scene(name: "Три", caption: "Результат прочитан. Три треда снова в работе.", states: [.working, .working, .working]),
        Scene(name: "Четыре", caption: "Наведите на любую четверть, чтобы увидеть её тред.", states: [.working, .request, .failed, .done]),
        Scene(name: "60", caption: "Все 60 тредов на одной линии.", states: Array(repeating: .working, count: 60)),
        Scene(name: "Покой", caption: "Дел нет. Искра остаётся на месте.", states: []),
    ]
    let store = Store()
    let strings = Strings(lang: .ru)
    let presenter: Presenter
    let bus: IntentBus
    let mouse = MouseRouter(clock: LiveClock.shared)
    private let fixture: Snapshot
    var index = 0
    var playing = true
    var zoom = true
    var capsule = false
    var lastAction: String?
    var geometry: StageGeometry { capsule ? .external : .thisMac }
    var scene: Scene { Self.scenes[index] }
    private var round = 0

    init() throws {
        let url = Bundle.main.url(forResource: "snapshot-busy", withExtension: "json")!
        fixture = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: url))
        presenter = Presenter(store: store, clock: LiveClock.shared)
        bus = IntentBus(store: store, transport: DryRunTransport())
        presenter.capsuleMode = false
        presenter.accessibility = SystemObservers.accessibilityNow()
        presenter.reduceMotion = presenter.accessibility.reduceMotion
        store.onFactsChanged = { [weak self] in self?.presenter.factsChanged() }
        presenter.actions.openThread = { [weak self] id in
            self?.playing = false
            self?.lastAction = self?.store.family(id)?.title.text
        }
        presenter.onTransition = { [weak self] _, mode in
            if mode.isOpened { self?.playing = false }
        }
        mouse.onInside = { [weak self] in self?.presenter.pointer(inside: $0) }
        mouse.onDwell = { [weak self] in self?.presenter.hoverDwell() }
        mouse.onLeft = { [weak self] in self?.presenter.hoverLeft() }
        mouse.onPoint = { [weak self] point in
            guard let self else { return }
            let zone = point.flatMap { CompactZone.hover(at: $0, geometry: self.geometry, signal: self.store.signal) }
            self.presenter.pointerMoved(zone: zone)
        }
        change(0)
    }

    func change(_ n: Int) {
        if presenter.mode.isOpened { presenter.forceCollapse() }
        if n <= index || n == 5 { round += 1 }
        index = n
        lastAction = nil
        var base = fixture
        base.now = InstantFormat.string(Date())
        var next = Renderer.pixelScene(base, scene.states, round: round)
        // Keep the original timestamps on unchanged turns as the other thread advances.
        for i in next.families.indices {
            if let prior = store.family(next.families[i].id), prior.state == next.families[i].state {
                next.families[i].since = prior.since
            }
        }
        if let prior = store.requests.first, prior.id == next.requests.first?.id { next.requests[0] = prior }
        store.replace(next)
    }

    func point(_ point: CGPoint?) {
        guard !presenter.mode.isOpened else { return }
        let g = geometry
        let button = g.hotZone(ear: Tokens.Pixel.ear, capsuleWidth: Tokens.Pixel.capsuleWidth)
        guard let hot = g.hoverArea(button, mode: presenter.mode) else { return }
        let origin = g.stagePoint(CGPoint(x: hot.minX, y: hot.maxY))
        mouse.hotZone = CGRect(origin: origin, size: hot.size)
        mouse.shapeContains = { [weak self] pt in
            guard let self, self.presenter.mode == .peek else { return false }
            let spec = StageLayout.currentSpec(store: self.store, presenter: self.presenter, geometry: g)
            return spec.contains(pt, cx: g.stageCx)
        }
        mouse.pointer(at: point ?? CGPoint(x: -1, y: -1))
    }

    func switchDisplay() {
        mouse.reset()
        presenter.forceCollapse()
        capsule.toggle()
        presenter.capsuleMode = capsule
        presenter.factsChanged()
    }
}

/// Static backdrop for the demo window only. One grid unit is four points.
struct NightSky: View {
    var body: some View {
        LinearGradient(colors: [0x101427, 0x182940, 0x215666, 0x329389].map { Tokens.RGBA(hex: $0).color },
                       startPoint: .top, endPoint: .bottom)
            .overlay {
                Canvas { context, _ in
                    func block(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ hex: UInt32) {
                        let rect = CGRect(x: x * 4, y: y * 4, width: w * 4, height: h * 4)
                        context.fill(Path(rect), with: .color(Tokens.RGBA(hex: hex).color))
                    }
                    for i in 0..<72 {
                        let x = i * 53 % 189, y = 17 + (i * i * 23 + 31 * i) % 72
                        if (35...57).contains(y) && (15...174).contains(x) { continue }
                        block(x, y, 1, 1, i % 4 == 0 ? 0x94DAD1 : 0x416677)
                    }
                    for x in 0...189 {
                        let k = Double(x)
                        let ridge = 92 + Int(8 * sin(k / 12) + 7 * cos(k / 7) + 2 * cos(k * 0.6))
                        block(x, ridge, 1, 60, 0x214B5A)
                        block(x, 109 + Int(5 * cos(k / 11) - 6 * sin(k / 20)), 1, 50, 0x133142)
                        block(x, 126 + Int(3 * sin(k / 14)), 1, 20, 0x0C192A)
                    }
                    for x in stride(from: 0, to: 196, by: 6) where !(113...148).contains(x) {
                        let height = 8 + (x * 19) % 13 + abs(x - 110) / 8
                        for j in 0..<height {
                            let radius = j / 6
                            block(x - radius, 130 - height + j, radius * 2 + 1, 1, 0x0C192A)
                        }
                    }
                    block(121, 111, 21, 17, 0x0C192A)
                    block(136, 99, 3, 10, 0x0C192A)
                    for j in 0...12 { block(131 - j, 100 + j, j * 2 + 1, 1, 0x0C192A) }
                    for j in 0...12 { block(131 - j, 99 + j, 2, 1, 0x619791) }
                    for x in [125, 128, 135] {
                        for y in [115, 119] { block(x, y, 2, 3, y == 115 ? 0xFFDE80 : 0xF89B47) }
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

struct PreviewScene: View {
    let demo: PixelDemo

    var body: some View {
        let p = demo.presenter
        let g = demo.geometry
        ZStack(alignment: .top) {
            NightSky()
            if p.mode.isCompact {
                VStack(spacing: 12) {
                    Text(demo.lastAction == nil ? demo.scene.name : "Переход в тред")
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                    Text(demo.lastAction ?? demo.scene.caption).font(.system(size: 16)).foregroundStyle(.white.opacity(0.85))
                }
                .padding(.top, 139)
            }
            StageHost(store: demo.store, presenter: p, strings: demo.strings, bus: demo.bus, geometry: g) {
                StageRoot()
            }
            .frame(width: Tokens.Geometry.stageWidth, height: 720, alignment: .top)
            .contentShape(Rectangle())
            .onContinuousHover {
                switch $0 {
                case .active(let point): demo.point(point)
                case .ended: demo.point(nil)
                }
            }
            .scaleEffect(p.mode.isOpened ? 0.76 : (demo.zoom ? 1.65 : 1), anchor: .top)
        }
        .foregroundStyle(.white)
        .frame(width: 756, height: 550, alignment: .top).clipped()
    }
}

struct PreviewWindow: View {
    let demo: PixelDemo

    var body: some View {
        let p = demo.presenter
        VStack(spacing: 0) {
            PreviewScene(demo: demo)
            HStack(spacing: 8) {
                if p.mode.isOpened {
                    Button("Назад") { p.forceCollapse() }
                } else {
                    Button { demo.playing.toggle() } label: {
                        Image(systemName: demo.playing ? "pause.fill" : "play.fill").frame(width: 20)
                    }
                    .accessibilityLabel(demo.playing ? "Пауза" : "Продолжить показ")
                    .keyboardShortcut(.space, modifiers: [])
                }
                ForEach(PixelDemo.scenes.indices, id: \.self) { i in
                    Button(PixelDemo.scenes[i].name) { demo.playing = false; demo.change(i) }
                        .tint(demo.index == i ? Color.teal : Tokens.RGBA(hex: 0x344961).color)
                }
            }
            .padding(.top, 14)
            HStack {
                Text("Наведите на полосу. Клик по герою откроет панель.").foregroundStyle(.secondary)
                Spacer()
                Button(demo.zoom ? "Показать 1×" : "Увеличить") { demo.zoom.toggle() }
                Button(demo.capsule ? "С вырезом" : "Капсула") { demo.switchDisplay() }
                Button("Закрыть") { NSApp.terminate(nil) }
            }
            .padding(14).frame(width: 756)
        }
        .background(Tokens.RGBA(hex: 0x0C192A).color)
        .buttonStyle(.borderedProminent)
        .tint(Tokens.RGBA(hex: 0x293F58).color)
        .preferredColorScheme(.dark)
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) } catch { break }
                p.accessibility = SystemObservers.accessibilityNow()
                p.reduceMotion = p.accessibility.reduceMotion
                if demo.playing && !p.hovering && p.mode.isCompact {
                    demo.change((demo.index + 1) % PixelDemo.scenes.count)
                }
            }
        }
    }
}

@MainActor
final class DemoWindow: NSWindow {
    weak var presenter: Presenter?
    override func sendEvent(_ event: NSEvent) {
        if let p = presenter, p.mode.isOpened, event.type == .keyDown,
           let key = KeyRouter.command(keyCode: event.keyCode, modifiers: .init(event.modifierFlags), context: p.keyContext) {
            if !event.isARepeat || key.allowsRepeat { p.handle(key) }
            return
        }
        if event.type == .keyUp, presenter?.onKeyRelease?(event.keyCode) == true { return }
        super.sendEvent(event)
    }
}

@MainActor
final class PreviewApp: NSObject, NSApplicationDelegate {
    var window: DemoWindow!
    func applicationDidFinishLaunching(_ note: Notification) {
        do {
            let model = try PixelDemo()
            let host = NSHostingView(rootView: PreviewWindow(demo: model))
            window = DemoWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.presenter = model.presenter
            window.title = "Домовой  ·  Искра     —     Демо на тестовых тредах"
            window.appearance = NSAppearance(named: .darkAqua)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.center()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            print("PixelPreview", getpid(), window.windowNumber, window.isVisible, window.frame)
            fflush(stdout)
        } catch {
            print(error)
            NSApp.terminate(nil)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
enum DemoMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = PreviewApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
