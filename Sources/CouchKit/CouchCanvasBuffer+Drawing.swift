import Foundation
import CoreGraphics
import CoreText

// MARK: - Painting, Paths, Rects & Text Drawing

extension CouchBitmapCanvas {
    // Runs `body` either directly or inside a transparency layer. A layer is needed for Canvas2D "unbounded"
    // composite operations and for shadows of clip-based paints (gradients / patterns / clipped text), so the
    // shadow and blend mode apply to the composited shape rather than the clip. Inside a layer CoreGraphics
    // resets alpha, blend mode, and shadow; they are applied once when the layer is composited.
    @inline(__always)
    func withComposite(_ c: CGContext, layerForShadow: Bool, _ body: (CGContext) -> Void) {
        if state.composite.isUnbounded || (layerForShadow && state.shadowActive) {
            c.beginTransparencyLayer(auxiliaryInfo: nil)
            c.saveGState()
            body(c)
            c.restoreGState()
            c.endTransparencyLayer()
        } else {
            body(c)
        }
    }

    // Paints `paint` across the current clip.
    func drawPaint(_ paint: CanvasPaint, in c: CGContext) {
        let extend: CGGradientDrawingOptions = [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        switch paint {
        case let .linear(gradient, start, end):
            guard Self.isCGCoord(Double(start.x)), Self.isCGCoord(Double(start.y)),
                  Self.isCGCoord(Double(end.x)), Self.isCGCoord(Double(end.y)),
                  start != end else { return }
            c.drawLinearGradient(gradient, start: start, end: end, options: extend)
        case let .radial(gradient, startCenter, startRadius, endCenter, endRadius):
            guard Self.isCGCoord(Double(startCenter.x)), Self.isCGCoord(Double(startCenter.y)),
                  Self.isCGCoord(Double(endCenter.x)), Self.isCGCoord(Double(endCenter.y)),
                  Self.isCGCoord(Double(startRadius)), Self.isCGCoord(Double(endRadius)),
                  startRadius >= 0, endRadius >= 0,
                  !(startCenter == endCenter && startRadius == endRadius) else { return }
            c.drawRadialGradient(gradient, startCenter: startCenter, startRadius: startRadius,
                                 endCenter: endCenter, endRadius: endRadius, options: extend)
        case let .pattern(pattern):
            let w = CGFloat(pattern.image.width), h = CGFloat(pattern.image.height)
            guard w > 0, h > 0, Self.isCGTransformSafe(pattern.transform) else { return }
            c.saveGState()
            c.interpolationQuality = state.smooth ? .low : .none
            // Pattern-local transform (CanvasPattern.setTransform) is concatenated with the context CTM in user
            // space, before the y-flip that maps image rows into our top-down coordinate system. A non-identity
            // transform also invalidates the repeat-axis clip (which depends on an axis-aligned frame), so only
            // apply that clip for the identity-transform fast path.
            let hasLocalTransform = !pattern.transform.isIdentity
            if hasLocalTransform { c.concatenate(pattern.transform) }
            if !hasLocalTransform {
                let bounds = c.boundingBoxOfClipPath
                switch pattern.repetition {
                case .repeatX: c.clip(to: CGRect(x: bounds.minX, y: 0, width: bounds.width, height: h))
                case .repeatY: c.clip(to: CGRect(x: 0, y: bounds.minY, width: w, height: bounds.height))
                case .noRepeat: c.clip(to: CGRect(x: 0, y: 0, width: w, height: h))
                case .repeatBoth: break
                }
            } else if pattern.repetition == .noRepeat {
                c.clip(to: CGRect(x: 0, y: 0, width: w, height: h))
            }
            // Local flip so image rows draw top-down in our y-down user space; tile phase stays at (0, 0).
            c.translateBy(x: 0, y: h)
            c.scaleBy(x: 1, y: -1)
            let tile = CGRect(x: 0, y: 0, width: w, height: h)
            if pattern.repetition == .noRepeat {
                c.draw(pattern.image, in: tile)
            } else {
                c.draw(pattern.image, in: tile, byTiling: true)
            }
            c.restoreGState()
        }
    }

    // Fills the current path, which CoreGraphics consumes; callers restore it when Canvas semantics require.
    private func paintFillConsumingPath(_ c: CGContext, rule: CGPathFillRule) {
        if let paint = state.fillPaint {
            withComposite(c, layerForShadow: true) { c in
                c.clip(using: rule)
                drawPaint(paint, in: c)
            }
        } else {
            withComposite(c, layerForShadow: false) { c in c.fillPath(using: rule) }
        }
    }

    private func paintStrokeConsumingPath(_ c: CGContext) {
        if let paint = state.strokePaint {
            withComposite(c, layerForShadow: true) { c in
                withBoundedDash(c) { c.replacePathWithStrokedPath() }
                if c.isPathEmpty { return }
                c.clip()
                drawPaint(paint, in: c)
            }
        } else {
            withComposite(c, layerForShadow: false) { c in withBoundedDash(c) { c.strokePath() } }
        }
    }

    // Layered bodies run inside save/restore; unlayered paint bodies need their own scope for the clip.
    private func scopedPaint(_ c: CGContext, _ body: () -> Void) {
        c.saveGState()
        body()
        c.restoreGState()
    }

    @inline(__always)
    private func restorePath(_ c: CGContext, _ saved: CGPath?) {
        c.beginPath()
        if let p = saved { c.addPath(p) }
    }

    // MARK: Filtered-draw geometry helpers (used by the filter pipeline extension)

    // Device-space (top-left pixel) bounds of a user-space rect under the current transform.
    @inline(__always)
    func deviceBounds(_ rect: CGRect, outset: CGFloat) -> CGRect {
        return rect.standardized.insetBy(dx: -outset, dy: -outset).applying(state.ctm)
    }

    // How far a stroke can reach past its path: half the line width, scaled up for miter joins and square caps.
    var strokeOutset: CGFloat {
        let reach = state.lineJoin == .miter ? max(1.5, Self.clampedMiterLimit(state.miterLimit)) : 1.5
        return CGFloat(Self.clampedLineWidth(state.lineWidth) * 0.5 * reach) + 1
    }

    // MARK: Path & Rect Drawing

    func fillCurrentPath(rule: CGPathFillRule) {
        guard let c = ctx, state.canUseCGTransform, !c.isPathEmpty else { return }
        if let filter = state.filter {
            drawFiltered(filter, bounds: deviceBounds(c.boundingBoxOfPath, outset: 1)) { fillCurrentPath(rule: rule) }
            return
        }
        syncCGPaintIfNeeded()
        ensureBackSynced()
        let saved = c.path
        let touched = deviceBounds(c.boundingBoxOfPath, outset: 1)
        if state.fillPaint == nil && !state.composite.isUnbounded {
            c.fillPath(using: rule)
        } else {
            scopedPaint(c) { paintFillConsumingPath(c, rule: rule) }
        }
        restorePath(c, saved)
        markDirty(device: touched)
    }

    func strokeCurrentPath() {
        guard let c = ctx, state.canUseCGTransform, !c.isPathEmpty else { return }
        if let filter = state.filter {
            drawFiltered(filter, bounds: deviceBounds(c.boundingBoxOfPath, outset: strokeOutset)) { strokeCurrentPath() }
            return
        }
        syncCGPaintIfNeeded()
        ensureBackSynced()
        let saved = c.path
        let touched = deviceBounds(saved?.boundingBox ?? c.boundingBoxOfPath, outset: strokeOutset)
        if state.strokePaint == nil && !state.composite.isUnbounded {
            withBoundedDash(c, path: saved) { c.strokePath() }
        } else {
            scopedPaint(c) { paintStrokeConsumingPath(c) }
        }
        restorePath(c, saved)
        markDirty(device: touched)
    }

    func fillRectSlow(x: Double, y: Double, w: Double, h: Double) {
        guard let c = ctx, state.canUseCGTransform, w != 0, h != 0,
              let rect = clippedCGRect(x: x, y: y, w: w, h: h, includeEffects: true) else { return }
        if let filter = state.filter {
            drawFiltered(filter, bounds: deviceBounds(rect, outset: 1)) {
                fillRectSlow(x: Double(rect.origin.x), y: Double(rect.origin.y),
                             w: Double(rect.width), h: Double(rect.height))
            }
            return
        }
        syncCGPaintIfNeeded()
        ensureBackSynced()
        let saved = c.isPathEmpty ? nil : c.path
        if state.fillPaint == nil && !state.composite.isUnbounded {
            c.fill(rect)
        } else {
            c.beginPath()
            c.addRect(rect)
            scopedPaint(c) { paintFillConsumingPath(c, rule: .winding) }
        }
        restorePath(c, saved)
        markDirty(device: deviceBounds(rect, outset: 1))
    }

    func strokeRect(x: Double, y: Double, w: Double, h: Double) {
        guard let c = ctx, state.canUseCGTransform, w != 0 || h != 0,
              x.isFinite, y.isFinite, w.isFinite, h.isFinite else { return }
        if w == 0 || h == 0 {
            let x1 = x + w, y1 = y + h
            guard x1.isFinite, y1.isFinite,
                  let (p0, p1) = clippedLineSegment(from: CGPoint(x: x, y: y), to: CGPoint(x: x1, y: y1)) else { return }
            let bounds = CGRect(x: min(p0.x, p1.x), y: min(p0.y, p1.y),
                                width: abs(p1.x - p0.x), height: abs(p1.y - p0.y))
            if let filter = state.filter {
                drawFiltered(filter, bounds: deviceBounds(bounds, outset: strokeOutset)) {
                    strokeRect(x: Double(p0.x), y: Double(p0.y), w: Double(p1.x - p0.x), h: Double(p1.y - p0.y))
                }
                return
            }
            syncCGPaintIfNeeded()
            ensureBackSynced()
            let saved = c.isPathEmpty ? nil : c.path
            c.beginPath()
            c.move(to: p0)
            c.addLine(to: p1)
            scopedPaint(c) { paintStrokeConsumingPath(c) }
            restorePath(c, saved)
            markDirty(device: deviceBounds(bounds, outset: strokeOutset))
            return
        }
        guard let rect = clippedCGRect(x: x, y: y, w: w, h: h, includeEffects: true, userPad: Double(strokeOutset)) else { return }
        if let filter = state.filter {
            drawFiltered(filter, bounds: deviceBounds(rect, outset: strokeOutset)) {
                strokeRect(x: Double(rect.origin.x), y: Double(rect.origin.y),
                           w: Double(rect.width), h: Double(rect.height))
            }
            return
        }
        syncCGPaintIfNeeded()
        ensureBackSynced()
        let saved = c.isPathEmpty ? nil : c.path
        if state.strokePaint == nil && !state.composite.isUnbounded {
            withBoundedDash(c, estimate: { $0.count(length: 2 * (abs(rect.width) + abs(rect.height)).nextUp) }) {
                c.stroke(rect)
            }
            restorePath(c, saved)
            markDirty(device: deviceBounds(rect, outset: strokeOutset))
            return
        }
        c.beginPath()
        c.addRect(rect)
        scopedPaint(c) { paintStrokeConsumingPath(c) }
        restorePath(c, saved)
        markDirty(device: deviceBounds(rect, outset: strokeOutset))
    }

    // clearRect ignores globalAlpha, compositing, and shadows, but honors the clip and transform.
    func clearRectSlow(x: Double, y: Double, w: Double, h: Double) {
        guard let c = ctx, state.canUseCGTransform, w != 0, h != 0,
              let rect = clippedCGRect(x: x, y: y, w: w, h: h, includeEffects: false) else { return }
        syncCGPaintIfNeeded()
        ensureBackSynced()
        let saved = c.isPathEmpty ? nil : c.path
        c.saveGState()
        c.setShadow(offset: .zero, blur: 0, color: nil)
        c.setAlpha(1)
        c.setBlendMode(.normal)
        c.clear(rect)
        c.restoreGState()
        restorePath(c, saved)
        noteDamage(deviceBounds(rect, outset: 1))
        presentationChanged()
    }

    // Fast-path integer-aligned rect clear (avoids CoreGraphics per-clear overhead).
    @inline(__always)
    func clearRectFast(x: Double, y: Double, w: Double, h: Double) -> Bool {
        guard state.simpleCtm, (!state.clipped || state.hasClipRect),
              w > 0, h > 0, let dst32 = pixels32 else { return false }
        let rx0 = state.tx + x * state.sx
        let ry0 = state.ty + y * state.sy
        let rx1 = state.tx + (x + w) * state.sx
        let ry1 = state.ty + (y + h) * state.sy
        guard let ix0 = Self.exactInt(min(rx0, rx1)), let iy0 = Self.exactInt(min(ry0, ry1)),
              let ix1 = Self.exactInt(max(rx0, rx1)), let iy1 = Self.exactInt(max(ry0, ry1)) else { return false }
        let minX = state.hasClipRect ? max(0, state.clipX0) : 0
        let minY = state.hasClipRect ? max(0, state.clipY0) : 0
        let maxX = state.hasClipRect ? min(width, state.clipX1) : width
        let maxY = state.hasClipRect ? min(height, state.clipY1) : height
        let cx0 = max(minX, ix0), cy0 = max(minY, iy0)
        let cx1 = min(maxX, ix1), cy1 = min(maxY, iy1)
        if cx0 >= cx1 || cy0 >= cy1 { return true }
        let cw = width
        if cx0 == 0 && cy0 == 0 && cx1 == cw && cy1 == height, activeSlot < slots.count {
            // Whole-canvas clear: only tiles that may hold pixels need zeroing, and the stale front copy is moot.
            // Damage is what the logical canvas held: the front copy while a sync is pending (the back buffer's
            // stale pixels were never visible), else the active buffer. Zeroing still follows the active buffer.
            let box = slots[activeSlot].box
            let logical = needsSyncFromFront && presentedSlot < slots.count ? slots[presentedSlot].box.tiles : box.tiles
            needsSyncFromFront = false
            box.tiles.forEachRun { y0, y1, x0, x1 in
                let count = x1 - x0
                if x0 == 0 && x1 == cw {
                    (dst32 + y0 * cw).initialize(repeating: 0, count: (y1 - y0) * cw)
                } else {
                    for py in y0..<y1 { (dst32 + py * cw + x0).initialize(repeating: 0, count: count) }
                }
            }
            noteDamage(union: logical)
            box.tiles.reset()
            box.syncPending = CanvasTileMask(width: width, height: height)
            presentationChanged()
            return true
        }
        ensureBackSynced()
        if cx0 == 0 && cx1 == cw {
            (dst32 + cy0 * cw).initialize(repeating: 0, count: (cy1 - cy0) * cw)
        } else {
            let count = cx1 - cx0
            for py in cy0..<cy1 {
                (dst32 + py * cw + cx0).initialize(repeating: 0, count: count)
            }
        }
        noteDamage(x0: cx0, y0: cy0, x1: cx1, y1: cy1)
        presentationChanged()
        return true
    }

    @inline(__always)
    func directFillRectEdges(x: Double, y: Double, w: Double, h: Double) -> MetalBackingRect.Clip? {
        guard state.allowsDirectPixelDraw, state.fillPaint == nil, (!state.clipped || state.hasClipRect),
              w > 0, h > 0, pixels32 != nil else { return nil }
        let rx0 = state.tx + x * state.sx
        let ry0 = state.ty + y * state.sy
        let rx1 = state.tx + (x + w) * state.sx
        let ry1 = state.ty + (y + h) * state.sy
        guard let ix0 = Self.exactInt(min(rx0, rx1)), let iy0 = Self.exactInt(min(ry0, ry1)),
              let ix1 = Self.exactInt(max(rx0, rx1)), let iy1 = Self.exactInt(max(ry0, ry1)) else { return nil }
        return (ix0, iy0, ix1, iy1)
    }

    // Fast-path integer-aligned premultiplied RGBA32 rect fill (avoids CoreGraphics per-rect overhead).
    @inline(__always)
    func fillRectFast(x: Double, y: Double, w: Double, h: Double) -> Bool {
        guard let (ix0, iy0, ix1, iy1) = directFillRectEdges(x: x, y: y, w: w, h: h),
              let dst32 = pixels32 else { return false }
        let minX = state.hasClipRect ? max(0, state.clipX0) : 0
        let minY = state.hasClipRect ? max(0, state.clipY0) : 0
        let maxX = state.hasClipRect ? min(width, state.clipX1) : width
        let maxY = state.hasClipRect ? min(height, state.clipY1) : height
        let cx0 = max(minX, ix0), cy0 = max(minY, iy0)
        let cx1 = min(maxX, ix1), cy1 = min(maxY, iy1)
        if cx0 >= cx1 || cy0 >= cy1 { return true }
        let effA = max(0, min(255, Int((Double(state.fillA) * state.alpha).rounded())))
        if effA == 0 { return true }
        let cw = width
        if effA == 255 {
            if cx0 == 0 && cy0 == 0 && cx1 == cw && cy1 == height {
                needsSyncFromFront = false
            } else {
                ensureBackSynced()
            }
            var px = UInt32(state.fillR) | (UInt32(state.fillG) << 8) | (UInt32(state.fillB) << 16) | 0xFF000000
            let count = cx1 - cx0
            if cx0 == 0 && cx1 == cw {
                memset_pattern4(dst32 + cy0 * cw, &px, (cy1 - cy0) * cw * 4)
            } else {
                let byteCount = count * 4
                for py in cy0..<cy1 {
                    memset_pattern4(dst32 + py * cw + cx0, &px, byteCount)
                }
            }
        } else {
            ensureBackSynced()
            let sr = UInt32((state.fillR * effA + 127) / 255)
            let sg = UInt32((state.fillG * effA + 127) / 255)
            let sb = UInt32((state.fillB * effA + 127) / 255)
            let sa = UInt32(effA)
            let invA = UInt32(255 - effA)
            let count = cx1 - cx0
            for py in cy0..<cy1 {
                let row = dst32 + py * cw + cx0
                for i in 0..<count {
                    let d = row[i]
                    let dr = (d & 0xFF) &* invA &+ 128
                    let dg = ((d >> 8) & 0xFF) &* invA &+ 128
                    let db = ((d >> 16) & 0xFF) &* invA &+ 128
                    let da = (d >> 24) &* invA &+ 128
                    let outR = min(255, sr &+ ((dr &+ (dr >> 8)) >> 8))
                    let outG = min(255, sg &+ ((dg &+ (dg >> 8)) >> 8))
                    let outB = min(255, sb &+ ((db &+ (db >> 8)) >> 8))
                    let outA = min(255, sa &+ ((da &+ (da >> 8)) >> 8))
                    row[i] = outR | (outG << 8) | (outB << 16) | (outA << 24)
                }
            }
        }
        if activeSlot < slots.count { slots[activeSlot].box.tiles.mark(x0: cx0, y0: cy0, x1: cx1, y1: cy1) }
        noteDamage(x0: cx0, y0: cy0, x1: cx1, y1: cy1)
        presentationChanged()
        return true
    }

    // MARK: Text Drawing

    // A single font and a fixed number of slots per dash pattern. Never retain
    // strings, shaped lines or glyph paths. Collisions simply replace a slot.
    final class GlyphDashCache {
        private struct Entry {
            var glyph: CGGlyph = 0
            var count: CGFloat = -1
            var tight = false
        }
        private let font: CTFont
        private var entries = [Entry](repeating: Entry(), count: 256)

        init(_ font: CTFont) { self.font = font }

        func matches(_ other: CTFont) -> Bool { font === other }

        func count(_ glyph: CGGlyph, bound: DashBound, coarse: Bool) -> CGFloat {
            let index = Int(glyph) & 255
            let entry = entries[index]
            if entry.glyph == glyph, entry.count >= 0, coarse || entry.tight { return entry.count }
            let value: CGFloat
            if let path = CTFontCreatePathForGlyph(font, glyph, nil) {
                value = bound.count(path: path, coarse: coarse)
            } else {
                var g = glyph
                var rect = CGRect.null
                let bounds = CTFontGetBoundingRectsForGlyphs(font, .default, &g, &rect, 1)
                value = (!bounds.isNull && bounds.isEmpty && bounds.origin.x.isFinite && bounds.origin.y.isFinite && bounds.width.isFinite && bounds.height.isFinite) ? 0 : .infinity
            }
            entries[index] = Entry(glyph: glyph, count: value, tight: !coarse)
            return value
        }
    }

    private static func textDashCount(_ line: CTLine, bound: DashBound, coarse: Bool) -> CGFloat {
        var total: CGFloat = 0
        let runs = CTLineGetGlyphRuns(line)
        for i in 0..<CFArrayGetCount(runs) {
            let run = Unmanaged<CTRun>.fromOpaque(CFArrayGetValueAtIndex(runs, i)).takeUnretainedValue()
            let attributes = CTRunGetAttributes(run)
            guard let value = CFDictionaryGetValue(attributes, Unmanaged.passUnretained(kCTFontAttributeName).toOpaque()) else {
                return .infinity
            }
            let font = Unmanaged<CTFont>.fromOpaque(value).takeUnretainedValue()
            let cache: GlyphDashCache
            if let cached = bound.glyphs, cached.matches(font) {
                cache = cached
            } else {
                cache = GlyphDashCache(font)
                bound.glyphs = cache
            }
            let count = CTRunGetGlyphCount(run)
            if let glyphs = CTRunGetGlyphsPtr(run) {
                for j in 0..<count { total += cache.count(glyphs[j], bound: bound, coarse: coarse) }
            } else if count > 0 {
                var glyphs = [CGGlyph](repeating: 0, count: count)
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                for glyph in glyphs { total += cache.count(glyph, bound: bound, coarse: coarse) }
            }
        }
        return total
    }

    func drawText(_ text: String, x: Double, y: Double, maxWidth: Double, isStroke: Bool) {
        guard !text.isEmpty, Self.isCGCoord(x), Self.isCGCoord(y), state.canUseCGTransform, let c = ctx else { return }
        let timed = CouchHUDDiagnostics.enabled && state.filter == nil
        let started = timed ? mach_absolute_time() : 0
        defer {
            if timed {
                CouchHUDDiagnostics.noteTextTime(text, state: state, isStroke: isStroke, onMain: doubleBuffered,
                                                 ticks: mach_absolute_time() - started)
            }
        }
        if let filter = state.filter {
            drawFiltered(filter, bounds: nil) { self.drawText(text, x: x, y: y, maxWidth: maxWidth, isStroke: isStroke) }
            return
        }
        ensureBackSynced()
        let line = CouchCanvasEngine.makeTextLine(text, state: state, isStroke: isStroke)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        let lineWidthPx = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        let squeeze: CGFloat = (maxWidth > 0 && Double(lineWidthPx) > maxWidth) ? CGFloat(maxWidth) / lineWidthPx : 1
        guard squeeze.isFinite, squeeze >= 1e-6 else { return }

        var alignOffset: CGFloat = 0
        switch state.textAlign {
        case 1: alignOffset = -lineWidthPx * 0.5
        case 2: alignOffset = -lineWidthPx
        default: break
        }

        var drawY = CGFloat(y)
        switch state.textBaseline {
        case 1: drawY += ascent
        case 2: drawY += (ascent - descent) * 0.5
        case 3: drawY -= descent
        default: break
        }
        guard Self.isCGCoord(Double(drawY)) else { return }

        let placement = CGAffineTransform(translationX: CGFloat(x), y: drawY)
            .scaledBy(x: squeeze, y: -1)
            .translatedBy(x: alignOffset, y: 0)
        let paint = isStroke ? state.strokePaint : state.fillPaint
        syncCGPaintIfNeeded()
        c.saveGState()
        c.setAllowsAntialiasing(true)
        c.setShouldAntialias(true)
        c.setShouldSmoothFonts(true)
        c.textMatrix = .identity
        c.textPosition = .zero
        withComposite(c, layerForShadow: paint != nil) { c in
            c.concatenate(placement)
            if isStroke {
                c.setTextDrawingMode(paint == nil ? .stroke : .strokeClip)
                withBoundedDash(c, estimate: { bound in
                    let upper = Self.textDashCount(line, bound: bound, coarse: true)
                    if upper <= self.maxDashCount { return upper }
                    return Self.textDashCount(line, bound: bound, coarse: false)
                }) { CTLineDraw(line, c) }
            } else {
                c.setTextDrawingMode(paint == nil ? .fill : .clip)
                CTLineDraw(line, c)
            }
            if let paint {
                c.concatenate(placement.inverted())
                drawPaint(paint, in: c)
            }
        }
        c.restoreGState()
        c.setAllowsAntialiasing(state.smooth)
        c.setShouldAntialias(state.smooth)
        let inked = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        guard !inked.isNull, inked.minX.isFinite, inked.minY.isFinite, inked.maxX.isFinite, inked.maxY.isFinite else {
            markDirty()
            return
        }
        let glyphBox = CGRect(x: 0, y: -descent, width: lineWidthPx, height: ascent + descent).union(inked)
        let pad = CGFloat(Self.clampedFontSize(state.fontSize)) * 0.5
            + (isStroke ? CGFloat(Self.clampedLineWidth(state.lineWidth)) : 0) + 2
        markDirty(device: deviceBounds(glyphBox.applying(placement), outset: pad))
    }
}
