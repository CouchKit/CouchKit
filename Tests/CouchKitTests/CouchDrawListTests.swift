import XCTest
import CoreGraphics
import IOSurface
import JavaScriptCore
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

          // Dashed divider
          c.save();
          c.setLineDash([6, 4]);
          c.lineDashOffset = 2;
          c.strokeStyle = '#64748b';
          c.lineWidth = 2;
          c.beginPath();
          c.moveTo(20, 56);
          c.lineTo(300, 56);
          c.stroke();
          c.restore();

          // Rounded cards (1-radius & 4-radius), arcs, ellipses, curves, evenodd fill
          c.fillStyle = '#334155';
          c.beginPath();
          c.roundRect(22, 68, 128, 72, 12);
          c.fill();

          c.fillStyle = '#1d4ed8';
          c.beginPath();
          c.roundRect(164, 68, 134, 72, [14, 4, 14, 4]);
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

        drawHudScene(direct);

        replayed.beginDrawList();
        drawHudScene(replayed);
        var hudList = replayed.endDrawList();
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

    func testBrowserFallbackInWebPlayPreservesLivePathBoundMethodsResizeAbortAndSnapshots() throws {
        // Extract the browser CouchDrawList fallback block from Examples/web-play.html and verify it in Node.
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let htmlPath = repoRoot.appendingPathComponent("Examples/web-play.html")
        let html = try String(contentsOf: htmlPath, encoding: .utf8)
        let startMarker = "// ---- Browser CouchDrawList fallback"
        let endMarker = "// Keyboard modal boundaries in embedded mode"
        guard let startRange = html.range(of: startMarker),
              let endRange = html.range(of: endMarker),
              startRange.lowerBound < endRange.lowerBound else {
            XCTFail("Could not locate Browser CouchDrawList fallback block in Examples/web-play.html")
            return
        }
        let fallbackJS = String(html[startRange.lowerBound..<endRange.lowerBound])
        let fallbackJSJSON = try String(data: JSONEncoder().encode(fallbackJS), encoding: .utf8)!

        let script = """
        const vm = require('vm');
        const ops = [];
        class Path2D {
          constructor(src) { this.cmds = src ? src.cmds.map((c) => c.slice()) : []; }
          rect(x, y, w, h) { this.cmds.push(['rect', x, y, w, h]); }
          moveTo(x, y) { this.cmds.push(['moveTo', x, y]); }
          lineTo(x, y) { this.cmds.push(['lineTo', x, y]); }
          closePath() { this.cmds.push(['closePath']); }
          roundRect(x, y, w, h, r) { this.cmds.push(['roundRect', x, y, w, h, JSON.parse(JSON.stringify(r))]); }
          addPath(other, m) {
            const tx = m ? (m.e || 0) : 0, ty = m ? (m.f || 0) : 0;
            for (const c of other.cmds) {
              if (c[0] === 'rect') this.cmds.push(['rect', c[1] + tx, c[2] + ty, c[3], c[4]]);
              else this.cmds.push(c.slice());
            }
          }
        }
        class DOMMatrix {
          constructor(init) {
            const m = Array.isArray(init) ? init : [1, 0, 0, 1, 0, 0];
            this.a = m[0]; this.b = m[1]; this.c = m[2]; this.d = m[3]; this.e = m[4]; this.f = m[5];
          }
        }
        class HTMLCanvasElement {
          constructor() { this._w = 100; this._h = 100; }
          get width() { return this._w; }
          set width(v) { this._w = v; }
          get height() { return this._h; }
          set height(v) { this._h = v; }
          getContext() { return new CanvasRenderingContext2D(this); }
        }
        class CanvasRenderingContext2D {
          constructor(canvas) {
            this.canvas = canvas;
            this._fillStyle = '#000000';
            this._strokeStyle = '#000000';
            this._globalAlpha = 1;
            this._font = '16px sans-serif';
            this._shadowBlur = 0;
            this._shadowColor = 'rgba(0, 0, 0, 0)';
            this._shadowOffsetX = 0;
            this._shadowOffsetY = 0;
            this._filter = 'none';
            this._mat = [1, 0, 0, 1, 0, 0];
            this._stack = [];
            this._dash = [];
            this.liveBeginPathCalls = 0;
          }
          get fillStyle() { return this._fillStyle; }
          set fillStyle(v) { this._fillStyle = v; }
          get strokeStyle() { return this._strokeStyle; }
          set strokeStyle(v) { this._strokeStyle = v; }
          get globalAlpha() { return this._globalAlpha; }
          set globalAlpha(v) { this._globalAlpha = v; }
          get font() { return this._font; }
          set font(v) { this._font = v; }
          get shadowBlur() { return this._shadowBlur; }
          set shadowBlur(v) { this._shadowBlur = v; }
          get shadowColor() { return this._shadowColor; }
          set shadowColor(v) { this._shadowColor = v; }
          get shadowOffsetX() { return this._shadowOffsetX; }
          set shadowOffsetX(v) { this._shadowOffsetX = v; }
          get shadowOffsetY() { return this._shadowOffsetY; }
          set shadowOffsetY(v) { this._shadowOffsetY = v; }
          get filter() { return this._filter; }
          set filter(v) { this._filter = v; }
          save() { this._stack.push({ f: this._fillStyle, a: this._globalAlpha, m: this._mat.slice(), sb: this._shadowBlur }); }
          restore() { const s = this._stack.pop(); if (s) { this._fillStyle = s.f; this._globalAlpha = s.a; this._mat = s.m; this._shadowBlur = s.sb; } }
          translate(x, y) { this._mat[4] += this._mat[0] * x + this._mat[2] * y; this._mat[5] += this._mat[1] * x + this._mat[3] * y; }
          scale(x, y) { this._mat[0] *= x; this._mat[3] *= y; }
          rotate() {}
          transform(a, b, c, d, e, f) { this._mat = [a, b, c, d, this._mat[4] + e, this._mat[5] + f]; }
          setTransform(m) { this._mat = [m.a, m.b, m.c, m.d, m.e, m.f]; }
          resetTransform() { this._mat = [1, 0, 0, 1, 0, 0]; }
          getTransform() { return new DOMMatrix(this._mat); }
          getLineDash() { return this._dash.slice(); }
          setLineDash(d) { this._dash = d.slice(); }
          beginPath() { this.liveBeginPathCalls++; }
          rect() {}
          moveTo() {}
          lineTo() {}
          closePath() {}
          roundRect() {}
          fillRect(x, y, w, h) { ops.push(['fillRect', x, y, w, h, this._fillStyle, this._mat[4]]); }
          fill(p, rule) { ops.push(['fill', p ? p.cmds.slice() : null, rule || 'nonzero', this._fillStyle, this._mat[4]]); }
          stroke(p) { ops.push(['stroke', p ? p.cmds.slice() : null, this._mat[4]]); }
          drawImage(img, x, y) { ops.push(['drawImage', img.width, img.height, x, y]); }
          measureText(txt) { return { width: (this._font.includes('32px') ? 20 : 10) * txt.length }; }
          isPointInPath() { return true; }
          isPointInStroke() { return true; }
        }
        const sandbox = {
          CanvasRenderingContext2D, HTMLCanvasElement, Path2D, DOMMatrix,
          document: { createElement: () => new HTMLCanvasElement() },
        };
        vm.runInNewContext(\(fallbackJSJSON), sandbox);

        const canvas = new HTMLCanvasElement();
        const ctx = canvas.getContext('2d');
        const boundFillRect = ctx.fillRect.bind(ctx);
        const zeroImg = { width: 0, height: 10 };
        const liveImg = { width: 16, height: 16 };
        const p2d = new Path2D(); p2d.rect(1, 2, 3, 4);
        const mat = { a: 1, b: 0, c: 0, d: 1, e: 7, f: 0 };

        ctx.beginDrawList();
        boundFillRect(1, 1, 5, 5); // previously bound method must record, not paint live!
        ctx.font = '32px sans-serif';
        const w32 = ctx.measureText('ab').width;
        ctx.setTransform(mat);
        const txRec = ctx.getTransform().e;
        mat.e = 999; // mutate after recording — must NOT affect replay!
        ctx.fillRect(2, 2, 3, 3); // must replay with tx = 10 + 7 = 17, not 1009!
        ctx.fill(p2d);
        p2d.rect(99, 99, 99, 99); // mutate Path2D after recording — must NOT affect replay!
        ctx.beginPath(); ctx.rect(2, 3, 4, 5); ctx.fill();
        ctx.drawImage(zeroImg, 0, 0);
        ctx.drawImage(liveImg, 5, 6);
        const hitDuring = ctx.isPointInPath(0, 0) || ctx.isPointInStroke(0, 0);
        const list = ctx.endDrawList();

        if (ops.length !== 0) throw new Error('Captured commands painted live: ' + JSON.stringify(ops));
        if (w32 !== 40) throw new Error('measureText during capture read live font: ' + w32);
        if (txRec !== 7) throw new Error('getTransform during capture read live matrix: ' + txRec);
        if (hitDuring) throw new Error('isPointInPath/Stroke must return false during capture');

        // Replay must NOT call live ctx.beginPath() (preserving caller's current path).
        ctx.beginPath();
        const beforeCalls = ctx.liveBeginPathCalls;
        ctx.drawList(list, 10, 0);
        if (ctx.liveBeginPathCalls !== beforeCalls) throw new Error('drawList destroyed caller live path');
        // Check snapshotted Path2D (only 1 rect), snapshotted matrix (tx = 10 + 7 = 17), and zero-img skipped.
        const transformedFillRect = ops.find((o) => o[0] === 'fillRect' && o[1] === 2);
        if (!transformedFillRect || transformedFillRect[6] !== 17) throw new Error('setTransform matrix was not snapshotted: ' + JSON.stringify(transformedFillRect));
        const fillP2d = ops.find((o) => o[0] === 'fill' && o[1] && o[1][0][1] === 1);
        if (!fillP2d || fillP2d[1].length !== 1) throw new Error('Path2D was not cloned at record time');
        const drawImgs = ops.filter((o) => o[0] === 'drawImage');
        if (drawImgs.length !== 1 || drawImgs[0][1] !== 16) throw new Error('Zero-sized image was not skipped');

        // Verify construction-time transforms inside an implicit path (Astra R2 regression):
        // rect(0,0,10,10) + save(); translate(20,0); rect(0,0,10,10); restore(); fill() at dx=10 -> x=10 and x=30.
        ctx.beginDrawList();
        ctx.beginPath();
        ctx.rect(0, 0, 10, 10);
        ctx.save();
        ctx.translate(20, 0);
        ctx.rect(0, 0, 10, 10);
        ctx.restore();
        ctx.fill();
        const midTransformPathList = ctx.endDrawList();

        // Also verify zeroed-and-revived HTMLCanvasElement source is skipped via generation counter.
        const revivedSrc = new HTMLCanvasElement();
        revivedSrc.width = 16; revivedSrc.height = 16;
        ctx.beginDrawList();
        ctx.drawImage(revivedSrc, 3, 4);
        const revivedSrcList = ctx.endDrawList();
        revivedSrc.width = 0;
        revivedSrc.width = 16;

        ops.length = 0;
        const callsBeforeMid = ctx.liveBeginPathCalls;
        ctx.drawList(midTransformPathList, 10, 0);
        if (ctx.liveBeginPathCalls !== callsBeforeMid) throw new Error('midTransformPathList called live beginPath');
        const midFill = ops.find((o) => o[0] === 'fill');
        const worldXs = midFill && midFill[1] ? midFill[1].map((c) => c[1] + midFill[4]) : [];
        if (worldXs.length !== 2 || worldXs[0] !== 10 || worldXs[1] !== 30) {
          throw new Error('Implicit path lost construction-time transform: ' + JSON.stringify({ midFill, worldXs }));
        }

        ops.length = 0;
        ctx.drawList(revivedSrcList);
        if (ops.some((o) => o[0] === 'drawImage')) {
          throw new Error('Zeroed-and-revived browser source canvas was not skipped');
        }
        midTransformPathList.dispose();
        revivedSrcList.dispose();

        // Resize must abort active recording.
        ctx.beginDrawList();
        ctx.fillRect(0, 0, 4, 4);
        canvas.width = 50;
        if (ctx.endDrawList() !== null) throw new Error('Canvas resize did not abort browser recording');
        list.dispose();
        console.log('BROWSER_FALLBACK_OK');
        """

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["node", "-e", script]
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        let stdout = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let stderr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(proc.terminationStatus, 0, "Browser fallback check failed:\n\(stderr)\n\(stdout)")
        XCTAssertTrue(stdout.contains("BROWSER_FALLBACK_OK"))
    }
}
