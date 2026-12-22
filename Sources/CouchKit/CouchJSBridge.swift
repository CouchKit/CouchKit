import Foundation
import JavaScriptCore

/// Shared JSContext binding glue used by every CouchKit host (tvOS game view controller,
/// macOS preview, headless harness). Each helper wires one host-provided closure to a single
/// `__CK_*` global; the behavioural differences (UserDefaults vs iCloud vs an in-memory map,
/// bundle vs on-disk script loading, real loggers vs silent harnesses) stay in the caller.
public enum CouchJSBridge {
    /// Installs `__CK_LOG(msg)` — the shim's window.console.log sink.
    public static func installLog(into jsCtx: JSContext, _ log: @escaping (String) -> Void) {
        let logFn: @convention(block) (String) -> Void = log
        jsCtx.setObject(logFn, forKeyedSubscript: "__CK_LOG" as NSString)
    }

    /// Reports every uncaught exception in `jsCtx` to `onError`. With `showsOverlay`, the exception also covers the
    /// canvas with the developer error overlay once the shim is loaded.
    public static func installExceptionHandler(
        into jsCtx: JSContext,
        showsOverlay: Bool,
        shimName: String = "couchkit-shim.js",
        onError: @escaping (CouchScriptError) -> Void
    ) {
        jsCtx.exceptionHandler = { ctx, exception in
            let error = CouchScriptError(exception: exception, shimName: shimName)
            onError(error)
            if showsOverlay, let ctx { showScriptError(error, in: ctx) }
        }
    }

    /// Draws `error` on the developer error overlay. Does nothing before the shim is loaded.
    public static func showScriptError(_ error: CouchScriptError, in jsCtx: JSContext) {
        guard let show = jsCtx.objectForKeyedSubscript("__CK_SCRIPT_ERROR"), !show.isUndefined else { return }
        show.call(withArguments: [error.message, error.location?.description ?? ""])
    }

    /// Installs `__CK_NOW()` — the shim's monotonic-clock source for performance.now() and the frame scheduler.
    public static func installNow(into jsCtx: JSContext, _ now: @escaping () -> Double) {
        let nowFn: @convention(block) () -> Double = now
        jsCtx.setObject(nowFn, forKeyedSubscript: "__CK_NOW" as NSString)
    }

    /// Installs `__CK_STORAGE_GET/SET/REMOVE` — the shim's localStorage backend. `get` returns `nil`
    /// for an absent key; the shim treats that as "no entry" without allocating a default.
    public static func installStorage(
        into jsCtx: JSContext,
        get: @escaping (String) -> String?,
        set: @escaping (String, String) -> Void,
        remove: @escaping (String) -> Void
    ) {
        let getFn: @convention(block) (String) -> Any? = { key in get(key) }
        let setFn: @convention(block) (String, String) -> Void = set
        let removeFn: @convention(block) (String) -> Void = remove
        jsCtx.setObject(getFn, forKeyedSubscript: "__CK_STORAGE_GET" as NSString)
        jsCtx.setObject(setFn, forKeyedSubscript: "__CK_STORAGE_SET" as NSString)
        jsCtx.setObject(removeFn, forKeyedSubscript: "__CK_STORAGE_REMOVE" as NSString)
    }

    /// Installs `__CK_LOAD_TEXT(name)` — the shim's text-asset loader. Returns `nil` for a missing
    /// asset; the shim surfaces that as a rejected fetch rather than an empty string.
    public static func installLoadText(into jsCtx: JSContext, _ resolve: @escaping (String) -> String?) {
        let loadFn: @convention(block) (String) -> String? = resolve
        jsCtx.setObject(loadFn, forKeyedSubscript: "__CK_LOAD_TEXT" as NSString)
    }

    /// Installs `__CK_MAX_PADS()` — the shim's advertised pad-slot capacity.
    public static func installMaxPads(into jsCtx: JSContext, count: Int) {
        let padCount = count
        let maxPadsFn: @convention(block) () -> Int = { padCount }
        jsCtx.setObject(maxPadsFn, forKeyedSubscript: "__CK_MAX_PADS" as NSString)
    }

    /// Installs `__CK_PAD_URL()` — the phone-pad join URL exposed to the game for QR codes and deep links.
    public static func installPadURL(into jsCtx: JSContext, _ url: @escaping () -> String) {
        let padUrlFn: @convention(block) () -> String = url
        jsCtx.setObject(padUrlFn, forKeyedSubscript: "__CK_PAD_URL" as NSString)
    }

    /// Installs `__CK_PAD_SEND(slot, json)`, `__CK_PAD_SEND_TO(slot, json, occupant)` (sent only while that
    /// occupant holds the seat; returns whether it was) and `__CK_PAD_OCCUPANT(slot)` — the shim's
    /// `CouchKit.sendToPad` / `CouchKit.padOccupant` backend.
    public static func installPadSend(into jsCtx: JSContext, server: CouchPadServer) {
        let sendFn: @convention(block) (Int, String) -> Void = { [weak server] slot, json in
            server?.sendCustom(slot: slot, jsonPayload: json)
        }
        let sendToFn: @convention(block) (Int, String, Int) -> Bool = { [weak server] slot, json, occupant in
            server?.sendCustom(slot: slot, jsonPayload: json, occupant: occupant) ?? false
        }
        let occupantFn: @convention(block) (Int) -> Int = { [weak server] slot in
            server?.occupant(ofSlot: slot) ?? 0
        }
        jsCtx.setObject(sendFn, forKeyedSubscript: "__CK_PAD_SEND" as NSString)
        jsCtx.setObject(sendToFn, forKeyedSubscript: "__CK_PAD_SEND_TO" as NSString)
        jsCtx.setObject(occupantFn, forKeyedSubscript: "__CK_PAD_OCCUPANT" as NSString)
    }

    /// Installs `__CK_CONFIGURE(json)` and `__CK_GET_CONFIG()`, parsing untrusted JS config into
    /// `CouchPadTransport` at the Swift boundary. Pass `providesSecureContext` on live server hosts so
    /// `secureContext` reflects whether an active HTTPS/WSS backend is actually serving the pad.
    public static func installTransportConfig(
        into jsCtx: JSContext,
        get: @escaping () -> CouchPadTransport,
        set: @escaping (CouchPadTransport) -> Void,
        providesSecureContext: (() -> Bool)? = nil
    ) {
        let resolvedSecure: (CouchPadTransport) -> Bool = { transport in
            providesSecureContext?() ?? transport.providesSecureContext
        }
        let configureFn: @convention(block) (String) -> [String: Any] = { json in
            do {
                let parsed = try CouchPadTransport.parse(json: json)
                set(parsed)
                return ["ok": true, "config": parsed.toDictionary(activeSecureContext: resolvedSecure(parsed))]
            } catch {
                return ["ok": false, "error": error.localizedDescription]
            }
        }
        let getConfigFn: @convention(block) () -> [String: Any] = {
            let current = get()
            return current.toDictionary(activeSecureContext: resolvedSecure(current))
        }
        jsCtx.setObject(configureFn, forKeyedSubscript: "__CK_CONFIGURE" as NSString)
        jsCtx.setObject(getConfigFn, forKeyedSubscript: "__CK_GET_CONFIG" as NSString)
    }

    /// Installs `__CK_VALIDATE_LAYOUT(json, source)` which checks a `CouchPadLayoutSpec` JSON string against
    /// the active transport via `CouchPadLayoutValidator`, returning issues and the config used to validate them.
    public static func installLayoutValidator(
        into jsCtx: JSContext,
        transport: @escaping () -> CouchPadTransport,
        providesSecureContext: (() -> Bool)? = nil,
        onIssues: @escaping (String, [CouchPadLayoutIssue]) -> Void = { _, _ in }
    ) {
        let validateFn: @convention(block) (String, String) -> [String: Any] = { json, source in
            let current = transport()
            let secure = providesSecureContext?() ?? current.providesSecureContext
            let issues = CouchPadLayoutValidator.validate(
                layoutJSON: json,
                transport: current,
                activeSecureContext: secure
            )
            onIssues(source, issues)
            return [
                "config": current.toDictionary(activeSecureContext: secure),
                "issues": issues.map { $0.toDictionary() }
            ]
        }
        jsCtx.setObject(validateFn, forKeyedSubscript: "__CK_VALIDATE_LAYOUT" as NSString)
    }

    /// Evaluates the shim (when present), runs any host-provided `configureContext` hook after the shim is live,
    /// and then runs `evaluateScript`.
    public static func bootContext(
        _ jsCtx: JSContext,
        shimSource: String?,
        shimURL: URL?,
        configureContext: ((JSContext) -> Void)? = nil,
        evaluateScript: () -> Void
    ) {
        if let shimSource {
            if let shimURL {
                jsCtx.evaluateScript(shimSource, withSourceURL: shimURL)
            } else {
                jsCtx.evaluateScript(shimSource)
            }
        }
        configureContext?(jsCtx)
        evaluateScript()
    }

    /// Routes `server`'s seat events and custom messages to `__CK_DISPATCH` in the context `target` returns.
    /// `target` is asked per event so a host can swap contexts (live reload) without re-routing.
    public static func routePadEvents(from server: CouchPadServer, to target: @escaping () -> JSContext?) {
        server.onEvent = { event in
            guard let dispatch = target()?.objectForKeyedSubscript("__CK_DISPATCH"), !dispatch.isUndefined else { return }
            for shimEvent in shimEvents(for: event) {
                dispatch.call(withArguments: [shimEvent.name, shimEvent.payload])
            }
        }
    }

    /// The `padconnect` / `paddisconnect` / `padreplaced` / `padmessage` shim events for one server event.
    /// `padreplaced` precedes `padconnect` when a different phone than the seat's last occupant sits down.
    static func shimEvents(for event: CouchPadEvent) -> [(name: String, payload: [String: Any])] {
        func make(_ name: String, _ fields: [String: Any]) -> (name: String, payload: [String: Any]) {
            (name, fields.merging(["type": name]) { _, type in type })
        }
        switch event {
        case let .connect(slot, occupant, previousOccupant):
            let replaced = previousOccupant != 0 && previousOccupant != occupant
            let seat: [String: Any] = ["slot": slot, "occupant": occupant, "previousOccupant": previousOccupant]
            let connect = make("padconnect", seat.merging(["replaced": replaced]) { _, new in new })
            return replaced ? [make("padreplaced", seat), connect] : [connect]
        case let .disconnect(slot, occupant, reserved):
            return [make("paddisconnect", ["slot": slot, "occupant": occupant, "reserved": reserved])]
        case let .message(slot, occupant, raw):
            return [make("padmessage", ["slot": slot, "occupant": occupant, "raw": raw])]
        }
    }
}
