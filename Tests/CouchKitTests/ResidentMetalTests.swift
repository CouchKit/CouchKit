import JavaScriptCore
import Metal
import QuartzCore
import XCTest

@testable import CouchKit

final class ResidentMetalTests: XCTestCase {
  typealias Canvas = ResidentMetalCanvas
  private func make(_ w: Int = 96, _ h: Int = 64) throws -> Canvas {
    try Canvas(
      device: XCTUnwrap(MTLCreateSystemDefaultDevice()), width: w, height: h,
      sprite: Array(repeating: [UInt8(210), 44, 15, 255], count: 80).flatMap { $0 }, w: 10, h: 8)
  }

  private func scene(_ i: Int, sigma: Double = 2, additive: Bool = true) -> [Canvas.Op] {
    let x = 5 + i * 13
    var ops: [Canvas.Op] = i == 0 ? [.fill(.destination, 0, 0, 96, 64, [12, 24, 36, 255])] : []
    ops += [
      .sprite(.source, x, 9), .fill(.source, x + 6, 13, 8, 9, [0, 140, 90, 255]),
      .fill(.destination, 0, 0, 96, 32, [12, 24, 36, 255]),
      .composite(sigma: sigma, blend: additive ? .lighter : .sourceOver),
      .sprite(.destination, x, 42), .fill(.destination, x + 4, 44, 3, 3, [10, 20, 30, 255]),
    ]
    return ops
  }

  func testDestinationUploadReplacesExactBytesBeforeDraw() throws {
    let width = 960, height = 540
    let gpu = try make(width, height)

    func pixels(_ width: Int, _ height: Int, seed: Int) -> [UInt8] {
      let pixelCount = width * height
      return Array<UInt8>(unsafeUninitializedCapacity: pixelCount * 4) { buf, initializedCount in
        let base = buf.baseAddress!
        for pixel in 0..<pixelCount {
          let offset = pixel &* 4
          base[offset] = UInt8(truncatingIfNeeded: pixel &+ seed)
          base[offset &+ 1] = UInt8(truncatingIfNeeded: pixel / width &+ seed)
          base[offset &+ 2] = UInt8(truncatingIfNeeded: pixel / 17 &+ seed)
          base[offset &+ 3] = UInt8(pixel % 3)
        }
        initializedCount = pixelCount * 4
      }
    }
    func assertPixels(_ expected: [UInt8], line: UInt = #line) throws {
      let actual = try gpu.readback()
      if actual == expected { return }
      guard actual.count == expected.count else {
        XCTFail("Readback byte count differs", line: line)
        return
      }
      if let index = actual.indices.first(where: { actual[$0] != expected[$0] }) {
        XCTFail("Byte \(index): got \(actual[index]), expected \(expected[index])", line: line)
      }
    }

    var expected = pixels(width, height, seed: 17)
    try gpu.submit([], uploads: [
      .init(slot: .destination, x: 0, y: 0, width: width, height: height, pixels: expected)
    ])
    try assertPixels(expected)

    let patch = pixels(168, 86, seed: 93)
    try gpu.submit([.fill(.destination, 439, 191, 9, 11, [31, 63, 127, 255])], uploads: [
      .init(slot: .destination, x: 304, y: 140, width: 168, height: 86, pixels: patch)
    ])
    for row in 0..<86 {
      let start = ((140 + row) * width + 304) * 4
      expected.replaceSubrange(start..<(start + 168 * 4), with: patch[(row * 168 * 4)..<((row + 1) * 168 * 4)])
    }
    for row in 191..<202 {
      for column in 439..<448 {
        let start = (row * width + column) * 4
        expected.replaceSubrange(start..<(start + 4), with: [31, 63, 127, 255])
      }
    }
    try assertPixels(expected)

    let replacement = pixels(width, height, seed: 211)
    try gpu.submit([], uploads: [
      .init(slot: .destination, x: 0, y: 0, width: width, height: height, pixels: replacement)
    ])
    try assertPixels(replacement)
  }

  func testChangingFrames() throws {
    let gpu = try make()
    let sharp = try make()
    let over = try make()
    let engine = CouchCanvasEngine(prefersIOSurface: false)
    let js = try XCTUnwrap(JSContext())
    engine.install(into: js)
    js.exceptionHandler = { _, error in XCTFail(error?.toString() ?? "JS error") }
    js.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
    js.evaluateScript(
      """
      function surface(w,h) {
        const c=document.createElement('canvas'); c.width=w; c.height=h; return c;
      }
      const src=surface(96,64), s=src.getContext('2d'), icon=surface(10,8), p=icon.getContext('2d');
      p.fillStyle='#d22c0f'; p.fillRect(0,0,10,8);
      CouchKit.canvas.width=96; CouchKit.canvas.height=64;
      const d=CouchKit.canvas.getContext('2d');
      d.fillStyle='#0c1824'; d.fillRect(0,0,96,64);
      function frame(x) {
        s.drawImage(icon,x,9); s.fillStyle='#008c5a'; s.fillRect(x+6,13,8,9);
        d.fillStyle='#0c1824'; d.fillRect(0,0,96,32);
        d.save(); d.globalCompositeOperation='lighter'; d.filter='blur(2px)';
        d.drawImage(src,0,0); d.restore();
        d.drawImage(icon,x,42); d.fillStyle='#0a141e'; d.fillRect(x+4,44,3,3);
      }
      """)
    let main = try XCTUnwrap(engine.canvas(for: engine.mainCanvasId))
    var previous = [UInt8]()
    for i in 0..<6 {
      js.evaluateScript("frame(\(5+i*13))")
      try gpu.submit(scene(i))
      try sharp.submit(scene(i, sigma: 0))
      try over.submit(scene(i, additive: false))
      let actual = try gpu.readback()
      let ref = main.withReadPixels32 {
        Array(UnsafeRawBufferPointer(start: $0!, count: 96 * 64 * 4))
      }
      let errors = zip(actual, ref).map { abs(Int($0) - Int($1)) }
      let maximum = errors.max()!
      print(
        "frame=\(i) max=\(maximum) differing=\(errors.filter { $0 != 0 }.count) worst=\(errors.firstIndex(of: maximum)!)"
      )
      XCTAssertLessThanOrEqual(maximum, 2)
      XCTAssertNotEqual(actual, previous)
      previous = actual
      for control in [sharp, over] {
        let pixels = try control.readback()
        XCTAssertTrue(zip(pixels, ref).contains { abs(Int($0) - Int($1)) > 2 })
      }
    }
    let queued = try make()
    for i in 0..<6 {
      if i == 3 { try queued.drain() }
      try queued.submit(scene(i))
    }
    XCTAssertEqual(try queued.readback(), previous)
    XCTAssertEqual(queued.metrics.readbacks, 1)
    XCTAssertEqual(gpu.metrics.uploads, 1)
    XCTAssertEqual(gpu.metrics.readbacks, 6)
  }

  func testExplicitImageData() throws {
    let gpu = try make()
    let engine = CouchCanvasEngine(prefersIOSurface: false)
    let js = try XCTUnwrap(JSContext())
    engine.install(into: js)
    js.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
    let result = js.evaluateScript("""
      CouchKit.canvas.width=96; CouchKit.canvas.height=64;
      const g=CouchKit.canvas.getContext('2d');
      g.fillStyle='rgba(255,0,0,0.5)'; g.fillRect(7,2,55,18);
      Array.from(g.getImageData(0,0,96,64).data)
      """)
    let bytes = try XCTUnwrap(result?.toArray() as? [NSNumber]).map { $0.uint8Value }
    try gpu.submit([.fill(.destination,7,2,55,18,[255,0,0,128])])
    let start = CACurrentMediaTime()
    let pixels = try gpu.readback(straight: true)
    print("requested readback ms", (CACurrentMediaTime()-start)*1000, gpu.metrics)
    XCTAssertEqual(pixels.count, bytes.count)
    XCTAssertTrue(pixels == bytes)
    XCTAssertEqual(gpu.metrics.cpuAssists, 1)
    XCTAssertEqual(gpu.metrics.readbacks, 1)
    withExtendedLifetime(engine) {}
  }

  func testAtomicityAndLifecycle() throws {
    let gpu = try make()
    try gpu.submit([.fill(.destination, 0, 0, 1, 1, [255, 0, 0, 128])])
    let original = try gpu.readback(straight: true)
    XCTAssertEqual(Array(original.prefix(4)), [255, 0, 0, 128])
    for bad: Canvas.Op in [
      .sprite(.source, Int.max, 0), .composite(sigma: .nan, blend: .lighter),
      .composite(sigma: 2, blend: .xor), .fill(.destination, 0, 0, Int.min, 4, .zero),
    ] {
      XCTAssertThrowsError(try gpu.submit([.sprite(.destination, 0, 0), bad]))
    }
    XCTAssertThrowsError(try gpu.resize(0, 1))
    XCTAssertThrowsError(try gpu.replaceSprite([], 1, 1))
    XCTAssertEqual(gpu.metrics.submitted, 1)
    try gpu.submit([])
    XCTAssertEqual(try gpu.readback(straight: true), original)
    try gpu.resize(16, 16)
    try gpu.replaceSprite([0, 255, 0, 255], 1, 1)
    try gpu.submit([.composite(sigma: 0, blend: .sourceOver), .sprite(.destination, 1, 1)])
    var expected = [UInt8](repeating: 0, count: 1024)
    expected[69] = 255
    expected[71] = 255
    XCTAssertEqual(try gpu.readback(), expected)
    print("explicit readback", gpu.metrics)
    try gpu.dispose()
    XCTAssertThrowsError(try gpu.submit([]))
    XCTAssertThrowsError(try gpu.resize(16, 16))
    XCTAssertThrowsError(try gpu.readback())
    XCTAssertEqual(gpu.metrics.textureBytes, 0)
  }

  func testThroughput() throws {
    try XCTSkipUnless(
      ProcessInfo.processInfo.environment["COUCHKIT_FULL_TESTS"] == "1",
      "Set COUCHKIT_FULL_TESTS=1 to run the 61-frame ResidentMetal throughput loop"
    )
    let gpu = try make(1280, 720)
    func workload(_ i: Int) -> [Canvas.Op] {
      var ops: [Canvas.Op] = [.fill(.destination, 0, 0, 1280, 720, [10, 20, 30, 255])]
      for k in 0..<128 {
        let x = (k * 37 + i * 7) % 1250
        let y = (k * 53 + i * 3) % 690
        ops.append(.sprite(.source, x, y))
        ops.append(.fill(.source, x + 6, y + 4, 6, 5, [30, 40, 50, 128]))
      }
      ops.append(.composite(sigma: 2, blend: .lighter))
      return ops
    }
    try gpu.submit(workload(0))
    try gpu.drain()
    let before = gpu.metrics
    var samples = [Double]()
    let start = CACurrentMediaTime()
    for i in 1...60 {
      let ops = workload(i)
      while true {
        let t = CACurrentMediaTime()
        do {
          try gpu.submit(ops)
          samples.append((CACurrentMediaTime() - t) * 1000)
          break
        } catch Canvas.Failure.busy {
          Thread.sleep(forTimeInterval: 0.0001)
        }
      }
    }
    let sent = CACurrentMediaTime()
    XCTAssertEqual(gpu.metrics.waits, before.waits)
    try gpu.drain()
    let end = CACurrentMediaTime()
    let m = gpu.metrics
    samples.sort()
    print(
      "submit ms median=\(samples[29]) p95=\(samples[56]) pacedTotal=\((sent-start)*1000) drainedTotal=\((end-start)*1000) gpuSum=\((m.gpuSeconds-before.gpuSeconds)*1000) samples=\(m.gpuSamples-before.gpuSamples)",
      m)
    XCTAssertEqual(m.uploads, 1)
    XCTAssertEqual(m.readbacks, 0)
    XCTAssertEqual(m.cpuAssists, 0)
    XCTAssertEqual(m.completed, 61)
    XCTAssertLessThanOrEqual(m.peak, 3)
    XCTAssertEqual(m.inFlight, 0)
  }

  func testLazyPipelinesSkippedAtInitAndCompiledOnFirstUse() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let gpu = try Canvas(device: device, width: 32, height: 32, options: .standard)

    XCTAssertFalse(gpu.hasCompiledShadowLibrary)
    XCTAssertTrue(gpu.compiledLazyPipelines.isEmpty)

    // Standard production ops must not trigger compilation of shadowShader or any lazy pipeline.
    let mask = MetalMaskSource(
      x: 0, y: 0, width: 2, height: 2,
      coverage: [255, 255, 255, 255],
      paint: SIMD4<UInt8>(40, 50, 60, 255)
    )
    try gpu.submit([
      .fill(.destination, 0, 0, 32, 32, [10, 20, 30, 255]),
      .mask(.destination, mask),
    ])
    XCTAssertFalse(gpu.hasCompiledShadowLibrary)
    XCTAssertTrue(gpu.compiledLazyPipelines.isEmpty)

    var compileCounts: [Canvas.LazyPipeline: Int] = [:]
    var failPipeline: Canvas.LazyPipeline? = .shadowed
    gpu.hooks.beforeLazyPipelineCompile = { kind in
      if failPipeline == kind { throw Canvas.Failure.unavailable }
      compileCounts[kind, default: 0] += 1
    }

    let shadowPixels: [UInt8] = Array(repeating: [0, 0, 240, 255] as [UInt8], count: 16).flatMap { $0 }
    let shadowOp = Canvas.Op.shadow(
      .destination,
      MetalShadowLayer(x: 8, y: 2, width: 4, height: 4, pixels: shadowPixels)
    )
    XCTAssertThrowsError(try gpu.submit([shadowOp])) { error in
      guard case Canvas.Failure.unavailable = error else {
        XCTFail("Expected Failure.unavailable, got \(error)")
        return
      }
    }
    XCTAssertFalse(gpu.hasCompiledShadowLibrary)
    XCTAssertTrue(gpu.compiledLazyPipelines.isEmpty)
    XCTAssertEqual(gpu.metrics.submitted, 1)
    XCTAssertEqual(gpu.metrics.shadowUploads, 0)

    failPipeline = nil

    func pixelAt(_ bytes: [UInt8], x: Int, y: Int) -> [UInt8] {
      let i = (y * 32 + x) * 4
      return Array(bytes[i..<(i + 4)])
    }

    // 1. paintedMasked
    let paintedPixels: [UInt8] = Array(repeating: [0, 200, 0, 255] as [UInt8], count: 16).flatMap { $0 }
    let paintedOp = Canvas.Op.paintedMask(
      .destination,
      MetalPaintedMaskSource(x: 2, y: 2, width: 4, height: 4, paints: paintedPixels)
    )
    try gpu.submit([paintedOp])
    try gpu.submit([paintedOp])
    XCTAssertEqual(gpu.compiledLazyPipelines, [.paintedMasked])
    XCTAssertFalse(gpu.hasCompiledShadowLibrary)
    XCTAssertEqual(compileCounts[.paintedMasked], 1)
    XCTAssertEqual(pixelAt(try gpu.readback(), x: 2, y: 2), [0, 200, 0, 255])

    // 2. shadowed (also compiles shadowShader lazily)
    try gpu.submit([shadowOp])
    try gpu.submit([shadowOp])
    XCTAssertTrue(gpu.hasCompiledShadowLibrary)
    XCTAssertEqual(gpu.compiledLazyPipelines, [.paintedMasked, .shadowed])
    XCTAssertEqual(compileCounts[.shadowed], 1)
    XCTAssertEqual(pixelAt(try gpu.readback(), x: 8, y: 2), [0, 0, 240, 255])

    // 3. text
    let textTexels: [UInt8] = Array(repeating: [255, 0, 0, 0] as [UInt8], count: 16).flatMap { $0 }
    let textPaint = MetalTextMask.Paint(
      pp: SIMD4<UInt32>(255, 0, 0, 255),
      p8: SIMD4<UInt32>(255, 0, 0, 255),
      pa8: 255,
      opaque: 1,
      origin: SIMD2<UInt32>(14, 2)
    )
    let textOp = Canvas.Op.text(
      .destination,
      MetalTextMask(x: 14, y: 2, width: 4, height: 4, texels: textTexels, paint: textPaint, draws: 1, overlapPixels: 0)
    )
    try gpu.submit([textOp])
    try gpu.submit([textOp])
    XCTAssertEqual(gpu.compiledLazyPipelines, [.paintedMasked, .shadowed, .text])
    XCTAssertEqual(compileCounts[.text], 1)
    XCTAssertEqual(pixelAt(try gpu.readback(), x: 14, y: 2), [255, 0, 0, 255])

    // 4. frosted
    try gpu.cache(7, width: 4, height: 4, limit: 8 << 20)
    let yellowPixels: [UInt8] = Array(repeating: [250, 220, 0, 255] as [UInt8], count: 16).flatMap { $0 }
    let frostedOp = Canvas.Op.frosted(
      MetalFrostedSprite(
        source: 7, x: 20, y: 2,
        region: Canvas.Crop(x: 20, y: 2, width: 4, height: 4),
        sigma: 1,
        coverage: nil
      )
    )
    try gpu.submit(
      [frostedOp],
      uploads: [.init(slot: .cached(7), x: 0, y: 0, width: 4, height: 4, pixels: yellowPixels)]
    )
    try gpu.submit([frostedOp])
    XCTAssertEqual(gpu.compiledLazyPipelines, [.paintedMasked, .shadowed, .text, .frosted])
    XCTAssertEqual(compileCounts[.frosted], 1)
    let frostedPixel = pixelAt(try gpu.readback(), x: 22, y: 4)
    XCTAssertGreaterThan(frostedPixel[0], 100)
    XCTAssertGreaterThan(frostedPixel[1], 100)
    XCTAssertGreaterThan(frostedPixel[3], 100)
  }

  func testLazyPipelineFailurePropagatesThroughImmediateSession() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let canvas = CouchBitmapCanvas(id: 1)
    canvas.resize(w: 32, h: 32)
    let session = try ImmediateMetalSession(device: device, main: canvas, limit: 8 << 20, options: .standard)

    XCTAssertFalse(session.gpu.hasCompiledShadowLibrary)
    XCTAssertTrue(session.gpu.compiledLazyPipelines.isEmpty)

    session.gpu.hooks.beforeLazyPipelineCompile = { kind in
      if kind == .shadowed { throw Canvas.Failure.unavailable }
    }

    canvas.state.fillR = 255
    canvas.state.fillG = 0
    canvas.state.fillB = 0
    canvas.state.fillA = 200
    canvas.state.shadowR = 0
    canvas.state.shadowG = 0
    canvas.state.shadowB = 0
    canvas.state.shadowA = 200
    canvas.state.shadowBlur = 1
    canvas.state.shadowOffsetX = 2
    canvas.state.shadowOffsetY = 2
    canvas.state.shadowActive = true
    let ctx = try XCTUnwrap(canvas.ctx)
    ctx.beginPath()
    ctx.addRect(CGRect(x: 4, y: 4, width: 8, height: 8))

    XCTAssertTrue(session.shadowedMask(.fill(.winding), on: canvas))
    XCTAssertThrowsError(try session.flush()) { error in
      guard case Canvas.Failure.unavailable = error else {
        XCTFail("Expected Failure.unavailable, got \(error)")
        return
      }
    }
    XCTAssertNotNil(session.failure)
    XCTAssertFalse(session.gpu.hasCompiledShadowLibrary)
    XCTAssertTrue(session.gpu.compiledLazyPipelines.isEmpty)
  }
}
