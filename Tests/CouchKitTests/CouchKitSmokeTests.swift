import XCTest
@testable import CouchKit

final class CouchKitSmokeTests: XCTestCase {
    func testBundledShimLoads() {
        let shim = CouchKitResources.loadBundledShim()
        XCTAssertNotNil(shim)
        XCTAssertTrue(shim?.contains("CouchKit") == true)
    }
}
