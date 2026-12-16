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
