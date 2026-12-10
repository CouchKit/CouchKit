import UIKit
import CouchKit

@main
final class ShowcaseAppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        var pad = CouchPadConfig.default
        pad.pageTitle = "CouchShowcase"
        pad.httpPort = 7742

        let cfg = CouchCanvasConfig(
            scriptResource: "couchshowcase",
            logTag: "CouchShowcase",
            backgroundColor: UIColor(red: 11 / 255, green: 16 / 255, blue: 27 / 255, alpha: 1),
            localStoragePrefix: "showcase_",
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
