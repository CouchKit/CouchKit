import Foundation
import CoreGraphics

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
