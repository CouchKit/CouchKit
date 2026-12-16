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

    func testUnpackByteLengthPadsEveryRowButTheLast() {
        let rgba: UInt32 = 0x1908, red: UInt32 = 0x1903, rgb: UInt32 = 0x1907
        let ubyte: UInt32 = 0x1401, float: UInt32 = 0x1406, half: UInt32 = 0x140B, packed565: UInt32 = 0x8363
        XCTAssertEqual(unpackLength(rgba, ubyte, 4, 4, 4, 4), 256)
        XCTAssertEqual(unpackLength(red, float, 8, 8, 8, 4), 2048)
        XCTAssertEqual(unpackLength(red, half, 3, 2, 2, 1), 2 * 3 * 4)
        // RED / UNSIGNED_BYTE, 3 wide at alignment 4: 3 padded rows of 4 plus a final row of 3.
        XCTAssertEqual(unpackLength(red, ubyte, 3, 2, 2, 4), 4 * 3 + 3)
        XCTAssertEqual(unpackLength(rgb, ubyte, 1, 1, 2, 8), 8 + 3)
        XCTAssertEqual(unpackLength(rgb, packed565, 2, 1, 1, 4), 4)
        XCTAssertEqual(unpackLength(rgba, ubyte, 0, 4, 4, 4), 0, "an empty box reads nothing")
        XCTAssertEqual(unpackLength(rgba, ubyte, 2, 2, 2, 3), 32, "an invalid alignment falls back to 4")
        XCTAssertNil(unpackLength(rgba, 0x1234, 1, 1, 1, 4), "unknown type")
        XCTAssertNil(unpackLength(0x1234, ubyte, 1, 1, 1, 4), "unknown format")
        XCTAssertNil(unpackLength(rgba, ubyte, -1, 1, 1, 4))
    }

    private func unpackLength(_ format: UInt32, _ type: UInt32, _ w: Int32, _ h: Int32, _ d: Int32, _ alignment: Int32) -> Int? {
        var out = 0
        return couch_gl_unpack_byte_length(format, type, w, h, d, alignment, &out) ? out : nil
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
        gl.deleteProgram(p);
        const deleted = gl.getActiveUniform(p, 0) === null && gl.getError() === gl.INVALID_VALUE;
        let typeError = '';
        try { gl.getActiveAttrib(null, 0); } catch (e) { typeError = e.constructor.name; }
        const readonly = (() => { const i = gl.getActiveAttrib(link('attribute vec4 a; void main(){ gl_Position = a; }',
          'precision mediump float; void main(){ gl_FragColor = vec4(1.0); }'), 0); i.name = 'x'; return i.name; })();
        return { attribs, uniforms, err, outOfRange, deleted, typeError, readonly };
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
    }

    func testShaderQueriesOnWebGL1() throws {
        try makeGL(.webgl1)
        XCTAssertTrue(js("typeof gl.texStorage3D === 'undefined' && typeof gl.texSubImage3D === 'undefined'").toBool(),
                      "3D texture uploads are WebGL2-only")
        checkShaderQueries()
    }

    func testShaderQueriesOnWebGL2() throws {
        try makeGL(.webgl2)
        checkShaderQueries()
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

    func testTexSubImage3DErrorPaths() throws {
        try makeGL(.webgl2)
        js(programSetup)
        let result = json("""
        drainErrors();
        const tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_3D, tex);
        gl.pixelStorei(gl.UNPACK_ALIGNMENT, 4);
        gl.texStorage3D(gl.TEXTURE_3D, 1, gl.R8, 3, 2, 2);
        const ok = gl.getError();
        const up = (src, off) => { gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 3, 2, 2, gl.RED, gl.UNSIGNED_BYTE, src, off); return gl.getError(); };
        // 3 padded rows of 4 + a final row of 3 = 15 bytes at UNPACK_ALIGNMENT 4.
        const exact = up(new Uint8Array(15));
        const short = up(new Uint8Array(14));
        const shortByOffset = up(new Uint8Array(16), 2);
        const offsetPastEnd = up(new Uint8Array(15), 16);
        const nullPixels = up(null);
        let typeError = '';
        try { gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 1, 1, 1, gl.RED, gl.UNSIGNED_BYTE, {}); } catch (e) { typeError = e.constructor.name; }
        let arity = '';
        try { gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 1, 1, 1, gl.RED, gl.UNSIGNED_BYTE); } catch (e) { arity = e.constructor.name; }
        const subarray = (() => { const big = new Uint8Array(20); return up(big.subarray(5)); })();
        // PBO path: an offset into a bound PIXEL_UNPACK_BUFFER.
        const pbo = gl.createBuffer();
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, pbo);
        gl.bufferData(gl.PIXEL_UNPACK_BUFFER, new Uint8Array(32), gl.STATIC_DRAW);
        const pboErr = up(0);
        const pboNegative = up(-4);
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, null);
        const storageBadLevels = (() => { const t = gl.createTexture(); gl.bindTexture(gl.TEXTURE_3D, t); gl.texStorage3D(gl.TEXTURE_3D, 0, gl.R8, 1, 1, 1); return gl.getError(); })();
        return { ok, exact, short, shortByOffset, offsetPastEnd, nullPixels, typeError, arity, subarray, pboErr,
                 pboNegative, storageBadLevels };
        """)
        let expected = [
            "\"ok\":0", "\"exact\":0", "\"short\":1282", "\"shortByOffset\":1282", "\"offsetPastEnd\":1281",
            "\"nullPixels\":1281", "\"typeError\":\"TypeError\"", "\"arity\":\"TypeError\"", "\"subarray\":0",
            "\"pboErr\":0", "\"pboNegative\":1281", "\"storageBadLevels\":1281",
        ]
        for e in expected { XCTAssertTrue(result.contains(e), "\(e) in \(result)") }
    }
}
#endif
