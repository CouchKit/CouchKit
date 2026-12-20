# Architecture

CouchKit is a Swift package with three core products (plus the experimental opt-in `CouchKit3D` companion package). At runtime, `JSContext` evaluates your single-file erasable TypeScript (`game.ts`, stripped natively with 1:1 line numbers by `CouchTypeScriptStripper.swift`) or plain JavaScript (`game.js`), with optional `esbuild --bundle --format=iife` bundling for multi-file projects. `couchkit-shim.js` presents browser-shaped APIs (Canvas2D, `requestAnimationFrame`, `localStorage`, `navigator.getGamepads`, plus the `CouchKit` namespace) that bridge into native engines for drawing, audio, input, and the LAN pad server.

<svg class="ck-arch" viewBox="0 0 720 356" role="img" aria-label="CouchKit Architecture Diagram" style="width:100%;max-width:720px;height:auto;margin:14px 0 10px;display:block;">
  <defs>
    <marker id="arr" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse">
      <path d="M 0 1 L 10 5 L 0 9 z" fill="var(--vp-c-text-2)" />
    </marker>
  </defs>
  <!-- Apple TV Host Container -->
  <rect x="8" y="8" width="704" height="234" rx="14" fill="var(--vp-c-bg-soft)" stroke="var(--vp-c-divider)" stroke-width="1.5" />
  <text x="24" y="30" font-size="12" font-weight="700" letter-spacing="0.05em" fill="var(--vp-c-text-2)">APPLE TV (tvOS)  ·  CouchGameViewController (CADisplayLink @ 60 Hz)</text>

  <!-- JSContext Box -->
  <rect x="24" y="44" width="672" height="66" rx="10" fill="var(--vp-c-bg)" class="ck-arch-s-blue" stroke-width="1.5" />
  <text x="40" y="67" font-size="12.5" font-weight="700" class="ck-arch-blue">JSContext</text>
  <text x="122" y="67" font-size="12" fill="var(--vp-c-text-2)">couchkit-shim.js · Canvas2D · rAF · localStorage · CouchKit.*</text>
  <text x="40" y="92" font-size="12" font-weight="600" fill="var(--vp-c-text-1)">game.ts / game.js — single-file script</text>
  <text x="366" y="92" font-size="12" fill="var(--vp-c-text-2)">tick ↑   |   canvas · audio · input · pad ↓</text>

  <!-- Native Engines Row -->
  <rect x="24" y="134" width="158" height="92" rx="10" fill="var(--vp-c-bg)" class="ck-arch-s-mint" stroke-width="1.5" />
  <text x="36" y="156" font-size="12" font-weight="700" class="ck-arch-mint">CouchCanvasEngine</text>
  <text x="36" y="176" font-size="12" fill="var(--vp-c-text-2)">Metal + CG 2D</text>
  <text x="36" y="194" font-size="12" fill="var(--vp-c-text-2)">Metal / IOSurface</text>
  <text x="36" y="212" font-size="12" fill="var(--vp-c-text-2)">zero-copy present</text>

  <rect x="194" y="134" width="158" height="92" rx="10" fill="var(--vp-c-bg)" class="ck-arch-s-amber" stroke-width="1.5" />
  <text x="206" y="156" font-size="12" font-weight="700" class="ck-arch-amber">CouchAudioEngine</text>
  <text x="206" y="176" font-size="12" fill="var(--vp-c-text-2)">SFX + Music buses</text>
  <text x="206" y="194" font-size="12" fill="var(--vp-c-text-2)">7 foley · ducking</text>
  <text x="206" y="212" font-size="12" fill="var(--vp-c-text-2)">route recovery</text>

  <rect x="364" y="134" width="158" height="92" rx="10" fill="var(--vp-c-bg)" class="ck-arch-s-violet" stroke-width="1.5" />
  <text x="376" y="156" font-size="12" font-weight="700" class="ck-arch-violet">CouchInputManager</text>
  <text x="376" y="176" font-size="12" fill="var(--vp-c-text-2)">PS5 / Xbox / MFi</text>
  <text x="376" y="194" font-size="12" fill="var(--vp-c-text-2)">Siri Remote nav</text>
  <text x="376" y="212" font-size="12" fill="var(--vp-c-text-2)">CoreHaptics</text>

  <rect x="534" y="134" width="162" height="92" rx="10" fill="var(--vp-c-bg)" class="ck-arch-s-rose" stroke-width="1.5" />
  <text x="546" y="156" font-size="12" font-weight="700" class="ck-arch-rose">CouchPadServer</text>
  <text x="546" y="176" font-size="12" fill="var(--vp-c-text-2)">TCP :7742 HTTP+WS</text>
  <text x="546" y="194" font-size="12" fill="var(--vp-c-text-2)">QR join · phone SDK</text>
  <text x="546" y="212" font-size="12" fill="var(--vp-c-text-2)">maxSeats 1–16</text>

  <!-- Vertical connectors JSContext -> Engines -->
  <line x1="103" y1="110" x2="103" y2="132" stroke="var(--vp-c-text-2)" stroke-width="1.3" marker-end="url(#arr)" />
  <line x1="273" y1="110" x2="273" y2="132" stroke="var(--vp-c-text-2)" stroke-width="1.3" marker-end="url(#arr)" />
  <line x1="443" y1="110" x2="443" y2="132" stroke="var(--vp-c-text-2)" stroke-width="1.3" marker-end="url(#arr)" />
  <line x1="615" y1="110" x2="615" y2="132" stroke="var(--vp-c-text-2)" stroke-width="1.3" marker-end="url(#arr)" />
  <!-- CouchPadServer -> CouchInputManager -->
  <line x1="534" y1="180" x2="524" y2="180" stroke="var(--vp-c-text-2)" stroke-width="1.3" marker-end="url(#arr)" />

  <!-- Wi-Fi / LAN Connector -->
  <line x1="615" y1="226" x2="615" y2="270" class="ck-arch-s-rose" stroke-width="1.8" stroke-dasharray="4 3" marker-start="url(#arr)" marker-end="url(#arr)" />
  <text x="602" y="256" text-anchor="end" font-size="12" font-weight="600" class="ck-arch-rose">Wi-Fi / LAN (HTTP + WebSocket)</text>

  <!-- Phone / iPad Browser Box -->
  <rect x="136" y="272" width="560" height="74" rx="12" fill="var(--vp-c-bg-soft)" class="ck-arch-s-rose" stroke-width="1.5" />
  <text x="154" y="295" font-size="12.5" font-weight="700" fill="var(--vp-c-text-1)">Phone / iPad Browser (Zero-Install QR Join)</text>
  <text x="154" y="315" font-size="12" fill="var(--vp-c-text-2)">GET /pad → CouchPhone.mount()  ·  GET /couchkit-phone.js → SDK</text>
  <text x="154" y="334" font-size="12" fill="var(--vp-c-text-2)">WS: hi · ok · s (60 Hz) · m (layout / patch) · h · ping / pong</text>
</svg>

<style>
.ck-arch .ck-arch-blue { fill: #0369a1; }
.ck-arch .ck-arch-s-blue { stroke: #0369a1; }
.dark .ck-arch .ck-arch-blue { fill: #60a5fa; }
.dark .ck-arch .ck-arch-s-blue { stroke: #3b82f6; }

.ck-arch .ck-arch-mint { fill: #047857; }
.ck-arch .ck-arch-s-mint { stroke: #047857; }
.dark .ck-arch .ck-arch-mint { fill: #34d399; }
.dark .ck-arch .ck-arch-s-mint { stroke: #10b981; }

.ck-arch .ck-arch-amber { fill: #b45309; }
.ck-arch .ck-arch-s-amber { stroke: #b45309; }
.dark .ck-arch .ck-arch-amber { fill: #fbbf24; }
.dark .ck-arch .ck-arch-s-amber { stroke: #f59e0b; }

.ck-arch .ck-arch-violet { fill: #6d28d9; }
.ck-arch .ck-arch-s-violet { stroke: #6d28d9; }
.dark .ck-arch .ck-arch-violet { fill: #a78bfa; }
.dark .ck-arch .ck-arch-s-violet { stroke: #8b5cf6; }

.ck-arch .ck-arch-rose { fill: #be123c; }
.ck-arch .ck-arch-s-rose { stroke: #be123c; }
.dark .ck-arch .ck-arch-rose { fill: #f472b6; }
.dark .ck-arch .ck-arch-s-rose { stroke: #ec4899; }
</style>

## Data flow

**Frame (TV)**

1. `CADisplayLink` fires at 60 Hz and `CouchGameViewController.onFrame` drives one JS tick.
2. The shim runs every queued `requestAnimationFrame` callback.
3. Canvas2D calls cross into `CouchCanvasEngine`, which executes supported draws on Metal and falls back to CoreGraphics for the rest.
4. On tvOS, `CouchGameViewController` presents the resident Metal surface directly to a `CAMetalLayer` (zero CPU readback); on the CPU fallback path, `presentMainDrawable()` publishes its `IOSurface` zero-copy to `canvasView.layer.contents` inside a `CATransaction` with actions disabled.
5. Tick and present times feed `CouchKit.perf()`.

**Input (phone → game)**

1. The phone's `CouchPhone.mount` merges its widgets into one `{ t:'s', mx, my, rx, ry, b }` sample and sends it over the WebSocket.
2. `CouchPadServer` parses the frame on its own dispatch queue and updates the seat's `CouchPadState` under a lock.
3. Each `navigator.getGamepads()` call drains a zero-allocation typed-array poll filled by `CouchInputManager`, merging hardware controllers, active phone seats, and the Siri Remote. Metadata (`id`, `style`, `remote`) is refetched only when its version counter changes.

**Messages (both directions)**

- **Phone → TV:** `{ t:'m', … }` and seat lifecycle changes → `server.onEvent` on the main queue (`.message(slot:occupant:raw:)`, `.connect(slot:occupant:previousOccupant:)`, `.disconnect(slot:occupant:reserved:)`; `onCustomMessage(slot, raw)` also remains available for legacy message-only callers) → `CouchKit.onPadMessage(slot, data, raw, occupant)` / `onPadProfile` / `padconnect` / `paddisconnect` / `padreplaced`.
- **TV → phone:** `CouchKit.sendToPad(slot, payload, { occupant })` (with `{ occupant }` required for private per-player state) → `{"t":"m","d":payload}` to the matching WebSocket seat(s) → `CouchPhone` `onMessage` and `couchLayout` / `couchPatch`.
- **Haptics:** `CouchKit.haptic(kindOrMs, slot?)` → CoreHaptics on the targeted physical gamepad (`slot >= maxSeats`) or all controllers, plus `{"t":"h","ms":N}` to the targeted phone seat (`0..<maxSeats`) or all seats (`slot` omitted or `-1`).

## Swift API surface

See [`CouchCanvasConfig`](/guide/quickstart) for the full configuration surface and [`Gamepads & Phone Controllers`](/guide/controllers) for pad config and MicroNav tuning.

| Type | Platform | Role |
|---|---|---|
| `CouchGameViewController(config:audioBridge:surface:)` | tvOS | Drop-in host: JS boot, display link, pad server, lifecycle, `stopSession()`. The optional `surface` mounts a render layer under the 2D canvas (see [3D with CouchKit3D (experimental)](/guide/3d)). |
| `CouchRenderSurface` | tvOS | Protocol for a layer composited beneath the transparent Canvas2D view: `mount(in:)`, `install(into:)`, `present()`. |
| `CouchCanvasConfig` | tvOS | All tvOS host options (resources, storage, pads, haptics, MicroNav). |
| `CouchAudioBridge` | tvOS | JS install + background/foreground hooks; `CouchAudioEngine` conforms. |
| `CouchCanvasEngine(prefersIOSurface:)` | tvOS, macOS | Canvas2D rasterizer with zero-copy presentation and `metrics()`. |
| `CouchAudioEngine(sampleRate:)` | tvOS, macOS | Audio graph: music bus, SFX bus, foley, ducking, route recovery. |
| `CouchPadServer(config:)` | tvOS, macOS | HTTP + WebSocket pad server, phone SDK delivery. |
| `CouchPadConfig` | all | Seat count, HTTP port, default-pad buttons. |
| `CouchInputManager` | tvOS | Controller discovery, seat priority, Siri Remote nav, CoreHaptics. |
| `CouchMicroNavState` / `CouchMicroNavTuning` | all | Pure, testable Siri Remote swipe and ring-press state machine. |
| `CouchTypeScriptStripper` | all | Zero-dependency erasable TypeScript stripper with 1:1 line/column preservation and static validation. |
| `CouchKitResources` | all | Bundled shim/phone-SDK URLs and loaders. |

## Repository map

```
Package.swift        Products: CouchKit (library), couchkit-preview, couchkit-harness
Sources/             CouchKit (tvOS/macOS runtime + JS resources), CouchKitPreview, CouchKitHarness
Packages/CouchKit3D/ Opt-in WebGL surface package (separate Package.swift, experimental)
Tests/               Canvas2D parity, telemetry, audio, phone SDK, server, preview watch, MicroNav, lobby
Examples/            Sample games — one no-build game.ts each
AppleTVPlaytest/     Xcode project: playtest schemes for the examples
Templates/           DownstreamGame scaffold (AGENTS, tsconfig, pre-push hook, Release deploy)
docs/                This site (VitePress)
```

Run the tests with `swift test`.

## `Examples/` catalog

Each example is one no-build `game.ts` that runs unmodified in `couchkit-preview`, `couchkit-harness`, and `CouchGameViewController`.

| Example | What it demonstrates |
|---|---|
| `CouchPoker` | Card Night: Hold'em, Blackjack, and Gin Rummy. Private hands on phones (`{ occupant }`), `createLobby`, `onPadProfile` avatars, `hostProfile`, jazz music bed, `setMenuExitsApp`. |
| `CouchWords` | Classic 15×15 and scrolling Infinite boards. Private racks with drag-and-drop on phones (`{ occupant }`), `createLobby`, dictionary loaded with `loadText('words.txt')`. |
| `CouchShowcase` | 4-page interactive feature showcase & real-hardware stress lab: Canvas2D/filter gallery, live `setPadLayout` switcher, foley/audio soundboard, and Sprite BunnyMark + `IOSurface` color bars + Siri Remote counter. |
| `CouchSudoku` | 1–4 player co-op Sudoku: technique-graded puzzles, pencil notes, smart hints, phone number pads, `createLobby`. |
| `CouchDotsTS` | Compact zero-build erasable TypeScript starter: orb-collection arena with `createLobby`, joystick + action phone pad, `onPadProfile`, per-seat `CouchKit.haptic`, and strict `erasableSyntaxOnly` typing. |
| `web-play.html` | Single-screen browser player for the examples (`?game=CouchPoker`). Synthesizes audio via Web Audio, includes `createLobby` and keyboard/gamepad shims, and runs without the LAN pad server. |

`AppleTVPlaytest/` builds standalone example apps on Apple TV hardware: `CardNight`, `CouchWords`, and `CouchShowcase`. Set your signing team in `AppleTVPlaytest/Config/Local.xcconfig` (copy `Local.xcconfig.example`). Other examples run on Apple TV by bundling their `game.ts` (or pre-stripped `game.js`) in your own app ([Quickstart](/guide/quickstart#_5-ship-to-apple-tv-release-only)).
