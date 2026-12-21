import CoreGraphics

/// The shadow of one path draw, alone, as Quartz's premultiplied pixels. The GPU composites it source-over with
/// integer rounding, then blends the draw's own coverage on top, which is the order Quartz paints a shadowed shape.
///
/// Quartz computes the shadow from the shape clipped to the bitmap, and blurs it in device pixels. To reproduce its
/// bytes the shape is drawn at its original device coordinates in a scratch bitmap of the canvas's height. The
/// shadow offset is widened by a whole number of pixels so the shadow lands right of the shape, where it is read
/// back without the shape's own paint. Shapes that leave the canvas are refused, and so are offsets within 1/256
/// of half a pixel unless `roundingTies` is set. Quartz rounds an offset to the nearest pixel whatever the shape's
/// position, so then the offset is rounded here and the scratch bitmap sees whole pixels. An offset that is a tie to
/// within `tieTolerance` is rounded half away from zero only while the other axis is exactly zero. With both axes
/// set, Quartz breaks the tie by what looks like rounding noise from the other axis, so those draws stay refused.
struct MetalShadowLayer {
    let x, y, width, height: Int
    let pixels: [UInt8]

    enum Outcome {
        case empty  // the shadow leaves no pixel on the canvas
        case layer(MetalShadowLayer)
    }

    /// Scratch bitmaps wider than this are refused: they cost a CPU clear and scan larger than the draw is worth.
    static let maxScratchBytes = 16 * 1024 * 1024

    /// Paints whose effective alpha sits where Quartz's shadow and coverage stages stop composing as two steps:
    /// just under 254.5 of 255 (from 254), and any fully opaque paint under a fully opaque shadow.
    static func isFragile(_ draw: MetalRasterSource.Shape, _ s: CouchBitmapCanvas.GState) -> Bool {
        let paint = Double(draw.draw == .stroke ? s.strokeA : s.fillA) * s.alpha
        if paint > 253.9 && paint < 254.6 { return true }
        return s.shadowA == 255 && paint >= 254.6
    }

    /// Closer than this to a half pixel, Quartz's rounding is no longer a function of the offset alone.
    static let tieTolerance = 1e-6

    /// The whole-pixel offsets Quartz shadows with, or nil where they cannot be told from the offsets alone.
    static func roundedOffsets(_ x: Double, _ y: Double) -> (x: Double, y: Double)? {
        func isTie(_ o: Double) -> Bool { abs(o - o.rounded(.down) - 0.5) <= tieTolerance }
        guard !(isTie(x) && y != 0), !(isTie(y) && x != 0) else { return nil }
        return (x.rounded(.toNearestOrAwayFromZero), y.rounded(.toNearestOrAwayFromZero))
    }

    static func layer(_ draw: MetalRasterSource.Shape, on canvas: CouchBitmapCanvas, roundingTies: Bool = false) -> Outcome? {
        let s = canvas.state
        guard draw.isPath, s.shadowActive, let path = canvas.ctx?.path else { return nil }
        // Quartz rounds each shadow offset to a whole pixel. Widening the offset by a whole number of pixels can
        // cross zero and move an exact half pixel to the other side of the tie, so unless the tie is resolved here
        // those offsets stay on the CPU.
        var offsetX = CouchBitmapCanvas.clampedShadowOffset(s.shadowOffsetX)
        var offsetY = CouchBitmapCanvas.clampedShadowOffset(s.shadowOffsetY)
        if roundingTies {
            guard let rounded = roundedOffsets(offsetX, offsetY) else { return nil }
            (offsetX, offsetY) = rounded
        } else {
            for offset in [offsetX, offsetY] {
                guard abs(offset - offset.rounded(.down) - 0.5) > 1.0 / 256 else { return nil }
            }
        }
        guard !isFragile(draw, s) else { return nil }
        let w = canvas.width, h = canvas.height
        var user = path.boundingBoxOfPath
        guard !user.isNull, !user.isInfinite else { return nil }
        if case .stroke = draw { user = user.insetBy(dx: -canvas.strokeOutset, dy: -canvas.strokeOutset) }
        let bounds = user.insetBy(dx: -2, dy: -2).applying(s.ctm).integral
        guard bounds.minX >= 0, bounds.minY >= 0, bounds.maxX <= CGFloat(w), bounds.maxY <= CGFloat(h) else { return nil }

        let reach = CGFloat((CouchBitmapCanvas.clampedShadowBlur(s.shadowBlur) * 2).rounded(.up) + 2)
        let canvasRect = CGRect(x: 0, y: 0, width: w, height: h)
        let target = bounds.offsetBy(dx: CGFloat(offsetX), dy: CGFloat(offsetY))
            .insetBy(dx: -reach, dy: -reach).integral.intersection(canvasRect)
        guard !target.isNull, target.width >= 1, target.height >= 1 else { return .empty }
        let (tx0, ty0, tx1, ty1) = (Int(target.minX), Int(target.minY), Int(target.maxX), Int(target.maxY))
        let shift = max(0, Int(bounds.maxX) - tx0 + 1)
        let sw = tx1 + shift
        guard sw * h * 4 <= maxScratchBytes,
              abs(offsetX + Double(shift)) <= CouchBitmapCanvas.maxShadowOffset else { return nil }

        let scratch = CouchBitmapCanvas(id: -1)
        scratch.resize(w: sw, h: h)
        guard let c = scratch.ctx, let bytes = scratch.bytes else { return nil }
        var widened = s
        widened.shadowOffsetX = offsetX + Double(shift)
        widened.shadowOffsetY = offsetY
        scratch.state = widened
        c.concatenate(s.ctm)
        scratch.applyStateToContext(c)
        c.addPath(path)
        switch draw {
        case .fill(let rule): c.fillPath(using: rule)
        case .stroke: scratch.withBoundedDash(c) { c.strokePath() }
        case .fillRect, .label: return nil
        }

        var left = tx1, right = tx0, top = ty1, bottom = ty0
        for y in ty0..<ty1 {
            for x in tx0..<tx1 where bytes[(y * sw + x + shift) * 4 + 3] != 0 {
                left = min(left, x)
                right = max(right, x + 1)
                top = min(top, y)
                bottom = y + 1
            }
        }
        guard right > left else { return .empty }
        var pixels: [UInt8] = []
        pixels.reserveCapacity((right - left) * (bottom - top) * 4)
        for y in top..<bottom {
            pixels.append(contentsOf: UnsafeBufferPointer(start: bytes + (y * sw + left + shift) * 4, count: (right - left) * 4))
        }
        return .layer(Self(x: left, y: top, width: right - left, height: bottom - top, pixels: pixels))
    }
}
