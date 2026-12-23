import Foundation
import CoreGraphics
import CoreText
import ImageIO
import JavaScriptCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

enum CanvasPatternRepetition: Int {
    case repeatBoth = 0
    case repeatX = 1
    case repeatY = 2
    case noRepeat = 3
}

final class PatternLifetimeCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count: Int = 0

    var liveCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func increment() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    func decrement() {
        lock.lock()
        count = max(0, count - 1)
        lock.unlock()
    }
}

final class CanvasPattern {
    let image: CGImage
    let repetition: CanvasPatternRepetition
    // Pattern-local transform (DOMMatrix 2D) applied on top of the pattern's own user-space flip. Identity by
    // default; `setTransform(matrix)` on the JS side updates it without touching the context CTM.
    var transform: CGAffineTransform
    private weak var counter: PatternLifetimeCounter?

    lazy var isOpaqueBitmap: Bool = {
        guard (1...256).contains(image.width), (1...256).contains(image.height),
              image.bitsPerComponent == 8, image.bitsPerPixel == 32,
              image.bitmapInfo == CouchBitmapCanvas.bitmapInfo,
              image.bytesPerRow >= image.width * 4,
              let data = image.dataProvider?.data, let pixels = CFDataGetBytePtr(data),
              CFDataGetLength(data) >= image.bytesPerRow * image.height
        else { return false }
        for row in 0..<image.height {
            for column in 0..<image.width where pixels[row * image.bytesPerRow + column * 4 + 3] != 255 {
                return false
            }
        }
        return true
    }()

    init(
        image: CGImage,
        repetition: CanvasPatternRepetition,
        transform: CGAffineTransform = .identity,
        counter: PatternLifetimeCounter? = nil
    ) {
        self.image = image
        self.repetition = repetition
        self.transform = transform
        self.counter = counter
        counter?.increment()
    }

    deinit {
        counter?.decrement()
    }
}

public struct CanvasFrameTiming: Equatable, Sendable {
    public var rasterMs: Double
    public var avgRasterMs: Double
    public var surfaceWaitMs: Double
    public var avgSurfaceWaitMs: Double
    public var surfaceWaitCount: Int
    public var surfaceFallbackCount: Int

    public init(
        rasterMs: Double = 0,
        avgRasterMs: Double = 0,
        surfaceWaitMs: Double = 0,
        avgSurfaceWaitMs: Double = 0,
        surfaceWaitCount: Int = 0,
        surfaceFallbackCount: Int = 0
    ) {
        self.rasterMs = rasterMs
        self.avgRasterMs = avgRasterMs
        self.surfaceWaitMs = surfaceWaitMs
        self.avgSurfaceWaitMs = avgSurfaceWaitMs
        self.surfaceWaitCount = surfaceWaitCount
        self.surfaceFallbackCount = surfaceFallbackCount
    }
}

public final class CouchCanvasEngine {
    var discovery: CanvasMetalDiscovery?
    var resident: ImmediateMetalSession?
    var metalPresenter: ResidentMetalPresenter?
    var metalConfig: CouchMetalCanvasConfig = .disabled
    var metalDegraded: Bool = false
    var canvases: [CouchBitmapCanvas?] = [nil, nil]
    var freeIds: [Int] = []
    var nextId: Int = 2
    /// Minimum offscreen canvas ID valid for the current engine epoch; advances monotonically on `reset()`.
    var minOffscreenId: Int = 2
    public private(set) var mainCanvasId: Int = 1
    /// Monotonic reset epoch exposed to the JS shim (`__CK_C_GEN`) so JS-side image caches invalidate across `reset()`.
    var resetEpoch: Int = 1
    let prefersIOSurface: Bool
    public var frameTimingEnabled: Bool = false
    var rasterTicks: UInt64 = 0
    var qrCacheHitCount = 0
    private var presentedFrameCount: Int = 0
    private var windowStartRasterTicks: UInt64 = 0
    private var windowStartSurfaceWaitTicks: UInt64 = 0
    /// Default maximum number of active offscreen canvases allowed concurrently per engine.
    public static let defaultMaxOffscreenCanvases = 256
    /// Maximum encoded image byte payload accepted by `loadImageFromData` / `__CK_C_LOAD_IMAGE_BYTES` (64 MiB).
    static let maxEncodedImageBytes = 64 << 20
    /// Default maximum number of active `CanvasPattern` snapshots allowed concurrently per engine.
    public static let defaultMaxPatterns = 256
    /// Maximum active offscreen canvases permitted concurrently on this engine.
    public var maxOffscreenCanvases: Int = defaultMaxOffscreenCanvases {
        didSet {
            if maxOffscreenCanvases < 0 { maxOffscreenCanvases = 0 }
        }
    }
    /// Maximum active `CanvasPattern` snapshots permitted concurrently on this engine.
    public var maxPatterns: Int = defaultMaxPatterns {
        didSet {
            if maxPatterns < 0 { maxPatterns = 0 }
        }
    }
    /// Number of currently allocated offscreen canvas slots (excluding `mainCanvasId`).
    private(set) var activeOffscreenCanvasCount: Int = 0
    var offscreenLiveCount: Int = 0
    var offscreenPeakCount: Int = 0
    var offscreenByteTotal: Int = 0
    // createPattern snapshots, released by the shim's FinalizationRegistry when the CanvasPattern is collected.
    var patterns: [Int: CanvasPattern] = [:]
    let patternCounter = PatternLifetimeCounter()
    /// Total live `CanvasPattern` snapshots retained by `patterns` or any current/saved `CanvasPaint` state.
    var livePatternCount: Int { max(patterns.count, patternCounter.liveCount) }
    var nextPatternId: Int = 1
    // Dedicated unclipped developer-error overlay canvas composited at present time without touching mainCanvas.
    var devOverlayCanvasId: Int = 0
    public var hasDevOverlay: Bool { devOverlayCanvasId > 0 }
    private var devOverlayDirty: Bool = false
    private var devOverlayComposite: CouchBitmapCanvas?
    // Recorded static Canvas2D display lists, released explicitly via dispose() or FinalizationRegistry.
    var drawLists: [Int: CouchDrawList] = [:]
    var nextDrawListId: Int = 1
    /// Largest path-batch run buffered for a recorder; tests use it to check the buffer stays within one list.
    var pathBatchRecordedWordsHighWater: Int = 0

    /// Opt-in command batching: the shim queues consecutive fillRect, drawImage, fillStyle and globalAlpha calls in
    /// its path queue and crosses once per run instead of once per call. Configured via `MetalRendererOptions`
    /// before `install(into:)` (requires path batching enabled).
    var drawBatchEnabled: Bool = false

    /// Queue live graphics state alongside draws. Requires `drawBatchEnabled` and must be set before `install(into:)`.
    var drawStateBatchEnabled: Bool = false

    /// JS-to-Swift crossings spent on the batchable draw commands, and the commands that rode in a batch.
    struct DrawBatchCounters: Equatable {
        /// Single-command crossings (`__CK_C_FILL_RECT`, `__CK_C_DRAW_IMG`, `__CK_C_SET_FILL`, `__CK_C_SET_ALPHA`).
        var directCrossings = 0
        /// Queue crossings that carried at least one of those commands.
        var batchCrossings = 0
        /// Commands executed from queues.
        var batchedCommands = 0
        /// All crossings these commands cost.
        var crossings: Int { directCrossings + batchCrossings }
    }
    var drawBatchCounters = DrawBatchCounters()
    weak var drawBatchContext: JSContext?

    /// Runs queued draw commands, so native reads of canvas pixels see every draw made so far.
    func flushQueuedDraws() {
        guard drawBatchEnabled, let flush = drawBatchContext?.objectForKeyedSubscript("__CK_FLUSH_DRAWS"),
              !flush.isUndefined else { return }
        flush.call(withArguments: [])
    }
    var drawListGeneration: UInt64 = 1
    var nextCanvasGeneration: UInt64 = 1
    var canvasGenerations: [UInt64] = [0, 0]

    public init(prefersIOSurface: Bool = true) {
        self.prefersIOSurface = prefersIOSurface
    }

    @inline(__always)
    func measureRaster<T>(_ body: () -> T) -> T {
        guard frameTimingEnabled else {
            return body()
        }
        let t0 = mach_absolute_time()
        defer { rasterTicks &+= mach_absolute_time() &- t0 }
        return body()
    }

    public func metrics() -> CanvasMetrics {
        let main = stateCanvas(for: mainCanvasId)
        return CanvasMetrics(
            offscreenCount: offscreenLiveCount,
            peakOffscreenCount: offscreenPeakCount,
            mainCanvasBytes: main?.allocatedBytes ?? 0,
            offscreenBytes: offscreenByteTotal,
            usesIOSurface: main?.usesIOSurface ?? false
        )
    }

    public func frameTiming() -> CanvasFrameTiming {
        let main = stateCanvas(for: mainCanvasId)
        let totalRasterMs = CouchMachClock.ticksToMs(rasterTicks)
        let totalWaitMs = CouchMachClock.ticksToMs(main?.surfaceWaitTicks ?? 0)
        let denom = Double(max(1, presentedFrameCount))
        return CanvasFrameTiming(
            rasterMs: totalRasterMs,
            avgRasterMs: totalRasterMs / denom,
            surfaceWaitMs: totalWaitMs,
            avgSurfaceWaitMs: totalWaitMs / denom,
            surfaceWaitCount: main?.surfaceWaitCount ?? 0,
            surfaceFallbackCount: main?.surfaceFallbackCount ?? 0
        )
    }

    public func consumeFrameTimingWindow(frames: Int) -> CanvasFrameTiming {
        let main = stateCanvas(for: mainCanvasId)
        let curRaster = rasterTicks
        let curWait = main?.surfaceWaitTicks ?? 0
        let deltaRaster = curRaster >= windowStartRasterTicks ? (curRaster - windowStartRasterTicks) : curRaster
        let deltaWait = curWait >= windowStartSurfaceWaitTicks ? (curWait - windowStartSurfaceWaitTicks) : curWait
        windowStartRasterTicks = curRaster
        windowStartSurfaceWaitTicks = curWait
        let denom = Double(max(1, frames))
        return CanvasFrameTiming(
            rasterMs: CouchMachClock.ticksToMs(curRaster),
            avgRasterMs: CouchMachClock.ticksToMs(deltaRaster) / denom,
            surfaceWaitMs: CouchMachClock.ticksToMs(curWait),
            avgSurfaceWaitMs: CouchMachClock.ticksToMs(deltaWait) / denom,
            surfaceWaitCount: main?.surfaceWaitCount ?? 0,
            surfaceFallbackCount: main?.surfaceFallbackCount ?? 0
        )
    }

    public func resetFrameTiming() {
        rasterTicks = 0
        presentedFrameCount = 0
        windowStartRasterTicks = 0
        windowStartSurfaceWaitTicks = 0
        stateCanvas(for: mainCanvasId)?.resetSurfaceTelemetry()
    }

    func notePresentedFrame() {
        presentedFrameCount += 1
    }

    // Runs a mutation of the canvas at `id` and folds its allocation delta into the O(1) offscreen counters.
    // An offscreen canvas counts as live while it owns a pixel buffer.
    func trackingOffscreen(_ id: Int, _ mutate: () -> Void) {
        guard id != mainCanvasId else {
            mutate()
            return
        }
        let before = stateCanvas(for: id)?.allocatedBytes ?? 0
        mutate()
        let after = stateCanvas(for: id)?.allocatedBytes ?? 0
        offscreenByteTotal += after - before
        if before == 0 && after > 0 {
            offscreenLiveCount += 1
            offscreenPeakCount = max(offscreenPeakCount, offscreenLiveCount)
        } else if before > 0 && after == 0 {
            offscreenLiveCount -= 1
        }
    }

    func allocateCanvasGeneration(for id: Int) -> UInt64 {
        let gen = nextCanvasGeneration
        nextCanvasGeneration &+= 1
        if id >= canvasGenerations.count {
            canvasGenerations.append(contentsOf: repeatElement(0, count: id - canvasGenerations.count + 1))
        }
        canvasGenerations[id] = gen
        return gen
    }

    func currentCanvasGeneration(for id: Int) -> UInt64 {
        if id >= 0 && id < canvasGenerations.count && canvasGenerations[id] != 0 {
            return canvasGenerations[id]
        }
        return allocateCanvasGeneration(for: id)
    }

    func canAllocateOffscreenCanvas() -> Bool {
        activeOffscreenCanvasCount < max(0, maxOffscreenCanvases)
    }

    func allocateOffscreenCanvasId() -> Int? {
        guard canAllocateOffscreenCanvas() else { return nil }
        if let reused = freeIds.popLast() {
            return reused
        }
        guard nextId < CouchDrawList.maxListId else { return nil }
        let id = nextId
        nextId += 1
        return id
    }

    func createOffscreenCanvas() -> Int {
        guard let id = allocateOffscreenCanvasId() else { return 0 }
        let gen = allocateCanvasGeneration(for: id)
        trackingOffscreen(id) {
            setCanvas(makeCanvas(id: id, generation: gen), for: id)
        }
        guard stateCanvas(for: id) != nil else {
            freeIds.append(id)
            return 0
        }
        return id
    }

    /// Releases all canvases, cached pattern snapshots, and recorded draw lists, restoring full creation
    /// capacity while preserving engine configuration and Metal setup.
    public func reset() {
        flushQueuedDraws()
        if let route = resident {
            do {
                try route.retire(replacing: -1)
            } catch {
                metalDegraded = true
            }
            discovery?.retired(route.gpu.metrics)
            resident = nil
        }
        invalidateDrawLists()
        for id in canvases.indices {
            guard let cv = canvases[id] else { continue }
            cv.freeBuffer()
            _ = allocateCanvasGeneration(for: id)
            canvases[id] = nil
        }
        canvases.removeAll(keepingCapacity: false)
        canvasGenerations.removeAll(keepingCapacity: false)
        freeIds.removeAll(keepingCapacity: false)
        // Keep `mainCanvasId`, `minOffscreenId`, `nextId`, and `nextPatternId` strictly monotonic across
        // `reset()` so stale JS handles (including a pre-reset main `CanvasRenderingContext2D`) can never
        // collide with or mutate newly allocated canvases or patterns.
        if nextId < CouchDrawList.maxListId {
            mainCanvasId = nextId
            nextId += 1
        }
        minOffscreenId = nextId
        resetEpoch &+= 1
        activeOffscreenCanvasCount = 0
        offscreenLiveCount = 0
        offscreenPeakCount = 0
        offscreenByteTotal = 0
        patterns.removeAll(keepingCapacity: false)
        devOverlayCanvasId = 0
        devOverlayDirty = false
        devOverlayComposite = nil
    }

    func makeCanvas(id: Int, generation: UInt64? = nil) -> CouchBitmapCanvas {
        let isMain = id == mainCanvasId
        let cv = CouchBitmapCanvas(id: id, doubleBuffered: isMain, prefersIOSurface: isMain && prefersIOSurface)
        cv.generation = generation ?? currentCanvasGeneration(for: id)
        return cv
    }

    // (family, size, bold, italic) key -> resolved CTFont, so measureText and glyph-run building stay O(1) across
    // Cache CTFont instances by (family, size, weight, italic, tabularNums) so fillText/measureText don't
    // rebuild descriptors every call. Capped at 128 entries to keep multi-weight games at ~100% hit rate.
    private final class LockedCache<Key: Hashable, Value>: @unchecked Sendable {
        private let lock = NSLock()
        private let limit: Int
        private var storage: [Key: Value] = [:]

        init(limit: Int) {
            self.limit = limit
        }

        func get(_ key: Key) -> Value? {
            lock.lock()
            defer { lock.unlock() }
            return storage[key]
        }

        func set(_ value: Value, forKey key: Key) {
            lock.lock()
            if storage.count >= limit { storage.removeAll(keepingCapacity: true) }
            storage[key] = value
            lock.unlock()
        }

        func removeAll() {
            lock.lock()
            storage.removeAll(keepingCapacity: true)
            lock.unlock()
        }
    }

    private struct FontKey: Hashable {
        let family: String
        let size: Double
        let weight: Int
        let italic: Bool
        let tabularNums: Bool
    }
    private static let fontCache = LockedCache<FontKey, CTFont>(limit: 128)

    /// Registers a bundled or filesystem `.ttf` / `.otf` font for the current process and returns its family name.
    @discardableResult
    public static func registerFont(at path: String) -> String? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let fm = FileManager.default
        let candidates: [URL] = [
            URL(fileURLWithPath: trimmed),
            Bundle.main.bundleURL.appendingPathComponent(trimmed),
            Bundle.main.resourceURL?.appendingPathComponent(trimmed),
            URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent(trimmed),
        ].compactMap { $0 }
        guard let url = candidates.first(where: { fm.fileExists(atPath: $0.path) }) else { return nil }
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        guard let descs = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              let first = descs.first,
              let family = CTFontDescriptorCopyAttribute(first, kCTFontFamilyNameAttribute) as? String else {
            return nil
        }
        fontCache.removeAll()
        textLineCache.removeAll()
        return family
    }

    private static func ctWeightValue(for cssWeight: Int) -> CGFloat {
        switch cssWeight {
        case ...150: return -0.80 // ultraLight
        case 151...250: return -0.60 // thin
        case 251...350: return -0.40 // light
        case 351...450: return 0.00 // regular
        case 451...550: return 0.23 // medium
        case 551...650: return 0.30 // semibold
        case 651...750: return 0.40 // bold
        case 751...850: return 0.56 // heavy
        default: return 0.62 // black
        }
    }

    private static func makeSystemFont(design: String, size: CGFloat, weight: Int) -> CTFont {
        #if os(macOS)
        let nsWeight: NSFont.Weight
        switch weight {
        case ...150: nsWeight = .ultraLight
        case 151...250: nsWeight = .thin
        case 251...350: nsWeight = .light
        case 351...450: nsWeight = .regular
        case 451...550: nsWeight = .medium
        case 551...650: nsWeight = .semibold
        case 651...750: nsWeight = .bold
        case 751...850: nsWeight = .heavy
        default: nsWeight = .black
        }
        let sysDesign: NSFontDescriptor.SystemDesign
        switch design {
        case "rounded": sysDesign = .rounded
        case "serif": sysDesign = .serif
        case "mono": sysDesign = .monospaced
        default: sysDesign = .default
        }
        let base = NSFont.systemFont(ofSize: size, weight: nsWeight)
        if let desc = base.fontDescriptor.withDesign(sysDesign), let designed = NSFont(descriptor: desc, size: size) {
            return designed as CTFont
        }
        return base as CTFont
        #else
        let uiWeight: UIFont.Weight
        switch weight {
        case ...150: uiWeight = .ultraLight
        case 151...250: uiWeight = .thin
        case 251...350: uiWeight = .light
        case 351...450: uiWeight = .regular
        case 451...550: uiWeight = .medium
        case 551...650: uiWeight = .semibold
        case 651...750: uiWeight = .bold
        case 751...850: uiWeight = .heavy
        default: uiWeight = .black
        }
        let sysDesign: UIFontDescriptor.SystemDesign
        switch design {
        case "rounded": sysDesign = .rounded
        case "serif": sysDesign = .serif
        case "mono": sysDesign = .monospaced
        default: sysDesign = .default
        }
        let base = UIFont.systemFont(ofSize: size, weight: uiWeight)
        if let desc = base.fontDescriptor.withDesign(sysDesign) {
            return UIFont(descriptor: desc, size: size) as CTFont
        }
        return base as CTFont
        #endif
    }

    private static func resolveBaseFont(familyList: String, size: CGFloat, weight: Int) -> CTFont {
        let candidates = familyList
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'"))) }
            .filter { !$0.isEmpty }
        let list = candidates.isEmpty ? ["sans-serif"] : candidates

        for candidate in list {
            let lower = candidate.lowercased()
            if lower == "ui-rounded" || lower == "sf pro rounded" || lower == "rounded" {
                return makeSystemFont(design: "rounded", size: size, weight: weight)
            }
            if lower == "ui-serif" || lower == "serif" || lower == "new york" {
                return makeSystemFont(design: "serif", size: size, weight: weight)
            }
            if lower == "ui-monospace" || lower == "monospace" || lower == "sf mono" {
                return makeSystemFont(design: "mono", size: size, weight: weight)
            }
            if lower == "system-ui" || lower == "-apple-system" || lower == "sans-serif" || lower == "sf pro" || lower == "sf pro display" || lower == "sf pro text" {
                return makeSystemFont(design: "default", size: size, weight: weight)
            }
            // Try resolving named family with requested weight traits.
            var traits: [CFString: Any] = [kCTFontWeightTrait: ctWeightValue(for: weight)]
            if weight >= 600 {
                traits[kCTFontSymbolicTrait] = CTFontSymbolicTraits.traitBold.rawValue
            }
            let attrs: [CFString: Any] = [
                kCTFontFamilyNameAttribute: candidate,
                kCTFontTraitsAttribute: traits,
            ]
            let desc = CTFontDescriptorCreateWithAttributes(attrs as CFDictionary)
            let matched = CTFontCreateWithFontDescriptor(desc, size, nil)
            let matchedFamily = (CTFontCopyFamilyName(matched) as String).lowercased()
            let matchedName = (CTFontCopyPostScriptName(matched) as String).lowercased()
            if matchedFamily == lower || matchedName == lower || matchedFamily.contains(lower) || matchedName.contains(lower.replacingOccurrences(of: " ", with: "")) {
                return matched
            }
        }
        return makeSystemFont(design: "default", size: size, weight: weight)
    }

    private static func makeFont(family: String, size: Double, weight: Int, italic: Bool, tabularNums: Bool) -> CTFont {
        let clampedWeight = max(100, min(900, weight))
        let clampedSize = CouchBitmapCanvas.clampedFontSize(size)
        let key = FontKey(family: family, size: clampedSize, weight: clampedWeight, italic: italic, tabularNums: tabularNums)
        if let cached = fontCache.get(key) {
            return cached
        }

        let sz = CGFloat(max(1.0, clampedSize))
        var font = resolveBaseFont(familyList: family, size: sz, weight: clampedWeight)
        if italic {
            var traits = CTFontGetSymbolicTraits(font)
            traits.insert(.traitItalic)
            if let italicised = CTFontCreateCopyWithSymbolicTraits(font, sz, nil, traits, .traitItalic) {
                font = italicised
            } else {
                var slant = CGAffineTransform(a: 1, b: 0, c: CGFloat(tan(0.2)), d: 1, tx: 0, ty: 0)
                font = CTFontCreateCopyWithAttributes(font, sz, &slant, nil)
            }
        }
        if tabularNums {
            let desc = CTFontCopyFontDescriptor(font)
            let tabDesc = CTFontDescriptorCreateCopyWithFeature(
                desc,
                NSNumber(value: kNumberSpacingType),
                NSNumber(value: kMonospacedNumbersSelector)
            )
            font = CTFontCreateWithFontDescriptor(tabDesc, sz, nil)
        }

        fontCache.set(font, forKey: key)
        return font
    }

    // Shaped lines keyed by everything that affects them, so a HUD redrawing the same strings each frame skips
    // CoreText shaping. Cleared wholesale when full; steady-state HUDs reuse a few dozen entries.
    private struct TextLineKey: Hashable {
        let text: String
        let font: FontKey
        let rgba: UInt32
        let letterSpacing: Double
    }
    private static let textLineCache = LockedCache<TextLineKey, CTLine>(limit: 512)

    static func makeTextLine(_ text: String, state: CouchBitmapCanvas.GState, isStroke: Bool) -> CTLine {
        let ri = isStroke ? state.strokeR : state.fillR, gi = isStroke ? state.strokeG : state.fillG
        let bi = isStroke ? state.strokeB : state.fillB, ai = isStroke ? state.strokeA : state.fillA
        let clampedSize = CouchBitmapCanvas.clampedFontSize(state.fontSize)
        let clampedSpacing = CouchBitmapCanvas.clampedLetterSpacing(state.letterSpacing)
        let key = TextLineKey(
            text: text,
            font: FontKey(family: state.fontFamily, size: clampedSize, weight: state.fontWeight,
                          italic: state.fontItalic, tabularNums: state.tabularNums),
            rgba: UInt32(ri & 0xFF) | UInt32(gi & 0xFF) << 8 | UInt32(bi & 0xFF) << 16 | UInt32(ai & 0xFF) << 24,
            letterSpacing: clampedSpacing)
        if let cached = textLineCache.get(key) { return cached }
        let line = shapeTextLine(text, state: state, isStroke: isStroke)
        textLineCache.set(line, forKey: key)
        return line
    }

    private static func shapeTextLine(_ text: String, state: CouchBitmapCanvas.GState, isStroke: Bool) -> CTLine {
        let font = makeFont(family: state.fontFamily, size: state.fontSize, weight: state.fontWeight, italic: state.fontItalic, tabularNums: state.tabularNums)
        let r = CGFloat(isStroke ? state.strokeR : state.fillR) / 255.0
        let g = CGFloat(isStroke ? state.strokeG : state.fillG) / 255.0
        let b = CGFloat(isStroke ? state.strokeB : state.fillB) / 255.0
        let a = CGFloat(isStroke ? state.strokeA : state.fillA) / 255.0
        let color = CGColor(colorSpace: CouchBitmapCanvas.colorSpace, components: [r, g, b, a])!
        var attrs: [CFString: Any] = [
            kCTFontAttributeName: font,
            kCTForegroundColorAttributeName: color,
        ]
        // kCTKernAttributeName is tracking-like: the glue between each pair of glyphs. It's the only knob CoreText
        // offers for extra inter-glyph space and it's what measureText and CTLineDraw both honor, so rendered
        // width and `TextMetrics.width` stay in lockstep across every text path.
        let spacing = CouchBitmapCanvas.clampedLetterSpacing(state.letterSpacing)
        if spacing != 0 {
            attrs[kCTKernAttributeName] = spacing
        }
        let attrStr = CFAttributedStringCreate(kCFAllocatorDefault, text as CFString, attrs as CFDictionary)!
        return CTLineCreateWithAttributedString(attrStr)
    }

    // stops: [offset, r, g, b, a]* (0-255 color components). Stops are stably sorted by offset; a single stop
    // paints solid and no stops paint transparent black, matching Canvas2D.
    static func makeGradient(stops: [Double]) -> CGGradient {
        var entries: [(offset: Double, rgba: [CGFloat], order: Int)] = []
        let count = stops.count / 5
        entries.reserveCapacity(max(2, count))
        for i in 0..<count {
            let base = i * 5
            let rgba = (1...4).map { CGFloat(max(0, min(255, stops[base + $0]))) / 255.0 }
            entries.append((max(0, min(1, stops[base])), rgba, i))
        }
        entries.sort { $0.offset != $1.offset ? $0.offset < $1.offset : $0.order < $1.order }
        if entries.isEmpty {
            entries = [(0, [0, 0, 0, 0], 0), (1, [0, 0, 0, 0], 1)]
        } else if entries.count == 1 {
            entries = [(0, entries[0].rgba, 0), (1, entries[0].rgba, 1)]
        }
        let comps = entries.flatMap { $0.rgba }
        let locs = entries.map { CGFloat($0.offset) }
        return CGGradient(colorSpace: CouchBitmapCanvas.colorSpace, colorComponents: comps, locations: locs, count: entries.count)!
    }

    @inline(__always)
    func canvas(for id: Int) -> CouchBitmapCanvas? {
        guard resident == nil || acquireCPU(id) else { return nil }
        return stateCanvas(for: id)
    }

    @inline(__always)
    func stateCanvas(for id: Int) -> CouchBitmapCanvas? {
        guard id >= 0 && id < canvases.count else { return nil }
        return canvases[id]
    }

    func setCanvas(_ cv: CouchBitmapCanvas?, for id: Int) {
        guard id >= 0, resident == nil || retireResident(replacing: id) else { return }
        let wasActive = id != mainCanvasId && id < canvases.count && canvases[id] != nil
        if cv == nil {
            if id < canvases.count { canvases[id] = nil }
            if wasActive { activeOffscreenCanvasCount -= 1 }
            return
        }
        if id >= canvases.count {
            canvases.append(contentsOf: repeatElement(nil, count: id - canvases.count + 1))
        }
        canvases[id] = cv
        if id != mainCanvasId && !wasActive { activeOffscreenCanvasCount += 1 }
    }

    func setDevOverlayCanvas(_ id: Int) {
        let next = id > 0 ? id : 0
        if devOverlayCanvasId != next {
            devOverlayCanvasId = next
            devOverlayDirty = true
            if next == 0 {
                devOverlayComposite = nil
                canvas(for: mainCanvasId)?.markDirty()
            }
        } else if next > 0 {
            devOverlayDirty = true
        }
    }

    private func compositeMainWithDevOverlay(onlyIfDirty: Bool) -> CGImage? {
        guard devOverlayCanvasId > 0,
              let overlay = canvas(for: devOverlayCanvasId),
              overlay.width > 0, overlay.height > 0 else {
            guard let main = canvas(for: mainCanvasId), main.width > 0, main.height > 0 else { return nil }
            return onlyIfDirty ? main.presentImage() : main.snapshotImage()
        }
        guard let main = canvas(for: mainCanvasId), main.width > 0, main.height > 0 else {
            // Main canvas is inaccessible (e.g. after a failed Metal retirement kept stale CPU backing
            // protected); present the standalone CPU error overlay so the TV is never left blank.
            if onlyIfDirty && !overlay.dirty && !devOverlayDirty {
                return nil
            }
            devOverlayDirty = false
            return onlyIfDirty ? overlay.presentImage() : overlay.snapshotImage()
        }
        if onlyIfDirty && !main.dirty && !overlay.dirty && !devOverlayDirty {
            return nil
        }
        guard let mainImg = main.snapshotImage(), let overlayImg = overlay.snapshotImage() else {
            return nil
        }
        let comp: CouchBitmapCanvas
        if let existing = devOverlayComposite, existing.width == main.width, existing.height == main.height {
            comp = existing
        } else {
            let fresh = CouchBitmapCanvas(id: -1, doubleBuffered: false, prefersIOSurface: false)
            fresh.resize(w: main.width, h: main.height)
            devOverlayComposite = fresh
            comp = fresh
        }
        guard let c = comp.ctx else { return overlayImg }
        let rect = CGRect(x: 0, y: 0, width: main.width, height: main.height)
        c.saveGState()
        c.clear(rect)
        c.translateBy(x: 0, y: CGFloat(main.height))
        c.scaleBy(x: 1, y: -1)
        c.setBlendMode(.copy)
        c.draw(mainImg, in: rect)
        c.setBlendMode(.normal)
        c.draw(overlayImg, in: rect)
        c.restoreGState()
        comp.markDirty()
        devOverlayDirty = false
        return comp.snapshotImage()
    }

    public func mainImage() -> CGImage? {
        flushQueuedDraws()
        if devOverlayCanvasId > 0 {
            return compositeMainWithDevOverlay(onlyIfDirty: false)
        }
        return canvas(for: mainCanvasId)?.snapshotImage()
    }

    public func presentMainImage() -> CGImage? {
        flushQueuedDraws()
        presentedFrameCount += 1
        if devOverlayCanvasId > 0 {
            return compositeMainWithDevOverlay(onlyIfDirty: true)
        }
        return canvas(for: mainCanvasId)?.presentImage()
    }

    /// Overlay presentation for a render surface that composites the main canvas itself (see
    /// `CouchRenderSurface.compositesOverlay`). Calls `body` once with the main canvas's pixels and returns
    /// whether it consumed them (false: present the canvas as a layer this frame); nil, without calling it,
    /// when there is no main canvas yet or a dedicated developer-error overlay is active.
    @discardableResult
    public func withMainOverlayFrame(preferSurface: Bool = false, _ body: (CouchOverlayFrame) -> Bool) -> Bool? {
        flushQueuedDraws()
        guard let cv = canvas(for: mainCanvasId), cv.width > 0, cv.height > 0 else { return nil }
        guard devOverlayCanvasId == 0 else { return nil }
        let consumed = cv.withOverlayFrame(preferSurface: preferSurface, body)
        if consumed { presentedFrameCount += 1 }
        return consumed
    }

    // Returns an IOSurface (zero-copy CALayer.contents) when the main canvas is IOSurface-backed, else a CGImage;
    // nil when nothing changed since the previous presentation.
    public func presentMainDrawable() -> Any? {
        flushQueuedDraws()
        presentedFrameCount += 1
        if devOverlayCanvasId > 0 {
            return compositeMainWithDevOverlay(onlyIfDirty: true)
        }
        return canvas(for: mainCanvasId)?.presentDrawable()
    }

    static func drawImageSlow(dst: CouchBitmapCanvas, src: CouchBitmapCanvas, baseImg: CGImage,
                              sx: Double, sy: Double, sw: Double, sh: Double,
                              dx: Double, dy: Double, dw: Double, dh: Double) {
        guard let c = dst.ctx, dst.state.canUseCGTransform,
              sx.isFinite, sy.isFinite, sw.isFinite, sh.isFinite,
              dx.isFinite, dy.isFinite, dw.isFinite, dh.isFinite else { return }
        var cSx = sx, cSy = sy, cSw = sw, cSh = sh
        var cDx = dx, cDy = dy, cDw = dw, cDh = dh
        // Clip oversized source rects proportionally to [0, src.width] x [0, src.height] before destination pre-clip.
        if cSw > 0 && cSh > 0 && (!CouchBitmapCanvas.isCGCoord(cSx) || !CouchBitmapCanvas.isCGCoord(cSy)
                                  || !CouchBitmapCanvas.isCGCoord(cSw) || !CouchBitmapCanvas.isCGCoord(cSh)) {
            let sXEnd = cSx + cSw, sYEnd = cSy + cSh
            let sX0 = max(cSx, 0.0), sY0 = max(cSy, 0.0)
            let sX1 = min(sXEnd, Double(src.width)), sY1 = min(sYEnd, Double(src.height))
            guard sX0 < sX1, sY0 < sY1, sXEnd.isFinite, sYEnd.isFinite else { return }
            let u0 = (sX0 - cSx) / cSw, u1 = (sX1 - cSx) / cSw
            let v0 = (sY0 - cSy) / cSh, v1 = (sY1 - cSy) / cSh
            cDx += u0 * cDw
            cDy += v0 * cDh
            cDw *= (u1 - u0)
            cDh *= (v1 - v0)
            cSx = sX0; cSy = sY0; cSw = sX1 - sX0; cSh = sY1 - sY0
            guard cSw > 0, cSh > 0, cDx.isFinite, cDy.isFinite, cDw.isFinite, cDh.isFinite,
                  cDw != 0, cDh != 0 else { return }
        }
        // Pre-clip scaled drawImage source rect against visible destination canvas bounds to avoid off-screen
        // resampling. Skipped with shadows, whose offset can bring clipped-away source pixels into view.
        if dst.state.simpleCtm && !dst.state.shadowActive && dst.state.sx > 0 && dst.state.sy > 0 && cDw > 0 && cDh > 0 {
            let minX = dst.state.hasClipRect ? Double(max(0, dst.state.clipX0)) : 0.0
            let minY = dst.state.hasClipRect ? Double(max(0, dst.state.clipY0)) : 0.0
            let maxX = dst.state.hasClipRect ? Double(min(dst.width, dst.state.clipX1)) : Double(dst.width)
            let maxY = dst.state.hasClipRect ? Double(min(dst.height, dst.state.clipY1)) : Double(dst.height)
            let devX0 = dst.state.tx + cDx * dst.state.sx
            let devY0 = dst.state.ty + cDy * dst.state.sy
            let devX1 = dst.state.tx + (cDx + cDw) * dst.state.sx
            let devY1 = dst.state.ty + (cDy + cDh) * dst.state.sy
            let visX0 = max(devX0, minX), visY0 = max(devY0, minY)
            let visX1 = min(devX1, maxX), visY1 = min(devY1, maxY)
            if visX0 >= visX1 || visY0 >= visY1 {
                // Fully clipped; unbounded composites still clear the clip region.
                if !dst.state.composite.isUnbounded { return }
            } else if visX0 > devX0 || visY0 > devY0 || visX1 < devX1 || visY1 < devY1 {
                let spanX = devX1 - devX0, spanY = devY1 - devY0
                guard spanX.isFinite, spanY.isFinite, spanX > 0, spanY > 0 else { return }
                let u0 = (visX0 - devX0) / spanX
                let u1 = (visX1 - devX0) / spanX
                let v0 = (visY0 - devY0) / spanY
                let v1 = (visY1 - devY0) / spanY
                let origSx = cSx, origSy = cSy, origSw = cSw, origSh = cSh
                cSx = origSx + u0 * origSw
                cSy = origSy + v0 * origSh
                cSw = (u1 - u0) * origSw
                cSh = (v1 - v0) * origSh
                cDx = (visX0 - dst.state.tx) / dst.state.sx
                cDy = (visY0 - dst.state.ty) / dst.state.sy
                cDw = (visX1 - visX0) / dst.state.sx
                cDh = (visY1 - visY0) / dst.state.sy
                guard cSw > 0, cSh > 0, cDw > 0, cDh > 0 else { return }
            }
        }
        // General user-space destination clip when the fast simple-CTM pre-clip did not run (e.g. shadows,
        // rotation, mirroring, or negative dw/dh) and destination coordinates still exceed safe CG bounds.
        if !CouchBitmapCanvas.isCGCoord(cDx) || !CouchBitmapCanvas.isCGCoord(cDy)
            || !CouchBitmapCanvas.isCGCoord(cDw) || !CouchBitmapCanvas.isCGCoord(cDh)
            || !CouchBitmapCanvas.isCGCoord(cDx + cDw) || !CouchBitmapCanvas.isCGCoord(cDy + cDh) {
            let dXEnd = cDx + cDw, dYEnd = cDy + cDh
            guard cSw > 0, cSh > 0, cDw != 0, cDh != 0,
                  dXEnd.isFinite, dYEnd.isFinite,
                  let box = dst.safeUserSpaceBox(devicePad: dst.effectiveDevicePad) else { return }
            let dMinX = min(cDx, dXEnd), dMaxX = max(cDx, dXEnd)
            let dMinY = min(cDy, dYEnd), dMaxY = max(cDy, dYEnd)
            let spanX = dMaxX - dMinX, spanY = dMaxY - dMinY
            let visX0 = max(dMinX, box.minX), visX1 = min(dMaxX, box.maxX)
            let visY0 = max(dMinY, box.minY), visY1 = min(dMaxY, box.maxY)
            guard spanX.isFinite, spanY.isFinite, spanX > 0, spanY > 0,
                  visX0 < visX1, visY0 < visY1 else { return }
            let u0 = (visX0 - dMinX) / spanX
            let u1 = (visX1 - dMinX) / spanX
            let v0 = (visY0 - dMinY) / spanY
            let v1 = (visY1 - dMinY) / spanY
            guard u0.isFinite, u1.isFinite, v0.isFinite, v1.isFinite,
                  u1 > u0, v1 > v0 else { return }
            let origSx = cSx, origSy = cSy, origSw = cSw, origSh = cSh
            cSx = origSx + u0 * origSw
            cSy = origSy + v0 * origSh
            cSw = (u1 - u0) * origSw
            cSh = (v1 - v0) * origSh
            cDx = visX0
            cDy = visY0
            cDw = visX1 - visX0
            cDh = visY1 - visY0
            guard cSw > 0, cSh > 0, cDw > 0, cDh > 0,
                  cSx.isFinite, cSy.isFinite, cSw.isFinite, cSh.isFinite else { return }
        }
        guard CouchBitmapCanvas.isCGCoord(cSx), CouchBitmapCanvas.isCGCoord(cSy),
              CouchBitmapCanvas.isCGCoord(cSw), CouchBitmapCanvas.isCGCoord(cSh),
              CouchBitmapCanvas.isCGCoord(cDx), CouchBitmapCanvas.isCGCoord(cDy),
              CouchBitmapCanvas.isCGCoord(cDw), CouchBitmapCanvas.isCGCoord(cDh),
              CouchBitmapCanvas.isCGCoord(cDx + cDw), CouchBitmapCanvas.isCGCoord(cDy + cDh) else { return }
        dst.syncCGPaintIfNeeded()
        dst.ensureBackSynced()
        let img: CGImage
        if cSx == 0 && cSy == 0 && cSw == Double(src.width) && cSh == Double(src.height) {
            img = baseImg
        } else {
            guard let cropped = baseImg.cropping(to: CGRect(x: cSx, y: cSy, width: cSw, height: cSh)) else { return }
            img = cropped
        }
        var drawn = CGRect.null
        c.saveGState()
        dst.withComposite(c, layerForShadow: false) { c in
            // Our CGContext is Y-flipped (top-left origin), so flip locally for upright CGImage draw.
            c.translateBy(x: CGFloat(cDx), y: CGFloat(cDy + cDh))
            c.scaleBy(x: 1, y: -1)
            let quad = CGRect(x: 0, y: 0, width: cDw, height: cDh)
            c.draw(img, in: quad)
            // Where CoreGraphics put it, through its own transform (which can differ from state.ctm once a
            // huge translate cancels out in float). A canvas context's device space is its top-down pixel grid.
            drawn = c.convertToDeviceSpace(quad)
        }
        c.restoreGState()
        if !drawn.isNull {
            // markDirty widens the rect for antialiasing and the shadow, and treats unbounded composites as
            // damage everywhere.
            dst.markDirty(device: drawn.insetBy(dx: -1, dy: -1))
        } else {
            dst.markDirty()
        }
    }

    // Decodes a data: URL (or bare base64) into a new offscreen CouchBitmapCanvas, capped at 512 px on its longest
    // side so JS-side Image/Audio decode never explodes the pool. Returns [id, width, height] or an empty array.
    /// Decodes a base64 data URL into a new offscreen canvas:
    /// `[id, width, height, needsRaw, sourceWidth, sourceHeight]`, or `[]`.
    /// The canvas holds the image converted to the canvas colorspace; `raw` draws it in the image's own colorspace
    /// instead (no conversion), for WebGL's `UNPACK_COLORSPACE_CONVERSION_WEBGL = NONE`. `needsRaw` is 1 when the
    /// two differ (an RGB image tagged with a non-sRGB profile), so callers decode the raw variant only then.
    func loadImageFromDataURL(_ dataUrl: String, raw: Bool = false) -> [Int] {
        guard !dataUrl.isEmpty,
              canAllocateOffscreenCanvas(),
              dataUrl.utf8.count <= Self.maxEncodedImageBytes * 2 else { return [] }
        let rawB64: String
        if let range = dataUrl.range(of: ";base64,") {
            rawB64 = String(dataUrl[range.upperBound...])
        } else {
            rawB64 = dataUrl
        }
        guard let imgData = Data(base64Encoded: rawB64, options: .ignoreUnknownCharacters) else { return [] }
        return loadImageFromData(imgData, raw: raw, maxDimension: 512)
    }

    /// Decodes encoded image bytes (PNG, JPEG, HEIC, …) into a new offscreen canvas:
    /// `[id, width, height, needsRaw, sourceWidth, sourceHeight]`, or `[]`. `maxDimension` bounds the longest edge (default 512 for `data:` URLs; up to `CouchBitmapCanvas.maxDimension`
    /// for binary `Blob` / `blob:` URL decodes).
    func loadImageFromData(_ imgData: Data, raw: Bool = false, maxDimension: Int = 512) -> [Int] {
        guard !imgData.isEmpty,
              imgData.count <= Self.maxEncodedImageBytes,
              canAllocateOffscreenCanvas(),
              let src = CGImageSourceCreateWithData(imgData as CFData, nil) else { return [] }
        // Preflight header dimensions before decoding pixels so tiny compressed image bombs never allocate huge bitmaps.
        guard let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let propW = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let propH = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              CouchBitmapCanvas.bufferByteCount(width: propW, height: propH) != nil else { return [] }
        guard let cgImg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return [] }
        let srcW = cgImg.width
        let srcH = cgImg.height
        // Decoding draws the full-size image, so refuse one larger than a canvas buffer may be.
        guard CouchBitmapCanvas.bufferByteCount(width: srcW, height: srcH) != nil else { return [] }
        let limit = max(1, min(maxDimension, CouchBitmapCanvas.maxDimension))
        let scale = min(1.0, Double(limit) / Double(max(srcW, srcH)))
        let dstW = max(1, Int((Double(srcW) * scale).rounded()))
        let dstH = max(1, Int((Double(srcH) * scale).rounded()))
        guard CouchBitmapCanvas.bufferByteCount(width: dstW, height: dstH) != nil else { return [] }

        guard let id = allocateOffscreenCanvasId() else { return [] }
        let cv = CouchBitmapCanvas(id: id, doubleBuffered: false)
        cv.generation = allocateCanvasGeneration(for: id)
        cv.resize(w: dstW, h: dstH)
        guard let c = cv.ctx else {
            freeIds.append(id)
            return []
        }
        let needsRaw = Self.colorSpaceNeedsConversion(cgImg.colorSpace)
        if raw, needsRaw, let space = cgImg.colorSpace, space.supportsOutput, let bytes = cv.bytes,
           let rawCtx = CGContext(data: bytes, width: dstW, height: dstH, bitsPerComponent: 8, bytesPerRow: dstW * 4,
                                  space: space, bitmapInfo: CouchBitmapCanvas.bitmapInfo.rawValue) {
            // Same memory, drawn in the image's own colorspace: the texels keep their encoded values.
            rawCtx.interpolationQuality = .high
            rawCtx.draw(cgImg, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
        } else {
            c.saveGState()
            c.interpolationQuality = .high
            c.translateBy(x: 0, y: CGFloat(dstH))
            c.scaleBy(x: 1, y: -1)
            c.draw(cgImg, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
            c.restoreGState()
        }
        cv.markDirty()
        trackingOffscreen(id) {
            setCanvas(cv, for: id)
        }
        guard stateCanvas(for: id) != nil else {
            cv.freeBuffer()
            freeIds.append(id)
            return []
        }
        return [id, dstW, dstH, needsRaw ? 1 : 0, srcW, srcH]
    }

    /// True for an RGB colorspace other than sRGB / device RGB, which drawing into a canvas would convert.
    static func colorSpaceNeedsConversion(_ space: CGColorSpace?) -> Bool {
        guard let space, space.model == .rgb else { return false }
        guard let name = space.name else { return true }
        return name != CGColorSpace.sRGB && (name as String) != "kCGColorSpaceDeviceRGB"
    }
}
