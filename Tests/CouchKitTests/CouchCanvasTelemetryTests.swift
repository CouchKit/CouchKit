import XCTest
import CoreGraphics
import IOSurface
import JavaScriptCore
@testable import CouchKit

final class CouchCanvasTelemetryTests: XCTestCase {
    private static let mainSlotBytes = 1280 * 720 * 4
    private static let redPngDataUrl = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC"

    private func makeContext(prefersIOSurface: Bool = true) throws -> (JSContext, CouchCanvasEngine) {
        let ctx = JSContext()!
        var lastException: String?
        ctx.exceptionHandler = { _, exc in
            lastException = exc?.toString()
        }
        let engine = CouchCanvasEngine(prefersIOSurface: prefersIOSurface)
        engine.install(into: ctx)
        let shim = try XCTUnwrap(CouchKitResources.loadBundledShim())
        ctx.evaluateScript(shim)
        XCTAssertNil(lastException, "Shim evaluation failed: \(lastException ?? "")")
        return (ctx, engine)
    }

    private func ints(_ ctx: JSContext, _ script: String) -> [Int]? {
        return ctx.evaluateScript(script)?.toArray() as? [Int]
    }

    // Renders a CGImage into a fresh RGBA8 premultipliedLast buffer (top-left origin) for exact comparison.
    private func rgbaBytes(of image: CGImage) -> [UInt8] {
        let w = image.width, h = image.height
        var out = [UInt8](repeating: 0, count: w * h * 4)
        out.withUnsafeMutableBytes { raw in
            let c = CGContext(
                data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            )!
            c.setBlendMode(.copy)
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return out
    }

    private func rgbaBytes(of surface: IOSurfaceRef) -> [UInt8] {
        IOSurfaceLock(surface, .readOnly, nil)
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let count = IOSurfaceGetBytesPerRow(surface) * IOSurfaceGetHeight(surface)
        let base = IOSurfaceGetBaseAddress(surface).assumingMemoryBound(to: UInt8.self)
        return Array(UnsafeBufferPointer(start: base, count: count))
    }

    private func expectedFrame(width: Int, height: Int, background: [UInt8],
                               rects: [(x: Int, y: Int, w: Int, h: Int, rgba: [UInt8])]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<(width * height) { out.replaceSubrange(i * 4..<i * 4 + 4, with: background) }
        for r in rects {
            for y in r.y..<(r.y + r.h) {
                for x in r.x..<(r.x + r.w) {
                    let i = (y * width + x) * 4
                    out.replaceSubrange(i..<i + 4, with: r.rgba)
                }
            }
        }
        return out
    }

    func testInitialMetricsReportDoubleBufferedMainCanvasOnly() throws {
        let (_, engine) = try makeContext()
        let m = engine.metrics()
        XCTAssertEqual(m.offscreenCount, 0)
        XCTAssertEqual(m.peakOffscreenCount, 0)
        XCTAssertEqual(m.offscreenBytes, 0)
        XCTAssertEqual(m.mainCanvasBytes, 2 * Self.mainSlotBytes)
        XCTAssertEqual(m.totalCanvasBytes, m.mainCanvasBytes)
        XCTAssertEqual(m.totalCanvasMB, Double(2 * Self.mainSlotBytes) / 1_048_576.0, accuracy: 1e-9)
        XCTAssertTrue(m.usesIOSurface)

        let (_, heapEngine) = try makeContext(prefersIOSurface: false)
        let hm = heapEngine.metrics()
        XCTAssertEqual(hm.mainCanvasBytes, 2 * Self.mainSlotBytes)
        XCTAssertFalse(hm.usesIOSurface)
    }

    func testOffscreenCreateResizeDisposeAndLoadImageTracking() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("""
                var a = document.createElement('canvas');
                var b = document.createElement('canvas');
            """)
            XCTAssertEqual(engine.metrics().offscreenCount, 0, "Unsized canvases own no pixel buffer")

            ctx.evaluateScript("a.width = 16; a.height = 8; b.width = 32; b.height = 32;")
            var m = engine.metrics()
            XCTAssertEqual(m.offscreenCount, 2)
            XCTAssertEqual(m.peakOffscreenCount, 2)
            XCTAssertEqual(m.offscreenBytes, (16 * 8 + 32 * 32) * 4)
            XCTAssertEqual(m.totalCanvasBytes, m.mainCanvasBytes + m.offscreenBytes)

            ctx.evaluateScript("a.width = 10; a.height = 10;")
            m = engine.metrics()
            XCTAssertEqual(m.offscreenCount, 2)
            XCTAssertEqual(m.offscreenBytes, (10 * 10 + 32 * 32) * 4)

            ctx.evaluateScript("a.width = 0; a.height = 0;")
            m = engine.metrics()
            XCTAssertEqual(m.offscreenCount, 1)
            XCTAssertEqual(m.peakOffscreenCount, 2)
            XCTAssertEqual(m.offscreenBytes, 32 * 32 * 4)

            // Native single-axis zero resize frees the buffer without recycling the id.
            ctx.evaluateScript("__CK_C_RESIZE(b._id, 0, 32);")
            m = engine.metrics()
            XCTAssertEqual(m.offscreenCount, 0)
            XCTAssertEqual(m.offscreenBytes, 0)
            XCTAssertEqual(m.peakOffscreenCount, 2)

            ctx.evaluateScript("b.width = 4; b.height = 4;")
            m = engine.metrics()
            XCTAssertEqual(m.offscreenCount, 1)
            XCTAssertEqual(m.offscreenBytes, 4 * 4 * 4)

            let meta = try XCTUnwrap(ints(ctx, "__CK_C_LOAD_IMAGE('\(Self.redPngDataUrl)');"))
            XCTAssertEqual(meta.count, 6, "id, width, height, needsRaw, sourceWidth, sourceHeight")
            m = engine.metrics()
            XCTAssertEqual(m.offscreenCount, 2)
            XCTAssertEqual(m.offscreenBytes, (4 * 4 + meta[1] * meta[2]) * 4)

            ctx.evaluateScript("var c3 = document.createElement('canvas'); c3.width = 2; c3.height = 2;")
            m = engine.metrics()
            XCTAssertEqual(m.offscreenCount, 3)
            XCTAssertEqual(m.peakOffscreenCount, 3)

            ctx.evaluateScript("__CK_C_RESIZE(\(meta[0]), 0, 0); b.width = 0; b.height = 0; c3.width = 0; c3.height = 0;")
            m = engine.metrics()
            XCTAssertEqual(m.offscreenCount, 0)
            XCTAssertEqual(m.offscreenBytes, 0)
            XCTAssertEqual(m.peakOffscreenCount, 3)
            XCTAssertEqual(m.totalCanvasBytes, m.mainCanvasBytes)
        }
    }

    func testPresentMainDrawableReturnsSurfaceOnlyWhenDirty() throws {
        let (ctx, engine) = try makeContext()
        withExtendedLifetime(engine) {
            ctx.evaluateScript("""
                const c = CouchKit.canvas;
                c.width = 32; c.height = 32;
                const g = c.getContext('2d');
                g.fillStyle = '#112233';
                g.fillRect(0, 0, 32, 32);
            """)
            let first = engine.presentMainDrawable()
            XCTAssertNotNil(first)
            XCTAssertEqual(CFGetTypeID(first as CFTypeRef), IOSurfaceGetTypeID())
            XCTAssertNil(engine.presentMainDrawable(), "Clean canvas must not re-present")

            ctx.evaluateScript("g.fillRect(0, 0, 4, 4);")
            let second = engine.presentMainDrawable()
            XCTAssertNotNil(second)
            XCTAssertNil(engine.presentMainDrawable())
            XCTAssertNil(engine.presentMainImage(), "Drawable and image presentation share dirty state")
        }

        let (heapCtx, heapEngine) = try makeContext(prefersIOSurface: false)
        withExtendedLifetime(heapEngine) {
            heapCtx.evaluateScript("CouchKit.canvas.getContext('2d').fillRect(0, 0, 8, 8);")
            let drawable = heapEngine.presentMainDrawable()
            XCTAssertNotNil(drawable)
            XCTAssertEqual(CFGetTypeID(drawable as CFTypeRef), CGImage.typeID, "Heap-backed canvas falls back to CGImage")
            XCTAssertNil(heapEngine.presentMainDrawable())
        }
    }

    func testIOSurfaceFramesStayPixelAccurateAcrossDrawableAndImagePresents() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            let w = 24, h = 16
            let bg: [UInt8] = [0x10, 0x20, 0x30, 0xFF]
            let red: [UInt8] = [0xFF, 0x00, 0x00, 0xFF]
            let green: [UInt8] = [0x00, 0xFF, 0x00, 0xFF]
            ctx.evaluateScript("""
                const c = CouchKit.canvas;
                c.width = \(w); c.height = \(h);
                const g = c.getContext('2d');
                g.fillStyle = '#102030';
                g.fillRect(0, 0, \(w), \(h));
                g.fillStyle = '#ff0000';
                g.fillRect(2, 3, 5, 4);
            """)
            XCTAssertTrue(engine.metrics().usesIOSurface)
            let frame1 = expectedFrame(width: w, height: h, background: bg, rects: [(2, 3, 5, 4, red)])

            let surface1 = try XCTUnwrap(engine.presentMainDrawable())
            XCTAssertEqual(CFGetTypeID(surface1 as CFTypeRef), IOSurfaceGetTypeID())
            XCTAssertEqual(rgbaBytes(of: surface1 as! IOSurfaceRef), frame1)

            // Reads after a drawable present come from the presented front buffer (lazy back-buffer sync).
            let readBack = try XCTUnwrap(ints(ctx, "Array.from(g.getImageData(3, 4, 1, 1).data);"))
            XCTAssertEqual(readBack, [0xFF, 0x00, 0x00, 0xFF])
            let blit = try XCTUnwrap(ints(ctx, """
                var off = document.createElement('canvas');
                off.width = 8; off.height = 8;
                var og = off.getContext('2d');
                og.drawImage(c, 2, 3, 4, 4, 0, 0, 4, 4);
                Array.from(og.getImageData(1, 1, 1, 1).data);
            """))
            XCTAssertEqual(blit, [0xFF, 0x00, 0x00, 0xFF])

            // A partial draw syncs the back buffer from the front and must not touch the presented surface.
            ctx.evaluateScript("g.fillStyle = '#00ff00'; g.fillRect(10, 8, 6, 5);")
            let frame2 = expectedFrame(width: w, height: h, background: bg,
                                       rects: [(2, 3, 5, 4, red), (10, 8, 6, 5, green)])
            let image2 = try XCTUnwrap(engine.presentMainImage())
            XCTAssertEqual(image2.width, w)
            XCTAssertEqual(image2.height, h)
            XCTAssertEqual(rgbaBytes(of: image2), frame2)

            ctx.evaluateScript("g.clearRect(0, 0, 4, 4);")
            var frame3 = frame2
            for y in 0..<4 { for x in 0..<4 { frame3.replaceSubrange((y * w + x) * 4..<(y * w + x) * 4 + 4, with: [0, 0, 0, 0]) } }
            let surface3 = try XCTUnwrap(engine.presentMainDrawable())
            XCTAssertEqual(rgbaBytes(of: surface3 as! IOSurfaceRef), frame3)
            XCTAssertEqual(rgbaBytes(of: image2), frame2, "Published CGImage stays immutable after later frames")
            XCTAssertEqual(rgbaBytes(of: try XCTUnwrap(engine.mainImage())), frame3)
        }
    }

    // Games end frames with a scale transform and the last path still set (canvas keeps it after fill). The
    // zero-copy swap must still happen and carry both, so the next frame draws exactly as if no present occurred.
    func testZeroCopySwapCarriesTransformAndPath() throws {
        let frameA = """
            const c = CouchKit.canvas;
            c.width = 32; c.height = 32;
            const g = c.getContext('2d');
            g.fillStyle = '#102030'; g.fillRect(0, 0, 32, 32);
            g.setTransform(0.5, 0, 0, 0.5, 0, 0);
            g.fillStyle = '#ff0000';
            g.beginPath(); g.moveTo(4, 4); g.lineTo(40, 4); g.lineTo(40, 30);
            g.fill();
        """
        let frameB = """
            g.lineTo(4, 30); g.closePath();
            g.fillStyle = 'rgba(0, 255, 0, 0.5)'; g.fill();
            g.fillRect(50, 50, 8, 8);
        """
        let (refCtx, refEngine) = try makeContext()
        let reference: [UInt8] = try withExtendedLifetime(refEngine) {
            refCtx.evaluateScript(frameA + frameB)
            return rgbaBytes(of: try XCTUnwrap(refEngine.mainImage()))
        }
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript(frameA)
            let drawable = try XCTUnwrap(engine.presentMainDrawable())
            XCTAssertEqual(CFGetTypeID(drawable as CFTypeRef), IOSurfaceGetTypeID(),
                           "A scaled transform and a pending path must not force the snapshot fallback")
            ctx.evaluateScript(frameB)
            XCTAssertNotNil(engine.presentMainDrawable())
            XCTAssertEqual(rgbaBytes(of: try XCTUnwrap(engine.mainImage())), reference)
        }
    }

    // A recycled slot must take the current transform absolutely, not as a correction relative to the extreme
    // transform it held when it was last active (precision loss used to leave it off by the whole translation).
    func testRecycledSlotTakesTheCurrentTransformAbsolutely() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("""
                const c = CouchKit.canvas; c.width = 32; c.height = 32;
                const g = c.getContext('2d');
                g.translate(1e16, 0); g.beginPath(); g.rect(0, 0, 1, 1); g.fill();
            """)
            XCTAssertNotNil(engine.presentMainDrawable())
            ctx.evaluateScript("g.resetTransform(); g.translate(1, 0); g.beginPath(); g.rect(0, 0, 1, 1); g.fill();")
            XCTAssertNotNil(engine.presentMainDrawable())
            ctx.evaluateScript("""
                g.clearRect(-1, 0, 40, 32);
                g.fillStyle = '#00ff00'; g.beginPath(); g.rect(10, 10, 4, 4); g.fill();
            """)
            let px = try XCTUnwrap(ints(ctx, "Array.from(g.getImageData(10, 10, 2, 1).data);"))
            XCTAssertEqual(px, [0, 0, 0, 0, 0, 255, 0, 255], "translate(1) still applies after the slot is recycled")
        }
    }

    func testCarriedPathKeepsDevicePrecisionUnderAHugeTransform() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("""
                const c = CouchKit.canvas; c.width = 32; c.height = 32;
                const g = c.getContext('2d');
                g.fillRect(0, 0, 1, 1);
                g.beginPath(); g.rect(11, 10, 2, 4); g.translate(1e16, 0);
            """)
            XCTAssertNotNil(engine.presentMainDrawable())
            ctx.evaluateScript("g.resetTransform(); g.clearRect(0, 0, 32, 32); g.fillStyle = '#00ff00'; g.fill();")
            let px = try XCTUnwrap(ints(ctx, "Array.from(g.getImageData(10, 11, 4, 1).data);"))
            XCTAssertEqual(px, [0, 0, 0, 0, 0, 255, 0, 255, 0, 255, 0, 255, 0, 0, 0, 0],
                           "the path built at identity survives the swap intact")
        }
    }

    private struct OverlaySnapshot {
        let changed: [CouchOverlayRect], reallocate: Bool, isBlank: Bool, target: Int, pixel: [UInt8]
    }
    private func overlay(_ engine: CouchCanvasEngine, x: Int = 0, y: Int = 0,
                         consumed: Bool = true) throws -> OverlaySnapshot {
        var snap: OverlaySnapshot?
        XCTAssertEqual(engine.withMainOverlayFrame { f in
            let at = y * f.rowBytes + x * 4
            snap = OverlaySnapshot(changed: f.changed, reallocate: f.reallocate, isBlank: f.isBlank, target: f.target,
                                   pixel: (0..<4).map { f.bytes[at + $0] })
            return consumed
        }, consumed)
        return try XCTUnwrap(snap)
    }
    private func tile(_ col: Int, _ row: Int, cols: Int = 1, rows: Int = 1) -> CouchOverlayRect {
        CouchOverlayRect(x: col * 32, y: row * 32, width: cols * 32, height: rows * 32)
    }

    func testOverlayRingCopiesReceiveOnlyTheDamageTheyMissed() throws {
        try XCTSkipUnless(CouchBitmapCanvas.overlayRingSize == 3, "expectations assume the default ring of 3")
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("""
                const c = CouchKit.canvas; c.width = 256; c.height = 128;
                const g = c.getContext('2d');
            """)
            var f = try overlay(engine)
            XCTAssertTrue(f.reallocate, "the first frame hands over every pixel")
            XCTAssertTrue(f.isBlank)
            XCTAssertEqual(f.target, 1)

            f = try overlay(engine)
            XCTAssertEqual(f.target, 1, "no damage: draw the same copy again")
            XCTAssertFalse(f.reallocate)
            XCTAssertEqual(f.changed, [], "nothing drawn, nothing sent")

            ctx.evaluateScript("g.fillStyle = '#ff0000'; g.fillRect(40, 40, 10, 10);")
            f = try overlay(engine, x: 45, y: 45)
            XCTAssertEqual(f.target, 2, "damage moves to the next copy")
            XCTAssertTrue(f.reallocate, "a copy's first use takes every pixel")
            XCTAssertFalse(f.isBlank)
            XCTAssertEqual(f.pixel, [255, 0, 0, 255])

            ctx.evaluateScript("g.fillRect(200, 40, 4, 4);")
            f = try overlay(engine)
            XCTAssertEqual(f.target, 0)
            XCTAssertTrue(f.reallocate)

            ctx.evaluateScript("g.fillRect(0, 0, 4, 4);")
            f = try overlay(engine)
            XCTAssertEqual(f.target, 1)
            XCTAssertEqual(f.changed, [tile(0, 0), tile(1, 1), tile(6, 1)],
                           "copy 1 catches up on everything since its last update, tile runs only")

            f = try overlay(engine)
            XCTAssertEqual(f.target, 1)
            XCTAssertEqual(f.changed, [], "an untouched frame re-sends nothing, even with pixels present")
            XCTAssertFalse(f.isBlank)

            ctx.evaluateScript("g.clearRect(32, 32, 32, 32);")
            f = try overlay(engine, x: 45, y: 45)
            XCTAssertEqual(f.target, 2)
            XCTAssertEqual(f.changed, [tile(0, 0), tile(1, 1), tile(6, 1)], "a clear is damage too")
            XCTAssertEqual(f.pixel, [0, 0, 0, 0])

            ctx.evaluateScript("g.fillRect(0, 64, 4, 4); g.fillRect(0, 96, 4, 4);")
            f = try overlay(engine)
            XCTAssertEqual(f.target, 0)
            XCTAssertEqual(f.changed, [tile(0, 0), tile(1, 1), tile(0, 2, rows: 2)],
                           "vertically adjacent runs over the same columns merge")

            ctx.evaluateScript("g.clearRect(0, 0, 256, 128);")
            f = try overlay(engine)
            XCTAssertEqual(f.target, 1)
            XCTAssertTrue(f.isBlank)
            XCTAssertEqual(f.changed, [tile(0, 0), tile(1, 1), tile(6, 1), tile(0, 2, rows: 2)],
                           "a whole-canvas clear damages exactly the tiles that held pixels")

            ctx.evaluateScript("c.width = 128;")
            f = try overlay(engine)
            XCTAssertTrue(f.reallocate, "a resize hands over every pixel again")
            XCTAssertEqual(engine.metrics().mainCanvasBytes, 2 * 128 * 128 * 4, "no extra presentation slots")

            ctx.evaluateScript("g.fillRect(0, 0, 4, 4);")
            _ = try overlay(engine)
            ctx.evaluateScript("g.fillRect(0, 0, 4, 4);")
            _ = try overlay(engine)
            ctx.evaluateScript("c.width = c.width;")
            f = try overlay(engine)
            XCTAssertTrue(f.reallocate, "replacing the bitmap at the same size still resends it")
        }
    }

    func testOverlayDamageCoversPathDrawsAndUnknownExtents() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("""
                const c = CouchKit.canvas; c.width = 256; c.height = 128;
                const g = c.getContext('2d');
            """)
            for _ in 0...CouchBitmapCanvas.overlayRingSize {
                ctx.evaluateScript("g.fillRect(0, 0, 1, 1);")
                _ = try overlay(engine)
            }
            for _ in 0..<CouchBitmapCanvas.overlayRingSize { _ = try overlay(engine) }
            ctx.evaluateScript("g.beginPath(); g.arc(112, 80, 4, 0, 7); g.fill();")
            var f = try overlay(engine)
            XCTAssertFalse(f.reallocate)
            XCTAssertTrue(f.changed.contains(tile(3, 2)), "\(f.changed)")
            XCTAssertFalse(f.changed.contains(tile(7, 3)))

            ctx.evaluateScript("g.putImageData(g.getImageData(0, 0, 8, 8), 220, 100);")
            f = try overlay(engine)
            XCTAssertFalse(f.changed.isEmpty, "putImageData reaches the overlay")
        }
    }

    // Replays each overlay frame into simulated ring textures, as the GL consumer does, and checks the copy it
    // would draw equals the canvas exactly.
    private final class RingReplay {
        var copies: [[UInt8]] = Array(repeating: [], count: CouchOverlayFrame.maxTargets)
        func frame(_ engine: CouchCanvasEngine, _ label: String, file: StaticString = #filePath, line: UInt = #line) {
            let ok = engine.withMainOverlayFrame { f -> Bool in
                let count = f.rowBytes * f.height
                let src = UnsafeBufferPointer(start: f.bytes, count: count)
                if f.reallocate || copies[f.target].count != count {
                    copies[f.target] = Array(src)
                } else {
                    for r in f.changed {
                        for y in r.y..<(r.y + r.height) {
                            let at = y * f.rowBytes + r.x * 4
                            copies[f.target].replaceSubrange(at..<(at + r.width * 4), with: src[at..<(at + r.width * 4)])
                        }
                    }
                }
                if copies[f.target] != Array(src) {
                    let diff = zip(copies[f.target], src).enumerated().first { $0.element.0 != $0.element.1 }!.offset / 4
                    XCTFail("\(label): drawn copy \(f.target) differs at (\(diff % f.width), \(diff / f.width))",
                            file: file, line: line)
                }
                return true
            }
            XCTAssertEqual(ok, true, label, file: file, line: line)
        }
    }

    private func replayRing(_ ctx: JSContext, _ engine: CouchCanvasEngine, _ steps: [(String, String)]) {
        let ring = RingReplay()
        for _ in 0...CouchBitmapCanvas.overlayRingSize {
            ctx.evaluateScript("g.fillStyle = '#ff0000'; g.fillRect(160, 64, 12, 12); g.fillRect(0, 100, 4, 4);")
            ring.frame(engine, "warm-up")
        }
        for (label, script) in steps {
            ctx.evaluateScript(script)
            ring.frame(engine, label)
            ring.frame(engine, label + " (again)")
        }
    }

    func testOverlayRingCopiesMatchTheCanvasAcrossTrickyWrites() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("const c = CouchKit.canvas; c.width = 256; c.height = 128; const g = c.getContext('2d');")
            let marks = String(repeating: "\\u030D", count: 12)
            replayRing(ctx, engine, [
                ("copy composite", "g.globalCompositeOperation = 'copy'; g.fillStyle = '#0000ff'; g.beginPath(); g.arc(10, 10, 4, 0, 7); g.fill(); g.globalCompositeOperation = 'source-over';"),
                ("redraw", "g.fillStyle = '#ff0000'; g.fillRect(160, 64, 12, 12);"),
                ("source-in", "g.globalCompositeOperation = 'source-in'; g.fillStyle = '#00ff00'; g.beginPath(); g.arc(166, 70, 3, 0, 7); g.fill(); g.globalCompositeOperation = 'source-over';"),
                ("stacked marks", "g.font = '28px sans-serif'; g.fillStyle = '#ffffff'; g.fillText('A\(marks)', 100, 96);"),
                ("stroked marks", "g.lineWidth = 2; g.strokeStyle = '#ffff00'; g.strokeText('A\(marks)', 200, 96);"),
                ("transformed clear", "g.save(); g.translate(150, 60); g.rotate(0.3); g.clearRect(0, 0, 30, 20); g.restore();"),
                ("clipped clear", "g.save(); g.beginPath(); g.arc(110, 80, 20, 0, 7); g.clip(); g.clearRect(0, 0, 256, 128); g.restore();"),
                ("whole clear", "g.clearRect(0, 0, 256, 128);"),
                ("putImageData", "g.fillRect(4, 4, 8, 8); g.putImageData(g.getImageData(0, 0, 16, 16), 200, 20);"),
            ])
        }
    }

    func testWholeCanvasClearAfterALayerSwapDamagesTheFrontCopy() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("const c = CouchKit.canvas; c.width = 256; c.height = 128; const g = c.getContext('2d');")
            let ring = RingReplay()
            for _ in 0...CouchBitmapCanvas.overlayRingSize {
                ctx.evaluateScript("g.fillStyle = '#ff0000'; g.fillRect(160, 64, 12, 12); g.fillRect(0, 100, 4, 4);")
                ring.frame(engine, "warm-up")
            }
            for _ in 0..<CouchBitmapCanvas.overlayRingSize {  // no copy still has the patch's tile pending
                ctx.evaluateScript("g.fillRect(0, 0, 4, 4);")
                ring.frame(engine, "settle")
            }
            XCTAssertNotNil(engine.presentMainDrawable(), "swaps to the back buffer, which syncs lazily")
            ctx.evaluateScript("g.clearRect(0, 0, 256, 128); g.fillRect(0, 0, 4, 4);")
            ring.frame(engine, "clear after swap")
        }
    }

    func testOverlayFramesSurviveCanvasChangesDuringTheCallback() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("const c = CouchKit.canvas; c.width = 256; c.height = 128; const g = c.getContext('2d');")
            let ring = RingReplay()
            for _ in 0...CouchBitmapCanvas.overlayRingSize { ctx.evaluateScript("g.fillRect(0, 0, 4, 4);"); ring.frame(engine, "warm-up") }
            XCTAssertEqual(engine.withMainOverlayFrame { _ in ctx.evaluateScript("g.fillRect(100, 60, 4, 4);"); return true }, true)
            ring.frame(engine, "a write during the callback is uploaded next frame")
            XCTAssertEqual(engine.withMainOverlayFrame { _ in ctx.evaluateScript("c.width = 128;"); return true }, true,
                           "a resize during the callback does not crash")
            let f = try overlay(engine)
            XCTAssertTrue(f.reallocate)
        }
    }

    func testNestedOverlayFramesAreRefused() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("const c = CouchKit.canvas; c.width = 256; c.height = 128; const g = c.getContext('2d');")
            let ring = RingReplay()
            for _ in 0...CouchBitmapCanvas.overlayRingSize { ctx.evaluateScript("g.fillRect(0, 0, 4, 4);"); ring.frame(engine, "warm-up") }
            var inner: Bool?
            XCTAssertEqual(engine.withMainOverlayFrame { _ in
                ctx.evaluateScript("g.fillRect(100, 60, 4, 4);")
                inner = engine.withMainOverlayFrame { _ in true }
                return true
            }, true)
            XCTAssertEqual(inner, false)
            ring.frame(engine, "after a refused nested frame")
        }
    }

    func testBlankClearAfterALayerSwapIsNotDamage() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("const c = CouchKit.canvas; c.width = 256; c.height = 128; const g = c.getContext('2d'); g.fillRect(100, 60, 4, 4);")
            XCTAssertNotNil(engine.presentMainDrawable())
            ctx.evaluateScript("g.clearRect(0, 0, 256, 128);")
            XCTAssertNotNil(engine.presentMainDrawable())
            let first = try overlay(engine)
            ctx.evaluateScript("g.clearRect(0, 0, 256, 128);")
            let f = try overlay(engine)
            XCTAssertEqual(f.target, first.target, "clearing a blank canvas is not damage, whatever the back buffer holds")
        }
    }

    func testBlankClearsDoNotCycleTheRing() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("const c = CouchKit.canvas; c.width = 256; c.height = 128; const g = c.getContext('2d');")
            let first = try overlay(engine)
            for _ in 0..<4 {
                ctx.evaluateScript("g.clearRect(0, 0, 256, 128);")
                let f = try overlay(engine)
                XCTAssertEqual(f.target, first.target)
                XCTAssertFalse(f.reallocate)
                XCTAssertEqual(f.changed, [])
            }
        }
    }

    func testResettingAFullTileMaskForgetsItsOldTiles() {
        var m = CanvasTileMask(width: 256, height: 128)
        m.mark(x0: 0, y0: 0, x1: 4, y1: 4)
        m.markAll()
        m.reset()
        m.mark(x0: 100, y0: 100, x1: 104, y1: 104)
        XCTAssertEqual(m.rects(), [CouchOverlayRect(x: 96, y: 96, width: 32, height: 32)])
    }

    func testHUDDiagnosticsLogAWindowWithoutCrashing() {
        let st = CouchBitmapCanvas.GState()
        for i in 0..<300 {
            CouchHUDDiagnostics.noteSync(bytes: 4096, full: i == 0 ? .noMask : nil)
            CouchHUDDiagnostics.noteTextTime("score", state: st, isStroke: false, onMain: true, ticks: 1000)
            CouchHUDDiagnostics.noteFullDamage("all Test:1")
            CouchHUDDiagnostics.endFrame()
        }
    }

    private func firstDifference(_ a: [Int]?, _ b: [Int]?, width: Int = 256) -> String? {
        guard let a, let b else { return "missing pixels" }
        if a == b { return nil }
        if a.count != b.count { return "sizes \(a.count) vs \(b.count)" }
        guard let i = zip(a, b).enumerated().first(where: { $0.element.0 != $0.element.1 })?.offset else { return nil }
        let p = i / 4
        return "pixel (\(p % width), \(p / width)) channel \(i % 4): \(a[i]) vs \(b[i])"
    }

    private func firstDifference(_ a: [UInt8], _ b: [UInt8], width: Int = 256, expectedCount: Int? = nil) -> String? {
        if let expectedCount, a.count != expectedCount || b.count != expectedCount {
            return "sizes \(a.count) vs \(b.count) (expected \(expectedCount))"
        }
        if a.isEmpty || b.isEmpty { return "empty pixels" }
        if a == b { return nil }
        if a.count != b.count { return "sizes \(a.count) vs \(b.count)" }
        guard let i = a.indices.first(where: { a[$0] != b[$0] }) else { return nil }
        let p = i / 4
        return "pixel (\(p % width), \(p / width)) channel \(i % 4): \(a[i]) vs \(b[i])"
    }

    private func jsImageDataBytes(_ ctx: JSContext, width: Int = 256, height: Int = 128) throws -> [UInt8] {
        let val = try XCTUnwrap(ctx.evaluateScript("g.getImageData(0, 0, \(width), \(height)).data"),
                                "getImageData returned nil")
        let ctxRef = ctx.jsGlobalContextRef
        var exc: JSValueRef?
        let kind = JSValueGetTypedArrayType(ctxRef, val.jsValueRef, &exc)
        XCTAssertNil(exc, "JSValueGetTypedArrayType threw")
        XCTAssertEqual(kind, kJSTypedArrayTypeUint8ClampedArray, "expected Uint8ClampedArray from getImageData().data")
        let obj = try XCTUnwrap(JSValueToObject(ctxRef, val.jsValueRef, &exc), "getImageData().data is not an object")
        XCTAssertNil(exc, "JSValueToObject threw")
        let expected = width * height * 4
        let byteLength = JSObjectGetTypedArrayByteLength(ctxRef, obj, &exc)
        XCTAssertNil(exc, "JSObjectGetTypedArrayByteLength threw")
        XCTAssertEqual(byteLength, expected, "unexpected getImageData byte length")
        let ptr = try XCTUnwrap(JSObjectGetTypedArrayBytesPtr(ctxRef, obj, &exc), "getImageData bytes pointer is nil")
        XCTAssertNil(exc, "JSObjectGetTypedArrayBytesPtr threw")
        return Array(UnsafeRawBufferPointer(start: ptr, count: byteLength))
    }

    private static let trickySteps: [String] = [
        "g.fillStyle = '#ff0000'; g.fillRect(160, 64, 12, 12); g.fillRect(0, 100, 4, 4);",
        "g.fillStyle = '#00ff00'; g.beginPath(); g.arc(40, 40, 9, 0, 7); g.fill();",
        "g.globalCompositeOperation = 'copy'; g.fillStyle = '#0000ff'; g.beginPath(); g.arc(10, 10, 4, 0, 7); g.fill(); g.globalCompositeOperation = 'source-over';",
        "g.fillStyle = '#ffffff'; g.font = '28px sans-serif'; g.fillText('A' + '\\u030D'.repeat(12), 100, 96);",
        "g.save(); g.translate(150, 60); g.rotate(0.3); g.clearRect(0, 0, 30, 20); g.restore();",
        "g.fillRect(200, 10, 30, 30); g.putImageData(g.getImageData(190, 0, 40, 40), 20, 70);",
        "g.clearRect(0, 0, 256, 128);",
        "g.fillStyle = '#ff00ff'; g.fillRect(64, 32, 64, 64);",
        "g.clearRect(70, 40, 10, 10);",
    ]

    // Each step takes drawImage's CoreGraphics path (rotation, smoothing, shadow, composites, clips, self-draws),
    // which marks only the destination's extent as damage.
    private static let sourceSetup = """
    var sCanvas = document.createElement('canvas'); sCanvas.width = 20; sCanvas.height = 20; var s = sCanvas.getContext('2d');
    s.fillStyle = '#ff8000'; s.fillRect(0, 0, 20, 20); s.fillStyle = '#0040ff'; s.fillRect(3, 3, 9, 14);
    s.fillStyle = 'rgba(0,255,0,0.5)'; s.fillRect(10, 0, 10, 8);
    """
    private static let slowDrawImageSteps: [(String, String)] = [
        ("rotated", "g.save(); g.translate(120, 50); g.rotate(0.4); g.drawImage(sCanvas, -10, -10); g.restore();"),
        ("smoothed fractional scale", "g.imageSmoothingEnabled = true; g.drawImage(sCanvas, 30.3, 20.7, 33.1, 17.9); g.imageSmoothingEnabled = false;"),
        ("shadow", "g.shadowColor = 'rgba(0,0,0,0.8)'; g.shadowBlur = 6; g.shadowOffsetX = 9; g.shadowOffsetY = -7; g.drawImage(sCanvas, 180, 40); g.shadowColor = 'rgba(0,0,0,0)'; g.shadowBlur = 0; g.shadowOffsetX = 0; g.shadowOffsetY = 0;"),
        ("copy composite", "g.globalCompositeOperation = 'copy'; g.drawImage(sCanvas, 200, 90); g.globalCompositeOperation = 'source-over';"),
        ("lighter scaled", "g.globalCompositeOperation = 'lighter'; g.drawImage(sCanvas, 0, 0, 20, 20, 60, 70, 45, 30); g.globalCompositeOperation = 'source-over';"),
        ("alpha flipped", "g.globalAlpha = 0.5; g.save(); g.scale(-1, 1); g.imageSmoothingEnabled = true; g.drawImage(sCanvas, -140, 96, 27.5, 22); g.restore(); g.imageSmoothingEnabled = false; g.globalAlpha = 1;"),
        ("self draw", "g.drawImage(c, 0, 0, 64, 32, 140, 90, 64, 32);"),
        ("clipped arc", "g.save(); g.beginPath(); g.arc(40, 90, 14, 0, 7); g.clip(); g.imageSmoothingEnabled = true; g.drawImage(sCanvas, 22, 72, 37, 37); g.restore(); g.imageSmoothingEnabled = false;"),
        ("partly off canvas", "g.imageSmoothingEnabled = true; g.drawImage(sCanvas, 240, 115, 41, 41); g.imageSmoothingEnabled = false;"),
        ("cancelled huge translate", "g.save(); g.translate(0, 2 ** 61); g.translate(0, -(2 ** 61)); g.scale(-1, 1); g.globalCompositeOperation = 'lighter'; g.drawImage(sCanvas, -64.25, -48); g.restore();"),
        ("small redraw", "g.fillStyle = '#ffffff'; g.fillRect(2, 2, 3, 3);"),
    ]

    // A whole-canvas clear zeroes only the tiles marked as possibly holding pixels, so every slow drawImage on a blank
    // canvas must be fully erased by one.
    func testWholeCanvasClearErasesEverySlowDrawImage() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("const c = CouchKit.canvas; c.width = 256; c.height = 128; const g = c.getContext('2d');")
            ctx.evaluateScript(Self.sourceSetup)
            let expectedBytes = 256 * 128 * 4
            let zero = [UInt8](repeating: 0, count: expectedBytes)
            for (label, step) in Self.slowDrawImageSteps {
                ctx.evaluateScript("g.clearRect(0, 0, 256, 128);")
                _ = engine.presentMainDrawable()
                ctx.evaluateScript("g.clearRect(0, 0, 256, 128);")
                ctx.evaluateScript(step)
                ctx.evaluateScript("g.clearRect(0, 0, 256, 128);")
                let bytes = try jsImageDataBytes(ctx, width: 256, height: 128)
                XCTAssertEqual(bytes.count, expectedBytes, "\(label): unexpected getImageData byte count")
                if bytes != zero, let left = bytes.firstIndex(where: { $0 != 0 }) {
                    XCTFail("\(label): a pixel survived the clear at byte \(left)")
                }
            }
        }
    }

    func testSlowDrawImageDamageKeepsTheSwapChainAndRingsExact() throws {
        let (ctx, engine) = try makeContext()
        let (refCtx, refEngine) = try makeContext()
        try withExtendedLifetime((engine, refEngine)) {
            for c in [ctx, refCtx] {
                c.evaluateScript("const c = CouchKit.canvas; c.width = 256; c.height = 128; const g = c.getContext('2d');")
                c.evaluateScript(Self.sourceSetup)
                c.evaluateScript("g.fillStyle = '#204060'; g.fillRect(0, 0, 256, 128);")
            }
            let expectedBytes = 256 * 128 * 4
            for (label, step) in Self.slowDrawImageSteps {
                ctx.evaluateScript(step)
                refCtx.evaluateScript(step)
                for k in 0..<CouchBitmapCanvas.overlayRingSize + 1 {  // cycle every slot through a sync
                    _ = engine.presentMainDrawable()
                    ctx.evaluateScript("g.fillStyle = '#123456'; g.fillRect(250, 120, 2, 2);")
                    refCtx.evaluateScript("g.fillStyle = '#123456'; g.fillRect(250, 120, 2, 2);")
                    XCTAssertNil(firstDifference(try jsImageDataBytes(ctx), try jsImageDataBytes(refCtx),
                                                 expectedCount: expectedBytes), "\(label), swap \(k)")
                }
            }
        }
        let (ctx2, engine2) = try makeContext()
        try withExtendedLifetime(engine2) {
            ctx2.evaluateScript("const c = CouchKit.canvas; c.width = 256; c.height = 128; const g = c.getContext('2d');")
            ctx2.evaluateScript(Self.sourceSetup)
            replayRing(ctx2, engine2, Self.slowDrawImageSteps)
        }
        let (ctx3, engine3) = try makeContext()
        try withExtendedLifetime(engine3) {
            ctx3.evaluateScript("const c = CouchKit.canvas; c.width = 256; c.height = 128; const g = c.getContext('2d');")
            ctx3.evaluateScript(Self.sourceSetup)
            ctx3.evaluateScript("g.fillStyle = '#204060'; g.fillRect(0, 0, 256, 128);")
            for (label, step) in Self.slowDrawImageSteps {
                ctx3.evaluateScript(step)
                for k in 0..<CouchBitmapCanvas.overlayRingSize + 1 {
                    let (_, bytes, _) = try surfaceFrame(engine3)
                    let canvasNow = rgbaBytes(of: try XCTUnwrap(engine3.mainImage()))
                    XCTAssertNil(firstDifference(bytes, canvasNow, expectedCount: 256 * 128 * 4), "surface \(label), frame \(k)")
                    ctx3.evaluateScript("g.fillStyle = '#123456'; g.fillRect(250, 120, 2, 2);")
                }
            }
        }
    }

    func testSwappedCanvasStaysIdenticalToOneThatNeverSwaps() throws {
        let (ctx, engine) = try makeContext()
        let (refCtx, refEngine) = try makeContext()
        try withExtendedLifetime((engine, refEngine)) {
            for c in [ctx, refCtx] { c.evaluateScript("const c = CouchKit.canvas; c.width = 256; c.height = 128; const g = c.getContext('2d');") }
            let expectedBytes = 256 * 128 * 4
            for (i, step) in Self.trickySteps.enumerated() {
                ctx.evaluateScript(step)
                refCtx.evaluateScript(step)
                _ = engine.presentMainDrawable()
                XCTAssertNil(firstDifference(try jsImageDataBytes(ctx), try jsImageDataBytes(refCtx),
                                             expectedCount: expectedBytes), "after step \(i)")
                ctx.evaluateScript("g.fillStyle = '#123456'; g.fillRect(250, 120, 2, 2);")  // forces the back buffer to sync
                refCtx.evaluateScript("g.fillStyle = '#123456'; g.fillRect(250, 120, 2, 2);")
                XCTAssertNil(firstDifference(try jsImageDataBytes(ctx), try jsImageDataBytes(refCtx),
                                             expectedCount: expectedBytes), "after step \(i) and a partial draw")
            }
        }
    }

    private func surfaceFrame(_ engine: CouchCanvasEngine) throws -> (IOSurfaceRef, [UInt8], CouchOverlayFrame) {
        var out: (IOSurfaceRef, [UInt8], CouchOverlayFrame)?
        XCTAssertEqual(engine.withMainOverlayFrame(preferSurface: true) { f in
            if let s = f.surface { out = (s, rgbaBytes(of: s), f) }
            return true
        }, true)
        return try XCTUnwrap(out, "a surface frame")
    }

    func testSurfaceFramesHandOverTheCurrentPixelsWithoutReusingASurfaceInUse() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("const c = CouchKit.canvas; c.width = 256; c.height = 128; const g = c.getContext('2d');")
            var held: [(IOSurfaceRef, [UInt8])] = []
            var previous: IOSurfaceRef?
            for (i, step) in Self.trickySteps.enumerated() {
                ctx.evaluateScript(step)
                let (s, bytes, f) = try surfaceFrame(engine)
                let canvasNow = rgbaBytes(of: try XCTUnwrap(engine.mainImage()))  // premultiplied, like the surface
                XCTAssertNil(firstDifference(bytes, canvasNow, expectedCount: 256 * 128 * 4), "surface vs canvas after step \(i)")
                XCTAssertTrue(f.changed.isEmpty)
                if let previous { XCTAssertFalse(s === previous, "damage publishes a new front") }
                for (h, _) in held { XCTAssertFalse(s === h, "a surface the GPU holds is never drawn into again") }
                let (again, _, _) = try surfaceFrame(engine)
                XCTAssertTrue(again === s, "no damage: the same surface again")
                IOSurfaceIncrementUseCount(s)  // as the GL consumer does until its fence signals
                held.append((s, bytes))
                if held.count > 2 { let (old, _) = held.removeFirst(); IOSurfaceDecrementUseCount(old) }
                for (h, b) in held { XCTAssertNil(firstDifference(rgbaBytes(of: h), b, expectedCount: 256 * 128 * 4), "a held surface keeps its pixels") }
                previous = s
            }
            for (h, _) in held { IOSurfaceDecrementUseCount(h) }
            let f = try overlay(engine)
            XCTAssertTrue(f.reallocate, "the upload ring missed the zero-copy frames, so it starts over")
        }
    }

    func testDiscardedPresentedImagesDoNotGrowThePool() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            for i in 0..<4 {
                ctx.evaluateScript("CouchKit.canvas.getContext('2d').fillRect(\(i * 10), 0, 8, 8);")
                XCTAssertNotNil(engine.presentMainImage())
            }
            XCTAssertEqual(engine.metrics().mainCanvasBytes, 2 * Self.mainSlotBytes, "two slots are enough when nothing holds old images")
        }
    }

    func testSnapshotsAfterAZeroCopyFrameShowItsPixels() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("const c = CouchKit.canvas; c.width = 256; c.height = 128; const g = c.getContext('2d'); g.fillStyle = '#ff0000'; g.fillRect(10, 10, 40, 40);")
            XCTAssertNotNil(engine.presentMainImage())
            ctx.evaluateScript("g.fillStyle = '#00ff00'; g.fillRect(100, 10, 40, 40);")
            let (_, published, _) = try surfaceFrame(engine)
            let snapshot = rgbaBytes(of: try XCTUnwrap(engine.mainImage())).map(Int.init)
            XCTAssertNil(firstDifference(snapshot, published.map(Int.init)), "not the image presented before")
        }
    }

    func testARejectedZeroCopyFrameHandsTheLayerTheCurrentPixels() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("const c = CouchKit.canvas; c.width = 256; c.height = 128; const g = c.getContext('2d'); g.fillStyle = '#ff0000'; g.fillRect(10, 10, 40, 40);")
            let (_, published, _) = try surfaceFrame(engine)
            XCTAssertEqual(engine.withMainOverlayFrame(preferSurface: true) { _ in false }, false)
            let drawable = try XCTUnwrap(engine.presentMainDrawable())
            XCTAssertNil(firstDifference(rgbaBytes(of: drawable as! IOSurfaceRef).map(Int.init), published.map(Int.init)),
                         "the layer gets the canvas, not a back buffer that never synced")
        }
    }

    func testSnapshotsDoNotHideAnUpdateFromTheLayer() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("const g = CouchKit.canvas.getContext('2d'); g.fillRect(0, 0, 4, 4);")
            XCTAssertNotNil(engine.presentMainDrawable())
            ctx.evaluateScript("g.fillRect(8, 8, 4, 4);")
            XCTAssertNotNil(engine.mainImage())
            XCTAssertNotNil(engine.presentMainDrawable(), "the snapshot's pixels were never published")
            XCTAssertNil(engine.presentMainDrawable())
        }
    }

    func testOverlayChangesSurviveSnapshotsAndRejectedFrames() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("""
                const c = CouchKit.canvas; c.width = 64; c.height = 64;
                const g = c.getContext('2d');
            """)
            for _ in 0...CouchBitmapCanvas.overlayRingSize {  // every copy in use
                ctx.evaluateScript("g.fillRect(0, 0, 1, 1);")
                _ = try overlay(engine)
            }
            ctx.evaluateScript("g.fillRect(40, 40, 4, 4);")
            XCTAssertNotNil(engine.mainImage(), "a snapshot, as drawImage's slow path takes")
            var f = try overlay(engine)
            XCTAssertFalse(f.reallocate)
            XCTAssertTrue(f.changed.contains(tile(1, 1)), "a snapshot does not swallow the overlay update")

            ctx.evaluateScript("g.fillRect(0, 0, 4, 4);")
            XCTAssertNotNil(engine.presentMainDrawable())
            XCTAssertNil(engine.presentMainDrawable(), "nothing new for the layer")
            _ = try overlay(engine)  // GL takes over and the controller empties the layer
            f = try overlay(engine, consumed: false)
            XCTAssertNotNil(engine.presentMainDrawable(), "a rejected frame is handed to the layer even when unchanged")
            f = try overlay(engine, consumed: false)
            XCTAssertNil(engine.presentMainDrawable(), "while it stays on the layer, an unchanged HUD is not republished")
            ctx.evaluateScript("g.fillRect(8, 8, 4, 4);")
            XCTAssertNotNil(engine.mainImage())
            f = try overlay(engine, consumed: false)
            XCTAssertNotNil(engine.presentMainDrawable(), "a snapshot does not stand in for publishing to the layer")
            f = try overlay(engine)
            XCTAssertTrue(f.reallocate, "after a rejected frame everything is resent")
            f = try overlay(engine)
            XCTAssertFalse(f.reallocate)
            XCTAssertEqual(f.changed, [])
        }
    }

    func testRetainedPresentedImagesGrowMainPoolAndMetricsReflectIt() throws {
        let (ctx, engine) = try makeContext()
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("CouchKit.canvas.getContext('2d').fillRect(0, 0, 8, 8);")
            let held1 = try XCTUnwrap(engine.presentMainImage())
            ctx.evaluateScript("CouchKit.canvas.getContext('2d').fillRect(0, 0, 8, 8);")
            let held2 = try XCTUnwrap(engine.presentMainImage())
            let m = engine.metrics()
            XCTAssertEqual(m.mainCanvasBytes, 3 * Self.mainSlotBytes, "Back buffer cannot reuse a slot a live CGImage references")
            XCTAssertTrue(m.usesIOSurface)
            withExtendedLifetime((held1, held2)) {}
        }
    }

    func testFreshEngineReportsZeroCanvasFrameTimingDefaults() throws {
        let bareEngine = CouchCanvasEngine()
        XCTAssertFalse(bareEngine.frameTimingEnabled)
        XCTAssertEqual(bareEngine.frameTiming(), CanvasFrameTiming())

        let (_, engine) = try makeContext()
        XCTAssertFalse(engine.frameTimingEnabled)
        XCTAssertEqual(engine.frameTiming(), CanvasFrameTiming())
    }

    private func drawableSurface(_ drawable: Any) -> IOSurfaceRef? {
        guard CFGetTypeID(drawable as CFTypeRef) == IOSurfaceGetTypeID() else { return nil }
        return (drawable as! IOSurfaceRef)
    }

    func testDrawableSurfaceRejectsHeapBackedImage() throws {
        let (ctx, engine) = try makeContext(prefersIOSurface: false)
        ctx.evaluateScript("CouchKit.canvas.getContext('2d').fillRect(0, 0, 64, 64)")
        let drawable = try XCTUnwrap(engine.presentMainDrawable())
        XCTAssertEqual(CFGetTypeID(drawable as CFTypeRef), CGImage.typeID)
        XCTAssertNil(drawableSurface(drawable))
    }

    func testSurfaceWaitCountIncrementsWhenCompositorHeldSurfaceIsSkipped() throws {
        let (ctx, engine) = try makeContext(prefersIOSurface: true)
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("""
                const c = CouchKit.canvas; c.width = 64; c.height = 64;
                const g = c.getContext('2d');
                g.fillStyle = '#112233'; g.fillRect(0, 0, 64, 64);
            """)
            let first = try XCTUnwrap(engine.presentMainDrawable())
            let heldSurface = try XCTUnwrap(drawableSurface(first))
            XCTAssertEqual(engine.frameTiming().surfaceWaitCount, 0)
            XCTAssertEqual(engine.frameTiming().surfaceFallbackCount, 0)
            XCTAssertGreaterThan(engine.frameTiming().surfaceWaitMs, 0)

            IOSurfaceIncrementUseCount(heldSurface)
            var released = false
            defer {
                if !released {
                    IOSurfaceDecrementUseCount(heldSurface)
                }
            }

            // Next present publishes slot 1 and must skip compositor-held slot 0, growing the pool to 3 slots.
            ctx.evaluateScript("g.fillStyle = '#445566'; g.fillRect(0, 0, 64, 64);")
            let second = try XCTUnwrap(engine.presentMainDrawable())
            XCTAssertEqual(CFGetTypeID(second as CFTypeRef), IOSurfaceGetTypeID())
            let tAfterHeld = engine.frameTiming()
            XCTAssertEqual(tAfterHeld.surfaceWaitCount, 1)
            XCTAssertEqual(tAfterHeld.surfaceFallbackCount, 0)
            XCTAssertGreaterThan(tAfterHeld.surfaceWaitMs, 0)
            XCTAssertGreaterThan(tAfterHeld.avgSurfaceWaitMs, 0)

            // Release the simulated compositor hold so subsequent swaps reuse free pooled slots cleanly.
            IOSurfaceDecrementUseCount(heldSurface)
            released = true
            ctx.evaluateScript("g.fillStyle = '#778899'; g.fillRect(0, 0, 64, 64);")
            XCTAssertNotNil(engine.presentMainDrawable())
            XCTAssertEqual(engine.frameTiming().surfaceWaitCount, 1)
        }
    }

    func testMixedPoolKeepsTimingSurfaceSwapsAfterHeapFallback() throws {
        let (ctx, engine) = try makeContext()
        try XCTSkipUnless(engine.metrics().usesIOSurface, "Initial IOSurface pool unavailable")
        let canvas = try XCTUnwrap(engine.canvas(for: engine.mainCanvasId))
        canvas.makeSurfaceBuffer = { _, _ in nil }
        let draw = "CouchKit.canvas.getContext('2d').fillRect(0, 0, 1280, 720)"
        ctx.evaluateScript(draw)
        let first = try XCTUnwrap(engine.presentMainDrawable())
        let held = try XCTUnwrap(drawableSurface(first))
        IOSurfaceIncrementUseCount(held)
        do {
            defer { IOSurfaceDecrementUseCount(held) }
            ctx.evaluateScript(draw)
            XCTAssertNotNil(engine.presentMainDrawable())
            XCTAssertEqual(engine.frameTiming().surfaceWaitCount, 1)
            XCTAssertEqual(engine.metrics().mainCanvasBytes, 3 * Self.mainSlotBytes)
            XCTAssertFalse(engine.metrics().usesIOSurface)
        }

        ctx.evaluateScript(draw)
        let heapFrame = try XCTUnwrap(engine.presentMainDrawable())
        XCTAssertEqual(CFGetTypeID(heapFrame as CFTypeRef), CGImage.typeID)
        for _ in 0..<2 {
            ctx.evaluateScript(draw)
            let before = engine.frameTiming().surfaceWaitMs
            let frame = try XCTUnwrap(engine.presentMainDrawable())
            XCTAssertEqual(CFGetTypeID(frame as CFTypeRef), IOSurfaceGetTypeID())
            XCTAssertGreaterThan(engine.frameTiming().surfaceWaitMs, before)
        }

        let (heapCtx, heapEngine) = try makeContext(prefersIOSurface: false)
        for _ in 0..<3 {
            heapCtx.evaluateScript(draw)
            XCTAssertNotNil(heapEngine.presentMainDrawable())
            XCTAssertEqual(heapEngine.frameTiming().surfaceWaitMs, 0)
        }
    }

    func testSurfaceFallbackCountIncrementsInsideSaveAndStaysZeroOnCleanSwap() throws {
        let (ctx, engine) = try makeContext(prefersIOSurface: true)
        try withExtendedLifetime(engine) {
            ctx.evaluateScript("""
                const c = CouchKit.canvas; c.width = 64; c.height = 64;
                const g = c.getContext('2d');
                g.fillStyle = '#223344'; g.fillRect(0, 0, 64, 64);
            """)
            let cleanDrawable = try XCTUnwrap(engine.presentMainDrawable())
            XCTAssertEqual(CFGetTypeID(cleanDrawable as CFTypeRef), IOSurfaceGetTypeID())
            XCTAssertEqual(engine.frameTiming().surfaceFallbackCount, 0)

            ctx.evaluateScript("g.fillStyle = '#334455'; g.fillRect(4, 4, 32, 32);")
            XCTAssertNotNil(engine.presentMainImage())
            XCTAssertEqual(engine.frameTiming().surfaceFallbackCount, 0, "Zero-copy presentMainImage swap is not a fallback")

            // Ending a frame inside save() blocks zero-copy context swap and forces snapshot fallback once.
            ctx.evaluateScript("g.save(); g.translate(4, 4); g.fillStyle = '#ff0000'; g.fillRect(0, 0, 16, 16);")
            let fallbackDrawable = try XCTUnwrap(engine.presentMainDrawable())
            XCTAssertEqual(CFGetTypeID(fallbackDrawable as CFTypeRef), CGImage.typeID)
            XCTAssertEqual(engine.frameTiming().surfaceFallbackCount, 1)

            // Restoring clean GState returns to zero-copy IOSurface swaps without incrementing fallback count.
            ctx.evaluateScript("g.restore(); g.fillStyle = '#00ff00'; g.fillRect(0, 0, 16, 16);")
            let recovered = try XCTUnwrap(engine.presentMainDrawable())
            XCTAssertEqual(CFGetTypeID(recovered as CFTypeRef), IOSurfaceGetTypeID())
            XCTAssertEqual(engine.frameTiming().surfaceFallbackCount, 1)

            // Overlay surface path also records a fallback when save() forces upload fallback.
            ctx.evaluateScript("g.save(); g.fillStyle = '#0000ff'; g.fillRect(8, 8, 16, 16);")
            XCTAssertEqual(engine.withMainOverlayFrame(preferSurface: true) { frame in
                XCTAssertNil(frame.surface)
                return true
            }, true)
            XCTAssertEqual(engine.frameTiming().surfaceFallbackCount, 2)
            ctx.evaluateScript("g.restore();")
        }

        // Plain-memory buffers report 0 IOSurface wait/fallback metrics.
        let (heapCtx, heapEngine) = try makeContext(prefersIOSurface: false)
        withExtendedLifetime(heapEngine) {
            heapCtx.evaluateScript("const g = CouchKit.canvas.getContext('2d'); g.save(); g.fillRect(0, 0, 32, 32);")
            XCTAssertNotNil(heapEngine.presentMainDrawable())
            let ht = heapEngine.frameTiming()
            XCTAssertEqual(ht.surfaceWaitCount, 0)
            XCTAssertEqual(ht.surfaceFallbackCount, 0)
            XCTAssertEqual(ht.surfaceWaitMs, 0)
            XCTAssertEqual(ht.avgSurfaceWaitMs, 0)
        }
    }

    func testRasterTimingGatedByFrameTimingEnabledAndPreservesCanvasMetrics() throws {
        let (ctx, engine) = try makeContext(prefersIOSurface: true)
        try withExtendedLifetime(engine) {
            let drawScene = """
                (function() {
                    const g = CouchKit.canvas.getContext('2d');
                    g.clearRect(0, 0, 1280, 720);
                    g.fillStyle = '#1e293b';
                    g.fillRect(0, 0, 1280, 720);
                    g.strokeStyle = '#38bdf8';
                    g.lineWidth = 4;
                    g.strokeRect(40, 40, 400, 220);
                    g.beginPath();
                    g.roundRect(80, 80, 320, 140, 16);
                    g.arc(640, 360, 120, 0, Math.PI * 2);
                    g.fillStyle = '#f59e0b';
                    g.fill();
                    g.stroke();
                    g.font = '700 42px sans-serif';
                    g.fillStyle = '#ffffff';
                    g.fillText('Frame Timing Telemetry', 120, 160);
                    g.strokeText('Frame Timing Telemetry', 120, 220);
                    g.drawImage(off, 0, 0, 64, 64, 900, 120, 128, 128);
                })();
            """
            ctx.evaluateScript("""
                var off = document.createElement('canvas');
                off.width = 64; off.height = 64;
                off.getContext('2d').fillRect(0, 0, 64, 64);
            """)
            let expectedMetrics = engine.metrics()

            // Disabled by default: raster timing stays strictly 0.
            ctx.evaluateScript(drawScene)
            XCTAssertNotNil(engine.presentMainDrawable())
            XCTAssertEqual(engine.frameTiming().rasterMs, 0)
            XCTAssertEqual(engine.frameTiming().avgRasterMs, 0)
            XCTAssertEqual(engine.metrics(), expectedMetrics)

            // Enabled: accumulates native raster time across draw calls and leaves CanvasMetrics untouched.
            engine.resetFrameTiming()
            engine.frameTimingEnabled = true
            ctx.evaluateScript(drawScene)
            XCTAssertNotNil(engine.presentMainDrawable())
            ctx.evaluateScript(drawScene)
            XCTAssertNotNil(engine.presentMainDrawable())

            let timing = engine.frameTiming()
            XCTAssertGreaterThan(timing.rasterMs, 0)
            XCTAssertGreaterThan(timing.avgRasterMs, 0)
            XCTAssertEqual(timing.avgRasterMs, timing.rasterMs / 2.0, accuracy: 1e-9)
            XCTAssertEqual(engine.metrics(), expectedMetrics)

            let window = engine.consumeFrameTimingWindow(frames: 2)
            XCTAssertEqual(window.avgRasterMs, timing.rasterMs / 2.0, accuracy: 1e-9)
            let idleWindow = engine.consumeFrameTimingWindow(frames: 2)
            XCTAssertEqual(idleWindow.avgRasterMs, 0)

            engine.resetFrameTiming()
            XCTAssertEqual(engine.frameTiming(), CanvasFrameTiming())
        }
    }

    func testRefusedOverlayFallbackAndLayerRetryCountsOnce() throws {
        let (ctx, engine) = try makeContext(prefersIOSurface: true)
        withExtendedLifetime(engine) {
            // Open save() forces overlay upload fallback; returning false causes tvOS to retry via presentMainDrawable().
            ctx.evaluateScript("const g = CouchKit.canvas.getContext('2d'); g.save(); g.fillStyle = '#ef4444'; g.fillRect(0, 0, 128, 128);")
            let consumed = engine.withMainOverlayFrame(preferSurface: true) { _ in false }
            XCTAssertEqual(consumed, false)
            XCTAssertEqual(engine.frameTiming().surfaceFallbackCount, 0, "refused overlay upload must not count before layer retry")
            XCTAssertNotNil(engine.presentMainDrawable())
            XCTAssertEqual(engine.frameTiming().surfaceFallbackCount, 1, "refused overlay + layer retry must count fallback once")
        }
    }

    func testQROnlyRasterTimingRequiresFrameTimingEnabled() throws {
        let (ctx, engine) = try makeContext(prefersIOSurface: false)
        let draw = "CouchKit.drawQR(CouchKit.canvas.getContext('2d'), 'abc', 0, 0, 128)"
        XCTAssertEqual(ctx.evaluateScript(draw)?.toBool(), true)
        XCTAssertNotNil(engine.presentMainImage())
        XCTAssertEqual(engine.frameTiming().avgRasterMs, 0)

        engine.resetFrameTiming()
        engine.frameTimingEnabled = true
        XCTAssertEqual(ctx.evaluateScript(draw)?.toBool(), true)
        XCTAssertNotNil(engine.presentMainImage())
        XCTAssertGreaterThan(engine.frameTiming().avgRasterMs, 0)
    }

    func testPutImageDataOnlySceneAccumulatesRasterTimingWhenEnabled() throws {
        let (ctx, engine) = try makeContext(prefersIOSurface: false)
        withExtendedLifetime(engine) {
            engine.frameTimingEnabled = true
            ctx.evaluateScript("""
                const g = CouchKit.canvas.getContext('2d');
                const img = g.createImageData(256, 256);
                img.data.fill(255);
                g.putImageData(img, 0, 0);
            """)
            XCTAssertNotNil(engine.presentMainImage())
            XCTAssertGreaterThan(engine.frameTiming().rasterMs, 0)
            XCTAssertGreaterThan(engine.frameTiming().avgRasterMs, 0)
        }
    }
}
