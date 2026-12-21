import JavaScriptCore
import Metal

// Engine and bridge are confined to the JS producer. A session tracks canvas objects through replacement.
// CPU-only sprites are sampled through bounded, generation-scoped textures. Graphics state always lives on the bitmap.
final class ImmediateMetalSession {
    typealias GPU = ResidentMetalCanvas
    let gpu: GPU
    let options: MetalRendererOptions
    private let main: CouchBitmapCanvas
    private var source: CouchBitmapCanvas?
    private var pending: [GPU.Op] = []
    private var pendingMapped = 0
    private var shadowLayers = MetalCoverageReuse<MetalShadowLayer.Outcome>()
    private var shadowMasks = MetalCoverageReuse<MetalMaskSource.Outcome>()
    private var clipMasks = MetalCoverageReuse<[UInt8]>()

    private struct ClippedFillPaintKey: Hashable {
        let rgba: SIMD4<Int>
        let alpha: UInt64
        let smooth: Bool
    }
    private static let clippedFillPaintLimit = 256
    private var clippedFillPaints: [ClippedFillPaintKey: SIMD4<UInt8>] = [:]
    private(set) var clippedFillPaintProbes = 0

    private(set) var nativeDraws = 0
    private(set) var nativeSkips = 0
    private(set) var fastNativeFills = 0
    private(set) var actionFillRunRects = 0
    private(set) var fastLighterMaps = 0
    private(set) var hollowSpriteSplits = 0
    private(set) var paddedWindowHits = 0
    private(set) var opaqueReclaims = 0
    private(set) var quarterTurnAlphaDraws = 0
    private(set) var fastDirectLighterDraws = 0
    private(set) var budgetEpoch = 0
    private var lastAdmitLimit = 0
    private(set) var trialMaskHits = 0
    private(set) var trialRasterHits = 0
    private struct RectKey: Hashable {
        let canvas: Int
        let generation: UInt64
        let size: SIMD2<Int>
        let clip: SIMD4<Int>
        let paint: ClippedFillPaintKey
        let rect, matrix, context: SIMD4<UInt64>

        init?(_ dst: CouchBitmapCanvas, _ r: CGRect, _ clip: MetalBackingRect.Clip?) {
            let s = dst.state, t = s.ctm
            guard let clip, let c = dst.ctx?.ctm, t.b == 0, t.c == 0, c.b == 0, c.c == 0,
                  s.composite == .sourceOver, !s.shadowActive, s.filter == nil, s.fillPaint == nil,
                  r.width > 0, r.height > 0, abs(t.a * r.width) <= 16, abs(t.d * r.height) <= 16 else { return nil }
            canvas = dst.id
            generation = dst.generation
            size = SIMD2(dst.width, dst.height)
            self.clip = SIMD4(clip.x0, clip.y0, clip.x1, clip.y1)
            paint = ClippedFillPaintKey(rgba: SIMD4(s.fillR, s.fillG, s.fillB, s.fillA),
                                        alpha: s.alpha.bitPattern, smooth: s.smooth)
            rect = SIMD4(Double(r.origin.x).bitPattern, Double(r.origin.y).bitPattern,
                         Double(r.width).bitPattern, Double(r.height).bitPattern)
            matrix = SIMD4(Double(t.a).bitPattern, Double(t.d).bitPattern, Double(t.tx).bitPattern, Double(t.ty).bitPattern)
            context = SIMD4(Double(c.a).bitPattern, Double(c.d).bitPattern, Double(c.tx).bitPattern, Double(c.ty).bitPattern)
        }
    }
    private var rectMasks: [RectKey: MetalMaskSource.Outcome] = [:]
    private var rectRasters: [RectKey: MetalRasterSource.ClippedDraw] = [:]

    struct Transfers {
        var cpuVersion = 0, gpuVersion = 0, cpuWrites = 0, gpuWrites = 0
        var downloads = 0, downloadedBytes = 0, uploads = 0, uploadedBytes = 0
        // A deferred backing has no texture. Its CPU writes are absorbed and its first
        // upload is a single full transfer, charged to deferredTransfers when it commits.
        var deferredWrites = 0, deferredTransfers = 0, deferredTransferBytes = 0
        var admissions = 0, refusals = 0, waits = 0, lives = 1

        mutating func fold(_ other: Transfers) {
            cpuWrites += other.cpuWrites; gpuWrites += other.gpuWrites
            downloads += other.downloads; downloadedBytes += other.downloadedBytes
            uploads += other.uploads; uploadedBytes += other.uploadedBytes
            deferredWrites += other.deferredWrites; deferredTransfers += other.deferredTransfers
            deferredTransferBytes += other.deferredTransferBytes
            admissions += other.admissions; refusals += other.refusals; waits += other.waits
            lives += other.lives
        }
    }
    struct Shape: Hashable { let id, width, height: Int }

    private final class Backing {
        let canvas: CouchBitmapCanvas
        let target: GPU.Target
        var slot: GPU.Upload.Slot {
            switch target {
            case .destination: return .destination
            case .source: return .source
            case .cached(let id): return .cached(id)
            }
        }
        let generation: UInt64
        var counters = Transfers()
        var referenced = false, written = false, synchronizing = false
        // No texture yet: the CPU canvas is the only copy until the first sample or draw.
        var deferred: Bool
        var seeding = false
        var dirty = CGRect.null
        var lastUsed = 0
        var writable = false
        var refusedEpoch = -1
        var refusedEvicting = false
        var windowUploadedBytes = 0
        private struct SolidFill {
            let x: Int, y: Int, width: Int, height: Int
            let color: SIMD4<UInt8>
        }
        private var solidFills: [SolidFill] = []
        private var fillPixels = 0
        private var canReconstruct = false

        func recordWrite(_ op: GPU.Op, reconstruct: Bool) {
            if !written && counters.cpuVersion >= counters.gpuVersion {
                canReconstruct = true
            }
            guard reconstruct, !deferred, slot == .cached(canvas.id),
                  canvas.width * canvas.height <= 16_384, canReconstruct,
                  case .fill(_, let x, let y, let w, let h, let color, .over) = op,
                  solidFills.count < 256, w * h <= 262_144 - fillPixels else {
                invalidateSolidFills()
                return
            }
            solidFills.append(SolidFill(x: x, y: y, width: w, height: h, color: color))
            fillPixels += w * h
        }

        func invalidateSolidFills() {
            canReconstruct = false
            solidFills.removeAll()
            fillPixels = 0
        }

        private func reconstructSolidFills() -> Bool {
            guard canReconstruct, !solidFills.isEmpty, canvas.pixels32 != nil else { return false }
            let saved = canvas.state
            synchronizing = true
            defer {
                canvas.state = saved
                synchronizing = false
                invalidateSolidFills()
            }
            var state = CouchBitmapCanvas.GState()
            canvas.state = state
            guard solidFills.allSatisfy({
                canvas.directFillRectEdges(x: Double($0.x), y: Double($0.y),
                                           w: Double($0.width), h: Double($0.height)) != nil
            }) else { return false }
            for fill in solidFills {
                state.fillR = Int(fill.color.x)
                state.fillG = Int(fill.color.y)
                state.fillB = Int(fill.color.z)
                state.fillA = Int(fill.color.w)
                canvas.state = state
                guard canvas.fillRectFast(x: Double(fill.x), y: Double(fill.y),
                                          w: Double(fill.width), h: Double(fill.height)) else {
                    return false
                }
            }
            counters.cpuVersion = counters.gpuVersion
            return true
        }
        // nil means the last CPU mutation invalidated the proof.
        var opaque: Bool?
        var onOpaqueInvalidated: (() -> Void)?
        var lastObservedCPUVersion = 0
        var lastObservedFrame = -1
        var staticFrames = 0
        var holeChecked = false
        var zeroHole: (x0: Int, y0: Int, x1: Int, y1: Int)? = nil

        func invalidateZeroHole() {
            holeChecked = false
            zeroHole = nil
        }

        func interiorZeroHole() -> (x0: Int, y0: Int, x1: Int, y1: Int)? {
            guard !written, !writable, !deferred, counters.cpuVersion >= counters.gpuVersion,
                  canvas.generation == generation, canvas.width >= 256, canvas.height >= 128 else {
                invalidateZeroHole()
                return nil
            }
            if holeChecked { return zeroHole }
            holeChecked = true
            let w = canvas.width, h = canvas.height
            let hole: (Int, Int, Int, Int)? = canvas.withReadPixels32 { px -> (Int, Int, Int, Int)? in
                guard let px else { return nil }
                let cx = w / 2, cy = h / 2
                guard px[cy * w + cx] == 0 else { return nil }
                var lx = cx
                while lx > 0 && px[cy * w + lx - 1] == 0 { lx -= 1 }
                var rx = cx + 1
                while rx < w && px[cy * w + rx] == 0 { rx += 1 }
                let spanW = rx - lx
                guard spanW >= w / 4 else { return nil }
                func rowIsZero(_ y: Int, _ x0: Int, _ x1: Int) -> Bool {
                    let row = px + y * w
                    for x in x0..<x1 where row[x] != 0 { return false }
                    return true
                }
                var best: (Int, Int, Int, Int)? = nil
                var bestArea = w * h * 3 / 10 // require >= 30% of texture area
                for pct in [55, 70, 82] {
                    let hw = max(1, (spanW * pct) / 200)
                    let x0 = max(lx, cx - hw), x1 = min(rx, cx + hw)
                    guard x1 > x0, rowIsZero(cy, x0, x1) else { continue }
                    var y0 = cy
                    while y0 > 0 && rowIsZero(y0 - 1, x0, x1) { y0 -= 1 }
                    var y1 = cy + 1
                    while y1 < h && rowIsZero(y1, x0, x1) { y1 += 1 }
                    let area = (x1 - x0) * (y1 - y0)
                    if area > bestArea {
                        bestArea = area
                        best = (x0, y0, x1, y1)
                    }
                }
                return best
            }
            zeroHole = hole
            return hole
        }

        func isOpaque() -> Bool {
            if let opaque { return opaque }
            guard !written, counters.cpuVersion >= counters.gpuVersion, canvas.generation == generation else {
                return false
            }
            let full = canvas.withReadPixels32 { pixels in
                guard let pixels else { return false }
                let bytes = UnsafeRawPointer(pixels).assumingMemoryBound(to: UInt8.self)
                return (0..<(canvas.width * canvas.height)).allSatisfy { bytes[$0 * 4 + 3] == 255 }
            }
            opaque = full
            return full
        }

        init(_ canvas: CouchBitmapCanvas, _ target: GPU.Target, deferred: Bool = false) {
            self.canvas = canvas
            generation = canvas.generation
            self.target = target
            self.deferred = deferred
            canvas.residentDamage = { [weak self] bounds in self?.changed(bounds) }
        }

        func seed() {
            dirty = CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height)
            counters.cpuVersion = 1
        }

        func changed(_ bounds: CGRect?) {
            guard !synchronizing else { return }
            invalidateSolidFills()
            opaque = nil
            onOpaqueInvalidated?()
            onOpaqueInvalidated = nil
            invalidateZeroHole()
            let full = CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height)
            let rect = bounds?.intersection(full).integral ?? full
            dirty = dirty.union(rect.isEmpty || rect.isInfinite ? full : rect)
            counters.cpuVersion = max(counters.cpuVersion, counters.gpuVersion) + 1
            counters.cpuWrites += 1
            if deferred { counters.deferredWrites += 1 }
        }

        func upload() -> GPU.Upload? {
            guard referenced, !deferred, !dirty.isNull else { return nil }
            let x = Int(dirty.minX), y = Int(dirty.minY), w = Int(dirty.width), h = Int(dirty.height)
            var bytes = [UInt8](repeating: 0, count: w*h*4)
            canvas.withReadPixels32 { src in
                bytes.withUnsafeMutableBytes { dst in
                    for row in 0..<h {
                        memcpy(dst.baseAddress! + row*w*4, src! + (y+row)*canvas.width + x, w*4)
                    }
                }
            }
            return GPU.Upload(slot: slot, x: x, y: y, width: w, height: h, pixels: bytes)
        }

        func committed() {
            guard referenced else { return }
            if !dirty.isNull {
                let bytes = Int(dirty.width * dirty.height) * 4
                counters.uploads += 1
                counters.uploadedBytes += bytes
                if seeding {
                    counters.deferredTransfers += 1
                    counters.deferredTransferBytes += bytes
                    seeding = false
                }
                counters.gpuVersion = counters.cpuVersion
                dirty = .null
            }
            if written {
                counters.gpuVersion += 1
                counters.gpuWrites += 1
                invalidateZeroHole()
            }
            referenced = false
            written = false
        }

        func observe(_ gpu: GPU) throws {
            guard !deferred, counters.gpuVersion > counters.cpuVersion else { return }
            // Never copy a readback into a canvas whose backing, shape or storage no longer matches.
            guard canvas.generation == generation, canvas.bytes != nil,
                  let size = gpu.size(of: target), size.width == canvas.width, size.height == canvas.height
            else { throw GPU.Failure.unsupported }
            if gpu.measureAssist(.solidReconstruction, counted: { $0 }, { reconstructSolidFills() }) {
                gpu.noteRaster()
                return
            }
            let waits = gpu.metrics.waits
            let bytes = try gpu.readback(target: target)
            counters.waits += gpu.metrics.waits - waits
            guard bytes.count == canvas.width * canvas.height * 4 else { throw GPU.Failure.unsupported }
            synchronizing = true
            defer { synchronizing = false }
            canvas.ensureBackSynced()
            bytes.withUnsafeBytes { canvas.bytes!.update(from: $0.bindMemory(to: UInt8.self).baseAddress!, count: bytes.count) }
            canvas.markDirty()
            counters.cpuVersion = counters.gpuVersion
            invalidateZeroHole()
            counters.downloads += 1
            counters.downloadedBytes += bytes.count
        }
    }

    /// A texture holding exactly the rectangle one sampled draw reads from a source that was refused whole.
    /// The CPU canvas stays the only copy of the source, so a window is evictable at any quiet moment and the
    /// source never needs a readback. A CPU write to the source makes every window of it stale.
    private final class Window {
        struct Key: Hashable { let source: Int, generation: UInt64, x, y, width, height: Int }
        let id: Int
        let key: Key
        var version: Int
        var used = 0
        var queued = false
        var bytes = 0
        init(id: Int, key: Key, version: Int) { self.id = id; self.key = key; self.version = version }
    }
    struct WindowStats: Equatable {
        var admissions = 0, hits = 0, refreshes = 0, evictions = 0, refusals = 0
        var uploadedBytes = 0
        var live = 0, liveBytes = 0
    }
    private(set) var windowStats = WindowStats()
    private var windows = [Window.Key: Window]()
    private var windowsBySource = [Int: [Window]]()
    private var orphans = [Window]()
    private var queuedWindows = [Window]()
    private var queuedSources = Set<Int>()
    private var windowUploads = [GPU.Upload]()
    private var windowClock = 0, nextWindowID = -1
    private let limit: Int
    /// Windows never take more than a quarter of the budget, and a writable admission may evict them.
    var textureBudget: CanvasTextureBudget?
    private typealias WritableUsage = (bytes: Int, entries: Int)
    private var cachedWritableUsage: WritableUsage?
    private(set) var writableUsageScans = 0

    private var writableUsage: WritableUsage {
        guard let budget = textureBudget, budget.writableBytes > 0 || budget.writableEntries > 0 else {
            return (0, 0)
        }
        if let cachedWritableUsage { return cachedWritableUsage }
        writableUsageScans += 1
        let usage = backings.values.reduce(into: (bytes: 0, entries: 0)) { usage, backing in
            guard backing.writable, let bytes = gpu.cachedBytes(backing.canvas.id) else { return }
            usage.bytes += bytes
            usage.entries += 1
        }
        if options.fastCacheAdmission { cachedWritableUsage = usage }
        return usage
    }

    private func markWritable(_ backing: Backing) {
        guard !backing.writable else { return }
        backing.writable = true
        backing.invalidateZeroHole()
        gpu.markOpaque(backing.canvas.id, false)
        if backing.slot == .cached(backing.canvas.id) { cachedWritableUsage = nil }
        budgetEpoch &+= 1
    }

    private var backings: [Int: Backing]
    private var retiredBackings = [Shape: Transfers]()
    var attachedIDs: [Int] { backings.keys.sorted() }
    func transfers(_ id: Int) -> Transfers? { backings[id]?.counters }
    /// Totals of backings that were removed, keyed by the shape they had. IDs are reused.
    var retiredTransfers: [Shape: Transfers] { retiredBackings }
    var readSites = [String: Int]()
    private(set) var admitted = 0, refused = 0
    /// Canvases tracked for CPU writes that own no texture yet.
    var deferredIDs: [Int] { backings.filter { $0.value.deferred }.keys.sorted() }
    var deferredBytes: Int { backings.values.reduce(0) { $0 + ($1.deferred ? $1.canvas.width * $1.canvas.height * 4 : 0) } }
    var materializations: Int { backings.values.reduce(0) { $0 + $1.counters.downloads } }
    private(set) var accepted = 0, retries = 0
    private(set) var failure: Error?
    private(set) var frame = 0
    let reflectionScratch = ReflectionScratch()
    let nativeReflections = NativeReflections()
    let movingReflections = MovingReflections()
    private var demand = CanvasTextureBudget.Demand()

    init(device: MTLDevice, main: CouchBitmapCanvas, limit: Int,
         options: MetalRendererOptions = .standard,
         pipelineCacheDirectory: URL? = nil) throws {
        guard main.bytes != nil, (1...4096).contains(main.width), (1...4096).contains(main.height),
              main.width * main.height * 16 <= limit else { throw GPU.Failure.unsupported }
        self.options = options
        gpu = try GPU(
            device: device,
            width: main.width,
            height: main.height,
            options: options,
            pipelineCacheDirectory: pipelineCacheDirectory
        )
        guard gpu.liveTextureBytes <= limit else { throw GPU.Failure.unsupported }
        self.main = main
        self.limit = limit
        backings = [:]
        pathMaskScratch.reuseRectSetup = options.fastFills
        pathMaskCache = options.fastFills ? PathMaskCache() : nil
        movingReflections.fastAnalytical = options.reflections
        attach(main, .destination)
    }

    private func attach(_ canvas: CouchBitmapCanvas, _ target: GPU.Target) {
        let backing = Backing(canvas, target)
        backings[canvas.id] = backing
        let nonempty = canvas.withReadPixels32 {
            UnsafeBufferPointer(start: $0, count: canvas.width * canvas.height).contains { $0 != 0 }
        }
        if nonempty { backing.seed() }
    }

    /// A put-only canvas needs no texture until a draw samples or writes it. Track its CPU writes
    /// now and let `discover` admit it later; the first upload then carries every write at once.
    func track(_ canvas: CouchBitmapCanvas) -> Bool {
        if let existing = backings[canvas.id] {
            return existing.canvas === canvas && existing.generation == canvas.generation
        }
        guard canvas.bytes != nil, (1...4096).contains(canvas.width), (1...4096).contains(canvas.height) else { return false }
        let backing = Backing(canvas, .cached(canvas.id), deferred: true)
        backing.seed()
        backings[canvas.id] = backing
        return true
    }

    func isDeferred(_ id: Int) -> Bool { backings[id]?.deferred == true }

    private func reserve(_ canvas: CouchBitmapCanvas, limit: Int, evicting: Bool = false) -> Bool {
        let usage: WritableUsage = evicting ? (0, 0) : writableUsage
        let protected = evicting ? 0 : max(0, (textureBudget?.writableBytes ?? 0) - usage.bytes)
        let entryReserve = evicting ? 0 : max(0, (textureBudget?.writableEntries ?? 0) - usage.entries)
        let entries = (textureBudget?.maxEntries ?? GPU.maxCachedSources) - entryReserve
        let bytes = canvas.width * canvas.height * 4
        let available = limit - protected
        if evicting, gpu.cachedCount < entries { makeRoom(bytes, limit: available) }
        else if gpu.cachedCount < entries, bytes > available - gpu.liveTextureBytes, gpu.textMaskBytes > 0 {
            if gpu.evictIdleTextMasks(needBytes: bytes - (available - gpu.liveTextureBytes)) > 0 {
                budgetEpoch &+= 1
            }
        }
        let hotPromote = options.fastCacheAdmission
            && !evicting && ((backings[canvas.id]?.windowUploadedBytes ?? 0) >= max(256 << 10, bytes)
                             && ((backings[canvas.id]?.counters.cpuWrites ?? 0) <= 1 || (backings[canvas.id]?.staticFrames ?? 0) >= 2))
            && bytes <= limit / 3
        if hotPromote {
            let targetLimit = evicting ? available : max(0, available - (8 << 20))
            let needSlot = gpu.cachedCount >= entries
            let needBytes = max(0, (bytes + (256 << 10)) - (targetLimit - gpu.liveTextureBytes))
            if needSlot || needBytes > 0 {
                if needBytes > 0 { makeRoom(bytes + (256 << 10), limit: targetLimit) }
                let remBytes = max(0, (bytes + (256 << 10)) - (targetLimit - gpu.liveTextureBytes))
                if needSlot || remBytes > 0 {
                    _ = evictColdIdleSources(needBytes: remBytes, needSlot: needSlot, minColdFrames: 12)
                }
            }
        }
        var requiredBytes = bytes
        if options.fastCacheAdmission {
            let outcome = gpu.tryCache(canvas.id, width: canvas.width, height: canvas.height,
                                       limit: available, maxEntries: entries) { allocated in
                requiredBytes = allocated
                if evicting || hotPromote { self.makeRoom(allocated, limit: available) }
                else if allocated > available - self.gpu.liveTextureBytes, self.gpu.textMaskBytes > 0 {
                    if self.gpu.evictIdleTextMasks(needBytes: allocated - (available - self.gpu.liveTextureBytes)) > 0 {
                        self.budgetEpoch &+= 1
                    }
                }
                if hotPromote, allocated > available - self.gpu.liveTextureBytes {
                    _ = self.evictColdIdleSources(needBytes: allocated - (available - self.gpu.liveTextureBytes),
                                                  needSlot: false, minColdFrames: 12)
                }
            }
            switch outcome {
            case .admitted: break
            case .entryLimit:
                refused += 1
                if textureBudget?.isAdaptive == true, (1...4096).contains(canvas.width), (1...4096).contains(canvas.height) {
                    demand.entryDenials += 1
                }
                return false
            case .byteLimit(let need):
                refused += 1
                if textureBudget?.isAdaptive == true, (1...4096).contains(canvas.width), (1...4096).contains(canvas.height) {
                    demand.byteDenials += 1
                    demand.requiredBytes = max(demand.requiredBytes, gpu.liveTextureBytes + need + protected)
                }
                return false
            case .unavailable:
                refused += 1
                return false
            }
        } else {
            do {
                try gpu.cache(canvas.id, width: canvas.width, height: canvas.height,
                              limit: available, maxEntries: entries) { allocated in
                    requiredBytes = allocated
                    if evicting { self.makeRoom(allocated, limit: available) }
                    else if allocated > available - self.gpu.liveTextureBytes, self.gpu.textMaskBytes > 0 {
                        if self.gpu.evictIdleTextMasks(needBytes: allocated - (available - self.gpu.liveTextureBytes)) > 0 {
                            self.budgetEpoch &+= 1
                        }
                    }
                }
            }
            catch {
                refused += 1
                if textureBudget?.isAdaptive == true, (1...4096).contains(canvas.width), (1...4096).contains(canvas.height) {
                    if gpu.cachedCount >= entries {
                        demand.entryDenials += 1
                    } else if case GPU.Failure.unsupported = error {
                        demand.byteDenials += 1
                        demand.requiredBytes = max(demand.requiredBytes, gpu.liveTextureBytes + requiredBytes + protected)
                    }
                }
                return false
            }
        }
        admitted += 1
        return true
    }

    private func evictable(_ window: Window) -> Bool { !window.queued && gpu.isIdle(window.id) }

    private func evict(_ window: Window) {
        gpu.evictWindow(window.id)
        windowStats.evictions += 1
        windowStats.live -= 1
        windowStats.liveBytes -= window.bytes
        budgetEpoch &+= 1
    }

    private func evictOne() -> Bool {
        if let i = orphans.firstIndex(where: evictable) {
            evict(orphans.remove(at: i))
            return true
        }
        guard let victim = windows.values.filter(evictable).min(by: { $0.used < $1.used }) else { return false }
        windows.removeValue(forKey: victim.key)
        removeWindowFromSourceIndex(victim)
        evict(victim)
        return true
    }

    private func removeWindowFromSourceIndex(_ window: Window) {
        guard var list = windowsBySource[window.key.source] else { return }
        if let i = list.firstIndex(where: { $0 === window }) {
            list.remove(at: i)
            if list.isEmpty { windowsBySource.removeValue(forKey: window.key.source) }
            else { windowsBySource[window.key.source] = list }
        }
    }

    /// Frees window and idle text-mask bytes for a whole texture when reclaiming them would be enough.
    private func makeRoom(_ bytes: Int, limit: Int) {
        let deficit = bytes - (limit - gpu.liveTextureBytes)
        guard deficit > 0 else { return }
        let freedText = gpu.evictIdleTextMasks(needBytes: deficit)
        if freedText > 0 { budgetEpoch &+= 1 }
        let remaining = bytes - (limit - gpu.liveTextureBytes)
        guard remaining > 0 else { return }
        let reclaimable = (windows.values.filter(evictable) + orphans.filter(evictable)).reduce(0) { $0 + $1.bytes }
        guard remaining <= reclaimable else { return }
        while bytes > limit - gpu.liveTextureBytes, evictOne() {}
    }

    /// A source with no texture can be sampled through windows once its CPU writes are tracked.
    func windowable(_ canvas: CouchBitmapCanvas) -> Bool {
        guard track(canvas), let backing = backings[canvas.id] else { return false }
        return backing.deferred && backing.slot == .cached(canvas.id)
    }

    private func admit(_ backing: Backing, limit: Int, evicting: Bool = false) -> Bool {
        guard backing.deferred else { return true }
        let canvas = backing.canvas
        guard canvas.bytes != nil, backing.generation == canvas.generation else { return false }
        if options.fastCacheAdmission {
            if limit > lastAdmitLimit {
                lastAdmitLimit = limit
                budgetEpoch &+= 1
            } else if limit < lastAdmitLimit {
                lastAdmitLimit = limit
            }
            if backing.refusedEpoch == budgetEpoch && (!evicting || backing.refusedEvicting) {
                refused += 1
                backing.counters.refusals += 1
                return false
            }
        }
        guard reserve(canvas, limit: limit, evicting: evicting) else {
            backing.counters.refusals += 1
            if options.fastCacheAdmission {
                backing.refusedEpoch = budgetEpoch
                backing.refusedEvicting = evicting
            }
            return false
        }
        retireWindows(of: canvas.id)
        if evicting { markWritable(backing) }
        backing.deferred = false
        backing.seeding = true
        backing.counters.admissions += 1
        return true
    }

    func discover(_ canvas: CouchBitmapCanvas, sampling: Bool, limit: @autoclosure () -> Int, fullSource: Bool = false) -> Bool {
        if let existing = backings[canvas.id] {
            guard existing.canvas === canvas && existing.generation == canvas.generation else { return false }
            // A main-sized put canvas is never a writable target (see destination), so a write cannot admit it.
            if existing.deferred, !sampling, canvas.width == main.width, canvas.height == main.height { return true }
            if !existing.deferred {
                if !sampling { markWritable(existing) }
                return true
            }
            return admit(existing, limit: limit(), evicting: !sampling)
        }
        guard canvas.bytes != nil, canvas.width > 0, canvas.height > 0 else { return false }
        if source == nil, !sampling || fullSource, canvas.width == main.width, canvas.height == main.height {
            source = canvas
            attach(canvas, .source)
            return true
        }
        guard sampling || canvas.width != main.width || canvas.height != main.height else { return false }
        guard reserve(canvas, limit: limit(), evicting: !sampling) else { return false }
        let backing = Backing(canvas, .cached(canvas.id))
        if !sampling { markWritable(backing) }
        backing.counters.admissions += 1
        backing.seed()
        backings[canvas.id] = backing
        return true
    }

    private(set) var successfulReclaims = 0
    private var lastWindowReclaimFrame: Int?

    private func reclaimIdleSource(minimum: Int, largeOnly: Bool = false) -> Bool {
        guard options.sampledWindows, lastWindowReclaimFrame != frame else { return false }
        let candidates = backings.values.filter { backing in
            let canvas = backing.canvas
            return !backing.deferred && !backing.writable && backing.slot == .cached(canvas.id)
                && (source != nil || canvas.width != main.width || canvas.height != main.height)
                && !backing.referenced && !backing.written && backing.dirty.isNull
                && !backing.seeding && !backing.synchronizing
                && backing.counters.cpuVersion >= backing.counters.gpuVersion
                && canvas.generation == backing.generation && canvas.bytes != nil
                && (gpu.cachedBytes(canvas.id) ?? 0) >= minimum && gpu.isIdle(canvas.id)
        }
        let victim: Backing?
        if options.fastCacheAdmission {
            // Prefer a single cold large (>= 4 MiB) source (opaque first) so we never evict tiny active translucent sprite atlases.
            let largeMin = max(minimum, 4 << 20)
            let large = candidates.filter { (gpu.cachedBytes($0.canvas.id) ?? 0) >= largeMin }
            if let largeOpaque = large.filter({ $0.isOpaque() }).min(by: { ($0.lastUsed, $0.canvas.id) < ($1.lastUsed, $1.canvas.id) }) {
                victim = largeOpaque
            } else if let largeAny = large.min(by: { ($0.lastUsed, $0.canvas.id) < ($1.lastUsed, $1.canvas.id) }) {
                victim = largeAny
            } else if largeOnly {
                victim = nil
            } else if let anyOpaque = candidates.filter({ $0.isOpaque() }).min(by: { ($0.lastUsed, $0.canvas.id) < ($1.lastUsed, $1.canvas.id) }) {
                victim = anyOpaque
            } else {
                victim = candidates.min { ($0.lastUsed, $0.canvas.id) < ($1.lastUsed, $1.canvas.id) }
            }
        } else {
            victim = candidates.min { ($0.lastUsed, $0.canvas.id) < ($1.lastUsed, $1.canvas.id) }
        }
        guard let victim, gpu.evictCached(victim.canvas.id) else { return false }
        successfulReclaims += 1
        budgetEpoch &+= 1
        if options.fastCacheAdmission { opaqueReclaims += 1 }

        lastWindowReclaimFrame = frame
        retire(victim)
        backings.removeValue(forKey: victim.canvas.id)
        victim.canvas.residentDamage = nil
        return true
    }

    private func evictColdIdleSources(needBytes: Int, needSlot: Bool, minColdFrames: Int) -> Bool {
        let candidates = backings.values.filter { backing in
            let canvas = backing.canvas
            return !backing.deferred && !backing.writable && backing.slot == .cached(canvas.id)
                && (source != nil || canvas.width != main.width || canvas.height != main.height)
                && !backing.referenced && !backing.written && backing.dirty.isNull
                && !backing.seeding && !backing.synchronizing
                && backing.counters.cpuVersion >= backing.counters.gpuVersion
                && canvas.generation == backing.generation && canvas.bytes != nil
                && frame - backing.lastUsed >= minColdFrames
                && gpu.isIdle(canvas.id) && (gpu.cachedBytes(canvas.id) ?? 0) > 0
        }.sorted { a, b in
            if needBytes > 0 {
                let ab = a.lastUsed / 30, bb = b.lastUsed / 30
                if ab != bb { return ab < bb }
                let asz = gpu.cachedBytes(a.canvas.id) ?? 0, bsz = gpu.cachedBytes(b.canvas.id) ?? 0
                if asz != bsz { return asz > bsz }
            }
            return (a.lastUsed, a.canvas.id) < (b.lastUsed, b.canvas.id)
        }
        guard !candidates.isEmpty else { return false }
        let totalAvail = candidates.reduce(0) { $0 + (gpu.cachedBytes($1.canvas.id) ?? 0) }
        guard totalAvail >= needBytes else { return false }
        var freedBytes = 0, freedSlots = 0
        for victim in candidates {
            if freedBytes >= needBytes && (!needSlot || freedSlots >= 1) { break }
            let bytes = gpu.cachedBytes(victim.canvas.id) ?? 0
            let wasOpaque = victim.isOpaque()
            if gpu.evictCached(victim.canvas.id) {
                freedBytes += bytes
                freedSlots += 1
                successfulReclaims += 1
                if wasOpaque && options.fastCacheAdmission { opaqueReclaims += 1 }
                budgetEpoch &+= 1
                retire(victim)
                backings.removeValue(forKey: victim.canvas.id)
                victim.canvas.residentDamage = nil
            }
        }
        return freedBytes >= needBytes && (!needSlot || freedSlots >= 1)
    }

    private func use(_ window: Window) {
        window.used = windowClock
        if !window.queued {
            window.queued = true
            queuedWindows.append(window)
        }
        queuedSources.insert(window.key.source)
    }

    private func upload(_ window: Window, from canvas: CouchBitmapCanvas, _ crop: GPU.Crop) {
        let byteCount = crop.width * crop.height * 4
        if let srcBacking = backings[canvas.id] {
            let prev = srcBacking.windowUploadedBytes
            srcBacking.windowUploadedBytes = prev + byteCount
            let thresh = max(256 << 10, canvas.width * canvas.height * 4)
            if prev < thresh && srcBacking.windowUploadedBytes >= thresh {
                srcBacking.refusedEpoch = -1
            }
        }
        if options.fastPipelines {
            let direct = canvas.withReadPixels32 { src -> Bool in
                guard let src else { return false }
                let ptr = UnsafeRawPointer(src + crop.y * canvas.width + crop.x)
                return gpu.replaceCachedDirect(window.id, x: 0, y: 0, width: crop.width, height: crop.height,
                                               bytes: ptr, bytesPerRow: canvas.width * 4)
            }
            if direct {
                windowStats.uploadedBytes += byteCount
                return
            }
        }
        var bytes = [UInt8](repeating: 0, count: byteCount)
        canvas.withReadPixels32 { src in
            bytes.withUnsafeMutableBytes { dst in
                for row in 0..<crop.height {
                    memcpy(dst.baseAddress! + row * crop.width * 4, src! + (crop.y + row) * canvas.width + crop.x, crop.width * 4)
                }
            }
        }
        windowUploads.append(GPU.Upload(slot: .cached(window.id), x: 0, y: 0, width: crop.width, height: crop.height, pixels: bytes))
        windowStats.uploadedBytes += bytes.count
    }

    /// The texture for one sampled rectangle of a deferred source, uploaded now or on a later flush.
    private func window(_ source: Backing, _ crop: GPU.Crop, allowReclaim: Bool, largeReclaimOnly: Bool = false) -> (window: Window, crop: GPU.Crop)? {
        func refuse() -> (window: Window, crop: GPU.Crop)? {
            windowStats.refusals += 1
            return nil
        }
        let canvas = source.canvas
        guard failure == nil, source.deferred, canvas.bytes != nil else { return refuse() }
        guard crop.fits(canvas.width, canvas.height),
              (1...4096).contains(crop.width), (1...4096).contains(crop.height)
        else { return refuse() }
        let need = crop.width * crop.height * 4
        windowClock += 1
        let key = Window.Key(source: canvas.id, generation: canvas.generation,
                             x: crop.x, y: crop.y, width: crop.width, height: crop.height)
        if let hit = windows[key] {
            if hit.version == source.counters.cpuVersion {
                windowStats.hits += 1
            } else {
                // Earlier queued draws still read the old pixels. The CPU path seals them before it writes.
                guard !hit.queued else { return refuse() }
                hit.version = source.counters.cpuVersion
                upload(hit, from: canvas, crop)
                windowStats.refreshes += 1
            }
            use(hit)
            return (hit, GPU.Crop(x: 0, y: 0, width: crop.width, height: crop.height))
        }
        if options.sampledWindows, let list = windowsBySource[canvas.id] {
            for hit in list {
                let k = hit.key
                guard k.generation == canvas.generation, hit.version == source.counters.cpuVersion,
                      crop.x >= k.x, crop.y >= k.y,
                      crop.x + crop.width <= k.x + k.width,
                      crop.y + crop.height <= k.y + k.height else { continue }
                windowStats.hits += 1
                paddedWindowHits += 1
                use(hit)
                return (hit, GPU.Crop(x: crop.x - k.x, y: crop.y - k.y, width: crop.width, height: crop.height))
            }
        }
        let active = textureBudget?.admissionLimit() ?? limit
        let limit = active - max(0, (textureBudget?.writableBytes ?? 0) - writableUsage.bytes)
        let windowBudget = active / 4
        guard need <= windowBudget else { return refuse() }
        let deficit = need - (limit - (gpu.liveTextureBytes - gpu.windowBytes))
        if deficit > 0 && !(allowReclaim && (reclaimIdleSource(minimum: deficit, largeOnly: largeReclaimOnly)
            || (options.fastCacheAdmission && (evictColdIdleSources(needBytes: deficit + (256 << 10), needSlot: false, minColdFrames: 12)
                || evictColdIdleSources(needBytes: deficit + (256 << 10), needSlot: false, minColdFrames: 2)
                || evictColdIdleSources(needBytes: deficit + (256 << 10), needSlot: false, minColdFrames: 1))))) {
            return refuse()
        }

        // For static deferred sources (including lazily-baked static background layers whose cpuVersion has
        // stopped changing), allocate a modestly padded window so subsequent scroll frames hit without re-uploading.
        if source.counters.cpuVersion != source.lastObservedCPUVersion {
            source.lastObservedCPUVersion = source.counters.cpuVersion
            source.staticFrames = 0
            source.lastObservedFrame = frame
        } else if source.lastObservedFrame != frame {
            source.staticFrames += 1
            source.lastObservedFrame = frame
        }
        let isStaticSource = source.counters.cpuWrites == 0
            || (source.staticFrames >= 2 && canvas.width * canvas.height * 4 >= (2 << 20))
        var allocCrop = crop
        if options.sampledWindows && isStaticSource {
            let freeHeadroom = max(0, limit - (gpu.liveTextureBytes - gpu.windowBytes))
            let maxAvail = min(windowBudget / 4, max(0, freeHeadroom - (1 << 20)), max(need * 2, need + (2 << 20)))
            if maxAvail > need {
                let fullBytes = canvas.width * canvas.height * 4
                if canvas.width <= 4096 && canvas.height <= 4096 && fullBytes <= min(maxAvail, 4 << 20) {
                    allocCrop = GPU.Crop(x: 0, y: 0, width: canvas.width, height: canvas.height)
                } else {
                    for pad in [96, 64, 32] {
                        let x0 = max(0, crop.x - pad), y0 = max(0, crop.y - pad)
                        let x1 = min(canvas.width, crop.x + crop.width + pad)
                        let y1 = min(canvas.height, crop.y + crop.height + pad)
                        let pw = x1 - x0, ph = y1 - y0
                        if pw <= 4096 && ph <= 4096 && pw * ph * 4 <= maxAvail {
                            allocCrop = GPU.Crop(x: x0, y: y0, width: pw, height: ph)
                            break
                        }
                    }
                }
            }
        }

        let id = nextWindowID
        var allocated = 0
        // The pool and the overall budget are hard limits. Only windows no queued or in-flight buffer reads leave.
        while true {
            let allocNeed = allocCrop.width * allocCrop.height * 4
            if gpu.windowBytes + allocNeed > windowBudget {
                if evictOne() { continue }
                if allocCrop.width != crop.width || allocCrop.height != crop.height {
                    allocCrop = crop
                    continue
                }
                return refuse()
            }
            let pool = gpu.windowBytes
            do { try gpu.cacheWindow(id, width: allocCrop.width, height: allocCrop.height, limit: limit) }
            catch {
                if evictOne() { continue }
                if allocCrop.width != crop.width || allocCrop.height != crop.height {
                    allocCrop = crop
                    continue
                }
                switch error as? GPU.WindowAdmissionFailure {
                case .unavailable, .dimensions, .entryLimit, nil:
                    return refuse()
                case .availableBytes:
                    if allowReclaim && (reclaimIdleSource(minimum: need, largeOnly: largeReclaimOnly)
                        || (options.fastCacheAdmission && (evictColdIdleSources(needBytes: need + (256 << 10), needSlot: false, minColdFrames: 12)
                            || evictColdIdleSources(needBytes: need + (256 << 10), needSlot: false, minColdFrames: 2)
                            || evictColdIdleSources(needBytes: need + (256 << 10), needSlot: false, minColdFrames: 1)))) { continue }
                    return refuse()
                case .allocatedBytes:
                    if allowReclaim && (options.fastCacheAdmission && reclaimIdleSource(minimum: need, largeOnly: largeReclaimOnly)
                        || (options.fastCacheAdmission && (evictColdIdleSources(needBytes: need + (256 << 10), needSlot: false, minColdFrames: 12)
                            || evictColdIdleSources(needBytes: need + (256 << 10), needSlot: false, minColdFrames: 2)
                            || evictColdIdleSources(needBytes: need + (256 << 10), needSlot: false, minColdFrames: 1)))) { continue }
                    return refuse()
                }
            }
            if gpu.windowBytes <= windowBudget {
                allocated = gpu.windowBytes - pool
                break
            }
            // Allocation rounds up past the estimate. Hand it back and make room.
            gpu.evictWindow(id)
            if evictOne() { continue }
            if allocCrop.width != crop.width || allocCrop.height != crop.height {
                allocCrop = crop
                continue
            }
            return refuse()
        }
        nextWindowID -= 1
        let allocKey = Window.Key(source: canvas.id, generation: canvas.generation,
                                  x: allocCrop.x, y: allocCrop.y, width: allocCrop.width, height: allocCrop.height)
        let made = Window(id: id, key: allocKey, version: source.counters.cpuVersion)
        made.bytes = allocated
        windows[allocKey] = made
        if options.sampledWindows {
            windowsBySource[canvas.id, default: []].append(made)
        }
        if options.fastPipelines && source.isOpaque() {
            gpu.markOpaque(id, true)
        }
        windowStats.admissions += 1
        windowStats.live += 1
        windowStats.liveBytes += made.bytes
        upload(made, from: canvas, allocCrop)
        use(made)
        return (made, GPU.Crop(x: crop.x - allocCrop.x, y: crop.y - allocCrop.y, width: crop.width, height: crop.height))
    }

    func isCached(_ id: Int) -> Bool { backings[id]?.slot == .cached(id) }
    private func hasTexture(_ id: Int) -> Bool { backings[id].map { $0.slot == .cached(id) && !$0.deferred } ?? false }

    func removeSprite(_ id: Int) throws {
        guard let backing = backings[id] else { return }
        if !backing.deferred {
            if backing.referenced { try flush() }
            let waits = gpu.metrics.waits
            try gpu.removeCached(id)
            backing.counters.waits += gpu.metrics.waits - waits
            budgetEpoch &+= 1
        }
        backings.removeValue(forKey: id)
        if backing.writable { cachedWritableUsage = nil }
        backing.canvas.residentDamage = nil
        retireWindows(of: id)
        retire(backing)
    }

    /// The source is gone or now owns a texture. Its windows can never hit again and leave when quiet.
    private func retireWindows(of source: Int) {
        for (key, window) in windows where key.source == source {
            windows.removeValue(forKey: key)
            orphans.append(window)
        }
        windowsBySource.removeValue(forKey: source)
    }

    private func retire(_ backing: Backing) {
        let shape = Shape(id: backing.canvas.id, width: backing.canvas.width, height: backing.canvas.height)
        if retiredBackings[shape] == nil { retiredBackings[shape] = backing.counters }
        else { retiredBackings[shape]!.fold(backing.counters) }
    }

    private static let maxPending = 4096

    /// Ensures room for `needed` ops in the current GPU batch, flushing earlier queued GPU work
    /// (without CPU readback) if appending would exceed `maxPending`.
    private func ensurePendingCapacity(_ needed: Int = 1) -> Bool {
        guard failure == nil, needed > 0, needed <= Self.maxPending else { return false }
        if pending.count + needed > Self.maxPending {
            do { try flush() } catch { return false }
        }
        return failure == nil && pending.count + needed <= Self.maxPending
    }

    private func writableBacking(_ id: Int, flushIfFull: Bool = true) -> Backing? {
        guard failure == nil, let backing = backings[id],
              backing.generation == backing.canvas.generation else { return nil }
        let canvas = backing.canvas
        if backing.deferred || (isCached(id) && canvas.width == main.width && canvas.height == main.height) { return nil }
        if flushIfFull, !ensurePendingCapacity(1) { return nil }
        return backing
    }

    private func destination(_ id: Int, clipRect: Bool = false, allowingClip: Bool = false) -> CouchBitmapCanvas? {
        guard let canvas = writableBacking(id)?.canvas else { return nil }
        let s = canvas.state
        guard canvas.recorder == nil, s.canUseCGTransform,
              allowingClip || (clipRect ? (s.clipped == s.hasClipRect) : (!s.clipped && !s.hasClipRect)),
              !s.shadowActive, (0...1).contains(s.alpha) else { return nil }
        return canvas
    }

    private(set) var offscreenDraws = [Int: Int]()
    private(set) var offscreenErasures = [Int: Int]()

    private func append(_ op: GPU.Op, to canvas: CouchBitmapCanvas) -> Bool {
        guard let backing = backings[canvas.id] else { return false }
        if backing.slot == .cached(canvas.id) {
            markWritable(backing)
            offscreenDraws[canvas.id, default: 0] += 1
            if case .fill(_, _, _, _, _, _, .destinationOut) = op { offscreenErasures[canvas.id, default: 0] += 1 }
        }
        backing.recordWrite(op, reconstruct: options.fastFills)
        pending.append(op)
        backing.referenced = true
        backing.written = true
        backing.invalidateZeroHole()
        switch op {
        case .mapped(_, let id, _, let map, _):
            pendingMapped += map.indexBytes
            backings[id]?.referenced = true
        case .cached(_, let id, _, _, _, _, _), .uvQuad(_, let id, _, _, _, _, _, _, _): backings[id]?.referenced = true
        case .composite: if let source { backings[source.id]?.referenced = true }
        case .frosted(let f): backings[f.source]?.referenced = true
        case .fill, .exactFill, .sprite, .raster, .mask, .paintedMask, .shadow, .text: break
        }
        return true
    }

    // Core Graphics may round through Float near a byte boundary.
    private func stableByte(_ value: Double) -> Bool {
        abs(value - value.rounded()) < 0.5 - 4 * Double(Float.ulpOfOne) * 255
    }

    /// One per-flush budget for every CPU-built coverage source (rasters, path masks, text masks).
    private var rasterBytes = 0
    private let patternScratch = ReflectionScratch()
    private let additiveScratch = ReflectionScratch()
    private let gradientScratch = MetalPaintedMaskSource.Scratch()
    var setupHits: Int { pathMaskScratch.reusedSetups }
    private let pathMaskScratch = MetalMaskSource.PathScratch()
    private(set) var pathMaskCache: PathMaskCache?

    func additiveGeometry(_ shape: MetalRasterSource.Shape, on canvas: CouchBitmapCanvas) -> Bool {
        guard let backing = writableBacking(canvas.id), backing.canvas === canvas, canvas.recorder == nil,
              let size = CouchBitmapCanvas.bufferByteCount(width: canvas.width, height: canvas.height),
              size <= 8 * 1024 * 1024 else { return false }
        guard let clips = canvas.state.coverageClips, clips.allSatisfy({ !$0.smooth }),
              canvas.state.clipped == !clips.isEmpty else { return false }
        if canvas.state.alpha == 0 || canvas.state.fillA == 0 { return true }
        switch shape {
        case .fill:
            if canvas.ctx?.isPathEmpty == true { return true }
        case .fillRect(let rect):
            if rect.size.width == 0 || rect.size.height == 0 { return true }
            let s = canvas.state
            if options.fastFills && !s.smooth && !s.shadowActive && s.filter == nil && s.fillPaint == nil
                && s.composite == .lighter && (!s.clipped || s.hasClipRect) && (0...1).contains(s.alpha),
               let cov = MetalBackingRect.fractional(rect, s.ctm, s.deviceClip, canvas.width, canvas.height, exactEdges: true, fastEdges: true) {
                guard case .rect(let r) = cov else { return true }
                let color = SIMD4(UInt8(s.fillR), UInt8(s.fillG), UInt8(s.fillB), UInt8((Double(s.fillA) * s.alpha).rounded()))
                if color.w == 0 { return true }
                if append(.fill(backing.target, r.x, r.y, r.width, r.height, color, blend: .lighter), to: canvas) {
                    fastNativeFills += 1
                    return true
                }
            }
        case .stroke, .label:
            return false
        }
        gpu.noteRaster()
        guard let result = gpu.measureAssist(.additiveGeometry, {
            MetalRasterSource.additiveGeometry(shape, on: canvas, clips: clips, scratch: additiveScratch)
        }) else { return false }
        switch result {
        case .empty:
            return true
        case .raster(let raster):
            guard raster.pixels.count <= 8 * 1024 * 1024 - rasterBytes,
                  append(.raster(backing.target, raster, blend: .lighter), to: canvas) else { return false }
            rasterBytes += raster.pixels.count
            return true
        }
    }

    func raster(_ shape: MetalRasterSource.Shape, on canvas: CouchBitmapCanvas) -> Bool {
        let s = canvas.state
        guard failure == nil, canvas === main || canvas === source,
              canvas.recorder == nil, s.canUseCGTransform, !s.clipped || s.hasClipRect,
              !s.shadowActive, s.filter == nil, s.composite == .sourceOver, (0...1).contains(s.alpha),
              (shape.draw == .stroke ? s.strokePaint == nil : s.fillPaint == nil),
              ensurePendingCapacity(1),
              canvas.width * canvas.height * 4 <= 8 * 1024 * 1024 - rasterBytes else { return false }
        gpu.noteRaster()
        guard let r = gpu.measureAssist(.raster, {
            MetalRasterSource.raster(shape, on: canvas, patternScratch: nil)
        }) else { return false }
        rasterBytes += r.pixels.count
        return append(.raster(canvas === main ? .destination : .source, r), to: canvas)
    }

    func mask(_ shape: MetalRasterSource.Shape, on canvas: CouchBitmapCanvas, opaqueSolid: Bool = false,
              translucent: Bool = false, binaryCoverage: Bool = false) -> Bool {
        let s = canvas.state
        guard let backing = writableBacking(canvas.id), backing.canvas === canvas,
              canvas.recorder == nil, s.canUseCGTransform, !s.clipped || s.hasClipRect,
              !s.shadowActive, s.filter == nil, s.composite == .sourceOver, (0...1).contains(s.alpha),
              shape.isPath || opaqueSolid, shape.draw == .stroke ? s.strokePaint == nil : s.fillPaint == nil,
              canvas.width * canvas.height * 4 <= 8 * 1024 * 1024 - rasterBytes else { return false }
        // Preserve mask admission, byte pressure and op order. Opaque full coverage
        // reduces maskBlend to the original paint, so adjacent fills can instance.
        if options.fastFills, opaqueSolid,
           !binaryCoverage, !s.smooth,
           case .fillRect(let rect) = shape,
           let live = canvas.ctx?.ctm,
           live == s.ctm.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(canvas.height))),
           let coverage = MetalBackingRect.fractional(rect, s.ctm, s.deviceClip, canvas.width, canvas.height, exactEdges: true, fastEdges: true) {
            guard case .rect(let r) = coverage else {
                nativeSkips += 1
                fastNativeFills += 1
                return true
            }
            let s = canvas.state
            if s.fillA == 255 || s.alpha == 1 {
                let color = SIMD4(UInt8(s.fillR), UInt8(s.fillG), UInt8(s.fillB), UInt8((Double(s.fillA) * s.alpha).rounded()))
                if color.w == 0 { nativeSkips += 1; fastNativeFills += 1; return true }
                guard append(.fill(backing.target, r.x, r.y, r.width, r.height, color, blend: .over), to: canvas)
                else { return false }
            } else if let paint = clippedFillPaint(s) {
                if paint.w == 0 { nativeSkips += 1; fastNativeFills += 1; return true }
                let op: GPU.Op = paint.w == 255
                    ? .fill(backing.target, r.x, r.y, r.width, r.height, paint, blend: .over)
                    : .exactFill(backing.target, r.x, r.y, r.width, r.height, paint)
                guard append(op, to: canvas) else { return false }
            } else {
                return false
            }
            nativeDraws += 1
            fastNativeFills += 1
            return true
        }
        let outcome: MetalMaskSource.Outcome
        if options.fastFills, case .fillRect(let rect) = shape, let key = RectKey(canvas, rect, s.deviceClip) {
            if let hit = rectMasks[key] {
                trialMaskHits += 1
                gpu.noteCoverageHit(.mask)
                outcome = hit
            } else {
                gpu.noteRaster()
                guard let result = gpu.measureAssist(.mask, {
                    pathMaskScratch.mask(shape, on: canvas, fillPaint: { self.clippedFillPaint(s) ?? .zero })
                }) else { return false }
                outcome = result
                let count: Int
                switch result {
                case .empty: count = 0
                case .source(let mask): count = mask.coverage.count
                }
                if count <= 512 {
                    if rectMasks.count == 1024 { rectMasks.removeAll(keepingCapacity: true) }
                    rectMasks[key] = result
                }
            }
        } else if shape.isPath, let cache = pathMaskCache {
            let start = gpu.measureAssistCosts ? DispatchTime.now().uptimeNanoseconds : 0
            let built = cache.mask(shape, on: canvas)
            if built.disposition == .hit {
                gpu.noteMaskHit()
                gpu.recordAssist(.maskHit, since: start, counted: false)
            } else {
                gpu.noteRaster()
                gpu.recordAssist(.mask, since: start, counted: true)
            }
            guard let result = built.outcome else { return false }
            outcome = result
        } else {
            gpu.noteRaster()
            guard let result = gpu.measureAssist(.mask, {
                pathMaskScratch.mask(shape, on: canvas)
            }) else { return false }
            outcome = result
        }
        guard case .source(let m) = outcome else { return true }
        if opaqueSolid && !translucent && m.paint.w != 255 { return false }
        if binaryCoverage && !m.coverage.allSatisfy({ $0 == 0 || $0 == 255 }) { return false }
        rasterBytes += m.coverage.count
        if options.fastFills, !s.smooth, m.coverage.allSatisfy({ $0 == 255 }) {
            let op: GPU.Op = m.paint.w == 255
                ? .fill(backing.target, m.x, m.y, m.width, m.height, m.paint, blend: .over)
                : .exactFill(backing.target, m.x, m.y, m.width, m.height, m.paint)
            fastNativeFills += 1
            return append(op, to: canvas)
        }
        return append(.mask(backing.target, m), to: canvas)
    }

    /// Gradient strokes: the per-pixel source Quartz composes is built on the CPU, the destination is read only by the blend.
    func gradientStroke(on canvas: CouchBitmapCanvas) -> Bool {
        let s = canvas.state
        guard let backing = writableBacking(canvas.id), backing.canvas === canvas,
              canvas.recorder == nil, s.canUseCGTransform, !s.clipped || s.hasClipRect,
              !s.shadowActive, s.filter == nil, s.composite == .sourceOver, (0...1).contains(s.alpha),
              s.strokePaint?.isGradient == true,
              canvas.width * canvas.height * 4 <= 8 * 1024 * 1024 - rasterBytes else { return false }
        gpu.noteRaster()
        guard let outcome = gpu.measureAssist(.gradientStroke, {
            gradientScratch.gradientStroke(on: canvas)
        }) else { return false }
        guard case .source(let m) = outcome else { return true }
        rasterBytes += m.paints.count
        return append(.paintedMask(backing.target, m), to: canvas)
    }

    /// A shadowed path draw as two ops: the shadow layer, then the shape's own coverage. Both are built before either
    /// is queued, so a refusal leaves the draw to the CPU untouched. Each CPU scratch counts as one assist.
    func shadowedMask(_ shape: MetalRasterSource.Shape, on canvas: CouchBitmapCanvas, roundingTies: Bool = false) -> Bool {
        let s = canvas.state
        guard let backing = writableBacking(canvas.id), backing.canvas === canvas,
              canvas.recorder == nil, s.canUseCGTransform, !s.clipped, s.shadowActive, s.filter == nil,
              s.composite == .sourceOver, (0...1).contains(s.alpha), shape.isPath,
              shape.draw == .stroke ? s.strokePaint == nil : s.fillPaint == nil,
              ensurePendingCapacity(2),
              canvas.width * canvas.height * 4 <= 8 * 1024 * 1024 - rasterBytes else { return false }
        let keys = shadowCoverageKeys(shape, canvas, roundingTies: roundingTies)
        guard let shadow = Self.reuse(&shadowLayers, keys.layer, gpu, .shadowLayer, size: {
            if case .layer(let layer) = $0 { return layer.pixels.count }
            return 0
        }, build: {
            MetalShadowLayer.layer(shape, on: canvas, roundingTies: roundingTies)
        }) else { return false }
        guard let coverage = Self.reuse(&shadowMasks, keys.mask, gpu, .shadowCoverage, size: {
            if case .source(let source) = $0 { return source.coverage.count }
            return 0
        }, build: {
            MetalMaskSource.mask(shape, on: canvas, ignoringShadow: true)
        }) else { return false }
        if case .layer(let layer) = shadow {
            rasterBytes += layer.pixels.count
            _ = append(.shadow(backing.target, layer), to: canvas)
        }
        if case .source(let m) = coverage {
            rasterBytes += m.coverage.count
            _ = append(.mask(backing.target, m), to: canvas)
        }
        return true
    }

    private var textReuse = MetalTextReuse()
    private let textScratch = CouchBitmapCanvas(id: -1)
    private var movingTextCalibrated: Bool?
    var textReuseStats: MetalTextReuse.Stats { textReuse.stats }
    var textReuseBytes: Int { textReuse.bytes }
    var textReuseCount: Int { textReuse.count }

    func configureTextReuse(byteLimit: Int = MetalTextReuse.byteLimit, entryLimit: Int = MetalTextReuse.entryLimit) {
        textReuse = MetalTextReuse(byteLimit: byteLimit, entryLimit: entryLimit)
    }
    private static func reuse<Value>(
        _ cache: inout MetalCoverageReuse<Value>, _ key: MetalCoverageKey?, _ gpu: GPU,
        _ category: GPU.AssistCategory, size: (Value) -> Int, build: () -> Value?
    ) -> Value? {
        if let key, let value = cache.value(for: key) {
            gpu.noteCoverageHit(category)
            return value
        }
        gpu.noteRaster()
        let value = gpu.measureAssist(category, build)
        if let key, let value { cache.insert(value, for: key, bytes: size(value)) }
        return value
    }

    private func shadowCoverageKeys(
        _ shape: MetalRasterSource.Shape, _ canvas: CouchBitmapCanvas, roundingTies: Bool
    ) -> (layer: MetalCoverageKey?, mask: MetalCoverageKey?) {
        let s = canvas.state
        guard options.fastFills, let context = canvas.ctx, let path = context.path,
              s.lineDash.count <= 128 else { return (nil, nil) }
        let stroke = shape.draw == .stroke
        let rule: CGPathFillRule
        if case .fill(let fillRule) = shape { rule = fillRule } else { rule = .winding }
        guard let geometry = MetalCoveragePath(path, s.ctm, rule, smooth: s.smooth) else { return (nil, nil) }
        let paint = stroke ? [s.strokeR, s.strokeG, s.strokeB, s.strokeA] : [s.fillR, s.fillG, s.fillB, s.fillA]
        let styles = [Int(s.lineCap.rawValue), Int(s.lineJoin.rawValue), stroke ? 1 : 0,
                      s.hasClipRect ? 1 : 0, s.clipX0, s.clipY0, s.clipX1, s.clipY1]
        let scalars = [s.alpha, CouchBitmapCanvas.clampedLineWidth(s.lineWidth),
                       CouchBitmapCanvas.clampedMiterLimit(s.miterLimit), s.lineDashOffset]
            + s.lineDash.map { Double($0) } + Self.matrix(context.ctm)
        let layer = MetalCoverageKey(canvas, paths: [geometry],
                                     integers: styles + paint + [s.shadowR, s.shadowG, s.shadowB, s.shadowA,
                                                                 roundingTies ? 1 : 0],
                                     scalars: scalars + [CouchBitmapCanvas.clampedShadowBlur(s.shadowBlur),
                                                         CouchBitmapCanvas.clampedShadowOffset(s.shadowOffsetX),
                                                         CouchBitmapCanvas.clampedShadowOffset(s.shadowOffsetY)])
        return (layer, layer)
    }

    private static func matrix(_ transform: CGAffineTransform) -> [Double] {
        [transform.a, transform.b, transform.c, transform.d, transform.tx, transform.ty].map { Double($0) }
    }

    private func reusedClipCoverage(
        _ canvas: CouchBitmapCanvas, _ x: Int, _ y: Int, _ width: Int, _ height: Int, _ category: GPU.AssistCategory
    ) -> [UInt8]? {
        var key: MetalCoverageKey?
        if options.fastFills, let clips = canvas.state.coverageClips, !clips.isEmpty,
           let transform = canvas.ctx?.ctm {
            key = MetalCoverageKey(canvas, paths: clips, integers: [x, y, width, height, canvas.state.smooth ? 1 : 0],
                                   scalars: Self.matrix(transform))
        }
        return Self.reuse(&clipMasks, key, gpu, category, size: { $0.count }) {
            canvas.clipCoverage(x0: x, y0: y, w: width, h: height)
        }
    }

    /// Nil when the label was admitted (or is an exact no-op), otherwise the guard that stopped it. A label that
    /// got as far as drawing on scratch bitmaps counts as one CPU assist whether or not it was admitted.
    func text(_ text: String, _ x: Double, _ y: Double, _ maxWidth: Double, on canvas: CouchBitmapCanvas,
              isStroke: Bool = false, allowPartialOverlap: Bool, reuse: Bool, movingReuse: Bool) -> CanvasMetalDiscovery.Rejection? {
        let s = canvas.state
        guard let backing = writableBacking(canvas.id), backing.canvas === canvas, canvas.recorder == nil,
              let destSize = gpu.size(of: backing.target),
              destSize.width == canvas.width, destSize.height == canvas.height,
              s.canUseCGTransform, !s.shadowActive, s.filter == nil, (0...1).contains(s.alpha),
              isStroke ? (s.strokePaint == nil) : (s.fillPaint == nil),
              MetalTextMask.Paint.Mode(s.composite) != nil else { return .boundsOrCapacity }
        let convexClip = (s.clipped && !s.hasClipRect) ? s.convexClip : nil
        guard !s.clipped || s.hasClipRect || convexClip != nil else { return .clip }

        let effectiveCTM = canvas.effectiveTextCTM()
        let activeClipRect = s.hasClipRect ? (x0: s.clipX0, y0: s.clipY0, x1: s.clipX1, y1: s.clipY1) : nil

        var anchor = (!isStroke && movingReuse)
            ? MetalTextVerticalAnchor(text, x: x, y: y, maxWidth: maxWidth, canvas: canvas, effectiveCTM: effectiveCTM)
            : nil
        if anchor != nil {
            if movingTextCalibrated == nil {
                let result = gpu.measureAssist(.textMask, counted: { $0.draws > 0 }) { MetalTextVerticalAnchor.calibrate() }
                gpu.noteTextSetup(draws: result.draws)
                movingTextCalibrated = result.passed
            }
            if movingTextCalibrated != true { anchor = nil }
        }
        let anchor2D = (reuse && anchor == nil)
            ? MetalTextIntegerAnchor(x: x, y: y, canvas: canvas, effectiveCTM: effectiveCTM)
            : nil

        let verticalKey = (anchor != nil)
            ? MetalTextReuse.Key(text, x: x, y: y, maxWidth: maxWidth, canvas: canvas,
                                 partialOverlap: allowPartialOverlap, relocatesVertically: true,
                                 relocates2D: false, isStroke: isStroke, effectiveCTM: effectiveCTM)
            : nil
        let key2D = (anchor2D != nil)
            ? MetalTextReuse.Key(text, x: x, y: y, maxWidth: maxWidth, canvas: canvas,
                                 partialOverlap: allowPartialOverlap, relocatesVertically: false,
                                 relocates2D: true, isStroke: isStroke, effectiveCTM: effectiveCTM)
            : nil
        let exactKey = (reuse || movingReuse)
            ? MetalTextReuse.Key(text, x: x, y: y, maxWidth: maxWidth, canvas: canvas,
                                 partialOverlap: allowPartialOverlap, relocatesVertically: false,
                                 relocates2D: false, isStroke: isStroke, effectiveCTM: effectiveCTM)
            : nil

        var cachedMask: MetalTextMask?
        if let verticalKey {
            cachedMask = textReuse.lookup(verticalKey, anchor: anchor,
                                          width: destSize.width, height: destSize.height,
                                          clipRect: activeClipRect, refresh: true)
        } else if let key2D {
            cachedMask = textReuse.lookup(key2D, anchor: nil, anchor2D: anchor2D,
                                          width: destSize.width, height: destSize.height,
                                          clipRect: activeClipRect, refresh: true)
        }
        if cachedMask == nil, let exactKey {
            cachedMask = textReuse.lookup(exactKey, anchor: nil,
                                          width: destSize.width, height: destSize.height,
                                          clipRect: activeClipRect, refresh: true)
        }
        if let mask = cachedMask {
            if let hull = convexClip,
               !hull.covers(minX: Double(mask.x - 1), minY: Double(mask.y - 1),
                            maxX: Double(mask.x + mask.width + 1), maxY: Double(mask.y + mask.height + 1)) {
                return .clip
            }
            guard mask.x >= 0, mask.y >= 0, mask.width > 0, mask.height > 0,
                  mask.x + mask.width <= destSize.width, mask.y + mask.height <= destSize.height,
                  mask.texels.count <= 8 * 1024 * 1024 - rasterBytes,
                  append(.text(backing.target, mask), to: canvas) else { return .boundsOrCapacity }
            rasterBytes += mask.texels.count
            gpu.noteTextReuse()
            return nil
        }

        let outcome: MetalTextMask.Outcome = gpu.measureAssist(.textMask, counted: { outcome in
            switch outcome {
            case .rejected(_, let draws): return draws > 0
            case .empty(let draws): return draws > 0
            case .mask(let mask): return mask.draws > 0
            }
        }) {
            canvas.textMask(text, x: x, y: y, maxWidth: maxWidth, isStroke: isStroke,
                            allowPartialOverlap: allowPartialOverlap, scratch: textScratch,
                            effectiveCTM: effectiveCTM)
        }
        switch outcome {
        case .rejected(let why, let draws):
            gpu.noteText(draws: draws, admitted: false)
            return why
        case .empty(let draws):
            gpu.noteText(draws: draws, admitted: true)
            return nil
        case .mask(let mask):
            guard mask.x >= 0, mask.y >= 0, mask.width > 0, mask.height > 0,
                  mask.x + mask.width <= destSize.width, mask.y + mask.height <= destSize.height,
                  mask.texels.count <= 8 * 1024 * 1024 - rasterBytes else {
                gpu.noteText(draws: mask.draws, admitted: false)
                return .boundsOrCapacity
            }
            var toAppend = mask
            if let verticalKey, let anchor, mask.isComplete && mask.y > 0 && mask.y + mask.height < canvas.height {
                toAppend = textReuse.insert(mask, for: verticalKey, anchor: anchor)
            } else if let key2D, let anchor2D,
                      mask.isComplete && mask.x > 0 && mask.y > 0
                          && mask.x + mask.width < canvas.width && mask.y + mask.height < canvas.height {
                toAppend = textReuse.insert(mask, for: key2D, anchor2D: anchor2D)
            } else if let exactKey {
                toAppend = textReuse.insert(mask, for: exactKey)
            }
            rasterBytes += toAppend.texels.count
            gpu.noteText(draws: toAppend.draws, admitted: true)
            guard append(.text(backing.target, toAppend), to: canvas) else { return .boundsOrCapacity }
            return nil
        }
    }

    /// True when the CPU copy of this canvas is what every queued draw would also read.
    func hasCurrentCPUPixels(_ id: Int) -> Bool {
        guard let backing = backings[id] else { return true }
        return backing.deferred || (!backing.written && backing.counters.gpuVersion <= backing.counters.cpuVersion)
    }

    private let fractionalScratch = MetalFractionalSprite.Scratch()
    var fractionalScratchIsClean: Bool { fractionalScratch.isClean }
    var fractionalRefusals: (contexts: Int, strays: Int) { (fractionalScratch.contextMismatches, fractionalScratch.strayDraws) }
    var fractionalEmptyDraws: Int { fractionalScratch.emptyDraws }

    private var lighterMaps = MetalLighterMap()

    private func mappedLighter(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                               _ rect: CGRect, _ discovery: CanvasMetalDiscovery) -> Bool {
        guard ensurePendingCapacity(1), let alpha = MetalLighter2x.byteAlpha(dst.state.alpha),
              let key = MetalLighterMap.Key(dst, src, rect),
              discovery.admitLighter(src, self), hasTexture(src.id) else { return false }
        let map: MetalSpriteGeometry
        if let hit = lighterMaps.lookup(key) {
            readSites["lighterMap.hits", default: 0] += 1
            map = hit
        } else if options.lighterRoutes, let measured = gpu.measureAssist(.lighterImage, {
            lighterMaps.measureSeparable(key, dst, src, self)
        }) {
            gpu.noteRaster()
            fastLighterMaps += 1
            lighterMaps.insert(key, measured)
            map = measured
        } else {
            gpu.noteRaster()
            guard let measured = gpu.measureAssist(.lighterImage, {
                MetalLighterMap.measure(key, dst, src, self)
            }) else { return false }
            lighterMaps.insert(key, measured)
            map = measured
        }
        guard appendMapped(map, from: src.id, to: dst, target: .destination,
                           alpha: alpha, blend: .lighter, windowed: false) else { return false }
        readSites["lighterMap.indexBytes", default: 0] += map.indexBytes
        return true
    }

    enum LighterImageResult: String {
        case drawn, empty, resident, nativeCandidate, state, geometry, sourceNewer, clip, capacity, context
    }

    /// Quartz supplies the premultiplied contribution, including zoom, outward cropping and global alpha.
    /// For binary coverage, plus-lighter adds that contribution to each channel with saturation.
    func lighterImage(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                      _ sx: Double, _ sy: Double, _ sw: Double, _ sh: Double,
                      _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double, _ discovery: CanvasMetalDiscovery) -> LighterImageResult {
        let s = dst.state
        guard dst === main, src !== dst, !s.smooth, s.composite == .lighter, s.filter == nil,
              destination(dst.id, allowingClip: true) === dst, !hasCurrentCPUPixels(dst.id) else { return .state }
        guard s.simpleCtm, s.sx > 0, s.sy > 0, dw > 0, dh > 0,
              sx >= 0, sy >= 0, sw > 0, sh > 0, sx + sw <= Double(src.width), sy + sh <= Double(src.height),
              [dx, dy, dw, dh, s.tx, s.ty, s.sx, s.sy].allSatisfy({ abs($0) <= 16384 }) else { return .geometry }
        let sample = (sx, sy, sw, sh)
        if s.clipped && !s.hasClipRect {
            guard let paths = s.coverageClips, !paths.isEmpty, paths.allSatisfy({ !$0.smooth }) else { return .clip }
        } else if let place = MetalBackingRect.Placement(s.ctm, dx, dy, dw, dh) {
            // Leave cached and mapped draws on their texture paths, including GPU-written sprites.
            if (sw == Double(place.right - place.left) && sh == Double(place.bottom - place.top)
                && Int(exactly: sx) != nil && Int(exactly: sy) != nil
                && (s.alpha == 0.5 || stableByte(255 * s.alpha))
                && (s.clipped ? options.clippedDraws : (place.left >= 0 && place.top >= 0
                    && place.right <= dst.width && place.bottom <= dst.height)))
                || MetalLighter2x(dst, src, dx, dy, dw, dh, sample: sample, outwardCrop: options.lighterRoutes) != nil
                || (options.lighterRoutes && MetalSpriteGeometry.exactLighter(dst, src, dx, dy, dw, dh, sample: sample) != nil) {
                return .nativeCandidate
            }
        }
        if options.lighterRoutes && (!s.clipped || s.hasClipRect) && !s.shadowActive && (0...1).contains(s.alpha) {
            let devX0 = s.tx + dx * s.sx, devX1 = s.tx + (dx + dw) * s.sx
            let devY0 = s.ty + dy * s.sy, devY1 = s.ty + (dy + dh) * s.sy
            let clipX0 = max(0, s.deviceClip?.x0 ?? 0), clipY0 = max(0, s.deviceClip?.y0 ?? 0)
            let clipX1 = min(dst.width, s.deviceClip?.x1 ?? dst.width), clipY1 = min(dst.height, s.deviceClip?.y1 ?? dst.height)
            let step = 1.0 / 256.0
            func loEdge(_ v: Double) -> Int { let f = floor(v); return Int((v - f) > (1 - step) ? f + 1 : f) }
            func hiEdge(_ v: Double) -> Int { let f = floor(v), frac = v - f; return Int(frac == 0 || frac < step ? f : ceil(v)) }
            let ix0 = max(clipX0, loEdge(devX0)), iy0 = max(clipY0, loEdge(devY0))
            let ix1 = min(clipX1, hiEdge(devX1)), iy1 = min(clipY1, hiEdge(devY1))
            if ix0 >= ix1 || iy0 >= iy1 || s.alpha == 0 { return .empty }
            if ensurePendingCapacity(1) {
                if !hasTexture(src.id) && options.fastCacheAdmission && src.width * src.height * 4 <= (2 << 20) {
                    let active = textureBudget?.admissionLimit() ?? limit
                    let usage = writableUsage
                    let avail = active - max(0, (textureBudget?.writableBytes ?? 0) - usage.bytes)
                    let entries = (textureBudget?.maxEntries ?? GPU.maxCachedSources) - max(0, (textureBudget?.writableEntries ?? 0) - usage.entries)
                    let srcBytes = src.width * src.height * 4 + (64 << 10)
                    let needSlot = gpu.cachedCount >= entries
                    let needBytes = max(0, srcBytes - (avail - gpu.liveTextureBytes))
                    if needSlot || needBytes > 0 {
                        if needBytes > 0 { makeRoom(srcBytes, limit: avail) }
                        let remBytes = max(0, srcBytes - (avail - gpu.liveTextureBytes))
                        if needSlot || remBytes > 0 {
                            if !evictColdIdleSources(needBytes: remBytes, needSlot: needSlot, minColdFrames: 12) {
                                _ = evictColdIdleSources(needBytes: remBytes, needSlot: needSlot, minColdFrames: 2)
                            }
                        }
                    }
                }
                if discovery.admitLighter(src, self), hasTexture(src.id) {
                    let invDevW = sw / (devX1 - devX0), invDevH = sh / (devY1 - devY0)
                    let invW = 1.0 / Double(src.width), invH = 1.0 / Double(src.height)
                    let u0 = Float((sx + (Double(ix0) - devX0) * invDevW + 1e-4) * invW)
                    let u1 = Float((sx + (Double(ix1) - devX0) * invDevW + 1e-4) * invW)
                    let v0 = Float((sy + (Double(iy0) - devY0) * invDevH + 1e-4) * invH)
                    let v1 = Float((sy + (Double(iy1) - devY0) * invDevH + 1e-4) * invH)
                    if append(.uvQuad(.destination, src.id, ix0, iy0, ix1 - ix0, iy1 - iy0, Float(s.alpha),
                                      uv: SIMD4(u0, v0, u1, v1), blend: .lighter), to: dst) {
                        fastDirectLighterDraws += 1
                        return .resident
                    }
                }
            }
        }
        if options.lighterRoutes, sample == (0, 0, Double(src.width), Double(src.height)),
           mappedLighter(dst, src, CGRect(x: dx, y: dy, width: dw, height: dh), discovery) { return .resident }
        guard hasCurrentCPUPixels(src.id) else { return .sourceNewer }
        guard dst.width * dst.height * 4 <= 8 * 1024 * 1024 - rasterBytes else { return .capacity }
        let box = PixelBounds(CGRect(x: dx, y: dy, width: dw, height: dh).applying(s.ctm),
                              width: dst.width, height: dst.height)
        let plan = MetalFractionalSprite.Plan(left: box.x0, top: box.y0, right: box.x1, bottom: box.y1)
        gpu.noteRaster()
        switch gpu.measureAssist(.lighterImage, {
            fractionalScratch.raster(plan, dst, src, sx, sy, sw, sh, dx, dy, dw, dh)
        }) {
        case .refused: return .context
        case .empty: return .empty
        case .source(let r):
            guard append(.raster(.destination, r, blend: .lighter), to: dst) else { return .capacity }
            rasterBytes += r.pixels.count
            return .drawn
        }
    }

    /// Nil when the draw is not a filtered sprite draw this route handles. Otherwise the rejection that stopped it,
    /// or `.none` when it was queued. The sprite is blurred and composed on the GPU from its resident texture.
    func filteredImage(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                       _ sx: Double, _ sy: Double, _ sw: Double, _ sh: Double,
                       _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double)
        -> (accepted: Bool, why: CanvasMetalDiscovery.Rejection?) {
        typealias Verdict = (accepted: Bool, why: CanvasMetalDiscovery.Rejection?)
        func refuse(_ why: CanvasMetalDiscovery.Rejection) -> Verdict { (false, why) }
        let s = dst.state, t = s.ctm
        guard failure == nil, dst === main, destination(dst.id, allowingClip: true) === dst,
              dst.recorder == nil else { return refuse(.destination) }
        guard !s.shadowActive else { return refuse(.shadow) }
        guard s.alpha == 1 else { return refuse(.alpha) }
        guard s.composite == .sourceOver else { return refuse(.blend) }
        guard let filter = s.filter, filter.stages.count == 1, case .blur(let sigma) = filter.stages[0],
              sigma > 0, sigma <= 32 else { return refuse(.filter) }
        // One whole sprite at an integer device position and scale one.
        guard t.a == 1, t.d == 1, t.b == 0, t.c == 0, sx == 0, sy == 0, sw == Double(src.width), sh == Double(src.height),
              dw == sw, dh == sh else { return refuse(.cropOrScale) }
        let px = t.tx + dx, py = t.ty + dy
        guard px == px.rounded(), py == py.rounded(), let ox = Int(exactly: px), let oy = Int(exactly: py),
              (-MetalFrostedSprite.maxOffset...MetalFrostedSprite.maxOffset).contains(ox),
              (-MetalFrostedSprite.maxOffset...MetalFrostedSprite.maxOffset).contains(oy)
        else { return refuse(.fractional) }
        guard src !== dst, hasTexture(src.id), backings[src.id]?.generation == src.generation,
              src.width != main.width || src.height != main.height else { return refuse(.fractionalSource) }
        let bounds = dst.deviceBounds(CGRect(x: dx, y: dy, width: dw, height: dh), outset: 1)
        guard let context = dst.ctx, let region = dst.filterRegion(context, bounds: bounds, spread: filter.spread)
        else { return refuse(.boundsOrCapacity) }
        let x0 = Int(region.minX), y0 = Int(region.minY), w = Int(region.width), h = Int(region.height)
        guard w * h * 4 <= MetalFrostedSprite.maxRegionBytes,
              w * h <= 8 * 1024 * 1024 - rasterBytes else { return refuse(.boundsOrCapacity) }
        var coverage: [UInt8]?
        if s.clipped {
            guard let built = reusedClipCoverage(dst, x0, y0, w, h, .filteredClip) else { return refuse(.clip) }
            coverage = built
            rasterBytes += built.count
        }
        let sprite = MetalFrostedSprite(source: src.id, x: ox, y: oy,
                                        region: .init(x: x0, y: y0, width: w, height: h),
                                        sigma: sigma, coverage: coverage)
        return (append(.frosted(sprite), to: dst), nil)
    }

    /// A solid rect under a clip, composed through the clip's coverage with the path-mask pipeline.
    /// Nil when this is not such a draw.
    func clippedFill(_ dst: CouchBitmapCanvas, _ x: Double, _ y: Double, _ w: Double, _ h: Double)
        -> (accepted: Bool, why: CanvasMetalDiscovery.Rejection?) {
        typealias Verdict = (accepted: Bool, why: CanvasMetalDiscovery.Rejection?)
        func refuse(_ why: CanvasMetalDiscovery.Rejection) -> Verdict { (false, why) }
        let s = dst.state
        guard failure == nil, dst === main, let backing = writableBacking(dst.id),
              backing.canvas === dst, dst.recorder == nil, s.canUseCGTransform else { return refuse(.destination) }
        guard !s.shadowActive else { return refuse(.shadow) }
        guard (0...1).contains(s.alpha) else { return refuse(.alpha) }
        guard s.composite == .sourceOver else { return refuse(.blend) }
        guard s.filter == nil else { return refuse(.filter) }
        guard s.fillPaint == nil else { return refuse(.paint) }
        guard let r = MetalBackingRect(s.ctm, x, y, w, h, withinWidth: dst.width, height: dst.height) else {
            return refuse(.boundsOrCapacity)
        }
        guard r.width * r.height <= MetalFrostedSprite.maxRegionBytes / 4,
              r.width * r.height * 4 <= 8 * 1024 * 1024 - rasterBytes else { return refuse(.boundsOrCapacity) }
        guard let coverage = reusedClipCoverage(dst, r.x, r.y, r.width, r.height, .clippedFill)
        else { return refuse(.clip) }
        guard coverage.contains(where: { $0 != 0 }) else { return (true, nil) }
        rasterBytes += coverage.count
        let paint = clippedFillPaint(s) ?? .zero
        let mask = MetalMaskSource(x: r.x, y: r.y, width: r.width, height: r.height, coverage: coverage, paint: paint)
        return (append(.mask(backing.target, mask), to: dst), nil)
    }

    private func clippedFillPaint(_ state: CouchBitmapCanvas.GState) -> SIMD4<UInt8>? {
        // The probe fills a fixed 1×1 context under source-over with no shadow. Geometry and stroke state do not enter it.
        let key = ClippedFillPaintKey(rgba: SIMD4(state.fillR, state.fillG, state.fillB, state.fillA),
                                      alpha: state.alpha.bitPattern, smooth: state.smooth)
        if options.fastFills, let paint = clippedFillPaints[key] { return paint }
        guard let paint = MetalMaskSource.samplePaint(.fill(.winding), state: state) else { return nil }
        clippedFillPaintProbes += 1
        if options.fastFills {
            if clippedFillPaints.count == Self.clippedFillPaintLimit {
                clippedFillPaints.removeAll(keepingCapacity: true)
            }
            clippedFillPaints[key] = paint
        }
        return paint
    }

    func residualFillRect(_ canvas: CouchBitmapCanvas, _ rect: CGRect) -> Bool {
        let s = canvas.state
        guard !s.smooth, s.canUseCGTransform, !s.shadowActive, s.filter == nil, s.fillPaint == nil,
              s.composite == .sourceOver, (0...1).contains(s.alpha),
              let backing = writableBacking(canvas.id), backing.canvas === canvas, !hasCurrentCPUPixels(canvas.id),
              let context = canvas.ctx else { return false }

        // The direct CPU fill has its own coverage and paint rounding. Probe only draws that would reach Quartz.
        let x = rect.origin.x, y = rect.origin.y, w = rect.size.width, h = rect.size.height
        guard w > 0, h > 0, [x, y, x + w, y + h].allSatisfy({ abs($0) <= 65_536 }),
              canvas.directFillRectEdges(x: x, y: y, w: w, h: h) == nil else { return false }
        if s.fillA == 0 || s.alpha == 0 { return true }

        let toTopDown = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(canvas.height))
        let transform = context.ctm.concatenating(toTopDown)
        // Bound arithmetic so PixelBounds' two-pixel margin covers Quartz edge rounding.
        guard transform.b == 0, transform.c == 0, transform.a > 0, transform.d > 0,
              max(transform.a, transform.d) <= 256, max(abs(transform.tx), abs(transform.ty)) <= 65_536 else { return false }
        let bounds = rect.applying(transform)
        guard [bounds.minX, bounds.minY, bounds.maxX, bounds.maxY].allSatisfy({ abs($0) <= 65_536 }) else { return false }
        let region = PixelBounds(bounds, width: canvas.width, height: canvas.height)
            .intersection(PixelBounds(context.boundingBoxOfClipPath.applying(transform),
                                      width: canvas.width, height: canvas.height))
        if region.isEmpty { return true }
        let width = region.x1 - region.x0, height = region.y1 - region.y0
        guard width * height <= 1 << 20, width * height <= 8 * 1024 * 1024 - rasterBytes else { return false }

        gpu.noteRaster()
        guard let coverage = gpu.measureAssist(.residualFillRect, { canvas.fillRectCoverage(rect, in: region) }),
              coverage.allSatisfy({ $0 == 0 || $0 == 255 }) else { return false }
        if !coverage.contains(255) { return true }
        guard let paint = clippedFillPaint(s) else { return false }
        if paint.w == 0 { return true }
        let mask = MetalMaskSource(x: region.x0, y: region.y0, width: width, height: height,
                                   coverage: coverage, paint: paint)
        guard append(.mask(backing.target, mask), to: canvas) else { return false }
        rasterBytes += coverage.count
        return true
    }

    func isWritableResident(_ id: Int) -> Bool {
        writableBacking(id, flushIfFull: false) != nil
    }

    func fillBackingRect(
        _ canvas: CouchBitmapCanvas, _ x: Int, _ y: Int, _ w: Int, _ h: Int, color: SIMD4<UInt8>
    ) -> Bool {
        guard destination(canvas.id) === canvas, let backing = backings[canvas.id] else { return false }
        return append(.fill(backing.target, x, y, w, h, color, blend: .over), to: canvas)
    }

    func clearBackingRect(
        _ canvas: CouchBitmapCanvas, _ x: Int, _ y: Int, _ w: Int, _ h: Int
    ) -> Bool {
        guard let backing = writableBacking(canvas.id), backing.canvas === canvas,
              canvas.recorder == nil else { return false }
        return append(.fill(backing.target, x, y, w, h, SIMD4(0, 0, 0, 255), blend: .destinationOut), to: canvas)
    }

    struct FillState {
        fileprivate let transform: CGAffineTransform
        fileprivate let clip: MetalBackingRect.Clip?
        fileprivate let color: SIMD4<UInt8>
        fileprivate let blend: GPU.Blend

        func coverage(_ canvas: CouchBitmapCanvas, _ x: Double, _ y: Double, _ w: Double, _ h: Double)
            -> MetalBackingRect.Clipped? {
            Self.coverage(transform, clip, canvas, x, y, w, h)
        }

        static func coverage(_ transform: CGAffineTransform, _ clip: MetalBackingRect.Clip?,
                             _ canvas: CouchBitmapCanvas, _ x: Double, _ y: Double, _ w: Double, _ h: Double)
            -> MetalBackingRect.Clipped? {
            if let clip {
                return MetalBackingRect.clipped(transform, x, y, w, h, clip: clip,
                                                withinWidth: canvas.width, height: canvas.height)
            }
            return MetalBackingRect(transform, x, y, w, h, withinWidth: canvas.width, height: canvas.height)
                .map(MetalBackingRect.Clipped.rect)
        }
    }

    /// Batches consecutive `fillRect`, `fillStyle`, and `globalAlpha` commands on a resident writable main
    /// or cached offscreen canvas, updating logical canvas paint state and marking `cgPaintDirty` once at
    /// the end of the run so any subsequent CPU fallback syncs `CGContext` lazily.
    ///
    /// Explicit invariants (enforced before entering the loop; any violation stops cleanly at the start):
    /// - `options.fastFills` is enabled (callers only dispatch here under fast-fill batching).
    /// - Target is a resident, non-deferred writable main or cached backing with a live `CGContext`.
    /// - State is non-singular, axis-aligned positive scale matching `CGContext.ctm`, source-over,
    ///   non-antialiased solid paint, no shadow/filter, and at most an integer rectangular clip.
    /// - No command inside the run alters clip, transform, composite mode, or resource ownership.
    func actionFillRun(_ canvas: CouchBitmapCanvas, _ words: UnsafePointer<Double>, _ length: Int,
                       fillOp: Double, styleOp: Double, alphaOp: Double) -> (words: Int, rects: Int, cmds: Int) {
        assert(options.fastFills, "actionFillRun requires MetalRendererOptions.fastFills")
        guard options.fastFills,
              let backing = writableBacking(canvas.id), backing.canvas === canvas,
              let live = canvas.ctx?.ctm else { return (0, 0, 0) }
        let isMain = backing.slot == .destination && canvas === main
        let isCached = backing.slot == .cached(canvas.id) && !backing.deferred
        guard isMain || isCached else { return (0, 0, 0) }
        let s = canvas.state
        guard s.canUseCGTransform, !s.shadowActive, s.filter == nil, s.fillPaint == nil,
              s.composite == .sourceOver, !s.smooth, s.clipped == s.hasClipRect,
              (0...1).contains(s.alpha) else { return (0, 0, 0) }
        let t = s.ctm
        guard t.b == 0, t.c == 0, t.a > 0, t.d > 0,
              live == t.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(canvas.height)))
        else { return (0, 0, 0) }
        let target = backing.target
        let clip = s.deviceClip
        let targetId = Double(canvas.id)
        var offset = 0, rects = 0, cmds = 0
        var wrote = false, colorDirty = false, alphaDirty = false
        var cachedPaint: SIMD4<UInt8>? = nil
        var rVal = s.fillR, gVal = s.fillG, bVal = s.fillB, aVal = s.fillA, alphaVal = s.alpha
        var directColor = SIMD4(UInt8(rVal), UInt8(gVal), UInt8(bVal), UInt8((Double(aVal) * alphaVal).rounded()))
        while offset + 3 <= length, pending.count < Self.maxPending, words[offset + 1] == targetId {
            let op = words[offset]
            if op == fillOp {
                guard offset + 6 <= length else { break }
                let x = words[offset + 2], y = words[offset + 3], w = words[offset + 4], h = words[offset + 5]
                if let cov = FillState.coverage(t, clip, canvas, x, y, w, h) {
                    if case .rect(let r) = cov {
                        let gpuOp = GPU.Op.fill(target, r.x, r.y, r.width, r.height, directColor, blend: .over)
                        if !wrote {
                            guard append(gpuOp, to: canvas) else { break }
                            wrote = true
                        } else {
                            if isCached {
                                offscreenDraws[canvas.id, default: 0] += 1
                                backing.recordWrite(gpuOp, reconstruct: options.fastFills)
                            }
                            pending.append(gpuOp)
                        }
                    }
                    rects += 1; cmds += 1; offset += 6
                    continue
                }
                guard isMain, w > 0, h > 0, x.isFinite, y.isFinite, w.isFinite, h.isFinite,
                      let cov = MetalBackingRect.fractional(CGRect(x: x, y: y, width: w, height: h), t, clip,
                                                            canvas.width, canvas.height, exactEdges: true, fastEdges: true)
                else { break }
                if case .rect(let r) = cov {
                    if aVal == 255 || alphaVal == 1 {
                        if directColor.w > 0 {
                            let gpuOp = GPU.Op.fill(.destination, r.x, r.y, r.width, r.height, directColor, blend: .over)
                            if !wrote {
                                guard append(gpuOp, to: canvas) else { break }
                                wrote = true
                            } else { pending.append(gpuOp) }
                        }
                    } else {
                        let needBytes = aVal == 255 && alphaVal == 1 ? r.width * r.height : r.width * r.height * 4
                        guard needBytes <= 8 * 1024 * 1024 - rasterBytes else { break }
                        if cachedPaint == nil {
                            canvas.state.fillR = rVal; canvas.state.fillG = gVal
                            canvas.state.fillB = bVal; canvas.state.fillA = aVal
                            canvas.state.alpha = alphaVal
                            cachedPaint = clippedFillPaint(canvas.state)
                        }
                        guard let paint = cachedPaint else { break }
                        if paint.w > 0 {
                            let gpuOp: GPU.Op = paint.w == 255
                                ? .fill(.destination, r.x, r.y, r.width, r.height, paint, blend: .over)
                                : .exactFill(.destination, r.x, r.y, r.width, r.height, paint)
                            if !wrote {
                                guard append(gpuOp, to: canvas) else { break }
                                wrote = true
                            } else { pending.append(gpuOp) }
                            rasterBytes += needBytes
                        }
                    }
                }
                fastNativeFills += 1
                actionFillRunRects += 1
                rects += 1; cmds += 1; offset += 6
            } else if op == styleOp {
                guard offset + 6 <= length else { break }
                let nr = max(0, min(255, CouchJSArgs.saturatingInt(words[offset + 2])))
                let ng = max(0, min(255, CouchJSArgs.saturatingInt(words[offset + 3])))
                let nb = max(0, min(255, CouchJSArgs.saturatingInt(words[offset + 4])))
                let na = max(0, min(255, CouchJSArgs.saturatingInt(words[offset + 5])))
                if nr != rVal || ng != gVal || nb != bVal || na != aVal {
                    rVal = nr; gVal = ng; bVal = nb; aVal = na
                    colorDirty = true; cachedPaint = nil
                    directColor = SIMD4(UInt8(rVal), UInt8(gVal), UInt8(bVal), UInt8((Double(aVal) * alphaVal).rounded()))
                }
                cmds += 1; offset += 6
            } else if op == alphaOp {
                let na = words[offset + 2]
                guard na >= 0, na <= 1 else { break }
                if na != alphaVal {
                    alphaVal = na
                    alphaDirty = true; cachedPaint = nil
                    directColor = SIMD4(UInt8(rVal), UInt8(gVal), UInt8(bVal), UInt8((Double(aVal) * alphaVal).rounded()))
                }
                cmds += 1; offset += 3
            } else {
                break
            }
        }
        if colorDirty {
            canvas.state.fillR = rVal; canvas.state.fillG = gVal
            canvas.state.fillB = bVal; canvas.state.fillA = aVal
            canvas.state.fillPaint = nil
            canvas.cgPaintDirty = true
        }
        if alphaDirty {
            canvas.state.alpha = alphaVal
            canvas.cgPaintDirty = true
        }
        return (offset, rects, cmds)
    }

    // No commands in this span can change paint, target, clip or resource ownership.
    func solidRun(_ canvas: CouchBitmapCanvas, _ state: FillState, _ words: UnsafePointer<Double>,
                  _ length: Int, _ opcode: Double) -> Int {
        guard canvas === main, state.blend == .over,
              let backing = writableBacking(canvas.id), backing.canvas === canvas,
              backing.slot == .destination else { return 0 }
        var offset = 0, wrote = false
        while offset + 6 <= length, pending.count < Self.maxPending, words[offset] == opcode,
              words[offset+1] == Double(canvas.id) {
            let a = words + offset + 2
            guard let coverage = state.coverage(canvas, a[0], a[1], a[2], a[3]) else { break }
            if case .rect(let r) = coverage {
                let op = GPU.Op.fill(.destination, r.x, r.y, r.width, r.height, state.color, blend: .over)
                // Main has no offscreen reconstruction history or source reference.
                if !wrote {
                    guard append(op, to: canvas) else { break }
                    wrote = true
                } else { pending.append(op) }
            }
            offset += 6
        }
        return offset / 6
    }

    func fill(_ canvas: CouchBitmapCanvas, coverage: MetalBackingRect.Clipped, state: FillState) -> Bool {
        guard let backing = writableBacking(canvas.id), backing.canvas === canvas else { return false }
        switch coverage {
        case .empty: return true
        case .rect(let r):
            return append(.fill(backing.target, r.x, r.y, r.width, r.height, state.color, blend: state.blend), to: canvas)
        }
    }

    func fill(_ id: Int, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Bool {
        fill(id, x, y, w, h, captureState: false).accepted
    }

    func fill(_ id: Int, _ x: Double, _ y: Double, _ w: Double, _ h: Double, captureState: Bool)
        -> (accepted: Bool, state: FillState?) {
        guard let canvas = destination(id, clipRect: options.clippedDraws) else { return (false, nil) }
        let s = canvas.state
        guard let coverage = FillState.coverage(s.ctm, s.deviceClip, canvas, x, y, w, h) else { return (false, nil) }
        guard case .rect(let r) = coverage else { return (true, nil) }
        guard s.fillPaint == nil, s.filter == nil, let blend = GPU.Blend(s.composite) else { return (false, nil) }
        return solidFill(canvas, target: backings[id]!.target, rect: r, blend: blend, captureState: captureState)
    }

    /// Discovery resolved the clip, geometry and blend before attaching the destination.
    func fill(_ canvas: CouchBitmapCanvas, coverage: MetalBackingRect.Clipped, blend: GPU.Blend, captureState: Bool)
        -> (accepted: Bool, state: FillState?) {
        guard let backing = writableBacking(canvas.id), backing.canvas === canvas else { return (false, nil) }
        guard case .rect(let rect) = coverage else { return (true, nil) }
        return solidFill(canvas, target: backing.target, rect: rect, blend: blend, captureState: captureState)
    }

    private func solidFill(_ canvas: CouchBitmapCanvas, target: GPU.Target, rect: MetalBackingRect,
                           blend: GPU.Blend, captureState: Bool) -> (accepted: Bool, state: FillState?) {
        let s = canvas.state
        if blend != .over && s.alpha != 0.5 && !stableByte(Double(s.fillA) * s.alpha) { return (false, nil) }
        let color = SIMD4(UInt8(s.fillR), UInt8(s.fillG), UInt8(s.fillB), UInt8((Double(s.fillA) * s.alpha).rounded()))
        // Core Graphics premultiplies lighter fills before quantizing effective alpha.
        // Only use the shared byte-alpha pipeline when both round to the same bytes.
        if blend == .lighter {
            let a = Double(s.fillA) * s.alpha
            for component in [color.x, color.y, color.z] {
                let unit = Double(component) / 255
                guard (s.alpha == 0.5 || stableByte(unit * a)),
                      (unit * a).rounded() == (unit * Double(color.w)).rounded() else { return (false, nil) }
            }
        }
        let accepted = append(.fill(target, rect.x, rect.y, rect.width, rect.height, color, blend: blend), to: canvas)
        return (accepted, accepted && captureState
            ? FillState(transform: s.ctm, clip: s.deviceClip, color: color, blend: blend) : nil)
    }

    /// Nil leaves discovery untouched. After prepare(), even a failed submission is a final routing decision.
    func residentSprite(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                        _ sx: Double, _ sy: Double, _ sw: Double, _ sh: Double,
                        _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double,
                        alpha: UInt8, prepare: () -> Void) -> Bool? {
        guard let texture = backings[src.id], texture.canvas === src, texture.generation == src.generation,
              texture.slot == .cached(src.id), !texture.deferred,
              let output = writableBacking(dst.id), output.canvas === dst, dst.recorder == nil else { return nil }
        let t = dst.state.ctm, clip = dst.state.deviceClip
        if let place = MetalBackingRect.Placement(t, dx, dy, dw, dh),
           sw == Double(place.right - place.left), sh == Double(place.bottom - place.top),
           let u = Int(exactly: sx), let v = Int(exactly: sy),
           clip != nil || (place.left >= 0 && place.top >= 0 && place.right <= dst.width && place.bottom <= dst.height) {
            let full = GPU.Crop(x: u, y: v, width: place.right - place.left, height: place.bottom - place.top)
            guard full.fits(src.width, src.height) else { return nil }
            prepare()
            markWritable(output)
            if options.fastPipelines && alpha == 255 && !texture.writable && texture.opaque == nil {
                let opq = texture.isOpaque()
                gpu.markOpaque(src.id, opq)
                if opq { texture.onOpaqueInvalidated = { [weak gpu] in gpu?.markOpaque(src.id, false) } }
            }
            if let clip {
                return appendClipped(place, clip: clip, crop: full, from: src.id, to: dst, target: output.target,
                                     alpha: alpha, blend: .over, windowed: false)
            }
            return append(.cached(output.target, src.id, place.left, place.top, alpha, crop: full, blend: .over), to: dst)
        }
        let allowQTAlpha = options.exactBlending && gpu.canBlendExactly
        guard let map = MetalSpriteGeometry(t, dx, dy, dw, dh, (sx, sy, sw, sh), dst, src, clip: clip,
                                            allowQuarterTurnAlpha: allowQTAlpha) else { return nil }
        prepare()
        markWritable(output)
        let useBlend: GPU.Blend = .over
        if allowQTAlpha && map.swapped && dst.state.alpha < 1 {
            quarterTurnAlphaDraws += 1
        }
        return appendMapped(map, from: src.id, to: dst, target: output.target, alpha: alpha, blend: useBlend, windowed: false)
    }

    private func appendMapped(_ map: MetalSpriteGeometry, from src: Int, to canvas: CouchBitmapCanvas,
                              target: GPU.Target, alpha: UInt8, blend: GPU.Blend, windowed: Bool) -> Bool {
        if options.fastCacheAdmission, !windowed, (blend == .over || blend == .lighter), !map.perPixel, !map.swapped,
           map.x.table == nil, map.y.table == nil,
           let srcBacking = backings[src], !srcBacking.writable, !srcBacking.written,
           srcBacking.counters.cpuVersion >= srcBacking.counters.gpuVersion,
           map.crop.x == 0, map.crop.y == 0,
           map.crop.width == srcBacking.canvas.width, map.crop.height == srcBacking.canvas.height,
           let hole = srcBacking.interiorZeroHole(), pending.count + 4 <= Self.maxPending {
            let xp = map.x.pixels, yp = map.y.pixels
            var dx0 = xp.upperBound, dx1 = xp.lowerBound
            for p in xp {
                let u = map.x.sourceIndex(at: p)
                if u >= hole.x0 && u < hole.x1 { dx0 = min(dx0, p); dx1 = max(dx1, p + 1) }
            }
            var dy0 = yp.upperBound, dy1 = yp.lowerBound
            for q in yp {
                let v = map.y.sourceIndex(at: q)
                if v >= hole.y0 && v < hole.y1 { dy0 = min(dy0, q); dy1 = max(dy1, q + 1) }
            }
            // Verify every device pixel inside [dx0..<dx1, dy0..<dy1] maps strictly inside the all-zero hole.
            if dx0 < dx1, dy0 < dy1,
               (dx0..<dx1).allSatisfy({ let u = map.x.sourceIndex(at: $0); return u >= hole.x0 && u < hole.x1 }),
               (dy0..<dy1).allSatisfy({ let v = map.y.sourceIndex(at: $0); return v >= hole.y0 && v < hole.y1 }) {
                var pieces = [MetalSpriteGeometry]()
                if yp.lowerBound < dy0, let top = map.clippedToDevice(xp, yp.lowerBound..<dy0) { pieces.append(top) }
                if dy1 < yp.upperBound, let bot = map.clippedToDevice(xp, dy1..<yp.upperBound) { pieces.append(bot) }
                if xp.lowerBound < dx0, let lft = map.clippedToDevice(xp.lowerBound..<dx0, dy0..<dy1) { pieces.append(lft) }
                if dx1 < xp.upperBound, let rgt = map.clippedToDevice(dx1..<xp.upperBound, dy0..<dy1) { pieces.append(rgt) }
                if !pieces.isEmpty {
                    let need = pieces.reduce(0) { $0 + $1.indexBytes }
                    let limit = gpu.mappedLimits.queuedBytes
                    if need <= limit {
                        if pendingMapped + need > limit {
                            do { try flush() } catch { return false }
                        }
                        for piece in pieces {
                            guard append(.mapped(target, src, alpha, piece, blend: blend), to: canvas) else { return false }
                        }
                        hollowSpriteSplits += 1
                        return true
                    }
                }
            }
        }
        let limit = gpu.mappedLimits.queuedBytes
        guard map.indexBytes <= limit else { return false }
        // Queued index memory is bounded by submitting the earlier draws first. Order is kept.
        if pendingMapped + map.indexBytes > limit {
            do { try flush() } catch { return false }
        }
        let map = windowed && options.sampledWindows && blend == .over ? map.croppingToSampledTexels() : map
        guard let texture = sampled(src, map.crop, windowed: windowed, allowReclaim: canvas === main && blend == .over) else { return false }
        if !windowed && options.fastPipelines && blend == .over && alpha == 255,
           let sb = backings[src], !sb.writable, sb.opaque == nil {
            let opq = sb.isOpaque()
            gpu.markOpaque(src, opq)
            if opq { sb.onOpaqueInvalidated = { [weak gpu] in gpu?.markOpaque(src, false) } }
        }
        let placed = windowed ? map.rebased(x: map.crop.x - texture.crop.x, y: map.crop.y - texture.crop.y) : map
        return append(.mapped(target, texture.id, alpha, placed, blend: blend), to: canvas)
    }

    private func appendClipped(_ place: MetalBackingRect.Placement, clip: MetalBackingRect.Clip,
                               crop full: GPU.Crop, from src: Int, to canvas: CouchBitmapCanvas,
                               target: GPU.Target, alpha: UInt8, blend: GPU.Blend, windowed: Bool) -> Bool {
        switch place.visible(clip: clip, withinWidth: canvas.width, height: canvas.height) {
        case .empty: return true
        case .rect(let r):
            let x = r.x - place.left, y = r.y - place.top
            let part = GPU.Crop(x: full.x + x, y: full.y + y, width: r.width, height: r.height)
            let allowReclaim = options.fastCacheAdmission && canvas === main && blend == .over
            let largeOnly = options.fastCacheAdmission
            if !windowed && options.fastPipelines && blend == .over && alpha == 255,
               let sb = backings[src], !sb.writable, sb.opaque == nil {
                let opq = sb.isOpaque()
                gpu.markOpaque(src, opq)
                if opq { sb.onOpaqueInvalidated = { [weak gpu] in gpu?.markOpaque(src, false) } }
            }
            if windowed && options.sampledWindows && blend == .over {
                guard let texture = sampled(src, part, windowed: true, allowReclaim: allowReclaim, largeReclaimOnly: largeOnly) else { return false }
                return append(.cached(target, texture.id, r.x, r.y, alpha, crop: texture.crop, blend: blend), to: canvas)
            }
            guard let texture = sampled(src, full, windowed: windowed, allowReclaim: allowReclaim, largeReclaimOnly: largeOnly) else { return false }
            let crop = GPU.Crop(x: texture.crop.x + x, y: texture.crop.y + y, width: r.width, height: r.height)
            return append(.cached(target, texture.id, r.x, r.y, alpha, crop: crop, blend: blend), to: canvas)
        }
    }

    func image(_ id: Int, _ src: Int, _ sx: Double, _ sy: Double, _ sw: Double, _ sh: Double,
               _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double) -> Bool {
        guard id != src, let canvas = destination(id, clipRect: options.clippedDraws, allowingClip: options.lighterRoutes)
        else { return false }
        let s = canvas.state
        guard s.clipped == s.hasClipRect,
              !s.clipped || options.clippedDraws || (options.lighterRoutes && s.composite == .lighter)
        else { return false }
        let clip = s.deviceClip
        if clip == nil, hasTexture(src), let sprite = backings[src]?.canvas,
           let light = MetalLighter2x(canvas, sprite, dx, dy, dw, dh, sample: (sx, sy, sw, sh),
                                      outwardCrop: options.lighterRoutes) {
            return append(.cached(backings[id]!.target, src, light.x, light.y,
                                  light.alpha, crop: light.crop, blend: .lighter), to: canvas)
        }
        let place = MetalBackingRect.Placement(s.ctm, dx, dy, dw, dh)
        let rect = clip == nil
            ? MetalBackingRect(s.ctm, dx, dy, dw, dh, withinWidth: canvas.width, height: canvas.height) : nil
        let windowed = options.sampledWindows && backings[src].map { $0.deferred && $0.slot == .cached(src) } == true
        let blend = GPU.Blend(s.composite)
        if let sprite = backings[src]?.canvas, hasTexture(src) || windowed, s.filter == nil, let blend {
            let target = backings[id]!.target
            let alpha = UInt8((255 * s.alpha).rounded())
            if options.clippedDraws, let clip, let place, sw == Double(place.right - place.left), sh == Double(place.bottom - place.top),
               let u = Int(exactly: sx), let v = Int(exactly: sy) {
                // The whole sample is checked and sampled, the visible part is a sub-crop of it.
                let full = GPU.Crop(x: u, y: v, width: place.right - place.left, height: place.bottom - place.top)
                guard full.fits(sprite.width, sprite.height) else { return false }
                guard blend == .over || s.alpha == 0.5 || stableByte(255 * s.alpha) else { return false }
                return appendClipped(place, clip: clip, crop: full, from: src, to: canvas, target: target,
                                     alpha: alpha, blend: blend, windowed: windowed)
            }
            if let r = rect, sw == Double(r.width), sh == Double(r.height),
               let u = Int(exactly: sx), let v = Int(exactly: sy) {
                let crop = GPU.Crop(x: u, y: v, width: r.width, height: r.height)
                guard crop.fits(sprite.width, sprite.height) else { return false }
                guard blend == .over || s.alpha == 0.5 || stableByte(255 * s.alpha) else { return false }
                let allowReclaim = options.fastCacheAdmission && canvas === main && blend == .over
                let largeOnly = options.fastCacheAdmission
                if !windowed && options.fastPipelines && blend == .over && alpha == 255,
                   let sb = backings[src], !sb.writable, sb.opaque == nil {
                    let opq = sb.isOpaque()
                    gpu.markOpaque(src, opq)
                    if opq { sb.onOpaqueInvalidated = { [weak gpu] in gpu?.markOpaque(src, false) } }
                }
                guard let texture = sampled(src, crop, windowed: windowed, allowReclaim: allowReclaim, largeReclaimOnly: largeOnly) else { return false }
                return append(.cached(target, texture.id, r.x, r.y, alpha, crop: texture.crop, blend: blend), to: canvas)
            }
            let sample = (sx, sy, sw, sh)
            let allowQTAlpha = options.exactBlending && gpu.canBlendExactly
            let geometry: MetalSpriteGeometry?
            switch blend {
            case .over:
                geometry = MetalSpriteGeometry(s.ctm, dx, dy, dw, dh, sample, canvas, sprite, clip: clip,
                                               allowQuarterTurnAlpha: allowQTAlpha)
            case .lighter where options.lighterRoutes:
                geometry = MetalSpriteGeometry.exactLighter(canvas, sprite, dx, dy, dw, dh, sample: sample)
            default:
                return false
            }
            guard let map = geometry else {
                // A clip that leaves no pixel changes nothing, as on the CPU, but only for a draw the GPU would take.
                guard blend == .over, clip != nil,
                      MetalSpriteGeometry(s.ctm, dx, dy, dw, dh, sample, canvas, sprite,
                                          allowQuarterTurnAlpha: allowQTAlpha) != nil
                else { return false }
                return true
            }
            if allowQTAlpha && map.swapped && s.alpha < 1 && blend == .over {
                quarterTurnAlphaDraws += 1
            }
            return appendMapped(map, from: src, to: canvas, target: target, alpha: alpha, blend: blend, windowed: windowed)
        }
        guard clip == nil, let r = rect, sw == Double(r.width), sh == Double(r.height)
        else { return false }
        guard let source, source.width == main.width, source.height == main.height,
              s.alpha == 1, canvas === main, src == source.id, sx == 0, sy == 0, r.x == 0, r.y == 0,
              sw == Double(source.width), sh == Double(source.height),
              s.composite == .sourceOver || s.composite == .lighter else { return false }
        var sigma = 0.0
        if let filter = s.filter {
            guard s.ctm.isIdentity, filter.stages.count == 1, case .blur(let radius) = filter.stages[0],
                  (0...32).contains(radius) else { return false }
            sigma = radius
        }
        return append(.composite(sigma: sigma, blend: s.composite), to: main)
    }

    private func sampled(_ src: Int, _ crop: GPU.Crop, windowed: Bool, allowReclaim: Bool = false, largeReclaimOnly: Bool = false) -> (id: Int, crop: GPU.Crop)? {
        guard windowed else { return (src, crop) }
        guard let backing = backings[src] else {
            return nil
        }
        guard let hit = window(backing, crop, allowReclaim: allowReclaim, largeReclaimOnly: largeReclaimOnly) else {
            return nil
        }
        return (hit.window.id, hit.crop)
    }

    func unalignedClippedFill(_ dst: CouchBitmapCanvas, _ rect: CGRect, clip: MetalBackingRect.Clip) -> Bool {
        guard let backing = writableBacking(dst.id), backing.canvas === dst, let ctm = dst.ctx?.ctm,
              let size = CouchBitmapCanvas.bufferByteCount(width: dst.width, height: dst.height),
              size <= 8 * 1024 * 1024 else { return false }
        // Use Quartz's CTM for both the scratch draw and its dirty bounds. Repeated camera transforms can
        // accumulate different floating-point rounding in the canvas state and in the context.
        let toTopDown = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(dst.height))
        let transform = ctm.concatenating(toTopDown)
        let bounds = rect.applying(transform)
        guard [bounds.minX, bounds.minY, bounds.maxX, bounds.maxY].allSatisfy({ abs($0) <= 1_000_000 }) else {
            return false
        }
        let region = PixelBounds(bounds, width: dst.width, height: dst.height)
            .intersection(PixelBounds(x0: clip.x0, y0: clip.y0, x1: clip.x1, y1: clip.y1))
        if region.isEmpty { return true }
        let bytes = (region.x1 - region.x0) * (region.y1 - region.y0) * 4
        guard bytes <= 8 * 1024 * 1024 - rasterBytes else { return false }
        if options.fastFills,
           let coverage = MetalBackingRect.fractional(rect, transform, clip, dst.width, dst.height, exactEdges: true, fastEdges: true) {
            guard case .rect(let r) = coverage else {
                fastNativeFills += 1
                return true
            }
            if dst.state.fillA == 255 || dst.state.alpha == 1 {
                let s = dst.state
                let color = SIMD4(UInt8(s.fillR), UInt8(s.fillG), UInt8(s.fillB), UInt8((Double(s.fillA) * s.alpha).rounded()))
                if color.w == 0 { fastNativeFills += 1; return true }
                guard append(.fill(backing.target, r.x, r.y, r.width, r.height, color, blend: .over), to: dst) else { return false }
                fastNativeFills += 1
                return true
            }
            if let paint = clippedFillPaint(dst.state) {
                if paint.w == 0 { fastNativeFills += 1; return true }
                let op: GPU.Op = paint.w == 255
                    ? .fill(backing.target, r.x, r.y, r.width, r.height, paint, blend: .over)
                    : .exactFill(backing.target, r.x, r.y, r.width, r.height, paint)
                guard append(op, to: dst) else { return false }
                rasterBytes += r.width * r.height * 4
                fastNativeFills += 1
                return true
            }
        }
        let key = options.fastFills && bytes <= 2048 ? RectKey(dst, rect, clip) : nil
        let result: MetalRasterSource.ClippedDraw
        if let key, let hit = rectRasters[key] {
            trialRasterHits += 1
            gpu.noteCoverageHit(.unalignedClippedFill)
            result = hit
        } else {
            guard let built = gpu.measureAssist(.unalignedClippedFill, counted: { $0 != nil }, {
                MetalRasterSource.unalignedClippedFill(dst, rect, transform: transform, clip: clip,
                                                      region: region, scratch: reflectionScratch)
            }) else { return false }
            gpu.noteRaster()
            result = built
            if let key {
                if rectRasters.count == 512 { rectRasters.removeAll(keepingCapacity: true) }
                rectRasters[key] = result
            }
        }
        guard let pixels = result.raster else { return true }
        let paint = MetalPaintedMaskSource(x: pixels.x, y: pixels.y, width: pixels.width,
                                          height: pixels.height, paints: pixels.pixels)
        guard append(.paintedMask(backing.target, paint), to: dst) else { return false }
        rasterBytes += paint.paints.count
        return true
    }

    func reflectionFill(_ dst: CouchBitmapCanvas, _ rect: CGRect) -> Bool {
        let s = dst.state
        // Quartz can round antialiased rectangle edges differently when it blends directly onto the destination.
        guard !s.smooth || MetalBackingRect.Placement(s.ctm, rect.minX, rect.minY, rect.width, rect.height) != nil
        else { return false }
        guard dst === main, destination(dst.id, allowingClip: true) === dst,
              dst.width * dst.height * 4 <= 8 * 1024 * 1024 - rasterBytes,
              let result = gpu.measureAssist(.reflectionFill, counted: { $0 != nil }, {
                  MetalRasterSource.clippedFill(dst, rect, scratch: reflectionScratch)
              }) else { return false }
        return appendClippedRaster(result, to: dst) != nil
    }

    enum ReflectionFailure: String {
        case destination, queue, rasterBudget, observe, sourceNewer, append
    }
    private(set) var reflectionFailure: String?
    private(set) var reflectionPlanFailure: String?

    func reflection(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                    _ sample: CGRect, _ rect: CGRect, observingSource: Bool = false, restoreDrawCTM: Bool = false) -> Int? {
        func reject(_ reason: ReflectionFailure) -> Int? {
            reflectionFailure = reason.rawValue
            return nil
        }
        reflectionFailure = nil
        guard dst === main, destination(dst.id, allowingClip: true) === dst else { return reject(.destination) }
        guard pending.count < Self.maxPending else { return reject(.queue) }
        guard dst.width * dst.height * 4 <= 8 * 1024 * 1024 - rasterBytes else { return reject(.rasterBudget) }
        if observingSource, !hasCurrentCPUPixels(src.id) {
            do { try observe(src.id) } catch { return reject(.observe) }
        }
        guard hasCurrentCPUPixels(src.id) else { return reject(.sourceNewer) }
        guard let result = gpu.measureAssist(.reflectionImage, counted: { $0 != nil }, {
            MetalRasterSource.reflection(dst, src, sample, rect, scratch: reflectionScratch, restoreDrawCTM: restoreDrawCTM)
        }) else {
            reflectionFailure = reflectionScratch.failure?.rawValue ?? "clip"
            return nil
        }
        guard let bytes = appendClippedRaster(result, to: dst) else { return reject(.append) }
        return bytes
    }

    /// A mirrored reflection sampled from the resident source texture with Quartz's own pixel picks, or false with
    /// nothing queued. `admitSource` gives the source a texture only once the map is known to be usable.
    func nativeReflection(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas, _ sample: CGRect, _ rect: CGRect,
                          moving: Bool = false, mapped: Bool = true, extended: Bool = false, admitSource: () -> Bool) -> Bool {
        reflectionPlanFailure = "state"
        let s = dst.state
        guard dst === main, dst !== src, failure == nil, destination(dst.id, allowingClip: true) === dst,
              s.reflectionClip != nil, s.composite == .sourceOver, !s.smooth, s.filter == nil, !s.shadowActive,
              (0...1).contains(s.alpha), let target = backings[dst.id]?.target else { return false }
        var plan = NativeReflections.Plan.refused
        if moving {
            plan = movingReflections.imagePlan(dst, src, sample, rect, native: nativeReflections,
                                               scratch: reflectionScratch, nested: extended)
        }
        let movingDraw: Bool
        if case .draw = plan { movingDraw = true } else { movingDraw = false }
        if case .refused = plan, mapped {
            plan = nativeReflections.imagePlan(dst, src, sample, rect, scratch: reflectionScratch, croppedRamp: extended)
        }
        if extended, case .refused = plan {
            let arithmetic = moving ? movingReflections.lastRefusal?.rawValue ?? "unknown" : "off"
            let map = mapped ? nativeReflections.lastRefusal?.rawValue ?? "deferred" : "off"
            reflectionPlanFailure = "moving.\(arithmetic).mapped.\(map)"
        }
        switch plan {
        case .refused: return false
        case .empty:
            nativeReflections.noteEmptyDraw()
            return true
        case .draw(let bands):
            guard let alpha = nativeReflections.alphaPlan(s.alpha) else {
                reflectionPlanFailure = "alpha"
                nativeReflections.refuse(.alpha)
                movingReflections.noteRefusal(.alpha)
                return false
            }
            let total = bands.reduce(0) { $0 + $1.indexBytes }, limit = gpu.mappedLimits.queuedBytes
            guard total <= limit, bands.count <= Self.maxPending else {
                reflectionPlanFailure = total > limit ? "indexBudget" : "queue"
                nativeReflections.refuse(.budget)
                movingReflections.noteRefusal(.budget)
                return false
            }
            let resident = admitSource() && hasTexture(src.id) && backings[src.id]?.canvas === src
            guard resident || (extended && options.sampledWindows && windowable(src)) else {
                reflectionPlanFailure = "source"
                nativeReflections.refuse(.source)
                movingReflections.noteRefusal(.source)
                return false
            }
            if pendingMapped + total > limit || pending.count + bands.count > Self.maxPending {
                do { try flush() } catch { reflectionPlanFailure = "flush"; return false }
            }
            // Acquire a single window before queuing any band. A failed admission must leave the entire draw untouched.
            var texture = src.id, u = 0, v = 0
            if !resident {
                guard let first = bands.first else { reflectionPlanFailure = "empty"; return false }
                var right = 0, bottom = 0
                u = first.crop.x
                v = first.crop.y
                for band in bands {
                    u = min(u, band.crop.x)
                    v = min(v, band.crop.y)
                    right = max(right, band.crop.x + band.crop.width)
                    bottom = max(bottom, band.crop.y + band.crop.height)
                }
                let crop = GPU.Crop(x: u, y: v, width: right - u, height: bottom - v)
                guard let sample = sampled(src.id, crop, windowed: true, allowReclaim: options.fastCacheAdmission) else {
                    reflectionPlanFailure = "window"
                    nativeReflections.refuse(.source)
                    movingReflections.noteRefusal(.source)
                    return false
                }
                texture = sample.id
                u -= sample.crop.x
                v -= sample.crop.y
                readSites["reflection.window", default: 0] += 1
            }
            for band in bands {
                let placed = resident ? band : band.rebased(x: u, y: v)
                guard append(.mapped(target, texture, alpha.byte, placed.painting(alpha: alpha.exact), blend: .over),
                             to: dst) else { reflectionPlanFailure = "append"; return false }
            }
            reflectionPlanFailure = nil
            if movingDraw { movingReflections.noteDraw() }
            nativeReflections.noteImageDraw()
            return true
        }
    }

    /// A reflection fill drawn as plain GPU fills over Quartz's own footprint under the clip.
    func nativeReflectionFill(_ dst: CouchBitmapCanvas, _ rect: CGRect) -> Bool {
        let s = dst.state
        guard dst === main, failure == nil, destination(dst.id, allowingClip: true) === dst,
              s.reflectionClip != nil, s.fillPaint == nil, s.composite == .sourceOver, s.filter == nil,
              !s.shadowActive, let target = backings[dst.id]?.target else { return false }
        switch nativeReflections.fillPlan(dst, rect, scratch: reflectionScratch) {
        case .refused: return false
        case .empty:
            nativeReflections.noteEmptyDraw()
            return true
        case .draw(let bands):
            guard bands.count <= Self.maxPending else {
                nativeReflections.refuse(.budget)
                return false
            }
            guard let paint = nativeReflections.paintPlan(s) else {
                nativeReflections.refuse(.paint)
                return false
            }
            if pending.count + bands.count > Self.maxPending {
                do { try flush() } catch { return false }
            }
            if let color = paint.op {
                for band in bands {
                    guard append(.fill(target, band.x0, band.y0, band.x1 - band.x0, band.y1 - band.y0, color, blend: .over),
                                 to: dst) else { return false }
                }
            } else {
                // The fill op would premultiply differently. The mask op takes Quartz's own paint at full coverage.
                for band in bands {
                    let w = band.x1 - band.x0, h = band.y1 - band.y0
                    let mask = MetalMaskSource(x: band.x0, y: band.y0, width: w, height: h,
                                               coverage: [UInt8](repeating: 255, count: w * h), paint: paint.quartz)
                    guard append(.mask(target, mask), to: dst) else { return false }
                }
            }
            nativeReflections.noteFillDraw()
            return true
        }
    }

    private func appendClippedRaster(_ result: MetalRasterSource.ClippedDraw, to dst: CouchBitmapCanvas) -> Int? {
        gpu.noteRaster()
        guard let raster = result.raster else { return 0 }
        guard append(.raster(.destination, raster), to: dst) else { return nil }
        rasterBytes += raster.pixels.count
        return raster.pixels.count
    }

    private struct TransformKey: Equatable {
        let ctm: CGAffineTransform
        let clip, rect, sample: CGRect
        let source, destination: CGSize
    }

    private var lastTransform: (key: TransformKey, map: MetalSpriteGeometry, frame: Int)?

    func clippedTransform(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas, _ crop: GPU.Crop,
                          _ rect: CGRect, admitSource: () -> Bool) -> Bool {
        guard destination(dst.id, clipRect: true) === dst, let clip = dst.state.deviceClip,
              let target = backings[dst.id]?.target, let original = dst.ctx else { return false }
        let t = original.ctm.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(dst.height)))
        guard [t.a, t.b, t.c, t.d].allSatisfy({ abs($0) <= 16 }),
              abs(t.tx) <= 65536, abs(t.ty) <= 65536 else { return false }
        let region = PixelBounds(rect.applying(t), width: dst.width, height: dst.height)
            .intersection(PixelBounds(x0: clip.x0, y0: clip.y0, x1: clip.x1, y1: clip.y1))
        if region.isEmpty {
            readSites["clippedTransform.empty", default: 0] += 1
            return true
        }

        let map: MetalSpriteGeometry
        if let axes = MetalSpriteGeometry.quarterTurn(t, rect, crop, dst, clip) {
            map = axes
        } else {
            let key = TransformKey(ctm: original.ctm,
                                   clip: CGRect(x: clip.x0, y: clip.y0, width: clip.x1 - clip.x0, height: clip.y1 - clip.y0),
                                   rect: rect, sample: CGRect(x: crop.x, y: crop.y, width: crop.width, height: crop.height),
                                   source: CGSize(width: src.width, height: src.height),
                                   destination: CGSize(width: dst.width, height: dst.height))
            if let last = lastTransform, last.key == key {
                map = last.map
                readSites["clippedTransform.hits", default: 0] += 1
            } else {
                guard let measured = measureTransform(dst, src, crop, key, t, region) else { return false }
                map = measured
            }
            lastTransform = (key, map, frame)
        }
        guard map.indexBytes <= gpu.mappedLimits.queuedBytes, admitSource(), backings[src.id]?.canvas === src else {
            return false
        }
        let windowed = options.sampledWindows && backings[src.id]?.deferred == true
        guard hasTexture(src.id) || windowed,
              appendMapped(map, from: src.id, to: dst, target: target, alpha: 255, blend: .over, windowed: windowed)
        else { return false }
        readSites[map.perPixel ? "clippedTransform.measured" : "clippedTransform.quarterTurn", default: 0] += 1
        return true
    }

    /// Quartz resolves coverage and nearest-neighbour ties on a coordinate ramp. Neither live backing
    /// is inspected. Cache only geometry, so queued writes and later source mutations use normal texture ordering.
    private func measureTransform(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas, _ crop: GPU.Crop,
                                  _ key: TransformKey, _ t: CGAffineTransform, _ region: PixelBounds) -> MetalSpriteGeometry? {
        let rect = key.rect
        let pixels = (region.x1 - region.x0) * (region.y1 - region.y0)
        // Below half size Quartz may prefilter even with interpolation disabled. Bound the smallest singular value.
        let a = t.a * rect.width / CGFloat(crop.width), b = t.b * rect.width / CGFloat(crop.width)
        let c = t.c * rect.height / CGFloat(crop.height), d = t.d * rect.height / CGFloat(crop.height)
        let minimumScale = abs(hypot(a + d, b - c) - hypot(a - d, b + c)) / 2
        guard minimumScale > 0.5, dst.width * dst.height <= 2 << 20,
              MetalSpriteGeometry.alignedIndexBytes(words: 2 + pixels) <= min(4 << 20, gpu.mappedLimits.queuedBytes),
              let ramp = nativeReflections.ramp(src.width, src.height),
              let scratch = reflectionScratch.take(width: dst.width, height: dst.height),
              let context = scratch.ctx else { return nil }
        context.clip(to: key.clip)
        context.concatenate(t)
        scratch.state = dst.state
        scratch.applyStateToContext(context)
        guard context.ctm == key.ctm, context.boundingBoxOfClipPath == dst.ctx?.boundingBoxOfClipPath else { return nil }
        readSites["clippedTransform.setup", default: 0] += 1
        readSites["clippedTransform.setupPixels", default: 0] += pixels
        CouchCanvasEngine.drawImageSlow(dst: scratch, src: ramp.canvas, baseImg: ramp.image,
                                        sx: key.sample.minX, sy: key.sample.minY, sw: key.sample.width, sh: key.sample.height,
                                        dx: rect.minX, dy: rect.minY, dw: rect.width, dh: rect.height)
        defer { reflectionScratch.give(scratch, clearing: region) }
        return MetalSpriteGeometry.measuredPixels(scratch, region, crop)
    }

    var fractionalScratchStats: (builds: Int, reuses: Int, evictions: Int) {
        (fractionalScratch.pool.builds, fractionalScratch.pool.reuses, fractionalScratch.pool.evictions)
    }

    // The CPU patch is the next submission’s leading blit. Only the patch is current
    // when an older GPU draw owns the surrounding pixels. Keep that history GPU-owned.
    func preparePixelUpload(_ id: Int, full: Bool) {
        guard let backing = backings[id], !backing.deferred else { return }
        gpu.markOpaque(id, false)
        backing.referenced = true
        backing.invalidateSolidFills()
        backing.written = !full && backing.counters.gpuVersion > backing.counters.cpuVersion
    }

    // A miss still commits history. Retry display with no repeated drawing commands.
    @discardableResult
    func flush(present: GPU.Presentation? = nil) throws -> Bool {
        try flushOutcome(present: present).encoded
    }

    func flushOutcome(present: GPU.Presentation? = nil) throws -> (submitted: Bool, encoded: Bool) {
        if let failure { throw failure }
        do {
            try gpu.checkHealth()
            guard !pending.isEmpty || present != nil || !windowUploads.isEmpty
                || backings.values.contains(where: { $0.referenced }) else { return (false, false) }
            if present != nil { backings[main.id]?.referenced = true }
            let encoded: Bool
            let uploads = backings.values.compactMap { $0.upload() } + windowUploads
            let activeBudget = textureBudget?.admissionLimit() ?? limit
            do { encoded = try gpu.submit(pending, uploads: uploads, present: present, budgetLimit: activeBudget) }
            catch GPU.Failure.busy {
                retries += 1
                try gpu.drain()
                encoded = try gpu.submit(pending, uploads: uploads, present: present, budgetLimit: activeBudget)
            }
            for backing in backings.values {
                if backing.referenced { backing.lastUsed = frame }
                backing.committed()
            }
            for window in queuedWindows {
                window.queued = false
            }
            queuedWindows.removeAll(keepingCapacity: true)
            queuedSources.removeAll(keepingCapacity: true)
            windowUploads.removeAll(keepingCapacity: true)
            accepted += pending.count
            rasterBytes = 0
            pathMaskCache?.endBatch()
            pending.removeAll(keepingCapacity: true)
            pendingMapped = 0
            return (true, encoded)
        } catch {
            failure = error
            throw error
        }
    }

    func owns(_ id: Int) -> Bool { backings[id] != nil }

    func advanceFrame() {
        budgetEpoch &+= 1
        frame += 1
        reflectionScratch.endFrame()
        patternScratch.endFrame()
        additiveScratch.endFrame()
        nativeReflections.endFrame()
        movingReflections.endFrame()
        if let last = lastTransform, frame - last.frame >= ReflectionScratch.idleFrames { lastTransform = nil }
    }

    func takeDemand() -> CanvasTextureBudget.Demand {
        defer { demand = .init() }
        return demand
    }

    /// Frame-boundary eviction. Takes least recently used cached sources that are cold, clean,
    /// CPU-current and reconstructible from their canvas, and not read by any in-flight submission.
    /// It never waits and never reads back; a candidate that fails any test is counted and kept.
    func trim(excess: Int, coldFrames: Int) -> CanvasTextureBudget.TrimReport {
        var report = CanvasTextureBudget.TrimReport(remainingExcess: excess)
        guard failure == nil else { return report }
        if report.remainingExcess > 0 {
            let freedText = gpu.evictIdleTextMasks(needBytes: report.remainingExcess)
            if freedText > 0 {
                budgetEpoch &+= 1
                report.freedBytes += freedText
                report.remainingExcess = max(0, excess - report.freedBytes)
            }
        }
        while report.remainingExcess > 0 {
            let before = gpu.windowBytes
            guard evictOne() else { break }
            report.evicted += 1
            report.freedBytes += before - gpu.windowBytes
            report.remainingExcess = max(0, excess - report.freedBytes)
        }
        let candidates = backings.values.filter { !$0.deferred && $0.slot == .cached($0.canvas.id) }
            .sorted { ($0.lastUsed, $0.canvas.id) < ($1.lastUsed, $1.canvas.id) }
        for backing in candidates where report.remainingExcess > 0 {
            let canvas = backing.canvas
            let id = canvas.id
            func defer_(_ reason: CanvasTextureBudget.Deferral) { report.deferrals[reason, default: 0] += 1 }
            // A main-sized canvas could be rediscovered as the composite source, a different role.
            if source == nil, canvas.width == main.width, canvas.height == main.height { defer_(.mayBecomeSource); continue }
            if backing.referenced || backing.written || !backing.dirty.isNull { defer_(.pending); continue }
            if backing.counters.gpuVersion > backing.counters.cpuVersion { defer_(.gpuNewer); continue }
            if canvas.generation != backing.generation || canvas.bytes == nil { defer_(.notReconstructible); continue }
            if frame - backing.lastUsed < coldFrames { defer_(.hot); continue }
            guard gpu.isIdle(id), let bytes = gpu.cachedBytes(id), gpu.evictCached(id) else { defer_(.inFlight); continue }
            budgetEpoch &+= 1
            retire(backing)
            backings.removeValue(forKey: id)
            if backing.writable { cachedWritableUsage = nil }
            canvas.residentDamage = nil
            report.evicted += 1
            report.freedBytes += bytes
            report.remainingExcess = max(0, report.remainingExcess - bytes)
        }
        return report
    }

    func observe(_ id: Int, overwrite: Bool = false) throws {
        if let failure { throw failure }
        do {
            try gpu.checkHealth()
            guard let backing = backings[id] else { return }
            // A CPU write must not change the input of an already queued sample.
            if backing.referenced || queuedSources.contains(id) { try flush() }
            if !overwrite { try backing.observe(gpu) }
        } catch {
            failure = error
            throw error
        }
    }

    struct DiagnosticStageSnapshot {
        enum Source: String { case cpu, gpu }
        let label: String
        let canvasID: Int
        let width: Int
        let height: Int
        let source: Source
        let pixels: [UInt8]
        let successfulReclaims: Int
        let offscreenDraws: Int
        let packedMasks: Int
        let instancedSprites: Int
    }

    /// Opt-in diagnostic snapshot of a canvas's current premultiplied RGBA8 pixels without mutating
    /// CPU/GPU version ownership, dirty rects, or residency. Never invoked during normal rendering.
    func diagnosticCanvasRGBA(label: String, id: Int, canvas: CouchBitmapCanvas) throws -> DiagnosticStageSnapshot {
        if let failure { throw failure }
        try gpu.checkHealth()
        let m = gpu.metrics
        let offDraws = offscreenDraws[id] ?? 0
        if let backing = backings[id], !backing.deferred,
           backing.written || backing.counters.gpuVersion > backing.counters.cpuVersion {
            if !pending.isEmpty || !windowUploads.isEmpty || backings.values.contains(where: { $0.referenced }) {
                try flush(present: nil)
            }
            let bytes = try gpu.readback(target: backing.target)
            let post = gpu.metrics
            guard bytes.count == canvas.width * canvas.height * 4 else { throw GPU.Failure.unsupported }
            return DiagnosticStageSnapshot(
                label: label, canvasID: id, width: canvas.width, height: canvas.height,
                source: .gpu, pixels: bytes,
                successfulReclaims: successfulReclaims, offscreenDraws: offscreenDraws[id] ?? offDraws,
                packedMasks: post.packedMasks, instancedSprites: post.instancedSprites
            )
        }
        let bytes: [UInt8] = canvas.withReadPixels32 { ptr in
            guard let ptr else { return [] }
            return Array(UnsafeRawBufferPointer(start: ptr, count: canvas.width * canvas.height * 4))
        }
        guard bytes.count == canvas.width * canvas.height * 4 else { throw GPU.Failure.unsupported }
        return DiagnosticStageSnapshot(
            label: label, canvasID: id, width: canvas.width, height: canvas.height,
            source: .cpu, pixels: bytes,
            successfulReclaims: successfulReclaims, offscreenDraws: offDraws,
            packedMasks: m.packedMasks, instancedSprites: m.instancedSprites
        )
    }

    func retire(replacing id: Int) throws {
        try flush()
        try gpu.drain()
        for backing in backings.values where backing.canvas.id != id {
            try observe(backing.canvas.id)
        }
        for backing in backings.values { backing.canvas.residentDamage = nil }
        try gpu.dispose()
    }
}

extension CouchCanvasEngine {
    /// Diagnostic-only per-stage RGBA capture (offscreen source, post-composite, or later draws).
    /// Reads GPU directly when ahead without pulling the canvas back to CPU or perturbing residency.
    func captureDiagnosticStage(label: String, canvasID: Int? = nil) throws -> ImmediateMetalSession.DiagnosticStageSnapshot? {
        let id = canvasID ?? mainCanvasId
        guard let cv = stateCanvas(for: id), cv.width > 0, cv.height > 0 else { return nil }
        if let resident {
            return try resident.diagnosticCanvasRGBA(label: label, id: id, canvas: cv)
        }
        let bytes: [UInt8] = cv.withReadPixels32 { ptr in
            guard let ptr else { return [] }
            return Array(UnsafeRawBufferPointer(start: ptr, count: cv.width * cv.height * 4))
        }
        guard bytes.count == cv.width * cv.height * 4 else { return nil }
        return ImmediateMetalSession.DiagnosticStageSnapshot(
            label: label, canvasID: id, width: cv.width, height: cv.height,
            source: .cpu, pixels: bytes,
            successfulReclaims: 0, offscreenDraws: 0, packedMasks: 0, instancedSprites: 0
        )
    }

    func retireResident(replacing id: Int) -> Bool {
        guard let resident, resident.owns(id) else { return true }
        return acquireCPU(id, replacing: true)
    }

    func acquireCPU(_ id: Int, replacing: Bool = false, overwrite: Bool = false,
                    readDetail: @autoclosure () -> String = "", lighterMiss: ImmediateMetalSession.LighterImageResult? = nil, file: StaticString = #fileID, line: UInt = #line) -> Bool {
        do {
            if replacing, let resident {
                if resident.isCached(id) {
                    try resident.removeSprite(id)
                } else {
                    try resident.retire(replacing: id)
                    discovery?.retired(resident.gpu.metrics)
                    self.resident = nil
                }
            } else {
                let before = resident?.gpu.metrics
                try resident?.observe(id, overwrite: overwrite)
                if let resident, let before {
                    let after = resident.gpu.metrics
                    if after.readbacks != before.readbacks {
                        let state = stateCanvas(for: id)?.state
                        if let lighterMiss, let state {
                            let clip = state.hasClipRect ? "rect" : state.clipped ? "path" : "none"
                            resident.readSites["lighterImage.read.\(clip).\(lighterMiss.rawValue)", default: 0] += after.readbacks - before.readbacks
                        }
                        let key = "\(file):\(line).\(id).\(String(describing: state?.composite)).clip=\(state?.clipped == true).smooth=\(state?.smooth == true).shadow=\(state?.shadowActive == true).paint=\(state?.fillPaint != nil)"
                            + readDetail()
                        resident.readSites["read."+key, default: 0] += after.readbacks - before.readbacks
                        resident.readSites["wait."+key, default: 0] += after.waits - before.waits
                    }
                }
            }
            return true
        } catch {
            metalDegraded = true
            // Never expose stale pixels or replay work after a failed generation.
            if let context = JSContext.current() {
                context.exception = JSValue(newErrorFromMessage: "Canvas Metal failure: \(error)", in: context)
            }
            return false
        }
    }
}
