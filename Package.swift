// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CouchKit",
    platforms: [
        .tvOS(.v15),
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "CouchKit",
            targets: ["CouchKit"]
        ),
        .plugin(
            name: "CouchKitTypeScriptPlugin",
            targets: ["CouchKitTypeScriptPlugin"]
        ),
        .library(
            name: "CouchKitTypeScript",
            targets: ["CouchKitTypeScript"]
        ),
        .executable(
            name: "couchkit-preview",
            targets: ["CouchKitPreview"]
        ),
        .executable(
            name: "couchkit-harness",
            targets: ["CouchKitHarness"]
        ),
    ],
    targets: [
        .target(
            name: "CouchAtomics",
            path: "Sources/CouchAtomics"
        ),
        .target(
            name: "CouchKit",
            dependencies: ["CouchAtomics"],
            path: "Sources/CouchKit",
            resources: [
                .process("Resources"),
            ]
        ),
        // Mac host tooling. `CouchKit` must never depend on this target: tvOS apps ship the
        // JavaScript that `CouchKitTypeScriptPlugin` generates at build time.
        .target(
            name: "CouchKitTypeScript",
            path: "Sources/CouchKitTypeScript"
        ),
        .executableTarget(
            name: "CouchKitTypeScriptTool",
            dependencies: ["CouchKitTypeScript"],
            path: "Sources/CouchKitTypeScriptTool"
        ),
        .plugin(
            name: "CouchKitTypeScriptPlugin",
            capability: .buildTool(),
            dependencies: ["CouchKitTypeScriptTool"],
            path: "Plugins/CouchKitTypeScriptPlugin"
        ),
        .executableTarget(
            name: "CouchKitPreview",
            dependencies: ["CouchKit", "CouchKitTypeScript"],
            path: "Sources/CouchKitPreview"
        ),
        .executableTarget(
            name: "CouchKitHarness",
            dependencies: ["CouchKit", "CouchKitTypeScript"],
            path: "Sources/CouchKitHarness"
        ),
        .testTarget(
            name: "CouchKitTests",
            dependencies: ["CouchKit"],
            path: "Tests/CouchKitTests"
        ),
        .testTarget(
            name: "CouchKitTypeScriptTests",
            dependencies: ["CouchKit", "CouchKitTypeScript", "CouchKitTypeScriptTool"],
            path: "Tests/CouchKitTypeScriptTests",
            // Visible to the plugin, which must ignore declaration files.
            resources: [.copy("PluginFixtures/ambient.d.ts")],
            plugins: ["CouchKitTypeScriptPlugin"]
        ),
        .testTarget(
            name: "CouchKitHarnessTests",
            dependencies: ["CouchKit", "CouchKitHarness"],
            path: "Tests/CouchKitHarnessTests"
        ),
        .testTarget(
            name: "CouchKitPreviewTests",
            dependencies: ["CouchKit", "CouchKitPreview"],
            path: "Tests/CouchKitPreviewTests"
        ),
    ]
)
