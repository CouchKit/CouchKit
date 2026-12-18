import Foundation
import CoreGraphics
import CoreImage
import CoreText
import JavaScriptCore

private final class CouchQRRasterCache {
    // Swift String equality merges canonically equivalent text, but QR payloads preserve the UTF-8 bytes.
    private struct Key: Hashable {
        let data: Data
        let size: Int
        let dark: Int
        let light: Int
    }

    private let limit = 8
    private var order: [Key] = []
    private var images: [Key: CGImage] = [:]

    func image(for data: Data, size: Int, dark: Int, light: Int) -> CGImage? {
        let key = Key(data: data, size: size, dark: dark, light: light)
        return images[key]
    }

    func insert(_ image: CGImage, for data: Data, size: Int, dark: Int, light: Int) {
        let key = Key(data: data, size: size, dark: dark, light: light)
        if let idx = order.firstIndex(of: key) { order.remove(at: idx) }
        images[key] = image
        order.append(key)
        while order.count > limit {
            images[order.removeFirst()] = nil
        }
    }
}

// Wires the CouchCanvasEngine's internal canvas model to the shim's `__CK_C_*` JS globals. Every binding here
// is a thin bridge: argument validation + a call into a method on CouchCanvasEngine or CouchBitmapCanvas.
// The helpers are grouped so that each one owns a single Canvas2D surface area (lifecycle, GState, paths, etc.).
extension CouchCanvasEngine {
    public func install(into jsCtx: JSContext) {
        if !drawLists.isEmpty {
            invalidateDrawLists()
        }
        installLifecycleBindings(into: jsCtx)
        installStateBindings(into: jsCtx)
        installPathBindings(into: jsCtx)
        installPaintBindings(into: jsCtx)
        installTextBindings(into: jsCtx)
        installImageBindings(into: jsCtx)
        installPixelBindings(into: jsCtx)
        installDrawListBindings(into: jsCtx)
    }

    // MARK: Lifecycle (create / resize / destroy)

    private func installLifecycleBindings(into jsCtx: JSContext) {
        let createFn: @convention(block) (Int) -> Int = { [weak self] isMain in
            guard let self = self else { return 0 }
            let id: Int
            if isMain == 1 {
                id = self.mainCanvasId
            } else if let reused = self.freeIds.popLast() {
                id = reused
            } else {
                id = self.nextId
                self.nextId += 1
            }
            let gen = self.allocateCanvasGeneration(for: id)
            self.trackingOffscreen(id) {
                self.setCanvas(self.makeCanvas(id: id, generation: gen), for: id)
            }
            return id
        }
        jsCtx.setObject(createFn, forKeyedSubscript: "__CK_C_CREATE" as NSString)

        CouchFastFunction.define(jsCtx, "__CK_C_RESIZE") { [weak self] args in
            guard let id = args.int(0), let w = args.int(1), let h = args.int(2) else { return }
            guard let self = self else { return }
            self.trackingOffscreen(id) {
                if w <= 0 && h <= 0 && id != self.mainCanvasId {
                    if let existing = self.canvas(for: id) {
                        existing.freeBuffer()
                        _ = self.allocateCanvasGeneration(for: id)
                        self.setCanvas(nil, for: id)
                        self.freeIds.append(id)
                    }
                    return
                }
                if self.canvas(for: id) == nil && w > 0 && h > 0 && id > 0 && id < self.nextId {
                    if let fIdx = self.freeIds.firstIndex(of: id) {
                        self.freeIds.remove(at: fIdx)
                    }
                    let gen = self.allocateCanvasGeneration(for: id)
                    self.setCanvas(self.makeCanvas(id: id, generation: gen), for: id)
                }
                if let cv = self.canvas(for: id) {
                    if w <= 0 || h <= 0 {
                        cv.generation = self.allocateCanvasGeneration(for: id)
                    }
                    cv.resize(w: w, h: h)
                }
            }
        }
    }

    // MARK: Graphics state (color, line, transform, composite, shadow, filter)

    private func installStateBindings(into jsCtx: JSContext) {
        CouchFastFunction.define(jsCtx, "__CK_C_SET_FILL") { [weak self] args in
            guard let id = args.int(0), let r = args.int(1), let g = args.int(2), let b = args.int(3), let a = args.int(4),
                  let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordFillStyle(r: r, g: g, b: b, a: a); return }
            cv.setFill(r: r, g: g, b: b, a: a)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_STROKE") { [weak self] args in
            guard let id = args.int(0), let r = args.int(1), let g = args.int(2), let b = args.int(3), let a = args.int(4),
                  let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordStrokeStyle(r: r, g: g, b: b, a: a); return }
            cv.setStroke(r: r, g: g, b: b, a: a)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_LW") { [weak self] args in
            guard let id = args.int(0), let lw = args.double(1),
                  lw > 0, lw.isFinite, let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordLineWidth(lw); return }
            cv.setLineWidth(lw)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_ALPHA") { [weak self] args in
            guard let id = args.int(0), let a = args.double(1),
                  let cv = self?.canvas(for: id), a >= 0, a <= 1 else { return }
            if let rec = cv.recorder { rec.recordGlobalAlpha(a); return }
            cv.state.alpha = a
            cv.ctx?.setAlpha(CGFloat(a))
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_COMP") { [weak self] args in
            guard let id = args.int(0), let op = args.int(1),
                  let cv = self?.canvas(for: id), let composite = CanvasCompositeOperation(rawValue: op) else { return }
            if let rec = cv.recorder { rec.recordComposite(composite); return }
            cv.state.composite = composite
            cv.ctx?.setBlendMode(composite.blendMode)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_SMOOTH") { [weak self] args in
            guard let id = args.int(0), let on = args.bool(1),
                  let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordImageSmoothing(on); return }
            guard let c = cv.ctx else { return }
            cv.state.smooth = on
            c.interpolationQuality = on ? .low : .none
            c.setAllowsAntialiasing(on)
            c.setShouldAntialias(on)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SAVE") { [weak self] args in
            guard let id = args.int(0), let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordSave(); return }
            cv.stateStack.append(cv.state)
            cv.ctx?.saveGState()
        }

        CouchFastFunction.define(jsCtx, "__CK_C_RESTORE") { [weak self] args in
            guard let id = args.int(0), let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordRestore(); return }
            guard let prev = cv.stateStack.popLast() else { return }
            cv.state = prev
            if let c = cv.ctx {
                c.restoreGState()
                // CoreGraphics does not store allowsAntialiasing in the GState stack; restore explicitly.
                c.setAllowsAntialiasing(cv.state.smooth)
                c.setShouldAntialias(cv.state.smooth)
            }
        }

        CouchFastFunction.define(jsCtx, "__CK_C_RESET") { [weak self] args in
            guard let id = args.int(0), let cv = self?.canvas(for: id) else { return }
            if cv.recorder != nil { return }
            guard let c = cv.ctx else { return }
            while cv.stateStack.popLast() != nil { c.restoreGState() }
            c.resetClip()
            cv.state = CouchBitmapCanvas.GState()
            cv.pathStash.removeAll(keepingCapacity: true)
            cv.hasPendingRect = false
            cv.pendingRectInvalid = false
            c.beginPath()
            cv.setUserTransform(.identity)
            cv.applyStateToContext(c)
            if let px = cv.pixels32 {
                cv.needsSyncFromFront = false
                px.initialize(repeating: 0, count: cv.width * cv.height)
            }
            cv.markDirty()
        }

        CouchFastFunction.define(jsCtx, "__CK_C_TRANSLATE") { [weak self] args in
            guard let id = args.int(0), let x = args.double(1), let y = args.double(2),
                  let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder {
                if x.isFinite, y.isFinite { rec.recordTranslate(x: x, y: y) }
                return
            }
            cv.translate(x: x, y: y)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SCALE") { [weak self] args in
            guard let id = args.int(0), let x = args.double(1), let y = args.double(2),
                  let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder {
                if x.isFinite, y.isFinite { rec.recordScale(x: x, y: y) }
                return
            }
            cv.scale(x: x, y: y)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_ROTATE") { [weak self] args in
            guard let id = args.int(0), let a = args.double(1),
                  let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder {
                if a.isFinite { rec.recordRotate(a) }
                return
            }
            cv.rotate(a)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_TRANSFORM") { [weak self] args in
            guard let id = args.int(0), let a = args.double(1), let b = args.double(2), let c = args.double(3), let d = args.double(4), let e = args.double(5), let f = args.double(6),
                  let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder {
                if a.isFinite, b.isFinite, c.isFinite, d.isFinite, e.isFinite, f.isFinite {
                    rec.recordTransform(a: a, b: b, c: c, d: d, e: e, f: f)
                }
                return
            }
            cv.concatUserTransform(
                CGAffineTransform(a: CGFloat(a), b: CGFloat(b), c: CGFloat(c), d: CGFloat(d), tx: CGFloat(e), ty: CGFloat(f)))
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_TRANSFORM") { [weak self] args in
            guard let id = args.int(0), let a = args.double(1), let b = args.double(2), let c = args.double(3), let d = args.double(4), let e = args.double(5), let f = args.double(6),
                  let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder {
                if a.isFinite, b.isFinite, c.isFinite, d.isFinite, e.isFinite, f.isFinite {
                    rec.recordSetTransform(a: a, b: b, c: c, d: d, e: e, f: f)
                }
                return
            }
            cv.setUserTransform(
                CGAffineTransform(a: CGFloat(a), b: CGFloat(b), c: CGFloat(c), d: CGFloat(d), tx: CGFloat(e), ty: CGFloat(f)))
        }

        let getTransformFn: @convention(block) (Int) -> [Double] = { [weak self] id in
            guard let cv = self?.canvas(for: id) else { return [1, 0, 0, 1, 0, 0] }
            let m = (cv.recorder?.state ?? cv.state).ctm
            return [Double(m.a), Double(m.b), Double(m.c), Double(m.d), Double(m.tx), Double(m.ty)]
        }
        jsCtx.setObject(getTransformFn, forKeyedSubscript: "__CK_C_GET_TRANSFORM" as NSString)

        CouchFastFunction.define(jsCtx, "__CK_C_SET_LINE_CAP") { [weak self] args in
            guard let id = args.int(0), let cap = args.int(1) else { return }
            guard let cv = self?.canvas(for: id) else { return }
            let value: CGLineCap = cap == 1 ? .round : cap == 2 ? .square : .butt
            if let rec = cv.recorder { rec.recordLineCap(value); return }
            cv.state.lineCap = value
            cv.ctx?.setLineCap(value)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_LINE_JOIN") { [weak self] args in
            guard let id = args.int(0), let join = args.int(1) else { return }
            guard let cv = self?.canvas(for: id) else { return }
            let value: CGLineJoin = join == 1 ? .round : join == 2 ? .bevel : .miter
            if let rec = cv.recorder { rec.recordLineJoin(value); return }
            cv.state.lineJoin = value
            cv.ctx?.setLineJoin(value)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_MITER") { [weak self] args in
            guard let id = args.int(0), let limit = args.double(1) else { return }
            guard let cv = self?.canvas(for: id), limit > 0, limit.isFinite else { return }
            if let rec = cv.recorder { rec.recordMiterLimit(limit); return }
            cv.state.miterLimit = limit
            cv.ctx?.setMiterLimit(CGFloat(limit))
        }

        let setDashFn: @convention(block) (Int, JSValue, JSValue) -> Void = { [weak self] id, segmentsVal, offsetVal in
            guard let cv = self?.canvas(for: id),
                  let segments = CouchJSNumberList.read(segmentsVal),
                  segments.allSatisfy({ $0.isFinite && $0 >= 0 }) else { return }
            let hasOffset = !offsetVal.isUndefined
            var offset: Double = 0
            if hasOffset {
                offset = offsetVal.toDouble()
                guard offset.isFinite else { return }
            }
            let even = segments.count % 2 == 1 ? segments + segments : segments
            guard even.count <= CouchJSNumberList.maxCount else { return }
            let cgEven = even.map { CGFloat($0) }
            if let rec = cv.recorder {
                rec.recordLineDash(cgEven)
                if hasOffset { rec.recordLineDashOffset(offset) }
                return
            }
            cv.state.lineDash = cgEven
            if hasOffset { cv.state.lineDashOffset = offset }
            if let c = cv.ctx { cv.applyLineDash(c) }
        }
        jsCtx.setObject(setDashFn, forKeyedSubscript: "__CK_C_SET_DASH" as NSString)

        CouchFastFunction.define(jsCtx, "__CK_C_SET_DASH_OFFSET") { [weak self] args in
            guard let id = args.int(0), let offset = args.double(1), offset.isFinite,
                  let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordLineDashOffset(offset); return }
            cv.state.lineDashOffset = offset
            if let c = cv.ctx { cv.applyLineDash(c) }
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_SHADOW") { [weak self] args in
            guard let id = args.int(0), let blur = args.double(1), let ox = args.double(2), let oy = args.double(3), let r = args.int(4), let g = args.int(5), let b = args.int(6), let a = args.int(7) else { return }
            guard let cv = self?.canvas(for: id), cv.recorder == nil, blur.isFinite, blur >= 0, ox.isFinite, oy.isFinite else { return }
            cv.state.shadowBlur = blur
            cv.state.shadowOffsetX = ox
            cv.state.shadowOffsetY = oy
            cv.state.shadowR = max(0, min(255, r))
            cv.state.shadowG = max(0, min(255, g))
            cv.state.shadowB = max(0, min(255, b))
            cv.state.shadowA = max(0, min(255, a))
            cv.state.shadowActive = cv.state.shadowA > 0 && (blur > 0 || ox != 0 || oy != 0)
            if let c = cv.ctx { cv.applyShadow(c) }
        }

        // filter: [opcode, amount]* pairs (see CanvasFilter); an empty list means 'none'.
        let setFilterFn: @convention(block) (Int, JSValue) -> Void = { [weak self] id, encodedVal in
            guard let cv = self?.canvas(for: id), cv.recorder == nil,
                  let encoded = CouchJSNumberList.read(encodedVal) else { return }
            cv.state.filter = encoded.isEmpty ? nil : CanvasFilter(encoded: encoded)
        }
        jsCtx.setObject(setFilterFn, forKeyedSubscript: "__CK_C_SET_FILTER" as NSString)
    }

    // MARK: Paths (build, clip, fill/stroke, point-in-path, rects)

    private func installPathBindings(into jsCtx: JSContext) {
        let beginPathFn: @convention(block) (Int) -> Void = { [weak self] id in
            guard let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([1]); return }
            cv.pathBegin()
        }
        jsCtx.setObject(beginPathFn, forKeyedSubscript: "__CK_C_BEGIN_PATH" as NSString)

        let moveToFn: @convention(block) (Int, Double, Double) -> Void = { [weak self] id, x, y in
            guard let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([2, x, y]); return }
            cv.pathMoveTo(x: x, y: y)
        }
        jsCtx.setObject(moveToFn, forKeyedSubscript: "__CK_C_MOVE_TO" as NSString)

        let lineToFn: @convention(block) (Int, Double, Double) -> Void = { [weak self] id, x, y in
            guard let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([3, x, y]); return }
            cv.pathLineTo(x: x, y: y)
        }
        jsCtx.setObject(lineToFn, forKeyedSubscript: "__CK_C_LINE_TO" as NSString)

        let quadToFn: @convention(block) (Int, Double, Double, Double, Double) -> Void = { [weak self] id, cpx, cpy, x, y in
            guard let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([5, cpx, cpy, x, y]); return }
            cv.pathQuadTo(cpx: cpx, cpy: cpy, x: x, y: y)
        }
        jsCtx.setObject(quadToFn, forKeyedSubscript: "__CK_C_QUAD_TO" as NSString)

        let bezierToFn: @convention(block) (Int, Double, Double, Double, Double, Double, Double) -> Void = {
            [weak self] id, c1x, c1y, c2x, c2y, x, y in
            guard let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([6, c1x, c1y, c2x, c2y, x, y]); return }
            cv.pathBezierTo(c1x: c1x, c1y: c1y, c2x: c2x, c2y: c2y, x: x, y: y)
        }
        jsCtx.setObject(bezierToFn, forKeyedSubscript: "__CK_C_BEZIER_TO" as NSString)

        let arcToFn: @convention(block) (Int, Double, Double, Double, Double, Double) -> Void = { [weak self] id, x1, y1, x2, y2, r in
            guard let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([7, x1, y1, x2, y2, r]); return }
            cv.pathArcTo(x1: x1, y1: y1, x2: x2, y2: y2, r: r)
        }
        jsCtx.setObject(arcToFn, forKeyedSubscript: "__CK_C_ARC_TO" as NSString)

        let closePathFn: @convention(block) (Int) -> Void = { [weak self] id in
            guard let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([4]); return }
            cv.pathClose()
        }
        jsCtx.setObject(closePathFn, forKeyedSubscript: "__CK_C_CLOSE_PATH" as NSString)

        let rectFn: @convention(block) (Int, Double, Double, Double, Double) -> Void = { [weak self] id, x, y, w, h in
            guard let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([8, x, y, w, h]); return }
            cv.pathRect(x: x, y: y, w: w, h: h)
        }
        jsCtx.setObject(rectFn, forKeyedSubscript: "__CK_C_RECT" as NSString)

        // rule: 0 = nonzero, 1 = evenodd.
        CouchFastFunction.define(jsCtx, "__CK_C_CLIP") { [weak self] args in
            guard let id = args.int(0), let rule = args.int(1) else { return }
            guard let cv = self?.canvas(for: id), cv.recorder == nil else { return }
            if cv.state.singular {
                cv.state.clipped = true
                cv.state.hasClipRect = true
                cv.state.clipX0 = 0
                cv.state.clipY0 = 0
                cv.state.clipX1 = 0
                cv.state.clipY1 = 0
                if let c = cv.ctx {
                    let saved = c.isPathEmpty ? nil : c.path
                    c.clip(to: .zero)
                    c.beginPath()
                    if let p = saved { c.addPath(p) }
                }
                return
            }
            if cv.hasPendingRect && !cv.pendingRectInvalid {
                if !cv.state.clipped {
                    cv.state.clipped = true
                    cv.state.hasClipRect = true
                    cv.state.clipX0 = max(0, cv.pendingClipX0)
                    cv.state.clipY0 = max(0, cv.pendingClipY0)
                    cv.state.clipX1 = min(cv.width, cv.pendingClipX1)
                    cv.state.clipY1 = min(cv.height, cv.pendingClipY1)
                } else if cv.state.hasClipRect {
                    cv.state.clipX0 = max(cv.state.clipX0, cv.pendingClipX0)
                    cv.state.clipY0 = max(cv.state.clipY0, cv.pendingClipY0)
                    cv.state.clipX1 = min(cv.state.clipX1, cv.pendingClipX1)
                    cv.state.clipY1 = min(cv.state.clipY1, cv.pendingClipY1)
                }
            } else {
                cv.state.clipped = true
                cv.state.hasClipRect = false
            }
            guard let c = cv.ctx else { return }
            // Canvas clip() keeps the current path; CoreGraphics consumes it.
            let saved = c.isPathEmpty ? nil : c.path
            if saved == nil {
                c.clip(to: .zero)
            } else {
                c.clip(using: rule == 1 ? .evenOdd : .winding)
                if let p = saved { c.addPath(p) }
            }
        }

        let arcFn: @convention(block) (Int, Double, Double, Double, Double, Double, Bool) -> Void = { [weak self] id, cx, cy, r, sa, ea, ccw in
            guard let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([9, cx, cy, r, sa, ea, ccw ? 1 : 0]); return }
            cv.pathArc(cx: cx, cy: cy, r: r, sa: sa, ea: ea, ccw: ccw)
        }
        jsCtx.setObject(arcFn, forKeyedSubscript: "__CK_C_ARC" as NSString)

        let ellipseFn: @convention(block) (Int, Double, Double, Double, Double, Double, Double, Double, Bool) -> Void = {
            [weak self] id, cx, cy, rx, ry, rot, sa, ea, ccw in
            guard let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([10, cx, cy, rx, ry, rot, sa, ea, ccw ? 1 : 0]); return }
            cv.pathEllipse(cx: cx, cy: cy, rx: rx, ry: ry, rot: rot, sa: sa, ea: ea, ccw: ccw)
        }
        jsCtx.setObject(ellipseFn, forKeyedSubscript: "__CK_C_ELLIPSE" as NSString)

        let roundRectFn: @convention(block) (Int, Double, Double, Double, Double, Double) -> Void = { [weak self] id, x, y, w, h, radius in
            guard let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([11, x, y, w, h, radius]); return }
            cv.pathRoundRect(x: x, y: y, w: w, h: h, radius: radius)
        }
        jsCtx.setObject(roundRectFn, forKeyedSubscript: "__CK_C_ROUND_RECT" as NSString)

        // Per-corner roundRect (top-left, top-right, bottom-right, bottom-left), with Canvas2D radius scaling and
        // negative-size flipping.
        let roundRect4Fn: @convention(block) (Int, Double, Double, Double, Double, Double, Double, Double, Double) -> Void = {
            [weak self] id, x0, y0, w0, h0, tl0, tr0, br0, bl0 in
            guard let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([12, x0, y0, w0, h0, tl0, tr0, br0, bl0]); return }
            cv.pathRoundRect4(x: x0, y: y0, w: w0, h: h0, tl: tl0, tr: tr0, br: br0, bl: bl0)
        }
        jsCtx.setObject(roundRect4Fn, forKeyedSubscript: "__CK_C_ROUND_RECT4" as NSString)

        // Path-building calls queued by the shim in one Float64Array, replayed in order so validation and
        // pending-rect bookkeeping stay identical. Each record is [opcode, canvasId, args...]; opcodes and
        // arities must match PATH_OPS in couchkit-shim.js. Canvases actively recording a CouchDrawList capture
        // compact [opcode, args...] words without mutating their live CGContext path.
        // Only a Float64Array is read, never past its end or the given count; decoding stops at the first record
        // whose opcode or canvas id is not an exact integer, whose opcode is unknown, or that is cut short.
        let pathBatchArity = [-1, 0, 2, 2, 0, 4, 6, 5, 4, 6, 8, 5, 8]
        let pathBatchFn: @convention(block) (JSValue, Int) -> Void = { [weak self, weak jsCtx] arrVal, count in
            guard let self = self, count > 0, let ctxRef = jsCtx?.jsGlobalContextRef,
                  let batch = CouchTypedArrayBytes(ctxRef, arrVal.jsValueRef),
                  batch.type == kJSTypedArrayTypeFloat64Array,
                  Int(bitPattern: batch.base) % MemoryLayout<Double>.alignment == 0 else { return }
            let q = batch.base.assumingMemoryBound(to: Double.self)
            let end = min(count, batch.byteCount / MemoryLayout<Double>.stride)

            var recordedId = -1
            var recordedWords: [Double] = []
            func flushRecorded() {
                if recordedId >= 0, !recordedWords.isEmpty {
                    self.pathBatchRecordedWordsHighWater = max(self.pathBatchRecordedWordsHighWater, recordedWords.count)
                    self.canvas(for: recordedId)?.recorder?.recordPathBatch(recordedWords)
                    recordedWords.removeAll(keepingCapacity: true)
                    recordedId = -1
                }
            }

            var i = 0
            var timingStarted: UInt64 = 0
            func beginDirectTimingIfNeeded() {
                if self.frameTimingEnabled && timingStarted == 0 {
                    timingStarted = mach_absolute_time()
                }
            }
            func endDirectTimingIfNeeded() {
                if timingStarted != 0 {
                    self.rasterTicks &+= mach_absolute_time() &- timingStarted
                    timingStarted = 0
                }
            }
            defer { endDirectTimingIfNeeded() }

            while i + 1 < end {
                guard let op = CouchBitmapCanvas.exactInt(q[i]), op > 0, op < pathBatchArity.count,
                      let id = CouchBitmapCanvas.exactInt(q[i + 1]) else {
                    flushRecorded()
                    return
                }
                let a = i + 2
                let argCount = pathBatchArity[op]
                guard a + argCount <= end else {
                    flushRecorded()
                    return
                }
                guard let cv = self.canvas(for: id) else {
                    i = a + argCount
                    continue
                }
                if let rec = cv.recorder {
                    endDirectTimingIfNeeded()
                    if recordedId != id {
                        flushRecorded()
                        recordedId = id
                    }
                    // A run longer than any list can hold overflows the recording now, so the temporary buffer
                    // never outgrows one list's path words.
                    if rec.overflowed || rec.invalidated {
                        i = a + argCount
                        continue
                    }
                    if recordedWords.count + 1 + argCount > CouchDrawList.maxPathWordsPerList {
                        recordedWords.removeAll(keepingCapacity: true)
                        rec.stopForOverflow()
                        i = a + argCount
                        continue
                    }
                    recordedWords.append(Double(op))
                    for k in 0..<argCount {
                        recordedWords.append(q[a + k])
                    }
                    i = a + argCount
                    continue
                }
                flushRecorded()
                beginDirectTimingIfNeeded()
                switch op {
                case 1: cv.pathBegin()
                case 2: cv.pathMoveTo(x: q[a], y: q[a + 1])
                case 3: cv.pathLineTo(x: q[a], y: q[a + 1])
                case 4: cv.pathClose()
                case 5: cv.pathQuadTo(cpx: q[a], cpy: q[a + 1], x: q[a + 2], y: q[a + 3])
                case 6: cv.pathBezierTo(c1x: q[a], c1y: q[a + 1], c2x: q[a + 2], c2y: q[a + 3], x: q[a + 4], y: q[a + 5])
                case 7: cv.pathArcTo(x1: q[a], y1: q[a + 1], x2: q[a + 2], y2: q[a + 3], r: q[a + 4])
                case 8: cv.pathRect(x: q[a], y: q[a + 1], w: q[a + 2], h: q[a + 3])
                case 9: cv.pathArc(cx: q[a], cy: q[a + 1], r: q[a + 2], sa: q[a + 3], ea: q[a + 4], ccw: q[a + 5] != 0)
                case 10: cv.pathEllipse(cx: q[a], cy: q[a + 1], rx: q[a + 2], ry: q[a + 3], rot: q[a + 4], sa: q[a + 5], ea: q[a + 6], ccw: q[a + 7] != 0)
                case 11: cv.pathRoundRect(x: q[a], y: q[a + 1], w: q[a + 2], h: q[a + 3], radius: q[a + 4])
                case 12: cv.pathRoundRect4(x: q[a], y: q[a + 1], w: q[a + 2], h: q[a + 3], tl: q[a + 4], tr: q[a + 5], br: q[a + 6], bl: q[a + 7])
                default: break
                }
                i = a + argCount
            }
            flushRecorded()
        }
        if ProcessInfo.processInfo.environment["COUCHKIT_PATH_BATCH"] != "0" {
            jsCtx.setObject(pathBatchFn, forKeyedSubscript: "__CK_C_PATH_BATCH" as NSString)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_FILL") { [weak self] args in
            guard let self = self, let id = args.int(0), let rule = args.int(1),
                  let cv = self.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordFill(evenOdd: rule == 1); return }
            self.measureRaster {
                cv.fillCurrentPath(rule: rule == 1 ? .evenOdd : .winding)
            }
        }

        CouchFastFunction.define(jsCtx, "__CK_C_STROKE") { [weak self] args in
            guard let self = self, let id = args.int(0),
                  let cv = self.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordStroke(); return }
            self.measureRaster {
                cv.strokeCurrentPath()
            }
        }

        // isPointInPath / isPointInStroke take canvas-pixel coordinates (unaffected by the CTM); CoreGraphics
        // takes a user-space point, so map through the context's live CTM from its y-up base space.
        let userPoint: (CouchBitmapCanvas, CGContext, Double, Double) -> CGPoint = { cv, c, x, y in
            let base = CGPoint(x: x, y: Double(cv.height) - y)
            return base.applying(c.ctm.inverted())
        }

        let isPointInPathFn: @convention(block) (Int, Double, Double, Int) -> Bool = { [weak self] id, x, y, rule in
            guard let cv = self?.canvas(for: id), cv.recorder == nil, let c = cv.ctx, x.isFinite, y.isFinite, !c.isPathEmpty else { return false }
            return c.pathContains(userPoint(cv, c, x, y), mode: rule == 1 ? .eoFill : .fill)
        }
        jsCtx.setObject(isPointInPathFn, forKeyedSubscript: "__CK_C_IS_POINT_IN_PATH" as NSString)

        let isPointInStrokeFn: @convention(block) (Int, Double, Double) -> Bool = { [weak self] id, x, y in
            guard let cv = self?.canvas(for: id), cv.recorder == nil, let c = cv.ctx, x.isFinite, y.isFinite, !c.isPathEmpty else { return false }
            return c.pathContains(userPoint(cv, c, x, y), mode: .stroke)
        }
        jsCtx.setObject(isPointInStrokeFn, forKeyedSubscript: "__CK_C_IS_POINT_IN_STROKE" as NSString)

        CouchFastFunction.define(jsCtx, "__CK_C_PATH_STASH") { [weak self] args in
            guard let id = args.int(0), let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathStash(); return }
            cv.stashCurrentPath()
        }

        CouchFastFunction.define(jsCtx, "__CK_C_PATH_UNSTASH") { [weak self] args in
            guard let id = args.int(0), let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathUnstash(); return }
            cv.unstashCurrentPath()
        }

        CouchFastFunction.define(jsCtx, "__CK_C_CLEAR_RECT") { [weak self] args in
            guard let self = self, let id = args.int(0), let x = args.double(1), let y = args.double(2), let w = args.double(3), let h = args.double(4),
                  let cv = self.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordClearRect(x: x, y: y, w: w, h: h); return }
            self.measureRaster {
                if cv.clearRectFast(x: x, y: y, w: w, h: h) { return }
                cv.clearRectSlow(x: x, y: y, w: w, h: h)
            }
        }

        CouchFastFunction.define(jsCtx, "__CK_C_FILL_RECT") { [weak self] args in
            guard let self = self, let id = args.int(0), let x = args.double(1), let y = args.double(2), let w = args.double(3), let h = args.double(4),
                  let cv = self.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordFillRect(x: x, y: y, w: w, h: h); return }
            self.measureRaster {
                if cv.fillRectFast(x: x, y: y, w: w, h: h) { return }
                cv.fillRectSlow(x: x, y: y, w: w, h: h)
            }
        }

        CouchFastFunction.define(jsCtx, "__CK_C_STROKE_RECT") { [weak self] args in
            guard let self = self, let id = args.int(0), let x = args.double(1), let y = args.double(2), let w = args.double(3), let h = args.double(4),
                  let cv = self.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordStrokeRect(x: x, y: y, w: w, h: h); return }
            self.measureRaster {
                cv.strokeRect(x: x, y: y, w: w, h: h)
            }
        }
    }

    // MARK: Paints (gradients + patterns)

    private func installPaintBindings(into jsCtx: JSContext) {
        // Legacy one-shot gradient bindings (pre-paint-state shims). The bundled shim uses __CK_C_SET_PAINT_GRADIENT.
        let fillRadialFn: @convention(block) (Int, JSValue, JSValue) -> Void = {
            [weak self] id, paramsVal, stopsVal in
            guard let cv = self?.canvas(for: id), cv.recorder == nil,
                  let params = CouchJSNumberList.read(paramsVal),
                  let stops = CouchJSNumberList.read(stopsVal),
                  params.count >= 10, params.prefix(10).allSatisfy({ $0.isFinite }) else { return }
            let saved = cv.state.fillPaint
            cv.state.fillPaint = .radial(gradient: Self.makeGradient(stops: stops),
                                         startCenter: CGPoint(x: params[4], y: params[5]), startRadius: CGFloat(params[6]),
                                         endCenter: CGPoint(x: params[7], y: params[8]), endRadius: CGFloat(params[9]))
            cv.fillRectSlow(x: params[0], y: params[1], w: params[2], h: params[3])
            cv.state.fillPaint = saved
        }
        jsCtx.setObject(fillRadialFn, forKeyedSubscript: "__CK_C_FILL_RADIAL" as NSString)

        let fillPathRadialFn: @convention(block) (Int, Double, Double, Double, Double, Double, Double, JSValue) -> Void = {
            [weak self] id, x0, y0, r0, x1, y1, r1, stopsVal in
            guard let cv = self?.canvas(for: id), cv.recorder == nil,
                  let stops = CouchJSNumberList.read(stopsVal),
                  [x0, y0, r0, x1, y1, r1].allSatisfy({ $0.isFinite }) else { return }
            let saved = cv.state.fillPaint
            cv.state.fillPaint = .radial(gradient: Self.makeGradient(stops: stops),
                                         startCenter: CGPoint(x: x0, y: y0), startRadius: CGFloat(r0),
                                         endCenter: CGPoint(x: x1, y: y1), endRadius: CGFloat(r1))
            cv.fillCurrentPath(rule: .winding)
            cv.state.fillPaint = saved
        }
        jsCtx.setObject(fillPathRadialFn, forKeyedSubscript: "__CK_C_FILL_PATH_RADIAL" as NSString)

        let fillLinearFn: @convention(block) (Int, Double, Double, Double, Double, Double, Double, Double, Double, JSValue) -> Void = {
            [weak self] id, x, y, w, h, x0, y0, x1, y1, stopsVal in
            guard let cv = self?.canvas(for: id), cv.recorder == nil,
                  let stops = CouchJSNumberList.read(stopsVal),
                  [x, y, w, h, x0, y0, x1, y1].allSatisfy({ $0.isFinite }) else { return }
            let saved = cv.state.fillPaint
            cv.state.fillPaint = .linear(gradient: Self.makeGradient(stops: stops),
                                         start: CGPoint(x: x0, y: y0), end: CGPoint(x: x1, y: y1))
            cv.fillRectSlow(x: x, y: y, w: w, h: h)
            cv.state.fillPaint = saved
        }
        jsCtx.setObject(fillLinearFn, forKeyedSubscript: "__CK_C_FILL_LINEAR" as NSString)

        let fillPathLinearFn: @convention(block) (Int, Double, Double, Double, Double, JSValue) -> Void = {
            [weak self] id, x0, y0, x1, y1, stopsVal in
            guard let cv = self?.canvas(for: id), cv.recorder == nil,
                  let stops = CouchJSNumberList.read(stopsVal),
                  [x0, y0, x1, y1].allSatisfy({ $0.isFinite }) else { return }
            let saved = cv.state.fillPaint
            cv.state.fillPaint = .linear(gradient: Self.makeGradient(stops: stops),
                                         start: CGPoint(x: x0, y: y0), end: CGPoint(x: x1, y: y1))
            cv.fillCurrentPath(rule: .winding)
            cv.state.fillPaint = saved
        }
        jsCtx.setObject(fillPathLinearFn, forKeyedSubscript: "__CK_C_FILL_PATH_LINEAR" as NSString)

        // kind: 0 = linear [x0, y0, x1, y1], 1 = radial [x0, y0, r0, x1, y1, r1]; stops: [offset, r, g, b, a]*.
        let setPaintGradientFn: @convention(block) (Int, Bool, Int, JSValue, JSValue) -> Void = {
            [weak self] id, isStroke, kind, paramsVal, stopsVal in
            guard let cv = self?.canvas(for: id), cv.recorder == nil,
                  let params = CouchJSNumberList.read(paramsVal),
                  let stops = CouchJSNumberList.read(stopsVal), params.allSatisfy({ $0.isFinite }) else { return }
            let gradient = Self.makeGradient(stops: stops)
            let paint: CanvasPaint
            if kind == 1 {
                guard params.count >= 6 else { return }
                paint = .radial(gradient: gradient,
                                startCenter: CGPoint(x: params[0], y: params[1]), startRadius: CGFloat(params[2]),
                                endCenter: CGPoint(x: params[3], y: params[4]), endRadius: CGFloat(params[5]))
            } else {
                guard params.count >= 4 else { return }
                paint = .linear(gradient: gradient, start: CGPoint(x: params[0], y: params[1]),
                                end: CGPoint(x: params[2], y: params[3]))
            }
            if isStroke { cv.state.strokePaint = paint } else { cv.state.fillPaint = paint }
        }
        jsCtx.setObject(setPaintGradientFn, forKeyedSubscript: "__CK_C_SET_PAINT_GRADIENT" as NSString)

        // Snapshots the source canvas (createPattern copies the image at call time). Returns 0 on failure.
        let createPatternFn: @convention(block) (Int, Int) -> Int = { [weak self] srcId, rep in
            guard let self = self, let src = self.canvas(for: srcId),
                  let image = src.copyCurrentImage() else { return 0 }
            let pid = self.nextPatternId
            self.nextPatternId += 1
            self.patterns[pid] = CanvasPattern(image: image, repetition: CanvasPatternRepetition(rawValue: rep) ?? .repeatBoth)
            return pid
        }
        jsCtx.setObject(createPatternFn, forKeyedSubscript: "__CK_C_CREATE_PATTERN" as NSString)

        CouchFastFunction.define(jsCtx, "__CK_C_RELEASE_PATTERN") { [weak self] args in
            guard let pid = args.int(0) else { return }
            self?.patterns[pid] = nil
        }

        // tx: [a, b, c, d, e, f] — the pattern's local transform (set by CanvasPattern.setTransform). Missing /
        // short / non-finite values collapse to identity, matching the JS-side `setTransform` fallback.
        let setPaintPatternFn: @convention(block) (Int, Bool, Int, JSValue) -> Void = { [weak self] id, isStroke, pid, txVal in
            guard let self = self, let cv = self.canvas(for: id), cv.recorder == nil,
                  let pattern = self.patterns[pid] else { return }
            let tx = CouchJSNumberList.read(txVal) ?? []
            if tx.count == 6, tx.allSatisfy({ $0.isFinite }) {
                pattern.transform = CGAffineTransform(
                    a: CGFloat(tx[0]), b: CGFloat(tx[1]),
                    c: CGFloat(tx[2]), d: CGFloat(tx[3]),
                    tx: CGFloat(tx[4]), ty: CGFloat(tx[5])
                )
            } else {
                pattern.transform = .identity
            }
            if isStroke { cv.state.strokePaint = .pattern(pattern) } else { cv.state.fillPaint = .pattern(pattern) }
        }
        jsCtx.setObject(setPaintPatternFn, forKeyedSubscript: "__CK_C_SET_PAINT_PATTERN" as NSString)
    }

    // MARK: Text (font + measure + fillText/strokeText)

    private func installTextBindings(into jsCtx: JSContext) {
        CouchFastFunction.define(jsCtx, "__CK_C_SET_FONT") { [weak self] args in
            guard let id = args.int(0), let family = args.string(1), let size = args.double(2), let weight = args.int(3), let italic = args.bool(4) else { return }
            guard let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordFont(family: family, size: size, weight: weight, italic: italic); return }
            cv.state.fontFamily = family
            cv.state.fontSize = size.isFinite && size > 0 ? size : 16.0
            cv.state.fontWeight = max(100, min(900, weight))
            cv.state.fontItalic = italic
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_TABULAR_NUMS") { [weak self] args in
            guard let id = args.int(0), let enabled = args.bool(1),
                  let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordTabularNums(enabled); return }
            cv.state.tabularNums = enabled
        }

        let loadFontFn: @convention(block) (String) -> Any? = { path in
            return CouchCanvasEngine.registerFont(at: path)
        }
        jsCtx.setObject(loadFontFn, forKeyedSubscript: "__CK_C_LOAD_FONT" as NSString)

        CouchFastFunction.define(jsCtx, "__CK_C_SET_LETTER_SPACING") { [weak self] args in
            guard let id = args.int(0), let px = args.double(1) else { return }
            guard let cv = self?.canvas(for: id), px.isFinite else { return }
            if let rec = cv.recorder { rec.recordLetterSpacing(px); return }
            cv.state.letterSpacing = px
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_TEXT_ALIGN") { [weak self] args in
            guard let id = args.int(0), let align = args.int(1),
                  let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordTextAlign(align); return }
            cv.state.textAlign = align
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_TEXT_BASELINE") { [weak self] args in
            guard let id = args.int(0), let baseline = args.int(1),
                  let cv = self?.canvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordTextBaseline(baseline); return }
            cv.state.textBaseline = baseline
        }

        let measureTextFn: @convention(block) (Int, String) -> Double = { [weak self] id, text in
            guard let cv = self?.canvas(for: id), !text.isEmpty else { return 0.0 }
            let activeState = cv.recorder?.state ?? cv.state
            let line = Self.makeTextLine(text, state: activeState, isStroke: false)
            return CTLineGetTypographicBounds(line, nil, nil, nil)
        }
        jsCtx.setObject(measureTextFn, forKeyedSubscript: "__CK_C_MEASURE_TEXT" as NSString)

        // Full TextMetrics relative to the current textAlign / textBaseline reference point:
        // [width, actualLeft, actualRight, actualAscent, actualDescent, fontAscent, fontDescent].
        let measureTextExFn: @convention(block) (Int, String) -> [Double] = { [weak self] id, text in
            guard let cv = self?.canvas(for: id) else { return [0, 0, 0, 0, 0, 0, 0] }
            let activeState = cv.recorder?.state ?? cv.state
            let line = Self.makeTextLine(text.isEmpty ? " " : text, state: activeState, isStroke: false)
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let typoWidth = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
            let width = text.isEmpty ? 0 : typoWidth
            let glyphs = text.isEmpty ? .zero : CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            let alignX = activeState.textAlign == 1 ? width * 0.5 : activeState.textAlign == 2 ? width : 0
            let refY: Double
            switch activeState.textBaseline {
            case 1: refY = Double(ascent)
            case 2: refY = Double(ascent - descent) * 0.5
            case 3: refY = -Double(descent)
            default: refY = 0
            }
            return [
                width,
                alignX - Double(glyphs.minX),
                Double(glyphs.maxX) - alignX,
                Double(glyphs.maxY) - refY,
                refY - Double(glyphs.minY),
                Double(ascent) - refY,
                Double(descent) + refY,
            ]
        }
        jsCtx.setObject(measureTextExFn, forKeyedSubscript: "__CK_C_MEASURE_TEXT_EX" as NSString)

        CouchFastFunction.define(jsCtx, "__CK_C_FILL_TEXT") { [weak self] args in
            guard let self = self, let id = args.int(0), let text = args.string(1), let x = args.double(2), let y = args.double(3), let maxWidth = args.double(4),
                  let cv = self.canvas(for: id) else { return }
            let mw = maxWidth.isNaN ? -1 : maxWidth
            if let rec = cv.recorder { rec.recordFillText(text, x: x, y: y, maxWidth: mw); return }
            self.measureRaster {
                cv.drawText(text, x: x, y: y, maxWidth: mw, isStroke: false)
            }
        }

        CouchFastFunction.define(jsCtx, "__CK_C_STROKE_TEXT") { [weak self] args in
            guard let self = self, let id = args.int(0), let text = args.string(1), let x = args.double(2), let y = args.double(3), let maxWidth = args.double(4),
                  let cv = self.canvas(for: id) else { return }
            let mw = maxWidth.isNaN ? -1 : maxWidth
            if let rec = cv.recorder { rec.recordStrokeText(text, x: x, y: y, maxWidth: mw); return }
            self.measureRaster {
                cv.drawText(text, x: x, y: y, maxWidth: mw, isStroke: true)
            }
        }
    }

    // MARK: Images (drawImage, toDataURL, QR codes, loadImage)

    private func installImageBindings(into jsCtx: JSContext) {
        CouchFastFunction.define(jsCtx, "__CK_C_DRAW_IMG") { [weak self] args in
            guard let dstId = args.int(0), let srcId = args.int(1), let sx = args.double(2), let sy = args.double(3), let sw = args.double(4), let sh = args.double(5), let dx = args.double(6), let dy = args.double(7), let dw = args.double(8), let dh = args.double(9) else { return }
            guard [sx, sy, sw, sh, dx, dy, dw, dh].allSatisfy({ $0.isFinite }),
                  let self = self,
                  let dst = self.canvas(for: dstId),
                  let src = self.canvas(for: srcId) else { return }
            if let rec = dst.recorder {
                rec.recordDrawImage(
                    srcId: srcId,
                    srcGeneration: src.generation,
                    sizing: CouchDrawCommand.ImageSizing(rawValue: args.int(10) ?? 9) ?? .cropped,
                    sx: sx, sy: sy, sw: sw, sh: sh,
                    dx: dx, dy: dy, dw: dw, dh: dh
                )
                return
            }
            self.measureRaster {
                dst.drawImage(from: src, sx: sx, sy: sy, sw: sw, sh: sh, dx: dx, dy: dy, dw: dw, dh: dh)
            }
        }

        // canvas.toDataURL(type, quality): PNG by default, JPEG for "image/jpeg" (flattened onto opaque black, as
        // browsers do). Unknown types fall back to PNG; an empty canvas returns "data:,".
        let toDataURLFn: @convention(block) (Int, String, Double) -> String = { [weak self] id, type, quality in
            guard let cv = self?.canvas(for: id), let image = cv.copyCurrentImage() else { return "data:," }
            let isJPEG = type.lowercased() == "image/jpeg"
            let output = NSMutableData()
            let uti = (isJPEG ? "public.jpeg" : "public.png") as CFString
            guard let dest = CGImageDestinationCreateWithData(output as CFMutableData, uti, 1, nil) else { return "data:," }
            if isJPEG {
                let w = image.width, h = image.height
                guard let flat = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                           space: CouchBitmapCanvas.colorSpace,
                                           bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return "data:," }
                flat.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
                flat.fill(CGRect(x: 0, y: 0, width: w, height: h))
                flat.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                guard let opaque = flat.makeImage() else { return "data:," }
                let q = (quality >= 0 && quality <= 1) ? quality : 0.92
                let props = [kCGImageDestinationLossyCompressionQuality: q] as CFDictionary
                CGImageDestinationAddImage(dest, opaque, props)
            } else {
                CGImageDestinationAddImage(dest, image, nil)
            }
            guard CGImageDestinationFinalize(dest) else { return "data:," }
            let mime = isJPEG ? "image/jpeg" : "image/png"
            return "data:\(mime);base64," + (output as Data).base64EncodedString()
        }
        jsCtx.setObject(toDataURLFn, forKeyedSubscript: "__CK_C_TO_DATA_URL" as NSString)

        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        let qrCache = CouchQRRasterCache()
        // Pack dark/light RGB as 24-bit ints (7 args instead of 11); the 11-arg @convention(block)
        // zeroed the 11th parameter (lb) under JSC, turning ivory/white QR backgrounds neon yellow.
        let drawQRFn: @convention(block) (Int, String, Double, Double, Double, Int, Int) -> Bool = {
            [weak self] id, text, x, y, size, darkRGB, lightRGB in
            guard let self else { return false }
            return self.measureRaster {
                let dr = (darkRGB >> 16) & 0xFF
                let dg = (darkRGB >> 8) & 0xFF
                let db = darkRGB & 0xFF
                let lr = (lightRGB >> 16) & 0xFF
                let lg = (lightRGB >> 8) & 0xFF
                let lb = lightRGB & 0xFF
                guard let cv = self.canvas(for: id), cv.recorder == nil, let c = cv.ctx,
                      !text.isEmpty, x.isFinite, y.isFinite, size.isFinite, size > 0,
                      let data = text.data(using: .utf8) else { return false }
                let cacheSize = Int(exactly: size.rounded())
                let cgImg: CGImage
                if let cacheSize, let cached = qrCache.image(for: data, size: cacheSize, dark: darkRGB, light: lightRGB) {
                    self.qrCacheHitCount &+= 1
                    cgImg = cached
                } else {
                    guard let qrFilter = CIFilter(name: "CIQRCodeGenerator") else { return false }
                    qrFilter.setValue(data, forKey: "inputMessage")
                    qrFilter.setValue("M", forKey: "inputCorrectionLevel")
                    guard let rawQR = qrFilter.outputImage else { return false }

                    let colored: CIImage
                    if let falseColor = CIFilter(name: "CIFalseColor") {
                        falseColor.setValue(rawQR, forKey: kCIInputImageKey)
                        falseColor.setValue(CIColor(red: CGFloat(dr) / 255.0, green: CGFloat(dg) / 255.0, blue: CGFloat(db) / 255.0), forKey: "inputColor0")
                        falseColor.setValue(CIColor(red: CGFloat(lr) / 255.0, green: CGFloat(lg) / 255.0, blue: CGFloat(lb) / 255.0), forKey: "inputColor1")
                        colored = falseColor.outputImage ?? rawQR
                    } else {
                        colored = rawQR
                    }

                    guard let fresh = ciContext.createCGImage(colored, from: colored.extent) else { return false }
                    if let cacheSize {
                        qrCache.insert(fresh, for: data, size: cacheSize, dark: darkRGB, light: lightRGB)
                    }
                    cgImg = fresh
                }
                cv.ensureBackSynced()
                c.saveGState()
                c.interpolationQuality = .none
                c.setAllowsAntialiasing(false)
                c.setShouldAntialias(false)
                // Draw quiet-zone background + crisp pixel-exact QR modules
                let pad = max(4.0, (size * 0.08).rounded())
                c.setFillColor(red: CGFloat(lr) / 255.0, green: CGFloat(lg) / 255.0, blue: CGFloat(lb) / 255.0, alpha: 1.0)
                c.fill(CGRect(x: x, y: y, width: size, height: size))
                let inner = size - pad * 2.0
                c.translateBy(x: CGFloat(x + pad), y: CGFloat(y + pad + inner))
                c.scaleBy(x: 1, y: -1)
                c.draw(cgImg, in: CGRect(x: 0, y: 0, width: inner, height: inner))
                c.restoreGState()
                c.setAllowsAntialiasing(cv.state.smooth)
                c.setShouldAntialias(cv.state.smooth)
                cv.markDirty()
                return true
            }
        }
        jsCtx.setObject(drawQRFn, forKeyedSubscript: "__CK_C_DRAW_QR" as NSString)

        // (dataUrl, raw): raw skips colorspace conversion (WebGL's UNPACK_COLORSPACE_CONVERSION_WEBGL = NONE).
        let loadImageFn: @convention(block) (String, Bool) -> [Int] = { [weak self] dataUrl, raw in
            self?.loadImageFromDataURL(dataUrl, raw: raw) ?? []
        }
        jsCtx.setObject(loadImageFn, forKeyedSubscript: "__CK_C_LOAD_IMAGE" as NSString)
    }

    // MARK: Pixels (putImageData / getImageData)

    private func installPixelBindings(into jsCtx: JSContext) {
        // Zero-copy raw typed-array pointer transfer for putImageData (supports 3-arg and 7-arg dirty-rect!)
        // Any typed array is read as bytes, without assuming 4-byte alignment. Rect arguments are clamped to the
        // Int32 range the shim sends, so the clipping arithmetic below cannot overflow.
        let putImgFn: @convention(block) (Int, JSValue, Int, Int, Int, Int, Int, Int, Int, Int) -> Void = {
            [weak self, weak jsCtx] id, arrVal, sw0, sh0, dx0, dy0, dirtyX, dirtyY, dirtyW, dirtyH in
            guard let self = self,
                  let cv = self.canvas(for: id),
                  cv.recorder == nil,
                  let dst32 = cv.pixels32,
                  let ctxRef = jsCtx?.jsGlobalContextRef,
                  let src = CouchTypedArrayBytes(ctxRef, arrVal.jsValueRef) else { return }
            let srcLen = src.byteCount
            let cw = cv.width, ch = cv.height
            let sw = Self.clampRectArg(sw0), sh = Self.clampRectArg(sh0)
            let dx = Self.clampRectArg(dx0), dy = Self.clampRectArg(dy0)
            guard sw > 0, sh > 0, cw > 0, ch > 0 else { return }
            var dX = Self.clampRectArg(dirtyX), dY = Self.clampRectArg(dirtyY)
            var dW = Self.clampRectArg(dirtyW), dH = Self.clampRectArg(dirtyH)
            if dW < 0 { dX += dW; dW = -dW }
            if dH < 0 { dY += dH; dH = -dH }
            let maxPx = srcLen >> 2
            let maxRows = min(sh, maxPx / sw)
            let syStart = max(0, max(dY, -dy))
            let syEnd = min(maxRows, min(dY + dH, ch - dy))
            let sxStart = max(0, max(dX, -dx))
            let sxEnd = min(sw, min(dX + dW, cw - dx))
            guard syStart < syEnd, sxStart < sxEnd else { return }
            self.measureRaster {
                if dx + sxStart == 0 && dy + syStart == 0 && dx + sxEnd == cw && dy + syEnd == ch {
                    cv.needsSyncFromFront = false
                } else {
                    cv.ensureBackSynced()
                }
                let count = sxEnd - sxStart
                for sy in syStart..<syEnd {
                    let sRow = UnsafeRawPointer(src.base) + (sy * sw + sxStart) * 4
                    let dRow = dst32 + (dy + sy) * cw + (dx + sxStart)
                    for i in 0..<count {
                        let px = sRow.loadUnaligned(fromByteOffset: i * 4, as: UInt32.self)
                        let a = Int(px >> 24)
                        if a == 255 {
                            dRow[i] = px
                        } else if a == 0 {
                            dRow[i] = 0
                        } else {
                            let r = Int(px & 0xFF)
                            let g = Int((px >> 8) & 0xFF)
                            let b = Int((px >> 16) & 0xFF)
                            let pr = UInt32((r * a + 127) / 255)
                            let pg = UInt32((g * a + 127) / 255)
                            let pb = UInt32((b * a + 127) / 255)
                            dRow[i] = pr | (pg << 8) | (pb << 16) | (UInt32(a) << 24)
                        }
                    }
                }
                cv.markDirty()
            }
        }
        jsCtx.setObject(putImgFn, forKeyedSubscript: "__CK_C_PUT_IMG" as NSString)

        // Zero-copy raw typed-array pointer transfer for getImageData (unpremultiplies RGBA unless `premultiplied`,
        // which hands back the stored premultiplied texels exactly, as WebGL's UNPACK_PREMULTIPLY_ALPHA wants).
        // Any typed array is written as bytes, without assuming 4-byte alignment; rect arguments are clamped as
        // in putImageData.
        // Returns true when the whole rect lay inside the canvas and the array held it.
        let getImgFn: @convention(block) (Int, JSValue, Int, Int, Int, Int, Bool) -> Bool = {
            [weak self, weak jsCtx] id, arrVal, sxArg, syArg, wArg, hArg, premultiplied in
            guard let self = self,
                  let cv = self.canvas(for: id),
                  let ctxRef = jsCtx?.jsGlobalContextRef,
                  let dst = CouchTypedArrayBytes(ctxRef, arrVal.jsValueRef) else { return false }
            let sx0 = Self.clampRectArg(sxArg), sy0 = Self.clampRectArg(syArg)
            let w = Self.clampRectArg(wArg), h = Self.clampRectArg(hArg)
            return cv.withReadPixels32 { src32 -> Bool in
                guard let src32 = src32 else { return false }
                let dstLen = dst.byteCount
                let cw = cv.width, ch = cv.height
                guard w > 0, h > 0, cw > 0, ch > 0 else { return false }
                let maxPx = dstLen >> 2
                let maxRows = min(h, maxPx / w)
                let yStart = max(0, -sy0)
                let yEnd = min(maxRows, ch - sy0)
                let xStart = max(0, -sx0)
                let xEnd = min(w, cw - sx0)
                guard yStart < yEnd, xStart < xEnd else { return false }
                let count = xEnd - xStart
                for y in yStart..<yEnd {
                    let sRow = src32 + (sy0 + y) * cw + (sx0 + xStart)
                    let dRow = dst.base + (y * w + xStart) * 4
                    if premultiplied {
                        dRow.copyMemory(from: sRow, byteCount: count * 4)
                        continue
                    }
                    for i in 0..<count {
                        let px = sRow[i]
                        let a = Int(px >> 24)
                        if a == 255 {
                            dRow.storeBytes(of: px, toByteOffset: i * 4, as: UInt32.self)
                        } else if a == 0 {
                            dRow.storeBytes(of: 0, toByteOffset: i * 4, as: UInt32.self)
                        } else {
                            // Round to nearest, as the WebGL upload path (CouchGLPixels.c) does.
                            let r = min(255, (Int(px & 0xFF) * 255 + a / 2) / a)
                            let g = min(255, (Int((px >> 8) & 0xFF) * 255 + a / 2) / a)
                            let b = min(255, (Int((px >> 16) & 0xFF) * 255 + a / 2) / a)
                            dRow.storeBytes(of: UInt32(r) | (UInt32(g) << 8) | (UInt32(b) << 16) | (UInt32(a) << 24),
                                            toByteOffset: i * 4, as: UInt32.self)
                        }
                    }
                }
                return yStart == 0 && yEnd == h && xStart == 0 && xEnd == w
            }
        }
        jsCtx.setObject(getImgFn, forKeyedSubscript: "__CK_C_GET_IMG" as NSString)

        let setDevOverlayFn: @convention(block) (Int) -> Void = { [weak self] id in
            self?.setDevOverlayCanvas(id)
        }
        jsCtx.setObject(setDevOverlayFn, forKeyedSubscript: "__CK_C_SET_DEV_OVERLAY" as NSString)
    }

    // MARK: Static Draw Lists (beginDrawList / endDrawList / drawList / dispose)

    private func installDrawListBindings(into jsCtx: JSContext) {
        let beginFn: @convention(block) (Int) -> Bool = { [weak self] canvasId in
            return self?.beginDrawList(canvasId: canvasId) ?? false
        }
        jsCtx.setObject(beginFn, forKeyedSubscript: "__CK_C_DRAW_LIST_BEGIN" as NSString)

        CouchFastFunction.define(jsCtx, "__CK_C_DRAW_LIST_OVERFLOW") { [weak self] args in
            guard let id = args.int(0) else { return }
            self?.canvas(for: id)?.recorder?.stopForOverflow()
        }

        let saveFn: @convention(block) (Int) -> Bool = { [weak self] canvasId in
            guard let rec = self?.canvas(for: canvasId)?.recorder else { return false }
            rec.recordSave()
            return !rec.overflowed && !rec.invalidated
        }
        jsCtx.setObject(saveFn, forKeyedSubscript: "__CK_C_DRAW_LIST_SAVE" as NSString)

        let canRecordFn: @convention(block) (Int, Double, Double) -> Bool = { [weak self] canvasId, neededCmds, neededWords in
            guard let rec = self?.canvas(for: canvasId)?.recorder,
                  !neededCmds.isNaN, !neededWords.isNaN,
                  neededCmds >= 0, neededWords >= 0 else { return false }
            let cmds = neededCmds > Double(CouchDrawList.maxCommandsPerList)
                ? CouchDrawList.maxCommandsPerList + 1
                : Int(neededCmds.rounded(.up))
            let words = neededWords > Double(CouchDrawList.maxPathWordsPerList)
                ? CouchDrawList.maxPathWordsPerList + 1
                : Int(neededWords.rounded(.up))
            return rec.canRecord(commands: cmds, pathWords: words)
        }
        jsCtx.setObject(canRecordFn, forKeyedSubscript: "__CK_C_DRAW_LIST_CAN_RECORD" as NSString)

        let endFn: @convention(block) (Int) -> [Int] = { [weak self] canvasId in
            guard let list = self?.endDrawList(canvasId: canvasId) else { return [] }
            return [list.id, list.commandCount]
        }
        jsCtx.setObject(endFn, forKeyedSubscript: "__CK_C_DRAW_LIST_END" as NSString)

        let exactSafeInt: (Double, Double) -> Int? = { d, minVal in
            guard d.isFinite, d >= minVal, d <= Double(CouchDrawList.maxListId), d.rounded(.towardZero) == d else { return nil }
            return Int(d)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_DRAW_LIST_PLAY") { [weak self] args in
            guard let self = self,
                  let canvasIdD = args.double(0), let canvasId = exactSafeInt(canvasIdD, 0),
                  let listIdD = args.double(1), let listId = exactSafeInt(listIdD, 1) else { return }
            let dx: Double
            if args.count > 2 {
                guard let parsed = args.double(2) else { return }
                dx = parsed
            } else {
                dx = 0.0
            }
            let dy: Double
            if args.count > 3 {
                guard let parsed = args.double(3) else { return }
                dy = parsed
            } else {
                dy = 0.0
            }
            guard dx.isFinite, dy.isFinite else { return }
            self.measureRaster {
                self.replayDrawList(id: listId, on: canvasId, dx: dx, dy: dy)
            }
        }

        CouchFastFunction.define(jsCtx, "__CK_C_DRAW_LIST_RELEASE") { [weak self] args in
            guard let listIdD = args.double(0), let listId = exactSafeInt(listIdD, 1) else { return }
            self?.releaseDrawList(id: listId)
        }
    }

    /// Clamps a JS-supplied pixel coordinate or size to the Int32 range, which every valid caller stays within.
    @inline(__always)
    static func clampRectArg(_ v: Int) -> Int {
        return max(Int(Int32.min), min(Int(Int32.max), v))
    }
}

/// The bytes behind a JS typed array, for bridge calls that read or write it directly. Only a real typed array
/// is accepted (not a DataView, ArrayBuffer, plain array or other object); `base` already includes the view's
/// byte offset and `byteCount` is the view's length, so nothing past the view is reachable.
struct CouchTypedArrayBytes {
    let base: UnsafeMutableRawPointer
    let byteCount: Int
    let type: JSTypedArrayType

    init?(_ ctx: JSContextRef, _ value: JSValueRef) {
        let type = JSValueGetTypedArrayType(ctx, value, nil)
        guard type != kJSTypedArrayTypeNone, type != kJSTypedArrayTypeArrayBuffer,
              let obj = JSValueToObject(ctx, value, nil) else { return nil }
        // Offset and length first: the bytes pointer is only valid until the next JSC call.
        let offset = JSObjectGetTypedArrayByteOffset(ctx, obj, nil)
        let length = JSObjectGetTypedArrayByteLength(ctx, obj, nil)
        guard length > 0, let raw = JSObjectGetTypedArrayBytesPtr(ctx, obj, nil) else { return nil }
        self.base = raw + offset
        self.byteCount = length
        self.type = type
    }
}

/// Reads a JS array or typed array of numbers for a bridge call. `undefined` and `null` read as empty. Anything
/// else that is not an array, an element that is not a number or boolean, or more than `maxCount` elements
/// rejects the whole value (nil), so the call is ignored.
enum CouchJSNumberList {
    static let maxCount = 65_536

    static func read(_ value: JSValue) -> [Double]? {
        guard let ctx = value.context?.jsGlobalContextRef else { return nil }
        let ref = value.jsValueRef
        if JSValueIsUndefined(ctx, ref) || JSValueIsNull(ctx, ref) { return [] }
        let typed = JSValueGetTypedArrayType(ctx, ref, nil)
        let isTyped = typed != kJSTypedArrayTypeNone && typed != kJSTypedArrayTypeArrayBuffer
        guard isTyped || JSValueIsArray(ctx, ref), let obj = JSValueToObject(ctx, ref, nil) else { return nil }
        let length: Double
        if isTyped {
            length = Double(JSObjectGetTypedArrayLength(ctx, obj, nil))
        } else {
            var exc: JSValueRef?
            let name = JSStringCreateWithUTF8CString("length")
            let lengthVal = JSObjectGetProperty(ctx, obj, name, &exc)
            JSStringRelease(name)
            guard exc == nil else { return nil }
            length = JSValueToNumber(ctx, lengthVal, &exc)
            guard exc == nil else { return nil }
        }
        guard length >= 0, length <= Double(maxCount), length.rounded(.towardZero) == length else { return nil }
        let count = Int(length)
        var out: [Double] = []
        out.reserveCapacity(count)
        for i in 0..<count {
            var exc: JSValueRef?
            guard let element = JSObjectGetPropertyAtIndex(ctx, obj, UInt32(i), &exc), exc == nil else { return nil }
            if JSValueIsNumber(ctx, element) {
                out.append(JSValueToNumber(ctx, element, nil))
            } else if JSValueIsBoolean(ctx, element) {
                out.append(JSValueToBoolean(ctx, element) ? 1 : 0)
            } else {
                return nil
            }
        }
        return out
    }
}
