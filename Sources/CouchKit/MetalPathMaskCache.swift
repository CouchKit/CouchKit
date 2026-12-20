import CoreGraphics
import Foundation

/// Reuses the coverage Quartz produced for a path draw when the very same draw comes again.
///
/// Coverage is a pure function of the destination size, the path as the context reports it, the CTM, the rectangle
/// clip, the fill rule or stroke style and the antialiasing flag. The key is the exact bit pattern of every one of
/// those inputs, so a hit returns what Quartz would return and a changed input can only miss. Color and alpha are not
/// part of coverage; the premultiplied paint is memoised under its own key and Quartz still makes it on first sight.
/// Memory is bounded by bytes, entries and idleness.
final class PathMaskCache {
    struct Limits {
        var totalBytes = 4 << 20
        var entries = 256
        var entryBytes = 512 << 10
        var idleBatches = 32
        var paints = 256
    }

    struct Counters: Equatable {
        /// Draws answered from memory, with no Quartz raster.
        var hits = 0
        /// Draws that ran Quartz (including the ones that were then stored).
        var misses = 0
        /// Misses whose coverage was not stored: too large, or an input that cannot be keyed exactly.
        var uncached = 0
        var evictions = 0, expirations = 0
        /// Hits that still had to ask Quartz for the paint pixel.
        var paintMisses = 0
    }

    enum Disposition { case hit, miss }

    private struct Key: Hashable { let words: [UInt64] }
    private struct Entry {
        let rect: (x: Int, y: Int, width: Int, height: Int)?
        let coverage: [UInt8]
        let identity: MetalMaskSource.CoverageIdentity?
        let cost: Int
        var lastUse: Int
    }

    let limits: Limits
    private(set) var counters = Counters()
    private(set) var bytes = 0
    var count: Int { entries.count }
    var paintCount: Int { paints.count }
    private var entries: [Key: Entry] = [:]
    private var paints: [Key: SIMD4<UInt8>] = [:]
    private var tick = 0
    private let scratch = MetalMaskSource.PathScratch()

    init(limits: Limits = Limits()) { self.limits = limits }

    func mask(_ shape: MetalRasterSource.Shape, on canvas: CouchBitmapCanvas)
        -> (outcome: MetalMaskSource.Outcome?, disposition: Disposition) {
        guard shape.isPath, let keys = Self.keys(shape, on: canvas) else {
            counters.misses += 1
            counters.uncached += 1
            return (scratch.mask(shape, on: canvas), .miss)
        }
        if let entry = entries[keys.coverage] {
            entries[keys.coverage]?.lastUse = tick
            guard let rect = entry.rect else {
                counters.hits += 1
                return (.empty, .hit)
            }
            let paint: SIMD4<UInt8>
            if let known = paints[keys.paint] {
                paint = known
            } else {
                counters.paintMisses += 1
                paint = MetalMaskSource.paint(shape, state: canvas.state)
                remember(paint, for: keys.paint)
            }
            counters.hits += 1
            return (.source(MetalMaskSource(pathCoverageIdentity: entry.identity, x: rect.x, y: rect.y, width: rect.width, height: rect.height,
                                            coverage: entry.coverage, paint: paint)), .hit)
        }
        counters.misses += 1
        var outcome = scratch.mask(shape, on: canvas)
        switch outcome {
        case .some(.empty): store(Entry(rect: nil, coverage: [], identity: nil, cost: 0, lastUse: tick), for: keys.coverage)
        case .some(.source(let m)):
            remember(m.paint, for: keys.paint)
            let identity = MetalMaskSource.CoverageIdentity()
            store(Entry(rect: (m.x, m.y, m.width, m.height), coverage: m.coverage, identity: identity,
                        cost: m.coverage.count, lastUse: tick), for: keys.coverage)
            if entries[keys.coverage] != nil {
                var reusable = m
                reusable.pathCoverageIdentity = identity
                outcome = .source(reusable)
            }
        case .none: counters.uncached += 1
        }
        return (outcome, .miss)
    }

    /// One submitted batch has passed. Entries unused for `idleBatches` batches are released.
    func endBatch() {
        tick += 1
        guard tick % 8 == 0 else { return }
        let stale = entries.filter { $0.value.lastUse + limits.idleBatches < tick }.map(\.key)
        for key in stale { remove(key); counters.expirations += 1 }
        if entries.isEmpty { paints.removeAll() }
    }

    func removeAll() {
        entries.removeAll()
        paints.removeAll()
        bytes = 0
    }

    private func remember(_ paint: SIMD4<UInt8>, for key: Key) {
        if paints.count >= limits.paints { paints.removeAll(keepingCapacity: true) }
        paints[key] = paint
    }

    private func store(_ entry: Entry, for key: Key) {
        let cost = entry.cost + key.words.count * 8 + 96
        guard entry.cost <= limits.entryBytes, cost <= limits.totalBytes else {
            counters.uncached += 1
            return
        }
        while entries.count >= limits.entries || bytes + cost > limits.totalBytes {
            guard let oldest = entries.min(by: { $0.value.lastUse < $1.value.lastUse })?.key else { break }
            remove(oldest)
            counters.evictions += 1
        }
        var stored = entry
        stored.lastUse = tick
        entries[key] = stored
        bytes += cost
    }

    private func remove(_ key: Key) {
        guard let entry = entries.removeValue(forKey: key) else { return }
        bytes -= entry.cost + key.words.count * 8 + 96
    }

    // MARK: Keys

    /// Everything `MetalMaskSource.mask` reads, as bit patterns. Nil when an input is not finite, since a NaN never
    /// compares equal to itself and could not be reused exactly.
    private static func keys(_ shape: MetalRasterSource.Shape, on canvas: CouchBitmapCanvas)
        -> (coverage: Key, paint: Key)? {
        guard let ctx = canvas.ctx else { return nil }
        let s = canvas.state
        var finite = true
        var w: [UInt64] = []
        func add(_ v: Int) { w.append(UInt64(bitPattern: Int64(v))) }
        func add(_ v: Double) {
            if !v.isFinite { finite = false }
            w.append(v.bitPattern)
        }
        func add(_ m: CGAffineTransform) {
            add(Double(m.a)); add(Double(m.b)); add(Double(m.c)); add(Double(m.d)); add(Double(m.tx)); add(Double(m.ty))
        }
        switch shape {
        case .stroke: add(0)
        case .fill(let rule): add(rule == .evenOdd ? 2 : 1)
        case .fillRect, .label: return nil
        }
        add(canvas.width); add(canvas.height)
        add(ctx.ctm)
        add(s.ctm)
        add(s.hasClipRect ? 1 : 0)
        if s.hasClipRect { add(s.clipX0); add(s.clipY0); add(s.clipX1); add(s.clipY1) }
        add(CouchBitmapCanvas.clampedLineWidth(s.lineWidth))
        add(Int(s.lineCap.rawValue)); add(Int(s.lineJoin.rawValue))
        add(CouchBitmapCanvas.clampedMiterLimit(s.miterLimit))
        add(s.lineDashOffset)
        add(s.lineDash.count)
        for d in s.lineDash { add(Double(d)) }
        add(s.smooth ? 1 : 0)
        add(s.composite.rawValue)
        add(s.shadowActive ? 1 : 0)
        if s.shadowActive {
            add(CouchBitmapCanvas.clampedShadowBlur(s.shadowBlur))
            add(CouchBitmapCanvas.clampedShadowOffset(s.shadowOffsetX))
            add(CouchBitmapCanvas.clampedShadowOffset(s.shadowOffsetY))
            add(s.shadowR); add(s.shadowG); add(s.shadowB); add(s.shadowA)
        }
        let styleCount = w.count
        // The path as the context reports it, in the user space the scratch will replay it in.
        if let path = ctx.path {
            path.applyWithBlock { element in
                let e = element.pointee
                let n: Int
                switch e.type {
                case .moveToPoint, .addLineToPoint: n = 1
                case .addQuadCurveToPoint: n = 2
                case .addCurveToPoint: n = 3
                case .closeSubpath: n = 0
                @unknown default: n = 0; finite = false
                }
                add(Int(e.type.rawValue))
                for i in 0..<n { add(Double(e.points[i].x)); add(Double(e.points[i].y)) }
            }
        }
        let coverage = Key(words: w)

        var p = Array(w[0..<styleCount])
        p[0] = shape.draw == .stroke ? 0 : 1
        for v in [s.fillR, s.fillG, s.fillB, s.fillA, s.strokeR, s.strokeG, s.strokeB, s.strokeA] {
            p.append(UInt64(bitPattern: Int64(v)))
        }
        p.append(s.alpha.bitPattern)
        if !s.alpha.isFinite { finite = false }
        return finite ? (coverage, Key(words: p)) : nil
    }
}
