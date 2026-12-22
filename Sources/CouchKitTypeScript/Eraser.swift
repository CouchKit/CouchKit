/// Walks the token stream and blanks erasable TypeScript syntax out of the source bytes.
///
/// This file holds the eraser's state, byte blanking and expression-boundary tracking.
/// The grammar lives in extensions: `Eraser+Statements`, `Eraser+Declarations` and
/// `Eraser+Expressions`. Everything that reads or skips *types* belongs to `TypeScanner`.
struct Eraser {
    private(set) var out: [UInt8]
    var scanner: TypeScanner
    let filename: String?
    /// Byte offsets (`tok.start`) of tokens blanked by a postfix `as T`, `satisfies T` or `!` operator.
    var postfixBlankedTokenStarts = Set<Int>()
    /// Byte offsets (`tok.start`) of tokens blanked specifically by a postfix `!` assertion.
    var postfixBangTokenStarts = Set<Int>()
    /// Byte offsets (`tok.start`) of `}` tokens closing statement blocks or declarations
    /// (blocks, function/class declarations, arrow bodies, erased TS declarations),
    /// which never end an expression for a following postfix `!` / `as` / `satisfies`.
    var statementCloseBraces = Set<Int>()
    /// Byte offsets (`tok.start`) of `}` tokens closing arrow function block bodies (`() => {}`, `x => {}`).
    /// Like `statementCloseBraces`, they reject postfix `!`/`as`/`satisfies`, but unlike statement blocks
    /// they complete an expression across a newline (ASI) boundary.
    var arrowBlockCloseBraces = Set<Int>()

    init(bytes: [UInt8], tokens: [Token], filename: String?) {
        self.out = bytes
        self.scanner = TypeScanner(tokens: tokens)
        self.filename = filename
    }

    // MARK: Cursor

    var tokens: [Token] { scanner.tokens }

    var idx: Int {
        get { scanner.idx }
        set { scanner.idx = newValue }
    }

    var cur: Token { scanner.cur }

    func peek(_ offset: Int = 1) -> Token { scanner.peek(offset) }

    // MARK: Blanking & Expression Boundaries

    /// Writes one space per UTF-8 byte and keeps CR and LF, so lines and byte offsets do not move.
    /// Erased non-ASCII text therefore widens the line in UTF-16 units.
    mutating func blankBytes(_ start: Int, _ end: Int) {
        let lo = max(0, start)
        let hi = min(out.count, end)
        guard lo < hi else { return }
        for k in lo..<hi {
            let b = out[k]
            if b != 0x0A && b != 0x0D {
                out[k] = 0x20
            }
        }
    }

    mutating func blankTokens(_ startIdx: Int, _ endIdx: Int) {
        guard startIdx < endIdx, startIdx >= 0, endIdx <= tokens.count else { return }
        let startByte = tokens[startIdx].start
        var endByte = tokens[endIdx - 1].end
        if endIdx < tokens.count && tokens[endIdx].rawStart < tokens[endIdx].start {
            endByte = max(endByte, tokens[endIdx].start)
            scanner.tokens[endIdx].rawStart = tokens[endIdx].start
        }
        blankBytes(startByte, endByte)
    }

    mutating func blankPostfixOperator(_ startIdx: Int, _ endIdx: Int, isNonNullBang: Bool = false) {
        blankTokens(startIdx, endIdx)
        for k in startIdx..<endIdx {
            let s = tokens[k].start
            postfixBlankedTokenStarts.insert(s)
            if isNonNullBang {
                postfixBangTokenStarts.insert(s)
            }
        }
    }

    /// Last token before `idx` outside a blanked postfix operator.
    ///
    /// After blanking `as const`, the raw predecessor `const` cannot end an
    /// expression, but the cast's operand can, so chained postfix operators
    /// and the following ASI check key off the operand. Only postfix runs are
    /// skipped: a blanked `type`/`interface` statement still ends at its own
    /// tokens, so a following `!x` stays a prefix operator.
    func lastLiveToken(before idx: Int) -> Token? {
        lastLiveIndex(before: idx).map { tokens[$0] }
    }

    func lastLiveIndex(before idx: Int) -> Int? {
        var i = idx - 1
        while i >= 0 && postfixBlankedTokenStarts.contains(tokens[i].start) { i -= 1 }
        return i >= 0 ? i : nil
    }

    /// Whether the live token before `idx` ends an expression (a control
    /// header's closing `)` or a block/declaration's closing `}` does not).
    func liveExpressionEnds(before idx: Int) -> Bool {
        guard let i = lastLiveIndex(before: idx) else { return false }
        let tok = tokens[i]
        return tokenCanEndExpression(at: i)
            && !scanner.delimiters.controlHeaderCloses.contains(tok.start)
            && !statementCloseBraces.contains(tok.start)
    }

    /// Whether the live token before `idx` completes an expression/statement for ASI
    /// across a newline boundary (includes arrow function block bodies `() => {}`).
    func endsExpressionForASI(before idx: Int) -> Bool {
        guard let i = lastLiveIndex(before: idx) else { return false }
        let tok = tokens[i]
        if arrowBlockCloseBraces.contains(tok.start) { return true }
        if tok.kind == .ident && tok.text == "return" { return true }
        return tokenCanEndExpression(at: i)
            && !scanner.delimiters.controlHeaderCloses.contains(tok.start)
            && !statementCloseBraces.contains(tok.start)
    }

    /// Whether `<` or `<<` at `idx` can start generic call/instantiation type arguments.
    /// Walks back through blanked postfix `!` assertions (`f!<T>(x)`, `f!!<T>(x)`),
    /// but refuses to cross blanked `as` / `satisfies` casts (`x as number < 5, 4 > (3)`).
    func canStartCallTypeArgs(before idx: Int) -> Bool {
        var i = idx - 1
        while i >= 0 && postfixBangTokenStarts.contains(tokens[i].start) {
            i -= 1
        }
        guard i >= 0 else { return false }
        let tok = tokens[i]
        if postfixBlankedTokenStarts.contains(tok.start) { return false }
        if scanner.delimiters.controlHeaderCloses.contains(tok.start) { return false }
        if statementCloseBraces.contains(tok.start) { return false }
        return tokenCanStartTypeArgs(at: i)
    }

    /// An erased statement (`type`, `interface`, `declare`, `import type`) may
    /// sit between an unterminated expression and a line JavaScript would join
    /// to it. TypeScript ends the expression there, so write `;` into the
    /// erased span to keep that boundary.
    mutating func terminateExpression(beforeErasedStatementAt start: Int) {
        guard liveExpressionEnds(before: start) else { return }
        out[tokens[start].start] = UInt8(ascii: ";")
    }

    func unsupported(_ tok: Token, feature: String, hint: String) -> CouchTypeScriptError {
        .unsupportedSyntax(file: filename, line: tok.line, column: tok.col, feature: feature, hint: hint)
    }

    mutating func run() throws {
        try parseBlockContents(untilCloseBrace: false)
    }
}
