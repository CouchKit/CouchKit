import Foundation
import CoreGraphics

// MARK: - Image Blitting (Fast & Slow Paths)

extension CouchBitmapCanvas {
    func drawImage(
        from src: CouchBitmapCanvas,
        sx: Double,
        sy: Double,
        sw: Double,
        sh: Double,
        dx: Double,
        dy: Double,
        dw: Double,
        dh: Double
    ) {
        if drawImageFast(src: src, sx: sx, sy: sy, sw: sw, sh: sh, dx: dx, dy: dy, dw: dw, dh: dh) { return }
        guard ctx != nil, state.canUseCGTransform,
              let baseImg = src.snapshotImage(),
              sw > 0, sh > 0, dw != 0, dh != 0 else { return }
        if let filter = state.filter {
            drawFiltered(filter, bounds: deviceBounds(CGRect(x: dx, y: dy, width: dw, height: dh), outset: 1)) {
                CouchCanvasEngine.drawImageSlow(dst: self, src: src, baseImg: baseImg,
                                                sx: sx, sy: sy, sw: sw, sh: sh,
                                                dx: dx, dy: dy, dw: dw, dh: dh)
            }
        } else {
            CouchCanvasEngine.drawImageSlow(dst: self, src: src, baseImg: baseImg,
                                            sx: sx, sy: sy, sw: sw, sh: sh,
                                            dx: dx, dy: dy, dw: dw, dh: dh)
        }
    }

    private func drawLighter2x(src: CouchBitmapCanvas, dx: Double, dy: Double) -> Bool {
        guard !state.smooth, !state.clipped, !state.hasClipRect, !state.shadowActive,
              state.filter == nil, state.simpleCtm, state.canUseCGTransform, state.sx == 2, state.sy == 2,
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
            if effA == 255 {
                Self.blitImage1to1OpaqueAlpha(
                    src32: src32, dst32: dst32, swStride: swStride, dwStride: dwStride,
                    cx0: cx0, cy0: cy0, cx1: cx1, cy1: cy1, xOff: xOff, yOff: yOff
                )
            } else {
                Self.blitImage1to1WithAlpha(
                    src32: src32, dst32: dst32, swStride: swStride, dwStride: dwStride,
                    cx0: cx0, cy0: cy0, cx1: cx1, cy1: cy1, xOff: xOff, yOff: yOff, effA: effA
                )
            }
        } else {
            guard Self.blitImageScaled(
                src32: src32, dst32: dst32, swStride: swStride, dwStride: dwStride,
                isx: isx, isy: isy, isw: isw, ish: ish,
                dLoX: dLoX, dHiX: dHiX, dLoY: dLoY, dHiY: dHiY, fDw: fDw, fDh: fDh,
                flipX: flipX, flipY: flipY, cx0: cx0, cy0: cy0, cx1: cx1, cy1: cy1, effA: effA
            ) else { return false }
        }
        if activeSlot < slots.count { slots[activeSlot].box.tiles.mark(x0: cx0, y0: cy0, x1: cx1, y1: cy1) }
        noteDamage(x0: cx0, y0: cy0, x1: cx1, y1: cy1)
        presentationChanged()
        return true
    }

    @inline(__always)
    private static func blendPremulOver(sr: UInt32, sg: UInt32, sb: UInt32, sa: UInt32, dst d: UInt32) -> UInt32 {
        let invA = UInt32(255) &- sa
        let dr = (d & 0xFF) &* invA &+ 128
        let dg = ((d >> 8) & 0xFF) &* invA &+ 128
        let db = ((d >> 16) & 0xFF) &* invA &+ 128
        let da = (d >> 24) &* invA &+ 128
        let outR = min(255, sr &+ ((dr &+ (dr >> 8)) >> 8))
        let outG = min(255, sg &+ ((dg &+ (dg >> 8)) >> 8))
        let outB = min(255, sb &+ ((db &+ (db >> 8)) >> 8))
        let outA = min(255, sa &+ ((da &+ (da >> 8)) >> 8))
        return outR | (outG << 8) | (outB << 16) | (outA << 24)
    }

    @inline(__always)
    private static func blitImage1to1OpaqueAlpha(
        src32: UnsafeMutablePointer<UInt32>,
        dst32: UnsafeMutablePointer<UInt32>,
        swStride: Int,
        dwStride: Int,
        cx0: Int,
        cy0: Int,
        cx1: Int,
        cy1: Int,
        xOff: Int,
        yOff: Int
    ) {
        let count = cx1 - cx0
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
                    dRow[i] = blendPremulOver(
                        sr: spx & 0xFF, sg: (spx >> 8) & 0xFF, sb: (spx >> 16) & 0xFF, sa: sa, dst: dRow[i]
                    )
                }
            }
        }
    }

    @inline(__always)
    private static func blitImage1to1WithAlpha(
        src32: UnsafeMutablePointer<UInt32>,
        dst32: UnsafeMutablePointer<UInt32>,
        swStride: Int,
        dwStride: Int,
        cx0: Int,
        cy0: Int,
        cx1: Int,
        cy1: Int,
        xOff: Int,
        yOff: Int,
        effA: Int
    ) {
        let count = cx1 - cx0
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
                dRow[i] = blendPremulOver(sr: sr, sg: sg, sb: sb, sa: sa, dst: dRow[i])
            }
        }
    }

    @inline(__always)
    private static func blitImageScaled(
        src32: UnsafeMutablePointer<UInt32>,
        dst32: UnsafeMutablePointer<UInt32>,
        swStride: Int,
        dwStride: Int,
        isx: Int,
        isy: Int,
        isw: Int,
        ish: Int,
        dLoX: Double,
        dHiX: Double,
        dLoY: Double,
        dHiY: Double,
        fDw: Double,
        fDh: Double,
        flipX: Bool,
        flipY: Bool,
        cx0: Int,
        cy0: Int,
        cx1: Int,
        cy1: Int,
        effA: Int
    ) -> Bool {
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
                blitImageScaledOpaqueAlpha(
                    src32: src32, dst32: dst32, swStride: swStride, dwStride: dwStride,
                    isx: isx, isy: isy, maxSy: maxSy, dLoY: dLoY, dHiY: dHiY,
                    scaleYRatio: scaleYRatio, flipY: flipY, cx0: cx0, cy0: cy0, cy1: cy1,
                    countX: countX, sxMap: sxMap
                )
            } else {
                blitImageScaledWithAlpha(
                    src32: src32, dst32: dst32, swStride: swStride, dwStride: dwStride,
                    isx: isx, isy: isy, maxSy: maxSy, dLoY: dLoY, dHiY: dHiY,
                    scaleYRatio: scaleYRatio, flipY: flipY, cx0: cx0, cy0: cy0, cy1: cy1,
                    countX: countX, sxMap: sxMap, effA: effA
                )
            }
        }
        return true
    }

    @inline(__always)
    private static func blitImageScaledOpaqueAlpha(
        src32: UnsafeMutablePointer<UInt32>,
        dst32: UnsafeMutablePointer<UInt32>,
        swStride: Int,
        dwStride: Int,
        isx: Int,
        isy: Int,
        maxSy: Int,
        dLoY: Double,
        dHiY: Double,
        scaleYRatio: Double,
        flipY: Bool,
        cx0: Int,
        cy0: Int,
        cy1: Int,
        countX: Int,
        sxMap: UnsafeMutableBufferPointer<Int>
    ) {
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
    }

    @inline(__always)
    private static func blitImageScaledWithAlpha(
        src32: UnsafeMutablePointer<UInt32>,
        dst32: UnsafeMutablePointer<UInt32>,
        swStride: Int,
        dwStride: Int,
        isx: Int,
        isy: Int,
        maxSy: Int,
        dLoY: Double,
        dHiY: Double,
        scaleYRatio: Double,
        flipY: Bool,
        cx0: Int,
        cy0: Int,
        cy1: Int,
        countX: Int,
        sxMap: UnsafeMutableBufferPointer<Int>,
        effA: Int
    ) {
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
