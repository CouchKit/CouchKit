import XCTest
import CoreGraphics
import JavaScriptCore
@testable import CouchKit

/// Pixel-level and API coverage for the second-pass Canvas2D additions:
///   - `new Image()` / `window.Image` constructor with `onload` / `onerror` and drawImage / createPattern plumbing
///   - italic / oblique in `ctx.font` and `ctx.letterSpacing` with CoreText kerning
///   - `CanvasPattern.setTransform(matrix)` shifting rendered pattern pixels without altering the context CTM
final class Canvas2DPolishTests: XCTestCase {
    private var ctx: JSContext!
    private var engine: CouchCanvasEngine!
    private var exceptions: [String] = []

    override func setUpWithError() throws {
        ctx = JSContext()!
        exceptions = []
        ctx.exceptionHandler = { [weak self] _, exc in
            self?.exceptions.append(exc?.toString() ?? "unknown")
        }
        engine = CouchCanvasEngine(prefersIOSurface: true)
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

    private func makeCanvas(_ name: String, _ w: Int, _ h: Int) {
        js("var \(name)Canvas = document.createElement('canvas'); \(name)Canvas.width = \(w); \(name)Canvas.height = \(h); var \(name) = \(name)Canvas.getContext('2d');")
    }

    private func px(_ x: Int, _ y: Int, _ ctxName: String = "g") -> [Int] {
        return js("Array.from(\(ctxName).getImageData(\(x), \(y), 1, 1).data)").toArray() as? [Int] ?? []
    }

    private func assertPixel(_ x: Int, _ y: Int, _ expected: [Int], tolerance: Int = 0, ctx ctxName: String = "g",
                             _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        let actual = px(x, y, ctxName)
        guard actual.count == 4 else {
            XCTFail("No pixel read at (\(x), \(y)) \(message)", file: file, line: line)
            return
        }
        let ok = zip(actual, expected).allSatisfy { abs($0 - $1) <= tolerance }
        XCTAssertTrue(ok, "Pixel (\(x), \(y)) = \(actual), expected \(expected) ±\(tolerance) \(message)", file: file, line: line)
    }

    // Drive JSC's microtask queue by evaluating a nop; JavaScriptCore drains Promise microtasks between scripts.
    private func drainMicrotasks() {
        ctx.evaluateScript("void 0")
    }

    // MARK: new Image()

    func testNewImageLoadsFromDataUrlFiresOnloadAndPaintsThroughDrawImage() {
        makeCanvas("src", 4, 3)
        js("src.fillStyle = 'red'; src.fillRect(0, 0, 2, 3); src.fillStyle = '#00ff00'; src.fillRect(2, 0, 2, 3);")
        // Load an Image from the generated data URL. Dimensions must be set synchronously on assignment so
        // `drawImage` can be called in the same statement as `img.src = ...`.
        js("""
        var url = srcCanvas.toDataURL();
        var loaded = 0, errored = 0;
        var evt = null;
        var img = new Image();
        img.onload = (e) => { loaded++; evt = e; };
        img.onerror = () => { errored++; };
        img.src = url;
        """)
        XCTAssertTrue(js("img.complete").toBool(), "complete set synchronously")
        XCTAssertEqual(js("[img.naturalWidth, img.naturalHeight, img.width, img.height]").toArray() as? [Int], [4, 3, 4, 3])
        XCTAssertGreaterThan(js("img.__imgId").toInt32(), 0, "native pixel-buffer id is exposed for drawImage")

        makeCanvas("dst", 4, 3)
        js("dst.drawImage(img, 0, 0);")
        assertPixel(0, 0, [255, 0, 0, 255], ctx: "dst", "drawImage of a freshly-src'd Image works synchronously")
        assertPixel(3, 0, [0, 255, 0, 255], ctx: "dst")

        // onload fires on a microtask (browser timing); drain then confirm it ran.
        drainMicrotasks()
        XCTAssertEqual(js("loaded").toInt32(), 1)
        XCTAssertEqual(js("errored").toInt32(), 0)
        XCTAssertEqual(js("evt && evt.type").toString(), "load")
    }

    func testImageSrcAssignmentOrderIndependentWithOnload() {
        makeCanvas("src", 2, 2)
        js("src.fillStyle = 'blue'; src.fillRect(0, 0, 2, 2); var url = srcCanvas.toDataURL();")
        // Browsers allow assigning src before OR after onload; both must fire.
        js("""
        var a = new Image();
        a.src = url;
        a.onload = () => { a._fired = true; };

        var b = new Image();
        b.onload = () => { b._fired = true; };
        b.src = url;
        """)
        drainMicrotasks()
        XCTAssertTrue(js("a._fired === true").toBool(), "onload fires even when assigned after src (microtask dispatch)")
        XCTAssertTrue(js("b._fired === true").toBool())
    }

    func testImageAddEventListenerAndErrorFlow() {
        js("""
        var loadCount = 0, errorCount = 0;
        var img = new Image();
        img.addEventListener('error', () => { errorCount++; });
        img.addEventListener('load', () => { loadCount++; });
        img.src = 'data:image/png;base64,not-a-valid-png!!!';
        """)
        drainMicrotasks()
        XCTAssertEqual(js("errorCount").toInt32(), 1, "invalid data URL fires onerror")
        XCTAssertEqual(js("loadCount").toInt32(), 0)
        XCTAssertEqual(js("img.__imgId").toInt32(), 0, "failed load leaves __imgId zero")

        // removeEventListener prevents a later fire; reload a valid Image and confirm the removed listener doesn't run.
        makeCanvas("s", 1, 1)
        js("s.fillStyle = 'white'; s.fillRect(0, 0, 1, 1);")
        js("""
        var img2 = new Image();
        var handler = () => { img2._bad = true; };
        img2.addEventListener('load', handler);
        img2.removeEventListener('load', handler);
        img2.src = sCanvas.toDataURL();
        """)
        drainMicrotasks()
        XCTAssertTrue(js("img2._bad === undefined").toBool(), "removed listener must not fire")
    }

    func testImageWorksAsCreatePatternSource() {
        makeCanvas("src", 2, 2)
        js("""
        src.fillStyle = '#ff00ff'; src.fillRect(0, 0, 1, 1);
        src.fillStyle = '#00ffff'; src.fillRect(1, 0, 1, 1);
        src.fillStyle = '#00ffff'; src.fillRect(0, 1, 1, 1);
        src.fillStyle = '#ff00ff'; src.fillRect(1, 1, 1, 1);
        var url = srcCanvas.toDataURL();
        """)
        makeCanvas("dst", 8, 8)
        js("""
        var img = new Image();
        img.src = url;
        var pat = dst.createPattern(img, 'repeat');
        dst.fillStyle = pat;
        dst.fillRect(0, 0, 8, 8);
        """)
        XCTAssertNotNil(js("pat").toObject(), "createPattern accepts an Image")
        assertPixel(0, 0, [255, 0, 255, 255], ctx: "dst")
        assertPixel(1, 0, [0, 255, 255, 255], ctx: "dst")
        assertPixel(2, 0, [255, 0, 255, 255], ctx: "dst", "pattern tiles across the destination")
    }

    // MARK: Italic / oblique

    func testItalicFontRendersDifferentlyFromRegular() {
        // Render a single "I" at the same position with and without italic. The slanted strokes shift ink
        // columns, so at least a few pixels must differ between the two bitmaps.
        makeCanvas("a", 64, 64)
        makeCanvas("b", 64, 64)
        js("""
        a.fillStyle = 'white'; a.fillRect(0, 0, 64, 64);
        a.fillStyle = 'black'; a.font = '48px sans-serif'; a.fillText('I', 20, 48);
        b.fillStyle = 'white'; b.fillRect(0, 0, 64, 64);
        b.fillStyle = 'black'; b.font = 'italic 48px sans-serif'; b.fillText('I', 20, 48);
        """)
        let delta = js("""
        (() => {
          var da = a.getImageData(0, 0, 64, 64).data;
          var db = b.getImageData(0, 0, 64, 64).data;
          var diff = 0;
          for (var i = 0; i < da.length; i += 4) {
            if (da[i] !== db[i]) diff++;
          }
          return diff;
        })()
        """).toInt32()
        XCTAssertGreaterThan(delta, 20, "italic glyph must differ visibly from upright (differing pixel count = \(delta))")
    }

    func testObliqueKeywordAlsoFlipsItalicTrait() {
        makeCanvas("a", 32, 32)
        makeCanvas("b", 32, 32)
        js("""
        a.fillStyle = 'white'; a.fillRect(0, 0, 32, 32);
        a.fillStyle = 'black'; a.font = '24px sans-serif'; a.fillText('H', 6, 24);
        b.fillStyle = 'white'; b.fillRect(0, 0, 32, 32);
        b.fillStyle = 'black'; b.font = 'oblique 24px sans-serif'; b.fillText('H', 6, 24);
        """)
        let delta = js("""
        (() => {
          var da = a.getImageData(0, 0, 32, 32).data;
          var db = b.getImageData(0, 0, 32, 32).data;
          var diff = 0;
          for (var i = 0; i < da.length; i += 4) if (da[i] !== db[i]) diff++;
          return diff;
        })()
        """).toInt32()
        XCTAssertGreaterThan(delta, 5)
    }

    // MARK: letterSpacing

    func testLetterSpacingDefaultAndParsing() {
        makeCanvas("g", 10, 10)
        XCTAssertEqual(js("g.letterSpacing").toString(), "0px")

        js("g.letterSpacing = '2px';")
        XCTAssertEqual(js("g.letterSpacing").toString(), "2px")

        // Invalid values are ignored; previous value stays, as the spec requires.
        js("g.letterSpacing = 'not a length';")
        XCTAssertEqual(js("g.letterSpacing").toString(), "2px")

        js("g.letterSpacing = '-0.5px';")
        XCTAssertEqual(js("g.letterSpacing").toString(), "-0.5px")

        // Bare 0 is permitted (matches spec); non-zero bare numbers are not.
        js("g.letterSpacing = '0';")
        XCTAssertEqual(js("g.letterSpacing").toString(), "0px")
        js("g.letterSpacing = '5';")
        XCTAssertEqual(js("g.letterSpacing").toString(), "0px", "bare non-zero number is invalid")
    }

    func testLetterSpacingIncreasesMeasureTextWidth() {
        makeCanvas("g", 10, 10)
        js("g.font = 'bold 32px sans-serif';")
        let base = js("g.measureText('HELLO').width").toDouble()
        js("g.letterSpacing = '6px';")
        let spaced = js("g.measureText('HELLO').width").toDouble()
        // Four inter-glyph gaps of 6px = ~24px extra tracking.
        XCTAssertGreaterThan(spaced, base + 18, "letterSpacing must widen measureText reported width")
    }

    func testLetterSpacingSpreadsRenderedGlyphs() throws {
        makeCanvas("a", 400, 60)
        makeCanvas("b", 400, 60)
        js("""
        a.fillStyle = 'white'; a.fillRect(0, 0, 400, 60);
        a.fillStyle = 'black'; a.font = 'bold 40px sans-serif'; a.fillText('MMMMMM', 10, 48);
        b.fillStyle = 'white'; b.fillRect(0, 0, 400, 60);
        b.fillStyle = 'black'; b.font = 'bold 40px sans-serif'; b.letterSpacing = '8px'; b.fillText('MMMMMM', 10, 48);
        """)
        // Find the right-most dark pixel in each. Spaced text must reach further right than unspaced.
        let edgeA = js("""
        (() => {
          var d = a.getImageData(0, 0, 400, 60).data;
          for (var x = 399; x >= 0; x--) {
            for (var y = 0; y < 60; y++) {
              if (d[(y * 400 + x) * 4] < 128) return x;
            }
          }
          return -1;
        })()
        """).toInt32()
        let edgeB = js("""
        (() => {
          var d = b.getImageData(0, 0, 400, 60).data;
          for (var x = 399; x >= 0; x--) {
            for (var y = 0; y < 60; y++) {
              if (d[(y * 400 + x) * 4] < 128) return x;
            }
          }
          return -1;
        })()
        """).toInt32()
        XCTAssertGreaterThan(edgeA, 0)
        XCTAssertGreaterThan(edgeB, edgeA + 30, "spaced text spreads further right (\(edgeA) -> \(edgeB))")
    }

    func testLetterSpacingSavedAndRestored() {
        makeCanvas("g", 10, 10)
        js("g.font = 'bold 24px sans-serif';")
        let base = js("g.measureText('WW').width").toDouble()
        js("g.save(); g.letterSpacing = '12px';")
        let spaced = js("g.measureText('WW').width").toDouble()
        XCTAssertGreaterThan(spaced, base + 10)
        js("g.restore();")
        XCTAssertEqual(js("g.letterSpacing").toString(), "0px", "save/restore reverts letter spacing")
        let restored = js("g.measureText('WW').width").toDouble()
        XCTAssertEqual(restored, base, accuracy: 0.5, "restored spacing matches the original measure")
    }

    // MARK: CanvasPattern.setTransform

    func testCanvasPatternSetTransformShiftsPatternOriginWithoutAffectingCTM() {
        // A 2×1 source: red at (0, 0), green at (1, 0). Tiled under `repeat`, column parity would alternate.
        // Applying `setTransform(translate(1, 0))` shifts the pattern origin so what was at x=1 lands at x=0.
        makeCanvas("src", 2, 1)
        js("""
        src.fillStyle = 'red'; src.fillRect(0, 0, 1, 1);
        src.fillStyle = '#00ff00'; src.fillRect(1, 0, 1, 1);
        """)
        makeCanvas("g", 8, 2)
        js("""
        var pat = g.createPattern(srcCanvas, 'repeat');
        g.fillStyle = pat;
        // Baseline: red at even x, green at odd.
        g.fillRect(0, 0, 8, 1);
        pat.setTransform(new DOMMatrix().translate(1, 0));
        g.fillRect(0, 1, 8, 1);
        """)
        assertPixel(0, 0, [255, 0, 0, 255], "baseline origin: red at x=0")
        assertPixel(1, 0, [0, 255, 0, 255])
        assertPixel(0, 1, [0, 255, 0, 255], "shifted origin: green at x=0")
        assertPixel(1, 1, [255, 0, 0, 255])

        // CTM must be unchanged after setTransform.
        let identity = js("""
        (() => {
          var m = g.getTransform();
          return [m.a, m.b, m.c, m.d, m.e, m.f];
        })()
        """).toArray() as? [Double] ?? []
        XCTAssertEqual(identity, [1, 0, 0, 1, 0, 0], "CanvasPattern.setTransform must not alter the context CTM")
    }

    func testCanvasPatternSetTransformAcceptsDOMMatrixReadOnlyAndPlainObject() {
        makeCanvas("src", 2, 1)
        js("""
        src.fillStyle = '#0000ff'; src.fillRect(0, 0, 1, 1);
        src.fillStyle = '#ffff00'; src.fillRect(1, 0, 1, 1);
        """)
        makeCanvas("g", 4, 1)
        js("""
        var pat = g.createPattern(srcCanvas, 'repeat');
        g.fillStyle = pat;
        // Plain {a, b, c, d, e, f} literal.
        pat.setTransform({ a: 1, b: 0, c: 0, d: 1, e: 1, f: 0 });
        g.fillRect(0, 0, 4, 1);
        """)
        assertPixel(0, 0, [255, 255, 0, 255], "yellow shifted into x=0")
        assertPixel(1, 0, [0, 0, 255, 255])

        // DOMMatrixReadOnly instance.
        js("""
        pat.setTransform(new DOMMatrixReadOnly([1, 0, 0, 1, 0, 0]));
        g.clearRect(0, 0, 4, 1);
        g.fillRect(0, 0, 4, 1);
        """)
        assertPixel(0, 0, [0, 0, 255, 255], "identity restored via DOMMatrixReadOnly")

        // No-argument call resets to identity.
        js("""
        pat.setTransform({ e: 1 });
        pat.setTransform();
        g.clearRect(0, 0, 4, 1);
        g.fillRect(0, 0, 4, 1);
        """)
        assertPixel(0, 0, [0, 0, 255, 255], "setTransform() with no args resets to identity")
    }

    func testCanvasPatternSetTransformWithNonFiniteValuesCollapsesToIdentity() {
        makeCanvas("src", 2, 1)
        js("""
        src.fillStyle = '#ff00ff'; src.fillRect(0, 0, 1, 1);
        src.fillStyle = '#00ffff'; src.fillRect(1, 0, 1, 1);
        """)
        makeCanvas("g", 2, 1)
        js("""
        var pat = g.createPattern(srcCanvas, 'repeat');
        g.fillStyle = pat;
        pat.setTransform({ a: 1, b: 0, c: 0, d: 1, e: NaN, f: 0 });
        g.fillRect(0, 0, 2, 1);
        """)
        // NaN translation falls back to identity: red at x=0.
        assertPixel(0, 0, [255, 0, 255, 255], "non-finite components collapse to identity")
        assertPixel(1, 0, [0, 255, 255, 255])
    }

    func testDrawQRPreservesFullRGBColors() {
        makeCanvas("g", 120, 120)
        js("""
        g.clearRect(0, 0, 120, 120);
        globalThis.__qrOk = CouchKit.drawQR(g, 'http://192.168.1.23:7742/pad', 10, 10, 100, '#112233', '#f7f1e3');
        var d = g.getImageData(10, 10, 100, 100).data;
        var hasDark = false;
        for (var i = 0; i < d.length; i += 4) {
          if (Math.abs(d[i] - 0x11) <= 2 && Math.abs(d[i + 1] - 0x22) <= 2 && Math.abs(d[i + 2] - 0x33) <= 2 && d[i + 3] === 255) {
            hasDark = true;
            break;
          }
        }
        globalThis.__qrHasDark = hasDark;
        """)
        XCTAssertTrue(ctx.evaluateScript("globalThis.__qrOk").toBool(), "drawQR should succeed")
        // Quiet-zone corner pixel must preserve all 3 channels of #f7f1e3 (especially blue = 0xe3 = 227).
        assertPixel(11, 11, [0xf7, 0xf1, 0xe3, 255], "QR quiet-zone background preserves RGB including blue channel")
        XCTAssertTrue(ctx.evaluateScript("globalThis.__qrHasDark").toBool(), "QR dark modules preserve full RGB (#112233)")
    }
}
