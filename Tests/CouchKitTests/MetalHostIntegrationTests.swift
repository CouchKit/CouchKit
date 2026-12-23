import JavaScriptCore
import Metal
import XCTest

@testable import CouchKit

final class MetalHostIntegrationTests: XCTestCase {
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

    func testHostBackendSelection() {
        let standard = CouchMetalCanvasConfig()
        XCTAssertEqual(standard, .enabledDefault)
        XCTAssertTrue(standard.adaptiveBudget)
        XCTAssertTrue(standard.shouldUseMetal(compositesOverlay: false, environment: [:]))
        XCTAssertFalse(standard.shouldUseMetal(compositesOverlay: true, environment: [:]))
        XCTAssertFalse(standard.shouldUseMetal(compositesOverlay: false, environment: ["COUCHKIT_METAL_CANVAS": "0"]))
        XCTAssertFalse(CouchMetalCanvasConfig.disabled.shouldUseMetal(compositesOverlay: false, environment: [:]))
        #if os(tvOS)
        XCTAssertEqual(CouchCanvasConfig.default.metalCanvas, .enabledDefault)
        #endif
    }

    func testExplicitDisabledPreservesStockCPUPathAndPublicAPI() throws {
        let (engine, js) = try makeHost(metal: .disabled)
        XCTAssertFalse(engine.isMetalCanvasConfigured)
        XCTAssertFalse(engine.isMetalCanvasActive)
        XCTAssertTrue(engine.metalPerfFields().isEmpty)
        XCTAssertEqual(engine.metalCanvasTelemetry(), CouchMetalCanvasTelemetry())

        // Calling enableMetalCanvas with .disabled must remain a no-op.
        try engine.enableMetalCanvas(config: .disabled)
        XCTAssertFalse(engine.isMetalCanvasConfigured)
        XCTAssertFalse(engine.isMetalCanvasActive)

        js.evaluateScript("""
            CouchKit.canvas.width = 64;
            CouchKit.canvas.height = 32;
            const ctx = CouchKit.canvas.getContext('2d');
            ctx.fillStyle = '#336699';
            ctx.fillRect(0, 0, 64, 32);
        """)
        let px = try readMainRGBA(engine)
        XCTAssertEqual(Array(px.prefix(4)), [0x33, 0x66, 0x99, 0xFF])
        XCTAssertFalse(engine.isMetalCanvasActive)
    }

    func testDeniedSessionAndMissedDrawable() throws {
        var config = CouchMetalCanvasConfig.enabledDefault
        config.adaptiveBudget = false
        config.textureBudgetBytes = 0
        for denied in [true, false] {
            let (engine, js) = try makeHost(metal: denied ? config : .enabledDefault)
            js.evaluateScript("""
                CouchKit.canvas.width = 64; CouchKit.canvas.height = 32;
                const c = CouchKit.canvas.getContext('2d');
                c.fillStyle = '#336699'; c.fillRect(0, 0, 64, 32);
            """)
            let encoded = try engine.flushResident { _, _ in false }
            XCTAssertFalse(encoded)
            XCTAssertEqual(engine.hostPresentation(encoded: encoded), denied ? .cpu : .keepPrevious)
            XCTAssertEqual(engine.isMetalCanvasActive, !denied)
            if denied {
                XCTAssertNotNil(engine.presentMainDrawable())
                XCTAssertEqual(Array(try readMainRGBA(engine).prefix(4)), [51, 102, 153, 255])
            }
        }
    }

    func testFailedRetirementKeepsStaleStorageInaccessible() throws {
        let (engine, js) = try makeHost(metal: .enabledDefault)
        js.evaluateScript("""
            CouchKit.canvas.width = 64; CouchKit.canvas.height = 32;
            const c = CouchKit.canvas.getContext('2d');
            c.fillStyle = '#336699'; c.fillRect(0, 0, 64, 32);
        """)
        _ = try engine.flushResident()
        let route = try XCTUnwrap(engine.resident)
        try route.gpu.drain()
        // Simulate loss of the GPU backing before a subsequent submission.
        try route.gpu.dispose()
        XCTAssertThrowsError(try engine.flushResident { _, _ in false })
        XCTAssertThrowsError(try engine.disableMetalCanvas())
        XCTAssertTrue(engine.metalCanvasTelemetry().degraded)
        XCTAssertTrue(engine.resident === route)
        XCTAssertNil(engine.presentMainDrawable())
        XCTAssertFalse(engine.acquireCPU(engine.mainCanvasId))
    }

    func testResidentMetalFailureShowsCPUErrorOverlayAndKeepsPadServerActive() throws {
        let server = CouchPadServer(config: CouchPadConfig(httpPort: 0))
        defer { server.stop() }
        server.start()
        let deadline = Date().addingTimeInterval(3.0)
        while server.boundHTTPPort == 0 && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.005))
        }
        XCTAssertTrue(server.hasActiveListenerForTesting)
        let padPort = server.boundHTTPPort
        XCTAssertNotEqual(padPort, 0)

        let (engine, js) = try makeHost(metal: CouchMetalCanvasConfig.enabledDefault.forStandardHost())
        js.evaluateScript("""
            CouchKit.canvas.width = 640;
            CouchKit.canvas.height = 360;
            const c = CouchKit.canvas.getContext('2d');
            c.fillStyle = '#336699';
            c.fillRect(0, 0, 640, 360);
        """)
        _ = try engine.flushResident()
        let route = try XCTUnwrap(engine.resident)
        try route.gpu.drain()

        // Inject a resident GPU failure so flushResident throws and leaves route.failure != nil.
        try route.gpu.dispose()
        var caughtError: Error?
        do {
            _ = try engine.flushResident { _, _ in false }
            XCTFail("Expected resident flush to fail after GPU disposal")
        } catch {
            caughtError = error
        }
        let failure = try XCTUnwrap(caughtError)
        XCTAssertNotNil(engine.resident?.failure)

        var events: [String] = []
        var presentedDrawable: Any?
        let outcome = engine.recoverFromMetalPresentationFailure(
            failure,
            jsCtx: js,
            presentCPU: {
                events.append("presentCPU")
                let d = engine.presentMainDrawable()
                presentedDrawable = d
                return d
            },
            stopLoopKeepingServer: {
                events.append("stopLoop")
            }
        )

        XCTAssertEqual(outcome, .fatalOverlayPresented)
        XCTAssertEqual(events, ["presentCPU", "stopLoop"], "CPU error overlay must be presented before stopping the loop")
        XCTAssertTrue(engine.metalCanvasTelemetry().degraded)
        XCTAssertTrue(engine.hasDevOverlay)
        XCTAssertFalse(engine.acquireCPU(engine.mainCanvasId), "Stale main canvas backing must remain inaccessible")
        XCTAssertTrue(server.hasActiveListenerForTesting, "Pad server listener must remain active after Metal frame failure")
        XCTAssertEqual(server.boundHTTPPort, padPort)

        // Confirm the presented CPU drawable actually rendered the error card's crimson accent bar.
        let drawable = try XCTUnwrap(presentedDrawable)
        XCTAssertEqual(CFGetTypeID(drawable as AnyObject), CGImage.typeID)
        let image = drawable as! CGImage
        let data = try XCTUnwrap(image.dataProvider?.data as Data?)
        let midX = image.width / 2
        let crimsonRows = (0..<image.height).filter { y in
            let offset = y * image.bytesPerRow + midX * 4
            return data[offset] > 200 && data[offset + 1] < 120 && data[offset + 2] < 140
        }.count
        XCTAssertGreaterThan(crimsonRows, 2, "Error overlay card must be visibly drawn on the CPU canvas")
    }

    func testActivationAndObservableTelemetry() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let (engine, js) = try makeHost(metal: .enabledDefault)

        XCTAssertTrue(engine.isMetalCanvasConfigured)
        XCTAssertFalse(engine.isMetalCanvasActive)
        XCTAssertThrowsError(try engine.enableMetalCanvas(device: device, config: .enabledDefault))

        js.evaluateScript("""
            CouchKit.canvas.width = 128;
            CouchKit.canvas.height = 64;
            const ctx = CouchKit.canvas.getContext('2d');
            const sprite = document.createElement('canvas');
            sprite.width = 16; sprite.height = 16;
            const sctx = sprite.getContext('2d');
            sctx.fillStyle = '#ff5522';
            sctx.fillRect(0, 0, 16, 16);
            ctx.fillStyle = '#102030';
            ctx.fillRect(0, 0, 128, 64);
            ctx.imageSmoothingEnabled = false;
            ctx.drawImage(sprite, 12, 8);
        """)

        XCTAssertTrue(engine.isMetalCanvasActive)
        let target = try makeBGRAOutput(device: device, width: 128, height: 64)
        let encoded = try engine.encodeResidentMetal(into: target)
        XCTAssertTrue(encoded)
        try engine.resident?.gpu.drain()

        let telemetry = engine.metalCanvasTelemetry()
        XCTAssertTrue(telemetry.configured)
        XCTAssertTrue(telemetry.active)
        XCTAssertFalse(telemetry.degraded)
        XCTAssertEqual(telemetry.deviceName, device.name)
        XCTAssertEqual(telemetry.routedFillRects, 2)
        XCTAssertEqual(telemetry.routedDrawImages, 1)
        XCTAssertEqual(telemetry.routedTotal, 3)
        XCTAssertEqual(telemetry.fallbackTotal, 0)
        XCTAssertEqual(telemetry.residentReadbacks, 0)
        XCTAssertEqual(telemetry.encodedPresentations, 1)
        XCTAssertEqual(telemetry.missedPresentations, 0)
        XCTAssertGreaterThan(telemetry.residentTextureBytes, 0)

        let perfFields = engine.metalPerfFields()
        XCTAssertEqual(perfFields["metalCanvasActive"], 1.0)
        XCTAssertEqual(perfFields["metalRoutedDraws"], 3.0)
        XCTAssertEqual(perfFields["metalFallbacks"], 0.0)
        XCTAssertEqual(perfFields["metalReadbacks"], 0.0)
        XCTAssertNotNil(perfFields["metalWaits"])
        XCTAssertGreaterThan(perfFields["metalTextureMB"] ?? 0, 0)

        // Verify couchkit.d.ts stays 1:1 with every published perf key.
        let dtsURL = try XCTUnwrap(Bundle.module.url(forResource: "couchkit", withExtension: "d.ts"))
        let dts = try String(contentsOf: dtsURL, encoding: .utf8)
        for key in perfFields.keys {
            XCTAssertTrue(dts.contains("readonly \(key)?: number;"), "couchkit.d.ts missing CouchPerfMetrics.\(key)")
        }
    }

    func testResidentFillRectAndSpriteDrawImageParityWithoutReadback() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        let (metalEngine, metalJS) = try makeHost(metal: .enabledDefault)

        let setup = """
            CouchKit.canvas.width = 160;
            CouchKit.canvas.height = 96;
            const d = CouchKit.canvas.getContext('2d');
            d.imageSmoothingEnabled = false;

            const sprite = document.createElement('canvas');
            sprite.width = 16; sprite.height = 16;
            const s = sprite.getContext('2d');
            s.fillStyle = '#e04020';
            s.fillRect(0, 0, 16, 16);
            s.fillStyle = '#20d080';
            s.fillRect(2, 2, 6, 10);
            s.globalCompositeOperation = 'destination-out';
            s.fillStyle = 'rgba(0,0,0,0.5)';
            s.fillRect(10, 4, 4, 8);
            s.globalCompositeOperation = 'source-over';

            const putSprite = document.createElement('canvas');
            putSprite.width = 8; putSprite.height = 8;
            const ps = putSprite.getContext('2d');
            const img = ps.createImageData(8, 8);
            for (let y = 0; y < 8; y++) {
                for (let x = 0; x < 8; x++) {
                    const o = (y * 8 + x) * 4;
                    img.data[o] = (x * 31) & 255;
                    img.data[o + 1] = (y * 29) & 255;
                    img.data[o + 2] = ((x + y) * 19) & 255;
                    img.data[o + 3] = (x === 0 || y === 0) ? 128 : 255;
                }
            }
            ps.putImageData(img, 0, 0);

            const glow = document.createElement('canvas');
            glow.width = 12; glow.height = 12;
            const g = glow.getContext('2d');
            g.fillStyle = 'rgba(40, 80, 120, 0.5)';
            g.fillRect(0, 0, 12, 12);

            const layer = document.createElement('canvas');
            layer.width = 160; layer.height = 96;
            const l = layer.getContext('2d');
            l.imageSmoothingEnabled = false;

            function renderFrame(i, withBlur) {
                // Opaque background + translucent overlay + offscreen-clamped rect
                d.fillStyle = '#0c1824';
                d.fillRect(0, 0, 160, 96);
                d.fillStyle = 'rgba(40, 120, 200, 0.5)';
                d.fillRect(8 + i * 3, 6, 40, 24);
                d.fillStyle = '#304050';
                d.fillRect(-4, 10, 12, 20);

                // Integer-rect-clipped fillRect & drawImage
                d.save();
                d.beginPath();
                d.rect(20, 20, 60, 40);
                d.clip();
                d.fillStyle = '#204060';
                d.fillRect(10, 15, 50, 35);
                d.drawImage(sprite, 0, 0, 16, 16, 14 + i * 2, 24, 16, 16);
                d.restore();

                // 1:1 sprite, putImageData sprite, scaled 2x, mirrored, quarter turn, offscreen skip
                d.drawImage(sprite, 4 + i * 4, 60);
                d.drawImage(putSprite, 72 + i * 2, 64);
                d.drawImage(sprite, 0, 0, 16, 16, 92, 12, 32, 32);
                d.save();
                d.translate(150, 52);
                d.scale(-1, 1);
                d.drawImage(sprite, 0, 0, 16, 16, 0, 0, 16, 16);
                d.restore();
                d.save();
                d.translate(132, 68);
                d.rotate(Math.PI / 2);
                d.drawImage(putSprite, 0, 0, 8, 8, 0, 0, 8, 8);
                d.restore();
                d.drawImage(sprite, -40, -40);

                // Exact 2x lighter drawImage (non-midpoint alpha matches CoreGraphics exact rounding)
                d.save();
                d.globalCompositeOperation = 'lighter';
                d.globalAlpha = 0.75;
                d.scale(2, 2);
                d.drawImage(glow, 22 + i, 12);
                d.restore();

                // Full-source composite (with optional blur)
                if (withBlur) {
                    l.fillStyle = '#000000';
                    l.fillRect(0, 0, 160, 96);
                    l.drawImage(sprite, 30 + i * 5, 16);
                    d.save();
                    d.globalCompositeOperation = 'lighter';
                    d.filter = 'blur(2px)';
                    d.drawImage(layer, 0, 0);
                    d.restore();
                }
            }
        """
        cpuJS.evaluateScript(setup)
        metalJS.evaluateScript(setup)

        let target = try makeBGRAOutput(device: device, width: 160, height: 96)
        var maxSharpError = 0
        var maxBlurError = 0
        var frameWaits = 0

        for i in 0..<6 {
            let withBlur = i >= 3
            let waitsBefore = metalEngine.metalCanvasTelemetry().residentWaits
            cpuJS.evaluateScript("renderFrame(\(i), \(withBlur ? "true" : "false"))")
            metalJS.evaluateScript("renderFrame(\(i), \(withBlur ? "true" : "false"))")

            let encoded = try metalEngine.encodeResidentMetal(into: target)
            XCTAssertTrue(encoded)

            // Check telemetry BEFORE draining to confirm zero CPU readbacks and zero waits during render + present.
            let mid = metalEngine.metalCanvasTelemetry()
            frameWaits += mid.residentWaits - waitsBefore
            XCTAssertEqual(mid.residentReadbacks, 0, "Frame \(i) triggered an unexpected CPU readback")
            XCTAssertEqual(mid.residentWaits - waitsBefore, 0, "Frame \(i) triggered an unexpected CPU wait")

            // Drain only in test harness to inspect the presented BGRA8 texture against the CPU reference.
            try metalEngine.resident?.gpu.drain()
            let actualBGRA = readBGRAPixels(target)
            let expectedRGBA = try readMainRGBA(cpuEngine)
            let err = maxBGRAvsRGBAError(bgra: actualBGRA, rgba: expectedRGBA)
            if withBlur {
                maxBlurError = max(maxBlurError, err)
                XCTAssertLessThanOrEqual(err, 2, "Frame \(i) (blur) exceeded 2 LSB parity tolerance: \(err)")
            } else {
                maxSharpError = max(maxSharpError, err)
                XCTAssertEqual(err, 0, "Frame \(i) (sharp) had pixel mismatch: \(err)")
            }
        }

        let final = metalEngine.metalCanvasTelemetry()
        XCTAssertEqual(final.residentReadbacks, 0)
        XCTAssertEqual(frameWaits, 0)
        XCTAssertEqual(final.encodedPresentations, 6)
        XCTAssertEqual(final.fallbackTotal, 0)
        XCTAssertGreaterThan(final.routedFillRects, 20)
        XCTAssertGreaterThan(final.routedDrawImages, 35)
        print(
            "MetalHostIntegration parity: routedFillRects=\(final.routedFillRects) "
                + "routedDrawImages=\(final.routedDrawImages) readbacks=\(final.residentReadbacks) "
                + "frameWaits=\(frameWaits) uploads=\(final.residentUploads) "
                + "drawCalls=\(final.drawCalls) instancedDraws=\(final.instancedDraws) "
                + "instancedSprites=\(final.instancedSprites) sharpMaxErr=\(maxSharpError) blurMaxErr=\(maxBlurError)"
        )
    }

    func testCPUFallbackAndReadBoundariesMaintainExactParity() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        let (metalEngine, metalJS) = try makeHost(metal: .enabledDefault)

        let phase1 = """
            CouchKit.canvas.width = 128;
            CouchKit.canvas.height = 96;
            const d = CouchKit.canvas.getContext('2d');
            d.imageSmoothingEnabled = false;
            const tile = document.createElement('canvas');
            tile.width = 16; tile.height = 16;
            const t = tile.getContext('2d');
            t.fillStyle = '#33aa66';
            t.fillRect(0, 0, 16, 16);
            t.fillStyle = '#ffffff';
            t.fillRect(4, 4, 8, 8);

            d.fillStyle = '#112233';
            d.fillRect(0, 0, 128, 96);
            d.drawImage(tile, 10, 12);
        """
        cpuJS.evaluateScript(phase1)
        metalJS.evaluateScript(phase1)
        XCTAssertEqual(metalEngine.metalCanvasTelemetry().residentReadbacks, 0)

        // 1. Explicit getImageData read boundary must synchronize GPU -> CPU and match byte-for-byte.
        let readScript = "Array.from(d.getImageData(0, 0, 128, 96).data)"
        let cpuImgData = try XCTUnwrap(cpuJS.evaluateScript(readScript)?.toArray() as? [NSNumber]).map(\.uint8Value)
        let metalImgData = try XCTUnwrap(metalJS.evaluateScript(readScript)?.toArray() as? [NSNumber]).map(\.uint8Value)
        XCTAssertEqual(metalImgData, cpuImgData)
        XCTAssertEqual(metalEngine.metalCanvasTelemetry().residentReadbacks, 1)

        // 2. toDataURL boundary produces a valid PNG data URL matching CPU.
        let cpuURL = try XCTUnwrap(cpuJS.evaluateScript("CouchKit.canvas.toDataURL()")?.toString())
        let metalURL = try XCTUnwrap(metalJS.evaluateScript("CouchKit.canvas.toDataURL()")?.toString())
        XCTAssertTrue(metalURL.hasPrefix("data:image/png;base64,"))
        XCTAssertEqual(metalURL, cpuURL)

        // 3. Recording a draw list must NOT trigger a GPU readback; replaying & CPU fallback ops must sync cleanly.
        let recordScript = """
            d.fillStyle = '#aa44cc';
            d.fillRect(60, 10, 24, 24);
            d.beginDrawList();
            d.fillStyle = '#ffee33';
            d.fillRect(0, 0, 12, 12);
            d.drawImage(tile, 14, 0);
            const list = d.endDrawList();
        """
        let readsBeforeRecord = metalEngine.metalCanvasTelemetry().residentReadbacks
        cpuJS.evaluateScript(recordScript)
        metalJS.evaluateScript(recordScript)
        XCTAssertEqual(metalEngine.metalCanvasTelemetry().residentReadbacks, readsBeforeRecord)

        let fallbackAndResume = """
            // CPU fallback operations: drawList replay, strokeRect, path fill, fillText, createPattern
            d.drawList(list, 8, 44);
            d.strokeStyle = '#ff8800';
            d.lineWidth = 2;
            d.strokeRect(48, 44, 20, 16);
            d.beginPath();
            d.moveTo(80, 44);
            d.lineTo(104, 44);
            d.lineTo(92, 64);
            d.closePath();
            d.fillStyle = '#00ccff';
            d.fill();
            d.fillStyle = '#ffffff';
            d.font = 'bold 12px sans-serif';
            d.fillText('OK', 10, 84);
            const pat = d.createPattern(tile, 'repeat');
            d.fillStyle = pat;
            d.fillRect(88, 68, 32, 20);

            // Resume GPU-first draws after CPU fallbacks
            d.fillStyle = '#44ff88';
            d.fillRect(4, 4, 8, 8);
            d.drawImage(tile, 100, 8);
        """
        cpuJS.evaluateScript(fallbackAndResume)
        metalJS.evaluateScript(fallbackAndResume)

        let target = try makeBGRAOutput(device: device, width: 128, height: 96)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        try metalEngine.resident?.gpu.drain()

        let errAfterFallback = maxBGRAvsRGBAError(bgra: readBGRAPixels(target), rgba: try readMainRGBA(cpuEngine))
        XCTAssertEqual(errAfterFallback, 0)
        XCTAssertGreaterThan(metalEngine.metalCanvasTelemetry().fallbackTotal, 0)

        // 4. Full-canvas clearRect and ctx.reset() (with active clip!) must skip readback and clear the clip.
        let readsBeforeClear = metalEngine.metalCanvasTelemetry().residentReadbacks
        let clearAndReset = """
            d.save();
            d.beginPath();
            d.rect(0, 0, 20, 20);
            d.clip();
            d.fillStyle = '#ff0000';
            d.fillRect(0, 0, 128, 96);
            d.reset();
            d.fillStyle = '#224466';
            d.fillRect(40, 40, 30, 20);
        """
        cpuJS.evaluateScript(clearAndReset)
        metalJS.evaluateScript(clearAndReset)
        XCTAssertEqual(metalEngine.metalCanvasTelemetry().residentReadbacks, readsBeforeClear)

        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        try metalEngine.resident?.gpu.drain()
        let errAfterReset = maxBGRAvsRGBAError(bgra: readBGRAPixels(target), rgba: try readMainRGBA(cpuEngine))
        XCTAssertEqual(errAfterReset, 0)

        let fullClear = """
            d.clearRect(0, 0, 128, 96);
            d.fillStyle = '#123456';
            d.fillRect(2, 2, 10, 10);
        """
        let readsBeforeClearRect = metalEngine.metalCanvasTelemetry().residentReadbacks
        cpuJS.evaluateScript(fullClear)
        metalJS.evaluateScript(fullClear)
        XCTAssertEqual(metalEngine.metalCanvasTelemetry().residentReadbacks, readsBeforeClearRect)

        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target))
        try metalEngine.resident?.gpu.drain()
        let errAfterClear = maxBGRAvsRGBAError(bgra: readBGRAPixels(target), rgba: try readMainRGBA(cpuEngine))
        XCTAssertEqual(errAfterClear, 0)
    }

    func testResizeDevOverlaySampledWindowsAndDisableLifecycle() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        // Use a tight budget so a large putImageData atlas is sampled through windows instead of whole admission.
        let tightConfig = CouchMetalCanvasConfig(
            enabled: true,
            textureBudgetBytes: 768 * 1024,
            adaptiveBudget: false
        )
        let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
        let (metalEngine, metalJS) = try makeHost(metal: tightConfig)

        let script = """
            CouchKit.canvas.width = 64;
            CouchKit.canvas.height = 64;
            const d = CouchKit.canvas.getContext('2d');
            d.imageSmoothingEnabled = false;

            // Oversized atlas (~1 MiB) exceeds the 768 KiB texture budget, exercising sampled windows.
            const atlas = document.createElement('canvas');
            atlas.width = 512; atlas.height = 512;
            const a = atlas.getContext('2d');
            const patch = a.createImageData(32, 32);
            for (let i = 0; i < patch.data.length; i += 4) {
                patch.data[i] = 200;
                patch.data[i + 1] = 100;
                patch.data[i + 2] = 50;
                patch.data[i + 3] = 255;
            }
            a.putImageData(patch, 16, 24);

            d.fillStyle = '#081018';
            d.fillRect(0, 0, 64, 64);
            d.drawImage(atlas, 16, 24, 32, 32, 8, 8, 32, 32);
        """
        cpuJS.evaluateScript(script)
        metalJS.evaluateScript(script)

        let target64 = try makeBGRAOutput(device: device, width: 64, height: 64)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target64))
        try metalEngine.resident?.gpu.drain()
        XCTAssertEqual(metalEngine.metalCanvasTelemetry().residentReadbacks, 0)
        XCTAssertEqual(metalEngine.resident?.windowStats.admissions, 1)
        XCTAssertEqual(maxBGRAvsRGBAError(bgra: readBGRAPixels(target64), rgba: try readMainRGBA(cpuEngine)), 0)

        // Resize main canvas -> retires old session and re-attaches cleanly at new dimensions.
        let resizeScript = """
            CouchKit.canvas.width = 48;
            CouchKit.canvas.height = 32;
            d.fillStyle = '#4488cc';
            d.fillRect(0, 0, 48, 32);
        """
        cpuJS.evaluateScript(resizeScript)
        metalJS.evaluateScript(resizeScript)

        let target48 = try makeBGRAOutput(device: device, width: 48, height: 32)
        XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target48))
        try metalEngine.resident?.gpu.drain()
        XCTAssertEqual(maxBGRAvsRGBAError(bgra: readBGRAPixels(target48), rgba: try readMainRGBA(cpuEngine)), 0)
        XCTAssertGreaterThanOrEqual(metalEngine.metalCanvasTelemetry().attachments, 2)

        // Dev overlay active -> mainImage() synchronizes GPU main canvas and composites the overlay.
        metalJS.evaluateScript("""
            const ov = document.createElement('canvas');
            ov.width = 48; ov.height = 32;
            const oc = ov.getContext('2d');
            oc.fillStyle = '#ff0000';
            oc.fillRect(0, 0, 10, 10);
            __CK_C_SET_DEV_OVERLAY(ov._id);
        """)
        XCTAssertTrue(metalEngine.hasDevOverlay)
        XCTAssertNotNil(metalEngine.mainImage())
        metalJS.evaluateScript("__CK_C_SET_DEV_OVERLAY(0)")
        XCTAssertFalse(metalEngine.hasDevOverlay)

        // Disable Metal cleanly -> syncs pixels back to CPU and frees GPU textures.
        try metalEngine.disableMetalCanvas()
        XCTAssertFalse(metalEngine.isMetalCanvasConfigured)
        XCTAssertFalse(metalEngine.isMetalCanvasActive)
        XCTAssertEqual(metalEngine.metalCanvasTelemetry().residentTextureBytes, 0)
        XCTAssertEqual(try readMainRGBA(metalEngine), try readMainRGBA(cpuEngine))
    }

    func testTransparentCanvasCompositesOverHostBackground() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let (engine, js) = try makeHost(metal: .enabledDefault)
        js.evaluateScript("""
            CouchKit.canvas.width = 4;
            CouchKit.canvas.height = 2;
            const ctx = CouchKit.canvas.getContext('2d');
            ctx.fillStyle = 'rgba(255,0,0,0.5)';
            ctx.fillRect(0, 0, 2, 2);
        """)
        for pixelated in [true, false] {
            let target = try makeBGRAOutput(device: device, width: 4, height: 2)
            XCTAssertTrue(try engine.encodeResidentMetal(into: target, pixelated: pixelated,
                                                        clearColor: MTLClearColorMake(0, 0, 1, 1)))
            try engine.resident?.gpu.drain()
            let pixels = readBGRAPixels(target)
            XCTAssertEqual(Array(pixels[12..<16]), [255, 0, 0, 255])
            XCTAssertEqual(pixels[3], 255)
            XCTAssertEqual(Int(pixels[0]), 128, accuracy: 1)
            XCTAssertEqual(Int(pixels[2]), 128, accuracy: 1)
        }
    }

    func testPresenterLinearAndClearColorSupport() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let (engine, js) = try makeHost(metal: .enabledDefault)
        js.evaluateScript("""
            CouchKit.canvas.width = 4;
            CouchKit.canvas.height = 2;
            const ctx = CouchKit.canvas.getContext('2d');
            ctx.fillStyle = '#ff0000';
            ctx.fillRect(0, 0, 2, 2);
            ctx.fillStyle = '#0000ff';
            ctx.fillRect(2, 0, 2, 2);
        """)
        let clear = MTLClearColorMake(10.0 / 255.0, 20.0 / 255.0, 30.0 / 255.0, 1.0)
        let target = try makeBGRAOutput(device: device, width: 12, height: 10)
        XCTAssertTrue(try engine.encodeResidentMetal(into: target, pixelated: false, clearColor: clear))
        try engine.resident?.gpu.drain()
        XCTAssertEqual(engine.metalCanvasTelemetry().residentReadbacks, 0)

        let bgra = readBGRAPixels(target)
        // Top-left letterbox bar (y=0, x=0) must carry the configured clear color in BGRA order.
        XCTAssertEqual(Array(bgra.prefix(4)), [30, 20, 10, 255])
        // Middle seam pixel under linear filtering should blend red and blue (non-zero both R and B).
        let seamOffset = (5 * 12 + 5) * 4
        XCTAssertGreaterThan(bgra[seamOffset], 0)
        XCTAssertGreaterThan(bgra[seamOffset + 2], 0)
    }
}
