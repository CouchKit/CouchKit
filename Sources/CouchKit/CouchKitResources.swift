import Foundation

public enum CouchKitResources {
    /// Returns the URL of CouchKit's bundled default `couchkit-shim.js`.
    public static var bundledShimURL: URL? {
        Bundle.module.url(forResource: "couchkit-shim", withExtension: "js")
    }

    /// Loads CouchKit's bundled default `couchkit-shim.js` source.
    public static func loadBundledShim() -> String? {
        guard let url = bundledShimURL else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// Returns the URL of CouchKit's bundled `couchkit.d.ts` ambient TypeScript declarations.
    public static var bundledTypesURL: URL? {
        Bundle.module.url(forResource: "couchkit.d", withExtension: "ts")
    }

    /// Loads CouchKit's bundled `couchkit.d.ts` source.
    public static func loadBundledTypes() -> String? {
        guard let url = bundledTypesURL else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    /// Returns the URL of CouchKit's bundled `couchkit-phone.d.ts` ambient TypeScript declarations.
    public static var bundledPhoneTypesURL: URL? {
        Bundle.module.url(forResource: "couchkit-phone.d", withExtension: "ts")
    }

    /// Loads CouchKit's bundled `couchkit-phone.d.ts` source.
    public static func loadBundledPhoneTypes() -> String? {
        guard let url = bundledPhoneTypesURL else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }
}
