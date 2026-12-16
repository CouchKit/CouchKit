import XCTest
@testable import CouchKit

// Adapted from the WebGL lead's CouchFrameRateTests (#17, ca465b2).
final class CouchFrameRateTests: XCTestCase {
    func testResolvesToNearestEvenDivisorOfTheDisplayRate() {
        XCTAssertEqual(CouchFrameRate.resolve(30, displayMaximum: 60), 30)
        XCTAssertEqual(CouchFrameRate.resolve(60, displayMaximum: 60), 60)
        XCTAssertEqual(CouchFrameRate.resolve(29.97, displayMaximum: 60), 30)
        XCTAssertEqual(CouchFrameRate.resolve(24, displayMaximum: 60), 20)
        XCTAssertEqual(CouchFrameRate.resolve(1, displayMaximum: 60), 15)
        XCTAssertEqual(CouchFrameRate.resolve(0.49, displayMaximum: 60), 15)
        XCTAssertEqual(CouchFrameRate.resolve(120, displayMaximum: 60), 60)
        XCTAssertEqual(CouchFrameRate.resolve(45, displayMaximum: 60), 60, "a tie goes to the higher rate")
        XCTAssertEqual(CouchFrameRate.resolve(17.5, displayMaximum: 60), 20, "a tie goes to the higher rate")
    }

    func testSupportedRatesFollowTheDisplay() {
        XCTAssertEqual(CouchFrameRate.supported(displayMaximum: 60), [15, 20, 30, 60])
        XCTAssertEqual(CouchFrameRate.supported(displayMaximum: 120), [15, 20, 30, 60], "faster panels pace like 60 Hz")
        XCTAssertEqual(CouchFrameRate.supported(displayMaximum: 50), [25, 50])
        XCTAssertEqual(CouchFrameRate.supported(displayMaximum: 30), [10, 15, 30])
        XCTAssertEqual(CouchFrameRate.supported(displayMaximum: 0), [15, 20, 30, 60], "unknown maximum counts as 60")
    }

    func testCapsAtTheDisplayMaximum() {
        XCTAssertEqual(CouchFrameRate.resolve(60, displayMaximum: 30), 30)
        XCTAssertEqual(CouchFrameRate.resolve(60, displayMaximum: 50), 50)
        XCTAssertEqual(CouchFrameRate.resolve(30, displayMaximum: 50), 25)
    }

    func testRefusesNonPositiveAndNonFiniteRequests() {
        for bad in [0, -30, .nan, .infinity, -.infinity] as [Double] {
            XCTAssertNil(CouchFrameRate.resolve(bad, displayMaximum: 60), "\(bad)")
        }
    }
}

final class CouchFrameRateHostSemanticsTests: XCTestCase {
    func testConfiguredRateSnapsLikeARequestAndZeroKeepsNative() {
        XCTAssertEqual(CouchFrameRate.configured(10, displayMaximum: 60).linkValue, 15)
        XCTAssertEqual(CouchFrameRate.configured(10, displayMaximum: 60).reported, 15)
        XCTAssertEqual(CouchFrameRate.configured(30, displayMaximum: 60).linkValue, 30)
        XCTAssertEqual(CouchFrameRate.configured(0, displayMaximum: 60).linkValue, 0, "0 keeps the native display rate")
        XCTAssertEqual(CouchFrameRate.configured(0, displayMaximum: 60).reported, 60)
        XCTAssertEqual(CouchFrameRate.configured(60, displayMaximum: 50).linkValue, 50)
        XCTAssertEqual(CouchFrameRate.configured(-5, displayMaximum: 60).linkValue, 0)
        XCTAssertEqual(CouchFrameRate.configured(0, displayMaximum: 120).linkValue, 60, "faster panels are pinned to the reported 60")
        XCTAssertEqual(CouchFrameRate.configured(0, displayMaximum: 120).reported, 60)
    }

    func testOffMainRequestQueuedBeforeAMainRequestDoesNotWin() {
        let requests = CouchFrameRateRequests()
        var queue: [() -> Void] = []
        var applied: [Int] = []
        let enqueue: (@escaping () -> Void) -> Void = { queue.append($0) }
        let apply: (Int) -> Void = { applied.append($0) }

        requests.submit(30, onMain: false, enqueue: enqueue, apply: apply)  // off-main: queued
        requests.submit(60, onMain: true, enqueue: enqueue, apply: apply)   // main: applied now
        XCTAssertEqual(applied, [60])
        queue.forEach { $0() }                                              // the stale drain runs later
        XCTAssertEqual(applied.last, 60, "the latest request must stay applied after the queue drains")
    }

    func testQueuedRequestsApplyTheLatestValue() {
        let requests = CouchFrameRateRequests()
        var queue: [() -> Void] = []
        var applied: [Int] = []
        for rate in [15, 20, 30] {
            requests.submit(rate, onMain: false, enqueue: { queue.append($0) }, apply: { applied.append($0) })
        }
        queue.forEach { $0() }
        XCTAssertEqual(Set(applied), [30])
    }
}
