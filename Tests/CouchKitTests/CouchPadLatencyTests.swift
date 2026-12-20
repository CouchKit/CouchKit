import XCTest
@testable import CouchKit

/// Short-tap latch, ping/pong round trips and per-seat latency figures (COUCHK-87).
final class CouchPadLatencyTests: XCTestCase {
    private var server: CouchPadServer!
    private var session: URLSession!
    private var sockets: [URLSessionWebSocketTask] = []

    override func tearDown() {
        sockets.forEach { $0.cancel(with: .normalClosure, reason: nil) }
        sockets = []
        server?.stop()
        server = nil
        session = nil
    }

    // MARK: - Latch (unit)

    func testTapBetweenFramesIsDeliveredForExactlyOneFrame() {
        var t = CouchPadSeatTelemetry()
        XCTAssertEqual(t.buttons(forFrame: 1, now: 0), 0)
        t.recordSample(mask: 0b1, sentAtMs: nil, now: 1.001)
        t.recordSample(mask: 0, sentAtMs: nil, now: 1.004)
        XCTAssertEqual(t.buttons(forFrame: 2, now: 1.016), 0b1, "a press released before the frame is still seen")
        XCTAssertEqual(t.buttons(forFrame: 2, now: 1.017), 0b1, "every poll in that frame agrees")
        XCTAssertEqual(t.buttons(forFrame: 3, now: 1.033), 0, "and only for one frame")
        XCTAssertEqual(t.tapsLatched, 1)
        XCTAssertEqual(t.tapsMerged, 0)
    }

    func testFrameZeroCachesDeliveredButtons() {
        var t = CouchPadSeatTelemetry()
        t.recordSample(mask: 0b1, sentAtMs: nil, now: 1.001)
        t.recordSample(mask: 0, sentAtMs: nil, now: 1.004)
        XCTAssertEqual(t.buttons(forFrame: 0, now: 1.016), 0b1)
        XCTAssertEqual(t.buttons(forFrame: 0, now: 1.017), 0b1, "frame 0 caches the delivered mask too")
        XCTAssertEqual(t.buttons(forFrame: 1, now: 1.033), 0)
    }

    func testHeldButtonIsReleasedWithoutDelay() {
        var t = CouchPadSeatTelemetry()
        t.recordSample(mask: 0b10, sentAtMs: nil, now: 1.0)
        XCTAssertEqual(t.buttons(forFrame: 1, now: 1.001), 0b10)
        t.recordSample(mask: 0b10, sentAtMs: nil, now: 1.010)
        XCTAssertEqual(t.buttons(forFrame: 2, now: 1.017), 0b10)
        t.recordSample(mask: 0, sentAtMs: nil, now: 1.020)
        XCTAssertEqual(t.buttons(forFrame: 3, now: 1.033), 0, "a release after a held frame shows at the next frame")
        XCTAssertEqual(t.tapsLatched, 0)
    }

    func testTwoTapsOfOneButtonInOneFrameCountAsMerged() {
        var t = CouchPadSeatTelemetry()
        for (i, mask) in [0b1, 0, 0b1, 0, 0b100].enumerated() {
            t.recordSample(mask: mask, sentAtMs: nil, now: 1 + Double(i) * 0.002)
        }
        XCTAssertEqual(t.buttons(forFrame: 1, now: 1.016), 0b101)
        XCTAssertEqual(t.tapsMerged, 1)
        XCTAssertEqual(t.tapsLatched, 1, "button 0 was released; button 2 is still held")
        XCTAssertEqual(t.buttons(forFrame: 2, now: 1.033), 0b100)
    }

    func testStatsMeasureSampleAgeJitterRateAndRTT() throws {
        var t = CouchPadSeatTelemetry()
        // 60 Hz phone clock; the fourth sample arrives 48 ms later than the rest.
        let sends = [0.0, 16.0, 32.0, 48.0, 64.0]
        let lateBy = [0.0, 0.0, 0.0, 48.0, 0.0]
        for i in sends.indices {
            let arrival = 100 + (sends[i] + 5 + lateBy[i]) / 1000
            t.recordSample(mask: 0, sentAtMs: 9000 + sends[i], now: arrival)
            _ = t.buttons(forFrame: UInt64(i + 1), now: arrival + 0.004)
        }
        t.recordRTT(ms: 20)
        t.recordRTT(ms: 40)
        t.recordRTT(ms: .nan)
        t.recordRTT(ms: -1)
        let s = t.stats(slot: 2)
        XCTAssertEqual(s.slot, 2)
        XCTAssertEqual(s.samples, 5)
        XCTAssertEqual(try XCTUnwrap(s.sampleAgeP95Ms), 4, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(s.transitJitterMaxMs), 48, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(s.transitJitterP50Ms), 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(s.rttP50Ms), 20)
        XCTAssertEqual(try XCTUnwrap(s.rttP95Ms), 40)
        XCTAssertEqual(s.samplesPerSecond, 4 / 0.064, accuracy: 0.5)
        XCTAssertNil(CouchPadSeatTelemetry().stats(slot: 0).rttP50Ms)
    }

    func testPerfFieldsTakeTheWorstSeatAndSumCounts() {
        var a = CouchPadSeatTelemetry().stats(slot: 0)
        a.samplesPerSecond = 60; a.rttP95Ms = 12; a.tapsLatched = 2; a.sampleAgeP95Ms = 9
        var b = CouchPadSeatTelemetry().stats(slot: 1)
        b.samplesPerSecond = 58; b.rttP95Ms = 31; b.tapsMerged = 1
        let f = CouchPadSeatStats.perfFields([a, b])
        XCTAssertEqual(f["padSeats"], 2)
        XCTAssertEqual(f["padSamplesPerSec"], 118)
        XCTAssertEqual(f["padRttP95Ms"], 31)
        XCTAssertEqual(f["padSampleAgeP95Ms"], 9)
        XCTAssertNil(f["padTransitJitterP95Ms"])
        XCTAssertEqual(f["padTapsLatched"], 2)
        XCTAssertEqual(f["padTapsMerged"], 1)
        XCTAssertEqual(CouchPadSeatStats.perfFields([]), ["padSeats": 0])
        XCTAssertNil(b.jsValue["sampleAgeP95Ms"])
        XCTAssertEqual(b.jsValue["rttP95Ms"], 31)
    }

    func testPongEchoesOnlyValidSequenceAndStamp() {
        XCTAssertEqual(CouchPadServer.pongText(for: ["t": "ping"]), #"{"t":"pong"}"#)
        XCTAssertEqual(CouchPadServer.pongText(for: ["t": "ping", "q": 7, "c": 123.5]), #"{"t":"pong","q":7,"c":123.5}"#)
        XCTAssertEqual(CouchPadServer.pongText(for: ["t": "ping", "q": 1.5, "c": "x"]), #"{"t":"pong"}"#)
        XCTAssertEqual(CouchPadServer.pongText(for: ["t": "ping", "q": Double.infinity]), #"{"t":"pong"}"#)
        XCTAssertEqual(CouchPadServer.pongText(for: ["t": "ping", "q": true, "c": false]), #"{"t":"pong"}"#)
    }

    func testExtremeClientTimestampsCannotPoisonStats() throws {
        var t = CouchPadSeatTelemetry()
        t.recordSample(mask: 0, sentAtMs: -1e308, now: 10.0)
        t.recordSample(mask: 0, sentAtMs: 1e308, now: 10.016)
        t.recordSample(mask: 0, sentAtMs: 1e20, now: 10.032)
        t.recordSample(mask: 0, sentAtMs: -1, now: 10.048)
        t.recordSample(mask: 0, sentAtMs: .nan, now: 10.064)
        t.recordSample(mask: 0, sentAtMs: .infinity, now: 10.080)
        XCTAssertNil(t.stats(slot: 0).transitJitterP50Ms, "out-of-range client stamps are ignored")
        t.recordSample(mask: 0, sentAtMs: 100.0, now: 10.100)
        t.recordSample(mask: 0, sentAtMs: 116.0, now: 10.126)
        let s = t.stats(slot: 0)
        XCTAssertEqual(try XCTUnwrap(s.transitJitterMaxMs), 10.0, accuracy: 0.001)
    }

    func testBooleanFieldsAreIgnoredInPingAndSample() throws {
        try startServer()
        let phone = try join()
        try send(phone.task, ["t": "ping", "q": true, "c": false, "r": true])
        let pong = try receiveJSON(phone.task)
        XCTAssertEqual(pong.count, 1, "booleans in ping are not echoed as numbers")
        try send(phone.task, ["t": "s", "b": 0, "n": "P", "c": false])
        waitUntil { (self.server.seatStats().first?.samples ?? 0) >= 1 }
        let stats = try XCTUnwrap(server.seatStats().first)
        XCTAssertNil(stats.rttP50Ms, "boolean r is not recorded as RTT")
        XCTAssertNil(stats.transitJitterP50Ms, "boolean c is not recorded as transit stamp")
    }

    // MARK: - Over loopback sockets

    func testShortTapOverTheSocketIsSeenByTheNextFrame() throws {
        try startServer()
        let phone = try join()
        try send(phone.task, ["t": "s", "b": 1, "n": "P", "c": 10.0])
        try send(phone.task, ["t": "s", "b": 0, "n": "P", "c": 14.0])
        waitUntil { (self.server.seatStats().first?.samples ?? 0) >= 2 }
        XCTAssertEqual(server.seatStats().first?.samples, 2)
        XCTAssertEqual(server.activePads(frame: 1)[phone.slot]?.buttonsMask, 1, "the tap reaches the frame that polls next")
        XCTAssertEqual(server.activePads(frame: 1)[phone.slot]?.buttonsMask, 1)
        XCTAssertEqual(server.activePads(frame: 2)[phone.slot]?.buttonsMask, 0)
        XCTAssertEqual(server.seatStats().first?.tapsLatched, 1)
    }

    func testActivePadsWithoutFrameReturnsHeldStateWithoutSticking() throws {
        try startServer()
        let phone = try join()
        try send(phone.task, ["t": "s", "b": 1, "n": "P", "c": 10.0])
        try send(phone.task, ["t": "s", "b": 0, "n": "P", "c": 14.0])
        waitUntil { (self.server.seatStats().first?.samples ?? 0) >= 2 }
        XCTAssertEqual(server.activePads()[phone.slot]?.buttonsMask, 0, "no-frame callers see held state, never stuck")
        XCTAssertEqual(server.activePads()[phone.slot]?.buttonsMask, 0)
        XCTAssertEqual(server.activePads(frame: 1)[phone.slot]?.buttonsMask, 1, "latch is preserved for framed callers")
        XCTAssertEqual(server.activePads(frame: 2)[phone.slot]?.buttonsMask, 0)
    }

    func testPingIsEchoedAndItsReportedRoundTripIsKept() throws {
        try startServer()
        let phone = try join()
        try send(phone.task, ["t": "ping", "q": 3, "c": 4521.25, "r": 18.5])
        let pong = try receiveJSON(phone.task)
        XCTAssertEqual(pong["t"] as? String, "pong")
        XCTAssertEqual(pong["q"] as? Int, 3)
        XCTAssertEqual(pong["c"] as? Double, 4521.25)
        try send(phone.task, ["t": "ping"])
        XCTAssertEqual(try receiveJSON(phone.task).count, 1, "a bare ping gets a bare pong")
        XCTAssertEqual(server.seatStats().first?.rttP50Ms, 18.5)
        XCTAssertEqual(server.seatStats().first?.slot, phone.slot)
    }

    func testSeatStatsResetWhenTheSeatChangesHands() throws {
        try startServer()
        let first = try join(token: "phone-a")
        try send(first.task, ["t": "ping", "q": 1, "c": 1.0, "r": 50])
        _ = try receiveJSON(first.task)
        first.task.cancel(with: .normalClosure, reason: nil)
        waitUntil { self.server.seatStats().isEmpty }
        let second = try join(token: "phone-a")
        XCTAssertEqual(second.slot, first.slot, "the same phone takes its seat back")
        let stats = try XCTUnwrap(server.seatStats().first)
        XCTAssertNil(stats.rttP50Ms)
        XCTAssertEqual(stats.samples, 0)
    }

    func testNoDelayDefaultsOnAndBothSettingsServePhones() throws {
        XCTAssertTrue(CouchPadConfig().tcpNoDelay)
        try startServer(noDelay: false)
        let phone = try join()
        try send(phone.task, ["t": "ping", "q": 1, "c": 1.0])
        XCTAssertEqual(try receiveJSON(phone.task)["q"] as? Int, 1)
    }

    // MARK: - Helpers

    private func startServer(noDelay: Bool = true) throws {
        server = CouchPadServer(config: CouchPadConfig(
            queueLabel: "couchkit.tests.pad-latency",
            httpPort: 0,
            maxSeats: 4,
            tcpNoDelay: noDelay
        ))
        server.start()
        waitUntil { self.server.boundHTTPPort != 0 }
        try XCTSkipIf(server.boundHTTPPort == 0, "HTTP listener never became ready")
        session = URLSession(configuration: .ephemeral)
    }

    private func join(token: String = UUID().uuidString) throws -> (task: URLSessionWebSocketTask, slot: Int) {
        let url = try XCTUnwrap(URL(string: "ws://127.0.0.1:\(server.boundHTTPPort)/ws"))
        let task = session.webSocketTask(with: url)
        task.resume()
        sockets.append(task)
        try send(task, ["t": "hi", "n": "P", "tok": token])
        let reply = try receiveJSON(task)
        XCTAssertEqual(reply["t"] as? String, "ok")
        return (task, ((reply["slot"] as? Int) ?? 0) - 1)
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

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.002))
        }
    }
}
