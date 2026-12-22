import Foundation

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
}
