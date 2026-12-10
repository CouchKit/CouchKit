import Foundation
import JavaScriptCore

/// Native JS functions on JavaScriptCore's C API rather than Objective-C blocks.
///
/// A block crosses into native code through NSInvocation and JSValue boxing, roughly 3x the cost of a C API
/// callback under tvOS's interpreter-only JSC, and a game's HUD makes hundreds of these calls a frame.
/// `CouchJSArgs` reproduces the block bridge's argument conversion exactly: numbers through `ToNumber`,
/// integers saturated and truncated toward zero (NaN is 0), booleans through `ToBoolean`, strings through
/// `ToString`, converted in argument order and abandoned at the first conversion that throws (the body
/// does not run). Missing arguments read as `undefined`.
/// Valid only inside the function body it is passed to (it borrows JavaScriptCore's argument buffer).
struct CouchJSArgs {
    let ctx: JSContextRef
    let count: Int
    let argv: UnsafePointer<JSValueRef?>?
    let exception: UnsafeMutablePointer<JSValueRef?>?

    @inline(__always) func raw(_ i: Int) -> JSValueRef {
        if i >= 0, i < count, let v = argv?[i] { return v }
        return JSValueMakeUndefined(ctx)
    }

    /// nil when the conversion threw; the exception is already set for the caller.
    @inline(__always) func double(_ i: Int) -> Double? {
        var exc: JSValueRef?
        let d = JSValueToNumber(ctx, raw(i), &exc)
        if let exc {
            exception?.pointee = exc
            return nil
        }
        return d
    }

    @inline(__always) func int(_ i: Int) -> Int? {
        guard let d = double(i) else { return nil }
        return Self.saturatingInt(d)
    }

    @inline(__always) func bool(_ i: Int) -> Bool? {
        JSValueToBoolean(ctx, raw(i))
    }

    func string(_ i: Int) -> String? {
        var exc: JSValueRef?
        guard let s = JSValueToStringCopy(ctx, raw(i), &exc) else {
            exception?.pointee = exc
            return nil
        }
        defer { JSStringRelease(s) }
        if let exc {
            exception?.pointee = exc
            return nil
        }
        return JSStringCopyCFString(kCFAllocatorDefault, s) as String
    }

    static func saturatingInt(_ d: Double) -> Int {
        if d.isNaN { return 0 }
        if d >= 9_223_372_036_854_775_808.0 { return .max }
        if d <= -9_223_372_036_854_775_808.0 { return .min }
        return Int(d)
    }
}

enum CouchFastFunction {
    private final class Body {
        let run: (CouchJSArgs) -> Void
        init(_ run: @escaping (CouchJSArgs) -> Void) { self.run = run }
    }

    private struct SharedClass: @unchecked Sendable {
        let className: UnsafePointer<CChar>
        let functionClass: JSClassRef
    }

    private static let shared: SharedClass = {
        let className = UnsafePointer(strdup("CouchFastFunction")!)
        var def = kJSClassDefinitionEmpty
        def.className = className
        def.callAsFunction = { ctx, fn, _, argc, argv, exception in
            guard let ctx, let fn, let p = JSObjectGetPrivate(fn) else { return JSValueMakeUndefined(ctx) }
            Unmanaged<Body>.fromOpaque(p).takeUnretainedValue()
                .run(CouchJSArgs(ctx: ctx, count: argc, argv: argv, exception: exception))
            return JSValueMakeUndefined(ctx)
        }
        // `new f()` on a block runs its body and then throws; keep that.
        def.callAsConstructor = { ctx, ctor, argc, argv, exception in
            guard let ctx, let ctor, let p = JSObjectGetPrivate(ctor) else { return nil }
            Unmanaged<Body>.fromOpaque(p).takeUnretainedValue()
                .run(CouchJSArgs(ctx: ctx, count: argc, argv: argv, exception: exception))
            if let exception, exception.pointee == nil { exception.pointee = constructorError(ctx) }
            return nil
        }
        def.finalize = { obj in
            if let p = JSObjectGetPrivate(obj) { Unmanaged<Body>.fromOpaque(p).release() }
        }
        return SharedClass(className: className, functionClass: JSClassCreate(&def))
    }()

    /// The block bridge's error: made natively so it records the `new` call site, then given the engine's
    /// own TypeError prototype (taken from an engine-thrown error) so a script that replaced the global
    /// `TypeError` cannot run code here or change what is thrown.
    private static func constructorError(_ ctx: JSContextRef) -> JSValueRef? {
        let messageText = JSStringCreateWithUTF8CString("Objective-C blocks called as constructors must return an object.")
        let source = JSStringCreateWithUTF8CString("null.f")
        defer { JSStringRelease(messageText); JSStringRelease(source) }
        var message: JSValueRef? = JSValueMakeString(ctx, messageText)
        guard let error = JSObjectMakeError(ctx, 1, &message, nil) else { return nil }
        var thrown: JSValueRef?
        _ = JSEvaluateScript(ctx, source, nil, nil, 0, &thrown)
        if let thrown, let object = JSValueToObject(ctx, thrown, nil) {
            JSObjectSetPrototype(ctx, error, JSObjectGetPrototype(ctx, object))
        }
        return error
    }

    /// Defines global `name` as a function returning undefined. Its prototype is `Function.prototype`, so
    /// `call`, `apply`, `bind` and `instanceof Function` behave as for any function. Reflection differs
    /// from a block: `Object.prototype.toString` gives `[object CouchFastFunction]` and `String(f)` names
    /// `CallbackObject`. Nothing in CouchKit's bridge reads either.
    static func define(_ jsCtx: JSContext, _ name: String, _ body: @escaping (CouchJSArgs) -> Void) {
        let ctx = jsCtx.jsGlobalContextRef
        let fn = JSObjectMake(ctx, shared.functionClass, Unmanaged.passRetained(Body(body)).toOpaque())
        if let functionPrototype = jsCtx.objectForKeyedSubscript("Function")?.objectForKeyedSubscript("prototype"),
           functionPrototype.isObject {
            JSObjectSetPrototype(ctx, fn, functionPrototype.jsValueRef)
        }
        jsCtx.setObject(JSValue(jsValueRef: fn, in: jsCtx), forKeyedSubscript: name as NSString)
    }
}
