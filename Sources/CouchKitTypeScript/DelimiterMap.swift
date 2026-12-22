/// Matching close-delimiter token indices, computed once before erasure.
struct DelimiterMap {
    let closingParen: [Int: Int]
    let closingBracket: [Int: Int]
    let closingBrace: [Int: Int]
    /// Byte offsets (`tok.start`) of `)` tokens that close an `if`/`while`/`for`/`with` header.
    /// Such a `)` never ends an expression, so a following `!` or `as` is not postfix.
    let controlHeaderCloses: Set<Int>

    init(tokens: [Token]) {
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
        closingParen = parens
        closingBracket = brackets
        closingBrace = braces
    }
}
