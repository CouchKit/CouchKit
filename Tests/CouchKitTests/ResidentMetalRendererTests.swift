import JavaScriptCore
import Metal
import XCTest

@testable import CouchKit

final class ResidentMetalRendererTests: XCTestCase {
    private func makeHost(metal: CouchMetalCanvasConfig = .disabled) throws -> (CouchCanvasEngine, JSContext) {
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

    private func maxBGRAvsRGBAError(bgra: [UInt8], rgba: [UInt8]) -> Int {
        XCTAssertEqual(bgra.count, rgba.count)
        var maxErr = 0
        for i in stride(from: 0, to: min(bgra.count, rgba.count), by: 4) {
            let eB = abs(Int(bgra[i]) - Int(rgba[i + 2]))
            let eG = abs(Int(bgra[i + 1]) - Int(rgba[i + 1]))
            let eR = abs(Int(bgra[i + 2]) - Int(rgba[i]))
            let eA = abs(Int(bgra[i + 3]) - Int(rgba[i + 3]))
            maxErr = max(maxErr, eB, eG, eR, eA)
        }
        return maxErr
    }

    func testDefaultAndMinimalRendererOptionInvariants() throws {
        let defaults = CouchMetalCanvasConfig.enabledDefault
        XCTAssertTrue(defaults.enabled)
        XCTAssertTrue(defaults.adaptiveBudget)
        XCTAssertEqual(defaults.textureBudgetBytes, 32 * 1024 * 1024)
        XCTAssertEqual(defaults.adaptiveCeilingBytes, 80 * 1024 * 1024)
        XCTAssertEqual(defaults.adaptiveReserveBytes, 256 * 1024 * 1024)
        XCTAssertEqual(defaults.maxCachedSources, 64)
        XCTAssertEqual(defaults.rendererOptions, .standard)
        XCTAssertFalse(defaults.rendererOptions.fastAxisUV, "fastAxisUV must stay OFF by default")
        XCTAssertFalse(defaults.rendererOptions.drawBatching)
        XCTAssertFalse(defaults.rendererOptions.drawStateBatching)
        XCTAssertFalse(defaults.rendererOptions.fastShimStateSkips)
        XCTAssertEqual(CouchMetalCanvasConfig(), defaults)

        let hostDefaults = defaults.forStandardHost(environment: [:])
        XCTAssertEqual(hostDefaults.rendererOptions, .standardHost)
        XCTAssertFalse(hostDefaults.rendererOptions.fastAxisUV)

        let hostNoBatch = defaults.forStandardHost(environment: ["COUCHKIT_METAL_DRAW_BATCH": "0"])
        XCTAssertFalse(hostNoBatch.rendererOptions.drawBatching)
        XCTAssertFalse(hostNoBatch.rendererOptions.drawStateBatching)
        XCTAssertTrue(hostNoBatch.rendererOptions.fastShimStateSkips)

        let hostNoShimFast = defaults.forStandardHost(environment: ["COUCHKIT_METAL_SHIM_FAST": "0"])
        XCTAssertTrue(hostNoShimFast.rendererOptions.drawBatching)
        XCTAssertTrue(hostNoShimFast.rendererOptions.drawStateBatching)
        XCTAssertFalse(hostNoShimFast.rendererOptions.fastShimStateSkips)

        let (engine, js) = try makeHost(metal: defaults)
        js.evaluateScript("""
            CouchKit.canvas.width = 64; CouchKit.canvas.height = 32;
            const c = CouchKit.canvas.getContext('2d');
            c.fillStyle = '#224466'; c.fillRect(0, 0, 64, 32);
        """)
        let route = try XCTUnwrap(engine.resident)
        XCTAssertEqual(route.textureBudget?.isAdaptive, true)
        XCTAssertEqual(route.options, .standard)
        XCTAssertEqual(route.gpu.options, .standard)
        XCTAssertTrue(route.options.fastPipelines)
        XCTAssertTrue(route.options.exactBlending)
        XCTAssertTrue(route.options.sampledWindows)
        XCTAssertTrue(route.options.fastCacheAdmission)
        XCTAssertTrue(route.options.clippedDraws)
        XCTAssertTrue(route.options.fastFills)
        XCTAssertTrue(route.options.lighterRoutes)
        XCTAssertTrue(route.options.reflections)
        XCTAssertTrue(route.options.textMasks)
        XCTAssertTrue(route.movingReflections.fastAnalytical)
        XCTAssertFalse(route.options.fastAxisUV, "fastAxisUV must stay OFF by default")
        XCTAssertFalse(route.gpu.options.fastAxisUV, "fastAxisUV must stay OFF by default")

        // Verify immutable renderer options survive resize / session re-attachment.
        js.evaluateScript("""
            CouchKit.canvas.width = 48; CouchKit.canvas.height = 24;
            c.fillStyle = '#113355'; c.fillRect(0, 0, 48, 24);
        """)
        let reattached = try XCTUnwrap(engine.resident)
        XCTAssertFalse(reattached === route)
        XCTAssertEqual(reattached.options, .standard)
        XCTAssertEqual(reattached.gpu.options, .standard)
        XCTAssertTrue(reattached.movingReflections.fastAnalytical)
        XCTAssertFalse(reattached.gpu.options.fastAxisUV)

        // Verify the conservative minimal baseline preset leaves optimized session/GPU options off.
        let (baselineEngine, baselineJS) = try makeHost(metal: CouchMetalCanvasConfig(rendererOptions: .minimal))
        baselineJS.evaluateScript("""
            CouchKit.canvas.width = 64; CouchKit.canvas.height = 32;
            const c = CouchKit.canvas.getContext('2d');
            c.fillStyle = '#224466'; c.fillRect(0, 0, 64, 32);
        """)
        let baselineRoute = try XCTUnwrap(baselineEngine.resident)
        XCTAssertEqual(baselineRoute.options, .minimal)
        XCTAssertEqual(baselineRoute.gpu.options, .minimal)
        XCTAssertFalse(baselineRoute.options.fastCacheAdmission)
        XCTAssertFalse(baselineRoute.options.fastFills)
        XCTAssertFalse(baselineRoute.options.lighterRoutes)
        XCTAssertFalse(baselineRoute.options.textMasks)
        XCTAssertFalse(baselineRoute.movingReflections.fastAnalytical)
        XCTAssertFalse(baselineRoute.gpu.options.fastAxisUV)
    }

    func testBudgetEpochMemoizesRefusalAndAdvancesOnFrameBoundary() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        // Tight budget: enough for main canvas + small window, not enough to admit a 512x512 (1 MiB) atlas whole.
        let config = CouchMetalCanvasConfig(
            enabled: true,
            textureBudgetBytes: 768 * 1024,
            adaptiveBudget: false
        )
        let (engine, js) = try makeHost(metal: config)
        js.evaluateScript("""
            CouchKit.canvas.width = 64; CouchKit.canvas.height = 64;
            const d = CouchKit.canvas.getContext('2d');
            d.imageSmoothingEnabled = false;
            const atlas = document.createElement('canvas');
            atlas.width = 512; atlas.height = 512;
            const a = atlas.getContext('2d');
            const patch = a.createImageData(16, 16);
            for (let i = 0; i < patch.data.length; i += 4) {
                patch.data[i] = 180; patch.data[i + 1] = 90; patch.data[i + 2] = 40; patch.data[i + 3] = 255;
            }
            a.putImageData(patch, 0, 0);
            d.fillStyle = '#101010';
            d.fillRect(0, 0, 64, 64);
            d.drawImage(atlas, 0, 0, 16, 16, 4, 4, 16, 16);
            d.drawImage(atlas, 0, 0, 16, 16, 24, 4, 16, 16);
        """)

        let route = try XCTUnwrap(engine.resident)
        let frameBefore = route.frame
        let epochBefore = route.budgetEpoch
        XCTAssertGreaterThanOrEqual(route.refused, 2, "Repeated draws of an oversized deferred source record refusals")
        XCTAssertEqual(route.windowStats.admissions, 1)
        XCTAssertEqual(route.windowStats.hits, 1)

        // Engine presentation boundary must advance frame and budgetEpoch even under a fixed budget.
        let target = try makeBGRAOutput(device: device, width: 64, height: 64)
        XCTAssertTrue(try engine.encodeResidentMetal(into: target))
        try route.gpu.drain()
        XCTAssertEqual(route.frame, frameBefore + 1, "Fixed-budget presentation boundary must advance route.frame")
        XCTAssertEqual(route.budgetEpoch, epochBefore + 1, "Fixed-budget presentation boundary must bump budgetEpoch")
        XCTAssertEqual(engine.metalCanvasTelemetry().residentReadbacks, 0)
    }

    func testColdLRUEvictsIdleSourcesToAdmitActiveWorkWithoutReadbacks() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        // Tight fixed budget: main 64x64 (~64 KiB baseline) + ~2 MiB leaves room for ~1 cold 512x512 sprite (~1 MiB)
        // plus headroom, so a hot 512x512 sprite needs cold LRU eviction once the cold sprite ages out.
        let config = CouchMetalCanvasConfig(
            enabled: true,
            textureBudgetBytes: 1700 * 1024,
            adaptiveBudget: false
        )
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        let (metalEngine, metalJS) = try makeHost(metal: config)

        let setup = """
            CouchKit.canvas.width = 64; CouchKit.canvas.height = 64;
            const d = CouchKit.canvas.getContext('2d');
            d.imageSmoothingEnabled = false;

            function makeTile(w, h, r, g, b) {
                const c = document.createElement('canvas');
                c.width = w; c.height = h;
                const x = c.getContext('2d');
                const img = x.createImageData(w, h);
                for (let i = 0; i < img.data.length; i += 4) {
                    img.data[i] = r; img.data[i + 1] = g; img.data[i + 2] = b; img.data[i + 3] = 255;
                }
                x.putImageData(img, 0, 0);
                return c;
            }
            const cold = makeTile(512, 512, 40, 80, 120);
            const warm = makeTile(512, 512, 200, 120, 40);

            d.fillStyle = '#081018';
            d.fillRect(0, 0, 64, 64);
            // Admit cold source into the cache on frame 0.
            d.drawImage(cold, 0, 0, 16, 16, 0, 0, 16, 16);
        """
        cpuJS.evaluateScript(setup)
        metalJS.evaluateScript(setup)

        let route = try XCTUnwrap(metalEngine.resident)
        let target = try makeBGRAOutput(device: device, width: 64, height: 64)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        try route.gpu.drain()

        // Age the cold source past the 12-frame cold threshold via real engine presentations (fixed budget).
        let frameBefore = route.frame
        for _ in 0..<14 {
            XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        }
        try route.gpu.drain()
        XCTAssertEqual(route.frame, frameBefore + 14, "Fixed-budget presentations must advance route.frame")
        let reclaimsBefore = route.successfulReclaims
        let epochBefore = route.budgetEpoch

        // Draw warm repeatedly with distinct crops so it exceeds the hot-promote window upload threshold
        // and/or triggers cold LRU reclamation during window/lighter admission.
        let warmScript = """
            d.fillStyle = '#101820';
            d.fillRect(0, 0, 64, 64);
            d.save();
            d.globalCompositeOperation = 'lighter';
            d.globalAlpha = 0.5;
            d.drawImage(warm, 0, 0, 256, 256, 4.25, 4.25, 48.5, 48.5);
            d.restore();
        """
        cpuJS.evaluateScript(warmScript)
        metalJS.evaluateScript(warmScript)

        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        try route.gpu.drain()

        XCTAssertGreaterThan(route.successfulReclaims, reclaimsBefore, "coldLRU should reclaim cold idle source")
        XCTAssertGreaterThan(route.budgetEpoch, epochBefore, "eviction should advance budgetEpoch")
        XCTAssertEqual(metalEngine.metalCanvasTelemetry().residentReadbacks, 0)
        let err = maxBGRAvsRGBAError(bgra: readBGRAPixels(target), rgba: try readMainRGBA(cpuEngine))
        XCTAssertLessThanOrEqual(err, 2)
    }

    func testDirectLighterRoutesFractionalLighterDrawsOnGPU() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        let (metalEngine, metalJS) = try makeHost(metal: .enabledDefault)

        let script = """
            CouchKit.canvas.width = 96; CouchKit.canvas.height = 64;
            const d = CouchKit.canvas.getContext('2d');
            d.imageSmoothingEnabled = false;

            const glow = document.createElement('canvas');
            glow.width = 16; glow.height = 16;
            const g = glow.getContext('2d');
            g.fillStyle = 'rgba(80, 120, 200, 1)';
            g.fillRect(0, 0, 16, 16);

            d.fillStyle = '#102030';
            d.fillRect(0, 0, 96, 64);

            // Fractional-scale lighter draw exercises the direct .uvQuad lighter route.
            d.save();
            d.globalCompositeOperation = 'lighter';
            d.globalAlpha = 0.5;
            d.drawImage(glow, 0, 0, 16, 16, 12.25, 10.25, 22.5, 18.5);
            d.restore();

            // Exact 2x lighter draw stays exact on the native path.
            d.save();
            d.globalCompositeOperation = 'lighter';
            d.globalAlpha = 0.75;
            d.scale(2, 2);
            d.drawImage(glow, 24, 8);
            d.restore();
        """
        cpuJS.evaluateScript(script)
        metalJS.evaluateScript(script)

        let route = try XCTUnwrap(metalEngine.resident)
        XCTAssertGreaterThan(route.fastDirectLighterDraws, 0, "Expected directLighter .uvQuad route")

        let target = try makeBGRAOutput(device: device, width: 96, height: 64)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        try route.gpu.drain()

        XCTAssertEqual(metalEngine.metalCanvasTelemetry().residentReadbacks, 0)
        let err = maxBGRAvsRGBAError(bgra: readBGRAPixels(target), rgba: try readMainRGBA(cpuEngine))
        XCTAssertLessThanOrEqual(err, 2)
    }

    func testFastAnalyticalMovingReflectionsAvoidProbesAndMatchCPU() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        let (metalEngine, metalJS) = try makeHost(metal: .enabledDefault)

        let script = """
            CouchKit.canvas.width = 160; CouchKit.canvas.height = 120;
            const d = CouchKit.canvas.getContext('2d');
            d.imageSmoothingEnabled = false;

            const sprite = document.createElement('canvas');
            sprite.width = 16; sprite.height = 16;
            const s = sprite.getContext('2d');
            s.fillStyle = '#e05030';
            s.fillRect(2, 2, 12, 12);
            s.fillStyle = '#ffffff';
            s.fillRect(5, 4, 6, 4);

            d.fillStyle = '#182430';
            d.fillRect(0, 0, 160, 120);

            // Convex clip (rounded-like octagon) + mirrored fractional Y reflection.
            d.save();
            d.beginPath();
            d.moveTo(20, 10);
            d.lineTo(140, 10);
            d.lineTo(150, 20);
            d.lineTo(150, 100);
            d.lineTo(140, 110);
            d.lineTo(20, 110);
            d.lineTo(10, 100);
            d.lineTo(10, 20);
            d.closePath();
            d.clip();

            for (let i = 0; i < 3; i++) {
                d.save();
                d.translate(40.3 + i * 24.7, 78.4);
                d.scale(1.0, -0.65);
                d.globalAlpha = 0.5;
                d.drawImage(sprite, 0, 0, 16, 16, 0, 0, 16, 16);
                d.restore();
            }
            d.restore();
        """
        cpuJS.evaluateScript(script)
        metalJS.evaluateScript(script)

        let route = try XCTUnwrap(metalEngine.resident)
        XCTAssertTrue(route.movingReflections.fastAnalytical)
        XCTAssertEqual(route.movingReflections.stats.drawsWithoutProbe, 3)
        XCTAssertEqual(route.movingReflections.stats.probes, 0)

        let target = try makeBGRAOutput(device: device, width: 160, height: 120)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        try route.gpu.drain()

        XCTAssertEqual(metalEngine.metalCanvasTelemetry().residentReadbacks, 0)
        let err = maxBGRAvsRGBAError(bgra: readBGRAPixels(target), rgba: try readMainRGBA(cpuEngine))
        XCTAssertLessThanOrEqual(err, 2)
    }

    func testFastEdgesFractionalFillsAndActionFillRun() throws {
        // Direct unit check on MetalBackingRect.fractional(exactEdges:fastEdges:)
        let rect = CGRect(x: 10.002, y: 20.998, width: 12.0, height: 8.0)
        let fast = MetalBackingRect.fractional(rect, .identity, nil, 100, 100, exactEdges: true, fastEdges: true)
        if case .rect(let r) = fast {
            XCTAssertEqual(r.x, 10)
            XCTAssertEqual(r.y, 21)
            XCTAssertEqual(r.width, 12)
            XCTAssertEqual(r.height, 8)
        } else {
            XCTFail("Expected .rect from fastEdges fractional coverage, got \(String(describing: fast))")
        }
        // Near-integer edge within 1/128 is rejected without fastEdges.
        let strict = MetalBackingRect.fractional(rect, .identity, nil, 100, 100, exactEdges: true, fastEdges: false)
        XCTAssertNil(strict)

        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let batchedConfig = CouchMetalCanvasConfig(
            enabled: true,
            rendererOptions: .standardHost
        )
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        let (metalEngine, metalJS) = try makeHost(metal: batchedConfig)

        let script = """
            CouchKit.canvas.width = 128; CouchKit.canvas.height = 96;
            const d = CouchKit.canvas.getContext('2d');
            d.imageSmoothingEnabled = false;
            d.fillStyle = '#0c141c';
            d.fillRect(0, 0, 128, 96);

            // Redundant state sets should be skipped by __CK_SHIM_FAST.
            d.fillStyle = '#0c141c';
            d.globalAlpha = 1;
            d.globalCompositeOperation = 'source-over';
            d.imageSmoothingEnabled = false;

            d.save();
            d.beginPath();
            d.rect(8, 8, 112, 80);
            d.clip();
            d.fillStyle = '#cc4422';
            d.fillRect(10.25, 12.25, 20.5, 14.5);
            d.fillStyle = '#22aa66';
            d.globalAlpha = 0.5;
            d.fillRect(24.25, 20.25, 30.5, 18.5);
            d.fillStyle = '#3366ff';
            d.globalAlpha = 1.0;
            d.fillRect(60.25, 16.25, 24.5, 22.5);
            d.restore();

            // Fractional lighter fillRect exercises fastEdges in additiveGeometry.
            d.save();
            d.globalCompositeOperation = 'lighter';
            d.fillStyle = 'rgba(40, 80, 120, 0.5)';
            d.fillRect(16.25, 48.25, 36.5, 20.5);
            d.restore();
        """
        cpuJS.evaluateScript(script)
        metalJS.evaluateScript(script)

        let target = try makeBGRAOutput(device: device, width: 128, height: 96)
        // encodeResidentMetal must flush queued JS draw batches automatically.
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        let route = try XCTUnwrap(metalEngine.resident)
        try route.gpu.drain()

        XCTAssertGreaterThan(metalEngine.drawBatchCounters.batchCrossings, 0)
        XCTAssertGreaterThan(metalEngine.drawBatchCounters.batchedCommands, 0)
        XCTAssertGreaterThan(route.fastNativeFills, 0)
        XCTAssertGreaterThan(route.actionFillRunRects, 0)
        let shimSkips = metalJS.evaluateScript("__CK_SHIM_STATS()")?.toInt32() ?? 0
        XCTAssertGreaterThanOrEqual(shimSkips, 4)
        XCTAssertEqual(metalEngine.metalCanvasTelemetry().residentReadbacks, 0)

        let err = maxBGRAvsRGBAError(bgra: readBGRAPixels(target), rgba: try readMainRGBA(cpuEngine))
        XCTAssertLessThanOrEqual(err, 1)
    }

    func testDeniedSessionCPUFallbackUnderHostBatching() throws {
        let deniedConfig = CouchMetalCanvasConfig(
            enabled: true,
            textureBudgetBytes: 0,
            adaptiveBudget: false,
            rendererOptions: .standardHost
        )
        let (engine, js) = try makeHost(metal: deniedConfig)
        js.evaluateScript("""
            CouchKit.canvas.width = 64; CouchKit.canvas.height = 32;
            const c = CouchKit.canvas.getContext('2d');
            c.fillStyle = '#336699';
            c.fillRect(0, 0, 64, 32);
        """)
        let encoded = try engine.flushResident { _, _ in false }
        XCTAssertFalse(encoded)
        XCTAssertEqual(engine.hostPresentation(encoded: encoded), .cpu)
        XCTAssertFalse(engine.isMetalCanvasActive)
        XCTAssertNotNil(engine.presentMainDrawable())
        XCTAssertEqual(Array(try readMainRGBA(engine).prefix(4)), [0x33, 0x66, 0x99, 0xFF])
    }

    func testExtremeFiniteReflectionCoordinatesDoNotTrap() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let (engine, js) = try makeHost(metal: .enabledDefault)

        js.evaluateScript("""
            CouchKit.canvas.width = 160; CouchKit.canvas.height = 120;
            const d = CouchKit.canvas.getContext('2d');
            d.imageSmoothingEnabled = false;

            const sprite = document.createElement('canvas');
            sprite.width = 16; sprite.height = 16;
            const s = sprite.getContext('2d');
            s.fillStyle = '#e05030';
            s.fillRect(0, 0, 16, 16);

            d.fillStyle = '#182430';
            d.fillRect(0, 0, 160, 120);

            // Case 1: interior convex path clip with huge finite reflection span (-1e20, width 2e20).
            d.save();
            d.beginPath();
            d.moveTo(20, 10);
            d.lineTo(140, 10);
            d.lineTo(150, 20);
            d.lineTo(150, 100);
            d.lineTo(140, 110);
            d.lineTo(20, 110);
            d.lineTo(10, 100);
            d.lineTo(10, 20);
            d.closePath();
            d.clip();

            d.save();
            d.translate(0, 60);
            d.scale(1.0, -0.65);
            d.globalAlpha = 0.5;
            d.drawImage(sprite, 0, 0, 16, 16, -1e20, 0, 2e20, 16);
            d.drawImage(sprite, 0, 0, 16, 16, 0, -1e20, 16, 2e20);
            d.drawImage(sprite, 0, 0, 16, 16, 1e20, 0, 1e20, 16);
            d.drawImage(sprite, 0, 0, 16, 16, -1e308, 0, 2e308, 16);
            d.restore();
            d.restore();

            // Case 2: convex path clip covering the entire canvas with huge finite reflection span.
            d.save();
            d.beginPath();
            d.moveTo(-10, -20);
            d.lineTo(170, -20);
            d.lineTo(180, 60);
            d.lineTo(170, 140);
            d.lineTo(-10, 140);
            d.lineTo(-20, 60);
            d.closePath();
            d.clip();

            d.save();
            d.translate(0, 60);
            d.scale(1.0, -0.65);
            d.globalAlpha = 0.5;
            d.drawImage(sprite, 0, 0, 16, 16, -1e20, 0, 2e20, 16);
            d.restore();
            d.restore();
        """)

        let route = try XCTUnwrap(engine.resident)
        XCTAssertTrue(route.movingReflections.fastAnalytical)
        XCTAssertGreaterThan(route.movingReflections.stats.refused + route.movingReflections.stats.draws, 0,
                             "Extreme finite reflection draws must exercise MovingReflections.imagePlan without trapping")

        let target = try makeBGRAOutput(device: device, width: 160, height: 120)
        XCTAssertTrue(try engine.encodeResidentMetal(into: target))
        try route.gpu.drain()
    }

    func testHollowSplitInvalidatedAfterGPUWriteIntoSprite() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        let (metalEngine, metalJS) = try makeHost(metal: .enabledDefault)

        let script1 = """
            CouchKit.canvas.width = 160; CouchKit.canvas.height = 160;
            const d = CouchKit.canvas.getContext('2d');
            d.imageSmoothingEnabled = false;

            // 256x128 sprite with an opaque border and large transparent (>30% area) interior hole,
            // seeded via putImageData so the sprite starts read-only (eligible for hollow split).
            const sprite = document.createElement('canvas');
            sprite.width = 256; sprite.height = 128;
            const s = sprite.getContext('2d');
            const img = s.createImageData(256, 128);
            for (let y = 0; y < 128; y++) {
                for (let x = 0; x < 256; x++) {
                    if (x < 16 || x >= 240 || y < 16 || y >= 112) {
                        const i = (y * 256 + x) * 4;
                        img.data[i] = 220; img.data[i + 1] = 60; img.data[i + 2] = 40; img.data[i + 3] = 255;
                    }
                }
            }
            s.putImageData(img, 0, 0);

            d.fillStyle = '#101820';
            d.fillRect(0, 0, 160, 160);
            // First scaled draw establishes and uses the cached interior zero hole.
            d.drawImage(sprite, 0, 0, 256, 128, 16, 8, 128, 64);
        """
        cpuJS.evaluateScript(script1)
        metalJS.evaluateScript(script1)

        let route = try XCTUnwrap(metalEngine.resident)
        XCTAssertEqual(route.hollowSpriteSplits, 1, "First scaled draw of hollow read-only sprite should establish and use zeroHole")

        let script2 = """
            // Now fill into the previously transparent center on the GPU.
            s.fillStyle = '#00ff44';
            s.fillRect(64, 32, 128, 64);
            // Second scaled draw must render the newly filled center pixels accurately.
            d.drawImage(sprite, 0, 0, 256, 128, 16, 84, 128, 64);
        """
        cpuJS.evaluateScript(script2)
        metalJS.evaluateScript(script2)

        XCTAssertEqual(route.hollowSpriteSplits, 1, "Second scaled draw must NOT reuse stale zeroHole after GPU write")
        XCTAssertFalse(route.offscreenDraws.isEmpty, "Center fill into cached sprite should run on GPU")

        let target = try makeBGRAOutput(device: device, width: 160, height: 160)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        try route.gpu.drain()

        XCTAssertEqual(metalEngine.metalCanvasTelemetry().residentReadbacks, 0)
        let bgra = readBGRAPixels(target)
        let rgba = try readMainRGBA(cpuEngine)
        let err = maxBGRAvsRGBAError(bgra: bgra, rgba: rgba)
        XCTAssertLessThanOrEqual(err, 2)

        // Verify center pixel of the second scaled draw (16 + 64, 84 + 32) = (80, 116) is green (#00ff44), not background.
        let idx = (116 * 160 + 80) * 4
        XCTAssertEqual(bgra[idx + 2], 0x00)
        XCTAssertEqual(bgra[idx + 1], 0xFF)
        XCTAssertEqual(bgra[idx + 0], 0x44)
        XCTAssertEqual(bgra[idx + 3], 0xFF)
    }

    func testDrawListIsolationPreservesLazyCGPaintStateCPUOnly() throws {
        let (engine, js) = try makeHost(metal: .disabled)
        let (refEngine, refJS) = try makeHost(metal: .disabled)

        let sharedSetup = """
            CouchKit.canvas.width = 128; CouchKit.canvas.height = 64;
            const c = CouchKit.canvas.getContext('2d');
            c.imageSmoothingEnabled = false;
            c.fillStyle = '#102030';
            c.fillRect(0, 0, 128, 64);

            // Establish a known CG fill color first via a slow path fill so lazy state divergence is observable.
            c.fillStyle = '#040404';
            c.beginPath(); c.rect(0, 0, 2, 2); c.fill();

            // Record a draw list containing a slow path draw + nested save/restore.
            c.beginDrawList();
            c.save();
            c.fillStyle = '#2040f0';
            c.globalAlpha = 1.0;
            c.globalCompositeOperation = 'source-over';
            c.save();
            c.fillStyle = '#00cc00';
            c.beginPath(); c.moveTo(4, 4); c.lineTo(18, 4); c.lineTo(18, 18); c.closePath(); c.fill();
            c.restore();
            // After inner restore, slow draw must still use #2040f0 (not #00cc00 or stale #040404).
            c.beginPath(); c.moveTo(22, 4); c.lineTo(36, 4); c.lineTo(36, 18); c.closePath(); c.fill();
            c.restore();
            const list = c.endDrawList();

            // Now lazily mutate outer fill/alpha/blend without issuing a slow draw before replay.
            c.fillStyle = '#e03020';
            c.globalAlpha = 0.5;
            c.globalCompositeOperation = 'lighter';
        """

        js.evaluateScript(sharedSetup + """
            c.drawList(list, 0, 0);
            // Outer slow draw immediately after drawList must observe outer #e03020, alpha 0.5, lighter!
            c.beginPath();
            c.moveTo(48, 8); c.lineTo(76, 8); c.lineTo(76, 36); c.lineTo(48, 36);
            c.closePath();
            c.fill();
        """)

        refJS.evaluateScript("""
            CouchKit.canvas.width = 128; CouchKit.canvas.height = 64;
            const c = CouchKit.canvas.getContext('2d');
            c.imageSmoothingEnabled = false;
            c.fillStyle = '#102030';
            c.fillRect(0, 0, 128, 64);
            c.fillStyle = '#040404';
            c.beginPath(); c.rect(0, 0, 2, 2); c.fill();

            // Direct equivalent of the drawList body under explicit save/restore (drawList scales inner alpha by outerState.alpha = 0.5).
            c.save();
            c.globalAlpha = 0.5;
            c.globalCompositeOperation = 'source-over';
            c.fillStyle = '#00cc00';
            c.beginPath(); c.moveTo(4, 4); c.lineTo(18, 4); c.lineTo(18, 18); c.closePath(); c.fill();
            c.fillStyle = '#2040f0';
            c.beginPath(); c.moveTo(22, 4); c.lineTo(36, 4); c.lineTo(36, 18); c.closePath(); c.fill();
            c.restore();

            // Outer draw with #e03020, alpha 0.5, lighter.
            c.fillStyle = '#e03020';
            c.globalAlpha = 0.5;
            c.globalCompositeOperation = 'lighter';
            c.beginPath();
            c.moveTo(48, 8); c.lineTo(76, 8); c.lineTo(76, 36); c.lineTo(48, 36);
            c.closePath();
            c.fill();
        """)

        let actual = try readMainRGBA(engine)
        let expected = try readMainRGBA(refEngine)
        XCTAssertEqual(actual, expected, "CPU drawList replay must isolate nested saves and preserve outer lazy CG paint state")
        // Verify outer square at (60, 20) used outer #e03020 + alpha 0.5 + lighter over #102030.
        let outerIdx = (20 * 128 + 60) * 4
        XCTAssertGreaterThan(actual[outerIdx], 0x70)
        XCTAssertLessThan(actual[outerIdx + 1], 0x50)
        // Verify post-inner-restore triangle at (32, 8) used #2040f0 (blue dominant), not #00cc00 or #040404.
        let innerIdx = (8 * 128 + 32) * 4
        XCTAssertGreaterThan(actual[innerIdx + 2], 0x80)
        XCTAssertLessThan(actual[innerIdx + 1], 0x50)

        // Also check lazy antialiasing sync before clip() and clearRectSlow().
        let (aaEngine, aaJS) = try makeHost(metal: .disabled)
        aaJS.evaluateScript("""
            CouchKit.canvas.width = 64; CouchKit.canvas.height = 64;
            const c = CouchKit.canvas.getContext('2d');
            c.imageSmoothingEnabled = false;
            c.fillStyle = '#000000';
            c.fillRect(0, 0, 64, 64);

            // Lazily enable smoothing right before a diagonal clip (no slow draw in between).
            c.save();
            c.imageSmoothingEnabled = true;
            c.beginPath();
            c.moveTo(2, 2); c.lineTo(60, 2); c.lineTo(2, 60); c.closePath();
            c.clip();
            c.fillStyle = '#ffffff';
            c.fillRect(0, 0, 64, 64);
            c.restore();

            // Lazily enable smoothing right before a rotated clearRect (clearRectSlow).
            c.save();
            c.fillStyle = '#ffffff';
            c.fillRect(32, 32, 32, 32);
            c.translate(48, 48);
            c.rotate(0.4);
            c.imageSmoothingEnabled = true;
            c.clearRect(-10, -10, 20, 20);
            c.restore();
        """)
        let aaPixels = try readMainRGBA(aaEngine)
        // Diagonal clip edge (around x + y == 62) must contain antialiased intermediate red values (not strictly 0 or 255).
        var clipPartialCount = 0
        for y in 4..<58 {
            for x in 4..<58 where abs((x + y) - 62) <= 2 {
                let r = aaPixels[(y * 64 + x) * 4]
                if r > 0 && r < 255 { clipPartialCount += 1 }
            }
        }
        XCTAssertGreaterThan(clipPartialCount, 5, "clip() must sync lazy shouldAntialias before clipping")

        // Rotated clearRectSlow region [32..64, 32..64] must contain antialiased partial-alpha edge pixels.
        var clearPartialCount = 0
        for y in 33..<63 {
            for x in 33..<63 {
                let a = aaPixels[(y * 64 + x) * 4 + 3]
                if a > 0 && a < 255 { clearPartialCount += 1 }
            }
        }
        XCTAssertGreaterThan(clearPartialCount, 5, "clearRectSlow() must sync lazy shouldAntialias before clearing")
    }

    func testDrawListIsolationPreservesLazyCGPaintStateMetalFallback() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        let (metalEngine, metalJS) = try makeHost(metal: .enabledDefault)

        let script = """
            CouchKit.canvas.width = 128; CouchKit.canvas.height = 64;
            const c = CouchKit.canvas.getContext('2d');
            c.imageSmoothingEnabled = false;
            c.fillStyle = '#102030';
            c.fillRect(0, 0, 128, 64);

            // Seed CG state before recording.
            c.fillStyle = '#040404';
            c.beginPath(); c.rect(0, 0, 2, 2); c.fill();

            c.beginDrawList();
            c.save();
            c.fillStyle = '#2040f0';
            c.globalAlpha = 1.0;
            c.globalCompositeOperation = 'source-over';
            c.save();
            c.fillStyle = '#00cc00';
            c.beginPath(); c.moveTo(4, 4); c.lineTo(18, 4); c.lineTo(18, 18); c.closePath(); c.fill();
            c.restore();
            c.beginPath(); c.moveTo(22, 4); c.lineTo(36, 4); c.lineTo(36, 18); c.closePath(); c.fill();
            c.restore();
            const list = c.endDrawList();

            // Outer GPU fillRect, then lazily change outer paint state before drawList fallback.
            // Enable smoothing BEFORE replay so it cannot set cgPaintDirty and repair stale outer paint afterward.
            c.fillStyle = '#102030';
            c.fillRect(40, 0, 88, 64);
            c.imageSmoothingEnabled = true;
            c.fillStyle = '#e03020';
            c.globalAlpha = 0.5;
            c.globalCompositeOperation = 'lighter';
            c.drawList(list, 0, 0);

            // Outer slow draw (antialiased path forces CPU fallback) must preserve outer fill/alpha/blend.
            c.beginPath();
            c.moveTo(48, 8); c.lineTo(76, 8); c.lineTo(76, 36); c.lineTo(48, 36);
            c.closePath();
            c.fill();
        """
        cpuJS.evaluateScript(script)
        metalJS.evaluateScript(script)

        let target = try makeBGRAOutput(device: device, width: 128, height: 64)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        let route = try XCTUnwrap(metalEngine.resident)
        try route.gpu.drain()

        let bgra = readBGRAPixels(target)
        let rgba = try readMainRGBA(cpuEngine)
        let err = maxBGRAvsRGBAError(bgra: bgra, rgba: rgba)
        XCTAssertLessThanOrEqual(err, 2, "Metal-fallback drawList replay must match CPU pixel output")

        // Independently confirm the inner blue (#2040f0, scaled by outer alpha 0.5 over #102030) triangle at (32, 8) rendered with its restored paint.
        let blueIdx = (8 * 128 + 32) * 4
        XCTAssertGreaterThan(bgra[blueIdx + 0], 0x80, "Expected inner #2040f0 triangle on blue channel")
        XCTAssertLessThan(bgra[blueIdx + 1], 0x50, "Expected inner #2040f0 triangle on green channel")
        XCTAssertLessThan(bgra[blueIdx + 2], 0x30, "Expected inner #2040f0 triangle on red channel")

        // Explicitly confirm outer lighter-blended red square at (60, 20) is NOT black/blue/green.
        let idx = (20 * 128 + 60) * 4
        XCTAssertGreaterThan(bgra[idx + 2], 0x70, "Expected outer #e03020 lighter fill on red channel")
        XCTAssertLessThan(bgra[idx + 1], 0x50)
    }

    func testFixedBudgetHonorsMaxCachedSources() throws {
        XCTAssertEqual(CanvasTextureBudget.fixed(32 * 1024 * 1024, maxEntries: 2).maxEntries, 2)
        XCTAssertEqual(CanvasTextureBudget.fixed(32 * 1024 * 1024, maxEntries: 0).maxEntries, 1)

        let config = CouchMetalCanvasConfig(
            enabled: true,
            textureBudgetBytes: 32 * 1024 * 1024,
            adaptiveBudget: false,
            maxCachedSources: 2
        )
        let (engine, js) = try makeHost(metal: config)
        js.evaluateScript("""
            CouchKit.canvas.width = 64; CouchKit.canvas.height = 64;
            const d = CouchKit.canvas.getContext('2d');
            d.imageSmoothingEnabled = false;
            d.fillStyle = '#081018';
            d.fillRect(0, 0, 64, 64);

            for (let k = 0; k < 4; k++) {
                const s = document.createElement('canvas');
                s.width = 16; s.height = 16;
                const sc = s.getContext('2d');
                const img = sc.createImageData(16, 16);
                for (let i = 0; i < img.data.length; i += 4) {
                    img.data[i] = 40 + k * 50; img.data[i + 1] = 100; img.data[i + 2] = 180; img.data[i + 3] = 255;
                }
                sc.putImageData(img, 0, 0);
                d.drawImage(s, k * 16, 0);
            }
        """)

        let route = try XCTUnwrap(engine.resident)
        XCTAssertEqual(route.textureBudget?.maxEntries, 2)
        XCTAssertLessThanOrEqual(route.gpu.cachedCount, 2, "Fixed-budget session must enforce maxCachedSources")
        XCTAssertGreaterThanOrEqual(route.refused, 2, "Sources beyond fixed maxCachedSources must be refused")
    }

    func testFractionalGPURouteDoesNotIncrementMetalFallbacks() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        let (metalEngine, metalJS) = try makeHost(metal: .enabledDefault)

        let script = """
            CouchKit.canvas.width = 64; CouchKit.canvas.height = 64;
            const d = CouchKit.canvas.getContext('2d');
            d.imageSmoothingEnabled = false;
            d.fillStyle = '#102030';
            d.fillRect(0, 0, 64, 64);
            d.save();
            d.beginPath();
            d.rect(4, 4, 56, 56);
            d.clip();
            d.fillStyle = '#cc4422';
            d.fillRect(10.25, 12.25, 20, 16);
            d.restore();
            // Unclipped fractional fill routed through residual GPU coverage must also not count as a fallback.
            d.fillStyle = '#33aa55';
            d.fillRect(34.25, 28.75, 18, 14);
        """
        cpuJS.evaluateScript(script)
        metalJS.evaluateScript(script)

        let telemetry = metalEngine.metalCanvasTelemetry()
        let perf = metalEngine.metalPerfFields()
        XCTAssertEqual(telemetry.fallbackTotal, 0, "Successful fractional GPU route must not increment fallbackTotal")
        XCTAssertEqual(perf["metalFallbacks"], 0, "Successful fractional GPU route must not increment metalFallbacks")
        XCTAssertEqual(telemetry.returnsToCPU, 0, "Successful fractional GPU route must not increment returnsToCPU")
        XCTAssertEqual(telemetry.terminalCPUTotal, 0, "Successful fractional GPU route must not hit terminal CPU fallback")
        XCTAssertGreaterThanOrEqual(telemetry.routedFillRects, 3)

        let target = try makeBGRAOutput(device: device, width: 64, height: 64)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        let route = try XCTUnwrap(metalEngine.resident)
        try route.gpu.drain()

        let err = maxBGRAvsRGBAError(bgra: readBGRAPixels(target), rgba: try readMainRGBA(cpuEngine))
        XCTAssertLessThanOrEqual(err, 1)
    }

    func testEmptyFlushDoesNotAdvanceFrameOrBudgetEpoch() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let (engine, js) = try makeHost(metal: .enabledDefault)
        js.evaluateScript("""
            CouchKit.canvas.width = 64; CouchKit.canvas.height = 64;
            const d = CouchKit.canvas.getContext('2d');
            d.fillStyle = '#102030';
            d.fillRect(0, 0, 64, 64);
        """)

        let target = try makeBGRAOutput(device: device, width: 64, height: 64)
        XCTAssertTrue(try engine.encodeResidentMetal(into: target))
        let route = try XCTUnwrap(engine.resident)
        try route.gpu.drain()

        let frameBefore = route.frame
        let epochBefore = route.budgetEpoch

        // Empty presentation-free flushes must not advance frame or budgetEpoch.
        XCTAssertFalse(try engine.flushResident())
        XCTAssertFalse(try engine.flushResident())
        XCTAssertEqual(route.frame, frameBefore, "Empty flush must not advance route.frame")
        XCTAssertEqual(route.budgetEpoch, epochBefore, "Empty flush must not advance route.budgetEpoch")

        // A presentation boundary with a missed drawable commits history and advances frame/budgetEpoch.
        XCTAssertFalse(try engine.flushResident { _, _ in false })
        XCTAssertEqual(route.frame, frameBefore + 1, "Missed-drawable presentation boundary must still advance route.frame")
        XCTAssertEqual(route.budgetEpoch, epochBefore + 1, "Missed-drawable presentation boundary must still advance route.budgetEpoch")

        // A non-empty presentation-free flush submits work and advances frame/budgetEpoch.
        js.evaluateScript("""
            d.fillStyle = '#4080c0';
            d.fillRect(8, 8, 16, 16);
        """)
        XCTAssertFalse(try engine.flushResident())
        try route.gpu.drain()
        XCTAssertEqual(route.frame, frameBefore + 2, "Non-empty submission flush must advance route.frame")
        XCTAssertEqual(route.budgetEpoch, epochBefore + 2, "Non-empty submission flush must advance route.budgetEpoch")

        // Subsequent empty flush again leaves frame and budgetEpoch unchanged.
        XCTAssertFalse(try engine.flushResident())
        XCTAssertEqual(route.frame, frameBefore + 2)
        XCTAssertEqual(route.budgetEpoch, epochBefore + 2)
    }

    func testCoverageProbesSyncLazyAntialiasingAndPreserveOuterPaint() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())

        // 1. Direct fillRectCoverage + clipCoverage probes after smooth=true -> CPU draw -> lazy smooth=false.
        let (probeEngine, probeJS) = try makeHost(metal: .disabled)
        probeJS.evaluateScript("""
            CouchKit.canvas.width = 64; CouchKit.canvas.height = 64;
            const c = CouchKit.canvas.getContext('2d');
            c.imageSmoothingEnabled = true;
            c.fillStyle = '#081018';
            // Slow CPU path draw so CGContext caches allowsAntialiasing=true / shouldAntialias=true.
            c.beginPath();
            c.moveTo(0, 0); c.lineTo(4, 0); c.lineTo(0, 4); c.closePath();
            c.fill();
            // Flip back to non-antialiased via the lazy cgPaintDirty path.
            c.imageSmoothingEnabled = false;
            c.fillStyle = '#e03020';
            c.globalAlpha = 0.5;
            c.globalCompositeOperation = 'lighter';
        """)
        let probeCanvas = try XCTUnwrap(probeEngine.canvas(for: probeEngine.mainCanvasId))
        XCTAssertTrue(probeCanvas.cgPaintDirty, "Expected lazy smooth/paint change to leave cgPaintDirty=true")

        let fracRect = CGRect(x: 10.25, y: 12.25, width: 20, height: 16)
        let fracRegion = PixelBounds(x0: 8, y0: 10, x1: 34, y1: 32)
        let fracCoverage = try XCTUnwrap(probeCanvas.fillRectCoverage(fracRect, in: fracRegion))
        XCTAssertTrue(fracCoverage.contains(255), "Fractional fillRectCoverage must cover interior pixels")
        XCTAssertTrue(
            fracCoverage.allSatisfy { $0 == 0 || $0 == 255 },
            "fillRectCoverage must sync lazy smooth=false instead of leaking cached antialiasing"
        )

        // Compare fillRectCoverage byte-for-byte against CPU fillRect with smooth=false on a clean canvas.
        let (refFillEngine, refFillJS) = try makeHost(metal: .disabled)
        refFillJS.evaluateScript("""
            CouchKit.canvas.width = 64; CouchKit.canvas.height = 64;
            const c = CouchKit.canvas.getContext('2d');
            c.imageSmoothingEnabled = false;
            c.fillStyle = '#ffffff';
            c.fillRect(10.25, 12.25, 20, 16);
        """)
        let refFillRGBA = try readMainRGBA(refFillEngine)
        let w = fracRegion.x1 - fracRegion.x0
        let h = fracRegion.y1 - fracRegion.y0
        var expectedFracCoverage = [UInt8](repeating: 0, count: w * h)
        for row in 0..<h {
            for col in 0..<w {
                let px = ((fracRegion.y0 + row) * 64 + (fracRegion.x0 + col)) * 4
                expectedFracCoverage[row * w + col] = refFillRGBA[px + 3]
            }
        }
        XCTAssertEqual(fracCoverage, expectedFracCoverage, "fillRectCoverage must match CPU fillRect with smooth=false")

        // Verify outer lazy paint (#e03020, alpha 0.5, lighter, smooth=false) remained intact after probe.
        probeJS.evaluateScript("""
            c.beginPath();
            c.moveTo(40, 8); c.lineTo(56, 8); c.lineTo(56, 24); c.lineTo(40, 24);
            c.closePath();
            c.fill();
        """)
        let probePixels = try readMainRGBA(probeEngine)
        let outerIdx = (16 * 64 + 48) * 4
        XCTAssertGreaterThan(probePixels[outerIdx], 0x60, "Outer fillStyle red must survive withClearedBitmapRegion")
        XCTAssertLessThan(probePixels[outerIdx + 1], 0x30, "Outer fillStyle green must survive withClearedBitmapRegion")
        XCTAssertLessThan(probePixels[outerIdx + 2], 0x25, "Outer fillStyle blue must survive withClearedBitmapRegion")
        XCTAssertGreaterThan(probePixels[outerIdx + 3], 0x70, "Outer globalAlpha must survive withClearedBitmapRegion")
        XCTAssertLessThan(probePixels[outerIdx + 3], 0x90, "Outer globalAlpha must not stick at probe alpha=1")

        // 2. Direct clipCoverage probe under an angled clip after smooth=true -> clip -> lazy smooth=false.
        // Quartz rasterizes a clip path on the first draw under it using the live antialiasing state;
        // without syncing cgPaintDirty, clipCoverage leaks smooth=true from clip() and disagrees with CPU fillRect.
        let clipSetup = """
            CouchKit.canvas.width = 64; CouchKit.canvas.height = 64;
            const c = CouchKit.canvas.getContext('2d');
            c.imageSmoothingEnabled = true;
            c.beginPath();
            c.moveTo(6, 6); c.lineTo(54, 14); c.lineTo(14, 54); c.closePath();
            c.clip();
            c.imageSmoothingEnabled = false;
        """
        let (clipEngine, clipJS) = try makeHost(metal: .disabled)
        clipJS.evaluateScript(clipSetup)
        let clipCanvas = try XCTUnwrap(clipEngine.canvas(for: clipEngine.mainCanvasId))
        XCTAssertTrue(clipCanvas.cgPaintDirty, "Expected lazy smooth=false after clip() to leave cgPaintDirty=true")
        let clipCov = try XCTUnwrap(clipCanvas.clipCoverage(x0: 0, y0: 0, w: 64, h: 64))
        XCTAssertTrue(clipCov.contains(255))
        XCTAssertTrue(
            clipCov.allSatisfy { $0 == 0 || $0 == 255 },
            "clipCoverage must sync lazy smooth=false for binary clip coverage"
        )

        let (refClipEngine, refClipJS) = try makeHost(metal: .disabled)
        refClipJS.evaluateScript(clipSetup + """
            c.fillStyle = '#ffffff';
            c.fillRect(0, 0, 64, 64);
        """)
        let refClipRGBA = try readMainRGBA(refClipEngine)
        let expectedClipCov = (0..<(64 * 64)).map { refClipRGBA[$0 * 4 + 3] }
        XCTAssertEqual(clipCov, expectedClipCov, "clipCoverage must match CPU clip+fillRect with smooth=false")

        // 3. End-to-end Metal route: residualFillRect and clippedFill after smooth=true -> CPU draw -> lazy smooth=false.
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        // Route fractional unclipped rects to residualFillRect and angled clipped rects to clippedFill.
        var probeOptions = MetalRendererOptions.standard
        probeOptions.residualSolidDraws = false
        probeOptions.frostedClippedDraws = true
        let (metalEngine, metalJS) = try makeHost(metal: CouchMetalCanvasConfig(rendererOptions: probeOptions))
        let e2eScript = """
            CouchKit.canvas.width = 64; CouchKit.canvas.height = 64;
            const d = CouchKit.canvas.getContext('2d');

            // Prime CGContext with smooth=true via a CPU path draw.
            d.imageSmoothingEnabled = true;
            d.fillStyle = '#203040';
            d.beginPath();
            d.moveTo(2, 2); d.lineTo(8, 2); d.lineTo(2, 8); d.closePath();
            d.fill();

            // Lazily flip smooth=false, then reclaim GPU ownership with an opaque full-canvas fillRect
            // (stays on GPU without calling syncCGPaintIfNeeded).
            d.imageSmoothingEnabled = false;
            d.fillStyle = '#102030';
            d.fillRect(0, 0, 64, 64);

            // Fractional fillRect must route through residualFillRect on GPU with crisp binary coverage.
            d.fillStyle = '#33aa55';
            d.fillRect(30.25, 28.75, 20, 16);

            // Establish an angled clip while smooth=true, then lazily flip smooth=false before clippedFill.
            d.save();
            d.imageSmoothingEnabled = true;
            d.beginPath();
            d.moveTo(4, 4); d.lineTo(36, 10); d.lineTo(10, 36); d.closePath();
            d.clip();
            d.imageSmoothingEnabled = false;
            d.fillStyle = '#cc4422';
            d.fillRect(4, 4, 34, 34);
            d.restore();
        """
        cpuJS.evaluateScript(e2eScript)
        metalJS.evaluateScript(e2eScript)

        let telemetry = metalEngine.metalCanvasTelemetry()
        XCTAssertEqual(telemetry.terminalCPUTotal, 1, "Only the initial priming path fill should hit terminal CPU; residualFillRect and clippedFill must stay on GPU")

        let target = try makeBGRAOutput(device: device, width: 64, height: 64)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        let route = try XCTUnwrap(metalEngine.resident)
        try route.gpu.drain()

        let bgra = readBGRAPixels(target)
        let rgba = try readMainRGBA(cpuEngine)
        let err = maxBGRAvsRGBAError(bgra: bgra, rgba: rgba)
        XCTAssertLessThanOrEqual(err, 1, "Metal clippedFill/residualFillRect after smooth=true->false must match CPU")
    }
}
