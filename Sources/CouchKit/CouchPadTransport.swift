import Foundation

/// Capabilities a phone controller widget can require from the pad transport.
public enum CouchPadCapability: String, CaseIterable, Hashable, Sendable, Codable {
    /// Browser Secure Context (`window.isSecureContext === true`), required by mobile browsers for
    /// motion and orientation sensors (`DeviceOrientationEvent`, `DeviceMotionEvent`).
    case secureContext
}

/// Errors thrown when parsing or validating an untrusted pad transport configuration.
public enum CouchPadTransportError: LocalizedError, Equatable, Sendable {
    case invalidConfig(String)
    case unknownTransport(String)
    case invalidRelayURL(String)
    case unexpectedRelayConfig(transport: String)

    public var errorDescription: String? {
        switch self {
        case let .invalidConfig(detail):
            return "Invalid CouchKit transport config: \(detail)"
        case let .unknownTransport(value):
            return "Unknown pad transport '\(value)'. Expected 'lan', 'relay', or 'localTls'."
        case let .invalidRelayURL(value):
            return "Invalid relay.url '\(value)'. Expected an https:// URL with a host and no credentials, query, or fragment."
        case let .unexpectedRelayConfig(transport):
            return "relay options are only valid when transport is 'relay' (got '\(transport)')."
        }
    }
}

/// Validated configuration for the `'relay'` pad transport.
public struct CouchPadRelayConfig: Equatable, Hashable, Sendable {
    /// Official default CouchKit relay origin used when `transport: 'relay'` omits `relay.url`.
    public static let defaultURL = URL(string: "https://relay.couchkit.dev")!

    /// Pre-validated default relay configuration pointing at the official CouchKit relay.
    public static let official = CouchPadRelayConfig(validatedURL: defaultURL)

    public let url: URL

    private init(validatedURL: URL) {
        self.url = validatedURL
    }

    public init(url: URL = CouchPadRelayConfig.defaultURL) throws {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), scheme == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            throw CouchPadTransportError.invalidRelayURL(url.absoluteString)
        }
        self.url = url
    }

    public init(urlString: String) throws {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let parsed = URL(string: trimmed) else {
            throw CouchPadTransportError.invalidRelayURL(urlString)
        }
        try self.init(url: parsed)
    }
}

/// Pad controller transport mode. Defaults to `.lan` so CouchKit stays LAN-only unless a game opts in.
public enum CouchPadTransport: Equatable, Hashable, Sendable {
    /// Direct local-network HTTP + WebSocket on the LAN (default; not a browser secure context).
    case lan
    /// Opt-in HTTPS/WSS transport proxied through a CouchKit relay (defaults to `.official`).
    case relay(CouchPadRelayConfig = .official)
    /// Opt-in local HTTPS/WSS served on the LAN.
    case localTls

    public var kindName: String {
        switch self {
        case .lan: return "lan"
        case .relay: return "relay"
        case .localTls: return "localTls"
        }
    }

    /// True when this transport delivers the phone pad page in a browser Secure Context (`https://`).
    public var providesSecureContext: Bool {
        switch self {
        case .lan: return false
        case .relay, .localTls: return true
        }
    }

    /// Capabilities satisfied by this transport.
    public var capabilities: Set<CouchPadCapability> {
        providesSecureContext ? [.secureContext] : []
    }

    /// Validated relay configuration when `self` is `.relay`, otherwise `nil`.
    public var relayConfig: CouchPadRelayConfig? {
        if case let .relay(cfg) = self { return cfg }
        return nil
    }

    /// JSON-bridgeable dictionary matching `CouchKitResolvedConfig`.
    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "transport": kindName,
            "secureContext": providesSecureContext,
        ]
        if let relay = relayConfig {
            dict["relay"] = ["url": relay.url.absoluteString]
        } else {
            dict["relay"] = NSNull()
        }
        return dict
    }

    /// Parses a JSON object string (from `CouchKit.configure(...)`) into a strong `CouchPadTransport`.
    public static func parse(json: String) throws -> CouchPadTransport {
        guard let data = json.data(using: .utf8) else {
            throw CouchPadTransportError.invalidConfig("Configuration payload is not valid UTF-8.")
        }
        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw CouchPadTransportError.invalidConfig("Configuration must be a JSON object.")
        }
        guard let dict = raw as? [String: Any] else {
            throw CouchPadTransportError.invalidConfig("Configuration must be an object.")
        }
        return try parse(dictionary: dict)
    }

    /// Parses a loosely-typed dictionary at the JS/Swift boundary into a strong `CouchPadTransport`.
    public static func parse(dictionary dict: [String: Any]) throws -> CouchPadTransport {
        let modeName: String
        if let rawTransport = dict["transport"], !(rawTransport is NSNull) {
            guard let str = rawTransport as? String else {
                throw CouchPadTransportError.invalidConfig("'transport' must be a string ('lan', 'relay', or 'localTls').")
            }
            modeName = str
        } else {
            modeName = "lan"
        }

        let hasRelayKey = dict["relay"] != nil && !(dict["relay"] is NSNull)
        switch modeName {
        case "lan":
            if hasRelayKey {
                throw CouchPadTransportError.unexpectedRelayConfig(transport: modeName)
            }
            return .lan

        case "localTls":
            if hasRelayKey {
                throw CouchPadTransportError.unexpectedRelayConfig(transport: modeName)
            }
            return .localTls

        case "relay":
            guard hasRelayKey else {
                return .relay(.official)
            }
            guard let relayDict = dict["relay"] as? [String: Any] else {
                throw CouchPadTransportError.invalidConfig("'relay' must be an object with an optional 'url' string.")
            }
            if let rawURL = relayDict["url"], !(rawURL is NSNull) {
                guard let urlStr = rawURL as? String else {
                    throw CouchPadTransportError.invalidConfig("'relay.url' must be an https:// URL string.")
                }
                let cfg = try CouchPadRelayConfig(urlString: urlStr)
                return .relay(cfg)
            }
            return .relay(.official)

        default:
            throw CouchPadTransportError.unknownTransport(modeName)
        }
    }
}

/// One unmet widget capability requirement detected in a `CouchPadLayoutSpec`.
public struct CouchPadLayoutIssue: Equatable, Hashable, Sendable, Codable {
    public let widgetType: String
    public let widgetId: String?
    public let location: String
    public let missingCapability: CouchPadCapability
    public let transport: String
    public let message: String
    public let fixHint: String

    public func toDictionary() -> [String: Any] {
        var dict: [String: Any] = [
            "widgetType": widgetType,
            "location": location,
            "missingCapability": missingCapability.rawValue,
            "transport": transport,
            "message": message,
            "fixHint": fixHint,
        ]
        if let widgetId {
            dict["widgetId"] = widgetId
        }
        return dict
    }
}

/// Registry of built-in widget capability requirements and declarative layout validator.
public enum CouchPadLayoutValidator {
    /// Built-in capability requirements keyed by widget `type`.
    public static let builtInRequirements: [String: [CouchPadCapability]] = [
        "tilt": [.secureContext],
        "swing": [.secureContext],
        "motion": [.secureContext],
    ]

    /// Built-in supported non-secure fallback names for widgets that ship with one.
    public static let builtInFallbacks: [String: Set<String>] = [
        "tilt": ["drag"],
    ]

    /// Validates a `CouchPadLayoutSpec` JSON string against `transport`.
    /// Returns an empty array when all widgets are satisfied or explicitly declare a fallback.
    public static func validate(layoutJSON: String, transport: CouchPadTransport) -> [CouchPadLayoutIssue] {
        guard let data = layoutJSON.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return []
        }
        return validate(layoutObject: obj, transport: transport)
    }

    /// Validates a parsed `CouchPadLayoutSpec` dictionary against `transport`.
    public static func validate(layoutObject spec: [String: Any], transport: CouchPadTransport) -> [CouchPadLayoutIssue] {
        var issues: [CouchPadLayoutIssue] = []
        collectBodyIssues(spec, prefix: "", transport: transport, into: &issues)

        if let landscape = spec["landscape"] as? [String: Any] {
            collectBodyIssues(landscape, prefix: "landscape", transport: transport, into: &issues)
        }
        if let portrait = spec["portrait"] as? [String: Any] {
            collectBodyIssues(portrait, prefix: "portrait", transport: transport, into: &issues)
        }
        if let phases = spec["phases"] as? [String: Any] {
            for name in phases.keys.sorted() {
                if let phaseSpec = phases[name] as? [String: Any] {
                    let phasePrefix = "phases.\(name)"
                    collectBodyIssues(phaseSpec, prefix: phasePrefix, transport: transport, into: &issues)
                    if let landscape = phaseSpec["landscape"] as? [String: Any] {
                        collectBodyIssues(landscape, prefix: "\(phasePrefix).landscape", transport: transport, into: &issues)
                    }
                    if let portrait = phaseSpec["portrait"] as? [String: Any] {
                        collectBodyIssues(portrait, prefix: "\(phasePrefix).portrait", transport: transport, into: &issues)
                    }
                }
            }
        }
        return issues
    }

    private static func collectBodyIssues(
        _ body: [String: Any],
        prefix: String,
        transport: CouchPadTransport,
        into issues: inout [CouchPadLayoutIssue]
    ) {
        for key in ["widgets", "left", "center", "right"] {
            guard let raw = body[key] else { continue }
            let basePath = prefix.isEmpty ? key : "\(prefix).\(key)"
            if let arr = raw as? [Any] {
                for (index, item) in arr.enumerated() {
                    if let widget = item as? [String: Any] {
                        validateWidget(widget, location: "\(basePath)[\(index)]", transport: transport, into: &issues)
                    }
                }
            } else if let widget = raw as? [String: Any] {
                validateWidget(widget, location: basePath, transport: transport, into: &issues)
            }
        }
    }

    private static func validateWidget(
        _ widget: [String: Any],
        location: String,
        transport: CouchPadTransport,
        into issues: inout [CouchPadLayoutIssue]
    ) {
        let typeName = (widget["type"] as? String) ?? ""
        let widgetId = widget["id"] as? String

        var required: [CouchPadCapability] = builtInRequirements[typeName] ?? []
        if let declared = widget["requires"] {
            for cap in parseCapabilities(declared) where !required.contains(cap) {
                required.append(cap)
            }
        }

        if !required.isEmpty {
            let provided = transport.capabilities
            let explicitFallback = validExplicitFallback(forWidgetType: typeName, rawFallback: widget["fallback"])
            for cap in required where !provided.contains(cap) {
                if explicitFallback {
                    continue
                }
                let fallbackSuggestion: String
                if typeName == "tilt" {
                    fallbackSuggestion = "fallback: 'drag'"
                } else {
                    fallbackSuggestion = "fallback: 'flick'"
                }
                let label = typeName.isEmpty ? "widget" : typeName
                let idSuffix = widgetId.map { " id=\"\($0)\"" } ?? ""
                let msg = "Widget \"\(label)\"\(idSuffix) at \(location) requires \(cap.rawValue), which is unavailable under transport \"\(transport.kindName)\"."
                let hint = "Opt into a secure transport with CouchKit.configure({ transport: 'relay' }) or { transport: 'localTls' }, or set \(fallbackSuggestion) on the widget."
                issues.append(CouchPadLayoutIssue(
                    widgetType: label,
                    widgetId: widgetId,
                    location: location,
                    missingCapability: cap,
                    transport: transport.kindName,
                    message: msg,
                    fixHint: hint
                ))
            }
        }

        if let shoulder = widget["shoulder"] as? [String: Any] {
            validateWidget(shoulder, location: "\(location).shoulder", transport: transport, into: &issues)
        }
    }

    private static func parseCapabilities(_ raw: Any) -> [CouchPadCapability] {
        if let str = raw as? String, let cap = CouchPadCapability(rawValue: str.trimmingCharacters(in: .whitespaces)) {
            return [cap]
        }
        if let arr = raw as? [Any] {
            return arr.compactMap { item -> CouchPadCapability? in
                guard let str = item as? String else { return nil }
                return CouchPadCapability(rawValue: str.trimmingCharacters(in: .whitespaces))
            }
        }
        return []
    }

    private static func validExplicitFallback(forWidgetType typeName: String, rawFallback: Any?) -> Bool {
        guard let str = rawFallback as? String else { return false }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let allowed = builtInFallbacks[typeName] {
            return allowed.contains(trimmed)
        }
        return true
    }
}
