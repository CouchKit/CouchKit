#if canImport(UIKit) && canImport(CanvasNative)
import UIKit
import JavaScriptCore
import CanvasNative
import CouchGLShim
import CouchKit
import QuartzCore
import IOSurface
#if canImport(Metal)
import Metal
#endif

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
        var p3Presenter: CouchP3Presenter?
        init(canvas: NSCCanvas) { self.canvas = canvas }
        var isP3Active: Bool { p3Presenter?.isActive == true }
        var hasP3Layer: Bool { p3Presenter?.hasLayer == true }

        func handleP3State(_ state: CouchGLP3State) {
            if state.active {
                let presenter = p3Presenter ?? {
                    let p = CouchP3Presenter(canvas: canvas)
                    p3Presenter = p
                    return p
                }()
                presenter.activate(state: state)
            } else {
                p3Presenter?.deactivate()
            }
        }

        func presentP3(glRef: JSObjectRef, preserveDrawingBuffer: Bool) -> Bool {
            guard let presenter = p3Presenter, presenter.isActive else { return false }
            return presenter.present(glRef: glRef, preserveDrawingBuffer: preserveDrawingBuffer)
        }

        func shutdown() {
            if let ref = gl?.jsValueRef { couch_gl_overlay_shutdown(ref) }
            p3Presenter?.deactivate()
            p3Presenter = nil
            gl = nil
        }
    }

    internal var isDisplayP3Active: Bool { teardownOwner.isP3Active }
    internal var hasDisplayP3Layer: Bool { teardownOwner.hasP3Layer }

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
        couch_gl_set_surface_config(glRef, config.depth, config.stencil, config.preserveDrawingBuffer)
        if !canvas.threadedWebGL {
            let ownerPtr = Unmanaged.passUnretained(teardownOwner).toOpaque()
            couch_gl_set_p3_callback(glRef, { user, statePtr in
                guard let user, let statePtr else { return }
                let owner = Unmanaged<TeardownOwner>.fromOpaque(user).takeUnretainedValue()
                owner.handleP3State(statePtr.pointee)
            }, ownerPtr)
        }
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
            if teardownOwner.isP3Active {
                if compositesHUD { couch_gl_overlay_poll(ref) }
                _ = teardownOwner.presentP3(glRef: ref, preserveDrawingBuffer: config.preserveDrawingBuffer)
                return
            }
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
        if teardownOwner.isP3Active {
            return teardownOwner.presentP3(glRef: ref, preserveDrawingBuffer: config.preserveDrawingBuffer) && composited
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

/// Lazily created Display P3 presenter layered directly inside `NSCCanvas` ONLY while
/// `gl.drawingBufferColorSpace === 'display-p3'`. Default `'srgb'` never instantiates this class.
///
/// On Apple TV hardware, GLES renders into an IOSurface-backed texture ring (`BGRA8`, tagged Display P3)
/// and Metal presents it via a `CAMetalLayer` with `colorspace = CGColorSpace.displayP3`. On tvOS Simulator
/// (where `EAGLContext.texImageIOSurface` is absent), a plain `CALayer` receives a Display-P3 `CGImage`
/// readback so simulator tests exercise the full lifecycle.
private final class CouchP3Presenter {
    private weak var canvas: NSCCanvas?
    private(set) var isActive = false
    private var width: Int = 0
    private var height: Int = 0
    private var slotCount: Int = 0
    private var fallbackLayer: CALayer?
    private var readbackScratch = Data()
    private var flipScratch = Data()
    private static let displayP3ColorSpace = CGColorSpace(name: CGColorSpace.displayP3)

#if canImport(Metal)
    private var device: MTLDevice?
    private var commandQueue: MTLCommandQueue?
    private var pipelineState: MTLRenderPipelineState?
    private var metalLayer: CAMetalLayer?
    private var slotTextures: [MTLTexture] = []
    private var slotCommandBuffers: [MTLCommandBuffer?] = []

    private static let metalShaderSource = """
    #include <metal_stdlib>
    using namespace metal;
    struct VOut { float4 pos [[position]]; float2 uv; };
    vertex VOut ckP3Vert(uint vid [[vertex_id]]) {
        float2 p = float2((vid << 1) & 2, vid & 2);
        VOut o;
        o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
        // GLES renders bottom-up (row 0 = bottom), Metal NDC is Y-up while Metal UV is Y-down,
        // so uv = p maps GLES top (row H-1, uv.y = 1) to Metal top (pos.y = +1).
        o.uv = p;
        return o;
    }
    fragment half4 ckP3Frag(VOut in [[stage_in]], texture2d<half> src [[texture(0)]]) {
        constexpr sampler s(filter::nearest, address::clamp_to_edge);
        return half4(src.sample(s, in.uv).rgb, 1.0h);
    }
    """
#endif

    init(canvas: NSCCanvas) {
        self.canvas = canvas
    }

    var hasLayer: Bool {
#if canImport(Metal)
        if metalLayer != nil { return true }
#endif
        return fallbackLayer != nil
    }

    func activate(state: CouchGLP3State) {
        deactivate()
        guard let canvas, state.width > 0, state.height > 0 else { return }
        width = Int(state.width)
        height = Int(state.height)
        slotCount = Int(state.slotCount)

#if canImport(Metal)
        if slotCount > 0, setupMetal(canvas: canvas, state: state) {
            isActive = true
            return
        }
#endif
        // Simulator (or Metal unavailable): plain CALayer showing Display-P3 CGImage frames.
        let layer = CALayer()
        layer.frame = canvas.bounds
        layer.isOpaque = true
        layer.contentsGravity = .resize
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.layer.addSublayer(layer)
        CATransaction.commit()
        fallbackLayer = layer
        isActive = true
    }

#if canImport(Metal)
    private func setupMetal(canvas: NSCCanvas, state: CouchGLP3State) -> Bool {
        guard let dev = device ?? MTLCreateSystemDefaultDevice(),
              let queue = commandQueue ?? dev.makeCommandQueue() else { return false }
        let pipeline: MTLRenderPipelineState
        if let existing = pipelineState {
            pipeline = existing
        } else {
            guard let lib = try? dev.makeLibrary(source: Self.metalShaderSource, options: nil),
                  let vfn = lib.makeFunction(name: "ckP3Vert"),
                  let ffn = lib.makeFunction(name: "ckP3Frag") else { return false }
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = vfn
            desc.fragmentFunction = ffn
            desc.colorAttachments[0].pixelFormat = .bgra8Unorm
            guard let created = try? dev.makeRenderPipelineState(descriptor: desc) else { return false }
            pipeline = created
            pipelineState = created
        }
        device = dev
        commandQueue = queue

        let texDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
        )
        texDesc.usage = .shaderRead
        texDesc.storageMode = .shared

        var textures: [MTLTexture] = []
        textures.reserveCapacity(slotCount)
        let surfaces = (state.ioSurfaces.0, state.ioSurfaces.1, state.ioSurfaces.2)
        let rawList: [UnsafeRawPointer?] = [surfaces.0, surfaces.1, surfaces.2]
        for i in 0..<min(slotCount, rawList.count) {
            guard let raw = rawList[i] else { return false }
            let surface = Unmanaged<IOSurfaceRef>.fromOpaque(raw).takeUnretainedValue()
            guard let tex = dev.makeTexture(descriptor: texDesc, iosurface: surface, plane: 0) else {
                return false
            }
            textures.append(tex)
        }
        guard textures.count == slotCount else { return false }

        let layer = CAMetalLayer()
        layer.device = dev
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = Self.displayP3ColorSpace
        layer.isOpaque = true
        layer.framebufferOnly = true
        layer.contentsGravity = .resize
        layer.drawableSize = CGSize(width: width, height: height)
        layer.frame = canvas.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.layer.addSublayer(layer)
        CATransaction.commit()

        metalLayer = layer
        slotTextures = textures
        slotCommandBuffers = Array(repeating: nil, count: slotCount)
        _ = pipeline
        return true
    }
#endif

    func present(glRef: JSObjectRef, preserveDrawingBuffer: Bool) -> Bool {
        guard isActive, let canvas else { return false }
        var slot: Int32 = 0
        guard couch_gl_p3_prepare_present(glRef, &slot) else { return false }

#if canImport(Metal)
        if let layer = metalLayer, let queue = commandQueue, let pipeline = pipelineState {
            let idx = Int(slot)
            guard idx >= 0, idx < slotTextures.count else { return false }
            if layer.frame != canvas.bounds {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.frame = canvas.bounds
                CATransaction.commit()
            }
            guard let drawable = layer.nextDrawable(),
                  let cmdBuf = queue.makeCommandBuffer() else { return false }
            let rpd = MTLRenderPassDescriptor()
            rpd.colorAttachments[0].texture = drawable.texture
            rpd.colorAttachments[0].loadAction = .dontCare
            rpd.colorAttachments[0].storeAction = .store
            guard let enc = cmdBuf.makeRenderCommandEncoder(descriptor: rpd) else { return false }
            enc.setRenderPipelineState(pipeline)
            enc.setFragmentTexture(slotTextures[idx], index: 0)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            enc.endEncoding()
            cmdBuf.present(drawable)
            slotCommandBuffers[idx] = cmdBuf
            cmdBuf.commit()
            if preserveDrawingBuffer {
                cmdBuf.waitUntilCompleted()
                slotCommandBuffers[idx] = nil
            } else if slotCount > 1 {
                let nextIdx = (idx + 1) % slotCount
                if let pending = slotCommandBuffers[nextIdx] {
                    if pending.status != .completed && pending.status != .error {
                        pending.waitUntilCompleted()
                    }
                    slotCommandBuffers[nextIdx] = nil
                }
                _ = couch_gl_p3_advance_slot(glRef, Int32(nextIdx))
            }
            return true
        }
#endif
        guard let layer = fallbackLayer, width > 0, height > 0 else { return false }
        let rowBytes = width * 4
        let needed = rowBytes * height
        if readbackScratch.count != needed { readbackScratch = Data(count: needed) }
        if flipScratch.count != needed { flipScratch = Data(count: needed) }
        var rw: Int32 = 0, rh: Int32 = 0
        let ok = readbackScratch.withUnsafeMutableBytes { buf -> Bool in
            guard let base = buf.baseAddress else { return false }
            return couch_gl_p3_read_pixels(glRef, base.assumingMemoryBound(to: UInt8.self), needed, &rw, &rh)
        }
        guard ok, Int(rw) == width, Int(rh) == height else { return false }
        readbackScratch.withUnsafeBytes { src in
            flipScratch.withUnsafeMutableBytes { dst in
                guard let s = src.baseAddress, let d = dst.baseAddress else { return }
                for y in 0..<height {
                    memcpy(d + y * rowBytes, s + (height - 1 - y) * rowBytes, rowBytes)
                }
            }
        }
        guard let provider = CGDataProvider(data: flipScratch as CFData),
              let cs = Self.displayP3ColorSpace,
              let cgImage = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                  space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ) else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if layer.frame != canvas.bounds { layer.frame = canvas.bounds }
        layer.contents = cgImage
        CATransaction.commit()
        return true
    }

    func deactivate() {
#if canImport(Metal)
        for i in 0..<slotCommandBuffers.count {
            if let cb = slotCommandBuffers[i], cb.status != .completed && cb.status != .error {
                cb.waitUntilCompleted()
            }
            slotCommandBuffers[i] = nil
        }
        slotCommandBuffers.removeAll()
        slotTextures.removeAll()
        if let layer = metalLayer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.removeFromSuperlayer()
            CATransaction.commit()
            metalLayer = nil
        }
#endif
        if let layer = fallbackLayer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.contents = nil
            layer.removeFromSuperlayer()
            CATransaction.commit()
            fallbackLayer = nil
        }
        readbackScratch = Data()
        flipScratch = Data()
        isActive = false
        width = 0
        height = 0
        slotCount = 0
    }
}
#endif
