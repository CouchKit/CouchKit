import XCTest
import JavaScriptCore
import Metal
@testable import CouchKit

/// Input validation for the `__CK_C_*` Canvas2D bridge: a script can call these globals directly with any values,
/// so each one must ignore malformed input (non-finite or out-of-range numbers, wrong array kinds, misaligned
/// views, counts past the data, oversized rects) and keep working for the valid calls around it.
/// These tests call the bridge without the shim, as a script bypassing it would.
final class CouchCanvasBridgeValidationTests: XCTestCase {
    private var ctx: JSContext!
    private var engine: CouchCanvasEngine!
    private var id = 0

    private static let hostile = ["NaN", "Infinity", "-Infinity", "1e300", "-1e300", "-0", "2 ** 53", "-(2 ** 63)"]

    override func setUpWithError() throws {
        ctx = JSContext()!
        // Malformed calls may throw JS exceptions (e.g. a Symbol passed as a string); only native safety is asserted.
        ctx.exceptionHandler = { _, _ in }
        engine = CouchCanvasEngine(prefersIOSurface: false)
        engine.install(into: ctx)
        id = makeCanvas(8, 8)
    }

    override func tearDown() {
        ctx = nil
        engine = nil
    }

    @discardableResult
    private func js(_ script: String) -> JSValue {
        ctx.evaluateScript(script)!
    }

    private func makeCanvas(_ w: Int, _ h: Int) -> Int {
        Int(js("(function () { var id = __CK_C_CREATE(0); __CK_C_RESIZE(id, \(w), \(h)); return id; })()").toInt32())
    }

    private func pixel(_ x: Int, _ y: Int, canvas: Int? = nil) -> [Int] {
        let target = canvas ?? id
        let v = js("(function () { var a = new Uint8ClampedArray(4); __CK_C_GET_IMG(\(target), a, \(x), \(y), 1, 1, false); return Array.from(a); })()")
        return (v.toArray() as? [NSNumber])?.map(\.intValue) ?? []
    }

    /// Resets the canvas, then draws with both the direct and the batched path APIs and checks the pixels.
    private func assertBridgeWorks(_ note: String = "", file: StaticString = #filePath, line: UInt = #line) {
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_FILL(\(id), 255, 0, 0, 255);
        __CK_C_FILL_RECT(\(id), 0, 0, 2, 2);
        __CK_C_SET_FILL(\(id), 0, 0, 255, 255);
        __CK_C_PATH_BATCH(new Float64Array([1, \(id), 8, \(id), 4, 4, 2, 2]), 8);
        __CK_C_FILL(\(id), 0);
        """)
        XCTAssertEqual(pixel(1, 1), [255, 0, 0, 255], "fillRect after malformed input \(note)", file: file, line: line)
        XCTAssertEqual(pixel(5, 5), [0, 0, 255, 255], "batched path after malformed input \(note)", file: file, line: line)
        XCTAssertEqual(pixel(3, 3), [0, 0, 0, 0], "untouched pixel \(note)", file: file, line: line)
        js("__CK_C_BEGIN_PATH(\(id))")
    }

    func testResetClearsClipAndSavedStates() {
        // A polygon forces CoreGraphics drawing even when a direct pixel fill would be possible.
        let paint = """
        __CK_C_BEGIN_PATH(\(id));
        __CK_C_MOVE_TO(\(id), 0, 0);
        __CK_C_LINE_TO(\(id), 8, 0);
        __CK_C_LINE_TO(\(id), 8, 8);
        __CK_C_LINE_TO(\(id), 0, 8);
        __CK_C_FILL(\(id), 0);
        """
        func clip(left: Int) {
            js("""
            __CK_C_BEGIN_PATH(\(id));
            __CK_C_RECT(\(id), \(left), 0, 4, 8);
            __CK_C_CLIP(\(id), 0);
            """)
        }

        let red = [255, 0, 0, 255]
        let clear = [0, 0, 0, 0]
        js("__CK_C_SET_FILL(\(id), 255, 0, 0, 255)")
        clip(left: 0)
        js(paint)
        XCTAssertEqual(pixel(1, 4), red)
        XCTAssertEqual(pixel(6, 4), clear)

        js("__CK_C_SAVE(\(id))")
        clip(left: 4)
        js("__CK_C_SAVE(\(id)); __CK_C_RESET(\(id))")
        XCTAssertEqual(pixel(1, 4), clear)
        js("__CK_C_RESTORE(\(id)); __CK_C_RESTORE(\(id))")
        js(paint)
        XCTAssertEqual(pixel(1, 4), [0, 0, 0, 255])
        XCTAssertEqual(pixel(6, 4), [0, 0, 0, 255])

        js("__CK_C_SAVE(\(id)); __CK_C_SET_FILL(\(id), 255, 0, 0, 255)")
        clip(left: 4)
        js(paint)
        XCTAssertEqual(pixel(1, 4), [0, 0, 0, 255])
        XCTAssertEqual(pixel(6, 4), red)
        js("__CK_C_RESTORE(\(id))")
        js(paint)
        XCTAssertEqual(pixel(6, 4), [0, 0, 0, 255])

        clip(left: 4)
        js("__CK_C_RESET(\(id)); __CK_C_RESET(\(id))")
        XCTAssertEqual(pixel(1, 4), clear)
        XCTAssertEqual(pixel(6, 4), clear)
        js(paint)
        XCTAssertEqual(pixel(1, 4), [0, 0, 0, 255])
        XCTAssertEqual(pixel(6, 4), [0, 0, 0, 255])
    }

    // MARK: Path batch

    func testPathBatchPropagatesCountExceptionWithoutChangingPath() {
        let caught = js("""
        (() => {
            __CK_C_SET_FILL(\(id), 0, 255, 0, 255);
            __CK_C_PATH_BATCH(new Float64Array([1, \(id), 8, \(id), 0, 0, 2, 2]), 8);
            const marker = {};
            try {
                __CK_C_PATH_BATCH(new Float64Array([1, \(id), 8, \(id), 4, 4, 2, 2]),
                                  { valueOf() { throw marker; } });
            } catch (error) { return error === marker; }
            return false;
        })()
        """)
        XCTAssertTrue(caught.toBool())
        js("__CK_C_FILL(\(id), 0)")
        XCTAssertEqual(pixel(1, 1), [0, 255, 0, 255])
        XCTAssertEqual(pixel(5, 5), [0, 0, 0, 0])
    }

    func testPathBatchReadsMutatedViewAfterReentrantCountCoercion() {
        let calls = js("""
        (() => {
            let calls = 0;
            const outer = new Float64Array([8, \(id), 3, 0, 2, 2]);
            __CK_C_SET_FILL(\(id), 0, 255, 0, 255);
            __CK_C_PATH_BATCH(outer, { valueOf() {
                calls++;
                __CK_C_RECT(\(id), 0, 0, 2, 2);
                outer[2] = 6;
                return outer.length;
            } });
            __CK_C_FILL(\(id), 0);
            return calls;
        })()
        """)
        XCTAssertEqual(calls.toInt32(), 1)
        XCTAssertEqual(pixel(1, 1), [0, 255, 0, 255])
        XCTAssertEqual(pixel(4, 1), [0, 0, 0, 0])
        XCTAssertEqual(pixel(7, 1), [0, 255, 0, 255])
    }

    func testPathBatchAcceptsViewFromAnotherContextInSameVM() throws {
        let other = try XCTUnwrap(JSContext(virtualMachine: ctx.virtualMachine))
        other.setObject(js("__CK_C_PATH_BATCH"), forKeyedSubscript: "batch" as NSString)
        other.evaluateScript("batch(new Float64Array([1, \(id), 8, \(id), 4, 4, 2, 2]), 8)")
        XCTAssertNil(other.exception)
        js("__CK_C_SET_FILL(\(id), 0, 255, 0, 255); __CK_C_FILL(\(id), 0)")
        XCTAssertEqual(pixel(5, 5), [0, 255, 0, 255])
        XCTAssertEqual(pixel(1, 1), [0, 0, 0, 0])
    }

    func testPathBatchRejectsNonFiniteOrOutOfRangeOpcodesAndIds() {
        assertBridgeWorks("(before)")
        for v in Self.hostile {
            js("__CK_C_PATH_BATCH(new Float64Array([\(v), \(id), 8, \(id), 0, 0, 8, 8]), 8)")
            js("__CK_C_PATH_BATCH(new Float64Array([8, \(v), 0, 0, 8, 8]), 6)")
            js("__CK_C_PATH_BATCH(new Float64Array([1, \(id), 8, \(id), 0, 0, 8, 8, \(v), \(v)]), 10)")
            js("__CK_C_PATH_BATCH(new Float64Array([1.5, \(id), 13, \(id), -1, \(id), 0, \(id)]), 8)")
            js("__CK_C_PATH_BATCH(new Float64Array([1, \(id)]), \(v))")
            assertBridgeWorks("(value \(v))")
        }
    }

    func testPathBatchStopsAtFirstInvalidRecord() {
        js("__CK_C_SET_FILL(\(id), 0, 255, 0, 255)")
        js("__CK_C_PATH_BATCH(new Float64Array([1, \(id), 8, \(id), 0, 0, 1, 1, NaN, \(id), 8, \(id), 6, 6, 1, 1]), 16)")
        js("__CK_C_FILL(\(id), 0)")
        XCTAssertEqual(pixel(0, 0), [0, 255, 0, 255], "record before the invalid one is applied")
        XCTAssertEqual(pixel(6, 6), [0, 0, 0, 0], "records after the invalid one are not decoded")
        assertBridgeWorks()
    }

    func testPathBatchRejectsWrongArrayKinds() {
        let record = "[1, \(id), 8, \(id), 0, 0, 8, 8]"
        let kinds = [
            "new Uint8Array(\(record))", "new Int32Array(\(record))", "new Float32Array(\(record))",
            "new Uint8ClampedArray(64)", "new DataView(new ArrayBuffer(64))", "new ArrayBuffer(64)",
            record, "{ length: 8, 0: 1, 1: \(id) }", "{}", "null", "undefined", "42", "'path'",
            "new Uint8Array(new Float64Array(\(record)).buffer)",
        ]
        for kind in kinds {
            js("__CK_C_SET_FILL(\(id), 0, 255, 0, 255); __CK_C_PATH_BATCH(\(kind), 8); __CK_C_FILL(\(id), 0)")
            XCTAssertEqual(pixel(7, 0), [0, 0, 0, 0], "\(kind) is not read as a path batch")
            assertBridgeWorks("(\(kind))")
        }
    }

    func testPathBatchHonoursViewOffsetAndRejectsMisalignedViews() {
        // An aligned Float64Array subarray starts at its own offset, not the buffer's start.
        js("""
        var whole = new Float64Array([99, 99, 1, \(id), 8, \(id), 6, 0, 2, 2]);
        __CK_C_SET_FILL(\(id), 0, 255, 0, 255);
        __CK_C_PATH_BATCH(whole.subarray(2), 8);
        __CK_C_FILL(\(id), 0);
        """)
        XCTAssertEqual(pixel(7, 1), [0, 255, 0, 255])
        // Byte views at odd offsets over the same data are not Float64Arrays and are ignored.
        for offset in [1, 3, 4, 7] {
            js("""
            __CK_C_CLEAR_RECT(\(id), 0, 0, 8, 8);
            __CK_C_PATH_BATCH(new Uint8Array(new Float64Array([1, \(id), 8, \(id), 0, 0, 8, 8, 0]).buffer).subarray(\(offset)), 8);
            __CK_C_FILL(\(id), 0);
            """)
            XCTAssertEqual(pixel(4, 4), [0, 0, 0, 0], "misaligned view at byte \(offset)")
        }
        assertBridgeWorks()
    }

    func testPathBatchClampsCountToTheArray() {
        // Counts past the array, and records cut short by the count or by the array's end.
        for count in ["1e300", "Infinity", "2 ** 31", "2 ** 53", "1000000", "12", "9"] {
            js("__CK_C_PATH_BATCH(new Float64Array([1, \(id), 12, \(id), 0, 0, 4, 4, 1, 1, 1, 1]), \(count))")
            js("__CK_C_PATH_BATCH(new Float64Array([1, \(id), 10, \(id), 0, 0, 4, 4, 0, 6]), \(count))")
            js("__CK_C_PATH_BATCH(new Float64Array([1, \(id), 6, \(id)]).subarray(0, 4), \(count))")
            js("__CK_C_PATH_BATCH(new Float64Array(new ArrayBuffer(64), 0, 3).fill(6), \(count))")
        }
        for count in ["NaN", "-1", "-Infinity", "0", "-0"] {
            js("__CK_C_PATH_BATCH(new Float64Array([1, \(id), 8, \(id), 0, 0, 8, 8]), \(count))")
        }
        // A record truncated by the count is dropped whole.
        js("__CK_C_SET_FILL(\(id), 0, 255, 0, 255); __CK_C_PATH_BATCH(new Float64Array([1, \(id), 8, \(id), 0, 0, 8, 8]), 7); __CK_C_FILL(\(id), 0)")
        XCTAssertEqual(pixel(4, 4), [0, 0, 0, 0])
        assertBridgeWorks()
    }

    // MARK: Number arguments elsewhere

    func testScalarArgumentsRejectNonFiniteValues() {
        let started = Date()
        for v in Self.hostile {
            // Inside save/restore: reset() does not undo a clip or a CTM made imprecise by huge finite values.
            js("""
            __CK_C_SAVE(\(id));
            __CK_C_SET_FILL(\(v), \(v), \(v), \(v), \(v));
            __CK_C_SET_FILL(\(id), \(v), \(v), \(v), \(v));
            __CK_C_SET_STROKE(\(id), \(v), 0, 0, \(v));
            __CK_C_SET_LW(\(id), \(v)); __CK_C_SET_ALPHA(\(id), \(v)); __CK_C_SET_COMP(\(id), \(v));
            __CK_C_SET_MITER(\(id), \(v)); __CK_C_SET_LINE_CAP(\(id), \(v)); __CK_C_SET_LINE_JOIN(\(id), \(v));
            __CK_C_SET_SHADOW(\(id), \(v), \(v), \(v), \(v), \(v), \(v), \(v));
            __CK_C_SET_TEXT_ALIGN(\(id), \(v)); __CK_C_SET_TEXT_BASELINE(\(id), \(v));
            __CK_C_SAVE(\(v)); __CK_C_RESTORE(\(v)); __CK_C_SAVE(\(id)); __CK_C_RESTORE(\(id));
            __CK_C_TRANSLATE(\(id), \(v), \(v)); __CK_C_SCALE(\(id), \(v), 1); __CK_C_ROTATE(\(id), \(v));
            __CK_C_TRANSFORM(\(id), \(v), 0, 0, 1, 0, 0); __CK_C_GET_TRANSFORM(\(v));
            __CK_C_BEGIN_PATH(\(v)); __CK_C_MOVE_TO(\(id), \(v), 0); __CK_C_LINE_TO(\(id), 1, \(v));
            __CK_C_ARC(\(id), 4, 4, 2, 0, \(v), false); __CK_C_ELLIPSE(\(id), 4, 4, \(v), 2, 0, 0, 6, false);
            __CK_C_ROUND_RECT(\(id), 0, 0, \(v), 4, 1); __CK_C_ROUND_RECT4(\(id), 0, 0, 4, 4, \(v), 1, 1, 1);
            __CK_C_RECT(\(id), \(v), 0, 1, 1); __CK_C_CLIP(\(v), \(v)); __CK_C_FILL(\(v), \(v));
            __CK_C_IS_POINT_IN_PATH(\(id), \(v), 1, \(v)); __CK_C_IS_POINT_IN_STROKE(\(id), 1, \(v));
            __CK_C_FILL_RECT(\(id), \(v), 0, 4, 4); __CK_C_STROKE_RECT(\(id), 0, 0, \(v), 4);
            __CK_C_CLEAR_RECT(\(id), 0, \(v), 4, 4); __CK_C_BEGIN_PATH(\(id));
            __CK_C_DRAW_IMG(\(id), \(id), \(v), 0, 4, 4, 0, 0, 4, 4);
            __CK_C_DRAW_IMG(\(id), \(id), 0, 0, 4, 4, \(v), 0, \(v), 4);
            __CK_C_DRAW_QR(\(id), 'x', \(v), 0, \(v), \(v), \(v));
            __CK_C_CREATE_PATTERN(\(v), \(v)); __CK_C_RELEASE_PATTERN(\(v));
            __CK_C_SET_PAINT_PATTERN(\(id), false, \(v), [\(v)]);
            __CK_C_SET_DEV_OVERLAY(\(v)); __CK_C_SET_DEV_OVERLAY(0);
            __CK_C_TO_DATA_URL(\(v), 'image/jpeg', \(v));
            __CK_C_RESTORE(\(id));
            """)
            assertBridgeWorks("(value \(v))")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "hostile scalar arguments finish promptly")
    }

    func testNumberListArgumentsRejectNonNumbers() {
        let lists = [
            "['a', null]", "[null]", "[undefined]", "[1, , 2]", "[{}]", "[[1]]", "['1']", "{ length: 5 }",
            "{ length: 1e300 }", "'1,2'", "42", "new DataView(new ArrayBuffer(8))", "[Symbol()]",
            "new Proxy([1, 2], { get(t, k) { return k === 'length' ? 2 ** 40 : t[k]; } })",
            "Object.defineProperty([1, 2], 0, { get() { throw new Error('x'); } })",
            "[NaN, Infinity, -Infinity, 1e300]", "new Array(100000)",
        ]
        for list in lists {
            js("""
            __CK_C_SET_DASH(\(id), \(list), 0);
            __CK_C_SET_FILTER(\(id), \(list));
            __CK_C_SET_PAINT_GRADIENT(\(id), false, 0, \(list), [0, 255, 0, 0, 255]);
            __CK_C_SET_PAINT_GRADIENT(\(id), true, 1, [0, 0, 0, 8, 8, 8], \(list));
            __CK_C_SET_PAINT_GRADIENT(\(id), false, 0, [0, 0, 8, 8], [0, 255, 0, 0, 255]);
            __CK_C_FILL_LINEAR(\(id), 0, 0, 1, 1, 0, 0, 1, 1, \(list));
            __CK_C_FILL_RADIAL(\(id), \(list), [0, 0, 0, 0, 0]);
            __CK_C_FILL_PATH_LINEAR(\(id), 0, 0, 1, 1, \(list));
            __CK_C_FILL_PATH_RADIAL(\(id), 0, 0, 0, 1, 1, 1, \(list));
            var pid = __CK_C_CREATE_PATTERN(\(id), 0);
            __CK_C_SET_PAINT_PATTERN(\(id), false, pid, \(list));
            __CK_C_RELEASE_PATTERN(pid);
            """)
            assertBridgeWorks("(\(list))")
        }
        // Non-finite gradient geometry is ignored rather than handed to CoreGraphics.
        for v in Self.hostile.prefix(3) {
            js("""
            __CK_C_SET_PAINT_GRADIENT(\(id), false, 1, [0, 0, \(v), 8, 8, 8], [0, 255, 0, 0, 255]);
            __CK_C_FILL_LINEAR(\(id), 0, 0, \(v), 1, 0, 0, 1, 1, []);
            __CK_C_FILL_PATH_RADIAL(\(id), 0, 0, \(v), 1, 1, 1, []);
            __CK_C_FILL_RADIAL(\(id), [0, 0, 1, 1, 0, 0, \(v), 1, 1, 1], []);
            """)
        }
        // Valid lists still apply: a dashed stroke leaves gaps.
        js("""
        __CK_C_CLEAR_RECT(\(id), 0, 0, 8, 8);
        __CK_C_SET_STROKE(\(id), 255, 255, 255, 255); __CK_C_SET_LW(\(id), 2);
        __CK_C_SET_DASH(\(id), new Float64Array([2, 2]), 0);
        __CK_C_BEGIN_PATH(\(id)); __CK_C_MOVE_TO(\(id), 0, 4); __CK_C_LINE_TO(\(id), 8, 4); __CK_C_STROKE(\(id));
        """)
        XCTAssertEqual(pixel(1, 4)[3], 255, "dash on")
        XCTAssertEqual(pixel(3, 4)[3], 0, "dash gap")
        assertBridgeWorks()
    }

    func testShortDashesOnHugePathsStayBounded() {
        let started = Date()
        for coord in ["1e300", "1e12", "2 ** 53", "-1e300"] {
            js("""
            __CK_C_SET_STROKE(\(id), 255, 255, 255, 255);
            __CK_C_SET_DASH(\(id), [0.5, 0.25], 0);
            __CK_C_BEGIN_PATH(\(id)); __CK_C_MOVE_TO(\(id), 0, 1); __CK_C_LINE_TO(\(id), \(coord), 1); __CK_C_STROKE(\(id));
            __CK_C_BEGIN_PATH(\(id)); __CK_C_ARC(\(id), 0, 0, \(coord), 0, 6, false); __CK_C_STROKE(\(id));
            __CK_C_STROKE_RECT(\(id), 0, 0, \(coord), \(coord));
            __CK_C_SET_PAINT_GRADIENT(\(id), true, 0, [0, 0, 8, 0], [0, 255, 0, 0, 255]);
            __CK_C_BEGIN_PATH(\(id)); __CK_C_MOVE_TO(\(id), 0, 1); __CK_C_LINE_TO(\(id), \(coord), 1); __CK_C_STROKE(\(id));
            __CK_C_SET_FONT(\(id), 'sans-serif', \(coord), 400, false);
            __CK_C_STROKE_TEXT(\(id), 'Hi', 0, 8, -1);
            __CK_C_SET_DASH(\(id), [0.5, 0.25], \(coord));
            __CK_C_BEGIN_PATH(\(id)); __CK_C_MOVE_TO(\(id), 0, 1); __CK_C_LINE_TO(\(id), 8, 1); __CK_C_STROKE(\(id));
            __CK_C_STROKE_RECT(\(id), 1, 1, 4, 4);
            """)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "dashed strokes of huge paths finish promptly")

        // Painted-dash threshold (1,000,000 painted dashes): 500,500 painted dashes stays dashed,
        // >1,000,000 painted dashes falls back to solid, and the next short stroke restores dashing.
        js("""
        __CK_C_SET_STROKE(\(id), 255, 255, 255, 255);
        __CK_C_SET_LW(\(id), 2);
        __CK_C_SET_DASH(\(id), [2, 2], 0);
        __CK_C_CLEAR_RECT(\(id), 0, 0, 8, 8);
        __CK_C_BEGIN_PATH(\(id)); __CK_C_MOVE_TO(\(id), 0, 4); __CK_C_LINE_TO(\(id), 2002000, 4); __CK_C_STROKE(\(id));
        """)
        XCTAssertEqual(pixel(1, 4)[3], 255, "below painted-dash limit draws dash")
        XCTAssertEqual(pixel(3, 4)[3], 0, "below painted-dash limit keeps gap")

        js("""
        __CK_C_CLEAR_RECT(\(id), 0, 0, 8, 8);
        __CK_C_BEGIN_PATH(\(id)); __CK_C_MOVE_TO(\(id), 0, 4); __CK_C_LINE_TO(\(id), 4000008, 4); __CK_C_STROKE(\(id));
        """)
        XCTAssertEqual(pixel(3, 4)[3], 255, "above painted-dash limit falls back to solid")

        js("""
        __CK_C_CLEAR_RECT(\(id), 0, 0, 8, 8);
        __CK_C_BEGIN_PATH(\(id)); __CK_C_MOVE_TO(\(id), 0, 4); __CK_C_LINE_TO(\(id), 8, 4); __CK_C_STROKE(\(id));
        """)
        XCTAssertEqual(pixel(1, 4)[3], 255, "subsequent short stroke draws dash")
        XCTAssertEqual(pixel(3, 4)[3], 0, "subsequent short stroke restores gap")

        // Positive and negative periodic offsets match their in-period equivalent.
        let sampleOffset: (String) -> [Int] = { expr in
            self.js("""
            __CK_C_CLEAR_RECT(\(self.id), 0, 0, 8, 8);
            __CK_C_SET_DASH(\(self.id), [2, 2], \(expr));
            __CK_C_BEGIN_PATH(\(self.id)); __CK_C_MOVE_TO(\(self.id), 0, 4); __CK_C_LINE_TO(\(self.id), 8, 4); __CK_C_STROKE(\(self.id));
            """)
            return (0..<8).map { self.pixel($0, 4)[3] }
        }
        let baseRow = sampleOffset("1")
        XCTAssertEqual(sampleOffset("1 + 4 * 1000000"), baseRow, "positive periodic offset matches")
        XCTAssertEqual(sampleOffset("1 - 4 * 1000000"), baseRow, "negative periodic offset matches")
        assertBridgeWorks()
    }

    func testFilterRejectsNonFiniteOpcodes() {
        for v in Self.hostile {
            js("__CK_C_SET_FILTER(\(id), [\(v), 1]); __CK_C_FILL_RECT(\(id), 0.5, 0.5, 3, 3)")
            if ["NaN", "Infinity", "-Infinity", "1e300", "-1e300", "2 ** 53", "-(2 ** 63)"].contains(v) {
                XCTAssertNil(engine.canvas(for: id)?.state.filter, "opcode \(v) is rejected")
            }
            js("__CK_C_SET_FILTER(\(id), [7, \(v)]); __CK_C_FILL_RECT(\(id), 0.5, 0.5, 3, 3)")
            if ["NaN", "Infinity", "-Infinity"].contains(v) {
                XCTAssertNil(engine.canvas(for: id)?.state.filter, "amount \(v) is rejected")
            }
            assertBridgeWorks("(value \(v))")
        }
        js("__CK_C_SET_FILTER(\(id), [7, 1])")
        XCTAssertNotNil(engine.canvas(for: id)?.state.filter, "a valid filter still applies")
    }

    // MARK: Canvas sizes

    func testHugeOrNegativeCanvasSizesFailSafely() throws {
        let offscreen = makeCanvas(4, 4)
        let sizes = [
            ("1e300", "1e300"), ("Infinity", "1"), ("1", "-Infinity"), ("NaN", "NaN"), ("2 ** 31", "2 ** 31"),
            ("2 ** 62", "4"), ("-(2 ** 63)", "-(2 ** 63)"), ("100000", "100000"), ("16385", "1"), ("1", "16385"),
            ("16384", "16384"), ("-5", "10"), ("10", "-5"),
        ]
        for (w, h) in sizes {
            js("__CK_C_RESIZE(\(offscreen), \(w), \(h))")
            // Both sides <= 0 (NaN reads as 0) releases the canvas, as resizing to 0 x 0 does.
            if let cv = engine.canvas(for: offscreen) {
                XCTAssertEqual(cv.width * cv.height, 0, "\(w) x \(h) allocates nothing")
                XCTAssertNil(cv.pixels32, "\(w) x \(h)")
            }
            js("__CK_C_FILL_RECT(\(offscreen), 0, 0, 4, 4); __CK_C_DRAW_IMG(\(id), \(offscreen), 0, 0, 4, 4, 0, 0, 4, 4)")
            js("__CK_C_RESIZE(\(offscreen), 4, 4)")
            XCTAssertEqual(engine.canvas(for: offscreen)?.width, 4, "a valid resize after \(w) x \(h) still works")
        }
        js("__CK_C_RESIZE(\(offscreen), 1920, 1080)")
        XCTAssertEqual(engine.canvas(for: offscreen)?.width, 1920, "a large valid canvas still allocates")
        assertBridgeWorks()
    }

    // MARK: Fonts

    func testNonFiniteFontSizesFallBackToDefault() throws {
        for v in ["Infinity", "-Infinity", "NaN", "-0", "-1e300"] {
            js("__CK_C_SET_FONT(\(id), 'sans-serif', \(v), \(v), \(v))")
            let size = try XCTUnwrap(engine.canvas(for: id)?.state.fontSize)
            XCTAssertEqual(size, 16, "font size \(v)")
            let width = js("__CK_C_MEASURE_TEXT(\(id), 'Hi')").toDouble()
            XCTAssertTrue(width.isFinite && width > 0, "measureText with font size \(v): \(width)")
            let ex = (js("__CK_C_MEASURE_TEXT_EX(\(id), 'Hi')").toArray() as? [NSNumber])?.map(\.doubleValue) ?? []
            XCTAssertEqual(ex.count, 7)
            XCTAssertTrue(ex.allSatisfy(\.isFinite), "TextMetrics with font size \(v): \(ex)")
            js("__CK_C_FILL_TEXT(\(id), 'Hi', 0, 8, NaN); __CK_C_STROKE_TEXT(\(id), 'Hi', 0, 8, Infinity)")
        }
        js("__CK_C_SET_FONT(\(id), 'sans-serif', 24, 700, false)")
        XCTAssertEqual(engine.canvas(for: id)?.state.fontSize, 24)
        assertBridgeWorks()
    }

    // MARK: Image data

    func testImageDataRectanglesRejectOverflow() {
        let rects = [
            ("-(2 ** 63)", "0", "1", "1"), ("0", "-(2 ** 63)", "1", "1"), ("2 ** 63", "2 ** 63", "2 ** 63", "2 ** 63"),
            ("0", "0", "1e300", "1e300"), ("-1e300", "-1e300", "1e300", "1e300"), ("NaN", "NaN", "Infinity", "-Infinity"),
            ("2 ** 62", "2 ** 62", "2 ** 62", "2 ** 62"), ("-4", "-4", "2 ** 31", "2 ** 31"), ("0", "0", "-1", "-1"),
        ]
        for (x, y, w, h) in rects {
            js("""
            var buf = new Uint8ClampedArray(256);
            __CK_C_GET_IMG(\(id), buf, \(x), \(y), \(w), \(h), false);
            __CK_C_GET_IMG(\(id), buf, \(x), \(y), \(w), \(h), true);
            __CK_C_PUT_IMG(\(id), buf, \(w), \(h), \(x), \(y), \(x), \(y), \(w), \(h));
            __CK_C_PUT_IMG(\(id), buf, 8, 8, \(x), \(y), 0, 0, 8, 8);
            __CK_C_PUT_IMG(\(id), buf, 8, 8, 0, 0, \(x), \(y), \(w), \(h));
            """)
            assertBridgeWorks("(rect \(x), \(y), \(w), \(h))")
        }
    }

    func testImageDataRejectsNonTypedArraysAndReadsMisalignedViews() {
        for kind in ["[1, 2, 3, 4]", "{ length: 4 }", "new DataView(new ArrayBuffer(16))", "new ArrayBuffer(16)", "null", "'abcd'"] {
            let read = js("__CK_C_GET_IMG(\(id), \(kind), 0, 0, 1, 1, false)").toBool()
            XCTAssertFalse(read, "\(kind) is not written to")
            js("__CK_C_PUT_IMG(\(id), \(kind), 1, 1, 0, 0, 0, 0, 1, 1)")
            assertBridgeWorks("(\(kind))")
        }
        // Byte views at any offset round-trip pixels exactly as an aligned view does.
        for offset in [0, 1, 2, 3] {
            js("""
            var bytes = new Uint8ClampedArray(64 + \(offset)).subarray(\(offset));
            for (var i = 0; i < 16; i++) { bytes[i * 4] = 10 * i; bytes[i * 4 + 1] = 7; bytes[i * 4 + 2] = 200; bytes[i * 4 + 3] = 255; }
            __CK_C_PUT_IMG(\(id), bytes, 4, 4, 2, 2, 0, 0, 4, 4);
            var back = new Uint8Array(68).subarray(\(offset ^ 1), 64 + (\(offset) ^ 1));
            var whole = __CK_C_GET_IMG(\(id), back, 2, 2, 4, 4, false);
            """)
            XCTAssertTrue(js("whole").toBool(), "offset \(offset)")
            XCTAssertEqual(js("Array.from(back).join(',') === Array.from(bytes).join(',')").toBool(), true, "offset \(offset)")
            XCTAssertEqual(pixel(3, 2), [10, 7, 200, 255], "offset \(offset)")
        }
        // A length that is not a whole number of pixels, or too short for the rect, is clipped to what it holds.
        js("__CK_C_PUT_IMG(\(id), new Uint8Array(7), 2, 2, 0, 0, 0, 0, 2, 2); __CK_C_GET_IMG(\(id), new Uint8Array(7), 0, 0, 2, 2, true)")
        assertBridgeWorks()
    }

    // MARK: Seeded fuzz

    func testSeededFuzzAcrossBridgeEntryPoints() throws {
        var rng = SplitMix64(seed: 0xC0C4_C17B_A7C4)
        let offscreen = makeCanvas(16, 16)
        let ids = [Double(id), Double(offscreen), 0, -1, 999]
        let specials: [Double] = [.nan, .infinity, -.infinity, 1e300, -1e300, -0.0, 0.5, 9_007_199_254_740_992,
                                  -9_223_372_036_854_775_808, 2_147_483_648]
        func number(_ validRange: ClosedRange<Double>) -> Double {
            switch rng.next() % 4 {
            case 0: return specials[Int(rng.next() % UInt64(specials.count))]
            case 1: return Double(rng.next() % 2_000) / 10 - 100
            default: return (validRange.lowerBound + (validRange.upperBound - validRange.lowerBound) * rng.unit()).rounded()
            }
        }
        func canvasId() -> Double { rng.next() % 5 == 0 ? number(0...3) : ids[Int(rng.next() % 2)] }

        let batch = js("new Float64Array(96)")
        let batchObj = try XCTUnwrap(JSValueToObject(ctx.jsGlobalContextRef, batch.jsValueRef, nil))
        let arities = [0, 2, 2, 0, 4, 6, 5, 4, 6, 8, 5, 8]
        let global = try XCTUnwrap(ctx.globalObject)
        func call(_ name: String, _ args: [Any]) {
            _ = global.objectForKeyedSubscript(name)?.call(withArguments: args)
        }
        let started = Date()
        for iteration in 0..<2_000 {
            let iterStart = CFAbsoluteTimeGetCurrent()
            // A path batch mixing valid records with malformed ones.
            let q = try XCTUnwrap(JSObjectGetTypedArrayBytesPtr(ctx.jsGlobalContextRef, batchObj, nil))
                .assumingMemoryBound(to: Double.self)
            var n = 0
            while n < 80 {
                let valid = rng.next() % 5 != 0
                let op = valid ? Int(rng.next() % 12) + 1 : -1
                q[n] = valid ? Double(op) : number(0...14)
                q[n + 1] = canvasId()
                n += 2
                for _ in 0..<(valid ? arities[op - 1] : Int(rng.next() % 8)) where n < 96 {
                    q[n] = number(-4...20)
                    n += 1
                }
            }
            let counts: [Double] = [Double(n), Double(n + Int(rng.next() % 64)), number(0...96), 96]
            call("__CK_C_PATH_BATCH", [batch, counts[Int(rng.next() % 4)]])
            call("__CK_C_FILL", [canvasId(), number(0...1)])

            switch iteration % 6 {
            case 0:
                let list: [Any] = (0..<Int(rng.next() % 6)).map { _ in
                    rng.next() % 7 == 0 ? (rng.next() % 2 == 0 ? "x" as Any : NSNull()) : number(0...4) as Any
                }
                call("__CK_C_SET_DASH", [canvasId(), list, number(0...4)])
                call("__CK_C_SET_FILTER", [canvasId(), rng.next() % 3 == 0 ? list : [number(0...8), number(0...2)]])
                call("__CK_C_STROKE", [canvasId()])
            case 1:
                let w = number(0...6), h = number(0...6)
                let data = js("new Uint8ClampedArray(\(rng.next() % 160))")
                call("__CK_C_GET_IMG", [canvasId(), data, number(-4...16), number(-4...16), w, h, rng.next() % 2 == 0])
                call("__CK_C_PUT_IMG", [canvasId(), data, w, h, number(-4...16), number(-4...16),
                                        number(-2...6), number(-2...6), number(-6...6), number(-6...6)])
            case 2:
                call("__CK_C_RESIZE", [Double(offscreen), number(1...24), number(1...24)])
                call("__CK_C_DRAW_IMG", [canvasId(), canvasId()] + (0..<8).map { _ in number(-4...16) })
            case 3:
                call("__CK_C_SET_FONT", [canvasId(), "sans-serif", number(1...40), number(100...900), rng.next() % 2 == 0])
                call("__CK_C_MEASURE_TEXT", [canvasId(), "Couch"])
                call("__CK_C_FILL_TEXT", [canvasId(), "Kit", number(0...16), number(0...16), number(-1...40)])
            case 4:
                call("__CK_C_SET_PAINT_GRADIENT", [canvasId(), rng.next() % 2 == 0, number(0...1),
                                                   (0..<6).map { _ in number(0...16) }, (0..<10).map { _ in number(0...255) }])
                call("__CK_C_FILL_RECT", [canvasId(), number(0...16), number(0...16), number(0...16), number(0...16)])
            default:
                let target = canvasId()
                call("__CK_C_SAVE", [target])
                call("__CK_C_SET_TRANSFORM", [target] + (0..<6).map { _ in number(-2...2) })
                call("__CK_C_CLIP", [target, number(0...1)])
                call("__CK_C_STROKE_RECT", [target, number(0...8), number(0...8), number(0...8), number(0...8)])
                call("__CK_C_RESTORE", [target])
            }
            if iteration % 250 == 249 {
                js("__CK_C_RESET(\(id)); __CK_C_RESIZE(\(offscreen), 16, 16)")
                assertBridgeWorks("(fuzz iteration \(iteration))")
            }
            let iterDt = CFAbsoluteTimeGetCurrent() - iterStart
            if iterDt > 1.0 {
                fputs(String(format: "[fuzz-slow] iter=%d case=%d dt=%.3fs\n", iteration, iteration % 6, iterDt), stderr)
                fflush(stderr)
            }
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 10, "fuzz run stays fast")
        assertBridgeWorks("(after fuzz)")
    }

    // MARK: The shim's own calls

    func testShimDrawingIsUnchanged() throws {
        let shimCtx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        shimCtx.exceptionHandler = { _, e in exceptions.append(e?.toString() ?? "?") }
        let shimEngine = CouchCanvasEngine(prefersIOSurface: false)
        shimEngine.install(into: shimCtx)
        shimCtx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        let result = shimCtx.evaluateScript("""
        (function () {
          var c = document.createElement('canvas'); c.width = 16; c.height = 16;
          var g = c.getContext('2d');
          g.fillStyle = '#ff0000'; g.beginPath(); g.moveTo(0, 0); g.lineTo(8, 0); g.lineTo(8, 8); g.lineTo(0, 8); g.closePath(); g.fill();
          var grad = g.createLinearGradient(8, 0, 16, 0); grad.addColorStop(0, '#00ff00'); grad.addColorStop(1, '#00ff00');
          g.fillStyle = grad; g.fillRect(8, 0, 8, 8);
          g.strokeStyle = '#ffffff'; g.lineWidth = 2;
          g.setLineDash([2, 2]);
          g.beginPath(); g.moveTo(0, 10); g.lineTo(8, 10); g.stroke();
          var dashOn = g.getImageData(1, 10, 1, 1).data[3];
          var dashGap = g.getImageData(3, 10, 1, 1).data[3];
          g.font = '12px sans-serif';
          var tw = g.measureText('Hi').width > 0;
          g.filter = 'opacity(0.5)';
          g.fillStyle = '#ff0000';
          g.fillRect(8, 8, 8, 8);
          g.filter = 'none';
          var filteredAlpha = g.getImageData(12, 12, 1, 1).data[3];
          var img = g.createImageData(2, 2); for (var i = 0; i < 16; i += 4) { img.data[i + 2] = 255; img.data[i + 3] = 255; }
          g.putImageData(img, 0, 12);
          var out = [g.getImageData(4, 4, 1, 1).data, g.getImageData(12, 4, 1, 1).data, g.getImageData(1, 13, 1, 1).data];
          return out.map(function (d) { return Array.from(d).join(','); }).join(' ')
            + ' ' + dashOn + ',' + dashGap + ' ' + tw + ' ' + (filteredAlpha > 100 && filteredAlpha < 160);
        })()
        """)
        XCTAssertEqual(exceptions, [])
        XCTAssertEqual(result?.toString(), "255,0,0,255 0,255,0,255 0,0,255,255 255,0 true true")
    }

    func testShimSetLineDashLimitKeepsJSAndNativeInSync() throws {
        let shimCtx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        shimCtx.exceptionHandler = { _, e in exceptions.append(e?.toString() ?? "?") }
        let shimEngine = CouchCanvasEngine(prefersIOSurface: false)
        shimEngine.install(into: shimCtx)
        shimCtx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        let result = shimCtx.evaluateScript("""
        (function () {
          var c = document.createElement('canvas'); c.width = 16; c.height = 16;
          var g = c.getContext('2d');
          g.strokeStyle = '#ffffff'; g.lineWidth = 2;
          // Odd list of 32,767 duplicates to 65,534 (within limit).
          var okOdd = new Array(32767).fill(2);
          g.setLineDash(okOdd);
          var okLen = g.getLineDash().length;
          // Establish a known dash pattern, then attempt an odd list of 32,769 (duplicates to 65,538 > limit).
          g.setLineDash([2, 2]);
          g.setLineDash(new Array(32769).fill(4));
          var kept = g.getLineDash().join(',');
          // Offset change after rejected oversized list must still reach native state.
          g.lineDashOffset = 2;
          g.clearRect(0, 0, 16, 16);
          g.beginPath(); g.moveTo(0, 4); g.lineTo(8, 4); g.stroke();
          var shiftedGap = g.getImageData(1, 4, 1, 1).data[3];
          var shiftedDash = g.getImageData(3, 4, 1, 1).data[3];
          return [okLen, kept, shiftedGap, shiftedDash].join('|');
        })()
        """)
        XCTAssertEqual(exceptions, [])
        XCTAssertEqual(result?.toString(), "65534|2,2|0|255")
    }

    func testArcAndEllipseNormalizeHugeAnglesToSingleTurn() throws {
        ctx.exceptionHandler = { _, ex in
            XCTFail("Unexpected JS exception: \(String(describing: ex))")
        }
        let tau = Double.pi * 2

        // Exact trig-phase reduction across normal and extreme finite angles (including 1e300 where 53-bit fmod loses phase).
        XCTAssertEqual(CouchBitmapCanvas.reduceAngle(0), 0)
        XCTAssertEqual(CouchBitmapCanvas.reduceAngle(-0.0), 0)
        XCTAssertEqual(CouchBitmapCanvas.reduceAngle(-0.0).sign, .plus)
        XCTAssertEqual(CouchBitmapCanvas.reduceAngle(tau), 0)
        XCTAssertEqual(CouchBitmapCanvas.reduceAngle(-tau), 0)
        let negTurnCW = CouchBitmapCanvas.normalizeArcAngles(start: 0, end: -tau, ccw: false)
        XCTAssertEqual(negTurnCW.start, 0)
        XCTAssertEqual(negTurnCW.end, 0)
        let posTurnCCW = CouchBitmapCanvas.normalizeArcAngles(start: 0, end: tau, ccw: true)
        XCTAssertEqual(posTurnCCW.start, 0)
        XCTAssertEqual(posTurnCCW.end, 0)

        for angle in [0.0, -0.0, Double.pi, -Double.pi / 2, 1e6, Double(1 << 53), 1e300, -1e300, 1e308, -1e308] {
            let r = CouchBitmapCanvas.reduceAngle(angle)
            XCTAssertTrue(r.isFinite && r >= 0 && r < tau, "reduced angle must be in [0, 2π) for \(angle), got \(r)")
            XCTAssertEqual(cos(r), cos(angle), accuracy: 1e-12, "cos phase mismatch for \(angle)")
            XCTAssertEqual(sin(r), sin(angle), accuracy: 1e-12, "sin phase mismatch for \(angle)")
        }

        // Exact directed sweep invariants: full turns, near-2π precision boundaries, zero sweeps, and partial CW/CCW arcs.
        for (sa, ea, ccw, expectedSweep) in [
            (0.0, 6284.0, false, tau),
            (0.0, 1e300, false, tau),
            (-1e308, 1e308, false, tau),
            (0.0, -1e300, true, -tau),
            (1e308, -1e308, true, -tau),
            (0.0, Double(1 << 53), false, tau),
            (-1.0, -1.0000000000000002, false, tau),
            (-1.0, -0.9999999999999999, true, -tau),
            (0.0, 0.0, false, 0.0),
            (0.0, 0.0, true, 0.0),
            (1e300, 1e300 + 1.0, false, 0.0),
            (0.0, -tau, false, 0.0),
            (0.0, tau, true, 0.0),
            (0.0, Double.pi, false, Double.pi),
            (0.0, -Double.pi / 2, false, 3 * Double.pi / 2),
            (3 * Double.pi / 2, Double.pi / 2, false, Double.pi),
            (1.0, 0.5, false, tau - 0.5),
            (0.0, Double.pi / 2, true, -3 * Double.pi / 2),
            (0.0, -Double.pi / 2, true, -Double.pi / 2),
            (1.0, 0.5, true, -0.5),
        ] {
            let (s, e) = CouchBitmapCanvas.normalizeArcAngles(start: sa, end: ea, ccw: ccw)
            XCTAssertTrue(s.isFinite && e.isFinite, "normalized angles must be finite for (\(sa), \(ea), \(ccw))")
            XCTAssertLessThanOrEqual(abs(Double(e - s)), tau + 1e-9, "sweep must never exceed 2π for (\(sa), \(ea), \(ccw))")
            XCTAssertEqual(Double(e - s), expectedSweep, accuracy: 1e-12, "unexpected sweep for (\(sa), \(ea), \(ccw))")
            XCTAssertEqual(cos(Double(s)), cos(sa), accuracy: 1e-12, "start cos mismatch for (\(sa), \(ea), \(ccw))")
            XCTAssertEqual(sin(Double(s)), sin(sa), accuracy: 1e-12, "start sin mismatch for (\(sa), \(ea), \(ccw))")
        }

        // Opposite-direction huge-angle arcs must stay single-turn and preserve both endpoint phases.
        for (sa, ea, ccw) in [
            (0.0, -1e300, false),
            (1e300, 0.0, false),
            (1e308, -1e308, false),
            (-1e308, 1e308, true),
        ] {
            let (s, e) = CouchBitmapCanvas.normalizeArcAngles(start: sa, end: ea, ccw: ccw)
            let sweep = Double(e - s)
            XCTAssertTrue(s.isFinite && e.isFinite)
            if ccw {
                XCTAssertTrue(sweep <= 0 && sweep >= -tau, "ccw sweep out of [-2π, 0] for (\(sa), \(ea)): \(sweep)")
            } else {
                XCTAssertTrue(sweep >= 0 && sweep <= tau, "cw sweep out of [0, 2π] for (\(sa), \(ea)): \(sweep)")
            }
            XCTAssertEqual(cos(Double(s)), cos(sa), accuracy: 1e-12)
            XCTAssertEqual(sin(Double(s)), sin(sa), accuracy: 1e-12)
            XCTAssertEqual(cos(Double(e)), cos(ea), accuracy: 1e-12)
            XCTAssertEqual(sin(Double(e)), sin(ea), accuracy: 1e-12)
        }

        let cv = try XCTUnwrap(engine.canvas(for: id))
        let countPathElements: () -> Int = {
            var count = 0
            cv.ctx?.path?.applyWithBlock { _ in count += 1 }
            return count
        }

        let started = Date()
        for (pos, neg) in [("6284", "-6284"), ("1e12", "-1e12"), ("2 ** 53", "-(2 ** 53)"), ("1e300", "-1e300")] {
            // Full-sweep arc (ccw=false, 0 -> +huge) and (ccw=true, 0 -> -huge) must draw a single-turn circle.
            js("""
            __CK_C_RESET(\(id));
            __CK_C_SET_FILL(\(id), 0, 255, 0, 255);
            __CK_C_BEGIN_PATH(\(id));
            __CK_C_ARC(\(id), 4, 4, 3, 0, \(pos), false);
            """)
            let arcElems = countPathElements()
            XCTAssertGreaterThanOrEqual(arcElems, 4, "arc 0..\(pos) must not be silently dropped")
            XCTAssertLessThanOrEqual(arcElems, 6, "arc 0..\(pos) must normalize to one turn (<= 4 Beziers)")
            js("__CK_C_FILL(\(id), 0)")
            XCTAssertEqual(pixel(4, 4), [0, 255, 0, 255], "arc 0..\(pos) must fill circle interior")

            js("""
            __CK_C_RESET(\(id));
            __CK_C_SET_FILL(\(id), 0, 255, 255, 255);
            __CK_C_BEGIN_PATH(\(id));
            __CK_C_ARC(\(id), 4, 4, 3, 0, \(neg), true);
            """)
            let ccwElems = countPathElements()
            XCTAssertGreaterThanOrEqual(ccwElems, 4, "ccw arc 0..\(neg) must not be silently dropped")
            XCTAssertLessThanOrEqual(ccwElems, 6, "ccw arc 0..\(neg) must normalize to one turn")
            js("__CK_C_FILL(\(id), 0)")
            XCTAssertEqual(pixel(4, 4), [0, 255, 255, 255], "ccw arc 0..\(neg) must fill circle interior")

            // Circular (rx == ry), elliptical (rx != ry), and degenerate (ry == 0) ellipses with huge angles and rotation.
            js("""
            __CK_C_RESET(\(id));
            __CK_C_SET_FILL(\(id), 0, 0, 255, 255);
            __CK_C_BEGIN_PATH(\(id));
            __CK_C_ELLIPSE(\(id), 4, 4, 3, 3, \(pos), 0, \(pos), false);
            """)
            XCTAssertGreaterThanOrEqual(countPathElements(), 4)
            XCTAssertLessThanOrEqual(countPathElements(), 6)
            js("__CK_C_FILL(\(id), 0)")
            XCTAssertEqual(pixel(4, 4), [0, 0, 255, 255], "circular ellipse 0..\(pos) must fill")

            js("""
            __CK_C_RESET(\(id));
            __CK_C_SET_FILL(\(id), 255, 255, 0, 255);
            __CK_C_BEGIN_PATH(\(id));
            __CK_C_ELLIPSE(\(id), 4, 4, 3, 2, \(pos), 0, \(pos), false);
            """)
            XCTAssertGreaterThanOrEqual(countPathElements(), 4)
            XCTAssertLessThanOrEqual(countPathElements(), 6)
            js("__CK_C_FILL(\(id), 0)")
            XCTAssertEqual(pixel(4, 4), [255, 255, 0, 255], "elliptical ellipse 0..\(pos) must fill")

            js("""
            __CK_C_RESET(\(id));
            __CK_C_BEGIN_PATH(\(id));
            __CK_C_ELLIPSE(\(id), 4, 4, 3, 0, \(pos), \(neg), \(pos), false);
            """)
            XCTAssertEqual(countPathElements(), 33, "degenerate ellipse must emit bounded 32-segment polyline")
            js("__CK_C_STROKE(\(id))")
        }

        // Almost-full sweep near precision boundary must fill a full circle rather than collapsing to zero sweep.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_FILL(\(id), 255, 0, 255, 255);
        __CK_C_BEGIN_PATH(\(id));
        __CK_C_ARC(\(id), 4, 4, 3, -1, -1.0000000000000002, false);
        """)
        XCTAssertGreaterThanOrEqual(countPathElements(), 4)
        XCTAssertLessThanOrEqual(countPathElements(), 6)
        js("__CK_C_FILL(\(id), 0)")
        XCTAssertEqual(pixel(4, 4), [255, 0, 255, 255], "almost-full clockwise sweep must not collapse to zero")

        // Verify ellipse rotation by 1e300 preserves exact trig phase (endpoint at sa=0 is center + (rx*cos(rot), rx*sin(rot))).
        js("""
        __CK_C_RESET(\(id));
        __CK_C_BEGIN_PATH(\(id));
        __CK_C_ELLIPSE(\(id), 4, 4, 3, 0, 1e300, 0, 0, false);
        """)
        let rotatedStart = try XCTUnwrap(cv.ctx?.currentPointOfPath)
        XCTAssertEqual(Double(rotatedStart.x), 4.0 + 3.0 * cos(1e300), accuracy: 1e-11)
        XCTAssertEqual(Double(rotatedStart.y), 4.0 + 3.0 * sin(1e300), accuracy: 1e-11)

        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "huge-angle arcs and ellipses stay fast")
        assertBridgeWorks("(after huge-angle arcs)")
    }

    func testExtremeBlurFilterAndShadowBlurStayBounded() throws {
        ctx.exceptionHandler = { _, ex in
            XCTFail("Unexpected JS exception: \(String(describing: ex))")
        }

        XCTAssertEqual(CanvasFilter.maxBlurSigma, 128.0)
        XCTAssertEqual(CouchBitmapCanvas.maxShadowBlur, 128.0)
        XCTAssertEqual(CouchBitmapCanvas.maxShadowOffset, 2_048.0)

        let hugeFilter = try XCTUnwrap(CanvasFilter(encoded: [0, 1e300, 0, 1e300]))
        XCTAssertTrue(hugeFilter.spread.isFinite)
        XCTAssertEqual(hugeFilter.stages.count, 1, "cumulative blur sigma caps chained blurs at maxBlurSigma")
        XCTAssertEqual(hugeFilter.spread, CGFloat(CanvasFilter.maxBlurSigma * 3))
        XCTAssertLessThanOrEqual(Double(hugeFilter.spread), Double(CouchBitmapCanvas.maxDimension))
        if case let .blur(sigma) = hugeFilter.stages[0] {
            XCTAssertEqual(sigma, CanvasFilter.maxBlurSigma)
        } else {
            XCTFail("expected blur stage")
        }

        // Partial saturation across two blurs preserves exact cumulative budget.
        let partialFilter = try XCTUnwrap(CanvasFilter(encoded: [0, 100, 0, 100]))
        XCTAssertEqual(partialFilter.stages.count, 2)
        XCTAssertEqual(partialFilter.spread, CGFloat(CanvasFilter.maxBlurSigma * 3))
        if case let .blur(s0) = partialFilter.stages[0], case let .blur(s1) = partialFilter.stages[1] {
            XCTAssertEqual(s0, 100.0)
            XCTAssertEqual(s1, CanvasFilter.maxBlurSigma - 100.0)
        } else {
            XCTFail("expected two blur stages")
        }

        // Chain 12 blur(1e300) stages: cumulative budget stops after one maxBlurSigma stage.
        let saturatedEncoded = Array(repeating: [0.0, 1e300], count: 12).flatMap { $0 }
        let saturatedFilter = try XCTUnwrap(CanvasFilter(encoded: saturatedEncoded))
        XCTAssertEqual(saturatedFilter.stages.count, 1)
        XCTAssertEqual(saturatedFilter.spread, CGFloat(CanvasFilter.maxBlurSigma * 3))
        if case let .blur(sigma) = saturatedFilter.stages[0] {
            XCTAssertEqual(sigma, CanvasFilter.maxBlurSigma)
        } else {
            XCTFail("expected blur stage")
        }

        // Chain many small blurs: blur stage count is capped at maxBlurStages.
        let manySmallEncoded = Array(repeating: [0.0, 1.0], count: CanvasFilter.maxBlurStages + 4).flatMap { $0 }
        let manySmallFilter = try XCTUnwrap(CanvasFilter(encoded: manySmallEncoded))
        XCTAssertEqual(manySmallFilter.stages.count, CanvasFilter.maxBlurStages)
        XCTAssertEqual(manySmallFilter.spread, CGFloat(Double(CanvasFilter.maxBlurStages) * 3))

        // Invalid stage after a saturated blur still rejects the whole chain.
        XCTAssertNil(CanvasFilter(encoded: [0, 1e300, 0, -1]))

        // Negative radial gradient radii are rejected rather than passed to CoreGraphics.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_FILL(\(id), 0, 255, 0, 255);
        __CK_C_SET_PAINT_GRADIENT(\(id), false, 1, [0, 0, -5, 8, 8, 8], [0, 255, 0, 0, 255]);
        __CK_C_SET_PAINT_GRADIENT(\(id), false, 1, [0, 0, 0, 8, 8, -1e300], [0, 255, 0, 0, 255]);
        __CK_C_FILL_RECT(\(id), 0, 0, 8, 8);
        """)
        XCTAssertEqual(pixel(4, 4), [0, 255, 0, 255], "negative radial gradient radii must be ignored")

        // Deferred CTM sync recovery: start from non-identity (1, 2), apply a huge invertible translate (1e8, 0),
        // recover to a different safe translate (3, 3), and verify CoreGraphics path fill + getTransform().
        js("""
        __CK_C_RESET(\(id));
        __CK_C_TRANSLATE(\(id), 1, 2);
        __CK_C_TRANSLATE(\(id), 1e8, 0);
        __CK_C_SET_FILL(\(id), 255, 0, 0, 255);
        __CK_C_FILL_RECT(\(id), 0, 0, 8, 8);
        __CK_C_TRANSLATE(\(id), -1e8 + 2, 1);
        __CK_C_SET_FILL(\(id), 0, 255, 0, 255);
        __CK_C_BEGIN_PATH(\(id));
        __CK_C_MOVE_TO(\(id), 0, 0);
        __CK_C_LINE_TO(\(id), 3, 0);
        __CK_C_LINE_TO(\(id), 3, 3);
        __CK_C_LINE_TO(\(id), 0, 3);
        __CK_C_CLOSE_PATH(\(id));
        __CK_C_FILL(\(id), 0);
        """)
        let recoveredMatrix = (js("__CK_C_GET_TRANSFORM(\(id))").toArray() as? [NSNumber])?.map(\.doubleValue) ?? []
        XCTAssertEqual(recoveredMatrix, [1, 0, 0, 1, 3, 3], "getTransform must reflect recovered CTM (3, 3)")
        XCTAssertEqual(pixel(3, 3), [0, 255, 0, 255], "polygon path fill must land at recovered CTM origin (3, 3)")
        XCTAssertEqual(pixel(5, 5), [0, 255, 0, 255], "polygon path fill must cover interior (5, 5)")
        XCTAssertEqual(pixel(1, 2), [0, 0, 0, 0], "deferred draw and stale (1, 2) CTM must not paint (1, 2)")
        XCTAssertEqual(pixel(2, 3), [0, 0, 0, 0], "pixel left of recovered polygon must remain clear")
        XCTAssertEqual(pixel(3, 2), [0, 0, 0, 0], "pixel above recovered polygon must remain clear")
        XCTAssertEqual(pixel(6, 6), [0, 0, 0, 0], "pixel outside recovered polygon must remain clear")

        // Extreme arcTo coordinates and huge radii never stall or poison the path.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_BEGIN_PATH(\(id));
        __CK_C_MOVE_TO(\(id), 0, 0);
        __CK_C_ARC_TO(\(id), 1e300, 0, 0, 1e300, 1e300);
        __CK_C_STROKE(\(id));
        """)

        let saturatedJS = Array(repeating: "0, 1e300", count: 12).joined(separator: ", ")
        let started = Date()
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_FILTER(\(id), [0, 1e300]);
        __CK_C_SET_FILL(\(id), 255, 0, 0, 255);
        __CK_C_FILL_RECT(\(id), 1, 1, 6, 6);
        __CK_C_SET_FILTER(\(id), [\(saturatedJS)]);
        __CK_C_FILL_RECT(\(id), 1, 1, 6, 6);
        __CK_C_SET_FILTER(\(id), []);
        __CK_C_SET_SHADOW(\(id), 1e300, 2, 2, 0, 0, 0, 255);
        __CK_C_FILL_RECT(\(id), 1, 1, 6, 6);
        """)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "clamped blur filter and shadow blur finish promptly")
        assertBridgeWorks("(after extreme blur)")
    }

    func testClampedDashEstimatorMatchesQuartzOnLongScaledPath() throws {
        ctx.exceptionHandler = { _, ex in
            XCTFail("Unexpected JS exception: \(String(describing: ex))")
        }
        let cv = try XCTUnwrap(engine.canvas(for: id))
        let started = Date()
        // Build an 8px device path, then scale(1e-13, 1) so the user-space path length is 8e13.
        // With raw lineDash [1, 1e300], Quartz clamps segments to [1, maxCGCoordinate] (period 1e7 + 1),
        // which would generate ~8,000,000 dashes unless withBoundedDash estimates with the same clamped segments.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_STROKE(\(id), 255, 255, 255, 255);
        __CK_C_SET_LW(\(id), 2);
        __CK_C_BEGIN_PATH(\(id));
        __CK_C_MOVE_TO(\(id), 0, 4);
        __CK_C_LINE_TO(\(id), 8, 4);
        __CK_C_SCALE(\(id), 1e-13, 1);
        __CK_C_SET_DASH(\(id), [1, 1e300], 0);
        __CK_C_SAVE(\(id));
        __CK_C_STROKE(\(id));
        __CK_C_RESTORE(\(id));
        """)
        XCTAssertLessThan(Date().timeIntervalSince(started), 1, "clamped [1, 1e300] dash on scaled path must stay bounded")
        XCTAssertEqual(cv.state.lineDash, [1, CGFloat(1e300)], "raw state.lineDash must remain intact for getters and save/restore")
        XCTAssertEqual(cv.effectiveLineDash(), [1, CGFloat(CouchBitmapCanvas.maxCGCoordinate)])
        XCTAssertGreaterThan(
            CouchBitmapCanvas.DashBound(cv.effectiveLineDash()).count(length: 8e13),
            cv.maxDashCount,
            "estimator must exceed maxDashCount on the clamped effective dash pattern"
        )
        for x in 0..<8 {
            XCTAssertEqual(pixel(x, 4), [255, 255, 255, 255], "bounded fallback must stroke solid at (\(x), 4)")
        }
        assertBridgeWorks("(after clamped dash estimator check)")
    }

    func testLargeInvertibleTransformPreservesExistingClip() throws {
        ctx.exceptionHandler = { _, ex in
            XCTFail("Unexpected JS exception: \(String(describing: ex))")
        }
        let cv = try XCTUnwrap(engine.canvas(for: id))
        // Build a rect path (2, 2, 4, 4), apply a huge invertible translate (1e8, 0), clip against the existing
        // device-space path, cancel with translate(-1e8, 0), and draw a full-canvas polygon via CoreGraphics.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_BEGIN_PATH(\(id));
        __CK_C_RECT(\(id), 2, 2, 4, 4);
        __CK_C_TRANSLATE(\(id), 1e8, 0);
        """)
        XCTAssertFalse(cv.state.singular, "translate(1e8, 0) is invertible and must not be marked singular")
        XCTAssertTrue(cv.state.cgTransformDeferred, "translate(1e8, 0) must defer Quartz CTM sync")

        js("""
        __CK_C_CLIP(\(id), 0);
        __CK_C_TRANSLATE(\(id), -1e8, 0);
        __CK_C_SET_FILL(\(id), 0, 255, 0, 255);
        __CK_C_BEGIN_PATH(\(id));
        __CK_C_MOVE_TO(\(id), 0, 0);
        __CK_C_LINE_TO(\(id), 8, 0);
        __CK_C_LINE_TO(\(id), 8, 8);
        __CK_C_LINE_TO(\(id), 0, 8);
        __CK_C_CLOSE_PATH(\(id));
        __CK_C_FILL(\(id), 0);
        """)
        XCTAssertFalse(cv.state.cgTransformDeferred, "cancelling translate(1e8, 0) must clear deferred flag")
        for y in 2..<6 {
            for x in 2..<6 {
                XCTAssertEqual(pixel(x, y), [0, 255, 0, 255], "pixel (\(x), \(y)) inside preserved clip must be painted")
            }
        }
        for (x, y) in [(0, 0), (1, 4), (6, 4), (4, 1), (4, 6), (7, 7)] {
            XCTAssertEqual(pixel(x, y), [0, 0, 0, 0], "pixel (\(x), \(y)) outside preserved clip must stay clear")
        }

        // True mathematical singularity (det == 0) still installs an empty clip, and save/restore preserves deferred state.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_TRANSLATE(\(id), 1, 1);
        __CK_C_SAVE(\(id));
        __CK_C_TRANSLATE(\(id), 1e8, 0);
        __CK_C_SAVE(\(id));
        __CK_C_SET_TRANSFORM(\(id), 1, 0, 0, 1, 0, 0);
        __CK_C_RESTORE(\(id));
        """)
        XCTAssertTrue(cv.state.cgTransformDeferred, "restore() must preserve cgTransformDeferred")
        js("""
        __CK_C_RESTORE(\(id));
        __CK_C_BEGIN_PATH(\(id));
        __CK_C_RECT(\(id), 0, 0, 8, 8);
        __CK_C_SCALE(\(id), 0, 1);
        """)
        XCTAssertTrue(cv.state.singular, "scale(0, 1) must be marked mathematically singular")
        js("""
        __CK_C_CLIP(\(id), 0);
        __CK_C_SET_TRANSFORM(\(id), 1, 0, 0, 1, 0, 0);
        __CK_C_SET_FILL(\(id), 255, 0, 0, 255);
        __CK_C_FILL_RECT(\(id), 0, 0, 8, 8);
        """)
        XCTAssertEqual(pixel(4, 4), [0, 0, 0, 0], "clip under truly singular CTM must remain empty")
        assertBridgeWorks("(after deferred CTM clip check)")
    }

    func testViewportCrossingLargeGeometryClipsInsteadOfDropping() throws {
        ctx.exceptionHandler = { _, ex in
            XCTFail("Unexpected JS exception: \(String(describing: ex))")
        }

        // 1. lineTo(1e8, 4) from (0, 4) paints visible horizontal pixels across (0..7, 4).
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_STROKE(\(id), 255, 255, 255, 255);
        __CK_C_SET_LW(\(id), 2);
        __CK_C_BEGIN_PATH(\(id));
        __CK_C_MOVE_TO(\(id), 0, 4);
        __CK_C_LINE_TO(\(id), 1e8, 4);
        __CK_C_STROKE(\(id));
        """)
        for x in 0..<8 {
            XCTAssertEqual(pixel(x, 4), [255, 255, 255, 255], "lineTo(1e8, 4) must paint (\(x), 4)")
        }
        XCTAssertEqual(pixel(4, 0), [0, 0, 0, 0], "pixels away from line must stay clear")

        // 2. fillRect(0, 0, 1e8, 8) fills pixels across the 8x8 canvas.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_FILL(\(id), 0, 255, 0, 255);
        __CK_C_FILL_RECT(\(id), 0, 0, 1e8, 8);
        """)
        for (x, y) in [(0, 0), (4, 4), (7, 7)] {
            XCTAssertEqual(pixel(x, y), [0, 255, 0, 255], "fillRect(0, 0, 1e8, 8) must fill (\(x), \(y))")
        }

        // 3. clearRect(0, 0, 1e8, 8) clears existing pixels across the 8x8 canvas.
        js("__CK_C_CLEAR_RECT(\(id), 0, 0, 1e8, 8)")
        for (x, y) in [(0, 0), (4, 4), (7, 7)] {
            XCTAssertEqual(pixel(x, y), [0, 0, 0, 0], "clearRect(0, 0, 1e8, 8) must clear (\(x), \(y))")
        }

        // 4. strokeRect(0, 0, 1e8, 8) strokes visible edges without inventing a false right edge inside the canvas.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_STROKE(\(id), 255, 0, 0, 255);
        __CK_C_SET_LW(\(id), 2);
        __CK_C_STROKE_RECT(\(id), 0, 0, 1e8, 8);
        """)
        XCTAssertEqual(pixel(4, 0), [255, 0, 0, 255], "strokeRect top edge must be visible")
        XCTAssertEqual(pixel(4, 7), [255, 0, 0, 255], "strokeRect bottom edge must be visible")
        XCTAssertEqual(pixel(0, 4), [255, 0, 0, 255], "strokeRect left edge must be visible")
        XCTAssertEqual(pixel(7, 4), [0, 0, 0, 0], "strokeRect right edge at 1e8 must stay offscreen")

        // 5. drawImage with huge pre-clippable destination rect still draws the visible portion.
        let srcId = makeCanvas(4, 4)
        js("""
        __CK_C_RESET(\(srcId));
        __CK_C_SET_FILL(\(srcId), 0, 0, 255, 255);
        __CK_C_FILL_RECT(\(srcId), 0, 0, 4, 4);
        __CK_C_RESET(\(id));
        __CK_C_DRAW_IMG(\(id), \(srcId), 0, 0, 4, 4, 0, 0, 1e8, 8);
        """)
        for (x, y) in [(0, 0), (4, 4), (7, 7)] {
            XCTAssertEqual(pixel(x, y), [0, 0, 255, 255], "pre-clipped drawImage(..., 0, 0, 1e8, 8) must paint (\(x), \(y))")
        }

        assertBridgeWorks("(after viewport-crossing large geometry)")
    }

    func testClippedMoveToAndLineToPreserveLogicalPathPositionAndSlope() throws {
        ctx.exceptionHandler = { _, ex in
            XCTFail("Unexpected JS exception: \(String(describing: ex))")
        }

        // 1. Out-of-range moveTo(-1e8, 4) followed by in-range lineTo(4, 4) must keep the visible segment.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_STROKE(\(id), 255, 255, 255, 255);
        __CK_C_SET_LW(\(id), 2);
        __CK_C_BEGIN_PATH(\(id));
        __CK_C_MOVE_TO(\(id), -1e8, 4);
        __CK_C_LINE_TO(\(id), 4, 4);
        __CK_C_STROKE(\(id));
        """)
        for x in 0..<4 {
            XCTAssertEqual(pixel(x, 4), [255, 255, 255, 255], "moveTo(-1e8, 4); lineTo(4, 4) must paint (\(x), 4)")
        }
        XCTAssertEqual(pixel(7, 4), [0, 0, 0, 0], "pixels past x=4 must stay clear")

        // 2. Return segment from clipped endpoint (1e8, 2) -> (0, 6) must use the true logical point
        // rather than a clipped stub, so pixel (2, 6) stays on row y=6 without bogus steep slope distortion.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_STROKE(\(id), 255, 255, 255, 255);
        __CK_C_SET_LW(\(id), 2);
        __CK_C_BEGIN_PATH(\(id));
        __CK_C_MOVE_TO(\(id), 0, 2);
        __CK_C_LINE_TO(\(id), 1e8, 2);
        __CK_C_LINE_TO(\(id), 0, 6);
        """)
        let cv = try XCTUnwrap(engine.canvas(for: id))
        var movePoints: [CGPoint] = []
        cv.ctx?.path?.applyWithBlock { elem in
            if elem.pointee.type == .moveToPoint {
                movePoints.append(elem.pointee.points[0])
            }
        }
        // The return subpath starts at the right edge of safeUserSpaceBox with y ≈ 6 (true slope from 1e8,2 -> 0,6),
        // not y = 2 from a clipped stub.
        XCTAssertEqual(movePoints.count, 2, "clipped return segment starts at true re-entry point")
        if movePoints.count == 2 {
            XCTAssertGreaterThan(Double(movePoints[1].x), 8.0, "re-entry point is on the right side of the safe box")
            XCTAssertEqual(Double(movePoints[1].y), 6.0, accuracy: 1e-3, "re-entry y must follow true slope from (1e8, 2) to (0, 6)")
        }
        js("__CK_C_STROKE(\(id))")
        XCTAssertEqual(pixel(2, 6), [255, 255, 255, 255], "return segment from (1e8, 2) to (0, 6) must hit (2, 6)")
        XCTAssertEqual(pixel(6, 6), [255, 255, 255, 255], "return segment from (1e8, 2) to (0, 6) must hit (6, 6)")
        XCTAssertEqual(pixel(2, 4), [0, 0, 0, 0], "midpoint row y=4 must stay clear between y=2 and y=6")

        // 3. Near-horizontal line with subnormal dy (0, 0) -> (1e8, 1e-310) must not be dropped by q / p overflow.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_STROKE(\(id), 255, 255, 255, 255);
        __CK_C_SET_LW(\(id), 2);
        __CK_C_BEGIN_PATH(\(id));
        __CK_C_MOVE_TO(\(id), 0, 0);
        __CK_C_LINE_TO(\(id), 1e8, 1e-310);
        __CK_C_STROKE(\(id));
        """)
        for x in 0..<8 {
            XCTAssertEqual(pixel(x, 0), [255, 255, 255, 255], "near-horizontal subnormal line must paint (\(x), 0)")
        }
        XCTAssertEqual(pixel(4, 4), [0, 0, 0, 0], "pixels away from y=0 must stay clear")

        // 4. Clipped subpath closePath() after re-entering the safe box must close to original logicalSubpathStart (0, 2),
        // not the synthetic re-entry move(to:) point.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_STROKE(\(id), 255, 255, 255, 255);
        __CK_C_SET_LW(\(id), 2);
        __CK_C_BEGIN_PATH(\(id));
        __CK_C_MOVE_TO(\(id), 0, 2);
        __CK_C_LINE_TO(\(id), 1e8, 2);
        __CK_C_LINE_TO(\(id), 0, 6);
        __CK_C_CLOSE_PATH(\(id));
        __CK_C_STROKE(\(id));
        """)
        for y in [3, 4, 5] {
            XCTAssertEqual(pixel(0, y), [255, 255, 255, 255], "clipped closePath() must paint vertical closing edge at (0, \(y))")
        }
        XCTAssertEqual(pixel(4, 4), [0, 0, 0, 0], "clipped closePath() must not draw bogus diagonal across interior")

        assertBridgeWorks("(after logical path position and subnormal Liang-Barsky checks)")
    }

    func testDrawImageClipsOversizedDestinationUnderShadowRotationAndMirroring() throws {
        ctx.exceptionHandler = { _, ex in
            XCTFail("Unexpected JS exception: \(String(describing: ex))")
        }

        let srcId = makeCanvas(4, 4)
        js("""
        __CK_C_RESET(\(srcId));
        __CK_C_SET_FILL(\(srcId), 0, 0, 255, 255);
        __CK_C_FILL_RECT(\(srcId), 0, 0, 4, 4);
        """)

        // (a) Active shadow: simple-CTM pre-clip is skipped, general user-space clip must still render.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_SHADOW(\(id), 2, 2, 2, 0, 0, 0, 128);
        __CK_C_DRAW_IMG(\(id), \(srcId), 0, 0, 4, 4, 0, 0, 1e8, 8);
        """)
        for (x, y) in [(0, 0), (4, 4), (7, 7)] {
            XCTAssertEqual(pixel(x, y), [0, 0, 255, 255], "shadowed drawImage(..., 0, 0, 1e8, 8) must paint (\(x), \(y))")
        }

        // (b) Rotation: small angle and 90-degree rotation.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_ROTATE(\(id), 0.05);
        __CK_C_DRAW_IMG(\(id), \(srcId), 0, 0, 4, 4, 0, 0, 1e8, 8);
        """)
        XCTAssertEqual(pixel(4, 4), [0, 0, 255, 255], "rotated (0.05 rad) drawImage(..., 0, 0, 1e8, 8) must paint (4, 4)")

        js("""
        __CK_C_RESET(\(id));
        __CK_C_TRANSLATE(\(id), 8, 0);
        __CK_C_ROTATE(\(id), Math.PI / 2);
        __CK_C_DRAW_IMG(\(id), \(srcId), 0, 0, 4, 4, 0, 0, 1e8, 8);
        """)
        XCTAssertEqual(pixel(4, 4), [0, 0, 255, 255], "rotated (90 deg) drawImage(..., 0, 0, 1e8, 8) must paint (4, 4)")

        // (c) Horizontal mirroring: scale(-1, 1); translate(-8, 0).
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SCALE(\(id), -1, 1);
        __CK_C_TRANSLATE(\(id), -8, 0);
        __CK_C_DRAW_IMG(\(id), \(srcId), 0, 0, 4, 4, 0, 0, 1e8, 8);
        """)
        for (x, y) in [(0, 0), (4, 4), (7, 7)] {
            XCTAssertEqual(pixel(x, y), [0, 0, 255, 255], "mirrored drawImage(..., 0, 0, 1e8, 8) must paint (\(x), \(y))")
        }

        // (d) Negative dw / dh with oversized destination and extreme 1e300 safety.
        js("""
        __CK_C_RESET(\(id));
        __CK_C_DRAW_IMG(\(id), \(srcId), 0, 0, 4, 4, 8, 0, -1e8, 8);
        """)
        for (x, y) in [(0, 0), (4, 4), (7, 7)] {
            XCTAssertEqual(pixel(x, y), [0, 0, 255, 255], "negative-dw drawImage(..., 8, 0, -1e8, 8) must paint (\(x), \(y))")
        }

        js("""
        __CK_C_RESET(\(id));
        __CK_C_DRAW_IMG(\(id), \(srcId), 0, 0, 4, 4, 0, 8, 8, -1e8);
        """)
        for (x, y) in [(0, 0), (4, 4), (7, 7)] {
            XCTAssertEqual(pixel(x, y), [0, 0, 255, 255], "negative-dh drawImage(..., 0, 8, 8, -1e8) must paint (\(x), \(y))")
        }

        let started = Date()
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_SHADOW(\(id), 2, 2, 2, 0, 0, 0, 128);
        __CK_C_ROTATE(\(id), 0.1);
        __CK_C_DRAW_IMG(\(id), \(srcId), 0, 0, 4, 4, 0, 0, 1e300, 8);
        """)
        XCTAssertLessThan(Date().timeIntervalSince(started), 2, "extreme 1e300 drawImage under shadow+rotation must finish promptly")
        XCTAssertEqual(pixel(4, 4), [0, 0, 255, 255], "clipped 1e300 drawImage from origin paints visible blue texel at (4, 4)")

        let startedCollapsed = Date()
        js("""
        __CK_C_RESET(\(id));
        __CK_C_SET_SHADOW(\(id), 2, 2, 2, 0, 0, 0, 128);
        __CK_C_ROTATE(\(id), 0.1);
        __CK_C_DRAW_IMG(\(id), \(srcId), 0, 0, 4, 4, -1e300, 0, 2e300, 8);
        """)
        XCTAssertLessThan(Date().timeIntervalSince(startedCollapsed), 2, "extreme -1e300..1e300 drawImage under shadow+rotation must finish promptly")
        for (x, y) in [(0, 0), (4, 4), (7, 7)] {
            XCTAssertEqual(pixel(x, y), [0, 0, 0, 0], "collapsed -1e300..1e300 drawImage must leave (\(x), \(y)) unchanged")
        }

        assertBridgeWorks("(after drawImage shadow/rotation/mirroring clipping checks)")
    }

    // MARK: Offscreen canvas and pattern caps

    func testOffscreenCanvasCapDirectBridgeReleaseResurrectionAndReset() throws {
        XCTAssertEqual(CouchCanvasEngine.defaultMaxOffscreenCanvases, 256)

        let capEngine = CouchCanvasEngine(prefersIOSurface: false)
        capEngine.maxOffscreenCanvases = 4
        let capCtx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        capCtx.exceptionHandler = { _, ex in exceptions.append(ex?.toString() ?? "?") }
        capEngine.install(into: capCtx)

        func eval(_ script: String) -> JSValue {
            capCtx.evaluateScript(script)!
        }

        // Main canvas creation does not consume an offscreen slot.
        let mainId = Int(eval("__CK_C_CREATE(1)").toInt32())
        XCTAssertEqual(mainId, capEngine.mainCanvasId)
        XCTAssertEqual(capEngine.activeOffscreenCanvasCount, 0)
        eval("__CK_C_RESIZE(\(mainId), 8, 8)")

        // Allocate up to cap.
        var created: [Int] = []
        for _ in 0..<4 {
            let cid = Int(eval("__CK_C_CREATE(0)").toInt32())
            XCTAssertGreaterThan(cid, capEngine.mainCanvasId)
            eval("__CK_C_RESIZE(\(cid), 4, 4)")
            created.append(cid)
        }
        XCTAssertEqual(capEngine.activeOffscreenCanvasCount, 4)
        XCTAssertEqual(capEngine.metrics().offscreenCount, 4)

        // Past cap fails cleanly without growing storage, while main canvas creation still succeeds.
        XCTAssertEqual(Int(eval("__CK_C_CREATE(0)").toInt32()), 0)
        XCTAssertEqual(capEngine.activeOffscreenCanvasCount, 4)
        XCTAssertEqual(Int(eval("__CK_C_CREATE(1)").toInt32()), capEngine.mainCanvasId)

        // Data-URL image loading shares the same offscreen canvas cap.
        let oneByOnePNG = eval("""
        (function () {
          __CK_C_SET_FILL(\(created[0]), 255, 0, 0, 255);
          __CK_C_FILL_RECT(\(created[0]), 0, 0, 4, 4);
          return __CK_C_TO_DATA_URL(\(created[0]), 'image/png', -1);
        })()
        """).toString()!
        XCTAssertTrue(oneByOnePNG.hasPrefix("data:image/png;base64,"))
        XCTAssertEqual(capEngine.loadImageFromDataURL(oneByOnePNG), [], "image load must fail cleanly at offscreen cap")

        // Release one canvas; verify slot is freed and subsequent creation reuses capacity.
        let releasedId = created.removeLast()
        eval("__CK_C_RESIZE(\(releasedId), 0, 0)")
        XCTAssertEqual(capEngine.activeOffscreenCanvasCount, 3)
        XCTAssertNil(capEngine.stateCanvas(for: releasedId))

        // Loading an image now succeeds into the freed slot.
        let loaded = capEngine.loadImageFromDataURL(oneByOnePNG)
        XCTAssertEqual(loaded.count, 4)
        let loadedId = loaded[0]
        XCTAssertGreaterThan(loadedId, capEngine.mainCanvasId)
        XCTAssertEqual(capEngine.activeOffscreenCanvasCount, 4)

        // Attempting to resurrect another freed id while at cap must be refused.
        let tempReleased = created.removeLast()
        eval("__CK_C_RESIZE(\(tempReleased), 0, 0)")
        XCTAssertEqual(capEngine.activeOffscreenCanvasCount, 3)
        let refill = Int(eval("__CK_C_CREATE(0)").toInt32())
        XCTAssertGreaterThan(refill, capEngine.mainCanvasId)
        XCTAssertEqual(capEngine.activeOffscreenCanvasCount, 4)
        // Even if we free one and create another with a distinct id, resurrecting a nil slot at cap fails.
        let otherFreed = created[0]
        eval("__CK_C_RESIZE(\(otherFreed), 0, 0)")
        capEngine.maxOffscreenCanvases = 3
        eval("__CK_C_RESIZE(\(otherFreed), 4, 4)")
        XCTAssertNil(capEngine.stateCanvas(for: otherFreed), "resurrecting a released id must respect the offscreen cap")
        XCTAssertEqual(capEngine.activeOffscreenCanvasCount, 3)

        // Reset restores full capacity.
        capEngine.maxOffscreenCanvases = 4
        capEngine.reset()
        XCTAssertEqual(capEngine.activeOffscreenCanvasCount, 0)
        XCTAssertEqual(capEngine.metrics().offscreenCount, 0)
        for _ in 0..<4 {
            XCTAssertGreaterThan(Int(eval("__CK_C_CREATE(0)").toInt32()), capEngine.mainCanvasId)
        }
        XCTAssertEqual(Int(eval("__CK_C_CREATE(0)").toInt32()), 0)
        XCTAssertEqual(exceptions, [])
    }

    func testOffscreenCanvasCapDefaultAndShimBehavior() throws {
        // Verify default cap (256) on a fresh engine without allocating large buffers.
        let defaultEngine = CouchCanvasEngine(prefersIOSurface: false)
        let defaultCtx = try XCTUnwrap(JSContext())
        defaultEngine.install(into: defaultCtx)
        let createdCount = Int(defaultCtx.evaluateScript("""
        (function () {
          var n = 0;
          for (var i = 0; i < 300; i++) {
            if (__CK_C_CREATE(0) > 0) n++;
          }
          return n;
        })()
        """)!.toInt32())
        XCTAssertEqual(createdCount, CouchCanvasEngine.defaultMaxOffscreenCanvases)
        XCTAssertEqual(defaultEngine.activeOffscreenCanvasCount, CouchCanvasEngine.defaultMaxOffscreenCanvases)

        // Verify JS shim behavior at cap: no crash, no dangling source handle, clean recovery on release.
        let shimEngine = CouchCanvasEngine(prefersIOSurface: false)
        shimEngine.maxOffscreenCanvases = 2
        let shimCtx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        shimCtx.exceptionHandler = { _, ex in exceptions.append(ex?.toString() ?? "?") }
        shimEngine.install(into: shimCtx)
        shimCtx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))

        let result = shimCtx.evaluateScript("""
        (function () {
          var c1 = document.createElement('canvas'); c1.width = 4; c1.height = 4;
          var g1 = c1.getContext('2d'); g1.fillStyle = '#00ff00'; g1.fillRect(0, 0, 4, 4);
          var c2 = document.createElement('canvas'); c2.width = 4; c2.height = 4;
          var g2 = c2.getContext('2d'); g2.fillStyle = '#0000ff'; g2.fillRect(0, 0, 4, 4);

          // Third offscreen canvas exceeds cap.
          var c3 = document.createElement('canvas');
          var idAtCap = c3._id;
          c3.width = 4; c3.height = 4;
          var g3 = c3.getContext('2d');
          g3.fillStyle = '#ff0000';
          g3.fillRect(0, 0, 4, 4);
          g3.resetTransform();
          var patAtCap = g1.createPattern(c3, 'repeat');
          var urlAtCap = c3.toDataURL();
          // Drawing the capped canvas into a live canvas must be a safe no-op.
          g1.drawImage(c3, 0, 0);
          var g1PixelUnchanged = Array.from(g1.getImageData(1, 1, 1, 1).data).join(',');

          // createImageBitmap at cap rejects cleanly with InvalidStateError.
          var bitmapErr = '';
          createImageBitmap(c1).catch(function (e) { bitmapErr = e.name; });
          var cappedSrcErr = '';
          createImageBitmap(c3).catch(function (e) { cappedSrcErr = e.name; });

          // Releasing c2 frees capacity; resizing c3 allocates a live backing store.
          c2.width = 0; c2.height = 0;
          c3.width = 4; c3.height = 4;
          var idAfterRelease = c3._id;
          g3.fillStyle = '#ff0000';
          g3.fillRect(0, 0, 4, 4);
          g1.drawImage(c3, 0, 0);
          var g1PixelAfter = Array.from(g1.getImageData(1, 1, 1, 1).data).join(',');

          return {
            idAtCap: idAtCap,
            patNull: patAtCap === null,
            urlAtCap: urlAtCap,
            g1PixelUnchanged: g1PixelUnchanged,
            idAfterRelease: idAfterRelease,
            g1PixelAfter: g1PixelAfter,
            getBitmapErr: function () { return bitmapErr + '|' + cappedSrcErr; }
          };
        })()
        """)!
        XCTAssertEqual(exceptions, [])
        XCTAssertEqual(result.objectForKeyedSubscript("idAtCap").toInt32(), 0)
        XCTAssertTrue(result.objectForKeyedSubscript("patNull").toBool())
        XCTAssertEqual(result.objectForKeyedSubscript("urlAtCap").toString(), "data:,")
        XCTAssertEqual(result.objectForKeyedSubscript("g1PixelUnchanged").toString(), "0,255,0,255")
        XCTAssertGreaterThan(result.objectForKeyedSubscript("idAfterRelease").toInt32(), 1)
        XCTAssertEqual(result.objectForKeyedSubscript("g1PixelAfter").toString(), "255,0,0,255")
        let errs = result.objectForKeyedSubscript("getBitmapErr").call(withArguments: [])!.toString()!
        XCTAssertEqual(errs, "InvalidStateError|InvalidStateError")
    }

    func testPatternCapReleaseResetAndShimBehavior() throws {
        XCTAssertEqual(CouchCanvasEngine.defaultMaxPatterns, 256)

        // Default cap check on fresh engine.
        let defaultEngine = CouchCanvasEngine(prefersIOSurface: false)
        let defaultCtx = try XCTUnwrap(JSContext())
        defaultEngine.install(into: defaultCtx)
        let defaultCreated = Int(defaultCtx.evaluateScript("""
        (function () {
          var src = __CK_C_CREATE(0);
          __CK_C_RESIZE(src, 2, 2);
          var n = 0;
          for (var i = 0; i < 300; i++) {
            if (__CK_C_CREATE_PATTERN(src, 0) > 0) n++;
          }
          return n;
        })()
        """)!.toInt32())
        XCTAssertEqual(defaultCreated, CouchCanvasEngine.defaultMaxPatterns)
        XCTAssertEqual(defaultEngine.patterns.count, CouchCanvasEngine.defaultMaxPatterns)
        defaultEngine.reset()
        XCTAssertEqual(defaultEngine.patterns.count, 0)
        let recreatedAfterReset = Int(defaultCtx.evaluateScript("""
        (function () {
          var src = __CK_C_CREATE(0);
          __CK_C_RESIZE(src, 2, 2);
          return __CK_C_CREATE_PATTERN(src, 0);
        })()
        """)!.toInt32())
        XCTAssertGreaterThan(recreatedAfterReset, 0, "reset() must restore pattern capacity")

        // Shim behavior at pattern cap + release restoring capacity.
        let shimEngine = CouchCanvasEngine(prefersIOSurface: false)
        shimEngine.maxPatterns = 3
        let shimCtx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        shimCtx.exceptionHandler = { _, ex in exceptions.append(ex?.toString() ?? "?") }
        shimEngine.install(into: shimCtx)
        shimCtx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))

        let report = shimCtx.evaluateScript("""
        (function () {
          var src = document.createElement('canvas'); src.width = 2; src.height = 2;
          var sg = src.getContext('2d'); sg.fillStyle = '#00ff00'; sg.fillRect(0, 0, 2, 2);
          var dst = document.createElement('canvas'); dst.width = 4; dst.height = 4;
          var dg = dst.getContext('2d');

          var p1 = dg.createPattern(src, 'repeat');
          var p2 = dg.createPattern(src, 'repeat');
          var p3 = dg.createPattern(src, 'repeat');
          var p4 = dg.createPattern(src, 'repeat');

          dg.fillStyle = '#ff0000';
          dg.fillStyle = p4; // null must be ignored
          dg.fillRect(0, 0, 4, 4);
          var pxWithNull = Array.from(dg.getImageData(1, 1, 1, 1).data).join(',');

          // Release one pattern and create again.
          __CK_C_RELEASE_PATTERN(p1._pid);
          var p5 = dg.createPattern(src, 'repeat');
          dg.fillStyle = p5;
          dg.fillRect(0, 0, 4, 4);
          var pxWithPat = Array.from(dg.getImageData(1, 1, 1, 1).data).join(',');

          return [!!p1, !!p2, !!p3, p4 === null, !!p5, pxWithNull, pxWithPat].join('|');
        })()
        """)!.toString()
        XCTAssertEqual(exceptions, [])
        XCTAssertEqual(report, "true|true|true|true|true|255,0,0,255|0,255,0,255")
        XCTAssertEqual(shimEngine.patterns.count, 3)
    }

    // MARK: Extreme finite font, lineWidth, miterLimit, blur, and shadow clamps

    func testExtremeFiniteFontAndLineWidthClampsOnCPU() throws {
        let shimCtx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        shimCtx.exceptionHandler = { _, ex in exceptions.append(ex?.toString() ?? "?") }
        let shimEngine = CouchCanvasEngine(prefersIOSurface: false)
        shimEngine.install(into: shimCtx)
        shimCtx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))

        let started = Date()
        let out = shimCtx.evaluateScript("""
        (function () {
          var c = document.createElement('canvas'); c.width = 32; c.height = 32;
          var g = c.getContext('2d');

          // Spec compliance for invalid / non-finite / <= 0 font strings: assignment is ignored.
          g.font = '20px sans-serif';
          var invalidFonts = ['NaNpx sans-serif', 'Infinitypx sans-serif', '-Infinitypx sans-serif',
                              '1e400px sans-serif', '-10px sans-serif', '0px sans-serif', '', 'not-a-font'];
          for (var i = 0; i < invalidFonts.length; i++) g.font = invalidFonts[i];
          var preservedFont = g.font;

          // System keyword font still accepted.
          g.font = 'caption';
          var captionFont = g.font;

          // Extreme finite font sizes clamp to maxFontSize (1024px) while preserving JS getter.
          g.font = '1024px sans-serif';
          var wMax = g.measureText('A').width;

          g.font = '1e9px sans-serif';
          var font1e9 = g.font;
          var tm1e9 = g.measureText('A');
          var w1e9 = tm1e9.width;
          var metrics1e9Finite = Number.isFinite(tm1e9.actualBoundingBoxAscent) && Number.isFinite(tm1e9.fontBoundingBoxAscent);
          g.fillStyle = '#ffffff';
          g.fillText('A', 0, 28);
          g.strokeStyle = '#ff0000';
          g.strokeText('A', 0, 28);

          g.font = '1e300px monospace';
          var w1e300 = g.measureText('M').width;
          g.font = '1024px monospace';
          var wMaxMono = g.measureText('M').width;
          g.font = '999999px monospace';
          var w999k = g.measureText('M').width;
          g.fillText('M', 0, 28);

          // Extreme letterSpacing stays finite and bounded.
          g.font = '16px sans-serif';
          g.letterSpacing = '1e300px';
          var wKern = g.measureText('AB').width;
          g.letterSpacing = '0px';

          // Spec compliance for lineWidth and miterLimit: <= 0, NaN, Infinity ignored; extreme finite preserved on getter & clamped on draw.
          g.lineWidth = 3;
          g.lineWidth = 0; g.lineWidth = -5; g.lineWidth = NaN; g.lineWidth = Infinity; g.lineWidth = -Infinity;
          var lwAfterInvalid = g.lineWidth;

          g.miterLimit = 12;
          g.miterLimit = 0; g.miterLimit = -2; g.miterLimit = NaN; g.miterLimit = Infinity; g.miterLimit = -Infinity;
          var mlAfterInvalid = g.miterLimit;

          g.clearRect(0, 0, 32, 32);
          g.strokeStyle = '#00ff00';
          g.lineWidth = 1e9;
          var lw1e9 = g.lineWidth;
          g.miterLimit = 1e9;
          var ml1e9 = g.miterLimit;
          g.beginPath(); g.moveTo(4, 16); g.lineTo(16, 4); g.lineTo(28, 16); g.stroke();
          var strokedPx = Array.from(g.getImageData(16, 16, 1, 1).data).join(',');

          g.clearRect(0, 0, 32, 32);
          g.lineWidth = 1e300;
          g.miterLimit = 1e300;
          g.strokeRect(8, 8, 16, 16);
          var strokeRectPx = Array.from(g.getImageData(16, 16, 1, 1).data).join(',');

          // Filtered extreme stroke must keep strokeOutset finite and fast.
          g.filter = 'blur(1e9px)';
          g.shadowBlur = 1e9;
          g.shadowColor = '#0000ff';
          g.shadowOffsetX = 2;
          g.strokeRect(8, 8, 16, 16);
          var filterGetter = g.filter;
          var shadowGetter = g.shadowBlur;

          return {
            preservedFont: preservedFont,
            captionFont: captionFont,
            font1e9: font1e9,
            wMatches1e9: Math.abs(w1e9 - wMax) < 1e-6,
            wMatches1e300: Math.abs(w1e300 - wMaxMono) < 1e-6,
            wMatches999k: Math.abs(w999k - wMaxMono) < 1e-6,
            metrics1e9Finite: metrics1e9Finite,
            wKernFinite: Number.isFinite(wKern) && wKern > 0,
            lwAfterInvalid: lwAfterInvalid,
            mlAfterInvalid: mlAfterInvalid,
            lw1e9: lw1e9,
            ml1e9: ml1e9,
            strokedPx: strokedPx,
            strokeRectPx: strokeRectPx,
            filterGetter: filterGetter,
            shadowGetter: shadowGetter
          };
        })()
        """)!
        XCTAssertLessThan(Date().timeIntervalSince(started), 3, "extreme font/lineWidth/blur/shadow draws must finish promptly")
        XCTAssertEqual(exceptions, [])
        XCTAssertEqual(out.objectForKeyedSubscript("preservedFont").toString(), "20px sans-serif")
        XCTAssertEqual(out.objectForKeyedSubscript("captionFont").toString(), "caption")
        XCTAssertEqual(out.objectForKeyedSubscript("font1e9").toString(), "1e9px sans-serif")
        XCTAssertTrue(out.objectForKeyedSubscript("wMatches1e9").toBool())
        XCTAssertTrue(out.objectForKeyedSubscript("wMatches1e300").toBool())
        XCTAssertTrue(out.objectForKeyedSubscript("wMatches999k").toBool())
        XCTAssertTrue(out.objectForKeyedSubscript("metrics1e9Finite").toBool())
        XCTAssertTrue(out.objectForKeyedSubscript("wKernFinite").toBool())
        XCTAssertEqual(out.objectForKeyedSubscript("lwAfterInvalid").toDouble(), 3)
        XCTAssertEqual(out.objectForKeyedSubscript("mlAfterInvalid").toDouble(), 12)
        XCTAssertEqual(out.objectForKeyedSubscript("lw1e9").toDouble(), 1e9)
        XCTAssertEqual(out.objectForKeyedSubscript("ml1e9").toDouble(), 1e9)
        XCTAssertEqual(out.objectForKeyedSubscript("strokedPx").toString(), "0,255,0,255")
        XCTAssertEqual(out.objectForKeyedSubscript("strokeRectPx").toString(), "0,255,0,255")
        XCTAssertEqual(out.objectForKeyedSubscript("filterGetter").toString(), "blur(1e9px)")
        XCTAssertEqual(out.objectForKeyedSubscript("shadowGetter").toDouble(), 1e9)

        // Direct CouchBitmapCanvas strokeOutset and shadow offset clamping stay finite under extreme state values.
        let cv = CouchBitmapCanvas(id: 99)
        cv.resize(w: 16, h: 16)
        cv.setLineWidth(1e300)
        cv.setMiterLimit(1e300)
        XCTAssertTrue(cv.strokeOutset.isFinite)
        XCTAssertEqual(cv.strokeOutset, CGFloat(CouchBitmapCanvas.maxLineWidth * 0.5 * CouchBitmapCanvas.maxMiterLimit) + 1)
        XCTAssertEqual(CouchBitmapCanvas.clampedShadowOffset(1e300), CouchBitmapCanvas.maxShadowOffset)
        XCTAssertEqual(CouchBitmapCanvas.clampedShadowOffset(-1e300), -CouchBitmapCanvas.maxShadowOffset)
        XCTAssertEqual(CouchBitmapCanvas.clampedShadowOffset(.nan), 0)
        XCTAssertEqual(CouchBitmapCanvas.clampedShadowOffset(.infinity), 0)

        // Extreme finite shadowOffsetX/Y keep JS getters intact while clamping before Quartz setShadow.
        let shadowOut = shimCtx.evaluateScript("""
        (function () {
          var c = document.createElement('canvas'); c.width = 16; c.height = 16;
          var g = c.getContext('2d');
          g.shadowColor = '#000000';
          g.shadowBlur = 4;
          g.shadowOffsetX = 1e300;
          g.shadowOffsetY = -1e300;
          g.fillStyle = '#00ff00';
          g.fillRect(2, 2, 8, 8);
          return {
            ox: g.shadowOffsetX,
            oy: g.shadowOffsetY,
            px: Array.from(g.getImageData(4, 4, 1, 1).data).join(',')
          };
        })()
        """)!
        XCTAssertEqual(exceptions, [])
        XCTAssertEqual(shadowOut.objectForKeyedSubscript("ox").toDouble(), 1e300)
        XCTAssertEqual(shadowOut.objectForKeyedSubscript("oy").toDouble(), -1e300)
        XCTAssertEqual(shadowOut.objectForKeyedSubscript("px").toString(), "0,255,0,255")
    }

    func testResetKeepsCanvasAndPatternIdsMonotonicPreventingStaleHandleAliasing() throws {
        let eng = CouchCanvasEngine(prefersIOSurface: false)
        // Negative public cap assignments clamp safely to 0.
        eng.maxOffscreenCanvases = -5
        eng.maxPatterns = -3
        XCTAssertEqual(eng.maxOffscreenCanvases, 0)
        XCTAssertEqual(eng.maxPatterns, 0)
        eng.maxOffscreenCanvases = 4
        eng.maxPatterns = 4

        let jsCtx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        jsCtx.exceptionHandler = { _, ex in exceptions.append(ex?.toString() ?? "?") }
        eng.install(into: jsCtx)

        func eval(_ script: String) -> JSValue {
            jsCtx.evaluateScript(script)!
        }

        // Pre-reset offscreen canvas and pattern.
        let oldCanvasId = Int(eval("""
        (function () {
          var c = __CK_C_CREATE(0);
          __CK_C_RESIZE(c, 4, 4);
          __CK_C_SET_FILL(c, 255, 0, 0, 255);
          __CK_C_FILL_RECT(c, 0, 0, 4, 4);
          return c;
        })()
        """).toInt32())
        let oldPatternId = Int(eval("__CK_C_CREATE_PATTERN(\(oldCanvasId), 0)").toInt32())
        XCTAssertGreaterThan(oldCanvasId, eng.mainCanvasId)
        XCTAssertGreaterThan(oldPatternId, 0)

        eng.reset()
        XCTAssertEqual(eng.activeOffscreenCanvasCount, 0)
        XCTAssertEqual(eng.livePatternCount, 0)

        // Post-reset handles must be strictly greater than pre-reset handles.
        let newCanvasId = Int(eval("""
        (function () {
          var c = __CK_C_CREATE(0);
          __CK_C_RESIZE(c, 4, 4);
          __CK_C_SET_FILL(c, 0, 255, 0, 255);
          __CK_C_FILL_RECT(c, 0, 0, 4, 4);
          return c;
        })()
        """).toInt32())
        let dstId = Int(eval("""
        (function () {
          var c = __CK_C_CREATE(0);
          __CK_C_RESIZE(c, 4, 4);
          return c;
        })()
        """).toInt32())
        let newPatternId = Int(eval("__CK_C_CREATE_PATTERN(\(newCanvasId), 0)").toInt32())
        XCTAssertGreaterThan(newCanvasId, oldCanvasId, "offscreen canvas IDs must stay monotonic across reset()")
        XCTAssertGreaterThan(newPatternId, oldPatternId, "pattern IDs must stay monotonic across reset()")

        // Stale pre-reset canvas/pattern operations must all be safe no-ops and must not alias or resurrect.
        eval("""
        __CK_C_RESIZE(\(oldCanvasId), 4, 4);
        __CK_C_SET_FILL(\(oldCanvasId), 255, 0, 0, 255);
        __CK_C_FILL_RECT(\(oldCanvasId), 0, 0, 4, 4);
        __CK_C_DRAW_IMG(\(newCanvasId), \(oldCanvasId), 0, 0, 4, 4, 0, 0, 4, 4);
        __CK_C_RESIZE(\(oldCanvasId), 0, 0);
        __CK_C_SET_PAINT_PATTERN(\(dstId), false, \(oldPatternId), [1, 0, 0, 1, 0, 0]);
        __CK_C_FILL_RECT(\(dstId), 0, 0, 4, 4);
        __CK_C_RELEASE_PATTERN(\(oldPatternId));
        """)

        XCTAssertNil(eng.stateCanvas(for: oldCanvasId), "pre-reset canvas handle must not resurrect on resize")
        XCTAssertEqual(eng.activeOffscreenCanvasCount, 2)
        XCTAssertNotNil(eng.patterns[newPatternId], "releasing pre-reset pattern handle must not release new pattern")

        // Verify newCanvasId is untouched green and newPatternId renders green onto dstId.
        let pxNew = eval("""
        (function () {
          var a = new Uint8ClampedArray(4);
          __CK_C_GET_IMG(\(newCanvasId), a, 1, 1, 1, 1, false);
          return Array.from(a).join(',');
        })()
        """).toString()
        XCTAssertEqual(pxNew, "0,255,0,255")

        let pxPat = eval("""
        (function () {
          __CK_C_SET_PAINT_PATTERN(\(dstId), false, \(newPatternId), [1, 0, 0, 1, 0, 0]);
          __CK_C_FILL_RECT(\(dstId), 0, 0, 4, 4);
          var a = new Uint8ClampedArray(4);
          __CK_C_GET_IMG(\(dstId), a, 1, 1, 1, 1, false);
          return Array.from(a).join(',');
        })()
        """).toString()
        XCTAssertEqual(pxPat, "0,255,0,255")
        XCTAssertEqual(exceptions, [])
    }

    func testPatternCapCountsRetainedSavedStackSnapshotsAndRecoversOnRestoreAndReset() throws {
        let eng = CouchCanvasEngine(prefersIOSurface: false)
        eng.maxPatterns = 3
        let jsCtx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        jsCtx.exceptionHandler = { _, ex in exceptions.append(ex?.toString() ?? "?") }
        eng.install(into: jsCtx)

        func eval(_ script: String) -> JSValue {
            jsCtx.evaluateScript(script)!
        }

        let srcId = Int(eval("""
        (function () {
          var c = __CK_C_CREATE(0);
          __CK_C_RESIZE(c, 2, 2);
          __CK_C_SET_FILL(c, 0, 200, 100, 255);
          __CK_C_FILL_RECT(c, 0, 0, 2, 2);
          return c;
        })()
        """).toInt32())
        let dstId = Int(eval("""
        (function () {
          var c = __CK_C_CREATE(0);
          __CK_C_RESIZE(c, 4, 4);
          return c;
        })()
        """).toInt32())

        // Retain 3 distinct CanvasPattern snapshots exclusively on dst's save stack by releasing dict handles.
        for _ in 0..<3 {
            let pid = Int(eval("""
            (function () {
              var pid = __CK_C_CREATE_PATTERN(\(srcId), 0);
              if (pid > 0) {
                __CK_C_SET_PAINT_PATTERN(\(dstId), false, pid, [1, 0, 0, 1, 0, 0]);
                __CK_C_SAVE(\(dstId));
                __CK_C_RELEASE_PATTERN(pid);
              }
              return pid;
            })()
            """).toInt32())
            XCTAssertGreaterThan(pid, 0)
        }
        // Overwrite top fillStyle so patterns live strictly on the save stack.
        eval("__CK_C_SET_FILL(\(dstId), 255, 0, 0, 255)")

        XCTAssertEqual(eng.patterns.count, 0, "all dict entries were released")
        XCTAssertEqual(eng.livePatternCount, 3, "saved stack states still retain all 3 CanvasPattern snapshots")
        XCTAssertEqual(Int(eval("__CK_C_CREATE_PATTERN(\(srcId), 0)").toInt32()), 0,
                       "pattern cap must hold while saved graphics states retain snapshots")

        // Pop saved states one by one and verify capacity recovers as references drop.
        eval("__CK_C_RESTORE(\(dstId)); __CK_C_SET_FILL(\(dstId), 255, 0, 0, 255)")
        XCTAssertEqual(eng.livePatternCount, 2)
        let recoveredPid = Int(eval("__CK_C_CREATE_PATTERN(\(srcId), 0)").toInt32())
        XCTAssertGreaterThan(recoveredPid, 0, "dropping a saved pattern snapshot restores capacity")
        XCTAssertEqual(eng.livePatternCount, 3)
        eval("__CK_C_RELEASE_PATTERN(\(recoveredPid))")
        eval("""
        __CK_C_RESTORE(\(dstId)); __CK_C_SET_FILL(\(dstId), 255, 0, 0, 255);
        __CK_C_RESTORE(\(dstId)); __CK_C_SET_FILL(\(dstId), 255, 0, 0, 255);
        """)
        XCTAssertEqual(eng.livePatternCount, 0)

        // Fill save stack to cap again and verify reset() drops all retained snapshots cleanly.
        for _ in 0..<3 {
            let pid = Int(eval("""
            (function () {
              var pid = __CK_C_CREATE_PATTERN(\(srcId), 0);
              __CK_C_SET_PAINT_PATTERN(\(dstId), false, pid, [1, 0, 0, 1, 0, 0]);
              __CK_C_SAVE(\(dstId));
              __CK_C_RELEASE_PATTERN(pid);
              return pid;
            })()
            """).toInt32())
            XCTAssertGreaterThan(pid, 0)
        }
        XCTAssertEqual(eng.livePatternCount, 3)
        XCTAssertEqual(Int(eval("__CK_C_CREATE_PATTERN(\(srcId), 0)").toInt32()), 0)

        eng.reset()
        XCTAssertEqual(eng.livePatternCount, 0)
        let afterResetPid = Int(eval("""
        (function () {
          var s = __CK_C_CREATE(0);
          __CK_C_RESIZE(s, 2, 2);
          return __CK_C_CREATE_PATTERN(s, 0);
        })()
        """).toInt32())
        XCTAssertGreaterThan(afterResetPid, 0)
        XCTAssertEqual(exceptions, [])
    }

    func testShimParseFontValidationAndFamilyIsolation() throws {
        let shimCtx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        shimCtx.exceptionHandler = { _, ex in exceptions.append(ex?.toString() ?? "?") }
        let shimEngine = CouchCanvasEngine(prefersIOSurface: false)
        shimEngine.install(into: shimCtx)
        shimCtx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))

        let cid = Int(shimCtx.evaluateScript("""
        (function () {
          globalThis._fontCanvas = document.createElement('canvas');
          _fontCanvas.width = 16; _fontCanvas.height = 16;
          globalThis._fontCtx = _fontCanvas.getContext('2d');
          _fontCtx.font = '20px Arial';
          return _fontCanvas._id;
        })()
        """)!.toInt32())
        let state = { try XCTUnwrap(shimEngine.stateCanvas(for: cid)?.state) }

        // Invalid shorthands must all be rejected, leaving ctx.font and native state unchanged.
        let invalidFonts = [
            "garbage 20px Arial",
            "20 px Arial",
            "bold 20 px Arial",
            "20px",
            "bold 20px",
            "20px/1.5",
            "20px/bad Arial",
            "20px/-1 Arial",
            "20px / Arial",
            "20px/",
            "bold bold 20px Arial",
            "italic oblique 20px Arial",
            "normal normal normal normal normal 20px Arial",
            "0 20px Arial",
            "1001 20px Arial",
            "NaNpx Arial",
            "Infinitypx Arial",
            "-Infinitypx Arial",
            "1e400px Arial",
            "1e308em Arial",
            "0px Arial",
            "-10px Arial",
            "0em Arial",
            "0% Arial",
            "20px \"\"",
            "20px ''",
            "20px \"unclosed",
            "20px , Arial",
            "20px Arial,",
            "20px Arial, , serif",
            "20px 30px Arial",
            "20px Arial /",
            "20px Arial/1.2",
            "20.px Arial",
            "20.e2px Arial",
            "20e+px Arial",
            "20e2.5px Arial",
            "700. 20px Arial",
            "oblique 14.deg 20px Arial",
            "20px/1. Arial",
            "20px \"Arial\" \"Helvetica\"",
            "20px \"Arial\" sans-serif",
            "20px sans-serif \"Arial\"",
            "20px initial",
            "20px inherit",
            "20px unset",
            "20px revert",
            "20px default",
            "20px Arial, inherit",
            "20px \\69nherit",
            "20px \\69 nherit",
            "20px in\\68 erit",
            "20px in\\herit",
            "20px \\000069nherit",
            "20px \\49NHERIT",
            "20px revert-\\6c ayer",
            "20px Arial, \\69 nherit",
            "20px -2px Arial",
            "20px - Arial",
            "",
            "   ",
            "not-a-font",
        ]
        for bad in invalidFonts {
            let encoded = try String(data: JSONEncoder().encode(bad), encoding: .utf8)!
            shimCtx.evaluateScript("_fontCtx.font = \(encoded);")
            XCTAssertEqual(shimCtx.evaluateScript("_fontCtx.font")!.toString(), "20px Arial",
                           "invalid font \(bad) must leave previous ctx.font unchanged")
            let s = try state()
            XCTAssertEqual(s.fontFamily, "Arial", "invalid font \(bad) must not mutate native family")
            XCTAssertEqual(s.fontSize, 20.0, accuracy: 1e-9, "invalid font \(bad) must not mutate native size")
        }

        // Long malformed numeric strings must be rejected in O(n) time without quadratic backtracking.
        let longMalformedStarted = Date()
        let longDigits = String(repeating: "1", count: 5000)
        let longMalformedFonts = [
            longDigits + "x Arial",
            longDigits + ".x Arial",
            "oblique " + longDigits + "x 20px Arial",
            "20px/" + longDigits + "x Arial",
        ]
        for bad in longMalformedFonts {
            let encoded = try String(data: JSONEncoder().encode(bad), encoding: .utf8)!
            shimCtx.evaluateScript("_fontCtx.font = \(encoded);")
            XCTAssertEqual(shimCtx.evaluateScript("_fontCtx.font")!.toString(), "20px Arial")
        }
        XCTAssertLessThan(Date().timeIntervalSince(longMalformedStarted), 1.0,
                          "long malformed numeric font strings must be rejected swiftly without backtracking")

        // Never match bold/italic/tabular-nums inside the family name.
        shimCtx.evaluateScript("_fontCtx.font = '20px \"Bold Italic\"';")
        let familyIso = try state()
        XCTAssertEqual(familyIso.fontFamily, "\"Bold Italic\"")
        XCTAssertEqual(familyIso.fontSize, 20.0, accuracy: 1e-9)
        XCTAssertEqual(familyIso.fontWeight, 400, "bold inside family name must not set bold weight")
        XCTAssertFalse(familyIso.fontItalic, "italic inside family name must not set italic style")
        XCTAssertFalse(familyIso.tabularNums)

        // CSS units, scientific notation, optional line-height, and valid prefix tokens.
        let validCases: [(font: String, family: String, size: Double, weight: Int, italic: Bool, tabular: Bool)] = [
            ("12pt Georgia", "Georgia", 16.0, 400, false, false),
            ("2em monospace", "monospace", 32.0, 400, false, false),
            ("1.5rem sans-serif", "sans-serif", 24.0, 400, false, false),
            ("150% sans-serif", "sans-serif", 24.0, 400, false, false),
            ("1e9px sans-serif", "sans-serif", 1e9, 400, false, false),
            ("1e-2px sans-serif", "sans-serif", 0.01, 400, false, false),
            ("20px \"Helvetica Neue\", Times New Roman, sans-serif",
             "\"Helvetica Neue\", Times New Roman, sans-serif", 20.0, 400, false, false),
            ("bold 16px/1.5 -apple-system, BlinkMacSystemFont, sans-serif",
             "-apple-system, BlinkMacSystemFont, sans-serif", 16.0, 700, false, false),
            ("20px 'Courier New', monospace", "'Courier New', monospace", 20.0, 400, false, false),
            ("20px \"inherit\"", "\"inherit\"", 20.0, 400, false, false),
            ("20px \\31 23Font", "\\31 23Font", 20.0, 400, false, false),
            ("italic small-caps 700 condensed 14px/1.4 \"Helvetica Neue\", Arial, sans-serif",
             "\"Helvetica Neue\", Arial, sans-serif", 14.0, 700, true, false),
            ("oblique 14deg 20px / 1.5 Arial", "Arial", 20.0, 400, true, false),
            ("tabular-nums bold 18px/normal monospace", "monospace", 18.0, 700, false, true),
        ]
        for tc in validCases {
            let encoded = try String(data: JSONEncoder().encode(tc.font), encoding: .utf8)!
            shimCtx.evaluateScript("_fontCtx.font = \(encoded);")
            XCTAssertEqual(shimCtx.evaluateScript("_fontCtx.font")!.toString(), tc.font)
            let s = try state()
            XCTAssertEqual(s.fontFamily, tc.family, "family for \(tc.font)")
            XCTAssertEqual(s.fontSize, tc.size, accuracy: 1e-9, "size for \(tc.font)")
            XCTAssertEqual(s.fontWeight, tc.weight, "weight for \(tc.font)")
            XCTAssertEqual(s.fontItalic, tc.italic, "italic for \(tc.font)")
            XCTAssertEqual(s.tabularNums, tc.tabular, "tabular for \(tc.font)")
        }

        // All 6 system font keywords remain accepted.
        for kw in ["caption", "icon", "menu", "message-box", "small-caption", "status-bar"] {
            shimCtx.evaluateScript("_fontCtx.font = '\(kw)';")
            XCTAssertEqual(shimCtx.evaluateScript("_fontCtx.font")!.toString(), kw)
            let s = try state()
            XCTAssertEqual(s.fontFamily, "sans-serif")
            XCTAssertEqual(s.fontSize, 16.0, accuracy: 1e-9)
        }
        XCTAssertEqual(exceptions, [])
    }

    func testResidentMetalResetAndPatternCapZeroReadbacks() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device available")
        }

        let eng = CouchCanvasEngine(prefersIOSurface: false)
        eng.maxPatterns = 2
        try eng.enableMetalCanvas(device: device, config: .enabledDefault)

        let jsCtx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        jsCtx.exceptionHandler = { _, ex in exceptions.append(ex?.toString() ?? "?") }
        eng.install(into: jsCtx)
        jsCtx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))

        // Activate resident Metal session on main canvas.
        jsCtx.evaluateScript("""
        (function () {
          CouchKit.canvas.width = 64;
          CouchKit.canvas.height = 64;
          var g = CouchKit.canvas.getContext('2d');
          g.fillStyle = '#204060';
          g.fillRect(0, 0, 64, 64);
          var off = document.createElement('canvas');
          off.width = 4; off.height = 4;
          var og = off.getContext('2d');
          og.fillStyle = '#00ff00';
          og.fillRect(0, 0, 4, 4);
          globalThis._pat1 = g.createPattern(off, 'repeat');
          globalThis._pat2 = g.createPattern(off, 'repeat');
        })()
        """)
        XCTAssertTrue(eng.isMetalCanvasActive, "resident Metal must be active before pattern-cap probe")
        XCTAssertGreaterThan(eng.metalCanvasTelemetry().routedTotal, 0)
        XCTAssertEqual(eng.livePatternCount, 2)

        // Pattern creation rejected at cap on the active resident main canvas must cause 0 residentReadbacks.
        let readsBefore = eng.metalCanvasTelemetry().residentReadbacks
        let rejectedPid = Int(jsCtx.evaluateScript("__CK_C_CREATE_PATTERN(\(eng.mainCanvasId), 0)")!.toInt32())
        XCTAssertEqual(rejectedPid, 0)
        XCTAssertEqual(eng.metalCanvasTelemetry().residentReadbacks, readsBefore,
                       "rejecting pattern at cap must not trigger a resident Metal readback")
        XCTAssertTrue(eng.isMetalCanvasActive)

        // engine.reset() on an active resident Metal engine must cleanly retire Metal and clear canvases/patterns.
        let preResetMainId = eng.mainCanvasId
        eng.reset()
        XCTAssertGreaterThan(eng.mainCanvasId, preResetMainId, "mainCanvasId must advance monotonically across reset()")
        XCTAssertFalse(eng.isMetalCanvasActive)
        XCTAssertFalse(eng.metalDegraded)
        XCTAssertEqual(eng.activeOffscreenCanvasCount, 0)
        XCTAssertEqual(eng.patterns.count, 0)
        XCTAssertEqual(eng.livePatternCount, 0)

        // Subsequent Metal draws after reset() must re-activate cleanly and render accurately.
        let routedBefore = eng.metalCanvasTelemetry().routedTotal
        let postResetMainId = Int(jsCtx.evaluateScript("""
        (function () {
          var m = __CK_C_CREATE(1);
          __CK_C_RESIZE(m, 32, 32);
          __CK_C_SET_FILL(m, 10, 120, 220, 255);
          __CK_C_FILL_RECT(m, 0, 0, 32, 32);
          __CK_C_SET_STROKE(m, 255, 200, 0, 255);
          __CK_C_SET_LW(m, 4);
          __CK_C_BEGIN_PATH(m);
          __CK_C_MOVE_TO(m, 4, 16);
          __CK_C_LINE_TO(m, 28, 16);
          __CK_C_STROKE(m);
          return m;
        })()
        """)!.toInt32())
        XCTAssertEqual(postResetMainId, eng.mainCanvasId)
        XCTAssertTrue(eng.isMetalCanvasActive, "Metal must re-activate cleanly after engine.reset()")
        XCTAssertFalse(eng.metalDegraded)
        XCTAssertGreaterThan(eng.metalCanvasTelemetry().routedTotal, routedBefore)

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 32, height: 32, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: desc))
        XCTAssertTrue(try eng.encodeResidentMetal(into: target))

        let bgPx = jsCtx.evaluateScript("""
        (function () {
          var a = new Uint8ClampedArray(4);
          __CK_C_GET_IMG(\(postResetMainId), a, 2, 2, 1, 1, false);
          return Array.from(a).join(',');
        })()
        """)!.toString()
        let strokePx = jsCtx.evaluateScript("""
        (function () {
          var a = new Uint8ClampedArray(4);
          __CK_C_GET_IMG(\(postResetMainId), a, 16, 16, 1, 1, false);
          return Array.from(a).join(',');
        })()
        """)!.toString()
        XCTAssertEqual(bgPx, "10,120,220,255")
        XCTAssertEqual(strokePx, "255,200,0,255")
        XCTAssertEqual(exceptions, [])
    }

    func testDirectMetalMaskBoundsCacheAndStrokeRoutingWithExtremeValues() throws {
        // 1. Direct MetalTextMask and MetalTextReuse.Key clamping under extreme finite fontSize and letterSpacing.
        let textCanvas = CouchBitmapCanvas(id: 50)
        textCanvas.resize(w: 64, h: 64)
        textCanvas.setFill(r: 255, g: 255, b: 255, a: 255)
        textCanvas.state.fontFamily = "sans-serif"
        textCanvas.state.fontSize = 1e9
        textCanvas.state.letterSpacing = 1e9
        let key1e9 = try XCTUnwrap(MetalTextReuse.Key("H", x: 0, y: 60, maxWidth: -1, canvas: textCanvas, partialOverlap: false))
        _ = textCanvas.buildTextMask("H", x: 0, y: 60, maxWidth: -1)

        textCanvas.state.fontSize = 1e300
        textCanvas.state.letterSpacing = 1e300
        let key1e300 = try XCTUnwrap(MetalTextReuse.Key("H", x: 0, y: 60, maxWidth: -1, canvas: textCanvas, partialOverlap: false))
        _ = textCanvas.buildTextMask("H", x: 0, y: 60, maxWidth: -1)
        XCTAssertEqual(key1e9, key1e300, "MetalTextReuse.Key must normalize extreme clamped fontSize and letterSpacing")

        // 2. Direct MetalMaskSource (MetalRasterSource) and PathMaskCache clamping for extreme stroke/shadow states.
        let pathCanvas = CouchBitmapCanvas(id: 51)
        pathCanvas.resize(w: 64, h: 64)
        pathCanvas.setStroke(r: 32, g: 192, b: 64, a: 255)
        pathCanvas.ctx?.beginPath()
        pathCanvas.ctx?.move(to: CGPoint(x: 8, y: 32))
        pathCanvas.ctx?.addLine(to: CGPoint(x: 32, y: 8))
        pathCanvas.ctx?.addLine(to: CGPoint(x: 56, y: 32))

        pathCanvas.setLineWidth(CouchBitmapCanvas.maxLineWidth)
        pathCanvas.setMiterLimit(CouchBitmapCanvas.maxMiterLimit)
        guard case let .source(clampedMask)? = MetalMaskSource.mask(.stroke, on: pathCanvas) else {
            return XCTFail("expected non-empty MetalMaskSource for max clamped stroke")
        }

        pathCanvas.setLineWidth(1e300)
        pathCanvas.setMiterLimit(1e300)
        guard case let .source(extremeMask)? = MetalMaskSource.mask(.stroke, on: pathCanvas) else {
            return XCTFail("expected non-empty MetalMaskSource for extreme stroke")
        }
        XCTAssertEqual(extremeMask.width, clampedMask.width)
        XCTAssertEqual(extremeMask.height, clampedMask.height)
        XCTAssertEqual(extremeMask.coverage, clampedMask.coverage)

        let cache = PathMaskCache()
        pathCanvas.setLineWidth(1e9)
        pathCanvas.setMiterLimit(1e9)
        let first = cache.mask(.stroke, on: pathCanvas)
        XCTAssertEqual(first.disposition, .miss)

        pathCanvas.setLineWidth(1e300)
        pathCanvas.setMiterLimit(1e300)
        let second = cache.mask(.stroke, on: pathCanvas)
        XCTAssertEqual(second.disposition, .hit, "PathMaskCache must reuse coverage across clamped extreme lineWidth/miterLimit")

        // Shadow blur and shadow offset clamping in PathMaskCache keys.
        pathCanvas.state.shadowActive = true
        pathCanvas.state.shadowA = 255
        pathCanvas.state.shadowBlur = 1e9
        pathCanvas.state.shadowOffsetX = 1e9
        pathCanvas.state.shadowOffsetY = -1e9
        let shadowFirst = cache.mask(.stroke, on: pathCanvas)
        XCTAssertEqual(shadowFirst.disposition, .miss)

        pathCanvas.state.shadowBlur = 1e300
        pathCanvas.state.shadowOffsetX = 1e300
        pathCanvas.state.shadowOffsetY = -1e300
        let shadowSecond = cache.mask(.stroke, on: pathCanvas)
        XCTAssertEqual(shadowSecond.disposition, .hit, "PathMaskCache must reuse coverage across clamped extreme shadow blur/offsets")

        // 3. Resident Metal stroke routing assertion with extreme finite lineWidth and miterLimit.
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device available")
        }
        let eng = CouchCanvasEngine(prefersIOSurface: false)
        try eng.enableMetalCanvas(device: device, config: .enabledDefault)
        let jsCtx = try XCTUnwrap(JSContext())
        var jsErrors: [String] = []
        jsCtx.exceptionHandler = { _, ex in jsErrors.append(ex?.toString() ?? "?") }
        eng.install(into: jsCtx)
        jsCtx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))

        jsCtx.evaluateScript("""
        (function () {
          CouchKit.canvas.width = 64;
          CouchKit.canvas.height = 64;
          var g = CouchKit.canvas.getContext('2d');
          g.fillStyle = '#102030';
          g.fillRect(0, 0, 64, 64);
          g.strokeStyle = '#20c040';
          g.lineWidth = 1e9;
          g.miterLimit = 1e9;
          g.beginPath();
          g.moveTo(8, 32);
          g.lineTo(32, 8);
          g.lineTo(56, 32);
          g.stroke();
        })()
        """)
        XCTAssertEqual(jsErrors, [])
        let tel = eng.metalCanvasTelemetry()
        XCTAssertTrue(eng.isMetalCanvasActive)
        XCTAssertEqual(eng.metalPerfFields()["metalCanvasActive"], 1.0)
        XCTAssertGreaterThanOrEqual(tel.routedTotal, 2, "fillRect + extreme stroke must route through Metal")
        XCTAssertEqual(tel.terminalCPUTotal, 0, "extreme clamped solid stroke must not execute on CPU")
        XCTAssertEqual(tel.residentReadbacks, 0)
    }

    func testResetRetiresMainContextAndInvalidatesShimImageCacheAcrossReusedJSContext() throws {
        let redPngDataUrl = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"
        let eng = CouchCanvasEngine(prefersIOSurface: false)
        let jsCtx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        jsCtx.exceptionHandler = { _, ex in exceptions.append(ex?.toString() ?? "?") }
        eng.install(into: jsCtx)
        jsCtx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))

        let pre = jsCtx.evaluateScript("""
        (function () {
          var dataUrl = '\(redPngDataUrl)';
          CouchKit.canvas.width = 16;
          CouchKit.canvas.height = 16;
          globalThis._oldMainCanvas = CouchKit.canvas;
          globalThis._oldMainCtx = CouchKit.canvas.getContext('2d');
          globalThis._oldMainCtx.fillStyle = '#ff0000';
          globalThis._oldMainCtx.fillRect(0, 0, 16, 16);

          globalThis._oldImg = CouchKit.loadImage(dataUrl);
          globalThis._oldEl = new Image();
          globalThis._oldEl.src = dataUrl;
          return {
            mainId: globalThis._oldMainCtx._id,
            imgId: globalThis._oldImg ? globalThis._oldImg._id : 0,
            elImgId: globalThis._oldEl.__imgId
          };
        })()
        """)!
        let oldMainId = Int(pre.objectForKeyedSubscript("mainId").toInt32())
        let oldImgId = Int(pre.objectForKeyedSubscript("imgId").toInt32())
        XCTAssertEqual(oldMainId, eng.mainCanvasId)
        XCTAssertGreaterThan(oldImgId, oldMainId)
        XCTAssertEqual(Int(pre.objectForKeyedSubscript("elImgId").toInt32()), oldImgId)

        // Reset the engine while reusing the same JSContext.
        eng.reset()
        XCTAssertGreaterThan(eng.mainCanvasId, oldMainId, "mainCanvasId must advance monotonically on reset()")
        XCTAssertNil(eng.stateCanvas(for: oldMainId))
        XCTAssertNil(eng.stateCanvas(for: oldImgId))

        let post = jsCtx.evaluateScript("""
        (function () {
          var dataUrl = '\(redPngDataUrl)';
          var newMain = CouchKit.canvas;
          var byQuery = document.querySelector('canvas');
          var byId = document.getElementById('game');
          newMain.width = 16;
          newMain.height = 16;
          var newCtx = newMain.getContext('2d');
          newCtx.fillStyle = '#0000ff';
          newCtx.fillRect(0, 0, 16, 16);

          // Saved pre-reset main canvas / context must be a safe no-op and never mutate the new main canvas.
          globalThis._oldMainCanvas.width = 16;
          globalThis._oldMainCanvas.height = 16;
          globalThis._oldMainCtx.fillStyle = '#00ff00';
          globalThis._oldMainCtx.fillRect(0, 0, 16, 16);

          var mainPx = newCtx.getImageData(4, 4, 1, 1).data;

          // Post-reset loadImage and HTMLImageElement must invalidate stale imageCache and reload natively.
          var newImg = CouchKit.loadImage(dataUrl);
          var newEl = new Image();
          newEl.src = dataUrl;

          var dst = document.createElement('canvas');
          dst.width = 8; dst.height = 8;
          var dg = dst.getContext('2d');
          dg.drawImage(newImg, 0, 0, 4, 4);
          dg.drawImage(newEl, 4, 0, 4, 4);

          return {
            freshInstance: newMain !== globalThis._oldMainCanvas,
            queryMatches: byQuery === newMain,
            idMatches: byId === newMain,
            newMainId: newMain._id,
            newCtxId: newCtx._id,
            oldMainIdAfter: globalThis._oldMainCanvas._id,
            mainPx: Array.from(mainPx).join(','),
            newImgId: newImg ? newImg._id : 0,
            newElImgId: newEl.__imgId,
            oldImgIdAfter: globalThis._oldImg ? globalThis._oldImg._id : -1,
            oldElImgIdAfter: globalThis._oldEl.__imgId,
            drawnImgPx: Array.from(dg.getImageData(1, 1, 1, 1).data).join(','),
            drawnElPx: Array.from(dg.getImageData(5, 1, 1, 1).data).join(',')
          };
        })()
        """)!
        XCTAssertEqual(exceptions, [])
        let newMainId = Int(post.objectForKeyedSubscript("newMainId").toInt32())
        let newImgId = Int(post.objectForKeyedSubscript("newImgId").toInt32())
        XCTAssertTrue(post.objectForKeyedSubscript("freshInstance").toBool(),
                      "post-reset CouchKit.canvas must allocate a fresh CanvasElementShim instance")
        XCTAssertTrue(post.objectForKeyedSubscript("queryMatches").toBool(),
                      "post-reset document.querySelector('canvas') must return the fresh main canvas")
        XCTAssertTrue(post.objectForKeyedSubscript("idMatches").toBool(),
                      "post-reset document.getElementById('game') must return the fresh main canvas")
        XCTAssertEqual(newMainId, eng.mainCanvasId)
        XCTAssertEqual(Int(post.objectForKeyedSubscript("newCtxId").toInt32()), eng.mainCanvasId)
        XCTAssertEqual(Int(post.objectForKeyedSubscript("oldMainIdAfter").toInt32()), oldMainId,
                       "saved pre-reset main canvas must remain bound to its retired pre-reset ID")
        XCTAssertGreaterThan(newMainId, oldMainId)
        XCTAssertEqual(post.objectForKeyedSubscript("mainPx").toString(), "0,0,255,255",
                       "saved pre-reset main context must not mutate the replacement main canvas")
        XCTAssertNil(eng.stateCanvas(for: oldMainId), "saved pre-reset main canvas must not resurrect on resize")

        XCTAssertGreaterThan(newImgId, oldImgId, "post-reset loadImage must allocate a fresh live native backing")
        XCTAssertEqual(Int(post.objectForKeyedSubscript("newElImgId").toInt32()), newImgId)
        XCTAssertEqual(Int(post.objectForKeyedSubscript("oldImgIdAfter").toInt32()), 0,
                       "stale pre-reset image handle must be revoked when imageCache invalidates")
        XCTAssertEqual(Int(post.objectForKeyedSubscript("oldElImgIdAfter").toInt32()), 0,
                       "stale pre-reset HTMLImageElement must be revoked when imageCache invalidates")
        XCTAssertNotNil(eng.stateCanvas(for: newImgId))
        XCTAssertEqual(post.objectForKeyedSubscript("drawnImgPx").toString(), "255,0,0,255")
        XCTAssertEqual(post.objectForKeyedSubscript("drawnElPx").toString(), "255,0,0,255")
    }

    func testResetRecreatesActiveDeveloperErrorOverlayAcrossReusedJSContextWithUnchangedDimensions() throws {
        let eng = CouchCanvasEngine(prefersIOSurface: false)
        let jsCtx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        jsCtx.exceptionHandler = { _, ex in exceptions.append(ex?.toString() ?? "?") }
        eng.install(into: jsCtx)
        jsCtx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))

        // Trigger a developer layout error on default 1280x720 main canvas dimensions.
        jsCtx.evaluateScript("CouchKit.setPadLayout({ widgets: [{ id: 'steer', type: 'tilt' }] });")
        XCTAssertEqual(exceptions, [])
        let oldOverlayId = eng.devOverlayCanvasId
        XCTAssertGreaterThan(oldOverlayId, 0, "layout error must register a live developer error overlay")
        XCTAssertTrue(eng.hasDevOverlay)
        XCTAssertNotNil(eng.stateCanvas(for: oldOverlayId))

        // Path 1: reset() -> getMainCanvas() (unchanged 1280x720) -> __CK_TICK().
        eng.reset()
        XCTAssertEqual(eng.devOverlayCanvasId, 0)
        XCTAssertNil(eng.stateCanvas(for: oldOverlayId))

        jsCtx.evaluateScript("""
        (function () {
          var mc = CouchKit.canvas;
          if (mc.width !== 1280 || mc.height !== 720) throw new Error('unexpected dimensions');
          __CK_TICK(16);
        })()
        """)
        XCTAssertEqual(exceptions, [])
        let overlayIdAfterGetMainAndTick = eng.devOverlayCanvasId
        XCTAssertGreaterThan(overlayIdAfterGetMainAndTick, oldOverlayId,
                             "overlay canvas must be recreated on the new epoch even when dimensions are unchanged")
        XCTAssertTrue(eng.hasDevOverlay)
        let overlayCanvas1 = try XCTUnwrap(eng.stateCanvas(for: overlayIdAfterGetMainAndTick))
        XCTAssertEqual(overlayCanvas1.width, 1280)
        XCTAssertEqual(overlayCanvas1.height, 720)
        let px1 = jsCtx.evaluateScript("""
        (function () {
          var a = new Uint8ClampedArray(4);
          __CK_C_GET_IMG(\(overlayIdAfterGetMainAndTick), a, 4, 4, 1, 1, false);
          return a[3];
        })()
        """)?.toInt32() ?? 0
        XCTAssertGreaterThan(px1, 0, "recreated overlay must be redrawn onto the new epoch canvas")

        // Path 2: reset() -> direct __CK_TICK() without touching CouchKit.canvas first (unchanged 1280x720).
        eng.reset()
        XCTAssertEqual(eng.devOverlayCanvasId, 0)
        XCTAssertNil(eng.stateCanvas(for: overlayIdAfterGetMainAndTick))

        jsCtx.evaluateScript("__CK_TICK(32);")
        XCTAssertEqual(exceptions, [])
        let overlayIdAfterDirectTick = eng.devOverlayCanvasId
        XCTAssertGreaterThan(overlayIdAfterDirectTick, overlayIdAfterGetMainAndTick)
        XCTAssertTrue(eng.hasDevOverlay)
        XCTAssertNotNil(eng.stateCanvas(for: overlayIdAfterDirectTick))

        // Path 3: reset() -> direct syncDeveloperErrorOverlay() via setPadLayout() without __CK_TICK().
        eng.reset()
        XCTAssertEqual(eng.devOverlayCanvasId, 0)
        XCTAssertNil(eng.stateCanvas(for: overlayIdAfterDirectTick))

        jsCtx.evaluateScript("CouchKit.setPadLayout({ widgets: [{ id: 'steer', type: 'tilt' }] });")
        XCTAssertEqual(exceptions, [])
        let overlayIdAfterDirectSync = eng.devOverlayCanvasId
        XCTAssertGreaterThan(overlayIdAfterDirectSync, overlayIdAfterDirectTick)
        XCTAssertTrue(eng.hasDevOverlay)
        XCTAssertNotNil(eng.stateCanvas(for: overlayIdAfterDirectSync))
    }

    func testDrawListReplayUnderExtremeFiniteValues() throws {
        let shimCtx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        shimCtx.exceptionHandler = { _, ex in exceptions.append(ex?.toString() ?? "?") }
        let shimEngine = CouchCanvasEngine(prefersIOSurface: false)
        shimEngine.install(into: shimCtx)
        shimCtx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))

        let drawOpsScript = """
          function drawOps(g) {
            g.fillStyle = '#102030';
            g.fillRect(0, 0, 48, 48);
            g.strokeStyle = '#20c040';
            g.lineWidth = 1e9;
            g.miterLimit = 1e9;
            g.beginPath();
            g.moveTo(6, 24);
            g.lineTo(24, 6);
            g.lineTo(42, 24);
            g.stroke();
            g.lineWidth = 1e300;
            g.strokeStyle = '#c04020';
            g.strokeRect(12, 12, 24, 24);
            g.fillStyle = '#ffffff';
            g.font = '1e9px sans-serif';
            g.letterSpacing = '1e300px';
            g.fillText('H', 0, 44);
            g.font = '1e300px monospace';
            g.letterSpacing = '0px';
            g.lineWidth = 1e9;
            g.strokeStyle = '#0000ff';
            g.strokeText('I', 0, 44);
          }
        """

        let started = Date()
        let result = shimCtx.evaluateScript("""
        (function () {
          \(drawOpsScript)

          var live = document.createElement('canvas'); live.width = 48; live.height = 48;
          var lg = live.getContext('2d');
          drawOps(lg);

          var rec = document.createElement('canvas'); rec.width = 48; rec.height = 48;
          var rg = rec.getContext('2d');
          rg.beginDrawList();
          drawOps(rg);
          var list = rg.endDrawList();

          var dst = document.createElement('canvas'); dst.width = 48; dst.height = 48;
          var dg = dst.getContext('2d');
          // Outer extreme blur and shadow state must be isolated during replay and restored safely afterward.
          dg.filter = 'blur(1e9px)';
          dg.shadowBlur = 1e9;
          dg.shadowColor = 'rgba(0, 0, 0, 0.5)';
          dg.shadowOffsetX = 1e9;
          dg.shadowOffsetY = -1e9;
          dg.drawList(list);

          var a = lg.getImageData(0, 0, 48, 48).data;
          var b = dg.getImageData(0, 0, 48, 48).data;
          var same = a.length === b.length;
          for (var i = 0; same && i < a.length; i++) {
            if (a[i] !== b[i]) same = false;
          }

          // Subsequent draw with restored outer extreme filter/shadow must finish promptly without corrupting state.
          dg.fillStyle = '#40a0ff';
          dg.fillRect(10, 10, 16, 16);
          var outerPreserved = dg.filter === 'blur(1e9px)' && dg.shadowBlur === 1e9 &&
                               dg.shadowOffsetX === 1e9 && dg.shadowOffsetY === -1e9;

          // Reference pixels for Metal main-canvas replay + post-replay fillRect parity.
          var ref = document.createElement('canvas'); ref.width = 48; ref.height = 48;
          var refG = ref.getContext('2d');
          refG.fillStyle = '#081018';
          refG.fillRect(0, 0, 48, 48);
          refG.drawList(list);
          refG.fillStyle = '#20e080';
          refG.fillRect(0, 0, 8, 8);
          var refPixels = Array.from(refG.getImageData(0, 0, 48, 48).data);

          list.dispose();
          return { count: list ? list.commandCount : 0, same: same, outerPreserved: outerPreserved, refPixels: refPixels };
        })()
        """)!
        XCTAssertLessThan(Date().timeIntervalSince(started), 4, "drawList replay under extreme values must finish promptly")
        XCTAssertEqual(exceptions, [])
        XCTAssertGreaterThan(result.objectForKeyedSubscript("count").toInt32(), 0)
        XCTAssertTrue(result.objectForKeyedSubscript("same").toBool(),
                      "drawList replay under extreme finite values must match live CPU rendering pixel-for-pixel")
        XCTAssertTrue(result.objectForKeyedSubscript("outerPreserved").toBool(),
                      "drawList replay must preserve outer extreme filter/shadow getters")
        let refPixels = ((result.objectForKeyedSubscript("refPixels").toArray() as? [NSNumber]) ?? []).map { UInt8($0.intValue) }
        XCTAssertEqual(refPixels.count, 48 * 48 * 4)

        // Active resident Metal session: replay extreme drawList between Metal-routed draws and verify
        // intentional drawList CPU fallback alongside surrounding GPU routing and exact pixel parity.
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device available")
        }
        let metalEngine = CouchCanvasEngine(prefersIOSurface: false)
        try metalEngine.enableMetalCanvas(device: device, config: .enabledDefault)
        let metalCtx = try XCTUnwrap(JSContext())
        var metalErrors: [String] = []
        metalCtx.exceptionHandler = { _, ex in metalErrors.append(ex?.toString() ?? "?") }
        metalEngine.install(into: metalCtx)
        metalCtx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))

        metalCtx.evaluateScript("""
        (function () {
          \(drawOpsScript)
          CouchKit.canvas.width = 48;
          CouchKit.canvas.height = 48;
          globalThis._mg = CouchKit.canvas.getContext('2d');
          globalThis._mg.fillStyle = '#081018';
          globalThis._mg.fillRect(0, 0, 48, 48);

          var rec = document.createElement('canvas'); rec.width = 48; rec.height = 48;
          var rg = rec.getContext('2d');
          rg.beginDrawList();
          drawOps(rg);
          globalThis._extremeList = rg.endDrawList();
        })()
        """)
        XCTAssertEqual(metalErrors, [])
        XCTAssertTrue(metalEngine.isMetalCanvasActive, "resident Metal must be active before drawList replay")
        let beforeReplay = metalEngine.metalCanvasTelemetry()
        XCTAssertEqual(beforeReplay.routedTotal, 1)
        XCTAssertEqual(beforeReplay.fallbackTotal, 0)
        XCTAssertEqual(beforeReplay.terminalCPUTotal, 0)

        let outerAfterReplay = metalCtx.evaluateScript("""
        (function () {
          var g = globalThis._mg;
          g.filter = 'blur(1e9px)';
          g.shadowBlur = 1e9;
          g.shadowColor = 'rgba(0, 0, 0, 0.5)';
          g.shadowOffsetX = 1e9;
          g.shadowOffsetY = -1e9;
          g.drawList(globalThis._extremeList);
          return g.filter === 'blur(1e9px)' && g.shadowBlur === 1e9 &&
                 g.shadowOffsetX === 1e9 && g.shadowOffsetY === -1e9;
        })()
        """)!.toBool()
        XCTAssertEqual(metalErrors, [])
        XCTAssertTrue(outerAfterReplay, "drawList replay on active Metal canvas must preserve outer filter/shadow getters")

        let afterReplay = metalEngine.metalCanvasTelemetry()
        // Supported commands inside the drawList (fillRect, extreme stroke, clamped fillText, clamped strokeText)
        // replay natively on Metal, while strokeRect records a single intentional CPU fallback.
        XCTAssertEqual(afterReplay.routedTotal, beforeReplay.routedTotal + 4,
                       "supported commands inside extreme drawList must route natively on Metal")
        XCTAssertEqual(afterReplay.routedFillRects, beforeReplay.routedFillRects + 1)
        XCTAssertEqual(metalEngine.discovery?.routed[.stroke], 1)
        XCTAssertEqual(metalEngine.discovery?.routed[.fillText], 1)
        XCTAssertEqual(metalEngine.discovery?.routed[.strokeText], 1)
        XCTAssertEqual(afterReplay.fallbackTotal, beforeReplay.fallbackTotal + 1,
                       "only strokeRect inside extreme drawList must record intentional CPU fallback")
        XCTAssertEqual(afterReplay.terminalCPUTotal, beforeReplay.terminalCPUTotal + 1,
                       "only strokeRect inside extreme drawList must execute on CPU")
        XCTAssertEqual(metalEngine.discovery?.fallback[.strokeRect], 1)
        XCTAssertEqual(metalEngine.discovery?.terminalCPU[.strokeRect], 1)
        XCTAssertNil(metalEngine.discovery?.fallback[.drawList])
        XCTAssertNil(metalEngine.discovery?.terminalCPU[.drawList])

        metalCtx.evaluateScript("""
        (function () {
          var g = globalThis._mg;
          g.filter = 'none';
          g.shadowBlur = 0;
          g.shadowColor = 'rgba(0, 0, 0, 0)';
          g.shadowOffsetX = 0;
          g.shadowOffsetY = 0;
          g.fillStyle = '#20e080';
          g.fillRect(0, 0, 8, 8);
          globalThis._extremeList.dispose();
        })()
        """)
        XCTAssertEqual(metalErrors, [])
        XCTAssertTrue(metalEngine.isMetalCanvasActive, "resident Metal must remain active for surrounding post-replay draws")
        XCTAssertFalse(metalEngine.metalDegraded)
        let afterPostDraw = metalEngine.metalCanvasTelemetry()
        XCTAssertEqual(afterPostDraw.routedTotal, afterReplay.routedTotal + 1,
                       "surrounding fillRect after drawList replay must route on Metal")
        XCTAssertEqual(afterPostDraw.routedFillRects, afterReplay.routedFillRects + 1)

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 48, height: 48, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: desc))
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))

        let metalRaw = metalCtx.evaluateScript("Array.from(globalThis._mg.getImageData(0, 0, 48, 48).data)")!
        let metalPixels = ((metalRaw.toArray() as? [NSNumber]) ?? []).map { UInt8($0.intValue) }
        XCTAssertEqual(metalPixels, refPixels,
                       "Metal active session with extreme drawList replay + surrounding GPU fillRect must match CPU pixel-for-pixel")
    }

    func testExtremeFiniteFontLineWidthBlurAndShadowOnMetalMatchesCPU() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device available")
        }

        struct RoutingSnapshot {
            let telemetry: CouchMetalCanvasTelemetry
            let routed: [CanvasMetalDiscovery.Draw: Int]
            let fallback: [CanvasMetalDiscovery.Draw: Int]
            let terminalCPU: [CanvasMetalDiscovery.Draw: Int]
        }

        struct ScenarioResult {
            let pixels: [UInt8]
            let degraded: Bool
            let activeBeforeExtreme: Bool
            let activeAfterExtreme: Bool
            let beforeExtreme: RoutingSnapshot
            let afterExtreme: RoutingSnapshot
        }

        func snapshot(_ eng: CouchCanvasEngine) -> RoutingSnapshot {
            RoutingSnapshot(
                telemetry: eng.metalCanvasTelemetry(),
                routed: eng.discovery?.routed ?? [:],
                fallback: eng.discovery?.fallback ?? [:],
                terminalCPU: eng.discovery?.terminalCPU ?? [:]
            )
        }

        func renderScenario(metal: Bool) throws -> ScenarioResult {
            let eng = CouchCanvasEngine(prefersIOSurface: false)
            if metal {
                try eng.enableMetalCanvas(device: device, config: .enabledDefault)
            }
            let jsCtx = try XCTUnwrap(JSContext())
            var jsErrors: [String] = []
            jsCtx.exceptionHandler = { _, ex in jsErrors.append(ex?.toString() ?? "?") }
            eng.install(into: jsCtx)
            jsCtx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))

            // Baseline setup + background fill BEFORE extreme-value operations.
            jsCtx.evaluateScript("""
            (function () {
              CouchKit.canvas.width = 64;
              CouchKit.canvas.height = 64;
              globalThis._eg = CouchKit.canvas.getContext('2d');
              globalThis._eg.fillStyle = '#102030';
              globalThis._eg.fillRect(0, 0, 64, 64);
            })()
            """)
            XCTAssertEqual(jsErrors, [])
            let beforeExtreme = snapshot(eng)
            let activeBeforeExtreme = eng.isMetalCanvasActive

            // Extreme-value operations: Metal-routed stroke, text, & post-extreme fillRect alongside
            // intentional CPU fallbacks for strokeRect, extreme blur, and shadowed path draws.
            jsCtx.evaluateScript("""
            (function () {
              var g = globalThis._eg;

              // Extreme lineWidth + miterLimit on Metal residualSolidDraw / PathMaskCache path.
              g.strokeStyle = '#20c040';
              g.lineWidth = 1e9;
              g.miterLimit = 1e9;
              g.beginPath();
              g.moveTo(8, 32);
              g.lineTo(32, 8);
              g.lineTo(56, 32);
              g.stroke();

              // Extreme lineWidth 1e300 on strokeRect (intentional CPU fallback).
              g.lineWidth = 1e300;
              g.strokeStyle = '#c04020';
              g.strokeRect(20, 20, 24, 24);

              // Extreme font size (1e9px and 1e300px) on fillText and strokeText (clamped to 1024px, routed on Metal).
              g.fillStyle = '#ffffff';
              g.font = '1e9px sans-serif';
              g.fillText('H', 0, 60);
              g.font = '1e300px monospace';
              g.lineWidth = 1e9;
              g.strokeStyle = '#0000ff';
              g.strokeText('I', 0, 60);

              // Extreme blur filter on both fillRect and offscreen sprite drawImage (intentional CPU fallback).
              var sprite = document.createElement('canvas');
              sprite.width = 16; sprite.height = 16;
              var sg = sprite.getContext('2d');
              sg.fillStyle = '#ffcc00';
              sg.fillRect(2, 2, 12, 12);
              g.filter = 'blur(1e9px)';
              g.drawImage(sprite, 24, 24);
              g.fillStyle = '#ff00ff';
              g.fillRect(4, 4, 16, 16);
              g.filter = 'none';

              // Extreme shadowBlur and shadowOffset on shadowed path stroke & fill (intentional CPU fallback).
              g.shadowBlur = 1e9;
              g.shadowColor = 'rgba(0, 0, 0, 0.5)';
              g.shadowOffsetX = 1e9;
              g.shadowOffsetY = -1e9;
              g.lineWidth = 4;
              g.fillStyle = '#40a0ff';
              g.beginPath();
              g.rect(10, 10, 20, 20);
              g.fill();
              g.stroke();

              // Clean post-extreme fillRect to verify Metal routing resumes cleanly after fallbacks.
              g.shadowBlur = 0;
              g.shadowColor = 'rgba(0, 0, 0, 0)';
              g.shadowOffsetX = 0;
              g.shadowOffsetY = 0;
              g.fillStyle = '#20c080';
              g.fillRect(48, 48, 12, 12);
            })()
            """)
            XCTAssertEqual(jsErrors, [])
            let afterExtreme = snapshot(eng)
            let activeAfterExtreme = eng.isMetalCanvasActive
            if metal {
                let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 64, height: 64, mipmapped: false)
                desc.usage = [.renderTarget, .shaderRead]
                let target = try XCTUnwrap(device.makeTexture(descriptor: desc))
                _ = try eng.encodeResidentMetal(into: target)
            }
            let raw = jsCtx.evaluateScript("""
            (function () {
              var g = CouchKit.canvas.getContext('2d');
              return Array.from(g.getImageData(0, 0, 64, 64).data);
            })()
            """)!
            let bytes = ((raw.toArray() as? [NSNumber]) ?? []).map { UInt8($0.intValue) }
            return ScenarioResult(
                pixels: bytes,
                degraded: eng.metalDegraded,
                activeBeforeExtreme: activeBeforeExtreme,
                activeAfterExtreme: activeAfterExtreme,
                beforeExtreme: beforeExtreme,
                afterExtreme: afterExtreme
            )
        }

        let started = Date()
        let cpu = try renderScenario(metal: false)
        let metal = try renderScenario(metal: true)
        XCTAssertLessThan(Date().timeIntervalSince(started), 5, "CPU and Metal extreme clamp scenarios must finish promptly")
        XCTAssertFalse(metal.degraded, "Metal canvas must not degrade under clamped extreme values")
        XCTAssertTrue(metal.activeBeforeExtreme, "Metal canvas must be active after initial background fill")
        XCTAssertTrue(metal.activeAfterExtreme, "Metal canvas must stay active across clamped extreme scenario")

        // Baseline background fill snapshot (must NOT be relied on to prove extreme-op routing).
        XCTAssertEqual(metal.beforeExtreme.telemetry.routedTotal, 1)
        XCTAssertEqual(metal.beforeExtreme.routed[.fillRect, default: 0], 1)
        XCTAssertEqual(metal.beforeExtreme.telemetry.fallbackTotal, 0)
        XCTAssertEqual(metal.beforeExtreme.telemetry.terminalCPUTotal, 0)

        // Exact per-operation routing deltas across the extreme-value operations.
        let routedDelta: (CanvasMetalDiscovery.Draw) -> Int = { op in
            metal.afterExtreme.routed[op, default: 0] - metal.beforeExtreme.routed[op, default: 0]
        }
        let fallbackDelta: (CanvasMetalDiscovery.Draw) -> Int = { op in
            metal.afterExtreme.fallback[op, default: 0] - metal.beforeExtreme.fallback[op, default: 0]
        }
        let terminalDelta: (CanvasMetalDiscovery.Draw) -> Int = { op in
            metal.afterExtreme.terminalCPU[op, default: 0] - metal.beforeExtreme.terminalCPU[op, default: 0]
        }

        XCTAssertEqual(metal.afterExtreme.telemetry.routedTotal - metal.beforeExtreme.telemetry.routedTotal, 5,
                       "extreme clamped stroke + fillText + strokeText + offscreen sprite fillRect + post-extreme fillRect must route on Metal beyond initial background fill")
        XCTAssertEqual(routedDelta(.stroke), 1, "extreme lineWidth/miterLimit stroke must route on Metal")
        XCTAssertEqual(routedDelta(.fillText), 1, "extreme clamped fillText must route on Metal")
        XCTAssertEqual(routedDelta(.strokeText), 1, "extreme clamped strokeText must route on Metal")
        XCTAssertEqual(routedDelta(.fillRect), 2, "offscreen sprite fillRect + post-extreme main fillRect must route on Metal")

        XCTAssertEqual(fallbackDelta(.strokeRect), 1, "extreme strokeRect must record intentional CPU fallback")
        XCTAssertEqual(terminalDelta(.strokeRect), 1)
        XCTAssertEqual(fallbackDelta(.fillText), 0, "extreme clamped fillText routes via GPU text mask")
        XCTAssertEqual(terminalDelta(.fillText), 0)
        XCTAssertEqual(fallbackDelta(.strokeText), 0, "extreme clamped strokeText routes via GPU text mask")
        XCTAssertEqual(terminalDelta(.strokeText), 0)
        XCTAssertGreaterThanOrEqual(fallbackDelta(.drawImage), 1, "extreme blur drawImage must record intentional CPU fallback")
        XCTAssertEqual(terminalDelta(.drawImage), 1)
        XCTAssertGreaterThanOrEqual(fallbackDelta(.fillRect), 1, "extreme blur fillRect must record intentional CPU fallback")
        XCTAssertEqual(terminalDelta(.fillRect), 1, "extreme blur main fillRect executes on CPU")
        XCTAssertEqual(fallbackDelta(.fill), 1, "extreme shadowed fill must record intentional CPU fallback")
        XCTAssertEqual(terminalDelta(.fill), 1)
        XCTAssertEqual(terminalDelta(.stroke), 1, "only the extreme shadowed stroke executes on CPU (unshadowed extreme stroke routed on Metal)")

        XCTAssertEqual(cpu.pixels.count, 64 * 64 * 4)
        XCTAssertEqual(metal.pixels, cpu.pixels, "Metal and CPU output must match pixel-for-pixel under extreme clamps")
    }
}

/// Deterministic PRNG for the fuzz test (SplitMix64).
private struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
