import XCTest
import JavaScriptCore
#if canImport(UIKit) && canImport(CanvasNative)
import UIKit
@testable import CouchKit3D

/// Three.js r187 on the shim: a `UniformsGroup` ShaderMaterial (uniform buffers) renders, and
/// `readRenderTargetPixelsAsync` (PIXEL_PACK_BUFFER, fenceSync / clientWaitSync, getBufferSubData) resolves with its
/// pixels. The check lives in Examples/ThreeFog3D/src/ubo-check.js; its bundle comes from
/// `npm ci && npm run build:check` there, and the test is skipped until it exists.
@MainActor
final class CouchGLThreeTests: XCTestCase {
    private static let bundle = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // CouchKit3DTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // CouchKit3D
        .deletingLastPathComponent()  // Packages
        .deletingLastPathComponent()  // repository
        .appendingPathComponent("Examples/ThreeFog3D/build/ubo-check.js")

    func testUniformsGroupRendersAndAsyncReadbackResolves() throws {
        let source = try? String(contentsOf: Self.bundle, encoding: .utf8)
        try XCTSkipIf(source == nil, "Run `npm ci && npm run build:check` in Examples/ThreeFog3D to build \(Self.bundle.path)")
        let surface = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false))
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        surface.mount(in: host)
        let ctx = JSContext()!
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, exc in exceptions.append(exc?.toString() ?? "unknown") }
        surface.install(into: ctx)
        try XCTSkipIf(surface.activeVersion != .webgl2, "CanvasNative could not create a WebGL2 context here")

        // Three polls the fence with setTimeout; this context has none, so the test runs the timers itself.
        ctx.evaluateScript("""
        var timers = [];
        globalThis.setTimeout = function (f) { timers.push(f); return timers.length; };
        var checkResult = null;
        """)
        ctx.evaluateScript(source)
        ctx.evaluateScript("runThreeUBOCheck(gl, function (r) { checkResult = JSON.stringify(r); });")
        var result: String?
        for _ in 0..<500 where result == nil {
            ctx.evaluateScript("timers.splice(0).forEach(function (f) { f(); });")
            if let r = ctx.evaluateScript("checkResult"), r.isString { result = r.toString() }
            else { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.005)) }
        }
        XCTAssertEqual(exceptions, [])
        let got = try XCTUnwrap(result, "readRenderTargetPixelsAsync never settled")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(got.utf8)) as? [String: Any], got)
        XCTAssertNil(json["error"], got)
        // The second render's color (0.2, 0.4, 1, 1) in every corner: the uniform buffer was updated and read back.
        let expected = [51, 102, 255, 255]
        for key in ["first", "last"] {
            let px = (json[key] as? [Int]) ?? []
            XCTAssertEqual(px.count, 4, "\(key) in \(got)")
            for (value, want) in zip(px, expected) { XCTAssertEqual(Double(value), Double(want), accuracy: 1, "\(key) in \(got)") }
        }
        XCTAssertEqual(json["renderError"] as? Int, 0, got)
        XCTAssertEqual(json["readbackError"] as? Int, 0, got)
        withExtendedLifetime((surface, host)) {}
    }
}
#endif
