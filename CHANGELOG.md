# Changelog

All notable changes to CouchKit are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html) (`0.x` pre-1.0 minor releases may include breaking changes).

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
