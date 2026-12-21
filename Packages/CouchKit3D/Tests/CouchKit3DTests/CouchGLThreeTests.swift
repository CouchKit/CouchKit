import XCTest
import JavaScriptCore
#if canImport(UIKit) && canImport(CanvasNative)
import UIKit
import CouchKit
@testable import CouchKit3D

/// Three.js r187 on the shim: a `UniformsGroup` ShaderMaterial (uniform buffers) renders, and
/// `readRenderTargetPixelsAsync` (PIXEL_PACK_BUFFER, fenceSync / clientWaitSync, getBufferSubData) resolves with its
/// pixels. The check lives in Examples/ThreeFog3D/src/ubo-check.js; its bundle comes from
/// `npm ci && npm run build:check` there, and the test is skipped until it exists. The render-target check
/// (rt-check.js) comes from the same build.
@MainActor
final class CouchGLThreeTests: XCTestCase {
    private static let buildDir = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // CouchKit3DTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // CouchKit3D
        .deletingLastPathComponent()  // Packages
        .deletingLastPathComponent()  // repository
        .appendingPathComponent("Examples/ThreeFog3D/build")

    /// Loads `bundle` into a fresh WebGL 2 context, calls `entry(gl, done)` and returns what it passed to `done`.
    private func runCheck(_ bundle: String, _ entry: String) throws -> (json: [String: Any], text: String) {
        let url = Self.buildDir.appendingPathComponent(bundle)
        let source = try? String(contentsOf: url, encoding: .utf8)
        try XCTSkipIf(source == nil, "Run `npm ci && npm run build:check` in Examples/ThreeFog3D to build \(url.path)")
        let surface = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false))
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        surface.mount(in: host)
        let ctx = JSContext()!
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, exc in exceptions.append(exc?.toString() ?? "unknown") }
        surface.install(into: ctx)
        try XCTSkipIf(surface.activeVersion != .webgl2, "CanvasNative could not create a WebGL2 context here")

        // Three polls fences with setTimeout; this context has none, so the test runs the timers itself.
        ctx.evaluateScript("""
        var timers = [];
        globalThis.setTimeout = function (f) { timers.push(f); return timers.length; };
        var checkResult = null;
        """)
        ctx.evaluateScript(source)
        ctx.evaluateScript("\(entry)(gl, function (r) { checkResult = JSON.stringify(r); });")
        var result: String?
        for _ in 0..<500 where result == nil {
            ctx.evaluateScript("timers.splice(0).forEach(function (f) { f(); });")
            if let r = ctx.evaluateScript("checkResult"), r.isString { result = r.toString() }
            else { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.005)) }
        }
        XCTAssertEqual(exceptions, [])
        withExtendedLifetime((surface, host)) {}
        let got = try XCTUnwrap(result, "\(entry) never settled")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(got.utf8)) as? [String: Any], got)
        XCTAssertNil(json["error"], got)
        return (json, got)
    }

    func testUniformsGroupRendersAndAsyncReadbackResolves() throws {
        let (json, got) = try runCheck("ubo-check.js", "runThreeUBOCheck")
        // The second render's color (0.2, 0.4, 1, 1) in every corner: the uniform buffer was updated and read back.
        let expected = [51, 102, 255, 255]
        for key in ["first", "last"] {
            let px = (json[key] as? [Int]) ?? []
            XCTAssertEqual(px.count, 4, "\(key) in \(got)")
            for (value, want) in zip(px, expected) { XCTAssertEqual(Double(value), Double(want), accuracy: 1, "\(key) in \(got)") }
        }
        XCTAssertEqual(json["renderError"] as? Int, 0, got)
        XCTAssertEqual(json["readbackError"] as? Int, 0, got)
    }

    /// 3D and array render targets layer by layer, copyTextureToTexture between them, copyFramebufferToTexture and
    /// integer render-target clears (Examples/ThreeFog3D/src/rt-check.js).
    func testLayeredRenderTargetsCopiesAndIntegerClears() throws {
        let (json, got) = try runCheck("rt-check.js", "runThreeRenderTargetCheck")
        XCTAssertEqual(json["errors"] as? [String], [], got)
        let layers = [[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255]]
        for name in ["target3D", "arrayTarget"] {
            let t = json[name] as? [String: Any]
            XCTAssertEqual(t?["layers"] as? [[Int]], layers, "\(name) in \(got)")
            XCTAssertEqual(t?["copied"] as? [[Int]], layers, "\(name) in \(got)")
            XCTAssertEqual(t?["sampledLayer1"] as? [Int], layers[1], "\(name) in \(got)")
            XCTAssertEqual(t?["layer0Copy"] as? [Int], layers[0], "\(name) in \(got)")
        }
        XCTAssertEqual(json["framebufferTexture"] as? [Int], [255, 0, 255, 255], got)
        XCTAssertEqual(json["framebufferTextureAgain"] as? [Int], [0, 255, 255, 255], got)
        XCTAssertEqual(json["intTarget"] as? [Int], [1, 0, 1, 1], got)
        XCTAssertEqual(json["uintTarget"] as? [Int], [1, 0, 1, 1], got)
    }

    /// Examples/ThreeFog3D/src/shader-check.js: a ShaderMaterial whose geometry has no `uv` or `color` renders with the
    /// material's default values for them (vertexAttrib2fv / 3fv) and a `uvec3` uniform (uniform3uiv); a shader that does
    /// not compile is reported with GL's log and the source line it names (getShaderSource).
    func testShaderMaterialDefaultsUnsignedUniformsAndCompileErrors() throws {
        let url = Self.buildDir.appendingPathComponent("shader-check.js")
        let source = try? String(contentsOf: url, encoding: .utf8)
        try XCTSkipIf(source == nil, "Run `npm ci && npm run build:check` in Examples/ThreeFog3D to build \(url.path)")
        let surface = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false))
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        surface.mount(in: host)
        let ctx = JSContext()!
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, exc in exceptions.append(exc?.toString() ?? "unknown") }
        surface.install(into: ctx)
        try XCTSkipIf(surface.activeVersion != .webgl2, "CanvasNative could not create a WebGL2 context here")
        ctx.evaluateScript(source)
        let got = try XCTUnwrap(ctx.evaluateScript("JSON.stringify(runThreeShaderCheck(gl))")?.toString())
        XCTAssertEqual(exceptions, [])
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(got.utf8)) as? [String: Any], got)
        XCTAssertNil(json["error"], got)
        // color (1, 0.4, 0.2) * 0.5 + (uv 0.25, 0.5, 0), alpha ids.z = 77.
        let px = (json["pixel"] as? [Int]) ?? []
        XCTAssertEqual(px.count, 4, got)
        for (value, want) in zip(px, [191, 179, 26, 77]) { XCTAssertEqual(Double(value), Double(want), accuracy: 1, got) }
        XCTAssertEqual(json["renderError"] as? Int, 0, got)
        let logged = (json["logged"] as? [String]) ?? []
        XCTAssertEqual(logged.count, 1, got)
        let report = logged.first ?? ""
        XCTAssertTrue(report.hasPrefix("error: THREE.WebGLProgram: Shader Error"), report)
        let errorLine = report.split(separator: "\n").first { $0.hasPrefix(">") }
        XCTAssertTrue(errorLine?.contains("missingThing") == true, "the marked source line is the one GL names: \(report)")
        withExtendedLifetime((surface, host)) {}
    }

    /// Three.js `CompressedTexture` with ETC2 RGB8 (and ASTC 4x4 when advertised) via `getExtension` and
    /// `compressedTexImage2D` (Examples/ThreeFog3D/src/compressed-check.js).
    func testCompressedTexturesRenderWithThree() throws {
        let (json, got) = try runCheck("compressed-check.js", "runThreeCompressedTextureCheck")
        XCTAssertEqual(json["errors"] as? [String], [], got)
        XCTAssertEqual(json["etcRed"] as? [Int], [255, 2, 2, 255], got)
        XCTAssertEqual(json["etcGreen"] as? [Int], [2, 255, 2, 255], got)
        if (json["astcSupported"] as? Bool) == true {
            XCTAssertEqual(json["astcMagenta"] as? [Int], [255, 0, 255, 255], got)
        }
    }

    /// Examples/ThreeFog3D/src/ext-check.js: Three.js WebGLRenderer capabilities report float color buffers,
    /// anisotropy, compressed texture extensions, and WEBGL_lose_context without GL errors.
    func testExtensionsAndCapabilities() throws {
        let (json, got) = try runCheck("ext-check.js", "runThreeExtensionCheck")
        XCTAssertEqual(json["errors"] as? [Int], [], got)
        XCTAssertEqual(json["fboComplete"] as? Bool, true, got)
        XCTAssertEqual(json["hasEtc"] as? Bool, true, got)
        XCTAssertEqual(json["hasLoseContext"] as? Bool, true, got)
        XCTAssertTrue(
            (json["hasColorBufferFloat"] as? Bool == true) || (json["hasColorBufferHalfFloat"] as? Bool == true),
            got
        )
        if json["hasAnisotropy"] as? Bool == true {
            let maxAniso = try XCTUnwrap(json["maxAnisotropy"] as? Double, got)
            let wantAniso = try XCTUnwrap(json["wantAniso"] as? Double, got)
            let appliedAniso = try XCTUnwrap(json["appliedAniso"] as? Double, got)
            XCTAssertGreaterThanOrEqual(maxAniso, 2.0, got)
            XCTAssertEqual(appliedAniso, wantAniso, accuracy: 0.01, got)
        }
        XCTAssertEqual(json["sawLost"] as? Bool, true, got)
        XCTAssertEqual(json["sawRestored"] as? Bool, true, got)
        XCTAssertEqual(json["restored"] as? Bool, true, got)
    }

    /// Examples/ThreeFog3D/src/gltf-check.js: stock Three.js `GLTFLoader.parse` on a minimal embedded-PNG `.glb`
    /// with the real CouchKit shim and canvas engine (ZERO polyfills), exercising both the default
    /// `ImageBitmapLoader` path (`fetch(blobUrl)` -> `createImageBitmap(blob)`) and the `ImageLoader` /
    /// `TextureLoader` fallback (`createElementNS('...','img')` + `blob:` URL).
    func testGLTFLoaderParsesAndRendersEmbeddedPNG() throws {
        let url = Self.buildDir.appendingPathComponent("gltf-check.js")
        let source = try? String(contentsOf: url, encoding: .utf8)
        try XCTSkipIf(source == nil, "Run `npm ci && npm run build:check` in Examples/ThreeFog3D to build \(url.path)")
        let surface = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false))
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        surface.mount(in: host)
        let ctx = JSContext()!
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, exc in exceptions.append(exc?.toString() ?? "unknown") }
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        engine.install(into: ctx)
        ctx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        surface.install(into: ctx)
        try XCTSkipIf(surface.activeVersion != .webgl2, "CanvasNative could not create a WebGL2 context here")

        ctx.evaluateScript("var checkResult = null;")
        ctx.evaluateScript(source)
        ctx.evaluateScript("runThreeGLTFCheck(gl, function (r) { checkResult = JSON.stringify(r); });")
        var result: String?
        for _ in 0..<500 where result == nil {
            if let r = ctx.evaluateScript("checkResult"), r.isString { result = r.toString() }
            else { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.005)) }
        }
        XCTAssertEqual(exceptions, [])
        withExtendedLifetime((surface, host, engine)) {}
        let got = try XCTUnwrap(result, "runThreeGLTFCheck never settled")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(got.utf8)) as? [String: Any], got)
        XCTAssertNil(json["error"], got)

        let corners: [(String, [Int])] = [
            ("topLeft", [255, 0, 0, 255]),
            ("topRight", [0, 255, 0, 255]),
            ("bottomLeft", [0, 0, 255, 255]),
            ("bottomRight", [255, 255, 0, 255]),
        ]
        for (pathKey, wantKind) in [("bitmapPath", "ImageBitmap"), ("imagePath", "HTMLImageElement")] {
            let section = try XCTUnwrap(json[pathKey] as? [String: Any], "\(pathKey) in \(got)")
            XCTAssertEqual(section["imageKind"] as? String, wantKind, "\(pathKey) in \(got)")
            XCTAssertEqual(section["glError"] as? Int, 0, "\(pathKey) in \(got)")
            for (corner, want) in corners {
                let px = (section[corner] as? [Int]) ?? []
                XCTAssertEqual(px.count, 4, "\(pathKey).\(corner) in \(got)")
                for (value, exp) in zip(px, want) {
                    XCTAssertEqual(Double(value), Double(exp), accuracy: 2, "\(pathKey).\(corner) in \(got)")
                }
            }
        }
    }
}
#endif
