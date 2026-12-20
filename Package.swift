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
        .executableTarget(
            name: "CouchKitPreview",
            dependencies: ["CouchKit"],
            path: "Sources/CouchKitPreview"
        ),
        .executableTarget(
            name: "CouchKitHarness",
            dependencies: ["CouchKit"],
            path: "Sources/CouchKitHarness"
        ),
        .testTarget(
            name: "CouchKitTests",
            dependencies: ["CouchKit"],
            path: "Tests/CouchKitTests"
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
