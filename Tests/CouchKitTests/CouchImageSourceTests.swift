import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import JavaScriptCore
@testable import CouchKit

/// The image plumbing WebGL texture uploads build on (CouchKit3D's texImage2D / texSubImage2D with an image source):
///   - `__CK_C_GET_IMG`'s premultiplied read and its "whole rect read" result
///   - colorspace-preserving ("raw") image decodes for UNPACK_COLORSPACE_CONVERSION_WEBGL = NONE
///   - `document.createElementNS('…', 'img')`, which Three.js's ImageLoader uses
///   - `ImageBitmap` / `createImageBitmap`
final class CouchImageSourceTests: XCTestCase {
    private var ctx: JSContext!
    private var engine: CouchCanvasEngine!
    private var exceptions: [String] = []

    override func setUpWithError() throws {
        ctx = JSContext()!
        exceptions = []
        ctx.exceptionHandler = { [weak self] _, exc in self?.exceptions.append(exc?.toString() ?? "unknown") }
        engine = CouchCanvasEngine(prefersIOSurface: false)
        engine.install(into: ctx)
        ctx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        XCTAssertEqual(exceptions, [], "Shim evaluation failed")
    }

    override func tearDown() {
        XCTAssertEqual(exceptions, [], "Unexpected JS exceptions")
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

    /// A PNG data URL of `pixels` (straight RGBA8, row-major, top row first) tagged with `space`.
    static func pngDataURL(width: Int, height: Int, pixels: [UInt8], space: CGColorSpace) throws -> String {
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

    // MARK: - __CK_C_GET_IMG

    func testGetImageReadsStoredPremultipliedTexelsAndReportsCoverage() {
        let result = json("""
        const c = document.createElement('canvas'); c.width = 4; c.height = 2;
        const g = c.getContext('2d');
        g.fillStyle = 'rgba(255, 0, 0, 0.5)'; g.fillRect(0, 0, 4, 2);
        const straight = new Uint8Array(4), premul = new Uint8Array(4), big = new Uint8Array(4 * 25), round = new Uint8Array(4);
        const d = g.createImageData(1, 1); d.data.set([200, 100, 50, 128]); g.putImageData(d, 3, 1);
        __CK_C_GET_IMG(c._id, round, 3, 1, 1, 1);
        const a = __CK_C_GET_IMG(c._id, straight, 1, 1, 1, 1);
        const b = __CK_C_GET_IMG(c._id, premul, 1, 1, 1, 1, true);
        const partial = __CK_C_GET_IMG(c._id, big, 2, 0, 5, 5);
        return { a, b, straight: Array.from(straight), premul: Array.from(premul), partial, round: Array.from(round),
                 legacy: Array.from(g.getImageData(0, 0, 1, 1).data) };
        """)
        XCTAssertTrue(result.contains("\"a\":true"), result)
        XCTAssertTrue(result.contains("\"b\":true"), result)
        XCTAssertTrue(result.contains("\"straight\":[255,0,0,128]"), result)
        XCTAssertTrue(result.contains("\"premul\":[128,0,0,128]"), "stored texels come back unchanged: \(result)")
        XCTAssertTrue(result.contains("\"round\":[199,100,50,128]"), "unpremultiply rounds to nearest: \(result)")
        XCTAssertTrue(result.contains("\"partial\":false"), "a rect past the canvas edge is not a whole read: \(result)")
        XCTAssertTrue(result.contains("\"legacy\":[255,0,0,128]"), "getImageData keeps straight alpha: \(result)")
    }

    // MARK: - Raw (colorspace-preserving) decodes

    func testRawDecodeKeepsNonSRGBValuesAndSharesSRGBImages() throws {
        let px: [UInt8] = [200, 60, 30, 255, 10, 220, 90, 255]
        let srgb = try Self.pngDataURL(width: 2, height: 1, pixels: px, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)))
        let p3 = try Self.pngDataURL(width: 2, height: 1, pixels: px, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3)))
        js("var srgbUrl = '\(srgb)', p3Url = '\(p3)';")
        let result = json("""
        const read = (id) => { const d = new Uint8Array(8); __CK_C_GET_IMG(id, d, 0, 0, 2, 1); return Array.from(d); };
        const a = new Image(); a.src = srgbUrl;
        const b = new Image(); b.src = p3Url;
        return { srgbShared: a.__rawImgId() === a.__imgId, p3Separate: b.__rawImgId() !== b.__imgId,
                 srgb: read(a.__imgId), p3Raw: read(b.__rawImgId()), p3Converted: read(b.__imgId),
                 cached: b.__rawImgId() === b.__rawImgId() };
        """)
        XCTAssertTrue(result.contains("\"srgbShared\":true"), result)
        XCTAssertTrue(result.contains("\"p3Separate\":true"), result)
        XCTAssertTrue(result.contains("\"cached\":true"), result)
        XCTAssertTrue(result.contains("\"srgb\":[200,60,30,255,10,220,90,255]"), result)
        XCTAssertTrue(result.contains("\"p3Raw\":[200,60,30,255,10,220,90,255]"), "raw keeps the encoded values: \(result)")
        XCTAssertFalse(result.contains("\"p3Converted\":[200,60,30,255,10,220,90,255]"), "converted differs: \(result)")
    }

    // MARK: - createElementNS

    func testCreateElementNSMakesImagesAndCanvases() {
        let result = json("""
        const img = document.createElementNS('http://www.w3.org/1999/xhtml', 'img');
        const canvas = document.createElementNS('http://www.w3.org/1999/xhtml', 'canvas');
        return { img: img instanceof HTMLImageElement, plainImg: document.createElement('IMG') instanceof Image,
                 canvas: typeof canvas.getContext === 'function', div: typeof document.createElementNS(null, 'div') };
        """)
        XCTAssertEqual(result, "{\"img\":true,\"plainImg\":true,\"canvas\":true,\"div\":\"object\"}")
    }

    // MARK: - createImageBitmap

    private func settle(_ promise: String) -> String {
        js("var __settled = null; (\(promise)).then(v => { __settled = { ok: true, v }; }, e => { __settled = { ok: false, name: e && e.name, message: String(e && e.message) }; });")
        return js("JSON.stringify(__settled, (k, v) => v instanceof ImageBitmap ? { w: v.width, h: v.height, id: v._id > 0 } : v)").toString()
    }

    func testCreateImageBitmapCopiesFlipsAndCarriesItsAlphaMode() {
        js("""
        var src = document.createElement('canvas'); src.width = 2; src.height = 2;
        var sg = src.getContext('2d');
        sg.fillStyle = '#ff0000'; sg.fillRect(0, 0, 2, 1);
        sg.fillStyle = '#0000ff'; sg.fillRect(0, 1, 2, 1);
        function pixels(b) { const d = new Uint8Array(b.width * b.height * 4); __CK_C_GET_IMG(b._id, d, 0, 0, b.width, b.height); return Array.from(d); }
        var made = {};
        createImageBitmap(src).then(b => { made.plain = b; });
        createImageBitmap(src, { imageOrientation: 'flipY', premultiplyAlpha: 'premultiply' }).then(b => { made.flipped = b; });
        createImageBitmap(src, 1, 1, 1, 1).then(b => { made.crop = b; });
        createImageBitmap(src, { resizeWidth: 4 }).then(b => { made.resized = b; });
        createImageBitmap({ width: 1, height: 1, data: new Uint8ClampedArray([1, 2, 3, 255]) }).then(b => { made.fromData = b; });
        """)
        let result = json("""
        const m = made;
        return { plain: pixels(m.plain), flipped: pixels(m.flipped), crop: pixels(m.crop), fromData: pixels(m.fromData),
                 premul: [m.plain.__premultiplied, m.flipped.__premultiplied], resized: [m.resized.width, m.resized.height],
                 isBitmap: m.plain instanceof ImageBitmap };
        """)
        XCTAssertTrue(result.contains("\"plain\":[255,0,0,255,255,0,0,255,0,0,255,255,0,0,255,255]"), result)
        XCTAssertTrue(result.contains("\"flipped\":[0,0,255,255,0,0,255,255,255,0,0,255,255,0,0,255]"), result)
        XCTAssertTrue(result.contains("\"crop\":[0,0,255,255]"), result)
        XCTAssertTrue(result.contains("\"fromData\":[1,2,3,255]"), result)
        XCTAssertTrue(result.contains("\"premul\":[false,true]"), result)
        XCTAssertTrue(result.contains("\"resized\":[4,4]"), "resizeWidth alone keeps the aspect ratio: \(result)")
        XCTAssertTrue(result.contains("\"isBitmap\":true"), result)

        // Drawable like any image source, and empty once closed.
        let drawn = json("""
        const dst = document.createElement('canvas'); dst.width = 2; dst.height = 2;
        const g = dst.getContext('2d'); g.drawImage(made.plain, 0, 0);
        const before = Array.from(g.getImageData(0, 1, 1, 1).data);
        made.plain.close();
        return { before, closed: [made.plain.width, made.plain.height] };
        """)
        XCTAssertEqual(drawn, "{\"before\":[0,0,255,255],\"closed\":[0,0]}")
    }

    func testCreateImageBitmapRejectsBadInput() {
        XCTAssertTrue(settle("createImageBitmap({})").contains("\"name\":\"TypeError\""))
        XCTAssertTrue(settle("createImageBitmap(document.createElement('canvas').getContext('2d'))").contains("\"name\":\"TypeError\""),
                      "a 2D context is not an image source")
        XCTAssertTrue(settle("createImageBitmap(new Image())").contains("\"name\":\"InvalidStateError\""), "an unloaded image")
        js("var tiny = document.createElement('canvas'); tiny.width = 2; tiny.height = 2;")
        XCTAssertTrue(settle("createImageBitmap(tiny, 0, 0, 0, 1)").contains("\"name\":\"RangeError\""))
        XCTAssertTrue(settle("createImageBitmap(tiny, { resizeWidth: 0 })").contains("\"name\":\"InvalidStateError\""))
        js("var gone; createImageBitmap(tiny).then(b => { b.close(); gone = b; });")
        XCTAssertTrue(settle("createImageBitmap(gone)").contains("\"name\":\"InvalidStateError\""))
        XCTAssertTrue(js("(() => { try { new ImageBitmap(); return 'no'; } catch (e) { return e.name; } })()").toString() == "TypeError")
        XCTAssertTrue(settle("createImageBitmap(tiny, { resizeWidth: 0.5 })").contains("\"name\":\"InvalidStateError\""),
                      "resizeWidth truncates to 0")
        js("var empty = document.createElement('canvas'); empty.width = 0; empty.height = 0;")
        XCTAssertTrue(settle("createImageBitmap(empty, { resizeWidth: 4 })").contains("\"name\":\"InvalidStateError\""),
                      "a source with no pixels")
        XCTAssertTrue(settle("createImageBitmap({ width: -2, height: 2, data: new Uint8ClampedArray(16) })").contains("\"name\":\"TypeError\""))
        XCTAssertTrue(settle("createImageBitmap({ width: 1, height: 1, data: new DataView(new ArrayBuffer(4)) })").contains("\"name\":\"TypeError\""))
        XCTAssertTrue(settle("createImageBitmap(tiny, { resizeWidth: Infinity, resizeHeight: 2 })").contains("\"name\":\"TypeError\""))
        XCTAssertTrue(settle("createImageBitmap(tiny, { resizeWidth: 0x100000000, resizeHeight: 2 })").contains("\"name\":\"TypeError\""))
        XCTAssertTrue(settle("createImageBitmap(tiny, { resizeWidth: -0.5 })").contains("\"name\":\"InvalidStateError\""),
                      "[EnforceRange] truncates -0.5 to 0 before the range check")
        XCTAssertTrue(settle("createImageBitmap(tiny, { resizeWidth: 100000, resizeHeight: 2 })").contains("\"name\":\"InvalidStateError\""))
        XCTAssertTrue(settle("createImageBitmap(tiny, 0, 0, Infinity, 2)").contains("\"name\":\"RangeError\""), "ToInt32(Infinity) is 0")
    }

    /// The temporary canvas made for an ImageData source is freed when createImageBitmap rejects after making it.
    func testCreateImageBitmapFreesItsTemporaryCanvasOnError() {
        let before = engine.metrics().offscreenCount
        XCTAssertTrue(settle("createImageBitmap({ width: 2, height: 2, data: new Uint8ClampedArray(16) }, 0, 0, 2, 2, { resizeWidth: 0 })")
            .contains("InvalidStateError"))
        XCTAssertTrue(settle("createImageBitmap({ width: 2, height: 2, data: new Uint8ClampedArray(16) }, 5, 5, 2, 2, { resizeHeight: 0 })")
            .contains("InvalidStateError"))
        XCTAssertTrue(settle("createImageBitmap({ width: 2, height: 2, data: new Uint8ClampedArray(16) }, { get imageOrientation() { throw new Error('boom'); } })").contains("boom"))
        XCTAssertEqual(engine.metrics().offscreenCount, before, "no canvas left behind")
        js("var ok; createImageBitmap({ width: 2, height: 2, data: new Uint8ClampedArray(16) }).then(b => { ok = b; });")
        XCTAssertEqual(engine.metrics().offscreenCount, before + 1, "only the bitmap itself remains")
        js("ok.close();")
        XCTAssertEqual(engine.metrics().offscreenCount, before)
    }

    /// A crop rectangle partly outside the source leaves the outside transparent black, not stretched.
    func testCreateImageBitmapCropOutsideTheSourceStaysTransparent() {
        js("""
        var red = document.createElement('canvas'); red.width = 2; red.height = 2;
        red.getContext('2d').fillStyle = '#ff0000'; red.getContext('2d').fillRect(0, 0, 2, 2);
        var cropped; createImageBitmap(red, -1, 0, 2, 2).then(b => { cropped = b; });
        """)
        let result = json("const d = new Uint8Array(16); __CK_C_GET_IMG(cropped._id, d, 0, 0, 2, 2, true); return Array.from(d);")
        XCTAssertEqual(result, "[0,0,0,0,255,0,0,255,0,0,0,0,255,0,0,255]")
    }
}
