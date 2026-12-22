import Foundation
import JavaScriptCore

/// Errors thrown by `CouchTypeScriptStripper`.
public enum CouchTypeScriptError: LocalizedError, Equatable, Sendable {
    /// A `.ts` file uses syntax that cannot be erased without a bundler or runtime codegen.
    case unsupportedSyntax(file: String?, line: Int, column: Int, feature: String, hint: String)
    /// JavaScriptCore could not parse the script. It reports the line, and rarely a column.
    case syntaxError(file: String?, line: Int, column: Int?, message: String, hint: String?)

    public var errorDescription: String? {
        switch self {
        case let .unsupportedSyntax(file, line, column, feature, hint):
            let loc = file.map { "\($0):\(line):\(column)" } ?? "line \(line):\(column)"
            return "\(loc): error: \(feature) is not supported in no-build TypeScript. \(hint)"
        case let .syntaxError(file, line, column, message, hint):
            let position = column.map { "\(line):\($0)" } ?? "\(line)"
            let loc = file.map { "\($0):\(position)" } ?? "line \(position)"
            return "\(loc): error: \(message)" + (hint.map { " \($0)" } ?? "")
        }
    }
}

extension CouchTypeScriptStripper {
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
        func position(_ key: String) -> Int? {
            guard let value = exc?.objectForKeyedSubscript(key), value.isNumber else { return nil }
            return max(1, Int(value.toInt32()))
        }
        throw CouchTypeScriptError.syntaxError(
            file: url?.path,
            line: position("line") ?? 1,
            column: position("column"),
            message: exc?.toString() ?? "SyntaxError",
            hint: url.map(isTypeScriptFile) == true
                ? "If this line is valid TypeScript, CouchKit cannot strip it. Bundle with `esbuild src/main.ts --bundle --format=iife --outfile=game.js`."
                : nil
        )
    }
}
