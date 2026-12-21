import XCTest
import CoreGraphics
import IOSurface
import JavaScriptCore
import Metal
@testable import CouchKit

final class CouchDrawListTests: XCTestCase {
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
        let value = ctx.evaluateScript(script)!
        if exceptions.count > before {
            XCTFail("JS exception: \(exceptions[before...].joined(separator: "; "))", file: file, line: line)
            exceptions.removeSubrange(before...)
        }
        return value
    }

    private func makeCanvas(_ name: String, _ w: Int, _ h: Int) {
        js("""
        var \(name)Canvas = document.createElement('canvas');
        \(name)Canvas.width = \(w);
        \(name)Canvas.height = \(h);
        var \(name) = \(name)Canvas.getContext('2d');
        """)
    }

    private func px(_ x: Int, _ y: Int, _ ctxName: String) -> [Int] {
        return js("Array.from(\(ctxName).getImageData(\(x), \(y), 1, 1).data)").toArray() as? [Int] ?? []
    }

    private func allBytes(_ ctxName: String, _ w: Int, _ h: Int) -> [Int] {
        return js("Array.from(\(ctxName).getImageData(0, 0, \(w), \(h)).data)").toArray() as? [Int] ?? []
    }

    private func assertPixel(
        _ x: Int,
        _ y: Int,
        _ expected: [Int],
        tolerance: Int = 0,
        ctx ctxName: String,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let actual = px(x, y, ctxName)
        guard actual.count == 4 else {
            XCTFail("No pixel read at (\(x), \(y)) \(message)", file: file, line: line)
            return
        }
        let ok = zip(actual, expected).allSatisfy { abs($0 - $1) <= tolerance }
        XCTAssertTrue(ok, "Pixel (\(x), \(y)) = \(actual), expected \(expected) ±\(tolerance) \(message)", file: file, line: line)
    }

    // MARK: - Pixel-for-Pixel Parity

    func testRichHudScenePixelForPixelParity() {
        let w = 320, h = 220
        makeCanvas("direct", w, h)
        makeCanvas("replayed", w, h)

        js("""
        // Prepare an offscreen sprite with multiple sub-regions for 3-arg, 5-arg, and 9-arg drawImage.
        var sprite = document.createElement('canvas');
        sprite.width = 24;
        sprite.height = 24;
        var sctx = sprite.getContext('2d');
        sctx.fillStyle = '#38bdf8';
        sctx.fillRect(0, 0, 12, 12);
        sctx.fillStyle = '#f43f5e';
        sctx.fillRect(12, 0, 12, 12);
        sctx.fillStyle = '#a3e635';
        sctx.fillRect(0, 12, 12, 12);
        sctx.fillStyle = '#facc15';
        sctx.fillRect(12, 12, 12, 12);

        var badgePath = new Path2D('M 0 0 L 18 0 L 14 12 L 0 12 Z');

        function drawHudScene(c) {
          // Backdrop + cleared cutout + stroked frame
          c.fillStyle = '#0f172a';
          c.fillRect(0, 0, 320, 220);
          c.fillStyle = '#1e293b';
          c.fillRect(12, 12, 296, 196);
          c.clearRect(280, 16, 20, 12);

          c.strokeStyle = '#38bdf8';
          c.lineWidth = 2;
          c.lineJoin = 'round';
          c.lineCap = 'square';
          c.miterLimit = 6;
          c.strokeRect(12, 12, 296, 196);

          // Dashed divider: a list strokes with the dash pattern of the context that plays it.
          c.save();
          c.lineDashOffset = 2;
          c.strokeStyle = '#64748b';
          c.lineWidth = 2;
          c.beginPath();
          c.moveTo(20, 56);
          c.lineTo(300, 56);
          c.stroke();
          c.restore();

          // Rounded cards (a list records one radius per roundRect), arcs, ellipses, curves, evenodd fill
          c.fillStyle = '#334155';
          c.beginPath();
          c.roundRect(22, 68, 128, 72, 12);
          c.fill();

          c.fillStyle = '#1d4ed8';
          c.beginPath();
          c.roundRect(164, 68, 134, 72, 14);
          c.fill();

          c.save();
          c.imageSmoothingEnabled = true;
          c.fillStyle = '#22c55e';
          c.beginPath();
          c.arc(54, 104, 18, 0, Math.PI * 2);
          c.arc(54, 104, 8, 0, Math.PI * 2);
          c.fill('evenodd');

          c.strokeStyle = '#fbbf24';
          c.lineWidth = 3;
          c.beginPath();
          c.ellipse(112, 104, 22, 12, 0.25, 0, Math.PI * 1.5, false);
          c.stroke();

          c.strokeStyle = '#f472b6';
          c.lineWidth = 2;
          c.beginPath();
          c.moveTo(24, 156);
          c.quadraticCurveTo(60, 142, 96, 158);
          c.bezierCurveTo(124, 170, 152, 144, 182, 160);
          c.arcTo(210, 160, 210, 188, 10);
          c.stroke();
          c.restore();

          // Transforms, Path2D, alpha, and blend mode
          c.save();
          c.translate(176, 80);
          c.rotate(0.12);
          c.scale(1.2, 1.1);
          c.fillStyle = '#e2e8f0';
          c.fill(badgePath);
          c.transform(1, 0, 0.15, 1, 28, 2);
          c.fillStyle = '#f97316';
          c.fillRect(0, 0, 16, 10);
          c.restore();

          c.save();
          c.globalAlpha = 0.65;
          c.globalCompositeOperation = 'lighter';
          c.fillStyle = '#38bdf8';
          c.fillRect(190, 96, 44, 26);
          c.fillStyle = '#f43f5e';
          c.fillRect(210, 104, 44, 26);
          c.restore();

          // Offscreen sprite blits (3-arg, 5-arg, 9-arg)
          c.drawImage(sprite, 22, 174);
          c.drawImage(sprite, 54, 174, 32, 24);
          c.drawImage(sprite, 12, 12, 12, 12, 94, 174, 18, 18);

          // Typography + measureText inside recording + tabular numerals + letterSpacing + strokeText
          c.font = '800 20px ui-rounded, system-ui';
          c.fontVariantNumeric = 'tabular-nums';
          c.letterSpacing = '1.5px';
          c.textAlign = 'left';
          c.textBaseline = 'top';
          var titleW = Math.round(c.measureText('SCORE 01420').width);
          c.fillStyle = '#0ea5e9';
          c.fillRect(22, 22, titleW + 12, 26);
          c.fillStyle = '#f8fafc';
          c.fillText('SCORE 01420', 28, 25);

          c.letterSpacing = '0px';
          c.font = 'bold 16px monospace';
          c.textAlign = 'right';
          c.textBaseline = 'alphabetic';
          c.strokeStyle = '#fde047';
          c.lineWidth = 1.5;
          c.strokeText('READY', 268, 40, 80);

          // Controller badge helper (built on Canvas2D primitives)
          CouchKit.drawPadBadge(c, 276, 184, 12, 'A', 'ps');
        }

        direct.setLineDash([6, 4]);
        drawHudScene(direct);

        replayed.beginDrawList();
        drawHudScene(replayed);
        var hudList = replayed.endDrawList();
        replayed.setLineDash([6, 4]);
        """)

        let count = js("hudList ? hudList.commandCount : 0").toInt32()
        XCTAssertGreaterThan(count, 40, "Expected rich HUD scene to record dozens of commands")
        XCTAssertFalse(js("hudList.disposed").toBool())

        // Replayed canvas must still be completely blank before drawList() is called.
        let blankSum = allBytes("replayed", w, h).reduce(0, +)
        XCTAssertEqual(blankSum, 0, "beginDrawList..endDrawList must be strictly capture-only")

        js("replayed.drawList(hudList);")

        let directBytes = allBytes("direct", w, h)
        let replayedBytes = allBytes("replayed", w, h)
        XCTAssertEqual(directBytes.count, w * h * 4)
        XCTAssertEqual(directBytes, replayedBytes, "Direct drawing and drawList replay must match pixel-for-pixel")
    }

    // MARK: - Capture-Only & State Isolation

    func testCaptureOnlyAndOuterStateIsolationWithUnbalancedStacks() throws {
        makeCanvas("g", 80, 80)

        js("""
        // Pre-draw a green sentinel pixel and establish rich outer context state + stack + active path.
        g.fillStyle = '#00ff00';
        g.fillRect(2, 2, 6, 6);

        g.save();
        g.fillStyle = '#112233';
        g.save();
        g.fillStyle = '#abcdef';
        g.strokeStyle = '#fedcba';
        g.globalAlpha = 0.75;
        g.lineWidth = 4;
        g.lineCap = 'round';
        g.lineJoin = 'bevel';
        g.miterLimit = 6;
        g.font = 'bold 22px monospace';
        g.textAlign = 'right';
        g.textBaseline = 'middle';
        g.globalCompositeOperation = 'screen';
        g.translate(15, 25);
        g.beginPath();
        g.rect(0, 0, 10, 10); // at (15, 25) in device space

        // Record list A: assigns the SAME fillStyle ('#abcdef') as outer state, mutates everything,
        // and leaves 3 unbalanced save() calls.
        g.beginDrawList();
        g.fillStyle = '#abcdef';
        g.fillRect(40, 40, 12, 12);
        g.save();
        g.translate(100, 100);
        g.save();
        g.globalAlpha = 0.2;
        g.font = '10px serif';
        g.textAlign = 'center';
        g.save();
        g.setTransform(2, 0, 0, 2, 5, 5);
        var listUnbalancedSave = g.endDrawList();

        // Record list B: starts with 4 unbalanced restore() calls attempting to pop outer saves!
        g.beginDrawList();
        g.restore();
        g.restore();
        g.restore();
        g.restore();
        g.fillStyle = '#ff00ff';
        g.fillRect(0, 20, 8, 8);
        var listUnbalancedRestore = g.endDrawList();
        """)

        // 1. No pixels were touched during recording of either list.
        assertPixel(3, 3, [0, 255, 0, 255], ctx: "g", "Pre-existing pixel must remain intact")
        assertPixel(45, 45, [0, 0, 0, 0], ctx: "g", "Recorded fillRect must not draw during recording")
        assertPixel(18, 48, [0, 0, 0, 0], ctx: "g", "Second recorded fillRect must not draw during recording")

        // 2. Every outer JS getter & transform is untouched after endDrawList().
        XCTAssertEqual(js("g.fillStyle").toString(), "#abcdef")
        XCTAssertEqual(js("g.strokeStyle").toString(), "#fedcba")
        XCTAssertEqual(js("g.globalAlpha").toDouble(), 0.75, accuracy: 1e-6)
        XCTAssertEqual(js("g.lineWidth").toDouble(), 4.0, accuracy: 1e-6)
        XCTAssertEqual(js("g.lineCap").toString(), "round")
        XCTAssertEqual(js("g.lineJoin").toString(), "bevel")
        XCTAssertEqual(js("g.miterLimit").toDouble(), 6.0, accuracy: 1e-6)
        XCTAssertEqual(js("g.font").toString(), "bold 22px monospace")
        XCTAssertEqual(js("g.textAlign").toString(), "right")
        XCTAssertEqual(js("g.textBaseline").toString(), "middle")
        XCTAssertEqual(js("g.globalCompositeOperation").toString(), "screen")
        XCTAssertEqual(js("[g.getTransform().a, g.getTransform().d, g.getTransform().e, g.getTransform().f]").toArray() as? [Int], [1, 1, 15, 25])

        // 3. Change outer fillStyle to red, replay both unbalanced lists, and verify:
        //    - listUnbalancedSave still used its captured '#abcdef' (even though outer fillStyle matched at record time!)
        //    - outer state, stack depth, and outer pending path (rect at 15,25) survive replay untouched!
        js("""
        g.globalCompositeOperation = 'source-over';
        g.globalAlpha = 1.0;
        g.fillStyle = '#ff0000';
        g.drawList(listUnbalancedSave);
        g.drawList(listUnbalancedRestore);
        """)

        // Under outer translate(15, 25): listUnbalancedSave drew at (40+15, 40+25) = (55, 65) with '#abcdef'.
        assertPixel(58, 68, [0xAB, 0xCD, 0xEF, 255], ctx: "g", "Same-value fillStyle inside recording must be captured")
        // Under outer translate(15, 25): listUnbalancedRestore drew at (0+15, 20+25) = (15, 45) with '#ff00ff'
        // (proving its 4 extra restore() calls did NOT pop the caller's translate(15, 25)!).
        assertPixel(18, 48, [255, 0, 255, 255], ctx: "g", "Unbalanced restore() in list must not pop caller transform")

        // Outer path built BEFORE beginDrawList() must still fill at (15, 25) with current '#ff0000'!
        js("g.fill();")
        assertPixel(18, 28, [255, 0, 0, 255], ctx: "g", "Caller path must survive both recording and replay")

        // Pop the two outer saves and verify outer stack frames were never overwritten.
        js("g.restore();")
        XCTAssertEqual(js("g.fillStyle").toString(), "#112233")
        js("g.restore();")
        XCTAssertEqual(js("g.fillStyle").toString(), "#00ff00")

        // Also verify main IOSurface canvas stays clean during recording and zero-copy swappable after unbalanced replay.
        js("""
        var mainCtx = CouchKit.canvas.getContext('2d');
        mainCtx.fillStyle = '#102030';
        mainCtx.fillRect(0, 0, 1280, 720);
        """)
        XCTAssertNotNil(engine.presentMainDrawable())
        XCTAssertNil(engine.presentMainDrawable())

        js("""
        mainCtx.beginDrawList();
        mainCtx.save();
        mainCtx.fillStyle = '#4080c0';
        mainCtx.fillRect(10, 10, 50, 50);
        var mainList = mainCtx.endDrawList();
        """)
        XCTAssertNil(engine.presentMainDrawable(), "Recording on main canvas must not mark frame dirty")

        js("mainCtx.drawList(mainList);")
        let presented = try XCTUnwrap(engine.presentMainDrawable())
        XCTAssertEqual(CFGetTypeID(presented as CFTypeRef), IOSurfaceGetTypeID())
        XCTAssertEqual(engine.frameTiming().surfaceFallbackCount, 0, "Unbalanced save inside list must not block zero-copy swap")
    }

    // MARK: - Offset Replay & Caller Composition

    func testOffsetReplayAndCallerTransformClipAlphaComposition() {
        makeCanvas("g", 160, 140)

        js("""
        g.beginDrawList();
        g.fillStyle = '#ff0000';
        g.fillRect(10, 15, 20, 20);
        g.globalAlpha = 0.5;
        g.fillStyle = '#00ff00';
        g.fillRect(40, 15, 20, 20);
        // resetTransform / setTransform inside list should stay relative to replay origin + caller CTM!
        g.translate(999, 999);
        g.resetTransform();
        g.globalAlpha = 1.0;
        g.fillStyle = '#0000ff';
        g.fillRect(70, 15, 10, 10);
        var panel = g.endDrawList();

        // 1. Simple offset replay (dx = 40, dy = 25)
        g.drawList(panel, 40, 25);
        """)

        assertPixel(15, 20, [0, 0, 0, 0], ctx: "g", "Unshifted origin stays empty")
        assertPixel(55, 45, [255, 0, 0, 255], ctx: "g", "Red rect shifted to (50, 40)")
        assertPixel(85, 45, [0, 255, 0, 128], tolerance: 2, ctx: "g", "Green 50% alpha rect shifted to (80, 40)")
        assertPixel(115, 45, [0, 0, 255, 255], ctx: "g", "resetTransform rect stays relative to (40, 25)")

        // 2. Caller scale(2, 2) + caller globalAlpha(0.5) + caller clip rect
        js("""
        g.clearRect(0, 0, 160, 140);
        g.save();
        g.beginPath();
        g.rect(0, 0, 130, 140); // clips away the blue rect at x >= 160
        g.clip();
        g.globalAlpha = 0.5;
        g.scale(2, 2);
        g.drawList(panel, 10, 5); // list origin at device (20, 10), scaled 2x
        g.restore();
        """)

        // Red rect: list (10, 15) + offset (10, 5) = (20, 20) * 2 = device (40, 40), alpha = 0.5 * 1.0 = 0.5 (~128)
        assertPixel(45, 45, [255, 0, 0, 128], tolerance: 2, ctx: "g")
        // Green rect: list (40, 15) + offset (10, 5) = (50, 20) * 2 = device (100, 40), alpha = 0.5 * 0.5 = 0.25 (~64)
        assertPixel(105, 45, [0, 255, 0, 64], tolerance: 3, ctx: "g")
        // Blue rect: list (70, 15) + offset (10, 5) = (80, 20) * 2 = device (160, 40) -> clipped out by rect(0,0,130,140),
        // and let's also check x=135 is empty if drawn near clip edge:
        js("""
        g.save();
        g.beginPath();
        g.rect(0, 0, 50, 140);
        g.clip();
        g.clearRect(0, 0, 160, 140);
        g.drawList(panel, 35, 0); // red rect spans x=45..65, clipped at x=50
        g.restore();
        """)
        assertPixel(47, 20, [255, 0, 0, 255], ctx: "g", "Inside caller clip")
        assertPixel(55, 20, [0, 0, 0, 0], ctx: "g", "Outside caller clip")
    }

    // MARK: - Edge Cases, Caps, Lifecycle, Exclusions & Telemetry

    func testEmptyNestedInvalidArgsDisposeAndGenerationInvalidation() {
        makeCanvas("g", 40, 40)

        // endDrawList() when not recording -> null
        XCTAssertTrue(js("g.endDrawList() === null").toBool())

        // Empty recording -> null
        XCTAssertTrue(js("g.beginDrawList(); g.endDrawList() === null").toBool())

        // Nested beginDrawList() -> throws clear Error, and active recording can still end cleanly
        let nestedMsg = js("""
        (() => {
          g.beginDrawList();
          g.fillStyle = '#ff0000';
          g.fillRect(0, 0, 10, 10);
          var errMsg = '';
          try {
            g.beginDrawList();
          } catch (e) {
            errMsg = e.message;
          }
          var list = g.endDrawList();
          return errMsg + '|' + (list ? list.commandCount : -1);
        })()
        """).toString()
        XCTAssertEqual(nestedMsg, "beginDrawList: already recording on this context|2")

        // Invalid drawList target -> TypeError; non-finite dx/dy -> safe no-op
        XCTAssertEqual(
            js("(() => { try { g.drawList(null); return 'ok'; } catch (e) { return e.name; } })()").toString(),
            "TypeError"
        )

        // Idempotent dispose() + safe no-op replay after dispose
        js("""
        g.beginDrawList();
        g.fillStyle = '#00ff00';
        g.fillRect(0, 0, 20, 20);
        var disposable = g.endDrawList();
        """)
        XCTAssertFalse(js("disposable.disposed").toBool())
        js("disposable.dispose(); disposable.dispose();")
        XCTAssertTrue(js("disposable.disposed").toBool())
        js("g.drawList(disposable);")
        assertPixel(5, 5, [0, 0, 0, 0], ctx: "g", "Disposed list must be a no-op")

        // Engine generation invalidation makes existing live handles safe no-ops
        js("""
        g.beginDrawList();
        g.fillStyle = '#0000ff';
        g.fillRect(0, 0, 20, 20);
        var genList = g.endDrawList();
        """)
        engine.invalidateDrawLists()
        js("g.drawList(genList);")
        assertPixel(5, 5, [0, 0, 0, 0], ctx: "g", "Invalidated generation list must be a no-op")
    }

    func testCommandCapLiveListCapResizeAbortFreedImageAndV1Exclusions() {
        makeCanvas("g", 64, 64)

        // 1. Command cap (8192): recording 9000 commands truncates cleanly at 8192 without crashing.
        let cappedCount = js("""
        (() => {
          g.beginDrawList();
          for (var i = 0; i < 9000; i++) {
            g.fillRect(i & 31, (i >> 5) & 31, 1, 1);
          }
          var big = g.endDrawList();
          var c = big.commandCount;
          g.fillStyle = '#ff0000';
          g.drawList(big);
          big.dispose();
          return c;
        })()
        """).toInt32()
        XCTAssertEqual(Int(cappedCount), CouchDrawList.maxCommandsPerList)
        assertPixel(0, 0, [255, 0, 0, 255], ctx: "g")

        // 2. Live-list cap (64): 64 live lists succeed, 65th returns null, disposing one frees a slot.
        let capReport = js("""
        (() => {
          var lists = [];
          for (var i = 0; i < 64; i++) {
            g.beginDrawList();
            g.fillRect(0, 0, 1, 1);
            var l = g.endDrawList();
            if (l) lists.push(l);
          }
          g.beginDrawList();
          g.fillRect(0, 0, 1, 1);
          var overflow = g.endDrawList();

          lists[0].dispose();
          g.beginDrawList();
          g.fillRect(0, 0, 1, 1);
          var recovered = g.endDrawList();

          for (var j = 0; j < lists.length; j++) lists[j].dispose();
          if (recovered) recovered.dispose();
          return [lists.length, overflow === null ? 1 : 0, recovered !== null ? 1 : 0];
        })()
        """).toArray() as? [Int]
        XCTAssertEqual(capReport, [CouchDrawList.maxLiveDrawLists, 1, 1])

        // 3. Canvas resize during active recording aborts cleanly (both full resize and single-axis 0 resize).
        let resizeReport = js("""
        (() => {
          g.beginDrawList();
          g.fillRect(0, 0, 10, 10);
          gCanvas.width = 48;
          var afterFullResize = g.endDrawList();

          g.beginDrawList();
          g.beginPath();
          g.rect(0, 0, 5, 5);
          gCanvas.width = 0; // height is still 64, so only JS _resetForResize runs
          var afterZeroWidth = g.endDrawList();

          gCanvas.width = 64;
          gCanvas.height = 64;
          g.beginDrawList();
          g.fillStyle = '#00ff00';
          g.fillRect(4, 4, 8, 8);
          var fresh = g.endDrawList();
          var ok = fresh ? fresh.commandCount : 0;
          if (fresh) fresh.dispose();
          return [afterFullResize === null ? 1 : 0, afterZeroWidth === null ? 1 : 0, ok];
        })()
        """).toArray() as? [Int]
        XCTAssertEqual(resizeReport, [1, 1, 2])

        // 4. Freed & recycled offscreen drawImage source is safely skipped rather than crashing or drawing recycled pixels.
        js("""
        g.clearRect(0, 0, 64, 64);
        var tempSrc = document.createElement('canvas');
        tempSrc.width = 8; tempSrc.height = 8;
        var tctx = tempSrc.getContext('2d');
        tctx.fillStyle = '#00ff00';
        tctx.fillRect(0, 0, 8, 8);

        g.beginDrawList();
        g.drawImage(tempSrc, 10, 10);
        var spriteList = g.endDrawList();

        // Free tempSrc and allocate an unrelated red canvas (which recycles tempSrc's id from freeIds).
        tempSrc.width = 0; tempSrc.height = 0;
        var recycled = document.createElement('canvas');
        recycled.width = 8; recycled.height = 8;
        var rctx = recycled.getContext('2d');
        rctx.fillStyle = '#ff0000';
        rctx.fillRect(0, 0, 8, 8);

        g.drawList(spriteList);
        spriteList.dispose();
        """)
        assertPixel(12, 12, [0, 0, 0, 0], ctx: "g", "Freed/recycled source canvas must be skipped safely")

        // 5. v1 exclusions (gradient, pattern, shadow, filter, clip, putImageData, drawQR) fail safely without pixel mutation.
        js("""
        g.clearRect(0, 0, 64, 64);
        var patCanvas = document.createElement('canvas');
        patCanvas.width = 4; patCanvas.height = 4;
        patCanvas.getContext('2d').fillRect(0, 0, 4, 4);
        var pat = g.createPattern(patCanvas, 'repeat');
        var grad = g.createLinearGradient(0, 0, 32, 32);
        grad.addColorStop(0, '#ff0000');
        grad.addColorStop(1, '#0000ff');
        var imgData = g.createImageData(4, 4);
        imgData.data[0] = 255; imgData.data[3] = 255;

        g.beginDrawList();
        g.fillStyle = '#12ab34';
        g.fillStyle = grad;         // ignored; solid '#12ab34' stays active
        g.strokeStyle = pat;        // ignored
        g.shadowBlur = 12;          // ignored
        g.shadowColor = '#000000';  // ignored
        g.shadowOffsetX = 4;        // ignored
        g.shadowOffsetY = 4;        // ignored
        g.filter = 'blur(6px)';     // ignored
        g.beginPath();
        g.rect(0, 0, 4, 4);
        g.clip();                   // ignored
        g.putImageData(imgData, 0, 0); // ignored
        CouchKit.drawQR(g, 'https://couchkit.github.io', 0, 0, 32); // ignored
        g.fillRect(20, 20, 16, 16);
        var safeList = g.endDrawList();
        """)
        assertPixel(2, 2, [0, 0, 0, 0], ctx: "g", "putImageData/drawQR during recording must not touch pixels")
        assertPixel(24, 24, [0, 0, 0, 0], ctx: "g", "fillRect during recording must not touch pixels")

        js("g.drawList(safeList); safeList.dispose();")
        assertPixel(24, 24, [0x12, 0xAB, 0x34, 255], ctx: "g", "Valid solid command still replays cleanly outside ignored clip/filter")

        // 6. Frame timing telemetry (#675) counts drawList replay in rasterMs / avgRasterMs.
        engine.frameTimingEnabled = true
        engine.resetFrameTiming()
        js("""
        var main = CouchKit.canvas.getContext('2d');
        main.beginDrawList();
        main.fillStyle = '#1e293b';
        for (var k = 0; k < 40; k++) main.fillRect(k * 4, k * 4, 48, 32);
        var timedList = main.endDrawList();
        """)
        XCTAssertEqual(engine.frameTiming().rasterMs, 0.0, "Recording must not accrue rasterMs")
        js("main.drawList(timedList); timedList.dispose();")
        _ = engine.presentMainDrawable()
        XCTAssertGreaterThan(engine.frameTiming().rasterMs, 0.0, "drawList replay must accrue rasterMs")
        XCTAssertGreaterThan(engine.frameTiming().avgRasterMs, 0.0)
    }

    // MARK: - Unbatched Path Recording Fallback & .d.ts Parity

    func testUnbatchedDirectPathBindingsRecordIntoDrawList() {
        makeCanvas("g", 40, 40)
        js("""
        g.beginDrawList();
        g.fillStyle = '#ff8800';
        __CK_C_BEGIN_PATH(g._id);
        __CK_C_RECT(g._id, 6, 8, 14, 12);
        g.fill();
        var unbatched = g.endDrawList();
        g.drawList(unbatched);
        unbatched.dispose();
        """)
        assertPixel(10, 12, [255, 0x88, 0, 255], ctx: "g")
    }

    func testBundledTypeScriptDeclarationsIncludeDrawListAPI() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "couchkit.d", withExtension: "ts"))
        let dts = try String(contentsOf: url, encoding: .utf8)

        XCTAssertTrue(dts.contains("interface CouchDrawList {"))
        XCTAssertTrue(dts.contains("readonly commandCount: number;"))
        XCTAssertTrue(dts.contains("readonly disposed: boolean;"))
        XCTAssertTrue(dts.contains("dispose(): void;"))
        XCTAssertTrue(dts.contains("beginDrawList(): void;"))
        XCTAssertTrue(dts.contains("endDrawList(): CouchDrawList | null;"))
        XCTAssertTrue(dts.contains("drawList(list: CouchDrawList, dx?: number, dy?: number): void;"))
    }

    // MARK: - Adversarial Regressions (Zero-Axis Resize, Generation Alias, Path Overflow, Mid-Capture Invalidation, Browser Fallback)

    func testPositiveResizeUsesLiveImplicitImageDimensions() {
        makeCanvas("src", 10, 10)
        makeCanvas("g", 48, 24)
        js("""
        g.beginDrawList();
        g.drawImage(srcCanvas, 0, 0);
        g.drawImage(srcCanvas, 24, 0, 10, 10);
        g.drawImage(srcCanvas, 0, 0, 10, 10, 36, 0, 10, 10);
        var list = g.endDrawList();
        srcCanvas.width = 20; srcCanvas.height = 20;
        src.fillStyle = '#ff0000'; src.fillRect(10, 10, 10, 10);
        g.drawList(list);
        """)
        assertPixel(16, 16, [255, 0, 0, 255], ctx: "g")
        assertPixel(32, 8, [255, 0, 0, 255], ctx: "g")
        assertPixel(44, 8, [0, 0, 0, 0], ctx: "g")
    }

    func testZeroAxisResizeSynchronizesNativeStateAndInvalidatesSourceReplay() {
        makeCanvas("dst", 40, 40)
        js("""
        var src = document.createElement('canvas');
        src.width = 24; src.height = 24;
        var sctx = src.getContext('2d');
        sctx.fillStyle = '#ff0000';
        sctx.fillRect(0, 0, 24, 24);

        dst.beginDrawList();
        dst.drawImage(src, 4, 4);
        var srcList = dst.endDrawList();

        // Set transform + fillStyle, start recording, then zero only width.
        sctx.translate(3, 5);
        sctx.fillStyle = '#ff0000';
        sctx.beginDrawList();
        sctx.fillRect(0, 0, 10, 10);
        src.width = 0; // single-axis zero must sync native buffer, reset transform/style, and abort recording
        var afterZero = sctx.endDrawList();
        var tAfterZero = sctx.getTransform();
        var styleAfterZero = sctx.fillStyle;

        // Replaying old list must skip zero-width source.
        dst.clearRect(0, 0, 40, 40);
        dst.drawList(srcList);

        // Reviving src with new width should still have reset transform & black fillStyle, and old srcList must NOT draw it.
        src.width = 24;
        var tAfterRevive = sctx.getTransform();
        sctx.fillRect(0, 0, 24, 24); // black (reset fillStyle)
        dst.drawList(srcList);
        srcList.dispose();
        """)
        let checks = js("[afterZero === null ? 1 : 0, tAfterZero.e, tAfterZero.f, styleAfterZero === '#000000' ? 1 : 0, tAfterRevive.e, tAfterRevive.f]").toArray() as? [Int]
        XCTAssertEqual(checks, [1, 0, 0, 1, 0, 0])
        assertPixel(8, 8, [0, 0, 0, 0], ctx: "dst", "Zero-width and revived source must not replay stale pixels")
    }

    func testFreedCanvasRevivalAndReplacementNeverAliasOrAbortOtherRecorders() {
        makeCanvas("dst", 40, 40)
        js("""
        var c1 = document.createElement('canvas');
        c1.width = 12; c1.height = 12;
        var g1 = c1.getContext('2d');
        g1.fillStyle = '#00ff00';
        g1.fillRect(0, 0, 12, 12);

        dst.beginDrawList();
        dst.drawImage(c1, 2, 2);
        var oldList = dst.endDrawList();

        // Free c1 completely and revive it with blue pixels — oldList must skip the revived generation.
        c1.width = 0; c1.height = 0;
        c1.width = 12; c1.height = 12;
        g1.fillStyle = '#0000ff';
        g1.fillRect(0, 0, 12, 12);
        dst.clearRect(0, 0, 40, 40);
        dst.drawList(oldList);
        oldList.dispose();

        // Free c1 again, allocate c2 (which recycles c1's old native slot), start recording on c2,
        // then resize c1 — c1 must get a distinct id and MUST NOT abort c2's recorder or paint onto c2!
        c1.width = 0; c1.height = 0;
        var c2 = document.createElement('canvas');
        c2.width = 20; c2.height = 20;
        var g2 = c2.getContext('2d');
        g2.beginDrawList();
        g2.fillStyle = '#22cc88';
        g2.fillRect(2, 2, 10, 10);

        c1.width = 16; c1.height = 16;
        g1.fillStyle = '#ff0000';
        g1.fillRect(0, 0, 16, 16);

        // c2 must still be recording (pixels untouched) and endDrawList must return its recorded list.
        var c2List = g2.endDrawList();
        var c2LiveBeforeReplay = Array.from(g2.getImageData(4, 4, 1, 1).data);
        var c2Count = c2List ? c2List.commandCount : 0;
        if (c2List) { g2.drawList(c2List); c2List.dispose(); }
        var c2LiveAfterReplay = Array.from(g2.getImageData(4, 4, 1, 1).data);
        var distinctIds = c1._id !== c2._id ? 1 : 0;
        """)
        assertPixel(6, 6, [0, 0, 0, 0], ctx: "dst", "Revived canvas must not match old drawList generation")
        XCTAssertEqual(js("distinctIds").toInt32(), 1)
        XCTAssertEqual(js("c2LiveBeforeReplay").toArray() as? [Int], [0, 0, 0, 0])
        XCTAssertEqual(js("c2Count").toInt32(), 2)
        XCTAssertEqual(js("c2LiveAfterReplay").toArray() as? [Int], [0x22, 0xCC, 0x88, 255])
    }

    func testImageBitmapIsARuntimeSourceAndCloseRevokesLiveAndRecordedDraws() {
        makeCanvas("src", 4, 4)
        makeCanvas("dst", 8, 8)
        js("""
        src.fillStyle = '#00ff00'; src.fillRect(0, 0, 4, 4);
        var bmp = null; createImageBitmap(srcCanvas).then(b => { bmp = b; });
        """)
        XCTAssertTrue(js("bmp instanceof ImageBitmap").toBool(), "createImageBitmap settles in the same turn")
        js("dst.drawImage(bmp, 0, 0);")
        assertPixel(1, 1, [0, 255, 0, 255], ctx: "dst", "live bitmap draw")
        XCTAssertTrue(js("dst.createPattern(bmp, 'repeat') !== null").toBool(), "bitmap pattern")
        js("dst.clearRect(0, 0, 8, 8); dst.beginDrawList(); dst.drawImage(bmp, 4, 0); var kept = dst.endDrawList();")
        XCTAssertTrue(js("kept !== null").toBool(), "recording a bitmap draw")
        js("dst.drawList(kept);")
        assertPixel(5, 1, [0, 255, 0, 255], ctx: "dst", "recorded bitmap draw")
        js("""
        dst.clearRect(0, 0, 8, 8);
        dst.beginDrawList(); dst.drawImage(bmp, 0, 4, 4, 4); var closedLater = dst.endDrawList();
        var bitmapId = bmp._id;
        bmp.close();
        var reuse = document.createElement('canvas'); reuse.width = 4; reuse.height = 4;
        var reuseCtx = reuse.getContext('2d'); reuseCtx.fillStyle = '#ff0000'; reuseCtx.fillRect(0, 0, 4, 4);
        dst.drawList(closedLater); dst.drawList(kept);
        """)
        XCTAssertTrue(js("reuse._id === bitmapId").toBool(), "the native canvas id is recycled")
        XCTAssertTrue(allBytes("dst", 8, 8).allSatisfy { $0 == 0 }, "a bitmap closed before replay draws nothing")
        js("dst.drawImage(bmp, 0, 0); dst.drawImage(bmp, 0, 0, 4, 4); dst.drawImage(bmp, 0, 0, 4, 4, 0, 0, 4, 4);")
        XCTAssertTrue(allBytes("dst", 8, 8).allSatisfy { $0 == 0 }, "a closed bitmap draws nothing live")
        XCTAssertTrue(js("dst.createPattern(bmp, 'repeat') === null").toBool(), "closed bitmap pattern")
        XCTAssertEqual(js("bmp._id + ',' + bmp.width + ',' + bmp.height").toString(), "0,0,0")
    }

    func testLivePath2DReadsRoundRectRadiiWhenUsed() {
        makeCanvas("dst", 48, 48)
        js("""
        var radii = [1], path = new Path2D();
        path.roundRect(0, 0, 40, 40, radii);
        radii[0] = 15;
        dst.fillStyle = '#ff0000';
        dst.fill(path);
        """)
        assertPixel(1, 1, [0, 0, 0, 0], ctx: "dst", "the corner uses the radius current at fill time")
        assertPixel(20, 20, [255, 0, 0, 255], ctx: "dst")
    }

    func testEvictedImageCannotAliasRecycledCanvas() {
        makeCanvas("g", 8, 8)
        makeCanvas("source", 2, 2)
        js("""
        source.fillRect(0, 0, 2, 2);
        const url = sourceCanvas.toDataURL();
        const old = Object.freeze(CouchKit.loadImage(url));
        const oldID = old._id;
        const copy = { ...old };
        const alias = new Image();
        alias.src = url;
        g.beginDrawList();
        g.drawImage(old, 0, 0);
        const before = g.endDrawList();
        // Distinct, valid PNG data URLs with the same pixels.
        for (let i = 0; i < 64; i++) {
          source.fillStyle = 'rgb(' + i + ', 0, 255)';
          source.fillRect(0, 0, 2, 2);
          if (!CouchKit.loadImage(sourceCanvas.toDataURL())) throw Error('image load ' + i);
        }
        """)
        makeCanvas("replacement", 2, 2)
        XCTAssertTrue(js("replacementCanvas._id === oldID").toBool())
        js("""
        replacement.fillRect(0, 0, 2, 2);
        g.drawList(before);
        g.drawImage(copy, 0, 0);
        g.drawImage(old, 2, 0);
        g.drawImage(alias, 4, 0);
        g.beginDrawList();
        g.drawImage(copy, 4, 2);
        g.drawImage(old, 0, 2);
        g.drawImage(alias, 2, 2);
        const after = g.endDrawList();
        if (after) g.drawList(after);
        """)
        XCTAssertTrue(js("after === null && !old._id && !alias.__imgId").toBool())
        XCTAssertTrue(js("g.createPattern(copy, 'repeat') === null && g.createPattern(old, 'repeat') === null && g.createPattern(alias, 'repeat') === null").toBool())
        XCTAssertEqual(allBytes("g", 8, 8), Array(repeating: 0, count: 8 * 8 * 4))

        // Recording rejects an object coordinate before its conversion could evict the source.
        js("""
        const again = CouchKit.loadImage(url);
        let evicted = false, rejected = false;
        g.beginDrawList();
        try {
          g.drawImage(again, { valueOf() { evicted = true; return 0; } }, 0);
        } catch (e) {
          rejected = e instanceof TypeError;
        }
        """)
        XCTAssertTrue(js("g.endDrawList() === null && rejected && !evicted").toBool())
    }

    func testFontChargeMatchesResolvedFamilyAtPayloadLimit() {
        makeCanvas("g", 8, 8)
        js("""
        function fontEdge(font) {
          g.beginDrawList();
          g.fillText('x'.repeat(262136), -100, -100);
          g.font = font;
          g.fillRect(0, 0, 2, 2);
          const list = g.endDrawList();
          g.drawList(list);
          return [g._payloadLeft, list.commandCount];
        }
        """)
        XCTAssertEqual(js("fontEdge('caption')").toArray() as? [Int], [-1, 1])
        assertPixel(0, 0, [0, 0, 0, 0], ctx: "g")
        XCTAssertEqual(js("fontEdge('bold 16px ABCDEFGH')").toArray() as? [Int], [0, 3])
        assertPixel(0, 0, [0, 0, 0, 255], ctx: "g")
    }

    func testLegacyNoneDoesNotChargePayload() {
        makeCanvas("g", 8, 8)
        js("""
        g.fillStyle = 'rgb(none 0 255)';
        g.beginDrawList();
        g.fillText('x'.repeat(262144), -100, -100);
        g.fillStyle = 'rgb(none,0,0)';
        g.strokeStyle = 'rgba(0,0,0,none)';
        g.fillStyle = 'hsl(none,50%,50%)';
        g.strokeStyle = 'hsla(0,50%,50%,none)';
        g.fillRect(0, 0, 2, 2);
        """)
        XCTAssertEqual(js("g._payloadLeft").toInt32(), 0)
        XCTAssertEqual(js("g.endDrawList().commandCount").toInt32(), 2)
        XCTAssertEqual(js("g.fillStyle").toString(), "#0000ff")
    }

    func testAggregatePayloadOverflowStopsBeforeRejectedCommand() {
        let rec = CouchDrawListRecorder(initialState: CouchBitmapCanvas.GState())
        rec.recordLineDash(Array(repeating: 1, count: CouchDrawList.maxPayloadBytes / 8 - 2))
        rec.recordFillText("12345678", x: 0, y: 0, maxWidth: -1)
        XCTAssertFalse(rec.overflowed)
        rec.recordStrokeText("x", x: 0, y: 0, maxWidth: -1)
        rec.recordSave()
        XCTAssertTrue(rec.overflowed)
        XCTAssertEqual(rec.commands.count, 2)

        makeCanvas("g", 8, 8)
        js("""
        g.beginDrawList();
        g.fillRect(0, 0, 2, 2);
        g.fillText('x'.repeat(8), 0, 0);
        g.fillText('x'.repeat(262136), -100, -100);
        g.fillText('x'.repeat(8), -100, -100);
        g.save(); g.fillRect(4, 4, 2, 2);
        """)
        XCTAssertEqual(js("g._stack.length").toInt32(), 0)
        XCTAssertEqual(js("g.endDrawList().commandCount").toInt32(), 3)
        XCTAssertTrue(js("g.beginDrawList(); g.strokeText('x'.repeat(262145),0,0); g.fillRect(1,1,1,1); g.endDrawList() === null").toBool())
    }

    func testRecordedStrokesUseCallerDashAndRejectSetLineDash() {
        makeCanvas("g", 40, 16)
        makeCanvas("expected", 40, 16)
        js("""
        function line(c, y) {
          c.beginPath(); c.moveTo(0, y); c.lineTo(40, y); c.stroke();
        }
        g.beginDrawList(); g.lineDashOffset = 3; line(g, 4);
        var offsetOnly = g.endDrawList();
        g.beginDrawList();
        let message = '';
        try { g.setLineDash([4, 4]); } catch (e) { message = e instanceof TypeError ? e.message : 'wrong error'; }
        if (message !== 'setLineDash: not allowed while recording a draw list; set the dash on the context that plays the list') throw Error(message);
        line(g, 12);
        var patternOnly = g.endDrawList();
        g.setLineDash([4, 4]); g.drawList(offsetOnly);
        g.lineDashOffset = 3; g.drawList(patternOnly);
        expected.setLineDash([4, 4]); expected.lineDashOffset = 3;
        line(expected, 4); line(expected, 12);
        """)
        let reference = allBytes("expected", 40, 16)
        XCTAssertTrue(reference.contains { $0 != 0 })
        XCTAssertEqual(allBytes("g", 40, 16), reference)
    }

    func testRecordingSnapshotsKeepOnlyPrimitiveEnumValues() {
        makeCanvas("g", 8, 8)
        js("""
        const enums = {
          globalCompositeOperation: 'copy', textAlign: 'center', textBaseline: 'middle',
          lineCap: 'round', lineJoin: 'bevel', fontVariantNumeric: 'tabular-nums'
        };
        g.beginDrawList();
        for (let i = 0; i < 8; ++i) {
          const data = new Uint8Array(1048576);
          for (const [key, value] of Object.entries(enums)) {
            let calls = 0;
            try {
              g[key] = { data, toString() { ++calls; return value; } };
              throw Error(key + ' accepted an object while recording');
            } catch (e) {
              if (!(e instanceof TypeError) || calls !== 0) throw e;
            }
            g[key] = value;
            if (g[key] !== value) throw Error(key + ' rejected its primitive value');
          }
          g.save();
        }
        for (const snap of g._stack) {
          for (const [key, value] of Object.entries(enums)) {
            if (snap['_' + key] !== value) throw Error('retained object for ' + key);
          }
        }
        """)
        XCTAssertEqual(js("g._stack.length").toInt32(), 8)
        XCTAssertEqual(js("g._payloadLeft").toInt32(), Int32(CouchDrawList.maxPayloadBytes))
        js("g.endDrawList()")
        XCTAssertEqual(js("g.lineCap").toString(), "butt")
    }

    func testRejectedAndOversizedColorKeysStayOutOfCache() {
        makeCanvas("g", 8, 8)
        js("""
        const oversized = 'red' + ' '.repeat(1048576);
        const rejected = 'blue   ';
        g.beginDrawList();
        g.fillRect(0, 0, 1, 1);
        g.fillStyle = oversized;
        g.fillRect(1, 1, 1, 1);
        if (g.endDrawList().commandCount !== 1) throw Error('color overflow');
        g.beginDrawList();
        g.fillText('x'.repeat(262144), -100, -100);
        g.strokeStyle = rejected;
        if (g.endDrawList().commandCount !== 1) throw Error('dash overflow');

        // A cache miss normalizes the input. Probe misses without relying on GC timing.
        const trim = String.prototype.trim;
        let misses = 0;
        String.prototype.trim = function () { ++misses; return trim.call(this); };
        try {
          g.fillStyle = oversized;
          g.fillStyle = oversized;
          g.strokeStyle = rejected;
          g.strokeStyle = rejected;
        } finally {
          String.prototype.trim = trim;
        }
        if (misses !== 3) throw Error('expected two oversized misses and one short miss, got ' + misses);
        """)
        XCTAssertEqual(js("g.fillStyle").toString(), "#ff0000")
        XCTAssertEqual(js("g.strokeStyle").toString(), "#0000ff")
    }

    func testMalformedColorPercentagesDoNotConsumeDrawListPayload() {
        makeCanvas("g", 8, 8)
        js("""
        g.fillStyle = 'rgb(100% 0 0)';
        if (g.fillStyle !== '#ff0000') throw Error('modern mixed units');
        g.fillStyle = 'rgba(0, 0, 255, 100%)';
        if (g.fillStyle !== '#0000ff') throw Error('independent alpha units');
        g.fillStyle = 'rgb(.5e2%, 0%, +1e2%)';
        g.beginDrawList();
        g.fillText('x'.repeat(262144), -100, -100);
        g.fillStyle = 'rgb(1.2.3%, 20%, 30%)';
        g.strokeStyle = 'hsl(0 50% 50% / 2.%)';
        g.fillStyle = 'rgb(100%,0,0)';
        g.strokeStyle = 'rgba(0,0%,0,0.4)';
        g.fillRect(0, 0, 1, 1);
        """)
        XCTAssertEqual(js("g.fillStyle").toString(), "#8000ff")
        XCTAssertEqual(js("g.strokeStyle").toString(), "#000000")
        XCTAssertEqual(js("g._payloadLeft").toInt32(), 0)
        XCTAssertEqual(js("g.endDrawList().commandCount").toInt32(), 2)
    }

    func testRecordingSaveStackStopsAtAcceptedCommandsAndRestoresOuterStack() {
        makeCanvas("g", 8, 8)
        js("""
        g.lineWidth = 3;
        g.save();
        g.lineWidth = 5;
        g.beginDrawList();
        g.lineWidth = 7;
        for (let i = 0; i < 20000; ++i) g.save();
        """)
        XCTAssertEqual(Int(js("g._stack.length").toInt32()), CouchDrawList.maxCommandsPerList - 1)
        XCTAssertEqual(Int(js("g.endDrawList().commandCount").toInt32()), CouchDrawList.maxCommandsPerList)
        XCTAssertEqual(js("g.lineWidth").toInt32(), 5)
        XCTAssertEqual(js("g.restore(); g.lineWidth").toInt32(), 3)
    }

    func testPathWordBudgetOverflowStopsRecordingAtomicallyWithoutStaleFill() {
        makeCanvas("g", 40, 40)
        js("""
        g.beginDrawList();
        // Record one red rectangle first.
        g.fillStyle = '#ff0000';
        g.beginPath();
        g.rect(4, 4, 12, 12);
        g.fill();

        // Exhaust the 65,536 path-word budget (each lineTo is 3 words: [op, x, y]).
        g.beginPath();
        g.moveTo(0, 0);
        for (var i = 0; i < 22000; i++) {
          g.lineTo(1, 1);
        }
        // Now attempt to draw a blue rectangle at (20, 20); because path recording overflowed,
        // subsequent fillStyle/fill must be ignored rather than repainting the previous red rect blue!
        g.fillStyle = '#0000ff';
        g.beginPath();
        g.rect(20, 20, 12, 12);
        g.fill();
        var list = g.endDrawList();
        g.drawList(list);
        if (list) list.dispose();
        """)
        assertPixel(8, 8, [255, 0, 0, 255], ctx: "g", "Overflowed path budget must not allow subsequent fill to repaint previous red rect blue")
        assertPixel(24, 24, [0, 0, 0, 0], ctx: "g", "Commands after path budget overflow must be dropped atomically")
    }

    func testInvalidateDrawListsMidCaptureStaysDiscardOnlyAndReturnsNull() {
        makeCanvas("g", 40, 40)
        js("""
        g.fillStyle = '#112233';
        g.beginDrawList();
        g.fillStyle = '#ff0000';
        g.fillRect(0, 0, 20, 20);
        """)
        engine.invalidateDrawLists()
        let result = js("""
        (function() {
          // Subsequent calls after mid-capture invalidation must NOT paint live or mutate outer state.
          g.fillStyle = '#00ff00';
          g.fillRect(20, 20, 20, 20);
          var list = g.endDrawList();
          var styleAfter = g.fillStyle;
          // Hit testing during capture must also return false without leaking path commands.
          g.beginDrawList();
          var p = new Path2D();
          p.rect(0, 0, 40, 40);
          var hitDuring = g.isPointInPath(p, 5, 5) || g.isPointInStroke(p, 0, 0);
          var emptyAfterHit = g.endDrawList();
          return [list === null ? 1 : 0, styleAfter === '#112233' ? 1 : 0, hitDuring ? 1 : 0, emptyAfterHit === null ? 1 : 0];
        })()
        """).toArray() as? [Int]
        XCTAssertEqual(result, [1, 1, 0, 1])
        assertPixel(5, 5, [0, 0, 0, 0], ctx: "g", "Invalidated capture must not paint earlier rect")
        assertPixel(25, 25, [0, 0, 0, 0], ctx: "g", "Invalidated capture must not paint post-invalidation rect live")
    }

    func testWebPlayEmbedsVerbatimCanvasRuntime() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func block(_ file: String) throws -> Data {
            let data = try Data(contentsOf: root.appendingPathComponent(file))
            let begin = Data("  // BEGIN CouchKit shared Canvas2D".utf8)
            let end = Data("  // END CouchKit shared Canvas2D".utf8)
            let first = try XCTUnwrap(data.range(of: begin))
            let last = try XCTUnwrap(data.range(of: end))
            XCTAssertNil(data.range(of: begin, in: first.upperBound..<data.endIndex))
            XCTAssertNil(data.range(of: end, in: last.upperBound..<data.endIndex))
            return try XCTUnwrap(first.upperBound < last.lowerBound ? data[first.lowerBound..<last.upperBound] : nil)
        }
        XCTAssertEqual(try block("Sources/CouchKit/Resources/couchkit-shim.js"), try block("Examples/web-play.html"),
                       "Resync by copying the complete BEGIN through END CouchKit shared Canvas2D block from couchkit-shim.js into web-play.html.")
    }

    /// Runs all 44 browser CouchDrawList fallback checks against Examples/web-play.html in a single
    /// batched Node invocation (each case still executes in an isolated VM context).
    func testBrowserFallbackSuite() throws {
        #if os(macOS)
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let scriptPath = repoRoot.appendingPathComponent("Tests/DrawListBrowserFallback.cjs").path

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.currentDirectoryURL = repoRoot
        proc.arguments = ["node", "--expose-gc", scriptPath]
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()

        // Drain stdout and stderr concurrently to avoid pipe buffer deadlocks.
        var outData = Data()
        var errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        proc.waitUntilExit()
        group.wait()

        let stdout = String(data: outData, encoding: .utf8) ?? ""
        let stderr = String(data: errData, encoding: .utf8) ?? ""
        XCTAssertEqual(proc.terminationStatus, 0, "Browser fallback suite failed:\n\(stderr)\n\(stdout)")
        XCTAssertTrue(stdout.contains("BROWSER_FALLBACK_OK 44/44"), "Unexpected browser fallback output:\n\(stdout)\n\(stderr)")
        #else
        throw XCTSkip("web-play browser fallback checks run under node on macOS only")
        #endif
    }

    func testFractionalDrawListIdsDoNotReplayOrRelease() {
        makeCanvas("g", 16, 16)
        js("""
        g.beginDrawList();
        g.fillStyle = '#00ff00';
        g.fillRect(0, 0, 8, 8);
        var list = g.endDrawList();
        __CK_C_DRAW_LIST_PLAY(g._id, 1.5, 0, 0);
        __CK_C_DRAW_LIST_RELEASE(1.5);
        """)
        XCTAssertEqual(px(2, 2, "g"), [0, 0, 0, 0], "fractional PLAY id must not replay list 1")
        js("g.drawList(list);")
        XCTAssertEqual(px(2, 2, "g"), [0, 255, 0, 255], "fractional RELEASE id must not release list 1")
    }

    func testSlowDrawImageRevalidatesRecycledSource() {
        makeCanvas("dst", 16, 16)
        makeCanvas("src", 8, 8)
        js("""
        src.fillStyle = '#00ff00'; src.fillRect(0, 0, 8, 8);
        var replacement;
        Object.defineProperty(srcCanvas, 'width', {
          configurable: true,
          get: function () {
            delete srcCanvas.width;
            srcCanvas.width = 0; srcCanvas.height = 0;
            replacement = document.createElement('canvas');
            replacement.width = 8; replacement.height = 8;
            var rc = replacement.getContext('2d');
            rc.fillStyle = '#ff0000'; rc.fillRect(0, 0, 8, 8);
            dst.beginDrawList();
            return 8;
          }
        });
        dst.drawImage(srcCanvas, { valueOf: function () { return 0; } }, 0);
        var list = dst.endDrawList();
        if (list) dst.drawList(list);
        """)
        XCTAssertEqual(px(2, 2, "dst"), [0, 0, 0, 0], "replacement pixels must never appear from recycled source id")
    }

    func testLiveFillRectPreparesGradientBeforeConvertingArgs() {
        makeCanvas("g", 16, 16)
        js("""
        var grad = g.createLinearGradient(0, 0, 16, 0);
        grad.addColorStop(0, '#ff0000');
        g.fillStyle = grad;
        grad.addColorStop(1, '#00ff00');
        g.fillRect({ valueOf: function () { grad.addColorStop(1, '#0000ff'); return 0; } }, 0, 16, 16);
        """)
        let p = px(15, 8, "g")
        XCTAssertGreaterThan(p[1], 200, "live fillRect must sync gradient before valueOf() mutates stops (expected green, got \(p))")
        XCTAssertLessThan(p[2], 50, "stop added inside valueOf() must not apply to the already-prepared fillRect (got \(p))")
    }

    func testExplicitImageDimensionsMatchDirectAndRecordedDrawImage() {
        makeCanvas("direct", 16, 16)
        makeCanvas("recorded", 16, 16)
        makeCanvas("maker", 8, 8)
        js("""
        maker.fillStyle = '#ff0000'; maker.fillRect(0, 0, 8, 8);
        maker.fillStyle = '#00ff00'; maker.fillRect(0, 0, 1, 1);
        var url = makerCanvas.toDataURL('image/png');
        var img = new Image(1, 1);
        img.src = url;
        direct.drawImage(img, 2, 2);
        recorded.beginDrawList();
        recorded.drawImage(img, 2, 2);
        var list = recorded.endDrawList();
        recorded.drawList(list);
        """)
        XCTAssertEqual(allBytes("recorded", 16, 16), allBytes("direct", 16, 16),
                       "3-arg drawImage with explicit Image(1,1) dimensions must match direct drawing pixel-for-pixel")
    }

    func testOverflowedRecorderPreservesGettersAndNegativeRoundRectInPath2DLeavesNoCommands() throws {
        makeCanvas("g", 16, 16)
        let nativeRes = js("""
        (function () {
          g.beginDrawList();
          for (var i = 0; i < 8192; i++) g.fillRect(0, 0, 1, 1);
          var leftBefore = g._payloadLeft;
          var alphaBefore = g.globalAlpha;
          var fillBefore = g.fillStyle;
          g.globalAlpha = 0.25;
          g.fillStyle = '#ff0000';
          var kept = (g.globalAlpha === alphaBefore) && (g.fillStyle === fillBefore) && (g._payloadLeft === leftBefore);
          var list = g.endDrawList();

          g.beginDrawList();
          var p = new Path2D();
          p.rect(0, 0, 4, 4);
          p.roundRect(0, 0, 4, 4, -1);
          var threw = false;
          try { g.fill(p); } catch (e) { threw = e instanceof RangeError; }
          var badList = g.endDrawList();

          // Rejected restore at command cap must preserve alpha and depth.
          g.beginDrawList();
          g.save();
          g.globalAlpha = 0.25;
          for (var j = 0; j < 8190; j++) g.fillRect(0, 0, 1, 1);
          g.restore();
          var restoreKept = (g.globalAlpha === 0.25) && (g._depth === 1);
          var restoreList = g.endDrawList();

          // Explicit path that cannot fit remaining capacity must be rejected atomically (no partial stash).
          g.beginDrawList();
          for (var k = 0; k < 8191; k++) g.fillRect(0, 0, 1, 1);
          var p2 = new Path2D(); p2.rect(0, 0, 4, 4);
          g.fill(p2);
          var atomicList = g.endDrawList();
          return [kept, list ? list.commandCount : -1, threw, badList === null,
            restoreKept, restoreList ? restoreList.commandCount : -1,
            atomicList ? atomicList.commandCount : -1].join('|');
        })()
        """).toString()
        XCTAssertEqual(nativeRes, "true|8192|true|true|true|8192|8191")
    }

    func testTransformedAddPathRestoresStackWhenChildBeginsRecording() {
        makeCanvas("g", 16, 16)
        let nativeRes = js("""
        (function () {
          var child = new Path2D();
          child.moveTo({ valueOf: function () { g.beginDrawList(); return 0; } }, 0);
          var parent = new Path2D();
          parent.addPath(child, { e: 7 });
          var threw = false;
          try { g.fill(parent); } catch (e) { threw = e instanceof TypeError; }
          var m = g.getTransform();
          return [threw, g._depth, m.e].join('|');
        })()
        """).toString()
        XCTAssertEqual(nativeRes, "true|0|0")
    }

    // MARK: - Review Bar: Recorder State, Reentrancy, Native Bounds, Fuzzing, Replay Pixels

    /// V3: a command the recorder rejects (here, past the command cap) changes none of its shadow state.
    func testRecorderShadowStateChangesOnlyWhenACommandIsAccepted() {
        makeCanvas("g", 16, 16)
        let result = js("""
        (() => {
          g.font = '10px sans-serif';
          g.beginDrawList();
          for (let i = 0; i < \(CouchDrawList.maxCommandsPerList); i++) g.fillRect(0, 0, 1, 1);
          g.translate(7, 0);
          g.scale(2, 3);
          g.rotate(1);
          g.transform(1, 0, 0, 1, 5, 5);
          g.setTransform(2, 0, 0, 2, 9, 9);
          g.save(); g.translate(4, 4); g.restore();
          const t = g.getTransform();
          const list = g.endDrawList();
          const n = list.commandCount;
          list.dispose();
          return [t.a, t.b, t.c, t.d, t.e, t.f, n].join();
        })()
        """).toString()
        XCTAssertEqual(result, "1,0,0,1,0,0,\(CouchDrawList.maxCommandsPerList)")
        let shadow = CouchDrawListRecorder(initialState: CouchBitmapCanvas.GState())
        for _ in 0..<CouchDrawList.maxCommandsPerList { shadow.recordFillRect(x: 0, y: 0, w: 1, h: 1) }
        let before = shadow.state
        shadow.recordTranslate(x: 7, y: 0)
        shadow.recordGlobalAlpha(0.25)
        shadow.recordLineWidth(9)
        shadow.recordFillStyle(r: 1, g: 2, b: 3, a: 4)
        shadow.recordFont(family: "Menlo", size: 40, weight: 700, italic: true)
        shadow.recordTabularNums(true)
        shadow.recordTextAlign(2)
        shadow.recordSave()
        shadow.recordRestore()
        XCTAssertEqual(shadow.state.ctm, before.ctm)
        XCTAssertEqual(shadow.state.alpha, before.alpha)
        XCTAssertEqual(shadow.state.lineWidth, before.lineWidth)
        XCTAssertEqual(shadow.state.fillA, before.fillA)
        XCTAssertEqual(shadow.state.fontFamily, before.fontFamily)
        XCTAssertEqual(shadow.state.tabularNums, before.tabularNums)
        XCTAssertEqual(shadow.state.textAlign, before.textAlign)
        XCTAssertEqual(shadow.commands.count, CouchDrawList.maxCommandsPerList)
    }

    /// V3 and V5: a recording begun inside a live call's conversion takes the rest of the call or nothing.
    /// A conversion that throws leaves no partial command and no payload charge, and reentrant calls leave the
    /// live state, its native stack and recorder ownership intact.
    func testReentrantConversionsKeepRecorderOwnershipAndLiveState() {
        makeCanvas("g", 16, 16)
        makeCanvas("h", 16, 16)
        let result = js("""
        (() => {
          const out = [];
          const full = g._payloadLeft;
          const left = () => g._recordingDrawList ? g._payloadLeft : null;
          const end = c => { const l = c.endDrawList(); const n = l ? l.commandCount : 0; if (l) l.dispose(); return n; };
          g.fillStyle = '#123456';
          g.save();
          // 1. begin, then a conversion throws: the recording is open and empty.
          try { g.fillRect({ valueOf() { g.beginDrawList(); throw new Error('boom'); } }, 0, 4, 4); } catch (e) { out.push(e.message); }
          out.push(g._recordingDrawList, left() === g._payloadLeft && g._payloadLeft === 512 * 1024, end(g));
          // 2. begin inside fillText's conversion, a later conversion throws: no text, no charge.
          try { g.fillText('hello', { valueOf() { g.beginDrawList(); return 1; } }, { valueOf() { throw new Error('late'); } }); } catch (e) { out.push(e.message); }
          out.push(g._payloadLeft === 512 * 1024, end(g));
          // 3. begin inside translate's conversion: the translate is recorded, not drawn live.
          g.translate({ valueOf() { g.beginDrawList(); return 3; } }, 4);
          out.push(end(g), g.getTransform().e);
          // 4. a conversion that records on another context and draws a list on this one.
          g.beginDrawList(); g.fillRect(0, 0, 2, 2); const list = g.endDrawList();
          g.fillRect({ valueOf() { h.beginDrawList(); h.fillRect(0, 0, 1, 1); g.drawList(list); return 8; } }, 8, 2, 2);
          out.push(end(h));
          // 5. begin while this context draws a live Path2D is refused; the current path survives.
          g.beginPath(); g.rect(10, 10, 4, 4);
          const p = new Path2D(); p.rect(0, 0, { valueOf() { g.beginDrawList(); return 2; } }, 2);
          try { g.fill(p); } catch (e) { out.push(e.name); }
          out.push(g._recordingDrawList, g.isPointInPath(12, 12), g.isPointInPath(1, 1));
          // 6. end inside a conversion on the recording context: the rest of the call is live.
          g.beginDrawList();
          g.fillStyle = '#00ff00';
          h.fillRect({ valueOf() { g.endDrawList()?.dispose(); return 14; } }, 14, 1, 1);
          out.push(g._recordingDrawList);
          g.restore();
          out.push(g.fillStyle, g.getTransform().e, g._depth);
          list.dispose();
          return JSON.stringify(out);
        })()
        """).toString()
        XCTAssertEqual(result, ##"["boom",true,true,0,"late",true,0,1,0,1,"TypeError",false,true,false,false,"#123456",0,0]"##)
        assertPixel(1, 1, [18, 52, 86, 255], ctx: "g", "the list drawn from inside a conversion")
        assertPixel(9, 9, [18, 52, 86, 255], ctx: "g", "the live fillRect around that conversion")
        assertPixel(12, 12, [0, 0, 0, 0], ctx: "g", "nothing filled by the refused Path2D")
        for case let canvas? in engine.canvases { XCTAssertNil(canvas.recorder, "no recording left open") }
    }

    /// N2: a single path batch longer than a list can hold overflows the recording without first copying
    /// all of it into a temporary buffer.
    func testOversizedPathBatchOverflowsWithoutBufferingItAll() {
        makeCanvas("g", 16, 16)
        let max = CouchDrawList.maxPathWordsPerList
        let result = js("""
        (() => {
          const id = g._id;
          const n = \(max) / 3 + 4096;
          const q = new Float64Array(n * 4);
          for (let i = 0; i < n; i++) { q[i * 4] = 3; q[i * 4 + 1] = id; q[i * 4 + 2] = i; q[i * 4 + 3] = i; }
          g.beginDrawList();
          g.fillRect(0, 0, 1, 1);
          __CK_C_PATH_BATCH(q, q.length);
          g.fillRect(1, 1, 1, 1);
          const list = g.endDrawList();
          const n2 = list ? list.commandCount : 0;
          if (list) list.dispose();
          return n2;
        })()
        """)
        XCTAssertEqual(result.toInt32(), 1, "the batch overflows the recording; nothing after it is recorded")
        XCTAssertLessThanOrEqual(engine.pathBatchRecordedWordsHighWater, max, "temporary buffer stays within one list")
    }

    /// N2: the engine bounds how many recordings are open at once.
    func testActiveRecordingsAreCappedAcrossTheEngine() {
        let cap = CouchDrawList.maxActiveRecorders
        let result = js("""
        (() => {
          const ctxs = [];
          for (let i = 0; i < \(cap + 2); i++) {
            const c = document.createElement('canvas'); c.width = c.height = 4; ctxs.push(c.getContext('2d'));
          }
          let open = 0, refused = 0;
          for (const c of ctxs) { try { c.beginDrawList(); open++; } catch (e) { refused++; } }
          let direct = 0;
          for (const c of ctxs) if (__CK_C_DRAW_LIST_BEGIN(c._id)) direct++;
          for (const c of ctxs) if (c._recordingDrawList) c.endDrawList();
          ctxs[0].beginDrawList();
          const again = ctxs[0]._recordingDrawList;
          ctxs[0].endDrawList();
          return [open, refused, direct, again].join();
        })()
        """).toString()
        XCTAssertEqual(result, "\(cap),2,0,true")
    }

    /// N3: list IDs stop before they would lose precision as JavaScript numbers.
    func testListIdsStopAtTheSafeIntegerLimit() {
        makeCanvas("g", 4, 4)
        engine.nextDrawListId = CouchDrawList.maxListId - 1
        let result = js("""
        (() => {
          g.beginDrawList(); g.fillRect(0, 0, 1, 1); const a = g.endDrawList();
          g.beginDrawList(); g.fillRect(0, 0, 1, 1); const b = g.endDrawList();
          const r = [a !== null, b === null].join();
          a?.dispose();
          return r;
        })()
        """).toString()
        XCTAssertEqual(result, "true,true")
        XCTAssertTrue(engine.drawLists.keys.allSatisfy { $0 < CouchDrawList.maxListId })
    }

    /// N1–N5 under a seeded mix of recording, replay, disposal, resizing, source revocation, overflow and
    /// direct bridge calls with malformed IDs. Run under `COUCHKIT_FULL_TESTS=1 swift test --sanitize=address`.
    func testSeededDrawListLifecycleFuzz() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["COUCHKIT_FULL_TESTS"] == "1",
            "Set COUCHKIT_FULL_TESTS=1 to run the seeded draw-list lifecycle fuzz test"
        )
        let started = Date()
        js("""
        var fuzzUrls = [];
        for (let i = 0; i < 72; i++) {
          const c = document.createElement('canvas'); c.width = 3; c.height = 2;
          const x = c.getContext('2d'); x.fillStyle = 'rgb(' + i + ', ' + (255 - i) + ', 40)'; x.fillRect(0, 0, 3, 2);
          fuzzUrls.push(c.toDataURL());
        }
        """)
        let report = js("""
        (function fuzz(seed) {
          let s = seed >>> 0;
          const rnd = n => { s = (Math.imul(s, 1664525) + 1013904223) >>> 0; return s % n; };
          const sizes = [[16, 16], [32, 9], [7, 32], [48, 48]];
          const canvases = sizes.map(([w, h]) => { const c = document.createElement('canvas'); c.width = w; c.height = h; return c; });
          const ctxs = canvases.map(c => c.getContext('2d'));
          const lists = [], disposed = [];
          let images = [CouchKit.loadImage(fuzzUrls[0]), CouchKit.loadImage(fuzzUrls[1])];
          const element = new Image(); element.src = fuzzUrls[2];
          let bitmap = null;
          createImageBitmap(canvases[0]).then(b => { bitmap = b; });
          let nextUrl = 3;
          const bad = [NaN, Infinity, -Infinity, 2 ** 53, 2 ** 63, -1, -(2 ** 31), 0, 1e308, 0.5, 4.5e15];
          const stats = { steps: 0, errors: 0, recorded: 0, replays: 0, stateChanged: 0, overflowed: 0 };
          function probe(g) {
            const t = g.getTransform();
            return [t.a, t.b, t.c, t.d, t.e, t.f, g.fillStyle, g.strokeStyle, g.globalAlpha, g.lineWidth, g.font,
              g.textAlign, g.globalCompositeOperation, g.isPointInPath(3, 3), g.isPointInPath(30, 3), g._depth].join('|');
          }
          for (let step = 0; step < 2500; step++) {
            stats.steps++;
            const k = rnd(ctxs.length), g = ctxs[k];
            try {
              switch (rnd(22)) {
                case 0: case 1: g.beginDrawList(); break;
                case 2: case 3: { const l = g.endDrawList(); if (l) { lists.push(l); stats.recorded++; } break; }
                case 4: g.fillStyle = ['#f00', '#0f08', 'rgba(1,2,3,0.5)'][rnd(3)]; g.fillRect(rnd(40) - 8, rnd(40) - 8, rnd(24), rnd(24)); break;
                case 5: g.beginPath(); g.arc(rnd(30), rnd(30), rnd(12), 0, rnd(7)); g.roundRect(rnd(9), rnd(9), rnd(9), rnd(9), rnd(4)); rnd(2) ? g.fill('evenodd') : g.stroke(); break;
                case 6: g.font = (8 + rnd(20)) + 'px sans-serif'; g.fillText('t' + rnd(1000), rnd(20), rnd(20)); break;
                case 7: g.save(); g.translate(rnd(9) - 4, rnd(9) - 4); g.rotate(rnd(4) / 3); g.globalAlpha = rnd(10) / 10; break;
                case 8: g.restore(); break;
                case 9: case 10: {
                  if (!lists.length && !disposed.length) break;
                  const pool = rnd(4) === 0 && disposed.length ? disposed : lists.length ? lists : disposed;
                  const l = pool[rnd(pool.length)];
                  g.beginPath(); g.rect(1, 1, 5, 5);
                  const live = !g._recordingDrawList;
                  const before = live ? probe(g) : '';
                  g.drawList(l, rnd(20) - 10, rnd(20) - 10);
                  if (live && probe(g) !== before) stats.stateChanged++;
                  stats.replays++;
                  break;
                }
                case 11: if (lists.length) { const l = lists.splice(rnd(lists.length), 1)[0]; l.dispose(); l.dispose(); disposed.push(l); } break;
                case 12: { const c = canvases[k]; const v = [0, 5, sizes[k][0], 33][rnd(4)]; if (rnd(2)) c.width = v; else c.height = v; break; }
                case 13: {
                  const src = [images[rnd(images.length)], element, bitmap, canvases[rnd(4)], ctxs[rnd(4)]][rnd(5)];
                  if (!src) break;
                  const n = rnd(3);
                  if (n === 0) g.drawImage(src, rnd(20), rnd(20));
                  else if (n === 1) g.drawImage(src, rnd(20), rnd(20), rnd(30), rnd(30));
                  else g.drawImage(src, rnd(4), rnd(4), rnd(8), rnd(8), rnd(20), rnd(20), rnd(30), rnd(30));
                  break;
                }
                case 14: {
                  const r = rnd(4);
                  if (r === 0 && nextUrl < fuzzUrls.length) images.push(CouchKit.loadImage(fuzzUrls[nextUrl++]));
                  else if (r === 1 && bitmap) bitmap.close();
                  else if (r === 2) element.src = fuzzUrls[rnd(fuzzUrls.length)];
                  else { for (let i = 0; i < 70; i++) CouchKit.loadImage(fuzzUrls[i % fuzzUrls.length] + '#' + step + '-' + i); }
                  break;
                }
                case 15: if (g._recordingDrawList) { for (let i = 0; i < 8200; i++) g.fillRect(i & 7, 0, 1, 1); stats.overflowed++; } break;
                case 16: if (g._recordingDrawList) { g.beginPath(); for (let i = 0; i < 23000; i++) g.lineTo(i & 31, i & 15); g.stroke(); stats.overflowed++; } break;
                case 17: if (g._recordingDrawList) { g.fillText('x'.repeat(70000), 0, 0); g.fillText('y'.repeat(200000), 0, 0); } break;
                case 18: {
                  const a = bad[rnd(bad.length)], b = bad[rnd(bad.length)];
                  const id = rnd(2) ? a : g._id;
                  switch (rnd(7)) {
                    case 0: __CK_C_DRAW_LIST_PLAY(id, rnd(2) ? b : rnd(70), a, b); break;
                    case 1: __CK_C_DRAW_LIST_RELEASE(rnd(2) ? a : rnd(200)); break;
                    case 2: __CK_C_DRAW_LIST_BEGIN(a); break;
                    case 3: { const r = __CK_C_DRAW_LIST_END(a); if (r && r.length) __CK_C_DRAW_LIST_RELEASE(r[0]); break; }
                    case 4: __CK_C_DRAW_LIST_SAVE(a); break;
                    case 5: __CK_C_DRAW_LIST_OVERFLOW(a); break;
                    case 6: __CK_C_DRAW_LIST_PLAY(g._id, rnd(300), a, b); break;
                  }
                  break;
                }
                case 19: g.setTransform(rnd(3), 0, 0, rnd(3), rnd(10), rnd(10)); g.lineWidth = 1 + rnd(5); g.strokeRect(rnd(9), rnd(9), rnd(9), rnd(9)); break;
                case 20: { const p = new Path2D(); p.moveTo(0, 0); p.lineTo(rnd(30), rnd(30)); p.ellipse(9, 9, rnd(9), rnd(9), 0, 0, 6); g.stroke(p); g.fill(p, 'evenodd'); break; }
                case 21: g.clearRect(rnd(9), rnd(9), rnd(30), rnd(30)); g.textAlign = ['left', 'center', 'right'][rnd(3)]; break;
              }
            } catch (e) {
              stats.errors++;
              if (!(e instanceof TypeError) && !(e instanceof Error)) throw e;
            }
          }
          for (const g of ctxs) if (g._recordingDrawList) { const l = g.endDrawList(); if (l) lists.push(l); }
          stats.lists = lists.length;
          for (const l of lists) l.dispose();
          return JSON.stringify(stats);
        })(0x5eed1234)
        """).toString() ?? ""
        let stats = (try? JSONSerialization.jsonObject(with: Data(report.utf8))) as? [String: Int] ?? [:]
        XCTAssertEqual(stats["steps"], 2500, report)
        XCTAssertEqual(stats["stateChanged"], 0, "drawList changed the destination's state: \(report)")
        XCTAssertGreaterThan(stats["recorded"] ?? 0, 20, report)
        XCTAssertGreaterThan(stats["replays"] ?? 0, 100, report)
        XCTAssertGreaterThan(stats["overflowed"] ?? 0, 2, report)
        XCTAssertLessThanOrEqual(engine.drawLists.count, CouchDrawList.maxLiveDrawLists)
        XCTAssertTrue(engine.drawLists.keys.allSatisfy { $0 > 0 && $0 < CouchDrawList.maxListId })
        var open = 0
        for case let canvas? in engine.canvases {
            if let rec = canvas.recorder {
                open += 1
                XCTAssertLessThanOrEqual(rec.commands.count, CouchDrawList.maxCommandsPerList)
            }
            XCTAssertLessThanOrEqual(canvas.pathStash.count, 1, "path stash leaked")
        }
        XCTAssertLessThanOrEqual(open, CouchDrawList.maxActiveRecorders)
        for list in engine.drawLists.values {
            XCTAssertLessThanOrEqual(list.commandCount, CouchDrawList.maxCommandsPerList)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 15, "the fuzz run must stay fast")
    }

    /// V2: for valid recorded scenes, replay draws exactly the pixels of drawing the same calls directly.
    func testReplayMatchesDirectDrawingPixelForPixelAcrossScenes() {
        let w = 64, h = 48
        makeCanvas("direct", w, h)
        makeCanvas("recorder", w, h)
        makeCanvas("replayed", w, h)
        js("""
        var sceneSprite = document.createElement('canvas'); sceneSprite.width = 8; sceneSprite.height = 8;
        var sx = sceneSprite.getContext('2d');
        sx.fillStyle = '#e11d48'; sx.fillRect(0, 0, 4, 8); sx.fillStyle = '#22c55e'; sx.fillRect(4, 0, 4, 8);
        var sceneImage = CouchKit.loadImage(sceneSprite.toDataURL());
        var scenes = [
          c => { c.fillStyle = '#123'; c.fillRect(0, 0, 64, 48); c.clearRect(10, 10, 8, 8); c.strokeStyle = '#fa0'; c.lineWidth = 3; c.strokeRect(4, 4, 40, 30); },
          c => { c.save(); c.translate(32, 24); c.rotate(0.4); c.scale(1.5, 0.75); c.fillStyle = 'rgba(30, 200, 90, 0.6)'; c.fillRect(-10, -10, 20, 20); c.restore(); c.fillRect(0, 0, 4, 4); },
          c => { c.beginPath(); c.moveTo(2, 2); c.quadraticCurveTo(30, 40, 60, 4); c.bezierCurveTo(40, 10, 20, 46, 4, 30); c.closePath(); c.fillStyle = '#38bdf8'; c.fill('evenodd'); c.lineJoin = 'round'; c.lineCap = 'round'; c.lineWidth = 2; c.stroke(); },
          c => { const p = new Path2D('M4 4 L60 4 L32 44 Z'); const q = new Path2D(); q.arc(32, 20, 10, 0, Math.PI * 2); q.ellipse(20, 30, 8, 4, 0.3, 0, 6); p.addPath(q); c.fillStyle = '#a855f7'; c.fill(p, 'evenodd'); c.strokeStyle = '#fff'; c.stroke(q); },
          c => { c.globalAlpha = 0.5; c.globalCompositeOperation = 'lighter'; c.fillStyle = '#f00'; c.fillRect(0, 0, 40, 40); c.fillStyle = '#00f'; c.fillRect(20, 10, 40, 30); c.globalCompositeOperation = 'source-over'; c.globalAlpha = 1; },
          c => { c.font = 'bold 14px sans-serif'; c.textAlign = 'center'; c.textBaseline = 'middle'; c.fillStyle = '#facc15'; c.fillText('Draw 42', 32, 16); c.strokeStyle = '#0ea5e9'; c.strokeText('List', 32, 34, 20); },
          c => { c.imageSmoothingEnabled = false; c.drawImage(sceneSprite, 2, 2); c.drawImage(sceneImage, 12, 2, 16, 16); c.drawImage(sceneSprite, 2, 0, 4, 8, 32, 4, 24, 24); },
          c => { c.beginPath(); c.roundRect(4, 4, 50, 30, 8); c.rect(30, 20, 20, 20); c.arcTo(60, 40, 10, 44, 6); c.fillStyle = '#334155'; c.fill(); c.lineWidth = 1.5; c.strokeStyle = '#94a3b8'; c.stroke(); },
        ];
        """)
        let count = js("scenes.length").toInt32()
        for i in 0..<count {
            js("""
            for (const c of [direct, recorder, replayed]) { c.reset(); c.clearRect(0, 0, \(w), \(h)); }
            scenes[\(i)](direct);
            recorder.beginDrawList(); scenes[\(i)](recorder); var sceneList = recorder.endDrawList();
            replayed.drawList(sceneList); sceneList.dispose();
            """)
            let a = allBytes("direct", w, h), b = allBytes("replayed", w, h)
            XCTAssertEqual(a.count, w * h * 4)
            XCTAssertTrue(a.contains { $0 != 0 }, "scene \(i) drew something")
            XCTAssertEqual(a, b, "scene \(i): replay differs from direct drawing")
            XCTAssertTrue(allBytes("recorder", w, h).allSatisfy { $0 == 0 }, "scene \(i): recording drew live")
        }
    }

    // MARK: - Primitive-Only Recording, Runtime Handles, Live Arity

    func testRecordingRejectsNonPrimitiveArgumentsWithoutRunningUserCode() {
        makeCanvas("g", 16, 16)
        makeCanvas("src", 4, 4)
        let failures = js("""
        (() => {
          let calls = 0;
          const obj = { valueOf() { calls++; return 1; }, toString() { calls++; return 'red'; } };
          const path = new Path2D(); path.rect(0, 0, 2, 2);
          const attempts = {
            fillRect: () => g.fillRect(obj, 0, 1, 1),
            strokeRect: () => g.strokeRect(0, obj, 1, 1),
            clearRect: () => g.clearRect(0, 0, obj, 1),
            moveTo: () => g.moveTo(obj, 1),
            lineTo: () => g.lineTo(1, obj),
            arc: () => g.arc(1, 1, 1, 0, 1, obj),
            ellipse: () => g.ellipse(1, 1, 1, 1, 0, 0, obj),
            roundRect: () => g.roundRect(0, 0, 4, 4, [obj]),
            translate: () => g.translate(obj, 0),
            setTransform: () => g.setTransform({ a: 1, b: 0, c: 0, d: 1, e: obj, f: 0 }),
            fill: () => g.fill(obj),
            stroke: () => g.stroke(obj),
            fillText: () => g.fillText(obj, 0, 0),
            strokeText: () => g.strokeText('x', 0, 0, obj),
            measureText: () => g.measureText(obj),
            drawImage: () => g.drawImage(srcCanvas, obj, 0),
            createPattern: () => g.createPattern(srcCanvas, obj),
            setLineDash: () => g.setLineDash([1, obj]),
            fillStyle: () => { g.fillStyle = obj; },
            lineWidth: () => { g.lineWidth = obj; },
            font: () => { g.font = obj; },
            textAlign: () => { g.textAlign = obj; },
            imageSmoothingEnabled: () => { g.imageSmoothingEnabled = obj; },
            drawPadBadge: () => CouchKit.drawPadBadge(g, obj, 4, 4, 'A', 'xbox'),
            'fillRect string': () => g.fillRect('1', 0, 1, 1),
            'fillText number': () => g.fillText(42, 0, 0),
            'fill proxy path': () => g.fill(new Proxy(path, {})),
          };
          const failures = [];
          g.beginDrawList();
          const before = g._payloadLeft;
          for (const [name, attempt] of Object.entries(attempts)) {
            const command = name.split(' ')[0];
            try {
              attempt();
              failures.push(name + ': no TypeError');
            } catch (e) {
              if (!(e instanceof TypeError) || !e.message.includes(command)) failures.push(name + ': ' + e);
            }
          }
          if (g._payloadLeft !== before) failures.push('charged ' + (before - g._payloadLeft));
          if (calls) failures.push('ran user conversion ' + calls + ' times');
          g.fillRect(0, 0, 1, 1);
          const list = g.endDrawList();
          if (!list || list.commandCount !== 1) failures.push('recorded ' + (list && list.commandCount));
          g.fillStyle = '#00ff00';
          g.fillRect({ valueOf() { return 8; } }, 8, 8, 8);
          return failures.join('; ');
        })()
        """).toString()
        XCTAssertEqual(failures, "")
        assertPixel(12, 12, [0, 255, 0, 255], ctx: "g", "Live calls still coerce arguments")
    }

    func testUnregisteredCanvasReceiverCannotRebindContextOrSource() {
        makeCanvas("g", 8, 8)
        makeCanvas("a", 8, 8)
        let result = js("""
        (() => {
          const id = a._id;
          const b = Object.create(aCanvas);
          let threw = false;
          try { b.width = 8; } catch (e) { threw = e instanceof TypeError; }
          try { b.height = 8; } catch (e) { threw = threw && e instanceof TypeError; }
          a.fillStyle = '#ff0000';
          a.fillRect(0, 0, 8, 8);
          g.drawImage(b, 0, 0);
          g.drawImage(new Proxy(aCanvas, {}), 0, 0);
          g.drawImage({ _id: id, width: 8, height: 8 }, 0, 0);
          return [threw, a._id === id, aCanvas._id === id, g.createPattern(b, 'repeat') === null,
            g.createPattern(new Proxy(aCanvas, {}), 'repeat') === null].join();
        })()
        """).toString()
        XCTAssertEqual(result, "true,true,true,true,true")
        assertPixel(4, 4, [255, 0, 0, 255], ctx: "a", "Original context must keep its canvas")
        assertPixel(4, 4, [0, 0, 0, 0], ctx: "g", "Copies, proxies and plain objects must draw nothing")
    }

    func testPath2DKeepsMainArityAndOptionalDefaults() {
        makeCanvas("g", 16, 16)
        js("""
        g.fillStyle = '#ff0000';
        const p = new Path2D();
        p.ellipse(8, 8, 4, 4, 0, 0, undefined);
        p.rect(0, 0, 1, 1, { valueOf() { throw Error('extra argument converted'); } });
        p.arc(14, 14, 1, 0, Math.PI * 2, false, { valueOf() { throw Error('extra arc argument converted'); } });
        g.fill(p);
        """)
        assertPixel(8, 11, [255, 0, 0, 255], ctx: "g", "Undefined endAngle must default to a full ellipse")
        assertPixel(8, 5, [255, 0, 0, 255], ctx: "g")
    }

    func testCanvasResizeDiscardsQueuedPath() {
        makeCanvas("g", 8, 8)
        js("""
        g.rect(0, 0, 8, 8);
        gCanvas.width = gCanvas.width;
        g.fillStyle = '#ff0000';
        g.fill();
        """)
        assertPixel(4, 4, [0, 0, 0, 0], ctx: "g", "A path queued before resize must not survive it")
    }

    func testCanRecordDirectBridgeRejectsExtremeCountsWithoutOverflow() {
        makeCanvas("g", 16, 16)
        let res = js("""
        (function () {
          g.beginDrawList();
          g.fillRect(0, 0, 2, 2);
          var neg = __CK_C_DRAW_LIST_CAN_RECORD(g._id, -1, 0);
          var nan = __CK_C_DRAW_LIST_CAN_RECORD(g._id, NaN, 0);
          g.fillRect(2, 0, 2, 2);
          var hugeCmd = __CK_C_DRAW_LIST_CAN_RECORD(g._id, 1e300, 0);
          g.fillRect(4, 0, 2, 2);
          var ended1 = g.endDrawList();

          g.beginDrawList();
          g.beginPath();
          g.rect(0, 0, 2, 2);
          g.fill();
          var hugeWords = __CK_C_DRAW_LIST_CAN_RECORD(g._id, 0, 1e300);
          g.fillRect(4, 0, 2, 2);
          var ended2 = g.endDrawList();

          g.beginDrawList();
          g.fillRect(0, 0, 2, 2);
          var inf = __CK_C_DRAW_LIST_CAN_RECORD(g._id, Infinity, 0);
          g.fillRect(4, 0, 2, 2);
          var ended3 = g.endDrawList();

          return [
            neg, nan, hugeCmd, ended1 ? ended1.commandCount : -1,
            hugeWords, ended2 ? ended2.commandCount : -1,
            inf, ended3 ? ended3.commandCount : -1
          ].join('|');
        })()
        """).toString()
        XCTAssertEqual(res, "false|false|false|2|false|2|false|1")
    }

    // MARK: - Resident Metal Draw-List Replay

    private func makeMetalParityHosts() throws -> (
        device: MTLDevice,
        cpuEngine: CouchCanvasEngine, cpuJS: JSContext,
        metalEngine: CouchCanvasEngine, metalJS: JSContext
    ) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device available")
        }
        let shim = try XCTUnwrap(CouchKitResources.loadBundledShim())

        let cpuEngine = CouchCanvasEngine(prefersIOSurface: false)
        let cpuJS = try XCTUnwrap(JSContext())
        cpuJS.exceptionHandler = { _, exc in XCTFail("CPU JS exception: \(exc?.toString() ?? "unknown")") }
        cpuEngine.install(into: cpuJS)
        cpuJS.evaluateScript(shim)

        let metalEngine = CouchCanvasEngine(prefersIOSurface: false)
        try metalEngine.enableMetalCanvas(device: device, config: .enabledDefault)
        let metalJS = try XCTUnwrap(JSContext())
        metalJS.exceptionHandler = { _, exc in XCTFail("Metal JS exception: \(exc?.toString() ?? "unknown")") }
        metalEngine.install(into: metalJS)
        metalJS.evaluateScript(shim)

        return (device, cpuEngine, cpuJS, metalEngine, metalJS)
    }

    private func assertMetalMatchesCPU(
        device: MTLDevice,
        cpuEngine: CouchCanvasEngine,
        metalEngine: CouchCanvasEngine,
        width: Int,
        height: Int,
        maxChannelError: Int = 0,
        _ note: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        desc.storageMode = .shared
        desc.usage = .renderTarget
        let target = try XCTUnwrap(device.makeTexture(descriptor: desc), file: file, line: line)
        let route = try XCTUnwrap(metalEngine.resident, "Expected active resident Metal session \(note)", file: file, line: line)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target), "encodeResidentMetal failed \(note)", file: file, line: line)
        try route.gpu.drain()

        var bgra = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&bgra, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let main = try XCTUnwrap(cpuEngine.canvas(for: cpuEngine.mainCanvasId), file: file, line: line)
        let rgba: [UInt8] = main.withReadPixels32 { ptr in
            Array(UnsafeRawBufferPointer(start: ptr!, count: main.width * main.height * 4))
        }
        XCTAssertEqual(bgra.count, rgba.count, file: file, line: line)
        var maxErr = 0
        var worst = -1
        for i in stride(from: 0, to: min(bgra.count, rgba.count), by: 4) {
            let err = max(
                abs(Int(bgra[i]) - Int(rgba[i + 2])),
                abs(Int(bgra[i + 1]) - Int(rgba[i + 1])),
                abs(Int(bgra[i + 2]) - Int(rgba[i])),
                abs(Int(bgra[i + 3]) - Int(rgba[i + 3]))
            )
            if err > maxErr {
                maxErr = err
                worst = i / 4
            }
        }
        XCTAssertLessThanOrEqual(
            maxErr, maxChannelError,
            "Metal-vs-CPU max channel error \(maxErr) > \(maxChannelError) at pixel #\(worst) \(note)",
            file: file, line: line
        )
    }

    func testMetalPureGPUDrawListZeroReadbackWithOffsetTransformAndClip() throws {
        let (device, cpuEngine, cpuJS, metalEngine, metalJS) = try makeMetalParityHosts()
        let w = 224, h = 144

        let script = """
        CouchKit.canvas.width = \(w);
        CouchKit.canvas.height = \(h);
        const g = CouchKit.canvas.getContext('2d');
        g.imageSmoothingEnabled = false;

        // GPU-painted offscreen sprite (resident cached texture).
        const icon = document.createElement('canvas');
        icon.width = 16; icon.height = 16;
        const ig = icon.getContext('2d');
        ig.fillStyle = '#38bdf8'; ig.fillRect(0, 0, 8, 8);
        ig.fillStyle = '#f43f5e'; ig.fillRect(8, 0, 8, 8);
        ig.fillStyle = '#22c55e'; ig.fillRect(0, 8, 8, 8);
        ig.fillStyle = '#facc15'; ig.fillRect(8, 8, 8, 8);

        // Background
        g.fillStyle = '#0f172a';
        g.fillRect(0, 0, \(w), \(h));

        // Record a pure-GPU HUD draw list covering every GPU-supported draw primitive.
        g.beginDrawList();
        g.fillStyle = '#1e293b';
        g.fillRect(0, 0, 180, 40);
        g.clearRect(148, 2, 16, 8);
        g.drawImage(icon, 8, 12);
        g.drawImage(icon, 0, 0, 16, 16, 30, 12, 16, 16);
        g.fillStyle = '#22c55e';
        g.beginPath();
        g.moveTo(54, 30); g.lineTo(64, 10); g.lineTo(74, 30); g.closePath();
        g.fill();
        g.strokeStyle = '#38bdf8';
        g.lineWidth = 2;
        g.beginPath();
        g.moveTo(52, 35); g.lineTo(170, 35);
        g.stroke();
        g.fillStyle = '#f8fafc';
        g.font = '700 14px sans-serif';
        g.textAlign = 'left';
        g.textBaseline = 'middle';
        g.fillText('P1 0420', 80, 18);
        g.strokeStyle = '#fde047';
        g.lineWidth = 1;
        g.strokeText('OK', 142, 18);
        const hud = g.endDrawList();

        // 1. Offset replay
        g.drawList(hud, 12, 10);

        // 2. Outer clip + outer translate + outer globalAlpha + offset replay
        g.save();
        g.beginPath();
        g.rect(16, 60, 160, 64);
        g.clip();
        g.translate(8, 56);
        g.globalAlpha = 0.8;
        g.drawList(hud, 12, 8);
        g.restore();

        hud.dispose();
        """

        cpuJS.evaluateScript(script)
        metalJS.evaluateScript(script)

        XCTAssertTrue(metalEngine.isMetalCanvasActive)
        XCTAssertFalse(metalEngine.metalDegraded)
        let t = metalEngine.metalCanvasTelemetry()
        XCTAssertEqual(t.residentReadbacks, 0, "Pure GPU HUD drawList must incur zero GPU->CPU readbacks")
        XCTAssertEqual(t.fallbackTotal, 0, "Pure GPU HUD drawList must incur zero CPU fallbacks")
        XCTAssertGreaterThan(t.routedTotal, 0)
        XCTAssertGreaterThanOrEqual(metalEngine.discovery?.routed[.fillRect, default: 0] ?? 0, 3)
        XCTAssertGreaterThanOrEqual(metalEngine.discovery?.routed[.clearRect, default: 0] ?? 0, 2)
        XCTAssertGreaterThanOrEqual(metalEngine.discovery?.routed[.drawImage, default: 0] ?? 0, 4)
        XCTAssertGreaterThanOrEqual(metalEngine.discovery?.routed[.fill, default: 0] ?? 0, 2)
        XCTAssertGreaterThanOrEqual(metalEngine.discovery?.routed[.stroke, default: 0] ?? 0, 2)
        XCTAssertGreaterThanOrEqual(metalEngine.discovery?.routed[.fillText, default: 0] ?? 0, 2)
        XCTAssertGreaterThanOrEqual(metalEngine.discovery?.routed[.strokeText, default: 0] ?? 0, 2)

        try assertMetalMatchesCPU(device: device, cpuEngine: cpuEngine, metalEngine: metalEngine, width: w, height: h, maxChannelError: 0, "pure GPU HUD drawList")
    }

    func testMetalMixedFallbackDrawListPreservesOrderingAndOuterState() throws {
        let (device, cpuEngine, cpuJS, metalEngine, metalJS) = try makeMetalParityHosts()
        let w = 192, h = 128

        let script = """
        CouchKit.canvas.width = \(w);
        CouchKit.canvas.height = \(h);
        const g = CouchKit.canvas.getContext('2d');
        g.imageSmoothingEnabled = false;

        g.fillStyle = '#0b1020';
        g.fillRect(0, 0, \(w), \(h));

        // Record mixed list: GPU fillRect + GPU fillText -> CPU strokeRect -> CPU antialiased fill -> GPU trailing fillRect.
        g.beginDrawList();
        g.fillStyle = '#1e293b';
        g.fillRect(0, 0, 120, 48);
        g.fillStyle = '#f8fafc';
        g.font = '700 14px sans-serif';
        g.textAlign = 'left';
        g.textBaseline = 'top';
        g.fillText('MIX', 8, 6);
        g.strokeStyle = '#fbbf24';
        g.lineWidth = 2;
        g.strokeRect(4, 4, 112, 40);
        g.save();
        g.imageSmoothingEnabled = true;
        g.fillStyle = '#22c55e';
        g.beginPath();
        g.arc(70, 24, 12, 0, Math.PI * 2);
        g.fill();
        g.restore();
        g.fillStyle = '#38bdf8';
        g.fillRect(92, 12, 18, 24);
        const mixed = g.endDrawList();

        // Establish rich outer state: clip, transform, gradient fillStyle, shadow, filter, and pending path.
        const grad = g.createLinearGradient(0, 0, 160, 0);
        grad.addColorStop(0, '#f43f5e');
        grad.addColorStop(1, '#3b82f6');
        g.save();
        g.beginPath();
        g.rect(8, 8, 176, 112);
        g.clip();
        g.translate(16, 12);
        g.fillStyle = grad;
        g.shadowColor = 'rgba(0, 0, 0, 0.5)';
        g.shadowBlur = 4;
        g.shadowOffsetX = 3;
        g.shadowOffsetY = 3;
        g.filter = 'brightness(1.1)';
        g.beginPath();
        g.rect(0, 60, 120, 32); // Outer pending path must survive mixed Metal/CPU replay!

        g.drawList(mixed, 4, 2);

        // Fill the preserved outer path with preserved outer gradient + shadow + filter + transform + clip.
        g.fill();
        g.restore();

        // Trailing GPU fill after restore.
        g.fillStyle = '#a3e635';
        g.fillRect(156, 92, 24, 24);
        mixed.dispose();
        """

        cpuJS.evaluateScript(script)
        metalJS.evaluateScript(script)

        XCTAssertTrue(metalEngine.isMetalCanvasActive)
        XCTAssertFalse(metalEngine.metalDegraded)
        let t = metalEngine.metalCanvasTelemetry()
        XCTAssertGreaterThanOrEqual(t.routedFillRects, 4, "Background + leading/trailing list fillRects + post-restore fillRect must route on Metal")
        XCTAssertGreaterThanOrEqual(metalEngine.discovery?.routed[.fillText, default: 0] ?? 0, 1)
        XCTAssertGreaterThan(t.fallbackTotal, 0, "Mixed list must exercise CPU fallback for strokeRect and antialiased fill")
        XCTAssertNil(metalEngine.discovery?.fallback[.drawList], "drawList must route per-command, not reject wholesale")

        try assertMetalMatchesCPU(device: device, cpuEngine: cpuEngine, metalEngine: metalEngine, width: w, height: h, maxChannelError: 0, "mixed fallback drawList + outer state preservation")
    }

    func testMetalDrawListUnbalancedStacksClearRectAndSetTransformWithOffset() throws {
        let (device, cpuEngine, cpuJS, metalEngine, metalJS) = try makeMetalParityHosts()
        let w = 160, h = 120

        let phase1 = """
        (() => {
          CouchKit.canvas.width = \(w);
          CouchKit.canvas.height = \(h);
          const g = CouchKit.canvas.getContext('2d');
          globalThis.__g = g;
          g.imageSmoothingEnabled = false;

          g.fillStyle = '#111827';
          g.fillRect(0, 0, \(w), \(h));

          // List A: unbalanced save() + setTransform/resetTransform + partial clearRect.
          g.beginDrawList();
          g.save();
          g.fillStyle = '#ef4444';
          g.fillRect(0, 0, 40, 30);
          g.clearRect(8, 8, 12, 12);
          g.save();
          g.translate(500, 500);
          g.resetTransform(); // must reset to replayBaseCtm (caller CTM + dx/dy), NOT identity!
          g.fillStyle = '#22c55e';
          g.fillRect(44, 4, 20, 20);
          g.setTransform(2, 0, 0, 2, 70, 4);
          g.fillStyle = '#3b82f6';
          g.fillRect(0, 0, 10, 10);
          globalThis.__listA = g.endDrawList();

          // List B: unbalanced restore() attempting to pop caller's save + transform.
          g.beginDrawList();
          g.restore();
          g.restore();
          g.restore();
          g.fillStyle = '#eab308';
          g.fillRect(0, 40, 24, 16);
          globalThis.__listB = g.endDrawList();

          // Caller save + transform + outer path
          g.save();
          g.translate(10, 12);
          g.beginPath();
          g.rect(100, 50, 20, 20);

          g.drawList(globalThis.__listA, 6, 4);
          g.drawList(globalThis.__listB, 6, 4);

          // Caller path + transform must remain intact after both unbalanced lists.
          g.fillStyle = '#ec4899';
          g.fill();
          g.restore();
        })();
        """

        cpuJS.evaluateScript(phase1)
        metalJS.evaluateScript(phase1)

        // Verify caller-path preservation + unbalanced list pixels BEFORE clearing the canvas.
        try assertMetalMatchesCPU(
            device: device, cpuEngine: cpuEngine, metalEngine: metalEngine,
            width: w, height: h, maxChannelError: 0,
            "caller path preservation before clearRect"
        )

        let phase2 = """
        (() => {
          const g = globalThis.__g;
          // Full-canvas clearRect inside a drawList followed by a fresh GPU fillRect.
          g.beginDrawList();
          g.clearRect(0, 0, \(w), \(h));
          g.fillStyle = '#14b8a6';
          g.fillRect(10, 10, 30, 20);
          const resetList = g.endDrawList();

          // Replay A + B again on top of the cleared result to keep all pixels observable in final frame.
          g.drawList(resetList, 0, 0);
          g.save();
          g.translate(10, 12);
          g.drawList(globalThis.__listA, 6, 4);
          g.drawList(globalThis.__listB, 6, 4);
          g.restore();

          globalThis.__listA.dispose();
          globalThis.__listB.dispose();
          resetList.dispose();
        })();
        """

        cpuJS.evaluateScript(phase2)
        metalJS.evaluateScript(phase2)

        XCTAssertTrue(metalEngine.isMetalCanvasActive)
        XCTAssertFalse(metalEngine.metalDegraded)
        let t = metalEngine.metalCanvasTelemetry()
        XCTAssertEqual(t.residentReadbacks, 0, "Unbalanced stack / clearRect / setTransform drawList replay must have zero readbacks")
        XCTAssertEqual(t.fallbackTotal, 0, "All commands in unbalanced stack / clearRect / setTransform drawList must route on Metal")
        XCTAssertGreaterThan(t.routedTotal, 0)
        XCTAssertGreaterThanOrEqual(metalEngine.discovery?.routed[.clearRect, default: 0] ?? 0, 3)

        try assertMetalMatchesCPU(device: device, cpuEngine: cpuEngine, metalEngine: metalEngine, width: w, height: h, maxChannelError: 0, "unbalanced stacks + clearRect + setTransform drawList")
    }

    func testMetalDrawListExceedingMaxPendingFlushesBatchWithoutReadback() throws {
        let (device, cpuEngine, cpuJS, metalEngine, metalJS) = try makeMetalParityHosts()
        let w = 160, h = 120
        let count = 4200

        let script = """
        CouchKit.canvas.width = \(w);
        CouchKit.canvas.height = \(h);
        const g = CouchKit.canvas.getContext('2d');
        g.imageSmoothingEnabled = false;

        g.beginDrawList();
        const palette = ['#ef4444', '#22c55e', '#3b82f6', '#eab308', '#ec4899', '#14b8a6', '#f97316', '#a855f7'];
        for (let i = 0; i < \(count); i++) {
            if ((i & 15) === 0) g.fillStyle = palette[(i >> 4) & 7];
            const x = (i * 7) % (\(w) - 8);
            const y = ((i * 11) >> 2) % (\(h) - 8);
            g.fillRect(x, y, 8, 8);
        }
        const bigList = g.endDrawList();

        g.drawList(bigList, 0, 0);
        bigList.dispose();
        """

        cpuJS.evaluateScript(script)
        metalJS.evaluateScript(script)

        try assertMetalMatchesCPU(
            device: device, cpuEngine: cpuEngine, metalEngine: metalEngine,
            width: w, height: h, maxChannelError: 0,
            "4200-op drawList crossing 4096 pending-op batch limit"
        )

        XCTAssertTrue(metalEngine.isMetalCanvasActive)
        XCTAssertFalse(metalEngine.metalDegraded)
        let t = metalEngine.metalCanvasTelemetry()
        XCTAssertEqual(t.residentReadbacks, 0, "Replaying > 4096 drawList fillRects must flush GPU batch without CPU readback")
        XCTAssertEqual(t.fallbackTotal, 0, "All 4200 drawList fillRects must stay on Metal")
        XCTAssertEqual(t.routedTotal, count, "Expected all 4200 fillRects routed on Metal")
        XCTAssertGreaterThanOrEqual(t.submittedBatches, 2, "Expected at least 2 GPU batch submissions across 4096 pending-op boundary")
    }
}
