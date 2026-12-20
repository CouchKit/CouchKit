import JavaScriptCore
import Metal
import XCTest

@testable import CouchKit

final class PresenterMetalTests: XCTestCase {
  func testDelayedOutputsAndMiss() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let presenter = try ResidentMetalPresenter(device: device)
    let canvas = try ResidentMetalCanvas(
      device: device, width: 4, height: 2,
      sprite: [0, 0, 0, 0], w: 1, h: 1)
    let engine = CouchCanvasEngine(prefersIOSurface: false)
    let js = try XCTUnwrap(JSContext())
    engine.install(into: js)
    js.exceptionHandler = { _, error in XCTFail(error?.toString() ?? "JS error") }
    js.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
    js.evaluateScript(
      """
      CouchKit.canvas.width=4; CouchKit.canvas.height=2;
      const d=CouchKit.canvas.getContext('2d');
      d.fillStyle='red'; d.fillRect(0,0,2,1);
      d.fillStyle='#00ff00'; d.fillRect(2,0,2,1);
      d.fillStyle='#0000ff'; d.fillRect(0,1,2,1);
      d.fillStyle='rgba(255,0,255,0.5)'; d.fillRect(2,1,2,1);
      """)
    let main = try XCTUnwrap(engine.canvas(for: engine.mainCanvasId))
    func stock() -> [UInt8] {
      main.withReadPixels32 { Array(UnsafeRawBufferPointer(start: $0!, count: 32)) }
    }
    func output(_ w: Int, _ h: Int) throws -> MTLTexture {
      let desc = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm,
        width: w, height: h, mipmapped: false)
      desc.storageMode = .shared
      desc.usage = .renderTarget
      return try XCTUnwrap(device.makeTexture(descriptor: desc))
    }
    let first = try output(12, 10)
    let second = try output(20, 8)
    let reference = stock()
    var missed = false
    try canvas.submit([
      .fill(.destination, 0, 0, 2, 1, [255, 0, 0, 255]),
      .fill(.destination, 2, 0, 2, 1, [0, 255, 0, 255]),
      .fill(.destination, 0, 1, 2, 1, [0, 0, 255, 255]),
      .fill(.destination, 2, 1, 2, 1, [255, 0, 255, 128]),
    ]) { buffer, history in
      XCTAssertEqual(history.storageMode, .private)
      missed = !presenter.present(buffer, history, acquire: { nil }, presented: { _ in XCTFail() })
      return !missed
    }
    XCTAssertTrue(missed)
    try canvas.submit([]) { let ok = presenter.encode($0, $1, into: first); XCTAssertTrue(ok); return ok }
    js.evaluateScript("d.fillStyle='#abcdef'; d.fillRect(1,0,1,1)")
    try canvas.submit([.fill(.destination, 1, 0, 1, 1, [171, 205, 239, 255])]) {
      let ok = presenter.encode($0, $1, into: second); XCTAssertTrue(ok); return ok
    }
    try canvas.drain()
    try canvas.resize(2, 4)
    let reset = try output(2, 4)
    try canvas.submit([]) { let ok = presenter.encode($0, $1, into: reset); XCTAssertTrue(ok); return ok }
    try canvas.drain()
    func pixels(_ t: MTLTexture) -> [UInt8] {
      var bytes = [UInt8](repeating: 1, count: t.width * t.height * 4)
      t.getBytes(
        &bytes, bytesPerRow: t.width * 4, from: MTLRegionMake2D(0, 0, t.width, t.height),
        mipmapLevel: 0)
      return bytes
    }
    XCTAssertEqual(pixels(reset), Array(repeating: 0, count: 32))
    XCTAssertNotEqual(reference, stock())
    for (t, ref, s, x0, y0) in [(first, reference, 3, 0, 2), (second, stock(), 4, 2, 0)] {
      var expected = [UInt8]()
      for y in 0..<t.height {
        for x in 0..<t.width {
          if x < x0 || y < y0 || x >= x0 + 4 * s || y >= y0 + 2 * s {
            expected += [0, 0, 0, 255]
          } else {
            let i = ((y - y0) / s * 4 + (x - x0) / s) * 4
            expected += [ref[i + 2], ref[i + 1], ref[i], ref[i + 3]]
          }
        }
      }
      let errors = zip(pixels(t), expected).map { abs(Int($0) - Int($1)) }
      print(
        "BGRA \(t.width)x\(t.height) max=\(errors.max()!) differing=\(errors.filter{$0 != 0}.count) stock=\(ref)"
      )
      XCTAssertLessThanOrEqual(errors.max()!, 1)
    }
    XCTAssertEqual(canvas.metrics.readbacks, 0)
  }
}
