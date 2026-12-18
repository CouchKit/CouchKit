import XCTest
import CoreGraphics
import IOSurface
import JavaScriptCore
@testable import CouchKit

/// Pixel-level checks for the Canvas2D surface implemented by couchkit-shim.js + CouchCanvasEngine.
/// Drawing happens on offscreen canvases (antialiasing off by default, so edges are pixel-exact) and is read
/// back through `getImageData`, which returns unpremultiplied RGBA like a browser.
final class Canvas2DParityTests: XCTestCase {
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

    private func makeCanvas(_ w: Int, _ h: Int) {
        makeCanvas("g", w, h)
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

    private func alpha(_ x: Int, _ y: Int, _ ctxName: String = "g") -> Int {
        return px(x, y, ctxName).last ?? -1
    }

    private func string(_ script: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        return js(script, file: file, line: line).toString()
    }

    private func bool(_ script: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        return js(script, file: file, line: line).toBool()
    }

    // MARK: Curves & arcs

    func testQuadraticCurveFillsCurveNotControlPolygon() {
        makeCanvas(100, 100)
        js("g.fillStyle = 'red'; g.beginPath(); g.moveTo(10, 90); g.quadraticCurveTo(50, -30, 90, 90); g.closePath(); g.fill();")
        // Curve apex is y = 30 at x = 50; the control polygon would reach y = -30.
        assertPixel(50, 40, [255, 0, 0, 255])
        assertPixel(50, 20, [0, 0, 0, 0], "control polygon region must stay empty")
        assertPixel(50, 85, [255, 0, 0, 255])
    }

    func testBezierCurveFillsCurveNotControlPolygon() {
        makeCanvas(100, 100)
        js("g.fillStyle = 'blue'; g.beginPath(); g.moveTo(10, 90); g.bezierCurveTo(10, 10, 90, 10, 90, 90); g.closePath(); g.fill();")
        // Apex y = 30 at x = 50.
        assertPixel(50, 35, [0, 0, 255, 255])
        assertPixel(50, 24, [0, 0, 0, 0])
        assertPixel(15, 20, [0, 0, 0, 0], "control point corner must stay empty")
    }

    func testCurvesWithoutCurrentPointStartImplicitSubpath() {
        makeCanvas(40, 40)
        js("""
        g.fillStyle = 'lime';
        g.beginPath(); g.quadraticCurveTo(0, 0, 30, 0); g.lineTo(30, 30); g.lineTo(0, 30); g.closePath(); g.fill();
        """)
        assertPixel(15, 15, [0, 255, 0, 255])
        js("g.beginPath(); g.bezierCurveTo(1, 1, 2, 2, 3, 3); g.arcTo(5, 5, 10, 0, 4);")
    }

    func testArcToRoundsCorner() {
        makeCanvas(100, 100)
        js("""
        g.fillStyle = '#00ff00';
        g.beginPath(); g.moveTo(10, 10); g.arcTo(90, 10, 90, 90, 40); g.lineTo(90, 90); g.lineTo(10, 90); g.closePath(); g.fill();
        """)
        assertPixel(87, 13, [0, 0, 0, 0], "corner outside the 40px fillet stays empty")
        assertPixel(60, 30, [0, 255, 0, 255])
        assertPixel(85, 60, [0, 255, 0, 255])
        assertPixel(12, 12, [0, 255, 0, 255])
    }

    func testArcToNegativeRadiusThrowsIndexSizeError() {
        makeCanvas(10, 10)
        XCTAssertEqual(string("(() => { try { g.arcTo(0, 0, 1, 1, -1); return 'none'; } catch (e) { return e.name; } })()"), "IndexSizeError")
        XCTAssertEqual(string("(() => { try { g.ellipse(0, 0, -1, 1, 0, 0, 1); return 'none'; } catch (e) { return e.name; } })()"), "IndexSizeError")
    }

    func testEllipseHonorsCounterclockwiseAndRotation() {
        makeCanvas(100, 100)
        js("g.fillStyle = 'red'; g.beginPath(); g.ellipse(50, 50, 40, 20, 0, 0, Math.PI, false); g.fill();")
        assertPixel(50, 65, [255, 0, 0, 255], "clockwise 0..π covers the lower half (y-down)")
        assertPixel(50, 35, [0, 0, 0, 0])

        js("g.clearRect(0, 0, 100, 100); g.beginPath(); g.ellipse(50, 50, 40, 20, 0, 0, Math.PI, true); g.fill();")
        assertPixel(50, 35, [255, 0, 0, 255], "counterclockwise 0..π covers the upper half")
        assertPixel(50, 65, [0, 0, 0, 0])

        js("g.clearRect(0, 0, 100, 100); g.beginPath(); g.ellipse(50, 50, 40, 10, Math.PI / 2, 0, Math.PI * 2); g.fill();")
        assertPixel(50, 82, [255, 0, 0, 255], "rotated 90°: major axis is vertical")
        assertPixel(82, 50, [0, 0, 0, 0])
    }

    // MARK: Dashes & line state

    func testDashCoarseBoundPreservesTightDecisions() {
        let path = CGMutablePath()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: 299_999.9, y: 0))
        path.move(to: CGPoint(x: 4, y: 5))
        path.addCurve(to: CGPoint(x: 7, y: 3), control1: .zero, control2: CGPoint(x: 8, y: 4))
        path.closeSubpath()
        let dot = CGMutablePath()
        dot.move(to: .zero)
        dot.addLine(to: .zero)
        let patterns: [[CGFloat]] = [
            [0.1, 0.2], [0, 0, 0.1, 0.2], [2, 2, 2, 1000], [0, 0],
            [.leastNonzeroMagnitude, 0], [.greatestFiniteMagnitude, .greatestFiniteMagnitude]
        ]
        for segments in patterns {
            let bound = CouchBitmapCanvas.DashBound(segments)
            for fixture in [path, dot] {
                let tight = bound.count(path: fixture)
                let coarse = bound.count(path: fixture, coarse: true)
                XCTAssertGreaterThanOrEqual(coarse, tight)
                for limit: CGFloat in [0, 1, 2, 5, 1_000_000, tight.nextDown, tight] {
                    XCTAssertEqual(coarse <= limit || tight <= limit, tight <= limit)
                }
            }
        }
    }

    func testAllZeroDashRendersSolid() {
        makeCanvas(100, 120)
        js("""
        g.lineWidth = 2;
        g.font = '32px Helvetica';
        function sample(segments) {
            g.clearRect(0, 0, 100, 120);
            g.setLineDash(segments);
            g.beginPath(); g.moveTo(0, 4); g.lineTo(32, 4); g.stroke();
            g.strokeText('OO', 4, 48);
            return g.getImageData(0, 0, 100, 60).data;
        }
        var solid = sample([]), dashed = sample([2, 2]), zeros = sample([0, 0, 0, 0]);
        """)
        XCTAssertTrue(bool("solid.some((v, i) => v !== dashed[i])"))
        XCTAssertTrue(bool("solid.every((v, i) => v === zeros[i])"))
        XCTAssertEqual(px(3, 4)[3], 255)
        XCTAssertTrue(bool("zeros.slice(100 * 10 * 4).some(v => v !== 0)"))
    }

    func testDashFractionalRounding() {
        let bound = CouchBitmapCanvas.DashBound([0.1, 0.2])
        let length: CGFloat = 299_999.9
        XCTAssertEqual(bound.count(length: length.nextDown), 1_000_000)
        XCTAssertEqual(bound.count(length: length), 1_000_001)
        XCTAssertEqual(bound.count(length: length.nextUp), 1_000_001)
        let dots = CouchBitmapCanvas.DashBound([0, 0, 0.1, 0.2])
        XCTAssertEqual(dots.count(length: 0), 2)
        XCTAssertEqual(dots.count(length: length), 2_000_001)
    }

    func testDashCacheFollowsCanvasState() {
        makeCanvas(100, 120)
        setDashBudget(3)
        js("""
        function line() {
            g.beginPath(); g.moveTo(0, 4); g.lineTo(16, 4); g.stroke();
        }
        function replay() { g.clearRect(0, 0, 100, 120); g.drawList(lines); }
        g.beginDrawList(); line(); var lines = g.endDrawList();
        g.lineWidth = 2; g.setLineDash([2, 10]); replay();
        """)
        XCTAssertEqual(px(3, 4)[3], 0)
        js("g.save(); g.setLineDash([2, 2]); replay()")
        XCTAssertEqual(px(3, 4)[3], 255)
        js("g.restore(); replay()")
        XCTAssertEqual(px(3, 4)[3], 0)
        js("gCanvas.width = 100; g.lineWidth = 2; line()")
        XCTAssertEqual(px(3, 4)[3], 255)
        js("g.clearRect(0, 0, 100, 120); g.setLineDash([2, 2]); line()")
        XCTAssertEqual(px(3, 4)[3], 255)
    }

    func testDashBoundAtProductionLimit() {
        let limit = CouchBitmapCanvas(id: 0).maxDashCount
        XCTAssertEqual(limit, 1_000_000)
        let dense = CouchBitmapCanvas.DashBound([2, 2, 2, 1000])
        XCTAssertEqual(dense.count(length: 7) * 500_000, limit)
        XCTAssertGreaterThan(dense.count(length: 7) * 500_001, limit)
        XCTAssertGreaterThan(dense.count(length: 499_999 * 1006 + 7) + 1, limit)
        let uniform = CouchBitmapCanvas.DashBound([2, 2])
        XCTAssertEqual(uniform.count(length: 3_999_997), limit)
        XCTAssertGreaterThan(uniform.count(length: 3_999_999), limit)
        XCTAssertEqual(CouchBitmapCanvas.DashBound([0, 0, 0, 10]).count(length: 0), 2)
        XCTAssertEqual(CouchBitmapCanvas.DashBound([1, 0, 1, 0]).count(length: 1), 3)
        XCTAssertEqual(dense.count(length: .nan), .infinity)
        XCTAssertEqual(dense.count(length: .infinity), .infinity)
        XCTAssertEqual(CouchBitmapCanvas.DashBound([.greatestFiniteMagnitude, .greatestFiniteMagnitude])
            .count(length: 1), .infinity)
        XCTAssertEqual(CouchBitmapCanvas.DashBound([.leastNonzeroMagnitude, 0]).count(length: 1), .infinity)
    }

    private func setDashBudget(_ limit: CGFloat) {
        let canvases = engine.canvases.compactMap { $0 }.filter { $0.width == 100 && $0.height == 120 }
        XCTAssertEqual(canvases.count, 1)
        canvases.first?.maxDashCount = limit
    }

    func testDashRestartsAtEachContour() {
        makeCanvas(100, 120)
        js("""
        g.lineWidth = 2;
        g.setLineDash([2, 2, 2, 1000]);
        function rows() {
            g.clearRect(0, 0, 100, 120);
            g.beginPath();
            for (let y of [4, 8, 12]) { g.moveTo(0, y); g.lineTo(7, y); }
            g.stroke();
        }
        rows();
        """)
        for y in [4, 8, 12] {
            XCTAssertEqual(px(2, y)[3], 0)
            XCTAssertEqual(px(4, y)[3], 255)
        }
        setDashBudget(5)
        js("rows()")
        for y in [4, 8, 12] { XCTAssertEqual(px(2, y)[3], 255) }
    }

    func testStrokeTextGlyphCacheFollowsFontPatternAndOccurrences() {
        makeCanvas(100, 120)
        setDashBudget(35)
        js("""
        g.lineWidth = 2;
        function label(size, text) {
            g.clearRect(0, 0, 100, 120);
            g.font = size + 'px Helvetica';
            g.strokeText(text, 2, 90);
            return g.getImageData(0, 0, 100, 120).data;
        }
        function equal(a, b) { return a.every((v, i) => v === b[i]); }
        var small = label(16, 'H'), large = label(96, 'H'), repeated = label(16, 'HHHH');
        g.setLineDash([2, 2]);
        """)
        XCTAssertFalse(bool("equal(small, label(16, 'H'))"))
        XCTAssertTrue(bool("equal(repeated, label(16, 'HHHH'))"))
        XCTAssertTrue(bool("equal(large, label(96, 'H'))"))
        js("g.save(); g.setLineDash([10, 10])")
        XCTAssertFalse(bool("equal(large, label(96, 'H'))"))
        js("g.restore()")
        XCTAssertTrue(bool("equal(large, label(96, 'H'))"))
        XCTAssertFalse(bool("equal(small, label(16, 'H'))"))
    }

    func testStrokeTextBoundsPaintedDashes() {
        makeCanvas(100, 120)
        js("""
        g.font = '96px Helvetica';
        g.lineWidth = 2;
        g.lineDashOffset = 1;
        function sampleText(text, dashed, fill) {
            g.clearRect(0, 0, 100, 120);
            g.setLineDash(dashed ? [2, 2, 2, 1000] : []);
            g[fill ? 'fillText' : 'strokeText'](text, 4, 84);
            return g.getImageData(0, 0, 64, 92).data;
        }
        function samePixels(a, b) { return a.every((v, i) => v === b[i]); }
        """)
        for painted in [false, true] {
            if painted {
                js("""
                var gradient = g.createLinearGradient(0, 0, 100, 0);
                gradient.addColorStop(0, 'red'); gradient.addColorStop(1, 'blue');
                g.strokeStyle = gradient;
                """)
            }
            setDashBudget(100)
            js("var solid = sampleText('OO', false, false), dashed = sampleText('OO', true, false);")
            XCTAssertTrue(bool("solid.some(v => v !== 0)"))
            XCTAssertFalse(bool("samePixels(solid, dashed)"))
            // Two O glyphs have four contours, each restarting with two painted dashes.
            setDashBudget(5)
            XCTAssertTrue(bool("samePixels(solid, sampleText('OO', true, false))"), "painted = \(painted)")
            js("g.beginPath(); g.moveTo(0, 104); g.lineTo(20, 104); g.stroke();")
            XCTAssertEqual(px(0, 104)[3], 255)
            XCTAssertEqual(px(2, 104)[3], 0)
        }
        XCTAssertTrue(bool("samePixels(sampleText('OO', false, true), sampleText('OO', true, true))"))
    }

    func testLineDashRenderingOffsetAndValidation() {
        makeCanvas(100, 20)
        XCTAssertEqual(js("g.getLineDash()").toArray() as? [Int], [])
        js("g.setLineDash([5]);")
        XCTAssertEqual(js("g.getLineDash()").toArray() as? [Int], [5, 5], "odd lists are duplicated")
        js("g.setLineDash([10, 10]); g.setLineDash([4, -1]); g.setLineDash([4, NaN]);")
        XCTAssertEqual(js("g.getLineDash()").toArray() as? [Int], [10, 10], "invalid lists are ignored")
        XCTAssertFalse(bool("g.getLineDash() === g.getLineDash()"), "getLineDash returns a copy")

        js("g.strokeStyle = 'red'; g.lineWidth = 4; g.beginPath(); g.moveTo(0, 10); g.lineTo(100, 10); g.stroke();")
        assertPixel(5, 10, [255, 0, 0, 255])
        assertPixel(15, 10, [0, 0, 0, 0])
        assertPixel(25, 10, [255, 0, 0, 255])

        js("g.clearRect(0, 0, 100, 20); g.lineDashOffset = 5; g.stroke();")
        assertPixel(2, 10, [255, 0, 0, 255])
        assertPixel(8, 10, [0, 0, 0, 0], "offset shifts the dash pattern left by 5")
        assertPixel(18, 10, [255, 0, 0, 255])

        js("g.clearRect(0, 0, 100, 20); g.setLineDash([]); g.stroke();")
        assertPixel(15, 10, [255, 0, 0, 255], "empty dash list strokes solid")
    }

    func testLineDashOffsetAndMiterLimitSaveRestore() {
        makeCanvas(100, 20)
        js("""
        g.setLineDash([10, 10]); g.lineDashOffset = 0; g.miterLimit = 10;
        g.save();
        g.setLineDash([1, 2]); g.lineDashOffset = 3; g.miterLimit = 4; g.lineCap = 'round'; g.lineJoin = 'bevel';
        g.restore();
        """)
        XCTAssertEqual(js("g.getLineDash()").toArray() as? [Int], [10, 10])
        XCTAssertEqual(js("g.lineDashOffset").toInt32(), 0)
        XCTAssertEqual(js("g.miterLimit").toInt32(), 10)
        XCTAssertEqual(string("g.lineCap + ',' + g.lineJoin"), "butt,miter")
        js("g.miterLimit = -1; g.miterLimit = Infinity; g.lineWidth = 0; g.lineWidth = NaN;")
        XCTAssertEqual(js("g.miterLimit").toInt32(), 10)
        XCTAssertEqual(js("g.lineWidth").toInt32(), 1)

        // The native dash pattern must be restored too.
        js("g.strokeStyle = 'red'; g.lineWidth = 4; g.beginPath(); g.moveTo(0, 10); g.lineTo(100, 10); g.stroke();")
        assertPixel(5, 10, [255, 0, 0, 255])
        assertPixel(15, 10, [0, 0, 0, 0])
    }

    // MARK: Transforms

    func testSetTransformTransformResetAndGetTransform() {
        makeCanvas(100, 100)
        js("g.fillStyle = 'red'; g.setTransform(1, 0, 0, 1, 10, 20); g.fillRect(0, 0, 5, 5);")
        assertPixel(12, 22, [255, 0, 0, 255])
        assertPixel(2, 2, [0, 0, 0, 0])
        XCTAssertEqual(js("[g.getTransform().e, g.getTransform().f]").toArray() as? [Int], [10, 20])

        js("g.transform(2, 0, 0, 2, 0, 0); g.fillStyle = 'blue'; g.fillRect(0, 0, 5, 5);")
        XCTAssertEqual(js("(m => [m.a, m.d, m.e, m.f])(g.getTransform())").toArray() as? [Int], [2, 2, 10, 20])
        assertPixel(19, 29, [0, 0, 255, 255], "transform() concatenates onto the current matrix")
        assertPixel(21, 31, [0, 0, 0, 0])

        js("g.resetTransform();")
        XCTAssertTrue(bool("g.getTransform().isIdentity"))
        js("g.setTransform({ a: 1, b: 0, c: 0, d: 1, e: 40, f: 0 }); g.fillStyle = 'lime'; g.fillRect(0, 0, 2, 2);")
        assertPixel(41, 1, [0, 255, 0, 255], "DOMMatrix-like objects are accepted")
        js("g.setTransform(); g.fillRect(60, 0, 2, 2);")
        assertPixel(61, 1, [0, 255, 0, 255], "setTransform() with no arguments resets to identity")
        js("g.setTransform(1, 0, 0, 1, NaN, 0);")
        XCTAssertTrue(bool("g.getTransform().isIdentity"), "non-finite matrices are ignored")
    }

    func testSkewAndRotationBypassAxisAlignedFastPath() {
        makeCanvas(100, 100)
        // Skew x by 0.5: the rect becomes a parallelogram; a direct-pixel fill would paint its bounding box.
        js("g.fillStyle = 'red'; g.setTransform(1, 0, 0.5, 1, 0, 0); g.fillRect(0, 0, 20, 40); g.resetTransform();")
        assertPixel(2, 38, [0, 0, 0, 0], "skewed rect must not be filled as an axis-aligned box")
        assertPixel(30, 38, [255, 0, 0, 255])
        assertPixel(2, 2, [255, 0, 0, 255])

        js("g.clearRect(0, 0, 100, 100); g.translate(50, 50); g.rotate(Math.PI / 4); g.fillRect(-20, -20, 40, 40); g.resetTransform();")
        assertPixel(50, 50, [255, 0, 0, 255])
        assertPixel(32, 32, [0, 0, 0, 0], "rotated square corner region stays empty")
        assertPixel(50, 25, [255, 0, 0, 255], "rotated square reaches its diamond tip")
    }

    func testSingularTransformDrawsNothingAndRecovers() {
        makeCanvas(20, 20)
        js("g.fillStyle = 'red'; g.scale(0, 1); g.fillRect(0, 0, 20, 20); g.beginPath(); g.rect(0, 0, 20, 20); g.fill();")
        assertPixel(10, 10, [0, 0, 0, 0])
        js("g.setTransform(1, 0, 0, 1, 0, 0); g.fillRect(5, 5, 2, 2);")
        assertPixel(6, 6, [255, 0, 0, 255])
    }

    func testMainCanvasSwapCleanlinessTracksFullMatrix() {
        js("var m = CouchKit.canvas.getContext('2d'); m.fillStyle = 'red'; m.fillRect(0, 0, 10, 10);")
        let clean = engine.presentMainDrawable()
        XCTAssertNotNil(clean)
        XCTAssertEqual(CFGetTypeID(clean as CFTypeRef), IOSurfaceGetTypeID(), "identity frame presents zero-copy")

        js("m.setTransform(1, 0.25, 0, 1, 0, 0); m.fillRect(0, 0, 10, 10);")
        let skewed = engine.presentMainDrawable()
        XCTAssertNotNil(skewed)
        XCTAssertEqual(CFGetTypeID(skewed as CFTypeRef), IOSurfaceGetTypeID(), "the CTM is carried across a zero-copy swap")
        // Still skewed after the swap: x = 5 maps y 20..30 to 21.25..31.25, so (5, 20) stays clear.
        js("m.fillStyle = 'blue'; m.fillRect(0, 20, 10, 10);")
        let px = js("Array.from(m.getImageData(5, 20, 1, 1).data).concat(Array.from(m.getImageData(5, 26, 1, 1).data))").toArray() as? [Int]
        XCTAssertEqual(px, [0, 0, 0, 0, 0, 0, 255, 255])

        js("m.setTransform(2, 0, 0, 2, 5, 5); m.resetTransform(); m.fillRect(0, 0, 10, 10);")
        let reset = engine.presentMainDrawable()
        XCTAssertEqual(CFGetTypeID(reset as CFTypeRef), IOSurfaceGetTypeID(), "resetTransform restores zero-copy swaps")
    }

    // MARK: Fast-path gating

    func testDirectPixelFastPathsOnlyBypassedWhenRequired() {
        let cv = CouchBitmapCanvas(id: 99)
        cv.resize(w: 16, h: 16)
        cv.setFill(r: 255, g: 0, b: 0, a: 255)
        XCTAssertTrue(cv.fillRectFast(x: 0, y: 0, w: 4, h: 4), "plain opaque integer fillRect")
        cv.translate(x: 2, y: 2)
        cv.scale(x: 2, y: -1)
        XCTAssertTrue(cv.fillRectFast(x: 0, y: -4, w: 2, h: 2), "translate + scale + mirror stay on the fast path")
        cv.setUserTransform(.identity)

        cv.state.shadowActive = true
        XCTAssertFalse(cv.fillRectFast(x: 0, y: 0, w: 4, h: 4), "shadows bypass fillRect fast path")
        XCTAssertTrue(cv.clearRectFast(x: 0, y: 0, w: 4, h: 4), "clearRect ignores shadows, so it keeps its fast path")
        cv.state.shadowActive = false

        cv.state.composite = .multiply
        XCTAssertFalse(cv.fillRectFast(x: 0, y: 0, w: 4, h: 4), "non-source-over composites bypass fillRect fast path")
        XCTAssertTrue(cv.clearRectFast(x: 0, y: 0, w: 4, h: 4))
        cv.state.composite = .sourceOver

        cv.rotate(0.3)
        XCTAssertFalse(cv.fillRectFast(x: 0, y: 0, w: 4, h: 4), "rotation bypasses fillRect fast path")
        XCTAssertFalse(cv.clearRectFast(x: 0, y: 0, w: 4, h: 4), "rotation bypasses clearRect fast path")
        cv.setUserTransform(.identity)
        cv.concatUserTransform(CGAffineTransform(a: 1, b: 0, c: 0.5, d: 1, tx: 0, ty: 0))
        XCTAssertFalse(cv.fillRectFast(x: 0, y: 0, w: 4, h: 4), "skew bypasses fillRect fast path")
        cv.setUserTransform(.identity)

        guard let image = cv.copyCurrentImage() else { return XCTFail("snapshot") }
        cv.state.fillPaint = .pattern(CanvasPattern(image: image, repetition: .repeatBoth))
        XCTAssertFalse(cv.fillRectFast(x: 0, y: 0, w: 4, h: 4), "pattern fills bypass fillRect fast path")
        cv.setFill(r: 0, g: 0, b: 255, a: 255)
        XCTAssertTrue(cv.fillRectFast(x: 0, y: 0, w: 4, h: 4), "solid fillStyle returns to the fast path")
    }

    // MARK: Shadows

    func testShadowOffsetDirectionAndFastPathBypass() {
        makeCanvas(60, 60)
        js("g.shadowColor = 'blue'; g.shadowOffsetX = 10; g.shadowOffsetY = 10; g.fillStyle = 'red'; g.fillRect(10, 10, 20, 20);")
        assertPixel(15, 15, [255, 0, 0, 255])
        assertPixel(35, 35, [0, 0, 255, 255], "shadow is offset right and down (canvas pixels)")
        assertPixel(35, 12, [0, 0, 0, 0])
        assertPixel(5, 5, [0, 0, 0, 0])
    }

    func testShadowBlurClearsAndSaveRestore() {
        makeCanvas(60, 60)
        js("g.shadowColor = 'black'; g.shadowBlur = 8; g.fillStyle = 'white'; g.fillRect(20, 20, 20, 20);")
        let halo = alpha(17, 30)
        XCTAssertGreaterThan(halo, 0, "blurred shadow spills outside the shape")
        XCTAssertLessThan(halo, 255)

        js("g.clearRect(0, 0, 60, 60); g.save(); g.shadowBlur = 0; g.fillRect(20, 20, 20, 20);")
        XCTAssertEqual(alpha(17, 30), 0, "blur 0 with zero offsets disables the shadow")
        js("g.restore();")
        XCTAssertEqual(js("g.shadowBlur").toInt32(), 8)

        js("g.clearRect(0, 0, 60, 60); g.shadowColor = 'rgba(0, 0, 0, 0)'; g.fillRect(20, 20, 20, 20);")
        XCTAssertEqual(alpha(17, 30), 0, "transparent shadowColor disables the shadow")
        XCTAssertEqual(string("g.shadowColor"), "rgba(0, 0, 0, 0)")

        js("g.clearRect(0, 0, 60, 60); g.shadowColor = 'black'; g.shadowBlur = 0; g.shadowOffsetX = 5; g.clearRect(0, 0, 60, 60);")
        XCTAssertEqual(alpha(30, 30), 0, "clearRect never casts a shadow")
    }

    func testShadowAppliesToGradientFills() {
        makeCanvas(60, 60)
        js("""
        var grad = g.createLinearGradient(10, 0, 30, 0); grad.addColorStop(0, 'red'); grad.addColorStop(1, 'red');
        g.fillStyle = grad; g.shadowColor = 'blue'; g.shadowOffsetX = 25;
        g.fillRect(10, 10, 20, 20);
        """)
        assertPixel(15, 15, [255, 0, 0, 255])
        assertPixel(50, 15, [0, 0, 255, 255], "clip-based paints still cast a shadow outside the clip")
    }

    // MARK: Compositing

    func testMultiplyAndScreenBlendModes() {
        makeCanvas(20, 20)
        js("g.fillStyle = 'rgb(255, 128, 0)'; g.fillRect(0, 0, 20, 20); g.globalCompositeOperation = 'multiply'; g.fillStyle = 'rgb(128, 255, 255)'; g.fillRect(0, 0, 10, 20);")
        assertPixel(5, 5, [128, 128, 0, 255], tolerance: 2, "multiply")
        assertPixel(15, 5, [255, 128, 0, 255])
        XCTAssertEqual(string("g.globalCompositeOperation"), "multiply")

        js("g.globalCompositeOperation = 'source-over'; g.fillStyle = 'red'; g.fillRect(0, 0, 20, 20); g.globalCompositeOperation = 'screen'; g.fillStyle = 'blue'; g.fillRect(0, 0, 20, 20);")
        assertPixel(5, 5, [255, 0, 255, 255], tolerance: 1, "screen")

        js("g.globalCompositeOperation = 'not-a-mode';")
        XCTAssertEqual(string("g.globalCompositeOperation"), "screen", "unknown values are ignored")
    }

    func testDestinationInAndCopyAreUnbounded() {
        makeCanvas(20, 20)
        js("g.fillStyle = 'red'; g.fillRect(0, 0, 20, 20); g.globalCompositeOperation = 'destination-in'; g.fillStyle = 'rgba(0, 0, 0, 0.5)'; g.fillRect(0, 0, 10, 10);")
        assertPixel(5, 5, [255, 0, 0, 128], tolerance: 2, "destination-in keeps destination scaled by source alpha")
        assertPixel(15, 15, [0, 0, 0, 0], "destination-in clears pixels outside the source shape")

        js("g.globalCompositeOperation = 'source-over'; g.fillStyle = 'red'; g.fillRect(0, 0, 20, 20); g.globalCompositeOperation = 'copy'; g.fillStyle = 'blue'; g.fillRect(0, 0, 5, 5);")
        assertPixel(2, 2, [0, 0, 255, 255])
        assertPixel(15, 15, [0, 0, 0, 0], "copy replaces the whole canvas")

        js("g.globalCompositeOperation = 'source-over'; g.fillStyle = 'red'; g.fillRect(0, 0, 20, 20); g.globalCompositeOperation = 'source-in'; g.fillStyle = 'lime'; g.beginPath(); g.rect(0, 0, 10, 10); g.fill();")
        assertPixel(5, 5, [0, 255, 0, 255])
        assertPixel(15, 15, [0, 0, 0, 0], "source-in clears outside the source")

        js("g.globalCompositeOperation = 'source-over'; g.clearRect(0, 0, 20, 20); g.fillStyle = 'red'; g.fillRect(0, 0, 10, 20); g.globalCompositeOperation = 'destination-over'; g.fillStyle = 'blue'; g.fillRect(0, 0, 20, 20);")
        assertPixel(5, 5, [255, 0, 0, 255], "destination-over keeps existing pixels on top")
        assertPixel(15, 5, [0, 0, 255, 255])

        js("g.globalCompositeOperation = 'xor'; g.fillRect(0, 0, 20, 20);")
        assertPixel(5, 5, [0, 0, 0, 0], "xor of two opaque layers clears")
    }

    func testEveryCompositeOperationNameIsAccepted() {
        makeCanvas(4, 4)
        let names = ["source-over", "source-in", "source-out", "source-atop", "destination-over", "destination-in",
                     "destination-out", "destination-atop", "lighter", "copy", "xor", "multiply", "screen", "overlay",
                     "darken", "lighten", "color-dodge", "color-burn", "hard-light", "soft-light", "difference",
                     "exclusion", "hue", "saturation", "color", "luminosity"]
        for name in names {
            js("g.globalCompositeOperation = '\(name)'; g.fillStyle = 'red'; g.fillRect(0, 0, 4, 4);")
            XCTAssertEqual(string("g.globalCompositeOperation"), name)
        }
        XCTAssertEqual(names.count, CanvasCompositeOperation.allCases.count)
    }

    // MARK: Colors

    func testHslColorsInCommaAndSpaceSyntax() {
        makeCanvas(4, 4)
        js("g.fillStyle = 'hsl(120, 100%, 50%)'; g.fillRect(0, 0, 4, 4);")
        assertPixel(1, 1, [0, 255, 0, 255])
        let cases: [(String, String)] = [
            ("hsl(0, 100%, 50%)", "#ff0000"),
            ("hsl(240deg 100% 50%)", "#0000ff"),
            ("hsl(0.5turn 100% 50%)", "#00ffff"),
            ("hsla(240, 100%, 50%, 0.5)", "rgba(0, 0, 255, 0.5)"),
            ("hsla(240 100% 50% / 50%)", "rgba(0, 0, 255, 0.5)"),
            ("hsl(60 100% 25%)", "#808000"),
            ("hsl(0, 0%, 100%)", "#ffffff"),
            ("rgb(100% 0% 0%)", "#ff0000"),
            ("rgb(0 128 255 / 0.25)", "rgba(0, 128, 255, 0.25)"),
            ("RGBA(10, 20, 30, 1)", "#0a141e"),
            ("#abc", "#aabbcc"),
            ("#11223380", "rgba(17, 34, 51, 0.5)"),
        ]
        for (input, expected) in cases {
            js("g.fillStyle = '#123456'; g.fillStyle = '\(input)';")
            XCTAssertEqual(string("g.fillStyle"), expected, input)
        }
        js("g.fillStyle = 'hsla(240 100% 50% / 0.5)'; g.clearRect(0, 0, 4, 4); g.fillRect(0, 0, 4, 4);")
        assertPixel(1, 1, [0, 0, 255, 128], tolerance: 2)
    }

    func testCssNamedColorsAndInvalidColorsAreIgnored() {
        makeCanvas(4, 4)
        let named: [String: String] = [
            "navy": "#000080", "teal": "#008080", "silver": "#c0c0c0", "gold": "#ffd700", "coral": "#ff7f50",
            "crimson": "#dc143c", "indigo": "#4b0082", "violet": "#ee82ee", "pink": "#ffc0cb", "brown": "#a52a2a",
            "maroon": "#800000", "olive": "#808000", "lime": "#00ff00", "aqua": "#00ffff", "fuchsia": "#ff00ff",
            "purple": "#800080", "lightgray": "#d3d3d3", "darkgray": "#a9a9a9", "skyblue": "#87ceeb",
            "ivory": "#fffff0", "beige": "#f5f5dc", "khaki": "#f0e68c", "salmon": "#fa8072", "tomato": "#ff6347",
            "turquoise": "#40e0d0", "chocolate": "#d2691e", "tan": "#d2b48c", "plum": "#dda0dd", "orchid": "#da70d6",
            "slateblue": "#6a5acd", "steelblue": "#4682b4", "forestgreen": "#228b22", "seagreen": "#2e8b57",
            "midnightblue": "#191970", "rebeccapurple": "#663399", "green": "#008000", "orange": "#ffa500",
            "transparent": "rgba(0, 0, 0, 0)", "SteelBlue": "#4682b4",
        ]
        for (name, hex) in named {
            js("g.fillStyle = '#123456'; g.fillStyle = '\(name)';")
            XCTAssertEqual(string("g.fillStyle"), hex, name)
        }
        XCTAssertEqual(js("Object.keys((() => { const out = {}; ['aliceblue','yellowgreen','papayawhip','darkslategrey'].forEach(n => { g.fillStyle = '#000'; g.fillStyle = n; out[n] = g.fillStyle; }); return out; })()).length").toInt32(), 4)

        js("g.fillStyle = 'teal'; g.fillStyle = 'not-a-color'; g.fillStyle = 'hsl(10, 20%)'; g.fillStyle = '#12345';")
        XCTAssertEqual(string("g.fillStyle"), "#008080", "unparseable colors leave fillStyle unchanged")
        js("g.fillRect(0, 0, 4, 4);")
        assertPixel(1, 1, [0, 128, 128, 255])
        js("g.strokeStyle = 'coral'; g.strokeStyle = 'bogus';")
        XCTAssertEqual(string("g.strokeStyle"), "#ff7f50")
    }

    // MARK: Gradients & patterns

    func testStrokeWithLinearGradient() {
        makeCanvas(100, 100)
        js("""
        var grad = g.createLinearGradient(0, 0, 100, 0); grad.addColorStop(0, 'red'); grad.addColorStop(1, 'blue');
        g.strokeStyle = grad; g.lineWidth = 10;
        g.beginPath(); g.moveTo(0, 50); g.lineTo(100, 50); g.stroke();
        """)
        let left = px(3, 50), right = px(97, 50)
        XCTAssertGreaterThan(left[0], 230); XCTAssertLessThan(left[2], 25); XCTAssertEqual(left[3], 255)
        XCTAssertGreaterThan(right[2], 230); XCTAssertLessThan(right[0], 25); XCTAssertEqual(right[3], 255)
        assertPixel(50, 40, [0, 0, 0, 0], "gradient is confined to the stroke outline")
        XCTAssertTrue(bool("g.isPointInStroke(50, 50)"), "stroke() with a gradient preserves the current path")

        js("g.clearRect(0, 0, 100, 100); g.lineWidth = 2; g.strokeRect(10, 10, 80, 80);")
        XCTAssertGreaterThan(px(10, 50)[0], 200, "strokeRect left edge is red-ish")
        XCTAssertGreaterThan(px(90, 50)[2], 180, "strokeRect right edge is blue-ish")
        assertPixel(50, 50, [0, 0, 0, 0])
    }

    func testGradientStopsAddedAfterAssignmentApply() {
        makeCanvas(20, 20)
        js("var grad = g.createLinearGradient(0, 0, 20, 0); g.fillStyle = grad; grad.addColorStop(0, 'lime'); grad.addColorStop(1, 'lime'); g.fillRect(0, 0, 20, 20);")
        assertPixel(10, 10, [0, 255, 0, 255])
        js("var solo = g.createRadialGradient(10, 10, 0, 10, 10, 10); solo.addColorStop(0.5, 'blue'); g.fillStyle = solo; g.fillRect(0, 0, 20, 20);")
        assertPixel(1, 1, [0, 0, 255, 255], "a single stop paints solid")
        XCTAssertEqual(string("(() => { try { solo.addColorStop(2, 'red'); return 'none'; } catch (e) { return e.name; } })()"), "IndexSizeError")
    }

    private func makeQuadSource() {
        makeCanvas("src", 2, 2)
        js("src.fillStyle = 'red'; src.fillRect(0, 0, 1, 1); src.fillStyle = 'lime'; src.fillRect(1, 0, 1, 1); src.fillStyle = 'blue'; src.fillRect(0, 1, 1, 1); src.fillStyle = 'white'; src.fillRect(1, 1, 1, 1);")
    }

    func testCreatePatternRepeatModes() {
        makeQuadSource()
        makeCanvas(8, 8)
        let red = [255, 0, 0, 255], lime = [0, 255, 0, 255], blue = [0, 0, 255, 255], white = [255, 255, 255, 255], clear = [0, 0, 0, 0]

        js("g.fillStyle = g.createPattern(srcCanvas, 'repeat'); g.fillRect(0, 0, 8, 8);")
        assertPixel(0, 0, red); assertPixel(1, 0, lime); assertPixel(0, 1, blue); assertPixel(1, 1, white)
        assertPixel(2, 0, red); assertPixel(5, 5, white); assertPixel(6, 7, blue)

        js("g.clearRect(0, 0, 8, 8); g.fillStyle = g.createPattern(srcCanvas, 'no-repeat'); g.fillRect(0, 0, 8, 8);")
        assertPixel(1, 1, white); assertPixel(2, 0, clear); assertPixel(4, 4, clear)

        js("g.clearRect(0, 0, 8, 8); g.fillStyle = g.createPattern(srcCanvas, 'repeat-x'); g.fillRect(0, 0, 8, 8);")
        assertPixel(4, 0, red); assertPixel(5, 1, white); assertPixel(0, 2, clear)

        js("g.clearRect(0, 0, 8, 8); g.fillStyle = g.createPattern(srcCanvas, 'repeat-y'); g.fillRect(0, 0, 8, 8);")
        assertPixel(0, 4, red); assertPixel(1, 5, white); assertPixel(2, 0, clear)

        js("g.clearRect(0, 0, 8, 8); g.fillStyle = g.createPattern(srcCanvas, null); g.translate(1, 0); g.fillRect(-1, 0, 8, 8); g.resetTransform();")
        assertPixel(1, 0, red, "pattern is anchored to the user-space origin")
        assertPixel(0, 0, lime)

        XCTAssertEqual(string("(() => { try { g.createPattern(srcCanvas, 'diagonal'); return 'none'; } catch (e) { return e.name; } })()"), "SyntaxError")
    }

    func testPatternSnapshotsSourceAndWorksForStrokes() {
        makeQuadSource()
        makeCanvas(8, 8)
        js("var pat = g.createPattern(srcCanvas, 'repeat'); src.fillStyle = 'black'; src.fillRect(0, 0, 2, 2);")
        js("g.fillStyle = pat; g.fillRect(0, 0, 4, 4);")
        assertPixel(0, 0, [255, 0, 0, 255], "createPattern copies the source at creation time")

        js("g.clearRect(0, 0, 8, 8); g.strokeStyle = pat; g.lineWidth = 2; g.beginPath(); g.moveTo(0, 1); g.lineTo(8, 1); g.stroke();")
        assertPixel(0, 0, [255, 0, 0, 255])
        assertPixel(3, 1, [255, 255, 255, 255])
        assertPixel(3, 4, [0, 0, 0, 0])
    }

    // MARK: Text

    private func inkExtent(_ w: Int, _ h: Int) -> (minX: Int, maxX: Int)? {
        guard let data = js("Array.from(g.getImageData(0, 0, \(w), \(h)).data)").toArray() as? [Int] else { return nil }
        var minX = Int.max, maxX = Int.min
        for y in 0..<h {
            for x in 0..<w where data[(y * w + x) * 4 + 3] > 40 {
                minX = min(minX, x)
                maxX = max(maxX, x)
            }
        }
        return minX <= maxX ? (minX, maxX) : nil
    }

    func testFillTextMaxWidthSqueezesToFit() throws {
        makeCanvas(400, 60)
        js("g.font = 'bold 40px sans-serif'; g.fillStyle = 'black';")
        let natural = js("g.measureText('WWWWWW').width").toDouble()
        XCTAssertGreaterThan(natural, 150)

        js("g.fillText('WWWWWW', 10, 45);")
        let wide = try XCTUnwrap(inkExtent(400, 60))
        XCTAssertGreaterThan(wide.maxX, 150)

        js("g.clearRect(0, 0, 400, 60); g.fillText('WWWWWW', 10, 45, 80);")
        let squeezed = try XCTUnwrap(inkExtent(400, 60))
        XCTAssertGreaterThanOrEqual(squeezed.minX, 9)
        XCTAssertLessThanOrEqual(squeezed.maxX, 92, "text is scaled horizontally to maxWidth")
        XCTAssertGreaterThan(squeezed.maxX, 60)

        js("g.clearRect(0, 0, 400, 60); g.textAlign = 'center'; g.fillText('WWWWWW', 200, 45, 80);")
        let centered = try XCTUnwrap(inkExtent(400, 60))
        XCTAssertGreaterThanOrEqual(centered.minX, 158)
        XCTAssertLessThanOrEqual(centered.maxX, 242)

        js("g.clearRect(0, 0, 400, 60); g.fillText('WWWWWW', 200, 45, 0); g.strokeText('WWWWWW', 200, 45, -5);")
        XCTAssertNil(inkExtent(400, 60), "maxWidth <= 0 draws nothing")

        js("g.textAlign = 'left'; g.fillText('Hi', 10, 45, 1000);")
        XCTAssertNotNil(inkExtent(400, 60), "a generous maxWidth draws normally")
    }

    func testMeasureTextReportsBoundingBoxes() {
        makeCanvas(10, 10)
        js("g.font = '40px sans-serif'; var tm = g.measureText('Hg'); g.font = '10px sans-serif';")
        XCTAssertGreaterThan(js("tm.width").toDouble(), 30)
        XCTAssertGreaterThan(js("tm.actualBoundingBoxAscent").toDouble(), 20, "metrics use the font active at measureText time")
        XCTAssertGreaterThan(js("tm.actualBoundingBoxDescent").toDouble(), 3)
        XCTAssertGreaterThan(js("tm.fontBoundingBoxAscent").toDouble(), js("tm.actualBoundingBoxAscent").toDouble() - 1)
        XCTAssertEqual(string("g.font"), "10px sans-serif")
    }

    func testFillTextWithGradientPaint() throws {
        makeCanvas(200, 60)
        js("""
        var grad = g.createLinearGradient(0, 0, 200, 0); grad.addColorStop(0, 'red'); grad.addColorStop(1, 'red');
        g.fillStyle = grad; g.font = 'bold 48px sans-serif'; g.fillText('MM', 10, 50);
        """)
        let extent = try XCTUnwrap(inkExtent(200, 60), "gradient text is painted through a glyph clip")
        XCTAssertGreaterThan(extent.maxX, 60)
        let data = js("Array.from(g.getImageData(0, 0, 200, 60).data)").toArray() as? [Int] ?? []
        let opaque = stride(from: 0, to: data.count, by: 4).filter { data[$0 + 3] == 255 }
        XCTAssertFalse(opaque.isEmpty)
        XCTAssertTrue(opaque.allSatisfy { data[$0] == 255 && data[$0 + 1] == 0 && data[$0 + 2] == 0 })
    }

    // MARK: Hit testing

    func testIsPointInPathUsesCanvasCoordinatesAndFillRule() {
        makeCanvas(200, 100)
        js("g.beginPath(); g.rect(10, 10, 20, 20);")
        XCTAssertTrue(bool("g.isPointInPath(15, 15)"))
        XCTAssertFalse(bool("g.isPointInPath(5, 5)"))
        XCTAssertFalse(bool("g.isPointInPath(NaN, 5)"))

        js("g.beginPath(); g.translate(100, 0); g.rect(0, 0, 10, 10); g.resetTransform();")
        XCTAssertTrue(bool("g.isPointInPath(105, 5)"), "path points are fixed at construction-time transform")
        XCTAssertFalse(bool("g.isPointInPath(5, 5)"))
        js("g.translate(50, 50);")
        XCTAssertTrue(bool("g.isPointInPath(105, 5)"), "query point is in canvas pixels, independent of the CTM")
        js("g.resetTransform();")

        js("g.beginPath(); g.rect(0, 0, 100, 100); g.rect(25, 25, 50, 50);")
        XCTAssertTrue(bool("g.isPointInPath(50, 50)"))
        XCTAssertFalse(bool("g.isPointInPath(50, 50, 'evenodd')"))
        XCTAssertTrue(bool("g.isPointInPath(10, 10, 'evenodd')"))

        js("g.lineWidth = 6; g.beginPath(); g.moveTo(0, 50); g.lineTo(100, 50);")
        XCTAssertTrue(bool("g.isPointInStroke(50, 52)"))
        XCTAssertFalse(bool("g.isPointInStroke(50, 60)"))
    }

    func testPath2DFillStrokeClipAndHitTestKeepCurrentPath() {
        makeCanvas(60, 60)
        js("""
        var p = new Path2D(); p.rect(30, 30, 20, 20);
        g.beginPath(); g.rect(0, 0, 10, 10);
        g.fillStyle = 'red'; g.fill(p);
        """)
        assertPixel(40, 40, [255, 0, 0, 255])
        assertPixel(5, 5, [0, 0, 0, 0])
        XCTAssertTrue(bool("g.isPointInPath(5, 5)"), "fill(path) leaves the current path intact")
        XCTAssertTrue(bool("g.isPointInPath(p, 40, 40)"))
        XCTAssertFalse(bool("g.isPointInPath(p, 5, 5)"))

        js("g.fillStyle = 'blue'; g.fill();")
        assertPixel(5, 5, [0, 0, 255, 255])

        js("var q = new Path2D(p); q.addPath(p, { e: -30, f: -30 }); g.clearRect(0, 0, 60, 60); g.fillStyle = 'lime'; g.fill(q, 'nonzero');")
        assertPixel(5, 5, [0, 255, 0, 255], "addPath with a transform")
        assertPixel(40, 40, [0, 255, 0, 255])
    }

    // MARK: Paths & state regressions

    func testFillRectAndStrokeRectSlowPathsPreserveCurrentPath() {
        makeCanvas(40, 40)
        js("g.beginPath(); g.rect(0, 0, 10, 10); g.translate(20, 20); g.rotate(0.1); g.fillStyle = 'red'; g.fillRect(-2, -2, 4, 4); g.strokeRect(-5, -5, 10, 10); g.resetTransform();")
        XCTAssertTrue(bool("g.isPointInPath(5, 5)"), "fillRect / strokeRect must not consume the current path")
        js("g.fillStyle = 'blue'; g.fill();")
        assertPixel(5, 5, [0, 0, 255, 255])
    }

    func testClipKeepsCurrentPathAndFastClipRectStaysAccurate() {
        makeCanvas(40, 40)
        // Second clip() uses the path (A ∪ B) intersected with the first clip A, so the result is A, not A ∩ B.
        js("g.beginPath(); g.rect(0, 0, 10, 10); g.clip(); g.rect(5, 5, 20, 20); g.clip(); g.fillStyle = 'red'; g.fillRect(0, 0, 40, 40);")
        assertPixel(2, 2, [255, 0, 0, 255])
        assertPixel(7, 7, [255, 0, 0, 255])
        assertPixel(20, 20, [0, 0, 0, 0])
        XCTAssertTrue(bool("g.isPointInPath(20, 20)"), "clip() leaves the current path intact")
    }

    func testSaveRestoreRoundTripsFillStyleObjectsAndNativePaint() {
        makeCanvas(20, 20)
        js("""
        var grad = g.createLinearGradient(0, 0, 20, 0); grad.addColorStop(0, 'lime'); grad.addColorStop(1, 'lime');
        g.fillStyle = grad; g.save(); g.fillStyle = 'red'; g.globalAlpha = 0.5; g.font = 'bold 30px serif'; g.restore();
        """)
        XCTAssertTrue(bool("g.fillStyle === grad"))
        XCTAssertEqual(js("g.globalAlpha").toDouble(), 1)
        XCTAssertEqual(string("g.font"), "16px sans-serif")
        js("g.fillRect(0, 0, 20, 20);")
        assertPixel(10, 10, [0, 255, 0, 255], "native paint state is restored alongside JS state")
        js("g.restore(); g.restore();")
    }

    func testRoundRectPerCornerRadii() {
        makeCanvas(40, 40)
        js("g.fillStyle = 'red'; g.beginPath(); g.roundRect(0, 0, 40, 40, [20, 0, 0, 0]); g.fill();")
        assertPixel(2, 2, [0, 0, 0, 0], "top-left corner is rounded")
        assertPixel(38, 1, [255, 0, 0, 255], "top-right corner is square")
        assertPixel(38, 38, [255, 0, 0, 255])
        assertPixel(1, 38, [255, 0, 0, 255])
    }

    func testResetClearsTransformedBaseClip() {
        makeCanvas(16, 12)
        js("""
        function paintPolygon() {
            g.beginPath();
            g.moveTo(0, 0); g.lineTo(16, 0);
            g.lineTo(16, 12); g.lineTo(0, 12);
            g.fill();
        }
        g.setTransform(2, 0, 0, 2, 4, 2);
        g.beginPath(); g.rect(0, 0, 3, 4); g.clip();
        g.fillStyle = 'red'; paintPolygon();
        """)
        assertPixel(6, 5, [255, 0, 0, 255])
        assertPixel(13, 5, [0, 0, 0, 0])

        js("g.reset()")
        assertPixel(6, 5, [0, 0, 0, 0])
        js("paintPolygon()")
        let black = [0, 0, 0, 255]
        assertPixel(1, 1, black)
        assertPixel(13, 5, black)

        js("""
        g.translate(10, 3);
        g.beginPath(); g.rect(1, 1, 4, 4); g.clip();
        g.fillStyle = 'blue'; paintPolygon();
        """)
        assertPixel(13, 5, [0, 0, 255, 255])
        assertPixel(10, 5, black)
        assertPixel(13, 9, black)
    }

    func testCanvasResizeResetsContextState() {
        makeCanvas(10, 10)
        js("g.fillStyle = 'red'; g.lineWidth = 7; g.save(); gCanvas.width = 12;")
        XCTAssertEqual(string("g.fillStyle"), "#000000")
        XCTAssertEqual(js("g.lineWidth").toInt32(), 1)
        js("g.fillRect(0, 0, 12, 10);")
        assertPixel(5, 5, [0, 0, 0, 255])
    }

    // MARK: toDataURL

    func testToDataURLPNGRoundTripsThroughLoadImage() throws {
        makeCanvas(4, 3)
        js("g.fillStyle = 'red'; g.fillRect(0, 0, 2, 3); g.fillStyle = 'rgba(0, 0, 255, 0.5)'; g.fillRect(2, 0, 2, 2);")
        let url = string("gCanvas.toDataURL()")
        XCTAssertTrue(url.hasPrefix("data:image/png;base64,"), url)
        XCTAssertEqual(string("gCanvas.toDataURL('image/webp').slice(0, 22)"), "data:image/png;base64,", "unsupported types fall back to PNG")

        js("var img = CouchKit.loadImage(gCanvas.toDataURL());")
        XCTAssertEqual(js("[img.width, img.height]").toArray() as? [Int], [4, 3])
        makeCanvas("h", 4, 3)
        js("h.drawImage(img, 0, 0);")
        for (x, y) in [(0, 0), (1, 2), (2, 0), (3, 1), (3, 2)] {
            XCTAssertEqual(px(x, y, "h"), px(x, y, "g"), "round-tripped pixel (\(x), \(y))")
        }
    }

    func testToDataURLJPEGAndMainCanvasPresentation() throws {
        makeCanvas(8, 8)
        js("g.fillStyle = 'rgb(200, 40, 40)'; g.fillRect(0, 0, 8, 8);")
        let url = string("gCanvas.toDataURL('image/jpeg', 0.95)")
        XCTAssertTrue(url.hasPrefix("data:image/jpeg;base64,"), url)
        js("var jimg = CouchKit.loadImage(gCanvas.toDataURL('image/jpeg', 0.95));")
        makeCanvas("h", 8, 8)
        js("h.drawImage(jimg, 0, 0);")
        assertPixel(4, 4, [200, 40, 40, 255], tolerance: 8, ctx: "h")

        js("var emptyCanvas = document.createElement('canvas');")
        XCTAssertEqual(string("emptyCanvas.toDataURL()"), "data:,")

        js("var m = CouchKit.canvas.getContext('2d'); m.fillStyle = 'blue'; m.fillRect(0, 0, 4, 4);")
        XCTAssertTrue(string("CouchKit.canvas.toDataURL()").hasPrefix("data:image/png;base64,"))
        XCTAssertNotNil(engine.presentMainDrawable(), "toDataURL on the main canvas must not swallow the pending frame")
    }
}
