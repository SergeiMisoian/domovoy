import CryptoKit
import Foundation
import Network

/// Minimal HTTP/1.1 + WebSocket server on 127.0.0.1 used only by `--selftest` to exercise `BridgeClient`
/// end to end (token header, first-message snapshot, ping → pong, 1012 reconnect, 401 handling, snapshot fallback).
final class LoopbackBridgeServer: @unchecked Sendable {
    struct Request: Sendable {
        var method: String
        var path: String
        var headers: [String: String]
        var body: Data
    }

    let token: String
    private let listener: NWListener
    private let queue = DispatchQueue(label: "selftest.loopback")
    private let lock = NSLock()
    private var _wsAccepted = 0
    private var _wsRejected = 0
    private var _requests: [Request] = []
    private var openSockets: [NWConnection] = []
    /// JSON frames sent on every accepted socket, in order.
    let snapshotFrame: String
    /// Close the first accepted socket with this code after sending the frames (nil = keep open).
    let firstCloseCode: UInt16?

    var port: UInt16 { listener.port?.rawValue ?? 0 }

    init(token: String, snapshotFrame: String, firstCloseCode: UInt16?) throws {
        self.token = token
        self.snapshotFrame = snapshotFrame
        self.firstCloseCode = firstCloseCode
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
    }

    var wsAccepted: Int { lock.withLock { _wsAccepted } }
    var wsRejected: Int { lock.withLock { _wsRejected } }
    var requests: [Request] { lock.withLock { _requests } }

    func start() async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let once = OnceFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: if once.set() { continuation.resume(returning: true) }
                case .failed, .cancelled: if once.set() { continuation.resume(returning: false) }
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener.cancel()
        lock.withLock {
            openSockets.forEach { $0.cancel() }
            openSockets.removeAll()
        }
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        readRequest(connection, buffer: Data())
    }

    private func readRequest(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let request = Self.parse(buffer) {
                self.handle(request, on: connection)
            } else if complete || error != nil {
                connection.cancel()
            } else {
                self.readRequest(connection, buffer: buffer)
            }
        }
    }

    static func parse(_ buffer: Data) -> Request? {
        guard let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: buffer[..<headerEnd.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = headerEnd.upperBound
        guard buffer.count - bodyStart >= length else { return nil }
        return Request(method: String(requestLine[0]), path: String(requestLine[1]), headers: headers,
                       body: buffer.subdata(in: bodyStart..<(bodyStart + length)))
    }

    private func handle(_ request: Request, on connection: NWConnection) {
        lock.withLock { _requests.append(request) }
        let authorized = request.headers[Brand.tokenHeader] == token
        if request.headers["upgrade"]?.lowercased() == "websocket" {
            guard request.path.hasSuffix("/events") else {
                return respond(connection, status: "404 Not Found", body: "{}")
            }
            guard authorized else {
                lock.withLock { _wsRejected += 1 }
                return respond(connection, status: "401 Unauthorized", body: #"{"error":"bad token"}"#)
            }
            return upgrade(connection, key: request.headers["sec-websocket-key"] ?? "")
        }
        guard authorized else { return respond(connection, status: "401 Unauthorized", body: #"{"error":"bad token"}"#) }
        switch (request.method, request.path.split(separator: "?").first.map(String.init) ?? request.path) {
        case ("GET", let p) where p.hasSuffix("/snapshot"):
            let snapshot = (try? JSONSerialization.jsonObject(with: Data(snapshotFrame.utf8)) as? [String: Any])?["snapshot"]
            let body = snapshot.flatMap { try? JSONSerialization.data(withJSONObject: $0) }.map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            respond(connection, status: "200 OK", body: body)
        case ("POST", let p) where p.hasSuffix("/command"):
            respond(connection, status: "200 OK", body: #"{"ok":true,"message":"delivered=1"}"#)
        default:
            respond(connection, status: "404 Not Found", body: #"{"ok":false,"error":"no route"}"#)
        }
    }

    private func respond(_ connection: NWConnection, status: String, body: String) {
        let bytes = Data(body.utf8)
        let head = "HTTP/1.1 \(status)\r\ncontent-type: application/json\r\ncontent-length: \(bytes.count)\r\nconnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + bytes, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func upgrade(_ connection: NWConnection, key: String) {
        let accept = Data(Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))).base64EncodedString()
        let head = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
        let index = lock.withLock { () -> Int in
            _wsAccepted += 1
            openSockets.append(connection)
            return _wsAccepted
        }
        var payload = Data(head.utf8)
        payload.append(Self.frame(text: snapshotFrame))
        payload.append(Self.frame(text: #"{"type":"ping","at":4242}"#))
        payload.append(Self.frame(text: #"{"type":"brand-new-message","x":1}"#))
        payload.append(Self.frame(text: #"{"type":"live","live":true}"#))
        connection.send(content: payload, completion: .contentProcessed { _ in })
        if index == 1, let code = firstCloseCode {
            queue.asyncAfter(deadline: .now() + 0.4) {
                connection.send(content: Self.closeFrame(code: code), completion: .contentProcessed { _ in
                    self.queue.asyncAfter(deadline: .now() + 0.2) { connection.cancel() }
                })
            }
        }
        drain(connection)
    }

    /// Read and discard client frames (pings, close) so the socket stays healthy.
    private func drain(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] _, _, complete, error in
            if complete || error != nil { return }
            self?.drain(connection)
        }
    }

    static func frame(text: String) -> Data {
        let bytes = Data(text.utf8)
        var out = Data([0x81])
        if bytes.count < 126 {
            out.append(UInt8(bytes.count))
        } else if bytes.count <= 0xFFFF {
            out.append(126)
            out.append(UInt8(bytes.count >> 8))
            out.append(UInt8(bytes.count & 0xFF))
        } else {
            out.append(127)
            for shift in stride(from: 56, through: 0, by: -8) { out.append(UInt8((UInt64(bytes.count) >> UInt64(shift)) & 0xFF)) }
        }
        out.append(bytes)
        return out
    }

    static func closeFrame(code: UInt16) -> Data {
        Data([0x88, 0x02, UInt8(code >> 8), UInt8(code & 0xFF)])
    }
}

private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func set() -> Bool {
        lock.withLock {
            if done { return false }
            done = true
            return true
        }
    }
}

@MainActor
enum BridgeSelfTest {
    static func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    static func run(_ t: SelfTest.Run) async {
        t.begin("bridge")
        let token = "selftest-token"
        guard let server = try? LoopbackBridgeServer(token: token, snapshotFrame: SelfTest.snapshotJSON, firstCloseCode: 1012),
              await server.start() else {
            t.check(false, "loopback server starts")
            return
        }
        defer { server.stop() }
        let base = "http://127.0.0.1:\(server.port)/api/v1/plugins/\(Brand.pluginId)/http"
        guard let endpoints = BridgeEndpoints(baseUrl: base) else {
            t.check(false, "endpoints")
            return
        }

        // 1. Good token: snapshot first, ping → pong (POST /command), 1012 close → fast reconnect.
        let store = AppStore()
        store.schedulesTimers = false
        let client = BridgeClient(endpoints: endpoints, token: token)
        var unauthorizedGood = 0
        client.onUnauthorized = { unauthorizedGood += 1 }
        client.onMessage = { store.apply($0) }
        client.onState = { store.setConnection($0) }
        client.start()
        let firstClosedAt = Date()
        let reconnected = await waitUntil(6) {
            server.wsAccepted >= 2 && client.stats.pongsSent >= 2 && client.state == .connected
        }
        t.check(reconnected, "reconnects after the server's 1012 close and answers pings on both sockets",
                "accepted=\(server.wsAccepted) close=\(String(describing: client.stats.lastCloseCode)) pongs=\(client.stats.pongsSent) state=\(client.state)")
        t.check(store.hasSnapshot && store.threads.count == 5, "snapshot applied from the socket", "\(store.threads.count)")
        t.equal(store.connection, .connected, "store sees connected")
        let pongs = server.requests.filter { $0.method == "POST" && String(decoding: $0.body, as: UTF8.self).contains(#""type":"pong""#) }
        t.check(!pongs.isEmpty, "pong POSTed to /command")
        t.check(pongs.allSatisfy { $0.headers[Brand.tokenHeader] == token }, "pong carries the token header")
        t.check(String(decoding: pongs.first?.body ?? Data(), as: UTF8.self).contains(#""at":4242"#), "pong echoes ping.at")
        let upgrades = server.requests.filter { $0.headers["upgrade"] != nil }
        t.check(upgrades.allSatisfy { $0.headers[Brand.tokenHeader] == token && $0.path.hasSuffix("/events") },
                "socket upgrade carries the token header")
        t.equal(client.stats.decodeFailures, 0, "no decode failures (unknown types ignored)")
        t.check(Date().timeIntervalSince(firstClosedAt) < 3, "reconnect is fast after a healthy session")

        let result = await client.send(.open(threadId: "thr_a"))
        t.check(result.ok && result.delivered == 1, "POST /command → CommandResult", "\(result)")
        let snapshot = try? await client.fetchSnapshot()
        t.equal(snapshot?.threads.count, 5, "GET /snapshot")
        t.equal(unauthorizedGood, 0, "no 401 with the right token")
        client.stop()
        t.equal(client.state, .stopped, "stop")

        // 2. Wrong token: the socket upgrade gets 401 → onUnauthorized once, no reconnect loop.
        let bad = BridgeClient(endpoints: endpoints, token: "wrong")
        var unauthorizedBad = 0
        bad.onUnauthorized = { unauthorizedBad += 1 }
        let rejectedBefore = server.wsRejected
        bad.start()
        let saw401 = await waitUntil(4) { unauthorizedBad > 0 }
        try? await Task.sleep(nanoseconds: 800_000_000)
        t.check(saw401, "401 on the socket triggers the unauthorized exit path")
        t.equal(unauthorizedBad, 1, "unauthorized reported once")
        t.equal(server.wsRejected - rejectedBefore, 1, "no reconnect after 401")
        let badSend = BridgeClient(endpoints: endpoints, token: "wrong")
        var unauthorizedSend = 0
        badSend.onUnauthorized = { unauthorizedSend += 1 }
        let badResult = await badSend.send(.stop(threadId: "x"))
        t.check(!badResult.ok && unauthorizedSend == 1, "401 on POST /command → unauthorized")
        bad.stop()

        // 3. Socket route missing: keep the UI fresh from GET /snapshot.
        var noSocket = endpoints
        noSocket.events = URL(string: "ws://127.0.0.1:\(server.port)/missing")!
        let fallbackStore = AppStore()
        fallbackStore.schedulesTimers = false
        let fallback = BridgeClient(endpoints: noSocket, token: token)
        fallback.onUnauthorized = {}
        fallback.onMessage = { fallbackStore.apply($0) }
        fallback.start()
        let fellBack = await waitUntil(4) { fallbackStore.hasSnapshot }
        t.check(fellBack && fallback.stats.snapshotFallbacks >= 1, "snapshot fallback while the socket fails")
        if case .waiting = fallback.state { t.check(true, "waiting with backoff") } else if case .connecting = fallback.state {
            t.check(true, "retrying")
        } else { t.check(false, "backoff state", "\(fallback.state)") }
        fallback.stop()
    }
}
