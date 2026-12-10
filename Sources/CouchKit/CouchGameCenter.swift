#if os(tvOS)
import Foundation
import GameKit
import UIKit
import JavaScriptCore

@MainActor
final class CouchGameCenterBridge: NSObject, GKGameCenterControllerDelegate {
    private weak var presenter: UIViewController?
    private let logTag: String
    private var hostName: String?
    private var hostPhotoDataUrl: String?
    private var onProfileUpdate: (() -> Void)?

    init(presenter: UIViewController, logTag: String) {
        self.presenter = presenter
        self.logTag = logTag
        super.init()
    }

    func install(into jsCtx: JSContext) {
        let hostProfileFn: @convention(block) () -> [String: Any]? = { [weak self] in
            MainActor.assumeIsolated { () -> [String: String]? in
                guard let self = self, let name = self.hostName, !name.isEmpty else { return nil }
                var out: [String: String] = ["name": name]
                if let photo = self.hostPhotoDataUrl {
                    out["photo"] = photo
                }
                return out
            }
        }
        jsCtx.setObject(hostProfileFn, forKeyedSubscript: "__CK_GC_HOST_PROFILE" as NSString)

        let tag = self.logTag
        let submitScoreFn: @convention(block) (String, Int) -> Void = { leaderboardId, value in
            guard GKLocalPlayer.local.isAuthenticated, !leaderboardId.isEmpty else { return }
            GKLeaderboard.submitScore(
                value,
                context: 0,
                player: GKLocalPlayer.local,
                leaderboardIDs: [leaderboardId]
            ) { err in
                if let err = err {
                    NSLog("[%@] GameCenter submitScore failed: %@", tag, err.localizedDescription)
                }
            }
        }
        jsCtx.setObject(submitScoreFn, forKeyedSubscript: "__CK_GC_SUBMIT_SCORE" as NSString)

        let unlockAchFn: @convention(block) (String, Double) -> Void = { achId, percent in
            guard GKLocalPlayer.local.isAuthenticated, !achId.isEmpty else { return }
            let ach = GKAchievement(identifier: achId)
            ach.percentComplete = percent.isFinite ? max(0, min(100, percent)) : 0
            ach.showsCompletionBanner = true
            GKAchievement.report([ach]) { err in
                if let err = err {
                    NSLog("[%@] GameCenter achievement report failed: %@", tag, err.localizedDescription)
                }
            }
        }
        jsCtx.setObject(unlockAchFn, forKeyedSubscript: "__CK_GC_ACHIEVEMENT" as NSString)

        let showDashboardFn: @convention(block) () -> Void = { [weak self] in
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self = self, let presenter = self.presenter, GKLocalPlayer.local.isAuthenticated else { return }
                    let gcVC = GKGameCenterViewController(state: .leaderboards)
                    gcVC.gameCenterDelegate = self
                    presenter.present(gcVC, animated: true)
                }
            }
        }
        jsCtx.setObject(showDashboardFn, forKeyedSubscript: "__CK_GC_SHOW" as NSString)

        onProfileUpdate = { [weak jsCtx] in
            jsCtx?.objectForKeyedSubscript("__CK_DISPATCH")?.call(withArguments: ["hostprofile", ["type": "hostprofile"]])
        }

        authenticate()
    }

    private func authenticate() {
        let player = GKLocalPlayer.local
        let tag = self.logTag
        player.authenticateHandler = { [weak self] authVC, err in
            if let err = err {
                NSLog("[%@] GameCenter unavailable: %@", tag, err.localizedDescription)
                return
            }
            if let vc = authVC {
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        self?.presenter?.present(vc, animated: true)
                    }
                }
                return
            }
            guard player.isAuthenticated else { return }
            let displayName = player.displayName
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self = self else { return }
                    self.hostName = displayName
                    self.onProfileUpdate?()
                }
            }
            player.loadPhoto(for: .small) { [weak self] image, _ in
                guard let img = image, let data = img.pngData() else { return }
                let dataUrl = "data:image/png;base64," + data.base64EncodedString()
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self = self else { return }
                        self.hostPhotoDataUrl = dataUrl
                        self.onProfileUpdate?()
                    }
                }
            }
        }
    }

    nonisolated func gameCenterViewControllerDidFinish(_ gameCenterViewController: GKGameCenterViewController) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                gameCenterViewController.dismiss(animated: true)
            }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    gameCenterViewController.dismiss(animated: true)
                }
            }
        }
    }
}
#endif
