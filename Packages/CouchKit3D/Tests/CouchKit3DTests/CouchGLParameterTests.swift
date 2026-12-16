import XCTest
import JavaScriptCore
#if canImport(UIKit) && canImport(CanvasNative)
import UIKit
@testable import CouchKit3D

/// `getParameter` answers from the getter that matches the context version, so WebGL2 pnames such as
/// MAX_SAMPLES (which Three.js reads to size MSAA render targets) are numbers, not null.
@MainActor
final class CouchGLParameterTests: XCTestCase {
    private var surface: Couch3DSurface!
    private var host: UIView!
    private var ctx: JSContext!
    private var exceptions: [String] = []

    private func makeGL(_ version: Couch3DSurfaceConfig.Version) throws {
        surface = Couch3DSurface(config: Couch3DSurfaceConfig(version: version, antialias: false))
        host = UIView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        surface.mount(in: host)
        ctx = JSContext()!
        exceptions = []
        ctx.exceptionHandler = { [weak self] _, exc in self?.exceptions.append(exc?.toString() ?? "unknown") }
        surface.install(into: ctx)
        try XCTSkipIf(surface.activeVersion != version, "CanvasNative could not create a \(version.contextType) context here")
    }

    override func tearDown() {
        surface = nil
        host = nil
        ctx = nil
    }

    private func json(_ body: String, file: StaticString = #filePath, line: UInt = #line) -> [String: Any] {
        let before = exceptions.count
        let text = ctx.evaluateScript("JSON.stringify((function(){ \(body) })())")?.toString() ?? ""
        if exceptions.count > before { XCTFail("JS exception: \(exceptions[before...].joined(separator: "; "))", file: file, line: line) }
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            XCTFail("not a JSON object: \(text)", file: file, line: line)
            return [:]
        }
        return object
    }

    func testWebGL2PnamesAreNumbersOnAWebGL2Context() throws {
        try makeGL(.webgl2)
        let r = json("""
        while (gl.getError()) {}
        const num = n => gl.getParameter(gl[n]);
        return {
          version: gl.getParameter(gl.VERSION), glsl: gl.getParameter(gl.SHADING_LANGUAGE_VERSION),
          maxSamples: num('MAX_SAMPLES'), maxUBOBindings: num('MAX_UNIFORM_BUFFER_BINDINGS'),
          max3D: num('MAX_3D_TEXTURE_SIZE'), maxLayers: num('MAX_ARRAY_TEXTURE_LAYERS'),
          maxDrawBuffers: num('MAX_DRAW_BUFFERS'), maxColorAttachments: num('MAX_COLOR_ATTACHMENTS'),
          maxUBOSize: num('MAX_UNIFORM_BLOCK_SIZE'), uboAlignment: num('UNIFORM_BUFFER_OFFSET_ALIGNMENT'),
          maxTexture: num('MAX_TEXTURE_SIZE'), viewport: Array.from(gl.getParameter(gl.VIEWPORT)),
          err: gl.getError(),
        };
        """)
        XCTAssertEqual(r["version"] as? String, "WebGL 2.0 (OpenGL ES 3.0 NativeScript)", "\(r)")
        XCTAssertTrue((r["glsl"] as? String ?? "").hasPrefix("OpenGL ES GLSL ES 3.00"), "\(r)")
        // ES 3.0 minimums (Table 6.33ff).
        let minimums: [String: Int] = ["maxSamples": 4, "maxUBOBindings": 24, "max3D": 256, "maxLayers": 256,
                                       "maxDrawBuffers": 4, "maxColorAttachments": 4, "maxUBOSize": 16384,
                                       "maxTexture": 2048]
        for (key, minimum) in minimums {
            let value = r[key] as? Int
            XCTAssertNotNil(value, "\(key) must be a number: \(r)")
            XCTAssertGreaterThanOrEqual(value ?? 0, minimum, "\(key): \(r)")
        }
        XCTAssertGreaterThan(r["uboAlignment"] as? Int ?? 0, 0, "\(r)")
        XCTAssertEqual(r["viewport"] as? [Int], [0, 0, 64, 64], "WebGL1 pnames still answer on WebGL2: \(r)")
        XCTAssertEqual(r["err"] as? Int, 0, "\(r)")
    }

    func testWebGL1ContextKeepsTheWebGL1Getter() throws {
        try makeGL(.webgl1)
        let r = json("""
        while (gl.getError()) {}
        return { version: gl.getParameter(gl.VERSION), maxSamples: gl.getParameter(0x8D57),
                 maxTexture: gl.getParameter(gl.MAX_TEXTURE_SIZE) };
        """)
        XCTAssertEqual(r["version"] as? String, "WebGL 1.0 (OpenGL ES 2.0 NativeScript)", "\(r)")
        XCTAssertTrue(r["maxSamples"] is NSNull, "MAX_SAMPLES is not a WebGL1 pname: \(r)")
        XCTAssertGreaterThanOrEqual(r["maxTexture"] as? Int ?? 0, 2048, "\(r)")
    }

    func testGetParameterConvertsItsArgumentLikeWebIDL() throws {
        for version in [Couch3DSurfaceConfig.Version.webgl1, .webgl2] {
            try makeGL(version)
            let r = json("""
            let name = '', thrown = '';
            try { gl.getParameter(); } catch (e) { name = e.constructor.name; }
            try { gl.getParameter({ valueOf() { throw new RangeError('pname'); } }); } catch (e) { thrown = e.constructor.name; }
            // GLenum is WebIDL `unsigned long`: wrapped modulo 2^32. 2^63 + 0x8800 is an exact double.
            const wrapped = gl.getParameter(2 ** 63 + gl.STENCIL_BACK_FUNC);
            return { name, thrown, undef: gl.getParameter(undefined), wrapped, func: gl.getParameter(gl.STENCIL_BACK_FUNC),
                     err: gl.getError() };
            """)
            XCTAssertEqual(r["name"] as? String, "TypeError", "\(version): \(r)")
            XCTAssertEqual(r["thrown"] as? String, "RangeError", "valueOf's exception propagates: \(version): \(r)")
            XCTAssertTrue(r["undef"] is NSNull, "\(version): \(r)")
            XCTAssertEqual(r["wrapped"] as? Int, 0x0207, "STENCIL_BACK_FUNC is ALWAYS: \(version): \(r)")
            XCTAssertEqual(r["func"] as? Int, 0x0207, "\(version): \(r)")
            XCTAssertEqual(r["err"] as? Int, 0, "\(version): \(r)")
        }
    }
}
#endif
