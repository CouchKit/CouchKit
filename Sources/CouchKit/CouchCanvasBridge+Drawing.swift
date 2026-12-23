import Foundation
import CoreGraphics

// MARK: - Batchable Command Execution (Single-Call, Batch & Draw-List Replay)

extension CouchCanvasEngine {
    // One body per command, shared by the single-call bindings and the queued path in `__CK_C_PATH_BATCH`, so a
    // queued command behaves exactly like the call it replaces.

    func applyFillStyle(_ id: Int, _ r: Int, _ g: Int, _ b: Int, _ a: Int) {
        guard let cv = stateCanvas(for: id) else { return }
        if let rec = cv.recorder { rec.recordFillStyle(r: r, g: g, b: b, a: a); return }
        cv.setFill(r: r, g: g, b: b, a: a)
    }

    func applyGlobalAlpha(_ id: Int, _ a: Double) {
        guard let cv = stateCanvas(for: id), a >= 0, a <= 1 else { return }
        if let rec = cv.recorder { rec.recordGlobalAlpha(a); return }
        if cv.state.alpha == a { return }
        cv.state.alpha = a
        cv.cgPaintDirty = true
    }

    @discardableResult
    func executeFillRect(_ cv: CouchBitmapCanvas, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                         fillStates: inout [Int: ImmediateMetalSession.FillState]?, measure: Bool) -> Bool {
        let id = cv.id
        if let discovery = self.discovery {
            let options = discovery.options
            if options.fastFills && discovery.fractionalMask(self, cv, x, y, w, h) { return true }
            let reuse = fillStates != nil && (!cv.state.clipped || cv.state.hasClipRect)
            if options.fastFills,
               let result = discovery.fastFillRect(self, cv, x, y, w, h,
                                                   cached: reuse ? fillStates?[id] : nil, captureState: reuse) {
                if let state = result.state { fillStates?[id] = state }
                if result.accepted { return true }
            } else {
                if options.clippedDraws, discovery.unalignedClippedFill(self, cv, x, y, w, h) { return true }
                if discovery.offscreenFill(self, cv, x, y, w, h) { return true }
                // A covered path clip is lifted for just this rectangle.
                let restore = discovery.suspendCoveredClip(cv, x, y, w, h)
                defer { restore() }
                let tinted = discovery.clippedFillRect(self, cv, x, y, w, h)
                if tinted == true { return true }
                if tinted == nil || options.clippedDraws {
                    let result = discovery.fillRect(self, cv, x, y, w, h,
                                                    cached: reuse ? fillStates?[id] : nil, captureState: reuse)
                    if let state = result.state { fillStates?[id] = state }
                    if result.accepted { return true }
                }
            }
            if discovery.additiveGeometry(self, cv, .fillRect(CGRect(x: x, y: y, width: w, height: h))) { return true }
            if discovery.reflectionFill(self, cv, x, y, w, h) { return true }
            let rect = CGRect(x: x, y: y, width: w, height: h)
            if discovery.residualSolidDraw(self, cv, .fillRect(rect)) { return true }
            if options.fastFills, resident?.failure == nil, resident?.residualFillRect(cv, rect) == true {
                discovery.record(.fillRect, accepted: true)
                return true
            }
            discovery.commitDeferredFillRejection()
        }
        guard self.resident == nil || self.acquireCPU(id) else { return false }
        self.discovery?.recordTerminalCPU(.fillRect)
        let runCPU = {
            if cv.fillRectFast(x: x, y: y, w: w, h: h) { return }
            cv.fillRectSlow(x: x, y: y, w: w, h: h)
        }
        if measure { self.measureRaster(runCPU) } else { runCPU() }
        return true
    }

    @discardableResult
    func executeClearRect(_ cv: CouchBitmapCanvas, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                          measure: Bool) -> Bool {
        if let discovery = self.discovery, discovery.clearRect(self, cv, x, y, w, h) {
            return true
        }
        if self.resident != nil {
            let s = cv.state
            let full = !s.clipped && !s.hasClipRect && s.canUseCGTransform && s.simpleCtm && s.sx > 0 && s.sy > 0
                && w > 0 && h > 0
                && s.tx + x * s.sx <= 0 && s.ty + y * s.sy <= 0
                && s.tx + (x + w) * s.sx >= Double(cv.width) && s.ty + (y + h) * s.sy >= Double(cv.height)
            guard self.acquireCPU(cv.id, overwrite: full) else { return false }
        }
        self.discovery?.reject(.clearRect)
        self.discovery?.recordTerminalCPU(.clearRect)
        let runCPU = {
            if cv.clearRectFast(x: x, y: y, w: w, h: h) { return }
            cv.clearRectSlow(x: x, y: y, w: w, h: h)
        }
        if measure { self.measureRaster(runCPU) } else { runCPU() }
        return true
    }

    @discardableResult
    func executeStrokeRect(_ cv: CouchBitmapCanvas, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                           measure: Bool) -> Bool {
        guard self.resident == nil || self.acquireCPU(cv.id) else { return false }
        self.discovery?.reject(.strokeRect)
        self.discovery?.recordTerminalCPU(.strokeRect)
        if measure {
            self.measureRaster { cv.strokeRect(x: x, y: y, w: w, h: h) }
        } else {
            cv.strokeRect(x: x, y: y, w: w, h: h)
        }
        return true
    }

    @discardableResult
    func executeFillPath(_ cv: CouchBitmapCanvas, rule: CGPathFillRule, measure: Bool) -> Bool {
        if self.discovery?.raster(self, cv, .fill(rule)) == true { return true }
        guard self.resident == nil || self.acquireCPU(cv.id) else { return false }
        self.discovery?.recordTerminalCPU(.fill)
        if measure {
            self.measureRaster { cv.fillCurrentPath(rule: rule) }
        } else {
            cv.fillCurrentPath(rule: rule)
        }
        return true
    }

    @discardableResult
    func executeStrokePath(_ cv: CouchBitmapCanvas, measure: Bool) -> Bool {
        if self.discovery?.raster(self, cv, .stroke) == true { return true }
        guard self.resident == nil || self.acquireCPU(cv.id) else { return false }
        self.discovery?.recordTerminalCPU(.stroke)
        if measure {
            self.measureRaster { cv.strokeCurrentPath() }
        } else {
            cv.strokeCurrentPath()
        }
        return true
    }

    @discardableResult
    func executeText(_ cv: CouchBitmapCanvas, _ text: String, _ x: Double, _ y: Double, _ maxWidth: Double,
                     isStroke: Bool, measure: Bool) -> Bool {
        if self.discovery?.text(self, cv, text, x, y, maxWidth, isStroke: isStroke) == true { return true }
        guard self.resident == nil || self.acquireCPU(cv.id) else { return false }
        self.discovery?.recordTerminalCPU(isStroke ? .strokeText : .fillText)
        if measure {
            self.measureRaster { cv.drawText(text, x: x, y: y, maxWidth: maxWidth, isStroke: isStroke) }
        } else {
            cv.drawText(text, x: x, y: y, maxWidth: maxWidth, isStroke: isStroke)
        }
        return true
    }

    @discardableResult
    func executeDrawImage(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                          _ sx: Double, _ sy: Double, _ sw: Double, _ sh: Double,
                          _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double,
                          measure: Bool) -> Bool {
        let dstId = dst.id
        let srcId = src.id
        var lighterMiss: ImmediateMetalSession.LighterImageResult?
        if let discovery, discovery.options.fastCacheAdmission,
           let accepted = discovery.residentSprite(self, dst, src, sx, sy, sw, sh, dx, dy, dw, dh) {
            discovery.record(.drawImage, accepted: accepted)
            if accepted { return true }
        } else if let discovery = self.discovery {
            let options = discovery.options
            if discovery.reflection(self, dst, src, CGRect(x: sx, y: sy, width: sw, height: sh),
                                    CGRect(x: dx, y: dy, width: dw, height: dh)) {
                discovery.record(.drawImage, accepted: true)
                return true
            }
            if discovery.skipOffscreenImage(dst, src, sx, sy, sw, sh, dx, dy, dw, dh) { return true }
            if options.clippedDraws,
               discovery.clippedTransform(self, dst, src, sx, sy, sw, sh, dx, dy, dw, dh) {
                discovery.record(.drawImage, accepted: true)
                return true
            }
            if options.lighterRoutes, dst.state.composite == .lighter,
               let route = resident, !route.hasCurrentCPUPixels(dstId) {
                _ = discovery.session(self)
                let result = route.lighterImage(dst, src, sx, sy, sw, sh, dx, dy, dw, dh, discovery)
                switch result {
                case .drawn, .empty, .resident:
                    let clip = dst.state.hasClipRect ? "rect" : dst.state.clipped ? "path" : "none"
                    route.readSites["lighterImage.\(result.rawValue).\(clip)", default: 0] += 1
                    discovery.record(.drawImage, accepted: true)
                    return true
                default: lighterMiss = result
                }
            }
            if let filtered = discovery.filteredSprite(self, dst, src, sx, sy, sw, sh, dx, dy, dw, dh) {
                if filtered { return true }
            } else if let route = discovery.prepare(self, dst, src, dx, dy, dw, dh, sample: (sx, sy, sw, sh)) {
                let accepted = route.image(dstId, srcId, sx, sy, sw, sh, dx, dy, dw, dh)
                discovery.record(.drawImage, accepted: accepted)
                if accepted { return true }
            }
        }
        guard resident == nil || (acquireCPU(dstId, lighterMiss: lighterMiss) &&
                                  acquireCPU(srcId)) else { return false }
        self.discovery?.recordTerminalCPU(.drawImage)
        if measure {
            self.measureRaster {
                dst.drawImage(from: src, sx: sx, sy: sy, sw: sw, sh: sh, dx: dx, dy: dy, dw: dw, dh: dh)
            }
        } else {
            dst.drawImage(from: src, sx: sx, sy: sy, sw: sw, sh: sh, dx: dx, dy: dy, dw: dw, dh: dh)
        }
        return true
    }

    func applyFillRect(_ cv: CouchBitmapCanvas, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
                       fillStates: inout [Int: ImmediateMetalSession.FillState]?) {
        if let rec = cv.recorder { rec.recordFillRect(x: x, y: y, w: w, h: h); return }
        executeFillRect(cv, x, y, w, h, fillStates: &fillStates, measure: true)
    }

    func applyDrawImage(_ dstId: Int, _ srcId: Int, _ sx: Double, _ sy: Double, _ sw: Double, _ sh: Double,
                        _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double, sizing: Int) {
        guard [sx, sy, sw, sh, dx, dy, dw, dh].allSatisfy({ $0.isFinite }) else { return }
        guard let dst = self.stateCanvas(for: dstId),
              let src = self.stateCanvas(for: srcId) else { return }
        if let rec = dst.recorder {
            rec.recordDrawImage(
                srcId: srcId,
                srcGeneration: src.generation,
                sizing: CouchDrawCommand.ImageSizing(rawValue: sizing) ?? .cropped,
                sx: sx, sy: sy, sw: sw, sh: sh,
                dx: dx, dy: dy, dw: dw, dh: dh
            )
            return
        }
        executeDrawImage(dst, src, sx, sy, sw, sh, dx, dy, dw, dh, measure: true)
    }
}
