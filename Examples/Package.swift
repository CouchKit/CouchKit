// swift-tools-version: 5.9
import PackageDescription

// Builds every TypeScript example through `CouchKitTypeScriptPlugin`, the same build-time path
// a tvOS app target uses: `swift build --package-path Examples`.
// `AppleTVPlaytest/` packages the installable Apple TV apps.
func example(_ name: String, exclude: [String] = [], resources: [Resource] = []) -> Target {
    .target(
        name: name,
        path: name,
        exclude: ["README.md", "tsconfig.json"] + exclude,
        resources: resources,
        plugins: [.plugin(name: "CouchKitTypeScriptPlugin", package: "CouchKit")]
    )
}

let package = Package(
    name: "CouchKitExamples",
    platforms: [
        .tvOS(.v15),
        .macOS(.v13),
    ],
    dependencies: [
        .package(name: "CouchKit", path: ".."),
    ],
    targets: [
        example("CouchDotsTS"),
        example("CouchLanes", exclude: ["probes.json"]),
        example("CouchPoker"),
        example("CouchShowcase"),
        example("CouchSudoku"),
        example("CouchWords", resources: [.copy("words.txt")]),
    ]
)
