# Architecture

CouchKit is a Swift package with a tvOS/macOS runtime library, a TypeScript build tool plugin, and two Mac command-line tools (plus the experimental opt-in `CouchKit3D` companion package). At runtime, `JSContext` evaluates your single-file game as JavaScript: a plain `game.js`, or the `game.js` that `CouchKitTypeScriptPlugin` strips from erasable `game.ts` at build time with 1:1 line numbers, with optional `esbuild --bundle --format=iife` bundling for multi-file projects. `couchkit-shim.js` presents browser-shaped APIs (Canvas2D, `requestAnimationFrame`, `localStorage`, `navigator.getGamepads`, plus the `CouchKit` namespace) that bridge into native engines for drawing, audio, input, and the LAN pad server.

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
  <text x="40" y="92" font-size="12" font-weight="600" fill="var(--vp-c-text-1)">game.js (built from game.ts) — one file</text>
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

See [Swift Configuration](/reference/configuration) for every public Swift configuration type, field, default, and diagnostic environment variable, and [Gamepads & Phone Controllers](/guide/controllers) for phone layout recipes.

| Type | Platform | Role |
|---|---|---|
| `CouchGameViewController(config:audioBridge:surface:)` | tvOS | Drop-in host: JS boot, display link, pad server, lifecycle, `stopSession()`. The optional `surface` mounts a render layer under the 2D canvas (see [3D with CouchKit3D (experimental)](/guide/3d)). |
| `CouchRenderSurface` | tvOS | Protocol for a layer composited beneath the transparent Canvas2D view: `mount(in:)`, `install(into:)`, `present()`. |
| `CouchCanvasConfig` | tvOS | All tvOS host options (resources, storage, pads, haptics, MicroNav). |
| `CouchAudioBridge` | tvOS | JS install + background/foreground hooks; `CouchAudioEngine` conforms. |
| `CouchCanvasEngine(prefersIOSurface:)` | tvOS, macOS | Canvas2D renderer (Metal + CoreGraphics fallback) with zero-copy presentation, `metrics()`, and `metalCanvasTelemetry()`. |
| `CouchMetalCanvasConfig` / `CouchMetalCanvasTelemetry` | tvOS, macOS | Metal Canvas2D budget settings (adaptive 32–80 MiB default) and GPU routing/readback telemetry. |
| `CouchAudioEngine(sampleRate:)` | tvOS, macOS | Audio graph: music bus, SFX bus, foley, ducking, route recovery. |
| `CouchPadServer(config:)` | tvOS, macOS | HTTP + WebSocket pad server, phone SDK delivery, and `seatStats()`. |
| `CouchPadConfig` / `CouchPadSeatStats` | all | Seat count, HTTP port, default-pad buttons, and per-seat latency/jitter telemetry. |
| `CouchInputManager` | tvOS | Controller discovery, seat priority, Siri Remote nav, CoreHaptics. |
| `CouchMicroNavState` / `CouchMicroNavTuning` | all | Pure, testable Siri Remote swipe and ring-press state machine. |
| `CouchKitResources` | all | Bundled shim/phone-SDK URLs and loaders. |
| `CouchTypeScriptStripper` (`import CouchKitTypeScript`) | macOS | Zero-dependency erasable TypeScript stripper that preserves line numbers and byte offsets, with static validation. |

## TypeScript build path

TypeScript never reaches the Apple TV. The stripper lives in `CouchKitTypeScript`, a separate target that the `CouchKit` runtime does not depend on.

| Where | What strips `game.ts` |
|---|---|
| Xcode and SwiftPM builds | `CouchKitTypeScriptPlugin` runs `CouchKitTypeScriptTool` on the Mac and bundles the generated `game.js` |
| `couchkit-preview` | In process, on launch and on every `--watch` reload |
| `couchkit-harness` | In process for `--bundle`, `--script`, `--check-ts`, and `--strip-ts` |

Inside the target, `Lexer` produces tokens, `TypeScanner` knows the type grammar, `Eraser` walks statements and expressions and blanks what TypeScript added, and `Diagnostics` formats errors and runs JavaScriptCore's syntax check. Each erased UTF-8 byte becomes one space and newlines stay put, so line numbers and byte offsets match the source. JavaScript columns match too, unless non-ASCII text was erased earlier on the same line.

## Repository map

```
Package.swift        Products: CouchKit, CouchKitTypeScript, CouchKitTypeScriptPlugin, couchkit-preview, couchkit-harness
Sources/             CouchKit (tvOS/macOS runtime + JS resources), CouchKitTypeScript (Mac stripper),
                     CouchKitTypeScriptTool, CouchKitPreview, CouchKitHarness
Plugins/             CouchKitTypeScriptPlugin (game.ts → game.js at build time)
Packages/CouchKit3D/ Opt-in WebGL surface package (separate Package.swift, experimental)
Tests/               Split targets: CouchKitTests, CouchKitTypeScriptTests, CouchKitHarnessTests,
                     CouchKitPreviewTests, plus Bench/
Examples/            Sample games and prototypes (2D no-build game.ts / game.js plus ThreeFog3D)
AppleTVPlaytest/     Xcode project: playtest schemes for CardNight, Tsumiki, CouchWords, CouchShowcase
Templates/           DownstreamGame guardrails (AGENTS, tsconfig, pre-push hook, Release deploy), NewGame files for new-game.sh
scripts/             verify (fast + --full test runner), new-game.sh, device-test/, bundle-game-script.sh
docs/                This site (VitePress)
```

Run `./scripts/verify` for the fast inner loop (`<10s` warm) or `./scripts/verify --full` for the full pre-push suite (see [CLI & CI](/reference/cli-and-ci#repo-verification-scripts-verify)).

## `Examples/` catalog

Each 2D example is a single no-build `game.ts` or `game.js` file that runs in `couchkit-preview`, `couchkit-harness`, and `CouchGameViewController`. `swift build --package-path Examples` builds the TypeScript ones through `CouchKitTypeScriptPlugin`. `ThreeFog3D` is a multi-file 3D reference using `CouchKit3D`.

| Example | What it demonstrates |
|---|---|
| `CouchPoker` | Card Night: Hold'em, Blackjack, and Gin Rummy. Private hands on phones (`{ occupant }`), `createLobby`, `onPadProfile` avatars, `hostProfile`, jazz music bed, `setMenuExitsApp`. |
| `Tsumiki` | Modern and classic 1–2P block-stacker (`game.js`): Focus Mode, reactive pentatonic music (`audioTime`, `audioEpoch`, `cancelVoices`, `duckMusic`), adaptive 4/8-way phone pads, `createLobby`. |
| `CouchWords` | Classic 15×15 and scrolling Infinite boards. Private racks with drag-and-drop on phones (`{ occupant }`), `createLobby`, dictionary loaded with `loadText('words.txt')`. |
| `CouchShowcase` | 4-page interactive feature showcase & real-hardware stress lab: Canvas2D/filter gallery, live `setPadLayout` switcher, foley/audio soundboard, and Sprite BunnyMark + `IOSurface` color bars + Siri Remote counter. |
| `CouchSudoku` | 1–4 player co-op Sudoku: technique-graded puzzles, pencil notes, smart hints, phone number pads, `createLobby`. |
| `CouchDotsTS` | Compact erasable TypeScript starter (no bundler): orb-collection arena with `createLobby`, joystick + action phone pad, `onPadProfile`, per-seat `CouchKit.haptic`, and strict `erasableSyntaxOnly` typing. |
| `CouchLanes` | Physics prototype (`game.ts`) paired with a 19-probe `probes.json` suite for deterministic `couchkit-harness` testing. |
| `ThreeFog3D` | Experimental 3D WebGL 2 reference (`src/main.js` + `tvos/` Xcode project) rendering Three.js under `CouchKit3D` with a 2D HUD overlay and adaptive quality stepping. |
| `web-play.html` | Single-screen browser player for the 2D examples (`?game=CouchPoker`). Synthesizes audio via Web Audio, includes `createLobby` and keyboard/gamepad shims, and runs without the LAN pad server. |

`AppleTVPlaytest/` builds standalone example apps on Apple TV hardware: `CardNight`, `Tsumiki`, `CouchWords`, and `CouchShowcase`. Set your signing team in `AppleTVPlaytest/Config/Local.xcconfig` (copy `Local.xcconfig.example`). Other 2D examples run on Apple TV by adding their `game.ts` and `CouchKitTypeScriptPlugin` to your own app target ([Quickstart](/guide/quickstart#_5-ship-to-apple-tv-release-only)).
