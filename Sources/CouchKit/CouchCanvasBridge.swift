import Foundation
import CoreGraphics
import JavaScriptCore

extension CouchBitmapCanvas {
    func saveLiveState() {
        stateStack.append(state)
        ctx?.saveGState()
    }

    func restoreLiveState() {
        guard let prev = stateStack.popLast() else { return }
        state = prev
        // CoreGraphics does not store allowsAntialiasing in the GState stack, and lazy paint sync may have
        // skipped pushing fill/alpha/composite before save(); mark dirty so the next CPU draw re-syncs.
        ctx?.restoreGState()
        if state.canUseCGTransform {
            syncCGTransformToState()
        }
        cgPaintDirty = true
    }

    func setComposite(_ op: CanvasCompositeOperation) {
        if state.composite == op { return }
        state.composite = op
        cgPaintDirty = true
    }

    func setSmoothing(_ on: Bool) {
        guard ctx != nil else { return }
        if state.smooth == on { return }
        state.smooth = on
        cgPaintDirty = true
    }
}

// Live-only opcodes following the four draw commands in the shim's PATH_OPS.
private enum QueuedCanvasState: Int, CaseIterable {
    case save = 17, restore, translate, scale, rotate, transform, setTransform, composite, smooth

    var arity: Int {
        switch self {
        case .save, .restore: return 0
        case .translate, .scale: return 2
        case .rotate, .composite, .smooth: return 1
        case .transform, .setTransform: return 6
        }
    }

    func apply(to cv: CouchBitmapCanvas, arguments p: UnsafePointer<Double>) {
        switch self {
        case .save: cv.saveLiveState()
        case .restore: cv.restoreLiveState()
        case .translate: cv.translate(x: p[0], y: p[1])
        case .scale: cv.scale(x: p[0], y: p[1])
        case .rotate: cv.rotate(p[0])
        case .transform, .setTransform:
            let m = CGAffineTransform(a: p[0], b: p[1], c: p[2], d: p[3], tx: p[4], ty: p[5])
            if self == .transform { cv.concatUserTransform(m) } else { cv.setUserTransform(m) }
        case .composite:
            if let value = CouchBitmapCanvas.exactInt(p[0]), let op = CanvasCompositeOperation(rawValue: value) {
                cv.setComposite(op)
            }
        case .smooth:
            if p[0] == 0 || p[0] == 1 { cv.setSmoothing(p[0] == 1) }
        }
    }
}

// Wires the CouchCanvasEngine's internal canvas model to the shim's `__CK_C_*` JS globals. Every binding here
// is a thin bridge: argument validation + a call into a method on CouchCanvasEngine or CouchBitmapCanvas.
// The helpers are grouped so that each one owns a single Canvas2D surface area (lifecycle, GState, paths, etc.).
extension CouchCanvasEngine {
    public func install(into jsCtx: JSContext) {
        reset()
        installLifecycleBindings(into: jsCtx)
        installStateBindings(into: jsCtx)
        installPathBindings(into: jsCtx)
        installPaintBindings(into: jsCtx)
        installTextBindings(into: jsCtx)
        installImageBindings(into: jsCtx)
        installPixelBindings(into: jsCtx)
        installDrawListBindings(into: jsCtx)
        if metalConfig.enabled && metalConfig.rendererOptions.fastShimStateSkips {
            jsCtx.setObject(true, forKeyedSubscript: "__CK_SHIM_FAST" as NSString)
        }
    }

    // Path-building calls queued by the shim in one Float64Array, replayed in order so validation and
    // pending-rect bookkeeping stay identical. Each record is [opcode, canvasId, args...]; opcodes and
    // arities must match PATH_OPS in couchkit-shim.js. Canvases actively recording a CouchDrawList capture
    // compact [opcode, args...] words without mutating their live CGContext path.
    // Only a Float64Array is read, never past its end or the given count; decoding stops at the first record
    // whose opcode or canvas id is not an exact integer, whose opcode is unknown, or that is cut short.
    // Opcodes 13...16 (fillRect, drawImage, fillStyle, globalAlpha) are accepted only when `drawBatchEnabled`.
    func installPathBatchBinding(into jsCtx: JSContext) {
        let pathOpArity = [-1, 0, 2, 2, 0, 4, 6, 5, 4, 6, 8, 5, 8]
        let drawOpArity = [4, 10, 4, 1]
        let drawOpBase = pathOpArity.count
        let drawBatchOn = drawBatchEnabled
        let stateBatchOn = drawBatchOn && drawStateBatchEnabled
        let stateOpArity = stateBatchOn ? QueuedCanvasState.allCases.map(\.arity) : []
        let pathBatchArity = drawBatchOn ? pathOpArity + drawOpArity + stateOpArity : pathOpArity
        let pathBatchFn: (CouchJSArgs) -> Void = { [weak self] args in
            guard let count = args.int(1), count > 0, let self else { return }
            self.executePathBatch(args, count: count, drawOpBase: drawOpBase, drawBatchOn: drawBatchOn, pathBatchArity: pathBatchArity)
        }

        CouchFastFunction.define(jsCtx, "__CK_C_PATH_BATCH", pathBatchFn)
        // The shim queues draw commands only when this flag is true.
        jsCtx.setObject(drawBatchOn, forKeyedSubscript: "__CK_C_DRAW_BATCH" as NSString)
        jsCtx.setObject(stateBatchOn, forKeyedSubscript: "__CK_C_DRAW_STATE_BATCH" as NSString)
        drawBatchContext = drawBatchOn ? jsCtx : nil
    }

    private func executePathBatch(_ args: CouchJSArgs, count: Int, drawOpBase: Int, drawBatchOn: Bool, pathBatchArity: [Int]) {
        guard let batch = CouchTypedArrayBytes(args.ctx, args.raw(0)),
              batch.type == kJSTypedArrayTypeFloat64Array,
              Int(bitPattern: batch.base) % MemoryLayout<Double>.alignment == 0 else { return }
        let q = batch.base.assumingMemoryBound(to: Double.self)
        let end = min(count, batch.byteCount / MemoryLayout<Double>.stride)

        var recordedId = -1
        var recordedWords: [Double] = []
        func flushRecorded() {
            if recordedId >= 0, !recordedWords.isEmpty {
                self.pathBatchRecordedWordsHighWater = max(self.pathBatchRecordedWordsHighWater, recordedWords.count)
                self.stateCanvas(for: recordedId)?.recorder?.recordPathBatch(recordedWords)
                recordedWords.removeAll(keepingCapacity: true)
                recordedId = -1
            }
        }

        var i = 0
        var batchedDraws = 0
        // Size and recording changes still cross a barrier. Queued paint, transform and restore
        // operations invalidate only their target's previously validated Metal fill state.
        var fillStates: [Int: ImmediateMetalSession.FillState]? =
            drawBatchOn && self.discovery?.options.fastFills == true ? [:] : nil
        defer {
            if batchedDraws > 0 {
                self.drawBatchCounters.batchCrossings &+= 1
                self.drawBatchCounters.batchedCommands &+= batchedDraws
            }
        }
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
            guard let cv = self.stateCanvas(for: id) else {
                i = a + argCount
                continue
            }
            if op >= drawOpBase {
                // Each command runs the body of its single-call binding, which measures its own raster time and,
                // on a recording canvas, appends to the recorder after any path words captured so far.
                flushRecorded()
                endDirectTimingIfNeeded()
                i = executeBatchedDrawOrStateOp(
                    op, canvasId: id, cv: cv, q: q, argIndex: a, argCount: argCount,
                    end: end, drawOpBase: drawOpBase, fillStates: &fillStates, batchedDraws: &batchedDraws
                )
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
            Self.dispatchDirectPathOp(op, on: cv, args: q + a)
            i = a + argCount
        }
        flushRecorded()
    }

    @inline(__always)
    private func executeBatchedDrawOrStateOp(
        _ op: Int,
        canvasId id: Int,
        cv: CouchBitmapCanvas,
        q: UnsafePointer<Double>,
        argIndex a: Int,
        argCount: Int,
        end: Int,
        drawOpBase: Int,
        fillStates: inout [Int: ImmediateMetalSession.FillState]?,
        batchedDraws: inout Int
    ) -> Int {
        if let state = QueuedCanvasState(rawValue: op) {
            // Recordings use synchronous bindings, including the bounded save acknowledgement.
            if cv.recorder == nil {
                if state != .save { fillStates?.removeValue(forKey: id) }
                state.apply(to: cv, arguments: q + a)
            }
            return a + argCount
        }
        batchedDraws &+= 1
        switch op - drawOpBase {
        case 0:
            self.applyFillRect(cv, q[a], q[a + 1], q[a + 2], q[a + 3], fillStates: &fillStates)
            let next = a + argCount
            if next + 3 <= end, q[next + 1] == Double(id),
               let discovery = self.discovery, discovery.options.fastFills,
               !cv.state.clipped || (discovery.options.clippedDraws && !discovery.options.frostedClippedDraws),
               cv.recorder == nil, let route = self.resident, route.failure == nil {
                let res = route.actionFillRun(cv, q + next, end - next,
                                              fillOp: Double(drawOpBase),
                                              styleOp: Double(drawOpBase + 2),
                                              alphaOp: Double(drawOpBase + 3))
                if res.words > 0 {
                    if res.rects > 0 { discovery.recordSolidRun(res.rects) }
                    batchedDraws &+= res.cmds
                    fillStates?.removeValue(forKey: id)
                    return next + res.words
                }
                if next + 6 <= end, q[next] == Double(op), let state = fillStates?[id] {
                    let n = route.solidRun(cv, state, q + next, end - next, Double(op))
                    if n > 0 {
                        discovery.recordSolidRun(n)
                        batchedDraws &+= n
                        return next + n * 6
                    }
                }
            }
        case 1:
            self.applyDrawImage(id, CouchJSArgs.saturatingInt(q[a]), q[a + 1], q[a + 2], q[a + 3], q[a + 4],
                                q[a + 5], q[a + 6], q[a + 7], q[a + 8],
                                sizing: CouchJSArgs.saturatingInt(q[a + 9]))
        case 2:
            let r = CouchJSArgs.saturatingInt(q[a]), g = CouchJSArgs.saturatingInt(q[a + 1])
            let b = CouchJSArgs.saturatingInt(q[a + 2]), opacity = CouchJSArgs.saturatingInt(q[a + 3])
            if fillStates?[id] != nil,
               (r, g, b, opacity) != (cv.state.fillR, cv.state.fillG, cv.state.fillB, cv.state.fillA) {
                fillStates?.removeValue(forKey: id)
            }
            if let rec = cv.recorder { rec.recordFillStyle(r: r, g: g, b: b, a: opacity) }
            else { cv.setFill(r: r, g: g, b: b, a: opacity) }
        default:
            let alpha = q[a]
            if (0...1).contains(alpha) {
                if fillStates?[id] != nil, alpha != cv.state.alpha {
                    fillStates?.removeValue(forKey: id)
                }
                if let rec = cv.recorder { rec.recordGlobalAlpha(alpha) }
                else if cv.state.alpha != alpha {
                    cv.state.alpha = alpha
                    cv.cgPaintDirty = true
                }
            }
        }
        return a + argCount
    }

    @inline(__always)
    private static func dispatchDirectPathOp(_ op: Int, on cv: CouchBitmapCanvas, args p: UnsafePointer<Double>) {
        switch op {
        case 1: cv.pathBegin()
        case 2: cv.pathMoveTo(x: p[0], y: p[1])
        case 3: cv.pathLineTo(x: p[0], y: p[1])
        case 4: cv.pathClose()
        case 5: cv.pathQuadTo(cpx: p[0], cpy: p[1], x: p[2], y: p[3])
        case 6: cv.pathBezierTo(c1x: p[0], c1y: p[1], c2x: p[2], c2y: p[3], x: p[4], y: p[5])
        case 7: cv.pathArcTo(x1: p[0], y1: p[1], x2: p[2], y2: p[3], r: p[4])
        case 8: cv.pathRect(x: p[0], y: p[1], w: p[2], h: p[3])
        case 9: cv.pathArc(cx: p[0], cy: p[1], r: p[2], sa: p[3], ea: p[4], ccw: p[5] != 0)
        case 10: cv.pathEllipse(cx: p[0], cy: p[1], rx: p[2], ry: p[3], rot: p[4], sa: p[5], ea: p[6], ccw: p[7] != 0)
        case 11: cv.pathRoundRect(x: p[0], y: p[1], w: p[2], h: p[3], radius: p[4])
        case 12: cv.pathRoundRect4(x: p[0], y: p[1], w: p[2], h: p[3], tl: p[4], tr: p[5], br: p[6], bl: p[7])
        default: break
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
