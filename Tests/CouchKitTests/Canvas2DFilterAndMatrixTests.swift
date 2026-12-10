import XCTest
import CoreGraphics
import JavaScriptCore
@testable import CouchKit

/// Pixel-level checks for `ctx.filter`, SVG path data in `Path2D`, and `DOMMatrix` / `ctx.getTransform()`.
/// Same harness as Canvas2DParityTests: offscreen canvases (antialiasing off) read back via `getImageData`.
final class Canvas2DFilterAndMatrixTests: XCTestCase {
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

    private func makeCanvas(_ w: Int, _ h: Int, _ name: String = "g") {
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

    private func alpha(_ x: Int, _ y: Int) -> Int {
        return px(x, y).last ?? -1
    }

    private func numbers(_ script: String, file: StaticString = #filePath, line: UInt = #line) -> [Double] {
        return (js(script, file: file, line: line).toArray() ?? []).compactMap { ($0 as? NSNumber)?.doubleValue }
    }

    private func assertNumbers(_ script: String, _ expected: [Double], accuracy: Double = 1e-9,
                               file: StaticString = #filePath, line: UInt = #line) {
        let actual = numbers(script, file: file, line: line)
        XCTAssertEqual(actual.count, expected.count, "\(script) -> \(actual)", file: file, line: line)
        for (a, e) in zip(actual, expected) {
            if e.isNaN {
                XCTAssertTrue(a.isNaN, "\(script) -> \(actual), expected \(expected)", file: file, line: line)
            } else {
                XCTAssertEqual(a, e, accuracy: accuracy, "\(script) -> \(actual), expected \(expected)", file: file, line: line)
            }
        }
    }

    // MARK: ctx.filter

    func testBlurSoftensSharpEdge() {
        makeCanvas(100, 40)
        js("g.fillStyle = 'red'; g.fillRect(30, 0, 50, 40);")
        XCTAssertEqual(alpha(29, 20), 0, "unfiltered edge is hard")
        XCTAssertEqual(alpha(30, 20), 255)

        js("g.clearRect(0, 0, 100, 40); g.filter = 'blur(4px)'; g.fillRect(30, 0, 50, 40);")
        let edge = alpha(30, 20)
        XCTAssertTrue((100...170).contains(edge), "edge pixel straddles the blurred step: \(edge)")
        let oneSigmaOut = alpha(26, 20)
        XCTAssertTrue((20...70).contains(oneSigmaOut), "1 sigma outside the edge ~16% coverage: \(oneSigmaOut)")
        XCTAssertGreaterThan(alpha(29, 20), 0, "blur spreads past the original edge")
        XCTAssertEqual(alpha(5, 20), 0, "far outside stays transparent")
        assertPixel(55, 20, [255, 0, 0, 255], tolerance: 2, "interior stays solid red")
        let fringe = px(27, 20)
        XCTAssertEqual(fringe[0], 255, accuracy: 3, "blurred fringe keeps its hue: \(fringe)")
        XCTAssertLessThanOrEqual(fringe[1], 3)
    }

    func testGrayscaleDesaturatesPureRed() {
        makeCanvas(40, 20)
        js("g.fillStyle = 'red'; g.filter = 'grayscale(1)'; g.fillRect(0, 0, 20, 20); g.filter = 'grayscale(100%)'; g.fillRect(20, 0, 20, 20);")
        // Rec. 709 luma of pure red: 0.2126 * 255 = 54.2.
        assertPixel(10, 10, [54, 54, 54, 255], tolerance: 2)
        assertPixel(30, 10, [54, 54, 54, 255], tolerance: 2, "percentages are accepted")
        js("g.filter = 'grayscale(0.5)'; g.fillRect(0, 0, 20, 20);")
        assertPixel(10, 10, [155, 27, 27, 255], tolerance: 2, "partial grayscale interpolates toward luma")
    }

    func testInvertFlipsBlackAndWhite() {
        makeCanvas(60, 20)
        js("""
        g.filter = 'invert(1)';
        g.fillStyle = 'black'; g.fillRect(0, 0, 20, 20);
        g.fillStyle = 'white'; g.fillRect(20, 0, 20, 20);
        g.fillStyle = 'rgba(0, 0, 0, 0.5)'; g.fillRect(40, 0, 20, 20);
        """)
        assertPixel(10, 10, [255, 255, 255, 255], tolerance: 1)
        assertPixel(30, 10, [0, 0, 0, 255], tolerance: 1)
        assertPixel(50, 10, [255, 255, 255, 128], tolerance: 2, "colors invert unpremultiplied; alpha is untouched")
    }

    func testBrightnessHalfDarkens() {
        makeCanvas(40, 20)
        js("g.fillStyle = 'red'; g.filter = 'brightness(0.5)'; g.fillRect(0, 0, 20, 20); g.filter = 'brightness(50%)'; g.fillRect(20, 0, 20, 20);")
        assertPixel(10, 10, [128, 0, 0, 255], tolerance: 2)
        assertPixel(30, 10, [128, 0, 0, 255], tolerance: 2)
    }

    func testRemainingColorFunctionsMatchFilterEffectsMatrices() {
        makeCanvas(120, 20)
        js("""
        g.fillStyle = 'white'; g.filter = 'sepia(1)'; g.fillRect(0, 0, 20, 20);
        g.fillStyle = 'red'; g.filter = 'hue-rotate(180deg)'; g.fillRect(20, 0, 20, 20);
        g.filter = 'saturate(0)'; g.fillRect(40, 0, 20, 20);
        g.filter = 'contrast(0)'; g.fillRect(60, 0, 20, 20);
        g.filter = 'opacity(0.5)'; g.fillRect(80, 0, 20, 20);
        g.filter = 'hue-rotate(0.5turn)'; g.fillRect(100, 0, 20, 20);
        """)
        assertPixel(10, 10, [255, 255, 239], tolerance: 2, "sepia(1) of white")
        assertPixel(30, 10, [0, 109, 109, 255], tolerance: 2, "hue-rotate(180deg) of red")
        assertPixel(50, 10, [54, 54, 54, 255], tolerance: 2, "saturate(0) of red")
        assertPixel(70, 10, [128, 128, 128, 255], tolerance: 2, "contrast(0) is mid gray")
        assertPixel(90, 10, [255, 0, 0, 128], tolerance: 2, "opacity(0.5) halves alpha")
        assertPixel(110, 10, [0, 109, 109, 255], tolerance: 2, "turn units")
    }

    func testChainedFiltersApplyLeftToRightAndClampBetweenSteps() {
        makeCanvas(60, 20)
        js("""
        g.fillStyle = 'black'; g.filter = 'invert(1) brightness(0.5)'; g.fillRect(0, 0, 20, 20);
        g.fillStyle = 'white'; g.filter = 'brightness(2) brightness(0.5)'; g.fillRect(20, 0, 20, 20);
        g.fillStyle = 'red'; g.filter = 'blur(2px) grayscale(1)'; g.fillRect(40, 0, 20, 20);
        """)
        assertPixel(10, 10, [128, 128, 128, 255], tolerance: 2, "invert then darken")
        assertPixel(30, 10, [128, 128, 128, 255], tolerance: 2, "brightness(2) clamps at white before brightness(0.5)")
        assertPixel(50, 10, [54, 54, 54, 255], tolerance: 3, "blur then grayscale")
        XCTAssertGreaterThan(alpha(39, 10), 0, "the blur in the chain still spreads")
    }

    func testFilterSaveRestoreGetterAndInvalidValues() {
        makeCanvas(40, 20)
        XCTAssertEqual(js("g.filter").toString(), "none")
        js("g.filter = 'blur(2px)'; g.save(); g.filter = 'invert(1)';")
        XCTAssertEqual(js("g.filter").toString(), "invert(1)")
        js("g.restore();")
        XCTAssertEqual(js("g.filter").toString(), "blur(2px)", "restore() brings back the saved filter")

        js("g.filter = 'none'; g.save(); g.filter = 'invert(1)'; g.restore(); g.fillStyle = 'black'; g.fillRect(0, 0, 10, 10);")
        assertPixel(5, 5, [0, 0, 0, 255], "native filter state is restored too")
        XCTAssertEqual(alpha(10, 5), 0, "edges stay hard once the filter is back to none")

        for bad in ["bogus(3)", "blur(-1px)", "blur(3em)", "hue-rotate(90)", "brightness(-1)", "invert(1) nope", ""] {
            js("g.filter = 'sepia(1)'; g.filter = '\(bad)';")
            XCTAssertEqual(js("g.filter").toString(), "sepia(1)", "'\(bad)' must be ignored")
        }
        js("g.filter = 'BLUR(1PX)  Brightness(1.2)';")
        XCTAssertEqual(js("g.filter").toString(), "BLUR(1PX)  Brightness(1.2)", "reads back as assigned")
        js("g.reset();")
        XCTAssertEqual(js("g.filter").toString(), "none", "reset() clears the filter")
    }

    func testFilterDisablesDirectPixelFastPathsButNotClearRect() throws {
        let cv = CouchBitmapCanvas(id: 99)
        cv.resize(w: 16, h: 16)
        cv.setFill(r: 255, g: 0, b: 0, a: 255)
        XCTAssertNil(cv.state.filter, "default filter is none")
        XCTAssertTrue(cv.fillRectFast(x: 0, y: 0, w: 4, h: 4))
        cv.state.filter = try XCTUnwrap(CanvasFilter(encoded: [7, 1]))
        XCTAssertFalse(cv.state.allowsDirectPixelDraw)
        XCTAssertFalse(cv.fillRectFast(x: 0, y: 0, w: 4, h: 4), "filters bypass the fillRect fast path")
        XCTAssertFalse(cv.drawImageFast(src: CouchBitmapCanvas(id: 98), sx: 0, sy: 0, sw: 1, sh: 1, dx: 0, dy: 0, dw: 1, dh: 1))
        XCTAssertTrue(cv.clearRectFast(x: 0, y: 0, w: 4, h: 4), "clearRect ignores filters and keeps its fast path")
        XCTAssertNil(CanvasFilter(encoded: []), "an empty chain is 'none'")
        XCTAssertNil(CanvasFilter(encoded: [42, 1]), "unknown opcodes are rejected")

        makeCanvas(20, 20)
        js("g.fillStyle = 'white'; g.fillRect(0, 0, 20, 20); g.filter = 'invert(1) blur(3px)'; g.clearRect(5, 5, 10, 10);")
        assertPixel(10, 10, [0, 0, 0, 0], "clearRect is never filtered")
        assertPixel(2, 2, [255, 255, 255, 255])
        js("g.filter = 'blur(0) brightness(1)'; g.clearRect(0, 0, 20, 20); g.fillRect(4, 4, 8, 8);")
        XCTAssertEqual(js("g.filter").toString(), "blur(0) brightness(1)")
        assertPixel(4, 4, [255, 255, 255, 255], "identity-only filter lists render unfiltered")
        XCTAssertEqual(alpha(3, 4), 0)
    }

    func testFilteredDrawHonorsGlobalAlphaCompositeAndClip() {
        makeCanvas(60, 20)
        js("""
        g.filter = 'invert(1)'; g.globalAlpha = 0.5; g.fillStyle = 'black'; g.fillRect(0, 0, 20, 20);
        g.globalAlpha = 1; g.fillStyle = 'white'; g.fillRect(20, 0, 20, 20);
        g.globalCompositeOperation = 'destination-out'; g.fillStyle = 'red'; g.fillRect(25, 0, 5, 20);
        g.globalCompositeOperation = 'source-over';
        g.save(); g.beginPath(); g.rect(40, 0, 10, 20); g.clip();
        g.filter = 'blur(6px)'; g.fillStyle = 'blue'; g.fillRect(40, 0, 20, 20); g.restore();
        """)
        assertPixel(10, 10, [255, 255, 255, 128], tolerance: 2, "filter first, then globalAlpha")
        assertPixel(22, 10, [0, 0, 0, 255], tolerance: 1)
        XCTAssertEqual(alpha(27, 10), 0, "composite operation applies to the filtered result")
        XCTAssertGreaterThan(alpha(45, 10), 0)
        XCTAssertEqual(alpha(52, 10), 0, "blur never escapes the clip")
        assertPixel(38, 10, [0, 0, 0, 255], "nor bleeds left of it onto the neighbouring fill")
    }

    func testFilterAppliesToPathsStrokesImagesAndText() throws {
        makeCanvas(20, 20, "s")
        js("s.fillStyle = 'red'; s.fillRect(0, 0, 20, 20);")
        makeCanvas(100, 60)
        js("""
        g.filter = 'grayscale(1)';
        g.fillStyle = 'red'; g.beginPath(); g.arc(15, 15, 10, 0, Math.PI * 2); g.fill();
        g.strokeStyle = 'red'; g.lineWidth = 6; g.beginPath(); g.moveTo(30, 15); g.lineTo(60, 15); g.stroke();
        g.drawImage(sCanvas, 70, 5);
        g.drawImage(sCanvas, 0, 0, 20, 20, 0, 35, 40, 20);
        g.filter = 'invert(1)'; g.fillStyle = 'black'; g.font = 'bold 20px sans-serif'; g.fillText('MM', 50, 55);
        """)
        assertPixel(15, 15, [54, 54, 54, 255], tolerance: 2, "path fill")
        assertPixel(45, 15, [54, 54, 54, 255], tolerance: 2, "path stroke")
        assertPixel(80, 15, [54, 54, 54, 255], tolerance: 2, "drawImage (fast-path shape) goes through the filter")
        assertPixel(20, 45, [54, 54, 54, 255], tolerance: 2, "scaled drawImage")
        let data = try XCTUnwrap(js("Array.from(g.getImageData(50, 35, 50, 25).data)").toArray() as? [Int])
        let glyphPixels = stride(from: 0, to: data.count, by: 4).filter { data[$0 + 3] == 255 }
        XCTAssertFalse(glyphPixels.isEmpty, "text is drawn")
        XCTAssertTrue(glyphPixels.allSatisfy { data[$0] > 200 && data[$0 + 1] > 200 }, "black text inverts to white")
    }

    func testFilterOnMainCanvasWithTransformAndShadow() {
        js("var m = CouchKit.canvas.getContext('2d');")
        js("""
        m.translate(100, 100); m.scale(2, 2);
        m.shadowColor = 'blue'; m.shadowOffsetX = 30;
        m.filter = 'invert(1)'; m.fillStyle = 'black'; m.fillRect(0, 0, 10, 10);
        """)
        assertPixel(110, 110, [255, 255, 255, 255], tolerance: 1, ctx: "m", "filtered fill respects the transform")
        assertPixel(135, 110, [0, 0, 255, 255], tolerance: 1, ctx: "m", "shadow is cast from the filtered image")
        assertPixel(95, 110, [0, 0, 0, 0], ctx: "m")
    }

    // MARK: Path2D SVG path data

    func testSvgPathRectFillsExactPixels() {
        makeCanvas(100, 100)
        js("g.fillStyle = 'red'; g.fill(new Path2D('M 10 10 H 50 V 50 H 10 Z'));")
        assertPixel(10, 10, [255, 0, 0, 255])
        assertPixel(49, 49, [255, 0, 0, 255])
        assertPixel(30, 30, [255, 0, 0, 255])
        assertPixel(9, 30, [0, 0, 0, 0])
        assertPixel(50, 30, [0, 0, 0, 0])
        assertPixel(30, 50, [0, 0, 0, 0])
        assertPixel(30, 9, [0, 0, 0, 0])

        js("g.clearRect(0, 0, 100, 100); g.fill(new Path2D('m60,10l30,0 v30 h-30z M10 60 40 60 40 90 10 90z'));")
        assertPixel(60, 10, [255, 0, 0, 255], "relative commands")
        assertPixel(89, 39, [255, 0, 0, 255])
        assertPixel(90, 20, [0, 0, 0, 0])
        assertPixel(25, 75, [255, 0, 0, 255], "implicit lineto after moveto")
        assertPixel(41, 75, [0, 0, 0, 0])
    }

    func testSvgArcsFillExactHalfDisks() {
        makeCanvas(100, 100)
        // Sweep 1 runs clockwise on screen: top -> right -> bottom.
        js("g.fillStyle = 'red'; g.fill(new Path2D('M 50 10 A 40 40 0 0 1 50 90 Z'));")
        assertPixel(85, 50, [255, 0, 0, 255])
        assertPixel(52, 50, [255, 0, 0, 255])
        assertPixel(50, 12, [255, 0, 0, 255])
        assertPixel(15, 50, [0, 0, 0, 0])
        assertPixel(48, 50, [0, 0, 0, 0])
        assertPixel(80, 18, [0, 0, 0, 0], "corner outside the circle")
        assertPixel(91, 50, [0, 0, 0, 0])

        js("g.clearRect(0, 0, 100, 100); g.fill(new Path2D('M50,10a40,40,0,1,0,0,80z'));")
        assertPixel(15, 50, [255, 0, 0, 255], "sweep 0 runs counterclockwise: the left half")
        assertPixel(85, 50, [0, 0, 0, 0])

        js("g.clearRect(0, 0, 100, 100); g.fill(new Path2D('M10 50a1 1 0 0150 0 30 30 0 0 1 30 0'));")
        // Packed flags; radius 1 is too small for the 50px chord, so it scales up to a half circle (r = 25).
        assertPixel(35, 30, [255, 0, 0, 255], "first arc is a half circle bulging up")
        assertPixel(55, 30, [0, 0, 0, 0], "outside r = 25")
        assertPixel(35, 55, [0, 0, 0, 0])
        // Implicit repeat: r = 30 over a 30px chord is a shallow cap (sagitta ~4px).
        assertPixel(75, 47, [255, 0, 0, 255], "second arc's shallow cap")
        assertPixel(75, 44, [0, 0, 0, 0])
    }

    func testSvgRotatedEllipticalArc() {
        makeCanvas(100, 100)
        // rx = 30 along the 90-degree-rotated axis (vertical), ry = 15 horizontal; sweep 1 takes the right side.
        js("g.fillStyle = 'red'; g.fill(new Path2D('M 50 20 A 30 15 90 0 1 50 80 Z'));")
        assertPixel(62, 50, [255, 0, 0, 255])
        assertPixel(68, 50, [0, 0, 0, 0])
        assertPixel(40, 50, [0, 0, 0, 0])
        assertPixel(52, 25, [255, 0, 0, 255])
        assertPixel(62, 30, [0, 0, 0, 0], "elliptical, not circular")
    }

    func testSvgCurvesSmoothReflectionAndErrorRecovery() {
        makeCanvas(100, 100)
        js("g.fillStyle = 'red'; g.fill(new Path2D('M10 50 C 10 10 50 10 50 50 S 90 90 90 50 Z'));")
        assertPixel(30, 30, [255, 0, 0, 255], "cubic hump above (apex y = 20)")
        assertPixel(30, 15, [0, 0, 0, 0])
        assertPixel(70, 70, [255, 0, 0, 255], "S reflects the control point below (apex y = 80)")
        assertPixel(70, 30, [0, 0, 0, 0])

        js("g.clearRect(0, 0, 100, 100); g.fill(new Path2D('M10 50 Q 30 10 50 50 T 90 50 Z'));")
        assertPixel(30, 40, [255, 0, 0, 255], "quadratic hump above (apex y = 30)")
        assertPixel(30, 25, [0, 0, 0, 0])
        assertPixel(70, 60, [255, 0, 0, 255], "T reflects below (apex y = 70)")
        assertPixel(70, 75, [0, 0, 0, 0])

        js("g.clearRect(0, 0, 100, 100); g.fill(new Path2D('M 10 10 L 90 10 L 90 90 X 0 0 L 10 90'));")
        assertPixel(80, 20, [255, 0, 0, 255], "segments before the error are kept")
        assertPixel(20, 80, [0, 0, 0, 0], "segments after the error are dropped")

        js("g.clearRect(0, 0, 100, 100); g.fill(new Path2D('L 10 10 90 90 10 90'));")
        assertPixel(20, 80, [0, 0, 0, 0], "path data must start with a moveto")
        js("new Path2D(''); new Path2D('M'); new Path2D('M 1e2.5.5 L-.5-.5z');")
    }

    func testPath2DAddPathWithDOMMatrix() {
        makeCanvas(100, 60)
        js("""
        var sq = new Path2D('M0 0h10v10h-10z');
        var p = new Path2D(); p.addPath(sq); p.addPath(sq, new DOMMatrix().translate(40, 0).scale(2));
        p.addPath(sq, { e: 80, f: 40 });
        p.addPath(sq, new DOMMatrix([1, 0, 0, 1, NaN, 0]));
        g.fillStyle = 'lime'; g.fill(p);
        """)
        assertPixel(5, 5, [0, 255, 0, 255])
        assertPixel(59, 19, [0, 255, 0, 255], "translated and doubled")
        assertPixel(61, 5, [0, 0, 0, 0])
        assertPixel(85, 45, [0, 255, 0, 255], "plain matrix dictionaries still work")
        assertPixel(15, 5, [0, 0, 0, 0])
    }

    // MARK: DOMMatrix

    func testDOMMatrixConstructorsAndProperties() {
        XCTAssertTrue(js("new DOMMatrix().isIdentity && new DOMMatrix().is2D").toBool())
        assertNumbers("(m => [m.a, m.b, m.c, m.d, m.e, m.f])(new DOMMatrix([1, 2, 3, 4, 5, 6]))", [1, 2, 3, 4, 5, 6])
        assertNumbers("(m => [m.m11, m.m12, m.m21, m.m22, m.m41, m.m42, m.m33, m.m44, m.m13])(new DOMMatrix([1, 2, 3, 4, 5, 6]))",
                      [1, 2, 3, 4, 5, 6, 1, 1, 0])
        assertNumbers("(m => [m.a, m.b, m.c, m.d, m.e, m.f])(new DOMMatrix({ a: 2, d: 3, f: 7 }))", [2, 0, 0, 3, 0, 7])
        assertNumbers("(m => [m.a, m.d, m.e, m.f])(new DOMMatrix('matrix(2, 0, 0, 2, 10, 20)'))", [2, 2, 10, 20])
        assertNumbers("(m => [m.a, m.d, m.e, m.f])(new DOMMatrix('matrix(2 0 0 2 10 20)'))", [2, 2, 10, 20])
        assertNumbers("(m => [m.a, m.d, m.e, m.f])(new DOMMatrix('translate(10px, 20px) scale(2)'))", [2, 2, 10, 20])
        assertNumbers("Array.from(new DOMMatrix([1, 2, 0, 0, 3, 4, 0, 0, 0, 0, 1, 0, 5, 6, 0, 1]).toFloat64Array())",
                      [1, 2, 0, 0, 3, 4, 0, 0, 0, 0, 1, 0, 5, 6, 0, 1])
        XCTAssertEqual(js("new DOMMatrix([1, 2, 3, 4, 5, 6]).toFloat32Array().length").toInt32(), 16)
        XCTAssertEqual(js("new DOMMatrix([1, 2, 3, 4, 5, 6]).toString()").toString(), "matrix(1, 2, 3, 4, 5, 6)")
        XCTAssertEqual(js("String(new DOMMatrix('none'))").toString(), "matrix(1, 0, 0, 1, 0, 0)")
        XCTAssertTrue(js("(() => { try { new DOMMatrix('bogus(1)'); return false; } catch (e) { return e.name === 'SyntaxError'; } })()").toBool())
        XCTAssertTrue(js("(() => { try { new DOMMatrix([1, 2, 3]); return false; } catch (e) { return e instanceof TypeError; } })()").toBool())

        js("var w = new DOMMatrix(); w.e = 5; w.m42 = 6; w.a = 3;")
        assertNumbers("[w.a, w.m11, w.e, w.f, w.m41]", [3, 3, 5, 6, 5])
        XCTAssertFalse(js("w.isIdentity").toBool())
        XCTAssertTrue(js("DOMMatrix.fromMatrix({ e: 4 }) instanceof DOMMatrix && DOMMatrix.fromMatrix({ e: 4 }).e === 4").toBool())
        XCTAssertTrue(js("DOMMatrix.fromFloat64Array(new Float64Array([1, 0, 0, 1, 9, 9])).f === 9").toBool())
        XCTAssertTrue(js("window.DOMMatrix === DOMMatrix && typeof window.DOMMatrixReadOnly === 'function'").toBool())
        XCTAssertTrue(js("new DOMMatrix() instanceof DOMMatrixReadOnly").toBool())
        XCTAssertTrue(js("(() => { const r = new DOMMatrixReadOnly([1, 0, 0, 1, 2, 3]); return typeof r.translateSelf === 'undefined' && r.translate(1, 1) instanceof DOMMatrix && r.e === 2; })()").toBool(),
                      "read-only matrices return new mutable matrices and are never changed in place")
    }

    func testDOMMatrixTransformMath() {
        assertNumbers("(p => [p.x, p.y, p.z, p.w])(new DOMMatrix().translate(10, 20).scale(2).transformPoint({ x: 1, y: 1 }))",
                      [12, 22, 0, 1])
        assertNumbers("(p => [p.x, p.y])(new DOMMatrix().rotate(90).transformPoint({ x: 1, y: 0 }))", [0, 1], accuracy: 1e-12)
        assertNumbers("(p => [p.x, p.y])(new DOMMatrix().scale(2, 3, 1, 10, 10).transformPoint({ x: 10, y: 10 }))", [10, 10])
        assertNumbers("(p => [p.x, p.y])(new DOMMatrix().scale(2, 3, 1, 10, 10).transformPoint({ x: 11, y: 11 }))", [12, 13])
        assertNumbers("(m => [m.a, m.b, m.c, m.d])(new DOMMatrix().skewX(45))", [1, 0, 1, 1], accuracy: 1e-12)
        assertNumbers("(m => [m.a, m.b, m.c, m.d])(new DOMMatrix().skewY(45))", [1, 1, 0, 1], accuracy: 1e-12)
        assertNumbers("(m => [m.a, m.d])(new DOMMatrix().flipX())", [-1, 1])
        assertNumbers("(m => [m.a, m.d])(new DOMMatrix().flipY())", [1, -1])

        // multiply(n) applies n first; preMultiplySelf(n) applies n last.
        js("var T = new DOMMatrix().translate(10, 0), S = new DOMMatrix().scale(2);")
        assertNumbers("(p => [p.x, p.y])(T.multiply(S).transformPoint({ x: 1, y: 1 }))", [12, 2])
        assertNumbers("(p => [p.x, p.y])(new DOMMatrix(T).preMultiplySelf(S).transformPoint({ x: 1, y: 1 }))", [22, 2])
        assertNumbers("(m => [m.e])(new DOMMatrix(T).multiplySelf(S).multiplySelf())", [10])
        XCTAssertTrue(js("T.e === 10 && S.a === 2").toBool(), "non-Self methods leave the receiver alone")

        js("var M = new DOMMatrix().translate(7, -3).rotate(33).scale(1.5, 0.5).skewX(10);")
        assertNumbers("(m => [m.a, m.b, m.c, m.d, m.e, m.f])(M.multiply(M.inverse()))", [1, 0, 0, 1, 0, 0], accuracy: 1e-12)
        assertNumbers("(p => [p.x, p.y])(M.inverse().transformPoint(M.transformPoint({ x: 3, y: 4 })))", [3, 4], accuracy: 1e-12)
        assertNumbers("(m => [m.a, m.e])(new DOMMatrix([2, 0, 0, 2, 4, 6]).invertSelf())", [0.5, -2])
        assertNumbers("(m => [m.a, m.b, m.c, m.d, m.e, m.f])(new DOMMatrix([1, 2, 2, 4, 0, 0]).inverse())",
                      [.nan, .nan, .nan, .nan, .nan, .nan])
        assertNumbers("(m => [m.a, m.e, m.f])(new DOMMatrix().translateSelf(5, 6).scaleSelf(3).rotateSelf(0))", [3, 5, 6])
    }

    func testGetTransformReturnsDOMMatrixReflectingTransformStack() {
        makeCanvas(100, 100)
        XCTAssertTrue(js("g.getTransform() instanceof DOMMatrix && g.getTransform().isIdentity").toBool())
        js("g.translate(10, 20); g.rotate(Math.PI / 2); g.scale(2, 3);")
        assertNumbers("(m => [m.a, m.b, m.c, m.d, m.e, m.f])(g.getTransform())",
                      numbers("(m => [m.a, m.b, m.c, m.d, m.e, m.f])(new DOMMatrix().translate(10, 20).rotate(90).scale(2, 3))"),
                      accuracy: 1e-6)
        js("g.save(); g.translate(5, 5);")
        assertNumbers("(m => [m.e, m.f])(g.getTransform())", [-5, 30], accuracy: 1e-6)
        js("g.restore();")
        assertNumbers("(m => [m.e, m.f])(g.getTransform())", [10, 20], accuracy: 1e-6)
        js("var snap = g.getTransform(); snap.translateSelf(100, 100);")
        assertNumbers("(m => [m.e, m.f])(g.getTransform())", [10, 20], accuracy: 1e-6)

        js("g.setTransform(new DOMMatrix().translate(30, 30).scale(2)); g.fillStyle = 'red'; g.fillRect(0, 0, 5, 5);")
        assertPixel(39, 39, [255, 0, 0, 255])
        assertPixel(41, 41, [0, 0, 0, 0])
        assertPixel(29, 29, [0, 0, 0, 0])

        // Map a canvas pixel back into user space with the inverse, then draw there.
        js("""
        g.setTransform(new DOMMatrix().translate(60, 10).rotate(90));
        var user = g.getTransform().inverse().transformPoint({ x: 70, y: 70 });
        g.fillStyle = 'blue'; g.fillRect(user.x - 1, user.y - 1, 2, 2);
        """)
        assertPixel(70, 70, [0, 0, 255, 255], tolerance: 0)
        assertPixel(60, 60, [0, 0, 0, 0])
    }
}
