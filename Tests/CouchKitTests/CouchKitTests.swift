import XCTest
import JavaScriptCore
@testable import CouchKit
#if os(macOS)
@testable import CouchKitPreview
#endif

final class CouchKitTests: XCTestCase {
    private func makeContext() throws -> (JSContext, CouchCanvasEngine) {
        let ctx = JSContext()!
        var lastException: String?
        ctx.exceptionHandler = { _, exc in
            lastException = exc?.toString()
        }
        let engine = CouchCanvasEngine()
        engine.install(into: ctx)
        let shim = try XCTUnwrap(CouchKitResources.loadBundledShim())
        ctx.evaluateScript(shim)
        XCTAssertNil(lastException, "Shim evaluation failed: \(lastException ?? "")")
        return (ctx, engine)
    }

    func testFillRectAndClearRectFastPaths() throws {
        let (ctx, engine) = try makeContext()
        let result = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const c = CouchKit.canvas;
            c.width = 32; c.height = 32;
            const g = c.getContext('2d');
            g.fillStyle = '#ff8040';
            g.fillRect(0, 0, 32, 32);
            const p1 = g.getImageData(4, 4, 1, 1).data;
            g.clearRect(0, 0, 16, 16);
            const p2 = g.getImageData(4, 4, 1, 1).data;
            const p3 = g.getImageData(20, 20, 1, 1).data;
            [p1[0], p1[1], p1[2], p1[3], p2[0], p2[1], p2[2], p2[3], p3[0], p3[1], p3[2], p3[3]];
        """)?.toArray() as? [Int]
        }
        XCTAssertEqual(result, [255, 128, 64, 255, 0, 0, 0, 0, 255, 128, 64, 255])
    }

    func testSaveRestoreTranslateAndClip() throws {
        let (ctx, engine) = try makeContext()
        let result = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const c = CouchKit.canvas;
            c.width = 32; c.height = 32;
            const g = c.getContext('2d');
            g.clearRect(0, 0, 32, 32);
            g.save();
            g.translate(8, 8);
            g.beginPath();
            g.rect(0, 0, 8, 8);
            g.clip();
            g.fillStyle = '#00ff00';
            g.fillRect(-8, -8, 32, 32);
            g.restore();
            const inside = g.getImageData(10, 10, 1, 1).data;
            const outside = g.getImageData(2, 2, 1, 1).data;
            [inside[1], inside[3], outside[1], outside[3]];
        """)?.toArray() as? [Int]
        }
        XCTAssertEqual(result, [255, 255, 0, 0])
    }

    func testOffscreenCanvasDrawImageBlit() throws {
        let (ctx, engine) = try makeContext()
        let result = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const main = CouchKit.canvas;
            main.width = 32; main.height = 32;
            const mg = main.getContext('2d');
            mg.clearRect(0, 0, 32, 32);

            const off = document.createElement('canvas');
            off.width = 8; off.height = 8;
            const og = off.getContext('2d');
            og.fillStyle = '#3366cc';
            og.fillRect(0, 0, 8, 8);

            mg.drawImage(off, 10, 12);
            const hit = mg.getImageData(12, 14, 1, 1).data;
            const miss = mg.getImageData(2, 2, 1, 1).data;
            [hit[0], hit[1], hit[2], hit[3], miss[3]];
        """)?.toArray() as? [Int]
        }
        XCTAssertEqual(result, [0x33, 0x66, 0xcc, 255, 0])
    }

    func testPutAndGetImageDataRoundTrip() throws {
        let (ctx, engine) = try makeContext()
        let result = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const c = CouchKit.canvas;
            c.width = 16; c.height = 16;
            const g = c.getContext('2d');
            const img = g.createImageData(2, 1);
            img.data[0] = 200; img.data[1] = 100; img.data[2] = 50; img.data[3] = 255;
            img.data[4] = 200; img.data[5] = 100; img.data[6] = 50; img.data[7] = 128;
            g.putImageData(img, 3, 4);
            const out = g.getImageData(3, 4, 2, 1).data;
            Array.from(out);
        """)?.toArray() as? [Int]
        }
        let out = try XCTUnwrap(result)
        XCTAssertEqual(out.count, 8)
        XCTAssertEqual(Array(out[0..<4]), [200, 100, 50, 255])
        // Semi-transparent round-trip tolerates +-2 premultiply rounding
        XCTAssertTrue(abs(out[4] - 200) <= 2)
        XCTAssertTrue(abs(out[5] - 100) <= 2)
        XCTAssertTrue(abs(out[6] - 50) <= 2)
        XCTAssertEqual(out[7], 128)
    }

    func testDoubleBufferedPresentMainImage() throws {
        let (ctx, engine) = try makeContext()
        ctx.evaluateScript("""
            const c = CouchKit.canvas;
            c.width = 32; c.height = 32;
            const g = c.getContext('2d');
            g.fillStyle = '#112233';
            g.fillRect(0, 0, 32, 32);
        """)
        let img1 = engine.presentMainImage()
        XCTAssertNotNil(img1)
        XCTAssertEqual(img1?.width, 32)
        XCTAssertEqual(img1?.height, 32)

        // Second call with no draws should return nil
        XCTAssertNil(engine.presentMainImage())

        // Drawing again marks dirty and produces a new frame
        ctx.evaluateScript("CouchKit.canvas.getContext('2d').fillRect(0, 0, 4, 4);")
        XCTAssertNotNil(engine.presentMainImage())
    }

    func testTextRenderingAndMeasurement() throws {
        let (ctx, engine) = try makeContext()
        let result = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const c = CouchKit.canvas;
            c.width = 160; c.height = 60;
            const g = c.getContext('2d');
            g.clearRect(0, 0, 160, 60);
            g.font = 'bold 28px sans-serif';
            g.fillStyle = '#ffffff';
            g.textBaseline = 'top';
            const w = g.measureText('HELLO').width;
            g.fillText('HELLO', 10, 10);
            const data = g.getImageData(0, 0, 160, 60).data;
            let lit = 0;
            for (let i = 3; i < data.length; i += 4) if (data[i] > 0) lit++;
            [w, lit];
        """)?.toArray() as? [Double]
        }
        let arr = try XCTUnwrap(result)
        XCTAssertGreaterThan(arr[0], 40.0)
        XCTAssertGreaterThan(arr[1], 100.0)
    }

    func testRoundRectFillAndStrokePreservesPath() throws {
        let (ctx, engine) = try makeContext()
        let result = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const c = CouchKit.canvas;
            c.width = 64; c.height = 64;
            const g = c.getContext('2d');
            g.clearRect(0, 0, 64, 64);
            const grad = g.createLinearGradient(0, 0, 64, 64);
            grad.addColorStop(0, '#112244');
            grad.addColorStop(1, '#335588');
            g.beginPath();
            g.roundRect(8, 8, 48, 48, 8);
            g.fillStyle = grad;
            g.fill();
            g.strokeStyle = '#ff0000';
            g.lineWidth = 4;
            g.stroke();
            const center = g.getImageData(32, 32, 1, 1).data;
            const edge = g.getImageData(32, 8, 1, 1).data;
            [center[3], edge[0], edge[3]];
        """)?.toArray() as? [Int]
        }
        let arr = try XCTUnwrap(result)
        XCTAssertEqual(arr[0], 255)
        XCTAssertGreaterThan(arr[1], 180, "Stroke after fill should render red border")
        XCTAssertEqual(arr[2], 255)
    }

    func testCouchPadHTMLAndDefaults() {
        let defaultHTML = CouchPadServer.renderMobilePadHTML(config: .default)
        XCTAssertFalse(defaultHTML.contains("SLIDE HOME/AWAY"))
        XCTAssertTrue(defaultHTML.contains("CONNECTED"))

        var cfg = CouchPadConfig.default
        cfg.pageTitle = "A <B> & \"C\""
        cfg.readyStatusText = "PLAYER READY"
        let customHTML = CouchPadServer.renderMobilePadHTML(config: cfg)
        XCTAssertTrue(customHTML.contains("A &lt;B&gt; &amp; &quot;C&quot;"))
        XCTAssertTrue(customHTML.contains("PLAYER READY"))

        let server = CouchPadServer(config: cfg)
        XCTAssertTrue(server.activePads().isEmpty)
        server.sendHaptic(ms: 15)
        server.sendHaptic(ms: 15, slot: 0)
        // RFC 6455 Section 1.3 official test vector
        XCTAssertEqual(
            CouchPadServer.webSocketAcceptKey(for: "dGhlIHNhbXBsZSBub25jZQ=="),
            "s3pPLMBiTxaQ9kYGzzhZRbK+xOo="
        )
    }

    func testDrawQRProducesHighContrastModules() throws {
        let (ctx, engine) = try makeContext()
        let result = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const c = CouchKit.canvas;
            c.width = 120; c.height = 120;
            const g = c.getContext('2d');
            g.clearRect(0, 0, 120, 120);
            const ok = CouchKit.drawQR(g, 'http://192.0.2.5:7742/pad', 10, 10, 100, '#111111', '#ffffff');
            const data = g.getImageData(10, 10, 100, 100).data;
            let dark = 0, light = 0;
            for (let i = 0; i < data.length; i += 4) {
              if (data[i + 3] === 255) {
                if (data[i] < 40) dark++;
                else if (data[i] > 220) light++;
              }
            }
            [ok ? 1 : 0, dark, light];
        """)?.toArray() as? [Int]
        }
        let arr = try XCTUnwrap(result)
        XCTAssertEqual(arr[0], 1)
        XCTAssertGreaterThan(arr[1], 1500, "QR should contain dark modules")
        XCTAssertGreaterThan(arr[2], 1500, "QR should contain light quiet-zone/modules")
    }

    func testRadialGradientFillRectOnMainAndOffscreen() throws {
        let (ctx, engine) = try makeContext()
        let result = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const main = CouchKit.canvas;
            main.width = 64; main.height = 64;
            const mg = main.getContext('2d');
            mg.clearRect(0, 0, 64, 64);
            const rg = mg.createRadialGradient(32, 32, 2, 32, 32, 30);
            rg.addColorStop(0, '#ff2200');
            rg.addColorStop(1, '#0022ff');
            mg.fillStyle = rg;
            mg.fillRect(0, 0, 64, 64);
            const mCenter = mg.getImageData(32, 32, 1, 1).data;
            const mCorner = mg.getImageData(2, 2, 1, 1).data;

            const off = document.createElement('canvas');
            off.width = 64; off.height = 64;
            const og = off.getContext('2d');
            og.clearRect(0, 0, 64, 64);
            const org = og.createRadialGradient(32, 32, 2, 32, 32, 30);
            org.addColorStop(0, '#00ff44');
            org.addColorStop(1, '#220044');
            og.fillStyle = org;
            og.fillRect(0, 0, 64, 64);
            const oCenter = og.getImageData(32, 32, 1, 1).data;
            [mCenter[0], mCenter[3], mCorner[2], mCorner[3], oCenter[1], oCenter[3]];
        """)?.toArray() as? [Int]
        }
        let arr = try XCTUnwrap(result)
        XCTAssertGreaterThan(arr[0], 200, "Main radial gradient center should be red")
        XCTAssertEqual(arr[1], 255)
        XCTAssertGreaterThan(arr[2], 200, "Main radial gradient corner should be blue")
        XCTAssertEqual(arr[3], 255)
        XCTAssertGreaterThan(arr[4], 200, "Offscreen radial gradient center should be green")
        XCTAssertEqual(arr[5], 255)
    }

    func testLoadImageFromBase64PNGAndPadProfileRoundTrip() throws {
        let (ctx, engine) = try makeContext()
        // 1x1 solid red PNG (#ff0000)
        let redPngDataUrl = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"
        let result = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const c = CouchKit.canvas;
            c.width = 16; c.height = 16;
            const g = c.getContext('2d');
            g.clearRect(0, 0, 16, 16);

            let received = null;
            CouchKit.onPadProfile((slot, p) => { received = { slot, name: p.name, emoji: p.emoji, hasImg: !!p.avatarImage }; });
            __CK_DISPATCH('padmessage', {
              type: 'padmessage',
              slot: 2,
              raw: JSON.stringify({ type: 'couchkit:profile', name: 'Ada', emoji: '🦊', color: '#d4a84f', photo: '\(redPngDataUrl)' })
            });

            const prof = CouchKit.getPadProfile(2);
            if (prof && prof.avatarImage) {
              g.drawImage(prof.avatarImage, 0, 0, 16, 16);
            }
            const px = g.getImageData(8, 8, 1, 1).data;
            [received ? received.slot : -1, received ? received.name : '', received ? received.hasImg : false, px[0], px[1], px[2], px[3]];
        """)?.toArray()
        }
        let arr = try XCTUnwrap(result)
        XCTAssertEqual(arr[0] as? Int, 2)
        XCTAssertEqual(arr[1] as? String, "Ada")
        XCTAssertEqual(arr[2] as? Bool, true)
        XCTAssertEqual(arr[3] as? Int, 255)
        XCTAssertEqual(arr[4] as? Int, 0)
        XCTAssertEqual(arr[5] as? Int, 0)
        XCTAssertEqual(arr[6] as? Int, 255)
    }

    func testScaledDrawImageClippingAndPadBadge() throws {
        let (ctx, engine) = try makeContext()
        let result = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const main = CouchKit.canvas;
            main.width = 64; main.height = 64;
            const mg = main.getContext('2d');
            mg.clearRect(0, 0, 64, 64);

            // 64x64 offscreen split: left half red, right half green
            const off = document.createElement('canvas');
            off.width = 64; off.height = 64;
            const og = off.getContext('2d');
            og.fillStyle = '#ff0000'; og.fillRect(0, 0, 32, 64);
            og.fillStyle = '#00ff00'; og.fillRect(32, 0, 32, 64);

            // Scale 2x and shift left by 64px so only the green right half is visible on main
            mg.save();
            mg.translate(-64, 0);
            mg.scale(2, 2);
            mg.drawImage(off, 0, 0, 64, 64);
            mg.restore();

            const sample = mg.getImageData(32, 32, 1, 1).data;
            CouchKit.drawPadBadge(mg, 16, 16, 12, 'A', 'ps');
            const badgePx = mg.getImageData(16, 16, 1, 1).data;
            [sample[0], sample[1], sample[3], badgePx[3]];
        """)?.toArray() as? [Int]
        }
        let arr = try XCTUnwrap(result)
        XCTAssertLessThan(arr[0], 20, "Clipped scaled drawImage should show green half, not red")
        XCTAssertGreaterThan(arr[1], 220, "Clipped scaled drawImage should show green half")
        XCTAssertEqual(arr[2], 255)
        XCTAssertEqual(arr[3], 255, "drawPadBadge should paint opaque badge")
    }

    func testPerSeatHapticRouting() throws {
        let (ctx, engine) = try makeContext()
        var patternCalls: [(String, Int)] = []
        var msCalls: [(Int, Int)] = []

        let patternFn: @convention(block) (String, Int) -> Void = { kind, slot in
            patternCalls.append((kind, slot))
        }
        let msFn: @convention(block) (Int, Int) -> Void = { ms, slot in
            msCalls.append((ms, slot))
        }
        ctx.setObject(patternFn, forKeyedSubscript: "__CK_HAPTIC_PATTERN" as NSString)
        ctx.setObject(msFn, forKeyedSubscript: "__CK_REMOTE_HAPTIC" as NSString)

        withExtendedLifetime(engine) {
            _ = ctx.evaluateScript("""
                CouchKit.haptic('heavy');
                CouchKit.haptic('light', 2);
                CouchKit.haptic('error', -1);
                CouchKit.haptic('medium', NaN);
                CouchKit.haptic(40);
                CouchKit.haptic(25, 0);
                CouchKit.haptic(18, 5);
            """)
        }

        XCTAssertEqual(patternCalls.count, 3)
        XCTAssertEqual(patternCalls[0].0, "heavy")
        XCTAssertEqual(patternCalls[0].1, -1)
        XCTAssertEqual(patternCalls[1].0, "light")
        XCTAssertEqual(patternCalls[1].1, 2)
        XCTAssertEqual(patternCalls[2].0, "error")
        XCTAssertEqual(patternCalls[2].1, -1)

        XCTAssertEqual(msCalls.count, 3)
        XCTAssertEqual(msCalls[0].0, 40)
        XCTAssertEqual(msCalls[0].1, -1)
        XCTAssertEqual(msCalls[1].0, 25)
        XCTAssertEqual(msCalls[1].1, 0)
        XCTAssertEqual(msCalls[2].0, 18)
        XCTAssertEqual(msCalls[2].1, 5)
    }

    func testDrawPadBadgeRendersDistinctSiriGlyphs() throws {
        let (ctx, engine) = try makeContext()
        let result = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const c = CouchKit.canvas;
            c.width = 240; c.height = 60;
            const g = c.getContext('2d');
            g.clearRect(0, 0, 240, 60);
            const badges = ['A', 'X', 'MENU', 'SELECT', 'PLAY', 'BACK'];
            badges.forEach((b, i) => CouchKit.drawPadBadge(g, 20 + i * 40, 30, 16, b, 'siri'));
            function whiteCount(cx) {
              const d = g.getImageData(cx - 12, 18, 24, 24).data;
              let n = 0;
              for (let i = 0; i < d.length; i += 4) {
                if (d[i] > 210 && d[i + 1] > 210 && d[i + 2] > 210 && d[i + 3] > 200) n++;
              }
              return n;
            }
            function hashPatch(cx) {
              const d = g.getImageData(cx - 12, 18, 24, 24).data;
              let h = 2166136261 >>> 0;
              for (let i = 0; i < d.length; i += 4) {
                h = Math.imul(h ^ (d[i] > 180 ? 1 : 0), 16777619) >>> 0;
              }
              return h;
            }
            [
              whiteCount(20), whiteCount(60), whiteCount(100),
              hashPatch(20), hashPatch(60), hashPatch(100),
              hashPatch(140), hashPatch(180), hashPatch(220)
            ];
            """)?.toArray() as? [Int]
        }
        let arr = try XCTUnwrap(result)
        XCTAssertGreaterThan(arr[0], 30, "Siri A badge should paint crisp white dot")
        XCTAssertGreaterThan(arr[1], 30, "Siri X badge should paint crisp white play triangle")
        XCTAssertGreaterThan(arr[2], 20, "Siri MENU badge should paint crisp white chevron")
        XCTAssertNotEqual(arr[3], arr[4], "A and X glyphs must be visually distinct")
        XCTAssertNotEqual(arr[4], arr[5], "X and MENU glyphs must be visually distinct")
        XCTAssertEqual(arr[3], arr[6], "SELECT alias must match A glyph")
        XCTAssertEqual(arr[4], arr[7], "PLAY alias must match X glyph")
        XCTAssertEqual(arr[5], arr[8], "BACK alias must match MENU glyph")
    }

    func testGetGamepadsResetsDisconnectedCachedGamepadObject() throws {
        let (ctx, engine) = try makeContext()
        var connected = true
        let pollFn: @convention(block) (JSValue) -> Int = { arrVal in
            guard let ctxRef = ctx.jsGlobalContextRef,
                  let objRef = JSValueToObject(ctxRef, arrVal.jsValueRef, nil),
                  let rawPtr = JSObjectGetTypedArrayBytesPtr(ctxRef, objRef, nil) else { return 0 }
            let byteOff = JSObjectGetTypedArrayByteOffset(ctxRef, objRef, nil)
            let dst = rawPtr.advanced(by: byteOff).assumingMemoryBound(to: Double.self)
            for i in 0..<(4 * 23) { dst[i] = 0.0 }
            if connected {
                dst[0] = 1.0
                dst[1] = 0.0
                dst[2] = 0.75
                dst[6] = 1.0
            }
            return connected ? 1 : 2
        }
        let metaFn: @convention(block) () -> [[String: Any]] = {
            [[
                "id": connected ? "Siri Remote" : "",
                "mapping": "standard",
                "remote": false,
                "isMicroGamepad": connected,
                "style": connected ? "siri" : "xbox",
            ]]
        }
        ctx.setObject(pollFn, forKeyedSubscript: "__CK_POLL_PADS" as NSString)
        ctx.setObject(metaFn, forKeyedSubscript: "__CK_GET_PAD_META" as NSString)

        let res = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const first = navigator.getGamepads()[0];
            const before = [first.connected, first.isMicroGamepad, first.style, first.axes[0], first.buttons[0].pressed];
            globalThis.__cached = first;
            before;
            """)?.toArray()
        }
        XCTAssertEqual(res?[0] as? Bool, true)
        XCTAssertEqual(res?[1] as? Bool, true)
        XCTAssertEqual(res?[2] as? String, "siri")
        XCTAssertEqual(res?[3] as? Double, 0.75)
        XCTAssertEqual(res?[4] as? Bool, true)

        connected = false
        let after = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            const list = navigator.getGamepads();
            [list[0] === null, globalThis.__cached.connected, globalThis.__cached.axes[0], globalThis.__cached.buttons[0].pressed];
            """)?.toArray()
        }
        XCTAssertEqual(after?[0] as? Bool, true)
        XCTAssertEqual(after?[1] as? Bool, false, "cached Gamepad reference must mark connected=false on disconnect")
        XCTAssertEqual(after?[2] as? Double, 0.0)
        XCTAssertEqual(after?[3] as? Bool, false)
    }

    #if os(macOS)
    func testWebPlayerSetFrameRateReachesFirstFrame() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let html = try String(contentsOf: root.appendingPathComponent("Examples/web-play.html"), encoding: .utf8)
        let start = try XCTUnwrap(html.range(of: "window.CouchKit = {")).lowerBound
        let end = try XCTUnwrap(html[start...].range(of: "\n  };")).upperBound
        let ctx = try XCTUnwrap(JSContext())
        let result = ctx.evaluateScript("""
        const window = globalThis, canvas = {};
        let nextFrame;
        function requestAnimationFrame(callback) { nextFrame = callback; }
        \(html[start..<end])
        let rendered = false;
        const refused = CouchKit.setFrameRate(30) === null && CouchKit.setFrameRate(0) === null;
        requestAnimationFrame(() => { rendered = true; });
        nextFrame(0);
        rendered && refused;
        """)
        XCTAssertNil(ctx.exception)
        XCTAssertEqual(result?.toBool(), true)
    }
    #endif

    func testSetFrameRateShimReturnsAppliedRateOrNull() throws {
        let (ctx, engine) = try makeContext()
        var jsException: String?
        ctx.exceptionHandler = { _, exc in jsException = exc?.toString() }
        // Without a native hook installed, setFrameRate is a safe no-op that reports null.
        let withoutHost = withExtendedLifetime(engine) {
            ctx.evaluateScript("CouchKit.setFrameRate(30) === null && CouchKit.setFrameRate(0) === null")?.toBool()
        }
        XCTAssertEqual(withoutHost, true)
        XCTAssertNil(jsException, "setFrameRate without native hook should not throw: \(jsException ?? "")")

        var recorded: [Double] = []
        let setFrameRateFn: @convention(block) (Double) -> Int = { requested in
            recorded.append(requested)
            return requested == 0 ? 60 : (CouchFrameRate.resolve(requested, displayMaximum: 60) ?? 0)
        }
        ctx.setObject(setFrameRateFn, forKeyedSubscript: "__CK_SET_FRAME_RATE" as NSString)

        let results = withExtendedLifetime(engine) {
            ctx.evaluateScript("""
            JSON.stringify([30, 60, 0, 0.49, 45, 24, 29.97, 1001, -1, NaN, Infinity, null, undefined, '60']
              .map((fps) => CouchKit.setFrameRate(fps)))
            """)?.toString()
        }
        XCTAssertNil(jsException, "setFrameRate with native hook should not throw: \(jsException ?? "")")
        XCTAssertEqual(results, "[30,60,60,15,60,20,30,60,null,null,null,null,null,null]")
        let strictlyNull = withExtendedLifetime(engine) {
            ctx.evaluateScript("[-1, NaN, Infinity, null, undefined, '60'].every((fps) => CouchKit.setFrameRate(fps) === null)")?.toBool()
        }
        XCTAssertEqual(strictlyNull, true, "refused requests return exactly null, not undefined")
        XCTAssertEqual(recorded, [30, 60, 0, 0.49, 45, 24, 29.97, 1001], "the shim forwards only finite, non-negative numbers")
    }

    #if os(macOS)
    func testPreviewHostSetFrameRateClampsUpdatesCallbackAndResetsOnReload() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ck-preview-fps-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let scriptURL = dir.appendingPathComponent("game.ts")
        try """
        CouchKit.setFrameRate(30);
        const ctx = document.getElementById('game')!.getContext('2d')!;
        (globalThis as any).__clockSamples = [] as Array<[number, number]>;
        requestAnimationFrame(function loop(now: number) {
          (globalThis as any).__clockSamples.push([now, performance.now()]);
          ctx.fillStyle = '#0f172a';
          ctx.fillRect(0, 0, 1280, 720);
          requestAnimationFrame(loop);
        });
        """.write(to: scriptURL, atomically: true, encoding: .utf8)

        let host = try PreviewHost(
            scriptPath: scriptURL.path,
            title: "FPS Test",
            port: 0,
            maxSeats: 4,
            headless: true
        )
        XCTAssertEqual(host.targetFramesPerSecond, 30)
        XCTAssertEqual(host.tickIntervalSeconds, 1.0 / 30.0, accuracy: 1e-9)

        // Headless performance.now() must track the simulated rAF timestamp across frames.
        let stepMs = host.tickIntervalSeconds * 1000.0
        _ = host.tick(nowMs: 0.0)
        _ = host.tick(nowMs: stepMs)
        let samples = host.jsCtx.evaluateScript("globalThis.__clockSamples")?.toArray() as? [[Double]]
        XCTAssertEqual(samples?.count, 2)
        if let samples = samples, samples.count == 2 {
            XCTAssertEqual(samples[0][0], 0.0, accuracy: 1e-6)
            XCTAssertEqual(samples[0][1], 0.0, accuracy: 1e-6)
            XCTAssertEqual(samples[1][0], 1000.0 / 30.0, accuracy: 1e-6)
            XCTAssertEqual(samples[1][1], 1000.0 / 30.0, accuracy: 1e-6)
        }

        var observedRates: [Int] = []
        host.onFrameRateChange = { fps in observedRates.append(fps) }

        XCTAssertEqual(host.jsCtx.evaluateScript("CouchKit.setFrameRate(60)")?.toInt32(), 60)
        XCTAssertEqual(host.targetFramesPerSecond, 60)
        XCTAssertEqual(host.tickIntervalSeconds, 1.0 / 60.0, accuracy: 1e-9)

        XCTAssertEqual(host.jsCtx.evaluateScript("CouchKit.setFrameRate(240)")?.toInt32(), 60)
        XCTAssertEqual(host.targetFramesPerSecond, 60, "requests above the display rate cap at 60 in preview")

        XCTAssertEqual(host.jsCtx.evaluateScript("CouchKit.setFrameRate(24)")?.toInt32(), 20)
        XCTAssertEqual(host.targetFramesPerSecond, 20, "24 snaps to the nearest even divisor, 20")
        XCTAssertEqual(host.tickIntervalSeconds, 1.0 / 20.0, accuracy: 1e-9)

        XCTAssertEqual(host.jsCtx.evaluateScript("CouchKit.setFrameRate(0)")?.toInt32(), 60)
        XCTAssertEqual(host.targetFramesPerSecond, 60, "0 restores the 60 fps default from 20")
        XCTAssertEqual(host.tickIntervalSeconds, 1.0 / 60.0, accuracy: 1e-9)

        XCTAssertEqual(host.jsCtx.evaluateScript("CouchKit.setFrameRate(24)")?.toInt32(), 20)
        XCTAssertEqual(host.jsCtx.evaluateScript("CouchKit.setFrameRate(-5) === null")?.toBool(), true)
        XCTAssertEqual(host.targetFramesPerSecond, 20, "a refused request leaves the rate unchanged")
        XCTAssertEqual(observedRates, [60, 20, 60, 20])

        // Failed reload calling setFrameRate before throwing must not leak into live host.
        try """
        CouchKit.setFrameRate(15);
        throw new Error('broken reload');
        """.write(to: scriptURL, atomically: true, encoding: .utf8)
        XCTAssertFalse(host.reload())
        XCTAssertEqual(host.targetFramesPerSecond, 20)

        // Clean reload without setFrameRate resets back to 60 fps default.
        try """
        const ctx = document.getElementById('game')!.getContext('2d')!;
        ctx.fillStyle = '#1e293b';
        ctx.fillRect(0, 0, 1280, 720);
        """.write(to: scriptURL, atomically: true, encoding: .utf8)
        XCTAssertTrue(host.reload())
        XCTAssertEqual(host.targetFramesPerSecond, 60)
    }
    #endif

    func testBrowserSampleMethodsAreNoOps() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let html = try String(contentsOf: root.appendingPathComponent("Examples/web-play.html"), encoding: .utf8)
        let start = try XCTUnwrap(html.range(of: "playSound() {"))
        let end = try XCTUnwrap(html.range(of: "setSfxVolume(", range: start.lowerBound..<html.endIndex))
        let context = try XCTUnwrap(JSContext())
        context.evaluateScript("const kit = { \(html[start.lowerBound..<end.lowerBound]) };")
        XCTAssertNil(context.exception)
        for call in ["playSound('dice', 1, { priority: 10 })", "stopSound('dice')", "stopSound()"] {
            let result = context.evaluateScript("kit.\(call)")
            XCTAssertNil(context.exception)
            XCTAssertTrue(result?.isUndefined == true)
        }
    }

    func testPlaySoundAndStopSoundShimForwarding() throws {
        let (ctx, engine) = try makeContext()
        var jsException: String?
        ctx.exceptionHandler = { _, exc in jsException = exc?.toString() }

        // Safe no-ops when no audio bridge is installed.
        withExtendedLifetime(engine) {
            ctx.evaluateScript("CouchKit.playSound('coin'); CouchKit.playSound('coin', 0.5, { priority: 2 }); CouchKit.stopSound('coin'); CouchKit.stopSound();")
        }
        XCTAssertNil(jsException, "playSound/stopSound without native hooks should not throw: \(jsException ?? "")")

        struct PlayCall: Equatable {
            let name: String
            let volume: Double
            let priority: Int
        }
        var plays: [PlayCall] = []
        var stops: [String?] = []

        let sampleFn: @convention(block) (String, Double, Int) -> Void = { name, vol, pri in
            plays.append(PlayCall(name: name, volume: vol, priority: pri))
        }
        let stopFn: @convention(block) (JSValue?) -> Void = { val in
            if let val, !val.isUndefined, !val.isNull, val.isString {
                stops.append(val.toString())
            } else {
                stops.append(nil)
            }
        }
        ctx.setObject(sampleFn, forKeyedSubscript: "__CK_AUDIO_SAMPLE" as NSString)
        ctx.setObject(stopFn, forKeyedSubscript: "__CK_AUDIO_STOP_SOUND" as NSString)

        withExtendedLifetime(engine) {
            ctx.evaluateScript("""
                CouchKit.playSound('hit');
                CouchKit.playSound('hit', 0.25);
                CouchKit.playSound('boss', 0.8, { priority: 7.9 });
                CouchKit.playSound('ambient', undefined, { priority: -2.4 });
                CouchKit.playSound('tick', 0.5, { priority: NaN });
                CouchKit.playSound('tick', 0.5, { priority: Infinity });
                CouchKit.playSound('tick', 0.5, { priority: '5' });
                CouchKit.playSound('tick', 0.5, null);
                CouchKit.playSound(null);
                CouchKit.playSound(123);
                CouchKit.stopSound('hit');
                CouchKit.stopSound();
                CouchKit.stopSound(null);
                CouchKit.stopSound(42);
                CouchKit.stopSound({});
            """)
        }

        XCTAssertNil(jsException, "playSound/stopSound with native hooks should not throw: \(jsException ?? "")")
        XCTAssertEqual(plays, [
            PlayCall(name: "hit", volume: 1.0, priority: 0),
            PlayCall(name: "hit", volume: 0.25, priority: 0),
            PlayCall(name: "boss", volume: 0.8, priority: 7),
            PlayCall(name: "ambient", volume: 1.0, priority: -2),
            PlayCall(name: "tick", volume: 0.5, priority: 0),
            PlayCall(name: "tick", volume: 0.5, priority: 0),
            PlayCall(name: "tick", volume: 0.5, priority: 0),
            PlayCall(name: "tick", volume: 0.5, priority: 0),
        ])
        XCTAssertEqual(stops, ["hit", nil, nil])

        let dtsURL = try XCTUnwrap(Bundle.module.url(forResource: "couchkit.d", withExtension: "ts"))
        let dts = try String(contentsOf: dtsURL, encoding: .utf8)
        XCTAssertTrue(dts.contains("interface CouchSoundOptions"))
        XCTAssertTrue(dts.contains("playSound(name: string, volume?: number, options?: CouchSoundOptions): void;"))
        XCTAssertTrue(dts.contains("stopSound(name?: string | null): void;"))
    }
}
