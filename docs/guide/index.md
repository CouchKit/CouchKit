# What is CouchKit

CouchKit is an MIT-licensed Swift package that runs single-file erasable TypeScript (`game.ts`, stripped to JavaScript by CouchKit's own tools with no bundler or Node.js) or plain JavaScript (`game.js` with full `couchkit.d.ts` typing via `// @ts-check`) natively on Apple TV (`tvOS 15+`). Your script draws the shared 1280×720 screen through a Metal-accelerated Canvas2D engine with CoreGraphics fallback (or experimental opt-in WebGL via [CouchKit3D](/guide/3d)), synthesizes tactile audio and music in code, and reads every controller through `navigator.getGamepads()`. Guests in the living room join by scanning an on-screen QR code — the Apple TV serves the controller page directly to their phone browser over local Wi-Fi with zero app install.

## Is CouchKit right for your game?

| Dimension | Sweet spot | Hard ceiling / Not a fit |
|---|---|---|
| **Players** | 1–16 players; 4 phone seats by default (phones, iPads, Siri Remote, DualSense/Xbox/MFi), expandable up to 16 seats for party and card games | More than 16 seats (`maxSeats` is clamped to `1...16`), or more than ~4 simultaneous Bluetooth gamepads on Apple TV hardware |
| **Visuals** | 2D card, board, party, trivia, puzzle, and stylized arcade games | Heavy 3D scenes in core CouchKit (experimental opt-in [CouchKit3D](/guide/3d) adds WebGL 1/2 via a clone-based binary dependency) or full-screen CPU particle shaders |
| **Rendering** | 1280×720 Canvas2D with cached offscreen sprites (~4–10 ms/frame), CSS `ctx.filter`, SVG `Path2D`, CoreText fonts, and `DOMMatrix` | Many uncached `ctx.filter` or `shadowBlur` draws every frame at 60 fps (cache filtered sprites, or set `preferredFramesPerSecond: 30`) |
| **Networking** | Zero-install local Wi-Fi phone controllers (`HTTP` + `WebSocket` on LAN; LAN-only unless you enable the [relay transport](/guide/secure-transports) for motion sensors) | Internet multiplayer, cloud matchmaking, or untrusted public networks (see [Security & App Store Review](/guide/security-and-fit)) |
| **Game code** | Single-file erasable TypeScript with no bundler (`game.ts`, stripped by the Mac preview and by `CouchKitTypeScriptPlugin` in Xcode) or plain `game.js` with `// @ts-check` against bundled `couchkit.d.ts` — plus optional `esbuild` bundling for multi-file projects | Multi-gigabyte asset packs or native C++/Unity plugins |

::: tip Scaling from 4 to 16 players
Seat capacity comes from `CouchPadConfig.maxSeats` (default `4`, clamped to `1...16`). Pass `CouchPadConfig(maxSeats: 8)` in Swift or `--max-seats 8` to `couchkit-preview` to test larger party rooms with phones.
:::

## What runs on the TV vs. on phones

Apple TV has no system `WKWebView`, so CouchKit splits the two screens cleanly:

| Available on the TV (`JavaScriptCore`) | Not available on the TV |
|---|---|
| 1280×720 `CouchKit.canvas` (`getContext('2d')`), offscreen canvases, `Path2D`, `DOMMatrix`, `new Image()` (`data:` URLs) | HTML/CSS DOM layout (`document.body.appendChild` is a no-op) |
| `requestAnimationFrame`, `performance.now()`, `localStorage` (with optional iCloud KVS sync) | `fetch`, `XMLHttpRequest`, or outbound `WebSocket` |
| `navigator.getGamepads()` merging Wi-Fi phones, Siri Remote, DualSense, Xbox, and MFi pads | Browser `Audio` files and elements (use `CouchKit.playSound`, `playMusic`) |
| `setTimeout` / `setInterval` with frame precision; they pause with the app | Loading images by filename or HTTP URL |
| `CouchKit.*` — QR drawing, JSON phone layouts, live phone patches, procedural audio/foley, lobby, haptics, Game Center | Browser `AudioContext` (use `CouchKit.playFoley`, `playTone`, `playNoise`, `playSound`, `playMusic`) |

Connected **phones and iPads** load `http://<tv-ip>:7742/pad` in real Safari or Chrome by default (LAN-only unless you enable the [relay transport](/guide/secure-transports)), so custom phone controller UIs (`setPadHTML` or `CouchPhone.defineWidget`) have full HTML, CSS, and Web Audio support — plus `navigator.vibrate` on Android, iPhone Taptic Engine ticks (`<input type="checkbox" switch>` in Safari 17.4+ / iOS 18+) on local taps with an automatic Web Audio + accent-ring fallback for async TV pulses, and Screen Wake Lock or motion/tilt sensors when you opt into a secure transport (`relay` or `localTls`).

## Next steps

- **[Quickstart →](/guide/quickstart)** — clone the repo, run an example on your Mac in one command (no Apple TV required), and write your first `game.ts` or `game.js`.
- **[Showcase →](/showcase/)** — play five complete CouchKit games in your browser and inspect how each one is built.
