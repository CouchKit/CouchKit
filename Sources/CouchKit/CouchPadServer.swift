import Foundation
import Network
import CryptoKit

public struct CouchPadButton: Sendable {
    public let label: String
    public let bit: Int

    public init(label: String, bit: Int) {
        self.label = label
        self.bit = bit
    }
}

public struct CouchPadFaceButton: Sendable {
    public let cssClass: String
    public let label: String
    public let sublabel: String
    public let bit: Int

    public init(cssClass: String, label: String, sublabel: String, bit: Int) {
        self.cssClass = cssClass
        self.label = label
        self.sublabel = sublabel
        self.bit = bit
    }
}

public struct CouchPadConfig: Sendable {
    public var queueLabel: String
    public var logTag: String
    public var httpPort: UInt16
    public var pageTitle: String
    public var readyStatusText: String
    public var topButtons: [CouchPadButton]
    public var dpadLabel: String
    public var dpadButtons: [CouchPadButton]
    public var faceButtons: [CouchPadFaceButton]
    /// Phone seats the pad server accepts concurrently (and the length of `navigator.getGamepads()`), clamped to `seatRange`.
    public var maxSeats: Int
    /// Seconds a dropped phone's seat is kept for its token even when every other seat is taken. After that the
    /// seat still goes back to that phone if nobody took it, but a newcomer with no other seat may claim it.
    public var seatHoldSeconds: TimeInterval
    /// Pad transport mode. Defaults to `.lan` (LAN-only HTTP/WebSocket). Opt into `.relay(...)` or `.localTls`
    /// when a layout uses widgets that require a browser Secure Context.
    public var transport: CouchPadTransport

    public static let defaultMaxSeats = 4
    public static let seatRange = 1...16
    public static let defaultSeatHoldSeconds: TimeInterval = 30

    public static func clampSeats(_ n: Int) -> Int {
        min(max(n, seatRange.lowerBound), seatRange.upperBound)
    }

    public init(
        queueLabel: String = "io.github.couchkit.pad.server",
        logTag: String = "CouchPad",
        httpPort: UInt16 = 7742,
        pageTitle: String = "CouchKit Pad",
        readyStatusText: String = "CONNECTED",
        topButtons: [CouchPadButton] = [
            CouchPadButton(label: "SELECT", bit: 11),
            CouchPadButton(label: "PAUSE", bit: 9),
        ],
        dpadLabel: String = "D-PAD",
        dpadButtons: [CouchPadButton] = [
            CouchPadButton(label: "< LEFT", bit: 14),
            CouchPadButton(label: "RIGHT >", bit: 15),
            CouchPadButton(label: "UP ^", bit: 12),
            CouchPadButton(label: "DOWN v", bit: 13),
        ],
        faceButtons: [CouchPadFaceButton] = [
            CouchPadFaceButton(cssClass: "b-top-right", label: "R1", sublabel: "BOOST", bit: 4),
            CouchPadFaceButton(cssClass: "b-top-left", label: "X", sublabel: "ALT", bit: 2),
            CouchPadFaceButton(cssClass: "b-bottom-left", label: "A", sublabel: "ACT", bit: 0),
            CouchPadFaceButton(cssClass: "b-bottom-right", label: "B", sublabel: "FIRE", bit: 1),
        ],
        maxSeats: Int = CouchPadConfig.defaultMaxSeats,
        seatHoldSeconds: TimeInterval = CouchPadConfig.defaultSeatHoldSeconds,
        transport: CouchPadTransport = .lan
    ) {
        self.queueLabel = queueLabel
        self.logTag = logTag
        self.httpPort = httpPort
        self.pageTitle = pageTitle
        self.readyStatusText = readyStatusText
        self.topButtons = topButtons
        self.dpadLabel = dpadLabel
        self.dpadButtons = dpadButtons
        self.faceButtons = faceButtons
        self.maxSeats = Self.clampSeats(maxSeats)
        self.seatHoldSeconds = max(0, seatHoldSeconds)
        self.transport = transport
    }

    public static let `default` = CouchPadConfig()
}

public struct CouchPadState: Sendable {
    public var slot: Int
    public var connected: Bool
    public var name: String
    public var mx: Double
    public var my: Double
    public var rx: Double
    public var ry: Double
    public var buttonsMask: Int
    public var lastSeen: CFAbsoluteTime

    public init(
        slot: Int = -1,
        connected: Bool = false,
        name: String = "Phone",
        mx: Double = 0,
        my: Double = 0,
        rx: Double = 0,
        ry: Double = 0,
        buttonsMask: Int = 0,
        lastSeen: CFAbsoluteTime = 0
    ) {
        self.slot = slot
        self.connected = connected
        self.name = name
        self.mx = mx
        self.my = my
        self.rx = rx
        self.ry = ry
        self.buttonsMask = buttonsMask
        self.lastSeen = lastSeen
    }
}

/// Seat changes and custom messages from the pad server, delivered on the main queue in the order they happened.
///
/// `occupant` identifies who holds a seat: it stays the same when a phone reconnects with its token, and a
/// different phone on the same seat always gets a new one. Ids start at 1 and are never reused.
public enum CouchPadEvent: Equatable, Sendable {
    /// A phone was seated. `previousOccupant` is the seat's last occupant (`0` if none) and equals `occupant` when the same phone resumed.
    case connect(slot: Int, occupant: Int, previousOccupant: Int)
    /// The phone left. `reserved` is true when the seat is being kept for its token.
    case disconnect(slot: Int, occupant: Int, reserved: Bool)
    /// A `t:'m'` frame and the occupant that sent it.
    case message(slot: Int, occupant: Int, raw: String)
}

struct CouchPadRelayAssetResponse: Equatable, Sendable {
    let status: Int
    let contentType: String
    let body: String
}

public final class CouchPadServer: @unchecked Sendable {
    private struct CallbackBox<T>: @unchecked Sendable {
        let value: T
    }

    enum CouchPadPeerKey: Hashable, Sendable {
        case lan(ObjectIdentifier)
        case relay(backendId: ObjectIdentifier, generation: UInt64, sessionId: String)
    }

    enum CouchPadPeerChannel {
        case lan(NWConnection)
        case relay(backend: CouchPadRelayBackend, generation: UInt64, sessionId: String)

        var key: CouchPadPeerKey {
            switch self {
            case let .lan(conn):
                return .lan(ObjectIdentifier(conn))
            case let .relay(backend, generation, sessionId):
                return .relay(backendId: ObjectIdentifier(backend), generation: generation, sessionId: sessionId)
            }
        }
    }

    struct WSConnectionBuffer {
        var raw = Data()
        var fragmentOpcode: UInt8?
        var fragmentPayload = Data()
        var totalBufferedBytes: Int { raw.count + fragmentPayload.count }
    }

    enum HTTPRequestAction: Equatable {
        case get(path: String)
        case webSocketUpgrade(key: String)
        case badRequest
    }

    public let config: CouchPadConfig
    public let maxSeats: Int
    private var _transport: CouchPadTransport
    private var _customTransportBackend: CouchPadTransportBackend?
    private var _managedRelayBackend: CouchPadRelayBackend?
    private var _onTransportStateChange: CallbackBox<@Sendable () -> Void>?
    var relayReconnectDelaysForTesting: (initial: TimeInterval, max: TimeInterval)?
    var relayURLSessionForTesting: URLSession?

    private var activeTransportBackendLocked: CouchPadTransportBackend? {
        _customTransportBackend ?? _managedRelayBackend
    }

    /// Active pad transport mode. Defaults to `config.transport` (`.lan`) and may be updated via `setTransport(_:)`
    /// or `CouchKit.configure(...)`.
    public var transport: CouchPadTransport {
        lock.lock()
        defer { lock.unlock() }
        return _transport
    }
    /// Active relay transport backend (either managed automatically for `.relay(...)` or explicitly injected), if any.
    public var relayBackend: CouchPadRelayBackend? {
        lock.lock()
        defer { lock.unlock() }
        return activeTransportBackendLocked as? CouchPadRelayBackend
    }
    /// Most recent transport error reported by the active relay backend (such as a terminal `protocol_mismatch`), if any.
    public var lastTransportError: String? {
        lock.lock()
        let rb = activeTransportBackendLocked as? CouchPadRelayBackend
        lock.unlock()
        return rb?.lastError
    }
    /// True when the active relay backend stopped due to a terminal handshake error (`protocol_mismatch` or `auth_failed`).
    public var hasTerminalTransportError: Bool {
        lock.lock()
        let rb = activeTransportBackendLocked as? CouchPadRelayBackend
        lock.unlock()
        return rb?.isTerminalError ?? false
    }
    /// Invoked on the main queue whenever the active secure transport backend connects, drops, or reports a terminal error.
    public var onTransportStateChange: (@Sendable () -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onTransportStateChange?.value
        }
        set {
            lock.lock()
            _onTransportStateChange = newValue.map(CallbackBox.init)
            lock.unlock()
        }
    }
    /// True when an attached `CouchPadTransportBackend` is actively providing a browser Secure Context.
    public var hasActiveSecureBackend: Bool {
        lock.lock()
        let backend = activeTransportBackendLocked
        lock.unlock()
        return backend?.providesSecureContext ?? false
    }
    /// True only when this server is actively serving phone pages over a browser Secure Context (`https://`).
    /// For `.lan` this is always `false`. For `.relay` / `.localTls` this requires an attached, active
    /// `CouchPadTransportBackend` so the server never falsely claims HTTPS while only serving LAN HTTP.
    public var providesActiveSecureContext: Bool {
        lock.lock()
        let t = _transport
        let backend = activeTransportBackendLocked
        lock.unlock()
        guard t.providesSecureContext else { return false }
        return backend?.providesSecureContext ?? false
    }
    private var renderedPadHTML: Data
    private var _onCustomMessage: CallbackBox<(Int, String) -> Void>?
    private var _onEvent: CallbackBox<(CouchPadEvent) -> Void>?
    /// Custom messages only. Hosts that set `onEvent` get the same frames there and should leave this unset.
    public var onCustomMessage: ((Int, String) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onCustomMessage?.value
        }
        set {
            lock.lock()
            _onCustomMessage = newValue.map(CallbackBox.init)
            lock.unlock()
        }
    }
    public var onEvent: ((CouchPadEvent) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onEvent?.value
        }
        set {
            lock.lock()
            _onEvent = newValue.map(CallbackBox.init)
            lock.unlock()
        }
    }
    private var httpListener: NWListener?
    private var isRunning = false
    private var listenerGeneration: UInt64 = 0
    private var liveListeners: Set<ObjectIdentifier> = []
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var slots: [CouchPadState]
    private var slotPeers: [CouchPadPeerChannel?]
    /// Token of each seat's holder: the connected phone, or the phone the empty seat is reserved for.
    private var slotTokens: [String]
    /// Occupant id of each seat's current or most recent holder (`0` = never held).
    private var slotOccupants: [Int]
    private var nextOccupant = 0
    /// Seat each token holds; `lastSeen` is when its phone was seated or dropped.
    private var tokenToSlot: [String: (slot: Int, lastSeen: CFAbsoluteTime)] = [:]
    private var peerToSlot: [CouchPadPeerKey: Int] = [:]
    /// Unseated LAN TCP/WS sockets or relay sessions awaiting HTTP completion or `hi`; bounded and evicted after `pendingTimeoutSeconds`.
    private var pendingPeers: [CouchPadPeerKey: (peer: CouchPadPeerChannel, openedAt: CFAbsoluteTime, receivedData: Bool)] = [:]
    private var pendingSweepTimer: DispatchSourceTimer?
    private var maxPendingConnections: Int
    private var pendingTimeoutSeconds: CFAbsoluteTime = CouchPadServer.defaultPendingTimeoutSeconds
    private var wsBuffers: [ObjectIdentifier: WSConnectionBuffer] = [:]
    private var activeHttpPort: UInt16 = 0
    private var extendedPadCount = 0
    private var activeCount = 0
    private var cachedJoinURL: String = ""
    private var cachedJoinURLPort: UInt16 = 0
    private var cachedJoinURLAt: CFAbsoluteTime = 0
    static let maxHTTPHeaderBytes = 16 * 1024
    static let maxWSBufferBytes = 128 * 1024
    static let maxWSFrameBytes = 64 * 1024
    static let defaultMaxPendingConnections = 32
    static let defaultPendingTimeoutSeconds: CFAbsoluteTime = 10.0
    private static let httpHeaderTerminator = Data([0x0D, 0x0A, 0x0D, 0x0A])
    private static let reservationSeconds: CFAbsoluteTime = 600
    static let phoneSDKPath = "/couchkit-phone.js"

    /// URL of the bundled `couchkit-phone.js` micro-SDK served at `GET /couchkit-phone.js`.
    public static var phoneSDKURL: URL? {
        Bundle.module.url(forResource: "couchkit-phone", withExtension: "js")
    }

    private static let cachedPhoneSDK: Data? = phoneSDKURL.flatMap { try? Data(contentsOf: $0) }

    /// Source of the bundled `couchkit-phone.js` micro-SDK, or `nil` if the resource is missing.
    public static func phoneSDKScript() -> Data? {
        cachedPhoneSDK
    }

    public init(config: CouchPadConfig = .default) {
        let seats = CouchPadConfig.clampSeats(config.maxSeats)
        var config = config
        config.maxSeats = seats
        self.config = config
        self.maxSeats = seats
        self._transport = config.transport
        self.slots = Array(repeating: CouchPadState(), count: seats)
        self.slotPeers = Array(repeating: nil, count: seats)
        self.slotTokens = Array(repeating: "", count: seats)
        self.slotOccupants = Array(repeating: 0, count: seats)
        self.maxPendingConnections = max(Self.defaultMaxPendingConnections, seats * 4)
        self.queue = DispatchQueue(label: config.queueLabel)
        self.renderedPadHTML = Data(Self.renderMobilePadHTML(config: config).utf8)
    }

    deinit {
        pendingSweepTimer?.cancel()
        httpListener?.cancel()
        _managedRelayBackend?.stop()
        for p in slotPeers {
            if case let .lan(c) = p { c.cancel() }
        }
        for entry in pendingPeers.values {
            if case let .lan(c) = entry.peer { c.cancel() }
        }
    }

    func setPendingLimitsForTesting(maxCount: Int, timeout: CFAbsoluteTime) {
        lock.lock()
        maxPendingConnections = max(1, maxCount)
        pendingTimeoutSeconds = max(0.05, timeout)
        lock.unlock()
    }

    var pendingConnectionCountForTesting: Int {
        lock.lock()
        defer { lock.unlock() }
        return pendingPeers.count
    }

    var wsBufferCountForTesting: Int {
        lock.lock()
        defer { lock.unlock() }
        return wsBuffers.count
    }

    var hasActiveListenerForTesting: Bool {
        lock.lock()
        defer { lock.unlock() }
        return httpListener != nil
    }

    var liveListenerCountForTesting: Int {
        lock.lock()
        defer { lock.unlock() }
        return liveListeners.count
    }

    public func setTransport(_ transport: CouchPadTransport) {
        var toStop: [CouchPadRelayBackend] = []
        var toStart: [CouchPadRelayBackend] = []
        var peersToClose: [CouchPadPeerChannel] = []
        var didChange = false

        lock.lock()
        let oldTransport = _transport
        _transport = transport
        if oldTransport != transport {
            didChange = true
        }
        let result = reconcileRelayBackendsLocked(now: CFAbsoluteTimeGetCurrent())
        toStop = result.toStop
        toStart = result.toStart
        peersToClose = result.peersToClose
        if result.didChange {
            didChange = true
        }
        lock.unlock()

        for rb in toStop { rb.stop() }
        for peer in peersToClose {
            closePeer(peer, notifyRelay: false)
        }
        for rb in toStart { rb.start() }
        if didChange {
            notifyTransportBackendStateChanged()
        }
    }

    /// Attaches or clears an explicit secure-transport backend override (used by tests or custom `.localTls` / `.relay` hosts).
    public func setTransportBackend(_ backend: CouchPadTransportBackend?) {
        if let rb = backend as? CouchPadRelayBackend {
            rb.attachServer(self)
        }
        var toStop: [CouchPadRelayBackend] = []
        var toDetach: [CouchPadRelayBackend] = []
        var toStart: [CouchPadRelayBackend] = []
        var peersToClose: [CouchPadPeerChannel] = []

        lock.lock()
        let oldCustom = _customTransportBackend
        _customTransportBackend = backend
        let result = reconcileRelayBackendsLocked(
            now: CFAbsoluteTimeGetCurrent(),
            replacedCustomBackend: oldCustom
        )
        toStop = result.toStop
        toDetach = result.toDetach
        toStart = result.toStart
        peersToClose = result.peersToClose
        lock.unlock()

        for rb in toDetach { rb.attachServer(nil) }
        for rb in toStop { rb.stop() }
        for peer in peersToClose {
            closePeer(peer, notifyRelay: false)
        }
        for rb in toStart { rb.start() }
        notifyTransportBackendStateChanged()
    }

    func notifyTransportBackendStateChanged() {
        lock.lock()
        let box = _onTransportStateChange
        lock.unlock()
        guard let box else { return }
        DispatchQueue.main.async {
            box.value()
        }
    }

    private func makeManagedRelayBackendLocked(config relayConfig: CouchPadRelayConfig) -> CouchPadRelayBackend {
        let delays = relayReconnectDelaysForTesting ?? (initial: 0.5, max: 15.0)
        return CouchPadRelayBackend(
            config: relayConfig,
            server: self,
            urlSession: relayURLSessionForTesting,
            initialReconnectDelay: delays.initial,
            maxReconnectDelay: delays.max,
            logTag: config.logTag
        )
    }

    private func vacateAllPeersForBackendLocked(_ backendId: ObjectIdentifier, now: CFAbsoluteTime) -> [CouchPadPeerChannel] {
        var vacated: [CouchPadPeerChannel] = []
        for i in 0..<slotPeers.count {
            if case let .relay(b, _, _) = slotPeers[i], ObjectIdentifier(b) == backendId {
                if let old = vacateSeatLocked(i, now: now) {
                    vacated.append(old)
                }
            }
        }
        for (key, entry) in pendingPeers {
            if case let .relay(bId, _, _) = key, bId == backendId {
                pendingPeers.removeValue(forKey: key)
                vacated.append(entry.peer)
            }
        }
        return vacated
    }

    private func reconcileRelayBackendsLocked(
        now: CFAbsoluteTime,
        replacedCustomBackend: CouchPadTransportBackend? = nil
    ) -> (
        toStop: [CouchPadRelayBackend],
        toDetach: [CouchPadRelayBackend],
        toStart: [CouchPadRelayBackend],
        peersToClose: [CouchPadPeerChannel],
        didChange: Bool
    ) {
        var toStop: [CouchPadRelayBackend] = []
        var toDetach: [CouchPadRelayBackend] = []
        var toStart: [CouchPadRelayBackend] = []
        var peersToClose: [CouchPadPeerChannel] = []
        var didChange = false

        // 1. Clean up any previously injected CouchPadRelayBackend that was replaced or cleared.
        if let oldCustomRelay = replacedCustomBackend as? CouchPadRelayBackend,
           oldCustomRelay !== (_customTransportBackend as? CouchPadRelayBackend) {
            toStop.append(oldCustomRelay)
            toDetach.append(oldCustomRelay)
            peersToClose.append(contentsOf: vacateAllPeersForBackendLocked(ObjectIdentifier(oldCustomRelay), now: now))
            didChange = true
        }

        // 2. Reconcile active injected CouchPadRelayBackend (if any) alongside managed backends.
        if let customRelay = _customTransportBackend as? CouchPadRelayBackend {
            if let oldManaged = _managedRelayBackend {
                _managedRelayBackend = nil
                toStop.append(oldManaged)
                peersToClose.append(contentsOf: vacateAllPeersForBackendLocked(ObjectIdentifier(oldManaged), now: now))
                didChange = true
            }
            if isRunning && _transport.providesSecureContext {
                toStart.append(customRelay)
            } else {
                toStop.append(customRelay)
                peersToClose.append(contentsOf: vacateAllPeersForBackendLocked(ObjectIdentifier(customRelay), now: now))
            }
            return (toStop, toDetach, toStart, peersToClose, didChange)
        }

        // 3. Reconcile managed CouchPadRelayBackend when no custom override is attached.
        guard isRunning, _customTransportBackend == nil, case let .relay(relayCfg) = _transport else {
            if let old = _managedRelayBackend {
                _managedRelayBackend = nil
                toStop.append(old)
                peersToClose.append(contentsOf: vacateAllPeersForBackendLocked(ObjectIdentifier(old), now: now))
                didChange = true
            }
            return (toStop, toDetach, toStart, peersToClose, didChange)
        }

        if let existing = _managedRelayBackend {
            if existing.config == relayCfg && !existing.isTerminalError {
                return (toStop, toDetach, toStart, peersToClose, didChange)
            }
            _managedRelayBackend = nil
            toStop.append(existing)
            peersToClose.append(contentsOf: vacateAllPeersForBackendLocked(ObjectIdentifier(existing), now: now))
            let created = makeManagedRelayBackendLocked(config: relayCfg)
            _managedRelayBackend = created
            toStart.append(created)
            didChange = true
            return (toStop, toDetach, toStart, peersToClose, didChange)
        }

        let created = makeManagedRelayBackendLocked(config: relayCfg)
        _managedRelayBackend = created
        toStart.append(created)
        didChange = true
        return (toStop, toDetach, toStart, peersToClose, didChange)
    }

    /// Parses a `CouchKit.configure(...)` JSON object into a strong `CouchPadTransport` and applies it.
    @discardableResult
    public func configure(json: String) throws -> CouchPadTransport {
        let parsed = try CouchPadTransport.parse(json: json)
        setTransport(parsed)
        return parsed
    }

    public func setCustomPadHTML(_ html: String) {
        lock.lock()
        renderedPadHTML = Data(html.utf8)
        lock.unlock()
    }

    /// Serve a declarative `CouchPhone.mount` layout at `/pad`. `json` must be a JSON object;
    /// anything else mounts an empty layout. The spec's string `title` (if any) names the page.
    public func setPadLayoutJSON(_ json: String) {
        let title = (Self.parseLayoutObject(json)?["title"] as? String) ?? config.pageTitle
        setCustomPadHTML(Self.renderLayoutPadHTML(title: title, layoutJSON: json))
    }

    private static func parseLayoutObject(_ json: String) -> [String: Any]? {
        guard let data = json.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Makes JSON text safe to inline in a `<script>`: no `</script>`, `<!--`, or raw line separators.
    static func scriptSafeJSON(_ json: String) -> String {
        json.replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
    }

    /// Encodes `value` as a JSON string literal safe to embed inside an inline `<script>` tag.
    static func jsStringLiteral(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: [.withoutEscapingSlashes]),
              let arrayJSON = String(data: data, encoding: .utf8),
              arrayJSON.count >= 2 else {
            return "\"\""
        }
        return scriptSafeJSON(String(arrayJSON.dropFirst().dropLast()))
    }

    static func renderLayoutPadHTML(title: String, layoutJSON: String) -> String {
        let spec = parseLayoutObject(layoutJSON) == nil ? "{}" : scriptSafeJSON(layoutJSON)
        return """
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover,interactive-widget=resizes-content">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="apple-mobile-web-app-title" content="\(htmlEscape(title))">
<meta name="color-scheme" content="dark">
<title>\(htmlEscape(title))</title>
<style>
  html,body { margin:0; padding:0; width:100%; height:100%; overflow:hidden; background:#0b1020; color:#fff; -webkit-text-size-adjust:100%; }
  #app { position:fixed; inset:0; }
</style>
</head>
<body>
<div id="app"></div>
<script src="\(phoneSDKPath)"></script>
<script>
(function () {
  var spec = \(spec);
  var app = document.getElementById('app');
  if (window.CouchPhone && typeof CouchPhone.mount === 'function') {
    CouchPhone.mount(app, spec);
  } else {
    app.textContent = 'Controller failed to load. Reload to retry.';
  }
})();
</script>
</body>
</html>
"""
    }

    public func currentPadHTML() -> Data {
        lock.lock()
        let data = renderedPadHTML
        lock.unlock()
        return data
    }

    func renderPadHTMLForRelay(roomBasePath: String, socketURL: String) -> String {
        let normalizedBase = Self.normalizeRelayRoomBasePath(roomBasePath)
        let rawHTML = String(decoding: currentPadHTML(), as: UTF8.self)
        return Self.rewritePadHTMLForRelay(html: rawHTML, roomBasePath: normalizedBase, socketURL: socketURL)
    }

    func assetResponseForRelay(
        path: String,
        roomBasePath: String,
        socketURL: String
    ) -> CouchPadRelayAssetResponse {
        let normalizedBase = Self.normalizeRelayRoomBasePath(roomBasePath)
        let effectivePath: String
        if !normalizedBase.isEmpty {
            if path == normalizedBase {
                effectivePath = "/"
            } else if path.hasPrefix(normalizedBase + "/") {
                effectivePath = String(path.dropFirst(normalizedBase.count))
            } else if path.hasPrefix(normalizedBase + "?") {
                effectivePath = "/" + String(path.dropFirst(normalizedBase.count))
            } else {
                effectivePath = path
            }
        } else {
            effectivePath = path
        }

        switch Self.httpRoute(forPath: effectivePath) {
        case .pad:
            let body = renderPadHTMLForRelay(roomBasePath: normalizedBase, socketURL: socketURL)
            return CouchPadRelayAssetResponse(
                status: 200,
                contentType: "text/html; charset=utf-8",
                body: body
            )
        case .phoneSDK:
            if let data = Self.phoneSDKScript(), let script = String(data: data, encoding: .utf8) {
                return CouchPadRelayAssetResponse(
                    status: 200,
                    contentType: "application/javascript; charset=utf-8",
                    body: script
                )
            }
            return CouchPadRelayAssetResponse(
                status: 404,
                contentType: "text/plain; charset=utf-8",
                body: "Not Found"
            )
        case .notFound:
            return CouchPadRelayAssetResponse(
                status: 404,
                contentType: "text/plain; charset=utf-8",
                body: "Not Found"
            )
        }
    }

    private static func normalizeRelayRoomBasePath(_ roomBasePath: String) -> String {
        var base = roomBasePath.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") {
            base.removeLast()
        }
        if !base.isEmpty && !base.hasPrefix("/") {
            base = "/" + base
        }
        return base
    }

    static func rewritePadHTMLForRelay(html: String, roomBasePath: String, socketURL: String) -> String {
        let scopedSDKPath = roomBasePath.isEmpty ? nil : (roomBasePath + phoneSDKPath)
        let bootstrapTag = "<script>window.__CK_SOCKET_URL=\(jsStringLiteral(socketURL));</script>"

        var out = ""
        out.reserveCapacity(html.count + bootstrapTag.count + 64)
        var insertedBootstrap = false
        var firstHeadCloseOutOffset: String.Index?
        var firstBodyCloseOutOffset: String.Index?

        var i = html.startIndex
        let end = html.endIndex

        func isHTMLSpace(_ c: Character) -> Bool {
            c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\r\n" || c == "\u{0C}"
        }

        func isTagBoundary(_ idx: String.Index) -> Bool {
            guard idx < end else { return true }
            let c = html[idx]
            return c == ">" || c == "/" || isHTMLSpace(c)
        }

        func hasPrefixCI(_ prefix: String, at idx: String.Index) -> String.Index? {
            var cur = idx
            for pChar in prefix {
                guard cur < end else { return nil }
                if html[cur].lowercased() != String(pChar).lowercased() {
                    return nil
                }
                cur = html.index(after: cur)
            }
            return cur
        }

        func findClosingTagEnd(name: String, from start: String.Index) -> String.Index {
            let needle = "</" + name
            var cur = start
            while let lt = html[cur..<end].firstIndex(of: "<") {
                if let afterName = hasPrefixCI(needle, at: lt), isTagBoundary(afterName) {
                    if let gt = html[afterName..<end].firstIndex(of: ">") {
                        return html.index(after: gt)
                    }
                    return end
                }
                cur = html.index(after: lt)
            }
            return end
        }

        func findTagEnd(from tagStart: String.Index) -> String.Index? {
            var cur = html.index(after: tagStart)
            var quote: Character? = nil
            while cur < end {
                let c = html[cur]
                if let q = quote {
                    if c == q { quote = nil }
                } else {
                    if c == "\"" || c == "'" {
                        quote = c
                    } else if c == ">" {
                        return html.index(after: cur)
                    }
                }
                cur = html.index(after: cur)
            }
            return nil
        }

        func rewriteScriptOpenTag(_ tag: String, scopedSDKPath: String) -> String {
            // Parse attributes after `<script` so `src = "/couchkit-phone.js"`, CRLF-separated attributes,
            // uppercase `SRC`, single/double quotes, and unquoted `src=/couchkit-phone.js` are rewritten safely.
            let tEnd = tag.endIndex
            var pos = tag.startIndex
            // Advance past `<script`
            while pos < tEnd && !isHTMLSpace(tag[pos]) && tag[pos] != ">" && tag[pos] != "/" {
                pos = tag.index(after: pos)
            }

            var result = String(tag[tag.startIndex..<pos])
            var copyFrom = pos

            while pos < tEnd {
                while pos < tEnd && (isHTMLSpace(tag[pos]) || tag[pos] == "/") {
                    pos = tag.index(after: pos)
                }
                if pos >= tEnd || tag[pos] == ">" { break }

                let nameStart = pos
                while pos < tEnd && !isHTMLSpace(tag[pos]) && tag[pos] != "=" && tag[pos] != ">" && tag[pos] != "/" {
                    pos = tag.index(after: pos)
                }
                let attrName = tag[nameStart..<pos].lowercased()

                var afterName = pos
                while afterName < tEnd && isHTMLSpace(tag[afterName]) {
                    afterName = tag.index(after: afterName)
                }
                guard afterName < tEnd && tag[afterName] == "=" else {
                    pos = afterName
                    continue
                }
                var valPos = tag.index(after: afterName)
                while valPos < tEnd && isHTMLSpace(tag[valPos]) {
                    valPos = tag.index(after: valPos)
                }
                if valPos >= tEnd { break }

                let valStart: String.Index
                let valEnd: String.Index
                let nextPos: String.Index
                if tag[valPos] == "\"" || tag[valPos] == "'" {
                    let q = tag[valPos]
                    valStart = tag.index(after: valPos)
                    var scan = valStart
                    while scan < tEnd && tag[scan] != q {
                        scan = tag.index(after: scan)
                    }
                    valEnd = scan
                    nextPos = scan < tEnd ? tag.index(after: scan) : tEnd
                } else {
                    valStart = valPos
                    var scan = valStart
                    while scan < tEnd && !isHTMLSpace(tag[scan]) && tag[scan] != ">" {
                        scan = tag.index(after: scan)
                    }
                    valEnd = scan
                    nextPos = scan
                }

                if attrName == "src" {
                    let rawVal = String(tag[valStart..<valEnd])
                    if rawVal == phoneSDKPath
                        || rawVal.hasPrefix(phoneSDKPath + "?")
                        || rawVal.hasPrefix(phoneSDKPath + "#") {
                        // Strip cache-busting query strings (rejected by relay strict path allowlist)
                        // while preserving any optional `#fragment`.
                        let remainder = rawVal.dropFirst(phoneSDKPath.count)
                        let fragment: String
                        if let hashIdx = remainder.firstIndex(of: "#") {
                            fragment = String(remainder[hashIdx...])
                        } else {
                            fragment = ""
                        }
                        result += tag[copyFrom..<valStart]
                        result += scopedSDKPath + fragment
                        copyFrom = valEnd
                    }
                }
                pos = nextPos
            }

            result += tag[copyFrom..<tEnd]
            return result
        }

        while i < end {
            guard let lt = html[i..<end].firstIndex(of: "<") else {
                out += html[i..<end]
                break
            }
            out += html[i..<lt]

            // Skip HTML comments `<!-- ... -->` verbatim so commented `<script>` tags never attract bootstrap or rewrite.
            if html[lt..<end].hasPrefix("<!--") {
                let afterOpen = html.index(lt, offsetBy: 4)
                if let closeRange = html.range(of: "-->", range: afterOpen..<end) {
                    out += html[lt..<closeRange.upperBound]
                    i = closeRange.upperBound
                } else {
                    out += html[lt..<end]
                    break
                }
                continue
            }

            // Live `<script ...>` opening tag
            if let afterName = hasPrefixCI("<script", at: lt), isTagBoundary(afterName),
               let tagEnd = findTagEnd(from: lt) {
                if !insertedBootstrap {
                    out += bootstrapTag + "\n"
                    insertedBootstrap = true
                }
                let rawTag = String(html[lt..<tagEnd])
                if let scopedSDKPath {
                    out += rewriteScriptOpenTag(rawTag, scopedSDKPath: scopedSDKPath)
                } else {
                    out += rawTag
                }
                let closeEnd = findClosingTagEnd(name: "script", from: tagEnd)
                out += html[tagEnd..<closeEnd]
                i = closeEnd
                continue
            }

            // Skip raw-text element bodies (`<style>`, `<textarea>`, `<title>`) so literal `<script>` text inside them is ignored.
            var skippedRawText = false
            for rawName in ["style", "textarea", "title"] {
                if let afterName = hasPrefixCI("<" + rawName, at: lt), isTagBoundary(afterName),
                   let tagEnd = findTagEnd(from: lt) {
                    let closeEnd = findClosingTagEnd(name: rawName, from: tagEnd)
                    out += html[lt..<closeEnd]
                    i = closeEnd
                    skippedRawText = true
                    break
                }
            }
            if skippedRawText { continue }

            // Record non-comment `</head>` / `</body>` positions in case the document has no `<script>` tags.
            if firstHeadCloseOutOffset == nil,
               let afterName = hasPrefixCI("</head", at: lt), isTagBoundary(afterName) {
                firstHeadCloseOutOffset = out.endIndex
            } else if firstBodyCloseOutOffset == nil,
                      let afterName = hasPrefixCI("</body", at: lt), isTagBoundary(afterName) {
                firstBodyCloseOutOffset = out.endIndex
            }

            let next = html.index(after: lt)
            out.append("<")
            i = next
        }

        if !insertedBootstrap {
            if let idx = firstHeadCloseOutOffset {
                out.insert(contentsOf: bootstrapTag + "\n", at: idx)
            } else if let idx = firstBodyCloseOutOffset {
                out.insert(contentsOf: bootstrapTag + "\n", at: idx)
            } else {
                out = bootstrapTag + "\n" + out
            }
        }
        return out
    }

    public func sendCustom(slot: Int, jsonPayload: String) {
        lock.lock()
        if activeCount == 0 {
            lock.unlock()
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        let stale = evictStaleLocked(now: now)
        var targets: [CouchPadPeerChannel] = []
        for i in 0..<slotPeers.count {
            if slot >= 0 && i != slot { continue }
            if slots[i].connected, let peer = slotPeers[i] {
                targets.append(peer)
            }
        }
        lock.unlock()
        for peer in stale { closePeer(peer) }
        let frameText = "{\"t\":\"m\",\"d\":\(jsonPayload)}"
        for peer in targets {
            sendPeerText(frameText, to: peer)
        }
    }

    /// Sends to one seat only while `occupant` still holds it; returns whether the frame was sent.
    @discardableResult
    public func sendCustom(slot: Int, jsonPayload: String, occupant: Int) -> Bool {
        lock.lock()
        let stale = evictStaleLocked(now: CFAbsoluteTimeGetCurrent())
        var target: CouchPadPeerChannel? = nil
        if occupant > 0, slot >= 0, slot < slots.count,
           slots[slot].connected, slotOccupants[slot] == occupant {
            target = slotPeers[slot]
        }
        lock.unlock()
        for peer in stale { closePeer(peer) }
        guard let peer = target else { return false }
        sendPeerText("{\"t\":\"m\",\"d\":\(jsonPayload)}", to: peer)
        return true
    }

    /// Occupant id of the phone connected on `slot`, or `0` when the seat is empty.
    public func occupant(ofSlot slot: Int) -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard slot >= 0, slot < slots.count, slots[slot].connected else { return 0 }
        return slotOccupants[slot]
    }

    public func start() {
        var toStop: [CouchPadRelayBackend] = []
        var toStart: [CouchPadRelayBackend] = []
        var peersToClose: [CouchPadPeerChannel] = []

        lock.lock()
        if isRunning {
            lock.unlock()
            return
        }
        isRunning = true
        listenerGeneration &+= 1
        let gen = listenerGeneration
        let result = reconcileRelayBackendsLocked(now: CFAbsoluteTimeGetCurrent())
        toStop = result.toStop
        toStart = result.toStart
        peersToClose = result.peersToClose
        lock.unlock()

        for rb in toStop { rb.stop() }
        for peer in peersToClose { closePeer(peer, notifyRelay: false) }
        startHTTP(port: config.httpPort, generation: gen)
        for rb in toStart { rb.start() }
    }

    private func startHTTP(port: UInt16?, generation: UInt64) {
        let requestedPort: UInt16? = (port == 0) ? nil : port
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let l: NWListener
            if let p = requestedPort, let nwPort = NWEndpoint.Port(rawValue: p) {
                l = try NWListener(using: params, on: nwPort)
            } else {
                l = try NWListener(using: params)
            }
            let listenerKey = ObjectIdentifier(l)
            l.stateUpdateHandler = { [weak self, weak l] state in
                guard let self = self else { return }
                switch state {
                case .ready:
                    guard let p = l?.port?.rawValue else { return }
                    var isCurrent = false
                    self.lock.lock()
                    if self.isRunning && self.listenerGeneration == generation && self.httpListener === l {
                        self.activeHttpPort = p
                        self.cachedJoinURL = ""
                        self.cachedJoinURLPort = 0
                        self.cachedJoinURLAt = 0
                        isCurrent = true
                    }
                    self.lock.unlock()
                    if isCurrent {
                        let url = self.joinURL()
                        if !url.isEmpty {
                            NSLog("[%@] QR Phone Pad ready at %@", self.config.logTag, url)
                        }
                    }
                case .failed:
                    var toCancel: NWListener?
                    var shouldRetry = false
                    self.lock.lock()
                    if self.isRunning && self.listenerGeneration == generation && self.httpListener === l {
                        toCancel = self.httpListener
                        self.httpListener = nil
                        if requestedPort != nil {
                            shouldRetry = true
                        } else {
                            self.isRunning = false
                        }
                    }
                    self.lock.unlock()
                    toCancel?.cancel()
                    if shouldRetry {
                        self.startHTTP(port: nil, generation: generation)
                    }
                case .cancelled:
                    self.lock.lock()
                    self.liveListeners.remove(listenerKey)
                    self.lock.unlock()
                default:
                    break
                }
            }
            l.newConnectionHandler = { [weak self] conn in
                self?.handleNewHTTPConnection(conn, generation: generation)
            }
            lock.lock()
            guard isRunning && listenerGeneration == generation && httpListener == nil else {
                lock.unlock()
                l.cancel()
                return
            }
            httpListener = l
            liveListeners.insert(listenerKey)
            // NWListener.start(queue:) only dispatches callbacks asynchronously on `queue`, so calling it under
            // `lock` cannot deadlock and orders start strictly before any concurrent stop()'s cancel().
            l.start(queue: queue)
            lock.unlock()
        } catch {
            var shouldRetry = false
            lock.lock()
            if isRunning && listenerGeneration == generation {
                if requestedPort != nil {
                    shouldRetry = true
                } else {
                    isRunning = false
                }
            }
            lock.unlock()
            if shouldRetry {
                startHTTP(port: nil, generation: generation)
            }
        }
    }

    public func stop() {
        var listenerToCancel: NWListener?
        var timerToCancel: DispatchSourceTimer?
        var relayToStop: CouchPadRelayBackend?
        var customRelayToStop: CouchPadRelayBackend?
        var toClose: [CouchPadPeerChannel] = []
        lock.lock()
        isRunning = false
        listenerGeneration &+= 1
        listenerToCancel = httpListener
        httpListener = nil
        timerToCancel = pendingSweepTimer
        pendingSweepTimer = nil
        relayToStop = _managedRelayBackend
        _managedRelayBackend = nil
        customRelayToStop = _customTransportBackend as? CouchPadRelayBackend
        activeHttpPort = 0
        cachedJoinURL = ""
        cachedJoinURLPort = 0
        cachedJoinURLAt = 0
        let now = CFAbsoluteTimeGetCurrent()
        for i in 0..<slots.count {
            // No reservation survives a stop. `slotOccupants` is kept so whoever sits here next is reported as a replacement.
            slotTokens[i] = ""
            if let peer = vacateSeatLocked(i, now: now) { toClose.append(peer) }
        }
        for entry in pendingPeers.values {
            toClose.append(entry.peer)
        }
        pendingPeers.removeAll()
        activeCount = 0
        tokenToSlot.removeAll()
        peerToSlot.removeAll()
        wsBuffers.removeAll()
        lock.unlock()
        timerToCancel?.cancel()
        listenerToCancel?.cancel()
        relayToStop?.stop()
        customRelayToStop?.stop()
        for peer in toClose { closePeer(peer, notifyRelay: false) }
    }

    var boundHTTPPort: UInt16 {
        lock.lock()
        defer { lock.unlock() }
        return activeHttpPort
    }

    public func joinURL() -> String {
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        let activeTransport = _transport
        let backend = activeTransportBackendLocked
        if activeTransport.providesSecureContext {
            lock.unlock()
            // Never advertise a plain LAN http:// join URL when a secure transport is configured.
            guard let backend, backend.providesSecureContext else { return "" }
            return backend.joinURL()
        }
        let p = activeHttpPort
        if p == 0 {
            cachedJoinURL = ""
            cachedJoinURLPort = 0
            cachedJoinURLAt = 0
            lock.unlock()
            return ""
        }
        if p == cachedJoinURLPort && (now - cachedJoinURLAt) < 5.0 {
            let url = cachedJoinURL
            lock.unlock()
            return url
        }
        lock.unlock()

        let resolved = Self.localIPv4Address().map { "http://\($0):\(p)/pad" } ?? ""
        lock.lock()
        if activeHttpPort == p {
            cachedJoinURL = resolved
            cachedJoinURLPort = p
            cachedJoinURLAt = now
        }
        lock.unlock()
        return resolved
    }

    static func localIPv4Address() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var best: String? = nil
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            let flags = Int32(cur.pointee.ifa_flags)
            let isUp = (flags & (IFF_UP | IFF_RUNNING)) == (IFF_UP | IFF_RUNNING)
            let isLoop = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoop, let sa = cur.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                    let ip = String(cString: host)
                    let name = String(cString: cur.pointee.ifa_name)
                    if !ip.hasPrefix("169.254.") {
                        if name == "en0" || name == "en1" { return ip }
                        if best == nil { best = ip }
                    }
                }
            }
            ptr = cur.pointee.ifa_next
        }
        return best
    }

    // ---- Slot management (WebSocket phones) ----
    public func setExtendedPadCount(_ count: Int) {
        lock.lock()
        extendedPadCount = min(count, slots.count)
        lock.unlock()
    }

    private func emitLocked(_ event: CouchPadEvent) {
        guard let box = _onEvent else { return }
        DispatchQueue.main.async { box.value(event) }
    }

    /// Empties a connected seat and returns its peer channel. The seat stays reserved for its token, if it has one.
    private func vacateSeatLocked(_ i: Int, now: CFAbsoluteTime) -> CouchPadPeerChannel? {
        guard slots[i].connected else { return nil }
        let peer = slotPeers[i]
        if let p = peer { peerToSlot.removeValue(forKey: p.key) }
        slotPeers[i] = nil
        slots[i] = CouchPadState()
        activeCount = max(0, activeCount - 1)
        let tok = slotTokens[i]
        if !tok.isEmpty { tokenToSlot[tok] = (i, now) }
        emitLocked(.disconnect(slot: i, occupant: slotOccupants[i], reserved: !tok.isEmpty))
        return peer
    }

    /// Seats `peer` at the empty seat `i`. Anyone but the token the seat is reserved for starts a new occupancy.
    private func seatLocked(_ i: Int, peer: CouchPadPeerChannel, name: String, token: String, now: CFAbsoluteTime) {
        let previous = slotOccupants[i]
        if token.isEmpty || slotTokens[i] != token {
            releaseReservationLocked(i)
            nextOccupant += 1
            slotOccupants[i] = nextOccupant
        }
        slots[i] = CouchPadState(slot: i, connected: true, name: name, lastSeen: now)
        slotPeers[i] = peer
        slotTokens[i] = token
        if !token.isEmpty { tokenToSlot[token] = (i, now) }
        let key = peer.key
        pendingPeers.removeValue(forKey: key)
        peerToSlot[key] = i
        activeCount += 1
        emitLocked(.connect(slot: i, occupant: slotOccupants[i], previousOccupant: previous))
    }

    /// Drops the claim of the token seat `i` is reserved for, so a different phone can hold the seat.
    private func releaseReservationLocked(_ i: Int) {
        let tok = slotTokens[i]
        if !tok.isEmpty, tokenToSlot[tok]?.slot == i { tokenToSlot.removeValue(forKey: tok) }
        slotTokens[i] = ""
    }

    /// Forgets tokens whose phone has been gone for `reservationSeconds`, freeing the seats kept for them.
    private func pruneReservationsLocked(now: CFAbsoluteTime) {
        for (tok, held) in tokenToSlot where !slots[held.slot].connected && now - held.lastSeen >= Self.reservationSeconds {
            tokenToSlot.removeValue(forKey: tok)
            slotTokens[held.slot] = ""
        }
    }

    /// Seat for a phone that holds none: one nobody is holding, else the longest-idle reservation past its hold.
    /// `nil` means full.
    private func claimOpenSeatLocked(now: CFAbsoluteTime) -> Int? {
        guard activeCount + extendedPadCount < slots.count else { return nil }
        var unheld: [Int] = []
        var releasable: (slot: Int, since: CFAbsoluteTime)? = nil
        for offset in 0..<slots.count {
            let i = (extendedPadCount + offset) % slots.count
            if slots[i].connected { continue }
            guard !slotTokens[i].isEmpty, let held = tokenToSlot[slotTokens[i]] else {
                unheld.append(i)
                continue
            }
            if now - held.lastSeen >= config.seatHoldSeconds && held.lastSeen < (releasable?.since ?? .infinity) {
                releasable = (i, held.lastSeen)
            }
        }
        // Reserved seats count as taken, so their phones can come back without overfilling the table.
        if unheld.count > extendedPadCount { return unheld[0] }
        guard let release = releasable else { return nil }
        releaseReservationLocked(release.slot)
        return release.slot
    }

    private func evictStalePendingLocked(now: CFAbsoluteTime) -> [CouchPadPeerChannel] {
        guard !pendingPeers.isEmpty else { return [] }
        var toClose: [CouchPadPeerChannel] = []
        let timeout = pendingTimeoutSeconds
        for (key, entry) in pendingPeers where now - entry.openedAt >= timeout {
            pendingPeers.removeValue(forKey: key)
            if case let .lan(connId) = key {
                wsBuffers.removeValue(forKey: connId)
            }
            toClose.append(entry.peer)
        }
        return toClose
    }

    private func armPendingSweepTimerLocked() {
        guard isRunning, !pendingPeers.isEmpty, pendingSweepTimer == nil else { return }
        let interval = max(0.05, min(1.0, pendingTimeoutSeconds / 2.0))
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(25))
        timer.setEventHandler { [weak self] in
            self?.sweepStalePending()
        }
        pendingSweepTimer = timer
        timer.resume()
    }

    private func sweepStalePending() {
        var timerToCancel: DispatchSourceTimer?
        lock.lock()
        let stale = evictStalePendingLocked(now: CFAbsoluteTimeGetCurrent())
        if pendingPeers.isEmpty || !isRunning {
            timerToCancel = pendingSweepTimer
            pendingSweepTimer = nil
        }
        lock.unlock()
        timerToCancel?.cancel()
        for peer in stale { closePeer(peer) }
    }

    private func evictStaleLocked(now: CFAbsoluteTime) -> [CouchPadPeerChannel] {
        var toClose = evictStalePendingLocked(now: now)
        for i in 0..<slots.count where slots[i].connected && (now - slots[i].lastSeen) > 5.0 {
            if let old = vacateSeatLocked(i, now: now) {
                if case let .lan(connId) = old.key {
                    wsBuffers.removeValue(forKey: connId)
                }
                toClose.append(old)
            }
        }
        return toClose
    }

    private enum SeatAssignmentResult {
        case assigned(Int)
        case full
        case unregistered
    }

    private func assignSlot(for peer: CouchPadPeerChannel, name: String, token: String? = nil) -> SeatAssignmentResult {
        let key = peer.key
        let now = CFAbsoluteTimeGetCurrent()
        let tok = token ?? ""
        lock.lock()
        guard isRunning else {
            lock.unlock()
            return .unregistered
        }
        if case let .relay(backend, _, _) = peer {
            guard _transport.providesSecureContext, activeTransportBackendLocked === backend else {
                lock.unlock()
                return .unregistered
            }
        }
        guard peerToSlot[key] != nil || pendingPeers[key] != nil else {
            lock.unlock()
            return .unregistered
        }
        if let seat = peerToSlot[key] { slots[seat].lastSeen = now }
        var stale = evictStaleLocked(now: now)
        pruneReservationsLocked(now: now)
        // Re-verify peer survived stale eviction before seating.
        guard peerToSlot[key] != nil || pendingPeers[key] != nil else {
            lock.unlock()
            for p in stale { closePeer(p) }
            return .unregistered
        }

        var assigned: Int? = nil
        if let seat = peerToSlot[key] {
            let holder = slotTokens[seat]
            if tok.isEmpty || tok == holder {
                assigned = seat
            } else if holder.isEmpty && tokenToSlot[tok] == nil {
                // A seated phone naming its token for the first time keeps its seat and occupant.
                slotTokens[seat] = tok
                tokenToSlot[tok] = (seat, now)
                assigned = seat
            } else {
                // A different identity on the same connection is a new claim.
                _ = vacateSeatLocked(seat, now: now)
            }
        }
        if let seat = assigned {
            slots[seat].name = name
        } else {
            if !tok.isEmpty, let held = tokenToSlot[tok] {
                // The token's own seat: resume it, taking over from an older connection that is still attached.
                if let old = vacateSeatLocked(held.slot, now: now) {
                    if case let .lan(connId) = old.key {
                        wsBuffers.removeValue(forKey: connId)
                    }
                    stale.append(old)
                }
                assigned = held.slot
            } else {
                assigned = claimOpenSeatLocked(now: now)
            }
            if let seat = assigned {
                seatLocked(seat, peer: peer, name: name, token: tok, now: now)
            }
        }
        lock.unlock()
        for p in stale { closePeer(p) }
        if let seat = assigned {
            return .assigned(seat)
        }
        return .full
    }

    private func releaseConnection(_ conn: NWConnection) {
        releasePeerKey(.lan(ObjectIdentifier(conn)))
    }

    private func releasePeerKey(_ key: CouchPadPeerKey) {
        var timerToCancel: DispatchSourceTimer?
        lock.lock()
        pendingPeers.removeValue(forKey: key)
        if case let .lan(connId) = key {
            wsBuffers.removeValue(forKey: connId)
        }
        if let seat = peerToSlot[key] { _ = vacateSeatLocked(seat, now: CFAbsoluteTimeGetCurrent()) }
        if pendingPeers.isEmpty {
            timerToCancel = pendingSweepTimer
            pendingSweepTimer = nil
        }
        lock.unlock()
        timerToCancel?.cancel()
    }

    // ---- Multiplexed Relay phone sessions ----

    func handleRelayPhoneOpen(sessionId: String, backend: CouchPadRelayBackend, generation: UInt64) {
        let now = CFAbsoluteTimeGetCurrent()
        let peer = CouchPadPeerChannel.relay(backend: backend, generation: generation, sessionId: sessionId)
        let key = peer.key
        var accepted = false
        var backendStillActive = false
        var stale: [CouchPadPeerChannel] = []

        lock.lock()
        if isRunning, _transport.providesSecureContext, activeTransportBackendLocked === backend {
            backendStillActive = true
            stale = evictStalePendingLocked(now: now)
            if peerToSlot[key] != nil {
                accepted = true
            } else {
                if pendingPeers.count >= maxPendingConnections {
                    if let silent = pendingPeers
                        .filter({ !$0.value.receivedData })
                        .min(by: { $0.value.openedAt < $1.value.openedAt }) {
                        pendingPeers.removeValue(forKey: silent.key)
                        if case let .lan(connId) = silent.key {
                            wsBuffers.removeValue(forKey: connId)
                        }
                        stale.append(silent.value.peer)
                    }
                }
                if pendingPeers.count < maxPendingConnections {
                    pendingPeers[key] = (peer, now, false)
                    armPendingSweepTimerLocked()
                    accepted = true
                }
            }
        }
        lock.unlock()

        for p in stale { closePeer(p) }
        if backendStillActive && !accepted {
            backend.closePhone(sessionId: sessionId, generation: generation, code: 1013, reason: "busy")
        }
    }

    func handleRelayPhoneData(sessionId: String, message: String, backend: CouchPadRelayBackend, generation: UInt64) {
        let peer = CouchPadPeerChannel.relay(backend: backend, generation: generation, sessionId: sessionId)
        let key = peer.key
        var registered = false
        lock.lock()
        if isRunning,
           _transport.providesSecureContext,
           activeTransportBackendLocked === backend,
           peerToSlot[key] != nil || pendingPeers[key] != nil {
            registered = true
            if var entry = pendingPeers[key], !entry.receivedData {
                entry.receivedData = true
                pendingPeers[key] = entry
            }
        }
        lock.unlock()
        guard registered else { return }
        _ = processJSONPacket(Data(message.utf8), from: peer)
    }

    func handleRelayPhoneClose(sessionId: String, backend: CouchPadRelayBackend, generation: UInt64) {
        let key = CouchPadPeerKey.relay(backendId: ObjectIdentifier(backend), generation: generation, sessionId: sessionId)
        releasePeerKey(key)
    }

    func releaseRelayPeers(for backend: CouchPadRelayBackend, generation: UInt64) {
        let targetBackendId = ObjectIdentifier(backend)
        var timerToCancel: DispatchSourceTimer?
        lock.lock()
        let now = CFAbsoluteTimeGetCurrent()
        for i in 0..<slotPeers.count {
            if case let .relay(b, gen, _) = slotPeers[i], ObjectIdentifier(b) == targetBackendId, gen == generation {
                _ = vacateSeatLocked(i, now: now)
            }
        }
        for (key, _) in pendingPeers {
            if case let .relay(bId, gen, _) = key, bId == targetBackendId, gen == generation {
                pendingPeers.removeValue(forKey: key)
            }
        }
        if pendingPeers.isEmpty {
            timerToCancel = pendingSweepTimer
            pendingSweepTimer = nil
        }
        lock.unlock()
        timerToCancel?.cancel()
    }

    static func webSocketAcceptKey(for clientKey: String) -> String {
        let magic = clientKey + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        let digest = Insecure.SHA1.hash(data: Data(magic.utf8))
        return Data(digest).base64EncodedString()
    }

    static func parseHTTPRequestHeader(_ headerData: Data) -> HTTPRequestAction {
        guard let req = String(data: headerData, encoding: .utf8) else { return .badRequest }
        let lines = req.components(separatedBy: "\r\n")
        guard let firstLine = lines.first, !firstLine.isEmpty else { return .badRequest }
        let parts = firstLine.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0] == "GET",
              !parts[1].isEmpty,
              parts[2].hasPrefix("HTTP/1.") else {
            return .badRequest
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if line.isEmpty { break }
            guard let colon = line.firstIndex(of: ":") else { return .badRequest }
            let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if k.isEmpty { return .badRequest }
            if let existing = headers[k] {
                headers[k] = existing + ", " + v
            } else {
                headers[k] = v
            }
        }

        if let upgrade = headers["upgrade"], upgrade.lowercased() == "websocket" {
            guard let wsKey = headers["sec-websocket-key"],
                  !wsKey.isEmpty,
                  wsKey.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
                return .badRequest
            }
            return .webSocketUpgrade(key: wsKey)
        }
        if headers["sec-websocket-key"] != nil {
            return .badRequest
        }
        return .get(path: String(parts[1]))
    }

    // ---- HTTP + RFC 6455 WebSocket transport (QR code phone browser) ----
    private func handleNewHTTPConnection(_ conn: NWConnection, generation: UInt64) {
        let now = CFAbsoluteTimeGetCurrent()
        let peer = CouchPadPeerChannel.lan(conn)
        let key = peer.key
        var accepted = false
        var stale: [CouchPadPeerChannel] = []
        lock.lock()
        if isRunning && listenerGeneration == generation {
            stale = evictStalePendingLocked(now: now)
            if pendingPeers.count >= maxPendingConnections {
                // Evict the oldest silent socket (e.g. Safari speculative preconnect) so idle sockets never starve joins.
                if let silent = pendingPeers
                    .filter({ !$0.value.receivedData })
                    .min(by: { $0.value.openedAt < $1.value.openedAt }) {
                    pendingPeers.removeValue(forKey: silent.key)
                    if case let .lan(connId) = silent.key {
                        wsBuffers.removeValue(forKey: connId)
                    }
                    stale.append(silent.value.peer)
                }
            }
            if pendingPeers.count < maxPendingConnections {
                pendingPeers[key] = (peer, now, false)
                armPendingSweepTimerLocked()
                accepted = true
            }
        }
        lock.unlock()
        for p in stale { closePeer(p) }
        guard accepted else {
            conn.cancel()
            return
        }

        conn.stateUpdateHandler = { [weak self] st in
            if case .failed = st { self?.releaseConnection(conn) }
            else if case .cancelled = st { self?.releaseConnection(conn) }
        }
        conn.start(queue: queue)
        receiveHTTPHeaders(on: conn, buffer: Data())
    }

    private func receiveHTTPHeaders(on conn: NWConnection, buffer: Data) {
        let remaining = Self.maxHTTPHeaderBytes - buffer.count + 1
        let maxRead = max(1, min(4096, remaining))
        conn.receive(minimumIncompleteLength: 1, maximumLength: maxRead) { [weak self] data, _, isComplete, error in
            guard let self = self else { conn.cancel(); return }
            guard error == nil else {
                self.releaseConnection(conn)
                conn.cancel()
                return
            }
            var buf = buffer
            if let data = data, !data.isEmpty {
                if buf.isEmpty {
                    let key = CouchPadPeerKey.lan(ObjectIdentifier(conn))
                    self.lock.lock()
                    if var entry = self.pendingPeers[key] {
                        entry.receivedData = true
                        self.pendingPeers[key] = entry
                    }
                    self.lock.unlock()
                }
                buf.append(data)
            }
            if let range = buf.range(of: Self.httpHeaderTerminator) {
                guard range.upperBound <= Self.maxHTTPHeaderBytes else {
                    self.releaseConnection(conn)
                    conn.cancel()
                    return
                }
                let headerData = buf.subdata(in: buf.startIndex..<range.lowerBound)
                let trailing = buf.subdata(in: range.upperBound..<buf.endIndex)
                switch Self.parseHTTPRequestHeader(headerData) {
                case let .webSocketUpgrade(wsKey):
                    let accept = Self.webSocketAcceptKey(for: wsKey)
                    let resp = "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n"
                    conn.send(content: Data(resp.utf8), completion: .contentProcessed { [weak self] err in
                        guard let self = self, err == nil else {
                            self?.releaseConnection(conn)
                            conn.cancel()
                            return
                        }
                        if !trailing.isEmpty {
                            guard self.handleIncomingWSData(trailing, on: conn) else { return }
                        }
                        // No seat yet: the phone's `hi` names its token, which decides the seat.
                        self.receiveWSLoop(on: conn)
                    })
                case let .get(path):
                    let full = Self.httpGETResponse(path: path, padHTML: { self.currentPadHTML() })
                    conn.send(content: full, completion: .contentProcessed { [weak self] _ in
                        self?.releaseConnection(conn)
                        conn.cancel()
                    })
                case .badRequest:
                    let resp = Self.httpResponse(
                        status: "400 Bad Request",
                        contentType: "text/plain; charset=utf-8",
                        body: Data("Bad Request".utf8),
                        noStore: false
                    )
                    conn.send(content: resp, completion: .contentProcessed { [weak self] _ in
                        self?.releaseConnection(conn)
                        conn.cancel()
                    })
                }
                return
            }
            if buf.count >= Self.maxHTTPHeaderBytes || isComplete || (data == nil || data?.isEmpty == true) {
                self.releaseConnection(conn)
                conn.cancel()
                return
            }
            self.receiveHTTPHeaders(on: conn, buffer: buf)
        }
    }

    enum HTTPRoute: Equatable {
        case pad
        case phoneSDK
        case notFound
    }

    static func httpRoute(forPath path: String) -> HTTPRoute {
        if path == "/" || path == "/pad" || path.hasPrefix("/pad?") || path.hasPrefix("/?") { return .pad }
        if path == phoneSDKPath || path.hasPrefix(phoneSDKPath + "?") { return .phoneSDK }
        return .notFound
    }

    static func httpGETResponse(path: String, padHTML: () -> Data) -> Data {
        switch httpRoute(forPath: path) {
        case .pad:
            return httpResponse(status: "200 OK", contentType: "text/html; charset=utf-8", body: padHTML(), noStore: true)
        case .phoneSDK:
            if let body = phoneSDKScript() {
                return httpResponse(status: "200 OK", contentType: "application/javascript; charset=utf-8", body: body, noStore: true)
            }
            return httpResponse(status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("Not Found".utf8), noStore: false)
        case .notFound:
            return httpResponse(status: "404 Not Found", contentType: "text/plain; charset=utf-8", body: Data("Not Found".utf8), noStore: false)
        }
    }

    private static func httpResponse(status: String, contentType: String, body: Data, noStore: Bool) -> Data {
        let cache = noStore ? "Cache-Control: no-store\r\n" : ""
        let hdr = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\n\(cache)Connection: close\r\n\r\n"
        var full = Data(hdr.utf8)
        full.append(body)
        return full
    }

    private func handleIncomingWSData(_ data: Data, on conn: NWConnection) -> Bool {
        let key = ObjectIdentifier(conn)
        var overflowed = false
        var frames: [(UInt8, Data)] = []
        lock.lock()
        var state = wsBuffers[key] ?? WSConnectionBuffer()
        if state.totalBufferedBytes + data.count > Self.maxWSBufferBytes {
            overflowed = true
            wsBuffers.removeValue(forKey: key)
        } else {
            state.raw.append(data)
            let decoded = Self.decodeWSFrames(&state)
            frames = decoded.frames
            overflowed = decoded.failed
            if overflowed || (state.raw.isEmpty && state.fragmentOpcode == nil) {
                wsBuffers.removeValue(forKey: key)
            } else {
                wsBuffers[key] = state
            }
        }
        lock.unlock()
        if overflowed {
            releaseConnection(conn)
            conn.cancel()
            return false
        }
        for (opcode, payload) in frames {
            if opcode == 0x8 {
                releaseConnection(conn)
                let closeFrame = Self.encodeWSFrame(opcode: 0x8, payload: Data([0x03, 0xE8]))
                conn.send(content: closeFrame, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                    conn.cancel()
                })
                return false
            }
            if opcode == 0x9 { sendWSFrame(opcode: 0xA, payload: payload, to: conn); continue }
            if opcode == 0x1 && !payload.isEmpty {
                if !processJSONPacket(payload, from: .lan(conn)) { return false }
            }
        }
        return true
    }

    private func receiveWSLoop(on conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if let data = data, !data.isEmpty {
                if !self.handleIncomingWSData(data, on: conn) { return }
            }
            if error == nil && !isComplete {
                self.receiveWSLoop(on: conn)
            } else {
                self.releaseConnection(conn)
                conn.cancel()
            }
        }
    }

    static func decodeWSFrames(_ state: inout WSConnectionBuffer) -> (frames: [(UInt8, Data)], failed: Bool) {
        var out: [(UInt8, Data)] = []
        while state.raw.count >= 2 {
            let b0 = state.raw[state.raw.startIndex]
            let b1 = state.raw[state.raw.startIndex + 1]
            let fin = (b0 & 0x80) != 0
            let rsv = b0 & 0x70
            let opcode = b0 & 0x0F
            let masked = (b1 & 0x80) != 0
            // RFC 6455 §5.1 & §5.2: no extensions are negotiated (RSV must be 0) and client frames must be masked.
            guard rsv == 0, masked else { return (out, true) }
            var len = Int(b1 & 0x7F)
            var offset = 2
            if len == 126 {
                guard state.raw.count >= 4 else { break }
                len = (Int(state.raw[state.raw.startIndex + 2]) << 8) | Int(state.raw[state.raw.startIndex + 3])
                offset = 4
            } else if len == 127 {
                guard state.raw.count >= 10 else { break }
                var len64: UInt64 = 0
                for i in 0..<8 { len64 = (len64 << 8) | UInt64(state.raw[state.raw.startIndex + 2 + i]) }
                if len64 > UInt64(maxWSFrameBytes) { return (out, true) }
                len = Int(len64)
                offset = 10
            }
            let isControl = opcode >= 0x8
            if isControl {
                guard opcode == 0x8 || opcode == 0x9 || opcode == 0xA, fin, len <= 125 else {
                    return (out, true)
                }
            } else {
                guard opcode == 0x0 || opcode == 0x1 || opcode == 0x2 else {
                    return (out, true)
                }
                if len > maxWSFrameBytes { return (out, true) }
            }
            let maskLen = masked ? 4 : 0
            guard state.raw.count >= offset + maskLen + len else { break }
            var payload = Data(count: len)
            if masked {
                let m0 = state.raw[state.raw.startIndex + offset]
                let m1 = state.raw[state.raw.startIndex + offset + 1]
                let m2 = state.raw[state.raw.startIndex + offset + 2]
                let m3 = state.raw[state.raw.startIndex + offset + 3]
                let mask = [m0, m1, m2, m3]
                let pStart = state.raw.startIndex + offset + 4
                for i in 0..<len { payload[i] = state.raw[pStart + i] ^ mask[i & 3] }
            } else {
                payload = state.raw.subdata(in: (state.raw.startIndex + offset)..<(state.raw.startIndex + offset + len))
            }
            state.raw.removeFirst(offset + maskLen + len)

            if isControl {
                // RFC 6455 §5.4: control frames may be injected inside a fragmented message.
                out.append((opcode, payload))
            } else if opcode == 0x0 {
                guard let fragOp = state.fragmentOpcode else { return (out, true) }
                if state.fragmentPayload.count + payload.count > maxWSFrameBytes
                    || state.raw.count + state.fragmentPayload.count + payload.count > maxWSBufferBytes {
                    return (out, true)
                }
                state.fragmentPayload.append(payload)
                if fin {
                    out.append((fragOp, state.fragmentPayload))
                    state.fragmentOpcode = nil
                    state.fragmentPayload.removeAll(keepingCapacity: false)
                }
            } else {
                guard state.fragmentOpcode == nil else { return (out, true) }
                if fin {
                    out.append((opcode, payload))
                } else {
                    if state.raw.count + payload.count > maxWSBufferBytes { return (out, true) }
                    state.fragmentOpcode = opcode
                    state.fragmentPayload = payload
                }
            }
        }
        return (out, false)
    }

    /// One unmasked FIN frame with the 7-bit, 16-bit, or 64-bit length form (RFC 6455 §5.2).
    static func encodeWSFrame(opcode: UInt8, payload: Data) -> Data {
        var frame = Data(capacity: payload.count + 10)
        frame.append(0x80 | opcode)
        if payload.count < 126 {
            frame.append(UInt8(payload.count))
        } else if payload.count <= 0xFFFF {
            frame.append(126)
            frame.append(UInt8((payload.count >> 8) & 0xFF))
            frame.append(UInt8(payload.count & 0xFF))
        } else {
            frame.append(127)
            let length = UInt64(payload.count)
            for shift in stride(from: 56, through: 0, by: -8) {
                frame.append(UInt8((length >> UInt64(shift)) & 0xFF))
            }
        }
        frame.append(payload)
        return frame
    }

    private func sendWSFrame(opcode: UInt8, payload: Data, to conn: NWConnection) {
        conn.send(content: Self.encodeWSFrame(opcode: opcode, payload: payload), completion: .contentProcessed { _ in })
    }

    private func sendWSText(_ text: String, to conn: NWConnection) {
        sendWSFrame(opcode: 0x1, payload: Data(text.utf8), to: conn)
    }

    private func sendPeerText(_ text: String, to peer: CouchPadPeerChannel) {
        switch peer {
        case let .lan(conn):
            sendWSText(text, to: conn)
        case let .relay(backend, generation, sessionId):
            backend.sendToPhone(sessionId: sessionId, generation: generation, message: text)
        }
    }

    private func closePeer(
        _ peer: CouchPadPeerChannel,
        code: Int = 1000,
        reason: String = "closed",
        notifyRelay: Bool = true
    ) {
        switch peer {
        case let .lan(conn):
            conn.cancel()
        case let .relay(backend, generation, sessionId):
            if notifyRelay {
                backend.closePhone(sessionId: sessionId, generation: generation, code: code, reason: reason)
            }
        }
    }

    private func sendFullAndClose(_ peer: CouchPadPeerChannel) {
        releasePeerKey(peer.key)
        switch peer {
        case let .lan(conn):
            var out = Self.encodeWSFrame(opcode: 0x1, payload: Data("{\"t\":\"full\"}".utf8))
            // RFC 6455 close code 1013 ("Try Again Later").
            out.append(Self.encodeWSFrame(opcode: 0x8, payload: Data([0x03, 0xF5])))
            let q = queue
            conn.send(content: out, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { err in
                if err != nil { conn.cancel(); return }
                // Drain peer close/FIN briefly before cancelling so in-flight client frames don't trigger a TCP RST.
                conn.receive(minimumIncompleteLength: 1, maximumLength: 256) { _, _, _, _ in
                    conn.cancel()
                }
                q.asyncAfter(deadline: .now() + 0.25) {
                    conn.cancel()
                }
            })
        case let .relay(backend, generation, sessionId):
            backend.sendToPhone(sessionId: sessionId, generation: generation, message: "{\"t\":\"full\"}")
            backend.closePhone(sessionId: sessionId, generation: generation, code: 1013, reason: "full")
        }
    }

    @discardableResult
    private func processJSONPacket(_ data: Data, from peer: CouchPadPeerChannel) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = obj["t"] as? String else { return true }
        let peerKey = peer.key
        if kind == "bye" {
            releasePeerKey(peerKey)
            closePeer(peer, code: 1000, reason: "bye")
            return false
        }
        if kind == "ping" {
            let now = CFAbsoluteTimeGetCurrent()
            lock.lock()
            if let s = peerToSlot[peerKey] { slots[s].lastSeen = now }
            lock.unlock()
            sendPeerText("{\"t\":\"pong\"}", to: peer)
            return true
        }
        if kind == "m" {
            let now = CFAbsoluteTimeGetCurrent()
            let raw = String(data: data, encoding: .utf8)
            lock.lock()
            if let s = peerToSlot[peerKey] {
                slots[s].lastSeen = now
                if let raw = raw {
                    // Queued under the lock so messages and seat events reach the game in order.
                    if let box = _onCustomMessage { DispatchQueue.main.async { box.value(s, raw) } }
                    emitLocked(.message(slot: s, occupant: slotOccupants[s], raw: raw))
                }
            }
            lock.unlock()
            return true
        }
        let isHello = kind == "hi"
        guard isHello || kind == "s" else { return true }
        let name = (obj["n"] as? String) ?? "Phone"
        let token = obj["tok"] as? String
        if isHello {
            switch assignSlot(for: peer, name: name, token: token) {
            case .assigned:
                break
            case .full:
                sendFullAndClose(peer)
                return false
            case .unregistered:
                return false
            }
        }
        let now = CFAbsoluteTimeGetCurrent()
        let mx = (obj["mx"] as? Double) ?? 0
        let my = (obj["my"] as? Double) ?? 0
        let rx = (obj["rx"] as? Double) ?? 0
        let ry = (obj["ry"] as? Double) ?? 0
        let b = (obj["b"] as? Int) ?? 0

        lock.lock()
        guard let slotIdx = peerToSlot[peerKey] else {
            lock.unlock()
            return true
        }
        if isHello {
            slots[slotIdx].lastSeen = now
            lock.unlock()
            sendPeerText("{\"t\":\"ok\",\"slot\":\(slotIdx + 1)}", to: peer)
            return true
        }
        slots[slotIdx].name = name
        slots[slotIdx].mx = max(-1, min(1, mx))
        slots[slotIdx].my = max(-1, min(1, my))
        slots[slotIdx].rx = max(-1, min(1, rx))
        slots[slotIdx].ry = max(-1, min(1, ry))
        slots[slotIdx].buttonsMask = b
        slots[slotIdx].lastSeen = now
        lock.unlock()
        return true
    }

    public func sendHaptic(ms: Int, slot: Int? = nil) {
        lock.lock()
        if activeCount == 0 {
            lock.unlock()
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        let stale = evictStaleLocked(now: now)
        var targets: [CouchPadPeerChannel] = []
        for i in 0..<slotPeers.count {
            if let target = slot, i != target { continue }
            if slots[i].connected, let peer = slotPeers[i] { targets.append(peer) }
        }
        lock.unlock()
        for peer in stale { closePeer(peer) }
        guard !targets.isEmpty else { return }
        let jsonStr = "{\"t\":\"h\",\"ms\":\(ms)}"
        for peer in targets {
            sendPeerText(jsonStr, to: peer)
        }
    }

    public func activePads() -> [Int: CouchPadState] {
        lock.lock()
        if activeCount == 0 {
            lock.unlock()
            return [:]
        }
        let now = CFAbsoluteTimeGetCurrent()
        let stale = evictStaleLocked(now: now)
        var active: [Int: CouchPadState] = [:]
        if activeCount > 0 {
            for pad in slots where pad.connected {
                active[pad.slot] = pad
            }
        }
        lock.unlock()
        for peer in stale { closePeer(peer) }
        return active
    }

    private static func htmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
         .replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;")
         .replacingOccurrences(of: "\"", with: "&quot;")
    }

    // ---- Self-contained 16-bit broadcast mobile web controller served to QR-scanning phones ----
    static func renderMobilePadHTML(config: CouchPadConfig) -> String {
        let topHtml = config.topButtons.map {
            "<button class=\"mini\" data-bit=\"\($0.bit)\">\(htmlEscape($0.label))</button>"
        }.joined(separator: "\n    ")
        let dpadHtml = config.dpadButtons.map {
            "<button class=\"sb\" data-bit=\"\($0.bit)\">\(htmlEscape($0.label))</button>"
        }.joined(separator: "\n      ")
        let faceHtml = config.faceButtons.map {
            "<div class=\"btn \(htmlEscape($0.cssClass))\" data-bit=\"\($0.bit)\">\(htmlEscape($0.label))<small>\(htmlEscape($0.sublabel))</small></div>"
        }.joined(separator: "\n    ")
        return """
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover,interactive-widget=resizes-content">
<title>\(htmlEscape(config.pageTitle))</title>
<style>
  :root { --acc:#f5d365; --bg:#0c162b; --panel:#152546; --ink:#070d1c; --ice:#5ce1ff; }
  * { box-sizing:border-box; -webkit-user-select:none; user-select:none; -webkit-touch-callout:none; touch-action:none; }
  html,body { margin:0; padding:0; width:100%; height:100%; overflow:hidden; background:var(--bg); color:#fff; font-family:ui-monospace,SFMono-Regular,Menlo,monospace; }
  .bar { position:fixed; top:0; left:0; right:0; height:44px; padding:0 12px; display:flex; align-items:center; justify-content:space-between; background:var(--panel); border-bottom:2px solid var(--acc); z-index:10; }
  .badge { display:flex; align-items:center; gap:8px; font-weight:800; font-size:14px; letter-spacing:.06em; }
  .pill { padding:3px 9px; border-radius:4px; background:var(--acc); color:var(--ink); font-weight:900; font-size:13px; }
  .dot { width:9px; height:9px; border-radius:50%; background:#f0b429; box-shadow:0 0 8px #f0b429; }
  .dot.ok { background:#59e876; box-shadow:0 0 8px #59e876; }
  .dot.err { background:#f04444; box-shadow:0 0 8px #f04444; }
  .top-btns { display:flex; gap:8px; }
  .mini { height:28px; padding:0 10px; border-radius:4px; border:2px solid #2b4373; background:var(--ink); color:#d8ecfb; font:800 11px/1 ui-monospace,monospace; letter-spacing:.05em; }
  .mini.on { border-color:var(--acc); color:var(--acc); background:#1d3360; }
  .deck { position:fixed; top:44px; left:0; right:0; bottom:0; display:flex; align-items:center; justify-content:space-between; padding:12px 18px; background:radial-gradient(circle at 50% 45%,#172a52 0%,#091122 85%); }
  .stick-zone { position:relative; width:44vw; max-width:230px; height:44vw; max-height:230px; border-radius:50%; border:3px solid rgba(255,255,255,.22); background:rgba(7,13,28,.55); box-shadow:inset 0 0 24px rgba(0,0,0,.6); }
  .stick-ring { position:absolute; inset:16px; border-radius:50%; border:2px dashed var(--acc); opacity:.45; pointer-events:none; }
  .knob { position:absolute; width:68px; height:68px; margin:-34px 0 0 -34px; left:50%; top:50%; border-radius:50%; background:radial-gradient(circle at 35% 30%,#fff 0%,var(--acc) 35%,#7c5d10 100%); border:3px solid var(--ink); box-shadow:0 6px 14px rgba(0,0,0,.65); pointer-events:none; }
  .mid { display:flex; flex-direction:column; align-items:center; gap:8px; }
  .dpad-lbl { font-size:10px; color:#8ba6cf; letter-spacing:.08em; }
  .strat { display:grid; grid-template-columns:repeat(2,56px); gap:6px; }
  .sb { height:32px; border-radius:4px; border:2px solid #2a406d; background:rgba(7,13,28,.82); color:#dce8f5; font:800 10px/1 ui-monospace,monospace; }
  .sb.on { border-color:var(--acc); background:var(--acc); color:var(--ink); }
  .btns { position:relative; width:44vw; max-width:230px; height:44vw; max-height:230px; }
  .btn { position:absolute; border-radius:50%; border:3px solid var(--ink); display:flex; flex-direction:column; align-items:center; justify-content:center; font-weight:900; color:#fff; box-shadow:0 6px 0 rgba(7,13,28,.85), inset 0 3px 6px rgba(255,255,255,.32); }
  .btn small { font-size:9px; opacity:.88; letter-spacing:.05em; margin-top:2px; }
  .btn.on { transform:translateY(3px); box-shadow:0 2px 0 rgba(7,13,28,.9), 0 0 18px var(--acc); filter:brightness(1.22); }
  .b-bottom-right, .b-shoot { right:4px; top:38%; width:82px; height:82px; background:linear-gradient(180deg,#ef4b4b,#a61d24); font-size:16px; }
  .b-bottom-left, .b-pass { left:10px; bottom:4px; width:78px; height:78px; background:linear-gradient(180deg,#3b82f6,#1d4ed8); font-size:15px; }
  .b-top-left, .b-deke { left:2px; top:12%; width:64px; height:64px; background:linear-gradient(180deg,#f5d365,#b8860b); color:#070d1c; font-size:13px; }
  .b-top-right, .b-sprint { right:14px; top:0; width:62px; height:62px; background:linear-gradient(180deg,#38d977,#168a44); font-size:12px; }
  .flash { animation:fl .14s ease; }
  @keyframes fl { 0%{filter:brightness(1.5);} 100%{filter:brightness(1);} }
  @media (orientation:portrait) {
    .deck { flex-direction:column; justify-content:space-around; padding:10px; }
    .stick-zone,.btns { width:62vw; height:62vw; max-width:220px; max-height:220px; }
    .strat { grid-template-columns:repeat(4,62px); }
  }
</style>
</head>
<body>
<div class="bar" id="bar">
  <div class="badge"><span class="dot" id="dot"></span><span class="pill" id="slot">P?</span><span id="status">CONNECTING...</span></div>
  <div class="top-btns">
    \(topHtml)
  </div>
</div>
<div class="deck">
  <div class="stick-zone" id="stick"><div class="stick-ring"></div><div class="knob" id="knob"></div></div>
  <div class="mid">
    <div class="dpad-lbl">\(htmlEscape(config.dpadLabel))</div>
    <div class="strat">
      \(dpadHtml)
    </div>
  </div>
  <div class="btns">
    \(faceHtml)
  </div>
</div>
<script>
(() => {
  const COLS = ['#f5d365','#5ce1ff','#6ef57a','#ff7396'];
  const dot = document.getElementById('dot'), slotEl = document.getElementById('slot'), stEl = document.getElementById('status'), bar = document.getElementById('bar');
  const stick = document.getElementById('stick'), knob = document.getElementById('knob');
  let ws = null, seat = 0, mx = 0, my = 0, mask = 0, sPid = -1, sCx = 0, sCy = 0, sR = 72;
  let lastMx = NaN, lastMy = NaN, lastMask = -1, lastSentAt = 0;
  function sendState(force) {
    if (!seat || !ws || ws.readyState !== 1) return;
    const now = performance.now();
    if (!force && mx === lastMx && my === lastMy && mask === lastMask && (now - lastSentAt) < 1000) return;
    lastMx = mx; lastMy = my; lastMask = mask; lastSentAt = now;
    ws.send(JSON.stringify({ t: 's', mx, my, rx: 0, ry: 0, b: mask, n: 'Phone' }));
  }
  const activeBtns = new Map();
  function setBit(b, on) { if (on) mask |= (1 << b); else mask &= ~(1 << b); }
  function updMask() {
    let m = 0;
    activeBtns.forEach((b) => { m |= (1 << b); });
    mask = m;
    sendState(false);
  }
  document.querySelectorAll('[data-bit]').forEach((el) => {
    const bit = parseInt(el.getAttribute('data-bit'), 10);
    el.addEventListener('pointerdown', (e) => {
      e.preventDefault(); el.setPointerCapture(e.pointerId);
      activeBtns.set(e.pointerId, bit); el.classList.add('on'); updMask();
      if (navigator.vibrate) navigator.vibrate(10);
    });
    const up = (e) => { activeBtns.delete(e.pointerId); el.classList.remove('on'); updMask(); };
    el.addEventListener('pointerup', up);
    el.addEventListener('pointercancel', up);
  });
  stick.addEventListener('pointerdown', (e) => {
    e.preventDefault(); stick.setPointerCapture(e.pointerId);
    const r = stick.getBoundingClientRect();
    sPid = e.pointerId; sCx = r.left + r.width / 2; sCy = r.top + r.height / 2; sR = r.width * 0.38;
    moveStick(e.clientX, e.clientY);
  });
  function moveStick(cx, cy) {
    let dx = (cx - sCx) / sR, dy = (cy - sCy) / sR;
    const d = Math.hypot(dx, dy);
    if (d > 1) { dx /= d; dy /= d; }
    mx = Math.abs(dx) < 0.12 ? 0 : +dx.toFixed(3);
    my = Math.abs(dy) < 0.12 ? 0 : +dy.toFixed(3);
    knob.style.transform = `translate(${(dx * sR * 0.78).toFixed(1)}px,${(dy * sR * 0.78).toFixed(1)}px)`;
  }
  stick.addEventListener('pointermove', (e) => { if (e.pointerId === sPid) moveStick(e.clientX, e.clientY); });
  const endStick = (e) => { if (e.pointerId === sPid) { sPid = -1; mx = 0; my = 0; knob.style.transform = ''; sendState(false); } };
  stick.addEventListener('pointerup', endStick);
  stick.addEventListener('pointercancel', endStick);

  const TOKEN_KEY = 'couchkit_tok_v1';
  function randomHex() {
    const bytes = new Uint8Array(16);
    if (window.crypto && crypto.getRandomValues) crypto.getRandomValues(bytes);
    else for (let i = 0; i < bytes.length; i++) bytes[i] = Math.floor(Math.random() * 256);
    return Array.from(bytes, (b) => (b < 16 ? '0' : '') + b.toString(16)).join('');
  }
  function loadToken() {
    let t = '';
    try { t = localStorage.getItem(TOKEN_KEY) || ''; } catch (e) {}
    if (!t) { try { t = sessionStorage.getItem(TOKEN_KEY) || ''; } catch (e) {} }
    if (!/^[0-9a-zA-Z_-]{8,64}$/.test(t)) t = randomHex();
    try { localStorage.setItem(TOKEN_KEY, t); } catch (e) {}
    try { sessionStorage.setItem(TOKEN_KEY, t); } catch (e) {}
    return t;
  }
  const tok = loadToken();
  const connId = randomHex();
  let claimChannel = null;
  if (typeof BroadcastChannel === 'function') {
    try { claimChannel = new BroadcastChannel('couchkit_pad_claim_v1'); } catch (e) { claimChannel = null; }
  }
  let wasFull = false, retryMs = 1200, superseded = false, retryTimer = 0;
  function isHidden() { return typeof document !== 'undefined' && document.visibilityState === 'hidden'; }

  function connect() {
    clearTimeout(retryTimer); retryTimer = 0;
    if (superseded || isHidden()) return;
    if (claimChannel) { try { claimChannel.postMessage({ type: 'claim', tok, id: connId }); } catch (e) {} }
    const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
    const overrideUrl = typeof window.__CK_SOCKET_URL === 'string' ? window.__CK_SOCKET_URL.trim() : '';
    ws = new WebSocket(overrideUrl || `${proto}//${location.host}/ws`);
    const socket = ws;
    let gotFull = false;
    const hello = () => { if (ws === socket && socket.readyState === 1 && !seat) socket.send(JSON.stringify({ t: 'hi', n: 'Phone', tok })); };
    ws.onopen = hello;
    ws.onmessage = (ev) => {
      try {
        const msg = JSON.parse(ev.data);
        if (msg.t === 'ok' && msg.slot) {
          wasFull = false; retryMs = 1200;
          seat = msg.slot;
          dot.className = 'dot ok';
          const col = COLS[(msg.slot - 1) & 3];
          document.documentElement.style.setProperty('--acc', col);
          slotEl.textContent = 'P' + msg.slot;
          stEl.textContent = \(Self.jsStringLiteral(config.readyStatusText));
          lastMask = -1;
          sendState(true);
        } else if (msg.t === 'full') {
          gotFull = true; wasFull = true;
          dot.className = 'dot err'; stEl.textContent = 'LOBBY FULL (\(config.maxSeats)/\(config.maxSeats))';
        } else if (msg.t === 'h') {
          if (navigator.vibrate) navigator.vibrate(Math.min(45, msg.ms || 15));
          bar.classList.remove('flash'); void bar.offsetWidth; bar.classList.add('flash');
        }
      } catch (e) {}
    };
    ws.onclose = () => {
      if (ws !== socket) return;
      if (!gotFull) wasFull = false;
      seat = 0; slotEl.textContent = 'PAD'; dot.className = 'dot err';
      if (superseded || isHidden()) {
        stEl.textContent = superseded ? 'OPEN IN ANOTHER TAB' : 'RECONNECTING...';
        return;
      }
      stEl.textContent = wasFull ? 'LOBBY FULL (\(config.maxSeats)/\(config.maxSeats))' : 'RECONNECTING...';
      const delay = wasFull ? retryMs : 1200;
      if (wasFull) retryMs = Math.min(3000, Math.round(retryMs * 1.5));
      else retryMs = 1200;
      retryTimer = setTimeout(connect, delay);
    };
    ws.onerror = () => { try { socket.close(); } catch (e) {} };
  }
  if (claimChannel) {
    claimChannel.onmessage = (ev) => {
      const d = ev && ev.data;
      if (!d || d.type !== 'claim' || d.tok !== tok || d.id === connId) return;
      superseded = true;
      clearTimeout(retryTimer); retryTimer = 0;
      if (ws) { try { ws.close(); } catch (e) {} }
    };
  }
  function revive() {
    if (isHidden()) return;
    superseded = false;
    if (!ws || ws.readyState > 1) connect();
  }
  if (document.addEventListener) document.addEventListener('visibilitychange', revive);
  if (window.addEventListener) window.addEventListener('focus', revive);
  connect();
  setInterval(() => { sendState(false); }, 16);
})();
</script>
</body>
</html>
"""
    }
}
