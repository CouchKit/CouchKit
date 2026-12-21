import Foundation
import CoreGraphics
import JavaScriptCore

// MARK: - Path, Clip & Rect Bridge Bindings

extension CouchCanvasEngine {
    func installPathBindings(into jsCtx: JSContext) {
        installPathGeometryBindings(into: jsCtx)
        installClipBinding(into: jsCtx)
        installArcAndRoundRectBindings(into: jsCtx)
        installPathBatchBinding(into: jsCtx)
        installPathPaintAndRectBindings(into: jsCtx)
    }

    private func installPathGeometryBindings(into jsCtx: JSContext) {
        let beginPathFn: @convention(block) (Int) -> Void = { [weak self] id in
            guard let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([1]); return }
            cv.pathBegin()
        }
        jsCtx.setObject(beginPathFn, forKeyedSubscript: "__CK_C_BEGIN_PATH" as NSString)

        let moveToFn: @convention(block) (Int, Double, Double) -> Void = { [weak self] id, x, y in
            guard let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([2, x, y]); return }
            cv.pathMoveTo(x: x, y: y)
        }
        jsCtx.setObject(moveToFn, forKeyedSubscript: "__CK_C_MOVE_TO" as NSString)

        let lineToFn: @convention(block) (Int, Double, Double) -> Void = { [weak self] id, x, y in
            guard let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([3, x, y]); return }
            cv.pathLineTo(x: x, y: y)
        }
        jsCtx.setObject(lineToFn, forKeyedSubscript: "__CK_C_LINE_TO" as NSString)

        let quadToFn: @convention(block) (Int, Double, Double, Double, Double) -> Void = { [weak self] id, cpx, cpy, x, y in
            guard let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([5, cpx, cpy, x, y]); return }
            cv.pathQuadTo(cpx: cpx, cpy: cpy, x: x, y: y)
        }
        jsCtx.setObject(quadToFn, forKeyedSubscript: "__CK_C_QUAD_TO" as NSString)

        let bezierToFn: @convention(block) (Int, Double, Double, Double, Double, Double, Double) -> Void = {
            [weak self] id, c1x, c1y, c2x, c2y, x, y in
            guard let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([6, c1x, c1y, c2x, c2y, x, y]); return }
            cv.pathBezierTo(c1x: c1x, c1y: c1y, c2x: c2x, c2y: c2y, x: x, y: y)
        }
        jsCtx.setObject(bezierToFn, forKeyedSubscript: "__CK_C_BEZIER_TO" as NSString)

        let arcToFn: @convention(block) (Int, Double, Double, Double, Double, Double) -> Void = { [weak self] id, x1, y1, x2, y2, r in
            guard let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([7, x1, y1, x2, y2, r]); return }
            cv.pathArcTo(x1: x1, y1: y1, x2: x2, y2: y2, r: r)
        }
        jsCtx.setObject(arcToFn, forKeyedSubscript: "__CK_C_ARC_TO" as NSString)

        let closePathFn: @convention(block) (Int) -> Void = { [weak self] id in
            guard let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([4]); return }
            cv.pathClose()
        }
        jsCtx.setObject(closePathFn, forKeyedSubscript: "__CK_C_CLOSE_PATH" as NSString)

        let rectFn: @convention(block) (Int, Double, Double, Double, Double) -> Void = { [weak self] id, x, y, w, h in
            guard let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([8, x, y, w, h]); return }
            cv.pathRect(x: x, y: y, w: w, h: h)
        }
        jsCtx.setObject(rectFn, forKeyedSubscript: "__CK_C_RECT" as NSString)
    }

    private func installArcAndRoundRectBindings(into jsCtx: JSContext) {
        let arcFn: @convention(block) (Int, Double, Double, Double, Double, Double, Bool) -> Void = { [weak self] id, cx, cy, r, sa, ea, ccw in
            guard let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([9, cx, cy, r, sa, ea, ccw ? 1 : 0]); return }
            cv.pathArc(cx: cx, cy: cy, r: r, sa: sa, ea: ea, ccw: ccw)
        }
        jsCtx.setObject(arcFn, forKeyedSubscript: "__CK_C_ARC" as NSString)

        let ellipseFn: @convention(block) (Int, Double, Double, Double, Double, Double, Double, Double, Bool) -> Void = {
            [weak self] id, cx, cy, rx, ry, rot, sa, ea, ccw in
            guard let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([10, cx, cy, rx, ry, rot, sa, ea, ccw ? 1 : 0]); return }
            cv.pathEllipse(cx: cx, cy: cy, rx: rx, ry: ry, rot: rot, sa: sa, ea: ea, ccw: ccw)
        }
        jsCtx.setObject(ellipseFn, forKeyedSubscript: "__CK_C_ELLIPSE" as NSString)

        let roundRectFn: @convention(block) (Int, Double, Double, Double, Double, Double) -> Void = { [weak self] id, x, y, w, h, radius in
            guard let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([11, x, y, w, h, radius]); return }
            cv.pathRoundRect(x: x, y: y, w: w, h: h, radius: radius)
        }
        jsCtx.setObject(roundRectFn, forKeyedSubscript: "__CK_C_ROUND_RECT" as NSString)

        // Per-corner roundRect (top-left, top-right, bottom-right, bottom-left), with Canvas2D radius scaling and
        // negative-size flipping.
        let roundRect4Fn: @convention(block) (Int, Double, Double, Double, Double, Double, Double, Double, Double) -> Void = {
            [weak self] id, x0, y0, w0, h0, tl0, tr0, br0, bl0 in
            guard let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathBatch([12, x0, y0, w0, h0, tl0, tr0, br0, bl0]); return }
            cv.pathRoundRect4(x: x0, y: y0, w: w0, h: h0, tl: tl0, tr: tr0, br: br0, bl: bl0)
        }
        jsCtx.setObject(roundRect4Fn, forKeyedSubscript: "__CK_C_ROUND_RECT4" as NSString)
    }

    private func installClipBinding(into jsCtx: JSContext) {
        // rule: 0 = nonzero, 1 = evenodd.
        CouchFastFunction.define(jsCtx, "__CK_C_CLIP") { [weak self] args in
            guard let id = args.int(0), let rule = args.int(1) else { return }
            guard let self, let cv = self.stateCanvas(for: id), cv.recorder == nil else { return }
            self.applyClip(to: cv, rule: rule)
        }
    }

    private func applyClip(to cv: CouchBitmapCanvas, rule: Int) {
        cv.state.reflectionClip = nil
        cv.state.reflectionOuterClip = nil
        let priorCoverageClips = cv.state.coverageClips
        cv.state.coverageClips = nil
        let priorRectClip = cv.state.hasClipRect ? cv.state.reflectionRectClip : nil
        cv.state.reflectionRectClip = nil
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
        let wasClipped = cv.state.clipped
        cv.state.convexClip = nil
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
            if !wasClipped, !cv.state.hasClipRect, discovery?.options.clippedDraws == true, let p = saved {
                let toDevice = c.ctm.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(cv.height)))
                cv.state.convexClip = ConvexClip(path: p, toDevice: toDevice)
            }
            let fillRule: CGPathFillRule = rule == 1 ? .evenOdd : .winding
            if !wasClipped, !cv.state.hasClipRect, discovery?.options.reflections == true, let saved {
                cv.state.reflectionClip = (saved, c.ctm, fillRule)
            } else if discovery?.reflectionCoverage == true, let saved {
                if !wasClipped, cv.state.hasClipRect {
                    cv.state.reflectionRectClip = (saved, c.ctm, fillRule)
                } else if wasClipped, !cv.state.hasClipRect, let outer = priorRectClip {
                    cv.state.reflectionOuterClip = outer
                    cv.state.reflectionClip = (saved, c.ctm, fillRule)
                }
            }
            if let discovery, discovery.options.fastFills || discovery.options.lighterRoutes,
               let clips = priorCoverageClips, clips.count < 2,
               let saved, let clip = MetalCoveragePath(saved, c.ctm, fillRule, smooth: cv.state.smooth) {
                cv.state.coverageClips = clips + [clip]
            }
            cv.syncCGPaintIfNeeded()
            c.clip(using: fillRule)
            if let p = saved { c.addPath(p) }
        }
    }

    private func installPathPaintAndRectBindings(into jsCtx: JSContext) {
        CouchFastFunction.define(jsCtx, "__CK_C_FILL") { [weak self] args in
            guard let self = self, let id = args.int(0), let rule = args.int(1),
                  let cv = self.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordFill(evenOdd: rule == 1); return }
            self.executeFillPath(cv, rule: rule == 1 ? .evenOdd : .winding, measure: true)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_STROKE") { [weak self] args in
            guard let self = self, let id = args.int(0),
                  let cv = self.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordStroke(); return }
            self.executeStrokePath(cv, measure: true)
        }

        // isPointInPath / isPointInStroke take canvas-pixel coordinates (unaffected by the CTM); CoreGraphics
        // takes a user-space point, so map through the context's live CTM from its y-up base space.
        let userPoint: (CouchBitmapCanvas, CGContext, Double, Double) -> CGPoint = { cv, c, x, y in
            let base = CGPoint(x: x, y: Double(cv.height) - y)
            return base.applying(c.ctm.inverted())
        }

        let isPointInPathFn: @convention(block) (Int, Double, Double, Int) -> Bool = { [weak self] id, x, y, rule in
            guard let cv = self?.stateCanvas(for: id), cv.recorder == nil, !cv.state.singular,
                  let c = cv.ctx, CouchBitmapCanvas.isCGCoord(x), CouchBitmapCanvas.isCGCoord(y),
                  !c.isPathEmpty else { return false }
            let pt = userPoint(cv, c, x, y)
            guard CouchBitmapCanvas.isCGCoord(Double(pt.x)), CouchBitmapCanvas.isCGCoord(Double(pt.y)) else { return false }
            return c.pathContains(pt, mode: rule == 1 ? .eoFill : .fill)
        }
        jsCtx.setObject(isPointInPathFn, forKeyedSubscript: "__CK_C_IS_POINT_IN_PATH" as NSString)

        let isPointInStrokeFn: @convention(block) (Int, Double, Double) -> Bool = { [weak self] id, x, y in
            guard let cv = self?.stateCanvas(for: id), cv.recorder == nil, cv.state.canUseCGTransform,
                  let c = cv.ctx, CouchBitmapCanvas.isCGCoord(x), CouchBitmapCanvas.isCGCoord(y),
                  !c.isPathEmpty else { return false }
            let pt = userPoint(cv, c, x, y)
            guard CouchBitmapCanvas.isCGCoord(Double(pt.x)), CouchBitmapCanvas.isCGCoord(Double(pt.y)) else { return false }
            return c.pathContains(pt, mode: .stroke)
        }
        jsCtx.setObject(isPointInStrokeFn, forKeyedSubscript: "__CK_C_IS_POINT_IN_STROKE" as NSString)

        CouchFastFunction.define(jsCtx, "__CK_C_PATH_STASH") { [weak self] args in
            guard let id = args.int(0), let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathStash(); return }
            cv.stashCurrentPath()
        }

        CouchFastFunction.define(jsCtx, "__CK_C_PATH_UNSTASH") { [weak self] args in
            guard let id = args.int(0), let cv = self?.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordPathUnstash(); return }
            cv.unstashCurrentPath()
        }

        CouchFastFunction.define(jsCtx, "__CK_C_CLEAR_RECT") { [weak self] args in
            guard let self = self, let id = args.int(0), let x = args.double(1), let y = args.double(2), let w = args.double(3), let h = args.double(4),
                  let cv = self.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordClearRect(x: x, y: y, w: w, h: h); return }
            self.executeClearRect(cv, x, y, w, h, measure: true)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_FILL_RECT") { [weak self] args in
            guard let self = self, let id = args.int(0), let x = args.double(1), let y = args.double(2), let w = args.double(3), let h = args.double(4) else { return }
            self.drawBatchCounters.directCrossings &+= 1
            guard let cv = self.stateCanvas(for: id) else { return }
            var fillStates: [Int: ImmediateMetalSession.FillState]?
            self.applyFillRect(cv, x, y, w, h, fillStates: &fillStates)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_STROKE_RECT") { [weak self] args in
            guard let self = self, let id = args.int(0), let x = args.double(1), let y = args.double(2), let w = args.double(3), let h = args.double(4),
                  let cv = self.stateCanvas(for: id) else { return }
            if let rec = cv.recorder { rec.recordStrokeRect(x: x, y: y, w: w, h: h); return }
            self.executeStrokeRect(cv, x, y, w, h, measure: true)
        }
    }
}
