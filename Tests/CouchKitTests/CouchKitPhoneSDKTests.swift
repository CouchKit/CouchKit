import XCTest
@testable import CouchKit

final class CouchKitPhoneSDKTests: XCTestCase {
    private static let publicAPI = [
        "global.CouchPhone",
        "loadProfile",
        "saveProfile",
        "compressAvatar",
        "haptic",
        "unlockAudio",
        "requestWakeLock",
        "connect",
        "'couchkit_profile_v1'",
        "sendProfile",
        "'couchkit:profile'",
        "t: 'hi'",
        "'/ws'",
    ]

    private func bundledSource() throws -> String {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "couchkit-phone", withExtension: "js"))
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testBundleLoadsPhoneSDKWithPublicAPI() throws {
        let source = try bundledSource()
        XCTAssertGreaterThan(source.utf8.count, 1024)
        for symbol in Self.publicAPI {
            XCTAssertTrue(source.contains(symbol), "couchkit-phone.js is missing \(symbol)")
        }
    }

    func testServerExposesBundledPhoneSDK() throws {
        let script = try XCTUnwrap(CouchPadServer.phoneSDKScript())
        XCTAssertEqual(String(data: script, encoding: .utf8), try bundledSource())
        XCTAssertEqual(CouchPadServer.phoneSDKURL?.lastPathComponent, "couchkit-phone.js")
    }

    func testRoutesKeepPadAndAddPhoneSDK() {
        XCTAssertEqual(CouchPadServer.httpRoute(forPath: "/"), .pad)
        XCTAssertEqual(CouchPadServer.httpRoute(forPath: "/pad"), .pad)
        XCTAssertEqual(CouchPadServer.httpRoute(forPath: "/pad?x=1"), .pad)
        XCTAssertEqual(CouchPadServer.httpRoute(forPath: "/?x=1"), .pad)
        XCTAssertEqual(CouchPadServer.httpRoute(forPath: "/couchkit-phone.js"), .phoneSDK)
        XCTAssertEqual(CouchPadServer.httpRoute(forPath: "/couchkit-phone.js?v=3"), .phoneSDK)
        XCTAssertEqual(CouchPadServer.httpRoute(forPath: "/couchkit-phone.jsx"), .notFound)
        XCTAssertEqual(CouchPadServer.httpRoute(forPath: "/padding"), .notFound)
        XCTAssertEqual(CouchPadServer.httpRoute(forPath: "/ws"), .notFound)
    }

    func testPhoneSDKResponseHeaders() throws {
        let response = CouchPadServer.httpGETResponse(path: "/couchkit-phone.js?v=1", padHTML: { Data() })
        let (head, body) = try split(response)
        XCTAssertTrue(head.hasPrefix("HTTP/1.1 200 OK\r\n"))
        XCTAssertTrue(head.contains("Content-Type: application/javascript; charset=utf-8\r\n"))
        XCTAssertTrue(head.contains("Cache-Control: no-store\r\n"))
        XCTAssertTrue(head.contains("Content-Length: \(body.count)\r\n"))
        XCTAssertEqual(body, CouchPadServer.phoneSDKScript())
    }

    func testPadAndCustomHTMLStillServed() throws {
        let server = CouchPadServer()
        let defaultResponse = CouchPadServer.httpGETResponse(path: "/pad", padHTML: { server.currentPadHTML() })
        let (defaultHead, defaultBody) = try split(defaultResponse)
        XCTAssertTrue(defaultHead.contains("Content-Type: text/html; charset=utf-8\r\n"))
        XCTAssertTrue(String(decoding: defaultBody, as: UTF8.self).contains("<!doctype html>"))

        server.setCustomPadHTML("<html>custom</html>")
        let customResponse = CouchPadServer.httpGETResponse(path: "/", padHTML: { server.currentPadHTML() })
        XCTAssertEqual(try split(customResponse).1, Data("<html>custom</html>".utf8))

        let missing = CouchPadServer.httpGETResponse(path: "/nope", padHTML: { server.currentPadHTML() })
        XCTAssertTrue(try split(missing).0.hasPrefix("HTTP/1.1 404 Not Found\r\n"))
    }

    func testLiveServerServesPhoneSDKOverLoopback() throws {
        let port = UInt16.random(in: 41000...48999)
        let server = CouchPadServer(config: CouchPadConfig(queueLabel: "couchkit.tests.phone-sdk", httpPort: port))
        server.start()
        defer { server.stop() }

        let deadline = Date().addingTimeInterval(5)
        while server.boundHTTPPort == 0 && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        let bound = server.boundHTTPPort
        XCTAssertNotEqual(bound, 0, "HTTP listener never became ready")
        guard bound != 0 else { return }

        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(bound)/couchkit-phone.js?cb=1"))
        let done = expectation(description: "GET /couchkit-phone.js")
        var status = 0
        var contentType = ""
        var cacheControl = ""
        var body = Data()
        URLSession(configuration: .ephemeral).dataTask(with: url) { data, response, _ in
            if let http = response as? HTTPURLResponse {
                status = http.statusCode
                contentType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
                cacheControl = http.value(forHTTPHeaderField: "Cache-Control") ?? ""
            }
            body = data ?? Data()
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 10)

        XCTAssertEqual(status, 200)
        XCTAssertEqual(contentType, "application/javascript; charset=utf-8")
        XCTAssertEqual(cacheControl, "no-store")
        XCTAssertEqual(body, CouchPadServer.phoneSDKScript())
    }

    func testTokenReclaimsSeatAndPingPongs() throws {
        let port = UInt16.random(in: 41000...48999)
        let server = CouchPadServer(config: CouchPadConfig(queueLabel: "couchkit.tests.phone-ws", httpPort: port))
        server.start()
        defer { server.stop() }
        let bound = waitForPort(server)
        XCTAssertNotEqual(bound, 0)
        guard bound != 0 else { return }
        let session = URLSession(configuration: .ephemeral)

        let a = try openPhone(session, port: bound, token: "tokAAAAAAAA", name: "Ann")
        XCTAssertEqual(a.slot, 1)
        let b = try openPhone(session, port: bound, token: "tokBBBBBBBB", name: "Bo")
        XCTAssertEqual(b.slot, 2)
        XCTAssertEqual(server.activePads()[1]?.name, "Bo")

        b.task.cancel(with: .normalClosure, reason: nil)
        a.task.cancel(with: .normalClosure, reason: nil)
        waitUntil { server.activePads().isEmpty }

        // Seat 1 is free and comes first, but Bo's token still holds seat 2.
        let b2 = try openPhone(session, port: bound, token: "tokBBBBBBBB", name: "Bo")
        XCTAssertEqual(b2.slot, 2)
        let pads = server.activePads()
        XCTAssertEqual(Array(pads.keys), [1])
        XCTAssertEqual(pads[1]?.name, "Bo")

        try send(b2.task, ["t": "ping"])
        XCTAssertEqual(try receiveJSON(b2.task)["t"] as? String, "pong")
        b2.task.cancel(with: .normalClosure, reason: nil)
    }

    func testMaxSeatsDefaultsToFourAndClamps() {
        XCTAssertEqual(CouchPadConfig().maxSeats, 4)
        XCTAssertEqual(CouchPadConfig.default.maxSeats, 4)
        XCTAssertEqual(CouchPadConfig(maxSeats: 0).maxSeats, 1)
        XCTAssertEqual(CouchPadConfig(maxSeats: -3).maxSeats, 1)
        XCTAssertEqual(CouchPadConfig(maxSeats: 99).maxSeats, 16)
        XCTAssertEqual(CouchPadConfig(maxSeats: 8).maxSeats, 8)
        XCTAssertEqual(CouchPadServer().maxSeats, 4)

        var mutated = CouchPadConfig(maxSeats: 8)
        mutated.maxSeats = 99
        let server = CouchPadServer(config: mutated)
        XCTAssertEqual(server.maxSeats, 16)
        XCTAssertEqual(server.config.maxSeats, 16)
        mutated.maxSeats = 0
        XCTAssertEqual(CouchPadServer(config: mutated).maxSeats, 1)
    }

    func testPadPageReportsConfiguredSeatCount() {
        XCTAssertTrue(CouchPadServer.renderMobilePadHTML(config: CouchPadConfig()).contains("LOBBY FULL (4/4)"))
        XCTAssertTrue(CouchPadServer.renderMobilePadHTML(config: CouchPadConfig(maxSeats: 8)).contains("LOBBY FULL (8/8)"))
    }

    func testEightSeatsAcceptEightPhonesAndRejectNinth() throws {
        try assertSeatCapacity(8, queueLabel: "couchkit.tests.seats-8")
    }

    func testDefaultSeatsRejectFifthPhone() throws {
        try assertSeatCapacity(nil, queueLabel: "couchkit.tests.seats-default")
    }

    private func assertSeatCapacity(_ maxSeats: Int?, queueLabel: String) throws {
        let port = UInt16.random(in: 41000...48999)
        let config = maxSeats.map { CouchPadConfig(queueLabel: queueLabel, httpPort: port, maxSeats: $0) }
            ?? CouchPadConfig(queueLabel: queueLabel, httpPort: port)
        let seats = maxSeats ?? 4
        let server = CouchPadServer(config: config)
        XCTAssertEqual(server.maxSeats, seats)
        server.start()
        defer { server.stop() }
        let bound = waitForPort(server)
        XCTAssertNotEqual(bound, 0)
        guard bound != 0 else { return }
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.httpMaximumConnectionsPerHost = 32
        let session = URLSession(configuration: sessionConfig)

        var phones: [URLSessionWebSocketTask] = []
        defer { phones.forEach { $0.cancel(with: .normalClosure, reason: nil) } }
        for n in 1...seats {
            let phone = try openPhone(session, port: bound, token: "tokSeat\(n)xxxx", name: "P\(n)")
            XCTAssertEqual(phone.slot, n)
            phones.append(phone.task)
        }
        XCTAssertEqual(server.activePads().count, seats)
        XCTAssertEqual(Set(server.activePads().keys), Set(0..<seats))

        let overflow = session.webSocketTask(with: try XCTUnwrap(URL(string: "ws://127.0.0.1:\(bound)/ws")))
        overflow.resume()
        phones.append(overflow)
        try send(overflow, ["t": "hi", "n": "Late", "tok": "tokLateLate"])
        XCTAssertEqual(try receiveJSON(overflow)["t"] as? String, "full")
        XCTAssertEqual(server.activePads().count, seats)
    }

    private func waitForPort(_ server: CouchPadServer) -> UInt16 {
        waitUntil { server.boundHTTPPort != 0 }
        return server.boundHTTPPort
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    private func openPhone(_ session: URLSession, port: UInt16, token: String, name: String) throws -> (task: URLSessionWebSocketTask, slot: Int) {
        let task = session.webSocketTask(with: try XCTUnwrap(URL(string: "ws://127.0.0.1:\(port)/ws")))
        task.resume()
        try send(task, ["t": "hi", "n": name, "tok": token])
        let reply = try receiveJSON(task)
        XCTAssertEqual(reply["t"] as? String, "ok")
        return (task, (reply["slot"] as? Int) ?? 0)
    }

    private func send(_ task: URLSessionWebSocketTask, _ obj: [String: Any]) throws {
        let text = String(decoding: try JSONSerialization.data(withJSONObject: obj), as: UTF8.self)
        let sent = expectation(description: "ws send")
        task.send(.string(text)) { _ in sent.fulfill() }
        wait(for: [sent], timeout: 5)
    }

    private func receiveJSON(_ task: URLSessionWebSocketTask) throws -> [String: Any] {
        let got = expectation(description: "ws receive")
        var text = ""
        task.receive { result in
            if case .success(.string(let s)) = result { text = s }
            got.fulfill()
        }
        wait(for: [got], timeout: 5)
        return (try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
    }

    private func split(_ response: Data) throws -> (String, Data) {
        let separator = Data("\r\n\r\n".utf8)
        let range = try XCTUnwrap(response.range(of: separator))
        let head = String(decoding: response[..<range.lowerBound], as: UTF8.self) + "\r\n"
        return (head, Data(response[range.upperBound...]))
    }
}
