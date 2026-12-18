import XCTest
import JavaScriptCore
@testable import CouchKit

final class CanvasBatchBench: XCTestCase {
    func testBatch() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CK_CANVAS_BENCH"] == "1")
        let context = try XCTUnwrap(JSContext())
        let engine = CouchCanvasEngine(prefersIOSurface: true)
        defer { withExtendedLifetime(engine) {} }
        engine.install(into: context)
        context.exceptionHandler = { _, error in XCTFail(error?.toString() ?? "JS exception") }
        context.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        context.evaluateScript("""
        const canvas = document.createElement('canvas');
        canvas.width = 128; canvas.height = 64;
        const g = canvas.getContext('2d');
        function shortArc() {
            g.clearRect(0, 0, 128, 64);
            for (let i = 0; i < 200; ++i) {
                g.beginPath(); g.arc(20 + i % 80, 32, 6, 0, Math.PI * 2); g.fill();
            }
            return g.getImageData(20, 32, 1, 1).data[3] === 255 &&
                !g.getImageData(0, 0, 1, 1).data[3];
        }
        function longPath() {
            g.clearRect(0, 0, 128, 64); g.lineWidth = 2;
            for (let i = 0; i < 200; ++i) {
                g.beginPath(); g.moveTo(0, 16);
                for (let j = 1; j <= 256; ++j) g.lineTo(j / 2, 16 + j % 16);
                g.stroke();
            }
            return g.getImageData(121, 19, 1, 1).data[3] > 0 &&
                !g.getImageData(120, 50, 1, 1).data[3];
        }
        """)
        for name in ["shortArc", "longPath"] {
            let run = try XCTUnwrap(context.objectForKeyedSubscript(name))
            var samples = [UInt64]()
            for index in -5..<31 {
                let start = DispatchTime.now().uptimeNanoseconds
                let result = run.call(withArguments: [])
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                XCTAssertEqual(result?.toBool(), true, name)
                if index >= 0 { samples.append(elapsed) }
            }
            samples.sort()
            print("Canvas \(name) ns/200 median=\(samples[15]) p95=\(samples[29]) worst=\(samples[30])")
        }
    }
}
