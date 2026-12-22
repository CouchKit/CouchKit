/// Statement, block and control-flow parsing, including erased statement-level TypeScript.
extension Eraser {
    mutating func parseBlockContents(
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
                    scanner.skipType(stopAtComma: false, stopAtAssign: false, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: false)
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
                if let closeAngle = scanner.matchTypeParamList(from: idx),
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

    func isPreviousBlockOpener() -> Bool {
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

    mutating func tryHandleStatementStart() throws -> Bool {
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
                    if cur.text == "<" { scanner.skipBalancedAngles() }
                    if cur.kind == .ident && cur.text == "extends" {
                        idx += 1
                        while cur.kind != .eof && cur.text != "{" {
                            if cur.text == "<" || cur.text == "<<" { scanner.skipBalancedAngles() }
                            else { idx += 1 }
                        }
                    }
                    if cur.text == "{" { scanner.skipBalancedBraces() }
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
                    guard scanner.consumeTypeAliasHead() else { return false }
                    scanner.skipTypeAliasRHS()
                    if cur.text == ";" { idx += 1 }
                    if idx > start && tokens[idx - 1].text == "}" {
                        statementCloseBraces.insert(tokens[idx - 1].start)
                    }
                    blankTokens(start, idx)
                    terminateExpression(beforeErasedStatementAt: start)
                    return true
                }
            }
            return false

        case "declare":
            // Ambient declaration: `declare const/let/var/function/class/interface/type/enum/namespace/module/global ...`
            let next = peek(1)
            if next.kind == .ident && !next.precededByNewline {
                let start = idx
                idx += 1
                scanner.skipAmbientDeclaration()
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
                scanner.skipImportExportRest()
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
                scanner.skipImportExportRest()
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
}
