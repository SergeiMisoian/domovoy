import Foundation

// Authenticated loopback bridge to the plugin on contract domovoy.v1 (SPEC §10.6, §4.15). Owned by WP-4.
// WP-0 moved the foundation client onto v1: WS /v1/stream (hello → snapshot → patches / transients), client hello
// with geometry + hotkey, resync on a rev gap, POST /v1/intent → IntentResult, GET /v1/snapshot fallback,
// bye{contract} → exit 65, 401 → exit 66, backoff 0.5 → 8 s jittered, 1012 / healthy close → at once.
// TODO(WP-4): presence / viewport resend after reconnect (ViewportReporter.resend), stale timer feeding Store.conn.

/// URLs of the plugin's token routes, derived from the handshake `baseUrl`
/// (`http://127.0.0.1:<port>/api/v1/plugins/domovoy/http`).
struct BridgeEndpoints: Equatable, Sendable {
    var stream: URL
    var intent: URL
    var snapshot: URL
    var health: URL

    init(stream: URL, intent: URL, snapshot: URL, health: URL) {
        self.stream = stream; self.intent = intent; self.snapshot = snapshot; self.health = health
    }

    init?(baseUrl: String) {
        var base = baseUrl
        while base.hasSuffix("/") { base.removeLast() }
        guard var ws = URLComponents(string: base + Contract.Route.stream),
              let intent = URL(string: base + Contract.Route.intent),
              let snapshot = URL(string: base + Contract.Route.snapshot),
              let health = URL(string: base + Contract.Route.health) else { return nil }
        switch ws.scheme {
        case "http": ws.scheme = "ws"
        case "https": ws.scheme = "wss"
        default: return nil
        }
        guard let stream = ws.url else { return nil }
        self.init(stream: stream, intent: intent, snapshot: snapshot, health: health)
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
        return max(0.1, raw * (1 + 0.2 * max(-1, min(1, jitter))))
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

    /// Every decoded server message except hello / bye / pong (handled here). Set to `store.handle`.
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
        didSet { if state != oldValue { onState(state) } }
    }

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
        defer {
            watchdogTask?.cancel()
            watchdogTask = nil
            if socket === task { socket = nil }
        }

        var received = false
        do {
            while !Task.isCancelled {
                let message = try await task.receive()
                lastMessageAt = Date()
                if !received {
                    received = true
                    state = .connected
                    Log.info("bridge", "connected")
                }
                handle(message)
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

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data
        switch message {
        case .string(let text): data = Data(text.utf8)
        case .data(let bytes): data = bytes
        @unknown default: return
        }
        let decoded: ServerMessage
        do {
            decoded = try ServerMessage.decode(data)
        } catch {
            stats.decodeFailures += 1
            Log.warn("bridge", "undecodable message (\(data.count) bytes): \(Self.describe(error))")
            return
        }
        stats.messages += 1
        switch decoded {
        case .hello(let hello):
            guard Contract.sameMajor(hello.contract) else {
                onContractMismatch(hello.contract)
                return
            }
            let (geometry, hotkey) = helloInfo()
            send(.hello(contract: Contract.id, helper: helperHash, geometry: geometry, hotkey: hotkey))
            stats.hellosSent += 1
            onConnected()
        case .bye(let reason):
            if reason == .contract { onContractMismatch("bye") }
        case .pong:
            break
        case .unknown(let type):
            Log.debug("bridge", "ignoring unknown message type \(type)")
        case .snapshot, .patch, .transient:
            onMessage(decoded)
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
            if let decoded = try? JSONDecoder().decode(IntentResult.self, from: data) { return decoded }
            return (200..<300).contains(status)
                ? .ok(IntentSuccess(flash: nil))
                : .failed(code: .sdkError, message: "HTTP \(status)")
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
