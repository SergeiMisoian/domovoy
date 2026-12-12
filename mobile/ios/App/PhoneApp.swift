import ActivityKit
import SwiftUI
import WebKit

// The web view owns its BB Connect session. The host app accepts only a small, read-only message
// from the configured share, never a URL, script, cookie or command from page content.
private struct PhonePage: UIViewRepresentable {
    let source: URL
    let receive: (Delivery) -> Void

    final class Bridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let page: PhonePage
        init(_ page: PhonePage) { self.page = page }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame,
                  let url = message.frameInfo.request.url,
                  url.scheme == "https", url.host == page.source.host, url.port == page.source.port,
                  url.path == "/" else { return }
            page.receive(Delivery(message.body))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) { page.receive(.offline) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!,
                     withError error: Error) { page.receive(.offline) }
    }

    func makeCoordinator() -> Bridge { Bridge(self) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(context.coordinator, name: "island")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.load(URLRequest(url: source))
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Bridge) {
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "island")
        uiView.stopLoading()
    }
}

@MainActor
private final class Island: ObservableObject {
    typealias Live = Activity<IslandAttributes>
    @Published var active = !Live.activities.isEmpty
    @Published var latest: Signal?
    @Published var warning: String?
    private var sent = Date.distantPast
    private var last: Signal?
    private var update: Task<Void, Never>?

    private func content(_ frame: Signal) -> ActivityContent<Signal> {
        ActivityContent(state: frame, staleDate: Date().addingTimeInterval(60))
    }

    func receive(_ delivery: Delivery) {
        active = !Live.activities.isEmpty
        let frame: Signal
        switch delivery {
        case .hidden:
            latest = nil
            if active { stop() }
            return
        case .offline:
            // Keep the activity. Its staleDate handles a lost connection and the next frame refreshes it.
            latest = nil
            last = nil
            return
        case .live(let signal):
            frame = signal
            latest = signal
        }
        guard active, frame != last || Date().timeIntervalSince(sent) >= 30 else { return }
        sent = Date()
        last = frame
        let payload = content(frame)
        let previous = update
        update = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            for activity in Live.activities { await activity.update(payload) }
        }
    }

    func start() {
        guard let latest else { return }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            warning = "Разреши Эфир активности для Домового в настройках iPhone."
            return
        }
        do {
            if Live.activities.isEmpty {
                _ = try Live.request(attributes: IslandAttributes(), content: content(latest), pushType: nil)
            }
            active = true
            warning = nil
            last = latest
            sent = Date()
        } catch { warning = "iOS не удалось запустить Эфир активности. Попробуй ещё раз." }
    }

    func stop() {
        update?.cancel()
        let current = Live.activities
        active = false
        last = nil
        Task { for activity in current { await activity.end(nil, dismissalPolicy: .immediate) } }
    }
}

@main
struct PhoneApp: App {
    @StateObject private var island = Island()
    @State private var reload = UUID()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            VStack(spacing: 8) {
                if let string = Bundle.main.object(forInfoDictionaryKey: "PhoneURL") as? String,
                   let url = URL(string: string), url.scheme == "https", url.host?.hasSuffix(".getbb.app") == true {
                    PhonePage(source: url, receive: island.receive).id(reload)
                } else {
                    Text("В проекте нужно указать адрес страницы BB Connect.")
                }
                if let warning = island.warning { Text(warning).font(.footnote) }
                HStack {
                    Button(island.active ? "Остановить" : "Включить Dynamic Island") {
                        if island.active { island.stop() } else { island.start() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!island.active && island.latest == nil)
                    Button("Обновить") { island.latest = nil; reload = UUID() }.buttonStyle(.bordered)
                }
                Text("Обновления идут при открытом приложении. Через минуту без данных появятся часы.")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            }
            .preferredColorScheme(.dark)
            .onChange(of: phase) { _, value in
                if value != .active { island.latest = nil }
                if value == .active { island.active = !Island.Live.activities.isEmpty }
            }
        }
    }
}
