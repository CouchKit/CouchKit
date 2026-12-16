# Changelog

All notable changes to CouchKit are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html) (`0.x` pre-1.0 minor releases may include breaking changes).

## [0.3.0] - 2026-12-16

### Added
- `CouchLobbyOptions.autoReadyPhones` for `CouchKit.createLobby()`: joining phones can start marked ready without sending `couchLobby: 'ready'`. When omitted, phones auto-ready while `setPadHTML` is active and wait for `'ready'` in `setPadLayout` and default pad modes.
- `CouchKit3D` (experimental) shader queries and WebGL 2 3D textures for Three.js: `getShaderPrecisionFormat`, `getActiveAttrib` and `getActiveUniform` on WebGL 1 and 2, and `texStorage3D` / `texSubImage3D` on WebGL 2. The new bindings validate arguments and report WebGL errors or throw `TypeError` as appropriate. Shader queries return `WebGLActiveInfo` and `WebGLShaderPrecisionFormat` objects, published as globals. Fixes #7. `CouchGLShim` now also builds for the tvOS and iOS Simulator, so its tests run there.
- `Examples/ThreeFog3D`: a Three.js r187 scene on `CouchKit3D` that raymarches volumetric fog from a `Data3DTexture`, with its own tvOS project and `deploy.sh`.
- `Examples/CouchLanes`: a bowling physics prototype (fixed-step simulation, top-down debug view, harness probes and tuning suite). It has no final art, scoring UI or phone controls yet.
- `Templates/DownstreamGame/deploy-tvos.sh` supports an optional `DEVICE_LOCK` executable and `DEVICE_LOCK_HOLDER` name, with ownership checks before building and installing, so cooperating scripts that share a lock provider never deploy to the same Apple TV at once.
- Phone Gamepad Designer (docs site): controller recipe presets, including a Dual-Stick FPS preset; presets open on their controller phase; shareable designer URLs.

### Changed
- `CouchKit3D` (experimental): WebGL 2 contexts no longer pass `instanceof WebGLRenderingContext`, so Three.js r163+ recognizes them as WebGL 2. Code that used that check to detect any WebGL context should also test `instanceof WebGL2RenderingContext`.
- Tsumiki: points earned per clear with the line count in sync, a persistent entry-zone warning when the stack reaches the spawn rows, controller-specific first-round hints, a stronger ghost outline, and review fixes for menu keys and hint attribution.
- Docs site: showcase cards and pages show TV and phone motion previews, the browser play modal runs the TV next to an interactive companion phone (browser demos now support custom HTML and declarative phone layouts, pad messaging, profiles, occupant checks and visual feedback for haptic events), and the homepage audio section notes that bring-your-own tracks are supported.

### Fixed
- `CouchKit3D` (experimental) now treats any nonzero integer passed to `pixelStorei` for `UNPACK_FLIP_Y_WEBGL` or `UNPACK_PREMULTIPLY_ALPHA_WEBGL` as true.
- `CouchKit.createLobby()` no longer blocks START for phones seated through a custom `setPadHTML` page.
- An unnamed phone `lobby` widget now receives `couchPatch.lobby` updates by default (its id defaults to `'lobby'`). The runtime skips `couchPatch.lobby` in `setPadHTML` mode and rebroadcasts the current snapshot when an open lobby switches from HTML to layout mode. Pad Designer runtime ids match the new default.
- Card Night's phone header gives player names more room at a 390 px viewport, reducing truncation.

`CouchKit3D` remains experimental and is used as a local path package from a clone of this repository (`Packages/CouchKit3D`); it is not part of the tagged `CouchKit` product.

## [0.2.0] - 2026-12-09

### Added
- Built-in no-build erasable TypeScript stripping (`CouchTypeScriptStripper.swift`) for `game.ts` across tvOS, `couchkit-preview`, and `couchkit-harness` (`--check-ts`, `--strip-ts`, `--print-types`).
- Phone SDK TypeScript declarations (`couchkit-phone.d.ts`) bundled alongside updated `couchkit.d.ts`.
- Seat occupancy isolation (`CouchKit.padOccupant`, `CouchKit.sendToPad(slot, payload, { occupant })`, `padconnect` / `paddisconnect` / `padreplaced` events) across the runtime and `CouchWords` / `CouchPoker` examples.
- Experimental opt-in `Packages/CouchKit3D` WebGL 1/2 companion package with native skeletal pose kernels (`CouchKit.poseCompose`, `CouchKit.posePalette`, `CouchKit.poseEvalClip`, `CouchKit.poseBlend`, `CouchKit.poseRenormRot`) and binary asset/image decoders.
- **Tsumiki** playable showcase game (`Examples/Tsumiki/game.js`), Apple TV playtest scheme, and docs showcase page alongside erasable TypeScript examples (`CouchPoker`, `CouchWords`, `CouchSudoku`, `CouchShowcase`, `CouchDotsTS`) and five interactive browser demos on the VitePress docs site.
- AI agent scaffolding (`scripts/new-game.sh`, `skills/couchkit-game`, `skills/couchkit-phone-ui`, `Templates/DownstreamGame/tsconfig.json`, and generated `llms.txt` / `llms-full.txt`).
- Community and security documentation (`SECURITY.md`, `CONTRIBUTING.md`, `CHANGELOG.md`, GitHub issue templates), Swift Package Index manifest (`.spi.yml`), and hardened SHA-pinned CI workflows with tvOS build, `CouchKit3D` test, scaffold smoke, harness frame-budget, and PR docs gates.

### Changed
- Migrated Canvas2D bridge bindings onto the JavaScriptCore C API (`CouchFastFunction`) with dirty-rect `drawImage` damage tracking.
- Hardened `CouchPadServer` and `CouchGameCenter` concurrency for Swift 6 strict concurrency, enforced RFC 6455 mandatory client WebSocket masking and zero RSV bits, raised the HTTP header read cap to `16 KiB` (`16384` bytes), and bounded unseated pending connections (`32` by default, or `4 × maxSeats` when higher, with a `10 s` timeout).
- Overhauled the docs homepage and controller guide (`docs/guide/controllers.md`) to highlight paired Bluetooth gamepads and custom Wi-Fi phone pads, and aligned browser demo 16:9 sizing, first-click Web Audio unlock, and modal accessibility.
- Standardized remaining internal bridge and helper prefixes onto `CouchPad` / `__CK_`.

### Removed
- Removed the legacy UDP/Bonjour pad transport from `CouchPadServer` (including `CouchPadConfig.serviceType`) and `NSBonjourServices` (`_couchpad._udp`) from all `AppleTVPlaytest` plists; `CouchPadServer` now serves HTTP + WebSocket on `:7742` only.

## [0.1.0] - 2026-12-06

### Added
- Initial public preview of `CouchKit` (`CouchGameViewController`, `CouchCanvasEngine`, `CouchAudioEngine`, `CouchPadServer`, `CouchInputManager`), `couchkit-preview`, `couchkit-harness`, bundled `couchkit.d.ts`, initial playable examples, and `Templates/DownstreamGame/`.
