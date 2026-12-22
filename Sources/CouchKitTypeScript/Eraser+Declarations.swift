/// Functions, arrows, parameters, classes, variable bindings and `for` headers.
extension Eraser {
    mutating func parseFunction(isStatement: Bool, modifierStartIdx: Int? = nil) throws {
        let fnStart = modifierStartIdx ?? idx
        idx += 1 // function
        if cur.text == "*" { idx += 1 } // generator
        if cur.kind == .ident { idx += 1 } // name

        // Generic type parameters: `function foo<T, U extends V>(...)`
        if cur.text == "<" {
            let gStart = idx
            scanner.skipBalancedAngles()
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
            scanner.skipType(stopAtComma: false, stopAtAssign: false, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: true)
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

    mutating func tryParseArrowFunction(startIdx: Int, genericEndIdx: Int?, genericStartIdx: Int? = nil) throws -> Bool {
        guard tokens[startIdx].text == "(" else { return false }
        guard let closeParen = scanner.delimiters.closingParen[startIdx] else { return false }
        let afterParen = closeParen + 1
        guard afterParen < tokens.count else { return false }

        var returnColonIdx: Int? = nil
        var arrowIdx: Int? = nil

        if tokens[afterParen].text == "=>" && !tokens[afterParen].precededByNewline {
            arrowIdx = afterParen
        } else if tokens[afterParen].text == ":" {
            arrowIdx = scanner.findArrow(afterReturnTypeColonAt: afterParen)
            if arrowIdx != nil { returnColonIdx = afterParen }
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

    mutating func parseParameterList(isConstructor: Bool) throws {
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
                scanner.skipType(stopAtComma: true, stopAtAssign: false, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: false)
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
                scanner.skipType(stopAtComma: true, stopAtAssign: true, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: false)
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

    mutating func parseClass(isStatement: Bool) throws {
        idx += 1 // class
        if cur.kind == .ident && cur.text != "extends" && cur.text != "implements" {
            idx += 1
        }
        // Class type parameters `<T>`
        if cur.text == "<" {
            let s = idx
            scanner.skipBalancedAngles()
            blankTokens(s, idx)
        }
        // `extends Base<T>` (keep Base expression, strip `<T>`)
        if cur.kind == .ident && cur.text == "extends" {
            idx += 1
            while cur.kind != .eof && cur.text != "{" && !(cur.kind == .ident && cur.text == "implements") {
                if cur.text == "<" || cur.text == "<<" {
                    let s = idx
                    scanner.skipBalancedAngles()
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
                if cur.text == "<" || cur.text == "<<" { scanner.skipBalancedAngles() }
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
                scanner.skipBalancedBrackets()
                if cur.text == ":" {
                    idx += 1
                    scanner.skipTypeAliasRHS()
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
                    scanner.skipBalancedAngles()
                    blankTokens(s, idx)
                }
                try parseParameterList(isConstructor: memberName == "constructor")
                if cur.text == ":" {
                    let s = idx
                    idx += 1
                    scanner.skipType(stopAtComma: false, stopAtAssign: false, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: true)
                    blankTokens(s, idx)
                }
                if cur.text == "{" {
                    idx += 1
                    try parseBlockContents(untilCloseBrace: true, recordStatementClose: true)
                } else {
                    // Abstract method or overload signature
                    if cur.text == ";" { idx += 1 }
                    blankTokens(memberStart, idx)
                }
                continue
            }

            // Field with optional `: Type` and optional `= init`
            if cur.text == ":" {
                let s = idx
                idx += 1
                scanner.skipType(stopAtComma: false, stopAtAssign: true, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: false)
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

    func isIndexSignature(at start: Int) -> Bool {
        // `[ident : Type]` vs computed property `[expr]`
        guard start + 2 < tokens.count else { return false }
        return tokens[start].text == "[" && tokens[start + 1].kind == .ident && tokens[start + 2].text == ":"
    }

    mutating func parseVariableBindingList() throws {
        while cur.kind != .eof {
            try skipBindingPattern()

            // Definite assignment `!` and/or type annotation `: Type`
            let annStart = idx
            if cur.text == "!" && peek(1).text == ":" { idx += 1 }
            if cur.text == ":" {
                idx += 1
                scanner.skipType(stopAtComma: true, stopAtAssign: true, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: false)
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

    mutating func parseForHeader() throws {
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

    mutating func skipBindingPattern() throws {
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
}
