import Foundation

/// URLs of the plugin's token routes, derived from the handshake `baseUrl`
/// (`http://127.0.0.1:<port>/api/v1/plugins/<pluginId>/http`).
struct BridgeEndpoints: Equatable, Sendable {
    var events: URL
    var command: URL
    var snapshot: URL

    init(events: URL, command: URL, snapshot: URL) {
        self.events = events; self.command = command; self.snapshot = snapshot
    }

    init?(baseUrl: String) {
        var base = baseUrl
        while base.hasSuffix("/") { base.removeLast() }
        guard var ws = URLComponents(string: base + "/events"),
              let command = URL(string: base + "/command"),
              let snapshot = URL(string: base + "/snapshot") else { return nil }
        switch ws.scheme {
        case "http": ws.scheme = "ws"
        case "https": ws.scheme = "wss"
        default: return nil
        }
        guard let events = ws.url else { return nil }
        self.init(events: events, command: command, snapshot: snapshot)
    }
}

enum ConnectionState: Equatable, Sendable {
    case connecting(attempt: Int)
    case connected
    case waiting(retryAt: Date, attempt: Int)
    case stopped

    var isConnected: Bool { self == .connected }
}

/// Reconnect delays: exponential from 0.5 s, capped at 30 s, ±20 % jitter. The first retry after a healthy session
/// (or an explicit 1012 close: plugin reload / service restart) is fast, because the new server generation is
/// usually up within a second.
enum Backoff {
    static let base: TimeInterval = 0.5
    static let cap: TimeInterval = 30
    static let fastRetry: TimeInterval = 0.25
    static let serviceRestartCloseCode = 1012

    static func delay(attempt: Int, closeCode: Int?, wasHealthy: Bool = false,
                      jitter: Double = Double.random(in: -1...1)) -> TimeInterval {
        if attempt == 0 && (wasHealthy || closeCode == serviceRestartCloseCode) { return fastRetry }
        let raw = min(cap, base * pow(2, Double(max(0, min(attempt, 16)))))
        return max(0.1, raw * (1 + 0.2 * max(-1, min(1, jitter))))
    }
}

/// Anything that can execute a command (the real bridge, or a dry-run sender in --render / tests).
@MainActor
protocol CommandSending: AnyObject {
    func send(_ command: Command) async -> CommandResult
}

/// Authenticated localhost bridge to the plugin server:
/// WS `<base>/events` (ServerMessage stream) with backoff reconnect, POST `<base>/command`, GET `<base>/snapshot`.
@MainActor
final class BridgeClient: CommandSending {
    struct Stats: Equatable, Sendable {
        var connects = 0
        var messages = 0
        var decodeFailures = 0
        var pongsSent = 0
        var snapshotFallbacks = 0
        var lastCloseCode: Int?
    }

    let endpoints: BridgeEndpoints
    private let token: String
    private let session: URLSession

    /// Every decoded message except `ping` (answered here).
    var onMessage: (ServerMessage) -> Void = { _ in }
    var onState: (ConnectionState) -> Void = { _ in }
    /// 401 from any route. Default: exit with `ExitCode.unauthorized` so the supervisor respawns with a fresh token.
    var onUnauthorized: () -> Void = { ProcessLifecycle.exitUnauthorized() }

    /// Silence on the socket longer than this triggers a WebSocket ping; a failed ping forces a reconnect.
    var silenceBeforePing: TimeInterval = 45
    var pingTimeout: TimeInterval = 10
    /// How often the watchdog wakes up while connected (one cheap timer; nothing else polls).
    var watchdogInterval: TimeInterval = 15

    private(set) var stats = Stats()
    private(set) var state: ConnectionState = .stopped {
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
        session = URLSession(configuration: config)
    }

    deinit {
        session.invalidateAndCancel()
    }

    convenience init?(handshake: Handshake) {
        guard let endpoints = BridgeEndpoints(baseUrl: handshake.baseUrl) else { return nil }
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

    private func runLoop() async {
        var attempt = 0
        while !Task.isCancelled && !unauthorized {
            state = .connecting(attempt: attempt)
            let outcome = await connectOnce()
            if unauthorized || Task.isCancelled { break }
            if outcome.receivedMessages { attempt = 0 }
            stats.lastCloseCode = outcome.closeCode
            if !outcome.receivedMessages {
                // The socket never delivered anything: keep the UI fresh from the plain HTTP route meanwhile.
                await snapshotFallback()
                if unauthorized || Task.isCancelled { break }
            }
            let delay = Backoff.delay(attempt: attempt, closeCode: outcome.closeCode,
                                      wasHealthy: outcome.receivedMessages)
            attempt += 1
            state = .waiting(retryAt: Date().addingTimeInterval(delay), attempt: attempt)
            Log.info("bridge: socket ended (close=\(outcome.closeCode.map(String.init) ?? "-")"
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
        var request = URLRequest(url: endpoints.events)
        request.setValue(token, forHTTPHeaderField: Brand.tokenHeader)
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
                    Log.info("bridge: connected")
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
            // Note: URLSession reports 1005 (no status) for server-initiated closes on macOS 26.3 even when the
            // server sent 1012, so the fast-retry rule keys off "the session was healthy", not the code.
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
            Log.warn("bridge: undecodable message (\(data.count) bytes): \(Self.describe(error))")
            return
        }
        stats.messages += 1
        switch decoded {
        case .ping(let at):
            Task { [weak self] in
                guard let self else { return }
                let result = await self.send(.pong(at: at))
                if result.ok { self.stats.pongsSent += 1 }
            }
        case .unknown(let type):
            Log.debug("bridge: ignoring unknown message type \(type)")
        default:
            onMessage(decoded)
        }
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
                    Log.warn("bridge: ping timed out; reconnecting")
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

    /// GET <base>/snapshot.
    func fetchSnapshot() async throws -> Snapshot {
        var request = URLRequest(url: endpoints.snapshot)
        request.setValue(token, forHTTPHeaderField: Brand.tokenHeader)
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
            Log.debug("bridge: snapshot fallback failed: \(Self.describe(error))")
        }
    }

    /// POST <base>/command. Never throws: transport and server errors become `ok:false`.
    func send(_ command: Command) async -> CommandResult {
        var request = URLRequest(url: endpoints.command)
        request.httpMethod = "POST"
        request.setValue(token, forHTTPHeaderField: Brand.tokenHeader)
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("application/json", forHTTPHeaderField: "accept")
        do {
            request.httpBody = try command.jsonData()
        } catch {
            return .failure("encode: \(Self.describe(error))")
        }
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 {
                markUnauthorized()
                return .failure("unauthorized")
            }
            let decoded = try? JSONDecoder().decode(CommandResult.self, from: data)
            if (200..<300).contains(status) {
                return decoded ?? .success()
            }
            if let decoded, !decoded.ok { return decoded }
            return .failure("HTTP \(status)")
        } catch {
            return .failure(Self.describe(error))
        }
    }

    private static func describe(_ error: Error) -> String {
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

/// Command sink used by `--render`, previews and tests: records commands, answers ok.
@MainActor
final class DryRunSender: CommandSending {
    private(set) var sent: [Command] = []
    var result: CommandResult = .success("dry-run")

    func send(_ command: Command) async -> CommandResult {
        sent.append(command)
        return result
    }
}
