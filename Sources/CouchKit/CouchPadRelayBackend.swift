import Foundation

/// Live HTTPS/WSS transport backend connecting `CouchPadServer` to a `@couchkit/relay` Worker + Durable Object.
///
/// The TV creates a room via `POST <relay>/room`, authenticates over a single outbound WebSocket
/// (`wss://<relay>/r/<room>/tv`), serves fresh `/pad` HTML and `/couchkit-phone.js` on demand via
/// `relay:asset` frames, and multiplexes phone WebSocket sessions (`phone:open` / `phone:data` /
/// `phone:send` / `phone:close`) directly into `CouchPadServer`'s seat and occupant state machine.
public final class CouchPadRelayBackend: CouchPadTransportBackend, @unchecked Sendable {
    public static let protocolVersion = 1
    public static let minProtocolVersion = 1
    public static let maxProtocolVersion = 1

    private struct RoomCredentials: Sendable {
        let room: String
        let tvSecret: String
        let tvWsPath: String
        let phoneWsPath: String
        let joinPath: String
        let roomProtoCompatible: Bool
        let roomProtoMin: Int?
        let roomProtoMax: Int?
        var hadValidWelcome: Bool
    }

    private struct CallbackBox<T>: @unchecked Sendable {
        let value: T
    }

    public let config: CouchPadRelayConfig
    public let logTag: String

    private weak var server: CouchPadServer?
    private let injectedURLSession: URLSession?
    private var ownedURLSession: URLSession?
    private let initialReconnectDelay: TimeInterval
    private let maxReconnectDelay: TimeInterval
    private let queue: DispatchQueue
    private let lock = NSLock()

    private var _onError: CallbackBox<@Sendable (String) -> Void>?
    private var _onStateChange: CallbackBox<@Sendable () -> Void>?

    private var isRunning = false
    private var runGeneration: UInt64 = 0
    private var wsGeneration: UInt64 = 0
    private var roomInfo: RoomCredentials?
    private var consecutiveRoomReconnectFailures = 0
    private var reconnectAttempt = 0
    private var reconnectWorkItem: DispatchWorkItem?
    private var httpTask: URLSessionDataTask?
    private var wsTask: URLSessionWebSocketTask?

    private var _providesSecureContext = false
    private var _activeJoinURL = ""
    private var _activeRoomBasePath = ""
    private var _activePhoneSocketURL = ""
    private var _lastError: String?
    private var _lastErrorCode: String?
    private var _isTerminalError = false
    private var closedByTVSessionIds: Set<String> = []

    public var onError: (@Sendable (String) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onError?.value
        }
        set {
            lock.lock()
            _onError = newValue.map(CallbackBox.init)
            lock.unlock()
        }
    }

    var onStateChange: (@Sendable () -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onStateChange?.value
        }
        set {
            lock.lock()
            _onStateChange = newValue.map(CallbackBox.init)
            lock.unlock()
        }
    }

    public var providesSecureContext: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _providesSecureContext
    }

    public func joinURL() -> String {
        lock.lock()
        defer { lock.unlock() }
        return _providesSecureContext ? _activeJoinURL : ""
    }

    public var lastError: String? {
        lock.lock()
        defer { lock.unlock() }
        return _lastError
    }

    public var lastErrorCode: String? {
        lock.lock()
        defer { lock.unlock() }
        return _lastErrorCode
    }

    public var isTerminalError: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isTerminalError
    }

    public var roomCode: String? {
        lock.lock()
        defer { lock.unlock() }
        return roomInfo?.room
    }

    public convenience init(
        config: CouchPadRelayConfig = .official,
        server: CouchPadServer? = nil,
        urlSession: URLSession? = nil,
        logTag: String = "CouchPad",
        onError: (@Sendable (String) -> Void)? = nil
    ) {
        self.init(
            config: config,
            server: server,
            urlSession: urlSession,
            initialReconnectDelay: 0.5,
            maxReconnectDelay: 15.0,
            logTag: logTag,
            onError: onError
        )
    }

    init(
        config: CouchPadRelayConfig,
        server: CouchPadServer? = nil,
        urlSession: URLSession? = nil,
        initialReconnectDelay: TimeInterval = 0.5,
        maxReconnectDelay: TimeInterval = 15.0,
        logTag: String = "CouchPad",
        onError: (@Sendable (String) -> Void)? = nil
    ) {
        self.config = config
        self.server = server
        self.injectedURLSession = urlSession
        self.initialReconnectDelay = max(0.01, initialReconnectDelay)
        self.maxReconnectDelay = max(self.initialReconnectDelay, maxReconnectDelay)
        self.logTag = logTag
        self.queue = DispatchQueue(label: "io.github.couchkit.pad.relay")
        self._onError = onError.map(CallbackBox.init)
    }

    /// Internal test/local-dev initializer permitting `http://127.0.0.1`, `http://localhost`, or `http://[::1]`
    /// without weakening public `CouchPadRelayConfig` `https://` validation.
    convenience init(
        insecureLoopbackURL: URL,
        server: CouchPadServer? = nil,
        urlSession: URLSession? = nil,
        initialReconnectDelay: TimeInterval = 0.05,
        maxReconnectDelay: TimeInterval = 0.25,
        logTag: String = "CouchPad",
        onError: (@Sendable (String) -> Void)? = nil
    ) throws {
        let cfg = try CouchPadRelayConfig.insecureLoopbackForTesting(url: insecureLoopbackURL)
        self.init(
            config: cfg,
            server: server,
            urlSession: urlSession,
            initialReconnectDelay: initialReconnectDelay,
            maxReconnectDelay: maxReconnectDelay,
            logTag: logTag,
            onError: onError
        )
    }

    deinit {
        reconnectWorkItem?.cancel()
        httpTask?.cancel()
        wsTask?.cancel(with: .normalClosure, reason: nil)
        if let s = ownedURLSession {
            queue.async { s.invalidateAndCancel() }
        }
    }

    func attachServer(_ server: CouchPadServer?) {
        lock.lock()
        self.server = server
        lock.unlock()
    }

    public func start() {
        var gen: UInt64 = 0
        var staleSession: URLSession?
        lock.lock()
        if isRunning {
            lock.unlock()
            return
        }
        isRunning = true
        _isTerminalError = false
        _lastError = nil
        _lastErrorCode = nil
        _providesSecureContext = false
        _activeJoinURL = ""
        _activeRoomBasePath = ""
        _activePhoneSocketURL = ""
        roomInfo = nil
        reconnectAttempt = 0
        consecutiveRoomReconnectFailures = 0
        closedByTVSessionIds.removeAll()
        runGeneration &+= 1
        gen = runGeneration
        if injectedURLSession == nil {
            staleSession = ownedURLSession
            ownedURLSession = URLSession(configuration: .ephemeral)
        }
        lock.unlock()

        queue.async { [weak self] in
            staleSession?.invalidateAndCancel()
            self?.beginConnectAttempt(runGen: gen)
        }
    }

    public func stop() {
        var httpToCancel: URLSessionDataTask?
        var wsToCancel: URLSessionWebSocketTask?
        var sessionToInvalidate: URLSession?
        var workToCancel: DispatchWorkItem?
        var activeServer: CouchPadServer?
        var droppedWsGen: UInt64 = 0
        var hadActiveState = false

        lock.lock()
        hadActiveState = isRunning || _providesSecureContext || !_activeJoinURL.isEmpty
        isRunning = false
        runGeneration &+= 1
        droppedWsGen = wsGeneration
        wsGeneration &+= 1
        _providesSecureContext = false
        _activeJoinURL = ""
        _activeRoomBasePath = ""
        _activePhoneSocketURL = ""
        roomInfo = nil
        reconnectAttempt = 0
        consecutiveRoomReconnectFailures = 0
        closedByTVSessionIds.removeAll()
        workToCancel = reconnectWorkItem
        reconnectWorkItem = nil
        httpToCancel = httpTask
        httpTask = nil
        wsToCancel = wsTask
        wsTask = nil
        sessionToInvalidate = ownedURLSession
        ownedURLSession = nil
        activeServer = server
        lock.unlock()

        workToCancel?.cancel()
        httpToCancel?.cancel()
        wsToCancel?.cancel(with: .normalClosure, reason: nil)
        if let sessionToInvalidate {
            // Serialize invalidation on `queue` where all URLSession task creations occur so CFNetwork never sees
            // dataTask/webSocketTask called concurrently with invalidateAndCancel().
            queue.async {
                sessionToInvalidate.invalidateAndCancel()
            }
        }
        if droppedWsGen != 0 {
            activeServer?.releaseRelayPeers(for: self, generation: droppedWsGen)
        }
        if hadActiveState {
            notifyStateChanged(server: activeServer)
        }
    }

    // MARK: - Outbound Phone Multiplexing

    func sendToPhone(sessionId: String, generation: UInt64, message: String) {
        lock.lock()
        let allowed = isRunning
            && !_isTerminalError
            && _providesSecureContext
            && wsGeneration == generation
            && !closedByTVSessionIds.contains(sessionId)
        let task = allowed ? wsTask : nil
        lock.unlock()
        guard let task else { return }
        enqueueWSJSON([
            "t": "phone:send",
            "id": sessionId,
            "msg": message,
        ], on: task, expectedWSGen: generation)
    }

    func closePhone(sessionId: String, generation: UInt64, code: Int, reason: String) {
        lock.lock()
        let allowed = isRunning
            && !_isTerminalError
            && _providesSecureContext
            && wsGeneration == generation
            && !closedByTVSessionIds.contains(sessionId)
        let task: URLSessionWebSocketTask?
        if allowed {
            closedByTVSessionIds.insert(sessionId)
            task = wsTask
        } else {
            task = nil
        }
        lock.unlock()
        guard let task else { return }
        enqueueWSJSON([
            "t": "phone:close",
            "id": sessionId,
            "code": code,
            "reason": reason,
        ], on: task, expectedWSGen: generation)
    }

    // MARK: - Connection Lifecycle

    private func activeSessionLocked() -> URLSession? {
        injectedURLSession ?? ownedURLSession
    }

    private func beginConnectAttempt(runGen: UInt64) {
        lock.lock()
        guard isRunning, !_isTerminalError, runGeneration == runGen, let session = activeSessionLocked() else {
            lock.unlock()
            return
        }
        let existingRoom = roomInfo
        lock.unlock()

        if let creds = existingRoom {
            openWebSocket(credentials: creds, runGen: runGen, session: session)
        } else {
            createRoom(runGen: runGen, session: session)
        }
    }

    private func createRoom(runGen: UInt64, session: URLSession) {
        guard let roomURL = Self.roomCreationURL(baseURL: config.url) else {
            handleTerminalError(
                code: "invalid_relay_url",
                message: "Invalid relay URL '\(config.url.absoluteString)' for POST /room.",
                runGen: runGen
            )
            return
        }

        var request = URLRequest(url: roomURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        lock.lock()
        guard isRunning, !_isTerminalError, runGeneration == runGen, activeSessionLocked() === session else {
            lock.unlock()
            return
        }
        let task = session.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }
            self.queue.async {
                self.handleRoomCreationResponse(
                    data: data,
                    response: response,
                    error: error,
                    runGen: runGen
                )
            }
        }
        httpTask = task
        lock.unlock()
        task.resume()
    }

    private func handleRoomCreationResponse(
        data: Data?,
        response: URLResponse?,
        error: Error?,
        runGen: UInt64
    ) {
        lock.lock()
        guard isRunning, !_isTerminalError, runGeneration == runGen, let session = activeSessionLocked() else {
            lock.unlock()
            return
        }
        httpTask = nil
        lock.unlock()

        if let error {
            recordTransientError("Relay room creation failed: \(error.localizedDescription)", code: "network_error", runGen: runGen)
            scheduleReconnect(runGen: runGen)
            return
        }

        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0
        let jsonObj = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }

        if !(200..<300).contains(statusCode) {
            let rawCode = (jsonObj?["code"] as? String) ?? ""
            if rawCode == "protocol_mismatch" || statusCode == 426 {
                let protoObj = jsonObj?["proto"] as? [String: Any]
                let rMin = (jsonObj?["min"] as? Int) ?? (protoObj?["min"] as? Int)
                let rMax = (jsonObj?["max"] as? Int) ?? (protoObj?["max"] as? Int)
                handleTerminalError(
                    code: "protocol_mismatch",
                    message: Self.formatProtocolMismatchMessage(relayMin: rMin, relayMax: rMax),
                    runGen: runGen
                )
                return
            }
            if rawCode == "auth_failed" || statusCode == 401 || statusCode == 403 {
                handleTerminalError(
                    code: "auth_failed",
                    message: Self.formatLocalRelayError(code: "auth_failed", httpStatus: statusCode),
                    runGen: runGen
                )
                return
            }
            let normalizedCode = Self.recognizedErrorCode(rawCode) ?? "http_\(statusCode)"
            recordTransientError(
                Self.formatLocalRelayError(code: normalizedCode, httpStatus: statusCode),
                code: normalizedCode,
                runGen: runGen
            )
            scheduleReconnect(runGen: runGen)
            return
        }

        guard let obj = jsonObj else {
            recordTransientError("Relay POST /room returned non-JSON response.", code: "invalid_room_response", runGen: runGen)
            scheduleReconnect(runGen: runGen)
            return
        }

        if (obj["t"] as? String) == "error" || obj["code"] != nil {
            let rawCode = (obj["code"] as? String) ?? ""
            if rawCode == "protocol_mismatch" {
                let protoObj = obj["proto"] as? [String: Any]
                let rMin = (obj["min"] as? Int) ?? (protoObj?["min"] as? Int)
                let rMax = (obj["max"] as? Int) ?? (protoObj?["max"] as? Int)
                handleTerminalError(
                    code: "protocol_mismatch",
                    message: Self.formatProtocolMismatchMessage(relayMin: rMin, relayMax: rMax),
                    runGen: runGen
                )
                return
            }
            if rawCode == "auth_failed" || rawCode == "unauthorized" || rawCode == "forbidden" {
                handleTerminalError(
                    code: rawCode,
                    message: Self.formatLocalRelayError(code: rawCode, httpStatus: nil),
                    runGen: runGen
                )
                return
            }
        }

        guard let room = obj["room"] as? String, !room.isEmpty,
              let tvSecret = obj["tvSecret"] as? String, !tvSecret.isEmpty,
              let tvWsPath = obj["tvWsPath"] as? String, tvWsPath.hasPrefix("/") else {
            recordTransientError("Relay POST /room response missing room, tvSecret, or tvWsPath.", code: "invalid_room_response", runGen: runGen)
            scheduleReconnect(runGen: runGen)
            return
        }

        let phoneWsPath: String
        if let rawPhonePath = obj["phoneWsPath"] as? String, rawPhonePath.hasPrefix("/") {
            phoneWsPath = rawPhonePath
        } else {
            phoneWsPath = "/r/\(room)/ws"
        }

        let joinPath: String
        if let rawJoinPath = obj["joinPath"] as? String, rawJoinPath.hasPrefix("/") {
            joinPath = rawJoinPath
        } else {
            joinPath = "/r/\(room)/pad"
        }

        var roomProtoCompatible = true
        var rMin: Int?
        var rMax: Int?
        if let protoDict = obj["proto"] as? [String: Any],
           let minV = protoDict["min"] as? Int,
           let maxV = protoDict["max"] as? Int {
            rMin = minV
            rMax = maxV
            if maxV < Self.minProtocolVersion || minV > Self.maxProtocolVersion {
                roomProtoCompatible = false
            }
        }

        let creds = RoomCredentials(
            room: room,
            tvSecret: tvSecret,
            tvWsPath: tvWsPath,
            phoneWsPath: phoneWsPath,
            joinPath: joinPath,
            roomProtoCompatible: roomProtoCompatible,
            roomProtoMin: rMin,
            roomProtoMax: rMax,
            hadValidWelcome: false
        )

        lock.lock()
        guard isRunning, !_isTerminalError, runGeneration == runGen else {
            lock.unlock()
            return
        }
        roomInfo = creds
        consecutiveRoomReconnectFailures = 0
        lock.unlock()

        openWebSocket(credentials: creds, runGen: runGen, session: session)
    }

    private func openWebSocket(credentials: RoomCredentials, runGen: UInt64, session: URLSession) {
        guard let wsURL = Self.webSocketURL(originURL: config.url, wsPath: credentials.tvWsPath) else {
            handleTerminalError(
                code: "invalid_ws_url",
                message: "Invalid relay WebSocket path '\(credentials.tvWsPath)'.",
                runGen: runGen
            )
            return
        }

        let wsGen: UInt64
        let task: URLSessionWebSocketTask
        lock.lock()
        guard isRunning, !_isTerminalError, runGeneration == runGen, activeSessionLocked() === session else {
            lock.unlock()
            return
        }
        task = session.webSocketTask(with: wsURL)
        task.maximumMessageSize = 2 * 1024 * 1024
        wsGeneration &+= 1
        wsGen = wsGeneration
        wsTask = task
        _providesSecureContext = false
        _activeJoinURL = ""
        _activeRoomBasePath = ""
        _activePhoneSocketURL = ""
        closedByTVSessionIds.removeAll()
        lock.unlock()

        task.resume()
        receiveLoop(task: task, runGen: runGen, wsGen: wsGen, credentials: credentials)

        let hello: [String: Any] = [
            "t": "hello",
            "role": "tv",
            "proto": Self.protocolVersion,
            "min": Self.minProtocolVersion,
            "max": Self.maxProtocolVersion,
            "secret": credentials.tvSecret,
        ]
        enqueueWSJSON(hello, on: task, expectedWSGen: wsGen) { [weak self] sendError in
            guard let self = self, let sendError else { return }
            self.handleWebSocketDisconnect(
                runGen: runGen,
                wsGen: wsGen,
                error: sendError,
                credentials: credentials
            )
        }
    }

    private func receiveLoop(
        task: URLSessionWebSocketTask,
        runGen: UInt64,
        wsGen: UInt64,
        credentials: RoomCredentials
    ) {
        task.receive { [weak self] result in
            guard let self = self else { return }
            switch result {
            case let .success(message):
                let text: String?
                switch message {
                case let .string(str):
                    text = str
                case let .data(data):
                    text = String(data: data, encoding: .utf8)
                @unknown default:
                    text = nil
                }
                if let text {
                    self.handleIncomingText(
                        text,
                        task: task,
                        runGen: runGen,
                        wsGen: wsGen,
                        credentials: credentials
                    )
                }
                self.lock.lock()
                let keepReading = self.isRunning
                    && !self._isTerminalError
                    && self.runGeneration == runGen
                    && self.wsGeneration == wsGen
                    && self.wsTask === task
                self.lock.unlock()
                if keepReading {
                    self.receiveLoop(task: task, runGen: runGen, wsGen: wsGen, credentials: credentials)
                }

            case let .failure(error):
                self.handleWebSocketDisconnect(
                    runGen: runGen,
                    wsGen: wsGen,
                    error: error,
                    credentials: credentials
                )
            }
        }
    }

    private func handleIncomingText(
        _ text: String,
        task: URLSessionWebSocketTask,
        runGen: UInt64,
        wsGen: UInt64,
        credentials: RoomCredentials
    ) {
        lock.lock()
        let isCurrent = isRunning && !_isTerminalError && runGeneration == runGen && wsGeneration == wsGen && wsTask === task
        lock.unlock()
        guard isCurrent else { return }

        guard let data = text.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let kind = obj["t"] as? String else {
            return
        }

        switch kind {
        case "welcome":
            handleWelcome(obj, runGen: runGen, wsGen: wsGen, credentials: credentials)

        case "error":
            handleErrorFrame(obj, runGen: runGen, wsGen: wsGen, credentials: credentials)

        case "relay:asset":
            handleAssetRequest(obj, task: task, runGen: runGen, wsGen: wsGen)

        case "phone:open":
            handlePhoneOpen(obj, runGen: runGen, wsGen: wsGen)

        case "phone:data":
            handlePhoneData(obj, runGen: runGen, wsGen: wsGen)

        case "phone:close":
            handlePhoneClose(obj, runGen: runGen, wsGen: wsGen)

        case "ping":
            enqueueWSJSON(["t": "pong"], on: task, expectedWSGen: wsGen)

        default:
            break
        }
    }

    private func handleWelcome(
        _ obj: [String: Any],
        runGen: UInt64,
        wsGen: UInt64,
        credentials: RoomCredentials
    ) {
        guard let negotiatedProto = obj["proto"] as? Int,
              (Self.minProtocolVersion...Self.maxProtocolVersion).contains(negotiatedProto) else {
            let rMin = (obj["min"] as? Int) ?? credentials.roomProtoMin
            let rMax = (obj["max"] as? Int) ?? credentials.roomProtoMax
            handleTerminalError(
                code: "protocol_mismatch",
                message: Self.formatProtocolMismatchMessage(relayMin: rMin, relayMax: rMax),
                runGen: runGen
            )
            return
        }

        let room = (obj["room"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? credentials.room
        guard let resolvedJoin = Self.resolveJoinURL(
            welcomeJoinURL: obj["joinUrl"] as? String,
            baseURL: config.url,
            joinPath: credentials.joinPath,
            allowInsecureHTTP: config.isInsecureLoopback
        ) else {
            recordTransientError("Relay welcome contained an invalid joinUrl.", code: "invalid_welcome", runGen: runGen)
            dropCurrentWebSocketAndReconnect(runGen: runGen, wsGen: wsGen)
            return
        }

        let roomBasePath = Self.deriveRoomBasePath(room: room, joinURL: resolvedJoin, joinPath: credentials.joinPath)
        guard let phoneWS = Self.webSocketURL(originURL: resolvedJoin, wsPath: credentials.phoneWsPath) else {
            recordTransientError("Relay welcome could not derive phone WebSocket URL.", code: "invalid_welcome", runGen: runGen)
            dropCurrentWebSocketAndReconnect(runGen: runGen, wsGen: wsGen)
            return
        }

        let joinURLString = resolvedJoin.absoluteString
        let phoneWSString = phoneWS.absoluteString
        var activeServer: CouchPadServer?

        lock.lock()
        guard isRunning, !_isTerminalError, runGeneration == runGen, wsGeneration == wsGen else {
            lock.unlock()
            return
        }
        _providesSecureContext = true
        _activeJoinURL = joinURLString
        _activeRoomBasePath = roomBasePath
        _activePhoneSocketURL = phoneWSString
        _lastError = nil
        _lastErrorCode = nil
        reconnectAttempt = 0
        consecutiveRoomReconnectFailures = 0
        roomInfo?.hadValidWelcome = true
        activeServer = server
        lock.unlock()

        NSLog("[%@] Relay Phone Pad ready at %@", logTag, joinURLString)
        notifyStateChanged(server: activeServer)
    }

    private func handleErrorFrame(
        _ obj: [String: Any],
        runGen: UInt64,
        wsGen: UInt64,
        credentials: RoomCredentials
    ) {
        let code = Self.recognizedErrorCode(obj["code"] as? String) ?? "relay_error"

        if code == "protocol_mismatch" {
            let rMin = (obj["min"] as? Int) ?? credentials.roomProtoMin
            let rMax = (obj["max"] as? Int) ?? credentials.roomProtoMax
            handleTerminalError(
                code: code,
                message: Self.formatProtocolMismatchMessage(relayMin: rMin, relayMax: rMax),
                runGen: runGen
            )
            return
        }

        if code == "auth_failed" || code == "unauthorized" || code == "forbidden" {
            handleTerminalError(
                code: code,
                message: Self.formatLocalRelayError(code: code, httpStatus: nil),
                runGen: runGen
            )
            return
        }

        if code == "room_not_found" || code == "room_expired" {
            lock.lock()
            if runGeneration == runGen {
                roomInfo = nil
            }
            lock.unlock()
        }

        recordTransientError(Self.formatLocalRelayError(code: code, httpStatus: nil), code: code, runGen: runGen)
        dropCurrentWebSocketAndReconnect(runGen: runGen, wsGen: wsGen)
    }

    private func handleAssetRequest(
        _ obj: [String: Any],
        task: URLSessionWebSocketTask,
        runGen: UInt64,
        wsGen: UInt64
    ) {
        guard let reqId = obj["id"] as? String, !reqId.isEmpty,
              let reqPath = obj["path"] as? String else {
            return
        }

        var activeServer: CouchPadServer?
        var roomBasePath = ""
        var phoneSocketURL = ""
        var ready = false

        lock.lock()
        if isRunning && !_isTerminalError && _providesSecureContext && runGeneration == runGen && wsGeneration == wsGen {
            activeServer = server
            roomBasePath = _activeRoomBasePath
            phoneSocketURL = _activePhoneSocketURL
            ready = true
        }
        lock.unlock()

        guard ready else { return }

        let response: CouchPadRelayAssetResponse
        if let activeServer {
            response = activeServer.assetResponseForRelay(
                path: reqPath,
                roomBasePath: roomBasePath,
                socketURL: phoneSocketURL
            )
        } else {
            response = CouchPadRelayAssetResponse(
                status: 404,
                contentType: "text/plain; charset=utf-8",
                body: "Not Found"
            )
        }

        enqueueWSJSON([
            "t": "relay:asset",
            "id": reqId,
            "status": response.status,
            "contentType": response.contentType,
            "body": response.body,
        ], on: task, expectedWSGen: wsGen)
    }

    private func handlePhoneOpen(_ obj: [String: Any], runGen: UInt64, wsGen: UInt64) {
        guard let sessionId = obj["id"] as? String, !sessionId.isEmpty else { return }
        var activeServer: CouchPadServer?
        lock.lock()
        if isRunning && !_isTerminalError && _providesSecureContext && runGeneration == runGen && wsGeneration == wsGen {
            closedByTVSessionIds.remove(sessionId)
            activeServer = server
        }
        lock.unlock()
        activeServer?.handleRelayPhoneOpen(sessionId: sessionId, backend: self, generation: wsGen)
    }

    private func handlePhoneData(_ obj: [String: Any], runGen: UInt64, wsGen: UInt64) {
        guard let sessionId = obj["id"] as? String, !sessionId.isEmpty,
              let msg = obj["msg"] as? String else {
            return
        }
        var activeServer: CouchPadServer?
        var ignored = false
        lock.lock()
        if isRunning && !_isTerminalError && _providesSecureContext && runGeneration == runGen && wsGeneration == wsGen {
            if closedByTVSessionIds.contains(sessionId) {
                ignored = true
            } else {
                activeServer = server
            }
        } else {
            ignored = true
        }
        lock.unlock()
        guard !ignored, let activeServer else { return }

        if msg.utf8.count > CouchPadServer.maxWSFrameBytes {
            activeServer.handleRelayPhoneClose(sessionId: sessionId, backend: self, generation: wsGen)
            closePhone(sessionId: sessionId, generation: wsGen, code: 1009, reason: "message_too_big")
            return
        }
        activeServer.handleRelayPhoneData(sessionId: sessionId, message: msg, backend: self, generation: wsGen)
    }

    private func handlePhoneClose(_ obj: [String: Any], runGen: UInt64, wsGen: UInt64) {
        guard let sessionId = obj["id"] as? String, !sessionId.isEmpty else { return }
        var activeServer: CouchPadServer?
        lock.lock()
        if runGeneration == runGen && wsGeneration == wsGen {
            closedByTVSessionIds.remove(sessionId)
            activeServer = server
        }
        lock.unlock()
        activeServer?.handleRelayPhoneClose(sessionId: sessionId, backend: self, generation: wsGen)
    }

    private func handleWebSocketDisconnect(
        runGen: UInt64,
        wsGen: UInt64,
        error: Error?,
        credentials: RoomCredentials
    ) {
        lock.lock()
        guard isRunning, !_isTerminalError, runGeneration == runGen, wsGeneration == wsGen else {
            lock.unlock()
            return
        }
        let roomProtoCompatible = credentials.roomProtoCompatible
        let rMin = credentials.roomProtoMin
        let rMax = credentials.roomProtoMax
        lock.unlock()

        if !roomProtoCompatible {
            handleTerminalError(
                code: "protocol_mismatch",
                message: Self.formatProtocolMismatchMessage(relayMin: rMin, relayMax: rMax),
                runGen: runGen
            )
            return
        }

        if let error {
            recordTransientError("Relay WebSocket disconnected: \(error.localizedDescription)", code: "ws_disconnect", runGen: runGen)
        }
        dropCurrentWebSocketAndReconnect(runGen: runGen, wsGen: wsGen)
    }

    private func dropCurrentWebSocketAndReconnect(runGen: UInt64, wsGen: UInt64) {
        var wsToCancel: URLSessionWebSocketTask?
        var activeServer: CouchPadServer?
        var wasSecure = false

        lock.lock()
        guard isRunning, !_isTerminalError, runGeneration == runGen, wsGeneration == wsGen else {
            lock.unlock()
            return
        }
        wasSecure = _providesSecureContext
        wsGeneration &+= 1
        _providesSecureContext = false
        _activeJoinURL = ""
        _activeRoomBasePath = ""
        _activePhoneSocketURL = ""
        closedByTVSessionIds.removeAll()
        wsToCancel = wsTask
        wsTask = nil
        if roomInfo != nil {
            consecutiveRoomReconnectFailures += 1
            // If a previously welcomed room fails to reconnect repeatedly (e.g. DO TTL expired), allocate a fresh room.
            if consecutiveRoomReconnectFailures >= 3 {
                roomInfo = nil
                consecutiveRoomReconnectFailures = 0
            }
        }
        activeServer = server
        lock.unlock()

        wsToCancel?.cancel(with: .goingAway, reason: nil)
        activeServer?.releaseRelayPeers(for: self, generation: wsGen)
        if wasSecure {
            notifyStateChanged(server: activeServer)
        }
        scheduleReconnect(runGen: runGen)
    }

    private func scheduleReconnect(runGen: UInt64) {
        var delay: TimeInterval = 0
        var work: DispatchWorkItem?

        lock.lock()
        guard isRunning, !_isTerminalError, runGeneration == runGen else {
            lock.unlock()
            return
        }
        reconnectWorkItem?.cancel()
        let exp = pow(2.0, Double(min(reconnectAttempt, 10)))
        delay = min(maxReconnectDelay, initialReconnectDelay * exp)
        reconnectAttempt += 1
        guard activeSessionLocked() != nil else {
            lock.unlock()
            return
        }
        let item = DispatchWorkItem { [weak self] in
            self?.beginConnectAttempt(runGen: runGen)
        }
        reconnectWorkItem = item
        work = item
        lock.unlock()

        if let work {
            queue.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func recordTransientError(_ message: String, code: String, runGen: UInt64) {
        lock.lock()
        if isRunning && !_isTerminalError && runGeneration == runGen {
            _lastError = message
            _lastErrorCode = code
        }
        lock.unlock()
    }

    private func handleTerminalError(code: String, message: String, runGen: UInt64) {
        var httpToCancel: URLSessionDataTask?
        var wsToCancel: URLSessionWebSocketTask?
        var sessionToInvalidate: URLSession?
        var workToCancel: DispatchWorkItem?
        var errorCallback: (@Sendable (String) -> Void)?
        var activeServer: CouchPadServer?
        var droppedWsGen: UInt64 = 0

        lock.lock()
        guard isRunning, !_isTerminalError, runGeneration == runGen else {
            lock.unlock()
            return
        }
        _isTerminalError = true
        isRunning = false
        _providesSecureContext = false
        _activeJoinURL = ""
        _activeRoomBasePath = ""
        _activePhoneSocketURL = ""
        _lastError = message
        _lastErrorCode = code
        roomInfo = nil
        reconnectAttempt = 0
        consecutiveRoomReconnectFailures = 0
        closedByTVSessionIds.removeAll()
        droppedWsGen = wsGeneration
        wsGeneration &+= 1
        workToCancel = reconnectWorkItem
        reconnectWorkItem = nil
        httpToCancel = httpTask
        httpTask = nil
        wsToCancel = wsTask
        wsTask = nil
        sessionToInvalidate = ownedURLSession
        ownedURLSession = nil
        errorCallback = _onError?.value
        activeServer = server
        lock.unlock()

        workToCancel?.cancel()
        httpToCancel?.cancel()
        wsToCancel?.cancel(with: .normalClosure, reason: nil)
        if let sessionToInvalidate {
            queue.async {
                sessionToInvalidate.invalidateAndCancel()
            }
        }
        if droppedWsGen != 0 {
            activeServer?.releaseRelayPeers(for: self, generation: droppedWsGen)
        }

        NSLog("[%@] ERROR: Relay transport failed (%@): %@", logTag, code, message)
        errorCallback?(message)
        notifyStateChanged(server: activeServer)
    }

    private func notifyStateChanged(server: CouchPadServer?) {
        lock.lock()
        let cb = _onStateChange?.value
        lock.unlock()
        cb?()
        server?.notifyTransportBackendStateChanged()
    }

    private func enqueueWSJSON(
        _ object: [String: Any],
        on task: URLSessionWebSocketTask,
        expectedWSGen: UInt64,
        onSendError: (@Sendable (Error?) -> Void)? = nil
    ) {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]),
              let text = String(data: data, encoding: .utf8) else {
            return
        }
        queue.async { [weak self] in
            guard let self = self else { return }
            self.lock.lock()
            let stillActive = self.isRunning && !self._isTerminalError && self.wsGeneration == expectedWSGen && self.wsTask === task
            self.lock.unlock()
            guard stillActive else { return }
            task.send(.string(text)) { err in
                onSendError?(err)
            }
        }
    }

    // MARK: - Pure URL & Protocol Formatting Helpers

    static func roomCreationURL(baseURL: URL) -> URL? {
        guard var comp = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else { return nil }
        var basePath = comp.path
        while basePath.hasSuffix("/") {
            basePath.removeLast()
        }
        comp.path = basePath + "/room"
        comp.query = nil
        comp.fragment = nil
        return comp.url
    }

    static func webSocketURL(originURL: URL, wsPath: String) -> URL? {
        guard wsPath.hasPrefix("/"),
              var comp = URLComponents(url: originURL, resolvingAgainstBaseURL: false),
              let scheme = comp.scheme?.lowercased() else {
            return nil
        }
        switch scheme {
        case "https", "wss":
            comp.scheme = "wss"
        case "http", "ws":
            comp.scheme = "ws"
        default:
            return nil
        }
        if let qIdx = wsPath.firstIndex(of: "?") {
            comp.path = String(wsPath[..<qIdx])
            comp.percentEncodedQuery = String(wsPath[wsPath.index(after: qIdx)...])
        } else {
            comp.path = wsPath
            comp.query = nil
        }
        comp.fragment = nil
        return comp.url
    }

    static func resolveJoinURL(
        welcomeJoinURL: String?,
        baseURL: URL,
        joinPath: String,
        allowInsecureHTTP: Bool
    ) -> URL? {
        if let raw = welcomeJoinURL?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            guard let parsed = URL(string: raw),
                  let comp = URLComponents(url: parsed, resolvingAgainstBaseURL: false),
                  let scheme = comp.scheme?.lowercased(),
                  let host = comp.host?.lowercased(), !host.isEmpty,
                  comp.user == nil,
                  comp.password == nil,
                  comp.fragment == nil,
                  scheme == "https" || (allowInsecureHTTP && scheme == "http") else {
                return nil
            }
            if !allowInsecureHTTP {
                guard let baseComp = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
                      let baseScheme = baseComp.scheme?.lowercased(),
                      let baseHost = baseComp.host?.lowercased() else {
                    return nil
                }
                let effectivePort = comp.port ?? (scheme == "https" ? 443 : 80)
                let baseEffectivePort = baseComp.port ?? (baseScheme == "https" ? 443 : 80)
                guard scheme == baseScheme, host == baseHost, effectivePort == baseEffectivePort else {
                    return nil
                }
            }
            return parsed
        }
        guard joinPath.hasPrefix("/"),
              var comp = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              let scheme = comp.scheme?.lowercased(),
              scheme == "https" || (allowInsecureHTTP && scheme == "http") else {
            return nil
        }
        comp.path = joinPath
        comp.query = nil
        comp.fragment = nil
        return comp.url
    }

    static func deriveRoomBasePath(room: String, joinURL: URL, joinPath: String) -> String {
        for candidate in [joinURL.path, joinPath] {
            if candidate.hasSuffix("/pad"), candidate.count > "/pad".count {
                return String(candidate.dropLast("/pad".count))
            }
        }
        return "/r/\(room)"
    }

    static func recognizedErrorCode(_ raw: String?) -> String? {
        guard let raw else { return nil }
        switch raw {
        case "protocol_mismatch",
             "auth_failed",
             "unauthorized",
             "forbidden",
             "bad_request",
             "room_expired",
             "room_not_found",
             "rate_limited",
             "room_unavailable",
             "tv_offline",
             "room_full":
            return raw
        default:
            return nil
        }
    }

    static func formatLocalRelayError(code: String, httpStatus: Int?) -> String {
        switch code {
        case "auth_failed", "unauthorized", "forbidden":
            if let status = httpStatus {
                return "Relay authentication failed (\(code), HTTP \(status))."
            }
            return "Relay authentication failed (\(code))."
        case "room_expired", "room_not_found":
            return "Relay room expired or was not found (\(code))."
        case "rate_limited":
            return "Relay rate limit exceeded (\(code))."
        case "bad_request":
            return "Relay rejected request (\(code))."
        case "room_unavailable":
            return "Relay could not allocate a room (\(code))."
        default:
            if let status = httpStatus {
                return "Relay POST /room failed with HTTP \(status)."
            }
            return "Relay transport error (\(code))."
        }
    }

    static func formatProtocolMismatchMessage(relayMin: Int?, relayMax: Int?) -> String {
        var rangeNote = ""
        if let rMin = relayMin, let rMax = relayMax, rMin >= 1, rMax >= rMin, rMax <= 10_000 {
            rangeNote = " (relay supports v\(rMin)..v\(rMax), TV supports v\(minProtocolVersion)..v\(maxProtocolVersion))"
        }
        return "Protocol version mismatch between CouchKit TV (proto \(protocolVersion)) and relay\(rangeNote) — update your relay (@couchkit/relay) and CouchKit to compatible versions."
    }
}
