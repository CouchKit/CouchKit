import XCTest
import JavaScriptCore
@testable import CouchKit

final class ImmediateImageTests: XCTestCase {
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
        let v = ctx.evaluateScript(script)!
        if exceptions.count > before {
            XCTFail("JS exception: \(exceptions[before...].joined(separator: "; "))", file: file, line: line)
            exceptions.removeSubrange(before...)
        }
        return v
    }

    private func pixel(_ x: Int, _ y: Int) -> [Int] {
        js("Array.from(g.getImageData(\(x), \(y), 1, 1).data)").toArray() as? [Int] ?? []
    }

    func testPlainDrawImageReplaysMutatedSourceAndGlobalAlphaChanges() {
        js("""
            CouchKit.canvas.width = 320;
            CouchKit.canvas.height = 180;
            var g = CouchKit.canvas.getContext('2d');
            var srcCanvas = document.createElement('canvas');
            srcCanvas.width = 320;
            srcCanvas.height = 180;
            var src = srcCanvas.getContext('2d');
            src.fillStyle = 'rgb(255,0,0)';
            src.fillRect(0, 0, 320, 180);
            function replay(alpha) {
                g.globalAlpha = 1;
                g.fillStyle = 'rgb(0,0,255)';
                g.fillRect(0, 0, 320, 180);
                g.globalAlpha = alpha;
                g.drawImage(srcCanvas, 0, 0);
            }
            replay(1);
            """)
        XCTAssertFalse(js("!!g._recordingDrawList").toBool())
        XCTAssertEqual(pixel(10, 10), [255, 0, 0, 255])
        XCTAssertEqual(pixel(300, 160), [255, 0, 0, 255])

        js("""
            src.clearRect(100, 50, 20, 20);
            src.clearRect(200, 80, 40, 30);
            src.fillStyle = 'rgba(0,255,0,0.5)';
            src.fillRect(200, 80, 40, 30);
            replay(1);
            """)
        func checkFullAlpha() {
            XCTAssertEqual(pixel(10, 10), [255, 0, 0, 255])
            XCTAssertEqual(pixel(300, 160), [255, 0, 0, 255])
            XCTAssertEqual(pixel(110, 60), [0, 0, 255, 255])
            XCTAssertEqual(pixel(220, 95), [0, 128, 127, 255])
        }
        checkFullAlpha()
        js("replay(0.5)")
        XCTAssertEqual(pixel(10, 10), [128, 0, 127, 255])
        XCTAssertEqual(pixel(110, 60), [0, 0, 255, 255])
        XCTAssertEqual(pixel(220, 95), [0, 64, 191, 255])
        js("replay(1)")
        checkFullAlpha()
    }

    func testClippedOpaqueAndMixedRowsAcrossCopyThreshold() throws {
        let src = CouchBitmapCanvas(id: 2)
        src.resize(w: 150, h: 3)
        let pixels = try XCTUnwrap(src.pixels32)
        for i in 0..<450 { pixels[i] = 0xFF000000 | UInt32(i) }
        for width in [127, 128, 129] {
            // Only the last visible pixel of the second row is translucent.
            pixels[150 + 5 + width - 1] = 0x80008000
            let dst = CouchBitmapCanvas(id: 1)
            dst.resize(w: width + 2, h: 3)
            defer { withExtendedLifetime((src, dst)) {} }
            let output = try XCTUnwrap(dst.pixels32)
            let blue: UInt32 = 0xFFFF0000
            output.initialize(repeating: blue, count: dst.width * 3)
            XCTAssertTrue(dst.drawImageFast(src: src, sx: 3, sy: 0, sw: Double(width + 2), sh: 3,
                                            dx: -2, dy: 0, dw: Double(width + 2), dh: 3))
            for y in 0..<3 {
                for x in 0..<dst.width {
                    var expected = x < width ? pixels[y * 150 + 5 + x] : blue
                    if y == 1 && x == width - 1 { expected = 0xFF7F8000 }
                    XCTAssertEqual(output[y * dst.width + x], expected, "width \(width) at (\(x), \(y))")
                }
            }
            pixels[150 + 5 + width - 1] = 0xFF000000 | UInt32(150 + 5 + width - 1)
        }
    }

    func testFastPathRejectsDistinctCanvasesSharingPixelStorage() {
        let shared = PixelBufferBox(byteCount: 256 * 4)
        let src = CouchBitmapCanvas(id: 2, prefersIOSurface: true)
        let dst = CouchBitmapCanvas(id: 1, prefersIOSurface: true)
        for canvas in [src, dst] {
            canvas.makeSurfaceBuffer = { _, _ in shared }
            canvas.resize(w: 256, h: 1)
            XCTAssertEqual(canvas.pixels32, shared.pixels32)
        }
        XCTAssertFalse(dst.drawImageFast(src: src, sx: 0, sy: 0, sw: 192, sh: 1,
                                         dx: 64, dy: 0, dw: 192, dh: 1))
    }

    func testOverlappingSelfDrawUsesOriginalPixels() {
        js("""
            CouchKit.canvas.width = 256;
            CouchKit.canvas.height = 1;
            var g = CouchKit.canvas.getContext('2d');
            g.fillStyle = '#f00';
            g.fillRect(0, 0, 256, 1);
            g.fillStyle = '#0f0';
            g.fillRect(0, 0, 64, 1);
            g.drawImage(CouchKit.canvas, 0, 0, 192, 1, 64, 0, 192, 1);
            """)
        XCTAssertEqual(pixel(127, 0), [0, 255, 0, 255])
        XCTAssertEqual(pixel(128, 0), [255, 0, 0, 255])
        XCTAssertEqual(pixel(255, 0), [255, 0, 0, 255])
    }
}
