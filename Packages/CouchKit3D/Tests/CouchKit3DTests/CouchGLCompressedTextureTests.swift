import XCTest
import JavaScriptCore
import CouchGLShim
#if canImport(UIKit) && canImport(CanvasNative)
import UIKit
@testable import CouchKit3D
#endif

/// Compressed texture extensions, byte-length validation, and compressedTex(Sub)Image2D/3D uploads.
final class CouchGLCompressedTextureMathTests: XCTestCase {
    private let invalidEnum: UInt32 = 0x0500
    private let invalidValue: UInt32 = 0x0501
    private let invalidOperation: UInt32 = 0x0502

    private let etcRGB8: UInt32 = 0x9274
    private let etcRGBA8: UInt32 = 0x9278
    private let etc1RGB: UInt32 = 0x8D64
    private let astc4x4: UInt32 = 0x93B0
    private let astc5x4: UInt32 = 0x93B1
    private let astc12x12SRGB: UInt32 = 0x93DD
    private let pvrtc4BPP: UInt32 = 0x8C00
    private let pvrtc2BPP: UInt32 = 0x8C01

    private let allExts: UInt32 =
        COUCH_GL_EXT_ETC.rawValue |
        COUCH_GL_EXT_ETC1.rawValue |
        COUCH_GL_EXT_ASTC.rawValue |
        COUCH_GL_EXT_PVRTC.rawValue

    func testByteLengthCoversETC2ASTCAndPVRTC() {
        var bytes = 0
        XCTAssertEqual(couch_gl_compressed_byte_length(etcRGB8, allExts, false, false, 0, 0, 0, 4, 4, 1, &bytes), 0)
        XCTAssertEqual(bytes, 8)
        XCTAssertEqual(couch_gl_compressed_byte_length(etcRGB8, allExts, false, false, 0, 0, 0, 2, 2, 1, &bytes), 0)
        XCTAssertEqual(bytes, 8)
        XCTAssertEqual(couch_gl_compressed_byte_length(etcRGBA8, allExts, true, false, 0, 0, 0, 8, 8, 3, &bytes), 0)
        XCTAssertEqual(bytes, 2 * 2 * 16 * 3)
        XCTAssertEqual(couch_gl_compressed_byte_length(etcRGB8, allExts, false, false, 0, 0, 0, 0, 4, 1, &bytes), 0)
        XCTAssertEqual(bytes, 0)

        XCTAssertEqual(couch_gl_compressed_byte_length(astc4x4, allExts, false, false, 0, 0, 0, 4, 4, 1, &bytes), 0)
        XCTAssertEqual(bytes, 16)
        XCTAssertEqual(couch_gl_compressed_byte_length(astc5x4, allExts, false, false, 0, 0, 0, 6, 5, 1, &bytes), 0)
        XCTAssertEqual(bytes, 2 * 2 * 16)
        XCTAssertEqual(couch_gl_compressed_byte_length(astc12x12SRGB, allExts, true, false, 0, 0, 0, 13, 24, 2, &bytes), 0)
        XCTAssertEqual(bytes, 2 * 2 * 16 * 2)

        XCTAssertEqual(couch_gl_compressed_byte_length(pvrtc4BPP, allExts, false, false, 0, 0, 0, 4, 4, 1, &bytes), 0)
        XCTAssertEqual(bytes, 32)
        XCTAssertEqual(couch_gl_compressed_byte_length(pvrtc4BPP, allExts, false, false, 0, 0, 0, 16, 16, 1, &bytes), 0)
        XCTAssertEqual(bytes, 128)
        XCTAssertEqual(couch_gl_compressed_byte_length(pvrtc2BPP, allExts, false, false, 0, 0, 0, 8, 4, 1, &bytes), 0)
        XCTAssertEqual(bytes, 32)
        XCTAssertEqual(couch_gl_compressed_byte_length(pvrtc2BPP, allExts, false, false, 0, 0, 0, 32, 16, 1, &bytes), 0)
        XCTAssertEqual(bytes, 128)
    }

    func testByteLengthRejectsUnenabledUnalignedNonPOTAndOverflow() {
        var bytes = 0
        // Extension not enabled or unknown format -> INVALID_ENUM
        XCTAssertEqual(couch_gl_compressed_byte_length(etcRGB8, 0, false, false, 0, 0, 0, 4, 4, 1, &bytes), invalidEnum)
        XCTAssertEqual(couch_gl_compressed_byte_length(0x1908 /* RGBA */, allExts, false, false, 0, 0, 0, 4, 4, 1, &bytes), invalidEnum)

        // Negative dimensions or sub-offsets -> INVALID_VALUE
        XCTAssertEqual(couch_gl_compressed_byte_length(etcRGB8, allExts, false, false, 0, 0, 0, -4, 4, 1, &bytes), invalidValue)
        XCTAssertEqual(couch_gl_compressed_byte_length(etcRGB8, allExts, false, true, -4, 0, 0, 4, 4, 1, &bytes), invalidValue)

        // ETC1 disallows sub-image and 3D -> INVALID_OPERATION
        XCTAssertEqual(couch_gl_compressed_byte_length(etc1RGB, allExts, false, true, 0, 0, 0, 4, 4, 1, &bytes), invalidOperation)
        XCTAssertEqual(couch_gl_compressed_byte_length(etc1RGB, allExts, true, false, 0, 0, 0, 4, 4, 1, &bytes), invalidOperation)

        // PVRTC disallows 3D, non-zero sub offsets (INVALID_VALUE), and non-POT dimensions
        XCTAssertEqual(couch_gl_compressed_byte_length(pvrtc4BPP, allExts, true, false, 0, 0, 0, 8, 8, 1, &bytes), invalidOperation)
        XCTAssertEqual(couch_gl_compressed_byte_length(pvrtc4BPP, allExts, false, true, 4, 0, 0, 8, 8, 1, &bytes), invalidValue)
        XCTAssertEqual(couch_gl_compressed_byte_length(pvrtc4BPP, allExts, false, false, 0, 0, 0, 12, 8, 1, &bytes), invalidValue)
        XCTAssertEqual(couch_gl_compressed_byte_length(pvrtc4BPP, allExts, false, false, 0, 0, 0, 0, 8, 1, &bytes), invalidValue)

        // Unaligned sub-image offsets -> INVALID_OPERATION
        XCTAssertEqual(couch_gl_compressed_byte_length(etcRGB8, allExts, false, true, 2, 0, 0, 4, 4, 1, &bytes), invalidOperation)
        XCTAssertEqual(couch_gl_compressed_byte_length(astc5x4, allExts, false, true, 4, 0, 0, 5, 4, 1, &bytes), invalidOperation)
        XCTAssertEqual(couch_gl_compressed_byte_length(astc5x4, allExts, false, true, 5, 0, 0, 5, 4, 1, &bytes), 0)
        XCTAssertEqual(bytes, 16)

        // Overflow -> INVALID_VALUE
        XCTAssertEqual(couch_gl_compressed_byte_length(astc4x4, allExts, true, false, 0, 0, 0, Int32.max, Int32.max, Int32.max, &bytes), invalidValue)
    }

    func testEnabledCompressedFormatsCount() {
        var out = [UInt32](repeating: 0, count: 64)
        XCTAssertEqual(couch_gl_enabled_compressed_formats(0, &out, out.count), 0)
        XCTAssertEqual(couch_gl_enabled_compressed_formats(COUCH_GL_EXT_ETC.rawValue, &out, out.count), 10)
        XCTAssertEqual(couch_gl_enabled_compressed_formats(COUCH_GL_EXT_ETC1.rawValue, &out, out.count), 1)
        XCTAssertEqual(couch_gl_enabled_compressed_formats(COUCH_GL_EXT_ASTC.rawValue, &out, out.count), 28)
        XCTAssertEqual(couch_gl_enabled_compressed_formats(COUCH_GL_EXT_PVRTC.rawValue, &out, out.count), 4)
        XCTAssertEqual(couch_gl_enabled_compressed_formats(allExts, &out, out.count), 43)
    }
}

#if canImport(UIKit) && canImport(CanvasNative)
@MainActor
final class CouchGLCompressedTextureTests: XCTestCase {
    private var surface: Couch3DSurface!
    private var host: UIView!
    private var ctx: JSContext!
    private var exceptions: [String] = []

    private let invalidEnum = 0x0500, invalidValue = 0x0501, invalidOperation = 0x0502
    private let none: [Int] = []

    private func makeGL(_ version: Couch3DSurfaceConfig.Version) throws {
        surface = Couch3DSurface(config: Couch3DSurfaceConfig(version: version, antialias: false))
        host = UIView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        surface.mount(in: host)
        ctx = JSContext()!
        exceptions = []
        ctx.exceptionHandler = { [weak self] _, exc in self?.exceptions.append(exc?.toString() ?? "unknown") }
        surface.install(into: ctx)
        try XCTSkipIf(surface.activeVersion != version, "CanvasNative could not create a \(version.contextType) context here")
        run(helpers)
    }

    override func tearDown() {
        surface = nil
        host = nil
        ctx = nil
    }

    private let helpers = """
    function errs() { const out = []; for (let e; (e = gl.getError()) !== gl.NO_ERROR && out.length < 8;) out.push(e); return out; }
    function thrown(f) { try { f(); return 'none'; } catch (e) { return e.constructor.name; } }
    function px(x = 0, y = 0) { const p = new Uint8Array(4); gl.readPixels(x, y, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, p); return Array.from(p); }
    function makeBlit(targetKind) {
      const isArray = targetKind === 'array';
      const vs = isArray
        ? '#version 300 es\\nin vec2 p; out vec2 uv; void main() { uv = p * 0.5 + 0.5; gl_Position = vec4(p, 0.0, 1.0); }'
        : 'attribute vec2 p; varying vec2 uv; void main() { uv = p * 0.5 + 0.5; gl_Position = vec4(p, 0.0, 1.0); }';
      const fs = isArray
        ? '#version 300 es\\nprecision highp float; precision highp sampler2DArray; uniform sampler2DArray uTex; uniform float uLayer; in vec2 uv; out vec4 o; void main() { o = texture(uTex, vec3(uv, uLayer)); }'
        : 'precision mediump float; uniform sampler2D uTex; varying vec2 uv; void main() { gl_FragColor = texture2D(uTex, uv); }';
      const prog = gl.createProgram();
      for (const [t, s] of [[gl.VERTEX_SHADER, vs], [gl.FRAGMENT_SHADER, fs]]) {
        const sh = gl.createShader(t); gl.shaderSource(sh, s); gl.compileShader(sh); gl.attachShader(prog, sh);
      }
      gl.bindAttribLocation(prog, 0, 'p'); gl.linkProgram(prog); gl.useProgram(prog);
      const vb = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, vb);
      gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 1, -1, -1, 1, 1, 1]), gl.STATIC_DRAW);
      gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
      gl.uniform1i(gl.getUniformLocation(prog, 'uTex'), 0);
      return prog;
    }
    // ETC2 RGB8 4x4 solid blocks (individual mode, table 0, modifier +2: (255,2,2), (2,255,2), (2,2,255)).
    const ETC2_RED   = new Uint8Array([0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
    const ETC2_GREEN = new Uint8Array([0x00, 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]);
    const ETC2_BLUE  = new Uint8Array([0x00, 0x00, 0xFF, 0x00, 0x00, 0x00, 0x00, 0x00]);
    // ASTC 4x4 LDR void-extent solid block (exact 16-bit UNORM RGBA).
    function astcSolid(r, g, b, a = 255) {
      const b16 = (c) => (c << 8) | c;
      const R = b16(r), G = b16(g), B = b16(b), A = b16(a);
      return new Uint8Array([0xFC, 0xFD, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF,
                             R & 0xFF, R >> 8, G & 0xFF, G >> 8, B & 0xFF, B >> 8, A & 0xFF, A >> 8]);
    }
    errs();
    """

    @discardableResult
    private func run(_ script: String, file: StaticString = #filePath, line: UInt = #line) -> JSValue {
        let before = exceptions.count
        let v = ctx.evaluateScript(script)!
        if exceptions.count > before {
            XCTFail("JS exception: \(exceptions[before...].joined(separator: "; "))", file: file, line: line)
            exceptions.removeSubrange(before...)
        }
        return v
    }

    private func expect(_ body: String, _ expected: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        let text = run("JSON.stringify((function(){ \(body) })())", file: file, line: line).toString() ?? ""
        guard let data = text.data(using: .utf8),
              let got = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return XCTFail("not a JSON object: \(text)", file: file, line: line)
        }
        for (key, want) in expected {
            XCTAssertEqual(canonical(got[key]), canonical(want), "\(key) in \(text)", file: file, line: line)
        }
        let unchecked = Set(got.keys).subtracting(expected.keys)
        XCTAssertTrue(unchecked.isEmpty, "unchecked keys \(unchecked.sorted()) in \(text)", file: file, line: line)
    }

    private func canonical(_ value: Any?) -> String {
        guard let value else { return "missing" }
        let data = try? JSONSerialization.data(withJSONObject: [value], options: [.sortedKeys, .fragmentsAllowed])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\(value)"
    }

    func testExtensionsAndCompressedFormatsParameter() throws {
        try makeGL(.webgl2)
        expect("""
        const r = {};
        const sup = gl.getSupportedExtensions();
        r.hasEtc = sup.includes('WEBGL_compressed_texture_etc');
        r.initFormats = Array.from(gl.getParameter(gl.COMPRESSED_TEXTURE_FORMATS));
        r.otherNull = gl.getExtension('EXT_color_buffer_float') === null && gl.getExtension('OES_texture_float') === null;
        r.arity = thrown(() => gl.getExtension());
        // Embedded NUL must not match; prototype pollution BEFORE first lookup must not spoof extension caching.
        r.nulRejected = gl.getExtension('WEBGL_compressed_texture_etc\\0extra') === null;
        let etc, etcLower;
        Object.prototype.__ckExt_etc = { fake: true };
        try {
          etc = gl.getExtension('WEBGL_compressed_texture_etc');
          etcLower = gl.getExtension('webgl_compressed_texture_etc');
        } finally {
          delete Object.prototype.__ckExt_etc;
        }
        r.sameObj = etc !== null && etc === etcLower && !etc.fake;
        r.etcConst = etc.COMPRESSED_RGB8_ETC2 === 0x9274 && etc.COMPRESSED_RGBA8_ETC2_EAC === 0x9278;
        const fmts = Array.from(gl.getParameter(gl.COMPRESSED_TEXTURE_FORMATS));
        r.afterEtc = fmts.length === 10 && fmts.includes(0x9274);
        const astc = gl.getExtension('WEBGL_compressed_texture_astc');
        if (sup.includes('WEBGL_compressed_texture_astc')) {
          r.astcOk = astc !== null && astc.COMPRESSED_RGBA_ASTC_4x4_KHR === 0x93B0 &&
                     astc.getSupportedProfiles().includes('ldr') &&
                     gl.getParameter(gl.COMPRESSED_TEXTURE_FORMATS).length === 38;
        } else {
          r.astcOk = astc === null;
        }
        r.errs = errs();
        return r;
        """, ["hasEtc": true, "initFormats": none, "otherNull": true, "arity": "TypeError",
              "nulRejected": true, "sameObj": true, "etcConst": true, "afterEtc": true, "astcOk": true, "errs": none])
    }

    func testETC2UploadSubImage3DArrayAndPBO() throws {
        try makeGL(.webgl2)
        expect("""
        const r = {};
        const t = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, t);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
        // Before enabling extension -> INVALID_ENUM
        gl.compressedTexImage2D(gl.TEXTURE_2D, 0, 0x9274, 4, 4, 0, ETC2_RED);
        r.beforeExt = errs();

        const etc = gl.getExtension('WEBGL_compressed_texture_etc');
        // Upload 4x4 solid red ETC2 block and render to screen
        gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, ETC2_RED);
        r.upload2d = errs();
        makeBlit('2d');
        gl.viewport(0, 0, 8, 8);
        gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
        r.pxRed = px(4, 4);

        // Sub-image upload with srcOffset / srcLengthOverride on Uint32Array (element size 4 -> 2 uint32s = 8 bytes)
        const packed = new Uint32Array(6);
        const bytes = new Uint8Array(packed.buffer);
        bytes.set(ETC2_GREEN, 8); // element offset 2
        gl.compressedTexSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 4, 4, etc.COMPRESSED_RGB8_ETC2, packed, 2, 2);
        r.sub2d = errs();
        gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
        r.pxGreen = px(4, 4);

        // PBO upload for 2D
        const pbo = gl.createBuffer();
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, pbo);
        const pboData = new Uint8Array(16);
        pboData.set(ETC2_BLUE, 8);
        gl.bufferData(gl.PIXEL_UNPACK_BUFFER, pboData, gl.STATIC_DRAW);
        // View while PBO bound -> INVALID_OPERATION
        gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, ETC2_RED);
        r.viewWithPbo = errs();
        // PBO upload at offset 8 (also test numeric string / valueOf PBO overload and undersized PBO)
        gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, '8', { valueOf() { return 8; } });
        r.pbo2d = errs();
        gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
        r.pxBlue = px(4, 4);
        gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, 4, 0);
        r.pboUndersized = errs();
        // Valid imageSize=8 at offset=12 overruns the 16-byte PBO -> INVALID_OPERATION
        gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, 8, 12);
        r.pboOob = errs();
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, null);
        // PBO overload with no PBO bound -> INVALID_OPERATION
        gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, 8, 0);
        r.pboWithoutBuf = errs();
        // DataView upload with byteOffset + srcOffset
        const dvBuf = new ArrayBuffer(24);
        new Uint8Array(dvBuf).set(ETC2_RED, 12);
        const dv = new DataView(dvBuf, 4, 16);
        gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, dv, 8, 8);
        r.dataViewUpload = errs();
        gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
        r.pxDataView = px(4, 4);

        // 2D Array texture via compressedTexImage3D + compressedTexSubImage3D (view + non-zero offset PBO)
        const ta = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D_ARRAY, ta);
        gl.texParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
        gl.texParameteri(gl.TEXTURE_2D_ARRAY, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
        const twoLayers = new Uint8Array(16);
        twoLayers.set(ETC2_RED, 0);
        twoLayers.set(ETC2_BLUE, 8);
        gl.compressedTexImage3D(gl.TEXTURE_2D_ARRAY, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 2, 0, twoLayers);
        r.upload3d = errs();
        // Non-zero offset 3D PBO sub-image upload replacing layer 1 with green
        const pbo3d = gl.createBuffer();
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, pbo3d);
        const pbo3dData = new Uint8Array(16);
        pbo3dData.set(ETC2_GREEN, 8);
        gl.bufferData(gl.PIXEL_UNPACK_BUFFER, pbo3dData, gl.STATIC_DRAW);
        gl.compressedTexSubImage3D(gl.TEXTURE_2D_ARRAY, 0, 0, 0, 1, 4, 4, 1, etc.COMPRESSED_RGB8_ETC2, 8, 8);
        r.sub3d = errs();
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, null);
        const progArr = makeBlit('array');
        gl.uniform1f(gl.getUniformLocation(progArr, 'uLayer'), 0);
        gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
        const layer0 = px(4, 4);
        gl.uniform1f(gl.getUniformLocation(progArr, 'uLayer'), 1);
        gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
        const layer1 = px(4, 4);
        r.layers = [layer0, layer1];
        return r;
        """, ["beforeExt": [invalidEnum], "upload2d": none, "pxRed": [255, 2, 2, 255],
              "sub2d": none, "pxGreen": [2, 255, 2, 255],
              "viewWithPbo": [invalidOperation], "pbo2d": none, "pxBlue": [2, 2, 255, 255],
              "pboUndersized": [invalidValue], "pboOob": [invalidOperation], "pboWithoutBuf": [invalidOperation],
              "dataViewUpload": none, "pxDataView": [255, 2, 2, 255],
              "upload3d": none, "sub3d": none, "layers": [[255, 2, 2, 255], [2, 255, 2, 255]]])
    }

    func testASTCSolidBlockWhenSupported() throws {
        try makeGL(.webgl2)
        let supported = run("gl.getSupportedExtensions().includes('WEBGL_compressed_texture_astc')").toBool()
        try XCTSkipIf(!supported, "WEBGL_compressed_texture_astc not advertised on this GLES driver")
        expect("""
        const r = {};
        const astc = gl.getExtension('WEBGL_compressed_texture_astc');
        const t = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, t);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.NEAREST);
        gl.compressedTexImage2D(gl.TEXTURE_2D, 0, astc.COMPRESSED_RGBA_ASTC_4x4_KHR, 4, 4, 0, astcSolid(255, 0, 255, 255));
        r.upload = errs();
        makeBlit('2d');
        gl.viewport(0, 0, 8, 8);
        gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
        r.pxMagenta = px(4, 4);
        gl.compressedTexSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 4, 4, astc.COMPRESSED_RGBA_ASTC_4x4_KHR, astcSolid(0, 255, 128, 255));
        r.sub = errs();
        gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
        r.pxTeal = px(4, 4);
        return r;
        """, ["upload": none, "pxMagenta": [255, 0, 255, 255], "sub": none, "pxTeal": [0, 255, 128, 255]])
    }

    func testErrorMatrixAndWebGL1Guards() throws {
        try makeGL(.webgl2)
        expect("""
        const r = {};
        const etc = gl.getExtension('WEBGL_compressed_texture_etc');
        const t = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_2D, t);
        gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, ETC2_RED);
        errs();
        r.badSize = [
          (gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, new Uint8Array(7)), errs()),
          (gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, new Uint8Array(9)), errs()),
          (gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 1, ETC2_RED), errs()),
          (gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, ETC2_RED, 2, 8), errs()),
          (gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, ETC2_RED, -1, 0), errs()),
          (gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, ETC2_RED, 4294967296, 0), errs()),
          (gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, ETC2_RED, -4294967296, 0), errs()),
        ];
        r.unaligned = (gl.compressedTexSubImage2D(gl.TEXTURE_2D, 0, 2, 0, 4, 4, etc.COMPRESSED_RGB8_ETC2, ETC2_RED), errs());
        r.badTarget = [
          (gl.compressedTexImage2D(gl.TEXTURE_3D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, ETC2_RED), errs()),
          (gl.compressedTexImage3D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 1, 0, ETC2_RED), errs()),
        ];
        // ETC2 does not support TEXTURE_3D (only TEXTURE_2D_ARRAY)
        const t3d = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_3D, t3d);
        r.etcOn3d = (gl.compressedTexImage3D(gl.TEXTURE_3D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 1, 0, ETC2_RED), errs());
        // Unbound texture -> INVALID_OPERATION
        gl.bindTexture(gl.TEXTURE_2D, null);
        r.unbound = (gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, ETC2_RED), errs());
        gl.bindTexture(gl.TEXTURE_2D, t);
        r.typeErrors = [
          thrown(() => gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, {})),
          thrown(() => gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, null)),
          thrown(() => gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0, new ArrayBuffer(8))),
          thrown(() => gl.compressedTexImage2D(gl.TEXTURE_2D, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 0)),
          thrown(() => gl.compressedTexSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 4, 4, etc.COMPRESSED_RGB8_ETC2)),
          thrown(() => gl.compressedTexImage3D(gl.TEXTURE_2D_ARRAY, 0, etc.COMPRESSED_RGB8_ETC2, 4, 4, 1, 0)),
          thrown(() => gl.compressedTexSubImage3D(gl.TEXTURE_2D_ARRAY, 0, 0, 0, 0, 4, 4, 1, etc.COMPRESSED_RGB8_ETC2)),
        ];
        return r;
        """, ["badSize": Array(repeating: [invalidValue], count: 7),
              "unaligned": [invalidOperation],
              "badTarget": [[invalidEnum], [invalidEnum]],
              "etcOn3d": [invalidOperation],
              "unbound": [invalidOperation],
              "typeErrors": Array(repeating: "TypeError", count: 7)])
    }

    func testWebGL1Rejects3DCompressedMethods() throws {
        try makeGL(.webgl2)
        let other = Couch3DSurface(config: Couch3DSurfaceConfig(version: .webgl1, antialias: false))
        let otherHost = UIView(frame: CGRect(x: 0, y: 0, width: 8, height: 8))
        other.mount(in: otherHost)
        let otherCtx = JSContext(virtualMachine: ctx.virtualMachine)!
        other.install(into: otherCtx)
        try XCTSkipIf(other.activeVersion != .webgl1, "no WebGL 1 context")
        ctx.setObject(otherCtx.evaluateScript("gl")!, forKeyedSubscript: "gl1" as NSString)
        expect("""
        const native = Object.getPrototypeOf(gl);
        const native1 = Object.getPrototypeOf(gl1);
        const t1 = gl1.createTexture();
        gl1.bindTexture(gl1.TEXTURE_2D, t1);
        gl1.compressedTexImage2D(gl1.TEXTURE_2D, 0, 0x9274, 4, 4, 0, ETC2_RED);
        const w1Unenabled = gl1.getError();
        // WebGL 1 rejects PBO numeric overload with TypeError
        const w1PboTypeErr = thrown(() => gl1.compressedTexImage2D(gl1.TEXTURE_2D, 0, 0x9274, 4, 4, 0, 8, 0));
        return {
          absent: [typeof gl1.compressedTexImage3D, typeof gl1.compressedTexSubImage3D],
          present: [typeof gl1.compressedTexImage2D, typeof gl1.compressedTexSubImage2D],
          w1Unenabled,
          w1PboTypeErr,
          refused: [
            thrown(() => (native.compressedTexImage3D || gl.compressedTexImage3D).apply(native1, [gl.TEXTURE_2D_ARRAY, 0, 0x9274, 4, 4, 1, 0, ETC2_RED])),
            thrown(() => (native.compressedTexSubImage3D || gl.compressedTexSubImage3D).apply(native1, [gl.TEXTURE_2D_ARRAY, 0, 0, 0, 0, 4, 4, 1, 0x9274, ETC2_RED])),
          ],
        };
        """, ["absent": ["undefined", "undefined"], "present": ["function", "function"],
              "w1Unenabled": invalidEnum, "w1PboTypeErr": "TypeError",
              "refused": ["TypeError", "TypeError"]])
        withExtendedLifetime((other, otherHost, otherCtx)) {}
    }
}
#endif
