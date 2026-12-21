import Foundation
import CoreGraphics

// MARK: - Engine Draw-List Lifecycle & Isolated Replay

extension CouchCanvasEngine {
    @discardableResult
    func beginDrawList(canvasId: Int) -> Bool {
        guard let cv = stateCanvas(for: canvasId), cv.recorder == nil else { return false }
        var active = 0
        for case let other? in canvases where other.recorder != nil { active += 1 }
        guard active < CouchDrawList.maxActiveRecorders else { return false }
        cv.recorder = CouchDrawListRecorder(initialState: cv.state)
        return true
    }

    func endDrawList(canvasId: Int) -> CouchDrawList? {
        guard let cv = stateCanvas(for: canvasId), let recorder = cv.recorder else { return nil }
        cv.recorder = nil
        guard !recorder.invalidated else { return nil }
        let commands = recorder.commands
        guard !commands.isEmpty, drawLists.count < CouchDrawList.maxLiveDrawLists,
              nextDrawListId < CouchDrawList.maxListId else { return nil }
        let listId = nextDrawListId
        nextDrawListId += 1
        let list = CouchDrawList(id: listId, generation: drawListGeneration, commands: commands)
        drawLists[listId] = list
        return list
    }

    func releaseDrawList(id: Int) {
        if let list = drawLists.removeValue(forKey: id) {
            list.disposed = true
        }
    }

    /// Invalidates all existing draw lists by bumping the engine generation and releasing stored lists.
    /// Any active recorders remain attached in a discard-only invalidated state until `endDrawList()`
    /// so in-flight JS recording blocks never leak onto live canvas pixels or state.
    public func invalidateDrawLists() {
        drawListGeneration &+= 1
        for (_, list) in drawLists {
            list.disposed = true
        }
        drawLists.removeAll()
        for idx in canvases.indices {
            canvases[idx]?.recorder?.invalidate()
        }
    }

    func replayDrawList(id listId: Int, on canvasId: Int, dx: Double, dy: Double) {
        guard let list = drawLists[listId] else { return }
        replayDrawList(list, on: canvasId, dx: dx, dy: dy)
    }

    func replayDrawList(_ list: CouchDrawList, on canvasId: Int, dx: Double = 0, dy: Double = 0) {
        guard !list.disposed,
              list.generation == drawListGeneration,
              !list.commands.isEmpty,
              dx.isFinite, dy.isFinite,
              let dst = stateCanvas(for: canvasId),
              dst.recorder == nil,
              dst.width > 0, dst.height > 0,
              let c = dst.ctx else { return }

        let outerState = dst.state
        let savedPath: CGPath? = c.isPathEmpty ? nil : c.path
        let savedHasPendingRect = dst.hasPendingRect
        let savedPendingRectInvalid = dst.pendingRectInvalid
        let savedPendingClip = (dst.pendingClipX0, dst.pendingClipY0, dst.pendingClipX1, dst.pendingClipY1)
        let savedLogicalPathPoint = dst.logicalPathPoint
        let savedLogicalSubpathStart = dst.logicalSubpathStart
        let savedLogicalPointClipped = dst.logicalPointClipped
        let savedLogicalSubpathDetached = dst.logicalSubpathDetached
        let stackFloor = dst.stateStack.count
        let pathStashFloor = dst.pathStash.count

        dst.syncCGPaintIfNeeded()
        c.saveGState()
        defer {
            if dst.pathStash.count > pathStashFloor {
                dst.pathStash.removeSubrange(pathStashFloor...)
            }
            while dst.stateStack.count > stackFloor {
                _ = dst.stateStack.popLast()
                c.restoreGState()
            }
            c.restoreGState()
            dst.state = outerState
            dst.cgPaintDirty = true
            c.interpolationQuality = outerState.smooth ? .low : .none
            c.setAllowsAntialiasing(outerState.smooth)
            c.setShouldAntialias(outerState.smooth)
            c.beginPath()
            if let p = savedPath { c.addPath(p) }
            dst.hasPendingRect = savedHasPendingRect
            dst.pendingRectInvalid = savedPendingRectInvalid
            (dst.pendingClipX0, dst.pendingClipY0, dst.pendingClipX1, dst.pendingClipY1) = savedPendingClip
            dst.logicalPathPoint = savedLogicalPathPoint
            dst.logicalSubpathStart = savedLogicalSubpathStart
            dst.logicalPointClipped = savedLogicalPointClipped
            dst.logicalSubpathDetached = savedLogicalSubpathDetached
        }

        // Isolate path and strip v1-excluded outer paint/shadow/filter state for the replay scope while
        // preserving the caller's transform, clip, globalAlpha, and solid/typography defaults.
        c.beginPath()
        dst.hasPendingRect = false
        dst.pendingRectInvalid = false
        dst.clearLogicalPathState()
        if dst.state.fillPaint != nil { dst.state.fillPaint = nil }
        if dst.state.strokePaint != nil { dst.state.strokePaint = nil }
        if dst.state.filter != nil { dst.state.filter = nil }
        if dst.state.shadowActive {
            dst.state.shadowActive = false
            dst.state.shadowBlur = 0
            dst.state.shadowOffsetX = 0
            dst.state.shadowOffsetY = 0
            dst.state.shadowA = 0
            c.setShadow(offset: .zero, blur: 0, color: nil)
        }

        if dx != 0 || dy != 0 {
            dst.translate(x: dx, y: dy)
        }
        let replayBaseCtm = dst.state.ctm
        let baseAlpha = outerState.alpha
        var fillStates: [Int: ImmediateMetalSession.FillState]? =
            discovery?.options.fastFills == true ? [:] : nil

        for cmd in list.commands {
            if !replayDrawCommand(
                cmd,
                dst: dst,
                ctx: c,
                stackFloor: stackFloor,
                pathStashFloor: pathStashFloor,
                replayBaseCtm: replayBaseCtm,
                baseAlpha: baseAlpha,
                fillStates: &fillStates
            ) {
                return
            }
        }
    }

    @inline(__always)
    private func replayDrawCommand(
        _ cmd: CouchDrawCommand,
        dst: CouchBitmapCanvas,
        ctx c: CGContext,
        stackFloor: Int,
        pathStashFloor: Int,
        replayBaseCtm: CGAffineTransform,
        baseAlpha: Double,
        fillStates: inout [Int: ImmediateMetalSession.FillState]?
    ) -> Bool {
        switch cmd {
        case let .fillRect(x, y, w, h):
            return executeFillRect(dst, x, y, w, h, fillStates: &fillStates, measure: false)
        case let .strokeRect(x, y, w, h):
            return executeStrokeRect(dst, x, y, w, h, measure: false)
        case let .clearRect(x, y, w, h):
            return executeClearRect(dst, x, y, w, h, measure: false)
        case let .drawImage(srcId, srcGen, sizing, sx, sy, sw, sh, idx, idy, dw, dh):
            return replayDrawImageCommand(
                dst: dst, srcId: srcId, srcGen: srcGen, sizing: sizing,
                sx: sx, sy: sy, sw: sw, sh: sh, idx: idx, idy: idy, dw: dw, dh: dh
            )
        case let .fillText(text, x, y, maxWidth):
            return executeText(dst, text, x, y, maxWidth, isStroke: false, measure: false)
        case let .strokeText(text, x, y, maxWidth):
            return executeText(dst, text, x, y, maxWidth, isStroke: true, measure: false)
        case let .pathBatch(words):
            dst.replayCompactPathBatch(words)
            return true
        case .pathStash:
            dst.stashCurrentPath()
            return true
        case .pathUnstash:
            dst.unstashCurrentPath(floor: pathStashFloor)
            return true
        case let .fill(evenOdd):
            return executeFillPath(dst, rule: evenOdd ? .evenOdd : .winding, measure: false)
        case .stroke:
            return executeStrokePath(dst, measure: false)
        case .save, .restore, .translate, .scale, .rotate, .transform, .setTransform:
            replayTransformCommand(cmd, dst: dst, ctx: c, stackFloor: stackFloor,
                                   replayBaseCtm: replayBaseCtm, fillStates: &fillStates)
            return true
        default:
            replayGraphicsStateCommand(cmd, dst: dst, ctx: c, baseAlpha: baseAlpha, fillStates: &fillStates)
            return true
        }
    }

    @inline(__always)
    private func replayDrawImageCommand(
        dst: CouchBitmapCanvas,
        srcId: Int,
        srcGen: UInt64,
        sizing: CouchDrawCommand.ImageSizing,
        sx: Double,
        sy: Double,
        sw: Double,
        sh: Double,
        idx: Double,
        idy: Double,
        dw: Double,
        dh: Double
    ) -> Bool {
        guard let src = stateCanvas(for: srcId),
              src.generation == srcGen,
              src.width > 0, src.height > 0 else { return true }
        let width = sizing == .cropped ? sw : Double(src.width)
        let height = sizing == .cropped ? sh : Double(src.height)
        let destW = sizing == .natural ? width : dw
        let destH = sizing == .natural ? height : dh
        guard [sx, sy, width, height, idx, idy, destW, destH].allSatisfy({ $0.isFinite }) else { return true }
        return executeDrawImage(dst, src, sx, sy, width, height, idx, idy, destW, destH, measure: false)
    }

    @inline(__always)
    private func replayTransformCommand(
        _ cmd: CouchDrawCommand,
        dst: CouchBitmapCanvas,
        ctx c: CGContext,
        stackFloor: Int,
        replayBaseCtm: CGAffineTransform,
        fillStates: inout [Int: ImmediateMetalSession.FillState]?
    ) {
        switch cmd {
        case .save:
            dst.syncCGPaintIfNeeded()
            dst.stateStack.append(dst.state)
            c.saveGState()
        case .restore:
            if dst.stateStack.count > stackFloor, let prev = dst.stateStack.popLast() {
                fillStates?.removeAll(keepingCapacity: true)
                dst.state = prev
                c.restoreGState()
                dst.cgPaintDirty = true
                c.interpolationQuality = dst.state.smooth ? .low : .none
                c.setAllowsAntialiasing(dst.state.smooth)
                c.setShouldAntialias(dst.state.smooth)
            }
        case let .translate(x, y):
            fillStates?.removeAll(keepingCapacity: true)
            dst.translate(x: x, y: y)
        case let .scale(x, y):
            fillStates?.removeAll(keepingCapacity: true)
            dst.scale(x: x, y: y)
        case let .rotate(angle):
            fillStates?.removeAll(keepingCapacity: true)
            dst.rotate(angle)
        case let .transform(a, b, cc, d, e, f):
            fillStates?.removeAll(keepingCapacity: true)
            dst.concatUserTransform(
                CGAffineTransform(a: CGFloat(a), b: CGFloat(b), c: CGFloat(cc), d: CGFloat(d), tx: CGFloat(e), ty: CGFloat(f))
            )
        case let .setTransform(a, b, cc, d, e, f):
            fillStates?.removeAll(keepingCapacity: true)
            let m = CGAffineTransform(a: CGFloat(a), b: CGFloat(b), c: CGFloat(cc), d: CGFloat(d), tx: CGFloat(e), ty: CGFloat(f))
            dst.setUserTransform(m.concatenating(replayBaseCtm))
        default:
            break
        }
    }

    @inline(__always)
    private func replayGraphicsStateCommand(
        _ cmd: CouchDrawCommand,
        dst: CouchBitmapCanvas,
        ctx c: CGContext,
        baseAlpha: Double,
        fillStates: inout [Int: ImmediateMetalSession.FillState]?
    ) {
        switch cmd {
        case let .fillStyle(r, g, b, a):
            if (r, g, b, a) != (dst.state.fillR, dst.state.fillG, dst.state.fillB, dst.state.fillA) {
                fillStates?.removeAll(keepingCapacity: true)
            }
            dst.setFill(r: r, g: g, b: b, a: a)
        case let .strokeStyle(r, g, b, a):
            dst.setStroke(r: r, g: g, b: b, a: a)
        case let .globalAlpha(a):
            let eff = max(0.0, min(1.0, baseAlpha * a))
            if dst.state.alpha != eff {
                fillStates?.removeAll(keepingCapacity: true)
            }
            dst.state.alpha = eff
            c.setAlpha(CGFloat(eff))
        case let .lineWidth(lw):
            dst.setLineWidth(lw)
        case let .lineCap(cap):
            dst.state.lineCap = cap
            c.setLineCap(cap)
        case let .lineJoin(join):
            dst.state.lineJoin = join
            c.setLineJoin(join)
        case let .miterLimit(limit):
            dst.setMiterLimit(limit)
        case let .lineDash(segments):
            dst.state.lineDash = segments
            dst.applyLineDash(c)
        case let .lineDashOffset(offset):
            dst.state.lineDashOffset = offset
            dst.applyLineDash(c)
        case let .imageSmoothing(on):
            if dst.state.smooth != on {
                fillStates?.removeAll(keepingCapacity: true)
            }
            dst.state.smooth = on
            c.interpolationQuality = on ? .low : .none
            c.setAllowsAntialiasing(on)
            c.setShouldAntialias(on)
        case let .font(family, size, weight, italic, tabularNums):
            dst.state.fontFamily = family
            dst.state.fontSize = size
            dst.state.fontWeight = weight
            dst.state.fontItalic = italic
            dst.state.tabularNums = tabularNums
        case let .tabularNums(enabled):
            dst.state.tabularNums = enabled
        case let .letterSpacing(px):
            dst.state.letterSpacing = px
        case let .textAlign(align):
            dst.state.textAlign = align
        case let .textBaseline(baseline):
            dst.state.textBaseline = baseline
        case let .globalCompositeOperation(composite):
            if dst.state.composite != composite {
                fillStates?.removeAll(keepingCapacity: true)
            }
            dst.state.composite = composite
            c.setBlendMode(composite.blendMode)
        default:
            break
        }
    }
}
