/// Object literals, expression groups, and postfix / generic-call TypeScript operators.
extension Eraser {
    mutating func parseObjectLiteral() throws {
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
                    scanner.skipBalancedAngles()
                    blankTokens(s, idx)
                }
                try parseParameterList(isConstructor: false)
                if cur.text == ":" {
                    let s = idx
                    idx += 1
                    scanner.skipType(stopAtComma: false, stopAtAssign: false, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: true)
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

    mutating func parseExpressionGroup(closeDelim: String) throws {
        var atStart = false
        while cur.kind != .eof && cur.text != closeDelim {
            let loopStart = idx
            try handleExpressionToken(atStatementStart: &atStart)
            if idx == loopStart { idx += 1 }
        }
        if cur.text == closeDelim { idx += 1 }
    }

    mutating func parseSubExpressionUntil(delims: Set<String>, stopOnStatementNewline: Bool = false) throws {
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

    func continuesExpressionOnNewLine(_ tok: Token) -> Bool {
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

    mutating func handleExpressionToken(atStatementStart: inout Bool) throws {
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
            if let closeAngle = scanner.matchTypeParamList(from: idx),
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
                scanner.unclosedTypeArguments = false
                scanner.skipType(stopAtComma: true, stopAtAssign: true, stopAtCloseAngle: false, stopAtArrow: true, stopAtBrace: false)
                if scanner.unclosedTypeArguments || !scanner.spanIsTypeSyntax(s + 1, idx) || cur.text == "=" || cur.text == ">>=" || cur.text == ">>>=" {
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
            if let afterAngle = scanner.matchCallTypeArguments(from: idx) {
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

    func tokenCanEndExpression(at i: Int) -> Bool {
        let tok = tokens[i]
        switch tok.kind {
        case .number, .string, .templateNoSub, .templateTail, .regex:
            return true
        case .ident:
            if scanner.isMemberProperty(at: i) { return true }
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

    func tokenCanStartTypeArgs(at i: Int) -> Bool {
        let tok = tokens[i]
        if tok.kind == .ident {
            return tokenCanEndExpression(at: i)
        }
        return tok.text == ")" || tok.text == "]" || tok.text == "?."
    }

    func canStartGenericArrow() -> Bool {
        guard idx > 0 else { return true }
        let prev = tokens[idx - 1]
        if prev.kind == .ident && prev.text == "async" && !scanner.isMemberProperty(at: idx - 1) { return true }
        return !liveExpressionEnds(before: idx)
    }
}
