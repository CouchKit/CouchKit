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

    func testSubdirectoryNameResolvesPreservedThenFlattenedScript() {
        for name in ["Scripts/game", "Scripts/game.ts", "Scripts/game.js"] {
            XCTAssertEqual(resolve(name, bundled: ["Scripts/game.js", "game.js"]), .javaScript(url("Scripts/game.js")), name)
            XCTAssertEqual(resolve(name, bundled: ["game.js"]), .javaScript(url("game.js")), name)
        }
        XCTAssertEqual(resolve("Scripts/game", bundled: ["Scripts/game.ts", "game.js"]), .javaScript(url("game.js")))
        XCTAssertEqual(resolve("Scripts/game", bundled: ["Scripts/game.ts"]), .unstrippedTypeScript(url("Scripts/game.ts")))
        XCTAssertEqual(resolve("Scripts/game", bundled: ["game.mts"]), .unstrippedTypeScript(url("game.mts")))
        XCTAssertEqual(resolve("game", bundled: ["Scripts/game.js"]), .missing)
    }

    func testResolvesFromTheGivenBundle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("couchkit-\(UUID().uuidString).bundle")
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let scripts = root.appendingPathComponent("Scripts")
        try FileManager.default.createDirectory(at: scripts, withIntermediateDirectories: true)
        try Data("1".utf8).write(to: root.appendingPathComponent("flat.js"))
        try Data("1".utf8).write(to: scripts.appendingPathComponent("nested.js"))
        let bundle = try XCTUnwrap(Bundle(url: root))

        func resolvedPath(_ name: String, in bundle: Bundle) -> String? {
            guard case let .javaScript(url) = CouchScriptResource.resolve(name, in: bundle) else { return nil }
            return url.pathComponents.suffix(2).joined(separator: "/")
        }
        XCTAssertEqual(resolvedPath("Scripts/nested.ts", in: bundle), "Scripts/nested.js")
        XCTAssertEqual(resolvedPath("Scripts/flat.ts", in: bundle), "\(root.lastPathComponent)/flat.js")
        XCTAssertNil(resolvedPath("flat", in: .main))
    }

    func testReportsMissingScript() {
        XCTAssertEqual(resolve("game", bundled: []), .missing)
        XCTAssertEqual(resolve("game.js", bundled: ["game.ts"]), .missing)
    }
}
