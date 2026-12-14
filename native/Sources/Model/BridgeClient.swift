import Foundation

// Authenticated loopback bridge to the plugin on contract domovoy.v1 (SPEC §10.6, §4.15). Owned by WP-4.
// - WS /v1/stream: server hello → client hello (contract, helper hash, geometry, hotkey) → snapshot → patches and
//   transients; a rev gap is answered by the Store with `resync`; unknown message types are ignored.
// - Reconnect: at once (0.25 s) after a healthy session or a 1012 / 1005 close (plugin reload — URLSession reports
//   1005 for server closes on macOS 26), then backoff 0.5 → 8 s with ±20 % jitter. While the socket fails, the UI
//   stays fresh from GET /v1/snapshot. A watchdog pings a silent socket (45 s) and reconnects on a lost pong.
// - 401 on any route → exit 66 (HelperExit.unauthorized; the supervisor respawns with a fresh token) — never a
//   reconnect loop. `hello` / `bye{contract}` of another major → exit 65 (the supervisor rebuilds).
// - POST /v1/intent → IntentResult; transport errors become `offline`, never a throw.
// - Loopback only, no redirects, ephemeral session (no cache, cookies or proxy), header `x-bb-plugin-token`.
// `bind(store:viewport:presence:)` wires the stream into the Store (messages, resync, connection → stale after
// 5 s) and re-sends viewport and presence after every reconnect.

/// URLs of the plugin's token routes, derived from the handshake `baseUrl`
/// (`http://127.0.0.1:<port>/api/v1/plugins/domovoy/http`).
struct BridgeEndpoints: Equatable, Sendable {
    var stream: URL
    var intent: URL
    var conversation: URL
    var hand: URL
    var snapshot: URL
    var health: URL

    init?(baseUrl: String) {
        var base = baseUrl
        while base.hasSuffix("/") { base.removeLast() }
        guard var ws = URLComponents(string: base + Contract.Route.stream),
              let intent = URL(string: base + Contract.Route.intent),
              let conversation = URL(string: base + Contract.Route.conversation),
              let hand = URL(string: base + Contract.Route.hand),
              let snapshot = URL(string: base + Contract.Route.snapshot),
              let health = URL(string: base + Contract.Route.health) else { return nil }
        switch ws.scheme {
        case "http": ws.scheme = "ws"
        case "https": ws.scheme = "wss"
        default: return nil
        }
        guard let stream = ws.url else { return nil }
        self.stream = stream
        self.intent = intent
        self.conversation = conversation
        self.hand = hand
        self.snapshot = snapshot
        self.health = health
    }
}

/// Socket state as the client sees it (Store.conn is the UI's view of it).
enum SocketState: Equatable, Sendable {
    case connecting(attempt: Int)
    case connected
    case waiting(retryAt: Date, attempt: Int)
    case stopped

    var isConnected: Bool { self == .connected }
}

/// Reconnect delays (SPEC §4.15): 0.5 s doubling to 8 s, ±20 % jitter. The first retry after a healthy session or an
/// explicit 1012 close (plugin reload) is immediate-ish, because the new server generation is usually up at once.
enum Backoff {
    static let base: TimeInterval = Tokens.Timing.reconnectMin
    static let cap: TimeInterval = Tokens.Timing.reconnectMax
    static let fastRetry: TimeInterval = 0.25
    static let serviceRestartCloseCode = 1012

    static func delay(attempt: Int, closeCode: Int?, wasHealthy: Bool = false,
                      jitter: Double = Double.random(in: -1...1)) -> TimeInterval {
        if attempt == 0 && (wasHealthy || closeCode == serviceRestartCloseCode) { return fastRetry }
        let raw = min(cap, base * pow(2, Double(max(0, min(attempt, 16)))))
        return min(cap, max(0.1, raw * (1 + 0.2 * max(-1, min(1, jitter)))))
    }
}

@MainActor
final class BridgeClient: IntentTransport {
    struct Stats: Equatable, Sendable {
        var connects = 0
        var messages = 0
        var decodeFailures = 0
        var hellosSent = 0
        var resyncs = 0
        var snapshotFallbacks = 0
        var lastCloseCode: Int?
    }

    let endpoints: BridgeEndpoints
    private let token: String
    private let session: URLSession
    /// Build hash of this helper, sent in the client hello.
    var helperHash = "dev"

    /// Every decoded server message except bye / pong (handled here): hello (after the contract check), snapshot,
    /// patch, transient. Set to `store.handle` (or use `bind`).
    var onHandChanged: (String) -> Void = { _ in }
    var onMessage: (ServerMessage) -> Void = { _ in }
    var onState: (SocketState) -> Void = { _ in }
    /// Geometry and hotkey report for the client hello.
    var helloInfo: () -> (Geometry?, HotkeyReport?) = { (nil, nil) }
    /// Called after each (re)connect hello (resend presence / viewport).
    var onConnected: () -> Void = {}
    /// 401 from any route. Default: exit 66 so the supervisor respawns with a fresh token.
    var onUnauthorized: () -> Void = { ProcessLifecycle.terminate(.unauthorized, "bridge rejected the token (401)") }
    /// The server speaks another contract major. Default: exit 65 so the supervisor rebuilds.
    var onContractMismatch: (String) -> Void = { ProcessLifecycle.terminate(.contractMismatch, "contract mismatch: \($0)") }

    /// Silence on the socket longer than this triggers a WebSocket ping; a failed ping forces a reconnect.
    var silenceBeforePing: TimeInterval = 45
    var pingTimeout: TimeInterval = 10
    var watchdogInterval: TimeInterval = 15

    private(set) var stats = Stats()
    private(set) var state: SocketState = .stopped {
        didSet {
            guard state != oldValue else { return }
            onState(state)
            for sink in stateSinks { sink(state) }
        }
    }
    /// Extra observers installed by `bind` (so the app's own `onState` / `onConnected` stay untouched).
    private var stateSinks: [(SocketState) -> Void] = []
    private var connectedSinks: [() -> Void] = []

    private var runTask: Task<Void, Never>?
    private var watchdogTask: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var lastMessageAt = Date()
    private var unauthorized = false

    init(endpoints: BridgeEndpoints, token: String) {
        self.endpoints = endpoints
        self.token = token
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 60
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.connectionProxyDictionary = [:]
        session = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    convenience init?(handshake: Handshake) {
        guard ProcessLifecycle.isLoopback(handshake.baseUrl),
              let endpoints = BridgeEndpoints(baseUrl: handshake.baseUrl) else { return nil }
        self.init(endpoints: endpoints, token: handshake.token)
    }

    // MARK: Wiring

    /// Wires this client into the model (call once, before `start()`):
    /// messages → `store.handle`; a rev gap → `resync`; socket up / down → `store.socket(up:)` (stale after 5 s);
    /// after every (re)connect hello → the last viewport and presence again (the server forgot them).
    /// Composes with `onState` / `onConnected`, which stay free for the app.
    func bind(store: Store, viewport: ViewportReporter? = nil, presence: PresenceReporter? = nil) {
        onMessage = { [weak self, weak store] message in
            store?.handle(message)
            if case .snapshot = message, self?.socket != nil, self?.state.isConnected == true {
                store?.socket(up: true)
            }
        }
        store.onResync = { [weak self] rev in self?.resync(from: rev) }
        stateSinks.append { [weak store] state in
            if !state.isConnected { store?.socket(up: false) }
        }
        connectedSinks.append { [weak viewport, weak presence] in
            viewport?.resend()
            presence?.resend()
        }
        store.socket(up: false)
    }

    // MARK: Lifecycle

    func start() {
        guard runTask == nil else { return }
        runTask = Task { [weak self] in await self?.runLoop() }
    }

    /// After sleep / wake the socket may be dead without an error: ping it at the next watchdog tick.
    func probeSoon() {
        lastMessageAt = .distantPast
    }

    func stop() {
        runTask?.cancel()
        runTask = nil
        watchdogTask?.cancel()
        watchdogTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        state = .stopped
    }

    /// Sends a client message on the open socket (dropped when not connected; viewport / presence are resent).
    func send(_ message: ClientMessage) {
        guard let socket, state.isConnected, let data = try? message.jsonData() else { return }
        socket.send(.string(String(decoding: data, as: UTF8.self))) { error in
            if let error { Log.debug("bridge", "send failed: \(error.localizedDescription)") }
        }
    }

    private func runLoop() async {
        var attempt = 0
        while !Task.isCancelled && !unauthorized {
            state = .connecting(attempt: attempt)
            let outcome = await connectOnce()
            if unauthorized || Task.isCancelled { break }
            if outcome.receivedMessages { attempt = 0 }
            stats.lastCloseCode = outcome.closeCode
            if !outcome.receivedMessages {
                await snapshotFallback()
                if unauthorized || Task.isCancelled { break }
            }
            let delay = Backoff.delay(attempt: attempt, closeCode: outcome.closeCode, wasHealthy: outcome.receivedMessages)
            attempt += 1
            state = .waiting(retryAt: Date().addingTimeInterval(delay), attempt: attempt)
            Log.info("bridge", "socket ended (close=\(outcome.closeCode.map(String.init) ?? "-")"
                     + "\(outcome.error.map { ", \($0)" } ?? "")); retry in \(String(format: "%.2f", delay)) s")
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        if !unauthorized { state = .stopped }
    }

    private struct Outcome {
        var receivedMessages: Bool
        var closeCode: Int?
        var error: String?
    }

    private func connectOnce() async -> Outcome {
        var request = URLRequest(url: endpoints.stream)
        request.setValue(token, forHTTPHeaderField: Contract.tokenHeader)
        request.timeoutInterval = 15
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = 32 * 1024 * 1024
        socket = task
        stats.connects += 1
        lastMessageAt = Date()
        task.resume()
        startWatchdog(for: task)
        let baselineDeadline = Task {
            try? await Task.sleep(for: .seconds(Tokens.Timing.staleAfter))
            if !Task.isCancelled { task.cancel(with: .goingAway, reason: nil) }
        }
        defer {
            baselineDeadline.cancel()
            watchdogTask?.cancel()
            watchdogTask = nil
            if socket === task { socket = nil }
        }

        var received = false
        do {
            while !Task.isCancelled {
                let message = try await task.receive()
                lastMessageAt = Date()
                if let decoded = decode(message) {
                    if case .snapshot = decoded, state.isConnected {
                        received = true
                        baselineDeadline.cancel()
                    }
                    handle(decoded, hasBaseline: received)
                }
            }
            task.cancel(with: .goingAway, reason: nil)
            return Outcome(receivedMessages: received, closeCode: nil, error: nil)
        } catch {
            let status = (task.response as? HTTPURLResponse)?.statusCode
            if status == 401 {
                markUnauthorized()
                return Outcome(receivedMessages: received, closeCode: nil, error: "401")
            }
            // URLSession reports 1005 (no status) for server-initiated closes on macOS 26 even when the server sent
            // 1012, so the fast-retry rule keys off "the session was healthy", not only the code.
            let close = task.closeCode == .invalid ? nil : task.closeCode.rawValue
            let reason = status.map { "HTTP \($0)" } ?? (error as NSError).localizedDescription
            return Outcome(receivedMessages: received, closeCode: close, error: reason)
        }
    }

    private func decode(_ message: URLSessionWebSocketTask.Message) -> ServerMessage? {
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: return nil
        }
        let decoded: ServerMessage
        do {
            decoded = try ServerMessage.decode(data)
        } catch {
            stats.decodeFailures += 1
            Log.warn("bridge", "undecodable message (\(data.count) bytes): \(Self.describe(error))")
            return nil
        }
        stats.messages += 1
        return decoded
    }

    private func handle(_ decoded: ServerMessage, hasBaseline: Bool) {
        switch decoded {
        case .hello(let hello):
            guard Contract.sameMajor(hello.contract) else {
                onContractMismatch(hello.contract)
                return
            }
            state = .connected
            Log.info("bridge", "connected")
            onMessage(decoded)
            let (geometry, hotkey) = helloInfo()
            send(.hello(contract: Contract.id, helper: helperHash, geometry: geometry, hotkey: hotkey))
            stats.hellosSent += 1
            onConnected()
            for sink in connectedSinks { sink() }
        case .bye(let reason):
            if reason == .contract { onContractMismatch("bye") } else { Log.info("bridge", "server said bye (\(reason.rawValue))") }
        case .handChanged(let id):
            if hasBaseline { onHandChanged(id) }
        case .pong:
            break
        case .unknown(let type):
            Log.debug("bridge", "ignoring unknown message type \(type)")
        case .snapshot, .patch, .transient:
            if hasBaseline { onMessage(decoded) }
        }
    }

    /// The Store found a rev gap: ask for a fresh snapshot.
    func resync(from rev: Int) {
        stats.resyncs += 1
        send(.resync(rev: rev))
    }

    private func startWatchdog(for task: URLSessionWebSocketTask) {
        watchdogTask?.cancel()
        watchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64((self?.watchdogInterval ?? 15) * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                guard Date().timeIntervalSince(self.lastMessageAt) > self.silenceBeforePing else { continue }
                let alive = await Self.ping(task, timeout: self.pingTimeout)
                if Task.isCancelled { return }
                if alive {
                    self.lastMessageAt = Date()
                } else {
                    Log.warn("bridge", "ping timed out; reconnecting")
                    task.cancel(with: .goingAway, reason: nil)
                    return
                }
            }
        }
    }

    /// WebSocket-level ping with a timeout. Returns false on error or timeout.
    private static func ping(_ task: URLSessionWebSocketTask, timeout: TimeInterval) async -> Bool {
        final class Once: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<Bool, Never>?
            init(_ c: CheckedContinuation<Bool, Never>) { continuation = c }
            func resume(_ value: Bool) {
                lock.lock()
                let c = continuation
                continuation = nil
                lock.unlock()
                c?.resume(returning: value)
            }
        }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let once = Once(continuation)
            task.sendPing { error in once.resume(error == nil) }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { once.resume(false) }
        }
    }

    private func markUnauthorized() {
        guard !unauthorized else { return }
        unauthorized = true
        state = .stopped
        onUnauthorized()
    }

    // MARK: HTTP routes

    /// GET /v1/snapshot.
    func fetchSnapshot() async throws -> Snapshot {
        var request = URLRequest(url: endpoints.snapshot)
        request.setValue(token, forHTTPHeaderField: Contract.tokenHeader)
        request.setValue("application/json", forHTTPHeaderField: "accept")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 {
            markUnauthorized()
            throw URLError(.userAuthenticationRequired)
        }
        guard (200..<300).contains(status) else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Snapshot.self, from: data)
    }

    private func snapshotFallback() async {
        do {
            let snapshot = try await fetchSnapshot()
            stats.snapshotFallbacks += 1
            onMessage(.snapshot(snapshot))
        } catch {
            Log.debug("bridge", "snapshot fallback failed: \(Self.describe(error))")
        }
    }

    /// Images travel only on explicit submission, outside the replayable snapshot and intent logs.
    func hand(_ payload: HandRequest) async throws -> HandReply {
        try await privatePost(payload, to: endpoints.hand, timeout: 60)
    }

    func conversation(_ payload: ConversationRequest) async throws -> ConversationPage {
        try await privatePost(payload, to: endpoints.conversation, timeout: 10)
    }

    private func privatePost<Body: Encodable & Sendable, Reply: Decodable>(
        _ payload: Body, to endpoint: URL, timeout: TimeInterval
    ) async throws -> Reply {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue(token, forHTTPHeaderField: Contract.tokenHeader)
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try await Task.detached(priority: .userInitiated) {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes]
            return try encoder.encode(payload)
        }.value
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        if status == 401 { markUnauthorized() }
        guard status == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Reply.self, from: data)
    }

    /// POST /v1/intent. Never throws: transport errors become `offline`, server refusals their code.
    func post(_ intent: Intent) async -> IntentResult {
        var request = URLRequest(url: endpoints.intent)
        request.httpMethod = "POST"
        request.setValue(token, forHTTPHeaderField: Contract.tokenHeader)
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("application/json", forHTTPHeaderField: "accept")
        do {
            request.httpBody = try intent.jsonData()
        } catch {
            return .failed(code: .invalid, message: "encode: \(Self.describe(error))")
        }
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 {
                markUnauthorized()
                return .failed(code: .offline, message: "unauthorized")
            }
            guard let decoded = try? JSONDecoder().decode(IntentResult.self, from: data),
                  !decoded.isOK || (200..<300).contains(status) else {
                return .failed(code: .sdkError, message: "HTTP \(status)")
            }
            return decoded
        } catch {
            return .failed(code: .offline, message: Self.describe(error))
        }
    }

    static func describe(_ error: Error) -> String {
        if let decoding = error as? DecodingError {
            switch decoding {
            case .keyNotFound(let key, let ctx): return "missing \(key.stringValue) at \(ctx.codingPath.map(\.stringValue))"
            case .typeMismatch(_, let ctx), .valueNotFound(_, let ctx), .dataCorrupted(let ctx):
                return "\(ctx.debugDescription) at \(ctx.codingPath.map(\.stringValue))"
            @unknown default: return "\(decoding)"
            }
        }
        return (error as NSError).localizedDescription
    }
}

/// The helper follows no redirects (SPEC §10.6: loopback only, refuse redirects).
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
