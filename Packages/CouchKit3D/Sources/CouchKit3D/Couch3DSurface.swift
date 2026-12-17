#if canImport(UIKit) && canImport(CanvasNative)
import UIKit
import JavaScriptCore
import CanvasNative
import CouchGLShim
import CouchKit

public struct Couch3DSurfaceConfig {
    public enum Version: Int {
        case webgl1 = 1
        case webgl2 = 2

        var contextType: String { self == .webgl2 ? "webgl2" : "webgl" }
    }

    public var version: Version
    /// Drawing-buffer pixels per point. 1.0 renders 1920x1080 on Apple TV (the 60fps split-screen sweet
    /// spot); use the screen's native scale for 4K.
    public var renderScale: CGFloat
    public var antialias: Bool
    public var depth: Bool
    public var stencil: Bool
    public var preserveDrawingBuffer: Bool
    /// Global the WebGL context is published as, in addition to `CouchKit.gl`.
    public var globalName: String
    public var assetResolver: CouchBinaryAssets.Resolver
    /// Draw the 2D canvas (HUD) into the WebGL frame instead of presenting it as its own CALayer. Each new
    /// CALayer IOSurface costs the render server about two vsyncs on A8, so a HUD that changes every frame
    /// halves the frame rate; composited, it costs one texture upload of the changed tiles and one draw.
    /// WebGL2 only (falls back to the layer otherwise). `COUCHKIT_HUD_GL=0` forces the layer for A/B runs.
    public var compositeHUD: Bool

    public init(
        version: Version = .webgl2,
        renderScale: CGFloat = 1.0,
        antialias: Bool = true,
        depth: Bool = true,
        stencil: Bool = false,
        preserveDrawingBuffer: Bool = false,
        globalName: String = "gl",
        assetResolver: @escaping CouchBinaryAssets.Resolver = CouchBinaryAssets.bundleResolver(),
        compositeHUD: Bool = false
    ) {
        self.version = version
        self.renderScale = renderScale
        self.antialias = antialias
        self.depth = depth
        self.stencil = stencil
        self.preserveDrawingBuffer = preserveDrawingBuffer
        self.globalName = globalName
        self.assetResolver = assetResolver
        self.compositeHUD = compositeHUD
    }
}

/// Hardware-accelerated WebGL surface (CanvasNative `NSCCanvas`) exposed to a CouchKit `JSContext`.
///
/// Layering inside `CouchGameViewController(config:audioBridge:surface:)`:
///   view
///   ├─ NSCCanvas (opaque WebGL, this surface)       ← `gl` / `CouchKit.gl`
///   └─ 2D canvas view (transparent Canvas2D)        ← HUD, `CouchKit.createLobby`, `drawQR`, text
/// The game clears its 2D canvas each frame (`ctx.clearRect`) and draws only HUD pixels; everything
/// else shows the 3D scene through.
@MainActor
public final class Couch3DSurface {
    public let config: Couch3DSurfaceConfig
    public let canvas = NSCCanvas(frame: .zero)
    public private(set) var activeVersion: Couch3DSurfaceConfig.Version?
    public private(set) var glObject: JSValue?
    private let teardownOwner: TeardownOwner
    private var nativeGL: JSValue? {
        get { teardownOwner.gl }
        set { teardownOwner.gl = newValue }
    }
    /// True once the HUD is composited into the GL frame (see `Couch3DSurfaceConfig.compositeHUD`).
    public private(set) var compositesHUD = false

    public init(config: Couch3DSurfaceConfig = Couch3DSurfaceConfig()) {
        self.config = config
        self.teardownOwner = TeardownOwner(canvas: canvas)
    }

    deinit {
        // The compositor's GL work belongs to the main thread, where its EAGL context is current; keep the
        // canvas (its context) and the wrapper alive until it has run.
        let owned = teardownOwner
        if Thread.isMainThread { owned.shutdown() } else { DispatchQueue.main.async { owned.shutdown() } }
    }

    private final class TeardownOwner: @unchecked Sendable {
        var gl: JSValue?
        let canvas: NSCCanvas
        init(canvas: NSCCanvas) { self.canvas = canvas }
        func shutdown() {
            if let ref = gl?.jsValueRef { couch_gl_overlay_shutdown(ref) }
            gl = nil
        }
    }

    public var isReady: Bool { glObject != nil }

    public func mount(in container: UIView) {
        canvas.frame = container.bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // NSCCanvas is focusable and overrides presses; keep it out of the focus / responder path so the
        // Siri Remote and gamepads keep reaching CouchGameViewController.
        canvas.isUserInteractionEnabled = false
        canvas.ignoreTouchEvents = true
        container.insertSubview(canvas, at: 0)

        let size = container.bounds.size
        let w = max(1, Int((size.width * config.renderScale).rounded()))
        let h = max(1, Int((size.height * config.renderScale).rounded()))
        // The drawing buffer defaults to 300x150 unless sized before the context is created.
        canvas.setSurfaceSize(w, h)
        for version in config.version == .webgl2 ? [.webgl2, .webgl1] : [Couch3DSurfaceConfig.Version.webgl1] {
            canvas.initContext(version.contextType, false, config.antialias, config.depth, false, 0, true,
                               config.preserveDrawingBuffer, config.stencil)
            if canvas.nativeContext != 0 {
                activeVersion = version
                break
            }
        }
        if activeVersion == nil {
            NSLog("[CouchKit3D] ERROR: CanvasNative failed to create a WebGL context")
        }
    }

    private static func methodNames(version: Int32) -> [String] {
        guard var cursor = couch_gl_method_names(version) else { return [] }
        var names: [String] = []
        while let name = cursor.pointee {
            names.append(String(cString: name))
            cursor += 1
        }
        return names
    }

    public func install(into jsCtx: JSContext) {
        if let previous = nativeGL?.jsValueRef { couch_gl_overlay_shutdown(previous) }
        CouchBinaryAssets.install(into: jsCtx, resolver: config.assetResolver)
        CouchMemory.install(into: jsCtx)
        CouchPose.install(into: jsCtx)
        guard let version = activeVersion,
              let state = UnsafeMutableRawPointer(bitPattern: Int(canvas.nativeContext)),
              let glRef = couch_gl_install(jsCtx.jsGlobalContextRef, state, Int32(version.rawValue), config.globalName),
              let nativeGL = JSValue(jsValueRef: glRef, in: jsCtx) else {
            jsCtx.evaluateScript("(this.CouchKit || (this.CouchKit = {})).gl = null;")
            return
        }
        var gl = nativeGL
        var batched = false
        if CouchGLBatch.isEnabled, let wrapped = CouchGLBatch.wrap(nativeGL, in: jsCtx, methodNames: Self.methodNames(version: Int32(version.rawValue))) {
            gl = wrapped
            batched = true
            if !config.globalName.isEmpty {
                jsCtx.setObject(gl, forKeyedSubscript: config.globalName as NSString)
            }
        }
        NSLog("[CouchKit3D] GL command batch %@", batched ? "on" : "off")
        glObject = gl
        self.nativeGL = nativeGL
        // A retained drawing buffer would accumulate HUD pixels, and a threaded context is not current on
        // this thread for the raw GLES calls; both keep the layer.
        if config.compositeHUD, !config.preserveDrawingBuffer, !canvas.threadedWebGL,
           ProcessInfo.processInfo.environment["COUCHKIT_HUD_GL"] != "0" {
            compositesHUD = couch_gl_overlay_prepare(glRef)
        }
        NSLog("[CouchKit3D] HUD composite %@", compositesHUD ? (Self.prefersZeroCopy ? "gl (zero-copy)" : "gl (texture upload)") : "layer")
        let attrs: [String: Any] = [
            "alpha": false, "antialias": config.antialias, "depth": config.depth, "stencil": config.stencil,
            "premultipliedAlpha": true, "preserveDrawingBuffer": config.preserveDrawingBuffer,
            "failIfMajorPerformanceCaveat": false, "powerPreference": "high-performance", "desynchronized": false,
        ]
        let w = Int(canvas.drawingBufferWidth), h = Int(canvas.drawingBufferHeight)
        jsCtx.evaluateScript(Self.attachScript)?.call(withArguments: [gl, w, h, version.rawValue, attrs])
    }

    public func present() {
        guard activeVersion != nil else { return }
        if let ref = nativeGL?.jsValueRef {
            couch_gl_flush(ref)
            if compositesHUD { couch_gl_overlay_poll(ref) }
        }
        _ = canvas.render()
    }

    public var compositesOverlay: Bool { compositesHUD }

    /// The composite samples the canvas IOSurface in place (zero-copy) and uploads only when that is unavailable;
    /// `COUCHKIT_HUD_GL_UPLOAD=texture` forces the upload path (A/B).
    private static let prefersZeroCopy = ProcessInfo.processInfo.environment["COUCHKIT_HUD_GL_UPLOAD"] != "texture"
    public var overlayAcceptsSurfaces: Bool {
        guard compositesHUD, Self.prefersZeroCopy, let ref = nativeGL?.jsValueRef else { return false }
        return couch_gl_overlay_surface_usable(ref)
    }

    @discardableResult
    public func present(overlay frame: CouchOverlayFrame) -> Bool {
        guard activeVersion != nil, let ref = nativeGL?.jsValueRef else { return false }
        let rects = frame.changed.map { CouchGLRect(x: Int32($0.x), y: Int32($0.y), width: Int32($0.width), height: Int32($0.height)) }
        let composited = rects.withUnsafeBufferPointer { buf -> Bool in
            var overlay = CouchGLOverlay(bytes: frame.bytes, width: Int32(frame.width), height: Int32(frame.height),
                                         rowBytes: frame.rowBytes, rects: buf.baseAddress, rectCount: buf.count,
                                         reallocate: frame.reallocate, draw: !frame.isBlank,
                                         target: Int32(frame.target), damagePixels: Int64(frame.damagePixels),
                                         damageTilePixels: Int64(frame.damageTilePixels),
                                         surface: frame.surface.map { UnsafeRawPointer(Unmanaged.passUnretained($0).toOpaque()) })
            return couch_gl_overlay_composite(ref, &overlay)
        }
        if !composited {
            couch_gl_flush(ref)
            couch_gl_overlay_poll(ref)  // a frame rejected before the composite polled still frees finished reads
        }
        // A frame that did not reach the screen leaves the HUD to the layer (and a full upload next time).
        return canvas.render() && composited
    }

    /// Publishes `CouchKit.gl`, a canvas-like `CouchKit.canvas3d` (also `gl.canvas`) and `getContextAttributes`.
    private static let attachScript = """
    (function (gl, width, height, version, attrs) {
      var g = globalThis;
      var listeners = Object.create(null);
      var canvas = {
        width: width, height: height, clientWidth: width, clientHeight: height, style: {},
        getContext: function (kind) {
          kind = String(kind);
          if (kind === 'webgl2') return version >= 2 ? gl : null;
          return (kind === 'webgl' || kind === 'experimental-webgl') ? gl : null;
        },
        getBoundingClientRect: function () { return { x: 0, y: 0, left: 0, top: 0, width: width, height: height, right: width, bottom: height }; },
        addEventListener: function (type, fn) {
          if (typeof fn !== 'function') return;
          var list = listeners[type] || (listeners[type] = []);
          if (list.indexOf(fn) === -1) list.push(fn);
        },
        removeEventListener: function (type, fn) {
          var list = listeners[type];
          if (!list) return;
          var i = list.indexOf(fn);
          if (i !== -1) list.splice(i, 1);
        },
        dispatchEvent: function (event) {
          if (!event || typeof event.type !== 'string') return true;
          var list = listeners[event.type];
          if (!list || list.length === 0) return !event.defaultPrevented;
          var copy = list.slice();
          for (var i = 0; i < copy.length; i++) copy[i].call(canvas, event);
          return !event.defaultPrevented;
        }
      };
      Object.defineProperty(gl, 'canvas', { value: canvas, enumerable: true });
      var proto = Object.getPrototypeOf(gl);
      if (proto && proto !== Object.prototype && !Object.prototype.hasOwnProperty.call(proto, 'canvas')) {
        Object.defineProperty(proto, 'canvas', { value: canvas, enumerable: true });
      }
      Object.defineProperty(gl, 'getContextAttributes', { value: function () { return gl.isContextLost() ? null : Object.assign({}, attrs); } });
      var ck = g.CouchKit || (g.CouchKit = {});
      ck.gl = gl;
      ck.canvas3d = canvas;
    })
    """
}

#if os(tvOS)
extension Couch3DSurface: CouchRenderSurface {}
#endif
#endif
