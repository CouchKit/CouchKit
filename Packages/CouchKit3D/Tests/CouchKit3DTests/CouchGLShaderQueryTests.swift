import XCTest
import JavaScriptCore
import CouchGLShim
#if canImport(UIKit) && canImport(CanvasNative)
import UIKit
@testable import CouchKit3D
#endif

/// Shader queries (`getShaderPrecisionFormat`, `getActiveAttrib`, `getActiveUniform`) and WebGL2 3D texture
/// uploads (`texStorage3D`, `texSubImage3D`) that a Three.js r187 renderer needs (issue #7). The surface and
/// argument validators run everywhere; the CanvasNative-backed calls run on a tvOS / iOS Simulator or device.
struct GLError: Error, Equatable { let code: UInt32 }
extension Result where Failure == GLError {
    static func failure(_ code: UInt32) -> Self { .failure(GLError(code: code)) }
}

final class CouchGLShaderQueryTests: XCTestCase {
    private let shaderQueries = ["getShaderPrecisionFormat", "getActiveAttrib", "getActiveUniform"]
    private let texture3D = ["texStorage3D", "texSubImage3D"]

    func testShaderQueriesAreOnBothVersionsAnd3DUploadsOnlyOnWebGL2() {
        let gl1 = Set(methodNames(version: 1)), gl2 = Set(methodNames(version: 2))
        XCTAssertEqual(Set(shaderQueries).subtracting(gl1), [])
        XCTAssertEqual(Set(shaderQueries).subtracting(gl2), [])
        XCTAssertEqual(Set(texture3D).subtracting(gl2), [])
        XCTAssertEqual(Set(texture3D).intersection(gl1), [], "texStorage3D / texSubImage3D are WebGL2-only")
    }

    func testUniformBufferSyncAndReadbackMethodsAreWebGL2Only() {
        let readback = ["bindBufferBase", "bindBufferRange", "getUniformBlockIndex", "uniformBlockBinding",
                        "getActiveUniformBlockParameter", "getActiveUniformBlockName", "getUniformIndices", "getActiveUniforms",
                        "fenceSync", "clientWaitSync", "waitSync", "deleteSync", "isSync", "getSyncParameter", "getBufferSubData"]
        let gl1 = Set(methodNames(version: 1)), gl2 = Set(methodNames(version: 2))
        XCTAssertEqual(Set(readback).subtracting(gl2), [])
        XCTAssertEqual(Set(readback).intersection(gl1), [])
    }

    func testPackByteLengthFollowsThePackSettings() {
        let rgba: UInt32 = 0x1908, rgb: UInt32 = 0x1907, ubyte: UInt32 = 0x1401, float: UInt32 = 0x1406
        XCTAssertEqual(packLength(rgba, ubyte, 2, 2), .success(16))
        XCTAssertEqual(packLength(rgba, float, 2, 1), .success(32))
        // Every row but the last is padded to PACK_ALIGNMENT.
        XCTAssertEqual(packLength(rgb, ubyte, 1, 2), .success(4 + 3))
        XCTAssertEqual(packLength(rgba, ubyte, 1, 2, alignment: 8), .success(8 + 4))
        XCTAssertEqual(packLength(rgba, ubyte, 1, 2, alignment: 3), .success(4 + 4), "an invalid alignment counts as 4")
        // PACK_ROW_LENGTH sets the row stride; the skips move the first pixel.
        XCTAssertEqual(packLength(rgba, ubyte, 1, 2, rowLength: 4), .success(16 + 4))
        XCTAssertEqual(packLength(rgba, ubyte, 1, 1, rowLength: 4, skipPixels: 1, skipRows: 1), .success(16 + 4 + 4))
        XCTAssertEqual(packLength(rgba, ubyte, 2, 1, skipPixels: 3), .failure(GLError(code: invalidOperation)),
                       "with no row length the store is `width` pixels wide (WebGL 2 §5.14)")
        XCTAssertEqual(packLength(rgba, ubyte, 2, 2, rowLength: 3, skipPixels: 1), .success(12 + 4 + 8))
        XCTAssertEqual(packLength(rgba, ubyte, 2, 1, rowLength: 2, skipPixels: 1), .failure(GLError(code: invalidOperation)))
        XCTAssertEqual(packLength(rgba, ubyte, 0, 5, rowLength: 4, skipPixels: 9, skipRows: 9), .failure(GLError(code: invalidOperation)))
        XCTAssertEqual(packLength(rgba, ubyte, 0, 5), .success(0), "an empty rectangle writes nothing")
        XCTAssertEqual(packLength(rgba, ubyte, -1, 1), .failure(GLError(code: invalidValue)))
        XCTAssertEqual(packLength(0x1902, float, 1, 1), .failure(GLError(code: invalidEnum)), "DEPTH_COMPONENT is not readable")
        XCTAssertEqual(packLength(rgba, 0x84FA, 1, 1), .failure(GLError(code: invalidEnum)), "UNSIGNED_INT_24_8 is not readable")
        XCTAssertEqual(packLength(0x1234, ubyte, 1, 1), .failure(GLError(code: invalidEnum)))
        XCTAssertEqual(packLength(rgba, float, .max, .max), .failure(GLError(code: invalidOperation)), "overflow")
        XCTAssertEqual(packLength(rgba, float, 1, .max, rowLength: .max, skipRows: .max), .failure(GLError(code: invalidOperation)))
    }

    private func packLength(_ format: UInt32, _ type: UInt32, _ w: Int32, _ h: Int32, alignment: Int32 = 4, rowLength: Int32 = 0,
                            skipPixels: Int32 = 0, skipRows: Int32 = 0) -> Result<Int, GLError> {
        var out = 0
        let err = couch_gl_pack_byte_length(format, type, w, h, alignment, rowLength, skipPixels, skipRows, &out)
        return err == 0 ? .success(out) : .failure(GLError(code: err))
    }

    func testPrecisionQueryAcceptsOnlyShaderAndPrecisionEnums() {
        let vertex: UInt32 = 0x8B31, fragment: UInt32 = 0x8B30
        for precision: UInt32 in 0x8DF0...0x8DF5 {
            XCTAssertTrue(couch_gl_is_valid_precision_query(vertex, precision))
            XCTAssertTrue(couch_gl_is_valid_precision_query(fragment, precision))
        }
        XCTAssertFalse(couch_gl_is_valid_precision_query(vertex, 0x8DEF))
        XCTAssertFalse(couch_gl_is_valid_precision_query(fragment, 0x8DF6))
        XCTAssertFalse(couch_gl_is_valid_precision_query(0x8B32, 0x8DF2), "not a shader type")
        XCTAssertFalse(couch_gl_is_valid_precision_query(0, 0))
    }

    private let invalidEnum: UInt32 = 0x0500, invalidValue: UInt32 = 0x0501, invalidOperation: UInt32 = 0x0502

    func testUnpackByteLengthPadsEveryRowButTheLast() {
        let rgba: UInt32 = 0x1908, red: UInt32 = 0x1903, rgb: UInt32 = 0x1907
        let ubyte: UInt32 = 0x1401, float: UInt32 = 0x1406, half: UInt32 = 0x140B, packed565: UInt32 = 0x8363
        XCTAssertEqual(unpackLength(rgba, ubyte, 4, 4, 4, 4), .success(256))
        XCTAssertEqual(unpackLength(red, float, 8, 8, 8, 4), .success(2048))
        XCTAssertEqual(unpackLength(red, half, 3, 2, 2, 1), .success(2 * 3 * 4))
        // RED / UNSIGNED_BYTE, 3 wide at alignment 4: 3 padded rows of 4 plus a final row of 3.
        XCTAssertEqual(unpackLength(red, ubyte, 3, 2, 2, 4), .success(4 * 3 + 3))
        XCTAssertEqual(unpackLength(red, ubyte, 3, 2, 2, 2), .success(4 * 3 + 3))
        XCTAssertEqual(unpackLength(red, ubyte, 3, 2, 2, 1), .success(3 * 4))
        XCTAssertEqual(unpackLength(red, ubyte, 3, 2, 2, 8), .success(8 * 3 + 3))
        XCTAssertEqual(unpackLength(rgb, ubyte, 1, 1, 2, 8), .success(8 + 3))
        XCTAssertEqual(unpackLength(rgb, packed565, 2, 1, 1, 4), .success(4))
        XCTAssertEqual(unpackLength(rgba, ubyte, 0, 4, 4, 4), .success(0), "an empty box reads nothing")
        XCTAssertEqual(unpackLength(rgba, ubyte, 2, 2, 2, 3), .success(32), "an invalid alignment counts as 4")
    }

    func testUnpackByteLengthCoversEveryFormatAndTypeClass() {
        let formats: [(UInt32, Int)] = [
            (0x1903, 1), (0x1906, 1), (0x1909, 1), (0x8D94, 1), (0x1902, 1),  // RED ALPHA LUMINANCE RED_INTEGER DEPTH_COMPONENT
            (0x8227, 2), (0x190A, 2), (0x8228, 2), (0x84F9, 2),               // RG LUMINANCE_ALPHA RG_INTEGER DEPTH_STENCIL
            (0x1907, 3), (0x8D98, 3), (0x1908, 4), (0x8D99, 4),               // RGB RGB_INTEGER RGBA RGBA_INTEGER
        ]
        let perComponent: [(UInt32, Int)] = [(0x1400, 1), (0x1401, 1), (0x1402, 2), (0x1403, 2), (0x140B, 2), (0x1404, 4), (0x1405, 4), (0x1406, 4)]
        let packed: [(UInt32, Int)] = [(0x8363, 2), (0x8033, 2), (0x8034, 2), (0x8368, 4), (0x8C3B, 4), (0x8C3E, 4), (0x84FA, 4)]
        for (format, components) in formats {
            for (type, size) in perComponent {
                XCTAssertEqual(unpackLength(format, type, 5, 1, 1, 1), .success(5 * components * size), "\(format) \(type)")
            }
            for (type, size) in packed {
                XCTAssertEqual(unpackLength(format, type, 5, 1, 1, 1), .success(5 * size), "\(format) \(type)")
            }
        }
    }

    func testUnpackByteLengthReportsTheWebGLError() {
        let rgba: UInt32 = 0x1908, ubyte: UInt32 = 0x1401, float: UInt32 = 0x1406
        XCTAssertEqual(unpackLength(rgba, 0x1234, 1, 1, 1, 4), .failure(invalidEnum), "unknown type")
        XCTAssertEqual(unpackLength(0x80E1, ubyte, 1, 1, 1, 4), .failure(invalidEnum), "BGRA_EXT is not a WebGL 2 format")
        XCTAssertEqual(unpackLength(0x84F9, 0x8DAD, 1, 1, 1, 4), .failure(invalidEnum), "FLOAT_32_UNSIGNED_INT_24_8_REV")
        XCTAssertEqual(unpackLength(rgba, ubyte, -1, 1, 1, 4), .failure(invalidValue))
        XCTAssertEqual(unpackLength(rgba, ubyte, 1, 1, -1, 4), .failure(invalidValue))
        XCTAssertEqual(unpackLength(rgba, float, .max, .max, .max, 8), .failure(invalidOperation), "the size overflows")
        XCTAssertEqual(unpackLength(rgba, float, .max, .max, 2, 4), .failure(invalidOperation))
    }

    func testViewTypeTableMatchesWebGL2() {
        let table: [(JSTypedArrayType, [UInt32])] = [
            (kJSTypedArrayTypeInt8Array, [0x1400]),
            (kJSTypedArrayTypeUint8Array, [0x1401]),
            (kJSTypedArrayTypeUint8ClampedArray, [0x1401]),
            (kJSTypedArrayTypeInt16Array, [0x1402]),
            (kJSTypedArrayTypeUint16Array, [0x1403, 0x8363, 0x8033, 0x8034, 0x140B]),
            (kJSTypedArrayTypeInt32Array, [0x1404]),
            (kJSTypedArrayTypeUint32Array, [0x1405, 0x8368, 0x8C3B, 0x8C3E, 0x84FA]),
            (kJSTypedArrayTypeFloat32Array, [0x1406]),
            (kJSTypedArrayTypeFloat64Array, []),
            (kJSTypedArrayTypeArrayBuffer, []),
            (kJSTypedArrayTypeNone, []),
        ]
        let types: [UInt32] = [0x1400, 0x1401, 0x1402, 0x1403, 0x1404, 0x1405, 0x1406, 0x140B, 0x8363, 0x8033, 0x8034,
                               0x8368, 0x8C3B, 0x8C3E, 0x84FA, 0x8DAD]
        for (view, accepted) in table {
            for type in types {
                XCTAssertEqual(couch_gl_view_matches_type(view, type), accepted.contains(type), "\(view) \(type)")
            }
        }
    }

    func testHandleStatusSeparatesDeletedFromForeign() {
        let id = couch_gl_handle_new(Int32(COUCH_GL_HANDLE_PROGRAM.rawValue), 9001, 42)
        defer { couch_gl_handle_release(id) }
        var name: Int64 = 0
        XCTAssertEqual(couch_gl_handle_status(id, Int32(COUCH_GL_HANDLE_PROGRAM.rawValue), 9001, &name), COUCH_GL_HANDLE_LIVE)
        XCTAssertEqual(name, 42)
        XCTAssertEqual(couch_gl_handle_status(id, Int32(COUCH_GL_HANDLE_PROGRAM.rawValue), 9002, &name), COUCH_GL_HANDLE_FOREIGN)
        XCTAssertEqual(couch_gl_handle_status(id, Int32(COUCH_GL_HANDLE_SHADER.rawValue), 9001, &name), COUCH_GL_HANDLE_INVALID)
        XCTAssertEqual(couch_gl_handle_status(0, Int32(COUCH_GL_HANDLE_PROGRAM.rawValue), 9001, &name), COUCH_GL_HANDLE_INVALID)
        couch_gl_handle_invalidate(id)
        XCTAssertEqual(couch_gl_handle_status(id, Int32(COUCH_GL_HANDLE_PROGRAM.rawValue), 9001, &name), COUCH_GL_HANDLE_DELETED)
        XCTAssertEqual(couch_gl_handle_status(id, Int32(COUCH_GL_HANDLE_PROGRAM.rawValue), 9002, &name), COUCH_GL_HANDLE_FOREIGN)
    }

    func testDataViewWithAShadowedRangeIsNotBorrowed() {
        let ctx = JSContext()!
        for range in ["{ byteOffset: 1e300 }", "{ byteLength: 1e300 }", "{ byteOffset: 6, byteLength: 4 }", "{ byteOffset: 4, byteLength: 1.8446744073709552e19 }"] {
            let dv = ctx.evaluateScript("""
            (function () { const dv = new DataView(new ArrayBuffer(8)); const r = \(range);
              for (const k in r) Object.defineProperty(dv, k, { value: r[k] }); return dv; })()
            """)!
            var out = CouchGLBytes()
            XCTAssertFalse(couch_gl_borrow_bytes(ctx.jsGlobalContextRef, dv.jsValueRef, &out, nil), range)
        }
        let ok = ctx.evaluateScript("new DataView(new ArrayBuffer(8), 2, 6)")!
        var out = CouchGLBytes()
        XCTAssertTrue(couch_gl_borrow_bytes(ctx.jsGlobalContextRef, ok.jsValueRef, &out, nil))
        XCTAssertEqual(out.byteLength, 6)
    }

    private func unpackLength(_ format: UInt32, _ type: UInt32, _ w: Int32, _ h: Int32, _ d: Int32, _ alignment: Int32) -> Result<Int, GLError> {
        var out = 0
        let err = couch_gl_unpack_byte_length(format, type, w, h, d, alignment, &out)
        return err == 0 ? .success(out) : .failure(GLError(code: err))
    }

    private func methodNames(version: Int32) -> [String] {
        var names: [String] = []
        var cursor = couch_gl_method_names(version)!
        while let name = cursor.pointee {
            names.append(String(cString: name))
            cursor += 1
        }
        return names
    }
}

#if canImport(UIKit) && canImport(CanvasNative)
/// Runs the bindings against CanvasNative's real GL context through `Couch3DSurface` (including the JS command
/// batch wrapper a game sees).
@MainActor
final class CouchGLShaderQueryNativeTests: XCTestCase {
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
        XCTAssertTrue(js("typeof gl === 'object' && gl !== null").toBool())
    }

    override func tearDown() {
        surface = nil
        host = nil
        ctx = nil
    }

    @discardableResult
    private func js(_ script: String, file: StaticString = #filePath, line: UInt = #line) -> JSValue {
        let before = exceptions.count
        let v = ctx.evaluateScript(script)!
        if exceptions.count > before {
            XCTFail("JS exception: \(exceptions[before...].joined(separator: "; "))", file: file, line: line)
            exceptions.removeSubrange(before...)
        }
        return v
    }

    private func json(_ script: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        js("JSON.stringify((function(){ \(script) })())", file: file, line: line).toString()
    }

    private let programSetup = """
    function compile(type, src) {
      const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
      return s;
    }
    function link(vs, fs) {
      const p = gl.createProgram();
      gl.attachShader(p, compile(gl.VERTEX_SHADER, vs)); gl.attachShader(p, compile(gl.FRAGMENT_SHADER, fs));
      gl.linkProgram(p);
      if (!gl.getProgramParameter(p, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(p));
      return p;
    }
    function drainErrors() { while (gl.getError() !== gl.NO_ERROR) {} }
    """

    // MARK: - Shader queries (both versions)

    private func checkShaderQueries() {
        js(programSetup)
        // WebGLCapabilities.getMaxPrecision, as Three.js r187 runs it during renderer init.
        let precision = json("""
        drainErrors();
        const f = gl.getShaderPrecisionFormat(gl.FRAGMENT_SHADER, gl.HIGH_FLOAT);
        const v = gl.getShaderPrecisionFormat(gl.VERTEX_SHADER, gl.MEDIUM_INT);
        const max = (gl.getShaderPrecisionFormat(gl.VERTEX_SHADER, gl.HIGH_FLOAT).precision > 0 &&
                     f.precision > 0) ? 'highp' : 'mediump';
        return { f: [f.rangeMin, f.rangeMax, f.precision], v: [v.rangeMin, v.rangeMax, v.precision],
                 inst: f instanceof WebGLShaderPrecisionFormat, keys: Object.keys(f).sort(), max, err: gl.getError() };
        """)
        XCTAssertTrue(precision.contains("\"inst\":true"), precision)
        XCTAssertTrue(precision.contains("\"keys\":[\"precision\",\"rangeMax\",\"rangeMin\"]"), precision)
        XCTAssertTrue(precision.contains("\"f\":[127,127,23]"), "IEEE single highp float: \(precision)")
        XCTAssertTrue(precision.contains("\"max\":\"highp\""), precision)
        XCTAssertTrue(precision.contains("\"err\":0"), precision)
        XCTAssertTrue(js("""
        gl.getShaderPrecisionFormat(gl.VERTEX_SHADER, gl.TEXTURE_2D) === null && gl.getError() === gl.INVALID_ENUM &&
        gl.getShaderPrecisionFormat(gl.TEXTURE_2D, gl.HIGH_FLOAT) === null && gl.getError() === gl.INVALID_ENUM &&
        gl.getError() === gl.NO_ERROR
        """).toBool())

        // WebGLProgram's attribute / uniform discovery (fetchAttributeLocations, WebGLUniforms).
        let active = json("""
        const p = link(
          'attribute vec3 position; attribute vec2 uv; uniform mat4 mvp; uniform float lights[3]; varying vec2 vUv;' +
          'void main() { vUv = uv; gl_Position = mvp * vec4(position, 1.0) * lights[0] * lights[1] * lights[2]; }',
          'precision mediump float; uniform sampler2D map; varying vec2 vUv; void main() { gl_FragColor = texture2D(map, vUv); }');
        drainErrors();
        const attribs = [], uniforms = [];
        for (let i = 0; i < gl.getProgramParameter(p, gl.ACTIVE_ATTRIBUTES); i++) {
          const a = gl.getActiveAttrib(p, i); attribs.push([a.name, a.type, a.size, a instanceof WebGLActiveInfo]);
        }
        for (let i = 0; i < gl.getProgramParameter(p, gl.ACTIVE_UNIFORMS); i++) {
          const u = gl.getActiveUniform(p, i); uniforms.push([u.name, u.type, u.size]);
        }
        attribs.sort(); uniforms.sort();
        const err = gl.getError();
        const outOfRange = gl.getActiveAttrib(p, 99) === null && gl.getError() === gl.INVALID_VALUE &&
                           gl.getActiveUniform(p, 99) === null && gl.getError() === gl.INVALID_VALUE;
        const q = link('attribute vec4 a; void main(){ gl_Position = a; }', 'precision mediump float; void main(){ gl_FragColor = vec4(1.0); }');
        const fractional = gl.getActiveAttrib(q, 0.9).name === 'a' && gl.getActiveAttrib(q, -4294967296).name === 'a' &&
                           gl.getActiveAttrib(q, 4294967296.5).name === 'a' && gl.getError() === gl.NO_ERROR;
        gl.deleteProgram(p);
        const deleted = gl.getActiveUniform(p, 0) === null && gl.getError() === gl.INVALID_VALUE;
        const thrown = (f) => { try { f(); return 'none'; } catch (e) { return e.constructor.name; } };
        const typeErrors = [thrown(() => gl.getActiveAttrib(null, 0)), thrown(() => gl.getActiveUniform({}, 0)),
          thrown(() => gl.getActiveAttrib(gl.createShader(gl.VERTEX_SHADER), 0)), thrown(() => gl.getActiveUniform(p)),
          thrown(() => gl.getShaderPrecisionFormat(gl.VERTEX_SHADER))];
        const typeError = typeErrors.every((t) => t === 'TypeError') ? 'TypeError' : typeErrors.join(',');
        const readonly = (() => { const i = gl.getActiveAttrib(link('attribute vec4 a; void main(){ gl_Position = a; }',
          'precision mediump float; void main(){ gl_FragColor = vec4(1.0); }'), 0); i.name = 'x'; return i.name; })();
        return { attribs, uniforms, err, outOfRange, deleted, typeError, readonly, fractional };
        """)
        XCTAssertTrue(active.contains("\"attribs\":[[\"position\",35665,1,true],[\"uv\",35664,1,true]]"), active)
        XCTAssertTrue(active.contains("[\"lights[0]\",5126,3]"), active)
        XCTAssertTrue(active.contains("[\"map\",35678,1]"), active)
        XCTAssertTrue(active.contains("[\"mvp\",35676,1]"), active)
        XCTAssertTrue(active.contains("\"err\":0"), active)
        XCTAssertTrue(active.contains("\"outOfRange\":true"), active)
        XCTAssertTrue(active.contains("\"deleted\":true"), active)
        XCTAssertTrue(active.contains("\"typeError\":\"TypeError\""), active)
        XCTAssertTrue(active.contains("\"readonly\":\"a\""), active)
        XCTAssertTrue(active.contains("\"fractional\":true"), active)
    }

    func testShaderQueriesOnWebGL1() throws {
        try makeGL(.webgl1)
        XCTAssertTrue(js("typeof gl.texStorage3D === 'undefined' && typeof gl.texSubImage3D === 'undefined'").toBool(),
                      "3D texture uploads are WebGL2-only")
        XCTAssertTrue(js("gl instanceof WebGLRenderingContext && !(gl instanceof WebGL2RenderingContext)").toBool())
        checkShaderQueries()
    }

    func testShaderQueriesOnWebGL2() throws {
        try makeGL(.webgl2)
        // As in browsers: Three.js (r163+) refuses a context that is `instanceof WebGLRenderingContext` as WebGL 1.
        XCTAssertTrue(js("gl instanceof WebGL2RenderingContext && !(gl instanceof WebGLRenderingContext)").toBool())
        XCTAssertTrue(js("""
            Object.getPrototypeOf(WebGL2RenderingContext.prototype) === Object.prototype &&
            Object.getPrototypeOf(WebGLRenderingContext.prototype) === Object.prototype
            """).toBool(), "no hidden shared prototype between the two context classes")
        checkShaderQueries()
    }

    /// A program from another context is INVALID_OPERATION (not INVALID_VALUE, which means deleted).
    func testActiveInfoRejectsAnotherContextsProgram() throws {
        try makeGL(.webgl2)
        let other = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl2, antialias: false, globalName: "otherGL"))
        let otherHost = UIView(frame: CGRect(x: 0, y: 0, width: 16, height: 16))
        other.mount(in: otherHost)
        other.install(into: ctx)
        try XCTSkipIf(other.activeVersion == nil, "no second context")
        js(programSetup)
        let result = json("""
        const p = link('attribute vec4 a; void main(){ gl_Position = a; }', 'precision mediump float; void main(){ gl_FragColor = vec4(1.0); }');
        while (otherGL.getError() !== otherGL.NO_ERROR) {}
        return { attrib: otherGL.getActiveAttrib(p, 0), attribErr: otherGL.getError(),
                 uniform: otherGL.getActiveUniform(p, 0), uniformErr: otherGL.getError(), own: gl.getActiveAttrib(p, 0).name };
        """)
        XCTAssertEqual(result, #"{"attrib":null,"attribErr":1282,"uniform":null,"uniformErr":1282,"own":"a"}"#)
        withExtendedLifetime((other, otherHost)) {}
    }

    // MARK: - Data3DTexture upload (WebGL2)

    /// WebGLTextures.uploadTexture for a Data3DTexture: texStorage3D, then texSubImage3D per layer, then sample
    /// each layer back through a sampler3D draw into a 1x1 framebuffer.
    func testData3DTextureUploadRoundTrips() throws {
        try makeGL(.webgl2)
        js(programSetup)
        let result = json("""
        drainErrors();
        const W = 2, H = 2, D = 3;
        const layers = [[255, 0, 0, 255], [0, 255, 0, 255], [0, 0, 255, 255]];
        const data = new Uint8Array(W * H * D * 4);
        for (let z = 0; z < D; z++) for (let i = 0; i < W * H; i++) data.set(layers[z], (z * W * H + i) * 4);

        const tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_3D, tex);
        gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
        gl.texStorage3D(gl.TEXTURE_3D, 1, gl.RGBA8, W, H, D);
        gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, W, H, 1, gl.RGBA, gl.UNSIGNED_BYTE, data);              // layer 0
        gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 1, W, H, 2, gl.RGBA, gl.UNSIGNED_BYTE, data, W * H * 4);   // srcOffset
        for (const p of [gl.TEXTURE_MIN_FILTER, gl.TEXTURE_MAG_FILTER]) gl.texParameteri(gl.TEXTURE_3D, p, gl.NEAREST);
        const uploadErr = gl.getError();

        const fb = gl.createFramebuffer(), rb = gl.createRenderbuffer();
        gl.bindRenderbuffer(gl.RENDERBUFFER, rb);
        gl.renderbufferStorage(gl.RENDERBUFFER, gl.RGBA8, 1, 1);
        gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
        gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.RENDERBUFFER, rb);
        const p = link(
          '#version 300 es\\nvoid main() { vec2 v[3] = vec2[3](vec2(-1.0,-1.0), vec2(3.0,-1.0), vec2(-1.0,3.0)); gl_Position = vec4(v[gl_VertexID], 0.0, 1.0); }',
          '#version 300 es\\nprecision highp float; precision highp sampler3D; uniform sampler3D vol; uniform float z; out vec4 c;' +
          'void main() { c = texture(vol, vec3(0.5, 0.5, z)); }');
        gl.useProgram(p);
        gl.uniform1i(gl.getUniformLocation(p, 'vol'), 0);
        gl.activeTexture(gl.TEXTURE0);
        gl.bindTexture(gl.TEXTURE_3D, tex);
        gl.viewport(0, 0, 1, 1);
        const vao = gl.createVertexArray(); gl.bindVertexArray(vao);
        const samples = [];
        for (let z = 0; z < D; z++) {
          gl.uniform1f(gl.getUniformLocation(p, 'z'), (z + 0.5) / D);
          gl.drawArrays(gl.TRIANGLES, 0, 3);
          const px = new Uint8Array(4);
          gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px);
          samples.push(Array.from(px));
        }
        return { fb: gl.checkFramebufferStatus(gl.FRAMEBUFFER) === gl.FRAMEBUFFER_COMPLETE, uploadErr, samples,
                 drawErr: gl.getError() };
        """)
        XCTAssertTrue(result.contains("\"fb\":true"), result)
        XCTAssertTrue(result.contains("\"uploadErr\":0"), result)
        XCTAssertTrue(result.contains("\"samples\":[[255,0,0,255],[0,255,0,255],[0,0,255,255]]"), result)
        XCTAssertTrue(result.contains("\"drawErr\":0"), result)
    }

    /// Runs `body` (which may use `up(src, srcOffset)` and `err(f)`) against a bound 3×2×2 R8 texture with
    /// UNPACK_ALIGNMENT 4 (15 bytes: 3 padded rows of 4 plus a final row of 3).
    private func texSubImage3DCase(_ body: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        json("""
        drainErrors();
        const tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_3D, tex);
        gl.pixelStorei(gl.UNPACK_ALIGNMENT, 4);
        gl.texStorage3D(gl.TEXTURE_3D, 1, gl.R8, 3, 2, 2);
        const err = (f) => { f(); return gl.getError(); };
        const thrown = (f) => { try { f(); return 'none:' + gl.getError(); } catch (e) { return e.constructor.name; } };
        const up = (...src) => err(() => gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 3, 2, 2, gl.RED, gl.UNSIGNED_BYTE, ...src));
        \(body)
        """, file: file, line: line)
    }

    private func expect(_ result: String, _ expected: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        guard let data = result.data(using: .utf8), let got = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return XCTFail("not JSON: \(result)", file: file, line: line)
        }
        for (key, value) in expected {
            XCTAssertEqual("\(got[key] ?? "missing")", "\(value)", "\(key) in \(result)", file: file, line: line)
        }
    }

    func testTexSubImage3DClientDataErrors() throws {
        try makeGL(.webgl2)
        js(programSetup)
        let result = texSubImage3DCase("""
        return {
          storage: gl.getError(),
          exact: up(new Uint8Array(15)),
          clamped: up(new Uint8ClampedArray(15)),
          short: up(new Uint8Array(14)),
          shortByOffset: up(new Uint8Array(16), 2),
          offsetAtEnd: err(() => gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 0, 0, 0, gl.RED, gl.UNSIGNED_BYTE, new Uint8Array(4), 4)),
          offsetPastEnd: up(new Uint8Array(15), 16),
          offsetHuge: up(new Uint8Array(15), 1e19),
          offsetNegative: up(new Uint8Array(15), -1),
          offsetNaN: up(new Uint8Array(15), NaN),
          offsetTwo64: up(new Uint8Array(15), 2 ** 64),
          offsetWrapsNegative: up(new Uint8Array(2048 + 15), -(2 ** 64) + 2048),
          offsetWrapsNegativeShort: up(new Uint8Array(2048 + 14), -(2 ** 64) + 2048),
          detachedDataView: (() => { const ab = new ArrayBuffer(16), dv = new DataView(ab); ab.transfer(); return up(dv); })(),
          detachedTyped: (() => { const ab = new ArrayBuffer(16), v = new Uint8Array(ab); ab.transfer(); return up(v); })(),
          subarray: up(new Uint8Array(20).subarray(5)),
          nullPixels: up(null),
          undefinedPixels: up(undefined),
          dataView: up(new DataView(new ArrayBuffer(16))),
          wrongView: up(new Float32Array(15)),
          int8: up(new Int8Array(15)),
          arrayBuffer: thrown(() => gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 3, 2, 2, gl.RED, gl.UNSIGNED_BYTE, new ArrayBuffer(15))),
          imageSource: thrown(() => gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 1, 1, 1, gl.RED, gl.UNSIGNED_BYTE, { width: 1, height: 1, data: new Uint8Array(4) })),
          arity: thrown(() => gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 1, 1, 1, gl.RED, gl.UNSIGNED_BYTE)),
          numberWith12: thrown(() => gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 1, 1, 1, gl.RED, gl.UNSIGNED_BYTE, 0, 0)),
          depthStencilRev: err(() => gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 1, 1, 1, gl.DEPTH_STENCIL, gl.FLOAT_32_UNSIGNED_INT_24_8_REV, new Float32Array(2))),
          bgra: err(() => gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 1, 1, 1, 0x80E1, gl.UNSIGNED_BYTE, new Uint8Array(4))),
          overflow: err(() => gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 2147483647, 2147483647, 2147483647, gl.RGBA, gl.FLOAT, new Float32Array(4))),
          negative: err(() => gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, -1, 1, 1, gl.RED, gl.UNSIGNED_BYTE, new Uint8Array(4))),
          storageBadLevels: err(() => { const t = gl.createTexture(); gl.bindTexture(gl.TEXTURE_3D, t); gl.texStorage3D(gl.TEXTURE_3D, 0, gl.R8, 1, 1, 1); }),
          after: gl.getError(),
        };
        """)
        expect(result, [
            "storage": 0, "exact": 0, "clamped": 0, "short": 1282, "shortByOffset": 1282, "offsetAtEnd": 0,
            "offsetPastEnd": 1282, "offsetHuge": 1282, "offsetNegative": 1282, "offsetNaN": 0,
            "offsetTwo64": 0, "offsetWrapsNegative": 0, "offsetWrapsNegativeShort": 1282, "detachedDataView": 1282, "detachedTyped": 1282, "subarray": 0,
            "nullPixels": 1281, "undefinedPixels": 1281, "dataView": 1282, "wrongView": 1282, "int8": 1282,
            "arrayBuffer": "TypeError", "imageSource": "none:0", "arity": "TypeError", "numberWith12": "TypeError",
            "depthStencilRev": 1280, "bgra": 1280, "overflow": 1282, "negative": 1281, "storageBadLevels": 1281, "after": 0,
        ])
    }

    /// srcOffset counts elements, so a 2-byte view skips 2 bytes per element.
    func testTexSubImage3DMultiByteSrcOffset() throws {
        try makeGL(.webgl2)
        js(programSetup)
        let result = json("""
        drainErrors();
        const tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_3D, tex);
        gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
        gl.texStorage3D(gl.TEXTURE_3D, 1, gl.R16F, 2, 2, 2);
        const storageErr = gl.getError();
        const up = (src, off) => { gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 2, 2, 2, gl.RED, gl.HALF_FLOAT, src, off); return gl.getError(); };
        const f32 = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_3D, f32);
        gl.texStorage3D(gl.TEXTURE_3D, 1, gl.R32F, 2, 2, 2);
        const upF = (src, off) => { gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 2, 2, 2, gl.RED, gl.FLOAT, src, off); return gl.getError(); };
        const fExact = upF(new Float32Array(11), 3), fShort = upF(new Float32Array(10), 3);
        gl.bindTexture(gl.TEXTURE_3D, tex);
        return { storageErr, exact: up(new Uint16Array(10), 2), short: up(new Uint16Array(9), 2), fExact, fShort };
        """)
        expect(result, ["storageErr": 0, "exact": 0, "short": 1282, "fExact": 0, "fShort": 1282])
    }

    func testTexSubImage3DPixelUnpackBuffer() throws {
        try makeGL(.webgl2)
        js(programSetup)
        let result = texSubImage3DCase("""
        const noPbo = up(0);
        const pbo = gl.createBuffer();
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, pbo);
        gl.bufferData(gl.PIXEL_UNPACK_BUFFER, new Uint8Array(32), gl.STATIC_DRAW);
        const bound = { offset: up(0), offset16: up(16), negative: up(-4), viewWithPbo: up(new Uint8Array(15)), nullWithPbo: up(null) };
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, null);
        const unbound = up(0);
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, pbo);
        gl.deleteBuffer(pbo);
        const deleted = up(0);
        const raw = Object.getPrototypeOf(gl) === WebGL2RenderingContext.prototype ? gl : Object.getPrototypeOf(gl);
        const pbo2 = gl.createBuffer();
        WebGL2RenderingContext.prototype.bindBuffer.call(raw, gl.PIXEL_UNPACK_BUFFER, pbo2);
        gl.bufferData(gl.PIXEL_UNPACK_BUFFER, new Uint8Array(32), gl.STATIC_DRAW);
        const viaNative = up(0);
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, null);
        return { noPbo, ...bound, unbound, deleted, viaNative, after: gl.getError() };
        """)
        expect(result, [
            "noPbo": 1282, "offset": 0, "offset16": 0, "negative": 1281, "viewWithPbo": 1282, "nullWithPbo": 1282,
            "unbound": 1282, "deleted": 1282, "viaNative": 0, "after": 0,
        ])
    }

    /// WebGL 2: UNPACK_FLIP_Y_WEBGL / UNPACK_PREMULTIPLY_ALPHA_WEBGL make 3D uploads from a view or PBO invalid.
    func testTexSubImage3DRejectsFlipYAndPremultiply() throws {
        try makeGL(.webgl2)
        js(programSetup)
        let result = texSubImage3DCase("""
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
        const flipView = up(new Uint8Array(15));
        const pbo = gl.createBuffer();
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, pbo);
        gl.bufferData(gl.PIXEL_UNPACK_BUFFER, new Uint8Array(32), gl.STATIC_DRAW);
        const flipPbo = up(0);
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, null);
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
        gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
        const premultiplyView = up(new Uint8Array(15));
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, pbo);
        const premultiplyPbo = up(0);
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, null);
        gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, 2);
        const flipTwo = up(new Uint8Array(15));
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, 0);
        gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, -1);
        const premultiplyMinusOne = up(new Uint8Array(15));
        const flagValue = typeof gl.getParameter(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL) + ':' + gl.getParameter(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL);
        gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
        return { flipView, flipPbo, premultiplyView, premultiplyPbo, flipTwo, premultiplyMinusOne, flagValue,
                 cleared: up(new Uint8Array(15)) };
        """)
        expect(result, ["flipView": 1282, "flipPbo": 1282, "premultiplyView": 1282, "premultiplyPbo": 1282,
                        "flipTwo": 1282, "premultiplyMinusOne": 1282, "flagValue": "boolean:true", "cleared": 0])
    }

    /// Errors keep GL's order: a GL error raised before a shim error is reported first.
    func testShimErrorsQueueBehindPendingGLErrors() throws {
        try makeGL(.webgl2)
        js(programSetup)
        let result = json("""
        drainErrors();
        gl.enable(0x1234);                                                   // GL: INVALID_ENUM
        gl.getShaderPrecisionFormat(gl.VERTEX_SHADER, gl.TEXTURE_2D);       // shim: INVALID_ENUM (same code, once)
        const tex = gl.createTexture(); gl.bindTexture(gl.TEXTURE_3D, tex); gl.texStorage3D(gl.TEXTURE_3D, 1, gl.R8, 1, 1, 1);
        gl.depthFunc(0x9999);                                                // GL: INVALID_ENUM again (still unread)
        gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 1, 1, 1, gl.RED, gl.UNSIGNED_BYTE, null);  // shim: INVALID_VALUE
        gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 1, 1, 1, gl.RED, gl.UNSIGNED_BYTE, 0);     // shim: INVALID_OPERATION
        return [gl.getError(), gl.getError(), gl.getError(), gl.getError()];
        """)
        XCTAssertEqual(result, "[1280,1281,1282,0]")
    }

    func testArityTypeErrors() throws {
        try makeGL(.webgl2)
        let result = json("""
        const thrown = (f) => { try { f(); return 'none'; } catch (e) { return e.constructor.name; } };
        return [thrown(() => gl.texStorage3D(gl.TEXTURE_3D, 1, gl.R8, 1, 1)), thrown(() => gl.getShaderPrecisionFormat()),
                thrown(() => gl.getActiveAttrib()), thrown(() => gl.texSubImage3D())];
        """)
        XCTAssertEqual(result, #"["TypeError","TypeError","TypeError","TypeError"]"#)
    }
}
#endif
