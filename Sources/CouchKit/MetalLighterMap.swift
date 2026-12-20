import CoreGraphics

/// Only geometry is reusable. Source pixels and global alpha are supplied by each mapped draw.
struct MetalLighterMap {
    struct Key: Equatable {
        let transform, quartz: CGAffineTransform
        let bounds, clip, rect: CGRect
        let source, destination: CGSize

        init?(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas, _ rect: CGRect) {
            let s = dst.state
            guard let c = dst.ctx, let clip = s.deviceClip,
                  (1...512).contains(src.width), (1...512).contains(src.height),
                  dst.width * dst.height <= 2 << 20, s.sx <= 16, s.sy <= 16,
                  s.ctm == CGAffineTransform(a: s.sx, b: 0, c: 0, d: s.sy, tx: s.tx, ty: s.ty),
                  rect.width * s.sx >= Double(src.width), rect.height * s.sy >= Double(src.height)
            else { return nil }
            // Outward cropping adds less than two source pixels per axis. Keep even the
            // clipped draw well above the half-size threshold for Quartz prefiltering.
            let visible = rect.applying(s.ctm).intersection(CGRect(x: clip.x0, y: clip.y0,
                width: max(0, clip.x1 - clip.x0), height: max(0, clip.y1 - clip.y0)))
            guard visible.width >= 4, visible.height >= 4 else { return nil }
            transform = s.ctm
            quartz = c.ctm
            bounds = c.boundingBoxOfClipPath
            self.clip = CGRect(x: clip.x0, y: clip.y0, width: clip.x1 - clip.x0, height: clip.y1 - clip.y0)
            self.rect = rect
            source = CGSize(width: src.width, height: src.height)
            destination = CGSize(width: dst.width, height: dst.height)
        }
    }

    // Two axes of at most 4096 UInt32s per entry. No source, image or scratch retained.
    private var entries: [(Key, MetalSpriteGeometry)] = []
    mutating func lookup(_ key: Key) -> MetalSpriteGeometry? {
        guard let i = entries.lastIndex(where: { $0.0 == key }) else { return nil }
        let entry = entries.remove(at: i)
        entries.append(entry)
        return entry.1
    }

    mutating func insert(_ key: Key, _ map: MetalSpriteGeometry) {
        if entries.count == 32 { entries.removeFirst() }
        entries.append((key, map))
    }

    private struct AxisKey: Hashable {
        let scaleBits, transBits, originBits, lenBits: UInt64
        let clipLo, clipHi, srcSize, dstSize: Int
    }
    private var xCache = [AxisKey: MetalSpriteGeometry.Axis]()
    private var yCache = [AxisKey: MetalSpriteGeometry.Axis]()
    private var hRamps = [Int: (CouchBitmapCanvas, CGImage)]()
    private var vRamps = [Int: (CouchBitmapCanvas, CGImage)]()

    private mutating func hRamp(_ width: Int) -> CGImage? {
        if let hit = hRamps[width] { return hit.1 }
        let c = CouchBitmapCanvas(id: -1)
        c.resize(w: width, h: 1)
        guard let bytes = c.bytes else { return nil }
        for x in 0..<width {
            let p = bytes + x * 4
            p[0] = UInt8(x & 255); p[1] = 0; p[2] = UInt8((x >> 8) & 15); p[3] = 255
        }
        guard let img = c.copyCurrentImage() else { return nil }
        if hRamps.count >= 16 { hRamps.removeAll() }
        hRamps[width] = (c, img)
        return img
    }

    private mutating func vRamp(_ height: Int) -> CGImage? {
        if let hit = vRamps[height] { return hit.1 }
        let c = CouchBitmapCanvas(id: -1)
        c.resize(w: 1, h: height)
        guard let bytes = c.bytes else { return nil }
        for y in 0..<height {
            let p = bytes + y * 4
            p[0] = 0; p[1] = UInt8(y & 255); p[2] = UInt8(((y >> 8) & 15) << 4); p[3] = 255
        }
        guard let img = c.copyCurrentImage() else { return nil }
        if vRamps.count >= 16 { vRamps.removeAll() }
        vRamps[height] = (c, img)
        return img
    }

    /// Separable 1D Quartz probe: measures X with a (W x 1) ramp and Y with a (1 x H) ramp,
    /// caching each axis independently. ~180x fewer rasterized & cleared pixels than 2D measure().
    mutating func measureSeparable(_ key: Key, _ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                                   _ route: ImmediateMetalSession) -> MetalSpriteGeometry? {
        let sx = Double(key.transform.a), sy = Double(key.transform.d)
        let tx = Double(key.transform.tx), ty = Double(key.transform.ty)
        guard sx > 0, sy > 0 else { return nil }
        let minX = max(0, Int(key.clip.minX)), maxX = min(dst.width, Int(key.clip.maxX))
        let minY = max(0, Int(key.clip.minY)), maxY = min(dst.height, Int(key.clip.maxY))
        guard minX < maxX, minY < maxY else { return nil }
        let xKey = AxisKey(scaleBits: sx.bitPattern, transBits: tx.bitPattern,
                           originBits: Double(key.rect.minX).bitPattern, lenBits: Double(key.rect.width).bitPattern,
                           clipLo: minX, clipHi: maxX, srcSize: src.width, dstSize: dst.width)
        let yKey = AxisKey(scaleBits: sy.bitPattern, transBits: ty.bitPattern,
                           originBits: Double(key.rect.minY).bitPattern, lenBits: Double(key.rect.height).bitPattern,
                           clipLo: minY, clipHi: maxY, srcSize: src.height, dstSize: dst.height)
        var ax = xCache[xKey]
        var ay = yCache[yKey]
        let pool = route.reflectionScratch
        if ax == nil || ay == nil {
            guard let scratch = pool.take(width: dst.width, height: dst.height),
                  let c = scratch.ctx, let bytes = scratch.bytes else { return nil }
            let region = PixelBounds(key.rect.applying(key.transform), width: dst.width, height: dst.height)
            let box = region.intersection(PixelBounds(x0: minX, y0: minY, x1: maxX, y1: maxY))
            guard !box.isEmpty else {
                pool.give(scratch, clearing: PixelBounds(x0: 0, y0: 0, x1: 0, y1: 0))
                return nil
            }
            if ax == nil, let baseImg = hRamp(src.width) {
                let devX0 = tx + Double(key.rect.minX) * sx
                let devX1 = tx + Double(key.rect.maxX) * sx
                let visX0 = max(devX0, Double(minX)), visX1 = min(devX1, Double(maxX))
                if visX0 < visX1 {
                    var cSx = 0.0, cSw = Double(src.width), cDx = Double(key.rect.minX), cDw = Double(key.rect.width)
                    if visX0 > devX0 || visX1 < devX1 {
                        let u0 = (visX0 - devX0) / (devX1 - devX0)
                        let u1 = (visX1 - devX0) / (devX1 - devX0)
                        cSx = u0 * Double(src.width); cSw = (u1 - u0) * Double(src.width)
                        cDx = (visX0 - tx) / sx; cDw = (visX1 - visX0) / sx
                    }
                    let img: CGImage? = (cSx == 0 && cSw == Double(src.width))
                        ? baseImg : baseImg.cropping(to: CGRect(x: cSx, y: 0, width: cSw, height: 1))
                    if let img, cSw > 0, cDw > 0 {
                        c.saveGState()
                        c.clip(to: CGRect(x: minX, y: 0, width: maxX - minX, height: 1))
                        c.concatenate(CGAffineTransform(a: CGFloat(sx), b: 0, c: 0, d: 1, tx: CGFloat(tx), ty: 0))
                        scratch.state = dst.state; scratch.state.alpha = 1
                        scratch.applyStateToContext(c)
                        c.translateBy(x: CGFloat(cDx), y: 1)
                        c.scaleBy(x: 1, y: -1)
                        c.draw(img, in: CGRect(x: 0, y: 0, width: cDw, height: 1))
                        c.restoreGState()
                        var picks = [UInt32](); var first = box.x1; var valid = true
                        for i in box.x0..<box.x1 {
                            let p = bytes + i * 4
                            if p[3] == 0 { continue }
                            if picks.isEmpty { first = i }
                            let pick = Int(p[0]) | (Int(p[2]) & 15) << 8
                            if p[3] != 255 || pick >= src.width || i != first + picks.count { valid = false; break }
                            picks.append(UInt32(pick))
                        }
                        memset(bytes + box.x0 * 4, 0, (box.x1 - box.x0) * 4)
                        route.readSites["lighterMap.scratchPixels", default: 0] += (box.x1 - box.x0)
                        if valid, let built = MetalSpriteGeometry.Axis(pixels: first..<(first + picks.count), table: picks) {
                            if xCache.count >= 256 { xCache.removeAll(keepingCapacity: true) }
                            xCache[xKey] = built
                            ax = built
                        }
                    }
                }
            }
            if ay == nil, let baseImg = vRamp(src.height) {
                let devY0 = ty + Double(key.rect.minY) * sy
                let devY1 = ty + Double(key.rect.maxY) * sy
                let visY0 = max(devY0, Double(minY)), visY1 = min(devY1, Double(maxY))
                if visY0 < visY1 {
                    var cSy = 0.0, cSh = Double(src.height), cDy = Double(key.rect.minY), cDh = Double(key.rect.height)
                    if visY0 > devY0 || visY1 < devY1 {
                        let v0 = (visY0 - devY0) / (devY1 - devY0)
                        let v1 = (visY1 - devY0) / (devY1 - devY0)
                        cSy = v0 * Double(src.height); cSh = (v1 - v0) * Double(src.height)
                        cDy = (visY0 - ty) / sy; cDh = (visY1 - visY0) / sy
                    }
                    let img: CGImage? = (cSy == 0 && cSh == Double(src.height))
                        ? baseImg : baseImg.cropping(to: CGRect(x: 0, y: cSy, width: 1, height: cSh))
                    if let img, cSh > 0, cDh > 0 {
                        c.saveGState()
                        c.clip(to: CGRect(x: 0, y: minY, width: 1, height: maxY - minY))
                        c.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: CGFloat(sy), tx: 0, ty: CGFloat(ty)))
                        scratch.state = dst.state; scratch.state.alpha = 1
                        scratch.applyStateToContext(c)
                        c.translateBy(x: 0, y: CGFloat(cDy + cDh))
                        c.scaleBy(x: 1, y: -1)
                        c.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: cDh))
                        c.restoreGState()
                        var picks = [UInt32](); var first = box.y1; var valid = true
                        for i in box.y0..<box.y1 {
                            let p = bytes + i * dst.width * 4
                            if p[3] == 0 { continue }
                            if picks.isEmpty { first = i }
                            let pick = Int(p[1]) | ((Int(p[2]) >> 4) & 15) << 8
                            if p[3] != 255 || pick >= src.height || i != first + picks.count { valid = false; break }
                            picks.append(UInt32(pick))
                        }
                        for row in box.y0..<box.y1 {
                            let p = bytes + row * dst.width * 4
                            p[0] = 0; p[1] = 0; p[2] = 0; p[3] = 0
                        }
                        route.readSites["lighterMap.scratchPixels", default: 0] += (box.y1 - box.y0)
                        if valid, let built = MetalSpriteGeometry.Axis(pixels: first..<(first + picks.count), table: picks) {
                            if yCache.count >= 256 { yCache.removeAll(keepingCapacity: true) }
                            yCache[yKey] = built
                            ay = built
                        }
                    }
                }
            }
            pool.give(scratch, clearing: PixelBounds(x0: 0, y0: 0, x1: 0, y1: 0))
        }
        guard let ax, let ay else { return nil }
        route.readSites["lighterMap.probes", default: 0] += 1
        return MetalSpriteGeometry(measuredX: ax, y: ay, crop: .init(x: 0, y: 0, width: src.width, height: src.height))
    }

    /// With a positive diagonal transform, nearest sampling and a rectangular clip, every
    /// covered row uses the same columns and vice versa. Keep Quartz's entire draw intact
    /// (narrowing its clip can change tie breaking), then read just the two center lines.
    static func measure(_ key: Key, _ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                        _ route: ImmediateMetalSession) -> MetalSpriteGeometry? {
        let pool = route.reflectionScratch
        let region = PixelBounds(key.rect.applying(key.transform), width: dst.width, height: dst.height)
        guard let scratch = pool.take(width: dst.width, height: dst.height),
              let c = scratch.ctx, let bytes = scratch.bytes else { return nil }
        defer { pool.give(scratch, clearing: region) }
        c.clip(to: key.clip)
        c.concatenate(key.transform)
        guard c.ctm == key.quartz, c.boundingBoxOfClipPath == key.bounds else { return nil }
        scratch.state = dst.state
        scratch.state.alpha = 1
        scratch.applyStateToContext(c)
        let native = route.nativeReflections
        let before = native.stats
        guard let ramp = native.ramp(src.width, src.height) else { return nil }
        route.readSites["lighterMap.rampBuilds", default: 0] += native.stats.rampBuilds - before.rampBuilds
        route.readSites["lighterMap.rampPixels", default: 0] += native.stats.rampPixels - before.rampPixels
        route.readSites["lighterMap.probes", default: 0] += 1
        route.readSites["lighterMap.scratchPixels", default: 0] += (region.x1 - region.x0) * (region.y1 - region.y0)
        CouchCanvasEngine.drawImageSlow(dst: scratch, src: ramp.canvas, baseImg: ramp.image,
            sx: 0, sy: 0, sw: key.source.width, sh: key.source.height,
            dx: key.rect.minX, dy: key.rect.minY, dw: key.rect.width, dh: key.rect.height)

        let box = region.intersection(PixelBounds(x0: Int(key.clip.minX), y0: Int(key.clip.minY),
                                                 x1: Int(key.clip.maxX), y1: Int(key.clip.maxY)))
        func axis(_ span: Range<Int>, _ offset: Int, _ stride: Int, _ channel: Int, _ limit: Int) -> MetalSpriteGeometry.Axis? {
            var picks = [UInt32]()
            var first = span.upperBound
            for i in span {
                let p = bytes + 4 * (offset + i * stride)
                if p[3] == 0 { continue }
                if picks.isEmpty { first = i }
                let pick = Int(p[channel]) | (Int(p[2]) >> (4 * channel) & 15) << 8
                guard p[3] == 255, pick < limit, i == first + picks.count else { return nil }
                picks.append(UInt32(pick))
            }
            return .init(pixels: first..<(first + picks.count), table: picks)
        }
        guard let x = axis(box.x0..<box.x1, (box.y0 + box.y1) / 2 * dst.width, 1, 0, src.width),
              let y = axis(box.y0..<box.y1, (box.x0 + box.x1) / 2, dst.width, 1, src.height) else { return nil }
        return MetalSpriteGeometry(measuredX: x, y: y, crop: .init(x: 0, y: 0, width: src.width, height: src.height))
    }
}
