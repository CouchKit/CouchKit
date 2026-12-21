import CoreGraphics

struct MetalBackingRect {
    let x, y, width, height: Int

    init?(_ t: CGAffineTransform, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
          withinWidth limitX: Int, height limitY: Int) {
        guard t.b == 0, t.c == 0, t.a > 0, t.d > 0, w > 0, h > 0,
              let left = Int(exactly: t.tx + x * t.a),
              let top = Int(exactly: t.ty + y * t.d),
              let right = Int(exactly: t.tx + (x + w) * t.a),
              let bottom = Int(exactly: t.ty + (y + h) * t.d),
              left >= 0, top >= 0, right > left, bottom > top,
              right <= limitX, bottom <= limitY,
              // Large translations can round a fractional extent into integral endpoints.
              w * t.a == Double(right - left), h * t.d == Double(bottom - top)
        else { return nil }
        self.x = left
        self.y = top
        width = right - left
        height = bottom - top
    }
}

extension CouchBitmapCanvas.GState {
    /// The integer clip rectangle when the whole clip is one, nil when nothing is clipped.
    /// A clip that is not a rectangle never reaches the GPU, so callers refuse it first.
    var deviceClip: MetalBackingRect.Clip? { clipped && hasClipRect ? (clipX0, clipY0, clipX1, clipY1) : nil }
}

extension MetalBackingRect {
    enum Clipped {
        /// The fill reaches no pixel, exactly as `CouchBitmapCanvas.fillRectFast` leaves the canvas untouched.
        case empty
        case rect(MetalBackingRect)
    }

    static func fractional(_ rect: CGRect, _ t: CGAffineTransform, _ clip: Clip?,
                           _ width: Int, _ height: Int, exactEdges: Bool = false, fastEdges: Bool = false) -> Clipped? {
        guard t.b == 0, t.c == 0, (0.125...8).contains(t.a), (0.125...8).contains(t.d),
              abs(t.tx) <= 4096, abs(t.ty) <= 4096, width <= 4096, height <= 4096,
              rect.size.width > 0, rect.size.height > 0,
              [rect.minX, rect.maxX, rect.minY, rect.maxY].allSatisfy({ abs($0) <= 4096 })
        else { return nil }
        let b = rect.applying(t)
        let x0 = max(0, clip?.x0 ?? 0), y0 = max(0, clip?.y0 ?? 0)
        let x1 = min(width, clip?.x1 ?? width), y1 = min(height, clip?.y1 ?? height)
        if x0 >= x1 || y0 >= y1 || b.maxX < CGFloat(x0) - 1 || b.minX > CGFloat(x1) + 1 ||
            b.maxY < CGFloat(y0) - 1 || b.minY > CGFloat(y1) + 1 { return .empty }

        // Non-AA Quartz covers touched pixels, with axis-dependent subpixel snapping near
        // integers (at 1/256). Leave a safe margin on either side and reject collapsing spans.
        let left, top, right, bottom: Int
        if fastEdges {
            let step: CGFloat = 1.0 / 256.0
            func lo(_ v: CGFloat) -> Int? {
                let f = floor(v)
                return Int(exactly: (v - f) > (1 - step) ? f + 1 : f)
            }
            func hi(_ v: CGFloat) -> Int? {
                let f = floor(v), frac = v - f
                return Int(exactly: frac == 0 || frac < step ? f : ceil(v))
            }
            guard let l = lo(b.minX), let t0 = lo(b.minY), let r = hi(b.maxX), let bot = hi(b.maxY) else { return nil }
            left = l; top = t0; right = r; bottom = bot
        } else if exactEdges {
            guard b.width > 1/16, b.height > 1/16 else { return nil }
            func safeEdge(_ v: CGFloat) -> Bool {
                let d = abs(v - v.rounded())
                return d < 1e-9 || d > 1.0 / 128.0
            }
            guard safeEdge(b.minX), safeEdge(b.minY), safeEdge(b.maxX), safeEdge(b.maxY) else { return nil }
            func lo(_ v: CGFloat) -> Int? { Int(exactly: abs(v - v.rounded()) < 1e-9 ? v.rounded() : floor(v)) }
            func hi(_ v: CGFloat) -> Int? { Int(exactly: abs(v - v.rounded()) < 1e-9 ? v.rounded() : ceil(v)) }
            guard let l = lo(b.minX), let t0 = lo(b.minY), let r = hi(b.maxX), let bot = hi(b.maxY) else { return nil }
            left = l; top = t0; right = r; bottom = bot
        } else {
            guard b.width > 1/16, b.height > 1/16,
                  [b.minX, b.minY, b.maxX, b.maxY].allSatisfy({ abs($0 - $0.rounded()) > 1/32 }),
                  let l = Int(exactly: floor(b.minX)), let t0 = Int(exactly: floor(b.minY)),
                  let r = Int(exactly: ceil(b.maxX)), let bot = Int(exactly: ceil(b.maxY))
            else { return nil }
            left = l; top = t0; right = r; bottom = bot
        }
        let x = max(left, x0), y = max(top, y0)
        let w = min(right, x1) - x, h = min(bottom, y1) - y
        guard w > 0, h > 0 else { return .empty }
        return .rect(MetalBackingRect(x: x, y: y, width: w, height: h))
    }

    typealias Clip = (x0: Int, y0: Int, x1: Int, y1: Int)

    /// Exact integer device endpoints of an axis-aligned draw before any clip or canvas bound applies.
    struct Placement {
        let left, top, right, bottom: Int

        init?(_ t: CGAffineTransform, _ x: Double, _ y: Double, _ w: Double, _ h: Double) {
            guard t.b == 0, t.c == 0, t.a > 0, t.d > 0, w > 0, h > 0,
                  let left = CouchBitmapCanvas.exactInt(Double(t.tx) + x * Double(t.a)),
                  let top = CouchBitmapCanvas.exactInt(Double(t.ty) + y * Double(t.d)),
                  let right = CouchBitmapCanvas.exactInt(Double(t.tx) + (x + w) * Double(t.a)),
                  let bottom = CouchBitmapCanvas.exactInt(Double(t.ty) + (y + h) * Double(t.d)),
                  right > left, bottom > top,
                  // Large translations can round a fractional extent into integral endpoints.
                  w * Double(t.a) == Double(right - left), h * Double(t.d) == Double(bottom - top)
            else { return nil }
            self.left = left
            self.top = top
            self.right = right
            self.bottom = bottom
        }

        /// The part inside the canvas and the clip, as the clipped fast paths of `CouchBitmapCanvas` bound it.
        func visible(clip: Clip?, withinWidth limitX: Int, height limitY: Int) -> Clipped {
            let x0 = max(max(0, clip?.x0 ?? 0), left), y0 = max(max(0, clip?.y0 ?? 0), top)
            let x1 = min(min(limitX, clip?.x1 ?? limitX), right), y1 = min(min(limitY, clip?.y1 ?? limitY), bottom)
            guard x0 < x1, y0 < y1 else { return .empty }
            return .rect(MetalBackingRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
        }
    }

    /// The integer device rectangle a fill covers once the canvas and an integer clip rectangle bound it. The
    /// clipped fast path of `CouchBitmapCanvas` uses the same endpoints and the same bounds, so both write the
    /// same pixels. Anything fractional, mirrored, rotated or out of the exact-integer range returns nil.
    static func clipped(_ t: CGAffineTransform, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                        clip: Clip, withinWidth limitX: Int, height limitY: Int) -> Clipped? {
        Placement(t, x, y, w, h)?.visible(clip: clip, withinWidth: limitX, height: limitY)
    }

    private init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

// Same exact crop and alpha gates as CouchBitmapCanvas.drawLighter2x.
struct MetalLighter2x {
    let x, y: Int
    let crop: ResidentMetalCanvas.Crop
    let alpha: UInt8

    /// Core Graphics rounds a byte alpha through Float, so only alphas away from a rounding midpoint are exact.
    static func byteAlpha(_ alpha: Double) -> UInt8? {
        guard (0...1).contains(alpha) else { return nil }
        let a = alpha * 255
        guard abs(a - a.rounded()) < 0.5 - 4 * Double(Float.ulpOfOne) * 255 else { return nil }
        return UInt8(a.rounded())
    }

    /// The CPU slow path pre-crops a partly visible blit in Double arithmetic and Core Graphics rounds that
    /// rectangle outward. The blit stays an exact 2x copy of `lo..<hi` only if the rounded span is that span.
    static func slowPathSpan(origin: Int, size: Int, limit: Int, lo: Int, hi: Int) -> Bool {
        let dev0 = Double(origin * 2), dev1 = Double((origin + size) * 2)
        let vis0 = max(dev0, 0), vis1 = min(dev1, Double(limit))
        guard vis0 > dev0 || vis1 < dev1 else { return true }
        let t0 = (vis0 - dev0) / (dev1 - dev0), t1 = (vis1 - dev0) / (dev1 - dev0)
        let start = t0 * Double(size), length = (t1 - t0) * Double(size)
        return Int(exactly: floor(start)) == lo && Int(exactly: min(ceil(start + length), Double(size))) == hi
    }

    /// `outwardCrop` also admits a partly visible blit whose Double crop is a hair off an integer but rounds to
    /// the visible span, which the strict `drawLighter2x` gate leaves to Core Graphics.
    init?(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
          _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double,
          sample: (Double, Double, Double, Double)?, outwardCrop: Bool = false) {
        let s = dst.state
        guard s.composite == .lighter, let sample, sample == (0, 0, dw, dh),
              dw == Double(src.width), dh == Double(src.height), src !== dst,
              !s.smooth, !s.clipped, !s.hasClipRect, !s.shadowActive, s.filter == nil,
              s.simpleCtm, s.canUseCGTransform, s.sx == 2, s.sy == 2, s.tx == 0, s.ty == 0,
              dst.width % 2 == 0, dst.height % 2 == 0,
              dst.ctx?.ctm == CGAffineTransform(a: 2, b: 0, c: 0, d: -2, tx: 0, ty: CGFloat(dst.height)),
              let u = CouchBitmapCanvas.exactInt(dx), let v = CouchBitmapCanvas.exactInt(dy),
              (0...1).contains(s.alpha) else { return nil }
        guard let byte = Self.byteAlpha(s.alpha) else { return nil }
        let left = max(0, -u), top = max(0, -v)
        let right = min(src.width, dst.width / 2 - u), bottom = min(src.height, dst.height / 2 - v)
        func exact(_ low: Int, _ high: Int, _ size: Int) -> Bool {
            let start = Double(low) / Double(size), end = Double(high) / Double(size)
            return start * Double(size) == Double(low) && (end - start) * Double(size) == Double(high - low)
        }
        guard left < right, top < bottom else { return nil }
        if outwardCrop {
            guard Self.slowPathSpan(origin: u, size: src.width, limit: dst.width, lo: left, hi: right),
                  Self.slowPathSpan(origin: v, size: src.height, limit: dst.height, lo: top, hi: bottom)
            else { return nil }
        } else {
            guard exact(left, right, src.width), exact(top, bottom, src.height) else { return nil }
        }
        x = (u + left) * 2
        y = (v + top) * 2
        alpha = byte
        crop = .init(x: left, y: top, width: right-left, height: bottom-top, doubled: true)
    }
}
