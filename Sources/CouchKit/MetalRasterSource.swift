import CoreGraphics
import Foundation

struct MetalRasterSource {
    let x, y, width, height: Int
    let pixels: [UInt8]

    enum Shape {
        case stroke, fill(CGPathFillRule), fillRect(CGRect), label(String, Double, Double, Double)

        var isPath: Bool {
            switch self {
            case .stroke, .fill: return true
            case .fillRect, .label: return false
            }
        }

        var draw: CanvasMetalDiscovery.Draw {
            switch self {
            case .stroke: return .stroke
            case .fill: return .fill
            case .fillRect: return .fillRect
            case .label: return .fillText
            }
        }
    }

    // Use a full-size transparent context so CoreText and dashed paths retain their device phase.
    static func raster(_ shape: Shape, on canvas: CouchBitmapCanvas, patternScratch: ReflectionScratch? = nil) -> Self? {
        let w = canvas.width, h = canvas.height
        let pool = patternScratch ?? ReflectionScratch()
        guard let scratch = pool.take(width: w, height: h), let c = scratch.ctx else { return nil }
        let s = canvas.state
        scratch.state = s
        if s.hasClipRect {
            c.clip(to: CGRect(x: s.clipX0, y: s.clipY0, width: max(0, s.clipX1 - s.clipX0),
                              height: max(0, s.clipY1 - s.clipY0)))
        }
        c.concatenate(s.ctm)
        scratch.applyStateToContext(c)
        switch shape {
        case .fillRect(let rect): c.fill(rect)
        case .label(let text, let x, let y, let mw):
            scratch.drawText(text, x: x, y: y, maxWidth: mw, isStroke: false)
        case .fill(let rule):
            if let path = canvas.ctx?.path {
                c.addPath(path)
                if let patternScratch {
                    // Bound extraction in device pixels without changing Quartz's tiling clip.
                    let region = PixelBounds(c.boundingBoxOfPath.applying(s.ctm), width: w, height: h)
                    scratch.fillCurrentPath(rule: rule)
                    let result = pixels(of: scratch, within: region)
                    patternScratch.give(scratch, clearing: region)
                    return result
                }
                c.fillPath(using: rule)
            }
        case .stroke:
            if let path = canvas.ctx?.path { c.addPath(path); scratch.withBoundedDash(c) { c.strokePath() } }
        }
        return pixels(of: scratch)
    }

    enum GeometryOutcome {
        case empty
        case raster(MetalRasterSource)
    }

    static func additiveGeometry(_ shape: Shape, on canvas: CouchBitmapCanvas,
                                 clips: [MetalCoveragePath], scratch pool: ReflectionScratch) -> GeometryOutcome? {
        guard let original = canvas.ctx else { return nil }
        let s = canvas.state

        let path: CGPath?
        let bounds: CGRect
        switch shape {
        case .fill:
            guard let current = original.path else { return .empty }
            path = current
            bounds = current.boundingBox
        case .fillRect(let rect):
            path = nil
            bounds = rect.standardized
        case .stroke, .label:
            return nil
        }

        let w = canvas.width, h = canvas.height
        var region = PixelBounds(x0: 0, y0: 0, x1: w, y1: h)
        let base = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(h))
        let t = original.ctm.concatenating(base)
        // At large coordinates use the whole clip rather than relying on a rounded bounding box.
        if max(abs(t.a), abs(t.d)) <= 256, max(abs(t.tx), abs(t.ty)) <= 65536,
           max(abs(bounds.minX), abs(bounds.minY), abs(bounds.maxX), abs(bounds.maxY)) <= 65536 {
            region = region.intersection(PixelBounds(bounds.applying(t), width: w, height: h))
        }
        if region.isEmpty { return .empty }
        guard let scratch = pool.take(width: w, height: h), let c = scratch.ctx else { return nil }
        func setTransform(_ transform: CGAffineTransform) -> Bool {
            if c.ctm != transform {
                c.concatenate(transform.concatenating(c.ctm.inverted()))
            }
            return c.ctm == transform
        }
        c.setAllowsAntialiasing(false)
        c.setShouldAntialias(false)
        for clip in clips {
            guard setTransform(clip.transform) else { return nil }
            c.addPath(clip.path)
            c.clip(using: clip.rule)
        }
        guard setTransform(original.ctm) else { return nil }
        scratch.state = s
        scratch.applyStateToContext(c)

        // With binary coverage, Quartz either leaves a pixel alone or adds a premultiplied source byte.
        // Rasterizing the actual paint on transparent pixels preserves Quartz's channel rounding.
        switch shape {
        case .fill(let rule):
            guard let path else { return nil }
            c.addPath(path)
            c.fillPath(using: rule)
        case .fillRect(let rect):
            c.fill(rect)
        case .stroke, .label:
            return nil
        }
        let raster = pixels(of: scratch, within: region)
        pool.give(scratch, clearing: region)
        return raster.map(GeometryOutcome.raster) ?? .empty
    }

    static func nonAxisImage(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                             _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Self? {
        guard let image = src.copyCurrentImage() else { return nil }
        let scratch = CouchBitmapCanvas(id: -1)
        scratch.resize(w: dst.width, h: dst.height)
        guard let c = scratch.ctx else { return nil }
        scratch.state = dst.state
        c.concatenate(dst.state.ctm)
        guard c.ctm == dst.ctx?.ctm else { return nil }
        scratch.applyStateToContext(c)
        CouchCanvasEngine.drawImageSlow(dst: scratch, src: src, baseImg: image,
                                        sx: 0, sy: 0, sw: Double(src.width), sh: Double(src.height),
                                        dx: x, dy: y, dw: w, dh: h)
        return pixels(of: scratch)
    }

    /// `nonAxisImage` on pooled scratches. The sprite is drawn through a clip that is the quad's pixel box plus a
    /// margin wider than any resampling fringe, so only that box can be inked and only that box is scanned and
    /// cleared. Ink on the box's own border could mean the clip cut the fringe off, and that draw is repeated
    /// through the whole canvas, which is what the stand-alone function does every time.
    final class NonAxisScratch {
        let pool = MetalScratchPool()
        private(set) var boxed = 0, widened = 0, whole = 0
        private let slack: Int

        /// `slack` is pixels of margin beyond the draw's scale. Tests shrink it to force the repeat through the whole canvas.
        init(slack: Int = 3) { self.slack = slack }

        private struct Box {
            var x0, y0, x1, y1: Int
            func touchesInner(_ ink: Box, width: Int, height: Int) -> Bool {
                (x0 > 0 && ink.x0 == x0) || (y0 > 0 && ink.y0 == y0)
                    || (x1 < width && ink.x1 == x1) || (y1 < height && ink.y1 == y1)
            }
        }

        func raster(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                    _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> MetalRasterSource? {
            guard let image = src.copyCurrentImage() else { return nil }
            let width = dst.width, height = dst.height
            let everything = Box(x0: 0, y0: 0, x1: width, y1: height)
            var box = Self.box(dst.state.ctm, x, y, w, h, slack: slack, width: width, height: height) ?? everything
            if box.x0 == 0, box.y0 == 0, box.x1 == width, box.y1 == height { whole += 1 } else { boxed += 1 }
            while true {
                switch draw(box, dst, src, image, x, y, w, h) {
                case .refused: return nil
                case .raster(let raster): return raster
                case .cut:
                    widened += 1
                    box = everything
                }
            }
        }

        /// The quad's pixel box grown past the widest fringe: one pixel of antialiasing and half a source texel at
        /// the draw's scale, rounded up with room to spare. Nil when no finite box can be trusted.
        private static func box(_ t: CGAffineTransform, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                                slack: Int, width: Int, height: Int) -> Box? {
            let corners = [(x, y), (x + w, y), (x, y + h), (x + w, y + h)].map {
                (t.a * $0.0 + t.c * $0.1 + t.tx, t.b * $0.0 + t.d * $0.1 + t.ty)
            }
            let xs = corners.map(\.0), ys = corners.map(\.1)
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max(),
                  [minX, maxX, minY, maxY].allSatisfy({ $0.isFinite && abs($0) <= 1_000_000 }) else { return nil }
            let reach = max(abs(t.a), abs(t.b), abs(t.c), abs(t.d))
            guard reach.isFinite else { return nil }
            let margin = slack + Int(reach.rounded(.up))
            func cut(_ v: Double, _ limit: Int) -> Int { Int(min(max(v, 0), Double(limit))) }
            return Box(x0: cut(minX.rounded(.down) - Double(margin), width), y0: cut(minY.rounded(.down) - Double(margin), height),
                       x1: cut(maxX.rounded(.up) + Double(margin), width), y1: cut(maxY.rounded(.up) + Double(margin), height))
        }

        private enum Outcome {
            case refused, cut
            case raster(MetalRasterSource?)
        }

        private func draw(_ box: Box, _ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas, _ image: CGImage,
                          _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Outcome {
            let width = dst.width, height = dst.height
            guard box.x1 > box.x0, box.y1 > box.y0 else { return .raster(nil) }
            guard let scratch = pool.take(width: width, height: height), let c = scratch.ctx,
                  let bytes = scratch.bytes, let words = scratch.pixels32 else { return .refused }
            scratch.state = dst.state
            c.saveGState()
            c.clip(to: CGRect(x: box.x0, y: box.y0, width: box.x1 - box.x0, height: box.y1 - box.y0))
            c.concatenate(dst.state.ctm)
            let same = c.ctm == dst.ctx?.ctm
            if same {
                scratch.applyStateToContext(c)
                CouchCanvasEngine.drawImageSlow(dst: scratch, src: src, baseImg: image,
                                                sx: 0, sy: 0, sw: Double(src.width), sh: Double(src.height),
                                                dx: x, dy: y, dw: w, dh: h)
            }
            c.restoreGState()
            defer {
                for row in box.y0..<box.y1 { memset(bytes + (row * width + box.x0) * 4, 0, (box.x1 - box.x0) * 4) }
            }
            guard same else { return .refused }
            var ink = Box(x0: box.x1, y0: box.y1, x1: box.x0, y1: box.y0)
            for row in box.y0..<box.y1 {
                let line = words + row * width
                var first = box.x0
                while first < box.x1, alpha(line[first]) == 0 { first += 1 }
                if first == box.x1 { continue }
                var last = box.x1 - 1
                while alpha(line[last]) == 0 { last -= 1 }
                ink.x0 = min(ink.x0, first)
                ink.x1 = max(ink.x1, last + 1)
                ink.y0 = min(ink.y0, row)
                ink.y1 = row + 1
            }
            guard ink.x1 > ink.x0 else { return .raster(nil) }
            if box.touchesInner(ink, width: width, height: height) { return .cut }
            let bw = ink.x1 - ink.x0, bh = ink.y1 - ink.y0
            let pixels = [UInt8](unsafeUninitializedCapacity: bw * bh * 4) { buffer, count in
                for row in 0..<bh {
                    memcpy(buffer.baseAddress! + row * bw * 4, bytes + ((ink.y0 + row) * width + ink.x0) * 4, bw * 4)
                }
                count = bw * bh * 4
            }
            return .raster(MetalRasterSource(x: ink.x0, y: ink.y0, width: bw, height: bh, pixels: pixels))
        }

        /// Alpha is the fourth byte of every pixel in memory, whatever the host's byte order.
        @inline(__always)
        private func alpha(_ word: UInt32) -> UInt32 { UInt32(bigEndian: word) & 0xFF }
    }

    struct ClippedDraw {
        let raster: MetalRasterSource?
    }

    static func unalignedClippedFill(_ dst: CouchBitmapCanvas, _ rect: CGRect, transform: CGAffineTransform,
                                     clip: MetalBackingRect.Clip, region: PixelBounds,
                                     scratch pool: ReflectionScratch) -> ClippedDraw? {
        guard let scratch = pool.take(width: dst.width, height: dst.height), let c = scratch.ctx else { return nil }
        c.clip(to: CGRect(x: clip.x0, y: clip.y0, width: clip.x1 - clip.x0, height: clip.y1 - clip.y0))
        c.concatenate(transform)
        guard c.ctm == dst.ctx?.ctm else { return nil }
        scratch.state = dst.state
        scratch.applyStateToContext(c)
        c.fill(rect)
        let raster = pixels(of: scratch, within: region)
        pool.give(scratch, clearing: region)
        return ClippedDraw(raster: raster)
    }

    /// `scratch` carries one reusable transparent canvas between calls. Without it every call draws on a fresh one.
    static func reflection(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                           _ sample: CGRect, _ rect: CGRect, scratch pool: ReflectionScratch? = nil,
                           restoreDrawCTM: Bool = false) -> ClippedDraw? {
        guard dst.state.reflectionClip != nil else { return nil }
        return clippedDraw(dst, pool, drawing: rect, restoreDrawCTM: restoreDrawCTM) { scratch in
            guard let image = src.snapshotImage() else { return false }
            CouchCanvasEngine.drawImageSlow(dst: scratch, src: src, baseImg: image,
                                            sx: sample.minX, sy: sample.minY, sw: sample.width, sh: sample.height,
                                            dx: rect.minX, dy: rect.minY, dw: rect.width, dh: rect.height)
            return true
        }
    }

    static func clippedFill(_ dst: CouchBitmapCanvas, _ rect: CGRect,
                            scratch pool: ReflectionScratch? = nil) -> ClippedDraw? {
        guard dst.state.reflectionClip != nil else { return nil }
        return clippedDraw(dst, pool, drawing: rect) { scratch in
            guard let context = scratch.ctx else { return false }
            context.fill(rect)
            return true
        }
    }

    /// Draws under the nested reflection clips on a transparent scratch and extracts the inked pixels. Quartz
    /// keeps every pixel inside the clip, so only the clip's box (cut to the draw's own box when a plain source-over
    /// draw bounds it) is scanned, extracted and re-cleared. Returning nil from `draw` or this function drops the
    /// scratch rather than keeping one whose dirty extent is unknown.
    private static func clippedDraw(_ dst: CouchBitmapCanvas, _ pool: ReflectionScratch?, drawing rect: CGRect,
                                    restoreDrawCTM: Bool = false, _ draw: (CouchBitmapCanvas) -> Bool) -> ClippedDraw? {
        withClippedDraw(dst, pool, drawing: rect, restoreDrawCTM: restoreDrawCTM, draw) { pixels(of: $0, within: $1) }.map { ClippedDraw(raster: $0) }
    }

    /// Runs `draw` on the clipped scratch and hands `read` the scratch and the only box that can hold ink. The
    /// scratch is cleared again afterwards. Nil when the clip or context cannot be rebuilt or `draw` fails.
    static func withClippedDraw<T>(_ dst: CouchBitmapCanvas, _ pool: ReflectionScratch?, drawing rect: CGRect,
                                   ctmTolerance: Double = 0, restoreDrawCTM: Bool = false,
                                   _ draw: (CouchBitmapCanvas) -> Bool,
                                   read: (CouchBitmapCanvas, PixelBounds) -> T) -> T? {
        func same(_ a: CGAffineTransform, _ b: CGAffineTransform) -> Bool {
            a == b || (ctmTolerance > 0 && [a.a - b.a, a.b - b.b, a.c - b.c, a.d - b.d, a.tx - b.tx, a.ty - b.ty]
                .allSatisfy { abs($0) <= ctmTolerance })
        }
        let pool = pool ?? ReflectionScratch()
        pool.failure = .clip
        guard let (path, clipCTM, rule) = dst.state.reflectionClip else { return nil }
        pool.failure = .scratch
        guard let scratch = pool.take(width: dst.width, height: dst.height), let c = scratch.ctx else { return nil }
        let base = c.ctm
        for (path, clipCTM, rule) in [dst.state.reflectionOuterClip, (path, clipCTM, rule)].compactMap({ $0 }) {
            c.concatenate(clipCTM.concatenating(base.inverted()))
            guard same(c.ctm, clipCTM) else { pool.failure = .clipCTM; return nil }
            c.addPath(path)
            c.clip(using: rule)
            c.concatenate(base.concatenating(clipCTM.inverted()))
        }
        // The base context maps user space to the top-down pixel grid, so this box is already in pixels.
        var region = PixelBounds(c.boundingBoxOfClipPath, width: dst.width, height: dst.height)
        scratch.state = dst.state
        pool.failure = .drawCTM
        guard let expected = dst.ctx?.ctm else { return nil }
        let combined = dst.state.ctm.concatenating(c.ctm)
        if restoreDrawCTM, combined != expected {
            // A sequence of translates can round differently from the single combined translation.
            // Reinstall Quartz's actual matrix from identity, preserving the device-space clips.
            let t = combined
            guard t.a == expected.a, t.b == expected.b, t.c == expected.c, t.d == expected.d,
                  abs(t.tx - expected.tx) <= 1e-9, abs(t.ty - expected.ty) <= 1e-9 else { return nil }
            c.concatenate(c.ctm.inverted())
            c.concatenate(expected)
            guard c.ctm == expected else { return nil }
            pool.restoredDraws += 1
        } else {
            c.concatenate(dst.state.ctm)
        }
        guard same(c.ctm, expected) else { return nil }
        scratch.applyStateToContext(c)
        if dst.state.composite == .sourceOver, !dst.state.shadowActive {
            region = region.intersection(PixelBounds(rect.applying(dst.state.ctm), width: dst.width, height: dst.height))
        }
        guard draw(scratch) else { pool.failure = .draw; return nil }
        pool.failure = nil
        let result = read(scratch, region)
        pool.give(scratch, clearing: region)
        return result
    }

    /// Alpha is the fourth byte of every pixel in memory, whatever the host's byte order.
    @inline(__always)
    private static func alpha(_ word: UInt32) -> UInt32 { UInt32(bigEndian: word) & 0xFF }

    fileprivate static func pixels(of scratch: CouchBitmapCanvas, within region: PixelBounds) -> Self? {
        guard !region.isEmpty, let words = scratch.pixels32, let bytes = scratch.bytes else { return nil }
        let w = scratch.width
        var left = region.x1, right = region.x0, top = -1, bottom = -1
        for y in region.y0..<region.y1 {
            let row = words + y * w
            var first = region.x0
            while first < region.x1, alpha(row[first]) == 0 { first += 1 }
            if first == region.x1 { continue }
            var last = region.x1 - 1
            while alpha(row[last]) == 0 { last -= 1 }
            left = min(left, first)
            right = max(right, last + 1)
            if top < 0 { top = y }
            bottom = y + 1
        }
        guard top >= 0 else { return nil }
        let bw = right - left, bh = bottom - top
        let pixels = [UInt8](unsafeUninitializedCapacity: bw * bh * 4) { buffer, count in
            for y in 0..<bh {
                memcpy(buffer.baseAddress! + y * bw * 4, bytes + ((top + y) * w + left) * 4, bw * 4)
            }
            count = bw * bh * 4
        }
        return Self(x: left, y: top, width: bw, height: bh, pixels: pixels)
    }

    private static func pixels(of scratch: CouchBitmapCanvas) -> Self? {
        let w = scratch.width, h = scratch.height
        guard let bytes = scratch.bytes else { return nil }
        var left = w, right = 0, top = h, bottom = 0
        for y in 0..<h {
            for x in 0..<w where bytes[(y*w+x)*4+3] != 0 {
                left = min(left, x)
                right = max(right, x+1)
                top = min(top, y)
                bottom = y+1
            }
        }
        guard right > left else { return nil }
        var pixels: [UInt8] = []
        pixels.reserveCapacity((right-left)*(bottom-top)*4)
        for y in top..<bottom {
            pixels.append(contentsOf: UnsafeBufferPointer(start: bytes + (y*w+left)*4, count: (right-left)*4))
        }
        return Self(x: left, y: top, width: right-left, height: bottom-top, pixels: pixels)
    }
}

/// A pixel box inside one canvas, grown by two pixels for antialiased edges and cut to the canvas.
struct PixelBounds: Equatable {
    var x0 = 0, y0 = 0, x1 = 0, y1 = 0
    var isEmpty: Bool { x0 >= x1 || y0 >= y1 }

    init(x0: Int, y0: Int, x1: Int, y1: Int) { (self.x0, self.y0, self.x1, self.y1) = (x0, y0, x1, y1) }

    /// A null rect is nothing. A rect with a NaN edge is everything, since no box can be trusted.
    init(_ rect: CGRect, width: Int, height: Int) {
        if rect.isNull { return }
        let edges = [rect.minX, rect.minY, rect.maxX, rect.maxY]
        guard !edges.contains(where: { $0.isNaN }) else { (x1, y1) = (width, height); return }
        func cut(_ v: CGFloat, _ limit: Int) -> Int { Int(min(max(v, 0), CGFloat(limit))) }
        x0 = cut(rect.minX.rounded(.down) - 2, width)
        y0 = cut(rect.minY.rounded(.down) - 2, height)
        x1 = cut(rect.maxX.rounded(.up) + 2, width)
        y1 = cut(rect.maxY.rounded(.up) + 2, height)
    }

    func intersection(_ other: PixelBounds) -> PixelBounds {
        PixelBounds(x0: max(x0, other.x0), y0: max(y0, other.y0), x1: min(x1, other.x1), y1: min(y1, other.y1))
    }

    func clear(in scratch: CouchBitmapCanvas) {
        guard !isEmpty, let bytes = scratch.bytes else { return }
        let rowBytes = (x1 - x0) * 4
        for y in y0..<y1 {
            memset(bytes + (y * scratch.width + x0) * 4, 0, rowBytes)
        }
    }
}

/// One canvas-sized transparent scratch that the reflection assists reuse, so a frame of reflections pays one
/// allocation and one clear of only the pixels each draw inked. It is kept only between draws, holds at most one
/// canvas of the size in use, and lets go after `idleFrames` frames without a draw.
final class ReflectionScratch {
    enum Failure: String { case clip, scratch, clipCTM, drawCTM, draw }
    fileprivate(set) var failure: Failure?
    fileprivate(set) var restoredDraws = 0
    static let idleFrames = 600
    private(set) var kept: CouchBitmapCanvas?
    private var idle = 0
    private(set) var allocations = 0, reuses = 0
    var isHolding: Bool { kept != nil }

    /// A canvas of `width` x `height` with every pixel zero and a context in its freshly made state.
    func take(width: Int, height: Int) -> CouchBitmapCanvas? {
        idle = 0
        defer { kept = nil }
        if let scratch = kept, scratch.width == width, scratch.height == height, let c = scratch.ctx {
            c.restoreGState()
            c.saveGState()
            c.beginPath()
            c.setAllowsAntialiasing(false)
            scratch.state = CouchBitmapCanvas.GState()
            scratch.stateStack.removeAll(keepingCapacity: true)
            reuses += 1
            return scratch
        }
        let fresh = CouchBitmapCanvas(id: -1)
        fresh.resize(w: width, h: height)
        guard fresh.ctx != nil else { return nil }
        allocations += 1
        return fresh
    }

    /// Keeps `scratch` after zeroing `region`, the only place it may hold ink.
    func give(_ scratch: CouchBitmapCanvas, clearing region: PixelBounds) {
        region.clear(in: scratch)
        kept = scratch
    }

    func endFrame() {
        idle += 1
        if idle >= Self.idleFrames { kept = nil }
    }
}

/// Antialiasing coverage of one path draw plus the uniform premultiplied paint Quartz makes of its style.
/// The GPU blends them against its resident destination, so the CPU never touches destination pixels.
struct MetalMaskSource {
    final class CoverageIdentity {}
    var pathCoverageIdentity: CoverageIdentity? = nil
    let x, y, width, height: Int
    let coverage: [UInt8]
    let paint: SIMD4<UInt8>

    // Experiment accounting: coverage pixels by kind, and partial pixels under opaque pure black paint.
    struct Statistics { var partialPixels = 0, fullPixels = 0, opaqueBlackPartialPixels = 0, translucentPartialPixels = 0 }
    static var statistics = Statistics()

    enum Outcome {
        case empty  // no pixel is inked: the draw changes nothing and needs no destination
        case source(MetalMaskSource)
    }

    final class PathScratch {
        var reuseRectSetup = false
        private(set) var reusedSetups = 0
        private struct Setup: Equatable {
            let matrix: CGAffineTransform
            let clip: SIMD4<Int>
            let smooth: Bool
        }
        private var setup: Setup?
        private func restoreSetup() {
            if setup != nil {
                canvas.ctx?.restoreGState()
                canvas.state = CouchBitmapCanvas.GState()
                setup = nil
            }
        }
        private let canvas = CouchBitmapCanvas(id: -1)
        private var zeroRow: [UInt8] = []

        func mask(_ shape: MetalRasterSource.Shape, on destination: CouchBitmapCanvas,
                  ignoringShadow: Bool = false, fillPaint: (() -> SIMD4<UInt8>)? = nil) -> Outcome? {
            let w = destination.width, h = destination.height
            guard let size = CouchBitmapCanvas.bufferByteCount(width: w, height: h),
                  size <= 8 * 1024 * 1024 else {
                return MetalMaskSource.mask(shape, on: destination, ignoringShadow: ignoringShadow)
            }
            if canvas.ctx == nil || canvas.width != w || canvas.height != h {
                restoreSetup()
                canvas.resize(w: w, h: h)
                zeroRow = [UInt8](repeating: 0, count: w * 4)
            }
            var prepared = false
            let s = destination.state
            if reuseRectSetup, case .fillRect = shape, !ignoringShadow, s.clipped, s.hasClipRect,
               s.composite == .sourceOver, !s.shadowActive, s.filter == nil, s.fillPaint == nil,
               s.alpha == 1, s.fillA == 255, let c = canvas.ctx {
                let key = Setup(matrix: s.ctm, clip: SIMD4(s.clipX0,s.clipY0,s.clipX1,s.clipY1), smooth:s.smooth)
                if setup == key {
                    reusedSetups += 1
                } else {
                    restoreSetup()
                    c.saveGState()
                    MetalMaskSource.prepareCoverage(c, canvas, s)
                    setup = key
                }
                prepared = true
            } else { restoreSetup() }
            return zeroRow.withUnsafeBufferPointer {
                MetalMaskSource.mask(shape, on: destination, ignoringShadow: ignoringShadow,
                                     using: canvas, zeroRow: $0.baseAddress, prepared: prepared, fillPaint: fillPaint)
            }
        }
    }

    static func mask(_ shape: MetalRasterSource.Shape, on canvas: CouchBitmapCanvas, ignoringShadow: Bool = false) -> Outcome? {
        let scratch = CouchBitmapCanvas(id: -1)
        scratch.resize(w: canvas.width, h: canvas.height)
        return mask(shape, on: canvas, ignoringShadow: ignoringShadow, using: scratch)
    }

    private static func prepareCoverage(_ c: CGContext, _ scratch: CouchBitmapCanvas, _ s: CouchBitmapCanvas.GState) {
        scratch.state = s
        if s.hasClipRect {
            c.clip(to: CGRect(x: s.clipX0, y: s.clipY0, width: max(0, s.clipX1 - s.clipX0),
                              height: max(0, s.clipY1 - s.clipY0)))
        }
        c.concatenate(s.ctm)
        scratch.applyStateToContext(c)
        // Opaque white at full alpha leaves exactly the shape's coverage in the alpha channel.
        c.setAlpha(1)
        c.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        c.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 1)
    }

    private static func mask(_ shape: MetalRasterSource.Shape, on canvas: CouchBitmapCanvas,
                             ignoringShadow: Bool = false, using scratch: CouchBitmapCanvas,
                             zeroRow: UnsafePointer<UInt8>? = nil, prepared: Bool = false, fillPaint: (() -> SIMD4<UInt8>)? = nil) -> Outcome? {
        if case .label = shape { return nil }
        let w = canvas.width, h = canvas.height
        guard let c = scratch.ctx, let bytes = scratch.bytes else { return nil }
        if !prepared && zeroRow != nil { c.saveGState() }
        defer {
            if !prepared && zeroRow != nil {
                c.restoreGState()
                scratch.state = CouchBitmapCanvas.GState()
            }
        }
        var s = canvas.state
        if ignoringShadow { s.shadowActive = false }
        if !prepared { prepareCoverage(c, scratch, s) }
        guard c.ctm == canvas.ctx?.ctm else { return nil }
        var region = PixelBounds(x0: 0, y0: 0, x1: w, y1: h)
        switch shape {
        case .fillRect(let rect):
            // Keep the original raster grid and clip. Only bound extraction and clearing.
            let t = s.ctm
            if zeroRow != nil && !s.shadowActive && t.b == 0 && t.c == 0 &&
                max(abs(t.a), abs(t.d)) <= 256 && max(abs(t.tx), abs(t.ty)) <= 65536 &&
                max(abs(rect.minX), abs(rect.maxX), abs(rect.minY), abs(rect.maxY)) <= 65536 {
                region = PixelBounds(rect.standardized.applying(t), width: w, height: h)
                if region.isEmpty { return .empty }
            }
            c.fill(rect)
        case .fill, .stroke:
            guard let path = canvas.ctx?.path else { return .empty }
            // Keep Quartz in the original coordinate system. Bound only the pooled bitmap scan.
            if zeroRow != nil && !s.shadowActive && s.ctm.a > 0 && s.ctm.d > 0 && s.ctm.b == 0 && s.ctm.c == 0 {
                var box = path.boundingBox
                if case .stroke = shape {
                    let reach = max(2, CouchBitmapCanvas.clampedMiterLimit(s.miterLimit))
                        * abs(CouchBitmapCanvas.clampedLineWidth(s.lineWidth)) + 2
                    box = box.insetBy(dx: -reach, dy: -reach)
                }
                // Avoid cancellation in CGRect.maxX/maxY or the transform at large magnitudes.
                let scale = max(s.ctm.a, s.ctm.d)
                let extent = max(abs(box.minX), abs(box.maxX), abs(box.minY), abs(box.maxY))
                if !box.isNull && !box.isInfinite && extent < 1e9 && extent * scale < 1e9
                    && abs(s.ctm.tx) < 1e9 && abs(s.ctm.ty) < 1e9 {
                    region = PixelBounds(box.applying(s.ctm), width: w, height: h)
                }
            }
            c.addPath(path)
            if case .fill(let rule) = shape {
                c.fillPath(using: rule)
            } else {
                scratch.withBoundedDash(c) { c.strokePath() }
            }
        case .label: return nil
        }
        var left = w, right = 0, top = h, bottom = 0
        let rowBytes = w * 4
        for y in region.y0..<region.y1 {
            let row = bytes + y * rowBytes
            if let zeroRow {
                // Transparent premultiplied pixels are all zero. Skip empty rows before scanning alpha.
                if memcmp(row + region.x0 * 4, zeroRow, (region.x1 - region.x0) * 4) == 0 { continue }
                var first = region.x0, last = region.x1
                while first < region.x1 && row[first * 4 + 3] == 0 { first += 1 }
                guard first < region.x1 else { continue }
                while last > first + 1 && row[(last - 1) * 4 + 3] == 0 { last -= 1 }
                left = min(left, first)
                right = max(right, last)
                top = min(top, y)
                bottom = y + 1
            } else {
                for x in 0..<w where row[x * 4 + 3] != 0 {
                    left = min(left, x)
                    right = max(right, x + 1)
                    top = min(top, y)
                    bottom = y + 1
                }
            }
        }
        guard right > left else { return .empty }
        var coverage: [UInt8] = []
        coverage.reserveCapacity((right-left)*(bottom-top))
        for y in top..<bottom {
            let row = bytes + y * rowBytes
            for x in left..<right { coverage.append(row[x * 4 + 3]) }
            // Every touched pixel is inside these alpha bounds for premultiplied RGBA.
            if zeroRow != nil { memset(row + left * 4, 0, (right - left) * 4) }
        }
        let color = fillPaint?() ?? paint(shape, state: s)
        var partial = 0, full = 0
        for a in coverage { if a == 255 { full += 1 } else if a != 0 { partial += 1 } }
        statistics.partialPixels += partial
        statistics.fullPixels += full
        if color.w == 255 && color.x == 0 && color.y == 0 && color.z == 0 { statistics.opaqueBlackPartialPixels += partial }
        if color.w < 255 { statistics.translucentPartialPixels += partial }
        return .source(Self(x: left, y: top, width: right-left, height: bottom-top, coverage: coverage, paint: color))
    }

    // Quartz's own premultiplied source pixel for the style color and global alpha.
    static func paint(_ shape: MetalRasterSource.Shape, state s: CouchBitmapCanvas.GState) -> SIMD4<UInt8> {
        samplePaint(shape, state: s) ?? .zero
    }

    static func samplePaint(_ shape: MetalRasterSource.Shape, state s: CouchBitmapCanvas.GState) -> SIMD4<UInt8>? {
        let one = CouchBitmapCanvas(id: -1)
        one.resize(w: 1, h: 1)
        guard let c = one.ctx, let bytes = one.bytes else { return nil }
        one.state = s
        one.applyStateToContext(c)
        if case .stroke = shape {
            c.setFillColor(red: CGFloat(s.strokeR) / 255, green: CGFloat(s.strokeG) / 255,
                           blue: CGFloat(s.strokeB) / 255, alpha: CGFloat(s.strokeA) / 255)
        }
        c.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        return SIMD4(bytes[0], bytes[1], bytes[2], bytes[3])
    }
}

/// A gradient stroke as Quartz paints it: the gradient drawn through the stroked outline used as a clip, with the
/// global alpha, onto transparent pixels. Each pixel is then the premultiplied source Quartz composes source-over onto
/// the destination, so the GPU only needs the integer blend and never reads destination pixels on the CPU.
/// Quartz dithers and rounds the shading relative to the clip it draws under, so the paint has to come from the stroke
/// clip itself rather than from a rectangle clip around it.
struct MetalPaintedMaskSource {
    let x, y, width, height: Int
    let paints: [UInt8]

    enum Outcome {
        case empty
        case source(MetalPaintedMaskSource)
    }

    final class Scratch {
        private let ink = CouchBitmapCanvas(id: -1)

        func gradientStroke(on canvas: CouchBitmapCanvas) -> Outcome? {
            let s = canvas.state
            guard let paint = s.strokePaint, paint.isGradient, let ctx = canvas.ctx else { return nil }
            guard !ctx.isPathEmpty else { return .empty }
            let path = ctx.path!
            let w = canvas.width, h = canvas.height

            guard let size = CouchBitmapCanvas.bufferByteCount(width: w, height: h),
                  size <= 8 * 1024 * 1024 else { return nil }
            if ink.ctx == nil || ink.width != w || ink.height != h {
                ink.resize(w: w, h: h)
            }
            guard let c = ink.ctx else { return nil }
            let base = c.ctm
            c.saveGState()
            defer {
                c.beginPath()
                c.restoreGState()
                ink.state = CouchBitmapCanvas.GState()
            }
            ink.state = s
            if s.hasClipRect {
                c.clip(to: CGRect(x: s.clipX0, y: s.clipY0, width: max(0, s.clipX1 - s.clipX0),
                                  height: max(0, s.clipY1 - s.clipY0)))
            }
            c.concatenate(s.ctm)
            ink.applyStateToContext(c)
            c.addPath(path)
            ink.withBoundedDash(c) { c.replacePathWithStrokedPath() }
            guard !c.isPathEmpty else { return .empty }
            c.clip()
            ink.drawPaint(paint, in: c)

            // The clip is fixed in device space. Query it in top-down bitmap coordinates after painting so
            // Quartz still draws and dithers under the original outline and transform.
            let inverse = s.ctm.inverted()
            if inverse.concatenating(c.ctm) == base { c.concatenate(inverse) }
            let region = c.ctm == base
                ? PixelBounds(c.boundingBoxOfClipPath, width: w, height: h)
                : PixelBounds(x0: 0, y0: 0, x1: w, y1: h)
            defer { region.clear(in: ink) }
            guard let raster = MetalRasterSource.pixels(of: ink, within: region) else { return .empty }
            return .source(MetalPaintedMaskSource(x: raster.x, y: raster.y, width: raster.width,
                                                 height: raster.height, paints: raster.pixels))
        }
    }
}

extension CanvasPaint {
    var isGradient: Bool {
        switch self {
        case .linear, .radial: return true
        case .pattern: return false
        }
    }
}
