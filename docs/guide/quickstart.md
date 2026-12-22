# Quickstart

This guide gets a CouchKit example running on your Mac with your phone as a controller, walks through writing your own `game.ts` or `game.js`, gates its frame budget headlessly, and installs a Release build on an Apple TV.

| Requirement | Details |
|---|---|
| Toolchain | Mac with Xcode 15+ (Swift 5.9+, macOS 13+) |
| Targets | tvOS 15+ (`CouchKit`), macOS 13+ (`couchkit-preview`, `couchkit-harness`) |
| Dependencies | Core package has zero third-party Swift or JS dependencies |
| Phones | Any modern mobile browser on the same Wi-Fi/LAN as your Mac or Apple TV |

## 0. Run an example on your Mac

No Apple TV is needed for this step — only a Mac with Xcode 15+. Clone the repository and launch the interactive showcase:

```bash
git clone https://github.com/CouchKit/CouchKit.git && cd CouchKit
swift run couchkit-preview Examples/CouchShowcase/game.ts --watch
```

The first `swift run` compiles the Swift package (subsequent runs open right away). A 1280×720 window opens and the terminal prints `CouchKit Phone Pad URL: http://<ip>:7742/pad` — press `2` in `CouchShowcase` to open the **Pads** tab with the on-screen QR code (or run `Examples/CouchPoker/game.ts` to boot straight into a QR lobby), scan from your phone on the same Wi-Fi, or play with the Mac keyboard (`WASD` / Arrows + `Space`).

All remaining commands below run from the `CouchKit` package root unless noted.

## 1. Write a game

**Start from a template.** From the CouchKit clone, create a typed game folder that already runs in the preview:

```bash
./scripts/new-game.sh ../my-game --name "My Game"
swift run couchkit-preview ../my-game/game.ts --watch
```

The folder holds `game.ts`, `couchkit.d.ts`, `tsconfig.json`, `probes.json`, and an `AGENTS.md`. It does not include an Xcode project; [step 5](#_5-ship-to-apple-tv-release-only) adds one. Pass `--template dual-stick`, `cards`, or `custom-html` for a different controller.

To write the file yourself instead, read on.

**No bundler is required** — write either plain `game.js` or single-file erasable TypeScript (`game.ts`) and run it directly:

- **TypeScript without a bundler (`game.ts`):** `couchkit-preview`, `couchkit-harness`, and `CouchKitTypeScriptPlugin` (in your Xcode build) strip erasable TypeScript (`interface`, `type` aliases, annotations, generics, `as const`, `satisfies`, `import type`, empty `export {}`) while keeping line numbers in stack traces 1:1. See [Examples/CouchDotsTS/game.ts](https://github.com/CouchKit/CouchKit/tree/main/Examples/CouchDotsTS) for a complete runnable starter.
- **Zero-build JavaScript (`game.js`):** plain JS works directly and still gets full TypeScript type checking and autocomplete with `// @ts-check` + `couchkit.d.ts`.
- **Optional build step:** if your game outgrows one file or uses runtime-emitting TypeScript (`enum`, runtime `namespace`, constructor parameter properties, decorators, or multi-file `import`s), bundle to `game.js` with `esbuild src/main.ts --bundle --format=iife --outfile=game.js --watch`.

Your script runs in JavaScriptCore on top of `couchkit-shim.js` — a browser-shaped Canvas2D shim, not a web view:

| Available on the TV | Not available on the TV |
|---|---|
| 1280×720 `CouchKit.canvas` (`getContext('2d')`), offscreen canvases, `Path2D`, `DOMMatrix` | HTML/CSS DOM layout |
| `requestAnimationFrame`, `setTimeout` / `setInterval` (frame precision), `performance.now()`, `localStorage`, `console` | Network `fetch`, `XMLHttpRequest`, or client `WebSocket` |
| `navigator.getGamepads()`, `new Image()` (base64 `data:` URLs; see [Draw a sprite](/guide/rendering-and-perf#draw-a-sprite)), `CouchKit.*` | Browser `Audio` and `AudioContext` (use `CouchKit.playSound`, `playTone`, `playFoley`) |

```js
// game.js
// @ts-check
/// <reference path="Sources/CouchKit/Resources/couchkit.d.ts" />
const ctx = CouchKit.canvas.getContext('2d');
const colors = ['#f5d365', '#5ce1ff', '#6ef57a', '#ff7396'];
/** @type {Record<number, { x: number, y: number, wasA: boolean }>} */
const players = {}; // keyed by pad.index

function frame(now) {
  ctx.fillStyle = '#0b1020';
  ctx.fillRect(0, 0, 1280, 720);

  for (const pad of navigator.getGamepads()) {
    if (!pad) continue;
    const p = (players[pad.index] ??= { x: 640, y: 360, wasA: false });
    p.x = Math.max(24, Math.min(1256, p.x + pad.axes[0] * 6));
    p.y = Math.max(24, Math.min(696, p.y + pad.axes[1] * 6));
    const a = pad.buttons[0].pressed;
    if (a && !p.wasA) { CouchKit.playFoley('confirm'); CouchKit.haptic('light', pad.index); }
    p.wasA = a;

    ctx.fillStyle = colors[pad.index % colors.length];
    ctx.beginPath();
    ctx.arc(p.x, p.y, 24, 0, Math.PI * 2);
    ctx.fill();
  }

  const url = CouchKit.padUrl(); // '' until the pad server is listening
  if (url) CouchKit.drawQR(ctx, url, 1136, 24, 120);

  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);
```

A pad's position in the `navigator.getGamepads()` array is not a player ID, because it changes when someone joins or drops, so key players by `pad.index`.

::: tip TypeScript guardrails & optional build step
`Sources/CouchKit/Resources/couchkit.d.ts` declares the full TV runtime (`CouchKit`, `CouchPadLayoutSpec` widgets, `CouchLobby`, `CouchGamepad`, and experimental `CouchKit3D` members), and `couchkit-phone.d.ts` types `window.CouchPhone` for custom phone controllers.

- **Editor guardrail (`Templates/DownstreamGame/tsconfig.json`):** set `"erasableSyntaxOnly": true` and `"noEmit": true` (TypeScript 5.8+) so your editor and `tsc --noEmit` immediately flag constructs that require bundling (`enum`, runtime `namespace`, constructor parameter properties).
- **Build-time check:** `CouchKitTypeScriptPlugin` fails the Xcode build on unsupported TS constructs, with a clickable `file:line:col: error:` message and a workaround. Run `couchkit-harness --check-ts game.ts` for the same check from the command line.
- **Optional bundler:** when you want `enum`, multi-file ES module `import`s, or npm packages, add `esbuild` or Vite — the build step is always optional until you need it.

Because `couchkit.d.ts` references TypeScript's `dom` library for Canvas2D types, check [JavaScript API → Environment (TV)](/reference/js-api#environment-tv) for which browser globals exist at runtime.
:::

## 2. Preview with hot reload

```bash
swift run couchkit-preview game.js --watch
```

This opens a 1280×720 macOS window and starts the pad server on port `7742`. After about 300 ms, the console prints the join URL:

```
CouchKit Phone Pad URL: http://192.0.2.23:7742/pad
[couchkit-preview] Watching game.js for changes
```

What `--watch` does on each save:

- Builds a new JavaScriptCore context from disk and swaps it in. Game state resets. `localStorage` is kept in memory for the whole preview session.
- Keeps the **previous** version running if the new script throws during evaluation. The error goes to stderr.
- Covers the window with the message, file, and line if the running game throws later.
- Leaves the pad server running, so connected phones keep their seats.
- Stops music, because the old context can no longer stop it.

It detects saves from editors that write atomically and rename, such as Vim, VS Code, and Xcode.

The keyboard drives gamepad slot 0:

| Keys | Gamepad |
|---|---|
| Arrows / `WASD` | `axes[0..1]` and D-pad buttons 12–15 |
| `Space` / `Enter` / `Z` | button 0 (A) |
| `X` / `Backspace` | button 1 (B) |
| `C` / `Left Shift` | button 2 (X) |
| `V` | button 3 (Y) |
| `P` / `Escape` | button 9 (Start) |

The game also receives `keydown` and `keyup` events with `key` and `code`. Preview flags: `--port`, `--title`, `--max-seats`, `--headless`, `--frames`, `--out`. See [CLI & CI](/reference/cli-and-ci#couchkit-preview).

::: tip Live reload in depth
What survives a reload, how to keep your place in the game while you iterate, and how to pair the preview with the headless harness are covered in [Live Reload & Dev Loop](/guide/live-reload).
:::

## 3. Connect a phone or iPad

Scan the QR code on screen, or open the printed URL. The phone loads `GET /pad`, opens a WebSocket, and takes the next free seat. In the preview, phones fill gamepad slots 1–3 after the keyboard (pass `--max-seats 8` to test bigger parties).

By default, phones get the built-in pad from `CouchPadConfig`: a stick, a D-pad, four face buttons, SELECT, and PAUSE. To serve a game-specific controller, describe it once at startup:

```js
CouchKit.setPadLayout({
  title: 'Dots',
  orientation: 'landscape',
  widgets: [
    { type: 'joystick', zone: 'left' },
    { type: 'buttons', zone: 'right', layout: 'grid-2x2', items: [
      { label: 'A', bit: 0, color: 'green' },
      { label: 'B', bit: 1, color: 'red' },
    ] },
  ],
});
```

Phones that are already connected pick up the new layout on their next reload. See [Gamepads & Phone Controllers](/guide/controllers) for complete recipes.

## 4. Check the frame budget headlessly

`couchkit-harness` runs the bundle against the real `CouchCanvasEngine` with no window, simulator, or Xcode UI. It writes a PNG keyframe and exits non-zero when the budget is exceeded:

```bash
swift run -c release couchkit-harness \
  --bundle game.js \
  --out-dir /tmp/game-snapshots \
  --frames 60 --measure 30 \
  --budget-avg 12 --budget-max 45
```

```
  ok   default                  avg= 0.84ms max= 1.92ms hash=4be1c0a39f2d7e15 -> /tmp/game-snapshots/frame.png
```

Exit codes: `0` pass, `1` JS exception, `2` usage error, `10` failed probe (blank frame or assertion), `11` average budget exceeded, `12` max budget exceeded. Add `--probes` for multi-scene checks and `--json` for CI. See [CLI & CI](/reference/cli-and-ci#couchkit-harness).

## 5. Ship to Apple TV (Release only)

::: tip First time deploying to Apple TV?
See [Apple TV Setup & Troubleshooting](/guide/apple-tv-setup) for wireless Xcode 15+ pairing, free Personal Team vs. Apple Developer Program signing, caching provisioning profiles for CLI deploys, and Wi-Fi troubleshooting.
:::

**Create a tvOS App project.** In Xcode, choose **File → New → Project…**, then **tvOS → App**. Choose **SwiftUI** for the interface, enter a bundle identifier that no other app uses, and select your team. Skip this step if you already have a tvOS app target.

**Add the package.** Add CouchKit via Swift Package Manager, either from GitHub (**File → Add Package Dependencies…** with `https://github.com/CouchKit/CouchKit.git`, `from: "0.5.0"`, or `branch: "main"` to track unreleased commits) or as a local checkout (**Add Local…**; the CI templates in `Templates/DownstreamGame/` assume `Packages/CouchKit`). Link the `CouchKit` library product to your tvOS app target:

```swift
// Package.swift (when declaring CouchKit as a remote dependency)
.package(url: "https://github.com/CouchKit/CouchKit.git", from: "0.5.0")
// Or track the latest unreleased commits on main:
// .package(url: "https://github.com/CouchKit/CouchKit.git", branch: "main")
```

::: warning Some features need `main` until 0.6.0 is tagged
`CouchKitTypeScriptPlugin`, the `scriptBundle` and `showsScriptErrors` parameters below, and `setTimeout` / `setInterval` on Apple TV are new in 0.6.0, which is not released yet. To use them now, depend on `branch: "main"` or a local checkout.
:::

### Bundle the script

The tvOS runtime evaluates JavaScript. `CouchCanvasConfig.scriptResource` is the script's file name without an extension (`"game"` loads `game.js`). Xcode and the plugin flatten subdirectories, so `"Scripts/game"` loads `Scripts/game.js` if the bundle has it, and `game.js` otherwise.

**For `game.js`,** add the file to your app target's **Copy Bundle Resources** phase.

**For `game.ts`,** let `CouchKitTypeScriptPlugin` generate `game.js` on every build:

1. Add `game.ts` to your app target's **Copy Bundle Resources** phase. The plugin strips every `.ts`, `.mts`, and `.cts` file in the target and ignores `.d.ts`. Add scripts as individual target members rather than inside an Xcode folder reference or SwiftPM `.copy` directory, which the plugin cannot see; the plugin emits a build warning if it finds no matching scripts.
2. In **Build Phases → Run Build Tool Plug-ins**, click **+** and choose `CouchKitTypeScriptPlugin`. Choose **Trust & Enable** if Xcode asks on the first build.
3. In **Build Settings**, set **Excluded Source File Names** (`EXCLUDED_SOURCE_FILE_NAMES`) to `*.ts *.mts *.cts`. Xcode then bundles only the generated `game.js`, not your source.

Line numbers in `game.js` match `game.ts`. Columns match too, unless non-ASCII text (such as an emoji in a comment inside a type) was erased earlier on the same line. Unsupported TypeScript or a syntax error fails the build with a clickable `error:` message at the right line. The plugin runs on your Mac and needs no Node.js.

::: tip Command-line and CI builds
`xcodebuild` cannot show the trust prompt, so pass `-skipPackagePluginValidation`.

If the build succeeds but the app has no `game.js`, Xcode did not run the plugin. In a hand-edited or generated `.xcodeproj` that uses a local CouchKit checkout, remove the `package = …` line from the `plugin:CouchKitTypeScriptPlugin` product dependency. With that line, Xcode 27.3 can skip the plugin without an error when `xcodebuild` runs outside the project folder.
:::

If a target can't use build tool plugins, strip the script in a **Run Script** phase instead. [`scripts/bundle-game-script.sh`](https://github.com/CouchKit/CouchKit/blob/main/scripts/bundle-game-script.sh) runs a prebuilt `couchkit-harness --strip-ts` and fails the build if the harness is missing:

```bash
"$SRCROOT/Packages/CouchKit/scripts/bundle-game-script.sh" \
  "$SRCROOT/game.ts" \
  "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/game.js"
```

**If a SwiftPM target owns `game.ts`,** add the plugin to that target in `Package.swift` with `plugins: [.plugin(name: "CouchKitTypeScriptPlugin", package: "CouchKit")]`. The generated `game.js` lands in the target's resource bundle, so pass that bundle to the view controller from code in the same target:

```swift
CouchGameViewController(config: cfg, audioBridge: CouchAudioEngine(), scriptBundle: .module)
```

::: details Upgrading from 0.5
CouchKit 0.5 stripped a bundled `game.ts` on the Apple TV at launch. CouchKit 0.6 does not. Follow the `game.ts` steps above. If an app still bundles raw `game.ts`, the TV shows an on-screen script error (and logs `was bundled as TypeScript source` to the device log).

- `scriptResource: "game"` needs no change, and `"game.ts"` now loads the generated `game.js`.
- Remove any Run Script phase that called `bundle-game-script.sh` or `couchkit-harness --strip-ts`, or keep it and skip the plugin. Using both writes `game.js` twice and can fail the build.
- Swift code that calls `CouchTypeScriptStripper` on the Mac must add the `CouchKitTypeScript` product and `import CouchKitTypeScript`.
:::

### Host the game

::: warning Remove Xcode's default SwiftUI `@main` file
Xcode's tvOS App template creates a SwiftUI `@main struct <AppName>App: App`. Delete that file (or remove its `@main` attribute) before adding `@main final class AppDelegate` below, otherwise Swift fails to compile due to duplicate `@main` entry points.
:::

```swift
import UIKit
import CouchKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        var pad = CouchPadConfig.default
        pad.pageTitle = "Dots"

        let cfg = CouchCanvasConfig(
            scriptResource: "game",          // game.js in the app bundle
            logTag: "Dots",
            localStoragePrefix: "dots_",
            pixelated: false,
            padConfig: pad
        )

        let win = UIWindow(frame: UIScreen.main.bounds)
        win.rootViewController = CouchGameViewController(config: cfg, audioBridge: CouchAudioEngine())
        win.makeKeyAndVisible()
        window = win
        return true
    }
}
```

`CouchGameViewController` evaluates your `shimResource` from the main bundle, or the bundled `couchkit-shim.js` if there is none. It then evaluates your script from `scriptBundle` (the main bundle by default), starts the pad server, and drives `__CK_TICK` from a `CADisplayLink`. See [Swift Configuration](/reference/configuration) for all `CouchCanvasConfig` and `CouchPadConfig` fields and defaults.

::: tip Show script errors on the TV
Script load failures (missing script or unstripped TypeScript) always appear on screen. For uncaught runtime exceptions, `showsScriptErrors` defaults to `true` in `DEBUG` builds and `false` in Release builds; pass `showsScriptErrors: true` to `CouchCanvasConfig` while you develop in Release, and turn it off before you ship.
:::

**Info.plist.** Phones connect over the local network:

```xml
<key>NSLocalNetworkUsageDescription</key>
<string>Dots runs a local controller server so phones on your Wi-Fi can join.</string>
<key>NSAppTransportSecurity</key>
<dict>
  <key>NSAllowsLocalNetworking</key>
  <true/>
</dict>
```

**Find your Apple TV identifier (`$DEVICE_ID`):**

```bash
xcrun xctrace list devices        # Xcode hardware UDID (required by xcodebuild -destination)
xcrun devicectl list devices      # CoreDevice UUID (accepted by xcrun devicectl)
```

::: tip CoreDevice UUID vs. Xcode hardware UDID
`xcrun devicectl list devices` prints a **CoreDevice UUID** (`XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX`), whereas `xcodebuild -destination "id=..."` requires the **Xcode hardware UDID** shown in **Window → Devices and Simulators** (`Identifier`) or `xcrun xctrace list devices`. `xcrun devicectl device install app --device` accepts either ID, so setting `DEVICE_ID` to the **hardware UDID** works for both commands below.
:::

**Build Release and install:**

```bash
xcodebuild -project Dots.xcodeproj -scheme Dots \
  -destination "id=$DEVICE_ID" -configuration Release \
  -derivedDataPath /tmp/Dots-ReleaseDD build -quiet

xcrun devicectl device install app --device "$DEVICE_ID" \
  /tmp/Dots-ReleaseDD/Build/Products/Release-appletvos/Dots.app
```

::: danger Never test performance on Debug
Even with Metal Canvas2D enabled by default on tvOS, Debug (`-Onone`) builds slow down Swift command encoding, JavaScriptCore bridge calls, and CoreGraphics fallbacks (text, filters, draw lists) far below 60 fps on Apple TV hardware. `CouchGameViewController` logs a warning at launch in `DEBUG`. Always deploy with `-configuration Release`. `Templates/DownstreamGame/deploy-tvos.sh` runs the harness gate first and then builds Release. See [CLI & CI](/reference/cli-and-ci#downstream-game-template).
:::

## Next steps

- [Live Reload & Dev Loop](/guide/live-reload): iterate fast with phones connected.
- [Gamepads & Phone Controllers](/guide/controllers): Bluetooth gamepads, phone layouts, phases, live patches, the lobby, and profiles.
- [Rendering & Performance](/guide/rendering-and-perf): sprite caching, telemetry, and the Canvas2D subset.
- [Swift Configuration](/reference/configuration): every `CouchCanvasConfig`, `CouchPadConfig`, and `CouchMetalCanvasConfig` option.
- [JavaScript API](/reference/js-api): every `CouchKit.*` and `CouchPhone.*` member.
