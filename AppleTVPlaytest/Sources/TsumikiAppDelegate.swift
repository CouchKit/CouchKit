import UIKit
import CouchKit

@main
final class TsumikiAppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        var pad = CouchPadConfig.default
        pad.pageTitle = "Tsumiki"
        pad.httpPort = 7742

        let cfg = CouchCanvasConfig(
            scriptResource: "tsumiki",
            logTag: "Tsumiki",
            backgroundColor: UIColor(red: 27 / 255, green: 29 / 255, blue: 46 / 255, alpha: 1),
            localStoragePrefix: "tsumiki_",
            useCloudStorage: false,
            useGameCenter: false,
            pixelated: false,
            preferredFramesPerSecond: 60,
            padConfig: pad
        )

        let win = UIWindow(frame: UIScreen.main.bounds)
        win.rootViewController = CouchGameViewController(config: cfg, audioBridge: CouchAudioEngine())
        win.makeKeyAndVisible()
        self.window = win
        return true
    }
}
