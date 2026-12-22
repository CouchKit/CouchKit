import XCTest
@testable import CouchKit

final class CouchScriptResourceTests: XCTestCase {
    private func resolve(_ name: String, bundled files: Set<String>) -> CouchScriptResource {
        CouchScriptResource.resolve(name) { base, ext in
            let file = "\(base).\(ext)"
            return files.contains(file) ? url(file) : nil
        }
    }

    private func url(_ file: String) -> URL { URL(fileURLWithPath: "/App.app/\(file)") }

    func testResolvesJavaScriptWithAndWithoutExtension() {
        XCTAssertEqual(resolve("game", bundled: ["game.js", "game.ts"]), .javaScript(url("game.js")))
        XCTAssertEqual(resolve("game.js", bundled: ["game.js"]), .javaScript(url("game.js")))
        XCTAssertEqual(resolve("game.v2", bundled: ["game.v2.js"]), .javaScript(url("game.v2.js")))
    }

    func testTypeScriptNameResolvesToGeneratedJavaScript() {
        XCTAssertEqual(resolve("game.ts", bundled: ["game.js", "game.ts"]), .javaScript(url("game.js")))
        XCTAssertEqual(resolve("game.mts", bundled: ["game.js"]), .javaScript(url("game.js")))
    }

    func testReportsTypeScriptThatWasNeverStripped() {
        XCTAssertEqual(resolve("game", bundled: ["game.ts"]), .unstrippedTypeScript(url("game.ts")))
        XCTAssertEqual(resolve("game.ts", bundled: ["game.ts"]), .unstrippedTypeScript(url("game.ts")))
        XCTAssertEqual(resolve("game", bundled: ["game.cts"]), .unstrippedTypeScript(url("game.cts")))
    }

    func testReportsMissingScript() {
        XCTAssertEqual(resolve("game", bundled: []), .missing)
        XCTAssertEqual(resolve("game.js", bundled: ["game.ts"]), .missing)
    }
}
