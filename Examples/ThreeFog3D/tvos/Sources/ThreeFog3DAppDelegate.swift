import UIKit
import JavaScriptCore
import CouchKit
import CouchKit3D

@main
final class ThreeFog3DAppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        var pad = CouchPadConfig.default
        pad.pageTitle = "ThreeFog3D"

        let cfg = CouchCanvasConfig(
            scriptResource: "threefog3d",
            logTag: "ThreeFog3D",
            backgroundColor: .black,
            localStoragePrefix: "threefog3d_",
            useCloudStorage: false,
            useGameCenter: false,
            pixelated: false,
            preferredFramesPerSecond: 60,
            padConfig: pad
        )

        // `-tf_capture 1` keeps the drawing buffer (and the HUD as its own layer) so frames can be saved as PNGs.
        let capture = UserDefaults.standard.bool(forKey: "tf_capture")
        let scaleArg = UserDefaults.standard.double(forKey: "tf_render_scale")
        let renderScale = scaleArg > 0 ? min(1.0, max(0.4, scaleArg)) : (DemoHost.isAppleTVHD ? 0.6 : 0.75)
        let surface = Couch3DSurface(config: Couch3DSurfaceConfig(
            version: .webgl2,
            renderScale: CGFloat(renderScale),
            antialias: false,
            preserveDrawingBuffer: capture,
            compositeHUD: !capture
        ))
        NSLog("[ThreeFog3D] renderScale %.2f capture %@ model %@", renderScale, capture ? "on" : "off", DemoHost.machine)

        let win = UIWindow(frame: UIScreen.main.bounds)
        win.rootViewController = CouchGameViewController(
            config: cfg,
            audioBridge: nil,
            surface: DemoHost(surface: surface, renderScale: renderScale)
        )
        win.makeKeyAndVisible()
        self.window = win
        return true
    }
}

/// Forwards to `Couch3DSurface` and adds `ThreeFogHost` to the script: `report(json)` writes
/// `Library/Caches/report.json`, and `capture(name)` saves the next frame (3D + HUD) as `Library/Caches/<name>.png`.
/// Pull them with `xcrun devicectl device copy from --domain-type appDataContainer`.
@MainActor
final class DemoHost: CouchRenderSurface {
    private let surface: Couch3DSurface
    private let renderScale: Double
    private weak var container: UIView?
    private var pendingCapture: String?

    init(surface: Couch3DSurface, renderScale: Double) {
        self.surface = surface
        self.renderScale = renderScale
    }

    func mount(in container: UIView) {
        self.container = container
        surface.mount(in: container)
    }

    func install(into jsCtx: JSContext) {
        surface.install(into: jsCtx)
        let host = JSValue(newObjectIn: jsCtx)!
        let report: @convention(block) (String) -> Void = { json in
            Self.write(Data(json.utf8), to: "report.json")
        }
        let capture: @convention(block) (String) -> Void = { [weak self] name in
            MainActor.assumeIsolated { self?.pendingCapture = name }
        }
        host.setObject(report, forKeyedSubscript: "report" as NSString)
        host.setObject(capture, forKeyedSubscript: "capture" as NSString)
        host.setObject(Self.machine, forKeyedSubscript: "model" as NSString)
        host.setObject(renderScale, forKeyedSubscript: "renderScale" as NSString)
        host.setObject(UserDefaults.standard.bool(forKey: "tf_capture"), forKeyedSubscript: "captureMode" as NSString)
        jsCtx.setObject(host, forKeyedSubscript: "ThreeFogHost" as NSString)
    }

    func present() {
        surface.present()
        if let name = pendingCapture {
            pendingCapture = nil
            saveCapture(name)
        }
    }

    var compositesOverlay: Bool { surface.compositesOverlay }
    var overlayAcceptsSurfaces: Bool { surface.overlayAcceptsSurfaces }
    @discardableResult
    func present(overlay frame: CouchOverlayFrame) -> Bool { surface.present(overlay: frame) }

    /// The drawing buffer is kept in capture mode, so it still holds the presented frame.
    private func saveCapture(_ name: String) {
        guard let container else { return }
        let bounds = container.bounds
        let gl = surface.canvas.snapshot(false)
        let renderer = UIGraphicsImageRenderer(bounds: bounds)
        let image = renderer.image { _ in
            gl?.draw(in: bounds)
            for view in container.subviews where view !== surface.canvas {
                view.drawHierarchy(in: view.frame, afterScreenUpdates: false)
            }
        }
        if let png = image.pngData() { Self.write(png, to: "\(name).png") }
        NSLog("[ThreeFog3D] captured %@ (gl snapshot %@)", name, gl == nil ? "missing" : "ok")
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

    /// AppleTV5,x is the Apple TV HD (A8).
    nonisolated static var isAppleTVHD: Bool { machine.hasPrefix("AppleTV5,") }
}
