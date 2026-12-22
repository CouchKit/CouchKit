/// Cursor over the token stream that knows TypeScript's *type* grammar.
///
/// Skips types, balanced delimiters and ambient declarations, and disambiguates `<` as a
/// type-argument list versus a comparison. It never touches source bytes: `Eraser` decides
/// what to blank from the index range the scanner moved across.
struct TypeScanner {
    /// Never resized by insertions or removals, so token indices stay valid for the whole run.
    /// Compound closing angles are split in place (`splitClosingAngle`).
    var tokens: [Token]
    var idx: Int = 0
    let delimiters: DelimiterMap
    /// Set when `skipBalancedAngles` reached `;` or EOF without its `>` or saw invalid `<<` nesting.
    var unclosedTypeArguments = false
    /// Undo log active only during speculative lookahead (`findArrow` / `consumeTypeAliasHead`)
    /// so in-place token splits can be reverted if lookahead fails.
    private var tokenUndoLog: [(Int, Token)]? = nil
    /// Memoized open-angle token indices whose `<...>` content failed type-argument syntax parsing,
    /// guaranteeing linear time even on chained `<` comparison expressions.
    private var failedAngleListStarts = Set<Int>()
    /// Memoized open-angle token indices proven unclosed before their enclosing `;`/`)`/`]`/`}`/EOF
    /// during `skipBalancedAngles`, mapping `<` index -> stop index (strictly `> start`),
    /// preventing repeated full-suffix scans while guaranteeing forward progress.
    private var unclosedAngleEnds: [Int: Int] = [:]
    /// Memoized open-angle token indices that bailed out during speculative `skipBalancedAngles`
    /// (bare `?` or expression-only keyword), mapping `<` index -> stop index (strictly `> start`).
    private var failedSpeculativeAngleEnds: [Int: Int] = [:]
    /// Memoized `:` token indices after `)` where speculative arrow return-type lookahead failed.
    private var failedSpeculativeReturnColons = Set<Int>()

    init(tokens: [Token]) {
        self.tokens = tokens
        self.delimiters = DelimiterMap(tokens: tokens)
    }

    var cur: Token { tokens[min(idx, tokens.count - 1)] }

    func peek(_ offset: Int = 1) -> Token {
        let j = idx + offset
        if j < 0 { return tokens[0] }
        return tokens[min(j, tokens.count - 1)]
    }

    // MARK: Speculative Lookahead

    /// From a `type` keyword, consumes `type Name<Params> =`. Restores the cursor and returns
    /// `false` when no `=` follows, i.e. `type` was an ordinary identifier.
    mutating func consumeTypeAliasHead() -> Bool {
        let start = idx
        idx += 2 // type Name
        tokenUndoLog = []
        defer { tokenUndoLog = nil }
        if cur.text == "<" { skipBalancedAngles() }
        if cur.text == "=" {
            idx += 1
            return true
        }
        revertTokenSplits()
        idx = start
        return false
    }

    /// Looks past the return type starting at `colon` for the `=>` that confirms an arrow
    /// function, and returns its token index. The cursor does not move.
    mutating func findArrow(afterReturnTypeColonAt colon: Int) -> Int? {
        if failedSpeculativeReturnColons.contains(colon) { return nil }
        let savedIdx = idx
        let savedUnclosed = unclosedTypeArguments
        tokenUndoLog = []
        defer {
            tokenUndoLog = nil
            unclosedTypeArguments = savedUnclosed
            idx = savedIdx
        }
        idx = colon + 1
        unclosedTypeArguments = false
        skipType(
            stopAtComma: false,
            stopAtAssign: false,
            stopAtCloseAngle: false,
            stopAtArrow: true,
            stopAtBrace: false,
            speculative: true
        )
        if !unclosedTypeArguments && cur.text == "=>" && !cur.precededByNewline { return idx }
        failedSpeculativeReturnColons.insert(colon)
        revertTokenSplits()
        return nil
    }

    private mutating func revertTokenSplits() {
        for (i, original) in (tokenUndoLog ?? []).reversed() {
            tokens[i] = original
        }
    }

    // MARK: Token Classification

    /// False when tokens `start..<end` contain an operator no type can contain,
    /// i.e. the "type" after `as`/`satisfies` swallowed a comparison.
    func spanIsTypeSyntax(_ start: Int, _ end: Int) -> Bool {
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

    func isMemberProperty(at i: Int) -> Bool {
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

    // MARK: Type Grammar Skipping

    mutating func skipTypeAliasRHS() {
        skipType(stopAtComma: false, stopAtAssign: false, stopAtCloseAngle: false, stopAtArrow: false, stopAtBrace: false, isAliasRHS: true)
    }

    mutating func skipType(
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

    mutating func skipAmbientDeclaration() {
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

    mutating func skipImportExportRest() {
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

    // MARK: Type Parameters & Arguments

    /// Checks whether `<...>` starting at `start` is a valid generic arrow type parameter list
    /// `<T, U extends V = W>` (or `<T,>`) and returns the index immediately after `>`.
    func matchTypeParamList(from start: Int) -> Int? {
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

    /// Matches call / instantiation type arguments `fn<A, B>(...)` or `tag<T>`...`` without false
    /// positives on `<` / `>` comparisons or `<<` shifts like `[a! < (1 + 1), 4 > (3)]` or `[a << (1 + 1) > (1), 4 > (3)]`.
    mutating func matchCallTypeArguments(from start: Int) -> Int? {
        guard start < tokens.count && (tokens[start].text == "<" || tokens[start].text == "<<") else { return nil }
        var cursor = TypeArgumentCursor(tokens: tokens, closingParen: delimiters.closingParen, index: start, offset: 0)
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

    // MARK: Balanced Delimiters

    @discardableResult
    mutating func skipBalancedAngles(stopOnBareTernary: Bool = false) -> Bool {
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

    mutating func skipBalancedParens() {
        guard cur.text == "(" else { return }
        if let close = delimiters.closingParen[idx] {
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

    mutating func skipBalancedBrackets() {
        guard cur.text == "[" else { return }
        if let close = delimiters.closingBracket[idx] {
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

    mutating func skipBalancedBraces() {
        guard cur.text == "{" else { return }
        if let close = delimiters.closingBrace[idx] {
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
