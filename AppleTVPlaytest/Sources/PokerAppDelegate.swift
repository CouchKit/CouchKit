import UIKit
import CouchKit

@main
final class PokerAppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        var pad = CouchPadConfig.default
        pad.pageTitle = "Card Night"
        pad.httpPort = 7742

        let cfg = CouchCanvasConfig(
            scriptResource: "couchpoker",
            logTag: "CouchPoker",
            backgroundColor: UIColor(red: 10 / 255, green: 14 / 255, blue: 22 / 255, alpha: 1),
            localStoragePrefix: "poker_",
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
