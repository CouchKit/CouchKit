import JavaScriptCore
import Metal
import XCTest

@testable import CouchKit

/// Parameterized Metal-vs-CPU Canvas2D parity matrix exercising core `Canvas2DParityTests` scenes under
/// `CouchMetalCanvasConfig.enabledDefault` against the CPU CoreGraphics reference renderer.
final class MetalCPUParityMatrixTests: XCTestCase {
    private struct ParityScene {
        let name: String
        let width: Int
        let height: Int
        /// Maximum per-channel (R/G/B/A) error allowed between Metal BGRA output and CPU RGBA reference.
        let maxChannelError: Int
        /// Minimum direct Metal `fillRect` draws required.
        let minRoutedFillRects: Int
        /// Minimum direct Metal `drawImage` draws required.
        let minRoutedDrawImages: Int
        /// When true, asserts zero GPU->CPU readbacks and zero fallbacks (pure Metal path).
        let expectsPureMetalZeroReadback: Bool
        /// When true, asserts intentional CPU fallback transition occurred (`fallbackTotal > 0`) alongside Metal routing.
        let expectsIntentionalFallback: Bool
        /// Distinctive pixel checks run against the rendered RGBA reference (and therefore Metal output within `maxChannelError`).
        let verifyPixels: ([UInt8], Int, Int, String) -> Void
        let script: String
    }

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

    private static func rgbaPixel(_ rgba: [UInt8], width: Int, x: Int, y: Int) -> [UInt8] {
        let i = (y * width + x) * 4
        return [rgba[i], rgba[i + 1], rgba[i + 2], rgba[i + 3]]
    }

    private static func countDistinctPixels(
        _ rgba: [UInt8], width: Int, x0: Int, y0: Int, x1: Int, y1: Int, differingFrom bg: [UInt8]
    ) -> Int {
        var count = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                if rgbaPixel(rgba, width: width, x: x, y: y) != bg {
                    count += 1
                }
            }
        }
        return count
    }

    func testMetalVsCPUParityMatrix() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal device available")
        }

        let scenes: [ParityScene] = [
            ParityScene(
                name: "solidFillRectsAndAlpha",
                width: 128,
                height: 96,
                maxChannelError: 0,
                minRoutedFillRects: 3,
                minRoutedDrawImages: 0,
                expectsPureMetalZeroReadback: true,
                expectsIntentionalFallback: false,
                verifyPixels: { rgba, w, _, name in
                    let bg = Self.rgbaPixel(rgba, width: w, x: 2, y: 2)
                    XCTAssertEqual(bg, [20, 36, 60, 255], "[\(name)] background pixel")
                    let redBlend = Self.rgbaPixel(rgba, width: w, x: 20, y: 16)
                    XCTAssertGreaterThan(redBlend[0], 100, "[\(name)] translucent red rect must blend over bg")
                    let overlap = Self.rgbaPixel(rgba, width: w, x: 50, y: 36)
                    let greenOnly = Self.rgbaPixel(rgba, width: w, x: 90, y: 65)
                    XCTAssertGreaterThan(greenOnly[1], 140, "[\(name)] translucent green rect must blend over bg")
                    XCTAssertNotEqual(overlap, redBlend, "[\(name)] overlap must differ from red-only region")
                    XCTAssertNotEqual(overlap, greenOnly, "[\(name)] overlap must differ from green-only region")
                },
                script: """
                    g.fillStyle = '#14243c';
                    g.fillRect(0, 0, 128, 96);
                    g.fillStyle = 'rgba(220, 90, 60, 0.5)';
                    g.fillRect(12, 10, 64, 48);
                    g.globalAlpha = 0.6;
                    g.fillStyle = '#38d890';
                    g.fillRect(40, 28, 70, 50);
                    g.globalAlpha = 1;
                """
            ),
            ParityScene(
                name: "partialAndFullClearRect",
                width: 128,
                height: 96,
                maxChannelError: 0,
                minRoutedFillRects: 3,
                minRoutedDrawImages: 0,
                expectsPureMetalZeroReadback: false,
                expectsIntentionalFallback: false,
                verifyPixels: { rgba, w, _, name in
                    // Outer border was painted '#c83250' then wiped by full clearRect(0, 0, 128, 96).
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 2, y: 2), [0, 0, 0, 0], "[\(name)] full clearRect must clear border")
                    // Interior base rect survives outside the partial clear.
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 12, y: 12), [36, 60, 90, 255], "[\(name)] post-full-clear fillRect")
                    // Partial clearRect punches a transparent hole inside the base rect.
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 28, y: 22), [0, 0, 0, 0], "[\(name)] partial clearRect must clear interior")
                    // Post-clear fillRect renders cleanly over the cleared area.
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 60, y: 50), [224, 96, 64, 255], "[\(name)] post-partial-clear fillRect")
                },
                script: """
                    g.fillStyle = '#c83250';
                    g.fillRect(0, 0, 128, 96);
                    g.clearRect(0, 0, 128, 96);
                    g.fillStyle = '#243c5a';
                    g.fillRect(8, 8, 112, 80);
                    g.clearRect(24, 18, 48, 36);
                    g.fillStyle = '#e06040';
                    g.fillRect(40, 30, 56, 40);
                """
            ),
            ParityScene(
                name: "spriteDrawImageCropScaleAndClip",
                width: 128,
                height: 96,
                maxChannelError: 0,
                minRoutedFillRects: 1,
                minRoutedDrawImages: 3,
                expectsPureMetalZeroReadback: true,
                expectsIntentionalFallback: false,
                verifyPixels: { rgba, w, _, name in
                    let bg = Self.rgbaPixel(rgba, width: w, x: 2, y: 2)
                    XCTAssertEqual(bg, [16, 24, 40, 255], "[\(name)] background pixel")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 10, y: 12), [224, 64, 80, 255], "[\(name)] 1:1 sprite top-left quadrant")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 22, y: 12), [48, 200, 120, 255], "[\(name)] 1:1 sprite top-right quadrant")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 44, y: 14), [224, 64, 80, 255], "[\(name)] scaled crop top-left")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 66, y: 14), [48, 200, 120, 255], "[\(name)] scaled crop top-right")
                    // Clipped sprite: inside clip is blended, outside clip (inside draw rect 68..116 x 8..56) stays bg.
                    XCTAssertNotEqual(Self.rgbaPixel(rgba, width: w, x: 80, y: 20), bg, "[\(name)] clipped sprite inside clip")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 80, y: 10), bg, "[\(name)] clipped sprite above clip must stay bg")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 110, y: 20), bg, "[\(name)] clipped sprite right of clip must stay bg")
                },
                script: """
                    const sp = document.createElement('canvas');
                    sp.width = 24; sp.height = 24;
                    const s = sp.getContext('2d');
                    s.fillStyle = '#e04050'; s.fillRect(0, 0, 12, 12);
                    s.fillStyle = '#30c878'; s.fillRect(12, 0, 12, 12);
                    s.fillStyle = '#3888f0'; s.fillRect(0, 12, 12, 12);
                    s.fillStyle = 'rgba(255, 220, 60, 0.75)'; s.fillRect(12, 12, 12, 12);

                    g.fillStyle = '#101828';
                    g.fillRect(0, 0, 128, 96);
                    g.drawImage(sp, 6, 8);
                    g.drawImage(sp, 4, 4, 16, 16, 40, 10, 32, 32);
                    g.save();
                    g.beginPath(); g.rect(76, 14, 30, 30); g.clip();
                    g.globalAlpha = 0.5;
                    g.drawImage(sp, 0, 0, 24, 24, 68, 8, 48, 48);
                    g.restore();
                """
            ),
            ParityScene(
                name: "curvesArcsAndEllipse",
                width: 128,
                height: 96,
                maxChannelError: 0,
                minRoutedFillRects: 1,
                minRoutedDrawImages: 0,
                expectsPureMetalZeroReadback: false,
                expectsIntentionalFallback: false,
                verifyPixels: { rgba, w, _, name in
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 2, y: 2), [13, 19, 33, 255], "[\(name)] background pixel")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 30, y: 72), [255, 82, 82, 255], "[\(name)] quadratic curve interior")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 96, y: 72), [64, 196, 255, 255], "[\(name)] bezier curve interior")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 64, y: 48), [105, 240, 174, 255], "[\(name)] ellipse interior")
                },
                script: """
                    g.fillStyle = '#0d1321';
                    g.fillRect(0, 0, 128, 96);
                    g.fillStyle = '#ff5252';
                    g.beginPath(); g.moveTo(8, 84); g.quadraticCurveTo(36, 0, 64, 84); g.closePath(); g.fill();
                    g.fillStyle = '#40c4ff';
                    g.beginPath(); g.moveTo(56, 84); g.bezierCurveTo(60, 10, 110, 10, 118, 84); g.closePath(); g.fill();
                    g.fillStyle = '#69f0ae';
                    g.beginPath(); g.ellipse(64, 48, 30, 14, Math.PI / 4, 0, Math.PI * 1.5, false); g.closePath(); g.fill();
                """
            ),
            ParityScene(
                name: "lineDashCapsJoinsAndTransforms",
                width: 128,
                height: 96,
                maxChannelError: 0,
                minRoutedFillRects: 1,
                minRoutedDrawImages: 0,
                expectsPureMetalZeroReadback: false,
                expectsIntentionalFallback: false,
                verifyPixels: { rgba, w, _, name in
                    let bg = Self.rgbaPixel(rgba, width: w, x: 2, y: 2)
                    XCTAssertEqual(bg, [17, 24, 39, 255], "[\(name)] background pixel")
                    let dashHits = Self.countDistinctPixels(rgba, width: w, x0: 14, y0: 13, x1: 98, y1: 20, differingFrom: bg)
                    XCTAssertGreaterThan(dashHits, 40, "[\(name)] dashed horizontal stroke must paint pixels")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 64, y: 64), [167, 139, 250, 255], "[\(name)] rotated roundRect center")
                },
                script: """
                    g.fillStyle = '#111827';
                    g.fillRect(0, 0, 128, 96);
                    g.save();
                    g.translate(16, 16);
                    g.strokeStyle = '#fbbf24';
                    g.lineWidth = 4;
                    g.lineCap = 'round';
                    g.lineJoin = 'bevel';
                    g.setLineDash([8, 4]);
                    g.lineDashOffset = 2;
                    g.beginPath(); g.moveTo(0, 0); g.lineTo(80, 0); g.lineTo(80, 48); g.stroke();
                    g.restore();
                    g.save();
                    g.translate(64, 64);
                    g.rotate(0.35);
                    g.fillStyle = '#a78bfa';
                    g.beginPath(); g.roundRect(-24, -12, 48, 24, [4, 8, 4, 8]); g.fill();
                    g.restore();
                """
            ),
            ParityScene(
                name: "gradientsPatternsAndShadows",
                width: 128,
                height: 96,
                maxChannelError: 0,
                minRoutedFillRects: 1,
                minRoutedDrawImages: 0,
                expectsPureMetalZeroReadback: false,
                expectsIntentionalFallback: false,
                verifyPixels: { rgba, w, _, name in
                    let bg = Self.rgbaPixel(rgba, width: w, x: 2, y: 2)
                    XCTAssertEqual(bg, [15, 23, 42, 255], "[\(name)] background pixel")
                    // Linear gradient left vs right must vary across the shadowed rect.
                    let gradL = Self.rgbaPixel(rgba, width: w, x: 18, y: 28)
                    let gradR = Self.rgbaPixel(rgba, width: w, x: 56, y: 28)
                    XCTAssertNotEqual(gradL, bg, "[\(name)] linear gradient must paint over bg")
                    XCTAssertNotEqual(gradL, gradR, "[\(name)] linear gradient must vary across rect")
                    // Shadow cast below/right of the gradient rect darkens the background.
                    let shadowPx = Self.rgbaPixel(rgba, width: w, x: 40, y: 52)
                    XCTAssertLessThan(shadowPx[2], bg[2], "[\(name)] drop shadow must darken bg below rect")
                    // Pattern fill creates repeating 4x4 checkerboard cells at (14, 60, 48, 24).
                    let patCellA = Self.rgbaPixel(rgba, width: w, x: 16, y: 64)
                    let patCellB = Self.rgbaPixel(rgba, width: w, x: 20, y: 64)
                    XCTAssertEqual(patCellA, [56, 189, 248, 255], "[\(name)] pattern cell A")
                    XCTAssertEqual(patCellB, [244, 114, 182, 255], "[\(name)] pattern cell B")
                    // Radial gradient center is bright yellow '#fde047'.
                    let radialCenter = Self.rgbaPixel(rgba, width: w, x: 92, y: 48)
                    XCTAssertGreaterThan(radialCenter[0], 240, "[\(name)] radial gradient center red")
                    XCTAssertGreaterThan(radialCenter[1], 210, "[\(name)] radial gradient center green")
                },
                script: """
                    g.fillStyle = '#0f172a';
                    g.fillRect(0, 0, 128, 96);
                    const lg = g.createLinearGradient(8, 8, 120, 88);
                    lg.addColorStop(0, '#f43f5e');
                    lg.addColorStop(1, '#3b82f6');
                    g.save();
                    g.shadowColor = 'rgba(0, 0, 0, 0.65)';
                    g.shadowBlur = 6;
                    g.shadowOffsetX = 4;
                    g.shadowOffsetY = 5;
                    g.fillStyle = lg;
                    g.fillRect(14, 14, 48, 36);
                    g.restore();

                    const patTile = document.createElement('canvas');
                    patTile.width = 8; patTile.height = 8;
                    const pctx = patTile.getContext('2d');
                    pctx.fillStyle = '#38bdf8'; pctx.fillRect(0, 0, 4, 4); pctx.fillRect(4, 4, 4, 4);
                    pctx.fillStyle = '#f472b6'; pctx.fillRect(4, 0, 4, 4); pctx.fillRect(0, 4, 4, 4);
                    const pat = g.createPattern(patTile, 'repeat');
                    g.fillStyle = pat;
                    g.fillRect(14, 60, 48, 24);

                    const rg = g.createRadialGradient(92, 48, 2, 92, 48, 24);
                    rg.addColorStop(0, '#fde047');
                    rg.addColorStop(1, '#ea580c');
                    g.fillStyle = rg;
                    g.beginPath(); g.arc(92, 48, 24, 0, Math.PI * 2); g.fill();
                """
            ),
            ParityScene(
                name: "compositingAndBlendModes",
                width: 128,
                height: 96,
                maxChannelError: 1,
                minRoutedFillRects: 2,
                minRoutedDrawImages: 0,
                expectsPureMetalZeroReadback: false,
                expectsIntentionalFallback: false,
                verifyPixels: { rgba, w, _, name in
                    let bg = Self.rgbaPixel(rgba, width: w, x: 2, y: 2)
                    XCTAssertEqual(bg, [32, 48, 80, 255], "[\(name)] background pixel")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 16, y: 16), [208, 64, 64, 255], "[\(name)] source-over red rect")
                    let lighterPx = Self.rgbaPixel(rgba, width: w, x: 36, y: 30)
                    XCTAssertGreaterThan(lighterPx[0], 220, "[\(name)] lighter additive blend red")
                    XCTAssertGreaterThan(lighterPx[2], 200, "[\(name)] lighter additive blend blue")
                    let multiplyPx = Self.rgbaPixel(rgba, width: w, x: 76, y: 24)
                    XCTAssertNotEqual(multiplyPx, bg, "[\(name)] multiply blend region")
                    let screenPx = Self.rgbaPixel(rgba, width: w, x: 104, y: 60)
                    XCTAssertGreaterThan(screenPx[2], bg[2], "[\(name)] screen blend brightens blue")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 55, y: 48)[3], 0, "[\(name)] destination-out must punch alpha=0")
                },
                script: """
                    g.fillStyle = '#203050';
                    g.fillRect(0, 0, 128, 96);
                    g.fillStyle = '#d04040';
                    g.fillRect(10, 10, 44, 44);
                    g.globalCompositeOperation = 'lighter';
                    g.fillStyle = '#3070b0';
                    g.fillRect(28, 22, 44, 44);
                    g.globalCompositeOperation = 'multiply';
                    g.fillStyle = '#80c060';
                    g.fillRect(54, 14, 44, 44);
                    g.globalCompositeOperation = 'screen';
                    g.fillStyle = '#6040a0';
                    g.fillRect(72, 34, 44, 44);
                    g.globalCompositeOperation = 'destination-out';
                    g.fillRect(46, 40, 20, 18);
                    g.globalCompositeOperation = 'source-over';
                """
            ),
            ParityScene(
                name: "pureHUDTextZeroReadback",
                width: 192,
                height: 112,
                maxChannelError: 0,
                minRoutedFillRects: 2,
                minRoutedDrawImages: 0,
                expectsPureMetalZeroReadback: true,
                expectsIntentionalFallback: false,
                verifyPixels: { rgba, w, _, name in
                    let bg = Self.rgbaPixel(rgba, width: w, x: 2, y: 2)
                    let barBg = Self.rgbaPixel(rgba, width: w, x: 10, y: 10)
                    XCTAssertEqual(bg, [15, 23, 42, 255], "[\(name)] background pixel")
                    XCTAssertEqual(barBg, [30, 41, 59, 255], "[\(name)] HUD bar pixel")
                    let titleHits = Self.countDistinctPixels(rgba, width: w, x0: 12, y0: 10, x1: 180, y1: 38, differingFrom: barBg)
                    let scoreHits = Self.countDistinctPixels(rgba, width: w, x0: 20, y0: 42, x1: 172, y1: 72, differingFrom: bg)
                    let strokeHits = Self.countDistinctPixels(rgba, width: w, x0: 24, y0: 76, x1: 168, y1: 104, differingFrom: bg)
                    XCTAssertGreaterThan(titleHits, 40, "[\(name)] HUD title fillText must paint pixels")
                    XCTAssertGreaterThan(scoreHits, 40, "[\(name)] squeezed HUD score fillText must paint pixels")
                    XCTAssertGreaterThan(strokeHits, 30, "[\(name)] HUD strokeText must paint pixels")
                },
                script: """
                    g.fillStyle = '#0f172a';
                    g.fillRect(0, 0, 192, 112);
                    g.fillStyle = '#1e293b';
                    g.fillRect(8, 8, 176, 30);

                    g.fillStyle = '#f8fafc';
                    g.font = '700 16px sans-serif';
                    g.textAlign = 'left';
                    g.textBaseline = 'middle';
                    g.letterSpacing = '1px';
                    g.fillText('HUD READY', 16, 23);

                    g.save();
                    g.beginPath();
                    g.rect(16, 42, 160, 30);
                    g.clip();
                    g.fillStyle = 'rgba(250, 204, 21, 0.85)';
                    g.font = 'bold 18px monospace';
                    g.textAlign = 'center';
                    g.textBaseline = 'top';
                    g.letterSpacing = '0px';
                    g.fillText('SCORE 00123456', 96, 46, 128);
                    g.restore();

                    g.strokeStyle = '#38bdf8';
                    g.lineWidth = 1.5;
                    g.font = '700 18px sans-serif';
                    g.textAlign = 'right';
                    g.textBaseline = 'bottom';
                    g.strokeText('GO!', 164, 102);
                """
            ),
            ParityScene(
                name: "textAndPath2DClip",
                width: 128,
                height: 96,
                maxChannelError: 0,
                minRoutedFillRects: 1,
                minRoutedDrawImages: 0,
                expectsPureMetalZeroReadback: false,
                expectsIntentionalFallback: false,
                verifyPixels: { rgba, w, _, name in
                    let outerBg = Self.rgbaPixel(rgba, width: w, x: 2, y: 2)
                    let panelBg = Self.rgbaPixel(rgba, width: w, x: 14, y: 14)
                    XCTAssertEqual(outerBg, [11, 16, 32, 255], "[\(name)] outside Path2D clip must stay outer bg")
                    XCTAssertEqual(panelBg, [30, 41, 59, 255], "[\(name)] inside Path2D clip must paint panel")
                    let fillTextHits = Self.countDistinctPixels(rgba, width: w, x0: 20, y0: 22, x1: 108, y1: 46, differingFrom: panelBg)
                    let strokeTextHits = Self.countDistinctPixels(rgba, width: w, x0: 36, y0: 52, x1: 92, y1: 76, differingFrom: panelBg)
                    XCTAssertGreaterThan(fillTextHits, 80, "[\(name)] fillText must render visible glyphs")
                    XCTAssertGreaterThan(strokeTextHits, 40, "[\(name)] strokeText must render visible glyphs")
                },
                script: """
                    g.fillStyle = '#0b1020';
                    g.fillRect(0, 0, 128, 96);
                    const p = new Path2D();
                    p.roundRect(8, 8, 112, 80, 12);
                    g.save();
                    g.clip(p);
                    g.fillStyle = '#1e293b';
                    g.fillRect(0, 0, 128, 96);
                    g.fillStyle = '#f8fafc';
                    g.font = 'bold 18px sans-serif';
                    g.textAlign = 'center';
                    g.textBaseline = 'middle';
                    g.fillText('COUCH', 64, 34, 96);
                    g.strokeStyle = '#38bdf8';
                    g.lineWidth = 1.5;
                    g.strokeText('KIT', 64, 64);
                    g.restore();
                """
            ),
            ParityScene(
                name: "drawListReplay",
                width: 192,
                height: 112,
                maxChannelError: 0,
                minRoutedFillRects: 5,
                minRoutedDrawImages: 2,
                expectsPureMetalZeroReadback: true,
                expectsIntentionalFallback: false,
                verifyPixels: { rgba, w, _, name in
                    let bg = Self.rgbaPixel(rgba, width: w, x: 2, y: 2)
                    XCTAssertEqual(bg, [10, 18, 31, 255], "[\(name)] background pixel")
                    // Unclipped first replay at (8, 8): HUD bar fill, clearRect notch, sprite, triangle fill, text.
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 14, y: 14), [30, 41, 59, 255], "[\(name)] HUD panel fillRect")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 162, y: 14), [0, 0, 0, 0], "[\(name)] clearRect notch inside drawList")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 24, y: 20), [244, 63, 94, 255], "[\(name)] sprite inside drawList")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 52, y: 24), [34, 197, 94, 255], "[\(name)] solid path fill inside drawList")
                    let textHits = Self.countDistinctPixels(rgba, width: w, x0: 66, y0: 10, x1: 152, y1: 38, differingFrom: [30, 41, 59, 255])
                    XCTAssertGreaterThan(textHits, 30, "[\(name)] HUD fillText/strokeText inside drawList must paint pixels")
                    // Second replay under outer translate(10, 44) + outer rect clip [12..140, 48..96]:
                    // inside clip paints, outside right edge of clip stays background.
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 24, y: 58), [30, 41, 59, 255], "[\(name)] clipped replay inside clip")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 160, y: 60), bg, "[\(name)] clipped replay outside clip must stay bg")
                },
                script: """
                    const badge = document.createElement('canvas');
                    badge.width = 12; badge.height = 12;
                    const bgCtx = badge.getContext('2d');
                    bgCtx.fillStyle = '#f43f5e';
                    bgCtx.fillRect(0, 0, 12, 12);

                    g.fillStyle = '#0a121f';
                    g.fillRect(0, 0, 192, 112);

                    g.beginDrawList();
                    g.fillStyle = '#1e293b';
                    g.fillRect(0, 0, 168, 34);
                    g.clearRect(148, 2, 14, 12);
                    g.drawImage(badge, 10, 8);
                    g.fillStyle = '#22c55e';
                    g.beginPath();
                    g.moveTo(36, 26); g.lineTo(44, 8); g.lineTo(52, 26); g.closePath();
                    g.fill();
                    g.strokeStyle = '#38bdf8';
                    g.lineWidth = 2;
                    g.beginPath();
                    g.moveTo(32, 30); g.lineTo(140, 30);
                    g.stroke();
                    g.fillStyle = '#f8fafc';
                    g.font = '700 14px sans-serif';
                    g.textAlign = 'left';
                    g.textBaseline = 'middle';
                    g.fillText('HUD', 62, 16);
                    g.strokeStyle = '#facc15';
                    g.lineWidth = 1;
                    g.strokeText('99', 106, 16);
                    const hud = g.endDrawList();

                    g.drawList(hud, 8, 8);

                    g.save();
                    g.beginPath();
                    g.rect(12, 48, 128, 48);
                    g.clip();
                    g.translate(10, 44);
                    g.drawList(hud, 4, 8);
                    g.restore();

                    hud.dispose();
                    g.fillStyle = '#38bdf8';
                    g.fillRect(8, 98, 24, 10);
                """
            ),
            ParityScene(
                name: "drawListReplayMixedFallback",
                width: 128,
                height: 96,
                maxChannelError: 0,
                minRoutedFillRects: 5,
                minRoutedDrawImages: 0,
                expectsPureMetalZeroReadback: false,
                expectsIntentionalFallback: true,
                verifyPixels: { rgba, w, _, name in
                    let bg = Self.rgbaPixel(rgba, width: w, x: 2, y: 2)
                    XCTAssertEqual(bg, [10, 18, 31, 255], "[\(name)] background pixel")
                    let replay1 = Self.rgbaPixel(rgba, width: w, x: 20, y: 20)
                    let replay2 = Self.rgbaPixel(rgba, width: w, x: 60, y: 40)
                    let replay3 = Self.rgbaPixel(rgba, width: w, x: 96, y: 62)
                    XCTAssertEqual(replay1, [34, 197, 94, 255], "[\(name)] opaque drawList replay #1")
                    XCTAssertNotEqual(replay2, bg, "[\(name)] translucent drawList replay #2 must differ from bg")
                    XCTAssertNotEqual(replay2, replay1, "[\(name)] translucent drawList replay #2 must apply globalAlpha=0.7")
                    XCTAssertEqual(replay3, [34, 197, 94, 255], "[\(name)] opaque drawList replay #3")
                    XCTAssertEqual(Self.rgbaPixel(rgba, width: w, x: 16, y: 78), [56, 189, 248, 255], "[\(name)] trailing Metal fillRect after drawList")
                },
                script: """
                    g.fillStyle = '#0a121f';
                    g.fillRect(0, 0, 128, 96);
                    g.beginDrawList();
                    g.fillStyle = '#22c55e';
                    g.fillRect(4, 4, 24, 16);
                    g.strokeStyle = '#f8fafc';
                    g.lineWidth = 2;
                    g.strokeRect(4, 4, 24, 16);
                    const list = g.endDrawList();
                    g.drawList(list, 8, 10);
                    g.globalAlpha = 0.7;
                    g.drawList(list, 48, 30);
                    g.globalAlpha = 1;
                    g.drawList(list, 84, 52);
                    list.dispose();
                    g.fillStyle = '#38bdf8';
                    g.fillRect(8, 72, 24, 14);
                """
            ),
        ]

        for scene in scenes {
            let (cpuEngine, cpuJS) = try makeHost(metal: .disabled)
            let (metalEngine, metalJS) = try makeHost(metal: .enabledDefault)

            let setup = """
                CouchKit.canvas.width = \(scene.width);
                CouchKit.canvas.height = \(scene.height);
                const g = CouchKit.canvas.getContext('2d');
                \(scene.script)
            """
            cpuJS.evaluateScript(setup)
            metalJS.evaluateScript(setup)

            // Every scene must establish an active, healthy resident Metal session and route positive Metal draws.
            XCTAssertTrue(metalEngine.isMetalCanvasActive, "[\(scene.name)] Expected active resident Metal session")
            let route = try XCTUnwrap(metalEngine.resident, "[\(scene.name)] Expected non-nil resident Metal session")

            let telemetry = metalEngine.metalCanvasTelemetry()
            let perf = metalEngine.metalPerfFields()
            XCTAssertTrue(telemetry.configured, "[\(scene.name)] Metal must remain configured")
            XCTAssertTrue(telemetry.active, "[\(scene.name)] Metal telemetry must report active")
            XCTAssertFalse(telemetry.degraded, "[\(scene.name)] Metal session must not degrade")
            XCTAssertGreaterThan(telemetry.routedTotal, 0, "[\(scene.name)] Expected positive direct Metal routing")
            XCTAssertGreaterThan(perf["metalRoutedDraws"] ?? 0, 0, "[\(scene.name)] Expected metalRoutedDraws > 0")
            XCTAssertGreaterThanOrEqual(
                telemetry.routedFillRects,
                scene.minRoutedFillRects,
                "[\(scene.name)] Expected at least \(scene.minRoutedFillRects) Metal-routed fillRect(s)"
            )
            XCTAssertGreaterThanOrEqual(
                telemetry.routedDrawImages,
                scene.minRoutedDrawImages,
                "[\(scene.name)] Expected at least \(scene.minRoutedDrawImages) Metal-routed drawImage(s)"
            )
            if scene.expectsPureMetalZeroReadback {
                XCTAssertEqual(telemetry.residentReadbacks, 0, "[\(scene.name)] Expected zero GPU->CPU readbacks on pure Metal scene")
                XCTAssertEqual(telemetry.fallbackTotal, 0, "[\(scene.name)] Expected zero CPU fallbacks on pure Metal scene")
            }
            if scene.expectsIntentionalFallback {
                XCTAssertGreaterThan(telemetry.fallbackTotal, 0, "[\(scene.name)] Expected intentional CPU fallback transition")
                XCTAssertGreaterThan(perf["metalFallbacks"] ?? 0, 0, "[\(scene.name)] Expected metalFallbacks > 0")
            }

            let cpuRGBA = try readMainRGBA(cpuEngine)
            scene.verifyPixels(cpuRGBA, scene.width, scene.height, scene.name)

            let target = try makeBGRAOutput(device: device, width: scene.width, height: scene.height)
            XCTAssertTrue(try metalEngine.encodeResidentMetal(into: target), "[\(scene.name)] encodeResidentMetal failed")
            try route.gpu.drain()
            let metalBGRA = readBGRAPixels(target)
            let (maxErr, worstPixel) = maxBGRAvsRGBAError(bgra: metalBGRA, rgba: cpuRGBA)
            XCTAssertLessThanOrEqual(
                maxErr,
                scene.maxChannelError,
                "[\(scene.name)] Metal-vs-CPU max channel error \(maxErr) exceeded \(scene.maxChannelError) at pixel #\(worstPixel)"
            )
        }
    }
}
