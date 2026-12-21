import Foundation
import CoreGraphics
import JavaScriptCore

// MARK: - Paint Bridge Bindings (Gradients + Patterns)

extension CouchCanvasEngine {
    func installPaintBindings(into jsCtx: JSContext) {
        installLegacyGradientBindings(into: jsCtx)
        installPaintStateBindings(into: jsCtx)
    }

    // Legacy one-shot gradient bindings (pre-paint-state shims). The bundled shim uses __CK_C_SET_PAINT_GRADIENT.
    private func installLegacyGradientBindings(into jsCtx: JSContext) {
        let fillRadialFn: @convention(block) (Int, JSValue, JSValue) -> Void = {
            [weak self] id, paramsVal, stopsVal in
            guard let cv = self?.canvas(for: id), cv.recorder == nil,
                  let params = CouchJSNumberList.read(paramsVal),
                  let stops = CouchJSNumberList.read(stopsVal),
                  params.count >= 10, params.prefix(10).allSatisfy({ $0.isFinite }),
                  stops.allSatisfy({ $0.isFinite }),
                  params[6] >= 0, params[9] >= 0 else { return }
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
                  [x0, y0, r0, x1, y1, r1].allSatisfy({ $0.isFinite }),
                  stops.allSatisfy({ $0.isFinite }),
                  r0 >= 0, r1 >= 0 else { return }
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
                  [x, y, w, h, x0, y0, x1, y1].allSatisfy({ $0.isFinite }),
                  stops.allSatisfy({ $0.isFinite }) else { return }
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
                  [x0, y0, x1, y1].allSatisfy({ $0.isFinite }),
                  stops.allSatisfy({ $0.isFinite }) else { return }
            let saved = cv.state.fillPaint
            cv.state.fillPaint = .linear(gradient: Self.makeGradient(stops: stops),
                                         start: CGPoint(x: x0, y: y0), end: CGPoint(x: x1, y: y1))
            cv.fillCurrentPath(rule: .winding)
            cv.state.fillPaint = saved
        }
        jsCtx.setObject(fillPathLinearFn, forKeyedSubscript: "__CK_C_FILL_PATH_LINEAR" as NSString)
    }

    private func installPaintStateBindings(into jsCtx: JSContext) {
        // kind: 0 = linear [x0, y0, x1, y1], 1 = radial [x0, y0, r0, x1, y1, r1]; stops: [offset, r, g, b, a]*.
        let setPaintGradientFn: @convention(block) (Int, Bool, Int, JSValue, JSValue) -> Void = {
            [weak self] id, isStroke, kind, paramsVal, stopsVal in
            guard let cv = self?.stateCanvas(for: id), cv.recorder == nil,
                  let params = CouchJSNumberList.read(paramsVal),
                  let stops = CouchJSNumberList.read(stopsVal),
                  params.allSatisfy({ $0.isFinite }), stops.allSatisfy({ $0.isFinite }) else { return }
            let gradient = Self.makeGradient(stops: stops)
            let paint: CanvasPaint
            if kind == 1 {
                guard params.count >= 6, params[2] >= 0, params[5] >= 0 else { return }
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
            guard let self = self,
                  self.livePatternCount < max(0, self.maxPatterns),
                  self.nextPatternId < CouchDrawList.maxListId,
                  let src = self.canvas(for: srcId),
                  let image = src.copyCurrentImage() else { return 0 }
            let pid = self.nextPatternId
            self.nextPatternId += 1
            self.patterns[pid] = CanvasPattern(
                image: image,
                repetition: CanvasPatternRepetition(rawValue: rep) ?? .repeatBoth,
                counter: self.patternCounter
            )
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
            guard let self = self, let cv = self.stateCanvas(for: id), cv.recorder == nil,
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
}
