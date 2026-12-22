/// Read-only recursive-descent cursor for validating TypeScript type-argument lists `<T, U>`
/// in call/instantiation position without mutating `tokens`. Tracks a per-token byte offset
/// so compound angle tokens (`<<`, `>>`, `>>>`, `>=`, `>>=`, `>>>=`) are split virtually.
struct TypeArgumentCursor {
    let tokens: [Token]
    let closingParen: [Int: Int]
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
            guard let closeParen = closingParen[index] else { return false }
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
