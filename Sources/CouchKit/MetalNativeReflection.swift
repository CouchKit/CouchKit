import CoreGraphics
import Foundation

/// Mirrored reflections drawn from the GPU's own copy of the source, with Core Graphics supplying only the
/// geometry. One Quartz draw of a coordinate ramp (an image whose every pixel holds its own x and y) under the same
/// clip, transform, sample and destination rectangles shows which source pixel Quartz picks for every device pixel,
/// ties and clip edges included. That map is cached by geometry, so a repeated draw samples the resident source
/// texture through the existing mapped draw and the CPU never touches source or destination pixels.
///
/// A map is used only when it can be exact: every inked pixel of the footprint is fully covered, each device column
/// picks one source column and each device row one source row, and the footprint is a few rectangles. Anything else,
/// and any global alpha whose scaling Quartz does not do like the shader, is refused and stays on the assist route.
/// Fills take the same footprint and reuse the covered-fill `fill` op. Enabled in standard presets.
final class NativeReflections {
    static let maxBands = 32
    static let maxEntries = 512
    static let maxBytes = 2 << 20
    static let maxEntryBytes = 256 << 10
    static let maxSourceSide = 4096
    static let maxRampBytes = 8 << 20
    static let idleFrames = 600

    enum Refusal: String, CaseIterable {
        case setup, partialCoverage, notSeparable, tooManyBands, tooLarge, alpha, paint, source, budget
    }

    struct Stats {
        /// Every CPU Quartz draw spent on setup: coordinate ramps, fill probes, alpha calibrations, paint probes.
        var rasterizations = 0, rampDraws = 0, fillProbes = 0, alphaCalibrations = 0, paintProbes = 0
        var hits = 0, misses = 0, evictions = 0
        var rampBuilds = 0, rampPixels = 0
        /// First sightings left to the assist route because the build waits for a geometry to recur.
        var deferred = 0
        var imageDraws = 0, fillDraws = 0, emptyDraws = 0
        /// Maps whose footprint needed several rectangles: draws across the clip's edge.
        var multiBand = 0
        var refusals = [Refusal: Int]()
        var entries = 0, bytes = 0
        var refused: Int { refusals.values.reduce(0, +) }
    }

    private(set) var stats = Stats()
    private(set) var lastRefusal: Refusal?

    struct Band: Equatable {
        let x0, x1, y0, y1: Int
    }

    enum Entry {
        case image([MetalSpriteGeometry])
        case fill([Band])
        case empty
        case refused(Refusal)
        case unseen
    }

    enum Plan {
        case draw([MetalSpriteGeometry])
        case empty
        case refused
    }

    enum FillPlan {
        case draw([Band])
        case empty
        case refused
    }

    struct Key: Hashable {
        enum Kind { case image, croppedImage, fill }
        let kind: Kind
        let smooth: Bool
        let width, height, sourceWidth, sourceHeight: Int
        let ctm, sample, rect, clip: [Double]
    }

    private struct Cached {
        let entry: Entry
        let bytes: Int
        var used: Int
    }

    /// A map costs one Quartz draw, a little more than the assist it replaces, and pays back only when the geometry
    /// recurs. By default the first sighting of a geometry stays on the assist route and the second builds the map.
    var buildsOnFirstSight = false
    private static let sightings = 8192
    private var seen = Set<Int>()
    private var seenRing = [Int](repeating: 0, count: sightings)
    private var seenNext = 0, seenFilled = 0

    private func isRecurring(_ key: Key) -> Bool {
        let hash = key.hashValue
        if seen.contains(hash) { return true }
        if seenFilled == Self.sightings { seen.remove(seenRing[seenNext]) } else { seenFilled += 1 }
        seenRing[seenNext] = hash
        seenNext = (seenNext + 1) % Self.sightings
        seen.insert(hash)
        return false
    }

    private var cache = [Key: Cached]()
    private var clock = 0, idle = 0
    private var pathMemo = [(path: CGPath, elements: [Double])]()

    // MARK: Keys

    private func elements(of path: CGPath) -> [Double] {
        if let memo = pathMemo.first(where: { $0.path === path }) { return memo.elements }
        var out = [Double]()
        path.applyWithBlock { raw in
            let e = raw.pointee
            out.append(Double(e.type.rawValue))
            let count: Int
            switch e.type {
            case .moveToPoint, .addLineToPoint: count = 1
            case .addQuadCurveToPoint: count = 2
            case .addCurveToPoint: count = 3
            case .closeSubpath: count = 0
            @unknown default: count = 0
            }
            for i in 0..<count {
                out.append(Double(e.points[i].x))
                out.append(Double(e.points[i].y))
            }
        }
        pathMemo.append((path, out))
        if pathMemo.count > 8 { pathMemo.removeFirst() }
        return out
    }

    private func signature(_ clip: (CGPath, CGAffineTransform, CGPathFillRule)?) -> [Double] {
        guard let (path, ctm, rule) = clip else { return [-1] }
        return [1, rule == .evenOdd ? 1 : 0, ctm.a, ctm.b, ctm.c, ctm.d, ctm.tx, ctm.ty] + elements(of: path)
            + [Double(elements(of: path).count)]
    }

    private func key(_ kind: Key.Kind, _ dst: CouchBitmapCanvas, source: CouchBitmapCanvas?,
                     sample: CGRect?, rect: CGRect) -> Key {
        let t = dst.state.ctm
        return Key(kind: kind, smooth: dst.state.smooth, width: dst.width, height: dst.height,
                   sourceWidth: source?.width ?? 0, sourceHeight: source?.height ?? 0,
                   ctm: [t.a, t.b, t.c, t.d, t.tx, t.ty].map(Double.init),
                   sample: sample.map { [$0.minX, $0.minY, $0.width, $0.height].map(Double.init) } ?? [],
                   rect: [rect.minX, rect.minY, rect.width, rect.height].map(Double.init),
                   clip: signature(dst.state.reflectionOuterClip) + signature(dst.state.reflectionClip))
    }

    // MARK: Cache

    private func lookup(_ key: Key, build: () -> Entry?) -> Entry? {
        idle = 0
        clock += 1
        if var hit = cache[key] {
            hit.used = clock
            cache[key] = hit
            stats.hits += 1
            return hit.entry
        }
        if !buildsOnFirstSight, !isRecurring(key) {
            stats.deferred += 1
            return .unseen
        }
        guard let entry = build() else { return nil }
        stats.misses += 1
        let bytes = 256 + Self.byteCount(entry)
        cache[key] = Cached(entry: entry, bytes: bytes, used: clock)
        stats.entries = cache.count
        stats.bytes += bytes
        while cache.count > Self.maxEntries || stats.bytes > Self.maxBytes,
              let oldest = cache.min(by: { $0.value.used < $1.value.used }), oldest.key != key {
            cache.removeValue(forKey: oldest.key)
            stats.bytes -= oldest.value.bytes
            stats.evictions += 1
        }
        stats.entries = cache.count
        return entry
    }

    private static func byteCount(_ entry: Entry) -> Int {
        switch entry {
        case .image(let bands): return bands.reduce(0) { $0 + $1.indexBytes + 128 }
        case .fill(let bands): return bands.count * 32
        case .empty, .refused, .unseen: return 0
        }
    }

    func refuse(_ why: Refusal) {
        lastRefusal = why
        stats.refusals[why, default: 0] += 1
    }

    func noteImageDraw() { stats.imageDraws += 1 }
    func noteFillDraw() { stats.fillDraws += 1 }
    func noteEmptyDraw() { stats.emptyDraws += 1 }

    func endFrame() {
        idle += 1
        if idle >= Self.idleFrames { reset() }
    }

    /// Drops every cached map and ramp. The calibrations are tiny and stay.
    func reset() {
        cache.removeAll()
        seen.removeAll()
        seenNext = 0
        seenFilled = 0
        ramps.removeAll()
        rampBytes = 0
        pathMemo.removeAll()
        stats.entries = 0
        stats.bytes = 0
    }

    var isHolding: Bool { !cache.isEmpty || !ramps.isEmpty || !seen.isEmpty }

    // MARK: Coordinate ramps

    struct Ramp {
        let canvas: CouchBitmapCanvas
        let image: CGImage
    }

    private var ramps = [Int: Ramp]()
    private var rampBytes = 0

    /// Every pixel is opaque and holds its own source x and y, so the value Quartz picks is exact: red and green the low
    /// bytes, blue the two high nibbles.
    func ramp(_ width: Int, _ height: Int) -> Ramp? {
        let id = width << 16 | height
        if let hit = ramps[id] { return hit }
        let bytes = width * height * 4
        guard (1...Self.maxSourceSide).contains(width), (1...Self.maxSourceSide).contains(height),
              bytes <= Self.maxRampBytes else { return nil }
        while rampBytes + bytes > Self.maxRampBytes, let drop = ramps.keys.first {
            rampBytes -= ramps[drop]!.canvas.width * ramps[drop]!.canvas.height * 4
            ramps.removeValue(forKey: drop)
        }
        let canvas = CouchBitmapCanvas(id: -1)
        canvas.resize(w: width, h: height)
        guard let memory = canvas.bytes else { return nil }
        stats.rampBuilds += 1
        stats.rampPixels += width * height
        for y in 0..<height {
            for x in 0..<width {
                let p = memory + (y * width + x) * 4
                p[0] = UInt8(x & 255)
                p[1] = UInt8(y & 255)
                p[2] = UInt8((x >> 8) & 15 | ((y >> 8) & 15) << 4)
                p[3] = 255
            }
        }
        canvas.dirty = true
        canvas.cachedImage = nil
        guard let image = canvas.snapshotImage() else { return nil }
        let made = Ramp(canvas: canvas, image: image)
        ramps[id] = made
        rampBytes += bytes
        return made
    }

    // MARK: Footprints

    private struct Span: Equatable { let xa, xb: Int }
    private struct Open { let span: Span; let y0: Int }

    private enum Footprint {
        case refused(Refusal)
        case bands([Band], columns: [UInt32], rows: [UInt32], origin: (x: Int, y: Int))
    }

    /// The inked pixels of the scratch within `region` as a few rectangles. Every inked pixel must be fully covered. With
    /// `ramp`, each is also decoded to its source pixel, and each column and each row must pick exactly one.
    private static func footprint(_ scratch: CouchBitmapCanvas, _ region: PixelBounds,
                                  ramp: ResidentMetalCanvas.Crop?) -> Footprint? {
        guard !region.isEmpty else { return .bands([], columns: [], rows: [], origin: (0, 0)) }
        guard let bytes = scratch.bytes else { return nil }
        let w = scratch.width
        var columns = [UInt32](repeating: .max, count: region.x1 - region.x0)
        var rows = [UInt32](repeating: .max, count: region.y1 - region.y0)
        var bands = [Band](), open = [Open](), previous = [Span]()
        func close(at y: Int) {
            for o in open { bands.append(Band(x0: o.span.xa, x1: o.span.xb, y0: o.y0, y1: y)) }
            open.removeAll(keepingCapacity: true)
        }
        for y in region.y0..<region.y1 {
            let row = bytes + y * w * 4
            var spans = [Span]()
            var x = region.x0
            while x < region.x1 {
                let alpha = row[x * 4 + 3]
                if alpha == 0 { x += 1; continue }
                guard alpha == 255 else { return .refused(.partialCoverage) }
                let start = x
                while x < region.x1, row[x * 4 + 3] == 255 {
                    if let ramp {
                        let p = row + x * 4
                        let sx = Int(p[0]) | (Int(p[2]) & 15) << 8, sy = Int(p[1]) | (Int(p[2]) >> 4) << 8
                        guard sx < ramp.width, sy < ramp.height else { return .refused(.notSeparable) }
                        let ci = x - region.x0, ri = y - region.y0
                        let u = UInt32(sx + ramp.x), v = UInt32(sy + ramp.y)
                        if columns[ci] == .max { columns[ci] = u } else if columns[ci] != u {
                            return .refused(.notSeparable)
                        }
                        if rows[ri] == .max { rows[ri] = v } else if rows[ri] != v {
                            return .refused(.notSeparable)
                        }
                    }
                    x += 1
                }
                spans.append(Span(xa: start, xb: x))
            }
            if spans != previous {
                close(at: y)
                open = spans.map { Open(span: $0, y0: y) }
                previous = spans
                if bands.count + open.count > maxBands { return .refused(.tooManyBands) }
            }
        }
        close(at: region.y1)
        if bands.count > maxBands { return .refused(.tooManyBands) }
        return .bands(bands, columns: columns, rows: rows, origin: (region.x0, region.y0))
    }

    private func geometries(_ bands: [Band], _ columns: [UInt32], _ rows: [UInt32],
                            _ origin: (x: Int, y: Int)) -> Entry {
        var out = [MetalSpriteGeometry]()
        var bytes = 0
        for band in bands {
            let xs = Array(columns[(band.x0 - origin.x)..<(band.x1 - origin.x)])
            let ys = Array(rows[(band.y0 - origin.y)..<(band.y1 - origin.y)])
            guard let ax = MetalSpriteGeometry.Axis(pixels: band.x0..<band.x1, table: xs),
                  let ay = MetalSpriteGeometry.Axis(pixels: band.y0..<band.y1, table: ys),
                  let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return .refused(.notSeparable) }
            let geometry = MetalSpriteGeometry(
                measuredX: ax, y: ay,
                crop: .init(x: Int(x0), y: Int(y0), width: Int(x1 - x0) + 1, height: Int(y1 - y0) + 1))
            bytes += geometry.indexBytes
            out.append(geometry)
        }
        if out.count > 1 { stats.multiBand += 1 }
        return bytes > Self.maxEntryBytes ? .refused(.tooLarge) : .image(out)
    }

    // MARK: Plans

    /// Quartz's source pixel for every device pixel of this draw, from the cache or one ramp draw.
    func imagePlan(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas, _ sample: CGRect, _ rect: CGRect,
                   scratch: ReflectionScratch, croppedRamp: Bool = false) -> Plan {
        lastRefusal = nil
        guard src.width <= Self.maxSourceSide, src.height <= Self.maxSourceSide else { refuse(.tooLarge); return .refused }
        // Quartz crops integral source rectangles before scaling. Probe the same cropped image dimensions
        // and decode its coordinates back into the atlas, even if a full atlas ramp exceeds the pool.
        var crop = ResidentMetalCanvas.Crop(x: 0, y: 0, width: src.width, height: src.height)
        if croppedRamp, let x = Int(exactly: sample.minX), let y = Int(exactly: sample.minY),
           let w = Int(exactly: sample.width), let h = Int(exactly: sample.height) {
            let candidate = ResidentMetalCanvas.Crop(x: x, y: y, width: w, height: h)
            if candidate.fits(src.width, src.height) { crop = candidate }
        }
        let key = key(croppedRamp ? .croppedImage : .image, dst, source: src, sample: sample, rect: rect)
        let entry = lookup(key) { buildImage(dst, crop, sample, rect, scratch) }
        switch entry {
        case .image(let bands)?: return .draw(bands)
        case .empty?: return .empty
        case .refused(let why)?: refuse(why); return .refused
        case .fill?, .unseen?: return .refused
        case nil: refuse(crop.width * crop.height * 4 > Self.maxRampBytes ? .tooLarge : .setup); return .refused
        }
    }

    private func buildImage(_ dst: CouchBitmapCanvas, _ crop: ResidentMetalCanvas.Crop,
                            _ sample: CGRect, _ rect: CGRect, _ scratch: ReflectionScratch) -> Entry? {
        guard let ramp = ramp(crop.width, crop.height) else { return nil }
        stats.rasterizations += 1
        stats.rampDraws += 1
        let result = MetalRasterSource.withClippedDraw(dst, scratch, drawing: rect, { target in
            target.state.alpha = 1
            target.ctx?.setAlpha(1)
            CouchCanvasEngine.drawImageSlow(dst: target, src: ramp.canvas, baseImg: ramp.image,
                                            sx: sample.minX - CGFloat(crop.x), sy: sample.minY - CGFloat(crop.y),
                                            sw: sample.width, sh: sample.height,
                                            dx: rect.minX, dy: rect.minY, dw: rect.width, dh: rect.height)
            return true
        }, read: { target, region in
            Self.footprint(target, region, ramp: crop)
        })
        switch result {
        case nil, .some(nil): return nil
        case .some(.some(.refused(let why))): return .refused(why)
        case .some(.some(.bands(let bands, let columns, let rows, let origin))):
            return bands.isEmpty ? .empty : geometries(bands, columns, rows, origin)
        }
    }

    func fillPlan(_ dst: CouchBitmapCanvas, _ rect: CGRect, scratch: ReflectionScratch) -> FillPlan {
        let key = key(.fill, dst, source: nil, sample: nil, rect: rect)
        let entry = lookup(key) { buildFill(dst, rect, scratch) }
        switch entry {
        case .fill(let bands)?: return .draw(bands)
        case .empty?: return .empty
        case .refused(let why)?: refuse(why); return .refused
        case .image?, .unseen?: return .refused
        case nil: refuse(.setup); return .refused
        }
    }

    private func buildFill(_ dst: CouchBitmapCanvas, _ rect: CGRect, _ scratch: ReflectionScratch) -> Entry? {
        stats.rasterizations += 1
        stats.fillProbes += 1
        let result = MetalRasterSource.withClippedDraw(dst, scratch, drawing: rect, { target in
            guard let c = target.ctx else { return false }
            target.state.alpha = 1
            c.setAlpha(1)
            c.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            c.fill(rect)
            return true
        }, read: { target, region in
            Self.footprint(target, region, ramp: nil)
        })
        switch result {
        case nil, .some(nil): return nil
        case .some(.some(.refused(let why))): return .refused(why)
        case .some(.some(.bands(let bands, _, _, _))):
            if bands.count > 1 { stats.multiBand += 1 }
            return bands.isEmpty ? .empty : .fill(bands)
        }
    }

    // MARK: Global alpha

    struct AlphaPlan {
        let byte: UInt8
        /// Set when Quartz scales by the float alpha, not by its rounded byte.
        let exact: Float?
    }

    private var alphaPlans = [UInt64: AlphaPlan?]()

    /// How the shader must scale a source pixel so it equals Quartz's scaling by `alpha`, from one Quartz draw of every
    /// valid premultiplied (colour, alpha) pair. Nil when neither the byte nor the float alpha reproduces all of them.
    func alphaPlan(_ alpha: Double) -> AlphaPlan? {
        if alpha == 1 { return AlphaPlan(byte: 255, exact: nil) }
        let id = alpha.bitPattern
        if let known = alphaPlans[id] { return known }
        let plan = calibrate(alpha)
        if alphaPlans.count >= 64 { alphaPlans.removeAll() }
        alphaPlans[id] = .some(plan)
        return plan
    }

    private func calibrate(_ alpha: Double) -> AlphaPlan? {
        let n = 256
        let source = CouchBitmapCanvas(id: -1), target = CouchBitmapCanvas(id: -1)
        source.resize(w: n, h: n)
        target.resize(w: n, h: n)
        guard let input = source.bytes, let output = target.bytes, let c = target.ctx else { return nil }
        for a in 0..<n {
            for v in 0...a {
                let p = input + (a * n + v) * 4
                p[0] = UInt8(v); p[1] = UInt8(v); p[2] = UInt8(v); p[3] = UInt8(a)
            }
        }
        source.dirty = true
        source.cachedImage = nil
        guard let image = source.snapshotImage() else { return nil }
        stats.rasterizations += 1
        stats.alphaCalibrations += 1
        target.state.alpha = alpha
        target.applyStateToContext(c)
        CouchCanvasEngine.drawImageSlow(dst: target, src: source, baseImg: image,
                                        sx: 0, sy: 0, sw: Double(n), sh: Double(n), dx: 0, dy: 0, dw: Double(n), dh: Double(n))
        func matches(_ scale: (Int) -> Int) -> Bool {
            for a in 0..<n {
                for v in 0...a {
                    let p = output + (a * n + v) * 4
                    let c = scale(v)
                    if Int(p[0]) != c || Int(p[1]) != c || Int(p[2]) != c || Int(p[3]) != scale(a) { return false }
                }
            }
            return true
        }
        let byte = UInt8((255 * alpha).rounded())
        if matches({ (2 * $0 * Int(byte) + 255) / 510 }) { return AlphaPlan(byte: byte, exact: nil) }
        // The float scale rounds ties by an arithmetic the shader would not repeat, so only a ratio that has none.
        let stable = (0...255).allSatisfy { abs(abs(Double($0) * alpha - (Double($0) * alpha).rounded(.down)) - 0.5) > 1e-3 }
        if stable, matches({ Int((Double($0) * alpha).rounded()) }) { return AlphaPlan(byte: byte, exact: Float(alpha)) }
        return nil
    }

    // MARK: Fill paint

    struct PaintPlan {
        /// Quartz's own premultiplied pixel for a fully covered fill of this style.
        let quartz: SIMD4<UInt8>
        /// The straight colour for the fill op, set only when the op premultiplies to exactly `quartz`.
        let op: SIMD4<UInt8>?
    }

    private var paints = [[Int]: PaintPlan?]()

    func paintPlan(_ s: CouchBitmapCanvas.GState) -> PaintPlan? {
        let id = [s.fillR, s.fillG, s.fillB, s.fillA, Int(s.alpha.bitPattern & 0xFFFF_FFFF), Int(s.alpha.bitPattern >> 32)]
        if let known = paints[id] { return known }
        let alpha = (Double(s.fillA) * s.alpha).rounded()
        var result: PaintPlan?
        if (0...255).contains(alpha), (0...255).contains(s.fillR), (0...255).contains(s.fillG), (0...255).contains(s.fillB) {
            let color = SIMD4<UInt8>(UInt8(s.fillR), UInt8(s.fillG), UInt8(s.fillB), UInt8(alpha))
            let c = SIMD4<Float>(color)
            let premultiplied = (c * SIMD4(c.w, c.w, c.w, 255) / 255).rounded(.toNearestOrAwayFromZero)
            guard let quartz = MetalMaskSource.samplePaint(.fillRect(.zero), state: s) else { return nil }
            stats.rasterizations += 1
            stats.paintProbes += 1
            result = PaintPlan(quartz: quartz, op: SIMD4<Float>(quartz) == premultiplied ? color : nil)
        }
        if paints.count >= 256 { paints.removeAll() }
        paints[id] = .some(result)
        return result
    }
}
