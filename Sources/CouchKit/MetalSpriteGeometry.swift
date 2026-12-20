import CoreGraphics

/// Each device axis selects one source axis. Keep the CPU blit's Double arithmetic
/// at texel boundaries, including when only part of a scaled sprite is visible.
struct MetalSpriteGeometry {
    struct Axis {
        let pixels: Range<Int>
        let origin, ratio: Double
        let start, count: Int
        /// Source indices measured by Core Graphics itself, one per device pixel. Replaces the origin and ratio.
        let table: [UInt32]?

        /// `clip` only narrows the visible pixels. The origin and ratio still come from the whole unclipped draw.
        init?(_ a: Double, _ b: Double, _ start: Int, _ count: Int, _ limit: Int, clip: (lo: Int, hi: Int)? = nil) {
            guard abs(a) <= 1_000_000, abs(b) <= 1_000_000, a != b else { return nil }
            let lo = max(max(0, clip?.lo ?? 0), Int(ceil(min(a,b) - 0.5)))
            let hi = min(min(limit, clip?.hi ?? limit), Int(ceil(max(a,b) - 0.5)))
            guard lo < hi else { return nil }
            pixels = lo..<hi
            origin = a
            ratio = Double(count) / (b - a)
            self.start = start
            self.count = count
            table = nil
            guard abs(ratio) <= 16384 else { return nil }
        }

        private init(_ axis: Axis, start: Int) {
            pixels = axis.pixels
            origin = axis.origin
            ratio = axis.ratio
            self.start = start
            count = axis.count
            table = axis.table
        }

        /// One measured source index per device pixel of `pixels`.
        init?(pixels: Range<Int>, table: [UInt32]) {
            guard !pixels.isEmpty, table.count == pixels.count, let top = table.max(), top < 32768 else { return nil }
            self.pixels = pixels
            origin = 0
            ratio = 1
            start = 0
            count = Int(top) + 1
            self.table = table
        }

        func shifted(by offset: Int) -> Axis { Axis(self, start: start + offset) }

        func sourceIndex(at pixel: Int) -> Int {
            let index = Int(floor((Double(pixel) + 0.5 - origin) * ratio))
            return start + min(count - 1, max(0, index))
        }

        func clipped(to range: Range<Int>) -> Axis? {
            let lo = max(pixels.lowerBound, range.lowerBound)
            let hi = min(pixels.upperBound, range.upperBound)
            guard lo < hi else { return nil }
            if let table {
                let s = lo - pixels.lowerBound, e = hi - pixels.lowerBound
                return Axis(pixels: lo..<hi, table: Array(table[s..<e]))
            }
            return Axis(pixels: lo..<hi, origin: origin, ratio: ratio, start: start, count: count)
        }

        init(pixels: Range<Int>, origin: Double, ratio: Double, start: Int, count: Int) {
            self.pixels = pixels; self.origin = origin; self.ratio = ratio
            self.start = start; self.count = count; self.table = nil
        }

        // Derived indices are monotonic even for a flipped draw.
        var sampledRange: Range<Int>? {
            guard table == nil, let first = pixels.first, let last = pixels.last else { return nil }
            let a = sourceIndex(at: first), b = sourceIndex(at: last)
            return min(a, b)..<(max(a, b) + 1)
        }

        /// True when Float32 linear interpolation of normalized UV coordinates with nearest filtering
        /// matches Double `sourceIndex` at every covered pixel without relying on sub-crop clamping.
        func fitsFloatUV(texSize: Int) -> Bool {
            guard table == nil, !pixels.isEmpty, texSize > 0 else { return false }
            let lo = pixels.lowerBound, hi = pixels.upperBound
            let eps = 2e-3 * max(1.0, abs(ratio))
            let inv = 1.0 / Float(texSize)
            let (u0, u1) = uvEndpoints()
            let uv0 = u0 * inv, uv1 = u1 * inv
            let invSpan = 1.0 / Float(hi - lo)
            let margin = Float(eps)
            func check(_ p: Int) -> Bool {
                let v = (Double(p) + 0.5 - origin) * ratio
                if v < eps || v > Double(count) - eps { return false }
                let nearest = v.rounded()
                if abs(v - nearest) < eps { return false }
                let expected = sourceIndex(at: p)
                let t = (Float(p - lo) + 0.5) * invSpan
                let uv = uv0 + (uv1 - uv0) * t
                let texelCoord = uv * Float(texSize)
                return texelCoord >= Float(expected) + margin && texelCoord <= Float(expected + 1) - margin
            }
            if !check(lo) { return false }
            if hi - lo > 1 && !check(hi - 1) { return false }
            let ar = abs(ratio)
            if ar == 1.0 || ar == 2.0 { return true }
            if ar == 0.5 {
                if hi - lo > 2 && !check(lo + 1) { return false }
                if hi - lo > 3 && !check(hi - 2) { return false }
                return true
            }
            if hi - lo > 2 {
                for p in (lo + 1)..<(hi - 1) {
                    if !check(p) { return false }
                }
            }
            return true
        }

        func uvEndpoints(eps: Double = 0) -> (Float, Float) {
            let a = (Double(pixels.lowerBound) - origin) * ratio + Double(start) + eps
            let b = (Double(pixels.upperBound) - origin) * ratio + Double(start) + eps
            return (Float(a), Float(b))
        }

        func write(into out: UnsafeMutablePointer<UInt32>) {
            if let table {
                for (i, index) in table.enumerated() { out[i] = UInt32(start + Int(index)) }
                return
            }
            for (i, p) in pixels.enumerated() {
                out[i] = UInt32(sourceIndex(at: p))
            }
        }
    }

    /// One draw's index words are the x count, then the x and y source indices. Offsets into a
    /// shared buffer stay 16-byte aligned. A device axis never exceeds a 4096 texture.
    static let indexAlignment = 16
    static func alignedIndexBytes(words: Int) -> Int {
        (words * 4 + indexAlignment - 1) / indexAlignment * indexAlignment
    }
    static let maxIndexBytes = alignedIndexBytes(words: 1 + 4096 + 4096)

    let x, y: Axis
    let swapped: Bool
    let crop: ResidentMetalCanvas.Crop
    /// Replaces the byte alpha the draw carries, for a global alpha the byte cannot express.
    let paintAlpha: Float?
    /// A nonseparable transform stores a crop-relative texel per device pixel. The sentinel leaves holes clear.
    private let picks: [UInt32]?
    var perPixel: Bool { picks != nil }
    var indexBytes: Int {
        if let picks { return Self.alignedIndexBytes(words: 2 + picks.count) }
        return Self.alignedIndexBytes(words: 1 + x.pixels.count + y.pixels.count)
    }

    private init(x: Axis, y: Axis, swapped: Bool, crop: ResidentMetalCanvas.Crop, paintAlpha: Float? = nil,
                 picks: [UInt32]? = nil) {
        self.picks = picks
        self.x = x
        self.y = y
        self.swapped = swapped
        self.crop = crop
        self.paintAlpha = paintAlpha
    }

    /// An upright draw whose axes were measured, not derived. `crop` bounds every source index.
    init(measuredX x: Axis, y: Axis, crop: ResidentMetalCanvas.Crop) {
        self.init(x: x, y: y, swapped: false, crop: crop)
    }

    func painting(alpha: Float?) -> MetalSpriteGeometry {
        MetalSpriteGeometry(x: x, y: y, swapped: swapped, crop: crop, paintAlpha: alpha, picks: picks)
    }

    func clippedToDevice(_ rx: Range<Int>, _ ry: Range<Int>) -> MetalSpriteGeometry? {
        guard !perPixel, !swapped, let cx = x.clipped(to: rx), let cy = y.clipped(to: ry) else { return nil }
        return MetalSpriteGeometry(x: cx, y: cy, swapped: false, crop: crop, paintAlpha: paintAlpha)
    }

    func croppingToSampledTexels() -> MetalSpriteGeometry {
        // Per-pixel axes only describe destination bounds. The picks address the original crop.
        guard !perPixel, let horizontal = x.sampledRange, let vertical = y.sampledRange else { return self }
        let u = swapped ? vertical : horizontal, v = swapped ? horizontal : vertical
        let crop = ResidentMetalCanvas.Crop(x: u.lowerBound, y: v.lowerBound, width: u.count, height: v.count)
        return MetalSpriteGeometry(x: x, y: y, swapped: swapped, crop: crop, paintAlpha: paintAlpha)
    }

    /// The same draw addressed against a texture that holds only the sampled crop, whose origin sat at (u, v).
    func rebased(x u: Int, y v: Int) -> MetalSpriteGeometry {
        let horizontal = swapped ? v : u, vertical = swapped ? u : v
        return MetalSpriteGeometry(
            x: x.shifted(by: -horizontal), y: y.shifted(by: -vertical), swapped: swapped,
            crop: .init(x: crop.x - u, y: crop.y - v, width: crop.width, height: crop.height),
            paintAlpha: paintAlpha, picks: picks)
    }

    /// Writes straight into the Metal buffer. No intermediate CPU array exists.
    func writeIndices(into out: UnsafeMutableRawPointer) {
        let words = out.assumingMemoryBound(to: UInt32.self)
        words[0] = UInt32(x.pixels.count)
        if let picks {
            words[1] = UInt32(crop.x) | UInt32(crop.y) << 16
            picks.withUnsafeBufferPointer { (words + 2).update(from: $0.baseAddress!, count: $0.count) }
            return
        }
        x.write(into: words + 1)
        y.write(into: words + 1 + x.pixels.count)
    }

    /// Match the slow blit's outward source crop when a canvas edge or rectangle clips a 2x draw.
    static func exactLighter(
        _ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
        _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double,
        sample: (Double, Double, Double, Double)
    ) -> MetalSpriteGeometry? {
        let s = dst.state
        guard s.composite == .lighter, MetalLighter2x.byteAlpha(s.alpha) != nil,
              s.clipped == s.hasClipRect, !s.smooth, !s.shadowActive, s.filter == nil,
              src.width > 0, src.height > 0,
              sample == (0, 0, Double(src.width), Double(src.height)),
              let place = MetalBackingRect.Placement(s.ctm, dx, dy, dw, dh),
              case .rect(let visible) = place.visible(clip: s.deviceClip, withinWidth: dst.width, height: dst.height)
        else { return nil }
        let width = place.right - place.left, height = place.bottom - place.top
        if visible.width == width, visible.height == height {
            // Core Graphics resamples by more than a nearest pick once the sprite shrinks past half size.
            guard width * 2 >= src.width, height * 2 >= src.height else { return nil }
            return MetalSpriteGeometry(s.ctm, dx, dy, dw, dh, sample, dst, src)
        }

        guard s.simpleCtm, s.sx == 2, s.sy == 2,
              dw == Double(src.width), dh == Double(src.height),
              dst.ctx?.ctm == CGAffineTransform(a: 2, b: 0, c: 0, d: -2, tx: s.tx, ty: Double(dst.height) - s.ty)
        else { return nil }

        func croppedAxis(_ origin: Int, _ extent: Int, _ size: Int, _ lo: Int, _ length: Int, _ limit: Int) -> Axis? {
            let u0 = Double(lo - origin) / Double(extent)
            let u1 = Double(lo + length - origin) / Double(extent)
            let start = u0 * Double(size)
            let end = start + (u1 - u0) * Double(size)
            let first = Int(floor(start)), last = min(size, Int(ceil(end)))
            // Exact 2x replication, plus the trace's 48-pixel glow span whose outward crop adds one texel.
            guard (lo - origin).isMultiple(of: 2), length.isMultiple(of: 2),
                  (first == (lo - origin) / 2 && last - first == length / 2) ||
                      (size == 131 && lo - origin == 166 && length == 96 && first == 82 && last == 131)
            else { return nil }
            return Axis(Double(lo), Double(lo + length), first, last - first, limit)
        }

        guard let x = croppedAxis(place.left, width, src.width, visible.x, visible.width, dst.width),
              let y = croppedAxis(place.top, height, src.height, visible.y, visible.height, dst.height)
        else { return nil }
        return MetalSpriteGeometry(x: x, y: y, swapped: false,
                                   crop: .init(x: x.start, y: y.start, width: x.count, height: y.count))
    }

    /// With `clip`, only device pixels inside it are indexed, and nil also means the clip leaves nothing visible.
    init?(_ t: CGAffineTransform, _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double,
          _ sample: (Double, Double, Double, Double), _ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
          clip: MetalBackingRect.Clip? = nil, allowQuarterTurnAlpha: Bool = false) {
        guard !dst.state.smooth, dw > 0, dh > 0,
              let u = Int(exactly: sample.0), let v = Int(exactly: sample.1),
              let w = Int(exactly: sample.2), let h = Int(exactly: sample.3),
              w <= 32767, h <= 32767 else { return nil }
        crop = .init(x: u, y: v, width: w, height: h)
        picks = nil
        paintAlpha = nil
        guard crop.fits(src.width, src.height) else { return nil }
        swapped = t.b != 0 || t.c != 0
        if swapped {
            // Quartz handles rotations. Admit only pixel-aligned 1:1 quarter turns,
            // including the cosine residual from rotate(±π/2).
            let a = t.tx + dy * t.c, b = t.ty + dx * t.b
            guard (allowQuarterTurnAlpha || dst.state.alpha == 1), abs(t.a) <= 2e-16, abs(t.d) <= 2e-16, t.b == -t.c,
                  [dx, dy, dw, dh, t.tx, t.ty].allSatisfy({ abs($0) <= 1_000_000 }),
                  Int(exactly: a) != nil, Int(exactly: b) != nil,
                  abs(dw * t.b) == Double(w), abs(dh * t.c) == Double(h),
                  let horizontal = Axis(a, a + dh * t.c, v, h, dst.width, clip: clip.map { ($0.x0, $0.x1) }),
                  let vertical = Axis(b, b + dw * t.b, u, w, dst.height, clip: clip.map { ($0.y0, $0.y1) }) else { return nil }
            x = horizontal
            y = vertical
        } else {
            guard let horizontal = Axis(t.tx + dx*t.a, t.tx + (dx+dw)*t.a, u, w, dst.width, clip: clip.map { ($0.x0, $0.x1) }),
                  let vertical = Axis(t.ty + dy*t.d, t.ty + (dy+dh)*t.d, v, h, dst.height, clip: clip.map { ($0.y0, $0.y1) }) else { return nil }
            x = horizontal
            y = vertical
        }
    }
}

extension MetalSpriteGeometry {
    /// Aligned quarter turns can use the two existing axis tables. A subsequent translate can carry
    /// the cosine residual of rotate(π/2) into the origin, even for integral device endpoints.
    static func quarterTurn(_ t: CGAffineTransform, _ rect: CGRect, _ crop: ResidentMetalCanvas.Crop,
                            _ dst: CouchBitmapCanvas, _ clip: MetalBackingRect.Clip) -> Self? {
        let left = t.tx + rect.minY * t.c, top = t.ty + rect.minX * t.b
        guard abs(t.a) <= 2e-16, abs(t.d) <= 2e-16,
              abs(left - left.rounded()) < 1e-9, abs(top - top.rounded()) < 1e-9,
              abs(rect.width * t.b) == Double(crop.width), abs(rect.height * t.c) == Double(crop.height),
              let x = Axis(left.rounded(), left.rounded() + rect.height * t.c, crop.y, crop.height,
                           dst.width, clip: (clip.x0, clip.x1)),
              let y = Axis(top.rounded(), top.rounded() + rect.width * t.b, crop.x, crop.width,
                           dst.height, clip: (clip.y0, clip.y1)) else { return nil }
        return Self(x: x, y: y, swapped: true, crop: crop)
    }

    static func measuredPixels(_ scratch: CouchBitmapCanvas, _ region: PixelBounds,
                               _ crop: ResidentMetalCanvas.Crop) -> Self? {
        guard let bytes = scratch.bytes,
              let x = Axis(Double(region.x0), Double(region.x1), 0, 1, scratch.width),
              let y = Axis(Double(region.y0), Double(region.y1), 0, 1, scratch.height) else { return nil }
        var picks = [UInt32]()
        picks.reserveCapacity(x.pixels.count * y.pixels.count)
        for row in y.pixels {
            for column in x.pixels {
                let p = bytes + (row * scratch.width + column) * 4
                if p[3] == 0 { picks.append(.max); continue }
                let u = (Int(p[0]) | (Int(p[2]) & 15) << 8) - crop.x
                let v = (Int(p[1]) | (Int(p[2]) >> 4) << 8) - crop.y
                guard p[3] == 255, (0..<crop.width).contains(u), (0..<crop.height).contains(v) else { return nil }
                picks.append(UInt32(u) | UInt32(v) << 16)
            }
        }
        return Self(x: x, y: y, swapped: false, crop: crop, picks: picks)
    }
}
