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
    struct BufferSlot {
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
        // User-space CTM (canvas top-left pixel space). `singular` tracks mathematical singularity (det == 0 or
        // non-finite) per Canvas2D spec; `cgTransformDeferred` tracks invertible transforms whose components or
        // float32 determinant exceed safe CoreGraphics range, deferring CGContext CTM updates until a later
        // transform or restore returns to safe range.
        var ctm: CGAffineTransform = .identity
        var singular: Bool = false
        var cgTransformDeferred: Bool = false
        var simpleCtm: Bool = true // true iff CTM is safe, pure translate + non-zero scale (including H/V mirror)
        var tx: Double = 0.0
        var ty: Double = 0.0
        var sx: Double = 1.0
        var sy: Double = 1.0

        @inline(__always)
        var canUseCGTransform: Bool {
            return !singular && !cgTransformDeferred
        }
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
            singular = CouchBitmapCanvas.isTransformSingular(m)
            cgTransformDeferred = !singular && !CouchBitmapCanvas.isCGTransformSafe(m)
            tx = Double(m.tx)
            ty = Double(m.ty)
            sx = Double(m.a)
            sy = Double(m.d)
            simpleCtm = canUseCGTransform && m.b == 0 && m.c == 0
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
    var slots: [BufferSlot] = []
    var activeSlot: Int = 0
    var presentedSlot: Int = 0
    var presentedImage: CGImage?
    var state = GState()
    var stateStack: [GState] = []
    var hasPendingRect: Bool = false
    var pendingRectInvalid: Bool = false
    // Current paths parked while a Path2D is replayed for fill(path) / stroke(path) / clip(path).
    var pathStash: [(path: CGPath?, hasPendingRect: Bool, pendingRectInvalid: Bool,
                     clip: (Int, Int, Int, Int),
                     logicalPathPoint: CGPoint?, logicalSubpathStart: CGPoint?,
                     logicalPointClipped: Bool, logicalSubpathDetached: Bool)] = []
    var logicalPathPoint: CGPoint?
    var logicalSubpathStart: CGPoint?
    var logicalPointClipped: Bool = false
    var logicalSubpathDetached: Bool = false
    var pendingClipX0: Int = 0
    var pendingClipY0: Int = 0
    var pendingClipX1: Int = 0
    var pendingClipY1: Int = 0
    // ctx.filter scratch, allocated on the first filtered draw: a canvas-sized context the unfiltered shape is
    // rendered into, and a growable buffer the filtered region is rendered back out to.
    // Visibility is internal (not private) so the filter extension in CouchCanvasFilter.swift can reach them.
    var filterScratch: CGContext?
    var filterOutput: PixelBufferBox?
    var surfaceWaitTicks: UInt64 = 0
    var surfaceWaitCount: Int = 0
    var surfaceFallbackCount: Int = 0
    var cgPaintDirty = false
    // CoreGraphics builds every dash of a stroke, including those far outside the canvas, so a short dash along
    // a very long path would build an unbounded path. Past this many painted dashes the stroke is drawn undashed.
    var maxDashCount: CGFloat = 1_000_000
    // Key by value so restored and replayed states can share the last pattern.
    var cachedDash: (segments: [CGFloat], bound: DashBound)?
    var makeSurfaceBuffer: (Int, Int) -> PixelBufferBox? = PixelBufferBox.init(surfaceWidth:height:)
    var overlayTargets: [CanvasTileMask?] = []
    var overlayCurrent = 0
    var overlayDamage = CanvasTileMask(width: 0, height: 0)
    var layerStale = true
    var inOverlayFrame = false
    var overlayFrameCounted = false  // diagnostics: a refused overlay already ticked this frame's window
    var surfaceFront: Int?
    // Damage feeds two consumers: the overlay ring (`overlayDamage`, reset per overlay frame) and the swap
    // chain (`syncDamage`, reset per swap, so a back buffer syncs only the tiles that changed since it was
    // last current).
    var syncDamage = CanvasTileMask(width: 0, height: 0)

    func resetSurfaceTelemetry() {
        surfaceWaitTicks = 0
        surfaceWaitCount = 0
        surfaceFallbackCount = 0
    }

    static let colorSpace = CGColorSpaceCreateDeviceRGB()
    static let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
    static let overlayRingSize = 3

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
        clearLogicalPathState()
        hasPendingRect = false
        pendingRectInvalid = false
        recorder = nil
        filterScratch = nil
        filterOutput = nil
    }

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
    static let maxShadowOffset = 2_048.0
    /// Upper bound on CoreGraphics shadow blur radius (px) so hostile blur values stay fast and finite.
    static let maxShadowBlur = 128.0
    /// Upper bound on coordinate, dimension, radius, and transform magnitudes handed to CoreGraphics so float32
    /// narrowing inside Quartz curve flattening, shading, and rasterization cannot overflow or stall.
    static let maxCGCoordinate = 1e7

    @inline(__always)
    static func isCGCoord(_ v: Double) -> Bool {
        v.isFinite && abs(v) <= maxCGCoordinate
    }

    @inline(__always)
    static func isTransformSingular(_ m: CGAffineTransform) -> Bool {
        let a = Double(m.a), b = Double(m.b), c = Double(m.c), d = Double(m.d)
        let tx = Double(m.tx), ty = Double(m.ty)
        guard a.isFinite, b.isFinite, c.isFinite, d.isFinite, tx.isFinite, ty.isFinite else { return true }
        let det = a * d - b * c
        return det == 0 || !det.isFinite
    }

    @inline(__always)
    static func isCGTransformSafe(_ m: CGAffineTransform) -> Bool {
        guard !isTransformSingular(m) else { return false }
        let a = Double(m.a), b = Double(m.b), c = Double(m.c), d = Double(m.d)
        let tx = Double(m.tx), ty = Double(m.ty)
        let det = a * d - b * c
        let fDet = Float(det)
        return fDet != 0 && fDet.isFinite
            && abs(a) <= maxCGCoordinate && abs(b) <= maxCGCoordinate
            && abs(c) <= maxCGCoordinate && abs(d) <= maxCGCoordinate
            && abs(tx) <= maxCGCoordinate && abs(ty) <= maxCGCoordinate
    }

    var effectiveDevicePad: Double {
        var pad = 64.0
        if state.shadowActive {
            pad += max(abs(Self.clampedShadowOffset(state.shadowOffsetX)),
                       abs(Self.clampedShadowOffset(state.shadowOffsetY)))
                + Self.clampedShadowBlur(state.shadowBlur) * 3.0 + 4.0
        }
        if let filter = state.filter {
            pad += Double(filter.spread) + 4.0
        }
        return pad
    }

    /// Returns a user-space bounding box covering the visible canvas (padded in device and user space)
    /// and clamped to CoreGraphics' safe coordinate range so large viewport-crossing geometry can be
    /// clipped instead of dropped.
    func safeUserSpaceBox(devicePad: Double = 64.0, userPad: Double = 0.0) -> (minX: Double, minY: Double, maxX: Double, maxY: Double)? {
        guard state.canUseCGTransform, width > 0, height > 0 else { return nil }
        let inv = state.ctm.inverted()
        let ia = Double(inv.a), ib = Double(inv.b), ic = Double(inv.c), id = Double(inv.d)
        let itx = Double(inv.tx), ity = Double(inv.ty)
        guard ia.isFinite, ib.isFinite, ic.isFinite, id.isFinite, itx.isFinite, ity.isFinite else { return nil }
        let dMinX = -devicePad, dMinY = -devicePad
        let dMaxX = Double(width) + devicePad, dMaxY = Double(height) + devicePad
        let corners = [(dMinX, dMinY), (dMaxX, dMinY), (dMaxX, dMaxY), (dMinX, dMaxY)]
        var uMinX = Double.infinity, uMinY = Double.infinity
        var uMaxX = -Double.infinity, uMaxY = -Double.infinity
        for (cx, cy) in corners {
            let ux = ia * cx + ic * cy + itx
            let uy = ib * cx + id * cy + ity
            guard ux.isFinite, uy.isFinite else { return nil }
            if ux < uMinX { uMinX = ux }
            if ux > uMaxX { uMaxX = ux }
            if uy < uMinY { uMinY = uy }
            if uy > uMaxY { uMaxY = uy }
        }
        uMinX -= userPad
        uMinY -= userPad
        uMaxX += userPad
        uMaxY += userPad
        let halfW = Double(width) * 0.5, halfH = Double(height) * 0.5
        let centerX = ia * halfW + ic * halfH + itx
        let centerY = ib * halfW + id * halfH + ity
        let limit = Self.maxCGCoordinate
        var loX = max(-limit, min(limit, uMinX))
        var hiX = max(-limit, min(limit, uMaxX))
        var loY = max(-limit, min(limit, uMinY))
        var hiY = max(-limit, min(limit, uMaxY))
        if hiX - loX > limit {
            let cX = centerX.isFinite ? max(-limit * 0.5, min(limit * 0.5, centerX)) : 0.0
            loX = max(loX, cX - limit * 0.5)
            hiX = min(hiX, loX + limit)
            if hiX - loX > limit { loX = hiX - limit }
        }
        if hiY - loY > limit {
            let cY = centerY.isFinite ? max(-limit * 0.5, min(limit * 0.5, centerY)) : 0.0
            loY = max(loY, cY - limit * 0.5)
            hiY = min(hiY, loY + limit)
            if hiY - loY > limit { loY = hiY - limit }
        }
        guard loX < hiX, loY < hiY else { return nil }
        return (loX, loY, hiX, hiY)
    }

    func clippedCGRect(
        x: Double, y: Double, w: Double, h: Double,
        includeEffects: Bool, userPad: Double = 0.0, allowEmpty: Bool = false
    ) -> CGRect? {
        guard x.isFinite, y.isFinite, w.isFinite, h.isFinite else { return nil }
        if !allowEmpty && (w == 0 || h == 0) { return nil }
        let xEnd = x + w, yEnd = y + h
        if Self.isCGCoord(x), Self.isCGCoord(y), Self.isCGCoord(w), Self.isCGCoord(h),
           Self.isCGCoord(xEnd), Self.isCGCoord(yEnd) {
            return CGRect(x: x, y: y, width: w, height: h)
        }
        guard let box = safeUserSpaceBox(devicePad: includeEffects ? effectiveDevicePad : 64.0,
                                         userPad: userPad.rounded(.up)) else { return nil }
        let rx0 = min(x, xEnd), rx1 = max(x, xEnd)
        let ry0 = min(y, yEnd), ry1 = max(y, yEnd)
        let cx0 = max(rx0, box.minX), cx1 = min(rx1, box.maxX)
        let cy0 = max(ry0, box.minY), cy1 = min(ry1, box.maxY)
        if allowEmpty {
            guard cx0 <= cx1, cy0 <= cy1 else { return nil }
            if (w != 0 && cx0 == cx1) || (h != 0 && cy0 == cy1) { return nil }
        } else {
            guard cx0 < cx1, cy0 < cy1 else { return nil }
        }
        let cw = cx1 - cx0, ch = cy1 - cy0
        guard Self.isCGCoord(cx0), Self.isCGCoord(cy0), Self.isCGCoord(cw), Self.isCGCoord(ch) else { return nil }
        return CGRect(x: cx0, y: cy0, width: cw, height: ch)
    }

    func clippedLineSegment(from p0: CGPoint, to p1: CGPoint) -> (start: CGPoint, end: CGPoint)? {
        let x0 = Double(p0.x), y0 = Double(p0.y)
        let x1 = Double(p1.x), y1 = Double(p1.y)
        guard x0.isFinite, y0.isFinite, x1.isFinite, y1.isFinite else { return nil }
        if Self.isCGCoord(x0), Self.isCGCoord(y0), Self.isCGCoord(x1), Self.isCGCoord(y1) {
            return (p0, p1)
        }
        guard let box = safeUserSpaceBox(devicePad: effectiveDevicePad,
                                         userPad: Double(strokeOutset).rounded(.up)) else { return nil }
        let rawDx = x1 - x0
        let rawDy = y1 - y0
        let scaled = !rawDx.isFinite || !rawDy.isFinite || abs(x0) > 1e300 || abs(y0) > 1e300
        let dx = scaled ? (x1 * 0.5 - x0 * 0.5) : rawDx
        let dy = scaled ? (y1 * 0.5 - y0 * 0.5) : rawDy
        guard dx.isFinite, dy.isFinite else { return nil }
        let qLeft = scaled ? (x0 * 0.5 - box.minX * 0.5) : (x0 - box.minX)
        let qRight = scaled ? (box.maxX * 0.5 - x0 * 0.5) : (box.maxX - x0)
        let qTop = scaled ? (y0 * 0.5 - box.minY * 0.5) : (y0 - box.minY)
        let qBottom = scaled ? (box.maxY * 0.5 - y0 * 0.5) : (box.maxY - y0)
        var t0 = 0.0
        var t1 = 1.0
        func clip(_ p: Double, _ q: Double) -> Bool {
            if p == 0 { return q >= 0 }
            let r = q / p
            if !r.isFinite {
                if r.isNaN { return false }
                return p < 0 ? (r < 0) : (r > 0)
            }
            if p < 0 {
                if r > t1 { return false }
                if r > t0 { t0 = r }
            } else {
                if r < t0 { return false }
                if r < t1 { t1 = r }
            }
            return true
        }
        guard clip(-dx, qLeft), clip(dx, qRight), clip(-dy, qTop), clip(dy, qBottom), t0 <= t1 else {
            return nil
        }
        let eval: (Double, Double, Double, Double) -> Double = { a, b, d, t in
            if t <= 0 { return a }
            if t >= 1 { return b }
            return scaled ? ((a + t * d) + t * d) : (a + t * d)
        }
        let sx = max(box.minX, min(box.maxX, eval(x0, x1, dx, t0)))
        let sy = max(box.minY, min(box.maxY, eval(y0, y1, dy, t0)))
        let ex = max(box.minX, min(box.maxX, eval(x0, x1, dx, t1)))
        let ey = max(box.minY, min(box.maxY, eval(y0, y1, dy, t1)))
        guard Self.isCGCoord(sx), Self.isCGCoord(sy), Self.isCGCoord(ex), Self.isCGCoord(ey) else { return nil }
        return (CGPoint(x: sx, y: sy), CGPoint(x: ex, y: ey))
    }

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

    func makeSlot(width: Int, height: Int) -> BufferSlot? {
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
}
