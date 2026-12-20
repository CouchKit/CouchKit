import CoreGraphics
import CoreText
import Foundation

/// Destination-independent coverage for one fillText, blended on the GPU with the integer arithmetic CoreGraphics
/// uses for smoothed text. CoreGraphics never reads the destination here: it draws only on clear scratch bitmaps.
///
/// Texel layout (RGBA8Uint): R run coverage for the paint's own smoothing regime, G and B the coverage of the first
/// and second glyph on a pixel two glyphs cover, A 1 when those two glyphs composite sequentially.
struct MetalTextMask {
    struct Paint: Equatable {
        var pp = SIMD4<UInt32>(), p8 = SIMD4<UInt32>()
        var pa8: UInt32 = 0, opaque: UInt32 = 0
        var origin = SIMD2<UInt32>()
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

    // MARK: Reference arithmetic (the shader repeats this exactly)

    /// Paint alpha 1 rounds through a 16-bit reciprocal. Anything else is integer source-over with rounding.
    static func blend(_ d: SIMD4<UInt32>, _ c: UInt32, _ p: Paint) -> SIMD4<UInt32> {
        var o = SIMD4<UInt32>()
        for i in 0..<4 {
            if p.opaque != 0 {
                let x = (i == 3 ? 255 : p.p8[i]) * c, y = d[i] * (255 - c)
                o[i] = (x + y + (x >> 8) + (y >> 8) + 2) >> 8
            } else {
                let sa = (c * p.pa8 + 127) / 255
                o[i] = min((p.pp[i] * c + 127) / 255 + (d[i] * (255 - sa) + 127) / 255, 255)
            }
        }
        return o
    }

    static func paint(_ s: CouchBitmapCanvas.GState, fillA: Int? = nil, alpha: Double? = nil) -> Paint {
        let a = Double(fillA ?? s.fillA) / 255 * (alpha ?? s.alpha)
        func ch(_ v: Int) -> UInt32 { UInt32((Double(v) / 255 * a * 255).rounded()) }
        let pa8 = UInt32((a * 255).rounded())
        return Paint(pp: SIMD4(ch(s.fillR), ch(s.fillG), ch(s.fillB), pa8), p8: SIMD4(UInt32(s.fillR), UInt32(s.fillG), UInt32(s.fillB), 255),
                     pa8: pa8, opaque: a == 1 ? 1 : 0)
    }

    static func pixel(_ bytes: [UInt8], _ i: Int) -> SIMD4<UInt32> {
        SIMD4(UInt32(bytes[i * 4]), UInt32(bytes[i * 4 + 1]), UInt32(bytes[i * 4 + 2]), UInt32(bytes[i * 4 + 3]))
    }

    enum Outcome {
        case mask(MetalTextMask)
        case rejected(CanvasMetalDiscovery.Rejection, draws: Int)
    }
}

extension CouchBitmapCanvas {
    private struct TextLayout {
        let line: CTLine
        let placement: CGAffineTransform
        let squeeze: CGFloat
        let device: CGRect
    }

    // Mirrors drawText's measurement and placement, so a mask lands where the stock draw would put its ink.
    private func textLayout(_ text: String, _ x: Double, _ y: Double, _ maxWidth: Double, _ st: GState) -> TextLayout? {
        let line = CouchCanvasEngine.makeTextLine(text, state: st, isStroke: false)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let squeeze: CGFloat = (maxWidth > 0 && Double(width) > maxWidth) ? CGFloat(maxWidth) / width : 1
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
        let pad = CGFloat(Self.clampedFontSize(st.fontSize)) * 0.5 + 2
        let device = box.applying(placement).insetBy(dx: -pad, dy: -pad).applying(st.ctm)
        guard device.minX.isFinite, device.minY.isFinite, device.maxX.isFinite, device.maxY.isFinite else { return nil }
        return TextLayout(line: line, placement: placement, squeeze: squeeze, device: device)
    }

    /// Builds the mask for `fillText`, or says which guard stopped it. Guards stop a label rather than risk a
    /// one-level difference: squeezed or transformed text, colour glyphs, unresolved overlaps, oversized work, and any
    /// pixel where the shader arithmetic disagrees with CoreGraphics on a clear canvas for the label's own paint.
    func textMask(_ text: String, x: Double, y: Double, maxWidth: Double, allowPartialOverlap: Bool = false) -> MetalTextMask.Outcome {
        guard MetalTextCalibration.passes else { return .rejected(.textCalibration, draws: 0) }
        return buildTextMask(text, x: x, y: y, maxWidth: maxWidth, allowPartialOverlap: allowPartialOverlap)
    }

    func buildTextMask(_ text: String, x: Double, y: Double, maxWidth: Double, allowPartialOverlap: Bool = false) -> MetalTextMask.Outcome {
        typealias Limit = MetalTextMask.Limit
        let s = state
        guard !text.isEmpty, x.isFinite, y.isFinite else { return .rejected(.textInk, draws: 0) }
        guard s.ctm.a == 1, s.ctm.d == 1, s.ctm.b == 0, s.ctm.c == 0 else { return .rejected(.transform, draws: 0) }
        guard s.fillA > 0, s.alpha > 0 else { return .rejected(.textInk, draws: 0) }
        guard let layout = textLayout(text, x, y, maxWidth, s), layout.squeeze == 1 else { return .rejected(.textSqueeze, draws: 0) }

        var region = layout.device.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        if s.hasClipRect {
            region = region.intersection(CGRect(x: s.clipX0, y: s.clipY0, width: max(0, s.clipX1 - s.clipX0),
                                                height: max(0, s.clipY1 - s.clipY0)))
        }
        guard !region.isNull, !region.isEmpty else { return .rejected(.textInk, draws: 0) }
        let ox = Int(region.minX), oy = Int(region.minY), w = Int(region.width), h = Int(region.height)
        guard w <= Limit.maxSide, h <= Limit.maxSide, w * h <= Limit.maxArea else { return .rejected(.textWork, draws: 0) }

        // Runs, glyphs and their padded device boxes. Colour glyphs have no scalar coverage.
        struct Glyph { let run: Int, index: Int, box: CGRect }
        var glyphs: [Glyph] = []
        for (runIndex, run) in (CTLineGetGlyphRuns(layout.line) as! [CTRun]).enumerated() {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            let attrs = CTRunGetAttributes(run) as NSDictionary
            guard let object = attrs[kCTFontAttributeName as String] else { return .rejected(.textGlyphs, draws: 0) }
            let font = object as! CTFont
            guard !CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) else { return .rejected(.textGlyphs, draws: 0) }
            var ids = [CGGlyph](repeating: 0, count: count), at = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(), &ids)
            CTRunGetPositions(run, CFRange(), &at)
            var rects = [CGRect](repeating: .zero, count: count)
            CTFontGetBoundingRectsForGlyphs(font, .horizontal, ids, &rects, count)
            for i in 0..<count {
                let r = rects[i].offsetBy(dx: at[i].x, dy: at[i].y).applying(layout.placement).insetBy(dx: -3, dy: -3)
                glyphs.append(Glyph(run: runIndex, index: i, box: r.applying(s.ctm).offsetBy(dx: CGFloat(-ox), dy: CGFloat(-oy))))
            }
        }
        guard !glyphs.isEmpty, glyphs.count <= Limit.maxGlyphs else { return .rejected(.textGlyphs, draws: 0) }
        var overlapping = Set<Int>()
        for i in glyphs.indices where i + 1 < glyphs.count {
            for j in (i + 1)..<glyphs.count where glyphs[i].box.intersects(glyphs[j].box) {
                overlapping.insert(i)
                overlapping.insert(j)
            }
        }

        let scratch = CouchBitmapCanvas(id: -1)
        scratch.resize(w: w, h: h)
        guard let c = scratch.ctx, let bytes = scratch.bytes else { return .rejected(.textWork, draws: 0) }
        var draws = 0
        let shift = CGAffineTransform(translationX: CGFloat(-ox), y: CGFloat(-oy))
        func layer(fillA: Int, alpha: Double, glyph: Glyph? = nil) -> [UInt8] {
            var st = s
            st.fillA = fillA
            st.alpha = alpha
            st.setCtm(s.ctm.concatenating(shift))
            let line = CouchCanvasEngine.makeTextLine(text, state: st, isStroke: false)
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
            c.setTextDrawingMode(.fill)
            if let glyph {
                let runs = CTLineGetGlyphRuns(line) as! [CTRun]
                CTRunDraw(runs[glyph.run], c, CFRange(location: glyph.index, length: 1))
            } else {
                CTLineDraw(line, c)
            }
            c.restoreGState()
            draws += 1
            return Array(UnsafeBufferPointer(start: bytes, count: w * h * 4))
        }

        let opaque = layer(fillA: 255, alpha: 1)
        var layers: [(MetalTextMask.Paint, [UInt8])] = [(MetalTextMask.paint(s, fillA: 255, alpha: 1), opaque)]
        let half = layer(fillA: 128, alpha: 1)
        layers.append((MetalTextMask.paint(s, fillA: 128, alpha: 1), half))
        let real = MetalTextMask.paint(s)
        if !(s.fillA == 255 && s.alpha == 1) && !(s.fillA == 128 && s.alpha == 1) { layers.append((real, layer(fillA: s.fillA, alpha: s.alpha))) }

        // Ink on an edge that is not a canvas or clip edge means the padded box cut the glyphs.
        let sealed = (x0: ox > 0 && !(s.hasClipRect && ox == s.clipX0), x1: ox + w < width && !(s.hasClipRect && ox + w == s.clipX1),
                      y0: oy > 0 && !(s.hasClipRect && oy == s.clipY0), y1: oy + h < height && !(s.hasClipRect && oy + h == s.clipY1))
        for px in 0..<(w * h) where opaque[px * 4 + 3] != 0 {
            let cx = px % w, cy = px / w
            if (sealed.x0 && cx == 0) || (sealed.x1 && cx == w - 1) || (sealed.y0 && cy == 0) || (sealed.y1 && cy == h - 1) {
                return .rejected(.textInk, draws: draws)
            }
        }

        // Two glyphs per pixel at most. The first two coverages are kept for the pixels where they meet.
        var seen = [UInt8](repeating: 0, count: w * h), first = seen, second = seen
        for i in overlapping.sorted() {
            let cover = layer(fillA: 255, alpha: 1, glyph: glyphs[i])
            for px in 0..<(w * h) where cover[px * 4 + 3] != 0 {
                if seen[px] == 0 { first[px] = cover[px * 4 + 3] } else if seen[px] == 1 { second[px] = cover[px * 4 + 3] }
                seen[px] = min(seen[px] + 1, 3)
            }
        }

        var texels = [UInt8](repeating: 0, count: w * h * 4)
        var overlap = 0
        let zero = SIMD4<UInt32>()
        for px in 0..<(w * h) {
            let c8 = opaque[px * 4 + 3]
            if c8 == 0 {
                guard layers.allSatisfy({ $0.1[px * 4..<px * 4 + 4].allSatisfy { $0 == 0 } }) else { return .rejected(.textVerify, draws: draws) }
                continue
            }
            texels[px * 4] = c8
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
                MetalTextMask.blend(MetalTextMask.blend(zero, g, p), b, p) == MetalTextMask.pixel(drawn, px) }
            let maxOK = UInt32(c8) == max(g, b) && layers.allSatisfy { p, drawn in
                MetalTextMask.blend(zero, max(g, b), p) == MetalTextMask.pixel(drawn, px) }
            guard seqOK || maxOK else { return .rejected(.textOverlapUnresolved, draws: draws) }
            guard seqOK != maxOK else { return .rejected(.textOverlapAmbiguous, draws: draws) }
            if real.opaque == 0 && min(first[px], second[px]) < Limit.minOverlapCoverage
                && !MetalTextMask.allowsLowCoverageOverlap(first[px], second[px], sequential: seqOK, enabled: allowPartialOverlap) {
                return .rejected(.textOverlapEdge, draws: draws)
            }
            if seqOK { texels[px * 4 + 1] = first[px]; texels[px * 4 + 2] = second[px]; texels[px * 4 + 3] = 1 }
        }
        var paint = real
        paint.origin = SIMD2(UInt32(ox), UInt32(oy))
        return .mask(MetalTextMask(x: ox, y: oy, width: w, height: h, texels: texels, paint: paint, draws: draws, overlapPixels: overlap))
    }
}

/// One known-answer check per process: the mask arithmetic must reproduce stock CoreGraphics text on this system
/// for opaque, translucent and global-alpha paints over clear, opaque and translucent backdrops. Failure disables
/// every text mask, which covers font smoothing being unavailable or behaving differently.
enum MetalTextCalibration {
    static let passes: Bool = {
        let paints: [(Int, Int, Int, Int, Double)] = [
            (255, 255, 255, 255, 1), (20, 30, 40, 255, 1), (221, 121, 53, 255, 1), (221, 121, 53, 128, 1),
            (90, 200, 250, 255, 0.63), (147, 84, 56, 181, 0.63), (255, 255, 255, 31, 1),
        ]
        let backdrops: [(Int, Int, Int, Int)?] = [nil, (32, 64, 96, 255), (200, 40, 90, 150)]
        let w = 160, h = 48
        var built = 0, total = 0
        for (pi, p) in paints.enumerated() {
            for (bi, b) in backdrops.enumerated() {
                total += 1
                let canvas = CouchBitmapCanvas(id: -2)
                canvas.resize(w: w, h: h)
                guard let c = canvas.ctx, let bytes = canvas.bytes else { return false }
                if let b {
                    c.setFillColor(red: CGFloat(b.0) / 255, green: CGFloat(b.1) / 255, blue: CGFloat(b.2) / 255, alpha: CGFloat(b.3) / 255)
                    c.fill(CGRect(x: 0, y: 0, width: w, height: h))
                }
                var expected = Array(UnsafeBufferPointer(start: bytes, count: w * h * 4))
                canvas.state.fillR = p.0; canvas.state.fillG = p.1; canvas.state.fillB = p.2; canvas.state.fillA = p.3
                canvas.state.alpha = p.4
                canvas.state.fontSize = 17 + Double(pi)
                canvas.applyStateToContext(c)
                let (x, y) = (3.37 + Double(bi), 24.45), string = "Gallery Qy fi AV 09 ffl"
                let outcome = canvas.buildTextMask(string, x: x, y: y, maxWidth: -1)
                canvas.drawText(string, x: x, y: y, maxWidth: -1, isStroke: false)
                guard case .mask(let m) = outcome else { continue }
                built += 1
                for row in 0..<m.height {
                    for col in 0..<m.width {
                        let t = row * m.width + col, i = (m.y + row) * w + m.x + col
                        let c8 = UInt32(m.texels[t * 4])
                        guard c8 != 0 else { continue }
                        var d = MetalTextMask.pixel(expected, i)
                        if m.texels[t * 4 + 3] == 1 {
                            d = MetalTextMask.blend(MetalTextMask.blend(d, UInt32(m.texels[t * 4 + 1]), m.paint), UInt32(m.texels[t * 4 + 2]), m.paint)
                        } else {
                            d = MetalTextMask.blend(d, c8, m.paint)
                        }
                        for k in 0..<4 { expected[i * 4 + k] = UInt8(d[k]) }
                    }
                }
                if expected != Array(UnsafeBufferPointer(start: bytes, count: w * h * 4)) { return false }
            }
        }
        return built * 2 > total
    }()
}

/// Device-space baseline for the small upright Menlo labels used by the animated Gallery swatches.
struct MetalTextVerticalAnchor {
    let row: Int

    init?(_ text: String, x: Double, y: Double, maxWidth: Double, canvas: CouchBitmapCanvas) {
        let s = canvas.state
        guard s.ctm == .identity, !s.clipped, !s.hasClipRect, s.textAlign == 0, s.textBaseline == 0,
              s.fontFamily == "Menlo, monospace", s.fontSize == 10, s.fontWeight == 700,
              !s.fontItalic, !s.tabularNums, s.letterSpacing == 0, maxWidth == -1,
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
              let font = (CTRunGetAttributes(runs[0]) as NSDictionary)[kCTFontAttributeName as String],
              CTFontCopyPostScriptName(font as! CTFont) as String == "Menlo-Bold" else { return (false, 0) }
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

    func relocate(_ mask: MetalTextMask, from old: Self, height: Int) -> MetalTextMask? {
        let y = mask.y + row - old.row
        guard mask.y > 0, mask.y + mask.height < height, y > 0, y + mask.height < height else { return nil }
        var paint = mask.paint
        paint.origin.y = UInt32(y)
        return MetalTextMask(x: mask.x, y: y, width: mask.width, height: mask.height, texels: mask.texels,
                             paint: paint, draws: 0, overlapPixels: mask.overlapPixels)
    }
}

/// Session-local, destination-independent masks. Only draws admitted by the text guards enter the cache.
struct MetalTextReuse {
    struct Key: Hashable {
        let text, family: Data
        let placement: [UInt64]
        let style: [Int]
        let clip: [Int]?
        let italic, tabularNums, partialOverlap, relocatesVertically: Bool

        init?(_ text: String, x: Double, y: Double, maxWidth: Double, canvas: CouchBitmapCanvas, partialOverlap: Bool,
              relocatesVertically: Bool = false) {
            let s = canvas.state
            guard text.utf8.prefix(513).count <= 512, s.fontFamily.utf8.prefix(513).count <= 512 else { return nil }
            self.text = Data(text.utf8)
            family = Data(s.fontFamily.utf8)
            let t = s.ctm
            placement = [x, relocatesVertically ? 0 : y, maxWidth, Double(t.a), Double(t.b), Double(t.c), Double(t.d),
                         Double(t.tx), Double(t.ty), CouchBitmapCanvas.clampedFontSize(s.fontSize),
                         CouchBitmapCanvas.clampedLetterSpacing(s.letterSpacing), s.alpha].map(\.bitPattern)
            style = [canvas.width, canvas.height, s.fillR, s.fillG, s.fillB, s.fillA,
                     s.fontWeight, s.textAlign, s.textBaseline]
            clip = s.hasClipRect ? [s.clipX0, s.clipY0, s.clipX1, s.clipY1] : nil
            italic = s.fontItalic
            tabularNums = s.tabularNums
            self.partialOverlap = partialOverlap
            self.relocatesVertically = relocatesVertically
        }
    }

    static let byteLimit = 4 * 1024 * 1024
    static let entryLimit = 128
    private struct Entry {
        let mask: MetalTextMask
        let anchor: MetalTextVerticalAnchor?
        var order: UInt64
    }

    private var masks: [Key: Entry] = [:]
    private var order: UInt64 = 0
    private(set) var bytes = 0

    subscript(key: Key) -> MetalTextMask? { masks[key]?.mask }

    mutating func lookup(_ key: Key, anchor: MetalTextVerticalAnchor?, height: Int, refresh: Bool) -> MetalTextMask? {
        guard let entry = masks[key] else { return nil }
        let mask: MetalTextMask
        if let anchor, let previous = entry.anchor {
            guard let moved = anchor.relocate(entry.mask, from: previous, height: height) else { return nil }
            mask = moved
        } else {
            mask = entry.mask
        }
        if refresh {
            order &+= 1
            masks[key]?.order = order
        }
        return mask
    }

    mutating func insert(_ mask: MetalTextMask, for key: Key, anchor: MetalTextVerticalAnchor? = nil) {
        guard masks[key] == nil, mask.texels.count <= Self.byteLimit else { return }
        while masks.count >= Self.entryLimit || bytes + mask.texels.count > Self.byteLimit {
            let oldest = masks.min { $0.value.order < $1.value.order }!
            masks.removeValue(forKey: oldest.key)
            bytes -= oldest.value.mask.texels.count
        }
        order &+= 1
        masks[key] = Entry(mask: mask, anchor: anchor, order: order)
        bytes += mask.texels.count
    }
}
