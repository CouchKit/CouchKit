import Darwin
import Foundation
import Metal
import QuartzCore
import XCTest

@testable import CouchKit

private final class ConcurrentErrorCollector: @unchecked Sendable {
  private let lock = NSLock()
  private var storage: [Error] = []

  func append(_ error: Error) {
    lock.lock()
    defer { lock.unlock() }
    storage.append(error)
  }

  var errors: [Error] {
    lock.lock()
    defer { lock.unlock() }
    return storage
  }
}

private struct SendableBox<T>: @unchecked Sendable {
  let value: T
}

private final class LockedBox<T>: @unchecked Sendable {
  private let lock = NSLock()
  private var storage: T

  init(_ value: T) {
    self.storage = value
  }

  var value: T {
    get {
      lock.lock()
      defer { lock.unlock() }
      return storage
    }
    set {
      lock.lock()
      defer { lock.unlock() }
      storage = newValue
    }
  }
}

final class MetalPipelineArchiveTests: XCTestCase {
  private func makeTempDirectory(name: String = #function) throws -> URL {
    let base = FileManager.default.temporaryDirectory
      .appendingPathComponent("couchkit-pipeline-archive-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    addTeardownBlock {
      try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: base.path)
      try? FileManager.default.removeItem(at: base)
    }
    return base
  }

  private func isRegularNonSymlink(_ url: URL) -> Bool {
    url.withUnsafeFileSystemRepresentation { path in
      guard let path else { return false }
      var st = stat()
      guard Darwin.lstat(path, &st) == 0 else { return false }
      return (st.st_mode & S_IFMT) == S_IFREG
    }
  }

  private func renderStandardScene(on gpu: ResidentMetalCanvas) throws -> [UInt8] {
    try gpu.cache(1, width: 4, height: 4, limit: 8 << 20)
    let spritePixels: [UInt8] = Array(repeating: [180, 90, 40, 200] as [UInt8], count: 16).flatMap { $0 }
    let mask = MetalMaskSource(
      x: 4, y: 4, width: 4, height: 4,
      coverage: Array(repeating: 200, count: 16),
      paint: SIMD4<UInt8>(30, 140, 220, 255)
    )
    let ops: [ResidentMetalCanvas.Op] = [
      .fill(.destination, 0, 0, 32, 32, [12, 24, 36, 255]),
      .fill(.destination, 2, 2, 10, 10, [200, 40, 20, 180], blend: .over),
      .fill(.destination, 12, 2, 8, 8, [20, 80, 40, 255], blend: .lighter),
      .fill(.destination, 2, 14, 8, 8, [0, 0, 0, 128], blend: .destinationOut),
      .exactFill(.destination, 16, 16, 6, 6, [100, 50, 25, 180]),
      .cached(.destination, 1, 18, 4, 220, crop: .init(x: 0, y: 0, width: 4, height: 4), blend: .over),
      .mask(.destination, mask),
    ]
    try gpu.submit(
      ops,
      uploads: [.init(slot: .cached(1), x: 0, y: 0, width: 4, height: 4, pixels: spritePixels)]
    )
    return try gpu.readback()
  }

  private func renderFrostedOnlyScene(on gpu: ResidentMetalCanvas) throws -> [UInt8] {
    try gpu.cache(11, width: 4, height: 4, limit: 8 << 20)
    let yellowPixels: [UInt8] = Array(repeating: [250, 220, 0, 255] as [UInt8], count: 16).flatMap { $0 }
    let ops: [ResidentMetalCanvas.Op] = [
      .fill(.destination, 0, 0, 32, 32, [10, 20, 30, 255]),
      .frosted(MetalFrostedSprite(
        source: 11, x: 20, y: 2,
        region: ResidentMetalCanvas.Crop(x: 20, y: 2, width: 4, height: 4),
        sigma: 1,
        coverage: nil
      )),
    ]
    try gpu.submit(
      ops,
      uploads: [.init(slot: .cached(11), x: 0, y: 0, width: 4, height: 4, pixels: yellowPixels)]
    )
    return try gpu.readback()
  }

  private func renderShadowOnlyScene(on gpu: ResidentMetalCanvas) throws -> [UInt8] {
    let shadowPixels: [UInt8] = Array(repeating: [0, 0, 240, 255] as [UInt8], count: 16).flatMap { $0 }
    let ops: [ResidentMetalCanvas.Op] = [
      .fill(.destination, 0, 0, 32, 32, [10, 20, 30, 255]),
      .shadow(.destination, MetalShadowLayer(x: 8, y: 2, width: 4, height: 4, pixels: shadowPixels)),
    ]
    try gpu.submit(ops)
    return try gpu.readback()
  }

  private static func renderPaintedMaskOnlyScene(on gpu: ResidentMetalCanvas) throws -> [UInt8] {
    let paintedPixels: [UInt8] = Array(repeating: [0, 200, 0, 255] as [UInt8], count: 16).flatMap { $0 }
    let ops: [ResidentMetalCanvas.Op] = [
      .fill(.destination, 0, 0, 32, 32, [10, 20, 30, 255]),
      .paintedMask(.destination, MetalPaintedMaskSource(x: 2, y: 2, width: 4, height: 4, paints: paintedPixels)),
    ]
    try gpu.submit(ops)
    return try gpu.readback()
  }

  private static func renderTextOnlyScene(on gpu: ResidentMetalCanvas) throws -> [UInt8] {
    let textTexels: [UInt8] = Array(repeating: [255, 0, 0, 0] as [UInt8], count: 16).flatMap { $0 }
    let textPaint = MetalTextMask.Paint(
      pp: SIMD4<UInt32>(255, 0, 0, 255),
      p8: SIMD4<UInt32>(255, 0, 0, 255),
      pa8: 255,
      opaque: 1,
      origin: SIMD2<UInt32>(14, 2)
    )
    let ops: [ResidentMetalCanvas.Op] = [
      .fill(.destination, 0, 0, 32, 32, [10, 20, 30, 255]),
      .text(.destination, MetalTextMask(x: 14, y: 2, width: 4, height: 4, texels: textTexels, paint: textPaint, draws: 1, overlapPixels: 0)),
    ]
    try gpu.submit(ops)
    return try gpu.readback()
  }

  private func renderLazyPipelinesScene(on gpu: ResidentMetalCanvas) throws -> [UInt8] {
    try gpu.cache(7, width: 4, height: 4, limit: 8 << 20)
    let yellowPixels: [UInt8] = Array(repeating: [250, 220, 0, 255] as [UInt8], count: 16).flatMap { $0 }
    let paintedPixels: [UInt8] = Array(repeating: [0, 200, 0, 255] as [UInt8], count: 16).flatMap { $0 }
    let shadowPixels: [UInt8] = Array(repeating: [0, 0, 240, 255] as [UInt8], count: 16).flatMap { $0 }
    let textTexels: [UInt8] = Array(repeating: [255, 0, 0, 0] as [UInt8], count: 16).flatMap { $0 }
    let textPaint = MetalTextMask.Paint(
      pp: SIMD4<UInt32>(255, 0, 0, 255),
      p8: SIMD4<UInt32>(255, 0, 0, 255),
      pa8: 255,
      opaque: 1,
      origin: SIMD2<UInt32>(14, 2)
    )
    let ops: [ResidentMetalCanvas.Op] = [
      .fill(.destination, 0, 0, 32, 32, [10, 20, 30, 255]),
      .paintedMask(.destination, MetalPaintedMaskSource(x: 2, y: 2, width: 4, height: 4, paints: paintedPixels)),
      .shadow(.destination, MetalShadowLayer(x: 8, y: 2, width: 4, height: 4, pixels: shadowPixels)),
      .text(.destination, MetalTextMask(x: 14, y: 2, width: 4, height: 4, texels: textTexels, paint: textPaint, draws: 1, overlapPixels: 0)),
      .frosted(MetalFrostedSprite(
        source: 7, x: 20, y: 2,
        region: ResidentMetalCanvas.Crop(x: 20, y: 2, width: 4, height: 4),
        sigma: 1,
        coverage: nil
      )),
    ]
    try gpu.submit(
      ops,
      uploads: [.init(slot: .cached(7), x: 0, y: 0, width: 4, height: 4, pixels: yellowPixels)]
    )
    return try gpu.readback()
  }

  func testCacheKeyDeterminismAndSensitivity() {
    let base = MetalPipelineArchive.computeCacheKey(
      schemaVersion: "v1",
      scope: "canvas",
      deviceName: "Apple M2 Ultra",
      osVersion: "Version 15.0",
      descriptorTags: ["color=70", "apple2=1"],
      shaderSources: ["kernel void a() {}", "fragment float4 b() { return 0; }"]
    )
    let identical = MetalPipelineArchive.computeCacheKey(
      schemaVersion: "v1",
      scope: "canvas",
      deviceName: "Apple M2 Ultra",
      osVersion: "Version 15.0",
      descriptorTags: ["color=70", "apple2=1"],
      shaderSources: ["kernel void a() {}", "fragment float4 b() { return 0; }"]
    )
    XCTAssertEqual(base, identical)
    XCTAssertEqual(base.count, 64)

    XCTAssertNotEqual(
      base,
      MetalPipelineArchive.computeCacheKey(
        schemaVersion: "v2",
        scope: "canvas",
        deviceName: "Apple M2 Ultra",
        osVersion: "Version 15.0",
        descriptorTags: ["color=70", "apple2=1"],
        shaderSources: ["kernel void a() {}", "fragment float4 b() { return 0; }"]
      )
    )
    XCTAssertNotEqual(
      base,
      MetalPipelineArchive.computeCacheKey(
        schemaVersion: "v1",
        scope: "presenter",
        deviceName: "Apple M2 Ultra",
        osVersion: "Version 15.0",
        descriptorTags: ["color=70", "apple2=1"],
        shaderSources: ["kernel void a() {}", "fragment float4 b() { return 0; }"]
      )
    )
    XCTAssertNotEqual(
      base,
      MetalPipelineArchive.computeCacheKey(
        schemaVersion: "v1",
        scope: "canvas",
        deviceName: "Apple A15 GPU",
        osVersion: "Version 15.0",
        descriptorTags: ["color=70", "apple2=1"],
        shaderSources: ["kernel void a() {}", "fragment float4 b() { return 0; }"]
      )
    )
    XCTAssertNotEqual(
      base,
      MetalPipelineArchive.computeCacheKey(
        schemaVersion: "v1",
        scope: "canvas",
        deviceName: "Apple M2 Ultra",
        osVersion: "Version 15.1",
        descriptorTags: ["color=70", "apple2=1"],
        shaderSources: ["kernel void a() {}", "fragment float4 b() { return 0; }"]
      )
    )
    XCTAssertNotEqual(
      base,
      MetalPipelineArchive.computeCacheKey(
        schemaVersion: "v1",
        scope: "canvas",
        deviceName: "Apple M2 Ultra",
        osVersion: "Version 15.0",
        descriptorTags: ["color=80", "apple2=1"],
        shaderSources: ["kernel void a() {}", "fragment float4 b() { return 0; }"]
      )
    )
    XCTAssertNotEqual(
      base,
      MetalPipelineArchive.computeCacheKey(
        schemaVersion: "v1",
        scope: "canvas",
        deviceName: "Apple M2 Ultra",
        osVersion: "Version 15.0",
        descriptorTags: ["color=70", "apple2=1"],
        shaderSources: ["kernel void a() {}", "fragment float4 b() { return 1; }"]
      )
    )
  }

  func testColdAndWarmInitPreservesZeroLSBParity() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let cacheDir = try makeTempDirectory()

    let coldStart = CACurrentMediaTime()
    let cold = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    let coldMs = (CACurrentMediaTime() - coldStart) * 1000
    let coldStats = cold.pipelineArchiveStats

    XCTAssertTrue(coldStats.binaryArchivesSupported)
    XCTAssertFalse(coldStats.loadedFromDisk)
    XCTAssertFalse(coldStats.repairedCorruptArchive)
    XCTAssertEqual(coldStats.cacheHits, 0)
    XCTAssertGreaterThan(coldStats.cacheMisses, 0)
    XCTAssertEqual(coldStats.archivedPipelines, coldStats.cacheMisses)
    XCTAssertEqual(coldStats.serializeSuccessCount, 1)
    XCTAssertEqual(coldStats.serializeFailureCount, 0)

    let archiveURL = try XCTUnwrap(coldStats.archiveURL)
    let pointerURL = try XCTUnwrap(coldStats.pointerURL)
    XCTAssertTrue(archiveURL.lastPathComponent.hasPrefix("couchkit-canvas-\(coldStats.cacheKey)-render-"))
    XCTAssertTrue(archiveURL.lastPathComponent.hasSuffix(".binarchive"))
    XCTAssertTrue(isRegularNonSymlink(archiveURL))
    XCTAssertTrue(isRegularNonSymlink(pointerURL))
    let attributes = try FileManager.default.attributesOfItem(atPath: archiveURL.path)
    let fileSize = (attributes[.size] as? NSNumber)?.intValue ?? 0
    XCTAssertGreaterThan(fileSize, 0)

    let warmStart = CACurrentMediaTime()
    let warm = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    let warmMs = (CACurrentMediaTime() - warmStart) * 1000
    let warmStats = warm.pipelineArchiveStats

    XCTAssertTrue(warmStats.loadedFromDisk)
    XCTAssertFalse(warmStats.repairedCorruptArchive)
    XCTAssertEqual(warmStats.cacheKey, coldStats.cacheKey)
    XCTAssertEqual(warmStats.archiveURL, coldStats.archiveURL)
    XCTAssertEqual(warmStats.cacheHits, coldStats.cacheMisses)
    XCTAssertEqual(warmStats.cacheMisses, 0)
    XCTAssertEqual(warmStats.serializeSuccessCount, 0)

    let coldPixels = try renderStandardScene(on: cold)
    let warmPixels = try renderStandardScene(on: warm)
    XCTAssertEqual(coldPixels, warmPixels, "Warm archive init must preserve 0 LSB rendering parity")
    print(String(format: "MetalPipelineArchive cold=%.2fms warm=%.2fms size=%dB", coldMs, warmMs, fileSize))
  }

  func testCorruptTruncatedAndSameLengthBitFlippedArchiveFallsBackAndRepairs() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let cacheDir = try makeTempDirectory()

    // Seed once to obtain valid baseline archive URLs and expected rendered output.
    let seed = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    let seedStats = seed.pipelineArchiveStats
    let baselinePixels = try renderStandardScene(on: seed)

    var activeRenderURL = try XCTUnwrap(seedStats.archiveURL)
    var activeComputeURL = try XCTUnwrap(seedStats.computeArchiveURL)

    enum CorruptionKind {
      case renderGarbage
      case renderEmpty
      case renderTruncated
      case renderSameLengthBitFlip
      case computeTruncated
      case computeSameLengthBitFlip
    }

    let cases: [(String, CorruptionKind)] = [
      ("render-garbage", .renderGarbage),
      ("render-empty", .renderEmpty),
      ("render-truncated", .renderTruncated),
      ("render-same-length-bitflip", .renderSameLengthBitFlip),
      ("compute-truncated", .computeTruncated),
      ("compute-same-length-bitflip", .computeSameLengthBitFlip),
    ]

    for (label, kind) in cases {
      let targetURL: URL
      let corruptPayload: Data
      switch kind {
      case .renderGarbage:
        targetURL = activeRenderURL
        corruptPayload = Data("not-a-metal-binary-archive-payload".utf8)
      case .renderEmpty:
        targetURL = activeRenderURL
        corruptPayload = Data()
      case .renderTruncated:
        targetURL = activeRenderURL
        let valid = try Data(contentsOf: targetURL)
        XCTAssertGreaterThan(valid.count, 32)
        corruptPayload = valid.prefix(valid.count / 3)
      case .renderSameLengthBitFlip:
        targetURL = activeRenderURL
        let valid = try Data(contentsOf: targetURL)
        XCTAssertGreaterThan(valid.count, 32)
        var flipped = valid
        flipped[flipped.count / 2] ^= 0xFF
        XCTAssertEqual(flipped.count, valid.count, "\(label): corrupted payload must preserve exact byte length")
        XCTAssertNotEqual(flipped, valid)
        corruptPayload = flipped
      case .computeTruncated:
        targetURL = activeComputeURL
        let valid = try Data(contentsOf: targetURL)
        XCTAssertGreaterThan(valid.count, 32)
        corruptPayload = valid.prefix(valid.count / 3)
      case .computeSameLengthBitFlip:
        targetURL = activeComputeURL
        let valid = try Data(contentsOf: targetURL)
        XCTAssertGreaterThan(valid.count, 32)
        var flipped = valid
        flipped[flipped.count / 2] ^= 0xFF
        XCTAssertEqual(flipped.count, valid.count, "\(label): corrupted payload must preserve exact byte length")
        XCTAssertNotEqual(flipped, valid)
        corruptPayload = flipped
      }

      try corruptPayload.write(to: targetURL, options: .atomic)

      let recovered = try ResidentMetalCanvas(
        device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
      )
      let recoveredStats = recovered.pipelineArchiveStats
      XCTAssertTrue(recoveredStats.repairedCorruptArchive, "\(label): corrupt archive must be flagged as repaired")
      XCTAssertEqual(recoveredStats.serializeSuccessCount, 1, "\(label): repaired archive must be serialized to disk")
      XCTAssertEqual(recoveredStats.serializeFailureCount, 0)
      XCTAssertEqual(
        recoveredStats.cacheHits + recoveredStats.cacheMisses,
        seedStats.cacheMisses,
        "\(label): total pipelines compiled should match"
      )
      XCTAssertEqual(try renderStandardScene(on: recovered), baselinePixels, "\(label): parity mismatch")

      // Subsequent warm init must load the repaired immutable generation cleanly with full cache hits.
      let warm = try ResidentMetalCanvas(
        device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
      )
      let warmStats = warm.pipelineArchiveStats
      XCTAssertTrue(warmStats.loadedFromDisk, "\(label): warm init after repair should load from disk")
      XCTAssertFalse(warmStats.repairedCorruptArchive, "\(label): repaired archive should load cleanly")
      XCTAssertEqual(warmStats.cacheHits, seedStats.cacheMisses, "\(label): warm init should hit all pipelines")
      XCTAssertEqual(warmStats.cacheMisses, 0)
      XCTAssertEqual(try renderStandardScene(on: warm), baselinePixels, "\(label): warm parity mismatch")

      activeRenderURL = try XCTUnwrap(warmStats.archiveURL)
      activeComputeURL = try XCTUnwrap(warmStats.computeArchiveURL)
    }
  }

  func testMissingMalformedDanglingPointerAndSymlinkRejection() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let cacheDir = try makeTempDirectory()
    let externalDir = try makeTempDirectory()

    let seed = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    let seedStats = seed.pipelineArchiveStats
    let baselinePixels = try renderStandardScene(on: seed)
    let pointerURL = try XCTUnwrap(seedStats.pointerURL)

    // 1. Missing `.current` pointer behaves as clean cold start and republishes.
    try FileManager.default.removeItem(at: pointerURL)
    let missingPointer = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertFalse(missingPointer.pipelineArchiveStats.loadedFromDisk)
    XCTAssertFalse(missingPointer.pipelineArchiveStats.repairedCorruptArchive)
    XCTAssertEqual(missingPointer.pipelineArchiveStats.serializeSuccessCount, 1)
    XCTAssertEqual(try renderStandardScene(on: missingPointer), baselinePixels)

    // 2. Malformed `.current` pointer (non-hex) is rejected and repaired.
    try Data("not-a-valid-sha256-digest\n".utf8).write(to: pointerURL, options: .atomic)
    let malformedPointer = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertFalse(malformedPointer.pipelineArchiveStats.loadedFromDisk)
    XCTAssertTrue(malformedPointer.pipelineArchiveStats.repairedCorruptArchive)
    XCTAssertEqual(malformedPointer.pipelineArchiveStats.serializeSuccessCount, 1)
    XCTAssertEqual(try renderStandardScene(on: malformedPointer), baselinePixels)

    // 3. Oversized `.current` pointer (> 128 bytes) is rejected and repaired.
    try Data((String(repeating: "a", count: 256) + "\n").utf8).write(to: pointerURL, options: .atomic)
    let oversizedPointer = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertFalse(oversizedPointer.pipelineArchiveStats.loadedFromDisk)
    XCTAssertTrue(oversizedPointer.pipelineArchiveStats.repairedCorruptArchive)
    XCTAssertEqual(oversizedPointer.pipelineArchiveStats.serializeSuccessCount, 1)

    // 4. Dangling `.current` pointer (valid 64-hex pointing to nonexistent generation) is rejected and repaired.
    try Data((String(repeating: "b", count: 64) + "\n").utf8).write(to: pointerURL, options: .atomic)
    let danglingPointer = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertFalse(danglingPointer.pipelineArchiveStats.loadedFromDisk)
    XCTAssertTrue(danglingPointer.pipelineArchiveStats.repairedCorruptArchive)
    XCTAssertEqual(danglingPointer.pipelineArchiveStats.serializeSuccessCount, 1)
    XCTAssertEqual(try renderStandardScene(on: danglingPointer), baselinePixels)

    // 5. Symlink at `.current` pointing to an external file with a valid digest must NOT be followed.
    let validPointerBytes = try Data(contentsOf: pointerURL)
    let externalPointerTarget = externalDir.appendingPathComponent("external.current")
    try validPointerBytes.write(to: externalPointerTarget)
    try FileManager.default.removeItem(at: pointerURL)
    try FileManager.default.createSymbolicLink(at: pointerURL, withDestinationURL: externalPointerTarget)

    let symlinkPointer = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertFalse(symlinkPointer.pipelineArchiveStats.loadedFromDisk, "Symlink .current must not be followed")
    XCTAssertTrue(symlinkPointer.pipelineArchiveStats.repairedCorruptArchive)
    XCTAssertEqual(symlinkPointer.pipelineArchiveStats.serializeSuccessCount, 1)
    XCTAssertTrue(isRegularNonSymlink(pointerURL), "Repaired .current must replace symlink with a regular file")
    XCTAssertEqual(try Data(contentsOf: externalPointerTarget), validPointerBytes, "Symlink target must remain untouched")

    // 6. Symlink at `.binarchive` pointing to an external valid archive matching `.current` digest must NOT be followed.
    let activeArchiveURL = try XCTUnwrap(symlinkPointer.pipelineArchiveStats.archiveURL)
    let externalArchiveTarget = externalDir.appendingPathComponent("external.binarchive")
    try FileManager.default.moveItem(at: activeArchiveURL, to: externalArchiveTarget)
    try FileManager.default.createSymbolicLink(at: activeArchiveURL, withDestinationURL: externalArchiveTarget)

    let symlinkArchive = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertFalse(symlinkArchive.pipelineArchiveStats.loadedFromDisk, "Symlink .binarchive must not be followed")
    XCTAssertTrue(symlinkArchive.pipelineArchiveStats.repairedCorruptArchive)
    XCTAssertEqual(symlinkArchive.pipelineArchiveStats.serializeSuccessCount, 1)
    let repairedArchiveURL = try XCTUnwrap(symlinkArchive.pipelineArchiveStats.archiveURL)
    XCTAssertTrue(isRegularNonSymlink(repairedArchiveURL), "Repaired .binarchive must be a regular file")
    XCTAssertEqual(try renderStandardScene(on: symlinkArchive), baselinePixels)

    // 7. FIFO (named pipe) at `.current` must be rejected without blocking and repaired.
    try FileManager.default.removeItem(at: pointerURL)
    let fifoResult = pointerURL.withUnsafeFileSystemRepresentation { path -> Int32 in
      guard let path else { return -1 }
      return Darwin.mkfifo(path, 0o644)
    }
    XCTAssertEqual(fifoResult, 0, "Failed to create test FIFO")

    let fifoPointer = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertFalse(fifoPointer.pipelineArchiveStats.loadedFromDisk, "FIFO .current must be rejected")
    XCTAssertTrue(fifoPointer.pipelineArchiveStats.repairedCorruptArchive)
    XCTAssertEqual(fifoPointer.pipelineArchiveStats.serializeSuccessCount, 1)
    XCTAssertTrue(isRegularNonSymlink(pointerURL), "Repaired .current must replace FIFO with a regular file")
    XCTAssertEqual(try renderStandardScene(on: fifoPointer), baselinePixels)

    // Warm init after all repairs must succeed cleanly with 0 misses.
    let warm = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertTrue(warm.pipelineArchiveStats.loadedFromDisk)
    XCTAssertFalse(warm.pipelineArchiveStats.repairedCorruptArchive)
    XCTAssertEqual(warm.pipelineArchiveStats.cacheHits, seedStats.cacheMisses)
    XCTAssertEqual(warm.pipelineArchiveStats.cacheMisses, 0)
  }

  func testInterruptedPublicationPreservesActiveGenerationAndReclaimsTempFiles() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let cacheDir = try makeTempDirectory()

    // Seed a valid warm generation G0.
    let seed = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    let eagerCount = seed.pipelineArchiveStats.cacheMisses
    let key = seed.pipelineArchiveStats.cacheKey
    let activeArchiveURL = try XCTUnwrap(seed.pipelineArchiveStats.archiveURL)

    // Simulate an interrupted write: orphan temp files + an unreferenced generation file.
    let orphanArchiveTemp = cacheDir.appendingPathComponent(
      "couchkit-canvas-\(key)-render.\(UUID().uuidString).tmp"
    )
    let orphanPointerTemp = cacheDir.appendingPathComponent(
      "couchkit-canvas-\(key)-render.current.\(UUID().uuidString).tmp"
    )
    let unreferencedDigest = String(repeating: "c", count: 64)
    let unreferencedGeneration = cacheDir.appendingPathComponent(
      "couchkit-canvas-\(key)-render-\(unreferencedDigest).binarchive"
    )
    try Data("partial-archive-write".utf8).write(to: orphanArchiveTemp)
    try Data("\(unreferencedDigest)\n".utf8).write(to: orphanPointerTemp)
    try Data("unreferenced-generation".utf8).write(to: unreferencedGeneration)

    // Existing `.current` generation must remain completely intact and warm-load with 0 misses.
    let warm = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertTrue(warm.pipelineArchiveStats.loadedFromDisk)
    XCTAssertFalse(warm.pipelineArchiveStats.repairedCorruptArchive)
    XCTAssertEqual(warm.pipelineArchiveStats.archiveURL, activeArchiveURL)
    XCTAssertEqual(warm.pipelineArchiveStats.cacheHits, eagerCount)
    XCTAssertEqual(warm.pipelineArchiveStats.cacheMisses, 0)
    XCTAssertEqual(warm.pipelineArchiveStats.serializeSuccessCount, 0)

    // Next write must reclaim the abandoned `.tmp` files and unreferenced generation.
    let frostedPixels = try renderFrostedOnlyScene(on: warm)
    XCTAssertEqual(warm.pipelineArchiveStats.serializeSuccessCount, 1)
    XCTAssertFalse(FileManager.default.fileExists(atPath: orphanArchiveTemp.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: orphanPointerTemp.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: unreferencedGeneration.path))

    // Fresh instance loads the new generation cleanly with hits on eager + frosted.
    let afterWrite = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertTrue(afterWrite.pipelineArchiveStats.loadedFromDisk)
    XCTAssertEqual(try renderFrostedOnlyScene(on: afterWrite), frostedPixels)
    XCTAssertEqual(afterWrite.pipelineArchiveStats.cacheHits, eagerCount + 1)
    XCTAssertEqual(afterWrite.pipelineArchiveStats.cacheMisses, 0)
  }

  func testStaleSameScopeCacheFilesArePrunedWhileUnrelatedAndOtherScopeFilesArePreserved() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let cacheDir = try makeTempDirectory()
    let externalDir = try makeTempDirectory()

    let staleKey = String(repeating: "0", count: 64)
    let staleDigestA = String(repeating: "1", count: 64)
    let staleDigestB = String(repeating: "2", count: 64)
    let staleDigestC = String(repeating: "3", count: 64)

    // Same-scope CouchKit regular cache artifacts (MUST be pruned).
    let staleSameScopeArchive = cacheDir.appendingPathComponent(
      "couchkit-canvas-\(staleKey)-render-\(staleDigestA).binarchive"
    )
    let staleSameScopePointer = cacheDir.appendingPathComponent(
      "couchkit-canvas-\(staleKey)-render.current"
    )
    let staleSameScopeTemp = cacheDir.appendingPathComponent(
      "couchkit-canvas-\(staleKey)-render.\(UUID().uuidString).tmp"
    )

    // Unrelated and other-scope files (MUST be preserved).
    let unrelatedBinarchive = cacheDir.appendingPathComponent("third-party-cache.binarchive")
    let unrelatedMetallib = cacheDir.appendingPathComponent("legacy-shaders.metallib")
    let unrelatedText = cacheDir.appendingPathComponent("keep-me.txt")
    let otherScopeArchive = cacheDir.appendingPathComponent(
      "couchkit-presenter-\(staleKey)-render-\(staleDigestA).binarchive"
    )
    let otherScopePointer = cacheDir.appendingPathComponent(
      "couchkit-presenter-\(staleKey)-render.current"
    )

    // Non-regular entries with same-scope filenames (symlink & directory — MUST be preserved).
    let symlinkTarget = externalDir.appendingPathComponent("do-not-delete.txt")
    let staleNamedSymlink = cacheDir.appendingPathComponent(
      "couchkit-canvas-\(staleKey)-compute-\(staleDigestB).binarchive"
    )
    let staleNamedDirectory = cacheDir.appendingPathComponent(
      "couchkit-canvas-\(staleKey)-compute-\(staleDigestC).binarchive",
      isDirectory: true
    )
    let presenterSubdir = cacheDir.appendingPathComponent("Presenter", isDirectory: true)
    let presenterNestedFile = presenterSubdir.appendingPathComponent("presenter-keep.binarchive")

    try Data("old-archive".utf8).write(to: staleSameScopeArchive)
    try Data("\(staleDigestA)\n".utf8).write(to: staleSameScopePointer)
    try Data("old-temp".utf8).write(to: staleSameScopeTemp)

    try Data("third-party".utf8).write(to: unrelatedBinarchive)
    try Data("old-lib".utf8).write(to: unrelatedMetallib)
    try Data("keep".utf8).write(to: unrelatedText)
    try Data("presenter-archive".utf8).write(to: otherScopeArchive)
    try Data("\(staleDigestA)\n".utf8).write(to: otherScopePointer)

    try Data("symlink-target".utf8).write(to: symlinkTarget)
    try FileManager.default.createSymbolicLink(at: staleNamedSymlink, withDestinationURL: symlinkTarget)
    try FileManager.default.createDirectory(at: staleNamedDirectory, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: presenterSubdir, withIntermediateDirectories: true)
    try Data("sub".utf8).write(to: presenterNestedFile)

    let gpu = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    let stats = gpu.pipelineArchiveStats
    let currentURL = try XCTUnwrap(stats.archiveURL)

    XCTAssertEqual(stats.serializeSuccessCount, 1)
    XCTAssertEqual(stats.prunedFileCount, 3)
    XCTAssertTrue(FileManager.default.fileExists(atPath: currentURL.path))

    // Stale same-scope regular files were pruned.
    XCTAssertFalse(FileManager.default.fileExists(atPath: staleSameScopeArchive.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: staleSameScopePointer.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: staleSameScopeTemp.path))

    // Unrelated, other-scope, symlink, directory, and nested files were preserved.
    XCTAssertTrue(FileManager.default.fileExists(atPath: unrelatedBinarchive.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: unrelatedMetallib.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: unrelatedText.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: otherScopeArchive.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: otherScopePointer.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: symlinkTarget.path))
    XCTAssertTrue((try? FileManager.default.destinationOfSymbolicLink(atPath: staleNamedSymlink.path)) != nil)
    XCTAssertTrue(FileManager.default.fileExists(atPath: staleNamedDirectory.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: presenterNestedFile.path))
  }

  func testLazyPipelinesSerializeWithoutLosingEagerPipelines() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let cacheDir = try makeTempDirectory()

    // 1. Cold init caches eager pipelines only.
    let first = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    let eagerCount = first.pipelineArchiveStats.cacheMisses
    XCTAssertGreaterThan(eagerCount, 0)
    XCTAssertEqual(first.pipelineArchiveStats.serializeSuccessCount, 1)
    XCTAssertFalse(first.hasCompiledShadowLibrary)
    XCTAssertTrue(first.compiledLazyPipelines.isEmpty)

    // 2. Warm init loads eager pipelines, then compiles all four lazy pipelines on demand.
    let second = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertTrue(second.pipelineArchiveStats.loadedFromDisk)
    XCTAssertEqual(second.pipelineArchiveStats.cacheHits, eagerCount)
    XCTAssertEqual(second.pipelineArchiveStats.cacheMisses, 0)
    XCTAssertEqual(second.pipelineArchiveStats.serializeSuccessCount, 0)

    let expectedLazyPixels = try renderLazyPipelinesScene(on: second)
    XCTAssertEqual(second.compiledLazyPipelines, [.paintedMasked, .frosted, .shadowed, .text])
    XCTAssertTrue(second.hasCompiledShadowLibrary)
    XCTAssertEqual(second.pipelineArchiveStats.cacheMisses, 4)
    XCTAssertEqual(second.pipelineArchiveStats.serializeSuccessCount, 4)

    // 3. Third init must hit ALL eager pipelines AND all 4 lazy pipelines with zero misses and 0 LSB parity.
    let third = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertTrue(third.pipelineArchiveStats.loadedFromDisk)
    XCTAssertEqual(third.pipelineArchiveStats.cacheHits, eagerCount)
    XCTAssertEqual(third.pipelineArchiveStats.cacheMisses, 0)
    XCTAssertEqual(third.pipelineArchiveStats.serializeSuccessCount, 0)

    let warmLazyPixels = try renderLazyPipelinesScene(on: third)
    XCTAssertEqual(warmLazyPixels, expectedLazyPixels, "Warm lazy pipelines must match cold rendering 0 LSB")
    XCTAssertEqual(third.pipelineArchiveStats.cacheHits, eagerCount + 4)
    XCTAssertEqual(third.pipelineArchiveStats.cacheMisses, 0)
    XCTAssertEqual(third.pipelineArchiveStats.serializeSuccessCount, 0)

    // Eager pipelines also still render identically.
    let expectedStandardPixels = try renderStandardScene(on: first)
    let thirdStandardPixels = try renderStandardScene(on: third)
    XCTAssertEqual(thirdStandardPixels, expectedStandardPixels)
  }

  func testDivergentConcurrentLazyPipelinesMergeWithoutLoss() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let cacheDir = try makeTempDirectory()

    // 1. Seed warm eager archive G0.
    let seed = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    let eagerCount = seed.pipelineArchiveStats.cacheMisses
    XCTAssertGreaterThan(eagerCount, 0)

    // 2. Two live instances both load G0 before either compiles a lazy pipeline.
    let instanceA = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    let instanceB = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertTrue(instanceA.pipelineArchiveStats.loadedFromDisk)
    XCTAssertTrue(instanceB.pipelineArchiveStats.loadedFromDisk)
    XCTAssertEqual(instanceA.pipelineArchiveStats.cacheMisses, 0)
    XCTAssertEqual(instanceB.pipelineArchiveStats.cacheMisses, 0)

    // 3. Instance A compiles `.frosted` (publishes G1); Instance B compiles `.shadowed`
    // (must reload G1 under writer lock, merge `.shadowed`, and publish G2 with both).
    let expectedFrosted = try renderFrostedOnlyScene(on: instanceA)
    XCTAssertEqual(instanceA.compiledLazyPipelines, [.frosted])
    XCTAssertEqual(instanceA.pipelineArchiveStats.cacheMisses, 1)
    XCTAssertEqual(instanceA.pipelineArchiveStats.serializeSuccessCount, 1)

    let expectedShadow = try renderShadowOnlyScene(on: instanceB)
    XCTAssertEqual(instanceB.compiledLazyPipelines, [.shadowed])
    XCTAssertEqual(instanceB.pipelineArchiveStats.cacheMisses, 1)
    XCTAssertEqual(instanceB.pipelineArchiveStats.serializeSuccessCount, 1)

    // 4. Fresh Instance C loading from cacheDir must hit all eager pipelines AND both frosted + shadowed.
    let instanceC = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertTrue(instanceC.pipelineArchiveStats.loadedFromDisk)
    XCTAssertEqual(instanceC.pipelineArchiveStats.cacheHits, eagerCount)
    XCTAssertEqual(instanceC.pipelineArchiveStats.cacheMisses, 0)

    let warmFrosted = try renderFrostedOnlyScene(on: instanceC)
    let warmShadow = try renderShadowOnlyScene(on: instanceC)
    XCTAssertEqual(warmFrosted, expectedFrosted, "Merged frosted pipeline must preserve 0 LSB parity")
    XCTAssertEqual(warmShadow, expectedShadow, "Merged shadowed pipeline must preserve 0 LSB parity")
    XCTAssertEqual(instanceC.compiledLazyPipelines, [.frosted, .shadowed])
    XCTAssertEqual(instanceC.pipelineArchiveStats.cacheHits, eagerCount + 2)
    XCTAssertEqual(instanceC.pipelineArchiveStats.cacheMisses, 0)
    XCTAssertEqual(instanceC.pipelineArchiveStats.serializeSuccessCount, 0)

    // 5. Truly concurrent divergent lazy additions (`.paintedMasked` vs `.text`) across threads.
    let workerA = SendableBox(value: try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    ))
    let workerB = SendableBox(value: try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    ))
    let collector = ConcurrentErrorCollector()
    let group = DispatchGroup()

    group.enter()
    DispatchQueue.global(qos: .userInitiated).async {
      defer { group.leave() }
      do {
        _ = try Self.renderPaintedMaskOnlyScene(on: workerA.value)
      } catch {
        collector.append(error)
      }
    }

    group.enter()
    DispatchQueue.global(qos: .userInitiated).async {
      defer { group.leave() }
      do {
        _ = try Self.renderTextOnlyScene(on: workerB.value)
      } catch {
        collector.append(error)
      }
    }

    group.wait()
    XCTAssertTrue(collector.errors.isEmpty, "Concurrent divergent lazy writes failed: \(collector.errors)")

    // Fresh Instance D must hit all eager pipelines AND all 4 lazy pipelines with 0 misses.
    let instanceD = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertTrue(instanceD.pipelineArchiveStats.loadedFromDisk)
    _ = try renderLazyPipelinesScene(on: instanceD)
    XCTAssertEqual(instanceD.pipelineArchiveStats.cacheHits, eagerCount + 4)
    XCTAssertEqual(instanceD.pipelineArchiveStats.cacheMisses, 0)
    XCTAssertEqual(instanceD.pipelineArchiveStats.serializeSuccessCount, 0)
  }

  func testReadOnlyAndInvalidCacheDirectoryFailOpen() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let baseDir = try makeTempDirectory()

    // Baseline output with a writable cache directory.
    let writableDir = baseDir.appendingPathComponent("writable", isDirectory: true)
    let baseline = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: writableDir
    )
    let expectedPixels = try renderStandardScene(on: baseline)

    // 1. Read-only cache directory (chmod 0555) must fail open and still render identically.
    let readOnlyDir = baseDir.appendingPathComponent("readonly", isDirectory: true)
    try FileManager.default.createDirectory(at: readOnlyDir, withIntermediateDirectories: true)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: readOnlyDir.path)
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: readOnlyDir.path)
    }

    let readOnlyGPU = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: readOnlyDir
    )
    XCTAssertEqual(readOnlyGPU.pipelineArchiveStats.serializeSuccessCount, 0)
    XCTAssertGreaterThanOrEqual(readOnlyGPU.pipelineArchiveStats.serializeFailureCount, 1)
    XCTAssertEqual(try renderStandardScene(on: readOnlyGPU), expectedPixels)

    // 2. Invalid cache path (points to an existing regular file instead of a directory) must fail open.
    let blockingFile = baseDir.appendingPathComponent("not-a-directory")
    try Data("file".utf8).write(to: blockingFile)

    let invalidPathGPU = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: blockingFile
    )
    XCTAssertEqual(invalidPathGPU.pipelineArchiveStats.serializeSuccessCount, 0)
    XCTAssertGreaterThanOrEqual(invalidPathGPU.pipelineArchiveStats.serializeFailureCount, 1)
    XCTAssertEqual(try renderStandardScene(on: invalidPathGPU), expectedPixels)
  }

  func testMixedOptionsAppendExactOverWithoutLosingSharedPipelines() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let cacheDir = try makeTempDirectory()

    let minimal = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .minimal, pipelineCacheDirectory: cacheDir
    )
    let minimalCount = minimal.pipelineArchiveStats.cacheMisses
    XCTAssertEqual(minimal.pipelineArchiveStats.serializeSuccessCount, 1)

    let standard = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertTrue(standard.pipelineArchiveStats.loadedFromDisk)
    XCTAssertEqual(standard.pipelineArchiveStats.cacheHits, minimalCount)
    if device.supportsFamily(.apple2) {
      XCTAssertEqual(standard.pipelineArchiveStats.cacheMisses, 1)
      XCTAssertEqual(standard.pipelineArchiveStats.serializeSuccessCount, 1)
    }

    let warmStandard = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertTrue(warmStandard.pipelineArchiveStats.loadedFromDisk)
    XCTAssertEqual(warmStandard.pipelineArchiveStats.cacheMisses, 0)
    XCTAssertEqual(warmStandard.pipelineArchiveStats.serializeSuccessCount, 0)
  }

  func testPresenterPipelineArchiveColdWarmAndCompositeAppend() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let cacheDir = try makeTempDirectory()

    let coldOpaque = try ResidentMetalPresenter(
      device: device, compositeBackground: false, pipelineCacheDirectory: cacheDir
    )
    XCTAssertFalse(coldOpaque.pipelineArchiveStats.loadedFromDisk)
    XCTAssertEqual(coldOpaque.pipelineArchiveStats.cacheHits, 0)
    XCTAssertEqual(coldOpaque.pipelineArchiveStats.cacheMisses, 2)
    XCTAssertEqual(coldOpaque.pipelineArchiveStats.serializeSuccessCount, 1)

    let warmOpaque = try ResidentMetalPresenter(
      device: device, compositeBackground: false, pipelineCacheDirectory: cacheDir
    )
    XCTAssertTrue(warmOpaque.pipelineArchiveStats.loadedFromDisk)
    XCTAssertEqual(warmOpaque.pipelineArchiveStats.cacheHits, 2)
    XCTAssertEqual(warmOpaque.pipelineArchiveStats.cacheMisses, 0)
    XCTAssertEqual(warmOpaque.pipelineArchiveStats.serializeSuccessCount, 0)

    // Adding composited pipelines either appends on GPUs that bake blend state into the
    // shader epilogue (e.g. Apple Silicon AGXMetal) or hits the existing archive directly on
    // GPUs with fixed-function blend state (e.g. Apple Paravirtual GPU).
    let composited = try ResidentMetalPresenter(
      device: device, compositeBackground: true, pipelineCacheDirectory: cacheDir
    )
    XCTAssertTrue(composited.pipelineArchiveStats.loadedFromDisk)
    let compositedStats = (
      composited.pipelineArchiveStats.cacheHits,
      composited.pipelineArchiveStats.cacheMisses,
      composited.pipelineArchiveStats.serializeSuccessCount
    )
    XCTAssertTrue(
      compositedStats == (0, 2, 1) || compositedStats == (2, 0, 0),
      "Expected (0, 2, 1) for compiled blend state or (2, 0, 0) for fixed-function blend state, got \(compositedStats)"
    )

    let warmOpaqueAgain = try ResidentMetalPresenter(
      device: device, compositeBackground: false, pipelineCacheDirectory: cacheDir
    )
    XCTAssertEqual(warmOpaqueAgain.pipelineArchiveStats.cacheHits, 2)
    XCTAssertEqual(warmOpaqueAgain.pipelineArchiveStats.cacheMisses, 0)
    XCTAssertEqual(warmOpaqueAgain.pipelineArchiveStats.serializeSuccessCount, 0)

    let warmComposited = try ResidentMetalPresenter(
      device: device, compositeBackground: true, pipelineCacheDirectory: cacheDir
    )
    XCTAssertEqual(warmComposited.pipelineArchiveStats.cacheHits, 2)
    XCTAssertEqual(warmComposited.pipelineArchiveStats.cacheMisses, 0)
    XCTAssertEqual(warmComposited.pipelineArchiveStats.serializeSuccessCount, 0)

    // Verify that reusing cached presenter binaries preserves distinct opaque vs alpha-composited
    // blend behavior over a non-black clearColor on both GPU architectures.
    let queue = try XCTUnwrap(device.makeCommandQueue())
    let srcDesc = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: 4, height: 4, mipmapped: false
    )
    srcDesc.usage = [.shaderRead]
    srcDesc.storageMode = .shared
    let sourceTexture = try XCTUnwrap(device.makeTexture(descriptor: srcDesc))
    // Premultiplied 50% alpha green in BGRA8: B=0, G=128, R=0, A=128.
    let srcPixels = [UInt8](repeating: 0, count: 4 * 4 * 4).enumerated().map { idx, _ -> UInt8 in
      (idx % 4 == 1 || idx % 4 == 3) ? 128 : 0
    }
    sourceTexture.replace(
      region: MTLRegionMake2D(0, 0, 4, 4),
      mipmapLevel: 0,
      withBytes: srcPixels,
      bytesPerRow: 4 * 4
    )

    let dstDesc = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: 4, height: 4, mipmapped: false
    )
    dstDesc.usage = [.renderTarget, .shaderRead]
    dstDesc.storageMode = .shared

    func renderCenterPixel(with presenter: ResidentMetalPresenter) throws -> [UInt8] {
      let target = try XCTUnwrap(device.makeTexture(descriptor: dstDesc))
      let cmd = try XCTUnwrap(queue.makeCommandBuffer())
      let encoded = presenter.encode(
        cmd, sourceTexture, into: target, pixelated: true,
        clearColor: MTLClearColorMake(1, 0, 0, 1)
      )
      XCTAssertTrue(encoded)
      cmd.commit()
      cmd.waitUntilCompleted()
      XCTAssertEqual(cmd.status, .completed)
      XCTAssertNil(cmd.error)
      var pixel = [UInt8](repeating: 0, count: 4)
      target.getBytes(
        &pixel, bytesPerRow: 4 * 4,
        from: MTLRegionMake2D(2, 2, 1, 1), mipmapLevel: 0
      )
      return pixel
    }

    let opaquePixel = try renderCenterPixel(with: warmOpaqueAgain)
    let compositedPixel = try renderCenterPixel(with: warmComposited)

    // Opaque presenter overwrites target directly with source (B=0, G=128, R=0, A=128).
    XCTAssertEqual(opaquePixel[0], 0)
    XCTAssertEqual(opaquePixel[1], 128)
    XCTAssertEqual(opaquePixel[2], 0)
    XCTAssertEqual(opaquePixel[3], 128)

    // Composited presenter blends premultiplied green over opaque red clearColor (R≈127, G=128, B=0, A=255).
    XCTAssertEqual(compositedPixel[0], 0)
    XCTAssertEqual(compositedPixel[1], 128)
    XCTAssertTrue((126...128).contains(compositedPixel[2]), "Expected blended red channel ~127, got \(compositedPixel)")
    XCTAssertEqual(compositedPixel[3], 255)
    XCTAssertNotEqual(opaquePixel, compositedPixel)
  }

  func testConcurrentInitializationsShareCacheDirectorySafely() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let deviceBox = SendableBox(value: device)
    let cacheDir = try makeTempDirectory()
    let group = DispatchGroup()
    let collector = ConcurrentErrorCollector()

    for _ in 0..<4 {
      group.enter()
      DispatchQueue.global(qos: .userInitiated).async {
        defer { group.leave() }
        do {
          let gpu = try ResidentMetalCanvas(
            device: deviceBox.value, width: 16, height: 16, options: .standard, pipelineCacheDirectory: cacheDir
          )
          try gpu.submit([.fill(.destination, 0, 0, 16, 16, [10, 20, 30, 255])])
          _ = try gpu.readback()
        } catch {
          collector.append(error)
        }
      }
    }

    group.wait()
    XCTAssertTrue(collector.errors.isEmpty, "Concurrent archive initialization failed: \(collector.errors)")

    // No temp files should remain, and a subsequent warm init must succeed with 0 misses.
    let contents = try FileManager.default.contentsOfDirectory(atPath: cacheDir.path)
    XCTAssertFalse(contents.contains(where: { $0.hasSuffix(".tmp") }), "Leftover temp files: \(contents)")

    let warm = try ResidentMetalCanvas(
      device: device, width: 16, height: 16, options: .standard, pipelineCacheDirectory: cacheDir
    )
    XCTAssertTrue(warm.pipelineArchiveStats.loadedFromDisk)
    XCTAssertEqual(warm.pipelineArchiveStats.cacheMisses, 0)
  }

  func testInvalidScopeLockSkipsPublicationAndPruningAndFailsOpen() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let baseDir = try makeTempDirectory()
    let externalDir = try makeTempDirectory()

    // Baseline outputs from a healthy cache directory.
    let baselineDir = baseDir.appendingPathComponent("baseline", isDirectory: true)
    let baseline = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: baselineDir
    )
    let expectedStandardPixels = try renderStandardScene(on: baseline)
    let expectedFrostedPixels = try renderFrostedOnlyScene(on: baseline)

    let staleKey = String(repeating: "d", count: 64)
    let staleDigest = String(repeating: "e", count: 64)
    let lockName = MetalPipelineArchive.lockFilename(safeScope: "canvas")

    // Case 1: Symlink at `couchkit-canvas.lock` causes exclusive locking to fail closed;
    // cold init skips publication and pruning while rendering fails open cleanly.
    let symlinkCacheDir = baseDir.appendingPathComponent("symlink-lock", isDirectory: true)
    try FileManager.default.createDirectory(at: symlinkCacheDir, withIntermediateDirectories: true)
    let externalLockTarget = externalDir.appendingPathComponent("external-lock.txt")
    let targetPayload = Data("keep-lock-target".utf8)
    try targetPayload.write(to: externalLockTarget)
    let symlinkLockURL = symlinkCacheDir.appendingPathComponent(lockName)
    try FileManager.default.createSymbolicLink(at: symlinkLockURL, withDestinationURL: externalLockTarget)

    let staleFileInSymlinkDir = symlinkCacheDir.appendingPathComponent(
      "couchkit-canvas-\(staleKey)-render-\(staleDigest).binarchive"
    )
    try Data("stale-archive".utf8).write(to: staleFileInSymlinkDir)

    let symlinkGPU = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: symlinkCacheDir
    )
    let symlinkStats = symlinkGPU.pipelineArchiveStats
    XCTAssertEqual(symlinkStats.serializeSuccessCount, 0)
    XCTAssertGreaterThanOrEqual(symlinkStats.serializeFailureCount, 1)
    XCTAssertEqual(symlinkStats.prunedFileCount, 0)
    XCTAssertTrue(FileManager.default.fileExists(atPath: staleFileInSymlinkDir.path))
    XCTAssertEqual(try Data(contentsOf: externalLockTarget), targetPayload)
    XCTAssertTrue((try? FileManager.default.destinationOfSymbolicLink(atPath: symlinkLockURL.path)) != nil)

    let symlinkDirContents = Set(try FileManager.default.contentsOfDirectory(atPath: symlinkCacheDir.path))
    XCTAssertEqual(symlinkDirContents, [lockName, staleFileInSymlinkDir.lastPathComponent])
    XCTAssertEqual(try renderStandardScene(on: symlinkGPU), expectedStandardPixels)

    // Case 2: Directory at `couchkit-canvas.lock` skips publication and pruning on warm lazy persist
    // without modifying existing files on disk.
    let dirLockCacheDir = baseDir.appendingPathComponent("dir-lock", isDirectory: true)
    let seed = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: dirLockCacheDir
    )
    let seedPointerURL = try XCTUnwrap(seed.pipelineArchiveStats.pointerURL)
    let seedArchiveURL = try XCTUnwrap(seed.pipelineArchiveStats.archiveURL)
    let originalPointerBytes = try Data(contentsOf: seedPointerURL)
    let originalArchiveBytes = try Data(contentsOf: seedArchiveURL)

    let dirLockURL = dirLockCacheDir.appendingPathComponent(lockName, isDirectory: true)
    try FileManager.default.removeItem(at: dirLockURL)
    try FileManager.default.createDirectory(at: dirLockURL, withIntermediateDirectories: true)

    let staleFileInDirLock = dirLockCacheDir.appendingPathComponent(
      "couchkit-canvas-\(staleKey)-render-\(staleDigest).binarchive"
    )
    try Data("stale-archive-2".utf8).write(to: staleFileInDirLock)
    let beforeContents = Set(try FileManager.default.contentsOfDirectory(atPath: dirLockCacheDir.path))

    let warmDirLockGPU = try ResidentMetalCanvas(
      device: device, width: 32, height: 32, options: .standard, pipelineCacheDirectory: dirLockCacheDir
    )
    XCTAssertTrue(warmDirLockGPU.pipelineArchiveStats.loadedFromDisk)
    XCTAssertEqual(try renderFrostedOnlyScene(on: warmDirLockGPU), expectedFrostedPixels)

    let dirLockStats = warmDirLockGPU.pipelineArchiveStats
    XCTAssertEqual(dirLockStats.serializeSuccessCount, 0)
    XCTAssertGreaterThanOrEqual(dirLockStats.serializeFailureCount, 1)
    XCTAssertEqual(dirLockStats.prunedFileCount, 0)
    XCTAssertTrue(FileManager.default.fileExists(atPath: staleFileInDirLock.path))
    XCTAssertEqual(try Data(contentsOf: seedPointerURL), originalPointerBytes)
    XCTAssertEqual(try Data(contentsOf: seedArchiveURL), originalArchiveBytes)
    let afterContents = Set(try FileManager.default.contentsOfDirectory(atPath: dirLockCacheDir.path))
    XCTAssertEqual(afterContents, beforeContents)
  }

  func testScopeWideLockCoordinatesIndependentWritersAcrossDifferentCacheKeys() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let cacheDir = try makeTempDirectory()
    let lockName = MetalPipelineArchive.lockFilename(safeScope: "canvas")
    let lockURL = cacheDir.appendingPathComponent(lockName, isDirectory: false)

    // Prepare Writer B with a different cache key in the same `"canvas"` scope BEFORE
    // acquiring the exclusive lock on this thread (since `init`/`ensureOpen` takes a shared lock).
    let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;
    kernel void noop_kernel(device uint *out [[buffer(0)]], uint gid [[thread_position_in_grid]]) {
      out[gid] = gid;
    }
    """
    let library = try device.makeLibrary(source: shaderSource, options: nil)
    let fn = try XCTUnwrap(library.makeFunction(name: "noop_kernel"))
    let archiveB = MetalPipelineArchive(
      device: device,
      scope: "canvas",
      descriptorTags: ["scope-lock-writer-b"],
      shaderSources: [shaderSource],
      cacheDirectory: cacheDir
    )
    let keyA = String(repeating: "a", count: 64)
    let digestA = String(repeating: "b", count: 64)
    XCTAssertNotEqual(archiveB.stats.cacheKey, keyA)
    let computeDesc = MTLComputePipelineDescriptor()
    computeDesc.computeFunction = fn
    _ = try archiveB.makeComputePipelineState(descriptor: computeDesc)

    // Simulate Writer A holding the scope-wide exclusive flock on `couchkit-canvas.lock`
    // for a different cache key while writing a temp file and newly published generation.
    let activeTempA = cacheDir.appendingPathComponent(
      "couchkit-canvas-\(keyA)-render.\(UUID().uuidString).tmp"
    )
    let publishedGenA = cacheDir.appendingPathComponent(
      "couchkit-canvas-\(keyA)-render-\(digestA).binarchive"
    )
    try Data("writer-a-temp".utf8).write(to: activeTempA)
    try Data("writer-a-gen".utf8).write(to: publishedGenA)

    let writerDone = DispatchSemaphore(value: 0)
    var writerDispatched = false
    var writerCompleted = false
    defer {
      if writerDispatched && !writerCompleted {
        _ = writerDone.wait(timeout: .now() + .seconds(10))
      }
    }

    let holderFD: Int32 = lockURL.withUnsafeFileSystemRepresentation { path in
      guard let path else { return -1 }
      return Darwin.open(path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o644)
    }
    XCTAssertGreaterThanOrEqual(holderFD, 0)
    var holderReleased = false
    defer {
      if !holderReleased && holderFD >= 0 {
        _ = flock(holderFD, LOCK_UN)
        Darwin.close(holderFD)
      }
    }
    XCTAssertEqual(flock(holderFD, LOCK_EX), 0)

    // Confirm an independent fd sees LOCK_EX contention immediately.
    let probeFD: Int32 = lockURL.withUnsafeFileSystemRepresentation { path in
      guard let path else { return -1 }
      return Darwin.open(path, O_RDWR | O_NOFOLLOW, 0o644)
    }
    XCTAssertGreaterThanOrEqual(probeFD, 0)
    defer { if probeFD >= 0 { Darwin.close(probeFD) } }
    XCTAssertEqual(flock(probeFD, LOCK_EX | LOCK_NB), -1)
    XCTAssertEqual(errno, EWOULDBLOCK)

    let writerStarted = DispatchSemaphore(value: 0)
    let persistResult = LockedBox(false)

    writerDispatched = true
    DispatchQueue.global(qos: .userInitiated).async {
      writerStarted.signal()
      persistResult.value = archiveB.persistIfNeeded()
      writerDone.signal()
    }

    XCTAssertEqual(
      writerStarted.wait(timeout: .now() + .seconds(5)),
      .success,
      "Writer B should start before asserting lock contention"
    )

    // While Writer A holds the scope-wide lock, Writer B must block and must NOT prune
    // Writer A's active temp file or newly published generation.
    let premature = writerDone.wait(timeout: .now() + .milliseconds(150))
    XCTAssertEqual(premature, .timedOut, "Writer B should block on scope-wide lock while Writer A holds it")
    XCTAssertTrue(FileManager.default.fileExists(atPath: activeTempA.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: publishedGenA.path))

    // Writer A finishes and releases the scope lock.
    try FileManager.default.removeItem(at: activeTempA)
    XCTAssertEqual(flock(holderFD, LOCK_UN), 0)
    Darwin.close(holderFD)
    holderReleased = true

    // Now Writer B acquires the scope lock, publishes its own key, prunes key A's stale generation,
    // and preserves the scope lock file itself.
    let completed = writerDone.wait(timeout: .now() + .seconds(10))
    writerCompleted = (completed == .success)
    XCTAssertEqual(completed, .success)
    XCTAssertTrue(persistResult.value)
    XCTAssertEqual(archiveB.stats.serializeSuccessCount, 1)
    XCTAssertFalse(FileManager.default.fileExists(atPath: publishedGenA.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: lockURL.path))
    let pointerB = try XCTUnwrap(archiveB.stats.computePointerURL)
    XCTAssertTrue(FileManager.default.fileExists(atPath: pointerB.path))
  }

  func testMergeFailureRetainsPendingDescriptorsAndRecoversOnRetry() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let cacheDir = try makeTempDirectory()

    let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;
    struct MergeVertexOut {
      float4 position [[position]];
    };
    vertex MergeVertexOut merge_vert(uint vid [[vertex_id]]) {
      MergeVertexOut out;
      float2 pos = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
      out.position = float4(pos, 0.0, 1.0);
      return out;
    }
    fragment half4 merge_frag_a(MergeVertexOut in [[stage_in]]) { return half4(1.0h, 0.0h, 0.0h, 1.0h); }
    fragment half4 merge_frag_b(MergeVertexOut in [[stage_in]]) { return half4(0.0h, 1.0h, 0.0h, 1.0h); }
    fragment half4 merge_frag_c(MergeVertexOut in [[stage_in]]) { return half4(0.0h, 0.0h, 1.0h, 1.0h); }
    fragment half4 merge_frag_d(MergeVertexOut in [[stage_in]]) { return half4(1.0h, 1.0h, 0.0h, 1.0h); }
    kernel void merge_kern_a(device uint *out [[buffer(0)]], uint gid [[thread_position_in_grid]]) { out[gid] = gid + 1; }
    kernel void merge_kern_b(device uint *out [[buffer(0)]], uint gid [[thread_position_in_grid]]) { out[gid] = gid + 2; }
    kernel void merge_kern_c(device uint *out [[buffer(0)]], uint gid [[thread_position_in_grid]]) { out[gid] = gid + 3; }
    """
    let library = try device.makeLibrary(source: shaderSource, options: nil)
    let vertFn = try XCTUnwrap(library.makeFunction(name: "merge_vert"))

    func makeRenderDescriptor(fragmentName: String) throws -> MTLRenderPipelineDescriptor {
      let desc = MTLRenderPipelineDescriptor()
      desc.vertexFunction = vertFn
      desc.fragmentFunction = try XCTUnwrap(library.makeFunction(name: fragmentName))
      desc.colorAttachments[0].pixelFormat = .bgra8Unorm
      return desc
    }

    func makeComputeDescriptor(kernelName: String) throws -> MTLComputePipelineDescriptor {
      let desc = MTLComputePipelineDescriptor()
      desc.computeFunction = try XCTUnwrap(library.makeFunction(name: kernelName))
      return desc
    }

    let tags = ["merge-failure-test"]
    let sources = [shaderSource]

    // 1. Seed G0 with `merge_frag_a` and `merge_kern_a`.
    let seed = MetalPipelineArchive(
      device: device, scope: "canvas", descriptorTags: tags, shaderSources: sources, cacheDirectory: cacheDir
    )
    _ = try seed.makeRenderPipelineState(descriptor: try makeRenderDescriptor(fragmentName: "merge_frag_a"))
    _ = try seed.makeComputePipelineState(descriptor: try makeComputeDescriptor(kernelName: "merge_kern_a"))
    XCTAssertTrue(seed.persistIfNeeded())

    // Open two concurrent instances on G0 (including initializing both compute lanes on G0).
    let writerA = MetalPipelineArchive(
      device: device, scope: "canvas", descriptorTags: tags, shaderSources: sources, cacheDirectory: cacheDir
    )
    let writerB = MetalPipelineArchive(
      device: device, scope: "canvas", descriptorTags: tags, shaderSources: sources, cacheDirectory: cacheDir
    )
    XCTAssertTrue(writerA.stats.loadedFromDisk)
    XCTAssertTrue(writerB.stats.loadedFromDisk)
    _ = try writerA.makeComputePipelineState(descriptor: try makeComputeDescriptor(kernelName: "merge_kern_a"))
    _ = try writerB.makeComputePipelineState(descriptor: try makeComputeDescriptor(kernelName: "merge_kern_a"))

    // Writer A publishes G1 containing `merge_frag_a` + `merge_frag_b` (and `merge_kern_a` + `merge_kern_b`).
    _ = try writerA.makeRenderPipelineState(descriptor: try makeRenderDescriptor(fragmentName: "merge_frag_b"))
    _ = try writerA.makeComputePipelineState(descriptor: try makeComputeDescriptor(kernelName: "merge_kern_b"))
    XCTAssertTrue(writerA.persistIfNeeded())
    let renderPointerURL = try XCTUnwrap(writerA.stats.pointerURL)
    let computePointerURL = try XCTUnwrap(writerA.stats.computePointerURL)
    let renderG1Pointer = try Data(contentsOf: renderPointerURL)
    let computeG1Pointer = try Data(contentsOf: computePointerURL)

    // Writer B compiles `merge_frag_c`; force merge addition to fail on attempt 0 (`!addedAny` path).
    _ = try writerB.makeRenderPipelineState(descriptor: try makeRenderDescriptor(fragmentName: "merge_frag_c"))
    XCTAssertEqual(writerB.pendingRenderDescriptorCount, 1)
    XCTAssertTrue(writerB.isRenderLaneDirty)

    writerB.setMergeAddFilterForTesting { _ in false }
    XCTAssertFalse(writerB.persistIfNeeded())
    XCTAssertEqual(writerB.stats.serializeSuccessCount, 0)
    XCTAssertEqual(writerB.stats.serializeFailureCount, 1)
    XCTAssertEqual(writerB.pendingRenderDescriptorCount, 1, "Failed merge must retain pending render descriptors")
    XCTAssertTrue(writerB.isRenderLaneDirty, "Failed merge must keep render lane dirty")
    XCTAssertEqual(try Data(contentsOf: renderPointerURL), renderG1Pointer, "Failed merge must not overwrite pointer")

    // Add a second pending render descriptor (`merge_frag_d`); fail on attempt 1 (partial merge path).
    _ = try writerB.makeRenderPipelineState(descriptor: try makeRenderDescriptor(fragmentName: "merge_frag_d"))
    XCTAssertEqual(writerB.pendingRenderDescriptorCount, 2)

    writerB.setMergeAddFilterForTesting { attemptIndex in attemptIndex == 0 }
    XCTAssertFalse(writerB.persistIfNeeded())
    XCTAssertEqual(writerB.stats.serializeSuccessCount, 0)
    XCTAssertEqual(writerB.stats.serializeFailureCount, 2)
    XCTAssertEqual(writerB.pendingRenderDescriptorCount, 2, "Partial merge failure must retain all pending descriptors")
    XCTAssertTrue(writerB.isRenderLaneDirty)
    XCTAssertEqual(try Data(contentsOf: renderPointerURL), renderG1Pointer, "Partial merge must not publish incomplete archive")

    // Compute lane: compile `merge_kern_c` and force merge failure.
    _ = try writerB.makeComputePipelineState(descriptor: try makeComputeDescriptor(kernelName: "merge_kern_c"))
    XCTAssertEqual(writerB.pendingComputeDescriptorCount, 1)
    XCTAssertTrue(writerB.isComputeLaneDirty)

    writerB.setMergeAddFilterForTesting { _ in false }
    XCTAssertFalse(writerB.persistIfNeeded())
    XCTAssertEqual(writerB.pendingRenderDescriptorCount, 2)
    XCTAssertEqual(writerB.pendingComputeDescriptorCount, 1, "Failed compute merge must retain pending compute descriptors")
    XCTAssertTrue(writerB.isComputeLaneDirty)
    XCTAssertEqual(try Data(contentsOf: computePointerURL), computeG1Pointer)

    // Clear the failure filter and retry: both lanes must now merge and publish cleanly.
    writerB.setMergeAddFilterForTesting(nil)
    XCTAssertTrue(writerB.persistIfNeeded())
    XCTAssertEqual(writerB.stats.serializeSuccessCount, 1)
    XCTAssertEqual(writerB.pendingRenderDescriptorCount, 0)
    XCTAssertEqual(writerB.pendingComputeDescriptorCount, 0)
    XCTAssertFalse(writerB.isRenderLaneDirty)
    XCTAssertFalse(writerB.isComputeLaneDirty)

    // Fresh instance must hit all 4 render pipelines and all 3 compute pipelines with 0 misses.
    let verified = MetalPipelineArchive(
      device: device, scope: "canvas", descriptorTags: tags, shaderSources: sources, cacheDirectory: cacheDir
    )
    XCTAssertTrue(verified.stats.loadedFromDisk)
    for frag in ["merge_frag_a", "merge_frag_b", "merge_frag_c", "merge_frag_d"] {
      _ = try verified.makeRenderPipelineState(descriptor: try makeRenderDescriptor(fragmentName: frag))
    }
    for kern in ["merge_kern_a", "merge_kern_b", "merge_kern_c"] {
      _ = try verified.makeComputePipelineState(descriptor: try makeComputeDescriptor(kernelName: kern))
    }
    XCTAssertEqual(verified.stats.cacheHits, 7)
    XCTAssertEqual(verified.stats.cacheMisses, 0)
  }

  func testSupportsBinaryArchivesGPUFamilyMatrix() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    XCTAssertEqual(
      MetalPipelineArchive.supportsBinaryArchives(on: device),
      device.supportsFamily(.apple3) || device.supportsFamily(.mac2)
    )

    // Apple TV HD (A8) supports Apple GPU Family 1 and 2 only -> must disable MTLBinaryArchive.
    let a8Families: Set<MTLGPUFamily> = [.apple1, .apple2]
    XCTAssertFalse(MetalPipelineArchive.supportsBinaryArchives { a8Families.contains($0) })

    // Unsupported / common-only families -> disabled.
    XCTAssertFalse(MetalPipelineArchive.supportsBinaryArchives { _ in false })
    let commonOnly: Set<MTLGPUFamily> = [.common1, .common2, .common3]
    XCTAssertFalse(MetalPipelineArchive.supportsBinaryArchives { commonOnly.contains($0) })

    // Apple GPU Family 3+ (A9, A10X, A12, A15, Apple Silicon) -> supported.
    let a9Families: Set<MTLGPUFamily> = [.apple1, .apple2, .apple3]
    XCTAssertTrue(MetalPipelineArchive.supportsBinaryArchives { a9Families.contains($0) })
    let a10xFamilies: Set<MTLGPUFamily> = [.apple1, .apple2, .apple3, .apple4]
    XCTAssertTrue(MetalPipelineArchive.supportsBinaryArchives { a10xFamilies.contains($0) })

    // Mac GPU Family 2 (Intel Mac / Apple Paravirtual GPU on macOS CI) -> supported.
    XCTAssertTrue(MetalPipelineArchive.supportsBinaryArchives { $0 == .mac2 })

    // Override is strictly disable-only: passing `true` can never force-enable on unsupported hardware.
    XCTAssertFalse(MetalPipelineArchive.resolveBinaryArchivesSupport(deviceSupported: false, override: nil))
    XCTAssertFalse(MetalPipelineArchive.resolveBinaryArchivesSupport(deviceSupported: false, override: false))
    XCTAssertFalse(MetalPipelineArchive.resolveBinaryArchivesSupport(deviceSupported: false, override: true))
    XCTAssertTrue(MetalPipelineArchive.resolveBinaryArchivesSupport(deviceSupported: true, override: nil))
    XCTAssertTrue(MetalPipelineArchive.resolveBinaryArchivesSupport(deviceSupported: true, override: true))
    XCTAssertFalse(MetalPipelineArchive.resolveBinaryArchivesSupport(deviceSupported: true, override: false))
  }

  func testUnsupportedDeviceSkipsBinaryArchiveAndCompilesDirectly() throws {
    let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
    let baseDir = try makeTempDirectory()

    let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;
    struct SimpleVertexOut {
      float4 position [[position]];
    };
    vertex SimpleVertexOut simple_vert(uint vid [[vertex_id]]) {
      SimpleVertexOut out;
      float2 pos = float2((vid & 1) ? 1.0 : -1.0, (vid & 2) ? 1.0 : -1.0);
      out.position = float4(pos, 0.0, 1.0);
      return out;
    }
    fragment float4 simple_frag(SimpleVertexOut in [[stage_in]]) {
      return float4(0.0, 1.0, 0.0, 1.0);
    }
    kernel void simple_kern(device uint *out [[buffer(0)]], uint gid [[thread_position_in_grid]]) {
      out[gid] = gid + 42;
    }
    """
    let library = try device.makeLibrary(source: shaderSource, options: nil)
    let vertFn = try XCTUnwrap(library.makeFunction(name: "simple_vert"))
    let fragFn = try XCTUnwrap(library.makeFunction(name: "simple_frag"))
    let kernFn = try XCTUnwrap(library.makeFunction(name: "simple_kern"))

    func makeRenderDescriptor() -> MTLRenderPipelineDescriptor {
      let desc = MTLRenderPipelineDescriptor()
      desc.vertexFunction = vertFn
      desc.fragmentFunction = fragFn
      desc.colorAttachments[0].pixelFormat = .bgra8Unorm
      return desc
    }

    func makeComputeDescriptor() -> MTLComputePipelineDescriptor {
      let desc = MTLComputePipelineDescriptor()
      desc.computeFunction = kernFn
      return desc
    }

    // 1. Non-existent cache directory: neither directory nor lock/archive files may be created.
    let uncreatedDir = baseDir.appendingPathComponent("should-not-exist", isDirectory: true)
    let unsupported = MetalPipelineArchive(
      device: device,
      scope: "canvas",
      descriptorTags: ["a8-unsupported-test"],
      shaderSources: [shaderSource],
      cacheDirectory: uncreatedDir,
      binaryArchivesSupported: false
    )

    let renderDesc = makeRenderDescriptor()
    let computeDesc = makeComputeDescriptor()
    if MetalPipelineArchive.supportsBinaryArchives(on: device),
       let dummyArchive = try? device.makeBinaryArchive(descriptor: MTLBinaryArchiveDescriptor()) {
      // Even if a caller pre-populated `binaryArchives`, the unsupported path must clear it.
      renderDesc.binaryArchives = [dummyArchive]
      computeDesc.binaryArchives = [dummyArchive]
    }

    let renderPipeline = try unsupported.makeRenderPipelineState(descriptor: renderDesc)
    let computePipeline = try unsupported.makeComputePipelineState(descriptor: computeDesc)
    XCTAssertNil(renderDesc.binaryArchives)
    XCTAssertNil(computeDesc.binaryArchives)
    XCTAssertFalse(unsupported.persistIfNeeded())

    let stats = unsupported.stats
    XCTAssertFalse(stats.binaryArchivesSupported)
    XCTAssertFalse(stats.loadedFromDisk)
    XCTAssertFalse(stats.repairedCorruptArchive)
    XCTAssertNil(stats.archiveURL)
    XCTAssertNil(stats.computeArchiveURL)
    XCTAssertNil(stats.pointerURL)
    XCTAssertNil(stats.computePointerURL)
    XCTAssertEqual(stats.cacheHits, 0)
    XCTAssertEqual(stats.cacheMisses, 0)
    XCTAssertEqual(stats.archivedPipelines, 0)
    XCTAssertEqual(stats.serializeSuccessCount, 0)
    XCTAssertEqual(stats.serializeFailureCount, 0)
    XCTAssertEqual(stats.prunedFileCount, 0)
    XCTAssertEqual(unsupported.pendingRenderDescriptorCount, 0)
    XCTAssertEqual(unsupported.pendingComputeDescriptorCount, 0)
    XCTAssertFalse(unsupported.isRenderLaneDirty)
    XCTAssertFalse(unsupported.isComputeLaneDirty)
    XCTAssertFalse(FileManager.default.fileExists(atPath: uncreatedDir.path))

    // Verify the directly-compiled render and compute pipelines execute cleanly on the GPU.
    let queue = try XCTUnwrap(device.makeCommandQueue())
    let texDesc = MTLTextureDescriptor.texture2DDescriptor(
      pixelFormat: .bgra8Unorm, width: 4, height: 4, mipmapped: false
    )
    texDesc.usage = [.renderTarget]
    texDesc.storageMode = .private
    let target = try XCTUnwrap(device.makeTexture(descriptor: texDesc))
    let readbackBytesPerRow = 4 * 4
    let readbackBuffer = try XCTUnwrap(
      device.makeBuffer(length: readbackBytesPerRow * 4, options: .storageModeShared)
    )
    let outBuffer = try XCTUnwrap(device.makeBuffer(length: 4 * MemoryLayout<UInt32>.stride, options: .storageModeShared))

    let cmd = try XCTUnwrap(queue.makeCommandBuffer())
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = target
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)
    pass.colorAttachments[0].storeAction = .store
    let renderEnc = try XCTUnwrap(cmd.makeRenderCommandEncoder(descriptor: pass))
    renderEnc.setRenderPipelineState(renderPipeline)
    renderEnc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    renderEnc.endEncoding()

    let blitEnc = try XCTUnwrap(cmd.makeBlitCommandEncoder())
    blitEnc.copy(
      from: target,
      sourceSlice: 0,
      sourceLevel: 0,
      sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
      sourceSize: MTLSize(width: 4, height: 4, depth: 1),
      to: readbackBuffer,
      destinationOffset: 0,
      destinationBytesPerRow: readbackBytesPerRow,
      destinationBytesPerImage: readbackBytesPerRow * 4
    )
    blitEnc.endEncoding()

    let computeEnc = try XCTUnwrap(cmd.makeComputeCommandEncoder())
    computeEnc.setComputePipelineState(computePipeline)
    computeEnc.setBuffer(outBuffer, offset: 0, index: 0)
    computeEnc.dispatchThreadgroups(
      MTLSize(width: 1, height: 1, depth: 1),
      threadsPerThreadgroup: MTLSize(width: 4, height: 1, depth: 1)
    )
    computeEnc.endEncoding()

    cmd.commit()
    cmd.waitUntilCompleted()
    XCTAssertEqual(cmd.status, .completed)
    XCTAssertNil(cmd.error)

    let readbackPtr = readbackBuffer.contents().bindMemory(to: UInt8.self, capacity: readbackBytesPerRow * 4)
    let pixelOffset = (1 * 4 + 1) * 4
    let pixel = [
      readbackPtr[pixelOffset],
      readbackPtr[pixelOffset + 1],
      readbackPtr[pixelOffset + 2],
      readbackPtr[pixelOffset + 3],
    ]
    XCTAssertEqual(pixel, [0, 255, 0, 255])

    let ptr = outBuffer.contents().bindMemory(to: UInt32.self, capacity: 4)
    XCTAssertEqual([ptr[0], ptr[1], ptr[2], ptr[3]], [42, 43, 44, 45])

    // 2. Pre-seeded valid archive directory (only on devices that support binary archives):
    // unsupported mode must neither load nor modify files.
    if MetalPipelineArchive.supportsBinaryArchives(on: device) {
      let seededDir = baseDir.appendingPathComponent("seeded", isDirectory: true)
      let seeded = MetalPipelineArchive(
        device: device,
        scope: "canvas",
        descriptorTags: ["a8-unsupported-test"],
        shaderSources: [shaderSource],
        cacheDirectory: seededDir,
        binaryArchivesSupported: true
      )
      _ = try seeded.makeRenderPipelineState(descriptor: makeRenderDescriptor())
      _ = try seeded.makeComputePipelineState(descriptor: makeComputeDescriptor())
      XCTAssertTrue(seeded.persistIfNeeded())
      XCTAssertTrue(seeded.stats.binaryArchivesSupported)
      let seededContentsBefore = Set(try FileManager.default.contentsOfDirectory(atPath: seededDir.path))

      let unsupportedOnSeeded = MetalPipelineArchive(
        device: device,
        scope: "canvas",
        descriptorTags: ["a8-unsupported-test"],
        shaderSources: [shaderSource],
        cacheDirectory: seededDir,
        binaryArchivesSupported: false
      )
      _ = try unsupportedOnSeeded.makeRenderPipelineState(descriptor: makeRenderDescriptor())
      _ = try unsupportedOnSeeded.makeComputePipelineState(descriptor: makeComputeDescriptor())
      XCTAssertFalse(unsupportedOnSeeded.persistIfNeeded())
      XCTAssertFalse(unsupportedOnSeeded.stats.binaryArchivesSupported)
      XCTAssertFalse(unsupportedOnSeeded.stats.loadedFromDisk)
      XCTAssertEqual(unsupportedOnSeeded.stats.cacheHits, 0)
      XCTAssertEqual(unsupportedOnSeeded.stats.cacheMisses, 0)
      XCTAssertEqual(unsupportedOnSeeded.stats.archivedPipelines, 0)
      XCTAssertEqual(unsupportedOnSeeded.stats.serializeSuccessCount, 0)
      XCTAssertEqual(unsupportedOnSeeded.stats.serializeFailureCount, 0)
      XCTAssertEqual(
        Set(try FileManager.default.contentsOfDirectory(atPath: seededDir.path)),
        seededContentsBefore
      )
    }

    // 3. Pre-existing FIFO at `.current`: unsupported mode must never open, delete, or replace it.
    let fifoDir = baseDir.appendingPathComponent("fifo", isDirectory: true)
    try FileManager.default.createDirectory(at: fifoDir, withIntermediateDirectories: true)
    let fifoPointerURL = fifoDir.appendingPathComponent(
      "couchkit-canvas-\(unsupported.stats.cacheKey)-render.current",
      isDirectory: false
    )
    let mkfifoStatus = fifoPointerURL.withUnsafeFileSystemRepresentation { path -> Int32 in
      guard let path else { return -1 }
      return Darwin.mkfifo(path, 0o644)
    }
    XCTAssertEqual(mkfifoStatus, 0)

    let unsupportedOnFifo = MetalPipelineArchive(
      device: device,
      scope: "canvas",
      descriptorTags: ["a8-unsupported-test"],
      shaderSources: [shaderSource],
      cacheDirectory: fifoDir,
      binaryArchivesSupported: false
    )
    _ = try unsupportedOnFifo.makeRenderPipelineState(descriptor: makeRenderDescriptor())
    XCTAssertFalse(unsupportedOnFifo.persistIfNeeded())
    XCTAssertFalse(unsupportedOnFifo.stats.repairedCorruptArchive)
    XCTAssertEqual(unsupportedOnFifo.stats.serializeFailureCount, 0)
    let fifoStillIntact: Bool = fifoPointerURL.withUnsafeFileSystemRepresentation { path in
      guard let path else { return false }
      var st = stat()
      guard Darwin.lstat(path, &st) == 0 else { return false }
      return (st.st_mode & S_IFMT) == S_IFIFO
    }
    XCTAssertTrue(fifoStillIntact, "Unsupported mode must leave existing FIFO intact on disk")
  }
}
