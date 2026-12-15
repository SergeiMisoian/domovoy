import AppKit
import SwiftUI

/// Live SwiftUI regression, separate from the offscreen renderer. A stuck main run loop
/// cannot service a Swift timeout, so this disposable process has its own alarm.
@main
struct HelperMain {
    static let buildHash = "dev"
    static var filesDirectory: URL { Bundle.main.bundleURL }

    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                for character in IslandCharacter.allCases {
                    try await check(character)
                }
                exit(0)
            } catch {
                print(error)
                exit(1)
            }
        }
        app.run()
    }

    // Start with the chosen appearance, as in the supervised helper. Keep the same
    // host across rapid close/reopen cycles, then retire it before the next case.
    @MainActor private static func check(_ character: IslandCharacter) async throws {
        alarm(10)
        defer { alarm(0) }
        let url = URL(fileURLWithPath: "src/contract/fixtures/snapshot-busy.json")
        let base = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: url))
        let snapshot = Renderer.pixelScene(base, [.working])
        let store = Store(snapshot: snapshot)
        store.character = character
        store.socket(up: true)
        let presenter = Presenter(store: store)
        let transport = DryRunTransport()
        let bus = IntentBus(store: store, transport: transport)
        let geometry = StageGeometry.thisMac
        let target = PeekView.conversation(.family(snapshot.families[0]))
        presenter.open(.peek)
        let strings = Strings()
        let model = DeckModel.attach(presenter: presenter, store: store, bus: bus, strings: strings)
        let root = StageHost(store: store, presenter: presenter, strings: strings, bus: bus, geometry: geometry) {
            StageRoot()
        }
        // The live window controller deliberately hides occluded views. Host the same
        // content directly so that macOS can lay it out entirely outside all displays.
        let left = NSScreen.screens.map { $0.frame.minX }.min() ?? 0
        var frame = geometry.stageFrame
        frame.origin = CGPoint(x: left - frame.width - 100, y: 0)
        let panel = StagePanel(frame: frame)
        let host = StageHostingView(rootView: AnyView(root))
        host.frame = CGRect(origin: .zero, size: frame.size)
        panel.contentView = host
        panel.orderFrontRegardless()
        defer { panel.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(220))

        // Alternating short and tall replies, arriving after the opening animation.
        let pages = [
            [4, 18, 3, 2, 2, 35, 4, 1],
            [2, 63, 4, 4, 3, 5, 1, 7, 1, 63],
            [4, 35, 3, 4, 1, 11, 2, 24, 2, 5, 1],
            [1, 9, 2, 5, 4, 35, 2, 11, 2, 2, 1, 18],
            [2, 7, 1, 5, 2, 2, 3, 4, 3, 35, 2, 15, 3],
        ]
        for (page, lines) in pages.enumerated() {
            alarm(6)
            let messages = lines.enumerated().map { index, count in
                ConversationMessage(id: "\(page)-\(index)", role: index.isMultiple(of: 2) ? .user : .assistant,
                    text: Array(repeating: "Строка \(index). Проверка размеров и переносов.", count: count).joined(separator: "\n"),
                    createdAt: snapshot.now, files: 0, truncated: false)
            }
            var delivered = false
            presenter.loadConversation = { request in
                try await Task.sleep(for: .milliseconds(310))
                delivered = true
                return ConversationPage(ok: true, threadId: request.threadId, messages: messages,
                                        older: ConversationCursor(anchorId: "prior", anchorSeq: 2))
            }
            print("Opening \(character.rawValue) page \(page)")
            fflush(nil)
            presenter.open(.card(target), source: .click)
            let draft = "Черновик \(character.rawValue) \(page)"
            model.update(DeckModel.key(target)) { $0.text = draft }
            guard await ClientTestKit.waitUntil(2, { delivered }) else { fail("Page never loaded") }
            guard let scroll = try await settledTranscript(in: host), let document = scroll.documentView
            else { fail("Transcript did not finish layout") }
            let bottom = document.frame.height - scroll.contentView.bounds.height
            guard abs(scroll.contentView.bounds.minY - bottom) < 3 else { fail("Latest message out of view") }
            for fraction in [0.7, 0, 0.4, 1] {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: bottom * fraction))
                scroll.reflectScrolledClipView(scroll.contentView)
                try await Task.sleep(for: .milliseconds(35))
                guard abs(scroll.contentView.bounds.minY - bottom * fraction) < 3 else { fail("Scroll jumped") }
            }
            guard model.draft(DeckModel.key(target)).text == draft else { fail("Draft changed during load") }
            presenter.handle(.escape)
            try await Task.sleep(for: .milliseconds(40))
            guard !presenter.mode.isOpened && transport.sent.isEmpty else { fail("Esc failed") }
            print("PASS \(character.rawValue) page \(page) closed")
            presenter.open(.peek)
            try await Task.sleep(for: .milliseconds(40))
        }
    }

    private static func fail(_ message: String) -> Never {
        print("FAIL \(message)")
        exit(1)
    }

    // During the opening spring the bottom anchor follows the resizing clip view.
    // Check absolute offsets only once both the page and its viewport have settled.
    @MainActor private static func settledTranscript(in host: NSView) async throws -> NSScrollView? {
        var previous: (CGSize, CGSize)?
        var stable = 0
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(25))
            host.layoutSubtreeIfNeeded()
            guard let scroll = transcript(in: host), let document = scroll.documentView,
                  document.frame.height > scroll.bounds.height else {
                previous = nil
                stable = 0
                continue
            }
            let sizes = (document.frame.size, scroll.contentView.bounds.size)
            stable = previous.map { $0 == sizes } == true ? stable + 1 : 0
            if stable >= 4 { return scroll }
            previous = sizes
        }
        return nil
    }

    @MainActor private static func transcript(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, scroll.bounds.height > 100 { return scroll }
        for child in view.subviews {
            if let scroll = transcript(in: child) { return scroll }
        }
        return nil
    }
}
