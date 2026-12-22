import Foundation

/// Where `CouchCanvasConfig.scriptResource` points inside the app bundle.
enum CouchScriptResource: Equatable {
    case javaScript(URL)
    /// Only TypeScript source was bundled. The runtime evaluates JavaScript, so the app is
    /// missing its build-time strip step.
    case unstrippedTypeScript(URL)
    case missing

    private static let typeScriptExtensions = ["ts", "mts", "cts"]

    /// Resolves `name` with or without an extension. A TypeScript name such as `game.ts`
    /// resolves to the `game.js` that `CouchKitTypeScriptPlugin` generates from it.
    static func resolve(_ name: String, find: (_ base: String, _ ext: String) -> URL?) -> CouchScriptResource {
        let path = name as NSString
        let ext = path.pathExtension.lowercased()
        if ext == "js" {
            return find(path.deletingPathExtension, path.pathExtension).map(javaScript) ?? .missing
        }
        let base = typeScriptExtensions.contains(ext) ? path.deletingPathExtension : name
        if let url = find(base, "js") { return .javaScript(url) }
        for ext in typeScriptExtensions {
            if let url = find(base, ext) { return .unstrippedTypeScript(url) }
        }
        return .missing
    }
}
