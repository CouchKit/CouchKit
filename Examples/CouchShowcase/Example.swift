import Foundation

/// SwiftPM needs one Swift source per target; the game itself is `game.ts`.
public enum CouchShowcase {
    /// `game.js`, generated from `game.ts` by `CouchKitTypeScriptPlugin`.
    public static let scriptURL = Bundle.module.url(forResource: "game", withExtension: "js")
}
