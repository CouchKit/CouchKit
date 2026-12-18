import CoreGraphics
import XCTest
@testable import CouchKit

final class DashBenchTests: XCTestCase {
    func testNativeStrokes() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CK_DASH_BENCH"] == "1")
        let canvas = CouchBitmapCanvas(id: 7)
        canvas.resize(w: 160, h: 64)
        let c = try XCTUnwrap(canvas.ctx)
        let gradient = CouchCanvasEngine.makeGradient(stops: [0, 255, 0, 0, 255, 1, 0, 0, 255, 255])
        let paint = CanvasPaint.linear(gradient: gradient, start: .zero, end: CGPoint(x: 140, y: 0))
        let scores = (0..<2200).map { "Score \($0)" }

        for n in [2, 8, 64] {
            canvas.state.lineDash = (0..<n).map { CGFloat(2 + ($0 * 7 % 5)) }
            canvas.applyLineDash(c)
            func measure(_ name: String, _ iterations: Int, _ draw: (Int) -> Void) {
                for i in 0..<200 { draw(i) }
                let start = DispatchTime.now().uptimeNanoseconds
                for i in 200..<(200 + iterations) { draw(i) }
                let elapsed = DispatchTime.now().uptimeNanoseconds - start
                print("BENCH", n, name, Double(elapsed) / Double(iterations))
            }
            canvas.state.strokePaint = nil
            measure("path", 20_000) { _ in
                c.beginPath()
                c.move(to: CGPoint(x: 2, y: 4))
                c.addLine(to: CGPoint(x: 34, y: 4))
                canvas.strokeCurrentPath()
            }
            for painted in [false, true] {
                canvas.state.strokePaint = painted ? paint : nil
                measure(painted ? "gradient" : "text", 2000) { _ in
                    canvas.drawText("Score 42", x: 2, y: 30, maxWidth: -1, isStroke: true)
                }
                measure(painted ? "gradient-changing" : "changing", 2000) { i in
                    canvas.drawText(scores[i], x: 2, y: 30, maxWidth: -1, isStroke: true)
                }
            }
        }
    }
}
