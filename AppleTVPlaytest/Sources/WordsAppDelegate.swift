import UIKit
import CouchKit

@main
final class WordsAppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        var pad = CouchPadConfig.default
        pad.pageTitle = "CouchWords"
        pad.httpPort = 7742

        let cfg = CouchCanvasConfig(
            scriptResource: "couchwords",
            logTag: "CouchWords",
            backgroundColor: UIColor(red: 26 / 255, green: 17 / 255, blue: 12 / 255, alpha: 1),
            localStoragePrefix: "words_",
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
