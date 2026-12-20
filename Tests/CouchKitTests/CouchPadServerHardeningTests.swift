import XCTest
import Foundation
import Network
import JavaScriptCore
@testable import CouchKit

final class CouchPadServerHardeningTests: XCTestCase {
    private var server: CouchPadServer!
    private var openConns: [NWConnection] = []

    override func tearDown() {
        for c in openConns { c.cancel() }
        openConns.removeAll()
        server?.stop()
        server = nil
        super.tearDown()
    }

    // MARK: - Helpers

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
        let deadline = Date().addingTimeInterval(3.0)
        while srv.boundHTTPPort == 0 && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        let bound = srv.boundHTTPPort
        XCTAssertNotEqual(bound, 0, "server failed to bind loopback HTTP port")
        return bound
    }

    private func connectRawTCP(port: UInt16, expectSuccess: Bool = true) throws -> (conn: NWConnection, connected: Bool) {
        let nwPort = try XCTUnwrap(NWEndpoint.Port(rawValue: port))
        let conn = NWConnection(host: "127.0.0.1", port: nwPort, using: .tcp)
        openConns.append(conn)
        let ready = expectation(description: "tcp state")
        let queue = DispatchQueue(label: "test.raw.tcp.\(UUID().uuidString)")
        var settled = false
        var didConnect = false
        var waits: [String] = []
        conn.stateUpdateHandler = { state in
            guard !settled else { return }
            switch state {
            case .ready:
                settled = true
                didConnect = true
                ready.fulfill()
            case .failed, .cancelled:
                settled = true
                didConnect = false
                ready.fulfill()
            case .waiting(let error):
                if !expectSuccess {
                    settled = true
                    didConnect = false
                    ready.fulfill()
                } else {
                    // Network.framework parks a connection in .waiting on a transient error (for example a refused
                    // connect on a loaded CI runner) and only retries when the path changes, which loopback never
                    // does. Retry ourselves so one transient error can't hang the test.
                    waits.append("\(error)")
                    queue.asyncAfter(deadline: .now() + 0.1) { if !settled { conn.restart() } }
                }
            default:
                break
            }
        }
        conn.start(queue: queue)
        wait(for: [ready], timeout: expectSuccess ? 10.0 : 3.0)
        let (waited, connected) = queue.sync { () -> ([String], Bool) in
            settled = true
            return (waits, didConnect)
        }
        if !waited.isEmpty { print("connectRawTCP to \(port) waited \(waited.count)×: \(waited.joined(separator: ", "))") }
        return (conn, connected)
    }

    private func connectRawTCPReady(port: UInt16) throws -> NWConnection {
        let res = try connectRawTCP(port: port, expectSuccess: true)
        XCTAssertTrue(res.connected, "Expected TCP connection to port \(port) to succeed")
        return res.conn
    }

    private func sendRaw(_ data: Data, on conn: NWConnection) throws {
        let done = expectation(description: "send raw")
        var sendErr: NWError?
        conn.send(content: data, completion: .contentProcessed { err in
            sendErr = err
            done.fulfill()
        })
        wait(for: [done], timeout: 3.0)
        if let err = sendErr { throw err }
    }

    private func receiveAvailable(on conn: NWConnection, minBytes: Int = 1, timeout: TimeInterval = 3.0) -> (data: Data, closed: Bool) {
        let done = expectation(description: "recv")
        var out = Data()
        var closed = false
        conn.receive(minimumIncompleteLength: minBytes, maximumLength: 65536) { data, _, isComplete, err in
            if let data { out = data }
            if isComplete || err != nil { closed = true }
            done.fulfill()
        }
        wait(for: [done], timeout: timeout)
        return (out, closed)
    }

    private func receiveUntil(on conn: NWConnection, marker: Data, timeout: TimeInterval = 3.0) -> Data {
        var acc = Data()
        let deadline = Date().addingTimeInterval(timeout)
        while acc.range(of: marker) == nil && Date() < deadline {
            let chunk = receiveAvailable(on: conn, minBytes: 1, timeout: max(0.1, deadline.timeIntervalSinceNow))
            acc.append(chunk.data)
            if chunk.closed { break }
        }
        return acc
    }

    private func readAllUntilClose(on conn: NWConnection, timeout: TimeInterval = 3.0) -> (data: Data, closed: Bool) {
        var acc = Data()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let res = receiveAvailable(on: conn, minBytes: 1, timeout: max(0.1, deadline.timeIntervalSinceNow))
            acc.append(res.data)
            if res.closed { return (acc, true) }
        }
        return (acc, false)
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

        let response = receiveUntil(on: conn, marker: Data("</html>".utf8))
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
        let upgradeResp = receiveUntil(on: wsConn, marker: Data("\r\n\r\n".utf8))
        let upgradeText = String(decoding: upgradeResp, as: UTF8.self)
        XCTAssertTrue(upgradeText.hasPrefix("HTTP/1.1 101 Switching Protocols\r\n"), "Got: \(upgradeText)")
        XCTAssertTrue(upgradeText.contains("Sec-WebSocket-Accept: \(CouchPadServer.webSocketAcceptKey(for: key))"))

        // 2. POST upgrade rejected with 400
        let postConn = try connectRawTCPReady(port: port)
        try sendRaw(Data("POST /ws HTTP/1.1\r\nUpgrade: websocket\r\nSec-WebSocket-Key: \(key)\r\n\r\n".utf8), on: postConn)
        let postResp = String(decoding: receiveUntil(on: postConn, marker: Data("\r\n\r\n".utf8)), as: UTF8.self)
        XCTAssertTrue(postResp.hasPrefix("HTTP/1.1 400 Bad Request\r\n"), "Expected 400 for POST upgrade, got: \(postResp)")

        // 3. Empty Sec-WebSocket-Key rejected with 400
        let emptyKeyConn = try connectRawTCPReady(port: port)
        try sendRaw(Data("GET /ws HTTP/1.1\r\nUpgrade: websocket\r\nSec-WebSocket-Key:   \r\n\r\n".utf8), on: emptyKeyConn)
        let emptyResp = String(decoding: receiveUntil(on: emptyKeyConn, marker: Data("\r\n\r\n".utf8)), as: UTF8.self)
        XCTAssertTrue(emptyResp.hasPrefix("HTTP/1.1 400 Bad Request\r\n"), "Expected 400 for empty WS key, got: \(emptyResp)")
    }

    func testPipelinedWSUpgradeAndHiFrameInSingleTCPWrite() throws {
        let port = try startServer()
        let conn = try connectRawTCPReady(port: port)
        let key = "dGhlIHNhbXBsZSBub25jZQ=="
        var combined = Data("GET /ws HTTP/1.1\r\nHost: 127.0.0.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: \(key)\r\n\r\n".utf8)
        combined.append(Self.makeClientWSFrame(fin: true, opcode: 0x1, payload: Data(#"{"t":"hi","n":"Pipelined","tok":"tokPIPE0001"}"#.utf8)))
        try sendRaw(combined, on: conn)

        let reply = receiveUntil(on: conn, marker: Data("\"slot\":1}".utf8))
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

        let res = readAllUntilClose(on: conn, timeout: 3.0)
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
        _ = receiveUntil(on: conn, marker: Data("\r\n\r\n".utf8))

        // Send `hi` across 3 fragments with an interleaved WS ping control frame.
        try sendRaw(Self.makeClientWSFrame(fin: false, opcode: 0x1, payload: Data("{\"t\":\"h".utf8)), on: conn)
        try sendRaw(Self.makeClientWSFrame(fin: true, opcode: 0x9, payload: Data("ping".utf8)), on: conn)
        try sendRaw(Self.makeClientWSFrame(fin: false, opcode: 0x0, payload: Data("i\",\"n\":\"Frag".utf8)), on: conn)
        try sendRaw(Self.makeClientWSFrame(fin: true, opcode: 0x0, payload: Data("Phone\",\"tok\":\"tokFRAG0001\"}".utf8)), on: conn)

        // Expect pong frame (0x8A 0x04 "ping") and ok text frame containing `"slot":1`.
        let reply = receiveUntil(on: conn, marker: Data("\"slot\":1}".utf8))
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
        let closeResult = readAllUntilClose(on: conn, timeout: 3.0)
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
            let resp = receiveUntil(on: conn, marker: Data("\r\n\r\n".utf8))
            XCTAssertTrue(String(decoding: resp, as: UTF8.self).contains("101 Switching Protocols"))
            // Send an incomplete fragmented frame so wsBuffers holds state for this unseated socket.
            try sendRaw(Self.makeClientWSFrame(fin: false, opcode: 0x1, payload: Data("partial-\(idx)".utf8)), on: conn)
            idleSockets.append(conn)
        }

        XCTAssertTrue(waitUntil { self.server.pendingConnectionCountForTesting == 2 && self.server.wsBufferCountForTesting == 2 })

        // 3rd unseated connection must be rejected with zero HTTP bytes because both pending sockets have sent data.
        let overflowConn = try connectRawTCPReady(port: port)
        try? sendRaw(Data("GET /pad HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n".utf8), on: overflowConn)
        let overflowRes = readAllUntilClose(on: overflowConn, timeout: 2.0)
        XCTAssertTrue(overflowRes.closed, "Connection beyond maxPendingConnections must be closed")
        XCTAssertTrue(overflowRes.data.isEmpty, "Rejected overflow connection must receive zero bytes, got: \(String(decoding: overflowRes.data, as: UTF8.self))")

        // Wait for the pending timeout sweep (1.0s) to evict both idle sockets and purge wsBuffers.
        for conn in idleSockets {
            let res = readAllUntilClose(on: conn, timeout: 3.0)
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
        let okResp = receiveUntil(on: fresh, marker: Data("\"slot\":1}".utf8))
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
        let okResp = receiveUntil(on: real, marker: Data("</html>".utf8))
        XCTAssertTrue(String(decoding: okResp, as: UTF8.self).hasPrefix("HTTP/1.1 200 OK\r\n"))

        let silent1Res = readAllUntilClose(on: silent1, timeout: 2.0)
        XCTAssertTrue(silent1Res.closed, "Oldest silent pending socket must be evicted to make room for real client")
    }

    // MARK: - start() / stop() race safety & callback synchronization

    func testStartStopRaceSafetyLeavesNoOrphanedListener() throws {
        // Pre-bind an occupied TCP port so CouchPadServer.start() hits .failed and retries startHTTP(port: nil).
        let occupiedListener = try NWListener(using: .tcp)
        let ready = expectation(description: "occupier ready")
        occupiedListener.stateUpdateHandler = { state in
            if case .ready = state { ready.fulfill() }
        }
        occupiedListener.newConnectionHandler = { conn in conn.cancel() }
        occupiedListener.start(queue: DispatchQueue(label: "test.occupier"))
        defer { occupiedListener.cancel() }
        wait(for: [ready], timeout: 3.0)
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
        }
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
        requireSendable(CouchTypeScriptError.self)
        requireSendable(CouchAudioEngine.self)
        requireSendable(CouchAudioEngine.VoiceBus.self)
        requireSendable(CouchAudioEngine.VoiceOptions.self)
        requireSendable(CouchLocalPadLayout.self)
        requireSendable(CouchOverlayRect.self)
    }
}
