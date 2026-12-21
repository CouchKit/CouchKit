import Foundation
import CoreGraphics
import CoreText

enum CouchDrawCommand {
    // Rects
    case fillRect(x: Double, y: Double, w: Double, h: Double)
    case strokeRect(x: Double, y: Double, w: Double, h: Double)
    case clearRect(x: Double, y: Double, w: Double, h: Double)

    // Preserve the overload so implicit dimensions follow the live image at replay.
    enum ImageSizing: Int {
        case natural = 3
        case scaled = 5
        case cropped = 9
    }

    case drawImage(
        srcId: Int,
        srcGeneration: UInt64,
        sizing: ImageSizing,
        sx: Double,
        sy: Double,
        sw: Double,
        sh: Double,
        dx: Double,
        dy: Double,
        dw: Double,
        dh: Double
    )

    // Text (`maxWidth <= 0` means unconstrained)
    case fillText(text: String, x: Double, y: Double, maxWidth: Double)
    case strokeText(text: String, x: Double, y: Double, maxWidth: Double)

    // Paths (`pathBatch` encodes `[opcode, args...]` using the 12 `PATH_OPS` opcodes)
    case pathBatch([Double])
    case pathStash
    case pathUnstash
    case fill(evenOdd: Bool)
    case stroke

    // Transforms & stack
    case save
    case restore
    case translate(x: Double, y: Double)
    case scale(x: Double, y: Double)
    case rotate(Double)
    case transform(a: Double, b: Double, c: Double, d: Double, e: Double, f: Double)
    case setTransform(a: Double, b: Double, c: Double, d: Double, e: Double, f: Double)

    // Graphics & text state setters
    case fillStyle(r: Int, g: Int, b: Int, a: Int)
    case strokeStyle(r: Int, g: Int, b: Int, a: Int)
    case globalAlpha(Double)
    case lineWidth(Double)
    case lineCap(CGLineCap)
    case lineJoin(CGLineJoin)
    case miterLimit(Double)
    case lineDash([CGFloat])
    case lineDashOffset(Double)
    case imageSmoothing(Bool)
    case font(family: String, size: Double, weight: Int, italic: Bool, tabularNums: Bool)
    case tabularNums(Bool)
    case letterSpacing(Double)
    case textAlign(Int)
    case textBaseline(Int)
    case globalCompositeOperation(CanvasCompositeOperation)
}

final class CouchDrawList {
    static let maxCommandsPerList = 8192
    static let maxLiveDrawLists = 64
    static let maxPayloadBytes = 512 * 1024
    static let maxPathWordsPerList = 65_536
    /// Recordings open at once across the engine.
    static let maxActiveRecorders = 16
    /// List IDs cross into JavaScript as doubles; past 2^53 they would no longer be exact.
    static let maxListId = 1 << 53

    let id: Int
    let generation: UInt64
    let commands: [CouchDrawCommand]
    var disposed: Bool = false

    var commandCount: Int { commands.count }

    init(id: Int, generation: UInt64, commands: [CouchDrawCommand]) {
        self.id = id
        self.generation = generation
        self.commands = commands
    }
}

final class CouchDrawListRecorder {
    private(set) var commands: [CouchDrawCommand] = []
    private(set) var overflowed: Bool = false
    private(set) var invalidated: Bool = false
    // Shadow GState updated during recording so read-only queries (`measureText`, `getTransform`)
    // observe recorded font/transform changes without mutating the live canvas or its GState stack.
    var state: CouchBitmapCanvas.GState
    private var stateStack: [CouchBitmapCanvas.GState] = []
    private var remainingPayloadBytes = CouchDrawList.maxPayloadBytes
    private var totalPathWords: Int = 0
    private var lastWasFont: Bool = false

    init(initialState: CouchBitmapCanvas.GState) {
        self.state = initialState
    }

    func invalidate() {
        invalidated = true
        lastWasFont = false
        commands.removeAll(keepingCapacity: false)
        stateStack.removeAll(keepingCapacity: false)
        totalPathWords = 0
    }

    /// Returns true if the recorder can still accept `neededCommands` commands and `neededPathWords` path words.
    /// If adding them would exceed a limit, marks overflow and returns false so callers leave state and counts intact.
    func canRecord(commands neededCommands: Int = 1, pathWords neededPathWords: Int = 0) -> Bool {
        guard !invalidated, !overflowed, neededCommands >= 0, neededPathWords >= 0 else { return false }
        let remainingCommands = CouchDrawList.maxCommandsPerList - commands.count
        let remainingPathWords = CouchDrawList.maxPathWordsPerList - totalPathWords
        if neededCommands > remainingCommands || neededPathWords > remainingPathWords {
            stopForOverflow()
            return false
        }
        return true
    }

    /// Appends `command` if the recording still accepts commands. Shadow state (`state`, `stateStack`) changes
    /// only after this returns true, so a rejected command leaves the recorder exactly as it was.
    @inline(__always) @discardableResult
    private func append(_ command: CouchDrawCommand, isFont: Bool = false) -> Bool {
        guard !invalidated, !overflowed else {
            lastWasFont = false
            return false
        }
        guard commands.count < CouchDrawList.maxCommandsPerList else {
            overflowed = true
            lastWasFont = false
            return false
        }
        lastWasFont = isFont
        commands.append(command)
        return true
    }

    func recordFillRect(x: Double, y: Double, w: Double, h: Double) {
        append(.fillRect(x: x, y: y, w: w, h: h))
    }

    func recordStrokeRect(x: Double, y: Double, w: Double, h: Double) {
        append(.strokeRect(x: x, y: y, w: w, h: h))
    }

    func recordClearRect(x: Double, y: Double, w: Double, h: Double) {
        append(.clearRect(x: x, y: y, w: w, h: h))
    }

    func recordDrawImage(
        srcId: Int,
        srcGeneration: UInt64,
        sizing: CouchDrawCommand.ImageSizing,
        sx: Double,
        sy: Double,
        sw: Double,
        sh: Double,
        dx: Double,
        dy: Double,
        dw: Double,
        dh: Double
    ) {
        append(.drawImage(
            srcId: srcId,
            srcGeneration: srcGeneration,
            sizing: sizing,
            sx: sx, sy: sy, sw: sw, sh: sh,
            dx: dx, dy: dy, dw: dw, dh: dh
        ))
    }

    func stopForOverflow() {
        overflowed = true
        lastWasFont = false
    }

    private func reservePayload(_ bytes: Int) -> Bool {
        guard !invalidated, !overflowed else { return false }
        guard commands.count < CouchDrawList.maxCommandsPerList, bytes <= remainingPayloadBytes else {
            stopForOverflow()
            return false
        }
        remainingPayloadBytes -= bytes
        return true
    }

    func recordFillText(_ text: String, x: Double, y: Double, maxWidth: Double) {
        guard reservePayload(text.utf16.count * 2) else { return }
        append(.fillText(text: text, x: x, y: y, maxWidth: maxWidth))
    }

    func recordStrokeText(_ text: String, x: Double, y: Double, maxWidth: Double) {
        guard reservePayload(text.utf16.count * 2) else { return }
        append(.strokeText(text: text, x: x, y: y, maxWidth: maxWidth))
    }

    func recordPathBatch(_ words: [Double]) {
        guard !words.isEmpty, !invalidated, !overflowed else {
            lastWasFont = false
            return
        }
        guard commands.count < CouchDrawList.maxCommandsPerList,
              words.count <= CouchDrawList.maxPathWordsPerList - totalPathWords else {
            overflowed = true
            lastWasFont = false
            return
        }
        totalPathWords += words.count
        append(.pathBatch(words))
    }

    func recordPathStash() {
        append(.pathStash)
    }

    func recordPathUnstash() {
        append(.pathUnstash)
    }

    func recordFill(evenOdd: Bool) {
        append(.fill(evenOdd: evenOdd))
    }

    func recordStroke() {
        append(.stroke)
    }

    func recordSave() {
        guard append(.save) else { return }
        stateStack.append(state)
    }

    func recordRestore() {
        guard append(.restore) else { return }
        if let prev = stateStack.popLast() {
            state = prev
        }
    }

    func recordTranslate(x: Double, y: Double) {
        guard append(.translate(x: x, y: y)) else { return }
        if x.isFinite, y.isFinite {
            var m = state.ctm
            m.tx = m.a * CGFloat(x) + m.c * CGFloat(y) + m.tx
            m.ty = m.b * CGFloat(x) + m.d * CGFloat(y) + m.ty
            state.setCtm(m)
        }
    }

    func recordScale(x: Double, y: Double) {
        guard append(.scale(x: x, y: y)) else { return }
        if x.isFinite, y.isFinite {
            var m = state.ctm
            m.a *= CGFloat(x)
            m.b *= CGFloat(x)
            m.c *= CGFloat(y)
            m.d *= CGFloat(y)
            state.setCtm(m)
        }
    }

    func recordRotate(_ angle: Double) {
        guard append(.rotate(angle)) else { return }
        if angle.isFinite, angle != 0 {
            let cs = CGFloat(cos(angle)), sn = CGFloat(sin(angle))
            var m = state.ctm
            let a = m.a, b = m.b, cc = m.c, d = m.d
            m.a = a * cs + cc * sn
            m.b = b * cs + d * sn
            m.c = cc * cs - a * sn
            m.d = d * cs - b * sn
            state.setCtm(m)
        }
    }

    func recordTransform(a: Double, b: Double, c: Double, d: Double, e: Double, f: Double) {
        guard append(.transform(a: a, b: b, c: c, d: d, e: e, f: f)) else { return }
        let t = CGAffineTransform(a: CGFloat(a), b: CGFloat(b), c: CGFloat(c), d: CGFloat(d), tx: CGFloat(e), ty: CGFloat(f))
        if t.a.isFinite, t.b.isFinite, t.c.isFinite, t.d.isFinite, t.tx.isFinite, t.ty.isFinite {
            state.setCtm(t.concatenating(state.ctm))
        }
    }

    func recordSetTransform(a: Double, b: Double, c: Double, d: Double, e: Double, f: Double) {
        guard append(.setTransform(a: a, b: b, c: c, d: d, e: e, f: f)) else { return }
        let m = CGAffineTransform(a: CGFloat(a), b: CGFloat(b), c: CGFloat(c), d: CGFloat(d), tx: CGFloat(e), ty: CGFloat(f))
        if m.a.isFinite, m.b.isFinite, m.c.isFinite, m.d.isFinite, m.tx.isFinite, m.ty.isFinite {
            state.setCtm(m)
        }
    }

    func recordFillStyle(r: Int, g: Int, b: Int, a: Int) {
        let cr = max(0, min(255, r))
        let cg = max(0, min(255, g))
        let cb = max(0, min(255, b))
        let ca = max(0, min(255, a))
        guard append(.fillStyle(r: cr, g: cg, b: cb, a: ca)) else { return }
        state.fillR = cr
        state.fillG = cg
        state.fillB = cb
        state.fillA = ca
        state.fillPaint = nil
    }

    func recordStrokeStyle(r: Int, g: Int, b: Int, a: Int) {
        let cr = max(0, min(255, r))
        let cg = max(0, min(255, g))
        let cb = max(0, min(255, b))
        let ca = max(0, min(255, a))
        guard append(.strokeStyle(r: cr, g: cg, b: cb, a: ca)) else { return }
        state.strokeR = cr
        state.strokeG = cg
        state.strokeB = cb
        state.strokeA = ca
        state.strokePaint = nil
    }

    func recordGlobalAlpha(_ alpha: Double) {
        guard append(.globalAlpha(alpha)) else { return }
        state.alpha = alpha
    }

    func recordLineWidth(_ lw: Double) {
        guard append(.lineWidth(lw)) else { return }
        state.lineWidth = lw
    }

    func recordLineCap(_ cap: CGLineCap) {
        guard append(.lineCap(cap)) else { return }
        state.lineCap = cap
    }

    func recordLineJoin(_ join: CGLineJoin) {
        guard append(.lineJoin(join)) else { return }
        state.lineJoin = join
    }

    func recordMiterLimit(_ limit: Double) {
        guard append(.miterLimit(limit)) else { return }
        state.miterLimit = limit
    }

    func recordLineDash(_ segments: [CGFloat]) {
        guard reservePayload(segments.count * 8) else { return }
        guard append(.lineDash(segments)) else { return }
        state.lineDash = segments
    }

    func recordLineDashOffset(_ offset: Double) {
        guard append(.lineDashOffset(offset)) else { return }
        state.lineDashOffset = offset
    }

    func recordImageSmoothing(_ on: Bool) {
        guard append(.imageSmoothing(on)) else { return }
        state.smooth = on
    }

    func recordFont(family: String, size: Double, weight: Int, italic: Bool) {
        guard reservePayload(family.utf16.count * 2) else { return }
        let sz = size.isFinite && size > 0 ? size : 16.0
        let w = max(100, min(900, weight))
        guard append(.font(family: family, size: sz, weight: w, italic: italic, tabularNums: state.tabularNums), isFont: true) else { return }
        state.fontFamily = family
        state.fontSize = sz
        state.fontWeight = w
        state.fontItalic = italic
    }

    func recordTabularNums(_ enabled: Bool) {
        guard !invalidated, !overflowed else {
            lastWasFont = false
            return
        }
        // `ctx.font = ...` in the JS shim immediately follows `__CK_C_SET_FONT` with `__CK_C_SET_TABULAR_NUMS`;
        // fold that pair into the single `.font` command so one `ctx.font` assignment takes one command slot.
        if lastWasFont, let lastIdx = commands.indices.last,
           case let .font(family, size, weight, italic, _) = commands[lastIdx] {
            commands[lastIdx] = .font(family: family, size: size, weight: weight, italic: italic, tabularNums: enabled)
            lastWasFont = false
            state.tabularNums = enabled
            return
        }
        guard append(.tabularNums(enabled)) else { return }
        state.tabularNums = enabled
    }

    func recordLetterSpacing(_ px: Double) {
        guard append(.letterSpacing(px)) else { return }
        state.letterSpacing = px
    }

    func recordTextAlign(_ align: Int) {
        guard append(.textAlign(align)) else { return }
        state.textAlign = align
    }

    func recordTextBaseline(_ baseline: Int) {
        guard append(.textBaseline(baseline)) else { return }
        state.textBaseline = baseline
    }

    func recordComposite(_ composite: CanvasCompositeOperation) {
        guard append(.globalCompositeOperation(composite)) else { return }
        state.composite = composite
    }
}

// MARK: - Path & Text Helpers Shared by Direct Calls and Draw-List Replay

extension CouchBitmapCanvas {
    @inline(__always)
    func pathContextForMutation() -> CGContext? {
        hasPendingRect = false
        pendingRectInvalid = true
        return state.singular ? nil : ctx
    }

    func pathBegin() {
        hasPendingRect = false
        pendingRectInvalid = false
        ctx?.beginPath()
    }

    func pathMoveTo(x: Double, y: Double) {
        guard x.isFinite, y.isFinite, let c = pathContextForMutation() else { return }
        c.move(to: CGPoint(x: x, y: y))
    }

    func pathLineTo(x: Double, y: Double) {
        guard x.isFinite, y.isFinite, let c = pathContextForMutation() else { return }
        if c.isPathEmpty {
            c.move(to: CGPoint(x: x, y: y))
        } else {
            c.addLine(to: CGPoint(x: x, y: y))
        }
    }

    func pathClose() {
        guard let c = ctx, !c.isPathEmpty else { return }
        c.closePath()
    }

    func pathQuadTo(cpx: Double, cpy: Double, x: Double, y: Double) {
        guard cpx.isFinite, cpy.isFinite, x.isFinite, y.isFinite, let c = pathContextForMutation() else { return }
        if c.isPathEmpty { c.move(to: CGPoint(x: cpx, y: cpy)) }
        c.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cpx, y: cpy))
    }

    func pathBezierTo(c1x: Double, c1y: Double, c2x: Double, c2y: Double, x: Double, y: Double) {
        guard c1x.isFinite, c1y.isFinite, c2x.isFinite, c2y.isFinite, x.isFinite, y.isFinite,
              let c = pathContextForMutation() else { return }
        if c.isPathEmpty { c.move(to: CGPoint(x: c1x, y: c1y)) }
        c.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: c1x, y: c1y), control2: CGPoint(x: c2x, y: c2y))
    }

    func pathArcTo(x1: Double, y1: Double, x2: Double, y2: Double, r: Double) {
        guard x1.isFinite, y1.isFinite, x2.isFinite, y2.isFinite, r.isFinite, r >= 0,
              let c = pathContextForMutation() else { return }
        if c.isPathEmpty {
            c.move(to: CGPoint(x: x1, y: y1))
            return
        }
        let p0 = c.currentPointOfPath
        let p1 = CGPoint(x: x1, y: y1), p2 = CGPoint(x: x2, y: y2)
        let cross = (p1.x - p0.x) * (p2.y - p1.y) - (p1.y - p0.y) * (p2.x - p1.x)
        if p0 == p1 || p1 == p2 || r == 0 || cross == 0 {
            c.addLine(to: p1)
        } else {
            c.addArc(tangent1End: p1, tangent2End: p2, radius: CGFloat(r))
        }
    }

    func pathRect(x: Double, y: Double, w: Double, h: Double) {
        guard x.isFinite, y.isFinite, w.isFinite, h.isFinite else { return }
        if !pendingRectInvalid && !hasPendingRect && state.simpleCtm {
            let rx0 = state.tx + x * state.sx
            let ry0 = state.ty + y * state.sy
            let rx1 = state.tx + (x + w) * state.sx
            let ry1 = state.ty + (y + h) * state.sy
            if let ix0 = Self.exactInt(min(rx0, rx1)),
               let iy0 = Self.exactInt(min(ry0, ry1)),
               let ix1 = Self.exactInt(max(rx0, rx1)),
               let iy1 = Self.exactInt(max(ry0, ry1)) {
                hasPendingRect = true
                pendingClipX0 = ix0
                pendingClipY0 = iy0
                pendingClipX1 = ix1
                pendingClipY1 = iy1
            } else {
                pendingRectInvalid = true
            }
        } else {
            hasPendingRect = false
            pendingRectInvalid = true
        }
        if state.singular { return }
        ctx?.addRect(CGRect(x: x, y: y, width: w, height: h))
    }

    /// Reduces any finite angle to `[0, 2π)` while preserving exact `sin`/`cos` phase across the entire
    /// finite `Double` range (libm Payne-Hanek reduction via `atan2(sin, cos)` avoids 53-bit `fmod` phase loss).
    static func reduceAngle(_ angle: Double) -> Double {
        let tau = Double.pi * 2
        if angle == 0 || abs(angle) == tau {
            return 0
        }
        if angle > 0 && angle < tau {
            return angle
        }
        if angle > -tau && angle < 0 {
            let r = angle + tau
            return r >= tau ? 0 : r
        }
        var r = atan2(sin(angle), cos(angle))
        if r < 0 { r += tau }
        if r >= tau || r == 0 { return 0 }
        return r
    }

    /// Reduces arbitrary finite Canvas2D arc angles to an equivalent single-turn pair (`|end - start| <= 2π`)
    /// per the HTML Canvas 2D specification so CoreGraphics `CGContext.addArc` never iterates over unbounded
    /// revolutions (which can hang CoreGraphics on macOS 15 or drop arcs past 1,000 turns on newer macOS).
    static func normalizeArcAngles(start sa: Double, end ea: Double, ccw: Bool) -> (start: CGFloat, end: CGFloat) {
        let tau = Double.pi * 2
        let s = reduceAngle(sa)
        if sa == ea {
            return (CGFloat(s), CGFloat(s))
        }
        if !ccw {
            if ea > sa {
                let delta = ea - sa
                if delta >= tau {
                    return (CGFloat(s), CGFloat(s + tau))
                }
                return (CGFloat(s), CGFloat(s + delta))
            } else {
                let back = sa - ea
                if back < tau {
                    let sweep = tau - back
                    return (CGFloat(s), CGFloat(s + sweep))
                }
                let e = reduceAngle(ea)
                var sweep = e - s
                if sweep < 0 { sweep += tau }
                return (CGFloat(s), CGFloat(s + sweep))
            }
        } else {
            if sa > ea {
                let delta = sa - ea
                if delta >= tau {
                    return (CGFloat(s), CGFloat(s - tau))
                }
                return (CGFloat(s), CGFloat(s - delta))
            } else {
                let ahead = ea - sa
                if ahead < tau {
                    let sweep = tau - ahead
                    return (CGFloat(s), CGFloat(s - sweep))
                }
                let e = reduceAngle(ea)
                var sweep = s - e
                if sweep < 0 { sweep += tau }
                return (CGFloat(s), CGFloat(s - sweep))
            }
        }
    }

    func pathArc(cx: Double, cy: Double, r: Double, sa: Double, ea: Double, ccw: Bool) {
        guard cx.isFinite, cy.isFinite, r.isFinite, sa.isFinite, ea.isFinite, r >= 0,
              let c = pathContextForMutation() else { return }
        let (s, e) = Self.normalizeArcAngles(start: sa, end: ea, ccw: ccw)
        c.addArc(center: CGPoint(x: cx, y: cy), radius: CGFloat(r), startAngle: s, endAngle: e, clockwise: ccw)
    }

    func pathEllipse(cx: Double, cy: Double, rx: Double, ry: Double, rot: Double, sa: Double, ea: Double, ccw: Bool) {
        guard cx.isFinite, cy.isFinite, rx.isFinite, ry.isFinite, rot.isFinite, sa.isFinite, ea.isFinite,
              rx >= 0, ry >= 0, let c = pathContextForMutation() else { return }
        let tau = Double.pi * 2
        let fullSweep = ccw ? (sa - ea >= tau) : (ea - sa >= tau)
        let (s, e) = Self.normalizeArcAngles(start: sa, end: ea, ccw: ccw)
        let rNorm = Self.reduceAngle(rot)
        if fullSweep && rot == 0 && sa == 0 && c.isPathEmpty && rx > 0 && ry > 0 {
            c.addEllipse(in: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
        } else if rx == ry {
            let rotShift = CGFloat(rNorm)
            c.addArc(center: CGPoint(x: cx, y: cy), radius: CGFloat(rx),
                     startAngle: s + rotShift, endAngle: e + rotShift, clockwise: ccw)
        } else if rx > 0 && ry > 0 {
            c.saveGState()
            c.translateBy(x: CGFloat(cx), y: CGFloat(cy))
            c.rotate(by: CGFloat(rNorm))
            c.scaleBy(x: CGFloat(rx), y: CGFloat(ry))
            c.addArc(center: .zero, radius: 1, startAngle: s, endAngle: e, clockwise: ccw)
            c.restoreGState()
        } else {
            let sweep = Double(e - s)
            let cr = cos(rNorm), sr = sin(rNorm)
            let steps = 32
            for i in 0...steps {
                let t = Double(s) + sweep * Double(i) / Double(steps)
                let ux = rx * cos(t), uy = ry * sin(t)
                let p = CGPoint(x: cx + ux * cr - uy * sr, y: cy + ux * sr + uy * cr)
                if i == 0 && c.isPathEmpty { c.move(to: p) } else { c.addLine(to: p) }
            }
        }
    }

    func pathRoundRect(x: Double, y: Double, w: Double, h: Double, radius: Double) {
        guard x.isFinite, y.isFinite, w.isFinite, h.isFinite, radius.isFinite, let c = pathContextForMutation() else { return }
        let rr = max(0.0, min(radius, min(abs(w), abs(h)) * 0.5))
        let rect = CGRect(x: x, y: y, width: w, height: h)
        let path = CGPath(roundedRect: rect, cornerWidth: CGFloat(rr), cornerHeight: CGFloat(rr), transform: nil)
        c.addPath(path)
    }

    func pathRoundRect4(x x0: Double, y y0: Double, w w0: Double, h h0: Double, tl tl0: Double, tr tr0: Double, br br0: Double, bl bl0: Double) {
        guard x0.isFinite, y0.isFinite, w0.isFinite, h0.isFinite,
              tl0.isFinite, tr0.isFinite, br0.isFinite, bl0.isFinite, let c = pathContextForMutation() else { return }
        var x = x0, y = y0, w = w0, h = h0
        var tl = max(0, tl0), tr = max(0, tr0), br = max(0, br0), bl = max(0, bl0)
        if w < 0 { x += w; w = -w; swap(&tl, &tr); swap(&bl, &br) }
        if h < 0 { y += h; h = -h; swap(&tl, &bl); swap(&tr, &br) }
        var scale = 1.0
        if tl + tr > 0 { scale = min(scale, w / (tl + tr)) }
        if bl + br > 0 { scale = min(scale, w / (bl + br)) }
        if tl + bl > 0 { scale = min(scale, h / (tl + bl)) }
        if tr + br > 0 { scale = min(scale, h / (tr + br)) }
        if scale < 1 { tl *= scale; tr *= scale; br *= scale; bl *= scale }
        c.move(to: CGPoint(x: x + tl, y: y))
        c.addLine(to: CGPoint(x: x + w - tr, y: y))
        if tr > 0 { c.addArc(tangent1End: CGPoint(x: x + w, y: y), tangent2End: CGPoint(x: x + w, y: y + tr), radius: CGFloat(tr)) }
        c.addLine(to: CGPoint(x: x + w, y: y + h - br))
        if br > 0 { c.addArc(tangent1End: CGPoint(x: x + w, y: y + h), tangent2End: CGPoint(x: x + w - br, y: y + h), radius: CGFloat(br)) }
        c.addLine(to: CGPoint(x: x + bl, y: y + h))
        if bl > 0 { c.addArc(tangent1End: CGPoint(x: x, y: y + h), tangent2End: CGPoint(x: x, y: y + h - bl), radius: CGFloat(bl)) }
        c.addLine(to: CGPoint(x: x, y: y + tl))
        if tl > 0 { c.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x + tl, y: y), radius: CGFloat(tl)) }
        c.closePath()
        c.move(to: CGPoint(x: x0, y: y0))
    }

    func replayCompactPathBatch(_ words: [Double]) {
        let end = words.count
        var i = 0
        while i < end {
            let op = Int(words[i])
            let a = i + 1
            switch op {
            case 1:
                pathBegin()
                i = a
            case 2:
                guard a + 2 <= end else { return }
                pathMoveTo(x: words[a], y: words[a + 1])
                i = a + 2
            case 3:
                guard a + 2 <= end else { return }
                pathLineTo(x: words[a], y: words[a + 1])
                i = a + 2
            case 4:
                pathClose()
                i = a
            case 5:
                guard a + 4 <= end else { return }
                pathQuadTo(cpx: words[a], cpy: words[a + 1], x: words[a + 2], y: words[a + 3])
                i = a + 4
            case 6:
                guard a + 6 <= end else { return }
                pathBezierTo(c1x: words[a], c1y: words[a + 1], c2x: words[a + 2], c2y: words[a + 3], x: words[a + 4], y: words[a + 5])
                i = a + 6
            case 7:
                guard a + 5 <= end else { return }
                pathArcTo(x1: words[a], y1: words[a + 1], x2: words[a + 2], y2: words[a + 3], r: words[a + 4])
                i = a + 5
            case 8:
                guard a + 4 <= end else { return }
                pathRect(x: words[a], y: words[a + 1], w: words[a + 2], h: words[a + 3])
                i = a + 4
            case 9:
                guard a + 6 <= end else { return }
                pathArc(cx: words[a], cy: words[a + 1], r: words[a + 2], sa: words[a + 3], ea: words[a + 4], ccw: words[a + 5] != 0)
                i = a + 6
            case 10:
                guard a + 8 <= end else { return }
                pathEllipse(cx: words[a], cy: words[a + 1], rx: words[a + 2], ry: words[a + 3], rot: words[a + 4], sa: words[a + 5], ea: words[a + 6], ccw: words[a + 7] != 0)
                i = a + 8
            case 11:
                guard a + 5 <= end else { return }
                pathRoundRect(x: words[a], y: words[a + 1], w: words[a + 2], h: words[a + 3], radius: words[a + 4])
                i = a + 5
            case 12:
                guard a + 8 <= end else { return }
                pathRoundRect4(x: words[a], y: words[a + 1], w: words[a + 2], h: words[a + 3], tl: words[a + 4], tr: words[a + 5], br: words[a + 6], bl: words[a + 7])
                i = a + 8
            default:
                return
            }
        }
    }

    func stashCurrentPath() {
        guard let c = ctx else { return }
        pathStash.append((c.isPathEmpty ? nil : c.path, hasPendingRect, pendingRectInvalid,
                          (pendingClipX0, pendingClipY0, pendingClipX1, pendingClipY1)))
        c.beginPath()
        hasPendingRect = false
        pendingRectInvalid = false
    }

    func unstashCurrentPath(floor: Int = 0) {
        guard let c = ctx, pathStash.count > floor, let entry = pathStash.popLast() else { return }
        c.beginPath()
        if let p = entry.path { c.addPath(p) }
        hasPendingRect = entry.hasPendingRect
        pendingRectInvalid = entry.pendingRectInvalid
        (pendingClipX0, pendingClipY0, pendingClipX1, pendingClipY1) = entry.clip
    }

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
        guard !text.isEmpty, x.isFinite, y.isFinite, !state.singular, let c = ctx else { return }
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

    func drawImage(
        from src: CouchBitmapCanvas,
        sx: Double,
        sy: Double,
        sw: Double,
        sh: Double,
        dx: Double,
        dy: Double,
        dw: Double,
        dh: Double
    ) {
        if drawImageFast(src: src, sx: sx, sy: sy, sw: sw, sh: sh, dx: dx, dy: dy, dw: dw, dh: dh) { return }
        guard ctx != nil, !state.singular,
              let baseImg = src.snapshotImage(),
              sw > 0, sh > 0, dw != 0, dh != 0 else { return }
        if let filter = state.filter {
            drawFiltered(filter, bounds: deviceBounds(CGRect(x: dx, y: dy, width: dw, height: dh), outset: 1)) {
                CouchCanvasEngine.drawImageSlow(dst: self, src: src, baseImg: baseImg,
                                                sx: sx, sy: sy, sw: sw, sh: sh,
                                                dx: dx, dy: dy, dw: dw, dh: dh)
            }
        } else {
            CouchCanvasEngine.drawImageSlow(dst: self, src: src, baseImg: baseImg,
                                            sx: sx, sy: sy, sw: sw, sh: sh,
                                            dx: dx, dy: dy, dw: dw, dh: dh)
        }
    }
}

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
        }

        // Isolate path and strip v1-excluded outer paint/shadow/filter state for the replay scope while
        // preserving the caller's transform, clip, globalAlpha, and solid/typography defaults.
        c.beginPath()
        dst.hasPendingRect = false
        dst.pendingRectInvalid = false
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
            switch cmd {
            case let .fillRect(x, y, w, h):
                guard executeFillRect(dst, x, y, w, h, fillStates: &fillStates, measure: false) else { return }
            case let .strokeRect(x, y, w, h):
                guard executeStrokeRect(dst, x, y, w, h, measure: false) else { return }
            case let .clearRect(x, y, w, h):
                guard executeClearRect(dst, x, y, w, h, measure: false) else { return }
            case let .drawImage(srcId, srcGen, sizing, sx, sy, sw, sh, idx, idy, dw, dh):
                guard let src = stateCanvas(for: srcId),
                      src.generation == srcGen,
                      src.width > 0, src.height > 0 else { continue }
                let width = sizing == .cropped ? sw : Double(src.width)
                let height = sizing == .cropped ? sh : Double(src.height)
                let destW = sizing == .natural ? width : dw
                let destH = sizing == .natural ? height : dh
                guard [sx, sy, width, height, idx, idy, destW, destH].allSatisfy({ $0.isFinite }) else { continue }
                guard executeDrawImage(dst, src, sx, sy, width, height, idx, idy, destW, destH, measure: false) else { return }
            case let .fillText(text, x, y, maxWidth):
                guard executeText(dst, text, x, y, maxWidth, isStroke: false, measure: false) else { return }
            case let .strokeText(text, x, y, maxWidth):
                guard executeText(dst, text, x, y, maxWidth, isStroke: true, measure: false) else { return }
            case let .pathBatch(words):
                dst.replayCompactPathBatch(words)
            case .pathStash:
                dst.stashCurrentPath()
            case .pathUnstash:
                dst.unstashCurrentPath(floor: pathStashFloor)
            case let .fill(evenOdd):
                guard executeFillPath(dst, rule: evenOdd ? .evenOdd : .winding, measure: false) else { return }
            case .stroke:
                guard executeStrokePath(dst, measure: false) else { return }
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
            }
        }
    }
}
