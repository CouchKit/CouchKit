import XCTest
import JavaScriptCore
#if canImport(UIKit) && canImport(CanvasNative)
import UIKit
@testable import CouchKit3D

/// Argument validation for texImage2D, texSubImage2D and texImage3D with ArrayBufferView pixels: the view must
/// match `type` and cover the whole upload at the current UNPACK_ALIGNMENT, srcOffset must leave enough data,
/// and the PIXEL_UNPACK_BUFFER binding decides which forms are legal. Nothing that fails a check reaches GL.
@MainActor
final class CouchGLUploadValidationTests: XCTestCase {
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
        run(helpers)
    }

    override func tearDown() {
        surface = nil
        host = nil
        ctx = nil
    }

    private let helpers = """
    function drain() { while (gl.getError() !== gl.NO_ERROR) {} }
    function errs() { const out = []; for (let e; (e = gl.getError()) !== gl.NO_ERROR && out.length < 8;) out.push(e); return out; }
    function thrown(f) { try { f(); return 'none'; } catch (e) { return e.constructor.name; } }
    function tex2D(w, h) {
      const t = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D, t);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.NEAREST);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, w, h, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
      return t;
    }
    // Reads a w×h RGBA8 texture back through a framebuffer.
    function readTex(t, w, h) {
      const fb = gl.createFramebuffer();
      gl.bindFramebuffer(gl.FRAMEBUFFER, fb);
      gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t, 0);
      const px = new Uint8Array(w * h * 4);
      gl.readPixels(0, 0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, px);
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      gl.deleteFramebuffer(fb);
      return Array.from(px);
    }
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

    /// Runs `body` (which returns an object) and compares its JSON to `expected`, key by key.
    private func expect(_ body: String, _ expected: [String: Any], file: StaticString = #filePath, line: UInt = #line) {
        let text = run("JSON.stringify((function(){ \(body) })())", file: file, line: line).toString() ?? ""
        guard let data = text.data(using: .utf8),
              let got = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return XCTFail("not a JSON object: \(text)", file: file, line: line)
        }
        for (key, want) in expected {
            XCTAssertEqual(canonical(got[key]), canonical(want), "\(key) in \(text)", file: file, line: line)
        }
    }

    /// Sorted-key JSON, so `[1282]` from Swift and from JS compare equal and `true` matches `1`.
    private func canonical(_ value: Any?) -> String {
        guard let value else { return "missing" }
        let data = try? JSONSerialization.data(withJSONObject: [value], options: [.sortedKeys, .fragmentsAllowed])
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\(value)"
    }

    private let invalidEnum = 0x0500, invalidValue = 0x0501, invalidOperation = 0x0502

    // MARK: - Both versions

    private func checkSizeAndTypeRules() {
        expect("""
        drain();
        const t = tex2D(2, 2);
        const before = readTex(t, 2, 2);
        gl.bindTexture(gl.TEXTURE_2D, t);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 2, 2, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(15));
        const shortSub = errs();
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 2, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(15));
        const shortImage = errs();
        const unchanged = JSON.stringify(readTex(t, 2, 2)) === JSON.stringify(before);
        gl.bindTexture(gl.TEXTURE_2D, t);
        const exact = new Uint8Array(16).map((_, i) => i * 10);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 2, 2, gl.RGBA, gl.UNSIGNED_BYTE, exact);
        const exactErr = errs();
        const roundTrip = JSON.stringify(readTex(t, 2, 2)) === JSON.stringify(Array.from(exact));
        return { shortSub, shortImage, unchanged, exactErr, roundTrip };
        """, ["shortSub": [invalidOperation], "shortImage": [invalidOperation], "unchanged": true,
              "exactErr": [Int](), "roundTrip": true])

        // RGB / UNSIGNED_BYTE, 3×2 at alignment 4: one padded row of 12 plus a final row of 9.
        expect("""
        drain();
        gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
        gl.pixelStorei(gl.UNPACK_ALIGNMENT, 4);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, 3, 2, 0, gl.RGB, gl.UNSIGNED_BYTE, new Uint8Array(20));
        const padded20 = errs();
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, 3, 2, 0, gl.RGB, gl.UNSIGNED_BYTE, new Uint8Array(21));
        const padded21 = errs();
        gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, 3, 2, 0, gl.RGB, gl.UNSIGNED_BYTE, new Uint8Array(18));
        const tight18 = errs();
        gl.pixelStorei(gl.UNPACK_ALIGNMENT, 4);
        return { padded20, padded21, tight18 };
        """, ["padded20": [invalidOperation], "padded21": [Int](), "tight18": [Int]()])

        expect("""
        drain();
        gl.bindTexture(gl.TEXTURE_2D, tex2D(2, 2));
        const up = (view, type) => { gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, type, view); return errs(); };
        return {
          float32ForUbyte: up(new Float32Array(4), gl.UNSIGNED_BYTE),
          int8ForUbyte: up(new Int8Array(4), gl.UNSIGNED_BYTE),
          dataView: up(new DataView(new ArrayBuffer(4)), gl.UNSIGNED_BYTE),
          clamped: up(new Uint8ClampedArray(4), gl.UNSIGNED_BYTE),
          packed4444Short: (() => { gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_SHORT_4_4_4_4, new Uint8Array(2)); return errs(); })(),
          unknownType: up(new Uint8Array(64), 0x1234),
          unknownFormat: (() => { gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, 0x1234, gl.UNSIGNED_BYTE, new Uint8Array(64)); return errs(); })(),
          arrayBuffer: thrown(() => gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, new ArrayBuffer(4))),
          arrayBufferImage: thrown(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new ArrayBuffer(4))),
          nullSub: (() => { gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, null); return errs(); })(),
          negativeWidth: (() => { gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, -1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4)); return errs(); })(),
          after: errs(),
        };
        """, ["float32ForUbyte": [invalidOperation], "int8ForUbyte": [invalidOperation], "dataView": [invalidOperation],
              "clamped": [Int](), "packed4444Short": [invalidOperation], "unknownType": [invalidEnum],
              "unknownFormat": [invalidEnum], "arrayBuffer": "TypeError", "arrayBufferImage": "TypeError",
              "nullSub": [invalidValue], "negativeWidth": [invalidValue], "after": [Int]()])
    }

    /// A short ImageData-like `{ width, height, data }` source in the 6 / 7-argument form.
    private func checkImageDataLikeSource(_ version: Couch3DSurfaceConfig.Version) {
        expect("""
        drain();
        gl.bindTexture(gl.TEXTURE_2D, tex2D(4, 4));
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, { width: 4, height: 4, data: new Uint8Array(63) });
        const shortImage = errs();
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, gl.RGBA, gl.UNSIGNED_BYTE, { width: 4, height: 4, data: new Uint8Array(8) });
        const shortSub = errs();
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.FLOAT, { width: 2, height: 2, data: new Uint8ClampedArray(16) });
        const floatOverRGBA8 = errs();
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, { width: 4, height: 4, data: new Uint8ClampedArray(64) });
        const exact = errs();
        return { shortImage, shortSub, floatOverRGBA8, exact };
        """, ["shortImage": [invalidOperation], "shortSub": [invalidOperation], // WebGL 1 has no FLOAT type without OES_texture_float (INVALID_ENUM); WebGL 2 converts the pixels to FLOAT,
              // which RGBA / RGBA / FLOAT cannot store (INVALID_OPERATION).
              "floatOverRGBA8": [version == .webgl1 ? invalidEnum : invalidOperation],
              "exact": [Int]()])
    }

    /// The shim applies UNPACK_ROW_LENGTH / UNPACK_SKIP_* itself (CanvasNative forwards only UNPACK_ALIGNMENT), so
    /// the view must cover the skipped read; a 16-byte view with 64-pixel rows and skips is INVALID_OPERATION and
    /// leaves the texture untouched.
    private func checkRowLengthAndSkipsDoNotWidenTheRead(_ version: Couch3DSurfaceConfig.Version) {
        guard version == .webgl2 else { return }
        expect("""
        drain();
        const t = tex2D(2, 2);
        gl.bindTexture(gl.TEXTURE_2D, t);
        const data = new Uint8Array(16).map((_, i) => 10 + i);
        gl.pixelStorei(gl.UNPACK_ROW_LENGTH, 64);
        gl.pixelStorei(gl.UNPACK_SKIP_ROWS, 64);
        gl.pixelStorei(gl.UNPACK_SKIP_PIXELS, 64);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 2, 2, gl.RGBA, gl.UNSIGNED_BYTE, data);
        const err = errs();
        gl.pixelStorei(gl.UNPACK_ROW_LENGTH, 0);
        gl.pixelStorei(gl.UNPACK_SKIP_ROWS, 0);
        gl.pixelStorei(gl.UNPACK_SKIP_PIXELS, 0);
        drain();
        return { err, untouched: JSON.stringify(readTex(t, 2, 2)) !== JSON.stringify(Array.from(data)) };
        """, ["err": [invalidOperation], "untouched": true])
    }

    private func checkArities() {
        expect("""
        return {
          image7: thrown(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA)),
          image8: thrown(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE)),
          image5: thrown(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE)),
          sub8: thrown(() => gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE)),
          sub6: thrown(() => gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, gl.RGBA, gl.UNSIGNED_BYTE)),
          err: gl.getError(),
        };
        """, ["image7": "TypeError", "image8": "TypeError", "image5": "TypeError", "sub8": "TypeError", "sub6": "TypeError", "err": 0])
    }

    /// GL errors already pending are reported before the shim's own.
    private func checkPendingErrorsComeFirst() {
        expect("""
        drain();
        gl.bindTexture(gl.TEXTURE_2D, tex2D(2, 2));
        gl.enable(0x1234);  // GL raises INVALID_ENUM
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 2, 2, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4));
        return { order: errs() };
        """, ["order": [invalidEnum, invalidOperation]])
    }

    /// valueOf runs script before the view is borrowed; detaching the buffer there must not reach GL.
    private func checkDetachDuringConversion(_ version: Couch3DSurfaceConfig.Version) {
        guard run("typeof ArrayBuffer.prototype.transfer === 'function'").toBool() else { return }
        expect("""
        drain();
        gl.bindTexture(gl.TEXTURE_2D, tex2D(2, 2));
        const view = new Uint8Array(16);
        const type = { valueOf() { view.buffer.transfer(); return gl.UNSIGNED_BYTE; } };
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 2, 2, gl.RGBA, type, view);
        return { detached: view.byteLength === 0, err: errs() };
        """, ["detached": true, "err": [invalidOperation]])
        guard version == .webgl2 else { return }
        expect("""
        gl.bindTexture(gl.TEXTURE_2D, tex2D(2, 2));
        const view = new Uint8Array(16);
        const offset = { valueOf() { view.buffer.transfer(); return 0; } };
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 2, 2, gl.RGBA, gl.UNSIGNED_BYTE, view, offset);
        return { detached: view.byteLength === 0, err: errs() };
        """, ["detached": true, "err": [invalidOperation]])
    }

    /// CanvasNative's UNPACK_FLIP_Y splits the data it is given into `height` rows: it must get exactly the
    /// upload's bytes (no trailing data), and never an empty upload.
    private func checkFlipY(_ version: Couch3DSurfaceConfig.Version) {
        expect("""
        const t = tex2D(1, 2);
        gl.bindTexture(gl.TEXTURE_2D, t);
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
        const big = new Uint8Array(64).fill(99);
        big.set([1, 2, 3, 4, 5, 6, 7, 8]);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 2, gl.RGBA, gl.UNSIGNED_BYTE, big);
        const err = errs();
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 0, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(0));
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 0, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(0));
        const emptyImage = errs();
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 0, 2, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(0));
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(0));
        const emptySub = errs();
        // Not a TexImageSource: ImageData sizes are whole pixels.
        const halfPixelSource = thrown(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, { width: 1, height: 0.5, data: new Uint8Array(0) }));
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 2, gl.RGBA, gl.UNSIGNED_BYTE, big);
        const unflipped = readTex(t, 1, 2);
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 2, gl.RGBA, gl.UNSIGNED_BYTE, big);
        const flipped = readTex(t, 1, 2);
        // Rows padded to UNPACK_ALIGNMENT flip whole: with the last row's padding present, and without it.
        gl.pixelStorei(gl.UNPACK_ALIGNMENT, 8);
        // Each case uploads different pixels, so one that silently did nothing fails.
        const padded = (k) => [k + 1, k + 2, k + 3, k + 4, 0, 0, 0, 0, k + 5, k + 6, k + 7, k + 8];
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 2, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(padded(10)));
        const exactPadded = readTex(t, 1, 2);
        gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 2, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([...padded(20), 0, 0, 0, 0, 99]));
        const fullPadded = readTex(t, 1, 2);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 2, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(padded(30)));
        const imagePadded = readTex(t, 1, 2);
        // ImageData-like data is tight RGBA8 whatever UNPACK_ALIGNMENT says, as in browsers.
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, { width: 1, height: 2, data: new Uint8Array([41, 42, 43, 44, 45, 46, 47, 48]) });
        const sourcePadded = readTex(t, 1, 2);
        const paddedErr = errs();
        gl.pixelStorei(gl.UNPACK_ALIGNMENT, 4);
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
        return { err, emptyImage, emptySub, halfPixelSource, unflipped, flipped, exactPadded, fullPadded, imagePadded,
                 sourcePadded, paddedErr };
        """, ["exactPadded": [15, 16, 17, 18, 11, 12, 13, 14], "fullPadded": [25, 26, 27, 28, 21, 22, 23, 24],
              "imagePadded": [35, 36, 37, 38, 31, 32, 33, 34], "sourcePadded": [45, 46, 47, 48, 41, 42, 43, 44], "paddedErr": [Int](),
              "err": [Int](), "emptyImage": [Int](), "emptySub": [Int](), "halfPixelSource": "TypeError",
              "unflipped": [1, 2, 3, 4, 5, 6, 7, 8], "flipped": [5, 6, 7, 8, 1, 2, 3, 4]])
    }

    private func checkAll(_ version: Couch3DSurfaceConfig.Version) {
        checkSizeAndTypeRules()
        checkImageDataLikeSource(version)
        checkRowLengthAndSkipsDoNotWidenTheRead(version)
        checkArities()
        checkPendingErrorsComeFirst()
        checkDetachDuringConversion(version)
        checkFlipY(version)
    }

    func testUploadValidationOnWebGL1() throws {
        try makeGL(.webgl1)
        checkAll(.webgl1)
        expect("""
        drain();
        gl.bindTexture(gl.TEXTURE_2D, tex2D(1, 1));
        return {
          offsetIsNotAView: thrown(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, 0)),
          // The 9-argument forms take only an ArrayBufferView on WebGL 1.
          objectImage: thrown(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, {})),
          arrayImage: thrown(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, [255, 0, 0, 255])),
          objectSub: thrown(() => gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, { width: 1, height: 1, data: new Uint8Array(4) })),
          srcOffsetIgnored: (() => { gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4), 99); return errs(); })(),
          // PIXEL_UNPACK_BUFFER is not a WebGL 1 target: binding to it does not block client uploads.
          noUnpackTarget: (() => {
            gl.bindBuffer(0x88EC, gl.createBuffer()); errs();
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array(4));
            return errs();
          })(),
        };
        """, ["offsetIsNotAView": "TypeError", "objectImage": "TypeError", "arrayImage": "TypeError", "objectSub": "TypeError",
              "srcOffsetIgnored": [Int](), "noUnpackTarget": [Int]()])
    }

    func testUploadValidationOnWebGL2() throws {
        try makeGL(.webgl2)
        checkAll(.webgl2)
    }

    // MARK: - WebGL2: srcOffset, PIXEL_UNPACK_BUFFER, texImage3D

    func testSrcOffsetOnWebGL2() throws {
        try makeGL(.webgl2)
        expect("""
        drain();
        const t = tex2D(1, 1);
        gl.bindTexture(gl.TEXTURE_2D, t);
        const data = new Uint8Array([1, 2, 3, 4, 50, 60, 70, 80]);
        const sub = (off) => { gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, data, off); return errs(); };
        const pastEnd = sub(9), leavesThree = sub(5), atEnd = sub(8), ok = sub(4);
        const pixel = readTex(t, 1, 1);
        // srcOffset counts elements of the view, not bytes.
        gl.bindTexture(gl.TEXTURE_2D, t);
        const u16 = new Uint16Array(8);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA4, 1, 1, 0, gl.RGBA, gl.UNSIGNED_SHORT_4_4_4_4, u16, 7);
        const elementOffset = errs();
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA4, 1, 1, 0, gl.RGBA, gl.UNSIGNED_SHORT_4_4_4_4, u16, 8);
        const elementPastData = errs();
        const nullWithOffset = thrown(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, null, 0));
        const objectWithOffset = thrown(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, {}, 0));
        const subObjectWithOffset = thrown(() => gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, { width: 1, height: 1, data: new Uint8Array(4) }, 0));
        const negativeIsHuge = (() => { gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, data, -1); return errs(); })();
        return { pastEnd, leavesThree, atEnd, ok, pixel, elementOffset, elementPastData, nullWithOffset, negativeIsHuge, objectWithOffset, subObjectWithOffset,
                 depthStencilImage: (() => { gl.texImage2D(gl.TEXTURE_2D, 0, gl.DEPTH32F_STENCIL8, 1, 1, 0, gl.DEPTH_STENCIL, gl.FLOAT_32_UNSIGNED_INT_24_8_REV, new Uint32Array(2)); return errs(); })(),
                 depthStencilNull: (() => { gl.texImage2D(gl.TEXTURE_2D, 0, gl.DEPTH32F_STENCIL8, 1, 1, 0, gl.DEPTH_STENCIL, gl.FLOAT_32_UNSIGNED_INT_24_8_REV, null); return errs(); })(),
                 depthStencilBadFormat: (() => { gl.texImage2D(gl.TEXTURE_2D, 0, gl.DEPTH32F_STENCIL8, 1, 1, 0, 0x1234, gl.FLOAT_32_UNSIGNED_INT_24_8_REV, new Uint32Array(2)); return errs(); })(),
                 detachedDataView: (() => { if (!ArrayBuffer.prototype.transfer) return ['none', [0x0502]];
                                            const dv = new DataView(new ArrayBuffer(16)); dv.buffer.transfer();
                                            return [thrown(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, dv)), errs()]; })(),
                 depthStencilSub: (() => { gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.DEPTH_STENCIL, gl.FLOAT_32_UNSIGNED_INT_24_8_REV, new Uint32Array(2)); return errs(); })() };
        """, ["objectWithOffset": "TypeError", "subObjectWithOffset": "TypeError",
              "depthStencilImage": [invalidOperation], "depthStencilNull": [Int](), "depthStencilSub": [invalidEnum], "depthStencilBadFormat": [invalidEnum], "detachedDataView": ["none", [invalidOperation]], "pastEnd": [invalidOperation], "leavesThree": [invalidOperation], "atEnd": [invalidOperation],
              "ok": [Int](), "pixel": [50, 60, 70, 80], "elementOffset": [Int](), "elementPastData": [invalidOperation],
              "nullWithOffset": "TypeError", "negativeIsHuge": [invalidOperation]])
    }

    func testPixelUnpackBufferOnWebGL2() throws {
        try makeGL(.webgl2)
        expect("""
        drain();
        const t = tex2D(1, 1);
        gl.bindTexture(gl.TEXTURE_2D, t);
        const img = (src) => { gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, src); return errs(); };
        const sub = (src) => { gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, 1, 1, gl.RGBA, gl.UNSIGNED_BYTE, src); return errs(); };
        const img3 = (src) => { gl.texImage3D(gl.TEXTURE_3D, 0, gl.RGBA, 1, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, src); return errs(); };
        const noPBO = { img: img(0), sub: sub(0), img3: img3(0) };
        const pbo = gl.createBuffer();
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, pbo);
        gl.bufferData(gl.PIXEL_UNPACK_BUFFER, new Uint8Array([0, 0, 0, 0, 9, 8, 7, 6]), gl.STATIC_DRAW);
        gl.bindTexture(gl.TEXTURE_3D, gl.createTexture());
        const withPBO = {
          imgView: img(new Uint8Array(4)), imgNull: img(null), subView: sub(new Uint8Array(4)), subNull: sub(null),
          img3View: img3(new Uint8Array(4)), img3Null: img3(null),
          imgNegative: img(-1),
          imgSource: img({ width: 1, height: 1, data: new Uint8Array(4) }),
          imgOffset: img(0), subOffset: sub(4), img3Offset: img3(4),
          offsetWithSrcOffset: thrown(() => gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, 0, 0)),
        };
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
        withPBO.flipY = sub(4);
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
        gl.bindBuffer(gl.PIXEL_UNPACK_BUFFER, null);
        drain();
        return { noPBO, withPBO, pixel: readTex(t, 1, 1) };
        """, ["noPBO": ["img": [invalidOperation], "sub": [invalidOperation], "img3": [invalidOperation]],
              "withPBO": ["imgView": [invalidOperation], "imgNull": [invalidOperation], "subView": [invalidOperation],
                          "subNull": [invalidOperation], "img3View": [invalidOperation], "img3Null": [invalidOperation],
                          "imgNegative": [invalidValue], "imgSource": [invalidOperation], "imgOffset": [Int](), "subOffset": [Int](), "img3Offset": [Int](),
                          "offsetWithSrcOffset": "TypeError", "flipY": [invalidOperation]],
              "pixel": [9, 8, 7, 6]])
    }

    func testTexImage3DValidation() throws {
        try makeGL(.webgl2)
        expect("""
        drain();
        gl.bindTexture(gl.TEXTURE_3D, gl.createTexture());
        const up = (w, h, d, view, fmt, type, off) => {
          if (off === undefined) gl.texImage3D(gl.TEXTURE_3D, 0, gl.R8, w, h, d, 0, fmt || gl.RED, type || gl.UNSIGNED_BYTE, view);
          else gl.texImage3D(gl.TEXTURE_3D, 0, gl.R8, w, h, d, 0, fmt || gl.RED, type || gl.UNSIGNED_BYTE, view, off);
          return errs();
        };
        gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
        const r = {
          exact: up(4, 4, 4, new Uint8Array(64)), short: up(4, 4, 4, new Uint8Array(63)),
          srcOffsetShort: up(4, 4, 4, new Uint8Array(64), undefined, undefined, 1),
          srcOffsetOk: up(4, 4, 4, new Uint8Array(65), undefined, undefined, 1),
          pastEnd: up(1, 1, 1, new Uint8Array(4), undefined, undefined, 5),
          nullAllocates: up(64, 64, 64, null),
          typeMismatch: up(1, 1, 1, new Uint16Array(1)), dataView: up(1, 1, 1, new DataView(new ArrayBuffer(4))),
          unknownType: up(1, 1, 1, new Uint8Array(4), gl.RED, 0x1234), unknownFormat: up(1, 1, 1, new Uint8Array(4), 0x1234),
          depth32fStencil8: (() => { gl.texImage3D(gl.TEXTURE_3D, 0, gl.DEPTH32F_STENCIL8, 1, 1, 1, 0, gl.DEPTH_STENCIL, gl.FLOAT_32_UNSIGNED_INT_24_8_REV, new Uint32Array(2)); return errs(); })(),
          arrayBuffer: thrown(() => gl.texImage3D(gl.TEXTURE_3D, 0, gl.R8, 1, 1, 1, 0, gl.RED, gl.UNSIGNED_BYTE, new ArrayBuffer(1))),
          imageSource: thrown(() => gl.texImage3D(gl.TEXTURE_3D, 0, gl.R8, 1, 1, 1, 0, gl.RED, gl.UNSIGNED_BYTE, { width: 1, height: 1, data: new Uint8Array(4) })),
          arity: thrown(() => gl.texImage3D(gl.TEXTURE_3D, 0, gl.R8, 1, 1, 1, 0, gl.RED, gl.UNSIGNED_BYTE)),
        };
        gl.pixelStorei(gl.UNPACK_ALIGNMENT, 4);
        // RED / UNSIGNED_BYTE, 3 wide at alignment 4: every row but the last of every image is padded.
        r.padded = up(3, 2, 2, new Uint8Array(4 * 3 + 3)); r.paddedShort = up(3, 2, 2, new Uint8Array(4 * 3 + 2));
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
        r.flipY = up(1, 1, 1, new Uint8Array(1));
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
        r.after = errs();
        return r;
        """, ["exact": [Int](), "short": [invalidOperation], "srcOffsetShort": [invalidOperation], "srcOffsetOk": [Int](),
              "pastEnd": [invalidOperation], "nullAllocates": [Int](), "typeMismatch": [invalidOperation],
              "dataView": [invalidOperation], "unknownType": [invalidEnum], "unknownFormat": [invalidEnum],
              "depth32fStencil8": [invalidOperation], "arrayBuffer": "TypeError", "imageSource": "none",
              "arity": "TypeError", "padded": [Int](), "paddedShort": [invalidOperation], "flipY": [invalidOperation],
              "after": [Int]()])
    }
}
#endif
