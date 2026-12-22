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
}
