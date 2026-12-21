import Foundation
import JavaScriptCore

/// Errors thrown by `CouchTypeScriptStripper` when a `.ts` file uses syntax that cannot be
/// erased without a bundler or runtime codegen.
public enum CouchTypeScriptError: LocalizedError, Equatable, Sendable {
    case unsupportedSyntax(file: String?, line: Int, column: Int, feature: String, hint: String)

    public var errorDescription: String? {
        switch self {
        case let .unsupportedSyntax(file, line, column, feature, hint):
            let loc = file.map { "\($0):\(line):\(column)" } ?? "line \(line):\(column)"
            return "\(loc): error: \(feature) is not supported in no-build TypeScript. \(hint)"
        }
    }
}

/// Zero-dependency, whitespace-preserving TypeScript type stripper for single-file CouchKit games.
///
/// Erases erasable TypeScript syntax (type annotations, `interface`, `type` aliases, `declare`,
/// `import type` / `export type`, empty `export {}`, generics, `as`, `satisfies`, `!` non-null
/// assertions, class modifiers and `implements`, overload signatures) by overwriting erased bytes
/// with ASCII spaces while preserving every newline verbatim so `JSContext` stack traces keep exact
/// 1:1 line and column numbers with the original `.ts` source.
///
/// Rejects non-erasable TypeScript constructs (`enum`, runtime `namespace`, constructor parameter
/// properties, legacy decorators, and runtime `import` / `export`) with actionable diagnostics.
public enum CouchTypeScriptStripper {
    /// Returns `true` when `url` has a TypeScript file extension (`.ts`, `.mts`, `.cts`).
    public static func isTypeScriptFile(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ext == "ts" || ext == "mts" || ext == "cts"
    }

    /// Strips erasable TypeScript syntax when `url` is a TypeScript file; returns `source`
    /// unchanged for `.js` / `.mjs` / `.cjs` files.
    public static func prepareScript(source: String, url: URL) throws -> String {
        guard isTypeScriptFile(url) else { return source }
        return try strip(source, filename: url.path)
    }

    /// Statically validates a TypeScript (or JavaScript) script by stripping erasable TS syntax
    /// and running JavaScriptCore's parser (`JSCheckScriptSyntax`) without executing side effects.
    /// Returns the stripped JavaScript source on success, or throws an Xcode-formatted diagnostic.
    public static func validateAndStrip(source: String, url: URL) throws -> String {
        let jsSource = try prepareScript(source: source, url: url)
        try checkJavaScriptSyntax(jsSource, url: url)
        return jsSource
    }

    /// Runs `JSCheckScriptSyntax` in an isolated `JSContext` without executing the script.
    public static func checkJavaScriptSyntax(_ jsSource: String, url: URL? = nil) throws {
        guard let ctx = JSContext() else { return }
        let scriptRef = JSStringCreateWithUTF8CString(jsSource)
        defer { JSStringRelease(scriptRef) }
        let urlRef: JSStringRef? = url.flatMap { JSStringCreateWithUTF8CString($0.path) }
        defer { if let u = urlRef { JSStringRelease(u) } }
        var exceptionRef: JSValueRef? = nil
        let ok = JSCheckScriptSyntax(ctx.jsGlobalContextRef, scriptRef, urlRef, 1, &exceptionRef)
        guard !ok else { return }
        let exc = exceptionRef.flatMap { JSValue(jsValueRef: $0, in: ctx) }
        let line = Int(exc?.objectForKeyedSubscript("line")?.toInt32() ?? 1)
        let col = Int(exc?.objectForKeyedSubscript("column")?.toInt32() ?? 1)
        let msg = exc?.toString() ?? "JavaScript syntax error after TypeScript stripping"
        throw CouchTypeScriptError.unsupportedSyntax(
            file: url?.path,
            line: max(1, line),
            column: max(1, col),
            feature: "Syntax error (\(msg))",
            hint: "Check for unsupported TypeScript syntax or a syntax error at this line. For non-erasable TS (enums, namespaces, decorators, multi-file imports), bundle with `esbuild src/main.ts --bundle --format=iife --outfile=game.js`."
        )
    }

    /// Strips erasable TypeScript syntax from `source`, preserving line and column numbers.
    public static func strip(_ source: String, filename: String? = nil) throws -> String {
        let bytes = Array(source.utf8)
        var lexer = Lexer(bytes: bytes)
        let tokens = lexer.tokenize()
        var stripper = Stripper(bytes: bytes, tokens: tokens, filename: filename)
        try stripper.run()
        return String(decoding: stripper.out, as: UTF8.self)
    }
}

// MARK: - Lexer

private enum TokKind: Equatable {
    case ident
    case number
    case string
    case templateNoSub
    case templateHead
    case templateMiddle
    case templateTail
    case regex
    case punct
    case eof
}

private struct Token {
    let kind: TokKind
    var start: Int
    var rawStart: Int
    let end: Int
    let line: Int
    var col: Int
    let precededByNewline: Bool
    var text: String

    init(
        kind: TokKind,
        start: Int,
        rawStart: Int? = nil,
        end: Int,
        line: Int,
        col: Int,
        precededByNewline: Bool,
        text: String
    ) {
        self.kind = kind
        self.start = start
        self.rawStart = rawStart ?? start
        self.end = end
        self.line = line
        self.col = col
        self.precededByNewline = precededByNewline
        self.text = text
    }
}

private struct Lexer {
    let bytes: [UInt8]
    var pos: Int = 0
    var line: Int = 1
    var col: Int = 1
    var pendingNewline: Bool = false

    private enum BraceKind {
        case normal
        case templateExpr
    }

    private enum ParenKind {
        case normal
        case controlHeader // if (...), while (...), for (...), with (...)
    }

    private static let regexAfterKeywords: Set<String> = [
        "return", "throw", "case", "in", "of", "instanceof", "typeof",
        "void", "delete", "new", "await", "yield", "else", "do",
        "as", "satisfies", "extends"
    ]

    private static let regexAfterPunct: Set<String> = [
        "(", "[", "{", ",", ";", ":", "?", "=", "=>", "!", "~",
        "&", "&&", "|", "||", "^", "+", "-", "*", "/", "%", "**",
        "<", ">", "<=", ">=", "==", "===", "!=", "!==",
        "+=", "-=", "*=", "/=", "%=", "**=", "<<=", ">>=", ">>>=",
        "&=", "|=", "^=", "&&=", "||=", "??=", "??", "<<", ">>", ">>>", "..."
    ]

    private static let controlHeaderKeywords: Set<String> = [
        "if", "while", "for", "with"
    ]

    mutating func tokenize() -> [Token] {
        var tokens: [Token] = []
        tokens.reserveCapacity(max(16, bytes.count / 6))
        var braceStack: [BraceKind] = []
        var parenStack: [ParenKind] = []
        var canStartRegex = true
        var lastTokenText = ""
        var lastTokenKind: TokKind = .eof

        while pos < bytes.count {
            skipWhitespaceAndComments()
            guard pos < bytes.count else { break }

            let start = pos
            let tokLine = line
            let tokCol = col
            let hadNewline = pendingNewline
            pendingNewline = false

            let b = bytes[pos]

            // Template literal continuation after closing `}` of `${...}`
            if b == 0x7D /* } */ {
                advance()
                if let top = braceStack.last, top == .templateExpr {
                    braceStack.removeLast()
                    let (kind, endPos) = scanTemplateTailOrMiddle(start: start)
                    let txt = slice(start, endPos)
                    tokens.append(Token(kind: kind, start: start, end: endPos, line: tokLine, col: tokCol, precededByNewline: hadNewline, text: txt))
                    if kind == .templateMiddle {
                        braceStack.append(.templateExpr)
                        canStartRegex = true
                    } else {
                        canStartRegex = false
                    }
                    lastTokenKind = kind
                    lastTokenText = txt
                    continue
                } else {
                    if !braceStack.isEmpty { braceStack.removeLast() }
                    tokens.append(Token(kind: .punct, start: start, end: pos, line: tokLine, col: tokCol, precededByNewline: hadNewline, text: "}"))
                    canStartRegex = true
                    lastTokenKind = .punct
                    lastTokenText = "}"
                    continue
                }
            }

            if b == 0x7B /* { */ {
                advance()
                braceStack.append(.normal)
                tokens.append(Token(kind: .punct, start: start, end: pos, line: tokLine, col: tokCol, precededByNewline: hadNewline, text: "{"))
                canStartRegex = true
                lastTokenKind = .punct
                lastTokenText = "{"
                continue
            }

            if b == 0x28 /* ( */ {
                advance()
                let isCtrl = (lastTokenKind == .ident && Self.controlHeaderKeywords.contains(lastTokenText))
                parenStack.append(isCtrl ? .controlHeader : .normal)
                tokens.append(Token(kind: .punct, start: start, end: pos, line: tokLine, col: tokCol, precededByNewline: hadNewline, text: "("))
                canStartRegex = true
                lastTokenKind = .punct
                lastTokenText = "("
                continue
            }

            if b == 0x29 /* ) */ {
                advance()
                let popped = parenStack.isEmpty ? ParenKind.normal : parenStack.removeLast()
                tokens.append(Token(kind: .punct, start: start, end: pos, line: tokLine, col: tokCol, precededByNewline: hadNewline, text: ")"))
                canStartRegex = (popped == .controlHeader)
                lastTokenKind = .punct
                lastTokenText = ")"
                continue
            }

            // Strings
            if b == 0x27 /* ' */ || b == 0x22 /* " */ {
                scanString(quote: b)
                let txt = slice(start, pos)
                tokens.append(Token(kind: .string, start: start, end: pos, line: tokLine, col: tokCol, precededByNewline: hadNewline, text: txt))
                canStartRegex = false
                lastTokenKind = .string
                lastTokenText = txt
                continue
            }

            // Template literals
            if b == 0x60 /* ` */ {
                advance()
                let (kind, endPos) = scanTemplateFromOpen(start: start)
                let txt = slice(start, endPos)
                tokens.append(Token(kind: kind, start: start, end: endPos, line: tokLine, col: tokCol, precededByNewline: hadNewline, text: txt))
                if kind == .templateHead {
                    braceStack.append(.templateExpr)
                    canStartRegex = true
                } else {
                    canStartRegex = false
                }
                lastTokenKind = kind
                lastTokenText = txt
                continue
            }

            // Regex literal vs `/` or `/=`
            if b == 0x2F /* / */ && canStartRegex {
                scanRegex()
                let txt = slice(start, pos)
                tokens.append(Token(kind: .regex, start: start, end: pos, line: tokLine, col: tokCol, precededByNewline: hadNewline, text: txt))
                canStartRegex = false
                lastTokenKind = .regex
                lastTokenText = txt
                continue
            }

            // Numbers (including .5)
            if isDigit(b) || (b == 0x2E && pos + 1 < bytes.count && isDigit(bytes[pos + 1])) {
                scanNumber()
                let txt = slice(start, pos)
                tokens.append(Token(kind: .number, start: start, end: pos, line: tokLine, col: tokCol, precededByNewline: hadNewline, text: txt))
                canStartRegex = false
                lastTokenKind = .number
                lastTokenText = txt
                continue
            }

            // Identifiers (including `#privateField` and Unicode identifiers)
            if isIdentStart(b) || (b == 0x23 /* # */ && pos + 1 < bytes.count && isIdentStart(bytes[pos + 1])) {
                advance()
                while pos < bytes.count && isIdentContinue(bytes[pos]) {
                    advance()
                }
                let txt = slice(start, pos)
                tokens.append(Token(kind: .ident, start: start, end: pos, line: tokLine, col: tokCol, precededByNewline: hadNewline, text: txt))
                canStartRegex = (lastTokenText != "." && lastTokenText != "?.") && Self.regexAfterKeywords.contains(txt)
                lastTokenKind = .ident
                lastTokenText = txt
                continue
            }

            // Punctuators
            let punct = scanPunctuator()
            tokens.append(Token(kind: .punct, start: start, end: pos, line: tokLine, col: tokCol, precededByNewline: hadNewline, text: punct))
            canStartRegex = Self.regexAfterPunct.contains(punct)
            lastTokenKind = .punct
            lastTokenText = punct
        }

        tokens.append(Token(kind: .eof, start: bytes.count, end: bytes.count, line: line, col: col, precededByNewline: pendingNewline, text: ""))
        return tokens
    }

    private mutating func advance() {
        let b = bytes[pos]
        pos += 1
        if b == 0x0A /* \n */ {
            line += 1
            col = 1
            pendingNewline = true
        } else if b == 0x0D /* \r */ {
            if pos < bytes.count && bytes[pos] == 0x0A {
                pos += 1
            }
            line += 1
            col = 1
            pendingNewline = true
        } else {
            col += 1
        }
    }

    private mutating func skipWhitespaceAndComments() {
        while pos < bytes.count {
            let b = bytes[pos]
            if b == 0x20 || b == 0x09 || b == 0x0B || b == 0x0C || b == 0x0A || b == 0x0D {
                advance()
                continue
            }
            // UTF-8 BOM
            if b == 0xEF && pos + 2 < bytes.count && bytes[pos + 1] == 0xBB && bytes[pos + 2] == 0xBF {
                pos += 3
                continue
            }
            // Hashbang at start of file
            if pos == 0 && b == 0x23 && pos + 1 < bytes.count && bytes[pos + 1] == 0x21 {
                while pos < bytes.count && bytes[pos] != 0x0A && bytes[pos] != 0x0D {
                    advance()
                }
                continue
            }
            // Single-line comment
            if b == 0x2F && pos + 1 < bytes.count && bytes[pos + 1] == 0x2F {
                advance(); advance()
                while pos < bytes.count && bytes[pos] != 0x0A && bytes[pos] != 0x0D {
                    advance()
                }
                continue
            }
            // Block comment
            if b == 0x2F && pos + 1 < bytes.count && bytes[pos + 1] == 0x2A {
                advance(); advance()
                while pos < bytes.count {
                    if bytes[pos] == 0x2A && pos + 1 < bytes.count && bytes[pos + 1] == 0x2F {
                        advance(); advance()
                        break
                    }
                    advance()
                }
                continue
            }
            break
        }
    }

    private mutating func scanString(quote: UInt8) {
        advance()
        while pos < bytes.count {
            let b = bytes[pos]
            if b == 0x5C /* \ */ {
                advance()
                if pos < bytes.count { advance() }
                continue
            }
            if b == quote {
                advance()
                return
            }
            if b == 0x0A || b == 0x0D {
                return
            }
            advance()
        }
    }

    private mutating func scanTemplateFromOpen(start: Int) -> (TokKind, Int) {
        while pos < bytes.count {
            let b = bytes[pos]
            if b == 0x5C {
                advance()
                if pos < bytes.count { advance() }
                continue
            }
            if b == 0x60 /* ` */ {
                advance()
                return (.templateNoSub, pos)
            }
            if b == 0x24 /* $ */ && pos + 1 < bytes.count && bytes[pos + 1] == 0x7B /* { */ {
                advance(); advance()
                return (.templateHead, pos)
            }
            advance()
        }
        return (.templateNoSub, pos)
    }

    private mutating func scanTemplateTailOrMiddle(start: Int) -> (TokKind, Int) {
        while pos < bytes.count {
            let b = bytes[pos]
            if b == 0x5C {
                advance()
                if pos < bytes.count { advance() }
                continue
            }
            if b == 0x60 /* ` */ {
                advance()
                return (.templateTail, pos)
            }
            if b == 0x24 /* $ */ && pos + 1 < bytes.count && bytes[pos + 1] == 0x7B /* { */ {
                advance(); advance()
                return (.templateMiddle, pos)
            }
            advance()
        }
        return (.templateTail, pos)
    }

    private mutating func scanRegex() {
        advance() // opening /
        var inClass = false
        while pos < bytes.count {
            let b = bytes[pos]
            if b == 0x5C {
                advance()
                if pos < bytes.count { advance() }
                continue
            }
            if b == 0x5B /* [ */ {
                inClass = true
                advance()
                continue
            }
            if b == 0x5D /* ] */ {
                inClass = false
                advance()
                continue
            }
            if b == 0x2F && !inClass {
                advance()
                while pos < bytes.count && isIdentContinue(bytes[pos]) {
                    advance()
                }
                return
            }
            if b == 0x0A || b == 0x0D {
                return
            }
            advance()
        }
    }

    private mutating func scanNumber() {
        if bytes[pos] == 0x30 && pos + 1 < bytes.count {
            let next = bytes[pos + 1]
            if next == 0x78 || next == 0x58 || next == 0x62 || next == 0x42 || next == 0x6F || next == 0x4F {
                advance(); advance()
                while pos < bytes.count && (isHexDigit(bytes[pos]) || bytes[pos] == 0x5F) {
                    advance()
                }
                if pos < bytes.count && bytes[pos] == 0x6E /* n */ { advance() }
                return
            }
        }
        while pos < bytes.count && (isDigit(bytes[pos]) || bytes[pos] == 0x5F) {
            advance()
        }
        if pos < bytes.count && bytes[pos] == 0x2E {
            advance()
            while pos < bytes.count && (isDigit(bytes[pos]) || bytes[pos] == 0x5F) {
                advance()
            }
        }
        if pos < bytes.count && (bytes[pos] == 0x65 || bytes[pos] == 0x45) {
            advance()
            if pos < bytes.count && (bytes[pos] == 0x2B || bytes[pos] == 0x2D) { advance() }
            while pos < bytes.count && (isDigit(bytes[pos]) || bytes[pos] == 0x5F) {
                advance()
            }
        }
        if pos < bytes.count && bytes[pos] == 0x6E /* n */ { advance() }
    }

    private mutating func scanPunctuator() -> String {
        let rem = bytes.count - pos
        // 4-char
        if rem >= 4 {
            let s4 = slice(pos, pos + 4)
            if s4 == ">>>=" {
                for _ in 0..<4 { advance() }
                return s4
            }
        }
        // 3-char
        if rem >= 3 {
            let s3 = slice(pos, pos + 3)
            switch s3 {
            case "===", "!==", ">>>", "<<=", ">>=", "**=", "&&=", "||=", "??=", "...":
                for _ in 0..<3 { advance() }
                return s3
            default: break
            }
        }
        // 2-char
        if rem >= 2 {
            let s2 = slice(pos, pos + 2)
            switch s2 {
            case "=>", "==", "!=", "<=", ">=", "&&", "||", "??", "++", "--",
                 "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<", ">>", "**":
                advance(); advance()
                return s2
            case "?.":
                // `?.` followed by digit is ternary `? .5` not optional chaining!
                if rem < 3 || !isDigit(bytes[pos + 2]) {
                    advance(); advance()
                    return s2
                }
            default: break
            }
        }
        let s1 = slice(pos, pos + 1)
        advance()
        return s1
    }

    private func slice(_ s: Int, _ e: Int) -> String {
        String(decoding: bytes[s..<e], as: UTF8.self)
    }

    private func isDigit(_ b: UInt8) -> Bool { b >= 0x30 && b <= 0x39 }
    private func isHexDigit(_ b: UInt8) -> Bool {
        isDigit(b) || (b >= 0x61 && b <= 0x66) || (b >= 0x41 && b <= 0x46)
    }
    private func isIdentStart(_ b: UInt8) -> Bool {
        (b >= 0x61 && b <= 0x7A) || (b >= 0x41 && b <= 0x5A) || b == 0x5F || b == 0x24 || b >= 0x80
    }
    private func isIdentContinue(_ b: UInt8) -> Bool {
        isIdentStart(b) || isDigit(b)
    }
}

// MARK: - Erasable TypeScript Stripper

private struct Stripper {
    let bytes: [UInt8]
    var out: [UInt8]
    var tokens: [Token]
    let filename: String?
    var idx: Int = 0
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
    /// Set when `skipBalancedAngles` reached `;` or EOF without its `>` or saw invalid `<<` nesting.
    var unclosedTypeArguments = false
    /// Undo log active only during speculative lookahead (`tryParseArrowFunction` / `type` rollback)
    /// so in-place token splits can be reverted if lookahead fails.
    var tokenUndoLog: [(Int, Token)]? = nil
    /// Memoized open-angle token indices whose `<...>` content failed type-argument syntax parsing,
    /// guaranteeing linear time even on chained `<` comparison expressions.
    var failedAngleListStarts = Set<Int>()
    /// Memoized open-angle token indices proven unclosed before their enclosing `;`/`)`/`]`/`}`/EOF
    /// during `skipBalancedAngles`, mapping `<` index -> stop index (strictly `> start`),
    /// preventing repeated full-suffix scans while guaranteeing forward progress.
    var unclosedAngleEnds: [Int: Int] = [:]
    /// Memoized open-angle token indices that bailed out during speculative `skipBalancedAngles`
    /// (bare `?` or expression-only keyword), mapping `<` index -> stop index (strictly `> start`).
    var failedSpeculativeAngleEnds: [Int: Int] = [:]
    /// Memoized `:` token indices after `)` where speculative arrow return-type lookahead failed.
    var failedSpeculativeReturnColons = Set<Int>()
    /// Byte offsets (`tok.start`) of `)` tokens that close an `if`/`while`/`for`/`with` header.
    /// Such a `)` never ends an expression, so a following `!` or `as` is not postfix.
    let controlHeaderCloses: Set<Int>
    /// Precomputed matching closing delimiter token indices (valid across the entire run
    /// because `tokens` is never resized by insertions or removals).
    let matchingParen: [Int: Int]
    let matchingBracket: [Int: Int]
    let matchingBrace: [Int: Int]

    init(bytes: [UInt8], tokens: [Token], filename: String?) {
        self.bytes = bytes
        self.out = bytes
        self.tokens = tokens
        self.filename = filename
        var closes = Set<Int>()
        var parens: [Int: Int] = [:]
        var brackets: [Int: Int] = [:]
        var braces: [Int: Int] = [:]
        var openParen: [Int] = []
        var openBracket: [Int] = []
        var openBrace: [Int] = []
        for (i, tok) in tokens.enumerated() where tok.kind == .punct {
            switch tok.text {
            case "(":
                openParen.append(i)
            case ")":
                if let o = openParen.popLast() {
                    parens[o] = i
                    if o > 0 {
                        var k = o - 1
                        if tokens[k].kind == .ident && tokens[k].text == "await" && k > 0 { k -= 1 }
                        let kw = tokens[k]
                        let isMember = k > 0 && (tokens[k - 1].text == "." || tokens[k - 1].text == "?.")
                        if kw.kind == .ident && !isMember && ["if", "while", "for", "with"].contains(kw.text) { closes.insert(tok.start) }
                    }
                }
            case "[":
                openBracket.append(i)
            case "]":
                if let o = openBracket.popLast() { brackets[o] = i }
            case "{":
                openBrace.append(i)
            case "}":
                if let o = openBrace.popLast() { braces[o] = i }
            default:
                break
            }
        }
        controlHeaderCloses = closes
        matchingParen = parens
        matchingBracket = brackets
        matchingBrace = braces
    }

    var cur: Token { tokens[min(idx, tokens.count - 1)] }

    func peek(_ offset: Int = 1) -> Token {
        let j = idx + offset
        if j < 0 { return tokens[0] }
        return tokens[min(j, tokens.count - 1)]
    }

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
            tokens[endIdx].rawStart = tokens[endIdx].start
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
    private func lastLiveToken(before idx: Int) -> Token? {
        lastLiveIndex(before: idx).map { tokens[$0] }
    }

    private func lastLiveIndex(before idx: Int) -> Int? {
        var i = idx - 1
        while i >= 0 && postfixBlankedTokenStarts.contains(tokens[i].start) { i -= 1 }
        return i >= 0 ? i : nil
    }

    /// Whether the live token before `idx` ends an expression (a control
    /// header's closing `)` or a block/declaration's closing `}` does not).
    private func liveExpressionEnds(before idx: Int) -> Bool {
        guard let i = lastLiveIndex(before: idx) else { return false }
        let tok = tokens[i]
        return tokenCanEndExpression(at: i)
            && !controlHeaderCloses.contains(tok.start)
            && !statementCloseBraces.contains(tok.start)
    }

    /// Whether the live token before `idx` completes an expression/statement for ASI
    /// across a newline boundary (includes arrow function block bodies `() => {}`).
    private func endsExpressionForASI(before idx: Int) -> Bool {
        guard let i = lastLiveIndex(before: idx) else { return false }
        let tok = tokens[i]
        if arrowBlockCloseBraces.contains(tok.start) { return true }
        if tok.kind == .ident && tok.text == "return" { return true }
        return tokenCanEndExpression(at: i)
            && !controlHeaderCloses.contains(tok.start)
            && !statementCloseBraces.contains(tok.start)
    }

    /// Whether `<` or `<<` at `idx` can start generic call/instantiation type arguments.
    /// Walks back through blanked postfix `!` assertions (`f!<T>(x)`, `f!!<T>(x)`),
    /// but refuses to cross blanked `as` / `satisfies` casts (`x as number < 5, 4 > (3)`).
    private func canStartCallTypeArgs(before idx: Int) -> Bool {
        var i = idx - 1
        while i >= 0 && postfixBangTokenStarts.contains(tokens[i].start) {
            i -= 1
        }
        guard i >= 0 else { return false }
        let tok = tokens[i]
        if postfixBlankedTokenStarts.contains(tok.start) { return false }
        if controlHeaderCloses.contains(tok.start) { return false }
        if statementCloseBraces.contains(tok.start) { return false }
        return tokenCanStartTypeArgs(at: i)
    }

    /// An erased statement (`type`, `interface`, `declare`, `import type`) may
    /// sit between an unterminated expression and a line JavaScript would join
    /// to it. TypeScript ends the expression there, so write `;` into the
    /// erased span to keep that boundary.
    private mutating func terminateExpression(beforeErasedStatementAt start: Int) {
        guard liveExpressionEnds(before: start) else { return }
        out[tokens[start].start] = UInt8(ascii: ";")
    }

    func unsupported(_ tok: Token, feature: String, hint: String) -> CouchTypeScriptError {
        .unsupportedSyntax(file: filename, line: tok.line, column: tok.col, feature: feature, hint: hint)
    }

    mutating func run() throws {
        try parseBlockContents(untilCloseBrace: false)
    }

    // MARK: Statement / Block Parsing

    private mutating func parseBlockContents(
        untilCloseBrace: Bool,
        recordStatementClose: Bool = false,
        recordArrowClose: Bool = false
    ) throws {
        var atStatementStart = true

        while cur.kind != .eof {
            let loopStart = idx
            if untilCloseBrace && cur.text == "}" {
                if recordStatementClose {
                    statementCloseBraces.insert(cur.start)
                }
                if recordArrowClose {
                    arrowBlockCloseBraces.insert(cur.start)
                }
                idx += 1
                return
            }

            // Legacy decorators at statement start
            if atStatementStart && cur.text == "@" {
                throw unsupported(
                    cur,
                    feature: "TypeScript decorators (`@decorator`)",
                    hint: "Use a helper function wrapper or bundle with `esbuild`."
                )
            }

            // Statement-level TypeScript declarations & diagnostics
            if atStatementStart {
                if try tryHandleStatementStart() {
                    atStatementStart = true
                    continue
                }
            }

            // Handle variable declarations (`let`, `const`, `var`)
            if cur.kind == .ident && (cur.text == "let" || cur.text == "const" || cur.text == "var") {
                // Check `const enum`
                if cur.text == "const" && peek(1).kind == .ident && peek(1).text == "enum" && !peek(1).precededByNewline {
                    throw unsupported(
                        cur,
                        feature: "`const enum`",
                        hint: "Use a plain object with `as const` (e.g. `const Dir = { Up: 0, Down: 1 } as const`), or bundle with `esbuild`."
                    )
                }
                idx += 1
                try parseVariableBindingList()
                atStatementStart = (cur.text == ";" || cur.precededByNewline)
                continue
            }

            // `function` declaration or expression
            if cur.kind == .ident && cur.text == "function" {
                let isStmt = atStatementStart || (cur.precededByNewline && endsExpressionForASI(before: idx))
                try parseFunction(isStatement: isStmt)
                atStatementStart = isStmt
                continue
            }

            // `async function`
            if cur.kind == .ident && cur.text == "async" && peek(1).kind == .ident && peek(1).text == "function" && !peek(1).precededByNewline {
                let isStmt = atStatementStart || (cur.precededByNewline && endsExpressionForASI(before: idx))
                let asyncIdx = idx
                idx += 1
                try parseFunction(isStatement: isStmt, modifierStartIdx: asyncIdx)
                atStatementStart = isStmt
                continue
            }

            // `abstract class` or `class`
            if cur.kind == .ident && cur.text == "abstract" && peek(1).kind == .ident && peek(1).text == "class" && !peek(1).precededByNewline {
                let isStmt = atStatementStart || (cur.precededByNewline && endsExpressionForASI(before: idx))
                blankTokens(idx, idx + 1)
                idx += 1
                try parseClass(isStatement: isStmt)
                atStatementStart = isStmt
                continue
            }
            if cur.kind == .ident && cur.text == "class" {
                let isStmt = atStatementStart || (cur.precededByNewline && endsExpressionForASI(before: idx))
                try parseClass(isStatement: isStmt)
                atStatementStart = isStmt
                continue
            }

            // `catch (err: unknown)`
            if cur.kind == .ident && cur.text == "catch" && peek(1).text == "(" {
                idx += 2 // catch (
                try skipBindingPattern()
                if cur.text == ":" {
                    let colonIdx = idx
                    idx += 1
                    skipType(stopAtComma: false, stopAtAssign: false, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: false)
                    blankTokens(colonIdx, idx)
                }
                if cur.text == ")" { idx += 1 }
                atStatementStart = true
                continue
            }

            // `switch`, `if`, `while`, `for`, `with`
            if cur.kind == .ident && (cur.text == "if" || cur.text == "while" || cur.text == "with" || cur.text == "switch") && peek(1).text == "(" {
                idx += 2
                try parseExpressionGroup(closeDelim: ")")
                atStatementStart = true
                continue
            }
            if cur.kind == .ident && cur.text == "case" {
                idx += 1
                try parseSubExpressionUntil(delims: [":"])
                if cur.text == ":" { idx += 1 }
                atStatementStart = true
                continue
            }
            if cur.kind == .ident && cur.text == "default" && peek(1).text == ":" {
                idx += 2
                atStatementStart = true
                continue
            }
            if (atStatementStart || (cur.precededByNewline && endsExpressionForASI(before: idx))) && cur.kind == .ident && peek(1).text == ":" {
                // Labeled statement (`label: { ... }`)
                idx += 2
                atStatementStart = true
                continue
            }
            if cur.kind == .ident && cur.text == "for" {
                idx += 1
                if cur.kind == .ident && cur.text == "await" { idx += 1 }
                if cur.text == "(" {
                    idx += 1
                    try parseForHeader()
                }
                atStatementStart = true
                continue
            }

            // Block `{ ... }` vs Object literal `{ ... }`
            if cur.text == "{" {
                let isArrowBody = idx > 0 && tokens[idx - 1].text == "=>"
                if atStatementStart || isPreviousBlockOpener() || (cur.precededByNewline && endsExpressionForASI(before: idx)) {
                    idx += 1
                    try parseBlockContents(untilCloseBrace: true, recordStatementClose: true, recordArrowClose: isArrowBody)
                    atStatementStart = !isArrowBody
                } else {
                    try parseObjectLiteral()
                    atStatementStart = false
                }
                continue
            }

            // Parentheses: check for arrow function `(a: T): R =>`
            if cur.text == "(" {
                if try tryParseArrowFunction(startIdx: idx, genericEndIdx: nil) {
                    atStatementStart = false
                    continue
                }
                idx += 1
                try parseExpressionGroup(closeDelim: ")")
                atStatementStart = false
                continue
            }

            // Generic arrow function `<T>(x: T): T =>` in expression position
            if cur.text == "<" && canStartGenericArrow() {
                if let closeAngle = matchTypeParamList(from: idx),
                   tokens[closeAngle].text == "(",
                   try tryParseArrowFunction(startIdx: closeAngle, genericEndIdx: closeAngle, genericStartIdx: idx) {
                    atStatementStart = false
                    continue
                }
            }

            // Array literal `[...]`
            if cur.text == "[" {
                idx += 1
                try parseExpressionGroup(closeDelim: "]")
                atStatementStart = false
                continue
            }

            // Expressions & postfix TS operators (`as`, `satisfies`, `!`, call `<T>(...)`)
            try handleExpressionToken(atStatementStart: &atStatementStart)
            if idx == loopStart { idx += 1 }
        }
    }

    private func isPreviousBlockOpener() -> Bool {
        guard idx > 0 else { return true }
        let prev = tokens[idx - 1]
        if prev.text == ")" || prev.text == ";" || prev.text == "{" || prev.text == "}" || prev.text == "=>" {
            return true
        }
        if prev.kind == .ident && (prev.text == "else" || prev.text == "do" || prev.text == "try" || prev.text == "catch" || prev.text == "finally") {
            return true
        }
        return false
    }

    private mutating func tryHandleStatementStart() throws -> Bool {
        guard cur.kind == .ident else { return false }

        switch cur.text {
        case "interface":
            // `interface Foo { ... }` or `interface Foo<T> extends Bar { ... }`
            let next = peek(1)
            if next.kind == .ident && !next.precededByNewline {
                let afterName = peek(2)
                if afterName.text == "{" || afterName.text == "<" || afterName.text == "extends" {
                    let start = idx
                    idx += 2 // interface Name
                    if cur.text == "<" { skipBalancedAngles() }
                    if cur.kind == .ident && cur.text == "extends" {
                        idx += 1
                        while cur.kind != .eof && cur.text != "{" {
                            if cur.text == "<" || cur.text == "<<" { skipBalancedAngles() }
                            else { idx += 1 }
                        }
                    }
                    if cur.text == "{" { skipBalancedBraces() }
                    if idx > start && tokens[idx - 1].text == "}" {
                        statementCloseBraces.insert(tokens[idx - 1].start)
                    }
                    blankTokens(start, idx)
                    terminateExpression(beforeErasedStatementAt: start)
                    return true
                }
            }
            return false

        case "type":
            // `type Foo = ...` or `type Foo<T> = ...`
            let next = peek(1)
            if next.kind == .ident && !next.precededByNewline {
                let afterName = peek(2)
                if afterName.text == "=" || afterName.text == "<" {
                    let start = idx
                    idx += 2 // type Name
                    tokenUndoLog = []
                    if cur.text == "<" { skipBalancedAngles() }
                    if cur.text == "=" {
                        tokenUndoLog = nil
                        idx += 1
                        skipTypeAliasRHS()
                        if cur.text == ";" { idx += 1 }
                        if idx > start && tokens[idx - 1].text == "}" {
                            statementCloseBraces.insert(tokens[idx - 1].start)
                        }
                        blankTokens(start, idx)
                        terminateExpression(beforeErasedStatementAt: start)
                        return true
                    } else {
                        if let undo = tokenUndoLog {
                            for (i, oldTok) in undo.reversed() {
                                tokens[i] = oldTok
                            }
                        }
                        tokenUndoLog = nil
                        // Roll back if it wasn't actually a type alias
                        idx = start
                    }
                }
            }
            return false

        case "declare":
            // Ambient declaration: `declare const/let/var/function/class/interface/type/enum/namespace/module/global ...`
            let next = peek(1)
            if next.kind == .ident && !next.precededByNewline {
                let start = idx
                idx += 1
                skipAmbientDeclaration()
                if idx > start && tokens[idx - 1].text == "}" {
                    statementCloseBraces.insert(tokens[idx - 1].start)
                }
                blankTokens(start, idx)
                terminateExpression(beforeErasedStatementAt: start)
                return true
            }
            return false

        case "import":
            // `import type ...` is erasable; value `import ...` needs a bundler.
            if peek(1).kind == .ident && peek(1).text == "type" && !peek(1).precededByNewline {
                let start = idx
                idx += 2
                skipImportExportRest()
                blankTokens(start, idx)
                terminateExpression(beforeErasedStatementAt: start)
                return true
            }
            // Dynamic `import(...)` expression is not a static import statement
            if peek(1).text == "(" || peek(1).text == "." {
                return false
            }
            throw unsupported(
                cur,
                feature: "ES module `import`",
                hint: "No-build `.ts` runs single-file scripts. Use `import type` for types, or bundle multi-file modules with `esbuild src/main.ts --bundle --format=iife --outfile=game.js`."
            )

        case "export":
            // `export type ...` -> erase completely
            if peek(1).kind == .ident && peek(1).text == "type" && !peek(1).precededByNewline {
                let start = idx
                idx += 2
                skipImportExportRest()
                blankTokens(start, idx)
                terminateExpression(beforeErasedStatementAt: start)
                return true
            }
            // `export interface ...` / `export declare ...` -> erase `export` + type declaration
            if peek(1).kind == .ident && (peek(1).text == "interface" || peek(1).text == "declare") && !peek(1).precededByNewline {
                let start = idx
                idx += 1
                if try tryHandleStatementStart() {
                    blankTokens(start, start + 1)
                    return true
                }
                idx = start
            }
            // Empty `export {}` or `export {};` (common single-file TS scope marker) -> erase cleanly!
            if peek(1).text == "{" && peek(2).text == "}" {
                let start = idx
                idx += 3
                statementCloseBraces.insert(tokens[idx - 1].start)
                if cur.text == ";" { idx += 1 }
                blankTokens(start, idx)
                terminateExpression(beforeErasedStatementAt: start)
                return true
            }
            throw unsupported(
                cur,
                feature: "Value `export`",
                hint: "Remove `export` for single-file no-build `.ts` (empty `export {}` and `export type` are supported), or bundle with `esbuild`."
            )

        case "enum":
            let next = peek(1)
            if next.kind == .ident && !next.precededByNewline && peek(2).text == "{" {
                throw unsupported(
                    cur,
                    feature: "TypeScript `enum`",
                    hint: "Use a plain object with `as const` (e.g. `const Mode = { A: 0, B: 1 } as const`), or bundle with `esbuild`."
                )
            }
            return false

        case "namespace":
            let next = peek(1)
            if next.kind == .ident && !next.precededByNewline {
                throw unsupported(
                    cur,
                    feature: "Runtime `namespace`",
                    hint: "Use a plain object or bundle multi-file modules with `esbuild`."
                )
            }
            return false

        default:
            return false
        }
    }

    // MARK: Functions & Arrows

    private mutating func parseFunction(isStatement: Bool, modifierStartIdx: Int? = nil) throws {
        let fnStart = modifierStartIdx ?? idx
        idx += 1 // function
        if cur.text == "*" { idx += 1 } // generator
        if cur.kind == .ident { idx += 1 } // name

        // Generic type parameters: `function foo<T, U extends V>(...)`
        if cur.text == "<" {
            let gStart = idx
            skipBalancedAngles()
            blankTokens(gStart, idx)
        }

        // Parameters
        if cur.text == "(" {
            try parseParameterList(isConstructor: false)
        }

        // Optional return type `: ReturnType`
        if cur.text == ":" {
            let retStart = idx
            idx += 1
            skipType(stopAtComma: false, stopAtAssign: false, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: true)
            blankTokens(retStart, idx)
        }

        // Body vs overload signature (no `{`)
        if cur.text == "{" {
            idx += 1
            try parseBlockContents(untilCloseBrace: true, recordStatementClose: isStatement)
        } else if isStatement {
            // Overload signature (`function foo(x: number): void;`) -> erase entire signature!
            if cur.text == ";" { idx += 1 }
            blankTokens(fnStart, idx)
        }
    }

    private mutating func tryParseArrowFunction(startIdx: Int, genericEndIdx: Int?, genericStartIdx: Int? = nil) throws -> Bool {
        guard tokens[startIdx].text == "(" else { return false }
        guard let closeParen = findMatchingParen(from: startIdx) else { return false }
        let afterParen = closeParen + 1
        guard afterParen < tokens.count else { return false }

        var returnColonIdx: Int? = nil
        var arrowIdx: Int? = nil

        if tokens[afterParen].text == "=>" && !tokens[afterParen].precededByNewline {
            arrowIdx = afterParen
        } else if tokens[afterParen].text == ":" {
            if failedSpeculativeReturnColons.contains(afterParen) {
                return false
            }
            // Look ahead past return type to confirm `=>`
            let saved = idx
            let savedUnclosed = unclosedTypeArguments
            tokenUndoLog = []
            idx = afterParen + 1
            unclosedTypeArguments = false
            skipType(
                stopAtComma: false,
                stopAtAssign: false,
                stopAtCloseAngle: false,
                stopAtArrow: true,
                stopAtBrace: false,
                speculative: true
            )
            if !unclosedTypeArguments && cur.text == "=>" && !cur.precededByNewline {
                returnColonIdx = afterParen
                arrowIdx = idx
            } else {
                failedSpeculativeReturnColons.insert(afterParen)
                if let undo = tokenUndoLog {
                    for (i, oldTok) in undo.reversed() {
                        tokens[i] = oldTok
                    }
                }
            }
            unclosedTypeArguments = savedUnclosed
            tokenUndoLog = nil
            idx = saved
        }

        guard let foundArrow = arrowIdx else { return false }

        // Confirmed arrow function!
        if let gStart = genericStartIdx, let gEnd = genericEndIdx {
            blankTokens(gStart, gEnd)
        }
        idx = startIdx
        try parseParameterList(isConstructor: false)
        if let rc = returnColonIdx {
            blankTokens(rc, foundArrow)
            idx = foundArrow
        }
        // Consume `=>`
        if cur.text == "=>" { idx += 1 }
        if cur.text == "{" {
            idx += 1
            try parseBlockContents(untilCloseBrace: true, recordStatementClose: true, recordArrowClose: true)
        }
        return true
    }

    private mutating func parseParameterList(isConstructor: Bool) throws {
        guard cur.text == "(" else { return }
        idx += 1 // (
        var isFirstParam = true

        while cur.kind != .eof && cur.text != ")" {
            let loopStart = idx
            if cur.text == "," {
                idx += 1
                isFirstParam = false
                continue
            }

            // Decorator on parameter
            if cur.text == "@" {
                throw unsupported(
                    cur,
                    feature: "Parameter decorators",
                    hint: "Remove decorators or bundle with `esbuild`."
                )
            }

            // `this: Context` pseudo-parameter (must be first)
            if isFirstParam && cur.kind == .ident && cur.text == "this" && peek(1).text == ":" {
                let thisStart = idx
                idx += 2 // this :
                skipType(stopAtComma: true, stopAtAssign: false, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: false)
                if cur.text == "," { idx += 1 }
                blankTokens(thisStart, idx)
                isFirstParam = false
                continue
            }

            // Constructor parameter properties (`public`/`private`/`protected`/`readonly`) -> reject!
            if isConstructor && cur.kind == .ident &&
                (cur.text == "public" || cur.text == "private" || cur.text == "protected" || cur.text == "readonly" || cur.text == "override") {
                let next = peek(1)
                if next.kind == .ident || next.text == "readonly" || next.text == "override" {
                    throw unsupported(
                        cur,
                        feature: "Constructor parameter property (`\(cur.text) \(next.text)`)",
                        hint: "Declare the field on the class and assign `this.\(next.text) = \(next.text)` in the constructor, or bundle with `esbuild`."
                    )
                }
            }

            if cur.text == "..." { idx += 1 }

            try skipBindingPattern()

            // Optional `?` and/or type annotation `: Type`
            let annStart = idx
            if cur.text == "?" { idx += 1 }
            if cur.text == ":" {
                idx += 1
                skipType(stopAtComma: true, stopAtAssign: true, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: false)
            }
            if idx > annStart {
                blankTokens(annStart, idx)
            }

            // Optional default initializer `= expr`
            if cur.text == "=" {
                idx += 1
                try parseSubExpressionUntil(delims: [",", ")"])
            }
            isFirstParam = false
            if idx == loopStart { idx += 1 }
        }

        if cur.text == ")" { idx += 1 }
    }

    // MARK: Classes

    private mutating func parseClass(isStatement: Bool) throws {
        idx += 1 // class
        if cur.kind == .ident && cur.text != "extends" && cur.text != "implements" {
            idx += 1
        }
        // Class type parameters `<T>`
        if cur.text == "<" {
            let s = idx
            skipBalancedAngles()
            blankTokens(s, idx)
        }
        // `extends Base<T>` (keep Base expression, strip `<T>`)
        if cur.kind == .ident && cur.text == "extends" {
            idx += 1
            while cur.kind != .eof && cur.text != "{" && !(cur.kind == .ident && cur.text == "implements") {
                if cur.text == "<" || cur.text == "<<" {
                    let s = idx
                    skipBalancedAngles()
                    blankTokens(s, idx)
                } else if cur.text == "(" {
                    idx += 1
                    try parseExpressionGroup(closeDelim: ")")
                } else {
                    idx += 1
                }
            }
        }
        // `implements Foo, Bar<T>`
        if cur.kind == .ident && cur.text == "implements" {
            let s = idx
            idx += 1
            while cur.kind != .eof && cur.text != "{" {
                if cur.text == "<" || cur.text == "<<" { skipBalancedAngles() }
                else { idx += 1 }
            }
            blankTokens(s, idx)
        }

        guard cur.text == "{" else { return }
        idx += 1 // {

        while cur.kind != .eof && cur.text != "}" {
            if cur.text == ";" {
                idx += 1
                continue
            }
            if cur.text == "@" {
                throw unsupported(
                    cur,
                    feature: "Class member decorators",
                    hint: "Remove decorators or bundle with `esbuild`."
                )
            }

            let memberStart = idx
            var isDeclare = false
            var isAbstract = false

            // Consume member modifiers
            while cur.kind == .ident {
                let t = cur.text
                let next = peek(1)
                let isModifierFollow = !next.precededByNewline && next.text != "(" && next.text != ":" && next.text != "=" && next.text != ";" && next.text != "}" && next.text != "?" && next.text != "!"
                if !isModifierFollow { break }

                if t == "public" || t == "private" || t == "protected" || t == "readonly" || t == "override" {
                    blankTokens(idx, idx + 1)
                    idx += 1
                } else if t == "declare" {
                    isDeclare = true
                    idx += 1
                } else if t == "abstract" {
                    isAbstract = true
                    idx += 1
                } else if t == "static" || t == "async" || t == "accessor" {
                    idx += 1
                } else if (t == "get" || t == "set") && next.text != "<" {
                    idx += 1
                } else {
                    break
                }
            }

            // `static { ... }` static initialization block
            if cur.text == "{" {
                idx += 1
                try parseBlockContents(untilCloseBrace: true, recordStatementClose: true)
                continue
            }

            // Index signature `[key: string]: any;`
            if cur.text == "[" && isIndexSignature(at: idx) {
                skipBalancedBrackets()
                if cur.text == ":" {
                    idx += 1
                    skipTypeAliasRHS()
                }
                if cur.text == ";" { idx += 1 }
                blankTokens(memberStart, idx)
                continue
            }

            // Member name (identifier, string, number, `*method`, or `[computed]`)
            if cur.text == "*" { idx += 1 }
            var memberName = ""
            if cur.text == "[" {
                idx += 1
                try parseExpressionGroup(closeDelim: "]")
            } else if cur.kind == .ident || cur.kind == .string || cur.kind == .number {
                memberName = cur.text
                idx += 1
            } else {
                idx += 1
                continue
            }

            // Optional `?` or definite `!` on field/method
            if cur.text == "?" || cur.text == "!" {
                blankTokens(idx, idx + 1)
                idx += 1
            }

            // Method or constructor: `<T>(...) : ReturnType { ... }`
            if cur.text == "<" || cur.text == "(" {
                if cur.text == "<" {
                    let s = idx
                    skipBalancedAngles()
                    blankTokens(s, idx)
                }
                try parseParameterList(isConstructor: memberName == "constructor")
                if cur.text == ":" {
                    let s = idx
                    idx += 1
                    skipType(stopAtComma: false, stopAtAssign: false, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: true)
                    blankTokens(s, idx)
                }
                if cur.text == "{" {
                    idx += 1
                    try parseBlockContents(untilCloseBrace: true, recordStatementClose: true)
                } else {
                    // Abstract method or overload signature
                    if cur.text == ";" { idx += 1 }
                    if isAbstract || isDeclare || true {
                        blankTokens(memberStart, idx)
                    }
                }
                continue
            }

            // Field with optional `: Type` and optional `= init`
            if cur.text == ":" {
                let s = idx
                idx += 1
                skipType(stopAtComma: false, stopAtAssign: true, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: false)
                blankTokens(s, idx)
            }
            if cur.text == "=" {
                idx += 1
                try parseSubExpressionUntil(delims: [";", "}"], stopOnStatementNewline: true)
            }
            if cur.text == ";" { idx += 1 }
            if isDeclare || isAbstract {
                blankTokens(memberStart, idx)
            }
        }

        if cur.text == "}" {
            if isStatement {
                statementCloseBraces.insert(cur.start)
            }
            idx += 1
        }
    }

    private func isIndexSignature(at start: Int) -> Bool {
        // `[ident : Type]` vs computed property `[expr]`
        guard start + 2 < tokens.count else { return false }
        return tokens[start].text == "[" && tokens[start + 1].kind == .ident && tokens[start + 2].text == ":"
    }

    // MARK: Variable Declarations & `for` Headers

    private mutating func parseVariableBindingList() throws {
        while cur.kind != .eof {
            try skipBindingPattern()

            // Definite assignment `!` and/or type annotation `: Type`
            let annStart = idx
            if cur.text == "!" && peek(1).text == ":" { idx += 1 }
            if cur.text == ":" {
                idx += 1
                skipType(stopAtComma: true, stopAtAssign: true, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: false)
            }
            if idx > annStart {
                blankTokens(annStart, idx)
            }

            // Initializer `= expr`
            if cur.text == "=" {
                idx += 1
                try parseSubExpressionUntil(delims: [",", ";", ")"], stopOnStatementNewline: true)
            }

            if cur.text == "," {
                idx += 1
                continue
            }
            break
        }
    }

    private mutating func parseForHeader() throws {
        while cur.kind != .eof && cur.text != ")" {
            let loopStart = idx
            if cur.kind == .ident && (cur.text == "let" || cur.text == "const" || cur.text == "var") {
                idx += 1
                try parseVariableBindingList()
                if idx == loopStart { idx += 1 }
                continue
            }
            if cur.text == ";" {
                idx += 1
                continue
            }
            var dummy = false
            try handleExpressionToken(atStatementStart: &dummy)
            if idx == loopStart { idx += 1 }
        }
        if cur.text == ")" { idx += 1 }
    }

    private mutating func skipBindingPattern() throws {
        if cur.text == "{" {
            idx += 1
            while cur.kind != .eof && cur.text != "}" {
                if cur.text == "..." { idx += 1 }
                if cur.text == "[" {
                    idx += 1
                    try parseExpressionGroup(closeDelim: "]")
                } else if cur.kind == .ident || cur.kind == .string || cur.kind == .number {
                    idx += 1
                }
                if cur.text == ":" {
                    idx += 1
                    try skipBindingPattern()
                }
                if cur.text == "=" {
                    idx += 1
                    try parseSubExpressionUntil(delims: [",", "}"])
                }
                if cur.text == "," { idx += 1 }
                else if cur.text != "}" { break }
            }
            if cur.text == "}" { idx += 1 }
        } else if cur.text == "[" {
            idx += 1
            while cur.kind != .eof && cur.text != "]" {
                if cur.text == "," { idx += 1; continue }
                if cur.text == "..." { idx += 1 }
                try skipBindingPattern()
                if cur.text == "=" {
                    idx += 1
                    try parseSubExpressionUntil(delims: [",", "]"])
                }
                if cur.text == "," { idx += 1 }
                else if cur.text != "]" { break }
            }
            if cur.text == "]" { idx += 1 }
        } else if cur.kind == .ident {
            idx += 1
        }
    }

    // MARK: Object Literals & Expression Groups

    private mutating func parseObjectLiteral() throws {
        guard cur.text == "{" else { return }
        idx += 1 // {

        while cur.kind != .eof && cur.text != "}" {
            let loopStart = idx
            if cur.text == "," { idx += 1; continue }
            if cur.text == "..." {
                idx += 1
                try parseSubExpressionUntil(delims: [",", "}"])
                continue
            }

            // Optional `async` / `get` / `set` / `*` before method name
            if cur.kind == .ident && (cur.text == "async" || cur.text == "get" || cur.text == "set") {
                let next = peek(1)
                if next.text != ":" && next.text != "," && next.text != "}" && next.text != "(" {
                    idx += 1
                }
            }
            if cur.text == "*" { idx += 1 }

            // Property key
            if cur.text == "[" {
                idx += 1
                try parseExpressionGroup(closeDelim: "]")
            } else if cur.kind == .ident || cur.kind == .string || cur.kind == .number {
                idx += 1
            } else {
                idx += 1
                continue
            }

            // Object method: `foo<T>(a: number): void { ... }`
            if cur.text == "<" || cur.text == "(" {
                if cur.text == "<" {
                    let s = idx
                    skipBalancedAngles()
                    blankTokens(s, idx)
                }
                try parseParameterList(isConstructor: false)
                if cur.text == ":" {
                    let s = idx
                    idx += 1
                    skipType(stopAtComma: false, stopAtAssign: false, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: true)
                    blankTokens(s, idx)
                }
                if cur.text == "{" {
                    idx += 1
                    try parseBlockContents(untilCloseBrace: true)
                }
                continue
            }

            // Property value `: expr`
            if cur.text == ":" {
                idx += 1
                try parseSubExpressionUntil(delims: [",", "}"])
            } else if cur.text == "=" {
                // Destructuring default in assignment expression
                idx += 1
                try parseSubExpressionUntil(delims: [",", "}"])
            }
            if idx == loopStart { idx += 1 }
        }

        if cur.text == "}" { idx += 1 }
    }

    private mutating func parseExpressionGroup(closeDelim: String) throws {
        var atStart = false
        while cur.kind != .eof && cur.text != closeDelim {
            let loopStart = idx
            try handleExpressionToken(atStatementStart: &atStart)
            if idx == loopStart { idx += 1 }
        }
        if cur.text == closeDelim { idx += 1 }
    }

    private mutating func parseSubExpressionUntil(delims: Set<String>, stopOnStatementNewline: Bool = false) throws {
        var atStart = false
        var prevEndedExpr = false
        while cur.kind != .eof {
            if delims.contains(cur.text) { break }
            if stopOnStatementNewline && prevEndedExpr && cur.precededByNewline && !continuesExpressionOnNewLine(cur) {
                break
            }
            if cur.text == ";" || cur.text == "}" || cur.text == ")" || cur.text == "]" {
                break
            }
            let before = idx
            try handleExpressionToken(atStatementStart: &atStart)
            if idx == before { idx += 1 }
            prevEndedExpr = endsExpressionForASI(before: idx)
        }
    }

    private func continuesExpressionOnNewLine(_ tok: Token) -> Bool {
        if tok.kind == .templateNoSub || tok.kind == .templateHead {
            return true
        }
        switch tok.text {
        case ".", "?.", "?", ":", "&&", "||", "??", "+", "-", "*", "/", "%", "**",
             "==", "===", "!=", "!==", "<", ">", "<=", ">=", "<<", ">>", ">>>",
             "&", "|", "^", "=>", "as", "satisfies", "instanceof", "in", ",", "(", "[":
            return true
        default:
            return false
        }
    }

    private mutating func handleExpressionToken(atStatementStart: inout Bool) throws {
        let tok = cur

        // Nested structures inside expressions
        if tok.text == "(" {
            if try tryParseArrowFunction(startIdx: idx, genericEndIdx: nil) {
                atStatementStart = false
                return
            }
            idx += 1
            try parseExpressionGroup(closeDelim: ")")
            atStatementStart = false
            return
        }
        if tok.text == "[" {
            idx += 1
            try parseExpressionGroup(closeDelim: "]")
            atStatementStart = false
            return
        }
        if tok.text == "{" {
            let isArrowBody = idx > 0 && tokens[idx - 1].text == "=>"
            if isPreviousBlockOpener() {
                idx += 1
                try parseBlockContents(untilCloseBrace: true, recordStatementClose: true, recordArrowClose: isArrowBody)
                atStatementStart = !isArrowBody
            } else {
                try parseObjectLiteral()
                atStatementStart = false
            }
            return
        }
        if tok.kind == .ident && tok.text == "function" {
            try parseFunction(isStatement: false)
            atStatementStart = false
            return
        }
        if tok.kind == .ident && tok.text == "async" && peek(1).kind == .ident && peek(1).text == "function" && !peek(1).precededByNewline {
            let s = idx
            idx += 1
            try parseFunction(isStatement: false, modifierStartIdx: s)
            atStatementStart = false
            return
        }
        if tok.kind == .ident && tok.text == "class" {
            try parseClass(isStatement: false)
            atStatementStart = false
            return
        }
        if tok.kind == .ident && tok.text == "abstract" && peek(1).kind == .ident && peek(1).text == "class" && !peek(1).precededByNewline {
            blankTokens(idx, idx + 1)
            idx += 1
            try parseClass(isStatement: false)
            atStatementStart = false
            return
        }

        // Generic arrow function `<T>(x: T) => ...`
        if tok.text == "<" && canStartGenericArrow() {
            if let closeAngle = matchTypeParamList(from: idx),
               tokens[closeAngle].text == "(",
               try tryParseArrowFunction(startIdx: closeAngle, genericEndIdx: closeAngle, genericStartIdx: idx) {
                atStatementStart = false
                return
            }
        }

        // Postfix `as Type` / `satisfies Type` — chainable in TS:
        // `x as const satisfies T`, `x as A as B`, `x! as T`
        if tok.kind == .ident && (tok.text == "as" || tok.text == "satisfies") && !tok.precededByNewline {
            if liveExpressionEnds(before: idx), let prev = lastLiveToken(before: idx),
               prev.text != "." && prev.text != "?." {
                let s = idx
                idx += 1
                unclosedTypeArguments = false
                skipType(stopAtComma: true, stopAtAssign: true, stopAtCloseAngle: false, stopAtArrow: true, stopAtBrace: false)
                if unclosedTypeArguments || !spanIsTypeSyntax(s + 1, idx) || cur.text == "=" || cur.text == ">>=" || cur.text == ">>>=" {
                    throw unsupported(
                        tok,
                        feature: "a comparison or operator directly after `\(tok.text) Type`",
                        hint: "Parenthesize the cast: `(x \(tok.text) T) < y`."
                    )
                }
                let castsPostfixUpdate = prev.text == "++" || prev.text == "--"
                if cur.precededByNewline && !castsPostfixUpdate && (["[", "(", ".", "?."].contains(cur.text) || cur.kind == .templateNoSub || cur.kind == .templateHead) {
                    throw unsupported(
                        cur,
                        feature: "a line starting with `\(cur.text)` after `\(tok.text) Type`",
                        hint: "TypeScript ends the statement before this line but JavaScript would join them. Add a `;` after the cast."
                    )
                }
                blankPostfixOperator(s, idx)
                atStatementStart = false
                return
            }
        }

        // Postfix non-null assertion `expr!` (not `!=`, not prefix `!expr`, not on new line,
        // and never after a statement block or declaration closing `}`).
        if tok.text == "!" && !tok.precededByNewline {
            if liveExpressionEnds(before: idx) {
                blankPostfixOperator(idx, idx + 1, isNonNullBang: true)
                idx += 1
                atStatementStart = false
                return
            }
        }

        // Generic call / instantiation type arguments: `fn<A, B>(...)`, `f!<T>(...)`, `new Map<string, number>()`, `tag<T>`...``
        if (tok.text == "<" || tok.text == "<<") && canStartCallTypeArgs(before: idx) {
            if let afterAngle = matchCallTypeArguments(from: idx) {
                blankTokens(idx, afterAngle)
                idx = afterAngle
                atStatementStart = false
                return
            }
        }

        // Statement boundary tracking
        if tok.text == ";" {
            idx += 1
            atStatementStart = true
            return
        }

        idx += 1
        if tok.kind == .ident && (tok.text == "return" || tok.text == "else" || tok.text == "do" || tok.text == "try" || tok.text == "catch" || tok.text == "finally") {
            atStatementStart = (tok.text == "else" || tok.text == "do" || tok.text == "try" || tok.text == "catch" || tok.text == "finally")
        } else {
            atStatementStart = false
        }
    }

    /// False when tokens `start..<end` contain an operator no type can contain,
    /// i.e. the "type" after `as`/`satisfies` swallowed a comparison.
    private func spanIsTypeSyntax(_ start: Int, _ end: Int) -> Bool {
        guard start < end else { return true }
        var computedKeyDepth = 0
        for i in start..<end {
            let t = tokens[i]
            if t.kind == .punct && t.text == "[" && i > start && (tokens[i - 1].text == "{" || tokens[i - 1].text == ",") {
                computedKeyDepth += 1
                continue
            }
            if computedKeyDepth > 0 {
                if t.kind == .punct && t.text == "[" { computedKeyDepth += 1 }
                if t.kind == .punct && t.text == "]" { computedKeyDepth -= 1 }
                continue
            }
            if t.kind == .regex { return false }
            guard t.kind == .punct else { continue }
            let next = i + 1 < tokens.count ? tokens[i + 1] : t
            switch t.text {
            case "&&", "||", "??", "*", "/", "%", "**", "==", "===", "!=", "!==", "<=",
                 "++", "--", "!", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "~", "^":
                return false
            case "-", "+":
                if next.text == "readonly" || next.text == "?" { continue }
                guard next.kind == .number else { return false }
                if i > start {
                    let prev = tokens[i - 1]
                    if prev.kind == .number || prev.kind == .string || prev.text == ")" || prev.text == "]" || prev.text == "}" {
                        return false
                    }
                }
            default:
                continue
            }
        }
        return true
    }

    private func closingAngleWidth(_ t: String) -> Int? {
        switch t {
        case ">", ">=": return 1
        case ">>", ">>=": return 2
        case ">>>", ">>>=": return 3
        default: return nil
        }
    }

    private func isKeywordType(at i: Int) -> Bool {
        guard i >= 0, i < tokens.count, tokens[i].kind == .ident else { return false }
        if i > 0 && (tokens[i - 1].text == "." || tokens[i - 1].text == "?." || tokens[i - 1].text == "typeof") { return false }
        switch tokens[i].text {
        case "number", "string", "boolean", "bigint", "symbol", "object", "any", "unknown",
             "never", "void", "undefined", "null", "this", "true", "false":
            return true
        default:
            return false
        }
    }

    private func isMemberProperty(at i: Int) -> Bool {
        i > 0 && tokens[i].kind == .ident && (tokens[i - 1].text == "." || tokens[i - 1].text == "?.")
    }

    /// Keywords that are never valid as standalone type names or unenclosed type tokens
    /// (when not accessed as member properties after `.`/`?.`).
    private func isExpressionOnlyKeyword(_ text: String) -> Bool {
        switch text {
        case "class", "function", "return", "throw", "var",
             "if", "else", "for", "while", "do", "switch",
             "try", "catch", "finally", "break", "continue",
             "debugger", "with":
            return true
        default:
            return false
        }
    }

    private func tokenCanEndExpression(at i: Int) -> Bool {
        let tok = tokens[i]
        switch tok.kind {
        case .number, .string, .templateNoSub, .templateTail, .regex:
            return true
        case .ident:
            if isMemberProperty(at: i) { return true }
            switch tok.text {
            case "return", "throw", "case", "in", "of", "instanceof", "typeof",
                 "void", "delete", "new", "await", "yield", "else", "do",
                 "let", "const", "var", "as", "satisfies", "extends":
                return false
            default:
                return true
            }
        case .punct:
            return tok.text == ")" || tok.text == "]" || tok.text == "}" || tok.text == "++" || tok.text == "--"
        case .templateHead, .templateMiddle, .eof:
            return false
        }
    }

    private func tokenCanStartTypeArgs(at i: Int) -> Bool {
        let tok = tokens[i]
        if tok.kind == .ident {
            return tokenCanEndExpression(at: i)
        }
        return tok.text == ")" || tok.text == "]" || tok.text == "?."
    }

    private func canStartGenericArrow() -> Bool {
        guard idx > 0 else { return true }
        let prev = tokens[idx - 1]
        if prev.kind == .ident && prev.text == "async" && !isMemberProperty(at: idx - 1) { return true }
        return !liveExpressionEnds(before: idx)
    }

    // MARK: Type Grammar Skipping

    private mutating func skipTypeAliasRHS() {
        skipType(stopAtComma: false, stopAtAssign: false, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: false, isAliasRHS: true)
    }

    private mutating func skipType(
        stopAtComma: Bool,
        stopAtAssign: Bool,
        stopAtCloseAngle: Bool,
        stopAtArrow: Bool,
        stopAtBrace: Bool,
        isAliasRHS: Bool = false,
        speculative: Bool = false
    ) {
        var expectType = true
        var conditionalDepth = 0

        while cur.kind != .eof {
            let t = cur.text

            // Hard terminators at depth 0
            if t == ";" || t == ")" || t == "]" || t == "}" { break }
            if stopAtBrace && t == "{" && !expectType { break }
            if stopAtComma && t == "," { break }
            if stopAtAssign && t == "=" { break }
            if stopAtArrow && t == "=>" { break }
            if stopAtCloseAngle && (t == ">" || t == ">>" || t == ">>>") { break }

            // ASI termination when a type is complete and a new line starts a non-type-continuation token
            if !expectType && cur.precededByNewline {
                if t != "|" && t != "&" && t != "?" && t != ":" && t != "extends" && t != "[" && t != "." && t != "is" {
                    break
                }
            }

            if expectType {
                // Leading `|` or `&` in union/intersection
                if t == "|" || t == "&" {
                    idx += 1
                    continue
                }
                // Prefix type operators
                if cur.kind == .ident && (t == "readonly" || t == "keyof" || t == "unique" || t == "infer" || t == "abstract" || t == "asserts") {
                    idx += 1
                    continue
                }
                if cur.kind == .ident && t == "typeof" {
                    idx += 1
                    // `typeof a.b.c` or `typeof import(...)` (with optional instantiation type args `<...>`)
                    if cur.kind == .ident {
                        let isImport = cur.text == "import"
                        idx += 1
                        if isImport && cur.text == "(" { skipBalancedParens() }
                        while cur.text == "." && peek(1).kind == .ident { idx += 2 }
                        if !cur.precededByNewline && (cur.text == "<" || cur.text == "<<") {
                            if !skipBalancedAngles(stopOnBareTernary: speculative) { break }
                        }
                    }
                    expectType = false
                    continue
                }
                if cur.kind == .ident && t == "new" {
                    idx += 1
                    if cur.text == "<" {
                        if !skipBalancedAngles(stopOnBareTernary: speculative) { break }
                    }
                    if cur.text == "(" { skipBalancedParens() }
                    if cur.text == "=>" { idx += 1; continue }
                    expectType = false
                    continue
                }
                // Generic function type `<T>(...) => R`
                if t == "<" {
                    if !skipBalancedAngles(stopOnBareTernary: speculative) { break }
                    if cur.text == "(" {
                        skipBalancedParens()
                        if cur.text == "=>" {
                            idx += 1
                            continue
                        }
                    }
                    expectType = false
                    continue
                }
                // Parenthesized type or function type `(a: T) => R`
                if t == "(" {
                    skipBalancedParens()
                    if cur.text == "=>" {
                        idx += 1
                        expectType = true
                        continue
                    }
                    expectType = false
                    continue
                }
                // Object / mapped type `{ ... }`
                if t == "{" {
                    skipBalancedBraces()
                    expectType = false
                    continue
                }
                // Tuple type `[...]`
                if t == "[" {
                    skipBalancedBrackets()
                    expectType = false
                    continue
                }
                // Negative number literal type `-1`
                if t == "-" && peek(1).kind == .number {
                    idx += 2
                    expectType = false
                    continue
                }
                // Identifiers (including dotted `A.B.C` and `import("...").Foo`)
                if cur.kind == .ident {
                    if speculative && isExpressionOnlyKeyword(t) && !isMemberProperty(at: idx) {
                        unclosedTypeArguments = true
                        break
                    }
                    idx += 1
                    while cur.text == "." && peek(1).kind == .ident {
                        idx += 2
                    }
                    // `import("mod").Type`
                    if tokens[idx - 1].text == "import" && cur.text == "(" {
                        skipBalancedParens()
                        while cur.text == "." && peek(1).kind == .ident { idx += 2 }
                    }
                    expectType = false
                    continue
                }
                // Literal types: string, number, template literal
                if cur.kind == .string || cur.kind == .number || cur.kind == .templateNoSub {
                    idx += 1
                    expectType = false
                    continue
                }
                if cur.kind == .templateHead {
                    skipTemplateType()
                    expectType = false
                    continue
                }
                break
            } else {
                // Postfix & binary type continuations
                if t == "<" || t == "<<" {
                    // Type arguments follow a type name (`Array<number>`, `typeof f<T>`, `Box<<T>(v: T) => T>`),
                    // never a keyword, literal or parenthesized type.
                    if !cur.precededByNewline && tokens[idx - 1].kind == .ident && !isKeywordType(at: idx - 1) {
                        if !skipBalancedAngles(stopOnBareTernary: speculative) { break }
                        continue
                    }
                    break
                }
                if t == "[" {
                    // Array `T[]` or indexed access `T[K]`
                    if !cur.precededByNewline {
                        skipBalancedBrackets()
                        continue
                    }
                    break
                }
                if t == "|" || t == "&" {
                    idx += 1
                    expectType = true
                    continue
                }
                if cur.kind == .ident && t == "is" && !cur.precededByNewline {
                    // Type predicate `x is Foo`
                    idx += 1
                    expectType = true
                    continue
                }
                if cur.kind == .ident && t == "extends" {
                    idx += 1
                    conditionalDepth += 1
                    expectType = true
                    continue
                }
                if t == "?" && conditionalDepth > 0 {
                    idx += 1
                    expectType = true
                    continue
                }
                if t == ":" && conditionalDepth > 0 {
                    idx += 1
                    conditionalDepth -= 1
                    expectType = true
                    continue
                }
                if isAliasRHS && t == "?" && !cur.precededByNewline {
                    idx += 1
                    expectType = true
                    continue
                }
                // Anything else ends the type!
                break
            }
        }
    }

    private mutating func skipTemplateType() {
        idx += 1 // templateHead
        var depth = 1
        while cur.kind != .eof && depth > 0 {
            if cur.kind == .templateHead { depth += 1 }
            else if cur.kind == .templateTail { depth -= 1 }
            idx += 1
        }
    }

    private mutating func skipAmbientDeclaration() {
        // Handle `declare global { ... }`, `declare module "x" { ... }`, `declare namespace X { ... }`,
        // `declare class/interface/enum/function/const/let/var/type ...`
        var braceSeen = false
        while cur.kind != .eof {
            if cur.text == "{" {
                skipBalancedBraces()
                braceSeen = true
                if cur.text == ";" { idx += 1 }
                return
            }
            if cur.text == ";" {
                idx += 1
                return
            }
            if cur.text == "(" {
                skipBalancedParens()
                continue
            }
            if cur.text == "[" {
                skipBalancedBrackets()
                continue
            }
            if cur.text == "<" || cur.text == "<<" {
                skipBalancedAngles()
                continue
            }
            // ASI end for `declare const x: number\n`
            if !braceSeen && cur.precededByNewline && cur.text != "|" && cur.text != "&" && cur.text != ":" && cur.text != "=" && cur.text != "extends" && cur.text != "implements" {
                return
            }
            idx += 1
        }
    }

    private mutating func skipImportExportRest() {
        while cur.kind != .eof {
            if cur.text == ";" {
                idx += 1
                return
            }
            if cur.text == "{" {
                skipBalancedBraces()
                continue
            }
            if cur.kind == .string {
                idx += 1
                if cur.text == ";" { idx += 1 }
                return
            }
            if cur.precededByNewline && cur.text != "from" && cur.text != "as" && cur.text != "," {
                return
            }
            idx += 1
        }
    }

    // MARK: Balanced Delimiter Helpers & Disambiguation

    private func findMatchingParen(from start: Int) -> Int? {
        matchingParen[start]
    }

    /// Checks whether `<...>` starting at `start` is a valid generic arrow type parameter list
    /// `<T, U extends V = W>` (or `<T,>`) and returns the index immediately after `>`.
    private func matchTypeParamList(from start: Int) -> Int? {
        guard start < tokens.count && tokens[start].text == "<" else { return nil }
        var j = start + 1
        guard j < tokens.count else { return nil }
        var sawParam = false

        while j < tokens.count && tokens[j].kind != .eof {
            if tokens[j].text == ">" {
                return sawParam ? j + 1 : nil
            }
            if tokens[j].kind == .ident && (tokens[j].text == "const" || tokens[j].text == "in" || tokens[j].text == "out") {
                j += 1
            }
            guard j < tokens.count && tokens[j].kind == .ident else { return nil }
            sawParam = true
            j += 1

            // Optional `extends Type` / `= DefaultType`
            if j < tokens.count && tokens[j].kind == .ident && tokens[j].text == "extends" {
                j += 1
                guard let next = scanNestedTypeInAngles(from: j) else { return nil }
                j = next
            }
            if j < tokens.count && tokens[j].text == "=" {
                j += 1
                guard let next = scanNestedTypeInAngles(from: j) else { return nil }
                j = next
            }

            if j < tokens.count && tokens[j].text == "," {
                j += 1
                continue
            }
            if j < tokens.count && tokens[j].text == ">" {
                return j + 1
            }
            return nil
        }
        return nil
    }

    /// Scans a type inside `<...>` up to `,`, `=`, or `>` at angle depth 0.
    private func scanNestedTypeInAngles(from start: Int) -> Int? {
        var j = start
        var angle = 0
        var paren = 0
        var bracket = 0
        var brace = 0
        var consumed = false

        while j < tokens.count && tokens[j].kind != .eof {
            let t = tokens[j].text
            if angle == 0 && paren == 0 && bracket == 0 && brace == 0 {
                if t == "," || t == "=" || t == ">" { return consumed ? j : nil }
                if t == ";" { return nil }
            }
            if t == "<" { angle += 1 }
            else if t == "<<" { angle += 2 }
            else if t == ">" {
                if angle > 0 { angle -= 1 }
                else { return consumed ? j : nil }
            } else if t == ">>" {
                if angle >= 2 { angle -= 2 }
                else { return nil }
            } else if t == ">>>" {
                if angle >= 3 { angle -= 3 }
                else { return nil }
            } else if t == "(" { paren += 1 }
            else if t == ")" { paren -= 1; if paren < 0 { return nil } }
            else if t == "[" { bracket += 1 }
            else if t == "]" { bracket -= 1; if bracket < 0 { return nil } }
            else if t == "{" { brace += 1 }
            else if t == "}" { brace -= 1; if brace < 0 { return nil } }
            consumed = true
            j += 1
        }
        return nil
    }

    /// Read-only recursive-descent cursor for validating TypeScript type-argument lists `<T, U>`
    /// in call/instantiation position without mutating `tokens`. Tracks a per-token byte offset
    /// so compound angle tokens (`<<`, `>>`, `>>>`, `>=`, `>>=`, `>>>=`) are split virtually.
    private struct TypeCursor {
        let tokens: [Token]
        let matchingParen: [Int: Int]
        var index: Int
        var offset: Int = 0
        /// Set whenever a recursive parse check stops due to the depth guard rather than invalid syntax,
        /// so outer callers never poison `failedStarts` with a depth-exhausted inner `<`.
        var hitDepthLimit: Bool = false

        var isEOF: Bool { index >= tokens.count || tokens[index].kind == .eof }
        var curTok: Token { tokens[min(index, tokens.count - 1)] }

        private func closeAngleCount(_ text: String) -> Int {
            switch text {
            case ">", ">=": return 1
            case ">>", ">>=": return 2
            case ">>>", ">>>=": return 3
            default: return 0
            }
        }

        private func isKeywordTypeName(_ text: String) -> Bool {
            switch text {
            case "number", "string", "boolean", "bigint", "symbol", "object", "any", "unknown",
                 "never", "void", "undefined", "null", "this", "true", "false":
                return true
            default:
                return false
            }
        }

        private func isStandaloneReservedTypeName(_ text: String) -> Bool {
            switch text {
            case "this", "true", "false", "null", "void":
                return true
            default:
                return false
            }
        }

        private func isReservedNonTypeKeyword(_ text: String) -> Bool {
            switch text {
            case "super", "break", "case", "catch", "class", "const", "continue", "debugger",
                 "default", "delete", "do", "else", "enum", "export", "extends", "finally",
                 "for", "function", "if", "import", "in", "instanceof", "new", "return",
                 "switch", "throw", "try", "typeof", "var", "while", "with":
                return true
            default:
                return false
            }
        }

        func peekIsOpenAngle() -> Bool {
            guard !isEOF else { return false }
            if offset == 0 { return curTok.text == "<" || curTok.text == "<<" }
            return curTok.text == "<<" && offset == 1
        }

        mutating func consumeOpenAngle() -> Bool {
            guard !isEOF else { return false }
            if curTok.text == "<" && offset == 0 {
                index += 1
                return true
            }
            if curTok.text == "<<" {
                if offset == 0 {
                    offset = 1
                    return true
                }
                if offset == 1 {
                    offset = 0
                    index += 1
                    return true
                }
            }
            return false
        }

        func peekIsCloseAngle() -> Bool {
            guard !isEOF else { return false }
            return offset < closeAngleCount(curTok.text)
        }

        mutating func consumeCloseAngle() -> Bool {
            guard !isEOF else { return false }
            let t = curTok.text
            let angles = closeAngleCount(t)
            guard offset < angles else { return false }
            offset += 1
            if offset == t.count {
                offset = 0
                index += 1
            }
            return true
        }

        func peekIsEquals() -> Bool {
            guard !isEOF else { return false }
            if offset == 0 { return curTok.text == "=" }
            let t = curTok.text
            return t.hasSuffix("=") && offset == closeAngleCount(t)
        }

        mutating func consumeEquals() -> Bool {
            guard peekIsEquals() else { return false }
            offset = 0
            index += 1
            return true
        }

        func peekText(_ s: String) -> Bool {
            guard !isEOF && offset == 0 else { return false }
            return curTok.text == s
        }

        mutating func consumeText(_ s: String) -> Bool {
            guard peekText(s) else { return false }
            index += 1
            return true
        }

        func peekIdent(_ s: String? = nil) -> Bool {
            guard !isEOF && offset == 0 && curTok.kind == .ident else { return false }
            if let s { return curTok.text == s }
            return true
        }

        mutating func consumeIdent(_ s: String? = nil) -> Bool {
            guard peekIdent(s) else { return false }
            index += 1
            return true
        }

        mutating func parseAngleTypeArgList(failedStarts: inout Set<Int>, depth: Int) -> Bool {
            guard depth < 64 else {
                hitDepthLimit = true
                return false
            }
            let startIdx = index
            let startOffset = offset
            if startOffset == 0 && failedStarts.contains(startIdx) { return false }
            guard consumeOpenAngle() else { return false }
            let hadDepthLimitBefore = hitDepthLimit
            hitDepthLimit = false
            var sawArg = false
            while !isEOF && !peekIsCloseAngle() {
                guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else {
                    let exhausted = hitDepthLimit
                    hitDepthLimit = hadDepthLimitBefore || exhausted
                    if startOffset == 0 && !exhausted { failedStarts.insert(startIdx) }
                    return false
                }
                sawArg = true
                if consumeText(",") { continue }
                break
            }
            guard sawArg && consumeCloseAngle() else {
                let exhausted = hitDepthLimit
                hitDepthLimit = hadDepthLimitBefore || exhausted
                if startOffset == 0 && !exhausted { failedStarts.insert(startIdx) }
                return false
            }
            hitDepthLimit = hadDepthLimitBefore || hitDepthLimit
            return true
        }

        mutating func parseType(allowConditional: Bool, failedStarts: inout Set<Int>, depth: Int) -> Bool {
            guard depth < 64 else {
                hitDepthLimit = true
                return false
            }
            guard parseUnionOrIntersection(failedStarts: &failedStarts, depth: depth + 1) else { return false }
            if allowConditional && consumeIdent("extends") {
                guard parseType(allowConditional: false, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                guard consumeText("?") else { return false }
                guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                guard consumeText(":") else { return false }
                guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
            }
            return true
        }

        private mutating func parseUnionOrIntersection(failedStarts: inout Set<Int>, depth: Int) -> Bool {
            if peekText("|") || peekText("&") { index += 1 }
            guard parseTypeTerm(failedStarts: &failedStarts, depth: depth + 1) else { return false }
            while peekText("|") || peekText("&") {
                index += 1
                guard parseTypeTerm(failedStarts: &failedStarts, depth: depth + 1) else { return false }
            }
            return true
        }

        private mutating func parseTypeTerm(failedStarts: inout Set<Int>, depth: Int) -> Bool {
            guard depth < 64 else {
                hitDepthLimit = true
                return false
            }
            guard !isEOF else { return false }
            // `abstract new (...) => R` or `new <T>(...) => R`
            if peekIdent("abstract") && index + 1 < tokens.count && tokens[index + 1].kind == .ident && tokens[index + 1].text == "new" {
                index += 1
            }
            if consumeIdent("new") {
                if peekIsOpenAngle() {
                    guard parseTypeParamList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                }
                guard parseParamList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                guard consumeText("=>") else { return false }
                return parseReturnType(failedStarts: &failedStarts, depth: depth + 1)
            }
            // Generic function type `<T>(params) => ReturnType`
            if peekIsOpenAngle() {
                guard parseTypeParamList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                guard parseParamList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                guard consumeText("=>") else { return false }
                return parseReturnType(failedStarts: &failedStarts, depth: depth + 1)
            }
            if consumeIdent("readonly") || consumeIdent("keyof") || consumeIdent("unique") {
                return parseTypeTerm(failedStarts: &failedStarts, depth: depth + 1)
            }
            if consumeIdent("infer") {
                guard consumeIdent() else { return false }
                if consumeIdent("extends") {
                    guard parseType(allowConditional: false, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                }
                return true
            }
            if consumeIdent("typeof") {
                if peekIdent("import") && index + 1 < tokens.count && tokens[index + 1].text == "(" {
                    guard parseImportType(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                } else {
                    guard consumeIdent() else { return false }
                    while consumeText(".") {
                        guard consumeIdent() else { return false }
                    }
                    if peekIsOpenAngle() && !curTok.precededByNewline {
                        guard parseAngleTypeArgList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                    }
                }
                return parsePostfixBrackets(failedStarts: &failedStarts, depth: depth + 1)
            }
            guard parsePrimaryType(failedStarts: &failedStarts, depth: depth + 1) else { return false }
            return parsePostfixBrackets(failedStarts: &failedStarts, depth: depth + 1)
        }

        private mutating func parsePostfixBrackets(failedStarts: inout Set<Int>, depth: Int) -> Bool {
            while peekText("[") && !curTok.precededByNewline {
                index += 1
                if consumeText("]") { continue }
                guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                guard consumeText("]") else { return false }
            }
            return true
        }

        private mutating func parsePrimaryType(failedStarts: inout Set<Int>, depth: Int) -> Bool {
            guard depth < 64 else {
                hitDepthLimit = true
                return false
            }
            guard !isEOF else { return false }

            // Parenthesized type `(T)` vs function type `(params) => ReturnType`
            if peekText("(") {
                guard let closeParen = matchingParen[index] else { return false }
                if closeParen + 1 < tokens.count && tokens[closeParen + 1].text == "=>" && !tokens[closeParen + 1].precededByNewline {
                    guard parseParamList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                    guard consumeText("=>") else { return false }
                    return parseReturnType(failedStarts: &failedStarts, depth: depth + 1)
                }
                index += 1
                guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                return consumeText(")")
            }

            // Tuple type `[T, U?]` / `[x: number, ...rest: boolean[]]`
            if consumeText("[") {
                while !isEOF && !peekText("]") {
                    _ = consumeText("...")
                    if peekIdent() {
                        if index + 1 < tokens.count && tokens[index + 1].text == ":" {
                            index += 2
                        } else if index + 2 < tokens.count && tokens[index + 1].text == "?" && tokens[index + 2].text == ":" {
                            index += 3
                        }
                    }
                    guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                    _ = consumeText("?")
                    if consumeText(",") { continue }
                    break
                }
                return consumeText("]")
            }

            // Object type literal `{ ... }` or mapped type `{ [K in T]: U }`
            if peekText("{") {
                return parseObjectType(failedStarts: &failedStarts, depth: depth + 1)
            }

            // Negative numeric literal type `-1`, `-1n`
            if peekText("-") && index + 1 < tokens.count && tokens[index + 1].kind == .number {
                index += 2
                return true
            }

            // Literal types: string, number, template literal
            if offset == 0 && (curTok.kind == .string || curTok.kind == .number || curTok.kind == .templateNoSub) {
                index += 1
                return true
            }
            if offset == 0 && curTok.kind == .templateHead {
                index += 1
                while !isEOF {
                    guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                    guard !isEOF && offset == 0 else { return false }
                    if curTok.kind == .templateMiddle {
                        index += 1
                        continue
                    }
                    if curTok.kind == .templateTail {
                        index += 1
                        return true
                    }
                    return false
                }
                return false
            }

            // `import("mod").Thing<T>`
            if peekIdent("import") && index + 1 < tokens.count && tokens[index + 1].text == "(" {
                return parseImportType(failedStarts: &failedStarts, depth: depth + 1)
            }

            // Standalone reserved keyword types (`this`, `true`, `false`, `null`, `void`)
            // never accept `.member` qualification or `<...>` type arguments.
            if peekIdent() {
                let firstText = curTok.text
                if isStandaloneReservedTypeName(firstText) {
                    index += 1
                    return true
                }
                if isReservedNonTypeKeyword(firstText) {
                    return false
                }
                let firstIdx = index
                var hasDot = false
                index += 1
                while consumeText(".") {
                    hasDot = true
                    guard consumeIdent() else { return false }
                }
                if peekIsOpenAngle() && !curTok.precededByNewline && (hasDot || !isKeywordTypeName(tokens[firstIdx].text)) {
                    guard parseAngleTypeArgList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                }
                return true
            }

            return false
        }

        private mutating func parseImportType(failedStarts: inout Set<Int>, depth: Int) -> Bool {
            guard consumeIdent("import"), consumeText("(") else { return false }
            guard !isEOF && offset == 0 && curTok.kind == .string else { return false }
            index += 1
            if consumeText(",") {
                guard skipBalanced(open: "{", close: "}") else { return false }
            }
            guard consumeText(")") else { return false }
            while consumeText(".") {
                guard consumeIdent() else { return false }
            }
            if peekIsOpenAngle() && !curTok.precededByNewline {
                guard parseAngleTypeArgList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
            }
            return true
        }

        private func isMappedTypeStart() -> Bool {
            var k = index
            if k < tokens.count && (tokens[k].text == "+" || tokens[k].text == "-") { k += 1 }
            if k < tokens.count && tokens[k].kind == .ident && tokens[k].text == "readonly" { k += 1 }
            return k + 2 < tokens.count
                && tokens[k].text == "["
                && tokens[k + 1].kind == .ident
                && tokens[k + 2].kind == .ident
                && tokens[k + 2].text == "in"
        }

        private mutating func parseObjectType(failedStarts: inout Set<Int>, depth: Int) -> Bool {
            guard depth < 64 else {
                hitDepthLimit = true
                return false
            }
            guard consumeText("{") else { return false }
            if consumeText("}") { return true }

            // Mapped type `{ -readonly [K in keyof T as U]-?: V }`
            if isMappedTypeStart() {
                if peekText("+") || peekText("-") { index += 1 }
                _ = consumeIdent("readonly")
                guard consumeText("["), consumeIdent(), consumeIdent("in") else { return false }
                guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                if consumeIdent("as") {
                    guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                }
                guard consumeText("]") else { return false }
                if (peekText("+") || peekText("-")) && index + 1 < tokens.count && tokens[index + 1].text == "?" {
                    index += 2
                } else {
                    _ = consumeText("?")
                }
                if consumeText(":") {
                    guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                }
                _ = consumeText(";") || consumeText(",")
                return consumeText("}")
            }

            while !isEOF && !peekText("}") {
                if consumeText(";") || consumeText(",") { continue }

                // Call signature: `<T>(...): R` or `(...): R`
                if peekIsOpenAngle() || peekText("(") {
                    if peekIsOpenAngle() {
                        guard parseTypeParamList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                    }
                    guard parseParamList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                    if consumeText(":") {
                        guard parseReturnType(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                    }
                } else if peekIdent("new") && index + 1 < tokens.count && (tokens[index + 1].text == "(" || tokens[index + 1].text == "<" || tokens[index + 1].text == "<<") {
                    // Construct signature: `new <T>(...): R`
                    index += 1
                    if peekIsOpenAngle() {
                        guard parseTypeParamList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                    }
                    guard parseParamList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                    if consumeText(":") {
                        guard parseReturnType(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                    }
                } else {
                    // Optional `readonly` / `get` / `set` modifier when followed by a property name
                    if peekIdent("readonly") || peekIdent("get") || peekIdent("set") {
                        let nextText = index + 1 < tokens.count ? tokens[index + 1].text : ""
                        if nextText != ":" && nextText != "?" && nextText != "(" && nextText != "<" && nextText != ";" && nextText != "," && nextText != "}" {
                            index += 1
                        }
                    }

                    if peekText("[") {
                        if index + 2 < tokens.count && tokens[index + 1].kind == .ident && tokens[index + 2].text == ":" {
                            // Index signature: `[key: string]: T`
                            index += 3
                            guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                            guard consumeText("]"), consumeText(":") else { return false }
                            guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                        } else {
                            // Computed property or method: `[Symbol.iterator](): Iterator<T>` / `[+1]: number`
                            guard skipBalanced(open: "[", close: "]") else { return false }
                            _ = consumeText("?")
                            if peekIsOpenAngle() || peekText("(") {
                                if peekIsOpenAngle() {
                                    guard parseTypeParamList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                                }
                                guard parseParamList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                                if consumeText(":") {
                                    guard parseReturnType(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                                }
                            } else if consumeText(":") {
                                guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                            } else {
                                return false
                            }
                        }
                    } else if offset == 0 && (curTok.kind == .ident || curTok.kind == .string || curTok.kind == .number) {
                        index += 1
                        _ = consumeText("?")
                        if peekIsOpenAngle() || peekText("(") {
                            if peekIsOpenAngle() {
                                guard parseTypeParamList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                            }
                            guard parseParamList(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                            if consumeText(":") {
                                guard parseReturnType(failedStarts: &failedStarts, depth: depth + 1) else { return false }
                            }
                        } else if consumeText(":") {
                            guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                        }
                        // Property without `: Type` (implicit `any`, e.g. `{ x }` or `{ x? }`) is valid TS;
                        // the member-separator check below still rejects `{ x = 1 }` or `{ x + 1 }`.
                    } else {
                        return false
                    }
                }

                if consumeText(";") || consumeText(",") { continue }
                if peekText("}") { break }
                if !isEOF && offset == 0 && curTok.precededByNewline { continue }
                return false
            }

            return consumeText("}")
        }

        private mutating func parseTypeParamList(failedStarts: inout Set<Int>, depth: Int) -> Bool {
            guard depth < 64 else {
                hitDepthLimit = true
                return false
            }
            guard consumeOpenAngle() else { return false }
            var sawParam = false
            while !isEOF && !peekIsCloseAngle() {
                while peekIdent("const") || peekIdent("in") || peekIdent("out") {
                    if index + 1 < tokens.count && tokens[index + 1].kind == .ident && tokens[index + 1].text != "extends" {
                        index += 1
                    } else {
                        break
                    }
                }
                guard consumeIdent() else { return false }
                sawParam = true
                if consumeIdent("extends") {
                    guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                }
                if consumeEquals() {
                    guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                }
                if consumeText(",") { continue }
                break
            }
            guard sawParam else { return false }
            return consumeCloseAngle()
        }

        private mutating func parseParamList(failedStarts: inout Set<Int>, depth: Int) -> Bool {
            guard depth < 64 else {
                hitDepthLimit = true
                return false
            }
            guard consumeText("(") else { return false }
            while !isEOF && !peekText(")") {
                _ = consumeText("...")
                if peekIdent() {
                    index += 1
                } else if peekText("{") {
                    guard skipBalanced(open: "{", close: "}") else { return false }
                } else if peekText("[") {
                    guard skipBalanced(open: "[", close: "]") else { return false }
                } else {
                    return false
                }
                _ = consumeText("?")
                if consumeText(":") {
                    guard parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1) else { return false }
                }
                if consumeText(",") { continue }
                break
            }
            return consumeText(")")
        }

        private mutating func parseReturnType(failedStarts: inout Set<Int>, depth: Int) -> Bool {
            if peekIdent("asserts") && index + 1 < tokens.count && tokens[index + 1].kind == .ident {
                index += 2
                if consumeIdent("is") {
                    return parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1)
                }
                return true
            }
            if peekIdent() && index + 1 < tokens.count && tokens[index + 1].kind == .ident && tokens[index + 1].text == "is" {
                index += 2
                return parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1)
            }
            return parseType(allowConditional: true, failedStarts: &failedStarts, depth: depth + 1)
        }

        private mutating func skipBalanced(open: String, close: String) -> Bool {
            guard consumeText(open) else { return false }
            var depth = 1
            while !isEOF && depth > 0 {
                if curTok.text == open { depth += 1 }
                else if curTok.text == close { depth -= 1 }
                index += 1
            }
            return depth == 0
        }
    }

    /// Matches call / instantiation type arguments `fn<A, B>(...)` or `tag<T>`...`` without false
    /// positives on `<` / `>` comparisons or `<<` shifts like `[a! < (1 + 1), 4 > (3)]` or `[a << (1 + 1) > (1), 4 > (3)]`.
    private mutating func matchCallTypeArguments(from start: Int) -> Int? {
        guard start < tokens.count && (tokens[start].text == "<" || tokens[start].text == "<<") else { return nil }
        var cursor = TypeCursor(tokens: tokens, matchingParen: matchingParen, index: start, offset: 0)
        guard cursor.parseAngleTypeArgList(failedStarts: &failedAngleListStarts, depth: 0) else { return nil }
        guard cursor.offset == 0 else { return nil }
        let after = cursor.index
        guard after < tokens.count else { return nil }
        let follow = tokens[after]
        // Call `fn<T>(...)`, optional call `fn<T>?.(...)`, or tagged template ``fn<T>`...` `` (including across newlines).
        let isOptionalCall = follow.text == "?." && after + 1 < tokens.count && tokens[after + 1].text == "("
        if follow.text == "(" || isOptionalCall || follow.kind == .templateNoSub || follow.kind == .templateHead {
            return after
        }
        return nil
    }

    /// Splits `count` leading `>` characters off a compound closing-angle token (`>>`, `>>>`, `>=`, `>>=`, `>>>=`)
    /// strictly in place without inserting into `tokens`, keeping all token indices stable and O(1).
    /// Returns `true` when the remainder merged into `tokens[tokenIdx + 1]` (caller should advance `idx`),
    /// or `false` when `tokens[tokenIdx]` now holds the remainder itself (caller leaves `idx` at `tokenIdx`).
    private mutating func splitClosingAngle(at tokenIdx: Int, consumeAngles count: Int) -> Bool {
        let tok = tokens[tokenIdx]
        let leftEnd = tok.start + count
        let remText = String(tok.text.dropFirst(count))
        let remStart = leftEnd
        let remCol = tok.col + count

        if tokenIdx + 1 < tokens.count {
            let next = tokens[tokenIdx + 1]
            if next.kind == .punct && next.start == tok.end {
                let merged = remText + next.text
                if ["==", "===", "=>", ">>", ">>>", ">=", ">>=", ">>>="].contains(merged) {
                    if tokenUndoLog != nil {
                        tokenUndoLog?.append((tokenIdx, tok))
                        tokenUndoLog?.append((tokenIdx + 1, next))
                    }
                    tokens[tokenIdx] = Token(
                        kind: .punct,
                        start: tok.start,
                        rawStart: tok.rawStart,
                        end: leftEnd,
                        line: tok.line,
                        col: tok.col,
                        precededByNewline: tok.precededByNewline,
                        text: String(repeating: ">", count: count)
                    )
                    tokens[tokenIdx + 1] = Token(
                        kind: .punct,
                        start: remStart,
                        rawStart: remStart,
                        end: next.end,
                        line: tok.line,
                        col: remCol,
                        precededByNewline: false,
                        text: merged
                    )
                    return true
                }
            }
        }

        if tokenUndoLog != nil {
            tokenUndoLog?.append((tokenIdx, tok))
        }
        tokens[tokenIdx] = Token(
            kind: .punct,
            start: remStart,
            rawStart: tok.rawStart,
            end: tok.end,
            line: tok.line,
            col: remCol,
            precededByNewline: false,
            text: remText
        )
        return false
    }

    @discardableResult
    private mutating func skipBalancedAngles(stopOnBareTernary: Bool = false) -> Bool {
        guard cur.text == "<" || cur.text == "<<" else { return true }
        if let stopIdx = unclosedAngleEnds[idx] {
            unclosedTypeArguments = true
            idx = max(stopIdx, idx + 1)
            return false
        }
        if stopOnBareTernary, let stopIdx = failedSpeculativeAngleEnds[idx] {
            unclosedTypeArguments = true
            idx = max(stopIdx, idx + 1)
            return false
        }
        var depth = cur.text == "<<" ? 2 : 1
        var expectedParenAtDepth: [Int] = cur.text == "<<" ? [1] : []
        var openAngleIndices: [Int] = cur.text == "<<" ? [idx, idx] : [idx]
        var conditionalDepthStack: [Int] = cur.text == "<<" ? [0, 0] : [0]
        idx += 1
        while cur.kind != .eof && depth > 0 {
            let t = cur.text
            if t == ";" || t == ")" || t == "]" || t == "}" { break }
            if t == "<" {
                depth += 1
                openAngleIndices.append(idx)
                conditionalDepthStack.append(0)
                idx += 1
            } else if t == "<<" {
                depth += 2
                expectedParenAtDepth.append(depth - 1)
                openAngleIndices.append(idx)
                openAngleIndices.append(idx)
                conditionalDepthStack.append(0)
                conditionalDepthStack.append(0)
                idx += 1
            } else if let width = closingAngleWidth(t) {
                let newDepth = depth - width
                if let expected = expectedParenAtDepth.last, newDepth <= expected {
                    if newDepth < expected || t.hasSuffix("=") {
                        unclosedTypeArguments = true
                        return false
                    }
                    expectedParenAtDepth.removeLast()
                    openAngleIndices.removeLast(width)
                    conditionalDepthStack.removeLast(width)
                    depth = newDepth
                    idx += 1
                    if cur.text != "(" {
                        unclosedTypeArguments = true
                        return false
                    }
                    continue
                }
                if width > depth || (width == depth && t.hasSuffix("=")) {
                    // Split closing `>` bytes from any trailing operator (`>`, `>=`, `>>`, `>>>`, `=`, `=>`, etc.).
                    let merged = splitClosingAngle(at: idx, consumeAngles: depth)
                    openAngleIndices.removeAll()
                    conditionalDepthStack.removeAll()
                    depth = 0
                    if merged {
                        idx += 1
                    }
                } else {
                    openAngleIndices.removeLast(width)
                    conditionalDepthStack.removeLast(width)
                    depth = newDepth
                    idx += 1
                }
            } else if stopOnBareTernary && cur.kind == .ident && t == "extends" && !isMemberProperty(at: idx) {
                conditionalDepthStack[conditionalDepthStack.count - 1] += 1
                idx += 1
            } else if stopOnBareTernary && cur.kind == .ident && isExpressionOnlyKeyword(t) && !isMemberProperty(at: idx) {
                unclosedTypeArguments = true
                for openIdx in openAngleIndices {
                    failedSpeculativeAngleEnds[openIdx] = max(idx, openIdx + 1)
                }
                return false
            } else if stopOnBareTernary && t == "?" {
                if conditionalDepthStack[conditionalDepthStack.count - 1] > 0 {
                    conditionalDepthStack[conditionalDepthStack.count - 1] -= 1
                    idx += 1
                } else {
                    unclosedTypeArguments = true
                    for openIdx in openAngleIndices {
                        failedSpeculativeAngleEnds[openIdx] = max(idx, openIdx + 1)
                    }
                    return false
                }
            } else if t == "(" {
                skipBalancedParens()
            } else if t == "[" {
                skipBalancedBrackets()
            } else if t == "{" {
                skipBalancedBraces()
            } else {
                idx += 1
            }
        }
        if depth > 0 || !expectedParenAtDepth.isEmpty {
            unclosedTypeArguments = true
            if depth > 0 {
                for openIdx in openAngleIndices {
                    unclosedAngleEnds[openIdx] = max(idx, openIdx + 1)
                }
            }
            return false
        }
        return true
    }

    private mutating func skipBalancedParens() {
        guard cur.text == "(" else { return }
        if let close = matchingParen[idx] {
            idx = close + 1
            return
        }
        var depth = 0
        while cur.kind != .eof {
            if cur.text == "(" { depth += 1 }
            else if cur.text == ")" {
                depth -= 1
                idx += 1
                if depth == 0 { return }
                continue
            }
            idx += 1
        }
    }

    private mutating func skipBalancedBrackets() {
        guard cur.text == "[" else { return }
        if let close = matchingBracket[idx] {
            idx = close + 1
            return
        }
        var depth = 0
        while cur.kind != .eof {
            if cur.text == "[" { depth += 1 }
            else if cur.text == "]" {
                depth -= 1
                idx += 1
                if depth == 0 { return }
                continue
            }
            idx += 1
        }
    }

    private mutating func skipBalancedBraces() {
        guard cur.text == "{" else { return }
        if let close = matchingBrace[idx] {
            idx = close + 1
            return
        }
        var depth = 0
        while cur.kind != .eof {
            if cur.text == "{" { depth += 1 }
            else if cur.text == "}" {
                depth -= 1
                idx += 1
                if depth == 0 { return }
                continue
            }
            idx += 1
        }
    }
}
