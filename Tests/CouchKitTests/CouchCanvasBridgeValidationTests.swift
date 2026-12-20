import XCTest
import JavaScriptCore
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

        let hugeFilter = try XCTUnwrap(CanvasFilter(encoded: [0, 1e300, 0, 1e300]))
        XCTAssertTrue(hugeFilter.spread.isFinite)
        XCTAssertEqual(hugeFilter.spread, CGFloat(CanvasFilter.maxBlurSigma * 2 * 3))
        XCTAssertLessThanOrEqual(Double(hugeFilter.spread), Double(CouchBitmapCanvas.maxDimension))
        for stage in hugeFilter.stages {
            if case let .blur(sigma) = stage {
                XCTAssertEqual(sigma, CanvasFilter.maxBlurSigma)
            } else {
                XCTFail("expected blur stage")
            }
        }

        // Chain enough blur(1e300) stages (12 * 512 * 3 = 18432 > 16384) to exercise the maxDimension spread cap.
        let saturatedEncoded = Array(repeating: [0.0, 1e300], count: 12).flatMap { $0 }
        let saturatedFilter = try XCTUnwrap(CanvasFilter(encoded: saturatedEncoded))
        XCTAssertEqual(saturatedFilter.stages.count, 12)
        XCTAssertEqual(saturatedFilter.spread, CGFloat(CouchBitmapCanvas.maxDimension))
        for stage in saturatedFilter.stages {
            if case let .blur(sigma) = stage {
                XCTAssertEqual(sigma, CanvasFilter.maxBlurSigma)
            } else {
                XCTFail("expected blur stage")
            }
        }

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
