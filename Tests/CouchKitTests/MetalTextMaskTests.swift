import JavaScriptCore
import Metal
import XCTest

@testable import CouchKit

/// Thorough Metal-vs-CPU parity, routing, fallback, LRU cache, and texture-budget tests for cached GPU text masks.
final class MetalTextMaskTests: XCTestCase {
    private func makeHost(metal: CouchMetalCanvasConfig) throws -> (CouchCanvasEngine, JSContext) {
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        if metal.enabled {
            try engine.enableMetalCanvas(config: metal)
        }
        let js = try XCTUnwrap(JSContext())
        js.exceptionHandler = { _, exc in
            XCTFail("JS exception: \(exc?.toString() ?? "unknown")")
        }
        engine.install(into: js)
        js.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        return (engine, js)
    }

    private func makeBGRAOutput(device: MTLDevice, width: Int, height: Int) throws -> MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        desc.storageMode = .shared
        desc.usage = .renderTarget
        return try XCTUnwrap(device.makeTexture(descriptor: desc))
    }

    private func readBGRAPixels(_ texture: MTLTexture) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(
            &bytes,
            bytesPerRow: texture.width * 4,
            from: MTLRegionMake2D(0, 0, texture.width, texture.height),
            mipmapLevel: 0
        )
        return bytes
    }

    private func readMainRGBA(_ engine: CouchCanvasEngine) throws -> [UInt8] {
        let main = try XCTUnwrap(engine.canvas(for: engine.mainCanvasId))
        return main.withReadPixels32 { ptr in
            Array(UnsafeRawBufferPointer(start: ptr!, count: main.width * main.height * 4))
        }
    }

    private func maxBGRAvsRGBAError(bgra: [UInt8], rgba: [UInt8]) -> (maxErr: Int, worstPixel: Int) {
        XCTAssertEqual(bgra.count, rgba.count)
        var maxErr = 0
        var worstPixel = -1
        for i in stride(from: 0, to: min(bgra.count, rgba.count), by: 4) {
            let eB = abs(Int(bgra[i]) - Int(rgba[i + 2]))
            let eG = abs(Int(bgra[i + 1]) - Int(rgba[i + 1]))
            let eR = abs(Int(bgra[i + 2]) - Int(rgba[i]))
            let eA = abs(Int(bgra[i + 3]) - Int(rgba[i + 3]))
            let err = max(eB, eG, eR, eA)
            if err > maxErr {
                maxErr = err
                worstPixel = i / 4
            }
        }
        return (maxErr, worstPixel)
    }

    private func runParity(
        width: Int,
        height: Int,
        config: CouchMetalCanvasConfig = .enabledDefault,
        maxAllowedError: Int = 0,
        script: String
    ) throws -> (engine: CouchCanvasEngine, maxErr: Int, worstPixel: Int, cpuRGBA: [UInt8]) {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device available")
        }
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        let (metalEngine, metalJS) = try makeHost(metal: config)

        let fullScript = """
            CouchKit.canvas.width = \(width);
            CouchKit.canvas.height = \(height);
            const g = CouchKit.canvas.getContext('2d');
            \(script)
        """
        cpuJS.evaluateScript(fullScript)
        metalJS.evaluateScript(fullScript)

        let target = try makeBGRAOutput(device: device, width: width, height: height)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        let route = try XCTUnwrap(metalEngine.resident)
        try route.gpu.drain()

        let cpuRGBA = try readMainRGBA(cpuEngine)
        let metalBGRA = readBGRAPixels(target)
        let (maxErr, worstPixel) = maxBGRAvsRGBAError(bgra: metalBGRA, rgba: cpuRGBA)
        if maxErr > maxAllowedError && worstPixel >= 0 {
            let i = worstPixel * 4
            let wx = worstPixel % width, wy = worstPixel / width
            XCTFail(
                "Metal-vs-CPU max channel error \(maxErr) exceeded \(maxAllowedError) at (\(wx),\(wy)) " +
                "cpu=[\(cpuRGBA[i]),\(cpuRGBA[i+1]),\(cpuRGBA[i+2]),\(cpuRGBA[i+3])] " +
                "metal=[\(metalBGRA[i+2]),\(metalBGRA[i+1]),\(metalBGRA[i]),\(metalBGRA[i+3])]"
            )
        }
        return (metalEngine, maxErr, worstPixel, cpuRGBA)
    }

    // MARK: Calibration & Feature Parity

    func testTextCalibrationPassesForFillAndStroke() {
        let cal = MetalTextCalibration.result
        XCTAssertTrue(cal.passes, "fillText calibration must pass on Apple CoreGraphics")
        XCTAssertTrue(cal.strokePasses, "strokeText calibration must pass on Apple CoreGraphics")
        XCTAssertTrue(cal.lighterPasses, "fillText lighter calibration must pass")
        XCTAssertTrue(cal.strokeLighterPasses, "strokeText lighter calibration must pass")
        XCTAssertTrue(cal.destinationOutPasses, "fillText destination-out calibration must pass")
        XCTAssertTrue(cal.strokeDestinationOutPasses, "strokeText destination-out calibration must pass")
    }

    func testFillAndStrokeTextAlignmentBaselineMaxWidthLetterSpacingAndAlphaZeroReadbacks() throws {
        let result = try runParity(width: 256, height: 192, maxAllowedError: 0, script: """
            g.fillStyle = '#182438';
            g.fillRect(0, 0, 256, 192);

            // Light band to exercise opaque pure black text over a bright backdrop.
            g.fillStyle = '#e8edf5';
            g.fillRect(8, 8, 240, 28);
            g.fillStyle = '#000000';
            g.font = '600 16px sans-serif';
            g.textAlign = 'left';
            g.textBaseline = 'middle';
            g.fillText('BLACK ON LIGHT 0123', 14, 22);

            // textAlign (left / center / right) + textBaseline (top / middle / bottom / alphabetic)
            g.fillStyle = '#f8fafc';
            g.font = '700 15px sans-serif';
            g.textAlign = 'left'; g.textBaseline = 'top';
            g.fillText('LEFT-TOP', 12, 42);
            g.textAlign = 'center'; g.textBaseline = 'middle';
            g.fillText('CENTER-MID', 128, 68);
            g.textAlign = 'right'; g.textBaseline = 'bottom';
            g.fillText('RIGHT-BOT', 244, 96);
            g.textAlign = 'start'; g.textBaseline = 'alphabetic';
            g.fillText('ALPHA-BASE', 12, 114);

            // maxWidth horizontal squeeze + letterSpacing + globalAlpha + translucent RGBA
            g.fillStyle = 'rgba(250, 204, 21, 0.72)';
            g.globalAlpha = 0.8;
            g.font = 'bold 18px monospace';
            g.letterSpacing = '2.5px';
            g.fillText('SQUEEZED WIDE LABEL 9876', 12, 138, 120);
            g.letterSpacing = '-0.5px';
            g.globalAlpha = 1;

            // strokeText: solid opaque and translucent squeezed stroke
            g.strokeStyle = '#38bdf8';
            g.lineWidth = 1.5;
            g.font = '700 18px sans-serif';
            g.letterSpacing = '1px';
            g.strokeText('STROKE OK', 12, 162);

            g.strokeStyle = 'rgba(244, 114, 182, 0.75)';
            g.lineWidth = 2;
            g.strokeText('SQUEEZED', 142, 162, 96);

            // Empty string and zero-alpha no-ops must not trigger readbacks.
            g.fillText('', 10, 10);
            g.strokeText('', 10, 10);
            g.globalAlpha = 0;
            g.fillText('INVISIBLE', 10, 180);
            g.strokeText('INVISIBLE', 10, 180);
            g.globalAlpha = 1;
        """)

        let telemetry = result.engine.metalCanvasTelemetry()
        let disc = try XCTUnwrap(result.engine.discovery)
        XCTAssertEqual(telemetry.residentReadbacks, 0, "pure solid text frame must have 0 GPU->CPU readbacks")
        XCTAssertEqual(telemetry.fallbackTotal, 0, "solid fillText/strokeText must not fall back to CPU")
        XCTAssertGreaterThanOrEqual(disc.routed[.fillText, default: 0], 6)
        XCTAssertGreaterThanOrEqual(disc.routed[.strokeText, default: 0], 2)
        XCTAssertGreaterThan(telemetry.routedTotal, 8)
    }

    func testTransformsClippingCompositesAndHostBatchingParity() throws {
        // Test under .standardHost (drawBatching + drawStateBatching + fastShimStateSkips enabled)
        // as well as transforms (subpixel translate, scale, rotate, mirror), clips, and composite modes.
        let hostConfig = CouchMetalCanvasConfig.enabledDefault.forStandardHost(environment: [:])
        XCTAssertEqual(hostConfig.rendererOptions, .standardHost)

        let result = try runParity(width: 256, height: 192, config: hostConfig, maxAllowedError: 0, script: """
            g.fillStyle = '#121c2d';
            g.fillRect(0, 0, 256, 192);

            // Fractional subpixel placement + cgPaintDirty / smooth toggle
            g.imageSmoothingEnabled = false;
            g.fillStyle = '#e2e8f0';
            g.font = '600 15px sans-serif';
            g.fillText('SUBPIXEL 0.37', 12.37, 24.65);

            g.imageSmoothingEnabled = true;
            g.fillStyle = '#34d399';
            g.fillRect(10, 34, 100, 24);
            g.fillStyle = '#0f172a';
            g.fillText('SMOOTH ON', 14.25, 51.4);
            g.imageSmoothingEnabled = false;

            // Scale + rotation + horizontal mirror transforms
            g.save();
            g.translate(180, 48);
            g.rotate(0.28);
            g.scale(1.25, 0.9);
            g.fillStyle = '#fbbf24';
            g.font = 'bold 14px sans-serif';
            g.textAlign = 'center';
            g.fillText('ROTATED', 0, 0);
            g.restore();

            g.save();
            g.translate(220, 86);
            g.scale(-1, 1);
            g.fillStyle = '#a78bfa';
            g.textAlign = 'left';
            g.fillText('FLIP', 0, 0);
            g.restore();

            // Integer rect clip (partially clipping glyphs)
            g.save();
            g.beginPath();
            g.rect(12, 70, 88, 28);
            g.clip();
            g.fillStyle = '#1e293b';
            g.fillRect(12, 70, 88, 28);
            g.fillStyle = '#f8fafc';
            g.font = '700 20px sans-serif';
            g.fillText('CLIPPED TEXT', 16, 92);
            g.restore();

            // Covered convex Path2D clip (entire text fits inside rounded panel -> 0 readbacks)
            g.save();
            const hull = new Path2D();
            hull.roundRect(10, 108, 236, 72, 14);
            g.clip(hull);
            g.fillStyle = '#38bdf8';
            g.font = '700 16px sans-serif';
            g.textAlign = 'center';
            g.textBaseline = 'middle';
            g.fillText('INSIDE CONVEX CLIP', 128, 132);
            g.strokeStyle = '#facc15';
            g.lineWidth = 1.5;
            g.strokeText('STROKE IN CLIP', 128, 160);
            g.restore();

            // Lighter and destination-out composites
            g.fillStyle = '#334155';
            g.fillRect(110, 68, 130, 28);
            g.globalCompositeOperation = 'lighter';
            g.fillStyle = '#4080c0';
            g.font = '700 14px sans-serif';
            g.textAlign = 'left';
            g.textBaseline = 'alphabetic';
            g.fillText('GLOW', 116, 87);
            g.globalCompositeOperation = 'destination-out';
            g.fillStyle = 'rgba(255, 255, 255, 0.8)';
            g.fillText('CUT', 178, 87);
            g.globalCompositeOperation = 'source-over';
        """)

        let telemetry = result.engine.metalCanvasTelemetry()
        let disc = try XCTUnwrap(result.engine.discovery)
        XCTAssertEqual(telemetry.residentReadbacks, 0, "transforms, rect clips, covered convex clips, and host batching must use 0 readbacks; reasons=\(disc.reasons) fallback=\(disc.fallback) routed=\(disc.routed)")
        XCTAssertEqual(telemetry.fallbackTotal, 0, "all supported text draws must stay on GPU; reasons=\(disc.reasons) fallback=\(disc.fallback)")
        XCTAssertGreaterThanOrEqual(disc.routed[.fillText, default: 0], 7)
        XCTAssertGreaterThanOrEqual(disc.routed[.strokeText, default: 0], 1)
    }

    func testColorEmojiAndUnsupportedFeaturesFallbackCleanlyWithExactParity() throws {
        // Color emoji (SBIX/COLR), gradient text, pattern text, shadowed text, filtered text,
        // non-covered path clip, and multiply composite must fall back to CoreGraphics and preserve full color / parity.
        let result = try runParity(width: 256, height: 192, maxAllowedError: 0, script: """
            g.fillStyle = '#0f172a';
            g.fillRect(0, 0, 256, 192);

            // Solid text on Metal first (also leaves cgPaintDirty = true before CPU fallback).
            g.fillStyle = '#f8fafc';
            g.font = '700 16px sans-serif';
            g.fillText('METAL FIRST', 12, 24);

            // Color emoji: MUST fall back to CPU so full-color emoji glyphs do not turn monochrome!
            g.fillStyle = '#00ff00';
            g.font = '24px sans-serif';
            g.fillText('😀🎮🔥', 12, 60);
            g.fillText('Score 🎯 42', 110, 60);

            // Linear gradient fillText
            const grad = g.createLinearGradient(12, 72, 140, 102);
            grad.addColorStop(0, '#f43f5e');
            grad.addColorStop(1, '#3b82f6');
            g.fillStyle = grad;
            g.font = '700 20px sans-serif';
            g.fillText('GRADIENT', 12, 96);

            // Pattern fillText
            const tile = document.createElement('canvas');
            tile.width = 8; tile.height = 8;
            const tg = tile.getContext('2d');
            tg.fillStyle = '#38bdf8'; tg.fillRect(0, 0, 4, 4); tg.fillRect(4, 4, 4, 4);
            tg.fillStyle = '#f472b6'; tg.fillRect(4, 0, 4, 4); tg.fillRect(0, 4, 4, 4);
            g.fillStyle = g.createPattern(tile, 'repeat');
            g.fillText('PAT', 200, 24);

            // Shadowed fillText
            g.save();
            g.shadowColor = 'rgba(0, 0, 0, 0.8)';
            g.shadowBlur = 4;
            g.shadowOffsetX = 3;
            g.shadowOffsetY = 3;
            g.fillStyle = '#fde047';
            g.fillText('SHADOW', 140, 96);
            g.restore();

            // Filtered fillText
            g.save();
            g.filter = 'blur(2px)';
            g.fillStyle = '#38bdf8';
            g.fillText('BLUR', 12, 130);
            g.restore();

            // Uncovered path clip (text crosses the curved edge of a small circle)
            g.save();
            g.beginPath();
            g.arc(140, 125, 16, 0, Math.PI * 2);
            g.clip();
            g.fillStyle = '#fb923c';
            g.fillText('CROPPED CIRCLE', 100, 130);
            g.restore();

            // Multiply composite mode
            g.fillStyle = '#e2e8f0';
            g.fillRect(12, 148, 120, 32);
            g.globalCompositeOperation = 'multiply';
            g.fillStyle = '#38bdf8';
            g.fillText('MULTIPLY', 18, 170);
            g.globalCompositeOperation = 'source-over';

            // Dashed strokeText (falls back cleanly to CoreGraphics to preserve full-canvas dash phase)
            g.strokeStyle = '#f472b6';
            g.lineWidth = 2;
            g.setLineDash([4, 2]);
            g.strokeText('DASH', 150, 130);
            g.setLineDash([]);

            // Resume GPU text mask routing after CPU fallbacks
            g.fillStyle = '#22c55e';
            g.fillText('RESUMED', 150, 170);
        """)

        let disc = try XCTUnwrap(result.engine.discovery)
        XCTAssertGreaterThanOrEqual(disc.routed[.fillText, default: 0], 2, "pre- and post-fallback solid fillText must route on Metal")
        XCTAssertGreaterThanOrEqual(disc.fallback[.fillText, default: 0], 7, "emoji, gradient, pattern, shadow, filter, uncovered clip, and multiply text must fall back")
        XCTAssertEqual(disc.fallback[.strokeText, default: 0], 1, "dashed strokeText must fall back to CoreGraphics")
        XCTAssertGreaterThanOrEqual(disc.reasons[.textGlyphs, default: 0], 2, "color emoji runs must be rejected via .textGlyphs")

        // Verify the emoji region at (12..100, 34..68) is genuinely multicolored (not flat monochrome #00ff00).
        let rgba = result.cpuRGBA
        let w = 256
        var coloredNonGreenPixels = 0
        for y in 34..<68 {
            for x in 12..<100 {
                let i = (y * w + x) * 4
                let r = Int(rgba[i]), gr = Int(rgba[i + 1]), b = Int(rgba[i + 2])
                if (r != 15 || gr != 23 || b != 42) && r > 120 {
                    coloredNonGreenPixels += 1
                }
            }
        }
        XCTAssertGreaterThan(coloredNonGreenPixels, 20, "color emoji must retain warm/red channels rather than turning solid fillStyle green")
    }

    // MARK: Multi-Frame Cache Hits, Relocation, LRU Eviction, and Texture Budget Bounding

    func testMultiFrameHUDTextCacheHitsAnd2DRelocationZeroReadbacksZeroExtraUploads() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device available")
        }
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        let (metalEngine, metalJS) = try makeHost(metal: .enabledDefault)

        let initScript = """
            CouchKit.canvas.width = 256;
            CouchKit.canvas.height = 128;
            globalThis._g = CouchKit.canvas.getContext('2d');
        """
        cpuJS.evaluateScript(initScript)
        metalJS.evaluateScript(initScript)

        func drawFrame(offsetX: Int, offsetY: Int) {
            let frameScript = """
                (function () {
                    const g = globalThis._g;
                    g.fillStyle = '#0b1324';
                    g.fillRect(0, 0, 256, 128);
                    g.fillStyle = '#f8fafc';
                    g.font = '700 16px sans-serif';
                    g.textAlign = 'left';
                    g.textBaseline = 'alphabetic';
                    g.fillText('SCORE 12340', 16, 28);
                    g.fillStyle = '#38bdf8';
                    g.fillText('WAVE 03', \(24 + offsetX), \(62 + offsetY));
                    g.strokeStyle = '#facc15';
                    g.lineWidth = 1.5;
                    g.strokeText('READY', \(24 + offsetX), \(96 + offsetY));
                })();
            """
            cpuJS.evaluateScript(frameScript)
            metalJS.evaluateScript(frameScript)
        }

        let target = try makeBGRAOutput(device: device, width: 256, height: 128)

        // Frame 1: cold cache populates CPU MetalTextReuse and GPU textMaskTextures.
        drawFrame(offsetX: 0, offsetY: 0)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        let route = try XCTUnwrap(metalEngine.resident)
        try route.gpu.drain()

        let afterFrame1 = route.gpu.metrics
        let textDrawsFrame1 = afterFrame1.textDraws
        let textUploadsFrame1 = afterFrame1.textUploads
        XCTAssertGreaterThan(textDrawsFrame1, 0)
        XCTAssertEqual(textUploadsFrame1, 3, "3 distinct labels uploaded once on frame 1")
        XCTAssertEqual(route.textReuseCount, 3)
        XCTAssertEqual(route.gpu.textMaskTextureCount, 3)
        XCTAssertGreaterThan(afterFrame1.textGPUResidentBytes, 0)

        // Frames 2..5: exact hits + integer 2D relocated hits -> ZERO additional CoreText draws, ZERO GPU uploads, ZERO readbacks!
        for step in 1...4 {
            drawFrame(offsetX: step * 12, offsetY: step * 3)
            XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
            try route.gpu.drain()

            let (maxErr, worstPixel) = maxBGRAvsRGBAError(bgra: readBGRAPixels(target), rgba: try readMainRGBA(cpuEngine))
            XCTAssertEqual(maxErr, 0, "Frame \(step + 1) relocated cached text mismatch at pixel #\(worstPixel)")
        }

        let afterSteady = route.gpu.metrics
        let telemetry = metalEngine.metalCanvasTelemetry()
        XCTAssertEqual(telemetry.residentReadbacks, 0, "multi-frame pure HUD+text loop must have 0 readbacks")
        XCTAssertEqual(telemetry.fallbackTotal, 0)
        XCTAssertGreaterThan(telemetry.routedTotal, 15)
        XCTAssertEqual(afterSteady.textDraws, textDrawsFrame1, "steady-state HUD frames must run 0 extra CoreText draws")
        XCTAssertEqual(afterSteady.textUploads, textUploadsFrame1, "steady-state HUD frames must run 0 extra GPU text mask uploads")
        XCTAssertEqual(afterSteady.textReuseHits, 12, "3 labels x 4 cached frames = 12 CPU reuse hits")
        XCTAssertEqual(afterSteady.textHits, 12, "3 labels x 4 cached frames = 12 GPU texture cache hits")
    }

    func testTextMaskLRUEvictionAndTextureBudgetBounding() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device available")
        }

        // 1. Unit test MetalTextReuse LRU eviction under tight entry and byte limits.
        let canvas = CouchBitmapCanvas(id: 99)
        canvas.resize(w: 160, h: 48)
        canvas.setFill(r: 255, g: 255, b: 255, a: 255)
        canvas.state.fontSize = 16

        func build(_ label: String) throws -> (MetalTextReuse.Key, MetalTextMask) {
            let key = try XCTUnwrap(MetalTextReuse.Key(label, x: 8, y: 28, maxWidth: -1, canvas: canvas, partialOverlap: true))
            guard case .mask(let mask) = canvas.textMask(label, x: 8, y: 28, maxWidth: -1, allowPartialOverlap: true) else {
                XCTFail("Expected textMask to build for \(label)")
                throw NSError(domain: "MetalTextMaskTests", code: 1)
            }
            return (key, mask)
        }

        let (kA, mA) = try build("LABEL A")
        let (kB, mB) = try build("LABEL B")
        let (kC, mC) = try build("LABEL C")

        var cache = MetalTextReuse(byteLimit: mA.texels.count + mB.texels.count + 4096, entryLimit: 2)
        _ = cache.insert(mA, for: kA)
        _ = cache.insert(mB, for: kB)
        XCTAssertEqual(cache.count, 2)
        // Touch A so B becomes least recently used.
        XCTAssertNotNil(cache.lookup(kA, anchor: nil, width: canvas.width, height: canvas.height, refresh: true))
        XCTAssertEqual(cache.stats.hits, 1)
        // Insert C -> B must be evicted, A and C remain.
        _ = cache.insert(mC, for: kC)
        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(cache.stats.evictions, 1)
        XCTAssertNotNil(cache[kA], "hot entry A must survive LRU eviction")
        XCTAssertNil(cache[kB], "cold entry B must be evicted first")
        XCTAssertNotNil(cache[kC], "newly inserted C must be cached")
        XCTAssertLessThanOrEqual(cache.bytes, cache.byteLimit)

        // 2. End-to-end GPU text mask LRU eviction & liveTextureBytes budget enforcement inside fixed textureBudgetBytes.
        // 128x96 main canvas baseline is ~192 KiB; set fixed budget to 320 KiB and GPU text cap to 64 KiB so a
        // 160x160 sprite (100 KiB) creates a genuine budget deficit that MUST evict idle text masks.
        let fixedBudget = 320 * 1024
        let config = CouchMetalCanvasConfig(
            enabled: true,
            textureBudgetBytes: fixedBudget,
            adaptiveBudget: false,
            maxCachedSources: 16
        )
        let (engine, js) = try makeHost(metal: config)
        js.evaluateScript("""
            CouchKit.canvas.width = 128;
            CouchKit.canvas.height = 96;
            globalThis._g = CouchKit.canvas.getContext('2d');
            globalThis._g.fillStyle = '#0f172a';
            globalThis._g.fillRect(0, 0, 128, 96);
        """)
        let route = try XCTUnwrap(engine.resident)
        route.configureTextReuse(byteLimit: 128 * 1024, entryLimit: 16)
        route.gpu.textMaskGPUByteLimit = 64 * 1024
        route.gpu.textMaskGPUEntryLimit = 8

        let target = try makeBGRAOutput(device: device, width: 128, height: 96)

        for frame in 0..<24 {
            js.evaluateScript("""
                (function () {
                    const g = globalThis._g;
                    g.fillStyle = '#0f172a';
                    g.fillRect(0, 0, 128, 96);
                    g.fillStyle = '#ffffff';
                    g.font = '700 18px sans-serif';
                    g.fillText('ITEM #\(frame)', 8, 36);
                    g.fillStyle = '#38bdf8';
                    g.fillText('SUB #\(frame)', 8, 72);
                })();
            """)
            XCTAssertTrue(try engine.encodeResidentMetal(into: target))
            try route.gpu.drain()

            let metrics = route.gpu.metrics
            XCTAssertEqual(route.gpu.liveTextureBytes, route.gpu.expectedLiveTextureBytes)
            XCTAssertEqual(metrics.textureBytes, route.gpu.liveTextureBytes)
            XCTAssertLessThanOrEqual(route.gpu.liveTextureBytes, fixedBudget, "liveTextureBytes must stay within fixed texture budget")
            XCTAssertLessThanOrEqual(metrics.textGPUResidentBytes, route.gpu.textMaskGPUByteLimit, "GPU text cache must stay within byte cap")
            XCTAssertLessThanOrEqual(route.gpu.textMaskTextureCount, route.gpu.textMaskGPUEntryLimit, "GPU text cache must stay within entry cap")
            XCTAssertLessThanOrEqual(route.textReuseCount, 16, "CPU text cache must stay within entry cap")
            XCTAssertLessThanOrEqual(route.textReuseBytes, 128 * 1024, "CPU text cache must stay within byte cap")
        }

        let telemetry = engine.metalCanvasTelemetry()
        let finalMetrics = route.gpu.metrics
        XCTAssertEqual(telemetry.residentReadbacks, 0, "evictions under tight budget must not cause GPU->CPU readbacks")
        XCTAssertLessThanOrEqual(telemetry.peakTextureBytes, fixedBudget, "peakTextureBytes must remain bounded by texture budget")
        XCTAssertGreaterThan(finalMetrics.textGPUEvictions, 0, "GPU text mask cache must evict cold textures under pressure")
        XCTAssertGreaterThan(route.textReuseStats.evictions, 0, "CPU text mask cache must evict cold masks under pressure")

        // (a) Force a real texture-budget deficit and verify idle text masks are actually evicted to make room for a sprite.
        let beforeSpriteTextBytes = route.gpu.textMaskBytes
        let beforeSpriteLiveBytes = route.gpu.liveTextureBytes
        let beforeSpriteEvictions = route.gpu.metrics.textGPUEvictions
        let spriteEstimate = 160 * 160 * 4
        XCTAssertGreaterThan(beforeSpriteTextBytes, 0)
        XCTAssertGreaterThan(
            beforeSpriteLiveBytes + spriteEstimate, fixedBudget,
            "test setup must create a real texture-budget deficit so sprite admission cannot succeed without evicting idle text masks"
        )
        js.evaluateScript("""
            const sp = document.createElement('canvas');
            sp.width = 160; sp.height = 160;
            const sg = sp.getContext('2d');
            sg.fillStyle = '#22c55e'; sg.fillRect(0, 0, 160, 160);
            globalThis._g.drawImage(sp, 0, 0, 64, 64, 32, 16, 64, 64);
        """)
        XCTAssertTrue(try engine.encodeResidentMetal(into: target))
        try route.gpu.drain()
        XCTAssertLessThan(
            route.gpu.textMaskBytes, beforeSpriteTextBytes,
            "idle text mask bytes must decrease when evicted to relieve a sprite texture-budget deficit"
        )
        XCTAssertGreaterThan(route.gpu.metrics.textGPUEvictions, beforeSpriteEvictions)
        XCTAssertEqual(engine.metalCanvasTelemetry().residentReadbacks, 0)
        XCTAssertLessThanOrEqual(route.gpu.liveTextureBytes, fixedBudget)
        XCTAssertEqual(route.gpu.liveTextureBytes, route.gpu.expectedLiveTextureBytes)
        XCTAssertEqual(route.gpu.metrics.textureBytes, route.gpu.liveTextureBytes)

        // (b) Verify an in-flight text mask texture is NOT evicted prematurely while an idle text mask IS evicted,
        // `replaceSprite` preserves `textMaskBytes` accounting, and monotonic UInt64 IDs never collide or leak bytes.
        let gpu = try ResidentMetalCanvas(device: device, width: 128, height: 96, options: .standardHost)
        let id1 = MetalTextMask.CacheIdentity()
        let id2 = MetalTextMask.CacheIdentity()
        XCTAssertGreaterThan(id2.id, id1.id, "CacheIdentity IDs must be strictly monotonic UInt64 values")

        var maskIdle = mA
        maskIdle.cacheIdentity = id1
        var maskInFlight = mB
        maskInFlight.cacheIdentity = id2

        // Frame 1: upload maskIdle and drain so it becomes idle.
        _ = try gpu.submit([.text(.destination, maskIdle)])
        try gpu.drain()
        XCTAssertEqual(gpu.textMaskTextureCount, 1)
        XCTAssertEqual(gpu.liveTextureBytes, gpu.expectedLiveTextureBytes)
        XCTAssertEqual(gpu.metrics.textureBytes, gpu.liveTextureBytes)

        // Frame 2: hold submission in-flight via hooks.completion and upload maskInFlight.
        let completionLock = NSLock()
        var pendingFinish: ((Bool) -> Void)?
        let completionArrived = DispatchSemaphore(value: 0)
        gpu.hooks.completion = { finish in
            completionLock.lock()
            pendingFinish = finish
            completionLock.unlock()
            completionArrived.signal()
        }
        _ = try gpu.submit([.text(.destination, maskInFlight)])
        XCTAssertEqual(gpu.metrics.inFlight, 1)
        XCTAssertEqual(gpu.textMaskTextureCount, 2)
        let bytesWithBoth = gpu.textMaskBytes
        XCTAssertEqual(gpu.liveTextureBytes, gpu.expectedLiveTextureBytes)

        // Evicting idle text masks while Frame 2 is in-flight must evict maskIdle ONLY and preserve maskInFlight.
        let freedWhileInFlight = gpu.evictIdleTextMasks(needBytes: Int.max)
        XCTAssertGreaterThan(freedWhileInFlight, 0, "idle text mask must be evicted even while another mask is in-flight")
        XCTAssertEqual(gpu.textMaskTextureCount, 1, "in-flight text mask must NOT be evicted prematurely")
        XCTAssertGreaterThan(gpu.textMaskBytes, 0)
        XCTAssertLessThan(gpu.textMaskBytes, bytesWithBoth)
        XCTAssertEqual(gpu.liveTextureBytes, gpu.expectedLiveTextureBytes)
        XCTAssertEqual(gpu.metrics.textureBytes, gpu.liveTextureBytes)
        XCTAssertGreaterThanOrEqual(gpu.liveTextureBytes, 0)

        // Release Frame 2 completion and drain. Guard before drain() so a timeout never deadlocks drain().
        guard completionArrived.wait(timeout: .now() + 5) == .success else {
            gpu.hooks.completion = nil
            XCTFail("Timed out waiting for in-flight Frame 2 completion callback")
            return
        }
        completionLock.lock()
        let finish = pendingFinish
        pendingFinish = nil
        completionLock.unlock()
        gpu.hooks.completion = nil
        guard let finish else {
            XCTFail("Expected pending completion handler for in-flight Frame 2")
            return
        }
        finish(false)
        try gpu.drain()
        XCTAssertEqual(gpu.metrics.inFlight, 0)
        XCTAssertEqual(gpu.liveTextureBytes, gpu.expectedLiveTextureBytes)

        // Verify exact surviving GPU cache identity:
        // 1. Submitting maskIdle (id1) first must miss and re-upload (lastText is maskInFlight != maskIdle), proving id1 was evicted.
        // 2. Submitting maskInFlight (id2) next must hit textMaskTextures[id2.id] (lastText is now maskIdle != maskInFlight), proving id2 survived.
        let beforeIdleProbe = gpu.metrics
        _ = try gpu.submit([.text(.destination, maskIdle)])
        try gpu.drain()
        let afterIdleProbe = gpu.metrics
        XCTAssertEqual(afterIdleProbe.textUploads, beforeIdleProbe.textUploads + 1, "evicted idle mask identity (\(id1.id)) must miss and re-upload")
        XCTAssertEqual(afterIdleProbe.textHits, beforeIdleProbe.textHits, "evicted idle mask identity (\(id1.id)) must not hit GPU cache")
        XCTAssertEqual(gpu.textMaskTextureCount, 2)

        _ = try gpu.submit([.text(.destination, maskInFlight)])
        try gpu.drain()
        let afterInFlightProbe = gpu.metrics
        XCTAssertEqual(afterInFlightProbe.textHits, afterIdleProbe.textHits + 1, "surviving in-flight mask identity (\(id2.id)) must hit GPU cache")
        XCTAssertEqual(afterInFlightProbe.textUploads, afterIdleProbe.textUploads, "surviving in-flight mask identity (\(id2.id)) must not re-upload")
        XCTAssertEqual(gpu.textMaskTextureCount, 2)

        // replaceSprite while text mask textures are resident must NOT drop textMaskBytes from liveTextureBytes.
        let spriteRGBA = [UInt8](repeating: 255, count: 32 * 32 * 4)
        try gpu.replaceSprite(spriteRGBA, 32, 32)
        XCTAssertEqual(gpu.textMaskTextureCount, 2)
        XCTAssertGreaterThan(gpu.textMaskBytes, 0)
        XCTAssertEqual(gpu.liveTextureBytes, gpu.expectedLiveTextureBytes, "replaceSprite must preserve textMaskBytes in liveTextureBytes")
        XCTAssertEqual(gpu.metrics.textureBytes, gpu.liveTextureBytes)

        // Now that Frame 2 has completed, evictIdleTextMasks reclaims maskInFlight cleanly with exact >= 0 accounting.
        let freedAfterDrain = gpu.evictIdleTextMasks(needBytes: Int.max)
        XCTAssertGreaterThan(freedAfterDrain, 0)
        XCTAssertEqual(gpu.textMaskTextureCount, 0)
        XCTAssertEqual(gpu.textMaskBytes, 0)
        XCTAssertEqual(gpu.liveTextureBytes, gpu.expectedLiveTextureBytes)
        XCTAssertEqual(gpu.liveTextureBytes, gpu.baselineBytes)
        XCTAssertGreaterThanOrEqual(gpu.liveTextureBytes, 0)
        XCTAssertEqual(gpu.metrics.textureBytes, gpu.liveTextureBytes)
        try gpu.dispose()
    }

    // MARK: Regression Tests for Review Findings

    func testRelocationDoesNotOmitClippedGlyphsAcrossWhitespace() throws {
        // Drawing "A          B" with "A" completely offscreen left and "B" onscreen must NOT mark the clipped
        // mask relocatable; a subsequent integer-shifted draw with both "A" and "B" onscreen must render both
        // at 0 LSB parity against CPU.
        let scratch = CouchBitmapCanvas(id: 901)
        scratch.resize(w: 256, h: 96)
        scratch.setFill(r: 255, g: 255, b: 255, a: 255)
        scratch.state.fontSize = 18
        guard case .mask(let clippedMask) = scratch.textMask("A          B", x: -42, y: 40, maxWidth: -1, allowPartialOverlap: true) else {
            return XCTFail("Expected partially visible spaced label to build a clipped text mask")
        }
        XCTAssertFalse(clippedMask.isComplete, "mask clipped across whitespace must not be marked complete/relocatable")

        guard case .mask(let fullMask) = scratch.textMask("A          B", x: 24, y: 40, maxWidth: -1, allowPartialOverlap: true) else {
            return XCTFail("Expected fully onscreen spaced label to build a complete text mask")
        }
        XCTAssertTrue(fullMask.isComplete, "fully unclipped mask must be marked complete/relocatable")

        let result = try runParity(width: 256, height: 96, maxAllowedError: 0, script: """
            g.fillStyle = '#0f172a';
            g.fillRect(0, 0, 256, 96);
            g.fillStyle = '#f8fafc';
            g.font = '700 18px sans-serif';
            g.textAlign = 'left';
            g.textBaseline = 'alphabetic';
            // Draw 1: 'A' is fully offscreen left, 'B' is onscreen.
            g.fillText('A          B', -42, 34);
            // Draw 2: exact same string shifted right by an integer delta (+66, +34) so both 'A' and 'B' are onscreen.
            g.fillText('A          B', 24, 68);
        """)
        let telemetry = result.engine.metalCanvasTelemetry()
        XCTAssertFalse(telemetry.degraded)
        XCTAssertEqual(telemetry.residentReadbacks, 0)
        XCTAssertEqual(telemetry.fallbackTotal, 0)

        // Confirm 'A' actually rendered near x=24..44, y=50..72 (non-background pixels present).
        var aInkPixels = 0
        for y in 50..<72 {
            for x in 20..<44 {
                let i = (y * 256 + x) * 4
                if result.cpuRGBA[i] > 100 { aInkPixels += 1 }
            }
        }
        XCTAssertGreaterThan(aInkPixels, 15, "onscreen shifted 'A' must be rendered")
    }

    func testCrossCanvasReuseDoesNotPoisonSmallerDestination() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device available")
        }

        // Verify the interior origin (24, 40) on 1280x720 keeps full layout + 13px padding strictly inside the canvas
        // so the mask is genuinely complete/relocatable and wider than the 64x64 offscreen destination.
        let probe = CouchBitmapCanvas(id: 903)
        probe.resize(w: 1280, h: 720)
        probe.setFill(r: 248, g: 250, b: 252, a: 255)
        probe.state.fontSize = 18
        probe.state.fontWeight = 700
        guard case .mask(let largeMask) = probe.textMask(
            "WIDE CROSS-CANVAS LABEL 0123456789", x: 24, y: 40, maxWidth: -1, allowPartialOverlap: true
        ) else {
            return XCTFail("Expected large-canvas interior label to build a text mask")
        }
        XCTAssertTrue(largeMask.isComplete, "interior origin (24, 40) on 1280x720 must produce a complete relocatable mask")
        XCTAssertGreaterThan(largeMask.x + largeMask.width, 64, "mask must exceed 64x64 offscreen canvas bounds")

        // Step 1: Draw the wide label at (24, 40) on 1280x720 and assert it actually populates the relocatable cache.
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        let (metalEngine, metalJS) = try makeHost(metal: .enabledDefault)
        let step1 = """
            CouchKit.canvas.width = 1280;
            CouchKit.canvas.height = 720;
            globalThis._g = CouchKit.canvas.getContext('2d');
            globalThis._g.fillStyle = '#0b1324';
            globalThis._g.fillRect(0, 0, 1280, 720);
            globalThis._g.fillStyle = '#f8fafc';
            globalThis._g.font = '700 18px sans-serif';
            globalThis._g.textAlign = 'left';
            globalThis._g.textBaseline = 'alphabetic';
            // Populates 2D-relocatable cache entry on 1280x720 with width >> 64.
            globalThis._g.fillText('WIDE CROSS-CANVAS LABEL 0123456789', 24, 40);
        """
        cpuJS.evaluateScript(step1)
        metalJS.evaluateScript(step1)

        let route = try XCTUnwrap(metalEngine.resident)
        XCTAssertGreaterThan(
            route.textReuseCount, 0,
            "large-canvas interior draw at (24, 40) must populate the relocatable text mask cache before smaller-canvas draw"
        )

        // Step 2: Draw the exact same label at (24, 40) on a 64x64 offscreen canvas (dx == 0 && dy == 0 relocatable cache hit
        // that must be rejected for exceeding destination bounds), plus reverse order on a second offscreen canvas.
        let step2 = """
            const g = globalThis._g;
            const small = document.createElement('canvas');
            small.width = 64;
            small.height = 64;
            const sg = small.getContext('2d');
            sg.fillStyle = '#1e293b';
            sg.fillRect(0, 0, 64, 64);
            sg.fillStyle = '#f8fafc';
            sg.font = '700 18px sans-serif';
            sg.textAlign = 'left';
            sg.textBaseline = 'alphabetic';
            sg.fillText('WIDE CROSS-CANVAS LABEL 0123456789', 24, 40);
            g.drawImage(small, 20, 80);

            // Reverse order: clip on 64x64 first, then draw full label on 1280x720 at an interior origin.
            const small2 = document.createElement('canvas');
            small2.width = 64;
            small2.height = 64;
            const sg2 = small2.getContext('2d');
            sg2.fillStyle = '#1e293b';
            sg2.fillRect(0, 0, 64, 64);
            sg2.fillStyle = '#38bdf8';
            sg2.font = '700 18px sans-serif';
            sg2.fillText('REVERSE WIDE LABEL 9876543210', 24, 40);
            g.drawImage(small2, 100, 80);
            g.fillStyle = '#38bdf8';
            g.fillText('REVERSE WIDE LABEL 9876543210', 24, 180);
        """
        cpuJS.evaluateScript(step2)
        metalJS.evaluateScript(step2)

        let target = try makeBGRAOutput(device: device, width: 1280, height: 720)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        try route.gpu.drain()

        let (maxErr, worstPixel) = maxBGRAvsRGBAError(bgra: readBGRAPixels(target), rgba: try readMainRGBA(cpuEngine))
        XCTAssertEqual(maxErr, 0, "cross-canvas reuse must preserve 0 LSB parity (pixel #\(worstPixel))")
        let telemetry = metalEngine.metalCanvasTelemetry()
        XCTAssertFalse(telemetry.degraded, "cross-canvas reuse must never degrade/poison the Metal session")
        XCTAssertNil(route.failure, "cross-canvas reuse must not record an ImmediateMetalSession failure")
        XCTAssertEqual(telemetry.residentReadbacks, 0)
        XCTAssertEqual(telemetry.fallbackTotal, 0)
    }

    func testDivergentLiveCTMCannotProduceFalseCacheHit() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device available")
        }

        // 1. Unit verify Key and Anchors reflect effectiveTextCTM() when live CGContext CTM diverges from state.ctm.
        let canvas = CouchBitmapCanvas(id: 902)
        canvas.resize(w: 256, h: 128)
        canvas.setFill(r: 255, g: 255, b: 255, a: 255)
        canvas.state.fontSize = 16

        let keyIdentity = try XCTUnwrap(MetalTextReuse.Key("SHIFT", x: 16, y: 36, maxWidth: -1, canvas: canvas, partialOverlap: true))
        XCTAssertNotNil(MetalTextIntegerAnchor(x: 16, y: 36, canvas: canvas))

        // Diverge live CGContext CTM without mutating logical state.ctm.
        let ctx = try XCTUnwrap(canvas.ctx)
        ctx.saveGState()
        ctx.translateBy(x: 64, y: 20)
        XCTAssertEqual(canvas.state.ctm, .identity, "logical state.ctm remains identity")
        XCTAssertNotEqual(canvas.effectiveTextCTM(), .identity, "effectiveTextCTM must reflect live CGContext transform")
        XCTAssertNil(
            MetalTextIntegerAnchor(x: 16, y: 36, canvas: canvas),
            "divergent non-identity live CTM must not be eligible for identity 2D relocation"
        )
        let keyDiverged = try XCTUnwrap(MetalTextReuse.Key("SHIFT", x: 16, y: 36, maxWidth: -1, canvas: canvas, partialOverlap: true))
        XCTAssertNotEqual(keyIdentity, keyDiverged, "cache key must distinguish divergent live CTM from logical state.ctm")
        ctx.restoreGState()

        // 2. End-to-end parity: draw with identity CTM (populates 2D cache), then diverge live CGContext CTM and draw
        // the exact same text at the exact same logical coordinates — must render at the shifted device position with 0 LSB error.
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        let (metalEngine, metalJS) = try makeHost(metal: .enabledDefault)
        let setup = """
            CouchKit.canvas.width = 256;
            CouchKit.canvas.height = 128;
            const g = CouchKit.canvas.getContext('2d');
            g.fillStyle = '#0f172a';
            g.fillRect(0, 0, 256, 128);
            g.fillStyle = '#f8fafc';
            g.font = '700 16px sans-serif';
            g.fillText('SHIFT', 16, 36);
        """
        cpuJS.evaluateScript(setup)
        metalJS.evaluateScript(setup)

        let cpuMain = try XCTUnwrap(cpuEngine.stateCanvas(for: cpuEngine.mainCanvasId))
        let metalMain = try XCTUnwrap(metalEngine.stateCanvas(for: metalEngine.mainCanvasId))
        try XCTUnwrap(cpuMain.ctx).translateBy(x: 64, y: 20)
        try XCTUnwrap(metalMain.ctx).translateBy(x: 64, y: 20)

        let secondDraw = """
            CouchKit.canvas.getContext('2d').fillText('SHIFT', 16, 36);
        """
        cpuJS.evaluateScript(secondDraw)
        metalJS.evaluateScript(secondDraw)

        let target = try makeBGRAOutput(device: device, width: 256, height: 128)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        let route = try XCTUnwrap(metalEngine.resident)
        try route.gpu.drain()

        let (maxErr, worstPixel) = maxBGRAvsRGBAError(bgra: readBGRAPixels(target), rgba: try readMainRGBA(cpuEngine))
        XCTAssertEqual(maxErr, 0, "divergent live CTM draw must not false-hit cached identity mask (pixel #\(worstPixel))")
        XCTAssertEqual(metalEngine.metalCanvasTelemetry().residentReadbacks, 0)
        XCTAssertEqual(route.gpu.metrics.textReuseHits, 0, "divergent live CTM must miss the identity cache entry")
    }

    func testOffscreenCanvasTextAndMinimalOptionDisablesTextMasks() throws {
        // 1. Offscreen canvas solid fillText + strokeText composited onto main canvas with 0 readbacks and 0 LSB parity.
        let offscreenResult = try runParity(width: 192, height: 96, maxAllowedError: 0, script: """
            g.fillStyle = '#0f172a';
            g.fillRect(0, 0, 192, 96);

            const badge = document.createElement('canvas');
            badge.width = 128;
            badge.height = 48;
            const bg = badge.getContext('2d');
            bg.fillStyle = '#1e293b';
            bg.fillRect(0, 0, 128, 48);
            bg.fillStyle = '#f8fafc';
            bg.font = '700 16px sans-serif';
            bg.textAlign = 'center';
            bg.textBaseline = 'middle';
            bg.fillText('BADGE', 64, 18);
            bg.strokeStyle = '#38bdf8';
            bg.lineWidth = 1.5;
            bg.strokeText('OK', 64, 36);

            g.drawImage(badge, 32, 24);
        """)
        let offTelemetry = offscreenResult.engine.metalCanvasTelemetry()
        XCTAssertEqual(offTelemetry.residentReadbacks, 0)
        XCTAssertEqual(offTelemetry.fallbackTotal, 0)
        XCTAssertEqual(offscreenResult.engine.discovery?.routed[.fillText, default: 0], 1)
        XCTAssertEqual(offscreenResult.engine.discovery?.routed[.strokeText, default: 0], 1)

        // 2. Conservative .minimal preset keeps textMasks disabled and falls back cleanly with 0 LSB parity.
        let minimalConfig = CouchMetalCanvasConfig(rendererOptions: .minimal)
        let minimalResult = try runParity(width: 128, height: 64, config: minimalConfig, maxAllowedError: 0, script: """
            g.fillStyle = '#102030';
            g.fillRect(0, 0, 128, 64);
            g.fillStyle = '#ffffff';
            g.font = '700 16px sans-serif';
            g.fillText('MINIMAL', 12, 36);
        """)
        XCTAssertEqual(minimalResult.engine.discovery?.routed[.fillText, default: 0], 0)
        XCTAssertEqual(minimalResult.engine.discovery?.fallback[.fillText, default: 0], 1)
    }
}
