import Foundation

/// Zero-dependency, whitespace-preserving TypeScript type stripper for single-file CouchKit games.
///
/// Erases erasable TypeScript syntax (type annotations, `interface`, `type` aliases, `declare`,
/// `import type` / `export type`, empty `export {}`, generics, `as`, `satisfies`, `!` non-null
/// assertions, class modifiers and `implements`, overload signatures) by overwriting erased bytes
/// with ASCII spaces and keeping every CR and LF. Line numbers and UTF-8 byte offsets always match the
/// original `.ts` source. `JSContext` columns count UTF-16 units, so they also match unless non-ASCII
/// text was erased earlier on the same line (`é` in an erased comment leaves two spaces).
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

    /// Strips erasable TypeScript syntax from `source`, preserving line numbers and UTF-8 byte offsets.
    public static func strip(_ source: String, filename: String? = nil) throws -> String {
        let bytes = Array(source.utf8)
        var lexer = Lexer(bytes: bytes)
        let tokens = lexer.tokenize()
        var eraser = Eraser(bytes: bytes, tokens: tokens, filename: filename)
        try eraser.run()
        return String(decoding: eraser.out, as: UTF8.self)
    }
}
