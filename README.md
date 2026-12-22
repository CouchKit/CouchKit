# <img src="docs/public/logo.svg" width="36" height="36" align="absmiddle" alt="" /> CouchKit

Build multiplayer Apple TV games in TypeScript or JavaScript with zero third-party dependencies in the core runtime. Write one game for the big screen — friends scan an on-screen QR code and play from their phone browser over local Wi-Fi with no app install (LAN-only unless you enable the [relay transport](docs/guide/secure-transports.md) for motion sensors).

**[Play 5 demos in your browser →](https://couchkit.github.io/showcase/)** · **[Documentation](https://couchkit.github.io/)** · **[Quickstart](docs/guide/quickstart.md)**

<a href="https://couchkit.github.io/showcase/">
  <img src="docs/public/images/card-night.webp" alt="Card Night running on CouchKit's native Apple TV renderer with QR phone join" width="1280" />
</a>

## Try it on your Mac

Requires **macOS 13+ with Xcode 15+** — no Apple TV needed to preview with real phones on your Wi-Fi:

```bash
git clone https://github.com/CouchKit/CouchKit.git && cd CouchKit
swift run couchkit-preview Examples/CouchPoker/game.ts --watch
```

Scan the on-screen QR code from any phone on the same Wi-Fi (or play with keyboard arrows + `Space`). To start your own game, run `./scripts/new-game.sh ../my-game --name "My Game"`. You can also gate frame budgets headlessly and run the repo verification suite:

```bash
# Headless native frame-budget & snapshot check
swift run -c release couchkit-harness --bundle Examples/CouchPoker/game.ts \
  --out-dir /tmp/snapshots --budget-avg 12 --budget-max 45

# Fast repo loop (<10s warm): parallel CouchKitTests + JS syntax + web-play.html sync (+ npm run check when node_modules is installed)
./scripts/verify

# Full pre-push suite: all split Swift targets, CouchKit3D, device-test Python tests, tvOS Release build, git diff --check
npm ci && ./scripts/verify --full
```

Optional environment variables: set `COUCHKIT_SCRATCH_PATH` to point SwiftPM at a custom scratch directory (`CouchKit3D` uses `<path>-3d`) and `COUCHKIT_DERIVED_DATA` to override `xcodebuild -derivedDataPath` in `--full`. Pass `--skip-js` to skip standalone JS/TS checks.

## Playable Examples

Each 2D example is a single `game.ts` or `game.js` file, with no bundler, that runs in `couchkit-preview`, `couchkit-harness`, and on Apple TV.

| Example | Highlights | Links |
|---|---|---|
| **Card Night** (`CouchPoker`) | Texas Hold'em, Blackjack, and Gin Rummy; private hold-to-peek phone cards, `createLobby`, avatars, jazz loop | [Play in browser](https://couchkit.github.io/showcase/card-night) · [`game.ts`](Examples/CouchPoker/game.ts) |
| **Tsumiki** | Modern and classic 1–2P block-stacker; Focus Mode, reactive pentatonic music, adaptive 4/8-way phone pads | [Play in browser](https://couchkit.github.io/showcase/tsumiki) · [`game.js`](Examples/Tsumiki/game.js) |
| **CouchWords** | Classic 15×15 and scrolling Infinite crossword boards; private drag-and-drop phone racks, built-in dictionary | [Play in browser](https://couchkit.github.io/showcase/couch-words) · [`game.ts`](Examples/CouchWords/game.ts) |
| **CouchSudoku** | 1–4 player co-op Sudoku with simultaneous phone cursors, pencil notes, and smart hints | [Play in browser](https://couchkit.github.io/showcase/couch-sudoku) · [`game.ts`](Examples/CouchSudoku/game.ts) |
| **CouchShowcase** | 4-page interactive feature tour & real Apple TV hardware stress lab (Canvas2D, live pad switcher, foley, BunnyMark) | [Play in browser](https://couchkit.github.io/showcase/couch-showcase) · [`game.ts`](Examples/CouchShowcase/game.ts) |
| **CouchDotsTS** | Compact erasable TypeScript starter (no bundler) with lobby, joystick + action pad, profiles, and per-seat haptics | [`game.ts`](Examples/CouchDotsTS/game.ts) |
| **CouchLanes** *(prototype)* | Physics prototype with a 19-probe `probes.json` deterministic harness suite | [`game.ts`](Examples/CouchLanes/game.ts) |
| **ThreeFog3D** *(experimental 3D)* | WebGL 2 + Three.js reference app using `CouchKit3D` with a 2D HUD overlay and its own tvOS Xcode project | [`ThreeFog3D/`](Examples/ThreeFog3D) |
| **Browser player** | Single-screen browser runner powering the live showcase demos (`?game=CouchPoker`) | [`web-play.html`](Examples/web-play.html) |

## Products & Packages

tvOS has no `WKWebView`, so CouchKit provides a native Canvas2D + JavaScriptCore runtime with Metal rendering and CoreGraphics fallback, procedural `AVAudioEngine` foley, MFi / DualSense / Xbox / Siri Remote input with CoreHaptics, and a built-in LAN HTTP + WebSocket controller server (`:7742`, 4 seats by default, up to 16).

| Product | Platform | Role |
|---|---|---|
| `CouchKit` | tvOS 15+, macOS 13+ | Core zero-dependency runtime: `CouchGameViewController`, `CouchCanvasEngine`, `CouchAudioEngine`, `CouchPadServer`, `CouchInputManager`, bundled shims & `.d.ts` |
| `CouchKitTypeScriptPlugin` | Build tool plugin (runs on the Mac) | Strips erasable `game.ts` to `game.js` during Xcode and SwiftPM builds with 1:1 line numbers; no Node.js |
| `CouchKitTypeScript` | macOS 13+ | `CouchTypeScriptStripper` library behind the plugin and the two CLIs, for custom Mac tooling. Do not link it into a tvOS app |
| `couchkit-preview` | macOS 13+ | Live-reload desktop window (`--watch`) with real LAN phone controllers. Draws with the CoreGraphics renderer, not Metal |
| `couchkit-harness` | macOS 13+ | Headless PNG snapshots, `--check-ts` / `--strip-ts` / `--print-types`, and CI frame-budget gate (`--json`) |
| `CouchKit3D` *(experimental)* | tvOS 15+ (`Packages/CouchKit3D/`) | Experimental opt-in WebGL 1/2 companion package composited beneath the 2D HUD (separate `Package.swift`; core `CouchKit` stays zero-dependency) |

## Install (Swift Package Manager)

Add `CouchKit` in your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/CouchKit/CouchKit.git", from: "0.5.0"),
],
targets: [
    .target(
        name: "MyTVGame",
        dependencies: [
            .product(name: "CouchKit", package: "CouchKit"),
        ]
    ),
]
```

Or in Xcode: **File → Add Package Dependencies…** and enter `https://github.com/CouchKit/CouchKit.git` (minimum version `0.5.0`, or track `branch: "main"` for unreleased commits).

`CouchKitTypeScriptPlugin` and the `CouchKitTypeScript` library arrive in 0.6.0, which is not tagged yet. To use them now, depend on `branch: "main"`.

> **Experimental 3D (`CouchKit3D`):** `Packages/CouchKit3D` is an experimental opt-in package that depends on core `CouchKit` via `path: "../.."`. To use it, clone this repository and add `Packages/CouchKit3D` as a local Swift package — see [`Packages/CouchKit3D/README.md`](Packages/CouchKit3D/README.md).

## Host in an Apple TV app

```swift
import UIKit
import CouchKit

var pad = CouchPadConfig.default
pad.pageTitle = "My Game"
let cfg = CouchCanvasConfig(
    scriptResource: "game",   // game.js in the app bundle
    pixelated: false,         // smooth scaling; true is for pixel art
    padConfig: pad
)
window.rootViewController = CouchGameViewController(config: cfg, audioBridge: CouchAudioEngine())
```

Writing `game.ts`? Add it to the app target and add `CouchKitTypeScriptPlugin` under **Build Phases → Run Build Tool Plug-ins**. Each build strips it to `game.js`; the tvOS runtime only evaluates JavaScript. See [Bundle the script](docs/guide/quickstart.md#bundle-the-script).

Always deploy to Apple TV with `-configuration Release`. Metal Canvas2D is the default on tvOS, but Debug (`-Onone`) builds still stall Swift command encoding, JavaScriptCore bridge calls, and CoreGraphics fallbacks well below 60 fps. You can test wirelessly on your own Apple TV with a free Personal Apple Account (see [Apple TV Setup](docs/guide/apple-tv-setup.md)).

## Documentation

Browse the full VitePress site at **[couchkit.github.io](https://couchkit.github.io/)** or read the source in [`docs/`](docs/index.md):

| Guide / Reference | Covers |
|---|---|
| [Quickstart](docs/guide/quickstart.md) | No-build `game.ts` / `game.js` → hot-reload preview → phone pads → budget gate → Release tvOS deploy |
| [Building with AI Agents](docs/guide/ai-agents.md) | `llms.txt` / `llms-full.txt`, [`AGENTS.md`](AGENTS.md), [`skills/`](skills/), `./scripts/new-game.sh`, `couchkit-harness --json` |
| [Live Reload & Dev Loop](docs/guide/live-reload.md) | `couchkit-preview --watch`: what survives a reload, crash-safe rollback, phone playtesting |
| [Apple TV Setup & Troubleshooting](docs/guide/apple-tv-setup.md) | Wireless Xcode pairing, signing/provisioning, CLI installs, Wi-Fi & firewall fixes |
| [Gamepads & Phone Controllers](docs/guide/controllers.md) | Bluetooth gamepads, Siri Remote, `CouchKit.setPadLayout`, `setPadHTML`, phases, `createLobby`, profiles |
| [Secure Transports](docs/guide/secure-transports.md) | Opt-in `relay` and `localTls` transports via `CouchKit.configure()`, widget capability checks, loud failures, explicit fallbacks |
| [Audio & Foley](docs/guide/audio-and-foley.md) | `CouchAudioEngine`, foley presets, ducking, built-in jazz loop, route recovery |
| [Rendering & Performance](docs/guide/rendering-and-perf.md) | `CouchCanvasEngine`, Metal + CoreGraphics Canvas2D, typography, sprite caching, `IOSurface`, `CouchKit.perf()` |
| [Saves, Profiles & Game Center](docs/guide/saves-and-game-center.md) | `localStorage` + iCloud sync, phone profiles, leaderboards & achievements |
| [3D with CouchKit3D](docs/guide/3d.md) | Experimental opt-in WebGL 1/2 surface, HUD compositing, memory & pose helpers |
| [Testing on Apple TV](docs/guide/testing-on-apple-tv.md) | Device test kit: real-TV golden frames, perf A/B against `main`, 4-phone pad load, memory soak, issue bundles |
| [Security, Fit & App Store](docs/guide/security-and-fit.md) | LAN trust model, hard ceilings, genre fit, App Store submission checklist |
| [JavaScript API](docs/reference/js-api.md) | Every `CouchKit.*` and `CouchPhone.*` member |
| [Swift Configuration](docs/reference/configuration.md) | `CouchCanvasConfig`, `CouchMetalCanvasConfig`, `CouchPadConfig`, `CouchPadTransport`, `CouchMicroNavTuning`, `Couch3DSurfaceConfig`, diagnostic env vars |
| [Wire Protocol](docs/reference/wire-protocol.md) | HTTP and WebSocket messages, seats, token reclaim |
| [CLI & CI](docs/reference/cli-and-ci.md) | `couchkit-preview`, `couchkit-harness`, `scripts/verify`, `Templates/DownstreamGame/` |
| [Architecture](docs/architecture.md) | Swift ↔ JSC ↔ phone flow, repo map, and examples |

To run the documentation site locally:

```bash
cd docs
npm run dev     # local docs server with search
npm run build   # static site → docs/.vitepress/dist
```

## Community & Security

- **Security:** See [SECURITY.md](SECURITY.md) for the LAN trust model, payload limits, occupant isolation, and private vulnerability reporting.
- **Contributing:** See [CONTRIBUTING.md](CONTRIBUTING.md).
- **Changelog:** See [CHANGELOG.md](CHANGELOG.md).

## License

MIT — see [LICENSE](LICENSE).
