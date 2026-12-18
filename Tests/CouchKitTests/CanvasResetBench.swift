import XCTest
import JavaScriptCore
@testable import CouchKit

final class CanvasResetBench: XCTestCase {
    func testReset() throws {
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
        function clipReset() {
            for (let i = 0; i < 100; ++i) {
                g.reset();
                // Keep the timed work valid on pre-fix engines. The unsaved clip has its own regression test.
                g.save();
                g.setTransform(2, 0, 0, 2, 8 + (i % 4), 4);
                g.beginPath(); g.rect(0, 0, 20, 20); g.clip();
                g.fillRect(0, 0, 64, 32);
                if (!g.getImageData(16, 8, 1, 1).data[3]) return false;
                g.reset();
                if (g.getImageData(16, 8, 1, 1).data[3]) return false;
                g.beginPath(); g.rect(90, 8, 10, 10); g.fill();
                if (!g.getImageData(94, 10, 1, 1).data[3]) return false;
            }
            return true;
        }
        """)
        let name = "clipReset"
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
        print("Canvas \(name) ns/100 median=\(samples[15]) p95=\(samples[29]) worst=\(samples[30])")
    }
}
