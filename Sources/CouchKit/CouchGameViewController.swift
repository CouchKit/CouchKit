#if os(tvOS)
import UIKit
import GameController
import JavaScriptCore
import Metal
import QuartzCore

private final class MetalCanvasHostView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }
}

@MainActor
private final class DisplayLinkProxy: NSObject {
    weak var target: CouchGameViewController?
    init(target: CouchGameViewController) { self.target = target }
    @objc func onFrame() { target?.onFrame() }
}

public protocol CouchAudioBridge: AnyObject {
    func install(into jsCtx: JSContext)
    func pauseForBackground()
    func resumeFromBackground()
}

/// A render layer mounted *beneath* the 2D canvas (e.g. CouchKit3D's WebGL surface). When a surface is
/// present the 2D canvas view becomes transparent, so anything the game draws with Canvas2D (HUDs,
/// lobbies, QR codes, text) composites on top of it.
@MainActor
public protocol CouchRenderSurface: AnyObject {
    /// Called from `viewDidLoad` before the 2D canvas view is added to `container`.
    func mount(in container: UIView)
    /// Called after the CouchKit shim is evaluated and before the game script runs.
    func install(into jsCtx: JSContext)
    /// Called once per frame after `__CK_TICK`, before the 2D canvas is presented.
    func present()
    /// True when the surface draws the 2D canvas into its own frame (`present(overlay:)`) instead of CouchKit
    /// presenting it as a separate layer. Read once per frame.
    var compositesOverlay: Bool { get }
    /// True when `present(overlay:)` can sample the canvas's IOSurface in place (`CouchOverlayFrame.surface`).
    var overlayAcceptsSurfaces: Bool { get }
    /// Called instead of `present()` when `compositesOverlay` is true and a main canvas exists. Presents the
    /// frame either way; returns false when the canvas was not drawn into it, so CouchKit shows it as a layer.
    @discardableResult
    func present(overlay: CouchOverlayFrame) -> Bool
}

public extension CouchRenderSurface {
    var compositesOverlay: Bool { false }
    var overlayAcceptsSurfaces: Bool { false }
    @discardableResult
    func present(overlay: CouchOverlayFrame) -> Bool { present(); return false }
}

public struct CouchCanvasConfig: Sendable {
    public var scriptResource: String
    public var shimResource: String
    public var logTag: String
    public var backgroundColor: UIColor
    public var localStoragePrefix: String
    public var cloudStoragePrefix: String
    public var useCloudStorage: Bool
    public var useGameCenter: Bool
    public var pixelated: Bool
    public var preferredFramesPerSecond: Int
    public var padConfig: CouchPadConfig
    public var hapticPresets: [String: [CouchInputManager.HapticStep]]
    public var remoteHapticDurationMs: [String: Int]
    public var microNavTuning: CouchMicroNavTuning
    /// Prefer Metal for Canvas2D. Use .disabled to force CPU rendering.
    public var metalCanvas: CouchMetalCanvasConfig
    /// Covers the game with the message, file and line of an uncaught script exception. Works in Release builds.
    /// Turn it on while you develop and off in the build you ship.
    public var showsScriptErrors: Bool

    public init(
        scriptResource: String = "game-tvos",
        shimResource: String = "couchkit-shim",
        logTag: String = "CouchCanvas",
        backgroundColor: UIColor = UIColor(red: 5.0 / 255.0, green: 7.0 / 255.0, blue: 13.0 / 255.0, alpha: 1.0),
        localStoragePrefix: String = "tv_",
        cloudStoragePrefix: String = "icloud_",
        useCloudStorage: Bool = false,
        useGameCenter: Bool = false,
        pixelated: Bool = true,
        preferredFramesPerSecond: Int = 60,
        padConfig: CouchPadConfig = .default,
        hapticPresets: [String: [CouchInputManager.HapticStep]] = [:],
        remoteHapticDurationMs: [String: Int] = [:],
        microNavTuning: CouchMicroNavTuning = .default,
        metalCanvas: CouchMetalCanvasConfig = .enabledDefault,
        showsScriptErrors: Bool = false
    ) {
        self.scriptResource = scriptResource
        self.shimResource = shimResource
        self.logTag = logTag
        self.backgroundColor = backgroundColor
        self.localStoragePrefix = localStoragePrefix
        self.cloudStoragePrefix = cloudStoragePrefix
        self.useCloudStorage = useCloudStorage
        self.useGameCenter = useGameCenter
        self.pixelated = pixelated
        self.preferredFramesPerSecond = preferredFramesPerSecond
        self.padConfig = padConfig
        self.hapticPresets = hapticPresets
        self.remoteHapticDurationMs = remoteHapticDurationMs
        self.microNavTuning = microNavTuning
        self.metalCanvas = metalCanvas
        self.showsScriptErrors = showsScriptErrors
    }

    public static let `default` = CouchCanvasConfig()
}

public final class CouchGameViewController: GCEventViewController {
    private final class SessionTeardown: @unchecked Sendable {
        var displayLink: CADisplayLink?
        private(set) var isStopped = false
        let audioBridge: CouchAudioBridge?
        let remoteServer: CouchPadServer

        init(audioBridge: CouchAudioBridge?, remoteServer: CouchPadServer) {
            self.audioBridge = audioBridge
            self.remoteServer = remoteServer
        }

        @MainActor
        func stopOnMain(stopServer: Bool = true) {
            isStopped = true
            UIApplication.shared.isIdleTimerDisabled = false
            displayLink?.invalidate()
            displayLink = nil
            audioBridge?.pauseForBackground()
            if stopServer {
                remoteServer.stop()
            }
        }

        func stopFromDeinit() {
            remoteServer.stop()
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self.stopOnMain(stopServer: false)
                }
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self.stopOnMain(stopServer: false)
                    }
                }
            }
        }
    }

    private let config: CouchCanvasConfig
    private let scriptBundle: Bundle
    private let canvasView = UIView()
    private var metalHostView: MetalCanvasHostView?
    private var metalClearColor: MTLClearColor = MTLClearColorMake(0, 0, 0, 1)
    private let jsCtx = JSContext()!
    private let canvasEngine = CouchCanvasEngine()
    private let audioBridge: CouchAudioBridge?
    private let surface: CouchRenderSurface?
    private let configureContext: ((JSContext) -> Void)?
    private let inputManager: CouchInputManager
    private let remoteServer: CouchPadServer
    private let teardown: SessionTeardown
    private var gameCenterBridge: CouchGameCenterBridge?
    private var displayLink: CADisplayLink? {
        get { teardown.displayLink }
        set { teardown.displayLink = newValue }
    }
    private var tickFn: JSValue?
    private let startTime = CACurrentMediaTime()
    private var perfFrames = 0
    private var perfWindowStart = CACurrentMediaTime()
    private var perfTickSumMs = 0.0
    private var perfTickMaxMs = 0.0
    private var perfPresentSumMs = 0.0
    private var perfLastFps = 0.0
    private var perfLastAvgTickMs = 0.0
    private var perfLastMaxTickMs = 0.0
    private var perfLastAvgPresentMs = 0.0
    private var perfLastAvgRasterMs = 0.0
    private var perfLastAvgSurfaceWaitMs = 0.0
    private var perfHitches = 0
    private var preferredFramesPerSecond: Int
    private var menuPressFilter = CouchTVMenuPressFilter()

    /// - Parameter scriptBundle: Bundle holding `config.scriptResource` and `CouchKit.loadText` files.
    ///   Pass `.module` when a SwiftPM target owns the game script. `loadText` falls back to `.main`.
    /// - Parameter configureContext: Optional hook called on the game's `JSContext` after the CouchKit shim
    ///   and any render surface are installed, and before the game script is evaluated.
    public init(
        config: CouchCanvasConfig = .default,
        audioBridge: CouchAudioBridge? = nil,
        surface: CouchRenderSurface? = nil,
        scriptBundle: Bundle = .main,
        configureContext: ((JSContext) -> Void)? = nil
    ) {
        self.config = config
        self.scriptBundle = scriptBundle
        self.preferredFramesPerSecond = CouchFrameRate.configured(config.preferredFramesPerSecond, displayMaximum: UIScreen.main.maximumFramesPerSecond).linkValue
        self.audioBridge = audioBridge
        self.surface = surface
        self.configureContext = configureContext
        let server = CouchPadServer(config: config.padConfig)
        self.remoteServer = server
        self.teardown = SessionTeardown(audioBridge: audioBridge, remoteServer: server)
        self.inputManager = CouchInputManager(maxPadSlots: server.maxSeats)
        self.canvasEngine.frameTimingEnabled = true
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        controllerUserInteractionEnabled = false
        UIApplication.shared.isIdleTimerDisabled = true
        #if DEBUG
        NSLog("[%@] WARNING: Debug (-Onone) build — use Release (-O) for 60fps tvOS testing", config.logTag)
        #endif

        let bg = config.backgroundColor
        view.backgroundColor = bg

        surface?.mount(in: view)
        canvasView.frame = view.bounds
        canvasView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if surface != nil {
            canvasView.backgroundColor = .clear
            canvasView.isOpaque = false
            canvasView.layer.isOpaque = false
        } else {
            canvasView.backgroundColor = bg
        }
        let filter: CALayerContentsFilter = config.pixelated ? .nearest : .linear
        canvasView.layer.magnificationFilter = filter
        canvasView.layer.minificationFilter = filter
        canvasView.layer.contentsGravity = .resizeAspect
        view.addSubview(canvasView)

        inputManager.customHapticPresets = config.hapticPresets
        inputManager.microNavTuning = config.microNavTuning
        inputManager.remoteServer = remoteServer
        bootJS()
        remoteServer.start()
        startLoop()

        NotificationCenter.default.addObserver(
            self, selector: #selector(onWillResignActive),
            name: UIApplication.willResignActiveNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(onDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification, object: nil
        )
    }

    @objc private func onWillResignActive() {
        guard !teardown.isStopped else { return }
        // Auto-pause active match, pause 60fps loop, flush iCloud KVS, and quiet audio cleanly when Home button is pressed!
        menuPressFilter.resetForBackground()
        UIApplication.shared.isIdleTimerDisabled = false
        jsCtx.objectForKeyedSubscript("__CK_DISPATCH")?.call(withArguments: ["pagehide"])
        displayLink?.isPaused = true
        audioBridge?.pauseForBackground()
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    @objc private func onDidBecomeActive() {
        guard !teardown.isStopped else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        audioBridge?.resumeFromBackground()
        displayLink?.isPaused = false
        remoteServer.start()
        jsCtx.objectForKeyedSubscript("__CK_DISPATCH")?.call(withArguments: ["pageshow"])
    }

    private func bootJS() {
        let tag = config.logTag
        let shimUrl = Bundle.main.url(forResource: config.shimResource, withExtension: "js")
            ?? Bundle.module.url(forResource: "couchkit-shim", withExtension: "js")
        CouchJSBridge.installExceptionHandler(
            into: jsCtx,
            showsOverlay: config.showsScriptErrors,
            shimName: shimUrl?.lastPathComponent ?? "couchkit-shim.js"
        ) { error in
            NSLog("[%@ JS Exception] %@", tag, error.description)
        }

        let perfFn: @convention(block) () -> [String: Double] = { [weak self] in
            guard let self = self else { return [:] }
            let canvas = self.canvasEngine.metrics()
            let timing = self.canvasEngine.frameTiming()
            var out: [String: Double] = [
                "fps": self.perfLastFps,
                "avgTickMs": self.perfLastAvgTickMs,
                "maxTickMs": self.perfLastMaxTickMs,
                "avgPresentMs": self.perfLastAvgPresentMs,
                "avgRasterMs": self.perfLastAvgRasterMs,
                "avgSurfaceWaitMs": self.perfLastAvgSurfaceWaitMs,
                "hitches": Double(self.perfHitches),
                "offscreenCount": Double(canvas.offscreenCount),
                "peakOffscreenCount": Double(canvas.peakOffscreenCount),
                "totalCanvasMB": canvas.totalCanvasMB,
                "surfaceWaitCount": Double(timing.surfaceWaitCount),
                "surfaceFallbackCount": Double(timing.surfaceFallbackCount),
            ]
            out.merge(CouchPadSeatStats.perfFields(self.remoteServer.seatStats())) { _, pad in pad }
            out.merge(self.canvasEngine.metalPerfFields()) { _, metal in metal }
            return out
        }
        jsCtx.setObject(perfFn, forKeyedSubscript: "__CK_PERF" as NSString)
        let padStatsFn: @convention(block) () -> [[String: Double]] = { [weak self] in
            self?.remoteServer.seatStats().map(\.jsValue) ?? []
        }
        jsCtx.setObject(padStatsFn, forKeyedSubscript: "__CK_PAD_STATS" as NSString)

        CouchJSBridge.installNow(into: jsCtx) { [weak self] in
            guard let self = self else { return 0 }
            return (CACurrentMediaTime() - self.startTime) * 1000.0
        }
        CouchJSBridge.installLog(into: jsCtx) { msg in NSLog("[%@] %@", tag, msg) }

        let localPrefix = config.localStoragePrefix
        let cloudPrefix = config.cloudStoragePrefix
        let useCloud = config.useCloudStorage
        if useCloud {
            NSUbiquitousKeyValueStore.default.synchronize()
        }
        CouchJSBridge.installStorage(
            into: jsCtx,
            get: { key in
                if useCloud, let cloud = NSUbiquitousKeyValueStore.default.string(forKey: cloudPrefix + key), !cloud.isEmpty {
                    return cloud
                }
                return UserDefaults.standard.string(forKey: localPrefix + key)
            },
            set: { key, val in
                UserDefaults.standard.set(val, forKey: localPrefix + key)
                if useCloud {
                    NSUbiquitousKeyValueStore.default.set(val, forKey: cloudPrefix + key)
                }
            },
            remove: { key in
                UserDefaults.standard.removeObject(forKey: localPrefix + key)
                if useCloud {
                    NSUbiquitousKeyValueStore.default.removeObject(forKey: cloudPrefix + key)
                }
            }
        )

        let setMenuExitsFn: @convention(block) (Bool) -> Void = { [weak self] exits in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.controllerUserInteractionEnabled = exits
                }
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self?.controllerUserInteractionEnabled = exits
                    }
                }
            }
        }
        jsCtx.setObject(setMenuExitsFn, forKeyedSubscript: "__CK_SET_MENU_EXITS" as NSString)

        // CouchKit.setFrameRate(fps): returns the rate applied, or 0 when refused (the shim maps 0 to null).
        // 0 restores the startup value exactly (CouchFrameRate.configured). Off-main requests stay in call order.
        let displayMaximum = UIScreen.main.maximumFramesPerSecond
        let startup = CouchFrameRate.configured(config.preferredFramesPerSecond, displayMaximum: displayMaximum)
        let requests = CouchFrameRateRequests()
        let setFrameRateFn: @convention(block) (Double) -> Int = { [weak self] requested in
            let linkValue: Int
            let reported: Int
            if requested == 0 {
                (linkValue, reported) = startup
            } else if let rate = CouchFrameRate.resolve(requested, displayMaximum: displayMaximum) {
                (linkValue, reported) = (rate, rate)
            } else {
                return 0
            }
            requests.submit(
                linkValue,
                onMain: Thread.isMainThread,
                enqueue: { drain in DispatchQueue.main.async(execute: drain) },
                apply: { value in
                    MainActor.assumeIsolated {
                        guard let self = self else { return }
                        self.preferredFramesPerSecond = value
                        self.displayLink?.preferredFramesPerSecond = value
                    }
                }
            )
            return reported
        }
        jsCtx.setObject(setFrameRateFn, forKeyedSubscript: "__CK_SET_FRAME_RATE" as NSString)

        CouchJSBridge.installLoadText(into: jsCtx) { [scriptBundle] name in
            let url = URL(fileURLWithPath: name)
            let ext = url.pathExtension.isEmpty ? nil : url.pathExtension
            let base = ext != nil ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
            guard let found = scriptBundle.url(forResource: base, withExtension: ext)
                ?? Bundle.main.url(forResource: base, withExtension: ext) else { return nil }
            return try? String(contentsOf: found, encoding: .utf8)
        }

        configureMetalCanvas(backgroundColor: config.backgroundColor)
        canvasEngine.install(into: jsCtx)
        audioBridge?.install(into: jsCtx)
        inputManager.install(into: jsCtx)
        if config.useGameCenter {
            let gc = CouchGameCenterBridge(presenter: self, logTag: tag)
            gc.install(into: jsCtx)
            gameCenterBridge = gc
        }

        let remoteHapticFn: @convention(block) (Int, Int) -> Void = { [weak self] ms, slot in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                if slot < 0 {
                    self.remoteServer.sendHaptic(ms: ms, slot: nil)
                    self.inputManager.rumble(ms: ms, slot: nil)
                } else if slot < self.remoteServer.maxSeats {
                    self.remoteServer.sendHaptic(ms: ms, slot: slot)
                } else {
                    self.inputManager.rumble(ms: ms, slot: slot)
                }
            }
        }
        let remoteMsMap = config.remoteHapticDurationMs
        let hapticPatternFn: @convention(block) (String, Int) -> Void = { [weak self] kind, slot in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                let ms = remoteMsMap[kind] ?? (kind == "error" ? 22 : (kind == "heavy" || kind == "impact" ? 28 : 16))
                if slot < 0 {
                    self.inputManager.rumblePattern(kind: kind, slot: nil)
                    self.remoteServer.sendHaptic(ms: ms, slot: nil)
                } else if slot < self.remoteServer.maxSeats {
                    self.remoteServer.sendHaptic(ms: ms, slot: slot)
                } else {
                    self.inputManager.rumblePattern(kind: kind, slot: slot)
                }
            }
        }
        jsCtx.setObject(remoteHapticFn, forKeyedSubscript: "__CK_REMOTE_HAPTIC" as NSString)
        jsCtx.setObject(hapticPatternFn, forKeyedSubscript: "__CK_HAPTIC_PATTERN" as NSString)

        let padSetHtmlFn: @convention(block) (String) -> Void = { [weak self] html in
            self?.remoteServer.setCustomPadHTML(html)
        }
        let padSetLayoutFn: @convention(block) (String) -> Void = { [weak self] json in
            self?.remoteServer.setPadLayoutJSON(json)
        }
        jsCtx.setObject(padSetHtmlFn, forKeyedSubscript: "__CK_PAD_SET_HTML" as NSString)
        jsCtx.setObject(padSetLayoutFn, forKeyedSubscript: "__CK_PAD_SET_LAYOUT" as NSString)
        CouchJSBridge.installTransportConfig(
            into: jsCtx,
            get: { [weak self] in self?.remoteServer.transport ?? .lan },
            set: { [weak self] transport in self?.remoteServer.setTransport(transport) },
            providesSecureContext: { [weak self] in self?.remoteServer.providesActiveSecureContext ?? false }
        )
        CouchJSBridge.installLayoutValidator(
            into: jsCtx,
            transport: { [weak self] in self?.remoteServer.transport ?? .lan },
            providesSecureContext: { [weak self] in self?.remoteServer.providesActiveSecureContext ?? false }
        )
        CouchJSBridge.installPadSend(into: jsCtx, server: remoteServer)
        CouchJSBridge.routePadEvents(from: remoteServer) { [weak self] in self?.jsCtx }

        let shimSrc: String?
        if let shimUrl = shimUrl,
           let loaded = try? String(contentsOf: shimUrl, encoding: .utf8) {
            shimSrc = loaded
        } else {
            shimSrc = nil
            NSLog("[%@] ERROR: Failed to load %@.js from bundle", tag, config.shimResource)
        }
        CouchJSBridge.bootContext(
            jsCtx,
            shimSource: shimSrc,
            shimURL: shimUrl,
            configureContext: { [surface, configureContext] ctx in
                surface?.install(into: ctx)
                configureContext?(ctx)
            }
        ) {
            switch CouchScriptResource.resolve(config.scriptResource, in: scriptBundle) {
            case let .javaScript(url):
                do {
                    jsCtx.evaluateScript(try String(contentsOf: url, encoding: .utf8), withSourceURL: url)
                } catch {
                    reportLoadFailure("Failed to read \(url.lastPathComponent): \(error.localizedDescription)")
                }
            case let .unstrippedTypeScript(url):
                reportLoadFailure("\(url.lastPathComponent) was bundled as TypeScript source. Add CouchKitTypeScriptPlugin to the target that bundles it to generate \(url.deletingPathExtension().lastPathComponent).js at build time.")
            case .missing:
                reportLoadFailure("Failed to find \(config.scriptResource) (.js) in \(scriptBundle.bundleURL.lastPathComponent)")
            }
        }

        tickFn = jsCtx.objectForKeyedSubscript("__CK_TICK")
    }

    private func reportLoadFailure(_ message: String) {
        NSLog("[%@] ERROR: %@", config.logTag, message)
        if config.showsScriptErrors {
            CouchJSBridge.showScriptError(CouchScriptError(message: message), in: jsCtx)
        }
    }

    private func startLoop() {
        perfWindowStart = CACurrentMediaTime()
        _ = canvasEngine.consumeFrameTimingWindow(frames: 1)
        let dl = CADisplayLink(target: DisplayLinkProxy(target: self), selector: #selector(DisplayLinkProxy.onFrame))
        dl.preferredFramesPerSecond = preferredFramesPerSecond
        dl.add(to: .main, forMode: .common)
        displayLink = dl
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateMetalDrawableSize()
    }

    private static func makeClearColor(from color: UIColor) -> MTLClearColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        if color.getRed(&r, green: &g, blue: &b, alpha: &a) {
            return MTLClearColorMake(Double(r), Double(g), Double(b), Double(a))
        }
        return MTLClearColorMake(0, 0, 0, 1)
    }

    private func configureMetalCanvas(backgroundColor bg: UIColor) {
        guard config.metalCanvas.shouldUseMetal(compositesOverlay: surface?.compositesOverlay == true) else { return }
        guard let device = MTLCreateSystemDefaultDevice() else {
            NSLog("[%@] Metal Canvas2D requested but no Metal device is available; using CPU Canvas2D", config.logTag)
            return
        }
        let hostConfig = config.metalCanvas.forStandardHost()
        do {
            try canvasEngine.enableMetalCanvas(device: device, config: hostConfig)
        } catch {
            NSLog("[%@] Metal Canvas2D initialization failed (%@); using CPU Canvas2D", config.logTag, error.localizedDescription)
            return
        }
        let hostView = MetalCanvasHostView(frame: view.bounds)
        hostView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let opaque = (surface == nil)
        hostView.isHidden = true
        hostView.isOpaque = opaque
        hostView.backgroundColor = opaque ? bg : .clear
        let layer = hostView.metalLayer
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.isOpaque = opaque
        metalClearColor = opaque ? Self.makeClearColor(from: bg) : MTLClearColorMake(0, 0, 0, 0)
        view.addSubview(hostView)
        metalHostView = hostView
        updateMetalDrawableSize()
        NSLog(
            "[%@] Metal Canvas2D configured (device=%@, budget=%dMB, adaptive=%@)",
            config.logTag,
            device.name,
            config.metalCanvas.textureBudgetBytes / 1_048_576,
            config.metalCanvas.adaptiveBudget ? "true" : "false"
        )
    }

    private func updateMetalDrawableSize() {
        guard let hostView = metalHostView else { return }
        let scale = hostView.window?.screen.scale ?? UIScreen.main.scale
        let pixelWidth = max(1, (hostView.bounds.width * scale).rounded())
        let pixelHeight = max(1, (hostView.bounds.height * scale).rounded())
        let targetSize = CGSize(width: pixelWidth, height: pixelHeight)
        hostView.contentScaleFactor = scale
        hostView.metalLayer.contentsScale = scale
        if hostView.metalLayer.drawableSize != targetSize {
            hostView.metalLayer.drawableSize = targetSize
        }
    }

    private func presentCPUCanvas() {
        metalHostView?.isHidden = true
        if let drawable = canvasEngine.presentMainDrawable() {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            canvasView.layer.contents = drawable
            CATransaction.commit()
        }
    }

    fileprivate func onFrame() {
        let t0 = CACurrentMediaTime()
        let nowMs = (t0 - startTime) * 1000.0
        inputManager.beginFrame()
        tickFn?.call(withArguments: [nowMs])
        let t1 = CACurrentMediaTime()
        if let surface, surface.compositesOverlay, !canvasEngine.hasDevOverlay {
            let composited = canvasEngine.withMainOverlayFrame(preferSurface: surface.overlayAcceptsSurfaces) {
                surface.present(overlay: $0)
            }
            if composited == nil { surface.present() }
            if composited == false {
                presentCPUCanvas()
            } else {
                metalHostView?.isHidden = true
                if canvasView.layer.contents != nil {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    canvasView.layer.contents = nil
                    CATransaction.commit()
                }
            }
        } else if let hostView = metalHostView, canvasEngine.isMetalCanvasConfigured, !canvasEngine.hasDevOverlay {
            surface?.present()
            updateMetalDrawableSize()
            do {
                let encoded = try canvasEngine.presentResidentMetal(
                    into: hostView.metalLayer,
                    pixelated: config.pixelated,
                    clearColor: metalClearColor
                )
                switch canvasEngine.hostPresentation(encoded: encoded) {
                case .metal:
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    hostView.isHidden = false
                    canvasView.layer.contents = nil
                    CATransaction.commit()
                case .cpu:
                    presentCPUCanvas()
                case .keepPrevious:
                    break
                }
            } catch {
                NSLog("[%@] Metal presentation failed (%@)", config.logTag, error.localizedDescription)
                // A failed flush leaves the CPU backing stale and cannot be retired safely.
                if canvasEngine.resident?.failure != nil {
                    teardown.stopOnMain()
                    return
                }
                do {
                    try canvasEngine.disableMetalCanvas()
                    presentCPUCanvas()
                } catch {
                    NSLog("[%@] Canvas recovery failed (%@), stopping session", config.logTag, error.localizedDescription)
                    teardown.stopOnMain()
                    return
                }
            }
        } else {
            surface?.present()
            presentCPUCanvas()
        }
        let t2 = CACurrentMediaTime()
        let tickMs = (t1 - t0) * 1000.0
        let presentMs = (t2 - t1) * 1000.0
        let totalMs = tickMs + presentMs
        perfFrames += 1
        perfTickSumMs += tickMs
        if tickMs > perfTickMaxMs { perfTickMaxMs = tickMs }
        perfPresentSumMs += presentMs
        if totalMs > 50.0 {
            perfHitches += 1
            NSLog("[%@] Hitch: %.1fms (tick=%.1fms, present=%.1fms)", config.logTag, totalMs, tickMs, presentMs)
        }
        if perfFrames >= 30 {
            let elapsed = max(0.001, t2 - perfWindowStart)
            let windowTiming = canvasEngine.consumeFrameTimingWindow(frames: perfFrames)
            perfLastFps = Double(perfFrames) / elapsed
            perfLastAvgTickMs = perfTickSumMs / Double(perfFrames)
            perfLastMaxTickMs = perfTickMaxMs
            perfLastAvgPresentMs = perfPresentSumMs / Double(perfFrames)
            perfLastAvgRasterMs = windowTiming.avgRasterMs
            perfLastAvgSurfaceWaitMs = windowTiming.avgSurfaceWaitMs
            perfFrames = 0
            perfWindowStart = t2
            perfTickSumMs = 0.0
            perfTickMaxMs = 0.0
            perfPresentSumMs = 0.0
        }
    }

    private static func mapPressKind(_ type: UIPress.PressType) -> CouchTVPressKind {
        switch type {
        case .upArrow: return .upArrow
        case .downArrow: return .downArrow
        case .leftArrow: return .leftArrow
        case .rightArrow: return .rightArrow
        case .select: return .select
        case .playPause: return .playPause
        case .menu: return .menu
        default: return .other
        }
    }

    public override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        let extended = inputManager.extendedPressState
        for press in presses {
            let action = menuPressFilter.handleBegan(
                Self.mapPressKind(press.type),
                controllerUserInteractionEnabled: controllerUserInteractionEnabled,
                extended: extended
            )
            switch action {
            case let .microNav(dir):
                inputManager.triggerMicroNav(dir, includeThumbstickGuard: controllerUserInteractionEnabled)
            case .microSelect:
                inputManager.triggerMicroSelect()
            case .microPlayPause:
                inputManager.triggerMicroPlayPause()
            case .microMenu:
                inputManager.triggerMicroMenu()
            case .swallow:
                break
            case .forwardToSuper:
                unhandled.insert(press)
            }
        }
        if !unhandled.isEmpty {
            super.pressesBegan(unhandled, with: event)
        }
    }

    public override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.type == .menu }), menuPressFilter.shouldSwallowMenuEndOrCancel() {
            let remaining = presses.filter { $0.type != .menu }
            if !remaining.isEmpty {
                super.pressesEnded(remaining, with: event)
            }
            return
        }
        super.pressesEnded(presses, with: event)
    }

    public override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.type == .menu }), menuPressFilter.shouldSwallowMenuEndOrCancel() {
            let remaining = presses.filter { $0.type != .menu }
            if !remaining.isEmpty {
                super.pressesCancelled(remaining, with: event)
            }
            return
        }
        super.pressesCancelled(presses, with: event)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed || isMovingFromParent {
            stopSession()
        }
    }

    public func stopSession() {
        teardown.stopOnMain()
        do {
            try canvasEngine.disableMetalCanvas()
        } catch {
            NSLog("[%@] Canvas retirement failed (%@)", config.logTag, error.localizedDescription)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        teardown.stopFromDeinit()
    }
}
#endif
