import CryptoKit
import Darwin
import Foundation
import Metal

/// Persistent on-device `MTLBinaryArchive` cache for compiled Metal render and compute pipelines.
///
/// Cache keys hash the explicit schema version, archive scope, Metal device name, OS version string,
/// descriptor-level format/capability tags, and full shader source strings. Render and compute
/// pipelines are stored in separate lanes because Metal's archiver rejects appending render
/// pipelines to a disk-loaded archive that also contains compute pipelines.
///
/// Published archives are content-addressed immutable generation files referenced by a single
/// atomically renamed `.current` pointer file. Every archive failure (unsupported device, corrupt
/// or symlinked file, read-only or invalid directory, serialization error) fails open so runtime
/// pipeline compilation always succeeds without trapping.
final class MetalPipelineArchive: @unchecked Sendable {
  static let schemaVersion = "couchkit-metal-pipeline-archive-v1"
  private static let maxPointerBytes = 128
  private static let maxArchiveBytes = 64 * 1024 * 1024
  private static let hashChunkSize = 64 * 1024

  static var defaultCacheDirectory: URL? {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
      .appendingPathComponent("CouchKit", isDirectory: true)
      .appendingPathComponent("MetalPipelines", isDirectory: true)
  }

  static var defaultPresenterCacheDirectory: URL? {
    defaultCacheDirectory?.appendingPathComponent("Presenter", isDirectory: true)
  }

  struct Stats: Sendable, Equatable {
    let cacheKey: String
    let binaryArchivesSupported: Bool
    let archiveURL: URL?
    let computeArchiveURL: URL?
    let pointerURL: URL?
    let computePointerURL: URL?
    let loadedFromDisk: Bool
    let repairedCorruptArchive: Bool
    let cacheHits: Int
    let cacheMisses: Int
    let archivedPipelines: Int
    let serializeSuccessCount: Int
    let serializeFailureCount: Int
    let prunedFileCount: Int
  }

  private enum LaneKind: String {
    case render
    case compute
  }

  private enum PendingDescriptor {
    case render(MTLRenderPipelineDescriptor)
    case compute(MTLComputePipelineDescriptor)
  }

  private enum OpenFileResult {
    case opened(fd: Int32, size: Int64)
    case missing
    case invalid
  }

  private enum PointerReadResult {
    case missing
    case valid(String)
    case corrupt
  }

  private enum HashFileResult {
    case missing
    case invalid
    case hashed(String)
  }

  private enum LoadOutcome {
    case missing
    case loaded(archive: MTLBinaryArchive, digest: String, url: URL)
    case corrupt
  }

  private enum PersistOutcome {
    case persisted
    case adoptedExisting
    case failed
  }

  private enum ManagedFile {
    case generation(key: String, lane: LaneKind, digest: String)
    case pointer(key: String, lane: LaneKind)
    case temp(key: String, lane: LaneKind)
  }

  private struct Lane {
    let kind: LaneKind
    let safeScope: String
    let cacheKey: String
    let pointerURL: URL?

    var archive: MTLBinaryArchive?
    var activeGenerationDigest: String?
    var activeGenerationURL: URL?
    var pendingDescriptors: [PendingDescriptor] = []
    var initialized = false
    var loadedFromDisk = false
    var canProbeArchive = false
    var repairedCorruptArchive = false
    var dirty = false

    init(kind: LaneKind, safeScope: String, cacheKey: String, directory: URL?) {
      self.kind = kind
      self.safeScope = safeScope
      self.cacheKey = cacheKey
      if let directory {
        let filename = MetalPipelineArchive.pointerFilename(
          safeScope: safeScope,
          cacheKey: cacheKey,
          lane: kind
        )
        self.pointerURL = directory.appendingPathComponent(filename, isDirectory: false)
      } else {
        self.pointerURL = nil
      }
    }

    mutating func ensureOpen(device: MTLDevice, in directory: URL?, lockURL: URL?) {
      guard !initialized else { return }
      initialized = true
      guard let directory, pointerURL != nil else { return }

      let outcome: LoadOutcome
      if let lockURL {
        outcome = MetalPipelineArchive.withAdvisorySharedFileLock(at: lockURL) {
          MetalPipelineArchive.openLatestVerifiedArchive(
            device: device,
            directory: directory,
            safeScope: safeScope,
            cacheKey: cacheKey,
            lane: kind
          )
        }
      } else {
        outcome = MetalPipelineArchive.openLatestVerifiedArchive(
          device: device,
          directory: directory,
          safeScope: safeScope,
          cacheKey: cacheKey,
          lane: kind
        )
      }

      switch outcome {
      case .loaded(let loadedArchive, let digest, let url):
        archive = loadedArchive
        activeGenerationDigest = digest
        activeGenerationURL = url
        loadedFromDisk = true
        canProbeArchive = true
        repairedCorruptArchive = false
      case .corrupt:
        let freshDescriptor = MTLBinaryArchiveDescriptor()
        archive = try? device.makeBinaryArchive(descriptor: freshDescriptor)
        activeGenerationDigest = nil
        activeGenerationURL = nil
        loadedFromDisk = false
        canProbeArchive = false
        repairedCorruptArchive = true
      case .missing:
        let freshDescriptor = MTLBinaryArchiveDescriptor()
        archive = try? device.makeBinaryArchive(descriptor: freshDescriptor)
        activeGenerationDigest = nil
        activeGenerationURL = nil
        loadedFromDisk = false
        canProbeArchive = false
        repairedCorruptArchive = false
      }
    }

    /// Serializes and publishes this lane under the caller's process-local and advisory file locks.
    mutating func persistLocked(
      device: MTLDevice,
      in directory: URL,
      activeTempFilenames: inout Set<String>,
      mergeAddFilter: MergeAddFilter? = nil
    ) -> PersistOutcome {
      guard dirty, let currentArchive = archive, let pointerURL else {
        return .adoptedExisting
      }

      var archiveToSerialize = currentArchive
      var mergedFromDisk = false

      // Re-check the current on-disk generation inside the writer lock so concurrent or
      // multi-instance writers merge newly compiled pipelines instead of overwriting each other.
      if !pendingDescriptors.isEmpty {
        let onDisk = MetalPipelineArchive.openLatestVerifiedArchive(
          device: device,
          directory: directory,
          safeScope: safeScope,
          cacheKey: cacheKey,
          lane: kind
        )
        if case .loaded(let latestArchive, let latestDigest, let latestURL) = onDisk,
           latestDigest != activeGenerationDigest {
          var addedAny = false
          var addAttemptIndex = 0
          for descriptor in pendingDescriptors {
            if MetalPipelineArchive.containsPipeline(
              device: device,
              archive: latestArchive,
              descriptor: descriptor
            ) {
              continue
            }
            let allowAdd = mergeAddFilter?(addAttemptIndex) ?? true
            addAttemptIndex += 1
            guard allowAdd,
                  MetalPipelineArchive.addPipeline(to: latestArchive, descriptor: descriptor) else {
              return .failed
            }
            addedAny = true
          }
          if !addedAny {
            archive = latestArchive
            canProbeArchive = true
            activeGenerationDigest = latestDigest
            activeGenerationURL = latestURL
            pendingDescriptors.removeAll()
            dirty = false
            return .adoptedExisting
          }
          archiveToSerialize = latestArchive
          mergedFromDisk = true
        }
      }

      let token = UUID().uuidString
      let tempArchiveName = MetalPipelineArchive.tempArchiveFilename(
        safeScope: safeScope,
        cacheKey: cacheKey,
        lane: kind,
        token: token
      )
      let tempPointerName = MetalPipelineArchive.tempPointerFilename(
        safeScope: safeScope,
        cacheKey: cacheKey,
        lane: kind,
        token: token
      )
      let tempArchiveURL = directory.appendingPathComponent(tempArchiveName, isDirectory: false)
      let tempPointerURL = directory.appendingPathComponent(tempPointerName, isDirectory: false)

      activeTempFilenames.insert(tempArchiveName)
      activeTempFilenames.insert(tempPointerName)
      defer {
        activeTempFilenames.remove(tempArchiveName)
        activeTempFilenames.remove(tempPointerName)
      }

      do {
        try archiveToSerialize.serialize(to: tempArchiveURL)
      } catch {
        MetalPipelineArchive.unlinkFile(at: tempArchiveURL)
        return .failed
      }

      let digestHex: String
      switch MetalPipelineArchive.hashRegularFile(at: tempArchiveURL, maxBytes: MetalPipelineArchive.maxArchiveBytes) {
      case .hashed(let hex):
        digestHex = hex
      case .missing, .invalid:
        MetalPipelineArchive.unlinkFile(at: tempArchiveURL)
        return .failed
      }

      let generationName = MetalPipelineArchive.generationFilename(
        safeScope: safeScope,
        cacheKey: cacheKey,
        lane: kind,
        digest: digestHex
      )
      let generationURL = directory.appendingPathComponent(generationName, isDirectory: false)

      guard MetalPipelineArchive.atomicReplace(tempURL: tempArchiveURL, destinationURL: generationURL) else {
        MetalPipelineArchive.unlinkFile(at: tempArchiveURL)
        return .failed
      }

      let pointerPayload = Data("\(digestHex)\n".utf8)
      guard MetalPipelineArchive.writeRegularTempFile(at: tempPointerURL, contents: pointerPayload) else {
        MetalPipelineArchive.unlinkFile(at: tempPointerURL)
        return .failed
      }

      guard MetalPipelineArchive.atomicReplace(tempURL: tempPointerURL, destinationURL: pointerURL) else {
        MetalPipelineArchive.unlinkFile(at: tempPointerURL)
        return .failed
      }

      if mergedFromDisk {
        archive = archiveToSerialize
        canProbeArchive = true
      }
      activeGenerationDigest = digestHex
      activeGenerationURL = generationURL
      pendingDescriptors.removeAll()
      dirty = false
      return .persisted
    }
  }

  typealias MergeAddFilter = @Sendable (_ attemptIndex: Int) -> Bool

  private let device: MTLDevice
  private let binaryArchivesSupported: Bool
  // Metal's binary archive serialization (`MTLBinaryArchive.serialize(to:)`) is not safe to invoke
  // concurrently across instances in the same process; serialize all archive I/O and mutations here.
  private static let archiveLock = NSLock()
  private let cacheDirectory: URL?
  private let safeScope: String
  private let cacheKey: String
  private let lockURL: URL?

  /// Returns whether `device` supports `MTLBinaryArchive` runtime pipeline caching.
  ///
  /// Apple's Metal Feature Set Tables require Apple GPU Family 3 (A9+) or Mac GPU Family 2.
  /// Older GPUs such as Apple TV HD (A8, `.apple2`) expose `MTLBinaryArchive` at the API level
  /// but permanently deadlock inside `addRenderPipelineFunctions(descriptor:)`.
  static func supportsBinaryArchives(on device: MTLDevice) -> Bool {
    supportsBinaryArchives(supportsFamily: device.supportsFamily)
  }

  static func supportsBinaryArchives(supportsFamily: (MTLGPUFamily) -> Bool) -> Bool {
    supportsFamily(.apple3) || supportsFamily(.mac2)
  }

  /// Resolves final binary-archive enablement. Any explicit override is disable-only so no caller
  /// or test can force-enable `MTLBinaryArchive` on unsupported hardware (e.g. Apple TV HD A8).
  static func resolveBinaryArchivesSupport(
    deviceSupported: Bool,
    override: Bool? = nil
  ) -> Bool {
    deviceSupported && (override ?? true)
  }

  private var renderLane: Lane
  private var computeLane: Lane
  private var cacheHits = 0
  private var cacheMisses = 0
  private var archivedPipelines = 0
  private var serializeSuccessCount = 0
  private var serializeFailureCount = 0
  private var prunedFileCount = 0
  private var mergeAddFilterForTesting: MergeAddFilter?

  static func computeCacheKey(
    schemaVersion: String = MetalPipelineArchive.schemaVersion,
    scope: String,
    deviceName: String,
    osVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
    descriptorTags: [String],
    shaderSources: [String]
  ) -> String {
    var hasher = SHA256()
    func feed(_ value: String) {
      let utf8 = Array(value.utf8)
      let prefix = "\(utf8.count):"
      hasher.update(data: Data(prefix.utf8))
      hasher.update(data: Data(utf8))
      hasher.update(data: Data([0]))
    }

    feed(schemaVersion)
    feed(scope)
    feed(deviceName)
    feed(osVersion)
    feed("tags:\(descriptorTags.count)")
    for tag in descriptorTags {
      feed(tag)
    }
    feed("shaders:\(shaderSources.count)")
    for source in shaderSources {
      feed(source)
    }

    let digest = hasher.finalize()
    return digest.map { String(format: "%02x", $0) }.joined()
  }

  init(
    device: MTLDevice,
    scope: String,
    descriptorTags: [String],
    shaderSources: [String],
    cacheDirectory: URL?,
    binaryArchivesSupported: Bool? = nil
  ) {
    self.device = device
    let isSupported = Self.resolveBinaryArchivesSupport(
      deviceSupported: Self.supportsBinaryArchives(on: device),
      override: binaryArchivesSupported
    )
    self.binaryArchivesSupported = isSupported
    let effectiveDirectory = isSupported ? cacheDirectory : nil
    self.cacheDirectory = effectiveDirectory
    let sanitizedScope = Self.sanitizeScope(scope)
    self.safeScope = sanitizedScope
    let key = Self.computeCacheKey(
      scope: scope,
      deviceName: device.name,
      descriptorTags: descriptorTags,
      shaderSources: shaderSources
    )
    self.cacheKey = key

    if let directory = effectiveDirectory {
      let lockFileURL = directory.appendingPathComponent(
        Self.lockFilename(safeScope: sanitizedScope),
        isDirectory: false
      )
      self.lockURL = lockFileURL
      var render = Lane(kind: .render, safeScope: sanitizedScope, cacheKey: key, directory: directory)
      Self.withArchiveLock {
        render.ensureOpen(device: device, in: directory, lockURL: lockFileURL)
      }
      self.renderLane = render
      self.computeLane = Lane(kind: .compute, safeScope: sanitizedScope, cacheKey: key, directory: directory)
    } else {
      self.lockURL = nil
      self.renderLane = Lane(kind: .render, safeScope: sanitizedScope, cacheKey: key, directory: nil)
      self.computeLane = Lane(kind: .compute, safeScope: sanitizedScope, cacheKey: key, directory: nil)
    }
  }

  private static func withArchiveLock<T>(_ body: () throws -> T) rethrows -> T {
    archiveLock.lock()
    defer { archiveLock.unlock() }
    return try body()
  }

  var stats: Stats {
    Self.withArchiveLock {
      Stats(
        cacheKey: cacheKey,
        binaryArchivesSupported: binaryArchivesSupported,
        archiveURL: renderLane.activeGenerationURL,
        computeArchiveURL: computeLane.initialized ? computeLane.activeGenerationURL : nil,
        pointerURL: renderLane.pointerURL,
        computePointerURL: computeLane.initialized ? computeLane.pointerURL : nil,
        loadedFromDisk: renderLane.loadedFromDisk,
        repairedCorruptArchive: renderLane.repairedCorruptArchive || computeLane.repairedCorruptArchive,
        cacheHits: cacheHits,
        cacheMisses: cacheMisses,
        archivedPipelines: archivedPipelines,
        serializeSuccessCount: serializeSuccessCount,
        serializeFailureCount: serializeFailureCount,
        prunedFileCount: prunedFileCount
      )
    }
  }

  func makeRenderPipelineState(descriptor: MTLRenderPipelineDescriptor) throws -> MTLRenderPipelineState {
    guard binaryArchivesSupported else {
      descriptor.binaryArchives = nil
      return try device.makeRenderPipelineState(descriptor: descriptor)
    }
    return try Self.withArchiveLock {
      renderLane.ensureOpen(device: device, in: cacheDirectory, lockURL: lockURL)
      guard let archive = renderLane.archive else {
        return try device.makeRenderPipelineState(descriptor: descriptor)
      }

      if renderLane.canProbeArchive {
        descriptor.binaryArchives = [archive]
        if let cached = try? device.makeRenderPipelineState(
          descriptor: descriptor,
          options: [.failOnBinaryArchiveMiss],
          reflection: nil
        ) {
          cacheHits += 1
          return cached
        }
      }

      descriptor.binaryArchives = nil
      let compiled = try device.makeRenderPipelineState(descriptor: descriptor)
      cacheMisses += 1

      do {
        try archive.addRenderPipelineFunctions(descriptor: descriptor)
        archivedPipelines += 1
        renderLane.dirty = true
        if let copied = descriptor.copy() as? MTLRenderPipelineDescriptor {
          copied.binaryArchives = nil
          renderLane.pendingDescriptors.append(.render(copied))
        }
      } catch {
        // Fail open: normal runtime compilation succeeded even if archive recording failed.
      }
      return compiled
    }
  }

  func makeComputePipelineState(descriptor: MTLComputePipelineDescriptor) throws -> MTLComputePipelineState {
    guard binaryArchivesSupported else {
      descriptor.binaryArchives = nil
      return try device.makeComputePipelineState(descriptor: descriptor, options: [], reflection: nil)
    }
    return try Self.withArchiveLock {
      computeLane.ensureOpen(device: device, in: cacheDirectory, lockURL: lockURL)
      guard let archive = computeLane.archive else {
        return try device.makeComputePipelineState(descriptor: descriptor, options: [], reflection: nil)
      }

      if computeLane.canProbeArchive {
        descriptor.binaryArchives = [archive]
        if let cached = try? device.makeComputePipelineState(
          descriptor: descriptor,
          options: [.failOnBinaryArchiveMiss],
          reflection: nil
        ) {
          cacheHits += 1
          return cached
        }
      }

      descriptor.binaryArchives = nil
      let compiled = try device.makeComputePipelineState(descriptor: descriptor, options: [], reflection: nil)
      cacheMisses += 1

      do {
        try archive.addComputePipelineFunctions(descriptor: descriptor)
        archivedPipelines += 1
        computeLane.dirty = true
        if let copied = descriptor.copy() as? MTLComputePipelineDescriptor {
          copied.binaryArchives = nil
          computeLane.pendingDescriptors.append(.compute(copied))
        }
      } catch {
        // Fail open: normal runtime compilation succeeded even if archive recording failed.
      }
      return compiled
    }
  }

  var pendingRenderDescriptorCount: Int {
    Self.withArchiveLock { renderLane.pendingDescriptors.count }
  }

  var pendingComputeDescriptorCount: Int {
    Self.withArchiveLock { computeLane.pendingDescriptors.count }
  }

  var isRenderLaneDirty: Bool {
    Self.withArchiveLock { renderLane.dirty }
  }

  var isComputeLaneDirty: Bool {
    Self.withArchiveLock { computeLane.dirty }
  }

  func setMergeAddFilterForTesting(_ filter: MergeAddFilter?) {
    Self.withArchiveLock {
      mergeAddFilterForTesting = filter
    }
  }

  /// Atomically serializes any newly compiled pipelines to disk and prunes stale cache files.
  /// Never throws; any I/O or serialization failure fails open cleanly.
  @discardableResult
  func persistIfNeeded() -> Bool {
    guard binaryArchivesSupported else { return false }
    return Self.withArchiveLock {
      guard let directory = cacheDirectory, let lockURL else { return false }
      let needsRender = renderLane.dirty
      let needsCompute = computeLane.dirty
      guard needsRender || needsCompute else { return false }

      do {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      } catch {
        serializeFailureCount += 1
        return false
      }

      let mergeAddFilter = mergeAddFilterForTesting
      guard let persisted = Self.withExclusiveWriterLock(at: lockURL, {
        var activeTempFilenames = Set<String>()
        var anyPersisted = false
        var anyAdopted = false
        var anyFailed = false

        if needsRender {
          switch renderLane.persistLocked(
            device: device,
            in: directory,
            activeTempFilenames: &activeTempFilenames,
            mergeAddFilter: mergeAddFilter
          ) {
          case .persisted:
            anyPersisted = true
          case .adoptedExisting:
            anyAdopted = true
          case .failed:
            anyFailed = true
          }
        }

        if needsCompute {
          switch computeLane.persistLocked(
            device: device,
            in: directory,
            activeTempFilenames: &activeTempFilenames,
            mergeAddFilter: mergeAddFilter
          ) {
          case .persisted:
            anyPersisted = true
          case .adoptedExisting:
            anyAdopted = true
          case .failed:
            anyFailed = true
          }
        }

        if anyFailed {
          serializeFailureCount += 1
        }
        if anyPersisted {
          serializeSuccessCount += 1
        }
        if anyPersisted || anyAdopted {
          var keep = activeTempFilenames
          keep.insert(lockURL.lastPathComponent)
          for lane in [LaneKind.render, LaneKind.compute] {
            let pointerName = Self.pointerFilename(safeScope: safeScope, cacheKey: cacheKey, lane: lane)
            let pointerURL = directory.appendingPathComponent(pointerName, isDirectory: false)
            keep.insert(pointerName)
            if case .valid(let activeDigest) = Self.readPointerDigest(at: pointerURL) {
              keep.insert(
                Self.generationFilename(
                  safeScope: safeScope,
                  cacheKey: cacheKey,
                  lane: lane,
                  digest: activeDigest
                )
              )
            }
          }
          if let name = renderLane.activeGenerationURL?.lastPathComponent { keep.insert(name) }
          if let name = computeLane.activeGenerationURL?.lastPathComponent { keep.insert(name) }
          prunedFileCount += pruneStaleArchivesLocked(in: directory, keeping: keep)
        }
        return (anyPersisted || anyAdopted) && !anyFailed
      }) else {
        serializeFailureCount += 1
        return false
      }
      return persisted
    }
  }

  private func pruneStaleArchivesLocked(in directory: URL, keeping keptFilenames: Set<String>) -> Int {
    let fm = FileManager.default
    guard let entries = try? fm.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: nil,
      options: [.skipsSubdirectoryDescendants]
    ) else {
      return 0
    }

    let scopePrefix = Self.scopePrefix(safeScope: safeScope)
    var pruned = 0
    for entry in entries {
      let name = entry.lastPathComponent
      if keptFilenames.contains(name) { continue }
      guard let managed = Self.classifyManagedFile(name: name, scopePrefix: scopePrefix) else {
        continue
      }
      switch managed {
      case .pointer(let key, _):
        if key == cacheKey { continue }
      case .generation, .temp:
        break
      }
      guard Self.isRegularNonSymlinkFile(at: entry) else { continue }
      if Self.unlinkFile(at: entry) {
        pruned += 1
      }
    }
    return pruned
  }

  private static func sanitizeScope(_ scope: String) -> String {
    let filtered = scope.unicodeScalars.filter { scalar in
      (scalar >= "a" && scalar <= "z")
        || (scalar >= "A" && scalar <= "Z")
        || (scalar >= "0" && scalar <= "9")
        || scalar == "_"
    }
    let result = String(String.UnicodeScalarView(filtered)).lowercased()
    return result.isEmpty ? "default" : result
  }

  private static func scopePrefix(safeScope: String) -> String {
    "couchkit-\(safeScope)-"
  }

  static func lockFilename(safeScope: String) -> String {
    "couchkit-\(safeScope).lock"
  }

  private static func pointerFilename(safeScope: String, cacheKey: String, lane: LaneKind) -> String {
    "couchkit-\(safeScope)-\(cacheKey)-\(lane.rawValue).current"
  }

  private static func generationFilename(
    safeScope: String,
    cacheKey: String,
    lane: LaneKind,
    digest: String
  ) -> String {
    "couchkit-\(safeScope)-\(cacheKey)-\(lane.rawValue)-\(digest).binarchive"
  }

  private static func tempArchiveFilename(
    safeScope: String,
    cacheKey: String,
    lane: LaneKind,
    token: String
  ) -> String {
    "couchkit-\(safeScope)-\(cacheKey)-\(lane.rawValue).\(token).tmp"
  }

  private static func tempPointerFilename(
    safeScope: String,
    cacheKey: String,
    lane: LaneKind,
    token: String
  ) -> String {
    "couchkit-\(safeScope)-\(cacheKey)-\(lane.rawValue).current.\(token).tmp"
  }

  private static func classifyManagedFile(name: String, scopePrefix: String) -> ManagedFile? {
    guard name.hasPrefix(scopePrefix) else { return nil }
    let rest = name.dropFirst(scopePrefix.count)
    guard rest.count > 65 else { return nil }

    let keyEnd = rest.index(rest.startIndex, offsetBy: 64)
    let keySlice = rest[..<keyEnd]
    guard isLowercaseHex64(keySlice), rest[keyEnd] == "-" else { return nil }

    let afterKey = rest[rest.index(after: keyEnd)...]
    let lane: LaneKind
    let afterLane: Substring
    if afterKey.hasPrefix("render") {
      lane = .render
      afterLane = afterKey.dropFirst("render".count)
    } else if afterKey.hasPrefix("compute") {
      lane = .compute
      afterLane = afterKey.dropFirst("compute".count)
    } else {
      return nil
    }

    let key = String(keySlice)
    if afterLane == ".current" {
      return .pointer(key: key, lane: lane)
    }

    if afterLane.hasPrefix("-"), afterLane.hasSuffix(".binarchive") {
      let digestStart = afterLane.index(after: afterLane.startIndex)
      let digestEnd = afterLane.index(afterLane.endIndex, offsetBy: -".binarchive".count)
      if digestStart < digestEnd {
        let digestSlice = afterLane[digestStart..<digestEnd]
        if isLowercaseHex64(digestSlice) {
          return .generation(key: key, lane: lane, digest: String(digestSlice))
        }
      }
      return nil
    }

    if afterLane.hasSuffix(".tmp") {
      let withoutSuffix = afterLane.dropLast(".tmp".count)
      if withoutSuffix.hasPrefix(".current.") {
        let token = withoutSuffix.dropFirst(".current.".count)
        if isSafeTempToken(token) {
          return .temp(key: key, lane: lane)
        }
      } else if withoutSuffix.hasPrefix(".") {
        let token = withoutSuffix.dropFirst()
        if isSafeTempToken(token) {
          return .temp(key: key, lane: lane)
        }
      }
    }

    return nil
  }

  private static func isLowercaseHex64<S: StringProtocol>(_ value: S) -> Bool {
    var count = 0
    for byte in value.utf8 {
      let isDigit = byte >= 48 && byte <= 57
      let isLowerHex = byte >= 97 && byte <= 102
      if !isDigit && !isLowerHex { return false }
      count += 1
      if count > 64 { return false }
    }
    return count == 64
  }

  private static func isSafeTempToken<S: StringProtocol>(_ value: S) -> Bool {
    guard !value.isEmpty else { return false }
    for byte in value.utf8 {
      let isUpper = byte >= 65 && byte <= 90
      let isLower = byte >= 97 && byte <= 122
      let isDigit = byte >= 48 && byte <= 57
      let isAllowedSymbol = byte == 45 || byte == 95 // '-' or '_'
      if !isUpper && !isLower && !isDigit && !isAllowedSymbol {
        return false
      }
    }
    return true
  }

  private static func openLatestVerifiedArchive(
    device: MTLDevice,
    directory: URL,
    safeScope: String,
    cacheKey: String,
    lane: LaneKind
  ) -> LoadOutcome {
    let pointerName = pointerFilename(safeScope: safeScope, cacheKey: cacheKey, lane: lane)
    let pointerURL = directory.appendingPathComponent(pointerName, isDirectory: false)

    for attempt in 0..<2 {
      let digestHex: String
      switch readPointerDigest(at: pointerURL) {
      case .missing:
        return .missing
      case .corrupt:
        return .corrupt
      case .valid(let hex):
        digestHex = hex
      }

      let genName = generationFilename(safeScope: safeScope, cacheKey: cacheKey, lane: lane, digest: digestHex)
      let generationURL = directory.appendingPathComponent(genName, isDirectory: false)

      switch hashRegularFile(at: generationURL, maxBytes: maxArchiveBytes) {
      case .missing:
        // If another process rotated `.current` and pruned the old generation between reading
        // `.current` and opening `.binarchive`, retry once with the updated pointer.
        if attempt == 0,
           case .valid(let refreshedDigest) = readPointerDigest(at: pointerURL),
           refreshedDigest != digestHex {
          continue
        }
        return .corrupt
      case .invalid:
        return .corrupt
      case .hashed(let computedHex):
        guard computedHex == digestHex else { return .corrupt }
      }

      let loadDescriptor = MTLBinaryArchiveDescriptor()
      loadDescriptor.url = generationURL
      if let loaded = try? device.makeBinaryArchive(descriptor: loadDescriptor) {
        return .loaded(archive: loaded, digest: digestHex, url: generationURL)
      }
      return .corrupt
    }
    return .corrupt
  }

  private static func containsPipeline(
    device: MTLDevice,
    archive: MTLBinaryArchive,
    descriptor: PendingDescriptor
  ) -> Bool {
    switch descriptor {
    case .render(let original):
      guard let probe = original.copy() as? MTLRenderPipelineDescriptor else { return false }
      probe.binaryArchives = [archive]
      return (try? device.makeRenderPipelineState(
        descriptor: probe,
        options: [.failOnBinaryArchiveMiss],
        reflection: nil
      )) != nil
    case .compute(let original):
      guard let probe = original.copy() as? MTLComputePipelineDescriptor else { return false }
      probe.binaryArchives = [archive]
      return (try? device.makeComputePipelineState(
        descriptor: probe,
        options: [.failOnBinaryArchiveMiss],
        reflection: nil
      )) != nil
    }
  }

  private static func addPipeline(
    to archive: MTLBinaryArchive,
    descriptor: PendingDescriptor
  ) -> Bool {
    switch descriptor {
    case .render(let original):
      guard let copy = original.copy() as? MTLRenderPipelineDescriptor else { return false }
      copy.binaryArchives = nil
      return (try? archive.addRenderPipelineFunctions(descriptor: copy)) != nil
    case .compute(let original):
      guard let copy = original.copy() as? MTLComputePipelineDescriptor else { return false }
      copy.binaryArchives = nil
      return (try? archive.addComputePipelineFunctions(descriptor: copy)) != nil
    }
  }

  private static func advisoryFlock(_ fd: Int32, _ operation: Int32) -> Int32 {
    flock(fd, operation)
  }

  private static func withAdvisorySharedFileLock<T>(
    at lockURL: URL,
    _ body: () throws -> T
  ) rethrows -> T {
    let fd: Int32 = lockURL.withUnsafeFileSystemRepresentation { path in
      guard let path else { return -1 }
      return Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    }

    var lockedFD: Int32 = -1
    if fd >= 0 {
      var st = stat()
      if Darwin.fstat(fd, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG {
        while true {
          if advisoryFlock(fd, LOCK_SH) == 0 {
            lockedFD = fd
            break
          }
          if errno != EINTR {
            break
          }
        }
      }
      if lockedFD < 0 {
        Darwin.close(fd)
      }
    }

    defer {
      if lockedFD >= 0 {
        _ = advisoryFlock(lockedFD, LOCK_UN)
        Darwin.close(lockedFD)
      }
    }

    return try body()
  }

  private static func withExclusiveWriterLock<T>(
    at lockURL: URL,
    _ body: () throws -> T
  ) rethrows -> T? {
    let fd: Int32 = lockURL.withUnsafeFileSystemRepresentation { path in
      guard let path else { return -1 }
      return Darwin.open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_NONBLOCK, 0o644)
    }
    guard fd >= 0 else { return nil }

    var st = stat()
    guard Darwin.fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
      Darwin.close(fd)
      return nil
    }

    while true {
      if advisoryFlock(fd, LOCK_EX) == 0 {
        break
      }
      if errno != EINTR {
        Darwin.close(fd)
        return nil
      }
    }

    defer {
      _ = advisoryFlock(fd, LOCK_UN)
      Darwin.close(fd)
    }

    let matchesPath: Bool = lockURL.withUnsafeFileSystemRepresentation { path in
      guard let path else { return false }
      var pathSt = stat()
      guard Darwin.lstat(path, &pathSt) == 0 else { return false }
      return (pathSt.st_mode & S_IFMT) == S_IFREG
        && pathSt.st_dev == st.st_dev
        && pathSt.st_ino == st.st_ino
    }
    guard matchesPath else { return nil }

    return try body()
  }

  private static func openRegularFileReadOnly(at url: URL) -> OpenFileResult {
    url.withUnsafeFileSystemRepresentation { path in
      guard let path else { return .invalid }
      let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
      if fd < 0 {
        if errno == ENOENT || errno == ENOTDIR {
          return .missing
        }
        return .invalid
      }
      var st = stat()
      guard Darwin.fstat(fd, &st) == 0 else {
        Darwin.close(fd)
        return .invalid
      }
      guard (st.st_mode & S_IFMT) == S_IFREG else {
        Darwin.close(fd)
        return .invalid
      }
      return .opened(fd: fd, size: Int64(st.st_size))
    }
  }

  private static func readPointerDigest(at pointerURL: URL) -> PointerReadResult {
    switch openRegularFileReadOnly(at: pointerURL) {
    case .missing:
      return .missing
    case .invalid:
      return .corrupt
    case .opened(let fd, let size):
      defer { Darwin.close(fd) }
      guard size > 0, size <= Int64(maxPointerBytes) else { return .corrupt }
      guard let data = readStream(fd: fd, maxBytes: maxPointerBytes),
            let raw = String(data: data, encoding: .utf8) else {
        return .corrupt
      }
      var trimmed = raw
      if trimmed.hasSuffix("\n") {
        trimmed.removeLast()
        if trimmed.hasSuffix("\r") {
          trimmed.removeLast()
        }
      }
      guard isLowercaseHex64(trimmed) else { return .corrupt }
      return .valid(trimmed)
    }
  }

  private static func readStream(fd: Int32, maxBytes: Int) -> Data? {
    var result = Data()
    var buffer = [UInt8](repeating: 0, count: min(maxBytes + 1, 4096))
    while true {
      let bytesRead = buffer.withUnsafeMutableBytes { raw -> Int in
        guard let base = raw.baseAddress else { return -1 }
        return Darwin.read(fd, base, raw.count)
      }
      if bytesRead < 0 {
        if errno == EINTR { continue }
        return nil
      }
      if bytesRead == 0 {
        return result.isEmpty ? nil : result
      }
      if result.count + bytesRead > maxBytes {
        return nil
      }
      result.append(contentsOf: buffer[0..<bytesRead])
    }
  }

  private static func hashRegularFile(at url: URL, maxBytes: Int) -> HashFileResult {
    switch openRegularFileReadOnly(at: url) {
    case .missing:
      return .missing
    case .invalid:
      return .invalid
    case .opened(let fd, let size):
      defer { Darwin.close(fd) }
      guard size > 0, size <= Int64(maxBytes) else { return .invalid }

      var hasher = SHA256()
      var buffer = [UInt8](repeating: 0, count: hashChunkSize)
      var totalRead = 0
      while true {
        let bytesRead = buffer.withUnsafeMutableBytes { raw -> Int in
          guard let base = raw.baseAddress else { return -1 }
          return Darwin.read(fd, base, raw.count)
        }
        if bytesRead < 0 {
          if errno == EINTR { continue }
          return .invalid
        }
        if bytesRead == 0 {
          break
        }
        totalRead += bytesRead
        if totalRead > maxBytes {
          return .invalid
        }
        buffer.withUnsafeBytes { raw in
          if let base = raw.baseAddress {
            hasher.update(bufferPointer: UnsafeRawBufferPointer(start: base, count: bytesRead))
          }
        }
      }

      guard totalRead > 0 else { return .invalid }
      let digest = hasher.finalize()
      let hex = digest.map { String(format: "%02x", $0) }.joined()
      return .hashed(hex)
    }
  }

  private static func writeRegularTempFile(at url: URL, contents: Data) -> Bool {
    url.withUnsafeFileSystemRepresentation { path in
      guard let path else { return false }
      let fd = Darwin.open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o644)
      guard fd >= 0 else { return false }

      var closed = false
      defer {
        if !closed {
          Darwin.close(fd)
        }
      }

      let wroteAll: Bool = contents.withUnsafeBytes { rawBuffer in
        guard let base = rawBuffer.baseAddress else { return contents.isEmpty }
        var offset = 0
        while offset < rawBuffer.count {
          let written = Darwin.write(fd, base.advanced(by: offset), rawBuffer.count - offset)
          if written < 0 {
            if errno == EINTR { continue }
            return false
          }
          if written == 0 {
            return false
          }
          offset += written
        }
        return true
      }

      let closeResult = Darwin.close(fd)
      closed = true
      if !wroteAll || closeResult != 0 {
        Darwin.unlink(path)
        return false
      }
      return true
    }
  }

  private static func isRegularNonSymlinkFile(at url: URL) -> Bool {
    url.withUnsafeFileSystemRepresentation { path in
      guard let path else { return false }
      var st = stat()
      guard Darwin.lstat(path, &st) == 0 else { return false }
      return (st.st_mode & S_IFMT) == S_IFREG
    }
  }

  @discardableResult
  private static func unlinkFile(at url: URL) -> Bool {
    url.withUnsafeFileSystemRepresentation { path in
      guard let path else { return false }
      return Darwin.unlink(path) == 0
    }
  }

  private static func atomicReplace(tempURL: URL, destinationURL: URL) -> Bool {
    tempURL.withUnsafeFileSystemRepresentation { src in
      guard let src else { return false }
      return destinationURL.withUnsafeFileSystemRepresentation { dst in
        guard let dst else { return false }
        return Darwin.rename(src, dst) == 0
      }
    }
  }
}
