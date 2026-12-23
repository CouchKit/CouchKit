import XCTest
import Foundation
import Network
import JavaScriptCore
@testable import CouchKit

final class CouchPadServerHardeningTests: XCTestCase {
    private var server: CouchPadServer!
    private var openConns: [NWConnection] = []

    private enum RawTCPTestError: Error, LocalizedError, CustomStringConvertible {
        case serverBindTimeout(timeout: TimeInterval)
        case connectFailed(port: UInt16, attempts: Int, elapsed: TimeInterval, diagnostics: [String])
        case connectTimedOut(port: UInt16, attempts: Int, elapsed: TimeInterval, diagnostics: [String])
        case sendTimeout(bytes: Int, timeout: TimeInterval)
        case recvTimeout(context: String, receivedBytes: Int, timeout: TimeInterval)

        var description: String {
            switch self {
            case let .serverBindTimeout(timeout):
                return "CouchPadServer failed to bind loopback HTTP port within \(String(format: "%.2f", timeout))s"
            case let .connectFailed(port, attempts, elapsed, diagnostics):
                let detail = diagnostics.isEmpty ? "no state transitions recorded" : diagnostics.joined(separator: " | ")
                return "TCP connect to 127.0.0.1:\(port) failed after \(attempts) attempt(s) in \(String(format: "%.2f", elapsed))s: \(detail)"
            case let .connectTimedOut(port, attempts, elapsed, diagnostics):
                let detail = diagnostics.isEmpty ? "no state transitions recorded" : diagnostics.joined(separator: " | ")
                return "TCP connect to 127.0.0.1:\(port) timed out after \(attempts) attempt(s) in \(String(format: "%.2f", elapsed))s: \(detail)"
            case let .sendTimeout(bytes, timeout):
                return "TCP send of \(bytes) bytes timed out after \(String(format: "%.2f", timeout))s"
            case let .recvTimeout(context, receivedBytes, timeout):
                return "TCP receive waiting for \(context) timed out after \(String(format: "%.2f", timeout))s (\(receivedBytes) byte(s) received)"
            }
        }

        var errorDescription: String? { description }
    }

    private enum ConnectOutcome {
        case ready(NWConnection)
        case refusedOrFailed
        case timedOut
    }

    private struct ConnectAttemptResult {
        let outcome: ConnectOutcome
        let attempts: Int
        let diagnostics: [String]

        var connected: Bool {
            if case .ready = outcome { return true }
            return false
        }

        var timedOut: Bool {
            if case .timedOut = outcome { return true }
            return false
        }
    }

    private final class SendResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var _error: NWError?

        func complete(_ error: NWError?) {
            lock.lock()
            _error = error
            lock.unlock()
        }

        var error: NWError? {
            lock.lock()
            defer { lock.unlock() }
            return _error
        }
    }

    private final class RecvResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        private var closed = false

        func complete(data: Data, closed: Bool) {
            lock.lock()
            self.data = data
            self.closed = closed
            lock.unlock()
        }

        func snapshot() -> (data: Data, closed: Bool) {
            lock.lock()
            defer { lock.unlock() }
            return (data, closed)
        }
    }

    override func tearDown() {
        for c in openConns {
            c.stateUpdateHandler = nil
            c.cancel()
        }
        openConns.removeAll()
        server?.stop()
        server = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private static func describeConnectionState(_ state: NWConnection.State) -> String {
        switch state {
        case .setup: return "setup"
        case .preparing: return "preparing"
        case .ready: return "ready"
        case .waiting(let error): return "waiting(\(error))"
        case .failed(let error): return "failed(\(error))"
        case .cancelled: return "cancelled"
        @unknown default: return "unknown(\(state))"
        }
    }

    private func makeLoopbackTCPConnection(port: NWEndpoint.Port) -> NWConnection {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.requiredInterfaceType = .loopback
        return NWConnection(host: .ipv4(.loopback), port: port, using: params)
    }

    private func startServer(
        seats: Int = 4,
        port: UInt16 = 0,
        maxPending: Int? = nil,
        pendingTimeout: CFAbsoluteTime? = nil
    ) throws -> UInt16 {
        let srv = CouchPadServer(config: CouchPadConfig(httpPort: port, maxSeats: seats))
        if let maxPending, let pendingTimeout {
            srv.setPendingLimitsForTesting(maxCount: maxPending, timeout: pendingTimeout)
        }
        server = srv
        srv.start()
        let timeout: TimeInterval = 5.0
        let deadline = Date().addingTimeInterval(timeout)
        while srv.boundHTTPPort == 0 && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.002))
        }
        let bound = srv.boundHTTPPort
        guard bound != 0 else {
            throw RawTCPTestError.serverBindTimeout(timeout: timeout)
        }
        return bound
    }

    private func connectRawTCP(
        port: UInt16,
        expectSuccess: Bool = true,
        maxAttempts: Int? = nil,
        maxWaitingRestarts: Int = 3,
        attemptTimeout: TimeInterval = 3.0,
        totalTimeout: TimeInterval? = nil
    ) throws -> ConnectAttemptResult {
        let nwPort = try XCTUnwrap(NWEndpoint.Port(rawValue: port))
        let allowedAttempts = max(1, maxAttempts ?? (expectSuccess ? 3 : 1))
        let overallBudget = totalTimeout ?? (expectSuccess ? 10.0 : 3.0)
        let overallDeadline = Date().addingTimeInterval(overallBudget)
        var diagnostics: [String] = []
        var attemptsRun = 0
        var lastOutcomeTimedOut = false

        for attempt in 1...allowedAttempts {
            let remaining = overallDeadline.timeIntervalSinceNow
            if remaining <= 0 {
                lastOutcomeTimedOut = true
                diagnostics.append("overall connect budget (\(String(format: "%.2f", overallBudget))s) exhausted before attempt \(attempt)")
                break
            }
            attemptsRun = attempt
            let perAttemptTimeout = expectSuccess ? min(attemptTimeout, remaining) : remaining

            let conn = makeLoopbackTCPConnection(port: nwPort)
            let sem = DispatchSemaphore(value: 0)
            let queue = DispatchQueue(label: "test.raw.tcp.\(UUID().uuidString)")
            var settled = false
            var didConnect = false
            var waitingRestarts = 0
            var transitions: [String] = []

            conn.stateUpdateHandler = { state in
                transitions.append(Self.describeConnectionState(state))
                guard !settled else { return }
                switch state {
                case .ready:
                    settled = true
                    didConnect = true
                    sem.signal()
                case .failed, .cancelled:
                    settled = true
                    didConnect = false
                    sem.signal()
                case .waiting:
                    if !expectSuccess {
                        settled = true
                        didConnect = false
                        sem.signal()
                    } else if waitingRestarts < maxWaitingRestarts {
                        // Network.framework parks a connection in .waiting on a transient error (for example a refused
                        // connect during listener bringup on a loaded CI runner) and only retries on a path change,
                        // which loopback never gets. Perform a bounded in-place restart before opening a fresh socket.
                        waitingRestarts += 1
                        queue.asyncAfter(deadline: .now() + 0.05) {
                            if !settled { conn.restart() }
                        }
                    } else {
                        settled = true
                        didConnect = false
                        sem.signal()
                    }
                default:
                    break
                }
            }

            conn.start(queue: queue)
            let waitResult = sem.wait(timeout: .now() + perAttemptTimeout)
            let (connected, states, wasSettled) = queue.sync { () -> (Bool, [String], Bool) in
                let wasSettled = settled
                settled = true
                conn.stateUpdateHandler = nil
                return (didConnect, transitions, wasSettled)
            }

            if connected {
                openConns.append(conn)
                if attempt > 1 || states.contains(where: { $0.hasPrefix("waiting(") }) {
                    print("connectRawTCP to 127.0.0.1:\(port) succeeded on attempt \(attempt): [\(states.joined(separator: " -> "))]")
                }
                return ConnectAttemptResult(outcome: .ready(conn), attempts: attemptsRun, diagnostics: diagnostics)
            }

            conn.cancel()
            let attemptTimedOut = (waitResult == .timedOut && !wasSettled)
            lastOutcomeTimedOut = attemptTimedOut
            let timeoutNote = attemptTimedOut
                ? " (timed out after \(String(format: "%.2f", perAttemptTimeout))s)"
                : ""
            diagnostics.append("attempt \(attempt): [\(states.joined(separator: " -> "))]\(timeoutNote)")

            if !expectSuccess {
                return ConnectAttemptResult(
                    outcome: attemptTimedOut ? .timedOut : .refusedOrFailed,
                    attempts: attemptsRun,
                    diagnostics: diagnostics
                )
            }
            if attempt < allowedAttempts && Date() < overallDeadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }

        return ConnectAttemptResult(
            outcome: lastOutcomeTimedOut ? .timedOut : .refusedOrFailed,
            attempts: attemptsRun,
            diagnostics: diagnostics
        )
    }

    private func connectRawTCPReady(
        port: UInt16,
        maxAttempts: Int = 3,
        maxWaitingRestarts: Int = 3,
        attemptTimeout: TimeInterval = 3.0,
        totalTimeout: TimeInterval = 10.0
    ) throws -> NWConnection {
        let startedAt = Date()
        let res = try connectRawTCP(
            port: port,
            expectSuccess: true,
            maxAttempts: maxAttempts,
            maxWaitingRestarts: maxWaitingRestarts,
            attemptTimeout: attemptTimeout,
            totalTimeout: totalTimeout
        )
        if case let .ready(conn) = res.outcome {
            return conn
        }
        var diagnostics = res.diagnostics
        if let srv = server {
            diagnostics.append(
                "server(boundPort=\(srv.boundHTTPPort), hasListener=\(srv.hasActiveListenerForTesting), pending=\(srv.pendingConnectionCountForTesting))"
            )
        }
        let elapsed = Date().timeIntervalSince(startedAt)
        switch res.outcome {
        case .ready(let conn):
            return conn
        case .refusedOrFailed:
            throw RawTCPTestError.connectFailed(
                port: port,
                attempts: res.attempts,
                elapsed: elapsed,
                diagnostics: diagnostics
            )
        case .timedOut:
            throw RawTCPTestError.connectTimedOut(
                port: port,
                attempts: res.attempts,
                elapsed: elapsed,
                diagnostics: diagnostics
            )
        }
    }

    private func sendRaw(_ data: Data, on conn: NWConnection, timeout: TimeInterval = 3.0) throws {
        let sem = DispatchSemaphore(value: 0)
        let box = SendResultBox()
        conn.send(content: data, completion: .contentProcessed { err in
            box.complete(err)
            sem.signal()
        })
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            throw RawTCPTestError.sendTimeout(bytes: data.count, timeout: timeout)
        }
        if let err = box.error { throw err }
    }

    private func receiveAvailable(
        on conn: NWConnection,
        minBytes: Int = 1,
        timeout: TimeInterval = 3.0
    ) -> (data: Data, closed: Bool, timedOut: Bool) {
        let sem = DispatchSemaphore(value: 0)
        let box = RecvResultBox()
        conn.receive(minimumIncompleteLength: minBytes, maximumLength: 65536) { data, _, isComplete, err in
            box.complete(data: data ?? Data(), closed: isComplete || err != nil)
            sem.signal()
        }
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            return (Data(), false, true)
        }
        let result = box.snapshot()
        return (result.data, result.closed, false)
    }

    private func receiveUntil(on conn: NWConnection, marker: Data, timeout: TimeInterval = 3.0) throws -> Data {
        var acc = Data()
        let deadline = Date().addingTimeInterval(timeout)
        while acc.range(of: marker) == nil {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                throw RawTCPTestError.recvTimeout(
                    context: "marker(\(marker.count)B)",
                    receivedBytes: acc.count,
                    timeout: timeout
                )
            }
            let chunk = receiveAvailable(on: conn, minBytes: 1, timeout: remaining)
            acc.append(chunk.data)
            if acc.range(of: marker) != nil { break }
            if chunk.timedOut {
                throw RawTCPTestError.recvTimeout(
                    context: "marker(\(marker.count)B)",
                    receivedBytes: acc.count,
                    timeout: timeout
                )
            }
            if chunk.closed { break }
        }
        return acc
    }

    private func readAllUntilClose(on conn: NWConnection, timeout: TimeInterval = 3.0) throws -> (data: Data, closed: Bool) {
        var acc = Data()
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 {
                throw RawTCPTestError.recvTimeout(
                    context: "EOF/close",
                    receivedBytes: acc.count,
                    timeout: timeout
                )
            }
            let res = receiveAvailable(on: conn, minBytes: 1, timeout: remaining)
            acc.append(res.data)
            if res.closed { return (acc, true) }
            if res.timedOut {
                throw RawTCPTestError.recvTimeout(
                    context: "EOF/close",
                    receivedBytes: acc.count,
                    timeout: timeout
                )
            }
        }
    }

    private func waitUntil(timeout: TimeInterval = 3.0, _ predicate: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() { return true }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.002))
        }
        return predicate()
    }

    private static func makeClientWSFrame(
        fin: Bool,
        opcode: UInt8,
        payload: Data,
        rsv: UInt8 = 0,
        masked: Bool = true,
        mask: [UInt8] = [0x12, 0x34, 0x56, 0x78]
    ) -> Data {
        var out = Data()
        out.append((fin ? 0x80 : 0x00) | (rsv & 0x70) | (opcode & 0x0F))
        let maskBit: UInt8 = masked ? 0x80 : 0x00
        if payload.count < 126 {
            out.append(maskBit | UInt8(payload.count))
        } else if payload.count <= 0xFFFF {
            out.append(maskBit | 126)
            out.append(UInt8((payload.count >> 8) & 0xFF))
            out.append(UInt8(payload.count & 0xFF))
        } else {
            out.append(maskBit | 127)
            let len = UInt64(payload.count)
            for shift in stride(from: 56, through: 0, by: -8) {
                out.append(UInt8((len >> UInt64(shift)) & 0xFF))
            }
        }
        if masked {
            out.append(contentsOf: mask)
            for (i, byte) in payload.enumerated() {
                out.append(byte ^ mask[i & 3])
            }
        } else {
            out.append(payload)
        }
        return out
    }

    // MARK: - HTTP header parsing & fragmented headers

    func testParseHTTPRequestHeaderValidation() {
        XCTAssertEqual(
            CouchPadServer.parseHTTPRequestHeader(Data("GET /pad HTTP/1.1\r\nHost: localhost".utf8)),
            .get(path: "/pad")
        )
        // Non-websocket Upgrade header (e.g. h2c) still serves normal GET.
        XCTAssertEqual(
            CouchPadServer.parseHTTPRequestHeader(Data("GET /pad HTTP/1.1\r\nHost: localhost\r\nUpgrade: h2c".utf8)),
            .get(path: "/pad")
        )
        XCTAssertEqual(
            CouchPadServer.parseHTTPRequestHeader(Data("GET /ws HTTP/1.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==".utf8)),
            .webSocketUpgrade(key: "dGhlIHNhbXBsZSBub25jZQ==")
        )
        // Non-GET must never upgrade
        XCTAssertEqual(
            CouchPadServer.parseHTTPRequestHeader(Data("POST /ws HTTP/1.1\r\nUpgrade: websocket\r\nSec-WebSocket-Key: abc123==".utf8)),
            .badRequest
        )
        // Empty or missing Sec-WebSocket-Key must be rejected (never upgraded or treated as GET)
        XCTAssertEqual(
            CouchPadServer.parseHTTPRequestHeader(Data("GET /ws HTTP/1.1\r\nUpgrade: websocket\r\nSec-WebSocket-Key:    ".utf8)),
            .badRequest
        )
        XCTAssertEqual(
            CouchPadServer.parseHTTPRequestHeader(Data("GET /ws HTTP/1.1\r\nUpgrade: websocket".utf8)),
            .badRequest
        )
    }

    func testFragmentedHTTPGETHeadersAcrossMultipleTCPChunks() throws {
        let port = try startServer()
        let conn = try connectRawTCPReady(port: port)

        // Split the GET request across tiny chunks, including splitting \r\n\r\n across two writes.
        let chunks = [
            "GET ",
            "/pad HTTP/1.1\r\n",
            "Host: 127.0.0.1\r",
            "\nUser-Agent: Test\r\n\r",
            "\n",
        ]
        for piece in chunks {
            try sendRaw(Data(piece.utf8), on: conn)
            Thread.sleep(forTimeInterval: 0.015)
        }

        let response = try receiveUntil(on: conn, marker: Data("</html>".utf8))
        let text = String(decoding: response, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 200 OK\r\n"), "Expected 200 OK, got: \(text.prefix(120))")
        XCTAssertTrue(text.contains("<!doctype html>"))
    }

    func testFragmentedWSUpgradeAndBadUpgradeRejection() throws {
        let port = try startServer()

        // 1. Valid WS upgrade split across chunks
        let wsConn = try connectRawTCPReady(port: port)
        let key = "dGhlIHNhbXBsZSBub25jZQ=="
        let upgradeChunks = [
            "GET /ws HTTP/1.1\r\nHost: 127.0.0.1\r\n",
            "Upgrade: web",
            "socket\r\nConnection: Upgrade\r\n",
            "Sec-WebSocket-Key: \(key)\r\n\r\n",
        ]
        for piece in upgradeChunks {
            try sendRaw(Data(piece.utf8), on: wsConn)
            Thread.sleep(forTimeInterval: 0.015)
        }
        let upgradeResp = try receiveUntil(on: wsConn, marker: Data("\r\n\r\n".utf8))
        let upgradeText = String(decoding: upgradeResp, as: UTF8.self)
        XCTAssertTrue(upgradeText.hasPrefix("HTTP/1.1 101 Switching Protocols\r\n"), "Got: \(upgradeText)")
        XCTAssertTrue(upgradeText.contains("Sec-WebSocket-Accept: \(CouchPadServer.webSocketAcceptKey(for: key))"))

        // 2. POST upgrade rejected with 400
        let postConn = try connectRawTCPReady(port: port)
        try sendRaw(Data("POST /ws HTTP/1.1\r\nUpgrade: websocket\r\nSec-WebSocket-Key: \(key)\r\n\r\n".utf8), on: postConn)
        let postResp = String(decoding: try receiveUntil(on: postConn, marker: Data("\r\n\r\n".utf8)), as: UTF8.self)
        XCTAssertTrue(postResp.hasPrefix("HTTP/1.1 400 Bad Request\r\n"), "Expected 400 for POST upgrade, got: \(postResp)")

        // 3. Empty Sec-WebSocket-Key rejected with 400
        let emptyKeyConn = try connectRawTCPReady(port: port)
        try sendRaw(Data("GET /ws HTTP/1.1\r\nUpgrade: websocket\r\nSec-WebSocket-Key:   \r\n\r\n".utf8), on: emptyKeyConn)
        let emptyResp = String(decoding: try receiveUntil(on: emptyKeyConn, marker: Data("\r\n\r\n".utf8)), as: UTF8.self)
        XCTAssertTrue(emptyResp.hasPrefix("HTTP/1.1 400 Bad Request\r\n"), "Expected 400 for empty WS key, got: \(emptyResp)")
    }

    func testPipelinedWSUpgradeAndHiFrameInSingleTCPWrite() throws {
        let port = try startServer()
        let conn = try connectRawTCPReady(port: port)
        let key = "dGhlIHNhbXBsZSBub25jZQ=="
        var combined = Data("GET /ws HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: \(key)\r\n\r\n".utf8)
        combined.append(Self.makeClientWSFrame(fin: true, opcode: 0x1, payload: Data(#"{"t":"hi","n":"Pipelined","tok":"tokPIPE0001"}"#.utf8)))
        try sendRaw(combined, on: conn)

        let reply = try receiveUntil(on: conn, marker: Data("\"slot\":1}".utf8))
        let text = String(decoding: reply, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 101 Switching Protocols\r\n"), "Expected 101 before pipelined ok, got: \(text)")
        XCTAssertTrue(text.contains(#"{"t":"ok","slot":1}"#), "Expected trailing hi frame to be decoded and seated")
        XCTAssertEqual(server.activePads().count, 1)
    }

    func testOversizedHTTPHeaderClosesConnectionAndCleansUp() throws {
        let port = try startServer()
        let conn = try connectRawTCPReady(port: port)

        // Send more than maxHTTPHeaderBytes without terminating \r\n\r\n.
        var payload = Data("GET /pad HTTP/1.1\r\nX-Pad: ".utf8)
        payload.append(Data(repeating: UInt8(ascii: "A"), count: CouchPadServer.maxHTTPHeaderBytes + 512))
        try sendRaw(payload, on: conn)

        let res = try readAllUntilClose(on: conn, timeout: 3.0)
        XCTAssertTrue(res.closed, "Server must close connection on oversized HTTP header")
        XCTAssertTrue(res.data.isEmpty, "Oversized HTTP header must not receive a 200 response")
        XCTAssertTrue(waitUntil { self.server.pendingConnectionCountForTesting == 0 })
    }

    // MARK: - RFC 6455 fragmented WebSocket frames

    func testDecodeWSFramesReassemblesFragmentsAndInterleavedControlFrames() {
        var state = CouchPadServer.WSConnectionBuffer()
        state.raw.append(Self.makeClientWSFrame(fin: false, opcode: 0x1, payload: Data("{\"t\":\"m\",".utf8)))
        state.raw.append(Self.makeClientWSFrame(fin: true, opcode: 0x9, payload: Data("hb".utf8)))
        state.raw.append(Self.makeClientWSFrame(fin: false, opcode: 0x0, payload: Data("\"d\":".utf8)))
        state.raw.append(Self.makeClientWSFrame(fin: true, opcode: 0x0, payload: Data("{\"ok\":true}}".utf8)))

        let result = CouchPadServer.decodeWSFrames(&state)
        XCTAssertFalse(result.failed)
        XCTAssertEqual(result.frames.count, 2)
        XCTAssertEqual(result.frames[0].0, 0x9)
        XCTAssertEqual(String(decoding: result.frames[0].1, as: UTF8.self), "hb")
        XCTAssertEqual(result.frames[1].0, 0x1)
        XCTAssertEqual(String(decoding: result.frames[1].1, as: UTF8.self), #"{"t":"m","d":{"ok":true}}"#)
        XCTAssertTrue(state.raw.isEmpty)
        XCTAssertNil(state.fragmentOpcode)
        XCTAssertTrue(state.fragmentPayload.isEmpty)
    }

    func testDecodeWSFramesRejectsProtocolViolationsAndOversizedFragments() {
        // Unmasked client frame (RFC 6455 §5.1)
        var unmasked = CouchPadServer.WSConnectionBuffer()
        unmasked.raw.append(Self.makeClientWSFrame(fin: true, opcode: 0x1, payload: Data("hi".utf8), masked: false))
        XCTAssertTrue(CouchPadServer.decodeWSFrames(&unmasked).failed)

        // Non-zero RSV bits without negotiated extension (RFC 6455 §5.2)
        var nonZeroRsv = CouchPadServer.WSConnectionBuffer()
        nonZeroRsv.raw.append(Self.makeClientWSFrame(fin: true, opcode: 0x1, payload: Data("hi".utf8), rsv: 0x40))
        XCTAssertTrue(CouchPadServer.decodeWSFrames(&nonZeroRsv).failed)

        // Unexpected continuation without leading data frame
        var unexpectedCont = CouchPadServer.WSConnectionBuffer()
        unexpectedCont.raw.append(Self.makeClientWSFrame(fin: true, opcode: 0x0, payload: Data("bad".utf8)))
        XCTAssertTrue(CouchPadServer.decodeWSFrames(&unexpectedCont).failed)

        // New text frame while prior fragment is still open
        var interleavedData = CouchPadServer.WSConnectionBuffer()
        interleavedData.raw.append(Self.makeClientWSFrame(fin: false, opcode: 0x1, payload: Data("part1".utf8)))
        interleavedData.raw.append(Self.makeClientWSFrame(fin: true, opcode: 0x1, payload: Data("illegal".utf8)))
        XCTAssertTrue(CouchPadServer.decodeWSFrames(&interleavedData).failed)

        // Fragmented control frame (RFC 6455 §5.5 forbids FIN=0 on control frames)
        var fragPing = CouchPadServer.WSConnectionBuffer()
        fragPing.raw.append(Self.makeClientWSFrame(fin: false, opcode: 0x9, payload: Data("p".utf8)))
        XCTAssertTrue(CouchPadServer.decodeWSFrames(&fragPing).failed)

        // Oversized control frame (>125 bytes)
        var bigPing = CouchPadServer.WSConnectionBuffer()
        bigPing.raw.append(Self.makeClientWSFrame(fin: true, opcode: 0x9, payload: Data(repeating: 0x41, count: 126)))
        XCTAssertTrue(CouchPadServer.decodeWSFrames(&bigPing).failed)

        // Cumulative fragmented payload exceeding maxWSFrameBytes
        var oversized = CouchPadServer.WSConnectionBuffer()
        let chunk = Data(repeating: UInt8(ascii: "x"), count: 32 * 1024)
        oversized.raw.append(Self.makeClientWSFrame(fin: false, opcode: 0x1, payload: chunk))
        XCTAssertFalse(CouchPadServer.decodeWSFrames(&oversized).failed)
        oversized.raw.append(Self.makeClientWSFrame(fin: false, opcode: 0x0, payload: chunk))
        XCTAssertFalse(CouchPadServer.decodeWSFrames(&oversized).failed)
        oversized.raw.append(Self.makeClientWSFrame(fin: true, opcode: 0x0, payload: Data([UInt8(ascii: "!")])))
        XCTAssertTrue(CouchPadServer.decodeWSFrames(&oversized).failed)
    }

    func testFragmentedWebSocketMessagesAndCloseEchoOverLoopbackSocket() throws {
        let port = try startServer()
        var receivedMessages: [(Int, String)] = []
        server.onCustomMessage = { slot, raw in
            receivedMessages.append((slot, raw))
        }

        let conn = try connectRawTCPReady(port: port)
        let key = "dGhlIHNhbXBsZSBub25jZQ=="
        try sendRaw(Data("GET /ws HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: \(key)\r\n\r\n".utf8), on: conn)
        _ = try receiveUntil(on: conn, marker: Data("\r\n\r\n".utf8))

        // Send `hi` across 3 fragments with an interleaved WS ping control frame.
        try sendRaw(Self.makeClientWSFrame(fin: false, opcode: 0x1, payload: Data("{\"t\":\"h".utf8)), on: conn)
        try sendRaw(Self.makeClientWSFrame(fin: true, opcode: 0x9, payload: Data("ping".utf8)), on: conn)
        try sendRaw(Self.makeClientWSFrame(fin: false, opcode: 0x0, payload: Data("i\",\"n\":\"Frag".utf8)), on: conn)
        try sendRaw(Self.makeClientWSFrame(fin: true, opcode: 0x0, payload: Data("Phone\",\"tok\":\"tokFRAG0001\"}".utf8)), on: conn)

        // Expect pong frame (0x8A 0x04 "ping") and ok text frame containing `"slot":1`.
        let reply = try receiveUntil(on: conn, marker: Data("\"slot\":1}".utf8))
        XCTAssertTrue(reply.range(of: Data([0x8A, 0x04]) + Data("ping".utf8)) != nil, "Expected WS pong reply")
        XCTAssertTrue(String(decoding: reply, as: UTF8.self).contains("{\"t\":\"ok\",\"slot\":1}"))

        // Send fragmented custom message and verify reassembly reaches onCustomMessage.
        try sendRaw(Self.makeClientWSFrame(fin: false, opcode: 0x1, payload: Data("{\"t\":\"m\",\"d\":".utf8)), on: conn)
        try sendRaw(Self.makeClientWSFrame(fin: true, opcode: 0x0, payload: Data("{\"move\":\"check\"}}".utf8)), on: conn)

        XCTAssertTrue(waitUntil { receivedMessages.count == 1 })
        XCTAssertEqual(receivedMessages.first?.0, 0)
        XCTAssertEqual(receivedMessages.first?.1, #"{"t":"m","d":{"move":"check"}}"#)

        // Send client close frame and verify server echoes RFC 6455 close frame (1000) and closes.
        try sendRaw(Self.makeClientWSFrame(fin: true, opcode: 0x8, payload: Data([0x03, 0xE8])), on: conn)
        let closeResult = try readAllUntilClose(on: conn, timeout: 3.0)
        XCTAssertTrue(closeResult.closed)
        XCTAssertEqual(closeResult.data, Data([0x88, 0x02, 0x03, 0xE8]))
    }

    // MARK: - Idle / unseated connection cap & eviction

    func testUnseatedConnectionCapAndIdleEvictionCleansWSBuffers() throws {
        let port = try startServer(seats: 4, maxPending: 2, pendingTimeout: 1.0)

        // Open 2 unseated WS connections that send partial WS frames (populating wsBuffers) but never send `hi`.
        var idleSockets: [NWConnection] = []
        for idx in 0..<2 {
            let conn = try connectRawTCPReady(port: port)
            let key = "dGhlIHNhbXBsZSBub25jZTA\(idx)=="
            try sendRaw(Data("GET /ws HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: \(key)\r\n\r\n".utf8), on: conn)
            let resp = try receiveUntil(on: conn, marker: Data("\r\n\r\n".utf8))
            XCTAssertTrue(String(decoding: resp, as: UTF8.self).contains("101 Switching Protocols"))
            // Send an incomplete fragmented frame so wsBuffers holds state for this unseated socket.
            try sendRaw(Self.makeClientWSFrame(fin: false, opcode: 0x1, payload: Data("partial-\(idx)".utf8)), on: conn)
            idleSockets.append(conn)
        }

        XCTAssertTrue(waitUntil { self.server.pendingConnectionCountForTesting == 2 && self.server.wsBufferCountForTesting == 2 })

        // 3rd unseated connection must be rejected with zero HTTP bytes because both pending sockets have sent data.
        let overflowConn = try connectRawTCPReady(port: port)
        try? sendRaw(Data("GET /pad HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8), on: overflowConn)
        let overflowRes = try readAllUntilClose(on: overflowConn, timeout: 2.0)
        XCTAssertTrue(overflowRes.closed, "Connection beyond maxPendingConnections must be closed")
        XCTAssertTrue(overflowRes.data.isEmpty, "Rejected overflow connection must receive zero bytes, got: \(String(decoding: overflowRes.data, as: UTF8.self))")

        // Wait for the pending timeout sweep (1.0s) to evict both idle sockets and purge wsBuffers.
        for conn in idleSockets {
            let res = try readAllUntilClose(on: conn, timeout: 3.0)
            XCTAssertTrue(res.closed, "Idle unseated socket must be evicted after timeout")
        }
        XCTAssertTrue(waitUntil(timeout: 2.0) {
            self.server.pendingConnectionCountForTesting == 0 && self.server.wsBufferCountForTesting == 0
        })

        // After eviction, a fresh phone must upgrade and claim a seat cleanly.
        let fresh = try connectRawTCPReady(port: port)
        let key = "dGhlIHNhbXBsZSBub25jZTk5=="
        var req = Data("GET /ws HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: \(key)\r\n\r\n".utf8)
        req.append(Self.makeClientWSFrame(fin: true, opcode: 0x1, payload: Data(#"{"t":"hi","n":"Fresh","tok":"tokFRESH01"}"#.utf8)))
        try sendRaw(req, on: fresh)
        let okResp = try receiveUntil(on: fresh, marker: Data("\"slot\":1}".utf8))
        XCTAssertTrue(String(decoding: okResp, as: UTF8.self).contains(#"{"t":"ok","slot":1}"#))
        XCTAssertEqual(server.activePads().count, 1)
    }

    func testSilentSpeculativePreconnectIsEvictedWhenPendingCapIsReached() throws {
        let port = try startServer(seats: 4, maxPending: 2, pendingTimeout: 5.0)

        // Open 2 silent TCP sockets (0 bytes sent, like Safari speculative preconnects).
        let silent1 = try connectRawTCPReady(port: port)
        Thread.sleep(forTimeInterval: 0.02)
        _ = try connectRawTCPReady(port: port)
        XCTAssertTrue(waitUntil { self.server.pendingConnectionCountForTesting == 2 })

        // A 3rd real client must evict the oldest silent socket (silent1) and succeed with 200 OK.
        let real = try connectRawTCPReady(port: port)
        try sendRaw(Data("GET /pad HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8), on: real)
        let okResp = try receiveUntil(on: real, marker: Data("</html>".utf8))
        XCTAssertTrue(String(decoding: okResp, as: UTF8.self).hasPrefix("HTTP/1.1 200 OK\r\n"))

        let silent1Res = try readAllUntilClose(on: silent1, timeout: 2.0)
        XCTAssertTrue(silent1Res.closed, "Oldest silent pending socket must be evicted to make room for real client")
    }

    // MARK: - start() / stop() race safety & callback synchronization

    func testStartStopRaceSafetyLeavesNoOrphanedListener() throws {
        // Pre-bind an occupied TCP port so CouchPadServer.start() hits .failed and retries startHTTP(port: nil).
        let occupiedListener = try NWListener(using: .tcp)
        let readySem = DispatchSemaphore(value: 0)
        occupiedListener.stateUpdateHandler = { state in
            if case .ready = state { readySem.signal() }
        }
        occupiedListener.newConnectionHandler = { conn in conn.cancel() }
        occupiedListener.start(queue: DispatchQueue(label: "test.occupier"))
        defer {
            occupiedListener.stateUpdateHandler = nil
            occupiedListener.newConnectionHandler = nil
            occupiedListener.cancel()
        }
        XCTAssertEqual(readySem.wait(timeout: .now() + 3.0), .success, "occupiedListener failed to become ready")
        let occupiedPort = try XCTUnwrap(occupiedListener.port?.rawValue)

        let srv = CouchPadServer(config: CouchPadConfig(httpPort: occupiedPort))
        server = srv

        // 1. First verify the retry-on-occupied-port path actually runs and binds a fallback ephemeral port.
        srv.start()
        XCTAssertTrue(waitUntil(timeout: 3.0) { srv.boundHTTPPort != 0 })
        let fallbackPort = srv.boundHTTPPort
        XCTAssertNotEqual(fallbackPort, occupiedPort, "Expected fallback bind onto ephemeral port after occupiedPort failed")
        srv.stop()
        XCTAssertTrue(waitUntil(timeout: 3.0) { srv.liveListenerCountForTesting == 0 })

        // 2. Hammer start/stop concurrently across threads to exercise listener lifecycle & retry races.
        let group = DispatchGroup()
        let q1 = DispatchQueue(label: "test.race.1", attributes: .concurrent)
        var observedPorts = Set<UInt16>()
        let portLock = NSLock()
        for i in 0..<24 {
            group.enter()
            q1.async {
                if i % 2 == 0 {
                    srv.start()
                    srv.onEvent = { _ in }
                    srv.onCustomMessage = { _, _ in }
                } else {
                    let p = srv.boundHTTPPort
                    if p != 0 {
                        portLock.lock(); observedPorts.insert(p); portLock.unlock()
                    }
                    srv.stop()
                    srv.onEvent = nil
                    srv.onCustomMessage = nil
                }
                group.leave()
            }
        }
        group.wait()

        // 3. Final stop must cancel every started listener (including any retry listener) with zero orphans.
        let lastPort = srv.boundHTTPPort
        if lastPort != 0 { observedPorts.insert(lastPort) }
        srv.stop()
        XCTAssertTrue(
            waitUntil(timeout: 3.0) { srv.liveListenerCountForTesting == 0 },
            "Every started NWListener must reach .cancelled; remaining: \(srv.liveListenerCountForTesting)"
        )
        XCTAssertFalse(srv.hasActiveListenerForTesting)
        XCTAssertEqual(srv.boundHTTPPort, 0)
        XCTAssertEqual(srv.pendingConnectionCountForTesting, 0)

        // Confirm none of the previously bound fallback ports are still accepting TCP connections.
        for port in observedPorts where port != occupiedPort {
            let probe = try connectRawTCP(port: port, expectSuccess: false)
            XCTAssertFalse(probe.connected, "Orphaned listener still accepting connections on port \(port)")
            XCTAssertFalse(
                probe.timedOut,
                "Probe to closed port \(port) timed out instead of receiving definitive refusal/failure: \(probe.diagnostics.joined(separator: " | "))"
            )
        }
    }

    func testConnectRawTCPReadyBailsEarlyWithDiagnosticsOnRefusedPort() throws {
        // On Darwin XNU, an unbound-without-listen IPv4/dual-stack PCB drops SYNs (TCPS_CLOSED), while port 1 (< 1024, outside the 49152-65535 ephemeral range and EACCES for non-root 127.0.0.1 binds) is immune to IPv4/IPv6 ephemeral contention and returns immediate ECONNREFUSED.
        let closedPort: UInt16 = 1

        let budget: TimeInterval = 3.0
        let started = Date()
        do {
            _ = try connectRawTCPReady(
                port: closedPort,
                maxAttempts: 1,
                maxWaitingRestarts: 1,
                attemptTimeout: budget,
                totalTimeout: budget
            )
            XCTFail("Expected connectRawTCPReady to throw on refused port \(closedPort)")
        } catch let error as RawTCPTestError {
            let wallElapsed = Date().timeIntervalSince(started)
            guard case let .connectFailed(port, attempts, reportedElapsed, diagnostics) = error else {
                XCTFail("Expected terminal .connectFailed (not timeout/budget exhaustion), got: \(error)")
                return
            }
            XCTAssertEqual(port, closedPort)
            XCTAssertEqual(attempts, 1)
            XCTAssertLessThan(
                wallElapsed,
                budget * 0.5,
                "connectRawTCPReady must bail out well below timeout budget (\(budget)s); elapsed=\(String(format: "%.2f", wallElapsed))s"
            )
            XCTAssertLessThan(reportedElapsed, budget * 0.5)
            let msg = error.description
            XCTAssertTrue(msg.contains("127.0.0.1:\(closedPort)"), "Expected port in diagnostic: \(msg)")
            XCTAssertFalse(
                diagnostics.contains(where: { $0.contains("timed out") }),
                "Expected terminal refusal diagnostics without timeout: \(msg)"
            )
            XCTAssertTrue(
                msg.contains("waiting(") || msg.contains("failed("),
                "Expected NWConnection state/error transition in diagnostic: \(msg)"
            )
            XCTAssertTrue(openConns.isEmpty, "Failed connection must be cancelled and not leaked in openConns")
        }
    }

    // MARK: - Listener failure & port recovery

    private func pickFreePort() throws -> UInt16 {
        let probe = try NWListener(using: .tcp)
        let readySem = DispatchSemaphore(value: 0)
        let cancelledSem = DispatchSemaphore(value: 0)
        probe.stateUpdateHandler = { state in
            switch state {
            case .ready:
                readySem.signal()
            case .cancelled:
                cancelledSem.signal()
            default:
                break
            }
        }
        probe.newConnectionHandler = { conn in conn.cancel() }
        probe.start(queue: DispatchQueue(label: "test.free-port-probe"))
        XCTAssertEqual(readySem.wait(timeout: .now() + 3.0), .success, "free-port probe failed to become ready")
        let port = try XCTUnwrap(probe.port?.rawValue)
        probe.cancel()
        XCTAssertEqual(cancelledSem.wait(timeout: .now() + 3.0), .success, "free-port probe failed to cancel")
        return port
    }

    func testListenerFailureAfterReadyRecoversConfiguredPort() throws {
        let configuredPort = try pickFreePort()
        let srv = CouchPadServer(config: CouchPadConfig(httpPort: configuredPort))
        srv.setRetryDelayForTesting(0.05)
        server = srv

        srv.start()
        XCTAssertTrue(
            waitUntil(timeout: 3.0) { srv.boundHTTPPort == configuredPort && srv.hasActiveListenerForTesting },
            "Expected initial bind on configuredPort \(configuredPort), got \(srv.boundHTTPPort)"
        )

        XCTAssertTrue(srv.simulateListenerFailureForTesting())
        XCTAssertTrue(
            waitUntil(timeout: 3.0) {
                srv.boundHTTPPort == configuredPort
                    && srv.hasActiveListenerForTesting
                    && srv.liveListenerCountForTesting == 1
            },
            "Expected configured port \(configuredPort) to recover after listener failure; bound=\(srv.boundHTTPPort), hasListener=\(srv.hasActiveListenerForTesting), live=\(srv.liveListenerCountForTesting)"
        )

        // Confirm the recovered listener is actually accepting TCP connections on configuredPort.
        let conn = try connectRawTCPReady(port: configuredPort)
        conn.cancel()
    }

    func testEphemeralListenerFailureRetriesAndRecovers() throws {
        let srv = CouchPadServer(config: CouchPadConfig(httpPort: 0))
        srv.setRetryDelayForTesting(0.05)
        server = srv

        srv.start()
        XCTAssertTrue(
            waitUntil(timeout: 3.0) { srv.boundHTTPPort != 0 && srv.hasActiveListenerForTesting },
            "Expected initial ephemeral bind"
        )

        XCTAssertTrue(srv.simulateListenerFailureForTesting())
        XCTAssertTrue(
            waitUntil(timeout: 3.0) {
                srv.boundHTTPPort != 0
                    && srv.hasActiveListenerForTesting
                    && srv.liveListenerCountForTesting == 1
            },
            "Expected ephemeral listener failure to retry and recover instead of stopping the server"
        )
    }

    func testStopDuringPendingRetryCancelsRetryAndLeavesNoOrphans() throws {
        let configuredPort = try pickFreePort()
        let srv = CouchPadServer(config: CouchPadConfig(httpPort: configuredPort))
        srv.setRetryDelayForTesting(0.5)
        server = srv

        srv.start()
        XCTAssertTrue(waitUntil(timeout: 3.0) { srv.boundHTTPPort == configuredPort && srv.hasActiveListenerForTesting })

        XCTAssertTrue(srv.simulateListenerFailureForTesting())
        XCTAssertFalse(srv.hasActiveListenerForTesting)
        srv.stop()

        XCTAssertTrue(waitUntil(timeout: 3.0) { srv.liveListenerCountForTesting == 0 })
        // Wait briefly past the scheduled retry window to confirm the cancelled retry does not resurrect a listener.
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertFalse(srv.hasActiveListenerForTesting)
        XCTAssertEqual(srv.boundHTTPPort, 0)
        XCTAssertEqual(srv.liveListenerCountForTesting, 0)
    }

    func testSevenConsecutiveListenerFailuresRecoverConfiguredPortWithoutSecondStart() throws {
        let configuredPort = try pickFreePort()
        let srv = CouchPadServer(config: CouchPadConfig(httpPort: configuredPort))
        srv.setRetryDelayForTesting(0.01, slowSeconds: 0.02)
        server = srv

        srv.start()
        XCTAssertTrue(
            waitUntil(timeout: 3.0) { srv.boundHTTPPort == configuredPort && srv.hasActiveListenerForTesting },
            "Expected initial bind on configuredPort \(configuredPort), got \(srv.boundHTTPPort)"
        )

        // Fail 7 consecutive times (1 active listener failure + 6 scripted start failures:
        // 3 configured retries -> ephemeral fallback -> 2 ephemeral retries -> slow retry of configuredPort).
        srv.failNextListenerStartsForTesting(6)
        XCTAssertTrue(srv.simulateListenerFailureForTesting())
        XCTAssertTrue(
            waitUntil(timeout: 3.0) {
                srv.boundHTTPPort == configuredPort
                    && srv.hasActiveListenerForTesting
                    && srv.liveListenerCountForTesting == 1
            },
            "Expected configuredPort \(configuredPort) to recover via slow retry without a second start(); bound=\(srv.boundHTTPPort), hasListener=\(srv.hasActiveListenerForTesting), live=\(srv.liveListenerCountForTesting)"
        )

        // Verify the recovered listener on configuredPort actually accepts TCP connections.
        let conn = try connectRawTCPReady(port: configuredPort)
        conn.cancel()

        // Confirm slow retry also repeats when the first slow retry attempt itself fails (9 consecutive failures).
        srv.failNextListenerStartsForTesting(8)
        XCTAssertTrue(srv.simulateListenerFailureForTesting())
        XCTAssertTrue(
            waitUntil(timeout: 3.0) {
                srv.boundHTTPPort == configuredPort
                    && srv.hasActiveListenerForTesting
                    && srv.liveListenerCountForTesting == 1
            },
            "Expected slow retry to keep repeating and recover configuredPort \(configuredPort)"
        )

        // Also confirm stop() cleanly cancels a pending slow retry without resurrecting a listener.
        srv.setRetryDelayForTesting(0.01, slowSeconds: 0.5)
        srv.failNextListenerStartsForTesting(6)
        XCTAssertTrue(srv.simulateListenerFailureForTesting())
        XCTAssertTrue(waitUntil(timeout: 2.0) { !srv.hasActiveListenerForTesting && srv.liveListenerCountForTesting == 0 })
        srv.stop()
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertFalse(srv.hasActiveListenerForTesting)
        XCTAssertEqual(srv.boundHTTPPort, 0)
        XCTAssertEqual(srv.liveListenerCountForTesting, 0)
    }

    private func startOnEphemeralFallback() throws -> (server: CouchPadServer, configuredPort: UInt16, ephemeralPort: UInt16, releaseConfiguredPort: () -> Void) {
        let occupier = try NWListener(using: .tcp)
        let occReadySem = DispatchSemaphore(value: 0)
        let occCancelSem = DispatchSemaphore(value: 0)
        occupier.stateUpdateHandler = { state in
            switch state {
            case .ready: occReadySem.signal()
            case .cancelled: occCancelSem.signal()
            default: break
            }
        }
        occupier.newConnectionHandler = { conn in conn.cancel() }
        occupier.start(queue: DispatchQueue(label: "test.rebind.occupier.\(UUID().uuidString)"))
        XCTAssertEqual(occReadySem.wait(timeout: .now() + 3.0), .success)
        let configuredPort = try XCTUnwrap(occupier.port?.rawValue)

        let srv = CouchPadServer(config: CouchPadConfig(httpPort: configuredPort))
        srv.setRetryDelayForTesting(0.01, slowSeconds: 0.02)
        server = srv

        srv.start()
        XCTAssertTrue(waitUntil(timeout: 3.0) { srv.boundHTTPPort != 0 && srv.hasActiveListenerForTesting })
        let ephemeralPort = srv.boundHTTPPort
        XCTAssertNotEqual(ephemeralPort, configuredPort, "Expected fallback to an ephemeral port while configuredPort is occupied")

        var released = false
        let releaseConfiguredPort: () -> Void = {
            guard !released else { return }
            released = true
            occupier.cancel()
            XCTAssertEqual(occCancelSem.wait(timeout: .now() + 3.0), .success)
        }
        addTeardownBlock {
            if !released {
                occupier.stateUpdateHandler = nil
                occupier.newConnectionHandler = nil
                occupier.cancel()
            }
        }
        return (srv, configuredPort, ephemeralPort, releaseConfiguredPort)
    }

    private func connectWSSeat(port: UInt16, name: String, token: String?) throws -> NWConnection {
        let conn = try connectRawTCPReady(port: port)
        let key = "dGhlIHNhbXBsZSBub25jZQ=="
        try sendRaw(Data("GET /ws HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: \(key)\r\n\r\n".utf8), on: conn)
        _ = try receiveUntil(on: conn, marker: Data("\r\n\r\n".utf8))
        let hiPayload = token.map { #"{"t":"hi","n":"\#(name)","tok":"\#($0)"}"# } ?? #"{"t":"hi","n":"\#(name)"}"#
        try sendRaw(Self.makeClientWSFrame(fin: true, opcode: 0x1, payload: Data(hiPayload.utf8)), on: conn)
        _ = try receiveUntil(on: conn, marker: Data("\"slot\":1}".utf8))
        return conn
    }

    func testForegroundRebindReturnsToConfiguredPortWhenIdleAndPreservesConnectedSeat() throws {
        let (srv, configuredPort, ephemeralPort, releaseConfiguredPort) = try startOnEphemeralFallback()

        // Connect a tokenless phone seat on the ephemeral port so disconnecting leaves no live reservation.
        let seatConn = try connectWSSeat(port: ephemeralPort, name: "Seat1", token: nil)
        XCTAssertTrue(waitUntil(timeout: 2.0) { srv.occupant(ofSlot: 0) != 0 })
        let activeOccupant = srv.occupant(ofSlot: 0)

        // Free configuredPort, then simulate foreground activation while a seat is still connected.
        releaseConfiguredPort()

        XCTAssertFalse(srv.rebindConfiguredPortIfIdle(), "Must not rebind while a seat is connected")
        XCTAssertEqual(srv.boundHTTPPort, ephemeralPort)
        XCTAssertEqual(srv.occupant(ofSlot: 0), activeOccupant, "Connected seat must not be disrupted")

        // Disconnect the phone seat, then simulate foreground activation with zero seats and zero reservations.
        try sendRaw(Self.makeClientWSFrame(fin: true, opcode: 0x8, payload: Data([0x03, 0xE8])), on: seatConn)
        _ = try readAllUntilClose(on: seatConn, timeout: 3.0)
        XCTAssertTrue(waitUntil(timeout: 2.0) { srv.occupant(ofSlot: 0) == 0 })

        XCTAssertTrue(srv.rebindConfiguredPortIfIdle(), "Idle server on ephemeral port must rebind to configuredPort")
        XCTAssertTrue(
            waitUntil(timeout: 3.0) {
                srv.boundHTTPPort == configuredPort
                    && srv.hasActiveListenerForTesting
                    && srv.liveListenerCountForTesting == 1
            },
            "Expected boundHTTPPort to return to configuredPort \(configuredPort), got \(srv.boundHTTPPort)"
        )

        // Calling rebind again while already on configuredPort is a no-op.
        XCTAssertFalse(srv.rebindConfiguredPortIfIdle())
        let probe = try connectRawTCPReady(port: configuredPort)
        probe.cancel()
    }

    func testForegroundRebindDoesNotEvictStaleConnectedSeat() throws {
        let (srv, _, ephemeralPort, releaseConfiguredPort) = try startOnEphemeralFallback()
        var receivedMessages: [(Int, String)] = []
        srv.onCustomMessage = { slot, raw in
            receivedMessages.append((slot, raw))
        }

        let seatConn = try connectWSSeat(port: ephemeralPort, name: "SuspendedSeat", token: nil)
        XCTAssertTrue(waitUntil(timeout: 2.0) { srv.occupant(ofSlot: 0) != 0 })
        let activeOccupant = srv.occupant(ofSlot: 0)

        // Simulate >5s app suspension: seat's lastSeen is stale while the socket is still connected.
        srv.ageSeatLastSeenForTesting(slot: 0, by: 10.0)
        releaseConfiguredPort()

        XCTAssertFalse(srv.rebindConfiguredPortIfIdle(), "Must not evict a stale connected seat or rebind on foreground resume")
        XCTAssertEqual(srv.boundHTTPPort, ephemeralPort)
        XCTAssertTrue(srv.hasActiveListenerForTesting)
        XCTAssertEqual(srv.occupant(ofSlot: 0), activeOccupant, "Stale connected seat must keep its seat")

        // Confirm the existing phone socket still works after foreground resume.
        try sendRaw(Self.makeClientWSFrame(fin: true, opcode: 0x1, payload: Data(#"{"t":"m","d":{"ok":true}}"#.utf8)), on: seatConn)
        XCTAssertTrue(waitUntil(timeout: 2.0) { receivedMessages.count == 1 })
        XCTAssertEqual(receivedMessages.first?.0, 0)
        XCTAssertEqual(receivedMessages.first?.1, #"{"t":"m","d":{"ok":true}}"#)
    }

    func testForegroundRebindRefusedWhileDisconnectedReservationIsLive() throws {
        let (srv, _, ephemeralPort, releaseConfiguredPort) = try startOnEphemeralFallback()

        let seatConn = try connectWSSeat(port: ephemeralPort, name: "ReservedSeat", token: "tokRESERVE01")
        XCTAssertTrue(waitUntil(timeout: 2.0) { srv.occupant(ofSlot: 0) != 0 })
        let originalOccupant = srv.occupant(ofSlot: 0)

        // Disconnect the tokenized phone so the seat is empty but holds a live 10-minute reservation.
        try sendRaw(Self.makeClientWSFrame(fin: true, opcode: 0x8, payload: Data([0x03, 0xE8])), on: seatConn)
        _ = try readAllUntilClose(on: seatConn, timeout: 3.0)
        XCTAssertTrue(waitUntil(timeout: 2.0) { srv.occupant(ofSlot: 0) == 0 })

        releaseConfiguredPort()

        XCTAssertFalse(srv.rebindConfiguredPortIfIdle(), "Must refuse rebind while a disconnected seat reservation is still live")
        XCTAssertEqual(srv.boundHTTPPort, ephemeralPort)
        XCTAssertTrue(srv.hasActiveListenerForTesting)

        // Confirm the returning phone can still reconnect on the ephemeral port and resume its occupant.
        let resumedConn = try connectWSSeat(port: ephemeralPort, name: "ReservedSeat", token: "tokRESERVE01")
        XCTAssertTrue(waitUntil(timeout: 2.0) { srv.occupant(ofSlot: 0) == originalOccupant })
        resumedConn.cancel()
    }

    // MARK: - renderMobilePadHTML readyStatusText JS escaping

    func testRenderMobilePadHTMLJSONEscapesReadyStatusText() throws {
        let tricky = "READY & \"GO\" 'ok' \\path\n</script>\u{2028}\u{2029}!"
        let html = CouchPadServer.renderMobilePadHTML(config: CouchPadConfig(readyStatusText: tricky))

        // Must never leave raw </script> or HTML entities inside the JS assignment.
        let assignmentPrefix = "stEl.textContent = "
        guard let startRange = html.range(of: assignmentPrefix),
              let endRange = html.range(of: ";", range: startRange.upperBound..<html.endIndex) else {
            XCTFail("Missing stEl.textContent assignment in rendered HTML")
            return
        }
        let jsExpr = String(html[startRange.upperBound..<endRange.lowerBound])
        XCTAssertFalse(jsExpr.contains("</script>"))
        XCTAssertFalse(jsExpr.contains("&amp;"))
        XCTAssertFalse(jsExpr.contains("&quot;"))

        let ctx = try XCTUnwrap(JSContext())
        var jsError: String?
        ctx.exceptionHandler = { _, exc in jsError = exc?.toString() }
        let evaluated = ctx.evaluateScript("(\(jsExpr))")?.toString()
        XCTAssertNil(jsError, "JS string literal failed to parse: \(jsError ?? "")")
        XCTAssertEqual(evaluated, tricky)
    }

    // MARK: - Swift 6 Sendable conformance compile-time check

    func testPublicValueAndServiceTypesAreSendable() {
        func requireSendable<T: Sendable>(_: T.Type) {}
        requireSendable(CouchPadButton.self)
        requireSendable(CouchPadFaceButton.self)
        requireSendable(CouchPadConfig.self)
        requireSendable(CouchPadState.self)
        requireSendable(CouchPadEvent.self)
        requireSendable(CouchPadServer.self)
        requireSendable(CanvasMetrics.self)
        requireSendable(CouchAudioEngine.self)
        requireSendable(CouchAudioEngine.VoiceBus.self)
        requireSendable(CouchAudioEngine.VoiceOptions.self)
        requireSendable(CouchLocalPadLayout.self)
        requireSendable(CouchOverlayRect.self)
    }
}
