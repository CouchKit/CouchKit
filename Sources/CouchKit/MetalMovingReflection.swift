import CoreGraphics
import Foundation

/// Mirrored reflections that move every frame, sampled from the GPU's own source texture. Nothing about the draw has
/// to recur: each device row and column picks the source pixel `floor((p + .5 - edge) * ratio)`, clamped, which is what
/// Core Graphics does everywhere except where that product lands within noise of a whole number. Those few rows or
/// columns (tied) are measured, not guessed: a Quartz draw of a coordinate ramp under the draw's own transform, clipped to
/// the draw's own box, shows which source pixel Quartz picked. Every other pixel of the box is also compared with the
/// arithmetic, and any disagreement refuses the draw. A tied pixel's pick is remembered per axis, so
/// a sprite sliding along one axis measures nothing again.
///
/// Admitted only when the whole device box lies inside the canvas and inside a convex path clip, where the clip changes no
/// pixel. Anything else is refused and left to the other routes. Every Quartz draw is counted in `Stats.probes`. Default off.
final class MovingReflections {
    static let maxSamplePixels = 1 << 18
    static let maxTieEntries = 4096
    static let maxTieSize = 1 << 17
    static let maxRows = 4096
    /// Source pixels away from a whole number inside which the pick is measured. Float32 coordinates near 4096 carry
    /// about 2.4e-4 of error, scaled by the ratio.
    static let tieMargin = 2e-3
    /// From here Core Graphics resamples by more than a nearest pick on some rows, so every row is measured.
    static let wideRatio = 1.9
    static let maxScale = 4.0
    /// The scratch context may differ from the destination's in the last bits of a double (about 2e-13 after a chain of
    /// translates and scales). Core Graphics samples with float32 coordinates, where that cannot be seen.
    static let ctmTolerance = 1e-9
    static let coverageStep = 1.0 / 256
    /// Edges this close to Quartz's 1/256 coverage threshold are not decided by arithmetic: four float32 steps there.
    static func thresholdBand(near magnitude: Double) -> Double { max(1e-4, 4 * Double(Float.ulpOfOne) * magnitude) }

    enum Refusal: String, CaseIterable {
        case transform, sample, tooLarge, edgeThreshold, canvasEdge, clip, outerClip, alpha, source, budget, probe, disagree, setup
    }

    struct Stats {
        /// Plans made, and plans handed to the GPU after the alpha, budget and source checks.
        var draws = 0, queuedDraws = 0
        /// Device columns and rows whose pick came from arithmetic alone.
        var arithmeticColumns = 0, arithmeticRows = 0
        /// Tied or wide device columns and rows, settled by a probe or the per-axis memory.
        var tiedColumns = 0, tiedRows = 0, wideAxes = 0
        /// Every CPU Quartz draw this route made, and the device pixels each decoded.
        var probes = 0, probePixels = 0
        var tieHits = 0, tieMisses = 0
        /// Probed pixels that were also predicted by arithmetic, and how many disagreed (a disagreement refuses the draw).
        var crossChecks = 0, crossMismatches = 0
        var drawsWithoutProbe = 0
        var probeFailures = [String: Int]()
        var refusals = [Refusal: Int]()
        var refused: Int { refusals.values.reduce(0, +) }
    }

    var fastAnalytical = false
    private(set) var stats = Stats()
    private(set) var lastRefusal: Refusal?

    private struct AxisKey: Hashable {
        let vertical: Bool
        let parts: [UInt64]
        let start, count, limit: Int
    }

    private struct Axis {
        let key: AxisKey
        let pixels: Range<Int>
        let start: Int
        var picks: [UInt32]
        var tied: [Int]
        let tiedSet: Set<Int>
        let wide: Bool
    }

    private var ties = [AxisKey: [Int: UInt32]]()
    private var tieOrder = [AxisKey]()
    private var tieSize = 0
    private var hulls = [(path: CGPath, ctm: CGAffineTransform, hull: ConvexClip?)]()

    func reset() {
        ties.removeAll()
        tieOrder.removeAll()
        tieSize = 0
        hulls.removeAll()
    }

    var isHolding: Bool { !ties.isEmpty || !hulls.isEmpty }

    private func refuse(_ why: Refusal) -> NativeReflections.Plan {
        lastRefusal = why
        stats.refusals[why, default: 0] += 1
        return .refused
    }

    // MARK: Clip

    private func hull(_ dst: CouchBitmapCanvas, outer: Bool = false) -> ConvexClip? {
        if !outer, let known = dst.state.convexClip { return known }
        guard let (path, ctm, _) = outer ? dst.state.reflectionOuterClip : dst.state.reflectionClip else { return nil }
        if let memo = hulls.first(where: { $0.path === path && $0.ctm == ctm }) { return memo.hull }
        let toDevice = ctm.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(dst.height)))
        let made = ConvexClip(path: path, toDevice: toDevice)
        hulls.append((path, ctm, made))
        if hulls.count > 8 { hulls.removeFirst() }
        return made
    }

    // MARK: Arithmetic

    /// The pixels Quartz draws on this axis and the pick the arithmetic gives each, with the ones it cannot give marked.
    private func arithmetic(vertical: Bool, scale: Double, translate: Double, origin: Double, length: Double,
                            start: Int, count: Int, limit: Int) -> (Axis?, Refusal?) {
        let a0 = translate + origin * scale, a1 = translate + (origin + length) * scale
        guard a0.isFinite, a1.isFinite, a0 != a1 else { return (nil, .transform) }
        let lo = min(a0, a1), hi = max(a0, a1)
        // Quartz draws a row once the draw covers at least 1/256 of it, so an edge a hair past a whole pixel adds no row.
        let loFraction = lo - lo.rounded(.down), hiFraction = hi - hi.rounded(.down)
        let band = Self.thresholdBand(near: max(abs(lo), abs(hi)))
        guard abs(loFraction - (1 - Self.coverageStep)) > band, abs(hiFraction - Self.coverageStep) > band
        else { return (nil, .edgeThreshold) }
        guard lo >= 0, hi <= Double(limit) else { return (nil, .canvasEdge) }
        var p0 = Int(lo.rounded(.down)), p1 = Int(hi.rounded(.up))
        if loFraction > 1 - Self.coverageStep { p0 += 1 }
        if hiFraction > 0, hiFraction < Self.coverageStep { p1 -= 1 }
        guard p0 < p1, p1 - p0 <= Self.maxRows else { return (nil, .tooLarge) }
        let ratio = Double(count) / (a1 - a0)
        let wide = abs(ratio) >= Self.wideRatio
        let margin = Self.tieMargin * max(1, abs(ratio))
        var picks = [UInt32](), tied = [Int]()
        picks.reserveCapacity(p1 - p0)
        for p in p0..<p1 {
            let v = (Double(p) + 0.5 - a0) * ratio
            let nearest = v.rounded()
            // At the ends both neighbours clamp to the same pixel.
            if wide || (abs(v - nearest) < margin && nearest > 0 && nearest < Double(count)) { tied.append(p - p0) }
            picks.append(UInt32(start + min(count - 1, max(0, Int(v.rounded(.down))))))
        }
        let key = AxisKey(vertical: vertical, parts: [translate, scale, origin, length].map(\.bitPattern),
                          start: start, count: count, limit: limit)
        return (Axis(key: key, pixels: p0..<p1, start: start, picks: picks, tied: tied, tiedSet: Set(tied), wide: wide), nil)
    }

    // MARK: Plan

    func imagePlan(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas, _ sample: CGRect, _ rect: CGRect,
                   native: NativeReflections, scratch: ReflectionScratch, nested: Bool = false) -> NativeReflections.Plan {
        lastRefusal = nil
        idle = 0
        let t = dst.state.ctm
        guard t.b == 0, t.c == 0, t.a != 0, t.d != 0, abs(t.a) <= Self.maxScale, abs(t.d) <= Self.maxScale,
              nested || dst.state.reflectionOuterClip == nil, dst.state.reflectionClip != nil else { return refuse(.transform) }
        guard let u = Int(exactly: sample.minX), let v = Int(exactly: sample.minY),
              let w = Int(exactly: sample.width), let h = Int(exactly: sample.height),
              w > 0, h > 0, u >= 0, v >= 0, u <= src.width - w, v <= src.height - h else { return refuse(.sample) }
        guard w * h <= Self.maxSamplePixels else { return refuse(.tooLarge) }
        if fastAnalytical {
            let a0x = Double(t.tx) + Double(rect.minX) * Double(t.a)
            let a1x = Double(t.tx) + Double(rect.maxX) * Double(t.a)
            let a0y = Double(t.ty) + Double(rect.minY) * Double(t.d)
            let a1y = Double(t.ty) + Double(rect.maxY) * Double(t.d)
            guard a0x.isFinite, a1x.isFinite, a0x != a1x, (a1x - a0x).isFinite,
                  a0y.isFinite, a1y.isFinite, a0y != a1y, (a1y - a0y).isFinite else { return refuse(.transform) }
            func span(_ a0: Double, _ a1: Double, _ limit: Int) -> Range<Int>? {
                let lo = min(a0, a1), hi = max(a0, a1)
                let maxLimit = Double(limit)
                guard limit > 0, hi > 0, lo < maxLimit else { return nil }
                var p0: Int
                if lo <= 0 {
                    p0 = 0
                } else {
                    let loFloor = lo.rounded(.down)
                    p0 = Int(loFloor) + (lo - loFloor > 1 - Self.coverageStep ? 1 : 0)
                }
                var p1: Int
                if hi >= maxLimit {
                    p1 = limit
                } else {
                    let hiFrac = hi - hi.rounded(.down)
                    p1 = Int(hi.rounded(.up)) - (hiFrac > 0 && hiFrac < Self.coverageStep ? 1 : 0)
                }
                p0 = max(0, p0); p1 = min(limit, p1)
                return p0 < p1 ? p0..<p1 : nil
            }
            guard var px = span(a0x, a1x, dst.width), var py = span(a0y, a1y, dst.height) else { return .empty }
            var outerClippedByRect = false
            if let (outerPath, outerCtm, _) = dst.state.reflectionOuterClip,
               outerCtm.b == 0, outerCtm.c == 0 {
                var rawRect = CGRect.zero
                if outerPath.isRect(&rawRect) {
                    let toDevice = outerCtm.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(dst.height)))
                    let devRect = rawRect.applying(toDevice)
                    if let ox0 = Int(exactly: devRect.minX.rounded()), abs(devRect.minX - CGFloat(ox0)) < 1e-4,
                       let oy0 = Int(exactly: devRect.minY.rounded()), abs(devRect.minY - CGFloat(oy0)) < 1e-4,
                       let ox1 = Int(exactly: devRect.maxX.rounded()), abs(devRect.maxX - CGFloat(ox1)) < 1e-4,
                       let oy1 = Int(exactly: devRect.maxY.rounded()), abs(devRect.maxY - CGFloat(oy1)) < 1e-4 {
                        let lx = max(px.lowerBound, ox0), rx = min(px.upperBound, ox1)
                        let ly = max(py.lowerBound, oy0), ry = min(py.upperBound, oy1)
                        if lx >= rx || ly >= ry { return .empty }
                        px = lx..<rx; py = ly..<ry
                        outerClippedByRect = true
                    }
                }
            }
            guard px.count <= Self.maxRows, py.count <= Self.maxRows else { return refuse(.tooLarge) }
            func covered(_ hull: ConvexClip?) -> Bool {
                hull?.covers(minX: Double(max(0, px.lowerBound - 1)), minY: Double(max(0, py.lowerBound - 1)),
                             maxX: Double(min(dst.width, px.upperBound + 1)), maxY: Double(min(dst.height, py.upperBound + 1))) == true
            }
            guard covered(hull(dst)) else { return refuse(.clip) }
            if dst.state.reflectionOuterClip != nil && !outerClippedByRect, !covered(hull(dst, outer: true)) { return refuse(.outerClip) }
            let rx = Double(w) / (a1x - a0x), ry = Double(h) / (a1y - a0y)
            guard rx.isFinite, ry.isFinite, rx != 0, ry != 0, abs(rx) <= 16384, abs(ry) <= 16384 else { return refuse(.transform) }
            let gx = MetalSpriteGeometry.Axis(pixels: px, origin: a0x, ratio: rx, start: u, count: w)
            let gy = MetalSpriteGeometry.Axis(pixels: py, origin: a0y, ratio: ry, start: v, count: h)
            guard let srX = gx.sampledRange, let srY = gy.sampledRange else { return refuse(.setup) }
            let geometry = MetalSpriteGeometry(
                measuredX: gx, y: gy,
                crop: .init(x: srX.lowerBound, y: srY.lowerBound, width: srX.count, height: srY.count))
            guard geometry.indexBytes <= MetalSpriteGeometry.maxIndexBytes else { return refuse(.tooLarge) }
            stats.draws += 1
            stats.arithmeticColumns += gx.pixels.count
            stats.arithmeticRows += gy.pixels.count
            stats.drawsWithoutProbe += 1
            return .draw([geometry])
        }
        let (ax, xWhy) = arithmetic(vertical: false, scale: Double(t.a), translate: Double(t.tx), origin: Double(rect.minX),
                                    length: Double(rect.width), start: u, count: w, limit: dst.width)
        guard var x = ax else { return refuse(xWhy ?? .transform) }
        let (ay, yWhy) = arithmetic(vertical: true, scale: Double(t.d), translate: Double(t.ty), origin: Double(rect.minY),
                                    length: Double(rect.height), start: v, count: h, limit: dst.height)
        guard var y = ay else { return refuse(yWhy ?? .transform) }
        func covered(_ hull: ConvexClip?) -> Bool {
            hull?.covers(minX: Double(x.pixels.lowerBound - 1), minY: Double(y.pixels.lowerBound - 1),
                         maxX: Double(x.pixels.upperBound + 1), maxY: Double(y.pixels.upperBound + 1)) == true
        }
        guard covered(hull(dst)) else { return refuse(.clip) }
        if dst.state.reflectionOuterClip != nil, !covered(hull(dst, outer: true)) { return refuse(.outerClip) }

        var probes = 0
        if let why = resolve(&x, &y, dst, rect, w, h, native, scratch, &probes) { return refuse(why) }

        stats.draws += 1
        stats.tiedColumns += x.tied.count
        stats.tiedRows += y.tied.count
        stats.arithmeticColumns += x.picks.count - x.tied.count
        stats.arithmeticRows += y.picks.count - y.tied.count
        stats.wideAxes += (x.wide ? 1 : 0) + (y.wide ? 1 : 0)
        if probes == 0 { stats.drawsWithoutProbe += 1 }

        guard let gx = MetalSpriteGeometry.Axis(pixels: x.pixels, table: x.picks),
              let gy = MetalSpriteGeometry.Axis(pixels: y.pixels, table: y.picks),
              let x0 = x.picks.min(), let x1 = x.picks.max(), let y0 = y.picks.min(), let y1 = y.picks.max()
        else { return refuse(.setup) }
        let geometry = MetalSpriteGeometry(
            measuredX: gx, y: gy,
            crop: .init(x: Int(x0), y: Int(y0), width: Int(x1 - x0) + 1, height: Int(y1 - y0) + 1))
        guard geometry.indexBytes <= MetalSpriteGeometry.maxIndexBytes else { return refuse(.tooLarge) }
        return .draw([geometry])
    }

    // MARK: Ties

    private func remembered(_ axis: inout Axis) -> [Int] {
        guard let known = ties[axis.key] else { return axis.tied }
        var missing = [Int]()
        for offset in axis.tied {
            if let pick = known[axis.pixels.lowerBound + offset] { axis.picks[offset] = pick } else { missing.append(offset) }
        }
        return missing
    }

    private func remember(_ axis: Axis, _ offset: Int, _ pick: UInt32) {
        if ties[axis.key] == nil {
            tieOrder.append(axis.key)
            if tieOrder.count > Self.maxTieEntries || tieSize > Self.maxTieSize {
                ties.removeAll()
                tieOrder = [axis.key]
                tieSize = 0
            }
        }
        if ties[axis.key, default: [:]].updateValue(pick, forKey: axis.pixels.lowerBound + offset) == nil { tieSize += 1 }
    }

    /// Settles every tied row and column, from memory or by probe. Nil on success, else why the draw cannot be exact.
    private func resolve(_ x: inout Axis, _ y: inout Axis, _ dst: CouchBitmapCanvas, _ rect: CGRect, _ w: Int, _ h: Int,
                         _ native: NativeReflections, _ scratch: ReflectionScratch, _ probes: inout Int) -> Refusal? {
        let missingRows = remembered(&y), missingColumns = remembered(&x)
        stats.tieHits += (x.tied.count - missingColumns.count) + (y.tied.count - missingRows.count)
        guard !missingRows.isEmpty || !missingColumns.isEmpty else { return nil }
        stats.tieMisses += missingColumns.count + missingRows.count
        guard let ramp = native.ramp(w, h) else { return .setup }

        // The probe clips to exactly the draw's own box. A narrower clip moves where Quartz starts counting its columns,
        // which changes which way a tied column falls, so a strip of just the tied pixels is not exact.
        let region = PixelBounds(x0: x.pixels.lowerBound, y0: y.pixels.lowerBound,
                                 x1: x.pixels.upperBound, y1: y.pixels.upperBound)
        let area = (region.x1 - region.x0) * (region.y1 - region.y0)
        stats.probes += 1
        stats.probePixels += area
        probes += 1
        guard let seen = probe(dst, scratch, ramp, w, h, rect, region) else { return .probe }
        if !merge(&x, region.x0, seen.columns) || !merge(&y, region.y0, seen.rows) {
            stats.crossMismatches += 1
            return .disagree
        }
        return nil
    }

    /// Folds a probe's measurements into the axis: a tied pixel takes (and remembers) the measured pick, any other must
    /// equal the arithmetic.
    private func merge(_ axis: inout Axis, _ first: Int, _ measured: [UInt32]) -> Bool {
        for (i, value) in measured.enumerated() {
            let offset = first + i - axis.pixels.lowerBound
            guard axis.picks.indices.contains(offset) else { return false }
            let pick = UInt32(axis.start) + value
            if axis.tiedSet.contains(offset) {
                axis.picks[offset] = pick
                remember(axis, offset, pick)
            } else {
                stats.crossChecks += 1
                if axis.picks[offset] != pick { return false }
            }
        }
        return true
    }

    // MARK: Probe

    private struct Seen {
        let columns: [UInt32], rows: [UInt32]
    }

    /// One Quartz draw of the ramp under the draw's own transform, clipped to `region`. Every pixel of the region must be
    /// fully inked, each row must pick one source row and each column one source column.
    private func probe(_ dst: CouchBitmapCanvas, _ scratch: ReflectionScratch, _ ramp: NativeReflections.Ramp,
                       _ w: Int, _ h: Int, _ rect: CGRect, _ region: PixelBounds) -> Seen? {
        var why = "draw"
        let strip = CGRect(x: region.x0, y: region.y0, width: region.x1 - region.x0, height: region.y1 - region.y0)
        let result = MetalRasterSource.withClippedDraw(dst, scratch, drawing: rect, ctmTolerance: Self.ctmTolerance, { target in
            guard let c = target.ctx else { return false }
            target.state.alpha = 1
            c.setAlpha(1)
            c.saveGState()
            c.clip(to: strip.applying(dst.state.ctm.inverted()))
            CouchCanvasEngine.drawImageSlow(dst: target, src: ramp.canvas, baseImg: ramp.image,
                                            sx: 0, sy: 0, sw: Double(w), sh: Double(h),
                                            dx: rect.minX, dy: rect.minY, dw: rect.width, dh: rect.height)
            c.restoreGState()
            return true
        }, read: { target, box -> Seen? in
            guard region.x0 >= box.x0, region.x1 <= box.x1, region.y0 >= box.y0, region.y1 <= box.y1,
                  let bytes = target.bytes else { why = "box"; return nil }
            var columns = [UInt32](repeating: .max, count: region.x1 - region.x0)
            var rows = [UInt32](repeating: .max, count: region.y1 - region.y0)
            for py in region.y0..<region.y1 {
                let row = bytes + py * target.width * 4
                for px in region.x0..<region.x1 {
                    let p = row + px * 4
                    guard p[3] == 255 else { why = "ink"; return nil }
                    let sx = Int(p[0]) | (Int(p[2]) & 15) << 8, sy = Int(p[1]) | (Int(p[2]) >> 4) << 8
                    guard sx < w, sy < h else { why = "range"; return nil }
                    let ci = px - region.x0, ri = py - region.y0
                    if columns[ci] == .max { columns[ci] = UInt32(sx) } else if columns[ci] != UInt32(sx) { why = "column"; return nil }
                    if rows[ri] == .max { rows[ri] = UInt32(sy) } else if rows[ri] != UInt32(sy) { why = "row"; return nil }
                }
            }
            return Seen(columns: columns, rows: rows)
        })
        switch result {
        case .some(.some(let seen)): return seen
        default:
            stats.probeFailures[why, default: 0] += 1
            return nil
        }
    }

    func noteRefusal(_ why: Refusal) { stats.refusals[why, default: 0] += 1 }
    func noteDraw() { stats.queuedDraws += 1 }

    private var idle = 0
    private static let idleFrames = 600

    func endFrame() {
        idle += 1
        if idle >= Self.idleFrames { idle = 0; reset() }
    }
}
