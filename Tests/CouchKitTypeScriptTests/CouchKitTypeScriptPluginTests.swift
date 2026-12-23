import JavaScriptCore
import XCTest
@testable import CouchKit
import CouchKitTypeScript

/// Covers the build-time path: `CouchKitTypeScriptPlugin` runs on this test target, so its
/// output for `PluginFixtures/` is already in `Bundle.module`, and `CouchKitTypeScriptTool`
/// sits next to the test bundle.
final class CouchKitTypeScriptPluginTests: XCTestCase {
    private var fixtureURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("PluginFixtures/build-time-game.ts")
    }

    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testPluginBundlesStrippedJavaScriptWithMatchingLines() throws {
        let generatedURL = try XCTUnwrap(Bundle.module.url(forResource: "build-time-game", withExtension: "js"))
        let generated = try String(contentsOf: generatedURL, encoding: .utf8)
        let source = try String(contentsOf: fixtureURL, encoding: .utf8)
        XCTAssertEqual(generated, try CouchTypeScriptStripper.strip(source))
        assertSameLineLayout(source, generated)

        let context = try XCTUnwrap(JSContext())
        context.exceptionHandler = { _, exception in XCTFail(exception?.toString() ?? "unknown JS exception") }
        context.evaluateScript(generated, withSourceURL: generatedURL)
        XCTAssertEqual(context.objectForKeyedSubscript("pluginResult").toString(), "play:42")
        XCTAssertEqual(context.objectForKeyedSubscript("pluginErrorLine").toInt32(), 21)
    }

    /// The path `CouchGameViewController(scriptBundle: .module)` takes for a script in a subdirectory.
    func testRuntimeResolvesPluginOutputInModuleBundle() throws {
        let generated = try XCTUnwrap(Bundle.module.url(forResource: "build-time-game", withExtension: "js"))
        for name in ["build-time-game", "PluginFixtures/build-time-game", "PluginFixtures/build-time-game.ts"] {
            XCTAssertEqual(CouchScriptResource.resolve(name, in: .module), .javaScript(generated), name)
        }
        XCTAssertEqual(CouchScriptResource.resolve("build-time-game", in: .main), .missing)
    }

    func testErasedNonASCIITextKeepsLinesAndByteOffsetsButNotUTF16Columns() throws {
        let source = "let x: /* é🎮 */ string = 'ü'; throwHere();\nlet y: 'é' = 'é';\n"
        let output = try CouchTypeScriptStripper.strip(source)
        assertSameLineLayout(source, output)
        func byteOffset(_ text: String) throws -> Int {
            text.utf8.distance(from: text.startIndex, to: try XCTUnwrap(text.range(of: "throwHere")).lowerBound)
        }
        func utf16Offset(_ text: String) throws -> Int {
            text.utf16.distance(from: text.startIndex, to: try XCTUnwrap(text.range(of: "throwHere")).lowerBound)
        }
        XCTAssertEqual(try byteOffset(source), try byteOffset(output))
        // é is 2 bytes and 1 UTF-16 unit; 🎮 is 4 bytes and 2 units.
        XCTAssertEqual(try utf16Offset(output) - utf16Offset(source), 3)
    }

    func testPluginSkipsDeclarationsAndDoesNotBundleSource() {
        XCTAssertNil(Bundle.module.url(forResource: "build-time-game", withExtension: "ts"))
        XCTAssertNotNil(Bundle.module.url(forResource: "ambient.d", withExtension: "ts"))
        XCTAssertNil(Bundle.module.url(forResource: "ambient.d", withExtension: "js"))
        XCTAssertNil(Bundle.module.url(forResource: "ambient", withExtension: "js"))
    }

    func testPluginWarnsWhenTargetHasZeroTypeScriptScripts() throws {
        let fixture = try temporaryDirectory()
        let sourcesDir = fixture.appendingPathComponent("Sources/ZeroScriptsFixture")
        let copiedDir = sourcesDir.appendingPathComponent("CopiedScripts")
        try FileManager.default.createDirectory(at: copiedDir, withIntermediateDirectories: true)

        let escapedRepoPath = repoRoot.path
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let manifest = """
        // swift-tools-version: 5.9
        import PackageDescription

        let package = Package(
            name: "ZeroScriptsFixturePkg",
            platforms: [.macOS(.v13)],
            dependencies: [
                .package(name: "CouchKit", path: "\(escapedRepoPath)"),
            ],
            targets: [
                .target(
                    name: "ZeroScriptsFixture",
                    resources: [
                        .copy("ambient.d.ts"),
                        .copy("CopiedScripts"),
                    ],
                    plugins: [
                        .plugin(name: "CouchKitTypeScriptPlugin", package: "CouchKit"),
                    ]
                ),
            ]
        )
        """
        try manifest.write(to: fixture.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        try "public let zeroScriptsFixtureLoaded = true\n".write(
            to: sourcesDir.appendingPathComponent("Empty.swift"), atomically: true, encoding: .utf8
        )
        try "declare const ambientOnly: number;\n".write(
            to: sourcesDir.appendingPathComponent("ambient.d.ts"), atomically: true, encoding: .utf8
        )
        try "const hidden: number = 1;\n".write(
            to: copiedDir.appendingPathComponent("hidden.ts"), atomically: true, encoding: .utf8
        )

        let scratchDir = fixture.appendingPathComponent(".build")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
        process.arguments = [
            "build",
            "--package-path", fixture.path,
            "--scratch-path", scratchDir.path,
        ]
        let combined = Pipe()
        process.standardOutput = combined
        process.standardError = combined
        try process.run()
        let outputData = combined.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let output = String(decoding: outputData, as: UTF8.self)

        XCTAssertEqual(process.terminationStatus, 0, "Expected fixture build to succeed with warning:\n\(output)")
        XCTAssertTrue(output.contains("warning:"), "Expected build warning in output:\n\(output)")
        XCTAssertTrue(output.contains("ZeroScriptsFixture"), "Expected target name in warning:\n\(output)")
        XCTAssertTrue(output.contains("CouchKitTypeScriptPlugin found no .ts, .mts, or .cts scripts"), "Expected zero-scripts diagnostic:\n\(output)")
        XCTAssertTrue(output.contains("folder reference or SwiftPM .copy directory"), "Expected folder/.copy guidance:\n\(output)")
    }

    func testToolStripsEveryExampleLineForLine() throws {
        let examples = repoRoot.appendingPathComponent("Examples")
        let scripts = try FileManager.default.contentsOfDirectory(at: examples, includingPropertiesForKeys: nil)
            .map { $0.appendingPathComponent("game.ts") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        XCTAssertGreaterThanOrEqual(scripts.count, 6)
        for script in scripts {
            let output = try temporaryDirectory().appendingPathComponent("nested/game.js")
            let result = try runTool([script.path, output.path])
            XCTAssertEqual(result.status, 0, "\(script.path): \(result.stderr)")
            assertSameLineLayout(
                try String(contentsOf: script, encoding: .utf8),
                try String(contentsOf: output, encoding: .utf8),
                script.path
            )
        }
    }

    func testToolFailsWithClickableDiagnosticAndNoOutput() throws {
        let directory = try temporaryDirectory()
        let script = directory.appendingPathComponent("bad.ts")
        let output = directory.appendingPathComponent("bad.js")
        try "const ok = 1;\nenum Mode { A }\n".write(to: script, atomically: true, encoding: .utf8)
        let result = try runTool([script.path, output.path])
        XCTAssertEqual(result.status, 1)
        XCTAssertTrue(result.stderr.hasPrefix("\(script.path):2:1: error: "), result.stderr)
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
    }

    func testToolReportsSyntaxErrorAtItsLine() throws {
        let directory = try temporaryDirectory()
        let script = directory.appendingPathComponent("broken.ts")
        try "const ok: number = 1;\ndraw(ok;\n".write(to: script, atomically: true, encoding: .utf8)
        let result = try runTool([script.path, directory.appendingPathComponent("broken.js").path])
        XCTAssertEqual(result.status, 1)
        XCTAssertTrue(result.stderr.contains("\(script.path):2: error: SyntaxError: "), result.stderr)
    }

    func testToolReportsUnreadableInputAndUsage() throws {
        let directory = try temporaryDirectory()
        let missing = directory.appendingPathComponent("missing.ts").path
        let unreadable = try runTool([missing, directory.appendingPathComponent("missing.js").path])
        XCTAssertEqual(unreadable.status, 1)
        XCTAssertTrue(unreadable.stderr.hasPrefix("\(missing): error: "), unreadable.stderr)
        XCTAssertEqual(try runTool([]).status, 2)
    }

    func testPublicErrorTypeIsSendable() {
        func requireSendable<T: Sendable>(_: T.Type) {}
        requireSendable(CouchTypeScriptError.self)
    }

    // MARK: Helpers

    /// Same byte count and the same newline offsets: every line number and UTF-8 byte offset still matches.
    private func assertSameLineLayout(_ source: String, _ output: String, _ message: String = "") {
        func newlines(_ text: String) -> [Int] {
            text.utf8.enumerated().filter { $0.element == 0x0A || $0.element == 0x0D }.map(\.offset)
        }
        XCTAssertEqual(source.utf8.count, output.utf8.count, message)
        XCTAssertEqual(newlines(source), newlines(output), message)
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("couchkit-ts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func runTool(_ arguments: [String]) throws -> (status: Int32, stderr: String) {
        let productsDir = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        // SwiftPM's native build system names plugin host tools `*-tool`; SwiftBuild uses the target name.
        let executableURL = ["CouchKitTypeScriptTool-tool", "CouchKitTypeScriptTool"]
            .map { productsDir.appendingPathComponent($0) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        let process = Process()
        process.executableURL = try XCTUnwrap(
            executableURL,
            "Expected plugin-built CouchKitTypeScriptTool executable next to test bundle in \(productsDir.path)"
        )
        process.arguments = arguments
        let stderr = Pipe()
        process.standardError = stderr
        try process.run()
        let data = stderr.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
