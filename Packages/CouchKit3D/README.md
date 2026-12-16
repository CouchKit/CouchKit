# CouchKit3D (Experimental)

> **Experimental:** `CouchKit3D` is an opt-in companion package whose API may change between releases. Unlike core `CouchKit` (which has zero third-party dependencies), `CouchKit3D` downloads [NativeScript Canvas](https://github.com/NativeScript/canvas)'s `CanvasNative.xcframework` (`3.0.23`, ~141 MB) as a SwiftPM binary target. It lives in its own `Package.swift` so core `CouchKit` consumers never download it.

`CouchKit3D` mounts a hardware-accelerated WebGL 1 / WebGL 2 surface (`Couch3DSurface`) beneath CouchKit's transparent 1280×720 Canvas2D HUD layer on tvOS, plus binary asset decoding (`CouchKit.loadBinary`, `CouchKit.decodeImage`, `CouchKit.loadImageData`) and native pose kernels (`CouchKit.poseCompose`, `CouchKit.posePalette`, `CouchKit.poseEvalClip`, `CouchKit.poseBlend`, `CouchKit.poseRenormRot`).

## Clone-Based Installation (`path: "../.."` Constraint)

`Packages/CouchKit3D/Package.swift` references core `CouchKit` via a relative local path dependency:

```swift
dependencies: [
    .package(name: "CouchKit", path: "../.."),
]
```

Because of this `path: "../.."` dependency, `CouchKit3D` **cannot be added directly by remote SwiftPM URL**. Instead:

1. Clone the full `CouchKit` repository locally (or include it as a submodule/vendor checkout):
   ```bash
   git clone https://github.com/CouchKit/CouchKit.git
   ```
2. Add `CouchKit/Packages/CouchKit3D` to your Xcode project (or `Package.swift`) as a **local Swift package**.
3. Link the `CouchKit3D` product (and `CouchKit`) to your tvOS app target.

## Platform Support & Limitations

- **WebGL rendering (`Couch3DSurface`) is tvOS-only** (`CanvasNative.xcframework` targets tvOS, iOS, visionOS, and Mac Catalyst — not macOS).
- `couchkit-preview` and `couchkit-harness` on macOS do not create a WebGL surface (`CouchKit.gl` is `undefined`), so design a 2D fallback when `CouchKit.gl` is absent.
- Core unit tests for host-independent modules (pose kernels, binary asset resolver, memory bridge) run on macOS:
  ```bash
  swift test --package-path Packages/CouchKit3D -q
  ```
- The CanvasNative-backed WebGL binding tests (shader queries, 3D texture uploads) run on a tvOS Simulator:
  ```bash
  cd Packages/CouchKit3D
  xcodebuild test -scheme CouchKit3D -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)'
  ```

## Documentation

See the [3D with CouchKit3D guide](../../docs/guide/3d.md) (online at [couchkit.github.io/guide/3d](https://couchkit.github.io/guide/3d)) for configuration options, JavaScript APIs, and tvOS performance notes.
