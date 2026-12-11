import CryptoKit
import Foundation
import Network

/// Minimal HTTP/1.1 + WebSocket server on 127.0.0.1 used only by `--selftest` to exercise `BridgeClient` end to end
/// on contract domovoy.v1: token header, hello → client hello, snapshot, transient, unknown types, 1012 reconnect,
/// 401 handling, GET /v1/snapshot fallback, POST /v1/intent. Owned by WP-7 (tests/QA); WP-0 ported it to v1.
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
    private var _clientFrames: [String] = []
    /// JSON frames sent on every accepted socket, in order (hello, snapshot, …).
    let frames: [String]
    /// GET /v1/snapshot body.
    let snapshotBody: String
    /// Close the first accepted socket with this code after sending the frames (nil = keep open).
    let firstCloseCode: UInt16?

    var port: UInt16 { listener.port?.rawValue ?? 0 }

    init(token: String, frames: [String], snapshotBody: String, firstCloseCode: UInt16?) throws {
        self.token = token
        self.frames = frames
        self.snapshotBody = snapshotBody
        self.firstCloseCode = firstCloseCode
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
    }

    var wsAccepted: Int { lock.withLock { _wsAccepted } }
    var wsRejected: Int { lock.withLock { _wsRejected } }
    var requests: [Request] { lock.withLock { _requests } }
    /// Text frames the client sent (unmasked).
    var clientFrames: [String] { lock.withLock { _clientFrames } }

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
        let authorized = request.headers[Contract.tokenHeader] == token
        if request.headers["upgrade"]?.lowercased() == "websocket" {
            guard request.path.hasSuffix(Contract.Route.stream) else {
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
        case ("GET", let p) where p.hasSuffix(Contract.Route.snapshot):
            respond(connection, status: "200 OK", body: snapshotBody)
        case ("POST", let p) where p.hasSuffix(Contract.Route.intent):
            let body = String(decoding: request.body, as: UTF8.self)
            respond(connection, status: "200 OK",
                    body: body.contains(#""type":"open""#) ? #"{"ok":true,"flash":null,"delivered":1}"#
                        : #"{"ok":false,"code":"already_resolved"}"#)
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
        for frame in frames { payload.append(Self.frame(text: frame)) }
        payload.append(Self.frame(text: #"{"type":"brand-new-message","x":1}"#))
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

    /// Read client frames (hello, resync, pings, close), record text frames, keep the socket healthy.
    private func drain(_ connection: NWConnection, buffer: Data = Data()) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            while let (text, used) = Self.unmask(buffer) {
                if let text { self.lock.withLock { self._clientFrames.append(text) } }
                buffer.removeFirst(used)
            }
            if complete || error != nil { return }
            self.drain(connection, buffer: buffer)
        }
    }

    /// Parses one masked client frame: (text or nil for control frames, bytes used); nil when incomplete.
    static func unmask(_ data: Data) -> (String?, Int)? {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return nil }
        let opcode = bytes[0] & 0x0F
        let masked = bytes[1] & 0x80 != 0
        var length = Int(bytes[1] & 0x7F)
        var offset = 2
        if length == 126 {
            guard bytes.count >= 4 else { return nil }
            length = Int(bytes[2]) << 8 | Int(bytes[3])
            offset = 4
        } else if length == 127 {
            guard bytes.count >= 10 else { return nil }
            length = bytes[2..<10].reduce(0) { $0 << 8 | Int($1) }
            offset = 10
        }
        let maskOffset = offset
        if masked { offset += 4 }
        guard bytes.count >= offset + length else { return nil }
        var payload = Array(bytes[offset..<(offset + length)])
        if masked {
            let key = Array(bytes[maskOffset..<(maskOffset + 4)])
            for i in payload.indices { payload[i] ^= key[i % 4] }
        }
        return (opcode == 0x1 ? String(decoding: payload, as: UTF8.self) : nil, offset + length)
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

    static func text(_ dir: URL, _ name: String) -> String {
        (try? String(contentsOf: dir.appendingPathComponent("\(name).json"), encoding: .utf8))?
            .replacingOccurrences(of: "\n", with: "") ?? "{}"
    }

    static func run(_ t: SelfTest.Run, fixturesDir dir: URL) async {
        t.begin("bridge")
        let token = "selftest-token"
        let snapshot = text(dir, "snapshot-busy")
        let hello = #"{"type":"hello","contract":"domovoy.v1","plugin":"0.1.0","rev":41}"#
        guard let server = try? LoopbackBridgeServer(token: token, frames: [hello, snapshot, text(dir, "transient-alert")],
                                                     snapshotBody: snapshot, firstCloseCode: 1012),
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
        t.check(endpoints.stream.absoluteString.hasPrefix("ws://") && endpoints.stream.path.hasSuffix("/v1/stream"), "ws URL")

        // 1. Good token: hello → client hello, snapshot, transient; 1012 close → fast reconnect.
        let store = Store()
        var transients: [String] = []
        store.onTransient = { transients.append($0.id) }
        let client = BridgeClient(endpoints: endpoints, token: token)
        client.helperHash = "selftest"
        var unauthorizedGood = 0
        var mismatches = 0
        client.onUnauthorized = { unauthorizedGood += 1 }
        client.onContractMismatch = { _ in mismatches += 1 }
        client.helloInfo = { (StageGeometry.thisMac.report(ear: 28), HotkeyReport(chord: "ctrl+option+k", ok: true, error: nil)) }
        client.onMessage = { store.handle($0) }
        client.start()
        let firstClosedAt = Date()
        let reconnected = await waitUntil(6) { server.wsAccepted >= 2 && client.stats.hellosSent >= 2 && client.state == .connected }
        t.check(reconnected, "reconnects after the server's 1012 close and says hello on both sockets",
                "accepted=\(server.wsAccepted) hellos=\(client.stats.hellosSent) state=\(client.state)")
        t.check(store.hasSnapshot && store.snap.families.count >= 8, "snapshot applied from the socket")
        t.equal(transients, ["tr_alert_0001"], "transient delivered once (de-duplicated across reconnects)")
        let sentHello = server.clientFrames.first { $0.contains(#""type":"hello""#) } ?? ""
        t.check(sentHello.contains(#""contract":"domovoy.v1""#) && sentHello.contains(#""helper":"selftest""#)
                && sentHello.contains(#""chord":"ctrl+option+k""#), "client hello carries contract, hash, hotkey", sentHello)
        let upgrades = server.requests.filter { $0.headers["upgrade"] != nil }
        t.check(upgrades.allSatisfy { $0.headers[Contract.tokenHeader] == token && $0.path.hasSuffix(Contract.Route.stream) },
                "socket upgrade carries the token header")
        t.equal(client.stats.decodeFailures, 0, "no decode failures (unknown types ignored)")
        t.check(Date().timeIntervalSince(firstClosedAt) < 3, "reconnect is fast after a healthy session")
        t.equal(mismatches, 0, "no contract mismatch")

        client.resync(from: 41)
        let resynced = await waitUntil(2) { server.clientFrames.contains { $0.contains(#""type":"resync""#) } }
        t.check(resynced, "resync is sent on the socket")

        let opened = await client.post(.open(threadId: "thr_a"))
        t.equal(opened, .ok(IntentSuccess(flash: nil, delivered: 1)), "POST /v1/intent → IntentResult")
        let refused = await client.post(.decide(requestId: "r", decision: .deny))
        t.equal(refused, .failed(code: .alreadyResolved, message: nil), "refusal code decoded")
        let intentBody = server.requests.last { $0.path.hasSuffix(Contract.Route.intent) }.map { String(decoding: $0.body, as: UTF8.self) }
        t.equal(intentBody, #"{"decision":"deny","requestId":"r","type":"decide"}"#, "intent body is exact JSON")
        let fetched = try? await client.fetchSnapshot()
        t.equal(fetched?.rev, 41, "GET /v1/snapshot")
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
        let badResult = await badSend.post(.stop(threadId: "x", family: false))
        t.check(!badResult.isOK && unauthorizedSend == 1, "401 on POST /v1/intent → unauthorized")
        bad.stop()

        // 3. Socket route missing: keep the UI fresh from GET /v1/snapshot.
        var noSocket = endpoints
        noSocket.stream = URL(string: "ws://127.0.0.1:\(server.port)/missing")!
        let fallbackStore = Store()
        let fallback = BridgeClient(endpoints: noSocket, token: token)
        fallback.onUnauthorized = {}
        fallback.onMessage = { fallbackStore.handle($0) }
        fallback.start()
        let fellBack = await waitUntil(4) { fallbackStore.hasSnapshot }
        t.check(fellBack && fallback.stats.snapshotFallbacks >= 1, "snapshot fallback while the socket fails")
        fallback.stop()

        // 4. A server of another major: hello → contract mismatch.
        let v2Server = try? LoopbackBridgeServer(token: token, frames: [#"{"type":"hello","contract":"domovoy.v2","plugin":"9","rev":0}"#],
                                                 snapshotBody: snapshot, firstCloseCode: nil)
        if let v2Server, await v2Server.start(), let e2 = BridgeEndpoints(baseUrl: "http://127.0.0.1:\(v2Server.port)/x") {
            let c2 = BridgeClient(endpoints: e2, token: token)
            var mismatch: String?
            c2.onContractMismatch = { mismatch = $0 }
            c2.start()
            let saw = await waitUntil(3) { mismatch != nil }
            t.check(saw && mismatch == "domovoy.v2", "hello of another major → contract mismatch (exit 65 path)")
            c2.stop()
            v2Server.stop()
        } else { t.check(false, "second loopback server") }
    }
}
