import Foundation
import JavaScriptCore

/// Where `CouchCanvasConfig.scriptResource` points inside the script bundle.
enum CouchScriptResource: Equatable {
    case javaScript(URL)
    /// Only TypeScript source was bundled. The runtime evaluates JavaScript, so the app is
    /// missing its build-time strip step.
    case unstrippedTypeScript(URL)
    case missing

    private static let typeScriptExtensions = ["ts", "mts", "cts"]

    static func resolve(_ name: String, in bundle: Bundle) -> CouchScriptResource {
        resolve(name) { bundle.url(forResource: $0, withExtension: $1) }
    }

    /// Resolves `name` with or without an extension. A TypeScript name such as `game.ts`
    /// resolves to the `game.js` that `CouchKitTypeScriptPlugin` generates from it.
    ///
    /// `Scripts/game` matches `Scripts/game.js` first, then `game.js`: the plugin and Xcode's
    /// Copy Bundle Resources phase flatten subdirectories, while folder references keep them.
    static func resolve(_ name: String, find: (_ base: String, _ ext: String) -> URL?) -> CouchScriptResource {
        let path = name as NSString
        let ext = path.pathExtension.lowercased()
        let isJavaScript = ext == "js"
        let base = isJavaScript || typeScriptExtensions.contains(ext) ? path.deletingPathExtension : name
        let flattened = (base as NSString).lastPathComponent
        let bases = flattened == base ? [base] : [base, flattened]

        for base in bases {
            if let url = find(base, isJavaScript ? path.pathExtension : "js") { return .javaScript(url) }
        }
        guard !isJavaScript else { return .missing }
        for base in bases {
            for ext in typeScriptExtensions {
                if let url = find(base, ext) { return .unstrippedTypeScript(url) }
            }
        }
        return .missing
    }

    /// Human-readable message for a script that could not be resolved to JavaScript, or `nil` for `.javaScript`.
    func loadFailureMessage(requestedName: String, bundleName: String) -> String? {
        switch self {
        case .javaScript:
            return nil
        case let .unstrippedTypeScript(url):
            let outputName = url.deletingPathExtension().lastPathComponent
            return "\(url.lastPathComponent) was bundled as TypeScript source. Add CouchKitTypeScriptPlugin to the target that bundles it to generate \(outputName).js at build time. If the plugin is already added, the file is probably inside a folder reference or a copied directory, which the plugin cannot see."
        case .missing:
            return "Failed to find \(requestedName) (.js) in \(bundleName)"
        }
    }

    /// Resolves and evaluates `name` from `bundle` into `jsCtx`.
    /// Load failures, parse errors, and top-level load-time exceptions always surface the on-screen
    /// script error overlay, even when runtime exception overlays (`showsScriptErrors`) are disabled.
    /// Later runtime exceptions keep following the context's installed exception handler.
    @discardableResult
    static func evaluate(
        _ name: String,
        in bundle: Bundle,
        into jsCtx: JSContext,
        shimName: String = "couchkit-shim.js",
        onFailure: (String) -> Void
    ) -> Bool {
        let resolved = resolve(name, in: bundle)
        switch resolved {
        case let .javaScript(url):
            do {
                let source = try String(contentsOf: url, encoding: .utf8)
                let previousHandler = jsCtx.exceptionHandler
                var loadError: CouchScriptError?
                jsCtx.exceptionHandler = { ctx, exception in
                    if loadError == nil {
                        loadError = CouchScriptError(exception: exception, shimName: shimName)
                    }
                    previousHandler?(ctx, exception)
                }
                jsCtx.evaluateScript(source, withSourceURL: url)
                jsCtx.exceptionHandler = previousHandler
                if let loadError {
                    if previousHandler == nil {
                        onFailure(loadError.description)
                    }
                    CouchJSBridge.showScriptError(loadError, in: jsCtx)
                    return false
                }
                return true
            } catch {
                let message = "Failed to read \(url.lastPathComponent): \(error.localizedDescription)"
                onFailure(message)
                CouchJSBridge.showScriptError(CouchScriptError(message: message), in: jsCtx)
                return false
            }
        case .unstrippedTypeScript, .missing:
            let message = resolved.loadFailureMessage(
                requestedName: name,
                bundleName: bundle.bundleURL.lastPathComponent
            )!
            onFailure(message)
            CouchJSBridge.showScriptError(CouchScriptError(message: message), in: jsCtx)
            return false
        }
    }
}
