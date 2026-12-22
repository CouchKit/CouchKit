enum TokKind: Equatable {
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

struct Token {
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

struct Lexer {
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
