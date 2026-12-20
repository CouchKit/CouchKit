import Foundation
import CoreGraphics
import IOSurface

public struct CanvasMetrics: Equatable, Sendable {
    public var offscreenCount: Int
    public var peakOffscreenCount: Int
    public var mainCanvasBytes: Int
    public var offscreenBytes: Int
    public var totalCanvasBytes: Int
    public var totalCanvasMB: Double
    public var usesIOSurface: Bool

    public init(offscreenCount: Int, peakOffscreenCount: Int, mainCanvasBytes: Int,
                offscreenBytes: Int, usesIOSurface: Bool) {
        self.offscreenCount = offscreenCount
        self.peakOffscreenCount = peakOffscreenCount
        self.mainCanvasBytes = mainCanvasBytes
        self.offscreenBytes = offscreenBytes
        self.totalCanvasBytes = mainCanvasBytes + offscreenBytes
        self.totalCanvasMB = Double(mainCanvasBytes + offscreenBytes) / 1_048_576.0
        self.usesIOSurface = usesIOSurface
    }
}

enum CouchMachClock {
    static let ticksToMsFactor: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        let denom = max(1, UInt64(info.denom))
        return Double(info.numer) / (Double(denom) * 1_000_000.0)
    }()

    @inline(__always)
    static func ticksToMs(_ ticks: UInt64) -> Double {
        return Double(ticks) * ticksToMsFactor
    }
}

// Conservative record of which 32x32 pixel tiles of a buffer may hold non-zero pixels. Pixels outside marked
// tiles are guaranteed zero, so a full-canvas clearRect only has to zero the marked tiles. A HUD that clears and
// redraws a few panels each frame then touches a fraction of the buffer instead of all of it.
struct CanvasTileMask {
    // COUCHKIT_TILE_CLEAR=0 marks every write as full-canvas (the pre-tile behavior), for A/B measurement.
    static let enabled = ProcessInfo.processInfo.environment["COUCHKIT_TILE_CLEAR"] != "0"
    static let tileShift = 5
    static let tileSize = 1 << tileShift
    let width: Int
    let height: Int
    let cols: Int
    let rows: Int
    private let wordsPerRow: Int
    private var bits: [UInt64]
    private(set) var isFull: Bool
    private(set) var isEmpty: Bool
    // Sum of the clamped pixel areas marked since the last reset (overlaps counted again): the requested
    // extent before rounding out to tiles. Diagnostics only.
    private(set) var markedPixels = 0

    init(width: Int, height: Int) {
        self.width = max(0, width)
        self.height = max(0, height)
        cols = (self.width + Self.tileSize - 1) >> Self.tileShift
        rows = (self.height + Self.tileSize - 1) >> Self.tileShift
        wordsPerRow = max(1, (cols + 63) >> 6)
        bits = [UInt64](repeating: 0, count: wordsPerRow * rows)
        isFull = false
        isEmpty = true
    }

    mutating func markAll() {
        isFull = true
        isEmpty = false
        markedPixels = width * height
    }

    // Pixels covered by the marked tiles (clamped to the buffer).
    var tilePixels: Int {
        var n = 0
        forEachRun { y0, y1, x0, x1 in n += (y1 - y0) * (x1 - x0) }
        return n
    }

    mutating func reset() {
        if !isEmpty {  // a full mask may still hold sparse bits from before it filled
            for i in bits.indices { bits[i] = 0 }
        }
        isFull = false
        isEmpty = true
        markedPixels = 0
    }

    // Marks the tiles overlapping the half-open pixel rect [x0, x1) x [y0, y1) (top-left origin), clamped.
    mutating func mark(x0: Int, y0: Int, x1: Int, y1: Int) {
        if isFull { return }
        guard Self.enabled else { markAll(); return }
        let cx0 = max(0, x0), cy0 = max(0, y0), cx1 = min(width, x1), cy1 = min(height, y1)
        guard cx0 < cx1, cy0 < cy1 else { return }
        markedPixels += (cx1 - cx0) * (cy1 - cy0)
        let tc0 = cx0 >> Self.tileShift, tc1 = (cx1 - 1) >> Self.tileShift
        let tr0 = cy0 >> Self.tileShift, tr1 = (cy1 - 1) >> Self.tileShift
        if tc0 == 0 && tr0 == 0 && tc1 == cols - 1 && tr1 == rows - 1 {
            markAll()
            return
        }
        isEmpty = false
        for row in tr0...tr1 {
            let base = row * wordsPerRow
            for col in tc0...tc1 {
                bits[base + (col >> 6)] |= UInt64(1) << UInt64(col & 63)
            }
        }
    }

    // Marks a device-space rect (top-left origin, fractional), rounded outward.
    mutating func mark(_ r: CGRect) {
        if isFull { return }
        guard r.minX.isFinite, r.minY.isFinite, r.maxX.isFinite, r.maxY.isFinite, !r.isEmpty else {
            if !r.isEmpty { markAll() }
            return
        }
        let lim = CGFloat(Int32.max)
        mark(x0: Int(max(-lim, min(lim, r.minX.rounded(.down)))), y0: Int(max(-lim, min(lim, r.minY.rounded(.down)))),
             x1: Int(max(-lim, min(lim, r.maxX.rounded(.up)))), y1: Int(max(-lim, min(lim, r.maxY.rounded(.up)))))
    }

    mutating func formUnion(_ other: CanvasTileMask) {
        if isFull || other.isEmpty { return }
        if other.isFull || other.width != width || other.height != height { markAll(); return }
        if isEmpty { self = other; return }
        for i in bits.indices { bits[i] |= other.bits[i] }
        markedPixels += other.markedPixels
    }

    // Pixel rects (top-left origin, half-open) covering the marked tiles: one per horizontal run of tiles,
    // with a run merged into the rect directly above it when both span the same columns.
    func rects() -> [CouchOverlayRect] {
        var out: [CouchOverlayRect] = []
        var openAbove: [Int: Int] = [:], openHere: [Int: Int] = [:]  // x0 -> index in `out`, previous / this row
        var lastY = -1
        forEachRun { y0, y1, x0, x1 in
            if y0 != lastY { openAbove = lastY >= 0 && y0 == lastY + Self.tileSize ? openHere : [:]; openHere = [:]; lastY = y0 }
            if let i = openAbove[x0], out[i].width == x1 - x0 {
                out[i] = CouchOverlayRect(x: x0, y: out[i].y, width: x1 - x0, height: y1 - out[i].y)
                openHere[x0] = i
            } else {
                openHere[x0] = out.count
                out.append(CouchOverlayRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
            }
        }
        return out
    }

    // Calls body(y0, y1, x0, x1) for each horizontal run of marked tiles, clamped to the buffer.
    func forEachRun(_ body: (Int, Int, Int, Int) -> Void) {
        if isEmpty { return }
        if isFull {
            body(0, height, 0, width)
            return
        }
        for row in 0..<rows {
            let base = row * wordsPerRow
            var col = 0
            while col < cols {
                guard bits[base + (col >> 6)] & (UInt64(1) << UInt64(col & 63)) != 0 else { col += 1; continue }
                let start = col
                while col < cols && bits[base + (col >> 6)] & (UInt64(1) << UInt64(col & 63)) != 0 { col += 1 }
                let y0 = row << Self.tileShift
                body(y0, min(height, y0 + Self.tileSize), start << Self.tileShift, min(width, col << Self.tileShift))
            }
        }
    }
}

// Pixel storage for one canvas buffer: either heap memory or an IOSurface whose RGBA byte layout matches the
// heap layout exactly (stride == width * 4), so every CPU fast path is backing-agnostic.
// IOSurface CPU-access discipline: the canvas's active (drawing) buffer holds a read-write lock for as long as it
// is active; presented buffers are unlocked and only take short read-only locks for CPU reads (sync, getImageData).
final class PixelBufferBox {
    let bytes: UnsafeMutablePointer<UInt8>
    let pixels32: UnsafeMutablePointer<UInt32>
    let byteCount: Int
    let surface: IOSurfaceRef?
    private(set) var cpuWriteLocked = false
    // Both initializers zero the pixels, so a new buffer starts with no marked tiles.
    var tiles = CanvasTileMask(width: 0, height: 0)
    // Tiles where this buffer differs from the canvas's current content as of the last swap (nil: unknown,
    // sync everything). Maintained by CouchBitmapCanvas.swapToBackSlot / ensureBackSynced.
    var syncPending: CanvasTileMask?

    private struct SendablePropertyList: @unchecked Sendable {
        let value: CFPropertyList?
    }

    // 'RGBA' (kCVPixelFormatType_32RGBA): byte order R, G, B, A == CGImageAlphaInfo.premultipliedLast + byteOrder32Big.
    private static let rgbaPixelFormat: UInt32 = 0x5247_4241
    private static let sRGBPropertyList = SendablePropertyList(
        value: CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList()
    )

    init(byteCount: Int) {
        self.byteCount = byteCount
        let ptr = UnsafeMutablePointer<UInt8>.allocate(capacity: byteCount)
        ptr.initialize(repeating: 0, count: byteCount)
        self.bytes = ptr
        self.pixels32 = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: UInt32.self)
        self.surface = nil
    }

    init?(surfaceWidth width: Int, height: Int) {
        let rowBytes = width * 4
        let props: [CFString: Any] = [
            kIOSurfaceWidth: width,
            kIOSurfaceHeight: height,
            kIOSurfaceBytesPerElement: 4,
            kIOSurfaceBytesPerRow: rowBytes,
            kIOSurfacePixelFormat: Self.rgbaPixelFormat,
        ]
        guard let s = IOSurfaceCreate(props as CFDictionary),
              IOSurfaceGetBytesPerRow(s) == rowBytes,
              IOSurfaceGetWidth(s) == width,
              IOSurfaceGetHeight(s) == height,
              IOSurfaceLock(s, [], nil) == KERN_SUCCESS else { return nil }
        if let colorSpace = Self.sRGBPropertyList.value {
            IOSurfaceSetValue(s, "IOSurfaceColorSpace" as CFString, colorSpace)
        }
        let count = rowBytes * height
        let base = IOSurfaceGetBaseAddress(s)
        base.initializeMemory(as: UInt8.self, repeating: 0, count: count)
        IOSurfaceUnlock(s, [], nil)
        self.surface = s
        self.byteCount = count
        self.bytes = base.assumingMemoryBound(to: UInt8.self)
        self.pixels32 = base.assumingMemoryBound(to: UInt32.self)
    }

    var isInUseByCompositor: Bool {
        guard let s = surface else { return false }
        return IOSurfaceIsInUse(s)
    }

    func lockForCPUWrite() {
        guard let s = surface, !cpuWriteLocked else { return }
        if IOSurfaceLock(s, [], nil) == KERN_SUCCESS { cpuWriteLocked = true }
    }

    func unlockCPUWrite() {
        guard let s = surface, cpuWriteLocked else { return }
        IOSurfaceUnlock(s, [], nil)
        cpuWriteLocked = false
    }

    // Short read-only lock for CPU reads of a presented (unlocked) surface. Returns true if a lock was taken.
    func lockForCPURead() -> Bool {
        guard let s = surface, !cpuWriteLocked else { return false }
        return IOSurfaceLock(s, .readOnly, nil) == KERN_SUCCESS
    }

    func unlockCPURead() {
        guard let s = surface else { return }
        IOSurfaceUnlock(s, .readOnly, nil)
    }

    deinit {
        unlockCPUWrite()
        if surface == nil {
            bytes.deallocate()
        }
    }
}

let releasePixelBufferBox: CGDataProviderReleaseDataCallback = { info, _, _ in
    if let info = info {
        Unmanaged<PixelBufferBox>.fromOpaque(info).release()
    }
}

// Non-solid fillStyle / strokeStyle, in user space at draw time (Canvas2D semantics).
enum CanvasPaint {
    case linear(gradient: CGGradient, start: CGPoint, end: CGPoint)
    case radial(gradient: CGGradient, startCenter: CGPoint, startRadius: CGFloat, endCenter: CGPoint, endRadius: CGFloat)
    case pattern(CanvasPattern)
}

// Canvas2D `globalCompositeOperation` values in the order the shim encodes them.
enum CanvasCompositeOperation: Int, CaseIterable {
    case sourceOver = 0, lighter, destinationOut, sourceIn, sourceOut, sourceAtop, destinationOver
    case destinationIn, destinationAtop, copy, xor, multiply, screen, overlay, darken, lighten
    case colorDodge, colorBurn, hardLight, softLight, difference, exclusion, hue, saturation, color, luminosity

    var blendMode: CGBlendMode {
        switch self {
        case .sourceOver: return .normal
        case .lighter: return .plusLighter
        case .destinationOut: return .destinationOut
        case .sourceIn: return .sourceIn
        case .sourceOut: return .sourceOut
        case .sourceAtop: return .sourceAtop
        case .destinationOver: return .destinationOver
        case .destinationIn: return .destinationIn
        case .destinationAtop: return .destinationAtop
        case .copy: return .copy
        case .xor: return .xor
        case .multiply: return .multiply
        case .screen: return .screen
        case .overlay: return .overlay
        case .darken: return .darken
        case .lighten: return .lighten
        case .colorDodge: return .colorDodge
        case .colorBurn: return .colorBurn
        case .hardLight: return .hardLight
        case .softLight: return .softLight
        case .difference: return .difference
        case .exclusion: return .exclusion
        case .hue: return .hue
        case .saturation: return .saturation
        case .color: return .color
        case .luminosity: return .luminosity
        }
    }

    // Canvas2D composites these over the whole clip region (pixels outside the source shape are affected),
    // whereas CoreGraphics only touches pixels covered by the shape.
    var isUnbounded: Bool {
        switch self {
        case .sourceIn, .sourceOut, .destinationIn, .destinationAtop, .copy: return true
        default: return false
        }
    }
}

final class CouchBitmapCanvas {
    private struct BufferSlot {
        var box: PixelBufferBox
        let ctx: CGContext
    }

    struct GState {
        var fillR: Int = 0
        var fillG: Int = 0
        var fillB: Int = 0
        var fillA: Int = 255
        var strokeR: Int = 0
        var strokeG: Int = 0
        var strokeB: Int = 0
        var strokeA: Int = 255
        var fillPaint: CanvasPaint?
        var strokePaint: CanvasPaint?
        var lineWidth: Double = 1.0
        var lineCap: CGLineCap = .butt
        var lineJoin: CGLineJoin = .miter
        var miterLimit: Double = 10.0
        var lineDash: [CGFloat] = []
        var lineDashOffset: Double = 0.0
        var alpha: Double = 1.0
        var composite: CanvasCompositeOperation = .sourceOver
        var shadowActive: Bool = false
        var shadowBlur: Double = 0.0
        var shadowOffsetX: Double = 0.0
        var shadowOffsetY: Double = 0.0
        var shadowR: Int = 0
        var shadowG: Int = 0
        var shadowB: Int = 0
        var shadowA: Int = 0
        var smooth: Bool = false
        var coverageClips: [MetalCoveragePath]? = []
        var clipped: Bool = false
        var hasClipRect: Bool = false
        /// Set only by an opted-in `clip()` of one convex path on an unclipped canvas. Never read when `clipped` is false.
        var convexClip: ConvexClip?
        var reflectionClip: (CGPath, CGAffineTransform, CGPathFillRule)?
        /// The one rectangular `clip()` that a path clip was nested in, with the CTM it was made under.
        var reflectionOuterClip: (CGPath, CGAffineTransform, CGPathFillRule)?
        /// The only `clip()` on the canvas when it is a single rectangle, kept so a later path clip can nest in it.
        var reflectionRectClip: (CGPath, CGAffineTransform, CGPathFillRule)?
        var clipX0: Int = 0
        var clipY0: Int = 0
        var clipX1: Int = 0
        var clipY1: Int = 0
        // User-space CTM (canvas top-left pixel space). A singular CTM is tracked here but never pushed to
        // CoreGraphics, which cannot recover from one; drawing and path building are skipped while singular.
        var ctm: CGAffineTransform = .identity
        var singular: Bool = false
        var simpleCtm: Bool = true // true iff CTM is pure translate + non-zero scale (including H/V mirror)
        var tx: Double = 0.0
        var ty: Double = 0.0
        var sx: Double = 1.0
        var sy: Double = 1.0
        var fontFamily: String = "sans-serif"
        var fontSize: Double = 16.0
        var fontWeight: Int = 400
        var fontItalic: Bool = false
        var tabularNums: Bool = false
        var textAlign: Int = 0      // 0 = left/start, 1 = center, 2 = right/end
        var textBaseline: Int = 0   // 0 = alphabetic, 1 = top, 2 = middle, 3 = bottom
        var letterSpacing: Double = 0.0  // extra tracking in px between glyphs (0 == off)
        var filter: CanvasFilter?   // nil == 'none'

        // Direct-pixel fillRect / drawImage are only valid for plain source-over, unshadowed, unfiltered, solid
        // drawing under an axis-aligned transform.
        @inline(__always)
        var allowsDirectPixelDraw: Bool {
            return simpleCtm && composite == .sourceOver && !shadowActive && filter == nil
        }

        mutating func setCtm(_ m: CGAffineTransform) {
            ctm = m
            let det = Double(m.a) * Double(m.d) - Double(m.b) * Double(m.c)
            singular = !(det != 0 && det.isFinite && m.tx.isFinite && m.ty.isFinite)
            tx = Double(m.tx)
            ty = Double(m.ty)
            sx = Double(m.a)
            sy = Double(m.d)
            simpleCtm = !singular && m.b == 0 && m.c == 0
        }
    }

    let id: Int
    let doubleBuffered: Bool
    let prefersIOSurface: Bool
    var residentDamage: ((CGRect?) -> Void)?
    var generation: UInt64 = 0
    var recorder: CouchDrawListRecorder?
    var width: Int = 0
    var height: Int = 0
    var bytes: UnsafeMutablePointer<UInt8>?
    var pixels32: UnsafeMutablePointer<UInt32>?
    var ctx: CGContext?
    var cachedImage: CGImage?
    var dirty: Bool = true
    var needsSyncFromFront: Bool = false
    private var slots: [BufferSlot] = []
    private var activeSlot: Int = 0
    private var presentedSlot: Int = 0
    private var presentedImage: CGImage?
    var state = GState()
    var stateStack: [GState] = []
    var hasPendingRect: Bool = false
    var pendingRectInvalid: Bool = false
    // Current paths parked while a Path2D is replayed for fill(path) / stroke(path) / clip(path).
    var pathStash: [(path: CGPath?, hasPendingRect: Bool, pendingRectInvalid: Bool,
                     clip: (Int, Int, Int, Int))] = []
    var pendingClipX0: Int = 0
    var pendingClipY0: Int = 0
    var pendingClipX1: Int = 0
    var pendingClipY1: Int = 0
    // ctx.filter scratch, allocated on the first filtered draw: a canvas-sized context the unfiltered shape is
    // rendered into, and a growable buffer the filtered region is rendered back out to.
    // Visibility is internal (not private) so the filter extension in CouchCanvasFilter.swift can reach them.
    var filterScratch: CGContext?
    var filterOutput: PixelBufferBox?
    private(set) var surfaceWaitTicks: UInt64 = 0
    private(set) var surfaceWaitCount: Int = 0
    private(set) var surfaceFallbackCount: Int = 0

    func resetSurfaceTelemetry() {
        surfaceWaitTicks = 0
        surfaceWaitCount = 0
        surfaceFallbackCount = 0
    }

    static let colorSpace = CGColorSpaceCreateDeviceRGB()
    static let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)

    init(id: Int, doubleBuffered: Bool = false, prefersIOSurface: Bool = false) {
        self.id = id
        self.doubleBuffered = doubleBuffered
        self.prefersIOSurface = prefersIOSurface
    }

    var allocatedBytes: Int {
        return slots.count * width * height * 4
    }

    var usesIOSurface: Bool {
        return !slots.isEmpty && slots.allSatisfy { $0.box.surface != nil }
    }

    deinit {
        freeBuffer()
    }

    func freeBuffer() {
        for slot in slots { slot.box.unlockCPUWrite() }
        ctx = nil
        cachedImage = nil
        presentedImage = nil
        pixels32 = nil
        bytes = nil
        slots.removeAll(keepingCapacity: false)
        activeSlot = 0
        presentedSlot = 0
        needsSyncFromFront = false
        width = 0
        height = 0
        dirty = true
        overlayTargets = []
        overlayDamage = CanvasTileMask(width: 0, height: 0)
        syncDamage = CanvasTileMask(width: 0, height: 0)
        layerStale = true
        state = GState()
        stateStack.removeAll(keepingCapacity: true)
        pathStash.removeAll(keepingCapacity: false)
        hasPendingRect = false
        pendingRectInvalid = false
        recorder = nil
        filterScratch = nil
        filterOutput = nil
    }

    var makeSurfaceBuffer: (Int, Int) -> PixelBufferBox? = PixelBufferBox.init(surfaceWidth:height:)

    // Largest canvas side, and largest single pixel buffer (8192 x 8192 RGBA), a canvas may allocate.
    static let maxDimension = 16_384
    static let maxBufferBytes = 256 << 20
    /// Upper bound on rendered font size (px) so extreme finite font sizes cannot stall CoreText or OOM glyph caches.
    static let maxFontSize = 1_024.0
    /// Upper bound on rendered stroke line width (px) so extreme finite values cannot stall CoreGraphics or overflow bounds.
    static let maxLineWidth = 4_096.0
    /// Upper bound on rendered miter limit so extreme finite values cannot overflow stroke bounds or stall CoreGraphics.
    static let maxMiterLimit = 100.0
    /// Upper bound on rendered letter spacing magnitude (px) passed to CoreText kerning.
    static let maxLetterSpacing = Double(maxDimension)
    /// Upper bound on rendered shadow offset magnitude (px) passed to CoreGraphics so extreme finite offsets cannot stall Quartz.
    static let maxShadowOffset = Double(maxDimension)

    @inline(__always)
    static func clampedFontSize(_ size: Double) -> Double {
        guard size.isFinite, size > 0 else { return 16.0 }
        return min(size, maxFontSize)
    }

    @inline(__always)
    static func clampedLineWidth(_ lw: Double) -> Double {
        guard lw.isFinite, lw > 0 else { return 1.0 }
        return min(lw, maxLineWidth)
    }

    @inline(__always)
    static func clampedMiterLimit(_ limit: Double) -> Double {
        guard limit.isFinite, limit > 0 else { return 10.0 }
        return min(limit, maxMiterLimit)
    }

    @inline(__always)
    static func clampedShadowBlur(_ blur: Double) -> Double {
        guard blur.isFinite, blur > 0 else { return 0.0 }
        return min(blur, maxShadowBlur)
    }

    @inline(__always)
    static func clampedShadowOffset(_ offset: Double) -> Double {
        guard offset.isFinite else { return 0.0 }
        return max(-maxShadowOffset, min(maxShadowOffset, offset))
    }

    @inline(__always)
    static func clampedLetterSpacing(_ px: Double) -> Double {
        guard px.isFinite else { return 0.0 }
        return max(-maxLetterSpacing, min(maxLetterSpacing, px))
    }

    /// Byte size of a `width` x `height` RGBA buffer, or nil when either side is out of range or the size would
    /// overflow or exceed `maxBufferBytes`.
    static func bufferByteCount(width: Int, height: Int) -> Int? {
        guard width > 0, height > 0, width <= maxDimension, height <= maxDimension else { return nil }
        let (rowBytes, rowOverflow) = width.multipliedReportingOverflow(by: 4)
        guard !rowOverflow else { return nil }
        let (total, overflow) = rowBytes.multipliedReportingOverflow(by: height)
        guard !overflow, total <= maxBufferBytes else { return nil }
        return total
    }

    private func makeSlot(width: Int, height: Int) -> BufferSlot? {
        guard let byteCount = Self.bufferByteCount(width: width, height: height) else { return nil }
        let box = (prefersIOSurface ? makeSurfaceBuffer(width, height) : nil)
            ?? PixelBufferBox(byteCount: byteCount)
        guard let c = CGContext(
            data: box.bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: Self.colorSpace,
            bitmapInfo: Self.bitmapInfo.rawValue
        ) else {
            return nil
        }
        // Flip coordinate space to HTML5 Canvas top-left origin so row 0 in memory == y = 0.
        c.translateBy(x: 0, y: CGFloat(height))
        c.scaleBy(x: 1, y: -1)
        c.interpolationQuality = .none
        c.setAllowsAntialiasing(false)
        c.setShouldAntialias(false)
        // Base gstate (flipped, identity user CTM, no clip) a swap returns to; canvas restore() is bounded by
        // stateStack, so game code never pops it.
        c.saveGState()
        box.tiles = CanvasTileMask(width: width, height: height)
        return BufferSlot(box: box, ctx: c)
    }

    func resize(w: Int, h: Int) {
        freeBuffer()
        width = max(0, w)
        height = max(0, h)
        guard width > 0 && height > 0 else { return }
        guard Self.bufferByteCount(width: width, height: height) != nil else {
            width = 0
            height = 0
            return
        }
        let slotCount = doubleBuffered ? 2 : 1
        var created: [BufferSlot] = []
        created.reserveCapacity(slotCount)
        for _ in 0..<slotCount {
            guard let slot = makeSlot(width: width, height: height) else {
                width = 0
                height = 0
                return
            }
            created.append(slot)
        }
        slots = created
        activeSlot = 0
        presentedSlot = 0
        needsSyncFromFront = false
        created[0].box.lockForCPUWrite()
        bytes = created[0].box.bytes
        pixels32 = created[0].box.pixels32
        ctx = created[0].ctx
        overlayDamage = CanvasTileMask(width: width, height: height)
        syncDamage = CanvasTileMask(width: width, height: height)
        dirty = true
        cachedImage = nil
        presentedImage = nil
        state = GState()
        stateStack.removeAll(keepingCapacity: true)
    }

    // Scoped CPU read access to the pixels getImageData / drawImage should observe (the presented front buffer
    // while the back buffer is still pending its lazy sync), holding a read-only IOSurface lock for the duration.
    @inline(__always)
    func withReadPixels32<R>(_ body: (UnsafeMutablePointer<UInt32>?) -> R) -> R {
        if needsSyncFromFront && slots.count >= 2 && presentedSlot < slots.count {
            let front = slots[presentedSlot].box
            let locked = front.lockForCPURead()
            defer { if locked { front.unlockCPURead() } }
            return body(front.pixels32)
        }
        return body(pixels32)
    }

    @inline(__always)
    func ensureBackSynced(trackSurfaceLock: Bool = false) {
        guard needsSyncFromFront, slots.count >= 2,
              presentedSlot < slots.count, activeSlot < slots.count else { return }
        let front = slots[presentedSlot].box
        let back = slots[activeSlot].box
        let timeLock = trackSurfaceLock && prefersIOSurface && front.surface != nil
        let tLock0 = timeLock ? mach_absolute_time() : 0
        let locked = front.lockForCPURead()
        if timeLock { surfaceWaitTicks &+= mach_absolute_time() &- tLock0 }
        if let pending = back.syncPending, pending.width == width, pending.height == height, !pending.isFull {
            let w = width
            if CouchHUDDiagnostics.enabled { CouchHUDDiagnostics.noteSync(bytes: pending.tilePixels * 4, full: nil) }
            pending.forEachRun { y0, y1, x0, x1 in
                if x0 == 0 && x1 == w {
                    memcpy(back.bytes + y0 * w * 4, front.bytes + y0 * w * 4, (y1 - y0) * w * 4)
                } else {
                    for y in y0..<y1 { memcpy(back.bytes + (y * w + x0) * 4, front.bytes + (y * w + x0) * 4, (x1 - x0) * 4) }
                }
            }
        } else {
            if CouchHUDDiagnostics.enabled {
                let p = back.syncPending
                CouchHUDDiagnostics.noteSync(bytes: back.byteCount,
                                             full: p == nil ? .noMask : p!.isFull ? .maskFull : .sizeMismatch)
            }
            memcpy(back.bytes, front.bytes, back.byteCount)
        }
        if locked {
            let tUnlock0 = timeLock ? mach_absolute_time() : 0
            front.unlockCPURead()
            if timeLock { surfaceWaitTicks &+= mach_absolute_time() &- tUnlock0 }
        }
        back.tiles = front.tiles
        back.syncPending = CanvasTileMask(width: width, height: height)
        needsSyncFromFront = false
    }

    // CG gstate stacks and clips can't be moved to another context, so a frame that ends inside save() or with
    // a clip presents by snapshot. The CTM and the current path are carried across (see carryTransformAndPath).
    private func canSwapSafely(_ c: CGContext) -> Bool {
        return stateStack.isEmpty &&
            !state.clipped &&
            !state.singular
    }

    // Games commonly end a frame with a scale transform and a leftover path (canvas keeps the path after
    // fill/stroke). Moves both onto the incoming slot's context so the swap is invisible to the next draw.
    // Both contexts are returned to their base gstate first (the current path is not part of the gstate, so it
    // survives), so the path is read and re-added in device space instead of round-tripping through a large
    // user-space transform, and the incoming CTM is set absolutely rather than corrected relative to whatever
    // it held when it was last active. canSwapSafely guarantees the base save is the only one on `old`.
    private func carryTransformAndPath(from old: CGContext, to new: CGContext) {
        old.restoreGState()
        old.saveGState()
        let path = old.isPathEmpty ? nil : old.path
        new.restoreGState()
        new.saveGState()
        new.beginPath()
        if let path { new.addPath(path) }
        if state.ctm != .identity { new.concatenate(state.ctm) }
    }

    var cgPaintDirty = false

    @inline(__always)
    func syncCGPaintIfNeeded() {
        guard cgPaintDirty, let c = ctx else { return }
        cgPaintDirty = false
        c.setFillColor(
            red: CGFloat(state.fillR) / 255.0,
            green: CGFloat(state.fillG) / 255.0,
            blue: CGFloat(state.fillB) / 255.0,
            alpha: CGFloat(state.fillA) / 255.0
        )
        c.setAlpha(CGFloat(state.alpha))
        c.setBlendMode(state.composite.blendMode)
        c.interpolationQuality = state.smooth ? .low : .none
        c.setAllowsAntialiasing(state.smooth)
        c.setShouldAntialias(state.smooth)
    }

    // Re-applies the non-CTM gstate to a slot's context after a swap.
    func applyStateToContext(_ c: CGContext) {
        cgPaintDirty = false
        c.setFillColor(
            red: CGFloat(state.fillR) / 255.0,
            green: CGFloat(state.fillG) / 255.0,
            blue: CGFloat(state.fillB) / 255.0,
            alpha: CGFloat(state.fillA) / 255.0
        )
        c.setStrokeColor(
            red: CGFloat(state.strokeR) / 255.0,
            green: CGFloat(state.strokeG) / 255.0,
            blue: CGFloat(state.strokeB) / 255.0,
            alpha: CGFloat(state.strokeA) / 255.0
        )
        c.setLineWidth(CGFloat(Self.clampedLineWidth(state.lineWidth)))
        c.setLineCap(state.lineCap)
        c.setLineJoin(state.lineJoin)
        c.setMiterLimit(CGFloat(Self.clampedMiterLimit(state.miterLimit)))
        applyLineDash(c)
        c.setAlpha(CGFloat(state.alpha))
        c.setBlendMode(state.composite.blendMode)
        applyShadow(c)
        c.interpolationQuality = state.smooth ? .low : .none
        c.setAllowsAntialiasing(state.smooth)
        c.setShouldAntialias(state.smooth)
    }

    // CoreGraphics builds every dash of a stroke, including those far outside the canvas, so a short dash along
    // a very long path would build an unbounded path. Past this many painted dashes the stroke is drawn undashed.
    var maxDashCount: CGFloat = 1_000_000

    // Key by value so restored and replayed states can share the last pattern.
    private var cachedDash: (segments: [CGFloat], bound: DashBound)?

    final class DashBound {
        var glyphs: GlyphDashCache?
        private let period: CGFloat
        private let thresholds: [CGFloat]

        // FastTwoSum recovers the rounding residual for nonnegative inputs.
        // Round down only when the addition rounded up, preserving exact sums and zeros.
        private static func lowerSum(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
            let sum = a + b
            guard sum.isFinite else { return .infinity }
            let residual = min(a, b) - (sum - max(a, b))
            return residual < 0 ? sum.nextDown : sum
        }

        init(_ segments: [CGFloat]) {
            period = segments.reduce(0, Self.lowerSum)
            let indices = stride(from: 0, to: segments.count, by: 2)
            let paints = indices.map { segments[$0] }.sorted()
            let gaps = indices.map { segments[$0 + 1] }.sorted()
            // At any phase the first painted interval may already be in progress.
            // To touch k more requires k gaps and k-1 complete paints. The shortest
            // such entries give a lower bound on distance, even with zero lengths.
            var distance: CGFloat = 0
            var minima: [CGFloat] = []
            for i in gaps.indices {
                if i > 0 { distance = Self.lowerSum(distance, paints[i - 1]) }
                distance = Self.lowerSum(distance, gaps[i])
                minima.append(distance)
            }
            thresholds = minima
        }

        func count(length: CGFloat) -> CGFloat {
            guard period.isFinite, period > 0, length.isFinite, length >= 0 else { return .infinity }
            let cycles = floor(length / period)
            guard cycles.isFinite else { return .infinity }
            // A rounded-up quotient crossing an integer already charges a whole
            // extra period. Otherwise the fused remainder needs at most one ulp.
            let remainder = length.addingProduct(-cycles, period).nextUp
            var low = 0, high = thresholds.count
            while low < high {
                let mid = (low + high) / 2
                if thresholds[mid] <= remainder { low = mid + 1 } else { high = mid }
            }
            return cycles * CGFloat(thresholds.count) + 1 + CGFloat(low)
        }

        func count(path: CGPath?, coarse: Bool = false) -> CGFloat {
            guard let path else { return 0 }
            var walk = ContourWalk(bound: self, coarse: coarse)
            withUnsafeMutablePointer(to: &walk) { pointer in
                path.apply(info: pointer) { info, element in
                    info!.assumingMemoryBound(to: ContourWalk.self).pointee.visit(element.pointee)
                }
            }
            walk.finish()
            return walk.total
        }

        private struct ContourWalk {
            let bound: DashBound
            let coarse: Bool
            var total: CGFloat = 0
            var length: CGFloat = 0
            var start = CGPoint.zero, last = CGPoint.zero
            var edges = 0
            mutating func finish() {
                guard edges > 0 else { return }
                if coarse {
                    // Manhattan distance bounds the control polygon. Doubling leaves
                    // room for rounding over up to 2^30 edges, with a unit floor for
                    // subnormals. Charge every paint in the partial period.
                    guard edges <= 1 << 30, length.isFinite, bound.period.isFinite, bound.period > 0 else {
                        total = .infinity
                        return
                    }
                    let cycles = floor(2 * max(1, length) / bound.period)
                    total += cycles * CGFloat(bound.thresholds.count) + 1 + CGFloat(bound.thresholds.count)
                } else {
                    total += bound.count(length: length)
                }
                length = 0
                edges = 0
            }
            mutating func walk(_ p: CGPoint) {
                edges += 1
                if coarse {
                    length += abs(p.x - last.x) + abs(p.y - last.y)
                } else if p != last {
                    let dx = abs(p.x - last.x).nextUp
                    let dy = abs(p.y - last.y).nextUp
                    length = (length + hypot(dx, dy).nextUp.nextUp).nextUp
                }
                last = p
            }
            mutating func visit(_ e: CGPathElement) {
                switch e.type {
                case .moveToPoint: finish(); start = e.points[0]; last = start
                case .addLineToPoint: walk(e.points[0])
                case .addQuadCurveToPoint: walk(e.points[0]); walk(e.points[1])
                case .addCurveToPoint: walk(e.points[0]); walk(e.points[1]); walk(e.points[2])
                case .closeSubpath: walk(start); finish()
                @unknown default: total = .infinity
                }
            }
        }
    }

    func withBoundedDash(_ c: CGContext, path: CGPath? = nil, estimate: ((DashBound) -> CGFloat)? = nil, _ stroke: () -> Void) {
        guard !state.lineDash.isEmpty else { return stroke() }
        let bound: DashBound
        if let cachedDash, cachedDash.segments == state.lineDash {
            bound = cachedDash.bound
        } else {
            guard state.lineDash.contains(where: { $0 > 0 }) else { return stroke() }
            bound = DashBound(state.lineDash)
            cachedDash = (state.lineDash, bound)
        }
        let count = estimate?(bound) ?? bound.count(path: path ?? c.path)
        if count <= maxDashCount { return stroke() }
        c.setLineDash(phase: 0, lengths: [])
        stroke()
        applyLineDash(c)
    }

    func applyLineDash(_ c: CGContext) {
        let total = state.lineDash.reduce(CGFloat(0), +)
        if !total.isFinite || total <= 0 {
            c.setLineDash(phase: 0, lengths: [])
        } else {
            // CoreGraphics steps through the pattern to reach the phase, so reduce it to within one period first
            // (fmod is exact; offsets already inside the period are unchanged).
            let offset = CGFloat(state.lineDashOffset)
            c.setLineDash(phase: abs(offset) < total ? offset : fmod(offset, total), lengths: state.lineDash)
        }
    }

    /// Upper bound on CoreGraphics shadow blur radius (px) so hostile blur values stay fast and finite.
    static let maxShadowBlur = 512.0

    // Canvas shadow offsets are in canvas pixels and ignore the CTM; CoreGraphics shadow offsets are in the
    // (y-up) base space, so Y is negated.
    func applyShadow(_ c: CGContext) {
        if state.shadowActive {
            let color = CGColor(colorSpace: Self.colorSpace, components: [
                CGFloat(state.shadowR) / 255.0, CGFloat(state.shadowG) / 255.0,
                CGFloat(state.shadowB) / 255.0, CGFloat(state.shadowA) / 255.0,
            ])
            let ox = Self.clampedShadowOffset(state.shadowOffsetX)
            let oy = Self.clampedShadowOffset(state.shadowOffsetY)
            c.setShadow(offset: CGSize(width: ox, height: -oy),
                        blur: CGFloat(Self.clampedShadowBlur(state.shadowBlur)), color: color)
        } else {
            c.setShadow(offset: .zero, blur: 0, color: nil)
        }
    }

    // MARK: Transform

    private var cgBaseTransform: CGAffineTransform {
        return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(height))
    }

    func setUserTransform(_ m: CGAffineTransform) {
        guard m.a.isFinite, m.b.isFinite, m.c.isFinite, m.d.isFinite, m.tx.isFinite, m.ty.isFinite else { return }
        state.setCtm(m)
        guard !state.singular, let c = ctx else { return }
        let desired = m.concatenating(cgBaseTransform)
        let current = c.ctm
        if current == desired { return }
        c.concatenate(desired.concatenating(current.inverted()))
    }

    func concatUserTransform(_ t: CGAffineTransform) {
        guard t.a.isFinite, t.b.isFinite, t.c.isFinite, t.d.isFinite, t.tx.isFinite, t.ty.isFinite else { return }
        let wasSingular = state.singular
        state.setCtm(t.concatenating(state.ctm))
        if !wasSingular && !state.singular { ctx?.concatenate(t) }
    }

    func translate(x: Double, y: Double) {
        guard x.isFinite, y.isFinite else { return }
        var m = state.ctm
        m.tx = m.a * CGFloat(x) + m.c * CGFloat(y) + m.tx
        m.ty = m.b * CGFloat(x) + m.d * CGFloat(y) + m.ty
        state.setCtm(m)
        if !state.singular { ctx?.translateBy(x: CGFloat(x), y: CGFloat(y)) }
    }

    func scale(x: Double, y: Double) {
        guard x.isFinite, y.isFinite else { return }
        let wasSingular = state.singular
        var m = state.ctm
        m.a *= CGFloat(x)
        m.b *= CGFloat(x)
        m.c *= CGFloat(y)
        m.d *= CGFloat(y)
        state.setCtm(m)
        if !wasSingular && !state.singular { ctx?.scaleBy(x: CGFloat(x), y: CGFloat(y)) }
    }

    func rotate(_ angle: Double) {
        guard angle.isFinite, angle != 0 else { return }
        let wasSingular = state.singular
        let cs = CGFloat(cos(angle)), sn = CGFloat(sin(angle))
        var m = state.ctm
        let a = m.a, b = m.b, cc = m.c, d = m.d
        m.a = a * cs + cc * sn
        m.b = b * cs + d * sn
        m.c = cc * cs - a * sn
        m.d = d * cs - b * sn
        state.setCtm(m)
        if !wasSingular && !state.singular { ctx?.rotate(by: CGFloat(angle)) }
    }

    // MARK: Painting

    // Runs `body` either directly or inside a transparency layer. A layer is needed for Canvas2D "unbounded"
    // composite operations and for shadows of clip-based paints (gradients / patterns / clipped text), so the
    // shadow and blend mode apply to the composited shape rather than the clip. Inside a layer CoreGraphics
    // resets alpha, blend mode, and shadow; they are applied once when the layer is composited.
    @inline(__always)
    func withComposite(_ c: CGContext, layerForShadow: Bool, _ body: (CGContext) -> Void) {
        if state.composite.isUnbounded || (layerForShadow && state.shadowActive) {
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            c.saveGState()
            body(c)
            c.restoreGState()
            c.endTransparencyLayer()
        } else {
            body(c)
        }
    }

    // Paints `paint` across the current clip.
    func drawPaint(_ paint: CanvasPaint, in c: CGContext) {
        let extend: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        switch paint {
        case let .linear(gradient, start, end):
            if start == end { return }
            c.drawLinearGradient(gradient, start: start, end: end, options: extend)
        case let .radial(gradient, startCenter, startRadius, endCenter, endRadius):
            if startCenter == endCenter && startRadius == endRadius { return }
            c.drawRadialGradient(gradient, startCenter: startCenter, startRadius: startRadius,
                                 endCenter: endCenter, endRadius: endRadius, options: extend)
        case let .pattern(pattern):
            let w = CGFloat(pattern.image.width), h = CGFloat(pattern.image.height)
            guard w > 0, h > 0 else { return }
            c.saveGState()
            c.interpolationQuality = state.smooth ? .low : .none
            // Pattern-local transform (CanvasPattern.setTransform) is concatenated with the context CTM in user
            // space, before the y-flip that maps image rows into our top-down coordinate system. A non-identity
            // transform also invalidates the repeat-axis clip (which depends on an axis-aligned frame), so only
            // apply that clip for the identity-transform fast path.
            let hasLocalTransform = !pattern.transform.isIdentity
            if hasLocalTransform { c.concatenate(pattern.transform) }
            if !hasLocalTransform {
                let bounds = c.boundingBoxOfClipPath
                switch pattern.repetition {
                case .repeatX: c.clip(to: CGRect(x: bounds.minX, y: 0, width: bounds.width, height: h))
                case .repeatY: c.clip(to: CGRect(x: 0, y: bounds.minY, width: w, height: bounds.height))
                case .noRepeat: c.clip(to: CGRect(x: 0, y: 0, width: w, height: h))
                case .repeatBoth: break
                }
            } else if pattern.repetition == .noRepeat {
                c.clip(to: CGRect(x: 0, y: 0, width: w, height: h))
            }
            // Local flip so image rows draw top-down in our y-down user space; tile phase stays at (0, 0).
            c.translateBy(x: 0, y: h)
            c.scaleBy(x: 1, y: -1)
            let tile = CGRect(x: 0, y: 0, width: w, height: h)
            if pattern.repetition == .noRepeat {
                c.draw(pattern.image, in: tile)
            } else {
                c.draw(pattern.image, in: tile, byTiling: true)
            }
            c.restoreGState()
        }
    }

    // Fills the current path, which CoreGraphics consumes; callers restore it when Canvas semantics require.
    private func paintFillConsumingPath(_ c: CGContext, rule: CGPathFillRule) {
        if let paint = state.fillPaint {
            withComposite(c, layerForShadow: true) { c in
                c.clip(using: rule)
                drawPaint(paint, in: c)
            }
        } else {
            withComposite(c, layerForShadow: false) { c in c.fillPath(using: rule) }
        }
    }

    private func paintStrokeConsumingPath(_ c: CGContext) {
        if let paint = state.strokePaint {
            withComposite(c, layerForShadow: true) { c in
                withBoundedDash(c) { c.replacePathWithStrokedPath() }
                if c.isPathEmpty { return }
                c.clip()
                drawPaint(paint, in: c)
            }
        } else {
            withComposite(c, layerForShadow: false) { c in withBoundedDash(c) { c.strokePath() } }
        }
    }

    // Layered bodies run inside save/restore; unlayered paint bodies need their own scope for the clip.
    private func scopedPaint(_ c: CGContext, _ body: () -> Void) {
        c.saveGState()
        body()
        c.restoreGState()
    }

    @inline(__always)
    private func restorePath(_ c: CGContext, _ saved: CGPath?) {
        c.beginPath()
        if let p = saved { c.addPath(p) }
    }

    // MARK: Filtered-draw geometry helpers (used by the filter pipeline extension)

    // Device-space (top-left pixel) bounds of a user-space rect under the current transform.
    @inline(__always)
    func deviceBounds(_ rect: CGRect, outset: CGFloat) -> CGRect {
        return rect.standardized.insetBy(dx: -outset, dy: -outset).applying(state.ctm)
    }

    // How far a stroke can reach past its path: half the line width, scaled up for miter joins and square caps.
    var strokeOutset: CGFloat {
        let reach = state.lineJoin == .miter ? max(1.5, Self.clampedMiterLimit(state.miterLimit)) : 1.5
        return CGFloat(Self.clampedLineWidth(state.lineWidth) * 0.5 * reach) + 1
    }

    // MARK: Drawing

    func fillCurrentPath(rule: CGPathFillRule) {
        guard let c = ctx, !state.singular, !c.isPathEmpty else { return }
        if let filter = state.filter {
            drawFiltered(filter, bounds: deviceBounds(c.boundingBoxOfPath, outset: 1)) { fillCurrentPath(rule: rule) }
            return
        }
        syncCGPaintIfNeeded()
        ensureBackSynced()
        let saved = c.path
        let touched = deviceBounds(c.boundingBoxOfPath, outset: 1)
        if state.fillPaint == nil && !state.composite.isUnbounded {
            c.fillPath(using: rule)
        } else {
            scopedPaint(c) { paintFillConsumingPath(c, rule: rule) }
        }
        restorePath(c, saved)
        markDirty(device: touched)
    }

    func strokeCurrentPath() {
        guard let c = ctx, !state.singular, !c.isPathEmpty else { return }
        if let filter = state.filter {
            drawFiltered(filter, bounds: deviceBounds(c.boundingBoxOfPath, outset: strokeOutset)) { strokeCurrentPath() }
            return
        }
        syncCGPaintIfNeeded()
        ensureBackSynced()
        let saved = c.path
        let touched = deviceBounds(saved?.boundingBox ?? c.boundingBoxOfPath, outset: strokeOutset)
        if state.strokePaint == nil && !state.composite.isUnbounded {
            withBoundedDash(c, path: saved) { c.strokePath() }
        } else {
            scopedPaint(c) { paintStrokeConsumingPath(c) }
        }
        restorePath(c, saved)
        markDirty(device: touched)
    }

    func fillRectSlow(x: Double, y: Double, w: Double, h: Double) {
        guard let c = ctx, !state.singular, w != 0, h != 0, w.isFinite, h.isFinite else { return }
        let rect = CGRect(x: x, y: y, width: w, height: h)
        if let filter = state.filter {
            drawFiltered(filter, bounds: deviceBounds(rect, outset: 1)) { fillRectSlow(x: x, y: y, w: w, h: h) }
            return
        }
        syncCGPaintIfNeeded()
        ensureBackSynced()
        let saved = c.isPathEmpty ? nil : c.path
        if state.fillPaint == nil && !state.composite.isUnbounded {
            c.fill(rect)
        } else {
            c.beginPath()
            c.addRect(rect)
            scopedPaint(c) { paintFillConsumingPath(c, rule: .winding) }
        }
        restorePath(c, saved)
        markDirty(device: deviceBounds(rect, outset: 1))
    }

    func strokeRect(x: Double, y: Double, w: Double, h: Double) {
        guard let c = ctx, !state.singular, w.isFinite, h.isFinite, w != 0 || h != 0 else { return }
        if let filter = state.filter {
            drawFiltered(filter, bounds: deviceBounds(CGRect(x: x, y: y, width: w, height: h), outset: strokeOutset)) {
                strokeRect(x: x, y: y, w: w, h: h)
            }
            return
        }
        syncCGPaintIfNeeded()
        ensureBackSynced()
        let saved = c.isPathEmpty ? nil : c.path
        if w != 0 && h != 0 && state.strokePaint == nil && !state.composite.isUnbounded {
            withBoundedDash(c, estimate: { $0.count(length: 2 * CGFloat(abs(w) + abs(h)).nextUp) }) {
                c.stroke(CGRect(x: x, y: y, width: w, height: h))
            }
            restorePath(c, saved)
            markDirty(device: deviceBounds(CGRect(x: x, y: y, width: w, height: h), outset: strokeOutset))
            return
        }
        c.beginPath()
        if w == 0 || h == 0 {
            c.move(to: CGPoint(x: x, y: y))
            c.addLine(to: CGPoint(x: x + w, y: y + h))
        } else {
            c.addRect(CGRect(x: x, y: y, width: w, height: h))
        }
        scopedPaint(c) { paintStrokeConsumingPath(c) }
        restorePath(c, saved)
        markDirty(device: deviceBounds(CGRect(x: x, y: y, width: w, height: h), outset: strokeOutset))
    }

    // clearRect ignores globalAlpha, compositing, and shadows, but honors the clip and transform.
    func clearRectSlow(x: Double, y: Double, w: Double, h: Double) {
        guard let c = ctx, !state.singular else { return }
        syncCGPaintIfNeeded()
        ensureBackSynced()
        let saved = c.isPathEmpty ? nil : c.path
        c.saveGState()
        c.setShadow(offset: .zero, blur: 0, color: nil)
        c.setAlpha(1)
        c.setBlendMode(.normal)
        c.clear(CGRect(x: x, y: y, width: w, height: h))
        c.restoreGState()
        restorePath(c, saved)
        noteDamage(deviceBounds(CGRect(x: x, y: y, width: w, height: h), outset: 1))
        presentationChanged()
    }

    // An immutable snapshot of the current pixels that does not disturb presentation bookkeeping.
    func copyCurrentImage() -> CGImage? {
        guard width > 0, height > 0, let c = ctx else { return nil }
        if !doubleBuffered { return snapshotImage() }
        ensureBackSynced()
        return c.makeImage()
    }

    private func makeZeroCopyImage(for slot: BufferSlot) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let retained = Unmanaged.passRetained(slot.box).toOpaque()
        guard let provider = CGDataProvider(
            dataInfo: retained,
            data: slot.box.bytes,
            size: slot.box.byteCount,
            releaseData: releasePixelBufferBox
        ) else {
            Unmanaged<PixelBufferBox>.fromOpaque(retained).release()
            return nil
        }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: Self.colorSpace,
            bitmapInfo: Self.bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    // Pick a back slot whose PixelBufferBox is NOT retained by any published CGImage / CoreAnimation frame.
    // Reuses an idle pooled slot in steady state (0 copies, 0 allocations), or allocates a fresh slot if all
    // pooled slots are still held externally so published CGImages are strictly immutable.
    // IOSurface-backed slots must additionally be released by the compositor (IOSurfaceIsInUse == false).
    private func selectWritableBackSlot(excluding frontIdx: Int, touchedSurface: inout Bool) -> Int? {
        var skippedCompositorHeld = false
        for idx in 0..<slots.count where idx != frontIdx {
            if slots[idx].box.surface != nil { touchedSurface = true }
            if slots[idx].box.isInUseByCompositor {
                skippedCompositorHeld = true
                continue
            }
            if isKnownUniquelyReferenced(&slots[idx].box) {
                if skippedCompositorHeld {
                    surfaceWaitCount += 1
                }
                return idx
            }
        }
        if skippedCompositorHeld {
            surfaceWaitCount += 1
        }
        guard let fresh = makeSlot(width: width, height: height) else { return nil }
        if fresh.box.surface != nil { touchedSurface = true }
        if slots.count < 4 {
            slots.append(fresh)
            return slots.count - 1
        }
        // Pool full and every non-front slot is still retained externally: detach one busy slot from the pool
        // (its CGDataProvider keeps its PixelBufferBox alive until released) and install the fresh slot.
        let replaceIdx = (frontIdx + 1) % slots.count
        slots[replaceIdx] = fresh
        return replaceIdx
    }

    // Publishes the active slot as the front buffer (releasing its CPU write lock) and activates a writable back
    // slot (taking its CPU write lock). The back slot lazily syncs from the front on its first partial draw.
    // Returns false (changing nothing) when no writable back slot exists; the caller must then not publish
    // the active buffer, which drawing keeps writing.
    @discardableResult
    private func swapToBackSlot(publishing frontIdx: Int) -> Bool {
        if frontIdx == activeSlot { ensureBackSynced(trackSurfaceLock: true) }  // never publish a buffer still waiting on its sync
        var touchedSurface = slots[frontIdx].box.surface != nil
        let t0 = prefersIOSurface ? mach_absolute_time() : 0
        defer {
            if touchedSurface {
                surfaceWaitTicks &+= mach_absolute_time() &- t0
            }
        }
        guard let nextIdx = selectWritableBackSlot(excluding: frontIdx, touchedSurface: &touchedSurface) else { return false }
        let frontBox = slots[frontIdx].box
        frontBox.unlockCPUWrite()
        presentedSlot = frontIdx
        dirty = false
        for idx in slots.indices where idx != frontIdx { slots[idx].box.syncPending?.formUnion(syncDamage) }
        frontBox.syncPending = CanvasTileMask(width: width, height: height)
        syncDamage.reset()
        activeSlot = nextIdx
        let nextSlot = slots[nextIdx]
        nextSlot.box.lockForCPUWrite()
        bytes = nextSlot.box.bytes
        pixels32 = nextSlot.box.pixels32
        let previousCtx = ctx
        ctx = nextSlot.ctx
        if let previousCtx, previousCtx !== nextSlot.ctx { carryTransformAndPath(from: previousCtx, to: nextSlot.ctx) }
        applyStateToContext(nextSlot.ctx)
        needsSyncFromFront = true
        return true
    }

    // Zero-copy immutable multi-buffered presentation for main display canvas.
    // Returns nil when nothing changed since the previous presentation.
    func presentImage() -> CGImage? {
        return presentImageImpl(countFallback: prefersIOSurface && doubleBuffered)
    }

    private func presentImageImpl(countFallback: Bool) -> CGImage? {
        guard width > 0, height > 0, let c = ctx else { return nil }
        if !dirty && !layerStale { return nil }
        if doubleBuffered && slots.count >= 2 && canSwapSafely(c) {
            let frontIdx = activeSlot
            guard let img = makeZeroCopyImage(for: slots[frontIdx]) else {
                if countFallback { surfaceFallbackCount += 1 }
                ensureBackSynced(trackSurfaceLock: true)
                let img = snapshotImage()
                if img != nil { layerStale = false }
                return img
            }
            // The previous images may be the last owners of the old front; drop them so it can be reused.
            presentedImage = nil
            cachedImage = nil
            if swapToBackSlot(publishing: frontIdx) {
                presentedImage = img
                cachedImage = img
                layerStale = false
                return img
            }
        }
        if countFallback { surfaceFallbackCount += 1 }
        ensureBackSynced(trackSurfaceLock: true)
        let img = snapshotImage()
        presentedSlot = activeSlot
        presentedImage = img
        if img != nil { layerStale = false }
        return img
    }

    // Overlay presentation (a render surface composites the canvas into its own frame; no CALayer): hands
    // `body` the active buffer's pixels and what to upload. The consumer keeps a ring of `overlayRingSize`
    // copies so it never writes one the GPU may still be reading. Every write and clear marks `overlayDamage`;
    // each frame with damage folds it into every copy's pending mask, moves to the next copy and sends that
    // copy's pending tiles. A frame without damage re-draws the current copy and sends nothing. No buffer
    // swap happens; drawing continues in place.
    // `overlayTargets[k]` is copy k's pending damage (nil: needs a full upload). `layerStale` says whether a
    // layer still needs the current pixels published (writes, GL frames, which leave the layer empty);
    // snapshots do not clear it, only a drawable or image presentation does.
    static let overlayRingSize: Int = {
        let n = Int(ProcessInfo.processInfo.environment["COUCHKIT_HUD_GL_RING"] ?? "") ?? 3
        return max(1, min(CouchOverlayFrame.maxTargets, n))
    }()
    private var overlayTargets: [CanvasTileMask?] = []
    private var overlayCurrent = 0
    private var overlayDamage = CanvasTileMask(width: 0, height: 0)
    private var layerStale = true

    private var inOverlayFrame = false
    private var overlayFrameCounted = false  // diagnostics: a refused overlay already ticked this frame's window

    // Zero-copy variant: when `preferSurface` is set and the canvas can swap, a frame with damage publishes the
    // active IOSurface slot as the front buffer (drawing continues in a back slot that syncs only the changed
    // tiles) and hands the consumer that surface to sample directly; a frame without damage hands the same
    // surface again. The consumer must hold an IOSurface use count while the GPU reads it, which keeps the
    // slot out of rotation. Frames that cannot swap fall back to the upload path.
    private var surfaceFront: Int?

    func withOverlayFrame(preferSurface: Bool = false, _ body: (CouchOverlayFrame) -> Bool) -> Bool {
        guard !inOverlayFrame, width > 0, height > 0, let c = ctx, activeSlot < slots.count else { return false }
        inOverlayFrame = true
        defer { inOverlayFrame = false }
        if CouchHUDDiagnostics.enabled { CouchHUDDiagnostics.endFrame() }
        let consumed: Bool
        if preferSurface, doubleBuffered, let viaSurface = withSurfaceFrame(c, body) {
            consumed = viaSurface
        } else {
            consumed = withUploadFrame(body)
            if consumed, preferSurface, prefersIOSurface, doubleBuffered {
                surfaceFallbackCount += 1
            }
        }
        overlayFrameCounted = !consumed  // a refused overlay falls back to the layer within this frame
        return consumed
    }

    private func withSurfaceFrame(_ c: CGContext, _ body: (CouchOverlayFrame) -> Bool) -> Bool? {
        let damagePixels = overlayDamage.markedPixels, damageTilePixels = overlayDamage.tilePixels
        var front = surfaceFront.flatMap { $0 < slots.count && $0 == presentedSlot && $0 != activeSlot ? $0 : nil }
        if front == nil || !overlayDamage.isEmpty {
            let frontIdx = activeSlot
            guard canSwapSafely(c), slots[frontIdx].box.surface != nil,
                  swapToBackSlot(publishing: frontIdx) else { return nil }
            presentedImage = nil
            cachedImage = nil
            front = frontIdx
            surfaceFront = frontIdx
            overlayDamage.reset()
        }
        guard let frontIdx = front, let surface = slots[frontIdx].box.surface else { return nil }
        let box = slots[frontIdx].box
        let consumed = body(CouchOverlayFrame(bytes: UnsafePointer(box.bytes), width: width, height: height,
                                              rowBytes: width * 4, changed: [], reallocate: false,
                                              isBlank: box.tiles.isEmpty, target: 0, damagePixels: damagePixels,
                                              damageTilePixels: damageTilePixels, surface: surface))
        // The upload ring did not see these changes.
        overlayTargets = Array(repeating: nil, count: Self.overlayRingSize)
        if consumed {
            layerStale = true
        } else {
            if layerStale { dirty = true }
            surfaceFront = nil
        }
        return consumed
    }

    private func withUploadFrame(_ body: (CouchOverlayFrame) -> Bool) -> Bool {
        surfaceFront = nil
        ensureBackSynced(trackSurfaceLock: true)
        let box = slots[activeSlot].box
        let ring = Self.overlayRingSize
        if overlayTargets.count != ring { overlayTargets = Array(repeating: nil, count: ring); overlayCurrent = 0 }
        var target = overlayCurrent
        let damagePixels = overlayDamage.markedPixels, damageTilePixels = overlayDamage.tilePixels
        if !overlayDamage.isEmpty || overlayTargets[target] == nil {
            for k in 0..<ring { overlayTargets[k]?.formUnion(overlayDamage) }
            overlayDamage.reset()
            target = (overlayCurrent + 1) % ring
        }
        let pending = overlayTargets[target]
        // Writes during `body` land in overlayDamage for the next frame; a resize empties overlayTargets.
        let consumed = body(CouchOverlayFrame(bytes: UnsafePointer(box.bytes), width: width, height: height,
                                              rowBytes: width * 4, changed: pending?.rects() ?? [],
                                              reallocate: pending == nil, isBlank: box.tiles.isEmpty,
                                              target: target, damagePixels: damagePixels,
                                              damageTilePixels: damageTilePixels, surface: nil))
        guard overlayTargets.count == ring else { return consumed }
        if consumed {
            overlayTargets[target] = CanvasTileMask(width: width, height: height)
            overlayCurrent = target
            layerStale = true
        } else {
            // The caller shows this frame as a layer (which swaps buffers); resend everything next time.
            if layerStale { dirty = true }
            overlayTargets = Array(repeating: nil, count: ring)
        }
        return consumed
    }

    // Zero-copy presentation for CALayer.contents: returns the front IOSurface itself (no CGImage, no pixel copy)
    // when the active slot is IOSurface-backed and can swap; otherwise falls back to presentImage()'s CGImage.
    // The surface is recycled only after CoreAnimation stops using it (IOSurfaceIsInUse); callers that keep the
    // surface outside CALayer must IOSurfaceIncrementUseCount it themselves.
    func presentDrawable() -> Any? {
        guard width > 0, height > 0, let c = ctx else { return nil }
        // A frame whose overlay was refused presents here too; count it once.
        if CouchHUDDiagnostics.enabled, !overlayFrameCounted { CouchHUDDiagnostics.endFrame() }
        overlayFrameCounted = false
        if !dirty && !layerStale { return nil }
        if doubleBuffered && slots.count >= 2 && canSwapSafely(c),
           let surface = slots[activeSlot].box.surface, swapToBackSlot(publishing: activeSlot) {
            presentedImage = nil
            cachedImage = nil
            layerStale = false
            return surface
        }
        if prefersIOSurface && doubleBuffered {
            surfaceFallbackCount += 1
        }
        return presentImageImpl(countFallback: false)
    }

    func snapshotImage() -> CGImage? {
        guard width > 0, height > 0, let c = ctx else { return nil }
        if !dirty, let img = cachedImage ?? presentedImage { return img }
        ensureBackSynced()
        let img = c.makeImage()
        cachedImage = img
        dirty = false
        return img
    }

    func markPixelWrite(x: Int, y: Int, w: Int, h: Int) {
        guard residentDamage != nil else { markDirty(); return }
        if activeSlot < slots.count { slots[activeSlot].box.tiles.mark(x0: x, y0: y, x1: x + w, y1: y + h) }
        noteDamage(x0: x, y0: y, x1: x + w, y1: y + h)
        presentationChanged()
    }

    // A write whose extent isn't tracked: every tile may now hold pixels.
    @inline(__always)
    func markDirty(file: StaticString = #fileID, line: UInt = #line) {
        if activeSlot < slots.count { slots[activeSlot].box.tiles.markAll() }
        markPresentationDirty(file: file, line: line)  // damage: everything
    }

    // A write confined to `device` (top-left pixel space), widened for antialiasing and the current shadow.
    @inline(__always)
    func markDirty(device: CGRect, file: StaticString = #fileID, line: UInt = #line) {
        if activeSlot < slots.count {
            var r = device.insetBy(dx: -2, dy: -2)
            if state.shadowActive {
                let reach = CGFloat(Self.clampedShadowBlur(state.shadowBlur) * 2 + 2)
                let ox = CGFloat(Self.clampedShadowOffset(state.shadowOffsetX))
                let oy = CGFloat(Self.clampedShadowOffset(state.shadowOffsetY))
                r = r.union(r.offsetBy(dx: ox, dy: oy)
                    .insetBy(dx: -reach, dy: -reach))
            }
            slots[activeSlot].box.tiles.mark(r)
            // Unbounded composites (copy, source-in, ...) also clear everything outside the source.
            if state.composite.isUnbounded { noteDamageAll(file: file, line: line, kind: "unbounded") } else { noteDamage(r, file: file, line: line) }
            presentationChanged()
        } else {
            markPresentationDirty(file: file, line: line)
        }
    }

    // A change of unknown extent (the tile mask is still a valid over-approximation, e.g. pixels only moved
    // toward transparent): every pixel counts as changed for an overlay consumer.
    @inline(__always)
    func markPresentationDirty(file: StaticString = #fileID, line: UInt = #line) {
        noteDamageAll(file: file, line: line, kind: "all")
        presentationChanged()
    }

    // Damage feeds two consumers: the overlay ring (`overlayDamage`, reset per overlay frame) and the swap
    // chain (`syncDamage`, reset per swap, so a back buffer syncs only the tiles that changed since it was
    // last current).
    private var syncDamage = CanvasTileMask(width: 0, height: 0)
    @inline(__always) private func noteDamage(x0: Int, y0: Int, x1: Int, y1: Int, file: StaticString = #fileID, line: UInt = #line) {
        residentDamage?(CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
        let was = !CouchHUDDiagnostics.enabled || syncDamage.isFull
        overlayDamage.mark(x0: x0, y0: y0, x1: x1, y1: y1)
        syncDamage.mark(x0: x0, y0: y0, x1: x1, y1: y1)
        noteFullDamageIfNew(was, file, line, "rect")
    }
    @inline(__always) private func noteDamage(_ r: CGRect, file: StaticString = #fileID, line: UInt = #line) {
        residentDamage?(r)
        let was = !CouchHUDDiagnostics.enabled || syncDamage.isFull
        overlayDamage.mark(r)
        syncDamage.mark(r)
        noteFullDamageIfNew(was, file, line, "rect")
    }
    @inline(__always) private func noteDamageAll(file: StaticString = #fileID, line: UInt = #line, kind: StaticString = "all") {
        residentDamage?(nil)
        let was = !CouchHUDDiagnostics.enabled || syncDamage.isFull
        overlayDamage.markAll()
        syncDamage.markAll()
        noteFullDamageIfNew(was, file, line, kind)
    }
    @inline(__always) private func noteDamage(union m: CanvasTileMask, file: StaticString = #fileID, line: UInt = #line) {
        residentDamage?(nil)
        let was = !CouchHUDDiagnostics.enabled || syncDamage.isFull
        overlayDamage.formUnion(m)
        syncDamage.formUnion(m)
        noteFullDamageIfNew(was, file, line, "union")
    }
    @inline(__always) private func noteFullDamageIfNew(_ was: Bool, _ file: StaticString, _ line: UInt, _ kind: StaticString) {
        if !was, doubleBuffered, syncDamage.isFull {
            CouchHUDDiagnostics.noteFullDamage("\(kind) \(file):\(line)")
        }
    }

    // Callers that changed pixels note the damage first.
    @inline(__always)
    private func presentationChanged() {
        dirty = true
        layerStale = true
        cachedImage = nil
    }

    func setFill(r: Int, g: Int, b: Int, a: Int) {
        let cr = max(0, min(255, r))
        let cg = max(0, min(255, g))
        let cb = max(0, min(255, b))
        let ca = max(0, min(255, a))
        if state.fillPaint == nil && state.fillR == cr && state.fillG == cg && state.fillB == cb && state.fillA == ca {
            return
        }
        state.fillR = cr
        state.fillG = cg
        state.fillB = cb
        state.fillA = ca
        state.fillPaint = nil
        cgPaintDirty = true
    }

    func setStroke(r: Int, g: Int, b: Int, a: Int) {
        let cr = max(0, min(255, r))
        let cg = max(0, min(255, g))
        let cb = max(0, min(255, b))
        let ca = max(0, min(255, a))
        state.strokeR = cr
        state.strokeG = cg
        state.strokeB = cb
        state.strokeA = ca
        state.strokePaint = nil
        ctx?.setStrokeColor(red: CGFloat(cr) / 255.0, green: CGFloat(cg) / 255.0, blue: CGFloat(cb) / 255.0, alpha: CGFloat(ca) / 255.0)
    }

    func setLineWidth(_ lw: Double) {
        guard lw.isFinite, lw > 0 else { return }
        state.lineWidth = lw
        ctx?.setLineWidth(CGFloat(Self.clampedLineWidth(lw)))
    }

    func setMiterLimit(_ limit: Double) {
        guard limit.isFinite, limit > 0 else { return }
        state.miterLimit = limit
        ctx?.setMiterLimit(CGFloat(Self.clampedMiterLimit(limit)))
    }

    @inline(__always)
    static func exactInt(_ v: Double) -> Int? {
        guard v.isFinite, v >= -1_000_000.0, v <= 1_000_000.0, v.rounded(.towardZero) == v else { return nil }
        return Int(v)
    }

    // Fast-path integer-aligned rect clear (avoids CoreGraphics per-clear overhead).
    @inline(__always)
    func clearRectFast(x: Double, y: Double, w: Double, h: Double) -> Bool {
        guard state.simpleCtm, (!state.clipped || state.hasClipRect),
              w > 0, h > 0, let dst32 = pixels32 else { return false }
        let rx0 = state.tx + x * state.sx
        let ry0 = state.ty + y * state.sy
        let rx1 = state.tx + (x + w) * state.sx
        let ry1 = state.ty + (y + h) * state.sy
        guard let ix0 = Self.exactInt(min(rx0, rx1)), let iy0 = Self.exactInt(min(ry0, ry1)),
              let ix1 = Self.exactInt(max(rx0, rx1)), let iy1 = Self.exactInt(max(ry0, ry1)) else { return false }
        let minX = state.hasClipRect ? max(0, state.clipX0) : 0
        let minY = state.hasClipRect ? max(0, state.clipY0) : 0
        let maxX = state.hasClipRect ? min(width, state.clipX1) : width
        let maxY = state.hasClipRect ? min(height, state.clipY1) : height
        let cx0 = max(minX, ix0), cy0 = max(minY, iy0)
        let cx1 = min(maxX, ix1), cy1 = min(maxY, iy1)
        if cx0 >= cx1 || cy0 >= cy1 { return true }
        let cw = width
        if cx0 == 0 && cy0 == 0 && cx1 == cw && cy1 == height, activeSlot < slots.count {
            // Whole-canvas clear: only tiles that may hold pixels need zeroing, and the stale front copy is moot.
            // Damage is what the logical canvas held: the front copy while a sync is pending (the back buffer's
            // stale pixels were never visible), else the active buffer. Zeroing still follows the active buffer.
            let box = slots[activeSlot].box
            let logical = needsSyncFromFront && presentedSlot < slots.count ? slots[presentedSlot].box.tiles : box.tiles
            needsSyncFromFront = false
            box.tiles.forEachRun { y0, y1, x0, x1 in
                let count = x1 - x0
                if x0 == 0 && x1 == cw {
                    (dst32 + y0 * cw).initialize(repeating: 0, count: (y1 - y0) * cw)
                } else {
                    for py in y0..<y1 { (dst32 + py * cw + x0).initialize(repeating: 0, count: count) }
                }
            }
            noteDamage(union: logical)
            box.tiles.reset()
            box.syncPending = CanvasTileMask(width: width, height: height)
            presentationChanged()
            return true
        }
        ensureBackSynced()
        if cx0 == 0 && cx1 == cw {
            (dst32 + cy0 * cw).initialize(repeating: 0, count: (cy1 - cy0) * cw)
        } else {
            let count = cx1 - cx0
            for py in cy0..<cy1 {
                (dst32 + py * cw + cx0).initialize(repeating: 0, count: count)
            }
        }
        noteDamage(x0: cx0, y0: cy0, x1: cx1, y1: cy1)
        presentationChanged()
        return true
    }

    @inline(__always)
    func directFillRectEdges(x: Double, y: Double, w: Double, h: Double) -> MetalBackingRect.Clip? {
        guard state.allowsDirectPixelDraw, state.fillPaint == nil, (!state.clipped || state.hasClipRect),
              w > 0, h > 0, pixels32 != nil else { return nil }
        let rx0 = state.tx + x * state.sx
        let ry0 = state.ty + y * state.sy
        let rx1 = state.tx + (x + w) * state.sx
        let ry1 = state.ty + (y + h) * state.sy
        guard let ix0 = Self.exactInt(min(rx0, rx1)), let iy0 = Self.exactInt(min(ry0, ry1)),
              let ix1 = Self.exactInt(max(rx0, rx1)), let iy1 = Self.exactInt(max(ry0, ry1)) else { return nil }
        return (ix0, iy0, ix1, iy1)
    }

    // Fast-path integer-aligned premultiplied RGBA32 rect fill (avoids CoreGraphics per-rect overhead).
    @inline(__always)
    func fillRectFast(x: Double, y: Double, w: Double, h: Double) -> Bool {
        guard let (ix0, iy0, ix1, iy1) = directFillRectEdges(x: x, y: y, w: w, h: h),
              let dst32 = pixels32 else { return false }
        let minX = state.hasClipRect ? max(0, state.clipX0) : 0
        let minY = state.hasClipRect ? max(0, state.clipY0) : 0
        let maxX = state.hasClipRect ? min(width, state.clipX1) : width
        let maxY = state.hasClipRect ? min(height, state.clipY1) : height
        let cx0 = max(minX, ix0), cy0 = max(minY, iy0)
        let cx1 = min(maxX, ix1), cy1 = min(maxY, iy1)
        if cx0 >= cx1 || cy0 >= cy1 { return true }
        let effA = max(0, min(255, Int((Double(state.fillA) * state.alpha).rounded())))
        if effA == 0 { return true }
        let cw = width
        if effA == 255 {
            if cx0 == 0 && cy0 == 0 && cx1 == cw && cy1 == height {
                needsSyncFromFront = false
            } else {
                ensureBackSynced()
            }
            var px = UInt32(state.fillR) | (UInt32(state.fillG) << 8) | (UInt32(state.fillB) << 16) | 0xFF000000
            let count = cx1 - cx0
            if cx0 == 0 && cx1 == cw {
                memset_pattern4(dst32 + cy0 * cw, &px, (cy1 - cy0) * cw * 4)
            } else {
                let byteCount = count * 4
                for py in cy0..<cy1 {
                    memset_pattern4(dst32 + py * cw + cx0, &px, byteCount)
                }
            }
        } else {
            ensureBackSynced()
            let sr = UInt32((state.fillR * effA + 127) / 255)
            let sg = UInt32((state.fillG * effA + 127) / 255)
            let sb = UInt32((state.fillB * effA + 127) / 255)
            let sa = UInt32(effA)
            let invA = UInt32(255 - effA)
            let count = cx1 - cx0
            for py in cy0..<cy1 {
                let row = dst32 + py * cw + cx0
                for i in 0..<count {
                    let d = row[i]
                    let dr = (d & 0xFF) &* invA &+ 128
                    let dg = ((d >> 8) & 0xFF) &* invA &+ 128
                    let db = ((d >> 16) & 0xFF) &* invA &+ 128
                    let da = (d >> 24) &* invA &+ 128
                    let outR = min(255, sr &+ ((dr &+ (dr >> 8)) >> 8))
                    let outG = min(255, sg &+ ((dg &+ (dg >> 8)) >> 8))
                    let outB = min(255, sb &+ ((db &+ (db >> 8)) >> 8))
                    let outA = min(255, sa &+ ((da &+ (da >> 8)) >> 8))
                    row[i] = outR | (outG << 8) | (outB << 16) | (outA << 24)
                }
            }
        }
        if activeSlot < slots.count { slots[activeSlot].box.tiles.mark(x0: cx0, y0: cy0, x1: cx1, y1: cy1) }
        noteDamage(x0: cx0, y0: cy0, x1: cx1, y1: cy1)
        presentationChanged()
        return true
    }

    private func drawLighter2x(src: CouchBitmapCanvas, dx: Double, dy: Double) -> Bool {
        guard !state.smooth, !state.clipped, !state.hasClipRect, !state.shadowActive,
              state.filter == nil, state.simpleCtm, !state.singular, state.sx == 2, state.sy == 2,
              state.tx == 0, state.ty == 0, id != src.id, let dst = pixels32,
              let x = Self.exactInt(dx), let y = Self.exactInt(dy),
              width % 2 == 0, height % 2 == 0,
              ctx?.ctm == CGAffineTransform(a: 2, b: 0, c: 0, d: -2, tx: 0, ty: CGFloat(height)),
              (0...1).contains(state.alpha) else { return false }
        let scaledAlpha = state.alpha * 255
        let alpha = scaledAlpha.rounded()
        // Core Graphics can round neighboring Floats up even when both Float and Double round down.
        let midpointMargin = 4 * Double(Float.ulpOfOne) * 255
        guard abs(scaledAlpha - alpha) < 0.5 - midpointMargin else { return false }
        let x0 = max(0, -x), y0 = max(0, -y)
        let x1 = min(src.width, width / 2 - x), y1 = min(src.height, height / 2 - y)
        if x0 >= x1 || y0 >= y1 { return true }
        // The slow path crops outward before scaling. Reject floating point spill into adjacent texels.
        func exactCrop(_ lo: Int, _ hi: Int, _ size: Int) -> Bool {
            let a = Double(lo) / Double(size), b = Double(hi) / Double(size)
            return a * Double(size) == Double(lo) && (b - a) * Double(size) == Double(hi - lo)
        }
        guard exactCrop(x0, x1, src.width), exactCrop(y0, y1, src.height) else { return false }
        return src.withReadPixels32 { pixels in
            guard let pixels, pixels != dst else { return false }
            ensureBackSynced()
            let factor = UInt64(alpha)
            // Put alternating bytes into four independent 16-bit lanes.
            let lanes: UInt64 = 0x00ff00ff00ff00ff
            @inline(__always) func spread(_ p: UInt32) -> UInt64 {
                (UInt64(p) | (UInt64(p) << 24)) & lanes
            }
            @inline(__always) func add(_ p: UInt32, _ light: UInt64) -> UInt32 {
                let sum = spread(p) &+ light
                let overflow = (sum >> 8) & 0x0001000100010001
                let saturated = (sum | (overflow &* 255)) & lanes
                return UInt32(truncatingIfNeeded: saturated | (saturated >> 24))
            }
            for row in y0..<y1 {
                let source = pixels + row * src.width
                let top = dst + (row + y) * 2 * width + (x0 + x) * 2
                for col in x0..<x1 {
                    let pixel = source[col]
                    if pixel == 0 { continue }
                    let scaled = spread(pixel) &* factor &+ 0x0080008000800080
                    let light = ((scaled &+ ((scaled >> 8) & lanes)) >> 8) & lanes
                    let i = (col - x0) * 2
                    top[i] = add(top[i], light)
                    top[i + 1] = add(top[i + 1], light)
                    top[i + width] = add(top[i + width], light)
                    top[i + width + 1] = add(top[i + width + 1], light)
                }
            }
            markDirty(device: CGRect(x: (x0 + x) * 2, y: (y0 + y) * 2,
                                     width: (x1 - x0) * 2, height: (y1 - y0) * 2))
            return true
        }
    }

    // Fast-path nearest-neighbor 1:1 or 16.16 fixed-point scaled/mirrored premultiplied RGBA32 blit.
    // Avoids CGContext.makeImage(), CGImage.cropping(to:), and GState save/restore per sprite/glyph!
    @inline(__always)
    func drawImageFast(src: CouchBitmapCanvas, sx: Double, sy: Double, sw: Double, sh: Double,
                       dx: Double, dy: Double, dw: Double, dh: Double) -> Bool {
        if state.composite == .lighter, sx == 0, sy == 0, sw == Double(src.width), sh == Double(src.height),
           dw == sw, dh == sh {
            return drawLighter2x(src: src, dx: dx, dy: dy)
        }
        guard state.allowsDirectPixelDraw, (!state.clipped || state.hasClipRect),
              id != src.id, sw > 0, sh > 0, dw > 0, dh > 0 else { return false }
        return src.withReadPixels32 { src32 in
            guard let src32 = src32 else { return false }
            return drawImageFast(src: src, src32: src32, sx: sx, sy: sy, sw: sw, sh: sh, dx: dx, dy: dy, dw: dw, dh: dh)
        }
    }

    @inline(__always)
    private func drawImageFast(src: CouchBitmapCanvas, src32: UnsafeMutablePointer<UInt32>,
                               sx: Double, sy: Double, sw: Double, sh: Double,
                               dx: Double, dy: Double, dw: Double, dh: Double) -> Bool {
        guard let dst32 = pixels32, dst32 != src32 else { return false }
        guard let isx = Self.exactInt(sx), let isy = Self.exactInt(sy),
              let isw = Self.exactInt(sw), let ish = Self.exactInt(sh) else { return false }
        if isx < 0 || isy < 0 || isw <= 0 || ish <= 0 || isw > 32767 || ish > 32767 ||
           isx + isw > src.width || isy + ish > src.height { return false }
        let rdx0 = state.tx + dx * state.sx
        let rdy0 = state.ty + dy * state.sy
        let rdx1 = state.tx + (dx + dw) * state.sx
        let rdy1 = state.ty + (dy + dh) * state.sy
        guard rdx0.isFinite, rdy0.isFinite, rdx1.isFinite, rdy1.isFinite,
              abs(rdx0) <= 1_000_000.0, abs(rdy0) <= 1_000_000.0,
              abs(rdx1) <= 1_000_000.0, abs(rdy1) <= 1_000_000.0 else { return false }
        let flipX = rdx1 < rdx0
        let flipY = rdy1 < rdy0
        let dLoX = flipX ? rdx1 : rdx0
        let dHiX = flipX ? rdx0 : rdx1
        let dLoY = flipY ? rdy1 : rdy0
        let dHiY = flipY ? rdy0 : rdy1
        let fDw = dHiX - dLoX
        let fDh = dHiY - dLoY
        if fDw <= 0 || fDh <= 0 { return true }
        let effA = max(0, min(255, Int((state.alpha * 255.0).rounded())))
        if effA == 0 { return true }
        let ix0 = Int(ceil(dLoX - 0.5))
        let ix1 = Int(ceil(dHiX - 0.5))
        let iy0 = Int(ceil(dLoY - 0.5))
        let iy1 = Int(ceil(dHiY - 0.5))
        let minX = state.hasClipRect ? max(0, state.clipX0) : 0
        let minY = state.hasClipRect ? max(0, state.clipY0) : 0
        let maxX = state.hasClipRect ? min(width, state.clipX1) : width
        let maxY = state.hasClipRect ? min(height, state.clipY1) : height
        let cx0 = max(minX, ix0), cy0 = max(minY, iy0)
        let cx1 = min(maxX, ix1), cy1 = min(maxY, iy1)
        if cx0 >= cx1 || cy0 >= cy1 { return true }
        let is1to1Unflipped = !flipX && !flipY &&
            dLoX == Double(ix0) && dLoY == Double(iy0) &&
            fDw == Double(isw) && fDh == Double(ish)
        if !is1to1Unflipped && state.smooth { return false }
        ensureBackSynced()
        let dwStride = width, swStride = src.width
        if is1to1Unflipped {
            let xOff = isx - ix0
            let yOff = isy - iy0
            let count = cx1 - cx0
            if effA == 255 {
                for py in cy0..<cy1 {
                    let sRow = src32 + (py + yOff) * swStride + (cx0 + xOff)
                    let dRow = dst32 + py * dwStride + cx0
                    // Recheck each clipped row because the source can change between draws.
                    if count >= 128 {
                        var all = UInt32.max
                        for i in 0..<count { all &= sRow[i] }
                        if all >> 24 == 255 {
                            memcpy(dRow, sRow, count * 4)
                            continue
                        }
                    }
                    for i in 0..<count {
                        let spx = sRow[i]
                        let sa = spx >> 24
                        if sa == 0 { continue }
                        if sa == 255 {
                            dRow[i] = spx
                        } else {
                            let invA = UInt32(255) &- sa
                            let d = dRow[i]
                            let dr = (d & 0xFF) &* invA &+ 128
                            let dg = ((d >> 8) & 0xFF) &* invA &+ 128
                            let db = ((d >> 16) & 0xFF) &* invA &+ 128
                            let da = (d >> 24) &* invA &+ 128
                            let outR = min(255, (spx & 0xFF) &+ ((dr &+ (dr >> 8)) >> 8))
                            let outG = min(255, ((spx >> 8) & 0xFF) &+ ((dg &+ (dg >> 8)) >> 8))
                            let outB = min(255, ((spx >> 16) & 0xFF) &+ ((db &+ (db >> 8)) >> 8))
                            let outA = min(255, sa &+ ((da &+ (da >> 8)) >> 8))
                            dRow[i] = outR | (outG << 8) | (outB << 16) | (outA << 24)
                        }
                    }
                }
            } else {
                let ea = UInt32(effA)
                for py in cy0..<cy1 {
                    let sRow = src32 + (py + yOff) * swStride + (cx0 + xOff)
                    let dRow = dst32 + py * dwStride + cx0
                    for i in 0..<count {
                        let spx = sRow[i]
                        let sa0 = spx >> 24
                        if sa0 == 0 { continue }
                        let tr = (spx & 0xFF) &* ea &+ 128
                        let tg = ((spx >> 8) & 0xFF) &* ea &+ 128
                        let tb = ((spx >> 16) & 0xFF) &* ea &+ 128
                        let ta = sa0 &* ea &+ 128
                        let sr = (tr &+ (tr >> 8)) >> 8
                        let sg = (tg &+ (tg >> 8)) >> 8
                        let sb = (tb &+ (tb >> 8)) >> 8
                        let sa = (ta &+ (ta >> 8)) >> 8
                        let invA = UInt32(255) &- sa
                        let d = dRow[i]
                        let dr = (d & 0xFF) &* invA &+ 128
                        let dg = ((d >> 8) & 0xFF) &* invA &+ 128
                        let db = ((d >> 16) & 0xFF) &* invA &+ 128
                        let da = (d >> 24) &* invA &+ 128
                        let outR = min(255, sr &+ ((dr &+ (dr >> 8)) >> 8))
                        let outG = min(255, sg &+ ((dg &+ (dg >> 8)) >> 8))
                        let outB = min(255, sb &+ ((db &+ (db >> 8)) >> 8))
                        let outA = min(255, sa &+ ((da &+ (da >> 8)) >> 8))
                        dRow[i] = outR | (outG << 8) | (outB << 16) | (outA << 24)
                    }
                }
            }
        } else {
            let scaleXRatio = Double(isw) / fDw
            let scaleYRatio = Double(ish) / fDh
            guard scaleXRatio.isFinite, scaleYRatio.isFinite,
                  scaleXRatio <= 16384.0, scaleYRatio <= 16384.0 else { return false }
            let maxSx = isw - 1
            let maxSy = ish - 1
            let countX = cx1 - cx0
            withUnsafeTemporaryAllocation(of: Int.self, capacity: countX) { sxMap in
                for i in 0..<countX {
                    let px = cx0 + i
                    let u = flipX
                        ? ((dHiX - (Double(px) + 0.5)) * scaleXRatio)
                        : (((Double(px) + 0.5) - dLoX) * scaleXRatio)
                    sxMap[i] = min(maxSx, max(0, Int(floor(u))))
                }
                if effA == 255 {
                    for py in cy0..<cy1 {
                        let v = flipY
                            ? ((dHiY - (Double(py) + 0.5)) * scaleYRatio)
                            : (((Double(py) + 0.5) - dLoY) * scaleYRatio)
                        let syIdx = min(maxSy, max(0, Int(floor(v))))
                        let sRow = src32 + (isy + syIdx) * swStride + isx
                        let dRow = dst32 + py * dwStride + cx0
                        for i in 0..<countX {
                            let spx = sRow[sxMap[i]]
                            let sa = spx >> 24
                            if sa == 0 { continue }
                            if sa == 255 {
                                dRow[i] = spx
                            } else {
                                let invA = Int(255 - sa)
                                let d = dRow[i]
                                let outR = min(255, Int(spx & 0xFF) + (Int(d & 0xFF) * invA + 127) / 255)
                                let outG = min(255, Int((spx >> 8) & 0xFF) + (Int((d >> 8) & 0xFF) * invA + 127) / 255)
                                let outB = min(255, Int((spx >> 16) & 0xFF) + (Int((d >> 16) & 0xFF) * invA + 127) / 255)
                                let outA = min(255, Int(sa) + (Int(d >> 24) * invA + 127) / 255)
                                dRow[i] = UInt32(outR) | (UInt32(outG) << 8) | (UInt32(outB) << 16) | (UInt32(outA) << 24)
                            }
                        }
                    }
                } else {
                    for py in cy0..<cy1 {
                        let v = flipY
                            ? ((dHiY - (Double(py) + 0.5)) * scaleYRatio)
                            : (((Double(py) + 0.5) - dLoY) * scaleYRatio)
                        let syIdx = min(maxSy, max(0, Int(floor(v))))
                        let sRow = src32 + (isy + syIdx) * swStride + isx
                        let dRow = dst32 + py * dwStride + cx0
                        for i in 0..<countX {
                            let spx = sRow[sxMap[i]]
                            let sa0 = Int(spx >> 24)
                            if sa0 == 0 { continue }
                            let sr = (Int(spx & 0xFF) * effA + 127) / 255
                            let sg = (Int((spx >> 8) & 0xFF) * effA + 127) / 255
                            let sb = (Int((spx >> 16) & 0xFF) * effA + 127) / 255
                            let sa = (sa0 * effA + 127) / 255
                            let invA = 255 - sa
                            let d = dRow[i]
                            let outR = min(255, sr + (Int(d & 0xFF) * invA + 127) / 255)
                            let outG = min(255, sg + (Int((d >> 8) & 0xFF) * invA + 127) / 255)
                            let outB = min(255, sb + (Int((d >> 16) & 0xFF) * invA + 127) / 255)
                            let outA = min(255, sa + (Int(d >> 24) * invA + 127) / 255)
                            dRow[i] = UInt32(outR) | (UInt32(outG) << 8) | (UInt32(outB) << 16) | (UInt32(outA) << 24)
                        }
                    }
                }
            }
        }
        if activeSlot < slots.count { slots[activeSlot].box.tiles.mark(x0: cx0, y0: cy0, x1: cx1, y1: cy1) }
        noteDamage(x0: cx0, y0: cy0, x1: cx1, y1: cy1)
        presentationChanged()
        return true
    }
}
