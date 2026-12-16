import UIKit
import JavaScriptCore
import CouchKit
import CouchKit3D

/// The Apple TV app of the device test kit (scripts/device-test): runs one scene of src/scenes per launch.
/// Launch arguments: `-dt_scene <name>`, `-dt_mode golden|screen|perf|soak|caps|padload` (default golden) and, for perf and
/// soak, `-dt_seconds <n>` to override scenes.json. `-dt_mode padload` takes `-dt_pad_seats <n>` (the phones to wait
/// for; the pad server gets at least that many seats) and `-dt_nodelay 0|1` (TCP_NODELAY on phone sockets, default 1). `-dt_run <token>` is echoed in the report as `run`, so the host
/// can tell this launch's report from one an earlier launch left behind. The drawing buffer is always 960 pixels wide (960×540 on a
/// 1080p UI), the size of the browser reference.
@main
final class DeviceTestAppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        let defaults = UserDefaults.standard
        let padSeats = max(0, defaults.integer(forKey: "dt_pad_seats"))
        var pad = CouchPadConfig.default
        pad.pageTitle = "DeviceTest"
        pad.maxSeats = CouchPadConfig.clampSeats(max(pad.maxSeats, padSeats + 1))
        if defaults.object(forKey: "dt_nodelay") != nil { pad.tcpNoDelay = defaults.bool(forKey: "dt_nodelay") }
        NSLog("[DeviceTest] pad seats %d nodelay %d", pad.maxSeats, pad.tcpNoDelay ? 1 : 0)
        let cfg = CouchCanvasConfig(
            scriptResource: "devicetest",
            logTag: "DeviceTest",
            backgroundColor: .black,
            localStoragePrefix: "devicetest_",
            useCloudStorage: false,
            useGameCenter: false,
            pixelated: false,
            preferredFramesPerSecond: 60,
            padConfig: pad
        )
        let scene = defaults.string(forKey: "dt_scene") ?? ""
        let mode = defaults.string(forKey: "dt_mode") ?? "golden"
        // A frame or report left by an earlier launch must never be mistaken for this one's.
        DeviceTestHost.remove("\(scene).png")
        DeviceTestHost.remove("\(scene).\(mode).json")
        // Golden frames are read back with readPixels, which needs the drawing buffer preserved and the HUD left
        // out. Every other mode runs the way a game does: buffer not kept, HUD composited into the GL frame.
        let golden = mode == "golden"
        let surface = Couch3DSurface(config: Couch3DSurfaceConfig(
            version: .webgl2,
            renderScale: 960 / max(1, UIScreen.main.bounds.width),
            antialias: false,
            preserveDrawingBuffer: golden,
            compositeHUD: !golden
        ))
        NSLog("[DeviceTest] scene %@ model %@", scene, DeviceTestHost.machine)
        let win = UIWindow(frame: UIScreen.main.bounds)
        win.rootViewController = CouchGameViewController(
            config: cfg,
            audioBridge: nil,
            surface: DeviceTestHost(surface: surface, scene: scene, mode: mode, seconds: defaults.double(forKey: "dt_seconds"),
                                   run: defaults.string(forKey: "dt_run") ?? "", padSeats: padSeats, noDelay: pad.tcpNoDelay)
        )
        win.makeKeyAndVisible()
        self.window = win
        return true
    }
}

/// Forwards to `Couch3DSurface` and publishes `DeviceTestHost` to the script: `scene`, `mode`, `seconds`, `run`, `model`,
/// `padSeats`, `noDelay`,
/// `log(text)`, `report(json)` (→ `Library/Caches/<scene>.<mode>.json`), `savePixels(name, w, h, bottomUpRGBA)`
/// (→ `<name>.png`), `ready()` (logs `DT ready`, the cue for a screen capture) and `done()` (logs `DT done`, exits).
@MainActor
final class DeviceTestHost: CouchRenderSurface {
    private let surface: Couch3DSurface
    private let scene: String
    private let mode: String
    private let seconds: Double
    private let run: String
    private let padSeats: Int
    private let noDelay: Bool

    init(surface: Couch3DSurface, scene: String, mode: String, seconds: Double, run: String, padSeats: Int, noDelay: Bool) {
        self.surface = surface
        self.scene = scene
        self.mode = mode
        self.seconds = seconds
        self.run = run
        self.padSeats = padSeats
        self.noDelay = noDelay
    }

    func mount(in container: UIView) { surface.mount(in: container) }

    func install(into jsCtx: JSContext) {
        surface.install(into: jsCtx)
        let host = JSValue(newObjectIn: jsCtx)!
        let scene = self.scene, reportFile = "\(scene).\(mode).json"
        let report: @convention(block) (String) -> Void = { json in
            Self.write(Data(json.utf8), to: reportFile)
            NSLog("[DeviceTest] DT report %@", json)
        }
        let ready: @convention(block) () -> Void = { NSLog("[DeviceTest] DT ready %@", scene) }
        let done: @convention(block) () -> Void = {
            NSLog("[DeviceTest] DT done %@", scene)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }
        }
        let savePixels: @convention(block) (String, Int, Int, JSValue) -> Void = { name, width, height, value in
            guard let jsCtx = value.context, width > 0, height > 0 else { return }
            let g = jsCtx.jsGlobalContextRef
            var exc: JSValueRef?
            guard let object = JSValueToObject(g, value.jsValueRef, &exc),
                  let base = JSObjectGetTypedArrayBytesPtr(g, object, &exc) else { return }
            let length = JSObjectGetTypedArrayByteLength(g, object, &exc)
            guard length >= width * height * 4,
                  let png = Self.png(fromBottomUpRGBA: base.assumingMemoryBound(to: UInt8.self), width: width, height: height) else { return }
            Self.write(png, to: "\(name).png")
        }
        host.setObject(scene, forKeyedSubscript: "scene" as NSString)
        host.setObject(mode, forKeyedSubscript: "mode" as NSString)
        host.setObject(seconds, forKeyedSubscript: "seconds" as NSString)
        host.setObject(run, forKeyedSubscript: "run" as NSString)
        host.setObject(padSeats, forKeyedSubscript: "padSeats" as NSString)
        host.setObject(noDelay, forKeyedSubscript: "noDelay" as NSString)
        let log: @convention(block) (String) -> Void = { NSLog("[DeviceTest] %@", $0) }
        host.setObject(log, forKeyedSubscript: "log" as NSString)
        host.setObject(Self.machine, forKeyedSubscript: "model" as NSString)
        host.setObject(report, forKeyedSubscript: "report" as NSString)
        host.setObject(ready, forKeyedSubscript: "ready" as NSString)
        host.setObject(done, forKeyedSubscript: "done" as NSString)
        host.setObject(savePixels, forKeyedSubscript: "savePixels" as NSString)
        jsCtx.setObject(host, forKeyedSubscript: "DeviceTestHost" as NSString)
    }

    func present() { surface.present() }
    var compositesOverlay: Bool { surface.compositesOverlay }
    var overlayAcceptsSurfaces: Bool { surface.overlayAcceptsSurfaces }
    @discardableResult
    func present(overlay frame: CouchOverlayFrame) -> Bool { surface.present(overlay: frame) }

    private nonisolated static func png(fromBottomUpRGBA src: UnsafePointer<UInt8>, width: Int, height: Int) -> Data? {
        let row = width * 4
        var flipped = Data(count: row * height)
        flipped.withUnsafeMutableBytes { dst in
            for y in 0..<height { memcpy(dst.baseAddress! + y * row, src + (height - 1 - y) * row, row) }
        }
        guard let provider = CGDataProvider(data: flipped as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: image).pngData()
    }

    nonisolated static func remove(_ file: String) {
        guard let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        try? FileManager.default.removeItem(at: dir.appendingPathComponent(file))
    }

    private nonisolated static func write(_ data: Data, to file: String) {
        guard let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        try? data.write(to: dir.appendingPathComponent(file), options: .atomic)
    }

    nonisolated static var machine: String {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
    }
}
