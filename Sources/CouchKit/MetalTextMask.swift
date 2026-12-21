import CoreGraphics
import CoreText
import Foundation

/// Destination-independent coverage for one fillText or strokeText draw, blended on the GPU with the integer
/// arithmetic CoreGraphics uses for text. CoreGraphics never reads the destination here: it draws only on clear
/// scratch bitmaps.
///
/// Texel layout (RGBA8Uint): R run coverage for the paint's own smoothing regime, G and B the coverage of the first
/// and second glyph on a pixel two glyphs cover, A 1 when those two glyphs composite sequentially.
struct MetalTextMask {
    /// Reference identity shared by a cached mask and its relocated instances so `ResidentMetalCanvas` can reuse
    /// the resident GPU texture in O(1) without re-uploading or comparing texel arrays.
    /// Uses a strictly monotonic `UInt64` ID so recycled object addresses can never alias an in-flight entry.
    final class CacheIdentity {
        private static let idLock = NSLock()
        private static var nextID: UInt64 = 0

        let id: UInt64

        init() {
            Self.idLock.lock()
            Self.nextID &+= 1
            if Self.nextID == 0 { Self.nextID = 1 }
            self.id = Self.nextID
            Self.idLock.unlock()
        }
    }

    struct Paint: Equatable {
        /// Bit flags packed into `opaque` so the 48-byte Metal struct layout remains unchanged:
        /// - bit 0: opaque paint (`paintAlpha == 1`)
        /// - bits 1..2: composite mode (`0 = sourceOver`, `1 = lighter`, `2 = destinationOut`)
        /// - bit 3: pure-black opaque floor path (`d * (255 - c) / 255`)
        enum Flag {
            static let opaque: UInt32 = 1 << 0
            static let modeShift: UInt32 = 1
            static let modeMask: UInt32 = 0b11 << 1
            static let pureBlackFloor: UInt32 = 1 << 3
        }

        enum Mode: UInt32 {
            case sourceOver = 0
            case lighter = 1
            case destinationOut = 2

            init?(_ op: CanvasCompositeOperation) {
                switch op {
                case .sourceOver: self = .sourceOver
                case .lighter: self = .lighter
                case .destinationOut: self = .destinationOut
                default: return nil
                }
            }
        }

        var pp = SIMD4<UInt32>(), p8 = SIMD4<UInt32>()
        var pa8: UInt32 = 0, opaque: UInt32 = 0
        var origin = SIMD2<UInt32>()

        var isOpaque: Bool { (opaque & Flag.opaque) != 0 }
        var mode: Mode { Mode(rawValue: (opaque & Flag.modeMask) >> Flag.modeShift) ?? .sourceOver }
        var usesPureBlackFloor: Bool { (opaque & Flag.pureBlackFloor) != 0 }
    }

    /// Hard bounds. Work per label is at most (3 + glyphs) draws over `maxArea` pixels.
    enum Limit {
        static let maxArea = 96 * 1024
        static let maxSide = 1024
        static let maxGlyphs = 128
        /// Translucent overlaps whose smaller coverage is below this are guarded. The 2,400-trial run failed only on
        /// 1 and 2 (always beside a full-coverage glyph); 5 is a margin, not a derived bound.
        static let minOverlapCoverage: UInt8 = 5
    }

    static func allowsLowCoverageOverlap(_ first: UInt8, _ second: UInt8, sequential: Bool, enabled: Bool) -> Bool {
        enabled && sequential && (1..<255).contains(first) && (1..<255).contains(second)
    }

    let x, y, width, height: Int
    let texels: [UInt8]
    var paint: Paint
    let draws: Int
    let overlapPixels: Int
    /// True only when the complete unclipped layout bounding box fit strictly inside the canvas and active clip
    /// bounds at rasterization time, ensuring no offscreen/clipped glyphs were omitted across whitespace.
    let isComplete: Bool
    var cacheIdentity: CacheIdentity?

    init(
        x: Int, y: Int, width: Int, height: Int,
        texels: [UInt8], paint: Paint, draws: Int, overlapPixels: Int,
        isComplete: Bool = false, cacheIdentity: CacheIdentity? = nil
    ) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.texels = texels
        self.paint = paint
        self.draws = draws
        self.overlapPixels = overlapPixels
        self.isComplete = isComplete
        self.cacheIdentity = cacheIdentity
    }

    // MARK: Reference arithmetic (the shader repeats this exactly)

    /// Matches the Metal `textBlend` fragment helper bit-for-bit across source-over, lighter, and destination-out.
    static func blend(_ d: SIMD4<UInt32>, _ c: UInt32, _ p: Paint) -> SIMD4<UInt32> {
        let isOpaque = p.isOpaque
        switch p.mode {
        case .sourceOver:
            var o = SIMD4<UInt32>()
            let blackFloor = isOpaque && p.usesPureBlackFloor && p.p8.x == 0 && p.p8.y == 0 && p.p8.z == 0
            for i in 0..<4 {
                if isOpaque {
                    if blackFloor && i < 3 {
                        o[i] = d[i] * (255 - c) / 255
                    } else {
                        let x = (i == 3 ? 255 : p.p8[i]) * c, y = d[i] * (255 - c)
                        o[i] = (x + y + (x >> 8) + (y >> 8) + 2) >> 8
                    }
                } else {
                    let sa = (c * p.pa8 + 127) / 255
                    o[i] = min((p.pp[i] * c + 127) / 255 + (d[i] * (255 - sa) + 127) / 255, 255)
                }
            }
            return o
        case .lighter:
            var o = SIMD4<UInt32>()
            for i in 0..<4 {
                let sc = (p.pp[i] * c + 127) / 255
                o[i] = min(d[i] + sc, 255)
            }
            return o
        case .destinationOut:
            let sa = isOpaque ? c : (c * p.pa8 + 127) / 255
            var o = SIMD4<UInt32>()
            for i in 0..<4 {
                let y = d[i] * (255 - sa)
                o[i] = p.usesPureBlackFloor ? (y / 255) : ((y + 127) / 255)
            }
            return o
        }
    }

    static func paint(
        _ s: CouchBitmapCanvas.GState,
        isStroke: Bool = false,
        fillA: Int? = nil,
        alpha: Double? = nil,
        mode: Paint.Mode = .sourceOver,
        pureBlackFloor: Bool = false
    ) -> Paint {
        let r = isStroke ? s.strokeR : s.fillR
        let g = isStroke ? s.strokeG : s.fillG
        let b = isStroke ? s.strokeB : s.fillB
        let rawA = fillA ?? (isStroke ? s.strokeA : s.fillA)
        let a = Double(rawA) / 255 * (alpha ?? s.alpha)
        func ch(_ v: Int) -> UInt32 { UInt32((Double(v) / 255 * a * 255).rounded()) }
        let pa8 = UInt32((a * 255).rounded())
        var flags: UInt32 = (a == 1 ? Paint.Flag.opaque : 0) | (mode.rawValue << Paint.Flag.modeShift)
        if pureBlackFloor { flags |= Paint.Flag.pureBlackFloor }
        return Paint(
            pp: SIMD4(ch(r), ch(g), ch(b), pa8),
            p8: SIMD4(UInt32(r), UInt32(g), UInt32(b), 255),
            pa8: pa8,
            opaque: flags
        )
    }

    static func pixel(_ bytes: [UInt8], _ i: Int) -> SIMD4<UInt32> {
        SIMD4(UInt32(bytes[i * 4]), UInt32(bytes[i * 4 + 1]), UInt32(bytes[i * 4 + 2]), UInt32(bytes[i * 4 + 3]))
    }

    enum Outcome {
        case mask(MetalTextMask)
        case empty(draws: Int)
        case rejected(CanvasMetalDiscovery.Rejection, draws: Int)
    }
}

extension CouchBitmapCanvas {
    private struct TextLayout {
        let line: CTLine
        let placement: CGAffineTransform
        let squeeze: CGFloat
        let device: CGRect
        let strokePad: CGFloat
    }

    // Mirrors drawText's measurement and placement, so a mask lands where the stock draw would put its ink.
    private func textLayout(_ text: String, _ x: Double, _ y: Double, _ maxWidth: Double,
                            _ st: GState, isStroke: Bool) -> TextLayout? {
        let line = CouchCanvasEngine.makeTextLine(text, state: st, isStroke: isStroke)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let squeeze: CGFloat = (maxWidth > 0 && Double(width) > maxWidth) ? CGFloat(maxWidth) / width : 1
        guard squeeze.isFinite, squeeze > 0 else { return nil }
        var align: CGFloat = 0
        switch st.textAlign {
        case 1: align = -width * 0.5
        case 2: align = -width
        default: break
        }
        var drawY = CGFloat(y)
        switch st.textBaseline {
        case 1: drawY += ascent
        case 2: drawY += (ascent - descent) * 0.5
        case 3: drawY -= descent
        default: break
        }
        let placement = CGAffineTransform(translationX: CGFloat(x), y: drawY).scaledBy(x: squeeze, y: -1).translatedBy(x: align, y: 0)
        let inked = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard !inked.isNull, inked.minX.isFinite, inked.minY.isFinite, inked.maxX.isFinite, inked.maxY.isFinite else { return nil }
        let box = CGRect(x: 0, y: -descent, width: width, height: ascent + descent).union(inked)
        let strokePad: CGFloat
        if isStroke {
            let reach = st.lineJoin == .miter ? max(1.5, Self.clampedMiterLimit(st.miterLimit)) : 1.5
            strokePad = CGFloat(Self.clampedLineWidth(st.lineWidth) * 0.5 * reach) + 2
        } else {
            strokePad = 0
        }
        let pad = CGFloat(Self.clampedFontSize(st.fontSize)) * 0.5 + strokePad + 2
        let device = box.applying(placement).insetBy(dx: -pad, dy: -pad).applying(st.ctm).insetBy(dx: -2, dy: -2)
        guard device.minX.isFinite, device.minY.isFinite, device.maxX.isFinite, device.maxY.isFinite else { return nil }
        return TextLayout(line: line, placement: placement, squeeze: squeeze, device: device, strokePad: strokePad)
    }

    /// Returns the logical-space transform CoreGraphics applies when rasterizing text on this canvas.
    func effectiveTextCTM() -> CGAffineTransform {
        let base = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(height))
        if let live = ctx?.ctm, live != state.ctm.concatenating(base) {
            return live.concatenating(base)
        }
        return state.ctm
    }

    /// Builds the mask for `fillText` or `strokeText`, or says which guard stopped it. Guards stop a label rather
    /// than risk a pixel difference: colour glyphs, unresolved overlaps, oversized work, unsupported blend modes,
    /// uncovered path clips, and any pixel where the shader arithmetic disagrees with CoreGraphics on a clear canvas.
    func textMask(
        _ text: String, x: Double, y: Double, maxWidth: Double,
        isStroke: Bool = false, allowPartialOverlap: Bool = false,
        scratch reusableScratch: CouchBitmapCanvas? = nil,
        effectiveCTM: CGAffineTransform? = nil
    ) -> MetalTextMask.Outcome {
        let cal = MetalTextCalibration.result
        guard isStroke ? cal.strokePasses : cal.passes else { return .rejected(.textCalibration, draws: 0) }
        guard let mode = MetalTextMask.Paint.Mode(state.composite) else { return .rejected(.blend, draws: 0) }
        switch mode {
        case .sourceOver: break
        case .lighter:
            guard isStroke ? cal.strokeLighterPasses : cal.lighterPasses else { return .rejected(.blend, draws: 0) }
        case .destinationOut:
            guard isStroke ? cal.strokeDestinationOutPasses : cal.destinationOutPasses else { return .rejected(.blend, draws: 0) }
        }
        let blackFloor: Bool
        switch mode {
        case .sourceOver, .lighter:
            blackFloor = isStroke ? cal.strokePureBlackFloor : cal.fillPureBlackFloor
        case .destinationOut:
            blackFloor = isStroke ? cal.strokeDestinationOutFloor : cal.destinationOutFloor
        }
        return buildTextMask(
            text, x: x, y: y, maxWidth: maxWidth, isStroke: isStroke,
            allowPartialOverlap: allowPartialOverlap, pureBlackFloor: blackFloor,
            scratch: reusableScratch, effectiveCTM: effectiveCTM
        )
    }

    fileprivate static func ctFont(in run: CTRun) -> CTFont? {
        let attrs = CTRunGetAttributes(run)
        guard let raw = CFDictionaryGetValue(attrs, Unmanaged.passUnretained(kCTFontAttributeName).toOpaque()) else {
            return nil
        }
        let cfObj = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
        guard CFGetTypeID(cfObj) == CTFontGetTypeID() else { return nil }
        return Unmanaged<CTFont>.fromOpaque(raw).takeUnretainedValue()
    }

    func buildTextMask(
        _ text: String, x: Double, y: Double, maxWidth: Double,
        isStroke: Bool = false, allowPartialOverlap: Bool = false,
        pureBlackFloor: Bool = false, scratch reusableScratch: CouchBitmapCanvas? = nil,
        effectiveCTM providedCTM: CGAffineTransform? = nil
    ) -> MetalTextMask.Outcome {
        typealias Limit = MetalTextMask.Limit
        let s = state
        guard !text.isEmpty, x.isFinite, y.isFinite, s.canUseCGTransform else { return .empty(draws: 0) }
        guard let mode = MetalTextMask.Paint.Mode(s.composite) else { return .rejected(.blend, draws: 0) }
        let paintA = isStroke ? s.strokeA : s.fillA
        guard paintA > 0, s.alpha > 0 else { return .empty(draws: 0) }
        if isStroke && !s.lineDash.isEmpty { return .rejected(.cpuOperation, draws: 0) }
        let effectiveCTM = providedCTM ?? effectiveTextCTM()
        guard effectiveCTM.a.isFinite, effectiveCTM.b.isFinite, effectiveCTM.c.isFinite, effectiveCTM.d.isFinite,
              effectiveCTM.tx.isFinite, effectiveCTM.ty.isFinite else { return .rejected(.transform, draws: 0) }
        if s.clipped && !s.hasClipRect && s.convexClip == nil {
            return .rejected(.clip, draws: 0)
        }
        var layoutState = s
        layoutState.setCtm(effectiveCTM)
        guard layoutState.canUseCGTransform,
              let layout = textLayout(text, x, y, maxWidth, layoutState, isStroke: isStroke) else {
            return .rejected(.textInk, draws: 0)
        }

        let fullLayoutRect = layout.device.integral
        var activeBounds = CGRect(x: 0, y: 0, width: width, height: height)
        if s.hasClipRect {
            activeBounds = activeBounds.intersection(CGRect(
                x: s.clipX0, y: s.clipY0,
                width: max(0, s.clipX1 - s.clipX0),
                height: max(0, s.clipY1 - s.clipY0)
            ))
        }
        let region = fullLayoutRect.intersection(activeBounds)
        guard !region.isNull, !region.isEmpty else { return .empty(draws: 0) }
        let isComplete = (!s.clipped || s.hasClipRect) && activeBounds.contains(fullLayoutRect)
        let ox = Int(region.minX), oy = Int(region.minY), w = Int(region.width), h = Int(region.height)
        guard w <= Limit.maxSide, h <= Limit.maxSide, w * h <= Limit.maxArea else { return .rejected(.textWork, draws: 0) }

        // Runs, glyphs and their padded device boxes. Colour glyphs (SBIX/COLR/CBDT/SVG emoji) have no scalar coverage.
        struct Glyph { let run: Int, index: Int, box: CGRect }
        var glyphs: [Glyph] = []
        guard let lineRuns = CTLineGetGlyphRuns(layout.line) as? [CTRun] else { return .rejected(.textGlyphs, draws: 0) }
        for (runIndex, run) in lineRuns.enumerated() {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            guard let font = Self.ctFont(in: run) else { return .rejected(.textGlyphs, draws: 0) }
            guard !CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) else { return .rejected(.textGlyphs, draws: 0) }
            var ids = [CGGlyph](repeating: 0, count: count), at = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &ids)
            CTRunGetPositions(run, CFRange(), &at)
            var rects = [CGRect](repeating: .zero, count: count)
            CTFontGetBoundingRectsForGlyphs(font, .horizontal, ids, &rects, count)
            for i in 0..<count {
                let userRect = rects[i].offsetBy(dx: at[i].x, dy: at[i].y)
                    .applying(layout.placement)
                    .insetBy(dx: -layout.strokePad, dy: -layout.strokePad)
                let devRect = userRect.applying(effectiveCTM)
                    .insetBy(dx: -3, dy: -3)
                    .offsetBy(dx: CGFloat(-ox), dy: CGFloat(-oy))
                glyphs.append(Glyph(run: runIndex, index: i, box: devRect))
            }
        }
        guard !glyphs.isEmpty else { return .empty(draws: 0) }
        guard glyphs.count <= Limit.maxGlyphs else { return .rejected(.textGlyphs, draws: 0) }
        var overlapping = Set<Int>()
        for i in glyphs.indices where i + 1 < glyphs.count {
            for j in (i + 1)..<glyphs.count where glyphs[i].box.intersects(glyphs[j].box) {
                overlapping.insert(i)
                overlapping.insert(j)
            }
        }

        let scratch = reusableScratch ?? CouchBitmapCanvas(id: -1)
        if scratch.ctx == nil || scratch.width != w || scratch.height != h {
            scratch.resize(w: w, h: h)
        }
        guard let c = scratch.ctx, let bytes = scratch.bytes else { return .rejected(.textWork, draws: 0) }
        var draws = 0
        let shift = CGAffineTransform(translationX: CGFloat(-ox), y: CGFloat(-oy))
        func layer(paintAlpha: Int, alpha: Double, glyph: Glyph? = nil) -> [UInt8] {
            var st = s
            st.composite = .sourceOver
            st.shadowActive = false
            st.filter = nil
            st.fillPaint = nil
            st.strokePaint = nil
            if isStroke {
                st.strokeA = paintAlpha
            } else {
                st.fillA = paintAlpha
            }
            st.alpha = alpha
            st.setCtm(effectiveCTM.concatenating(shift))
            let line = CouchCanvasEngine.makeTextLine(text, state: st, isStroke: isStroke)
            memset(bytes, 0, w * h * 4)
            scratch.state = st
            c.saveGState()
            c.concatenate(st.ctm)
            scratch.applyStateToContext(c)
            c.setAllowsAntialiasing(true)
            c.setShouldAntialias(true)
            c.setShouldSmoothFonts(true)
            c.textMatrix = .identity
            c.textPosition = .zero
            c.concatenate(layout.placement)
            c.setTextDrawingMode(isStroke ? .stroke : .fill)
            if let glyph {
                if let runs = CTLineGetGlyphRuns(line) as? [CTRun], glyph.run < runs.count {
                    CTRunDraw(runs[glyph.run], c, CFRange(location: glyph.index, length: 1))
                }
            } else {
                CTLineDraw(line, c)
            }
            c.restoreGState()
            draws += 1
            return Array(UnsafeBufferPointer(start: bytes, count: w * h * 4))
        }

        let opaque = layer(paintAlpha: 255, alpha: 1)

        // Ink on an edge that is not a canvas or clip edge means the padded box cut the glyphs.
        // Compute tight inked bounds at the same time so the cached mask and GPU texture store only inked pixels.
        let sealed = (
            x0: ox > 0 && !(s.hasClipRect && ox == s.clipX0),
            x1: ox + w < width && !(s.hasClipRect && ox + w == s.clipX1),
            y0: oy > 0 && !(s.hasClipRect && oy == s.clipY0),
            y1: oy + h < height && !(s.hasClipRect && oy + h == s.clipY1)
        )
        var inkX0 = w, inkY0 = h, inkX1 = 0, inkY1 = 0
        for cy in 0..<h {
            let rowBase = cy * w
            for cx in 0..<w {
                if opaque[(rowBase + cx) * 4 + 3] != 0 {
                    if (sealed.x0 && cx == 0) || (sealed.x1 && cx == w - 1)
                        || (sealed.y0 && cy == 0) || (sealed.y1 && cy == h - 1) {
                        return .rejected(.textInk, draws: draws)
                    }
                    if cx < inkX0 { inkX0 = cx }
                    if cx + 1 > inkX1 { inkX1 = cx + 1 }
                    if cy < inkY0 { inkY0 = cy }
                    if cy + 1 > inkY1 { inkY1 = cy + 1 }
                }
            }
        }
        guard inkX1 > inkX0, inkY1 > inkY0 else { return .empty(draws: draws) }

        // A convex path clip is safe to bypass only when the entire inked footprint (plus a 1px safety margin)
        // lies strictly inside the hull.
        if s.clipped && !s.hasClipRect {
            guard let hull = s.convexClip,
                  hull.covers(minX: Double(ox + inkX0 - 1), minY: Double(oy + inkY0 - 1),
                              maxX: Double(ox + inkX1 + 1), maxY: Double(oy + inkY1 + 1)) else {
                return .rejected(.clip, draws: draws)
            }
        }

        var layers: [(MetalTextMask.Paint, [UInt8])] = [
            (MetalTextMask.paint(s, isStroke: isStroke, fillA: 255, alpha: 1, mode: .sourceOver, pureBlackFloor: pureBlackFloor), opaque)
        ]
        let half = layer(paintAlpha: 128, alpha: 1)
        layers.append((MetalTextMask.paint(s, isStroke: isStroke, fillA: 128, alpha: 1, mode: .sourceOver, pureBlackFloor: pureBlackFloor), half))
        let realVerify = MetalTextMask.paint(s, isStroke: isStroke, mode: .sourceOver, pureBlackFloor: pureBlackFloor)
        if !(paintA == 255 && s.alpha == 1) && !(paintA == 128 && s.alpha == 1) {
            layers.append((realVerify, layer(paintAlpha: paintA, alpha: s.alpha)))
        }

        // Two glyphs per pixel at most (except opaque source-over full-coverage pixels, which overwrite the destination
        // regardless of how many glyphs overlap).
        let opaqueSolidFullOver = realVerify.isOpaque && mode == .sourceOver
        var needsPerGlyph = !overlapping.isEmpty
        if needsPerGlyph && opaqueSolidFullOver {
            // Skip per-glyph draws if every pixel in overlapping glyph boxes is either empty or full coverage.
            var hasPartialOverlapCandidate = false
            outer: for i in overlapping {
                let box = glyphs[i].box
                let gx0 = max(inkX0, Int(floor(box.minX))), gx1 = min(inkX1, Int(ceil(box.maxX)))
                let gy0 = max(inkY0, Int(floor(box.minY))), gy1 = min(inkY1, Int(ceil(box.maxY)))
                guard gx0 < gx1, gy0 < gy1 else { continue }
                for cy in gy0..<gy1 {
                    let row = cy * w
                    for cx in gx0..<gx1 {
                        let a = opaque[(row + cx) * 4 + 3]
                        if a != 0 && a != 255 {
                            hasPartialOverlapCandidate = true
                            break outer
                        }
                    }
                }
            }
            needsPerGlyph = hasPartialOverlapCandidate
        }

        var seen = [UInt8](repeating: 0, count: w * h)
        var first = seen, second = seen
        if needsPerGlyph {
            for i in overlapping.sorted() {
                let cover = layer(paintAlpha: 255, alpha: 1, glyph: glyphs[i])
                for cy in inkY0..<inkY1 {
                    let row = cy * w
                    for cx in inkX0..<inkX1 {
                        let px = row + cx
                        let a = cover[px * 4 + 3]
                        if a != 0 {
                            if seen[px] == 0 { first[px] = a } else if seen[px] == 1 { second[px] = a }
                            seen[px] = min(seen[px] + 1, 3)
                        }
                    }
                }
            }
        }

        let mw = inkX1 - inkX0, mh = inkY1 - inkY0
        var texels = [UInt8](repeating: 0, count: mw * mh * 4)
        var overlap = 0
        let zero = SIMD4<UInt32>()
        let fullOpaquePixel = SIMD4<UInt32>(realVerify.p8.x, realVerify.p8.y, realVerify.p8.z, 255)
        for cy in inkY0..<inkY1 {
            let srcRow = cy * w
            let dstRow = (cy - inkY0) * mw
            for cx in inkX0..<inkX1 {
                let px = srcRow + cx
                let t = dstRow + (cx - inkX0)
                let c8 = opaque[px * 4 + 3]
                if c8 == 0 {
                    guard layers.allSatisfy({ $0.1[px * 4..<px * 4 + 4].allSatisfy { $0 == 0 } }) else {
                        return .rejected(.textVerify, draws: draws)
                    }
                    continue
                }
                texels[t * 4] = c8
                if opaqueSolidFullOver && c8 == 255 && MetalTextMask.pixel(opaque, px) == fullOpaquePixel {
                    continue
                }
                if seen[px] < 2 {
                    for (p, drawn) in layers where MetalTextMask.blend(zero, UInt32(c8), p) != MetalTextMask.pixel(drawn, px) {
                        return .rejected(.textVerify, draws: draws)
                    }
                    continue
                }
                guard seen[px] == 2 else { return .rejected(.textOverlapMany, draws: draws) }
                overlap += 1
                let g = UInt32(first[px]), b = UInt32(second[px])
                let seqOK = layers.allSatisfy { p, drawn in
                    MetalTextMask.blend(MetalTextMask.blend(zero, g, p), b, p) == MetalTextMask.pixel(drawn, px)
                }
                let maxOK = UInt32(c8) == max(g, b) && layers.allSatisfy { p, drawn in
                    MetalTextMask.blend(zero, max(g, b), p) == MetalTextMask.pixel(drawn, px)
                }
                guard seqOK || maxOK else { return .rejected(.textOverlapUnresolved, draws: draws) }
                guard seqOK != maxOK else { return .rejected(.textOverlapAmbiguous, draws: draws) }
                if !realVerify.isOpaque && min(first[px], second[px]) < Limit.minOverlapCoverage
                    && !MetalTextMask.allowsLowCoverageOverlap(first[px], second[px], sequential: seqOK, enabled: allowPartialOverlap) {
                    return .rejected(.textOverlapEdge, draws: draws)
                }
                if seqOK {
                    texels[t * 4 + 1] = first[px]
                    texels[t * 4 + 2] = second[px]
                    texels[t * 4 + 3] = 1
                }
            }
        }
        var finalPaint = MetalTextMask.paint(s, isStroke: isStroke, mode: mode, pureBlackFloor: pureBlackFloor)
        let mx = ox + inkX0, my = oy + inkY0
        finalPaint.origin = SIMD2(UInt32(mx), UInt32(my))
        return .mask(MetalTextMask(
            x: mx, y: my, width: mw, height: mh,
            texels: texels, paint: finalPaint, draws: draws, overlapPixels: overlap,
            isComplete: isComplete
        ))
    }
}

/// One known-answer check per process: the mask arithmetic must reproduce stock CoreGraphics text on this system
/// for opaque (including pure black), translucent and global-alpha paints over clear, opaque and translucent
/// backdrops. Failure disables the affected mode, which covers font smoothing behaving differently across OS releases.
enum MetalTextCalibration {
    struct Result {
        let passes: Bool
        let strokePasses: Bool
        let fillPureBlackFloor: Bool
        let strokePureBlackFloor: Bool
        let lighterPasses: Bool
        let strokeLighterPasses: Bool
        let destinationOutPasses: Bool
        let strokeDestinationOutPasses: Bool
        let destinationOutFloor: Bool
        let strokeDestinationOutFloor: Bool
    }

    static var passes: Bool { result.passes }

    static let result: Result = {
        let w = 160, h = 48
        let canvas = CouchBitmapCanvas(id: -2)
        canvas.resize(w: w, h: h)
        let scratch = CouchBitmapCanvas(id: -1)
        let string = "Gallery Qy fi AV 09 ffl"
        let defaultState = canvas.state

        struct PaintSpec: Hashable {
            let r, g, b, a: Int
            let alphaBits: UInt64
            let fontSize: Double
            var alpha: Double { Double(bitPattern: alphaBits) }
            init(_ r: Int, _ g: Int, _ b: Int, _ a: Int, _ alpha: Double, fontSize: Double) {
                self.r = r; self.g = g; self.b = b; self.a = a
                self.alphaBits = alpha.bitPattern
                self.fontSize = fontSize
            }
        }

        func configureCanvas(isStroke: Bool, spec: PaintSpec, mode: CanvasCompositeOperation) {
            var st = defaultState
            if isStroke {
                st.strokeR = spec.r; st.strokeG = spec.g; st.strokeB = spec.b; st.strokeA = spec.a
                st.lineWidth = 1.5
            } else {
                st.fillR = spec.r; st.fillG = spec.g; st.fillB = spec.b; st.fillA = spec.a
            }
            st.alpha = spec.alpha
            st.composite = mode
            st.fontSize = spec.fontSize
            canvas.state = st
        }

        func applyMask(_ mask: MetalTextMask, paint: MetalTextMask.Paint, onto pixels: inout [UInt8]) {
            for row in 0..<mask.height {
                for col in 0..<mask.width {
                    let t = row * mask.width + col
                    let i = (mask.y + row) * w + mask.x + col
                    let c8 = UInt32(mask.texels[t * 4])
                    guard c8 != 0 else { continue }
                    var d = MetalTextMask.pixel(pixels, i)
                    if mask.texels[t * 4 + 3] == 1 {
                        d = MetalTextMask.blend(
                            MetalTextMask.blend(d, UInt32(mask.texels[t * 4 + 1]), paint),
                            UInt32(mask.texels[t * 4 + 2]),
                            paint
                        )
                    } else {
                        d = MetalTextMask.blend(d, c8, paint)
                    }
                    for k in 0..<4 { pixels[i * 4 + k] = UInt8(d[k]) }
                }
            }
        }

        struct MaskKey: Hashable {
            let isStroke: Bool
            let spec: PaintSpec
            let xBits: UInt64
            let sourceOverOptimization: Bool
        }
        var maskCache: [MaskKey: MetalTextMask?] = [:]

        func maskFor(isStroke: Bool, spec: PaintSpec, mode: CanvasCompositeOperation, x: Double) -> MetalTextMask? {
            let sourceOverOpt = (mode == .sourceOver && spec.a == 255 && spec.alpha == 1)
            let key = MaskKey(isStroke: isStroke, spec: spec, xBits: x.bitPattern, sourceOverOptimization: sourceOverOpt)
            if let existing = maskCache[key] { return existing }
            configureCanvas(isStroke: isStroke, spec: spec, mode: mode)
            let outcome = canvas.buildTextMask(
                string, x: x, y: 24.45, maxWidth: -1, isStroke: isStroke,
                allowPartialOverlap: true, pureBlackFloor: false, scratch: scratch
            )
            let built: MetalTextMask?
            if case .mask(let m) = outcome { built = m } else { built = nil }
            maskCache[key] = built
            return built
        }

        func verify(
            isStroke: Bool,
            mode: CanvasCompositeOperation,
            specs: [PaintSpec],
            backdrops: [(Int, Int, Int, Int)?],
            allowFloorFallback: Bool = false
        ) -> (passed: Bool, usesFloor: Bool) {
            guard let c = canvas.ctx, let bytes = canvas.bytes,
                  let paintMode = MetalTextMask.Paint.Mode(mode) else { return (false, false) }
            var normalOK = true
            var floorOK = allowFloorFallback
            var built = 0, total = 0
            for spec in specs {
                for (bi, b) in backdrops.enumerated() {
                    total += 1
                    let x = 3.37 + Double(bi)
                    guard let mask = maskFor(isStroke: isStroke, spec: spec, mode: mode, x: x) else { continue }
                    built += 1
                    memset(bytes, 0, w * h * 4)
                    if let b {
                        canvas.state = defaultState
                        canvas.applyStateToContext(c)
                        c.setFillColor(red: CGFloat(b.0) / 255, green: CGFloat(b.1) / 255,
                                       blue: CGFloat(b.2) / 255, alpha: CGFloat(b.3) / 255)
                        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                    }
                    let initial = Array(UnsafeBufferPointer(start: bytes, count: w * h * 4))
                    configureCanvas(isStroke: isStroke, spec: spec, mode: mode)
                    canvas.applyStateToContext(c)
                    canvas.drawText(string, x: x, y: 24.45, maxWidth: -1, isStroke: isStroke)
                    let actual = Array(UnsafeBufferPointer(start: bytes, count: w * h * 4))

                    if normalOK {
                        let p = MetalTextMask.paint(canvas.state, isStroke: isStroke, mode: paintMode, pureBlackFloor: false)
                        var expected = initial
                        applyMask(mask, paint: p, onto: &expected)
                        if expected != actual { normalOK = false }
                    }
                    if floorOK {
                        let p = MetalTextMask.paint(canvas.state, isStroke: isStroke, mode: paintMode, pureBlackFloor: true)
                        var expected = initial
                        applyMask(mask, paint: p, onto: &expected)
                        if expected != actual { floorOK = false }
                    }
                    if !normalOK && !floorOK { return (false, false) }
                }
            }
            guard built * 2 > total else { return (false, false) }
            if normalOK { return (true, false) }
            if floorOK { return (true, true) }
            return (false, false)
        }

        let standardPaints: [PaintSpec] = [
            PaintSpec(255, 255, 255, 255, 1, fontSize: 17),
            PaintSpec(20, 30, 40, 255, 1, fontSize: 18),
            PaintSpec(221, 121, 53, 255, 1, fontSize: 19),
            PaintSpec(221, 121, 53, 128, 1, fontSize: 20),
            PaintSpec(90, 200, 250, 255, 0.63, fontSize: 21),
            PaintSpec(147, 84, 56, 181, 0.63, fontSize: 22),
            PaintSpec(255, 255, 255, 31, 1, fontSize: 23),
        ]
        let blackPaint = [PaintSpec(0, 0, 0, 255, 1, fontSize: 17)]
        let modePaints: [PaintSpec] = [
            PaintSpec(221, 121, 53, 255, 1, fontSize: 17),
            PaintSpec(90, 200, 250, 255, 0.63, fontSize: 18),
            PaintSpec(255, 255, 255, 128, 1, fontSize: 19),
        ]
        let backdrops: [(Int, Int, Int, Int)?] = [nil, (32, 64, 96, 255), (200, 40, 90, 150)]
        let blackBackdrops: [(Int, Int, Int, Int)?] = [(32, 64, 96, 255), (200, 150, 100, 255), (200, 40, 90, 150)]

        // Determine exact pure-black opaque behavior for fillText and strokeText empirically.
        let fillBlack = verify(isStroke: false, mode: .sourceOver, specs: blackPaint, backdrops: blackBackdrops, allowFloorFallback: true)
        let fillPasses = fillBlack.passed
            && verify(isStroke: false, mode: .sourceOver, specs: standardPaints, backdrops: backdrops).passed

        let strokeBlack = verify(isStroke: true, mode: .sourceOver, specs: blackPaint, backdrops: blackBackdrops, allowFloorFallback: true)
        let strokePasses = strokeBlack.passed
            && verify(isStroke: true, mode: .sourceOver, specs: standardPaints, backdrops: backdrops).passed

        let lighterPasses = fillPasses && verify(isStroke: false, mode: .lighter, specs: modePaints, backdrops: backdrops).passed
        let strokeLighterPasses = strokePasses && verify(isStroke: true, mode: .lighter, specs: modePaints, backdrops: backdrops).passed

        let destOut = fillPasses
            ? verify(isStroke: false, mode: .destinationOut, specs: modePaints, backdrops: blackBackdrops, allowFloorFallback: true)
            : (passed: false, usesFloor: false)
        let strokeDestOut = strokePasses
            ? verify(isStroke: true, mode: .destinationOut, specs: modePaints, backdrops: blackBackdrops, allowFloorFallback: true)
            : (passed: false, usesFloor: false)

        return Result(
            passes: fillPasses,
            strokePasses: strokePasses,
            fillPureBlackFloor: fillBlack.usesFloor,
            strokePureBlackFloor: strokeBlack.usesFloor,
            lighterPasses: lighterPasses,
            strokeLighterPasses: strokeLighterPasses,
            destinationOutPasses: destOut.passed,
            strokeDestinationOutPasses: strokeDestOut.passed,
            destinationOutFloor: destOut.usesFloor,
            strokeDestinationOutFloor: strokeDestOut.usesFloor
        )
    }()
}

/// Device-space baseline for the small upright Menlo labels used by the animated Gallery swatches.
struct MetalTextVerticalAnchor {
    let row: Int

    init?(
        _ text: String, x: Double, y: Double, maxWidth: Double,
        canvas: CouchBitmapCanvas, effectiveCTM: CGAffineTransform? = nil
    ) {
        let s = canvas.state
        let ctm = effectiveCTM ?? canvas.effectiveTextCTM()
        guard ctm == .identity, !s.clipped, !s.hasClipRect, s.textAlign == 0, s.textBaseline == 0,
              s.fontFamily == "Menlo, monospace", s.fontSize == 10, s.fontWeight == 700,
              !s.fontItalic, !s.tabularNums, s.letterSpacing == 0, maxWidth == -1,
              s.composite == .sourceOver,
              x >= 0, x < Double(canvas.width), x.rounded(.down) == x,
              y >= 0, y < Double(canvas.height), canvas.height <= 4096,
              (1...16).contains(text.utf8.prefix(17).count) else { return nil }
        for byte in text.utf8 {
            switch byte {
            case 32, 40, 41, 48...57, 104, 108, 115: break   // space, parentheses, digits, h, l, s
            default: return nil
            }
        }
        let phase = y - y.rounded(.down)
        // Leave room for CoreGraphics' device-coordinate conversion next to a row boundary.
        let margin = 1.0 / 256
        guard phase == 0 || (margin...(1 - margin)).contains(phase) else { return nil }
        row = Int(y.rounded(.up))
    }

    /// Check the rasterizer's baseline behavior before applying it on this device.
    static func calibrate() -> (passed: Bool, draws: Int) {
        let canvas = CouchBitmapCanvas(id: -1)
        let width = 128, height = 48
        canvas.resize(w: width, h: height)
        guard let context = canvas.ctx, let bytes = canvas.bytes else { return (false, 0) }
        canvas.state.fontFamily = "Menlo, monospace"
        canvas.state.fontSize = 10
        canvas.state.fontWeight = 700
        let text = "hsl(0123456789)"
        let line = CouchCanvasEngine.makeTextLine(text, state: canvas.state, isStroke: false)
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun], runs.count == 1,
              let font = CouchBitmapCanvas.ctFont(in: runs[0]),
              CTFontCopyPostScriptName(font) as String == "Menlo-Bold" else { return (false, 0) }
        var draws = 0
        func pixels(at y: Double) -> [UInt8] {
            memset(bytes, 0, width * height * 4)
            canvas.applyStateToContext(context)
            canvas.drawText(text, x: 8, y: y, maxWidth: -1, isStroke: false)
            draws += 1
            return Array(UnsafeBufferPointer(start: bytes, count: width * height * 4))
        }
        for alpha in [255, 128, 191] {
            canvas.state.fillA = alpha
            let reference = pixels(at: 19)
            guard reference.contains(where: { $0 != 0 }) else { return (false, draws) }
            for offset in [1.0 / 256, 0.1875, 0.5, 0.8125, 255.0 / 256, 1.0] {
                let shifted = pixels(at: 19 + offset)
                let stride = width * 4
                guard shifted.prefix(stride).allSatisfy({ $0 == 0 }),
                      shifted.dropFirst(stride).elementsEqual(reference.dropLast(stride)) else {
                    return (false, draws)
                }
            }
        }
        return (true, draws)
    }

    func relocate(_ mask: MetalTextMask, from old: Self, width: Int, height: Int) -> MetalTextMask? {
        guard mask.isComplete else { return nil }
        let y = mask.y + row - old.row
        guard mask.x >= 0, mask.width > 0, mask.height > 0, mask.x + mask.width <= width,
              mask.y > 0, mask.y + mask.height < height, y > 0, y + mask.height < height else { return nil }
        var paint = mask.paint
        paint.origin.y = UInt32(y)
        return MetalTextMask(x: mask.x, y: y, width: mask.width, height: mask.height, texels: mask.texels,
                             paint: paint, draws: 0, overlapPixels: mask.overlapPixels,
                             isComplete: mask.isComplete, cacheIdentity: mask.cacheIdentity)
    }
}

/// Integer-delta 2D relocation anchor for unclipped identity-CTM text with identical subpixel phase.
struct MetalTextIntegerAnchor: Equatable {
    let x: Int
    let y: Int

    init?(x: Double, y: Double, canvas: CouchBitmapCanvas, effectiveCTM: CGAffineTransform? = nil) {
        let s = canvas.state
        let ctm = effectiveCTM ?? canvas.effectiveTextCTM()
        guard ctm == .identity, !s.clipped, !s.hasClipRect,
              x.isFinite, y.isFinite, abs(x) <= 65_536, abs(y) <= 65_536 else { return nil }
        self.x = Int(floor(x))
        self.y = Int(floor(y))
    }

    func relocate(_ mask: MetalTextMask, from old: Self, width: Int, height: Int) -> MetalTextMask? {
        guard mask.isComplete else { return nil }
        let dx = x - old.x
        let dy = y - old.y
        let nx = mask.x + dx
        let ny = mask.y + dy
        guard nx >= 0, ny >= 0, mask.width > 0, mask.height > 0,
              nx + mask.width <= width, ny + mask.height <= height else { return nil }
        if dx == 0 && dy == 0 { return mask }
        var paint = mask.paint
        paint.origin = SIMD2(UInt32(nx), UInt32(ny))
        return MetalTextMask(x: nx, y: ny, width: mask.width, height: mask.height, texels: mask.texels,
                             paint: paint, draws: 0, overlapPixels: mask.overlapPixels,
                             isComplete: mask.isComplete, cacheIdentity: mask.cacheIdentity)
    }
}

/// Session-local, destination-independent masks. Only draws admitted by the text guards enter the cache.
struct MetalTextReuse {
    struct Stats: Equatable {
        var hits = 0
        var misses = 0
        var evictions = 0
    }

    struct Key: Hashable {
        let text, family: Data
        let placement: [UInt64]
        let style: [Int]
        let clip: [Int]?
        let italic, tabularNums, partialOverlap, relocatesVertically, relocates2D, isStroke: Bool

        init?(
            _ text: String, x: Double, y: Double, maxWidth: Double,
            canvas: CouchBitmapCanvas, partialOverlap: Bool,
            relocatesVertically: Bool = false,
            relocates2D: Bool = false,
            isStroke: Bool = false,
            effectiveCTM: CGAffineTransform? = nil
        ) {
            let s = canvas.state
            guard text.utf8.prefix(513).count <= 512, s.fontFamily.utf8.prefix(513).count <= 512 else { return nil }
            guard !isStroke || s.lineDash.count <= 64 else { return nil }
            self.text = Data(text.utf8)
            family = Data(s.fontFamily.utf8)
            let t = effectiveCTM ?? canvas.effectiveTextCTM()
            let keyX = relocates2D ? ((x - floor(x)) + 0.0) : x
            let keyY = relocatesVertically ? 0.0 : (relocates2D ? ((y - floor(y)) + 0.0) : y)
            var floats: [Double] = [
                keyX, keyY, maxWidth,
                Double(t.a), Double(t.b), Double(t.c), Double(t.d), Double(t.tx), Double(t.ty),
                CouchBitmapCanvas.clampedFontSize(s.fontSize),
                CouchBitmapCanvas.clampedLetterSpacing(s.letterSpacing),
                s.alpha,
            ]
            var ints: [Int] = [
                relocates2D ? 0 : canvas.width,
                relocates2D ? 0 : canvas.height,
                isStroke ? s.strokeR : s.fillR,
                isStroke ? s.strokeG : s.fillG,
                isStroke ? s.strokeB : s.fillB,
                isStroke ? s.strokeA : s.fillA,
                s.fontWeight, s.textAlign, s.textBaseline, s.composite.rawValue,
            ]
            if isStroke {
                floats.append(CouchBitmapCanvas.clampedLineWidth(s.lineWidth))
                floats.append(CouchBitmapCanvas.clampedMiterLimit(s.miterLimit))
                floats.append(s.lineDashOffset)
                for dash in s.lineDash { floats.append(Double(dash)) }
                ints.append(Int(s.lineCap.rawValue))
                ints.append(Int(s.lineJoin.rawValue))
                ints.append(s.lineDash.count)
            }
            guard floats.allSatisfy(\.isFinite) else { return nil }
            placement = floats.map(\.bitPattern)
            style = ints
            clip = s.hasClipRect ? [s.clipX0, s.clipY0, s.clipX1, s.clipY1] : nil
            italic = s.fontItalic
            tabularNums = s.tabularNums
            self.partialOverlap = partialOverlap
            self.relocatesVertically = relocatesVertically
            self.relocates2D = relocates2D
            self.isStroke = isStroke
        }
    }

    static let byteLimit = 4 * 1024 * 1024
    static let entryLimit = 128

    let byteLimit: Int
    let entryLimit: Int

    private struct Entry {
        let mask: MetalTextMask
        let anchor: MetalTextVerticalAnchor?
        let anchor2D: MetalTextIntegerAnchor?
        var order: UInt64
    }

    private var masks: [Key: Entry] = [:]
    private var order: UInt64 = 0
    private(set) var bytes = 0
    private(set) var stats = Stats()
    var count: Int { masks.count }

    init(byteLimit: Int = Self.byteLimit, entryLimit: Int = Self.entryLimit) {
        self.byteLimit = max(0, byteLimit)
        self.entryLimit = max(1, entryLimit)
    }

    subscript(key: Key) -> MetalTextMask? { masks[key]?.mask }

    mutating func lookup(
        _ key: Key,
        anchor: MetalTextVerticalAnchor?,
        anchor2D: MetalTextIntegerAnchor? = nil,
        width: Int,
        height: Int,
        clipRect: (x0: Int, y0: Int, x1: Int, y1: Int)? = nil,
        refresh: Bool = true
    ) -> MetalTextMask? {
        guard let entry = masks[key] else {
            stats.misses += 1
            return nil
        }
        let mask: MetalTextMask
        if let anchor {
            guard let previous = entry.anchor,
                  let moved = anchor.relocate(entry.mask, from: previous, width: width, height: height) else {
                stats.misses += 1
                return nil
            }
            mask = moved
        } else if let anchor2D {
            guard let previous = entry.anchor2D,
                  let moved = anchor2D.relocate(entry.mask, from: previous, width: width, height: height) else {
                stats.misses += 1
                return nil
            }
            mask = moved
        } else {
            mask = entry.mask
        }
        let minX = max(0, clipRect?.x0 ?? 0)
        let minY = max(0, clipRect?.y0 ?? 0)
        let maxX = min(width, clipRect?.x1 ?? width)
        let maxY = min(height, clipRect?.y1 ?? height)
        guard mask.width > 0, mask.height > 0,
              mask.x >= minX, mask.y >= minY,
              mask.x + mask.width <= maxX, mask.y + mask.height <= maxY else {
            stats.misses += 1
            return nil
        }
        if refresh {
            order &+= 1
            masks[key]?.order = order
        }
        stats.hits += 1
        return mask
    }

    @discardableResult
    mutating func insert(
        _ mask: MetalTextMask,
        for key: Key,
        anchor: MetalTextVerticalAnchor? = nil,
        anchor2D: MetalTextIntegerAnchor? = nil
    ) -> MetalTextMask {
        var stored = mask
        if stored.cacheIdentity == nil {
            stored.cacheIdentity = MetalTextMask.CacheIdentity()
        }
        guard masks[key] == nil, stored.texels.count <= byteLimit else { return stored }
        while masks.count >= entryLimit || bytes + stored.texels.count > byteLimit {
            guard let oldest = masks.min(by: { $0.value.order < $1.value.order }) else { break }
            masks.removeValue(forKey: oldest.key)
            bytes -= oldest.value.mask.texels.count
            stats.evictions += 1
        }
        guard masks.count < entryLimit, bytes + stored.texels.count <= byteLimit else { return stored }
        order &+= 1
        masks[key] = Entry(mask: stored, anchor: anchor, anchor2D: anchor2D, order: order)
        bytes += stored.texels.count
        return stored
    }
}
