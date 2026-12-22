# Swift Configuration

Every public Swift configuration type for `CouchGameViewController`, `CouchCanvasEngine`, `CouchPadServer`, and `Couch3DSurface`, along with the four supported runtime diagnostic environment variables.

```swift
import UIKit
import CouchKit

var pad = CouchPadConfig.default
pad.pageTitle = "Dots"
pad.maxSeats = 8

let config = CouchCanvasConfig(
    scriptResource: "game",
    logTag: "Dots",
    localStoragePrefix: "dots_",
    pixelated: false,
    padConfig: pad
)

let vc = CouchGameViewController(config: config, audioBridge: CouchAudioEngine())
```

## `CouchCanvasConfig`

**Platform:** tvOS (`Sendable`). Passed to `CouchGameViewController(config:audioBridge:surface:scriptBundle:configureContext:)`. Use `CouchCanvasConfig.default` for all default values.

`CouchGameViewController` also takes:
- `scriptBundle: Bundle = .main` — the bundle that holds `scriptResource` and the files read by `CouchKit.loadText`. Pass `.module` when a SwiftPM target owns the script. `loadText` falls back to `Bundle.main`. Audio files, a custom shim, and `CouchKit3D` assets do not use `scriptBundle`.
- `configureContext: ((JSContext) -> Void)? = nil` — an optional hook invoked on the game's `JSContext` after the CouchKit shim and any `CouchRenderSurface` are installed, and before the game script is evaluated. Use it to expose app-specific native functions (such as in-app purchases, analytics, or custom native UI) to JavaScript.

| Field | Type | Default | Description |
|---|---|---|---|
| `scriptResource` | `String` | `"game"` | Resource name of the game script in the view controller's `scriptBundle`. `"game"`, `"game.js"`, and `"game.ts"` all load `game.js`, which [`CouchKitTypeScriptPlugin`](/guide/quickstart#bundle-the-script) generates from `game.ts` at build time. If the script is missing or only raw TypeScript is bundled, the host logs an error, shows the on-screen script error overlay, and runs no script. |
| `shimResource` | `String` | `"couchkit-shim"` | Bundle resource name (`.js`) for a custom shim in `Bundle.main`. Falls back to CouchKit's bundled `couchkit-shim.js` when absent. |
| `logTag` | `String` | `"CouchCanvas"` | Prefix used in `NSLog` output for JS logs, exceptions, frame hitches, Metal setup, and Game Center messages. |
| `backgroundColor` | `UIColor` | `#05070d` (`r: 5/255, g: 7/255, b: 13/255, a: 1`) | View background and letterbox clear color when no `CouchRenderSurface` is mounted. Ignored on the 2D canvas view when a 3D surface is present (the 2D view becomes transparent). |
| `localStoragePrefix` | `String` | `"tv_"` | Key prefix written to `UserDefaults.standard` for JS `localStorage` entries. |
| `cloudStoragePrefix` | `String` | `"icloud_"` | Key prefix written to `NSUbiquitousKeyValueStore.default` when `useCloudStorage` is `true`. |
| `useCloudStorage` | `Bool` | `false` | Mirrors `localStorage` reads, writes, and deletes to iCloud key-value storage (`NSUbiquitousKeyValueStore`) and synchronizes on boot and background. |
| `useGameCenter` | `Bool` | `false` | Installs `CouchGameCenterBridge` for leaderboards and achievements. |
| `pixelated` | `Bool` | `true` | Scales the 1280×720 canvas with nearest-neighbor filtering when `true` (`CALayerContentsFilter.nearest` / Metal nearest sampling) or linear filtering when `false`. |
| `preferredFramesPerSecond` | `Int` | `60` | Startup `CADisplayLink` frame rate. Positive values snap via `CouchFrameRate` to the nearest even divisor of the display refresh rate (15, 20, 30, or 60 on a 60 Hz Apple TV; ties round up; >60 Hz panels pace like 60 Hz). `0` keeps the native cadence (pinned to 60 on >60 Hz panels). `CouchKit.setFrameRate(0)` restores this startup setting. |
| `padConfig` | `CouchPadConfig` | `.default` | Settings for `CouchPadServer` and the phone-seat count exposed to `CouchInputManager`. |
| `hapticPresets` | `[String: [CouchInputManager.HapticStep]]` | `[:]` | Custom CoreHaptics patterns for physical Bluetooth gamepads keyed by the `kind` string passed to `CouchKit.haptic(kind, slot?)`. Overrides or adds to the built-in presets (`"heavy"`, `"impact"`, `"medium"`, `"light"`, `"success"`, `"error"`). |
| `remoteHapticDurationMs` | `[String: Int]` | `[:]` | Custom phone vibration durations in milliseconds keyed by `kind` for `CouchKit.haptic(kind, slot?)`. Unlisted kinds default to `28` ms (`"heavy"`, `"impact"`), `22` ms (`"error"`), or `16` ms (all others). |
| `microNavTuning` | `CouchMicroNavTuning` | `.default` | Siri Remote clickpad swipe and ring-press thresholds forwarded to `CouchInputManager`. |
| `metalCanvas` | `CouchMetalCanvasConfig` | `.enabledDefault` | Resident Metal Canvas2D configuration. Pass `.disabled` to force CPU CoreGraphics rendering. |
| `showsScriptErrors` | `Bool` | `true` (`DEBUG`) / `false` (Release) | Covers the game with the message, file, and line of an uncaught script exception. Works in Release builds. Turn it on while you develop in Release and off in the build you ship. Script load failures always show the overlay, and exceptions always go to `NSLog`. |

Build custom CoreHaptics steps with `CouchInputManager.HapticStep`:

```swift
let config = CouchCanvasConfig(
    hapticPresets: [
        "shield": [
            .transient(intensity: 0.9, sharpness: 0.8, at: 0),
            .continuous(intensity: 0.5, sharpness: 0.3, at: 0.02, duration: 0.12),
        ],
    ],
    remoteHapticDurationMs: ["shield": 24]
)
```

## `CouchMetalCanvasConfig`

**Platform:** tvOS, macOS (`Sendable`, `Equatable`). Passed via `CouchCanvasConfig.metalCanvas` or directly to `CouchCanvasEngine.enableMetalCanvas(device:config:)`.

Static presets:
- `CouchMetalCanvasConfig.enabledDefault`: `enabled: true` with all defaults below.
- `CouchMetalCanvasConfig.disabled`: `enabled: false` (CPU CoreGraphics rendering).

The main Canvas2D surface is intentionally fixed at `1280×720`. `CouchMetalCanvasConfig` controls Metal activation and GPU texture caching rather than canvas dimensions. On `CouchGameViewController`, Metal is skipped automatically when a `CouchRenderSurface` composites the 2D overlay (`compositesOverlay == true`, such as `Couch3DSurface` with `compositeHUD: true`) or when `COUCHKIT_METAL_CANVAS=0` is set in the environment.

| Field | Type | Default | Clamp / Bounds | Description |
|---|---|---|---|---|
| `enabled` | `Bool` | `true` | — | Enables resident Metal Canvas2D routing on hosts that support it. |
| `textureBudgetBytes` | `Int` | `32 * 1024 * 1024` (32 MiB) | `>= 0` (and `<= adaptiveCeilingBytes` when adaptive) | Fixed byte limit for resident Metal textures when `adaptiveBudget` is `false`, or starting budget when `adaptiveBudget` is `true`. |
| `adaptiveBudget` | `Bool` | `true` | — | Adjusts the texture byte limit at frame boundaries using `os_proc_available_memory()` on tvOS. Non-tvOS hosts report unknown headroom and stay at `textureBudgetBytes`. |
| `adaptiveCeilingBytes` | `Int` | `80 * 1024 * 1024` (80 MiB) | `max(textureBudgetBytes, value)`, capped at 512 MiB | Upper bound on total resident texture bytes when `adaptiveBudget` is `true`. |
| `adaptiveReserveBytes` | `Int` | `256 * 1024 * 1024` (256 MiB) | `>= 0` | System memory headroom kept free for the JS heap, upload staging, and the rest of the app when `adaptiveBudget` is `true`. |
| `maxCachedSources` | `Int` | `64` | `1...4096` | Maximum number of whole offscreen sprite textures cached concurrently on the GPU. |

```swift
// Force CPU Canvas2D on tvOS
let cpuConfig = CouchCanvasConfig(metalCanvas: .disabled)

// Fixed 48 MiB GPU texture budget
let fixedMetal = CouchCanvasConfig(
    metalCanvas: CouchMetalCanvasConfig(
        textureBudgetBytes: 48 * 1024 * 1024,
        adaptiveBudget: false,
        maxCachedSources: 96
    )
)
```

See [Rendering & Performance](/guide/rendering-and-perf#choosing-the-canvas2d-backend) for GPU-routed operations, CPU fallback boundaries, and `CouchKit.perf()` telemetry.

## `CouchPadConfig`

**Platform:** all (`Sendable`). Passed via `CouchCanvasConfig.padConfig` or directly to `CouchPadServer(config:)`.

Static constants and presets:
- `CouchPadConfig.default`: default instance.
- `CouchPadConfig.defaultMaxSeats`: `4`.
- `CouchPadConfig.seatRange`: `1...16` (clamped by `CouchPadConfig.clampSeats(_:)`).
- `CouchPadConfig.defaultSeatHoldSeconds`: `30` (`TimeInterval`).

| Field | Type | Default | Clamp / Bounds | Description |
|---|---|---|---|---|
| `queueLabel` | `String` | `"io.github.couchkit.pad.server"` | — | Dispatch queue label for `CouchPadServer`'s network listener and socket I/O. |
| `logTag` | `String` | `"CouchPad"` | — | Prefix used in `NSLog` output from `CouchPadServer`. |
| `httpPort` | `UInt16` | `7742` | `0...65535` | TCP port for the LAN HTTP and WebSocket pad server. |
| `pageTitle` | `String` | `"CouchKit Pad"` | — | HTML `<title>` on the built-in default phone pad page (not rendered as a visible header) and fallback `<title>` for declarative layouts without `spec.title`. |
| `readyStatusText` | `String` | `"CONNECTED"` | — | Status string shown on the built-in phone pad once its WebSocket is seated. |
| `topButtons` | `[CouchPadButton]` | `SELECT` (bit 11), `PAUSE` (bit 9) | — | Top-bar utility buttons on the built-in pad page. |
| `dpadLabel` | `String` | `"D-PAD"` | — | Label shown on the built-in pad's directional cluster. |
| `dpadButtons` | `[CouchPadButton]` | `< LEFT` (14), `RIGHT >` (15), `UP ^` (12), `DOWN v` (13) | — | Directional buttons on the built-in pad page. |
| `faceButtons` | `[CouchPadFaceButton]` | `R1`/`BOOST` (`b-top-right`, 4), `X`/`ALT` (`b-top-left`, 2), `A`/`ACT` (`b-bottom-left`, 0), `B`/`FIRE` (`b-bottom-right`, 1) | — | Face buttons on the built-in pad page. |
| `maxSeats` | `Int` | `4` (`defaultMaxSeats`) | `1...16` (`seatRange`) | Concurrent phone seats accepted by the server and the length of `navigator.getGamepads()`. |
| `seatHoldSeconds` | `TimeInterval` | `30` (`defaultSeatHoldSeconds`) | `>= 0` | Seconds a disconnected phone's seat stays reserved for its token even when every other seat is taken. After that window, the phone can still reclaim its seat if it stays empty, but a newcomer may take it. |
| `transport` | `CouchPadTransport` | `.lan` | — | Initial pad transport mode. May also be changed at runtime via `CouchPadServer.setTransport(_:)` or JS `CouchKit.configure(...)`. |
| `tcpNoDelay` | `Bool` | `true` | — | Disables Nagle's algorithm (`TCP_NODELAY`) on phone sockets so small frames (pongs, haptics, messages) send immediately. |

Supporting button types (`Sendable`) for the built-in default pad page:
- `CouchPadButton(label: String, bit: Int)`: label and gamepad button bit index.
- `CouchPadFaceButton(cssClass: String, label: String, sublabel: String, bit: Int)`: CSS position class (`b-top-right`, `b-top-left`, `b-bottom-left`, `b-bottom-right`), primary label, secondary label, and gamepad button bit index.

## `CouchPadTransport` and `CouchPadRelayConfig`

**Platform:** all (`Equatable`, `Hashable`, `Sendable`). Controls how phones reach `/pad` and whether mobile browsers grant a Secure Context (`window.isSecureContext === true`) for motion and orientation sensors.

| Case | `kindName` | `providesSecureContext` | Description |
|---|---|---|---|
| `.lan` *(default)* | `"lan"` | `false` | Direct local-network HTTP and WebSocket on `httpPort`. No external server or certificates. |
| `.relay(CouchPadRelayConfig)` | `"relay"` | `true` | Opt-in HTTPS/WSS proxied through a relay you operate. CouchKit has no hosted default relay. |
| `.localTls` | `"localTls"` | `true` | Opt-in local HTTPS/WSS served on the LAN. |

`CouchPadRelayConfig` holds one validated property, `public let url: URL`, constructed with either `try CouchPadRelayConfig(url:)` or `try CouchPadRelayConfig(urlString:)` (ASCII whitespace is trimmed). Validation requires:
- an `https://` scheme;
- a non-empty host (IPv6 literals in brackets are accepted);
- an optional port in `1...65535`;
- no embedded username, password, query string (`?`), or fragment (`#`).

Invalid values throw `CouchPadTransportError.invalidRelayURL`. On a live `CouchPadServer`, `.relay` and `.localTls` only advertise a join URL and report `providesActiveSecureContext == true` after an active `CouchPadTransportBackend` is attached. See [Secure Transports](/guide/secure-transports) for widget capability checks, JS `CouchKit.configure(...)`, and explicit non-secure fallbacks.

## `CouchMicroNavTuning`

**Platform:** all (`Equatable`, `Sendable`). Tunes how `CouchMicroNavState` and `CouchInputManager` turn Siri Remote clickpad touch swipes and physical ring presses into discrete directional pulses.

All durations are in seconds. Distances are in normalized clickpad units (`-1...1` per axis).

Static presets:
- `CouchMicroNavTuning.default`: defaults listed below.
- `CouchMicroNavTuning.snappy`: `swipeThreshold: 0.36`, `repeatCooldown: 0.13` (all other fields at default).

| Field | Type | Default | Description |
|---|---|---|---|
| `deadzone` | `Double` | `0.02` | Touch magnitude (`hypot(x, y)`) at or below which the thumb is treated as lifted. |
| `swipeThreshold` | `Double` | `0.45` | Minimum dominant-axis travel from the touch anchor to emit a swipe step. |
| `axisDominance` | `Double` | `1.4` | Factor by which the dominant axis delta must exceed the perpendicular axis delta to reject diagonal wobble. |
| `repeatCooldown` | `Double` | `0.17` | Minimum seconds between consecutive swipe steps during one continuous drag. |
| `liftCooldownCredit` | `Double` | `0.09` | Seconds pulled back from the cooldown reference on thumb lift so rapid separate flicks register. |
| `ringSuppressTouchWindow` | `Double` | `0.24` | Seconds after a physical clickpad-ring press during which touch swipes are ignored. |
| `swipeSuppressRingWindow` | `Double` | `0.20` | Seconds after a touch swipe during which clickpad-ring presses are ignored. |
| `maxQueueDepth` | `Int` | `2` | Maximum buffered clickpad-ring presses held for frame-by-frame dispatch. |

## `Couch3DSurfaceConfig` <Badge type="warning" text="experimental" />

**Platform:** tvOS (`CouchKit3D` companion package). Passed to `Couch3DSurface(config:)`.

`Couch3DSurfaceConfig.Version` is an `Int`-backed enum with cases `.webgl1` (`1`) and `.webgl2` (`2`).

| Field | Type | Default | Description |
|---|---|---|---|
| `version` | `Couch3DSurfaceConfig.Version` | `.webgl2` | Requested WebGL version. `.webgl2` falls back to `.webgl1` if a WebGL 2 context cannot be created. |
| `renderScale` | `CGFloat` | `1.0` | Drawing-buffer pixels per point. `1.0` renders `1920×1080` on Apple TV (clamped to at least 1×1 px). Lower it (for example `0.75`) for heavy split-screen scenes, or use the screen's native scale for 4K. |
| `antialias` | `Bool` | `true` | WebGL `antialias` context attribute. |
| `depth` | `Bool` | `true` | WebGL `depth` buffer context attribute. |
| `stencil` | `Bool` | `false` | WebGL `stencil` buffer context attribute. |
| `preserveDrawingBuffer` | `Bool` | `false` | WebGL `preserveDrawingBuffer` context attribute. When `true`, `compositeHUD` falls back to a separate `CALayer` so HUD pixels do not accumulate. |
| `globalName` | `String` | `"gl"` | Extra JS global name where the WebGL context is published alongside `CouchKit.gl`. |
| `assetResolver` | `CouchBinaryAssets.Resolver` (`(String) -> URL?`) | `CouchBinaryAssets.bundleResolver()` | Resolves relative paths passed to `CouchKit.loadBinary` and `CouchKit.loadImageData` against `Bundle.main` (subdirectories allowed, flattened fallback; rejects absolute paths and `..`). |
| `compositeHUD` | `Bool` | `false` | Composites the 2D Canvas2D HUD into the WebGL 2 frame (zero-copy `IOSurface` sampling or changed-tile upload) instead of a separate `CALayer`. Requires single-threaded WebGL 2 and `preserveDrawingBuffer: false`; keeps the 2D HUD on CPU while active. |

See [3D with CouchKit3D](/guide/3d) for setup, JS WebGL helpers, and limitations.

## Diagnostic Environment Variables

Set these in Xcode (**Product → Scheme → Edit Scheme → Run → Arguments → Environment Variables**) or in the shell environment when profiling or isolating renderer issues on Apple TV.

| Variable | Values | Default | Effect |
|---|---|---|---|
| `COUCHKIT_METAL_CANVAS` | `0` | unset (Metal enabled) | Forces CPU CoreGraphics Canvas2D on hosts that otherwise prefer Metal. |
| `COUCHKIT_HUD_GL` | `0` | unset (honors `compositeHUD`) | Forces the 2D HUD onto a separate `CALayer` instead of WebGL 2 compositing when `Couch3DSurfaceConfig.compositeHUD` is `true`. |
| `COUCHKIT_HUD_GL_STATS` | `1` to enable; `0` or unset to disable | unset / `0` (off) | Logs per-300-frame HUD stats via `NSLog`: main-canvas back-buffer syncs, full-damage call sites, and native text draw times in `CouchKit`, plus WebGL 2 HUD composite timings, upload bytes, and zero-copy counts in `CouchKit3D`. Use an explicit `1` or `0`: an empty string enables Swift HUD sync logging in `CouchKit` while disabling WebGL C diagnostics in `CouchKit3D`. |
| `COUCHKIT_GL_MASK_RIGHT_SHIFT` | `1` or `0` | unset (auto: Apple TV HD / A8 only) | Force-enables (`1`) or force-disables (`0`) the GLSL ES 3.00 variable right-shift (`>>` / `>>=`) shader rewriter in `CouchKit3D`. Default auto-enables on Apple TV HD (A8 GPU) only. |
