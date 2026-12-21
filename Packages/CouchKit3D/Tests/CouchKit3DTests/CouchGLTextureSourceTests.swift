import XCTest
import JavaScriptCore
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import CouchGLShim
#if canImport(UIKit) && canImport(CanvasNative)
import UIKit
import CouchKit
@testable import CouchKit3D
#endif

private let RGBA: UInt32 = 0x1908, RGB: UInt32 = 0x1907, RED: UInt32 = 0x1903, ALPHA: UInt32 = 0x1906
private let LUMINANCE_ALPHA: UInt32 = 0x190A, RGBA_INTEGER: UInt32 = 0x8D99
private let UBYTE: UInt32 = 0x1401, FLOAT: UInt32 = 0x1406, HALF: UInt32 = 0x140B
private let US_4444: UInt32 = 0x8033, US_5551: UInt32 = 0x8034, US_565: UInt32 = 0x8363, UI_2_10_10_10: UInt32 = 0x8368

/// Texture uploads from images, canvases, ImageBitmaps and ImageData, and the pixel-store unpack state the shim
/// applies itself (CanvasNative 3.0.23 forwards only UNPACK_ALIGNMENT). The layout and conversion helpers run
/// everywhere; the CanvasNative-backed uploads run on a tvOS / iOS Simulator or device.
final class CouchGLTextureSourceTests: XCTestCase {
    private func layout(_ format: UInt32, _ type: UInt32, _ w: Int32, _ h: Int32, _ d: Int32, threeD: Bool = false,
                        alignment: Int32 = 4, rowLength: Int32 = 0, imageHeight: Int32 = 0, skipPixels: Int32 = 0,
                        skipRows: Int32 = 0, skipImages: Int32 = 0) -> CouchGLUnpackLayout? {
        var params = CouchGLUnpackParams(alignment: alignment, rowLength: rowLength, imageHeight: imageHeight,
                                         skipPixels: skipPixels, skipRows: skipRows, skipImages: skipImages)
        var out = CouchGLUnpackLayout()
        return couch_gl_unpack_layout(format, type, w, h, d, &params, threeD, &out) ? out : nil
    }

    func testUnpackLayoutAppliesRowLengthSkipsAndImageHeight() throws {
        // A 2x2 RGBA box inside 6-pixel rows, 2 pixels and 1 row in: 1 skipped row + 2 skipped pixels, then
        // one full row, then the last row's 2 pixels.
        let a = try XCTUnwrap(layout(RGBA, UBYTE, 2, 2, 1, rowLength: 6, skipPixels: 2, skipRows: 1))
        XCTAssertEqual(a.rowStride, 24)
        XCTAssertEqual(a.firstByte, 24 + 8)
        XCTAssertEqual(a.byteLength, 32 + 24 + 8)

        // RED / UNSIGNED_BYTE rows of 3 padded to 4; 3D: 2 images of IMAGE_HEIGHT 3 rows, 1 image skipped.
        let b = try XCTUnwrap(layout(RED, UBYTE, 3, 2, 2, threeD: true, imageHeight: 3, skipImages: 1))
        XCTAssertEqual(b.rowStride, 4)
        XCTAssertEqual(b.imageStride, 12)
        XCTAssertEqual(b.firstByte, 12)
        XCTAssertEqual(b.byteLength, 12 + 12 + 4 + 3)

        // 2D uploads ignore IMAGE_HEIGHT and SKIP_IMAGES, as GL does.
        let c = try XCTUnwrap(layout(RGBA, UBYTE, 2, 2, 1, imageHeight: 9, skipImages: 3))
        XCTAssertEqual(c.firstByte, 0)
        XCTAssertEqual(c.byteLength, 16)

        XCTAssertEqual(layout(RGBA, UBYTE, 0, 5, 1, skipRows: 2)?.byteLength, 0, "an empty box reads nothing")
        XCTAssertNil(layout(RGBA, UBYTE, 2, 2, 1, skipPixels: -1), "negative parameters")
        XCTAssertNil(layout(RGBA, 0x1234, 1, 1, 1), "unknown type")
        XCTAssertNil(layout(RGBA, FLOAT, Int32.max, Int32.max, Int32.max, threeD: true), "overflow is rejected, not wrapped")
        XCTAssertNil(layout(RGBA, FLOAT, 1, 1, 1, threeD: true, imageHeight: Int32.max, skipImages: Int32.max),
                     "skipped bytes overflowing is rejected too")
    }

    func testRepackDropsSkipsAndRowPaddingAndFlips() throws {
        // 4x3 RGBA source, numbered pixels; box 2x2 at (1, 1).
        let src: [UInt8] = (0..<(4 * 3)).flatMap { (i: Int) -> [UInt8] in [UInt8(i), UInt8(i), UInt8(i), 255] }
        let l = try XCTUnwrap(layout(RGBA, UBYTE, 2, 2, 1, rowLength: 4, skipPixels: 1, skipRows: 1))
        var dst = [UInt8](repeating: 0, count: 16)
        couch_gl_unpack_repack(src, [l], 2, 2, 1, 4, false, &dst)
        XCTAssertEqual(stride(from: 0, to: 16, by: 4).map { dst[$0] }, [5, 6, 9, 10])
        couch_gl_unpack_repack(src, [l], 2, 2, 1, 4, true, &dst)
        XCTAssertEqual(stride(from: 0, to: 16, by: 4).map { dst[$0] }, [9, 10, 5, 6], "flipped rows")

        // RGB rows of 1 pixel pad to 4 bytes at alignment 4, in the source and in the output.
        let rgb: [UInt8] = [1, 2, 3, 0, 4, 5, 6]
        let r = try XCTUnwrap(layout(RGB, UBYTE, 1, 2, 1))
        XCTAssertEqual(r.byteLength, 7)
        var out = [UInt8](repeating: 9, count: 8)
        couch_gl_unpack_repack(rgb, [r], 1, 2, 1, 4, true, &out)
        XCTAssertEqual(Array(out[0..<3]), [4, 5, 6])
        XCTAssertEqual(Array(out[4..<7]), [1, 2, 3])

        // An empty box (with skips, so the layout is not all zeros) reads and writes nothing.
        let empty = try XCTUnwrap(layout(RGBA, UBYTE, 0, 2, 1, rowLength: 10, skipRows: 5))
        XCTAssertEqual(empty.byteLength, 0)
        couch_gl_unpack_repack(nil, [empty], 0, 2, 1, 4, true, nil)
    }

    private func convert(_ src: [UInt8], width: Int32, rows: Int32, srcPremultiplied: Bool = false, _ format: UInt32,
                         _ type: UInt32, premultiply: Bool = false, flipY: Bool = false, alignment: Int32 = 1) -> [UInt8]? {
        let size = couch_gl_image_texel_size(format, type)
        guard size > 0 else { return nil }
        let rowBytes = Int(width) * size, stride = (rowBytes + Int(alignment) - 1) / Int(alignment) * Int(alignment)
        var dst = [UInt8](repeating: 0xEE, count: stride * Int(rows))
        guard couch_gl_convert_rgba8(src, Int(width) * 4, width, rows, srcPremultiplied, format, type, premultiply, flipY,
                                     alignment, &dst) else { return nil }
        return dst
    }

    func testConvertAppliesAlphaFlipAndFormat() throws {
        let px: [UInt8] = [200, 100, 50, 128, 10, 20, 30, 255]
        XCTAssertEqual(convert(px, width: 2, rows: 1, RGBA, UBYTE), px)
        XCTAssertEqual(convert(px, width: 2, rows: 1, RGBA, UBYTE, premultiply: true), [100, 50, 25, 128, 10, 20, 30, 255])
        XCTAssertEqual(convert([100, 50, 25, 128], width: 1, rows: 1, srcPremultiplied: true, RGBA, UBYTE),
                       [199, 100, 50, 128], "unpremultiply rounds to nearest")
        XCTAssertEqual(convert(px, width: 1, rows: 2, RGBA, UBYTE, flipY: true), [10, 20, 30, 255, 200, 100, 50, 128])
        XCTAssertEqual(convert(px, width: 2, rows: 1, RGB, UBYTE), [200, 100, 50, 10, 20, 30])
        XCTAssertEqual(convert(px, width: 2, rows: 1, RED, UBYTE), [200, 10])
        XCTAssertEqual(convert(px, width: 2, rows: 1, LUMINANCE_ALPHA, UBYTE), [200, 128, 10, 255], "luminance is red")
        XCTAssertEqual(convert(px, width: 2, rows: 1, ALPHA, UBYTE), [128, 255])
        XCTAssertEqual(convert(px, width: 2, rows: 1, RGBA_INTEGER, UBYTE), px)

        // Rows of one RGB texel padded to the alignment.
        let padded = try XCTUnwrap(convert(px, width: 1, rows: 2, RGB, UBYTE, alignment: 4))
        XCTAssertEqual(Array(padded[0..<3]), [200, 100, 50])
        XCTAssertEqual(Array(padded[4..<7]), [10, 20, 30])

        func u16(_ b: [UInt8]?) -> [UInt16] { stride(from: 0, to: b?.count ?? 0, by: 2).map { UInt16(b![$0]) | UInt16(b![$0 + 1]) << 8 } }
        XCTAssertEqual(u16(convert([255, 0, 255, 255], width: 1, rows: 1, RGB, US_565)), [0xF81F])
        XCTAssertEqual(u16(convert([0xF0, 0x80, 0x10, 0xFF], width: 1, rows: 1, RGBA, US_4444)), [0xF81F])
        XCTAssertEqual(u16(convert([255, 0, 255, 128], width: 1, rows: 1, RGBA, US_5551)), [0xF83F])
        XCTAssertEqual(u16(convert([255, 0, 128, 255], width: 1, rows: 1, RGBA, HALF)), [0x3C00, 0, 0x3804, 0x3C00])

        let f = try XCTUnwrap(convert([255, 0, 51, 255], width: 1, rows: 1, RED, FLOAT))
        XCTAssertEqual(f.withUnsafeBytes { $0.load(as: Float.self) }, 1.0)
        let g = try XCTUnwrap(convert([51, 0, 0, 255], width: 1, rows: 1, RG, FLOAT))
        XCTAssertEqual(g.withUnsafeBytes { $0.load(as: Float.self) }, 0.2, accuracy: 1e-7)

        let packed = try XCTUnwrap(convert([255, 0, 255, 255], width: 1, rows: 1, RGBA, UI_2_10_10_10))
        XCTAssertEqual(packed.withUnsafeBytes { $0.load(as: UInt32.self) }, 0x3FF | (0x3FF << 20) | (3 << 30))

        XCTAssertNil(convert(px, width: 1, rows: 1, RGBA, 0x8C3B), "packed float formats are not converted")
        XCTAssertTrue(couch_gl_convert_rgba8(nil, 0, 0, 3, false, RGBA, UBYTE, false, true, 4, nil), "an empty box touches nothing")
        XCTAssertNil(convert(px, width: 1, rows: 1, RGB, US_4444), "4_4_4_4 needs RGBA")
        XCTAssertNil(convert(px, width: 1, rows: 1, RGBA_INTEGER, FLOAT), "integer formats take UNSIGNED_BYTE only")
        XCTAssertEqual(couch_gl_image_texel_size(0x1902, 0x1405), 0, "depth formats are not image targets")
    }
}

private let RG: UInt32 = 0x8227

/// A PNG data URL of straight RGBA8 `pixels` (top row first) tagged with `space`.
func couchPNGDataURL(width: Int, height: Int, pixels: [UInt8], space: CGColorSpace) throws -> String {
    let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
    let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                      provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    let out = NSMutableData()
    let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, nil)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    return "data:image/png;base64," + (out as Data).base64EncodedString()
}

#if canImport(UIKit) && canImport(CanvasNative)
/// The uploads against CanvasNative's real GL context, through `Couch3DSurface` (and its JS command batch) with
/// the CouchKit canvas engine and shim installed, as a game sees them. Texels are read back through a framebuffer.
@MainActor
final class CouchGLTextureSourceNativeTests: XCTestCase {
    private var surface: Couch3DSurface!
    private var host: UIView!
    private var ctx: JSContext!
    private var engine: CouchCanvasEngine!
    private var exceptions: [String] = []

    // 2x2: red, green / blue, white (opaque).
    private let quad: [UInt8] = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255]

    private func makeGL(_ version: Couch3DSurfaceConfig.Version) throws {
        surface = Couch3DSurface(config: Couch3DSurfaceConfig(version: version, antialias: false))
        host = UIView(frame: CGRect(x: 0, y: 0, width: 64, height: 64))
        surface.mount(in: host)
        ctx = JSContext()!
        exceptions = []
        ctx.exceptionHandler = { [weak self] _, exc in self?.exceptions.append(exc?.toString() ?? "unknown") }
        engine = CouchCanvasEngine(prefersIOSurface: false)
        engine.install(into: ctx)
        ctx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        surface.install(into: ctx)
        try XCTSkipIf(surface.activeVersion != version, "CanvasNative could not create a \(version.contextType) context here")
        XCTAssertEqual(exceptions, [])
        let url = try couchPNGDataURL(width: 2, height: 2, pixels: quad, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)))
        js("""
        var quadPNG = '\(url)';
        var QUAD = [\(quad.map(String.init).joined(separator: ","))];
        function drainErrors() { while (gl.getError() !== gl.NO_ERROR) {} }
        function errors() { const out = []; for (let e = gl.getError(); e !== gl.NO_ERROR; e = gl.getError()) out.push(e); return out; }
        function newTexture(w, h) {
          const t = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, t);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
          if (w) gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(w * h * 4));
          return t;
        }
        var readFB = gl.createFramebuffer();
        function texels(t, w, h) {
          gl.bindFramebuffer(gl.FRAMEBUFFER, readFB);
          gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t, 0);
          const out = new Uint8Array(w * h * 4);
          gl.readPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, out);
          gl.bindFramebuffer(gl.FRAMEBUFFER, null);
          gl.bindTexture(gl.TEXTURE_2D, t);
          return Array.from(out);
        }
        // Rows come back bottom-up from readPixels but texture row 0 is the first uploaded row: both start at y = 0.
        function quadCanvas() {
          const c = document.createElement('canvas'); c.width = 2; c.height = 2;
          const d = c.getContext('2d').createImageData(2, 2); d.data.set(QUAD); c.getContext('2d').putImageData(d, 0, 0);
          return c;
        }
        function quadImage() { const i = new Image(); i.src = quadPNG; return i; }
        // Samples the centre of each of a 1x1xdepth 3D texture's images by drawing into a 1x1 renderbuffer.
        function sample3D(tex, depth) {
          if (!globalThis.__vol) {
            const fb = gl.createFramebuffer(), rb = gl.createRenderbuffer();
            gl.bindRenderbuffer(gl.RENDERBUFFER, rb);
            gl.renderbufferStorage(gl.RENDERBUFFER, gl.RGBA8, 1, 1);
            gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
            gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.RENDERBUFFER, rb);
            const compile = (type, src) => { const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s); return s; };
            const p = gl.createProgram();
            gl.attachShader(p, compile(gl.VERTEX_SHADER, '#version 300 es\\nvoid main() { vec2 v[3] = vec2[3](vec2(-1.0,-1.0), vec2(3.0,-1.0), vec2(-1.0,3.0)); gl_Position = vec4(v[gl_VertexID], 0.0, 1.0); }'));
            gl.attachShader(p, compile(gl.FRAGMENT_SHADER, '#version 300 es\\nprecision highp float; precision highp sampler3D; uniform sampler3D vol; uniform float z; out vec4 c; void main() { c = texture(vol, vec3(0.5, 0.5, z)); }'));
            gl.linkProgram(p);
            globalThis.__vol = { fb, p, vao: gl.createVertexArray() };
          }
          const v = globalThis.__vol;
          gl.bindFramebuffer(gl.FRAMEBUFFER, v.fb);
          gl.useProgram(v.p);
          gl.uniform1i(gl.getUniformLocation(v.p, 'vol'), 0);
          gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_3D, tex);
          for (const pn of [gl.TEXTURE_MIN_FILTER, gl.TEXTURE_MAG_FILTER]) gl.texParameteri(gl.TEXTURE_3D, pn, gl.NEAREST);
          gl.viewport(0, 0, 1, 1);
          gl.bindVertexArray(v.vao);
          const out = [];
          for (let z = 0; z < depth; z++) {
            gl.uniform1f(gl.getUniformLocation(v.p, 'z'), (z + 0.5) / depth);
            gl.drawArrays(gl.TRIANGLES, 0, 3);
            const px = new Uint8Array(4); gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px); out.push(Array.from(px));
          }
          gl.bindVertexArray(null);
          gl.bindFramebuffer(gl.FRAMEBUFFER, null);
          return out;
        }
        """)
    }

    override func tearDown() {
        XCTAssertEqual(exceptions, [], "Unexpected JS exceptions")
        surface = nil
        host = nil
        ctx = nil
        engine = nil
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

    private var quadJSON: String { "[" + quad.map(String.init).joined(separator: ",") + "]" }

    // MARK: - Each source kind

    private func checkEachSourceKind() {
        js("var bitmap; createImageBitmap(quadCanvas()).then(b => { bitmap = b; });")
        let result = json("""
        drainErrors();
        const sources = {
          imageData: (() => { const d = quadCanvas().getContext('2d').createImageData(2, 2); d.data.set(QUAD); return d; })(),
          image: quadImage(), canvas: quadCanvas(), bitmap, handle: CouchKit.loadImage(quadPNG),
        };
        const out = {};
        for (const k in sources) {
          const t = newTexture();
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, sources[k]);
          out[k] = { err: errors(), px: texels(t, 2, 2) };
          // The 7-argument texSubImage2D into a bigger texture.
          const big = newTexture(3, 3);
          gl.texSubImage2D(gl.TEXTURE_2D, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, sources[k]);
          out[k].subErr = errors();
          out[k].sub = texels(big, 3, 3);
        }
        return out;
        """)
        let sub = "[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,255,0,0,255,0,255,0,255,0,0,0,0,0,0,255,255,255,255,255,255]"
        for kind in ["imageData", "image", "canvas", "bitmap", "handle"] {
            XCTAssertTrue(result.contains("\"\(kind)\":{\"err\":[],\"px\":\(quadJSON),\"subErr\":[],\"sub\":\(sub)}"),
                          "\(kind): \(result)")
        }
    }

    func testEachSourceKindUploadsItsTexelsOnWebGL2() throws {
        try makeGL(.webgl2)
        checkEachSourceKind()
    }

    func testEachSourceKindUploadsItsTexelsOnWebGL1() throws {
        try makeGL(.webgl1)
        checkEachSourceKind()
    }

    func testFormatConversionsReachTheGPU() throws {
        try makeGL(.webgl2)
        let result = json("""
        drainErrors();
        const up = (ifmt, fmt, type) => {
          const t = newTexture();
          gl.texImage2D(gl.TEXTURE_2D, 0, ifmt, fmt, type, quadCanvas());
          return { err: errors(), px: texels(t, 2, 2) };
        };
        return { rgb: up(gl.RGB8, gl.RGB, gl.UNSIGNED_BYTE), red: up(gl.R8, gl.RED, gl.UNSIGNED_BYTE),
                 rg: up(gl.RG8, gl.RG, gl.UNSIGNED_BYTE), r565: up(gl.RGB565, gl.RGB, gl.UNSIGNED_SHORT_5_6_5),
                 srgb: up(gl.SRGB8_ALPHA8, gl.RGBA, gl.UNSIGNED_BYTE) };
        """)
        XCTAssertTrue(result.contains("\"rgb\":{\"err\":[],\"px\":\(quadJSON)}"), result)
        XCTAssertTrue(result.contains("\"red\":{\"err\":[],\"px\":[255,0,0,255,0,0,0,255,0,0,0,255,255,0,0,255]}"), result)
        XCTAssertTrue(result.contains("\"rg\":{\"err\":[],\"px\":[255,0,0,255,0,255,0,255,0,0,0,255,255,255,0,255]}"), result)
        XCTAssertTrue(result.contains("\"r565\":{\"err\":[],\"px\":\(quadJSON)}"), result)
        XCTAssertTrue(result.contains("\"srgb\":{\"err\":[],\"px\":\(quadJSON)}"), "stored sRGB texels read back as stored: \(result)")
    }

    // MARK: - Flip, premultiply, colorspace

    func testFlipYAndPremultiplyAlpha() throws {
        try makeGL(.webgl2)
        js("""
        var half = document.createElement('canvas'); half.width = 1; half.height = 2;
        (function () { const g = half.getContext('2d'); g.fillStyle = 'rgba(255, 0, 0, 0.5)'; g.fillRect(0, 0, 1, 1);
                       g.fillStyle = '#0000ff'; g.fillRect(0, 1, 1, 1); })();
        var halfData = { width: 1, height: 2, data: new Uint8ClampedArray([200, 100, 50, 128, 0, 0, 255, 255]) };
        var flatBitmap, premulBitmap;
        createImageBitmap(half).then(b => { flatBitmap = b; });
        createImageBitmap(half, { premultiplyAlpha: 'premultiply' }).then(b => { premulBitmap = b; });
        """)
        let result = json("""
        drainErrors();
        const up = (src, flip, premul) => {
          gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, flip); gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, premul);
          const t = newTexture();
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, src);
          const px = texels(t, 1, 2);
          gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false); gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
          return px;
        };
        const flags = (() => { gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, 2); gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
          const f = [gl.getParameter(gl.UNPACK_FLIP_Y_WEBGL), gl.getParameter(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL)];
          gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, 0); gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, 0); return f; })();
        // A typed array flips too (2D), premultiply is left to the data.
        const typed = (() => { gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true); const t = newTexture();
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([1, 2, 3, 4, 5, 6, 7, 8]));
          gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false); return texels(t, 1, 2); })();
        return {
          canvas: up(half, false, false), canvasFlip: up(half, true, false), canvasPremul: up(half, false, true),
          data: up(halfData, false, false), dataPremul: up(halfData, false, true), dataFlipPremul: up(halfData, true, true),
          bitmapIgnoresUnpack: up(flatBitmap, true, true), bitmapPremul: up(premulBitmap, false, false),
          flags, typed, err: errors(),
        };
        """)
        let expected = [
            "\"canvas\":[255,0,0,128,0,0,255,255]",
            "\"canvasFlip\":[0,0,255,255,255,0,0,128]",
            "\"canvasPremul\":[128,0,0,128,0,0,255,255]",
            "\"data\":[200,100,50,128,0,0,255,255]",
            "\"dataPremul\":[100,50,25,128,0,0,255,255]",
            "\"dataFlipPremul\":[0,0,255,255,100,50,25,128]",
            "\"bitmapIgnoresUnpack\":[255,0,0,128,0,0,255,255]",
            "\"bitmapPremul\":[128,0,0,128,0,0,255,255]",
            "\"flags\":[true,true]",
            "\"typed\":[5,6,7,8,1,2,3,4]",
            "\"err\":[]",
        ]
        for e in expected { XCTAssertTrue(result.contains(e), "\(e) in \(result)") }
    }

    func testColorspaceConversionNoneKeepsEncodedValues() throws {
        try makeGL(.webgl2)
        let px: [UInt8] = [200, 60, 30, 255]
        let p3 = try couchPNGDataURL(width: 1, height: 1, pixels: px, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3)))
        js("var p3Image = new Image(); p3Image.src = '\(p3)';")
        let result = json("""
        drainErrors();
        const up = (mode) => {
          gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, mode);
          const t = newTexture();
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, p3Image);
          return texels(t, 1, 1);
        };
        const none = up(gl.NONE), converted = up(gl.BROWSER_DEFAULT_WEBGL);
        gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, 7);
        const bad = errors();
        return { none, differs: JSON.stringify(none) !== JSON.stringify(converted), bad,
                 param: gl.getParameter(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL) };
        """)
        XCTAssertTrue(result.contains("\"none\":[200,60,30,255]"), result)
        XCTAssertTrue(result.contains("\"differs\":true"), result)
        XCTAssertTrue(result.contains("\"bad\":[1281]"), result)
        XCTAssertTrue(result.contains("\"param\":37444"), "an invalid value leaves the setting alone: \(result)")
    }

    // MARK: - Row length and skips

    func testRowLengthAndSkipsSelectAPartialUpdate() throws {
        try makeGL(.webgl2)
        let result = json("""
        drainErrors();
        // A 6x4 RGBA image whose texel at (x, y) is [x, y, 7, 255]; update the 2x2 at texture (1, 1) from image (2, 1).
        const W = 6, H = 4, src = new Uint8Array(W * H * 4);
        for (let y = 0; y < H; y++) for (let x = 0; x < W; x++) src.set([x, y, 7, 255], (y * W + x) * 4);
        const t = newTexture(4, 4), img = newTexture(1, 1);
        gl.bindTexture(gl.TEXTURE_2D, t);
        gl.pixelStorei(gl.UNPACK_ROW_LENGTH, W); gl.pixelStorei(gl.UNPACK_SKIP_PIXELS, 2); gl.pixelStorei(gl.UNPACK_SKIP_ROWS, 1);
        const params = [gl.getParameter(gl.UNPACK_ROW_LENGTH), gl.getParameter(gl.UNPACK_SKIP_PIXELS), gl.getParameter(gl.UNPACK_SKIP_ROWS)];
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 1, 1, 2, 2, gl.RGBA, gl.UNSIGNED_BYTE, src);
        const err = errors();
        // Exactly enough bytes (the last row stops at its last texel), then one byte short.
        const exact = (() => { gl.texSubImage2D(gl.TEXTURE_2D, 0, 1, 1, 2, 2, gl.RGBA, gl.UNSIGNED_BYTE, src.subarray(0, (2 * W + 4) * 4)); return errors(); })();
        const short = (() => { gl.texSubImage2D(gl.TEXTURE_2D, 0, 1, 1, 2, 2, gl.RGBA, gl.UNSIGNED_BYTE, src.subarray(0, (2 * W + 4) * 4 - 1)); return errors(); })();
        const tooWide = (() => { gl.pixelStorei(gl.UNPACK_SKIP_PIXELS, 5); gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 2, 1, gl.RGBA, gl.UNSIGNED_BYTE, src); return errors(); })();
        // Image sources: SKIP_PIXELS / SKIP_ROWS pick the box's origin; ROW_LENGTH does not apply.
        gl.pixelStorei(gl.UNPACK_SKIP_PIXELS, 1);
        gl.bindTexture(gl.TEXTURE_2D, img);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, quadCanvas());
        const imageErr = errors();
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 2, 1, gl.RGBA, gl.UNSIGNED_BYTE, quadCanvas());
        const imageOutside = errors();
        for (const p of [gl.UNPACK_ROW_LENGTH, gl.UNPACK_SKIP_PIXELS, gl.UNPACK_SKIP_ROWS]) gl.pixelStorei(p, 0);
        const imagePx = texels(img, 1, 1);
        return { params, err, exact, short, tooWide, imageErr, imagePx, imageOutside, px: texels(t, 4, 4) };
        """)
        let o = "0,0,0,0"
        let expectedTexels = "[\(o),\(o),\(o),\(o),\(o),2,1,7,255,3,1,7,255,\(o),\(o),2,2,7,255,3,2,7,255,\(o),\(o),\(o),\(o),\(o)]"
        let expected = [
            "\"params\":[6,2,1]", "\"err\":[]", "\"exact\":[]", "\"short\":[1282]", "\"tooWide\":[1282]",
            "\"imageErr\":[]", "\"imagePx\":[255,255,255,255]", "\"imageOutside\":[1282]", "\"px\":\(expectedTexels)",
        ]
        for e in expected { XCTAssertTrue(result.contains(e), "\(e) in \(result)") }
    }

    /// With UNPACK_FLIP_Y the source is flipped first, then the skips and IMAGE_HEIGHT slicing apply (Chromium).
    func testFlipYAppliesBeforeTheSubRectangle() throws {
        try makeGL(.webgl2)
        let result = json("""
        drainErrors();
        const column = (colors) => { const c = document.createElement('canvas'); c.width = 1; c.height = colors.length;
          const g = c.getContext('2d'); colors.forEach((s, y) => { g.fillStyle = s; g.fillRect(0, y, 1, 1); }); return c; };
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
        const t = newTexture();
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, column(['#ff0000', '#00ff00', '#0000ff', '#ffffff']));
        const twoD = texels(t, 1, 2);
        gl.pixelStorei(gl.UNPACK_SKIP_ROWS, 1);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, column(['#ff0000', '#00ff00', '#0000ff', '#ffffff']));
        const skipped = texels(t, 1, 2);
        gl.pixelStorei(gl.UNPACK_SKIP_ROWS, 0);
        // 3D: [R, G, K, B, W] flipped is [W, B, K, G, R]; images IMAGE_HEIGHT = 3 rows apart start with W and G.
        const vol = gl.createTexture(); gl.bindTexture(gl.TEXTURE_3D, vol);
        gl.pixelStorei(gl.UNPACK_IMAGE_HEIGHT, 3);
        gl.texImage3D(gl.TEXTURE_3D, 0, gl.RGBA8, 1, 1, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, column(['#ff0000', '#00ff00', '#000000', '#0000ff', '#ffffff']));
        gl.pixelStorei(gl.UNPACK_IMAGE_HEIGHT, 0);
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
        const layers = sample3D(vol, 2);
        return { twoD, skipped, layers, err: errors() };
        """)
        XCTAssertTrue(result.contains("\"twoD\":[255,255,255,255,0,0,255,255]"), "flipped [R,G,B,W], first 2 rows: \(result)")
        XCTAssertTrue(result.contains("\"skipped\":[0,0,255,255,0,255,0,255]"), result)
        XCTAssertTrue(result.contains("\"layers\":[[255,255,255,255],[0,255,0,255]]"), result)
        XCTAssertTrue(result.contains("\"err\":[]"), result)
    }

    /// texImage3D / texSubImage3D from an image: the source is cut into images `height` (or IMAGE_HEIGHT) rows apart.
    func testImageSource3DUploadSlicesTheSource() throws {
        try makeGL(.webgl2)
        let result = json("""
        drainErrors();
        // 1 wide, 5 tall: red, green, (gap), blue, white.
        const c = document.createElement('canvas'); c.width = 1; c.height = 5;
        const g = c.getContext('2d');
        ['#ff0000', '#00ff00', '#000000', '#0000ff', '#ffffff'].forEach((s, y) => { g.fillStyle = s; g.fillRect(0, y, 1, 1); });
        const tex = gl.createTexture();
        gl.bindTexture(gl.TEXTURE_3D, tex);
        gl.texImage3D(gl.TEXTURE_3D, 0, gl.RGBA8, 1, 1, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, c);  // images: rows 0, 1
        gl.pixelStorei(gl.UNPACK_IMAGE_HEIGHT, 3);
        gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 1, 1, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, c);   // image 1: row 0 (red)
        gl.pixelStorei(gl.UNPACK_SKIP_IMAGES, 1);
        gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 1, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, c);   // image 0: row 3 (blue)
        const uploadErr = errors();
        gl.pixelStorei(gl.UNPACK_SKIP_IMAGES, 2);
        gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 1, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, c);   // row 6: outside
        const outside = errors();
        gl.pixelStorei(gl.UNPACK_SKIP_IMAGES, 0); gl.pixelStorei(gl.UNPACK_SKIP_ROWS, 3);
        gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 1, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, c);   // skipRows + h > IMAGE_HEIGHT
        const rowsPastImage = errors();
        gl.pixelStorei(gl.UNPACK_SKIP_ROWS, 0); gl.pixelStorei(gl.UNPACK_IMAGE_HEIGHT, 0);
        for (const p of [gl.TEXTURE_MIN_FILTER, gl.TEXTURE_MAG_FILTER]) gl.texParameteri(gl.TEXTURE_3D, p, gl.NEAREST);

        const fb = gl.createFramebuffer(), rb = gl.createRenderbuffer();
        gl.bindRenderbuffer(gl.RENDERBUFFER, rb);
        gl.renderbufferStorage(gl.RENDERBUFFER, gl.RGBA8, 1, 1);
        gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
        gl.framebufferRenderbuffer(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.RENDERBUFFER, rb);
        const compile = (type, src) => { const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s); return s; };
        const p = gl.createProgram();
        gl.attachShader(p, compile(gl.VERTEX_SHADER, '#version 300 es\\nvoid main() { vec2 v[3] = vec2[3](vec2(-1.0,-1.0), vec2(3.0,-1.0), vec2(-1.0,3.0)); gl_Position = vec4(v[gl_VertexID], 0.0, 1.0); }'));
        gl.attachShader(p, compile(gl.FRAGMENT_SHADER, '#version 300 es\\nprecision highp float; precision highp sampler3D; uniform sampler3D vol; uniform float z; out vec4 c; void main() { c = texture(vol, vec3(0.5, 0.5, z)); }'));
        gl.linkProgram(p); gl.useProgram(p);
        gl.uniform1i(gl.getUniformLocation(p, 'vol'), 0);
        gl.activeTexture(gl.TEXTURE0); gl.bindTexture(gl.TEXTURE_3D, tex);
        gl.viewport(0, 0, 1, 1);
        gl.bindVertexArray(gl.createVertexArray());
        const samples = [];
        for (let z = 0; z < 2; z++) {
          gl.uniform1f(gl.getUniformLocation(p, 'z'), (z + 0.5) / 2);
          gl.drawArrays(gl.TRIANGLES, 0, 3);
          const px = new Uint8Array(4); gl.readPixels(0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px); samples.push(Array.from(px));
        }
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        return { uploadErr, outside, rowsPastImage, samples, drawErr: errors() };
        """)
        let expected = [
            "\"uploadErr\":[]", "\"outside\":[1282]", "\"rowsPastImage\":[1282]",
            "\"samples\":[[0,0,255,255],[255,0,0,255]]", "\"drawErr\":[]",
        ]
        for e in expected { XCTAssertTrue(result.contains(e), "\(e) in \(result)") }
    }

    // MARK: - Errors

    func testErrorPathsUseTheSpecCodes() throws {
        try makeGL(.webgl2)
        let result = json("""
        drainErrors();
        const typeError = (f) => { try { f(); return 'none'; } catch (e) { return e.constructor.name; } };
        const t = newTexture(2, 2);
        const out = {
          notASource: typeError(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, {})),
          nullSource: typeError(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, null)),
          context2d: typeError(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, quadCanvas().getContext('2d'))),
          webglCanvas: typeError(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, gl.canvas)),
          typedSixArg: typeError(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4))),
          arity7: typeError(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA)),
          arity8: typeError(() => gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE)),
          arity3D: typeError(() => gl.texImage3D(gl.TEXTURE_3D, 0, gl.RGBA8, 1, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE)),
          thrown: (() => { try { gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, { get getContext() { throw new Error('boom'); } }); } catch (e) { return e.message; } })(),
          afterTypeErrors: errors(),
        };
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, new Image());
        out.unloaded = errors();
        createImageBitmap(quadCanvas()).then(b => { globalThis.closedBitmap = b; });
        out.badType = (() => { gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, 0x1234, quadCanvas()); return errors(); })();
        out.unconvertible = (() => { gl.texImage2D(gl.TEXTURE_2D, 0, gl.R11F_G11F_B10F, gl.RGB, gl.UNSIGNED_INT_10F_11F_11F_REV, quadCanvas()); return errors(); })();
        out.subNull = (() => { gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, null); return errors(); })();
        out.negative = (() => { gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, -1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, quadCanvas()); return errors(); })();
        out.badParam = (() => { gl.pixelStorei(gl.UNPACK_ROW_LENGTH, -1); return [errors(), gl.getParameter(gl.UNPACK_ROW_LENGTH)]; })();
        // 3D ArrayBufferView uploads reject FLIP_Y / PREMULTIPLY; PBO uploads reject them and the row parameters.
        const t3 = gl.createTexture(); gl.bindTexture(gl.TEXTURE_3D, t3); gl.texStorage3D(gl.TEXTURE_3D, 1, gl.RGBA8, 1, 1, 1);
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
        gl.texSubImage3D(gl.TEXTURE_3D, 0, 0, 0, 0, 1, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4));
        out.flip3D = errors();
        const pbo = gl.createBuffer(); gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, pbo);
        gl.bufferData(gl.PIXEL_UNPACK_BUFFER, new Uint8Array(64), gl.STATIC_DRAW);
        gl.bindTexture(gl.TEXTURE_2D, t);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, 0);
        out.pboFlip = errors();
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
        gl.pixelStorei(gl.UNPACK_ROW_LENGTH, 4);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, 0);
        out.pboRowLength = errors();
        gl.pixelStorei(gl.UNPACK_ROW_LENGTH, 0);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, 0);
        out.pboOk = errors();
        // While a PIXEL_UNPACK_BUFFER is bound, client-memory, null and image uploads are INVALID_OPERATION.
        out.pboBound = [];
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4));
        out.pboBound.push(errors());
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
        out.pboBound.push(errors());
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, quadCanvas());
        out.pboBound.push(errors());
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, null);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, 16);
        out.offsetWithoutPBO = errors();
        // CanvasNative binds a buffer used as ELEMENT_ARRAY_BUFFER to PIXEL_UNPACK_BUFFER too (GLES has no WebGL 2 §5.1
        // exclusivity), so the shim's tracked binding matches GL: the offset upload reads the empty buffer, not client memory.
        const ebo = gl.createBuffer(); gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, ebo);
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, ebo);
        const bound = gl.getParameter(gl.PIXEL_UNPACK_BUFFER_BINDING) !== null;
        errors();
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, 64);
        const offsetErr = errors();
        out.exclusiveTarget = bound ? 'bound' : JSON.stringify(offsetErr);
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, null); gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, null);
        // Deleting the bound PIXEL_UNPACK_BUFFER unbinds it: a typed-array upload works again.
        const doomed = gl.createBuffer(); gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, doomed); gl.deleteBuffer(doomed);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4));
        out.afterDelete = errors();
        out.bareArrayBuffer = typeError(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new ArrayBuffer(4)));
        out.sourceWithOffset = typeError(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 2, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, quadCanvas(), 1));
        // 2D typed arrays follow the same WebGL 2 client-data rules as texSubImage3D.
        const up2D = (src, off) => { gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, src, off); return errors(); };
        out.typed2D = [up2D(new Float32Array(4)), up2D(new DataView(new ArrayBuffer(4))), up2D(new Uint8Array(4), 1),
                       up2D(new Uint8Array(8), 4), up2D(new Uint8Array(4), -1)];
        out.numberWithOffset = typeError(() => gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, 0, 0));
        // An empty box with flip / skips set uploads nothing and reads nothing.
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true); gl.pixelStorei(gl.UNPACK_SKIP_ROWS, 5); gl.pixelStorei(gl.UNPACK_ROW_LENGTH, 10);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 0, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(0));
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false); gl.pixelStorei(gl.UNPACK_SKIP_ROWS, 0); gl.pixelStorei(gl.UNPACK_ROW_LENGTH, 0);
        out.emptyBox = errors();
        // A GL error raised before a shim error is still reported first.
        gl.bindTexture(0x1234, t);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, new Image());
        out.order = errors();
        return out;
        """)
        js("var closedResult = (function(){ drainErrors(); gl.bindTexture(gl.TEXTURE_2D, newTexture(1, 1)); closedBitmap.close(); gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, closedBitmap); return errors(); })();")
        let expected = [
            "\"notASource\":\"TypeError\"", "\"nullSource\":\"TypeError\"", "\"context2d\":\"TypeError\"",
            "\"webglCanvas\":\"TypeError\"", "\"typedSixArg\":\"TypeError\"", "\"arity7\":\"TypeError\"",
            "\"arity8\":\"TypeError\"", "\"arity3D\":\"TypeError\"", "\"thrown\":\"boom\"", "\"afterTypeErrors\":[]",
            "\"unloaded\":[1281]", "\"badType\":[1280]", "\"unconvertible\":[1282]", "\"subNull\":[1281]",
            "\"negative\":[1281]", "\"badParam\":[[1281],0]", "\"flip3D\":[1282]", "\"pboFlip\":[1282]",
            "\"pboRowLength\":[1282]", "\"pboOk\":[]", "\"order\":[1280,1281]",
            "\"pboBound\":[[1282],[1282],[1282]]", "\"offsetWithoutPBO\":[1282]", "\"bareArrayBuffer\":\"TypeError\"",
            "\"sourceWithOffset\":\"TypeError\"", "\"emptyBox\":[]", "\"afterDelete\":[]",
            "\"typed2D\":[[1282],[1282],[1282],[],[1282]]", "\"numberWithOffset\":\"TypeError\"",
        ]
        for e in expected { XCTAssertTrue(result.contains(e), "\(e) in \(result)") }
        XCTAssertEqual(js("JSON.stringify(closedResult)").toString(), "[1281]", "a closed ImageBitmap")
        XCTAssertTrue(result.contains("\"exclusiveTarget\":\"[1282]\""), "GL bounds-checks the empty PBO: \(result)")
    }

    func testWebGL1RejectsTheWebGL2Overloads() throws {
        try makeGL(.webgl1)
        let result = json("""
        drainErrors();
        const typeError = (f) => { try { f(); return 'none'; } catch (e) { return e.constructor.name; } };
        newTexture(1, 1);
        const sized = typeError(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 2, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, quadCanvas()));
        const pbo = typeError(() => gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, 0));
        gl.pixelStorei(0x0CF2, 4);  // UNPACK_ROW_LENGTH is WebGL2-only
        const rowLength = errors();
        const up = (format, type) => { gl.texImage2D(gl.TEXTURE_2D, 0, format, format, type, quadCanvas()); return errors(); };
        return { sized, pbo, rowLength, mismatched: up(gl.RGBA, gl.UNSIGNED_SHORT_5_6_5), webgl2Only: up(0x1903, gl.UNSIGNED_BYTE),
                 ok565: up(gl.RGB, gl.UNSIGNED_SHORT_5_6_5), float: up(gl.RGBA, gl.FLOAT), halfOES: up(gl.RGBA, 0x8D61) };
        """)
        XCTAssertEqual(result, "{\"sized\":\"TypeError\",\"pbo\":\"TypeError\",\"rowLength\":[1280],\"mismatched\":[1282],"
                       + "\"webgl2Only\":[1280],\"ok565\":[],\"float\":[1280],\"halfOES\":[1280]}")
    }

    /// Embedded PNGs loaded from `blob:` URLs via both `HTMLImageElement` (`createElementNS`) and `createImageBitmap(blob)`
    /// upload exact texels to WebGL 2, including Display P3 raw colorspace preservation after `URL.revokeObjectURL`.
    func testBlobImageAndBlobImageBitmapUploadTexelsOnWebGL2() throws {
        try makeGL(.webgl2)
        let srgbURL = try couchPNGDataURL(width: 2, height: 2, pixels: quad, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)))
        let p3Px: [UInt8] = [200, 60, 30, 255]
        let p3URL = try couchPNGDataURL(width: 1, height: 1, pixels: p3Px, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3)))
        js("""
        var blobResult = null;
        (async function () {
          drainErrors();
          const srgbBlob = await (await fetch('\(srgbURL)')).blob();
          const p3Blob = await (await fetch('\(p3URL)')).blob();
          const srgbObjUrl = URL.createObjectURL(srgbBlob);
          const p3ObjUrl = URL.createObjectURL(p3Blob);

          const img = document.createElementNS('http://www.w3.org/1999/xhtml', 'img');
          img.src = srgbObjUrl;
          const p3Img = document.createElementNS('http://www.w3.org/1999/xhtml', 'img');
          p3Img.src = p3ObjUrl;
          const bmp = await createImageBitmap(srgbBlob, { premultiplyAlpha: 'none', colorSpaceConversion: 'none' });
          const p3Bmp = await createImageBitmap(p3Blob, { premultiplyAlpha: 'none', colorSpaceConversion: 'none' });

          URL.revokeObjectURL(srgbObjUrl);
          URL.revokeObjectURL(p3ObjUrl);

          const tImg = newTexture();
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, img);
          const imgPx = texels(tImg, 2, 2);

          const tBmp = newTexture();
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, bmp);
          const bmpPx = texels(tBmp, 2, 2);

          gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, gl.NONE);
          const tP3Img = newTexture();
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, p3Img);
          const p3ImgPx = texels(tP3Img, 1, 1);

          const tP3Bmp = newTexture();
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, p3Bmp);
          const p3BmpPx = texels(tP3Bmp, 1, 1);

          bmp.close();
          p3Bmp.close();
          blobResult = { imgPx, bmpPx, p3ImgPx, p3BmpPx, err: errors() };
        })();
        """)
        let result = json("return blobResult;")
        XCTAssertTrue(result.contains("\"imgPx\":\(quadJSON)"), result)
        XCTAssertTrue(result.contains("\"bmpPx\":\(quadJSON)"), result)
        XCTAssertTrue(result.contains("\"p3ImgPx\":[200,60,30,255]"), result)
        XCTAssertTrue(result.contains("\"p3BmpPx\":[200,60,30,255]"), result)
        XCTAssertTrue(result.contains("\"err\":[]"), result)
    }

    // MARK: - Three.js

    /// A TextureLoader-textured mesh renders the texture's colors. Needs a Three.js IIFE bundle (global `THREE` with
    /// WebGLRenderer, Scene, Mesh, PlaneGeometry, MeshBasicMaterial, TextureLoader, OrthographicCamera,
    /// SRGBColorSpace, NearestFilter): pass its path as COUCHKIT_THREE_BUNDLE (TEST_RUNNER_COUCHKIT_THREE_BUNDLE
    /// through xcodebuild). See Packages/CouchKit3D/README.md.
    func testThreeTextureLoaderMeshRendersTheTexture() throws {
        guard let path = ProcessInfo.processInfo.environment["COUCHKIT_THREE_BUNDLE"] else {
            throw XCTSkip("COUCHKIT_THREE_BUNDLE is not set")
        }
        try makeGL(.webgl2)
        js(try String(contentsOfFile: path, encoding: .utf8))
        js("""
        var renderer = new THREE.WebGLRenderer({ canvas: CouchKit.canvas3d, antialias: false });
        renderer.setSize(gl.drawingBufferWidth, gl.drawingBufferHeight, false);
        var scene = new THREE.Scene();
        var camera = new THREE.OrthographicCamera(-1, 1, 1, -1, 0, 2);
        var loaded = null, failed = null;
        new THREE.TextureLoader().load(quadPNG, (t) => { loaded = t; }, undefined, (e) => { failed = String(e && e.type || e); });
        """)
        let result = json("""
        if (!loaded) return { failed };
        loaded.colorSpace = THREE.SRGBColorSpace;
        loaded.magFilter = loaded.minFilter = THREE.NearestFilter;
        loaded.generateMipmaps = false;
        scene.add(new THREE.Mesh(new THREE.PlaneGeometry(2, 2), new THREE.MeshBasicMaterial({ map: loaded })));
        renderer.render(scene, camera);
        const w = gl.drawingBufferWidth, h = gl.drawingBufferHeight;
        const at = (x, y) => { const px = new Uint8Array(4); gl.readPixels(x, y, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, px); return Array.from(px); };
        // The texture's top row (red, green) shows at the top of the screen: readPixels counts from the bottom.
        return { topLeft: at(w / 4, h * 3 / 4), topRight: at(w * 3 / 4, h * 3 / 4), bottomLeft: at(w / 4, h / 4),
                 bottomRight: at(w * 3 / 4, h / 4), err: gl.getError(), revision: THREE.REVISION };
        """)
        func pixel(_ key: String) -> [Int]? {
            guard let r = result.range(of: "\"\(key)\":[") else { return nil }
            let rest = result[r.upperBound...]
            return rest[..<rest.firstIndex(of: "]")!].split(separator: ",").compactMap { Int($0) }
        }
        let expected: [(String, [Int])] = [("topLeft", [255, 0, 0, 255]), ("topRight", [0, 255, 0, 255]),
                                           ("bottomLeft", [0, 0, 255, 255]), ("bottomRight", [255, 255, 255, 255])]
        for (key, want) in expected {
            let got = try XCTUnwrap(pixel(key), "\(key) missing in \(result)")
            XCTAssertTrue(zip(got, want).allSatisfy { abs($0 - $1) <= 2 }, "\(key): \(got) vs \(want) in \(result)")
        }
        XCTAssertTrue(result.contains("\"err\":0"), result)
    }
}
#endif
