import Foundation
import CoreGraphics
import JavaScriptCore

// MARK: - Graphics State Bridge Bindings (Color, Line, Transform, Composite, Shadow, Filter)

extension CouchCanvasEngine {
    func installStateBindings(into jsCtx: JSContext) {
        installStyleAndCompositeBindings(into: jsCtx)
        installTransformAndStackBindings(into: jsCtx)
        installLineStyleBindings(into: jsCtx)
        installShadowAndFilterBindings(into: jsCtx)
    }

    private func installStyleAndCompositeBindings(into jsCtx: JSContext) {
        CouchFastFunction.define(jsCtx, "__CK_C_SET_FILL") { [weak self] args in
            guard let id = args.int(0), let r = args.int(1), let g = args.int(2), let b = args.int(3), let a = args.int(4),
                  let self else { return }
            self.drawBatchCounters.directCrossings &+= 1
            self.applyFillStyle(id, r, g, b, a)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_STROKE") { [weak self] args in
            guard let id = args.int(0), let r = args.int(1), let g = args.int(2), let b = args.int(3), let a = args.int(4),
                  let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordStrokeStyle(r: r, g: g, b: b, a: a); return }
            cv.setStroke(r: r, g: g, b: b, a: a)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_LW") { [weak self] args in
            guard let id = args.int(0), let lw = args.double(1),
                  lw > 0, lw.isFinite, let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordLineWidth(lw); return }
            cv.setLineWidth(lw)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_ALPHA") { [weak self] args in
            guard let id = args.int(0), let a = args.double(1), let self else { return }
            self.drawBatchCounters.directCrossings &+= 1
            self.applyGlobalAlpha(id, a)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_COMP") { [weak self] args in
            guard let id = args.int(0), let op = args.int(1),
                  let cv = self?.stateCanvas(for: id), let composite = CanvasCompositeOperation(rawValue: op) else { return }
            if let rec = cv.recorder { rec.recordComposite(composite); return }
            cv.setComposite(composite)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_SMOOTH") { [weak self] args in
            guard let id = args.int(0), let on = args.bool(1),
                  let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordImageSmoothing(on); return }
            cv.setSmoothing(on)
        }
    }

    private func installTransformAndStackBindings(into jsCtx: JSContext) {
        CouchFastFunction.define(jsCtx, "__CK_C_SAVE") { [weak self] args in
            guard let id = args.int(0), let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordSave(); return }
            cv.saveLiveState()
        }

        CouchFastFunction.define(jsCtx, "__CK_C_RESTORE") { [weak self] args in
            guard let id = args.int(0), let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordRestore(); return }
            cv.restoreLiveState()
        }

        CouchFastFunction.define(jsCtx, "__CK_C_RESET") { [weak self] args in
            guard let self = self, let id = args.int(0), let cv = self.stateCanvas(for: id) else { return }
            if cv.recorder != nil { return }
            guard self.resident == nil || self.acquireCPU(id, overwrite: true) else { return }
            guard let c = cv.ctx else { return }
            while cv.stateStack.popLast() != nil { c.restoreGState() }
            c.resetClip()
            cv.state = CouchBitmapCanvas.GState()
            cv.pathStash.removeAll(keepingCapacity: true)
            cv.clearLogicalPathState()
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
                  let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder {
                if x.isFinite, y.isFinite { rec.recordTranslate(x: x, y: y) }
                return
            }
            cv.translate(x: x, y: y)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SCALE") { [weak self] args in
            guard let id = args.int(0), let x = args.double(1), let y = args.double(2),
                  let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder {
                if x.isFinite, y.isFinite { rec.recordScale(x: x, y: y) }
                return
            }
            cv.scale(x: x, y: y)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_ROTATE") { [weak self] args in
            guard let id = args.int(0), let a = args.double(1),
                  let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder {
                if a.isFinite { rec.recordRotate(a) }
                return
            }
            cv.rotate(a)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_TRANSFORM") { [weak self] args in
            guard let id = args.int(0), let a = args.double(1), let b = args.double(2), let c = args.double(3), let d = args.double(4), let e = args.double(5), let f = args.double(6),
                  let cv = self?.stateCanvas(for: id) else { return }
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
                  let cv = self?.stateCanvas(for: id) else { return }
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
            guard let cv = self?.stateCanvas(for: id) else { return [1, 0, 0, 1, 0, 0] }
            let m = (cv.recorder?.state ?? cv.state).ctm
            return [Double(m.a), Double(m.b), Double(m.c), Double(m.d), Double(m.tx), Double(m.ty)]
        }
        jsCtx.setObject(getTransformFn, forKeyedSubscript: "__CK_C_GET_TRANSFORM" as NSString)
    }

    private func installLineStyleBindings(into jsCtx: JSContext) {
        CouchFastFunction.define(jsCtx, "__CK_C_SET_LINE_CAP") { [weak self] args in
            guard let id = args.int(0), let cap = args.int(1) else { return }
            guard let cv = self?.stateCanvas(for: id) else { return }
            let value: CGLineCap = cap == 1 ? .round : cap == 2 ? .square : .butt
            if let rec = cv.recorder { rec.recordLineCap(value); return }
            cv.state.lineCap = value
            cv.ctx?.setLineCap(value)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_LINE_JOIN") { [weak self] args in
            guard let id = args.int(0), let join = args.int(1) else { return }
            guard let cv = self?.stateCanvas(for: id) else { return }
            let value: CGLineJoin = join == 1 ? .round : join == 2 ? .bevel : .miter
            if let rec = cv.recorder { rec.recordLineJoin(value); return }
            cv.state.lineJoin = value
            cv.ctx?.setLineJoin(value)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_SET_MITER") { [weak self] args in
            guard let id = args.int(0), let limit = args.double(1) else { return }
            guard let cv = self?.stateCanvas(for: id), limit > 0, limit.isFinite else { return }
            if let rec = cv.recorder { rec.recordMiterLimit(limit); return }
            cv.setMiterLimit(limit)
        }

        let setDashFn: @convention(block) (Int, JSValue, JSValue) -> Void = { [weak self] id, segmentsVal, offsetVal in
            guard let cv = self?.stateCanvas(for: id),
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
                  let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordLineDashOffset(offset); return }
            cv.state.lineDashOffset = offset
            if let c = cv.ctx { cv.applyLineDash(c) }
        }
    }

    private func installShadowAndFilterBindings(into jsCtx: JSContext) {
        CouchFastFunction.define(jsCtx, "__CK_C_SET_SHADOW") { [weak self] args in
            guard let id = args.int(0), let blur = args.double(1), let ox = args.double(2), let oy = args.double(3), let r = args.int(4), let g = args.int(5), let b = args.int(6), let a = args.int(7) else { return }
            guard let cv = self?.stateCanvas(for: id), cv.recorder == nil, blur.isFinite, blur >= 0, ox.isFinite, oy.isFinite else { return }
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
            guard let cv = self?.stateCanvas(for: id), cv.recorder == nil,
                  let encoded = CouchJSNumberList.read(encodedVal) else { return }
            cv.state.filter = encoded.isEmpty ? nil : CanvasFilter(encoded: encoded)
        }
        jsCtx.setObject(setFilterFn, forKeyedSubscript: "__CK_C_SET_FILTER" as NSString)
    }
}
