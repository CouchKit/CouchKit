import XCTest
import Foundation
import Network
import JavaScriptCore
@testable import CouchKit

/// Lightweight in-process loopback mock `@couchkit/relay` HTTP + RFC 6455 WebSocket server for deterministic
/// end-to-end tests of `CouchPadRelayBackend` and `CouchPadServer`.
private final class LoopbackMockRelayServer: @unchecked Sendable {
    enum HelloBehavior {
        case welcome(proto: Int = 1, joinURL: String? = nil)
        case holdWelcome
        case error(code: String, message: String, min: Int? = nil, max: Int? = nil, closeAfter: Bool = true)
    }

    private struct LargeWSBuffer {
        var raw = Data()
        var fragmentOpcode: UInt8?
        var fragmentPayload = Data()
    }

    private static let headerTerminator = Data([0x0D, 0x0A, 0x0D, 0x0A])
    private static let maxFrameBytes = 4 * 1024 * 1024

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "io.github.couchkit.tests.mock-relay")
    private var listener: NWListener?
    private var openConns: [ObjectIdentifier: NWConnection] = [:]
    private var wsBuffers: [ObjectIdentifier: LargeWSBuffer] = [:]
    private var activeTVConn: NWConnection?
    private var activeTVConnId: ObjectIdentifier?

    private(set) var port: UInt16 = 0
    var roomCode = "ABCDEF1234"
    var tvSecret = "sec_base64url_ABCDEF1234"
    var roomProtoMin = 1
    var roomProtoMax = 1
    var helloBehavior: HelloBehavior = .welcome()
    var customRoomHandler: (() -> (statusLine: String, json: [String: Any]))?

    private var _roomRequests: [String] = []
    private var _wsConnectPaths: [String] = []
    private var _receivedFrames: [[String: Any]] = []
    private var _tvDisconnectCount = 0

    var roomRequests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _roomRequests
    }

    var wsConnectPaths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _wsConnectPaths
    }

    var hasActiveTVSocket: Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeTVConn != nil
    }

    var tvDisconnectCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return _tvDisconnectCount
    }

    func receivedFrames(matching predicate: ([String: Any]) -> Bool = { _ in true }) -> [[String: Any]] {
        lock.lock()
        let copy = _receivedFrames
        lock.unlock()
        return copy.filter(predicate)
    }

    func clearReceivedFrames() {
        lock.lock()
        _receivedFrames.removeAll()
        lock.unlock()
    }

    var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    var defaultHTTPSJoinURL: String {
        "https://relay.couchkit.test/r/\(roomCode)/pad"
    }

    func start() throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let l = try NWListener(using: params)
        let readySem = DispatchSemaphore(value: 0)
        l.stateUpdateHandler = { [weak self, weak l] state in
            if case .ready = state, let p = l?.port?.rawValue {
                self?.lock.lock()
                self?.port = p
                self?.lock.unlock()
                readySem.signal()
            }
        }
        l.newConnectionHandler = { [weak self] conn in
            self?.acceptConnection(conn)
        }
        listener = l
        l.start(queue: queue)
        guard readySem.wait(timeout: .now() + 5.0) == .success, port != 0 else {
            throw NSError(domain: "LoopbackMockRelayServer", code: 1, userInfo: [NSLocalizedDescriptionKey: "Mock relay listener failed to bind"])
        }
    }

    func stop() {
        lock.lock()
        let l = listener
        listener = nil
        let conns = Array(openConns.values)
        openConns.removeAll()
        wsBuffers.removeAll()
        activeTVConn = nil
        activeTVConnId = nil
        lock.unlock()

        l?.cancel()
        for c in conns { c.cancel() }
    }

    func sendToTV(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
        lock.lock()
        let conn = activeTVConn
        lock.unlock()
        guard let conn else { return }
        let frame = CouchPadServer.encodeWSFrame(opcode: 0x1, payload: data)
        conn.send(content: frame, completion: .contentProcessed { _ in })
    }

    func dropActiveTVWebSocket() {
        lock.lock()
        let conn = activeTVConn
        if let id = activeTVConnId {
            openConns.removeValue(forKey: id)
            wsBuffers.removeValue(forKey: id)
        }
        activeTVConn = nil
        activeTVConnId = nil
        if conn != nil {
            _tvDisconnectCount += 1
        }
        lock.unlock()
        conn?.cancel()
    }

    private func acceptConnection(_ conn: NWConnection) {
        let id = ObjectIdentifier(conn)
        lock.lock()
        openConns[id] = conn
        lock.unlock()

        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.handleConnectionClosed(id)
            default:
                break
            }
        }
        conn.start(queue: queue)
        readHTTPHeader(on: conn, id: id, buffer: Data())
    }

    private func handleConnectionClosed(_ id: ObjectIdentifier) {
        lock.lock()
        openConns.removeValue(forKey: id)
        wsBuffers.removeValue(forKey: id)
        if activeTVConnId == id {
            activeTVConn = nil
            activeTVConnId = nil
            _tvDisconnectCount += 1
        }
        lock.unlock()
    }

    private func readHTTPHeader(on conn: NWConnection, id: ObjectIdentifier, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, err in
            guard let self = self else { conn.cancel(); return }
            guard err == nil else {
                self.handleConnectionClosed(id)
                conn.cancel()
                return
            }
            var buf = buffer
            if let data, !data.isEmpty {
                buf.append(data)
            }
            if let range = buf.range(of: Self.headerTerminator) {
                let headerData = buf.subdata(in: buf.startIndex..<range.lowerBound)
                let trailing = buf.subdata(in: range.upperBound..<buf.endIndex)
                self.dispatchHTTPRequest(headerData: headerData, trailing: trailing, on: conn, id: id)
                return
            }
            if isComplete || (data == nil || data?.isEmpty == true) || buf.count > 32768 {
                self.handleConnectionClosed(id)
                conn.cancel()
                return
            }
            self.readHTTPHeader(on: conn, id: id, buffer: buf)
        }
    }

    private func dispatchHTTPRequest(headerData: Data, trailing: Data, on conn: NWConnection, id: ObjectIdentifier) {
        guard let raw = String(data: headerData, encoding: .utf8) else {
            conn.cancel()
            return
        }
        let lines = raw.components(separatedBy: "\r\n")
        guard let first = lines.first else {
            conn.cancel()
            return
        }
        let parts = first.split(separator: " ")
        guard parts.count >= 2 else {
            conn.cancel()
            return
        }
        let method = String(parts[0])
        let path = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }

        if method == "GET",
           headers["upgrade"]?.lowercased() == "websocket",
           let wsKey = headers["sec-websocket-key"] {
            let accept = CouchPadServer.webSocketAcceptKey(for: wsKey)
            let upgrade = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
            lock.lock()
            _wsConnectPaths.append(path)
            activeTVConn = conn
            activeTVConnId = id
            lock.unlock()

            conn.send(content: Data(upgrade.utf8), completion: .contentProcessed { [weak self] sendErr in
                guard let self = self, sendErr == nil else {
                    self?.handleConnectionClosed(id)
                    conn.cancel()
                    return
                }
                if !trailing.isEmpty {
                    self.consumeWSBytes(trailing, on: conn, id: id)
                }
                self.readWSLoop(on: conn, id: id)
            })
            return
        }

        if method == "POST" {
            let responseSpec: (statusLine: String, json: [String: Any])
            lock.lock()
            _roomRequests.append("\(method) \(path)")
            if let handler = customRoomHandler {
                responseSpec = handler()
            } else {
                let room = roomCode
                responseSpec = (
                    statusLine: "200 OK",
                    json: [
                        "room": room,
                        "tvSecret": tvSecret,
                        "tvWsPath": "/r/\(room)/tv",
                        "phoneWsPath": "/r/\(room)/ws",
                        "joinPath": "/r/\(room)/pad",
                        "proto": ["min": roomProtoMin, "max": roomProtoMax],
                        "ttlSeconds": 21600,
                    ]
                )
            }
            lock.unlock()

            let body = (try? JSONSerialization.data(withJSONObject: responseSpec.json, options: [.withoutEscapingSlashes])) ?? Data("{}".utf8)
            let hdr = "HTTP/1.1 \(responseSpec.statusLine)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            var resp = Data(hdr.utf8)
            resp.append(body)
            conn.send(content: resp, completion: .contentProcessed { [weak self] _ in
                self?.handleConnectionClosed(id)
                conn.cancel()
            })
            return
        }

        let notFound = Data("HTTP/1.1 404 Not Found\r\nContent-Length: 9\r\nConnection: close\r\n\r\nNot Found".utf8)
        conn.send(content: notFound, completion: .contentProcessed { [weak self] _ in
            self?.handleConnectionClosed(id)
            conn.cancel()
        })
    }

    private func readWSLoop(on conn: NWConnection, id: ObjectIdentifier) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, err in
            guard let self = self else { return }
            if let data, !data.isEmpty {
                self.consumeWSBytes(data, on: conn, id: id)
            }
            if err == nil && !isComplete {
                self.readWSLoop(on: conn, id: id)
            } else {
                self.handleConnectionClosed(id)
                conn.cancel()
            }
        }
    }

    private func consumeWSBytes(_ chunk: Data, on conn: NWConnection, id: ObjectIdentifier) {
        var decodedFrames: [(UInt8, Data)] = []
        var failed = false
        lock.lock()
        var buf = wsBuffers[id] ?? LargeWSBuffer()
        buf.raw.append(chunk)
        let res = Self.decodeClientWSFrames(&buf)
        decodedFrames = res.frames
        failed = res.failed
        wsBuffers[id] = buf
        lock.unlock()

        if failed {
            handleConnectionClosed(id)
            conn.cancel()
            return
        }

        for (opcode, payload) in decodedFrames {
            if opcode == 0x8 {
                let closeEcho = CouchPadServer.encodeWSFrame(opcode: 0x8, payload: Data([0x03, 0xE8]))
                conn.send(content: closeEcho, completion: .contentProcessed { [weak self] _ in
                    self?.handleConnectionClosed(id)
                    conn.cancel()
                })
                return
            }
            if opcode == 0x9 {
                let pong = CouchPadServer.encodeWSFrame(opcode: 0xA, payload: payload)
                conn.send(content: pong, completion: .contentProcessed { _ in })
                continue
            }
            if opcode == 0x1,
               let obj = (try? JSONSerialization.jsonObject(with: payload)) as? [String: Any] {
                handleTVJSONFrame(obj, on: conn, id: id)
            }
        }
    }

    private func handleTVJSONFrame(_ obj: [String: Any], on conn: NWConnection, id: ObjectIdentifier) {
        let behavior: HelloBehavior
        let expectedSecret: String
        let room: String
        let defaultJoin: String

        lock.lock()
        _receivedFrames.append(obj)
        behavior = helloBehavior
        expectedSecret = tvSecret
        room = roomCode
        defaultJoin = defaultHTTPSJoinURL
        lock.unlock()

        guard (obj["t"] as? String) == "hello" else { return }
        let providedSecret = (obj["secret"] as? String) ?? ""

        switch behavior {
        case .holdWelcome:
            break

        case let .error(code, message, minV, maxV, closeAfter):
            var errPayload: [String: Any] = [
                "t": "error",
                "code": code,
                "message": message,
            ]
            if let minV { errPayload["min"] = minV }
            if let maxV { errPayload["max"] = maxV }
            sendFrame(errPayload, on: conn, closeAfter: closeAfter, id: id)

        case let .welcome(proto, overrideJoinURL):
            if providedSecret != expectedSecret {
                sendFrame([
                    "t": "error",
                    "code": "auth_failed",
                    "message": "Invalid TV secret for room \(room).",
                ], on: conn, closeAfter: true, id: id)
                return
            }
            sendFrame([
                "t": "welcome",
                "proto": proto,
                "room": room,
                "joinUrl": overrideJoinURL ?? defaultJoin,
                "min": 1,
                "max": 1,
            ], on: conn, closeAfter: false, id: id)
        }
    }

    private func sendFrame(_ obj: [String: Any], on conn: NWConnection, closeAfter: Bool, id: ObjectIdentifier) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
        var wire = CouchPadServer.encodeWSFrame(opcode: 0x1, payload: data)
        if closeAfter {
            wire.append(CouchPadServer.encodeWSFrame(opcode: 0x8, payload: Data([0x03, 0xF0])))
        }
        conn.send(content: wire, completion: .contentProcessed { [weak self] _ in
            if closeAfter {
                self?.handleConnectionClosed(id)
                conn.cancel()
            }
        })
    }

    private static func decodeClientWSFrames(_ state: inout LargeWSBuffer) -> (frames: [(UInt8, Data)], failed: Bool) {
        var out: [(UInt8, Data)] = []
        while state.raw.count >= 2 {
            let b0 = state.raw[state.raw.startIndex]
            let b1 = state.raw[state.raw.startIndex + 1]
            let fin = (b0 & 0x80) != 0
            let opcode = b0 & 0x0F
            let masked = (b1 & 0x80) != 0
            var len = Int(b1 & 0x7F)
            var offset = 2
            if len == 126 {
                guard state.raw.count >= 4 else { break }
                len = (Int(state.raw[state.raw.startIndex + 2]) << 8) | Int(state.raw[state.raw.startIndex + 3])
                offset = 4
            } else if len == 127 {
                guard state.raw.count >= 10 else { break }
                var len64: UInt64 = 0
                for i in 0..<8 { len64 = (len64 << 8) | UInt64(state.raw[state.raw.startIndex + 2 + i]) }
                if len64 > UInt64(maxFrameBytes) { return (out, true) }
                len = Int(len64)
                offset = 10
            }
            let maskLen = masked ? 4 : 0
            guard state.raw.count >= offset + maskLen + len else { break }
            var payload = Data(count: len)
            if masked {
                let m0 = state.raw[state.raw.startIndex + offset]
                let m1 = state.raw[state.raw.startIndex + offset + 1]
                let m2 = state.raw[state.raw.startIndex + offset + 2]
                let m3 = state.raw[state.raw.startIndex + offset + 3]
                let mask = [m0, m1, m2, m3]
                let pStart = state.raw.startIndex + offset + 4
                for i in 0..<len { payload[i] = state.raw[pStart + i] ^ mask[i & 3] }
            } else {
                payload = state.raw.subdata(in: (state.raw.startIndex + offset)..<(state.raw.startIndex + offset + len))
            }
            state.raw.removeFirst(offset + maskLen + len)

            if opcode >= 0x8 {
                out.append((opcode, payload))
            } else if opcode == 0x0 {
                guard let fragOp = state.fragmentOpcode else { return (out, true) }
                state.fragmentPayload.append(payload)
                if fin {
                    out.append((fragOp, state.fragmentPayload))
                    state.fragmentOpcode = nil
                    state.fragmentPayload.removeAll(keepingCapacity: false)
                }
            } else if fin {
                out.append((opcode, payload))
            } else {
                state.fragmentOpcode = opcode
                state.fragmentPayload = payload
            }
        }
        return (out, false)
    }
}

final class CouchPadRelayTests: XCTestCase {
    private var mockRelay: LoopbackMockRelayServer!
    private var server: CouchPadServer!
    private var events: [CouchPadEvent] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        let relay = LoopbackMockRelayServer()
        try relay.start()
        mockRelay = relay
        events = []
    }

    override func tearDown() {
        server?.stop()
        server = nil
        mockRelay?.stop()
        mockRelay = nil
        events = []
        super.tearDown()
    }

    private func waitUntil(
        timeout: TimeInterval = 4.0,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.015))
        }
        XCTAssertTrue(condition(), "Timed out waiting for condition", file: file, line: line)
    }

    private func pumpRunLoop(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.015))
        }
    }

    private func startRelayServer(
        seats: Int = 4,
        hold: TimeInterval = 30,
        trailingSlashOnRelayURL: Bool = false
    ) throws {
        let urlStr = mockRelay.baseURL.absoluteString + (trailingSlashOnRelayURL ? "/" : "")
        let relayCfg = try CouchPadRelayConfig.insecureLoopbackForTesting(urlString: urlStr)
        let srv = CouchPadServer(config: CouchPadConfig(
            httpPort: 0,
            maxSeats: seats,
            seatHoldSeconds: hold,
            transport: .relay(relayCfg)
        ))
        srv.relayReconnectDelaysForTesting = (initial: 0.04, max: 0.15)
        srv.onEvent = { [weak self] ev in
            self?.events.append(ev)
        }
        server = srv
        srv.start()
    }

    private func phoneSends(for sessionId: String) -> [[String: Any]] {
        mockRelay.receivedFrames { ($0["t"] as? String) == "phone:send" && ($0["id"] as? String) == sessionId }
            .compactMap { frame -> [String: Any]? in
                guard let msg = frame["msg"] as? String,
                      let data = msg.data(using: .utf8) else { return nil }
                return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            }
    }

    private func phoneCloses(for sessionId: String) -> [[String: Any]] {
        mockRelay.receivedFrames { ($0["t"] as? String) == "phone:close" && ($0["id"] as? String) == sessionId }
    }

    private func sendPhoneJSON(id: String, _ obj: [String: Any]) throws {
        let msg = String(decoding: try JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]), as: UTF8.self)
        mockRelay.sendToTV(["t": "phone:data", "id": id, "msg": msg])
    }

    // MARK: - 1. Room creation -> hello -> welcome -> secureContext & joinURL

    func testRoomCreationHelloWelcomeGatesSecureContextAndJoinURL() throws {
        mockRelay.helloBehavior = .holdWelcome
        // Trailing slash on relay base URL must normalize cleanly to POST /room (never //room).
        try startRelayServer(trailingSlashOnRelayURL: true)

        waitUntil {
            self.mockRelay.receivedFrames { ($0["t"] as? String) == "hello" }.count == 1
        }
        XCTAssertEqual(mockRelay.roomRequests, ["POST /room"])
        XCTAssertEqual(mockRelay.wsConnectPaths, ["/r/ABCDEF1234/tv"])

        let hello = try XCTUnwrap(mockRelay.receivedFrames { ($0["t"] as? String) == "hello" }.first)
        XCTAssertEqual(hello["role"] as? String, "tv")
        XCTAssertEqual(hello["proto"] as? Int, 1)
        XCTAssertEqual(hello["min"] as? Int, 1)
        XCTAssertEqual(hello["max"] as? Int, 1)
        XCTAssertEqual(hello["secret"] as? String, mockRelay.tvSecret)

        // Before `welcome` arrives, providesSecureContext MUST be false and joinURL() MUST be empty!
        XCTAssertFalse(server.providesActiveSecureContext)
        XCTAssertFalse(server.hasActiveSecureBackend)
        XCTAssertEqual(server.joinURL(), "")

        // Deliver valid welcome -> providesSecureContext becomes true and joinURL() returns HTTPS room pad URL.
        mockRelay.sendToTV([
            "t": "welcome",
            "proto": 1,
            "room": "ABCDEF1234",
            "joinUrl": "https://relay.couchkit.test/r/ABCDEF1234/pad",
            "min": 1,
            "max": 1,
        ])

        waitUntil { self.server.providesActiveSecureContext }
        XCTAssertTrue(server.hasActiveSecureBackend)
        XCTAssertEqual(server.joinURL(), "https://relay.couchkit.test/r/ABCDEF1234/pad")
        XCTAssertNil(server.lastTransportError)
    }

    // MARK: - 2. Protocol mismatch -> loud "update your relay", terminal (no reconnect loop), TV dev overlay

    func testProtocolMismatchErrorIsTerminalExposesUpdateHintAndDoesNotReconnect() throws {
        mockRelay.helloBehavior = .error(
            code: "protocol_mismatch",
            message: "Protocol version mismatch: update your relay (@couchkit/relay) to match CouchKit.",
            min: 2,
            max: 2,
            closeAfter: true
        )

        // Wire a JSContext + CouchCanvasEngine to verify TV developer error overlay & console.error surfacing too.
        let ctx = JSContext()!
        var jsLogs: [String] = []
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        engine.install(into: ctx)
        CouchJSBridge.installLog(into: ctx) { jsLogs.append($0) }

        let relayCfg = try CouchPadRelayConfig.insecureLoopbackForTesting(url: mockRelay.baseURL)
        let srv = CouchPadServer(config: CouchPadConfig(httpPort: 0, transport: .relay(relayCfg)))
        srv.relayReconnectDelaysForTesting = (initial: 0.03, max: 0.10)
        server = srv

        CouchJSBridge.installTransportConfig(
            into: ctx,
            get: { [weak srv] in srv?.transport ?? .lan },
            set: { [weak srv] t in srv?.setTransport(t) },
            providesSecureContext: { [weak srv] in srv?.providesActiveSecureContext ?? false }
        )
        CouchJSBridge.installLayoutValidator(
            into: ctx,
            transport: { [weak srv] in srv?.transport ?? .lan },
            providesSecureContext: { [weak srv] in srv?.providesActiveSecureContext ?? false }
        )
        CouchJSBridge.routeTransportState(from: srv) { ctx }
        ctx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        // Even with a basic button layout (no tilt widget), protocol_mismatch must surface on the TV dev overlay!
        ctx.evaluateScript("CouchKit.setPadLayout({ center: { type: 'button', label: 'GO', bit: 0 } });")
        XCTAssertFalse(engine.hasDevOverlay)

        srv.start()

        waitUntil { srv.hasTerminalTransportError }
        XCTAssertFalse(srv.providesActiveSecureContext)
        XCTAssertEqual(srv.joinURL(), "")
        let lastErr = try XCTUnwrap(srv.lastTransportError)
        XCTAssertTrue(lastErr.lowercased().contains("update your relay"), "Expected 'update your relay' in \(lastErr)")
        XCTAssertEqual(srv.relayBackend?.lastErrorCode, "protocol_mismatch")

        waitUntil { engine.hasDevOverlay }
        XCTAssertTrue(
            jsLogs.contains { $0.lowercased().contains("update your relay") },
            "Expected JS console.error log mentioning 'update your relay', got: \(jsLogs)"
        )

        // Wait several reconnect intervals to prove terminal error NEVER loops!
        pumpRunLoop(0.18)
        XCTAssertEqual(mockRelay.roomRequests.count, 1, "protocol_mismatch must not re-POST /room")
        XCTAssertEqual(mockRelay.wsConnectPaths.count, 1, "protocol_mismatch must not reconnect WebSocket")
    }

    func testWelcomeWithUnsupportedProtocolVersionIsRejectedAsTerminalMismatch() throws {
        mockRelay.helloBehavior = .welcome(proto: 99)
        try startRelayServer()

        waitUntil { self.server.hasTerminalTransportError }
        XCTAssertFalse(server.providesActiveSecureContext)
        XCTAssertEqual(server.joinURL(), "")
        let err = try XCTUnwrap(server.lastTransportError)
        XCTAssertTrue(err.lowercased().contains("update your relay"), "Expected 'update your relay' in \(err)")

        pumpRunLoop(0.15)
        XCTAssertEqual(mockRelay.roomRequests.count, 1)
        XCTAssertEqual(mockRelay.wsConnectPaths.count, 1)
    }

    // MARK: - 3. Bad secret / auth_failed -> terminal failure, joinURL() == ""

    func testAuthFailedIsTerminalAndLeavesJoinURLEmpty() throws {
        mockRelay.helloBehavior = .error(
            code: "auth_failed",
            message: "TV secret did not match active room.",
            closeAfter: true
        )
        var capturedError: String?
        let backend = try CouchPadRelayBackend(
            insecureLoopbackURL: mockRelay.baseURL,
            initialReconnectDelay: 0.03,
            maxReconnectDelay: 0.10,
            onError: { msg in capturedError = msg }
        )
        let srv = CouchPadServer(config: CouchPadConfig(httpPort: 0, transport: .relay(.official)))
        srv.setTransportBackend(backend)
        server = srv
        srv.start()

        waitUntil { backend.isTerminalError }
        XCTAssertFalse(backend.providesSecureContext)
        XCTAssertFalse(srv.providesActiveSecureContext)
        XCTAssertEqual(backend.joinURL(), "")
        XCTAssertEqual(srv.joinURL(), "")
        XCTAssertEqual(backend.lastErrorCode, "auth_failed")
        XCTAssertEqual(capturedError, "Relay authentication failed (auth_failed).")
        XCTAssertFalse(capturedError?.contains("TV secret did not match") ?? true)

        pumpRunLoop(0.15)
        XCTAssertEqual(mockRelay.roomRequests.count, 1)
        XCTAssertEqual(mockRelay.wsConnectPaths.count, 1)
    }

    // MARK: - 4. On-demand relay:asset proxy (/pad, live layout updates, /couchkit-phone.js, 404)

    func testRelayAssetProxyServesRoomScopedPadHTMLLiveUpdatesPhoneSDKAnd404() throws {
        try startRelayServer()
        waitUntil { self.server.providesActiveSecureContext }

        server.setPadLayoutJSON(#"{"title":"First Lobby","center":{"type":"button","label":"START","bit":0}}"#)

        // 1. Request /pad -> room-scoped __CK_SOCKET_URL strictly before room-scoped /r/<room>/couchkit-phone.js
        mockRelay.sendToTV(["t": "relay:asset", "id": "req-pad-1", "path": "/pad"])
        waitUntil {
            self.mockRelay.receivedFrames { ($0["t"] as? String) == "relay:asset" && ($0["id"] as? String) == "req-pad-1" }.count == 1
        }
        let padResp1 = try XCTUnwrap(
            mockRelay.receivedFrames { ($0["t"] as? String) == "relay:asset" && ($0["id"] as? String) == "req-pad-1" }.first
        )
        XCTAssertEqual(padResp1["status"] as? Int, 200)
        XCTAssertEqual(padResp1["contentType"] as? String, "text/html; charset=utf-8")
        let html1 = try XCTUnwrap(padResp1["body"] as? String)
        XCTAssertTrue(html1.contains("<title>First Lobby</title>"))
        let expectedBootstrap = #"<script>window.__CK_SOCKET_URL="wss://relay.couchkit.test/r/ABCDEF1234/ws";</script>"#
        let expectedSDKTag = #"<script src="/r/ABCDEF1234/couchkit-phone.js"></script>"#
        let bootRange = try XCTUnwrap(html1.range(of: expectedBootstrap), "Missing __CK_SOCKET_URL bootstrap in:\n\(html1)")
        let sdkRange = try XCTUnwrap(html1.range(of: expectedSDKTag), "Missing room-scoped couchkit-phone.js tag in:\n\(html1)")
        XCTAssertLessThan(bootRange.upperBound, sdkRange.lowerBound, "__CK_SOCKET_URL script must appear BEFORE couchkit-phone.js")

        // 2. Live setPadLayoutJSON update reflects immediately on the very next relay:asset request (zero stale HTML!)
        server.setPadLayoutJSON(#"{"title":"Second Round","center":{"type":"buzzer","label":"BUZZ NOW","action":"buzz"}}"#)
        mockRelay.sendToTV(["t": "relay:asset", "id": "req-pad-2", "path": "/"])
        waitUntil {
            self.mockRelay.receivedFrames { ($0["t"] as? String) == "relay:asset" && ($0["id"] as? String) == "req-pad-2" }.count == 1
        }
        let padResp2 = try XCTUnwrap(
            mockRelay.receivedFrames { ($0["t"] as? String) == "relay:asset" && ($0["id"] as? String) == "req-pad-2" }.first
        )
        XCTAssertEqual(padResp2["status"] as? Int, 200)
        let html2 = try XCTUnwrap(padResp2["body"] as? String)
        XCTAssertTrue(html2.contains("<title>Second Round</title>"))
        XCTAssertTrue(html2.contains("BUZZ NOW"))
        XCTAssertFalse(html2.contains("First Lobby"))

        // 3. Request /couchkit-phone.js -> exact bundled phone SDK (~95 KB over WebSocket)
        mockRelay.sendToTV(["t": "relay:asset", "id": "req-sdk", "path": "/couchkit-phone.js"])
        waitUntil {
            self.mockRelay.receivedFrames { ($0["t"] as? String) == "relay:asset" && ($0["id"] as? String) == "req-sdk" }.count == 1
        }
        let sdkResp = try XCTUnwrap(
            mockRelay.receivedFrames { ($0["t"] as? String) == "relay:asset" && ($0["id"] as? String) == "req-sdk" }.first
        )
        XCTAssertEqual(sdkResp["status"] as? Int, 200)
        XCTAssertEqual(sdkResp["contentType"] as? String, "application/javascript; charset=utf-8")
        let expectedSDK = String(decoding: try XCTUnwrap(CouchPadServer.phoneSDKScript()), as: UTF8.self)
        XCTAssertEqual(sdkResp["body"] as? String, expectedSDK)

        // 4. Unknown path -> 404 Not Found
        mockRelay.sendToTV(["t": "relay:asset", "id": "req-404", "path": "/unknown.txt"])
        waitUntil {
            self.mockRelay.receivedFrames { ($0["t"] as? String) == "relay:asset" && ($0["id"] as? String) == "req-404" }.count == 1
        }
        let notFoundResp = try XCTUnwrap(
            mockRelay.receivedFrames { ($0["t"] as? String) == "relay:asset" && ($0["id"] as? String) == "req-404" }.first
        )
        XCTAssertEqual(notFoundResp["status"] as? Int, 404)
        XCTAssertEqual(notFoundResp["contentType"] as? String, "text/plain; charset=utf-8")
        XCTAssertEqual(notFoundResp["body"] as? String, "Not Found")
    }

    // MARK: - 5. Multiplexed phone sessions (s1, s2), monotonic occupants, gamepad inputs, messages, ping/haptic

    func testMultiplexedPhoneSessionsAssignSeatsDeliverInputsMessagesAndHaptics() throws {
        try startRelayServer(seats: 4)
        waitUntil { self.server.providesActiveSecureContext }

        mockRelay.sendToTV(["t": "phone:open", "id": "s1"])
        mockRelay.sendToTV(["t": "phone:open", "id": "s2"])
        try sendPhoneJSON(id: "s1", ["t": "hi", "n": "Alice", "tok": "tokAlice1111"])
        try sendPhoneJSON(id: "s2", ["t": "hi", "n": "Bob", "tok": "tokBob222222"])

        waitUntil {
            self.phoneSends(for: "s1").contains { ($0["t"] as? String) == "ok" }
                && self.phoneSends(for: "s2").contains { ($0["t"] as? String) == "ok" }
        }

        // Wire protocol uses 1-based slot numbers in `{t:"ok", slot: 1|2}` -> 0-based server seats 0 and 1.
        XCTAssertEqual(phoneSends(for: "s1").first?["slot"] as? Int, 1)
        XCTAssertEqual(phoneSends(for: "s2").first?["slot"] as? Int, 2)

        let occ1 = server.occupant(ofSlot: 0)
        let occ2 = server.occupant(ofSlot: 1)
        XCTAssertGreaterThan(occ1, 0)
        XCTAssertGreaterThan(occ2, occ1, "Each distinct phone session must get a strictly increasing occupant ID")

        // Gamepad state frame (`t: "s"`) from s1 updates activePads()[0]
        try sendPhoneJSON(id: "s1", [
            "t": "s",
            "mx": 0.75,
            "my": -0.5,
            "rx": 0.25,
            "ry": 0.0,
            "b": 5,
            "n": "Alice",
        ])
        // Custom message (`t: "m"`) from s2 reaches CouchPadServer.onEvent with slot 1 & occ2
        try sendPhoneJSON(id: "s2", [
            "t": "m",
            "a": "bet",
            "amt": 50,
            "tok": "tokBob222222",
        ])
        // Ping from s1 gets pong
        try sendPhoneJSON(id: "s1", ["t": "ping"])

        waitUntil {
            self.phoneSends(for: "s1").contains { ($0["t"] as? String) == "pong" }
                && self.events.contains {
                    if case let .message(slot, occupant, raw) = $0 {
                        return slot == 1 && occupant == occ2 && raw.contains("\"bet\"")
                    }
                    return false
                }
        }

        let pad0 = try XCTUnwrap(server.activePads()[0])
        XCTAssertEqual(pad0.name, "Alice")
        XCTAssertEqual(pad0.mx, 0.75, accuracy: 0.001)
        XCTAssertEqual(pad0.my, -0.5, accuracy: 0.001)
        XCTAssertEqual(pad0.rx, 0.25, accuracy: 0.001)
        XCTAssertEqual(pad0.buttonsMask, 5)

        // Targeted haptic to slot 1 delivers `{t:"h", ms:28}` ONLY to s2
        server.sendHaptic(ms: 28, slot: 1)
        waitUntil {
            self.phoneSends(for: "s2").contains { ($0["t"] as? String) == "h" && ($0["ms"] as? Int) == 28 }
        }
        XCTAssertFalse(phoneSends(for: "s1").contains { ($0["t"] as? String) == "h" })
    }

    // MARK: - 6. Occupant-guarded private send over relay (drops stale occupant when seat is replaced!)

    func testOccupantGuardedSendDeliversToCurrentHolderAndDropsStaleOccupantAfterReplacement() throws {
        try startRelayServer(seats: 2, hold: 0)
        waitUntil { self.server.providesActiveSecureContext }

        // s1 takes slot 0
        mockRelay.sendToTV(["t": "phone:open", "id": "s1"])
        try sendPhoneJSON(id: "s1", ["t": "hi", "n": "Alice", "tok": "tokAlice1111"])
        waitUntil { self.server.occupant(ofSlot: 0) > 0 }
        let occ1 = server.occupant(ofSlot: 0)

        // Private deal to occ1 succeeds and arrives at s1
        XCTAssertTrue(server.sendCustom(slot: 0, jsonPayload: #"{"cards":["AS","KH"]}"#, occupant: occ1))
        waitUntil {
            self.phoneSends(for: "s1").contains { ($0["t"] as? String) == "m" }
        }
        let s1Deal = try XCTUnwrap(phoneSends(for: "s1").first { ($0["t"] as? String) == "m" })
        XCTAssertEqual((s1Deal["d"] as? [String: Any])?["cards"] as? [String], ["AS", "KH"])

        // s2 takes slot 1 so slot 0 is the only releasable seat when s1 leaves
        mockRelay.sendToTV(["t": "phone:open", "id": "s2"])
        try sendPhoneJSON(id: "s2", ["t": "hi", "n": "Bob", "tok": "tokBob222222"])
        waitUntil { self.server.occupant(ofSlot: 1) > 0 }

        // s1 disconnects; with hold: 0, s3 claims slot 0 with a new occupant ID (occ2 != occ1)
        mockRelay.sendToTV(["t": "phone:close", "id": "s1", "code": 1000])
        waitUntil { self.server.occupant(ofSlot: 0) == 0 }

        mockRelay.sendToTV(["t": "phone:open", "id": "s3"])
        try sendPhoneJSON(id: "s3", ["t": "hi", "n": "Charlie", "tok": "tokCharlie33"])
        waitUntil { self.server.occupant(ofSlot: 0) > 0 }
        let occ2 = server.occupant(ofSlot: 0)
        XCTAssertNotEqual(occ2, occ1)
        waitUntil { self.phoneSends(for: "s3").contains { ($0["t"] as? String) == "ok" } }

        // Stale send for occ1 MUST return false and send NOTHING to s3!
        XCTAssertFalse(server.sendCustom(slot: 0, jsonPayload: #"{"cards":["SECRET_LEAK"]}"#, occupant: occ1))
        // Valid send for occ2 delivers cleanly to s3
        XCTAssertTrue(server.sendCustom(slot: 0, jsonPayload: #"{"cards":["2C","7D"]}"#, occupant: occ2))

        waitUntil {
            self.phoneSends(for: "s3").contains { ($0["t"] as? String) == "m" }
        }
        let s3Messages = phoneSends(for: "s3").filter { ($0["t"] as? String) == "m" }
        XCTAssertEqual(s3Messages.count, 1, "s3 must receive only occ2's hand and never occ1's stale hand")
        XCTAssertEqual((s3Messages[0]["d"] as? [String: Any])?["cards"] as? [String], ["2C", "7D"])
    }

    // MARK: - 7. Full lobby & seat reservation over relay -> phone:send {t:"full"} + phone:close 1013

    func testFullLobbyAndReservedSeatsSendFullAndClose1013OverRelay() throws {
        try startRelayServer(seats: 2, hold: 600)
        waitUntil { self.server.providesActiveSecureContext }

        mockRelay.sendToTV(["t": "phone:open", "id": "s1"])
        try sendPhoneJSON(id: "s1", ["t": "hi", "n": "P1", "tok": "tokPlayerOne"])
        mockRelay.sendToTV(["t": "phone:open", "id": "s2"])
        try sendPhoneJSON(id: "s2", ["t": "hi", "n": "P2", "tok": "tokPlayerTwo"])
        waitUntil { self.server.activePads().count == 2 }
        let p2Occupant = server.occupant(ofSlot: 1)

        // Excess 3rd phone gets phone:send {t:"full"} + phone:close code 1013 reason "full"
        mockRelay.sendToTV(["t": "phone:open", "id": "s3"])
        try sendPhoneJSON(id: "s3", ["t": "hi", "n": "Overflow", "tok": "tokOverflow3"])

        waitUntil {
            self.phoneSends(for: "s3").contains { ($0["t"] as? String) == "full" }
                && !self.phoneCloses(for: "s3").isEmpty
        }
        let close3 = try XCTUnwrap(phoneCloses(for: "s3").first)
        XCTAssertEqual(close3["code"] as? Int, 1013)
        XCTAssertEqual(close3["reason"] as? String, "full")

        // When P2 drops, its seat stays reserved during seatHoldSeconds: newcomer s4 still gets full + 1013,
        // while P2 reconnecting as s5 with tokPlayerTwo reclaims slot 1 and p2Occupant!
        mockRelay.sendToTV(["t": "phone:close", "id": "s2", "code": 1006])
        waitUntil { self.server.occupant(ofSlot: 1) == 0 }

        mockRelay.sendToTV(["t": "phone:open", "id": "s4"])
        try sendPhoneJSON(id: "s4", ["t": "hi", "n": "Stranger", "tok": "tokStranger4"])
        waitUntil { !self.phoneCloses(for: "s4").isEmpty }
        XCTAssertEqual(phoneCloses(for: "s4").first?["code"] as? Int, 1013)

        mockRelay.sendToTV(["t": "phone:open", "id": "s5"])
        try sendPhoneJSON(id: "s5", ["t": "hi", "n": "P2", "tok": "tokPlayerTwo"])
        waitUntil { self.server.occupant(ofSlot: 1) == p2Occupant }
        XCTAssertEqual(phoneSends(for: "s5").first?["slot"] as? Int, 2)
    }

    // MARK: - 8. Switching transport back to .lan or stop() tears down relay and restores LAN joinURL()

    func testSwitchingToLanOrStoppingTearsDownRelayAndRestoresLANJoinURL() throws {
        try startRelayServer(seats: 4)
        waitUntil { self.server.providesActiveSecureContext && self.server.boundHTTPPort > 0 }
        XCTAssertEqual(server.joinURL(), mockRelay.defaultHTTPSJoinURL)
        XCTAssertTrue(mockRelay.hasActiveTVSocket)

        // Switch live server back to .lan -> relay WS closes immediately and LAN http:// joinURL is restored.
        server.setTransport(.lan)
        waitUntil { !self.mockRelay.hasActiveTVSocket }
        XCTAssertEqual(server.transport, .lan)
        XCTAssertFalse(server.providesActiveSecureContext)
        XCTAssertFalse(server.hasActiveSecureBackend)
        if CouchPadServer.localIPv4Address() != nil {
            XCTAssertTrue(server.joinURL().hasPrefix("http://"), "Expected LAN http:// joinURL, got \(server.joinURL())")
            XCTAssertTrue(server.joinURL().hasSuffix(":\(server.boundHTTPPort)/pad"))
        }

        // Switch back to .relay -> reconnects cleanly, then stop() tears down everything.
        let relayCfg = try CouchPadRelayConfig.insecureLoopbackForTesting(url: mockRelay.baseURL)
        server.setTransport(.relay(relayCfg))
        waitUntil { self.server.providesActiveSecureContext && self.mockRelay.hasActiveTVSocket }
        XCTAssertEqual(server.joinURL(), mockRelay.defaultHTTPSJoinURL)

        server.stop()
        waitUntil { !self.mockRelay.hasActiveTVSocket }
        XCTAssertFalse(server.providesActiveSecureContext)
        XCTAssertEqual(server.joinURL(), "")
    }

    // MARK: - 9. Transient drop reconnects with exponential backoff reusing room & tvSecret, and clears tilt overlay on welcome

    func testTransientWebSocketDropReusesRoomWithoutRecreatingAndRestoresSecureOverlayState() throws {
        let ctx = JSContext()!
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        engine.install(into: ctx)
        CouchJSBridge.installLog(into: ctx) { _ in }

        let relayCfg = try CouchPadRelayConfig.insecureLoopbackForTesting(url: mockRelay.baseURL)
        let srv = CouchPadServer(config: CouchPadConfig(httpPort: 0, transport: .relay(relayCfg)))
        srv.relayReconnectDelaysForTesting = (initial: 0.04, max: 0.15)
        server = srv

        CouchJSBridge.installTransportConfig(
            into: ctx,
            get: { [weak srv] in srv?.transport ?? .lan },
            set: { [weak srv] t in srv?.setTransport(t) },
            providesSecureContext: { [weak srv] in srv?.providesActiveSecureContext ?? false }
        )
        CouchJSBridge.installLayoutValidator(
            into: ctx,
            transport: { [weak srv] in srv?.transport ?? .lan },
            providesSecureContext: { [weak srv] in srv?.providesActiveSecureContext ?? false }
        )
        CouchJSBridge.routeTransportState(from: srv) { ctx }
        ctx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        ctx.evaluateScript("CouchKit.setPadLayout({ center: { type: 'tilt', id: 'wheel' } });")
        // Before server.start() / welcome, tilt layout shows "no active secure backend" dev overlay
        XCTAssertTrue(engine.hasDevOverlay)

        srv.start()
        waitUntil { srv.providesActiveSecureContext && !engine.hasDevOverlay }
        XCTAssertEqual(mockRelay.roomRequests.count, 1)
        XCTAssertEqual(mockRelay.wsConnectPaths.count, 1)

        // Simulate transient network drop on the TV WebSocket: backend must immediately clear joinURL/secureContext,
        // then reconnect to the SAME room without calling POST /room again.
        mockRelay.dropActiveTVWebSocket()
        waitUntil { self.mockRelay.wsConnectPaths.count >= 2 && srv.providesActiveSecureContext && !engine.hasDevOverlay }
        XCTAssertEqual(mockRelay.roomRequests.count, 1, "Transient WS drop must reuse existing room & secret")
        XCTAssertEqual(srv.joinURL(), mockRelay.defaultHTTPSJoinURL)
    }

    // MARK: - 10. Public HTTPS boundary remains strict & legacy inline pad HTML honors __CK_SOCKET_URL

    func testPublicRelayConfigStillRejectsHTTPWhileInternalTestHelperAllowsOnlyLoopback() throws {
        func requireSendable<T: Sendable>(_: T.Type) {}
        requireSendable(CouchPadRelayBackend.self)

        XCTAssertThrowsError(try CouchPadRelayConfig(urlString: "http://127.0.0.1:8787"))
        XCTAssertThrowsError(try CouchPadRelayConfig(urlString: "http://localhost:8787"))
        XCTAssertThrowsError(try CouchPadTransport.parse(json: #"{"transport":"relay","relay":{"url":"http://127.0.0.1:8787"}}"#))

        // Internal helper permits loopback HTTP only, rejecting LAN/WAN HTTP
        XCTAssertNoThrow(try CouchPadRelayConfig.insecureLoopbackForTesting(urlString: "http://127.0.0.1:8787"))
        XCTAssertNoThrow(try CouchPadRelayConfig.insecureLoopbackForTesting(urlString: "http://localhost:8787"))
        XCTAssertNoThrow(try CouchPadRelayConfig.insecureLoopbackForTesting(urlString: "http://[::1]:8787"))
        XCTAssertThrowsError(try CouchPadRelayConfig.insecureLoopbackForTesting(urlString: "http://192.168.1.50:8787"))
        XCTAssertThrowsError(try CouchPadRelayConfig.insecureLoopbackForTesting(urlString: "http://relay.couchkit.dev"))
    }

    #if os(macOS)
    func testLegacyInlinePadHTMLHonorsWindowSocketURLOverrideForRelay() throws {
        let srv = CouchPadServer()
        let relayHTML = srv.renderPadHTMLForRelay(
            roomBasePath: "/r/ABCDEF1234",
            socketURL: "wss://relay.couchkit.test/r/ABCDEF1234/ws"
        )
        XCTAssertTrue(relayHTML.contains(#"<script>window.__CK_SOCKET_URL="wss://relay.couchkit.test/r/ABCDEF1234/ws";</script>"#))

        // Evaluate the two inline scripts in JavaScriptCore with minimal DOM stubs to prove WebSocket receives the relay URL
        let ctx = JSContext()!
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, exc in exceptions.append(exc?.toString() ?? "unknown") }

        var scripts: [String] = []
        var cursor = relayHTML.startIndex
        while let open = relayHTML.range(of: "<script>", range: cursor..<relayHTML.endIndex),
              let close = relayHTML.range(of: "</script>", range: open.upperBound..<relayHTML.endIndex) {
            scripts.append(String(relayHTML[open.upperBound..<close.lowerBound]))
            cursor = close.upperBound
        }
        XCTAssertEqual(scripts.count, 2)

        ctx.evaluateScript("""
        var openedUrls = [];
        var window = this;
        var location = { protocol: 'https:', host: 'relay.couchkit.test' };
        var navigator = {};
        var performance = { now: function() { return 0; } };
        var localStorage = { getItem: function() { return null; }, setItem: function() {} };
        var sessionStorage = { getItem: function() { return null; }, setItem: function() {} };
        function setTimeout() { return 1; }
        function clearTimeout() {}
        function setInterval() { return 1; }
        var document = {
          visibilityState: 'visible',
          documentElement: { style: { setProperty: function() {} } },
          addEventListener: function() {},
          querySelectorAll: function() { return []; },
          getElementById: function() {
            return {
              className: '',
              textContent: '',
              style: { transform: '' },
              classList: { add: function() {}, remove: function() {} },
              addEventListener: function() {},
              getBoundingClientRect: function() { return { left: 0, top: 0, width: 100, height: 100 }; },
              setPointerCapture: function() {}
            };
          }
        };
        window.addEventListener = function() {};
        function WebSocket(url) {
          openedUrls.push(url);
          this.url = url;
          this.readyState = 0;
          this.send = function() {};
          this.close = function() {};
        }
        """)
        for s in scripts {
            ctx.evaluateScript(s)
        }
        XCTAssertTrue(exceptions.isEmpty, "Unexpected JS exceptions: \(exceptions)")
        let urls = ctx.evaluateScript("openedUrls")?.toArray() as? [String]
        XCTAssertEqual(urls, ["wss://relay.couchkit.test/r/ABCDEF1234/ws"])
    }
    #endif

    func testResolveJoinURLRejectsForeignOriginAndCredentialsUnderHTTPS() throws {
        let base = try XCTUnwrap(URL(string: "https://relay.couchkit.dev"))

        // Same-origin HTTPS welcome joinUrl is accepted (default port 443 normalized).
        XCTAssertEqual(
            CouchPadRelayBackend.resolveJoinURL(
                welcomeJoinURL: "https://relay.couchkit.dev/r/ABCDEF1234/pad",
                baseURL: base,
                joinPath: "/r/ABCDEF1234/pad",
                allowInsecureHTTP: false
            )?.absoluteString,
            "https://relay.couchkit.dev/r/ABCDEF1234/pad"
        )
        XCTAssertEqual(
            CouchPadRelayBackend.resolveJoinURL(
                welcomeJoinURL: "https://RELAY.COUCHKIT.DEV:443/r/ABCDEF1234/pad",
                baseURL: base,
                joinPath: "/r/ABCDEF1234/pad",
                allowInsecureHTTP: false
            )?.absoluteString,
            "https://RELAY.COUCHKIT.DEV:443/r/ABCDEF1234/pad"
        )

        // Foreign host, non-matching port, HTTP downgrade, credentials, or fragment are rejected.
        XCTAssertNil(CouchPadRelayBackend.resolveJoinURL(
            welcomeJoinURL: "https://evil.example/r/ABCDEF1234/pad",
            baseURL: base,
            joinPath: "/r/ABCDEF1234/pad",
            allowInsecureHTTP: false
        ))
        XCTAssertNil(CouchPadRelayBackend.resolveJoinURL(
            welcomeJoinURL: "https://relay.couchkit.dev:8443/r/ABCDEF1234/pad",
            baseURL: base,
            joinPath: "/r/ABCDEF1234/pad",
            allowInsecureHTTP: false
        ))
        XCTAssertNil(CouchPadRelayBackend.resolveJoinURL(
            welcomeJoinURL: "http://relay.couchkit.dev/r/ABCDEF1234/pad",
            baseURL: base,
            joinPath: "/r/ABCDEF1234/pad",
            allowInsecureHTTP: false
        ))
        XCTAssertNil(CouchPadRelayBackend.resolveJoinURL(
            welcomeJoinURL: "https://user@relay.couchkit.dev/r/ABCDEF1234/pad",
            baseURL: base,
            joinPath: "/r/ABCDEF1234/pad",
            allowInsecureHTTP: false
        ))
        XCTAssertNil(CouchPadRelayBackend.resolveJoinURL(
            welcomeJoinURL: "https://relay.couchkit.dev/r/ABCDEF1234/pad#frag",
            baseURL: base,
            joinPath: "/r/ABCDEF1234/pad",
            allowInsecureHTTP: false
        ))
    }

    // MARK: - 10b. R1 review regression tests (custom_relay_lifecycle, relay_teardown_race, custom_html_rewrite, terminal_restart_state)

    func testInjectedCustomRelayBackendLifecycleAcrossLanSwitchAndReplacement() throws {
        let srv = CouchPadServer(config: CouchPadConfig(httpPort: 0, maxSeats: 4, transport: .relay(.official)))
        let relayA = try CouchPadRelayBackend(insecureLoopbackURL: mockRelay.baseURL, server: srv)
        srv.setTransportBackend(relayA)
        srv.start()
        defer { srv.stop() }

        waitUntil { srv.providesActiveSecureContext && srv.joinURL() == self.mockRelay.defaultHTTPSJoinURL }

        // Seat a phone on injected relayA
        mockRelay.sendToTV(["t": "phone:open", "id": "pA"])
        try sendPhoneJSON(id: "pA", ["t": "hi", "n": "Alice", "tok": "tok-a"])
        waitUntil { srv.activePads()[0]?.connected == true }

        // 1. Switch to LAN: injected relayA must stop and vacate its peers; joinURL switches to LAN HTTP.
        srv.setTransport(.lan)
        waitUntil { !relayA.providesSecureContext && srv.activePads().isEmpty }
        XCTAssertTrue(srv.joinURL().hasPrefix("http://"))

        // 2. Switch BACK to relay: injected relayA must restart and regain secure context + joinURL.
        let prevRoomReqs = mockRelay.roomRequests.count
        srv.setTransport(.relay(.official))
        waitUntil { srv.providesActiveSecureContext && srv.joinURL() == self.mockRelay.defaultHTTPSJoinURL }
        XCTAssertGreaterThan(mockRelay.roomRequests.count, prevRoomReqs, "Switching back to .relay must restart injected backend")

        // 3. Replace injected relayA with a second injected relayB (with relayA still retained by caller):
        //    relayA must stop, detach, and vacate its peers while relayB starts and becomes active.
        mockRelay.sendToTV(["t": "phone:open", "id": "pA2"])
        try sendPhoneJSON(id: "pA2", ["t": "hi", "n": "Alice2", "tok": "tok-a2"])
        waitUntil { !srv.activePads().isEmpty }

        let mockRelayB = LoopbackMockRelayServer()
        try mockRelayB.start()
        defer { mockRelayB.stop() }
        let relayB = try CouchPadRelayBackend(insecureLoopbackURL: mockRelayB.baseURL, server: srv)

        srv.setTransportBackend(relayB)
        waitUntil { !relayA.providesSecureContext && srv.providesActiveSecureContext && srv.joinURL() == mockRelayB.defaultHTTPSJoinURL }
        XCTAssertTrue(srv.activePads().isEmpty, "Replacing injected backend must vacate previous backend's peers")
        XCTAssertNil(relayA.roomCode, "Stopped predecessor relayA must clear room state")

        // Late phone open on detached relayA must be ignored by srv.
        srv.handleRelayPhoneOpen(sessionId: "stale-on-A", backend: relayA, generation: 1)
        srv.handleRelayPhoneData(sessionId: "stale-on-A", message: #"{"t":"hi","n":"Ghost"}"#, backend: relayA, generation: 1)
        XCTAssertTrue(srv.activePads().isEmpty)
        XCTAssertEqual(srv.pendingConnectionCountForTesting, 0)
    }

    func testLateRelayPhoneOpenAndHiAfterStopDoNotAssignSeats() throws {
        try startRelayServer(seats: 2)
        waitUntil { self.server.providesActiveSecureContext }

        let activeBackend = try XCTUnwrap(server.relayBackend)
        server.stop()

        // Late phone:open and hi frames arriving after server.stop() must be rejected without seating or pending leaks.
        server.handleRelayPhoneOpen(sessionId: "late-1", backend: activeBackend, generation: 1)
        server.handleRelayPhoneData(sessionId: "late-1", message: #"{"t":"hi","n":"LatePhone","tok":"tok-late"}"#, backend: activeBackend, generation: 1)
        XCTAssertTrue(server.activePads().isEmpty)
        XCTAssertEqual(server.pendingConnectionCountForTesting, 0)

        // Even if server is running again, a hi for an unregistered / already-evicted relay session must not assign a seat.
        try startRelayServer(seats: 2)
        waitUntil { self.server.providesActiveSecureContext }
        let runningBackend = try XCTUnwrap(server.relayBackend)
        server.handleRelayPhoneData(sessionId: "never-opened", message: #"{"t":"hi","n":"Unregistered","tok":"tok-unreg"}"#, backend: runningBackend, generation: 1)
        XCTAssertTrue(server.activePads().isEmpty)
    }

    func testRewritePadHTMLForRelaySkipsCommentsAndHandlesWhitespaceAndUnquotedSrc() throws {
        let html = "<!doctype html>\r\n"
            + "<html>\r\n"
            + "<head>\r\n"
            + "<!-- <script src=\"/couchkit-phone.js\"></script> -->\r\n"
            + "<style>.x::after { content: \"<script src=\\\"/couchkit-phone.js\\\">\"; }</style>\r\n"
            + "</head>\r\n"
            + "<body>\r\n"
            + "<script\r\n  SRC\r\n=\r\n\"/couchkit-phone.js\"\r\n  defer></script>\r\n"
            + "<script src = '/couchkit-phone.js?v=2'></script>\r\n"
            + "<script src=/couchkit-phone.js?cache=1#hash></script>\r\n"
            + "</body>\r\n"
            + "</html>"
        let rewritten = CouchPadServer.rewritePadHTMLForRelay(
            html: html,
            roomBasePath: "/r/ROOM99",
            socketURL: "wss://relay.couchkit.test/r/ROOM99/ws"
        )
        let bootstrap = #"<script>window.__CK_SOCKET_URL="wss://relay.couchkit.test/r/ROOM99/ws";</script>"#

        // Comment must remain verbatim and bootstrap must NOT land inside the comment.
        XCTAssertTrue(rewritten.contains(#"<!-- <script src="/couchkit-phone.js"></script> -->"#))
        let commentEnd = try XCTUnwrap(rewritten.range(of: "-->")).upperBound
        let bootstrapStart = try XCTUnwrap(rewritten.range(of: bootstrap)).lowerBound
        let firstLiveScript = try XCTUnwrap(rewritten.range(of: "<script\r\n  SRC")).lowerBound
        XCTAssertGreaterThan(bootstrapStart, commentEnd, "Bootstrap script must appear after HTML comments")
        XCTAssertLessThan(bootstrapStart, firstLiveScript, "Bootstrap script must precede the first live <script> tag")

        // CRLF-separated attributes must be recognized and cache-busting query strings must be stripped
        // (relay strict path allowlist rejects query strings), while `#hash` fragments are preserved.
        XCTAssertTrue(rewritten.contains("<script\r\n  SRC\r\n=\r\n\"/r/ROOM99/couchkit-phone.js\"\r\n  defer></script>"))
        XCTAssertTrue(rewritten.contains(#"<script src = '/r/ROOM99/couchkit-phone.js'></script>"#))
        XCTAssertTrue(rewritten.contains(#"<script src=/r/ROOM99/couchkit-phone.js#hash></script>"#))
        XCTAssertFalse(rewritten.contains("?v=2"))
        XCTAssertFalse(rewritten.contains("?cache=1"))
    }

    func testRelayErrorsUseLocalDiagnosticsAndNeverReflectUntrustedRelayText() throws {
        let untrusted = "INJECTED_SECRET_OR_LOG_FORGERY\nFAKE_LOG_LINE"
        mockRelay.helloBehavior = .error(
            code: "protocol_mismatch",
            message: untrusted,
            min: 2,
            max: 3,
            closeAfter: true
        )
        var capturedError: String?
        let backend = try CouchPadRelayBackend(
            insecureLoopbackURL: mockRelay.baseURL,
            onError: { capturedError = $0 }
        )
        defer { backend.stop() }
        backend.start()

        waitUntil { backend.isTerminalError && capturedError != nil }
        XCTAssertEqual(backend.lastErrorCode, "protocol_mismatch")
        let err = try XCTUnwrap(backend.lastError)
        XCTAssertTrue(err.lowercased().contains("update your relay"))
        XCTAssertTrue(err.contains("v2..v3"))
        XCTAssertFalse(err.contains("INJECTED_SECRET_OR_LOG_FORGERY"), "Untrusted relay message text must never be reflected or logged")
        XCTAssertEqual(capturedError, err)
    }

    func testExplicitRestartAfterTerminalErrorAllocatesFreshRoomAndReachesReady() throws {
        mockRelay.helloBehavior = .error(code: "auth_failed", message: "TV secret rejected.", closeAfter: true)
        let backend = try CouchPadRelayBackend(insecureLoopbackURL: mockRelay.baseURL)
        defer { backend.stop() }

        backend.start()
        waitUntil { backend.isTerminalError && backend.lastErrorCode == "auth_failed" }
        XCTAssertEqual(mockRelay.roomRequests.count, 1)
        XCTAssertNil(backend.roomCode, "Terminal failure must clear failed room credentials")

        // Fix mock relay and explicitly restart backend: must allocate a fresh room (POST /room #2) and reach ready.
        mockRelay.helloBehavior = .welcome()
        backend.start()
        waitUntil { backend.providesSecureContext && !backend.isTerminalError && backend.joinURL() == self.mockRelay.defaultHTTPSJoinURL }
        XCTAssertEqual(mockRelay.roomRequests.count, 2, "Explicit restart after terminal error must call POST /room for a fresh room")
        XCTAssertNotNil(backend.roomCode)
    }

    // MARK: - 11. Opt-in live wrangler dev HTTPS/WSS end-to-end test with Examples/CouchPoker/game.ts

    #if os(macOS)
    private final class LoopbackTrustDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
        func urlSession(
            _ session: URLSession,
            didReceive challenge: URLAuthenticationChallenge,
            completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
        ) {
            let host = challenge.protectionSpace.host.lowercased()
            if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
               let trust = challenge.protectionSpace.serverTrust,
               (host == "127.0.0.1" || host == "localhost" || host == "::1") {
                completionHandler(.useCredential, URLCredential(trust: trust))
                return
            }
            completionHandler(.performDefaultHandling, nil)
        }
    }

    func testLiveWranglerRelayEndToEndWithExampleGameOverHTTPS() throws {
        guard let rawURL = ProcessInfo.processInfo.environment["COUCHKIT_LIVE_RELAY_URL"],
              !rawURL.isEmpty else {
            throw XCTSkip("Set COUCHKIT_LIVE_RELAY_URL=https://127.0.0.1:18787 against live `wrangler dev --local-protocol https` to run this live E2E test.")
        }

        let relayCfg = try CouchPadRelayConfig(urlString: rawURL)
        let trustDelegate = LoopbackTrustDelegate()
        let session = URLSession(configuration: .ephemeral, delegate: trustDelegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let exampleSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Examples/CouchDotsTS/game.ts"),
            encoding: .utf8
        )
        let exampleJS = try CouchTypeScriptStripper.strip(exampleSource)

        let srv = CouchPadServer(config: CouchPadConfig(httpPort: 0, maxSeats: 1, seatHoldSeconds: 0))
        srv.relayURLSessionForTesting = session
        srv.setTransport(.relay(relayCfg))

        let ctx = JSContext()!
        var jsExceptions: [String] = []
        ctx.exceptionHandler = { _, exc in
            jsExceptions.append(exc?.toString() ?? "unknown")
        }
        let engine = CouchCanvasEngine()
        engine.install(into: ctx)
        let padSetHtmlFn: @convention(block) (String) -> Void = { html in
            srv.setCustomPadHTML(html)
        }
        let padSetLayoutFn: @convention(block) (String) -> Void = { json in
            srv.setPadLayoutJSON(json)
        }
        ctx.setObject(padSetHtmlFn, forKeyedSubscript: "__CK_PAD_SET_HTML" as NSString)
        ctx.setObject(padSetLayoutFn, forKeyedSubscript: "__CK_PAD_SET_LAYOUT" as NSString)
        CouchJSBridge.installTransportConfig(
            into: ctx,
            get: { srv.transport },
            set: { srv.setTransport($0) },
            providesSecureContext: { srv.providesActiveSecureContext }
        )
        CouchJSBridge.installLayoutValidator(
            into: ctx,
            transport: { srv.transport },
            providesSecureContext: { srv.providesActiveSecureContext }
        )
        CouchJSBridge.installPadSend(into: ctx, server: srv)
        CouchJSBridge.routePadEvents(from: srv) { ctx }
        CouchJSBridge.routeTransportState(from: srv) { ctx }
        ctx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))

        // Install event observers for padconnect + padmessage (properties sit directly on the shim event).
        ctx.evaluateScript("""
        var __e2eConnects = [];
        var __e2eMessages = [];
        window.addEventListener('padconnect', function(e) {
          __e2eConnects.push({ slot: e.slot, occupant: e.occupant, name: e.name });
        });
        window.addEventListener('padmessage', function(e) {
          __e2eMessages.push({ slot: e.slot, occupant: e.occupant, raw: e.raw, data: e.data });
        });
        """)
        ctx.evaluateScript(exampleJS)
        XCTAssertTrue(jsExceptions.isEmpty, "CouchDotsTS script evaluation threw JS exceptions: \(jsExceptions)")

        // Start CouchPadServer against the live HTTPS wrangler dev relay and wait for POST /room + hello/welcome.
        srv.start()
        defer { srv.stop() }
        waitUntil(timeout: 8.0) { srv.providesActiveSecureContext && !srv.joinURL().isEmpty }

        let joinURLString = srv.joinURL()
        XCTAssertTrue(joinURLString.hasPrefix("https://"), "Expected HTTPS join URL, got \(joinURLString)")
        let joinURL = try XCTUnwrap(URL(string: joinURLString))
        let roomCode = try XCTUnwrap(srv.relayBackend?.roomCode)
        XCTAssertEqual(joinURL.path, "/r/\(roomCode)/pad")

        func httpGet(_ url: URL) throws -> (HTTPURLResponse, Data) {
            let exp = expectation(description: "GET \(url.path)")
            var outResp: HTTPURLResponse?
            var outData: Data?
            var outErr: Error?
            session.dataTask(with: url) { data, resp, err in
                outResp = resp as? HTTPURLResponse
                outData = data
                outErr = err
                exp.fulfill()
            }.resume()
            wait(for: [exp], timeout: 5.0)
            if let outErr { throw outErr }
            return (try XCTUnwrap(outResp), try XCTUnwrap(outData))
        }

        // 1. Phone fetches /r/<room>/pad over HTTPS from the real Cloudflare Worker + Durable Object.
        let (padResp, padData) = try httpGet(joinURL)
        XCTAssertEqual(padResp.statusCode, 200)
        XCTAssertEqual(padResp.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        XCTAssertEqual(padResp.value(forHTTPHeaderField: "X-Content-Type-Options"), "nosniff")
        let padHTML = String(decoding: padData, as: UTF8.self)
        let expectedPhoneWS = "wss://\(joinURL.host!)\(joinURL.port.map { ":\($0)" } ?? "")/r/\(roomCode)/ws"
        XCTAssertTrue(padHTML.contains("window.__CK_SOCKET_URL=\"\(expectedPhoneWS)\""), "Missing __CK_SOCKET_URL in proxied pad HTML")
        XCTAssertTrue(padHTML.contains("/r/\(roomCode)/couchkit-phone.js"), "Missing room-scoped phone SDK script tag")

        // 2. Phone fetches /r/<room>/couchkit-phone.js (~95 KiB) proxied live over relay:asset.
        var sdkComp = URLComponents(url: joinURL, resolvingAgainstBaseURL: false)!
        sdkComp.path = "/r/\(roomCode)/couchkit-phone.js"
        let (sdkResp, sdkData) = try httpGet(try XCTUnwrap(sdkComp.url))
        XCTAssertEqual(sdkResp.statusCode, 200)
        XCTAssertEqual(sdkResp.value(forHTTPHeaderField: "Cache-Control"), "no-store")
        XCTAssertGreaterThan(sdkData.count, 50_000)
        let sdkText = String(decoding: sdkData, as: UTF8.self)
        XCTAssertTrue(sdkText.contains("__CK_SOCKET_URL"))

        // 3. Phone 1 (Alice) opens WSS /r/<room>/ws, sits in seat 0, sends inputs, and receives occupant-guarded private hand.
        func receiveJSON(from ws: URLSessionWebSocketTask, timeout: TimeInterval = 5.0) throws -> [String: Any] {
            let exp = expectation(description: "WS receive")
            var received: [String: Any]?
            var recvErr: Error?
            ws.receive { result in
                switch result {
                case let .success(.string(str)):
                    if let d = str.data(using: .utf8),
                       let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                        received = obj
                    }
                case let .failure(err):
                    recvErr = err
                default:
                    break
                }
                exp.fulfill()
            }
            wait(for: [exp], timeout: timeout)
            if let recvErr { throw recvErr }
            return try XCTUnwrap(received)
        }

        func sendText(_ text: String, on ws: URLSessionWebSocketTask) throws {
            let exp = expectation(description: "WS send")
            var sendErr: Error?
            ws.send(.string(text)) { err in
                sendErr = err
                exp.fulfill()
            }
            wait(for: [exp], timeout: 5.0)
            if let sendErr { throw sendErr }
        }

        let phoneWSURL = try XCTUnwrap(URL(string: expectedPhoneWS))
        let aliceWS = session.webSocketTask(with: phoneWSURL)
        aliceWS.resume()
        defer { aliceWS.cancel(with: .normalClosure, reason: nil) }

        try sendText(#"{"t":"hi","n":"Alice","tok":"tok-alice-e2e"}"#, on: aliceWS)
        let aliceWelcome = try receiveJSON(from: aliceWS)
        XCTAssertEqual(aliceWelcome["t"] as? String, "ok")
        XCTAssertEqual(aliceWelcome["slot"] as? Int, 1)

        waitUntil(timeout: 4.0) {
            (ctx.evaluateScript("__e2eConnects.length")?.toInt32() ?? 0) >= 1
        }
        let occ1 = Int(ctx.evaluateScript("__e2eConnects[0].occupant")?.toInt32() ?? 0)
        XCTAssertGreaterThan(occ1, 0)

        // Send button + custom message input over the real relay WSS and verify TV receives them.
        try sendText(#"{"t":"s","mx":0.75,"my":-0.25,"b":16,"n":"Alice"}"#, on: aliceWS)
        try sendText(#"{"t":"m","action":"check_live_relay","amount":50}"#, on: aliceWS)
        waitUntil(timeout: 4.0) {
            srv.activePads()[0]?.buttonsMask == 16 && (ctx.evaluateScript("__e2eMessages.length")?.toInt32() ?? 0) >= 1
        }
        XCTAssertEqual(srv.activePads()[0]?.buttonsMask, 16)
        XCTAssertEqual(ctx.evaluateScript("JSON.parse(__e2eMessages[0].raw).action")?.toString(), "check_live_relay")

        // Private sendToPad with Alice's occupant reaches Alice wrapped as {"t":"m","d":{...}}.
        let sentAlice = ctx.evaluateScript("CouchKit.sendToPad(0, { t: 'hand', cards: ['AS','KH'] }, { occupant: \(occ1) })")?.toBool() ?? false
        XCTAssertTrue(sentAlice)
        let aliceFrame = try receiveJSON(from: aliceWS)
        XCTAssertEqual(aliceFrame["t"] as? String, "m")
        let alicePayload = try XCTUnwrap(aliceFrame["d"] as? [String: Any])
        XCTAssertEqual(alicePayload["cards"] as? [String], ["AS", "KH"])

        // 4. Alice explicitly vacates seat 0 (`bye`) and disconnects; Bob takes seat 0 with a higher occupant;
        //    stale sendToPad(occ1) is DROPPED and never reaches Bob!
        try sendText(#"{"t":"bye"}"#, on: aliceWS)
        aliceWS.cancel(with: .normalClosure, reason: nil)
        waitUntil(timeout: 4.0) { srv.activePads()[0]?.connected != true }

        let bobWS = session.webSocketTask(with: phoneWSURL)
        bobWS.resume()
        defer { bobWS.cancel(with: .normalClosure, reason: nil) }

        try sendText(#"{"t":"hi","n":"Bob","tok":"tok-bob-e2e"}"#, on: bobWS)
        let bobWelcome = try receiveJSON(from: bobWS)
        XCTAssertEqual(bobWelcome["t"] as? String, "ok")
        XCTAssertEqual(bobWelcome["slot"] as? Int, 1)

        waitUntil(timeout: 4.0) {
            (ctx.evaluateScript("__e2eConnects.length")?.toInt32() ?? 0) >= 2
        }
        let occ2 = Int(ctx.evaluateScript("__e2eConnects[1].occupant")?.toInt32() ?? 0)
        XCTAssertGreaterThan(occ2, occ1)

        // Stale send for Alice's old occupant MUST return false and NEVER reach Bob.
        let staleSent = ctx.evaluateScript("CouchKit.sendToPad(0, { t: 'hand', cards: ['STALE_SECRET'] }, { occupant: \(occ1) })")?.toBool() ?? true
        XCTAssertFalse(staleSent, "Stale occupant send must return false")

        let freshSent = ctx.evaluateScript("CouchKit.sendToPad(0, { t: 'hand', cards: ['QD','JC'] }, { occupant: \(occ2) })")?.toBool() ?? false
        XCTAssertTrue(freshSent)

        let bobFrame = try receiveJSON(from: bobWS)
        XCTAssertEqual(bobFrame["t"] as? String, "m")
        let bobPayload = try XCTUnwrap(bobFrame["d"] as? [String: Any])
        XCTAssertEqual(bobPayload["cards"] as? [String], ["QD", "JC"])
        XCTAssertTrue(jsExceptions.isEmpty, "Unexpected JS exceptions during live relay E2E: \(jsExceptions)")
    }
    #endif
}
