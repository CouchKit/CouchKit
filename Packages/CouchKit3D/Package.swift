// swift-tools-version: 5.9
import PackageDescription

// Opt-in 3D WebGL1/2 extension package for CouchKit backed by CanvasNative (NativeScript/canvas).
// Kept in its own Package.swift so core `CouchKit` consumers never download the 141 MB binaryTarget.
let canvasNativePlatforms: [Platform] = [.tvOS, .iOS, .visionOS, .macCatalyst]

let package = Package(
    name: "CouchKit3D",
    platforms: [
        .tvOS(.v15),
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "CouchKit3D",
            targets: ["CouchKit3D"]
        ),
    ],
    dependencies: [
        .package(name: "CouchKit", path: "../.."),
    ],
    targets: [
        .binaryTarget(
            name: "CanvasNative",
            url: "https://github.com/NativeScript/canvas/releases/download/3.0.23/CanvasNative.xcframework.zip",
            checksum: "7731714b9238d1ffc86eb9128e15ce10780aee2e1bd59f95862431bce7690fdc"
        ),
        .target(
            name: "CouchGLShim",
            dependencies: [
                .target(name: "CanvasNative", condition: .when(platforms: canvasNativePlatforms)),
            ],
            path: "Sources/CouchGLShim",
            cSettings: [.define("GLES_SILENCE_DEPRECATION")],
            linkerSettings: [
                .linkedFramework("JavaScriptCore"),
                .linkedFramework("OpenGLES", .when(platforms: [.tvOS, .iOS])),
                .linkedFramework("Metal", .when(platforms: [.tvOS, .iOS])),
            ]
        ),
        .target(
            name: "CouchKit3D",
            dependencies: [
                .product(name: "CouchKit", package: "CouchKit"),
                "CouchGLShim",
                .target(name: "CanvasNative", condition: .when(platforms: canvasNativePlatforms)),
            ],
            path: "Sources/CouchKit3D"
        ),
        .testTarget(
            name: "CouchKit3DTests",
            dependencies: [
                .product(name: "CouchKit", package: "CouchKit"),
                "CouchKit3D",
                "CouchGLShim",
            ],
            path: "Tests/CouchKit3DTests"
        ),
    ]
)
