# Changelog

All notable changes to CouchKit are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html) (`0.x` pre-1.0 minor releases may include breaking changes).

## [Unreleased]

### Added
- `CouchKit3D` (experimental) compressed textures: `getExtension` and `getSupportedExtensions` expose driver-supported `WEBGL_compressed_texture_etc`, `WEBGL_compressed_texture_astc` (with `getSupportedProfiles()`), `WEBGL_compressed_texture_pvrtc`, and `WEBGL_compressed_texture_etc1`; `getParameter(COMPRESSED_TEXTURE_FORMATS)` reports enabled formats; `compressedTexImage2D` and `compressedTexSubImage2D` (WebGL 1 & 2) and `compressedTexImage3D` and `compressedTexSubImage3D` (WebGL 2) support typed-array views (`srcOffset`/`srcLengthOverride`) and `PIXEL_UNPACK_BUFFER` uploads with WebGL size and alignment validation, enabling Three.js `CompressedTexture`.
- `CouchKit3D` (experimental) render-target calls: `copyTexImage2D` and `copyTexSubImage2D` on WebGL 1 and 2. On WebGL 2 only, `framebufferTextureLayer`, `copyTexSubImage3D`, `clearBufferiv`, `clearBufferuiv`, `clearBufferfi`, `invalidateFramebuffer` and `invalidateSubFramebuffer`. Three.js `WebGL3DRenderTarget`, `WebGLArrayRenderTarget`, `copyFramebufferToTexture`, `copyTextureToTexture` and integer render-target clears now work. Copies that read their own destination raise `INVALID_OPERATION`. `clearBufferfv` now checks its value count and the color buffer's type.

## [0.4.0] - 2026-12-16

### Added
- `CouchKit.setFrameRate(fps)` sets the frame rate at runtime and returns the rate applied, or `null` when the request is refused. Requests snap to an even divisor of the display rate, capped at 60: 15, 20, 30 or 60 on a 60 Hz TV, 25 or 50 on a 50 Hz output. Ties round up. `setFrameRate(0)` restores the configured startup rate. The main thread applies the latest requested rate, so a newer request supersedes any earlier one still pending. `couchkit-preview` and `couchkit-harness` snap the same way; the browser player returns `null`.
- A 12-voice polyphonic pool for `CouchKit.playSound(name, volume?, { priority })`. When every voice is busy, a new sound with a lower priority than all active voices is dropped; otherwise it steals the lowest-priority voice, the oldest first among ties. `CouchKit.stopSound(name?)` stops one sample's voices, or every pool voice when called with no name or `null`. The pool is native-only; in the browser player both calls are safe no-ops. Swift hosts get `playSound(name:volume:priority:)` and `stopSound(name:)` on `CouchAudioEngine`, and existing two-argument `playSound(name:volume:)` calls still work.
- `CouchControllerFamily` and `CouchKit.gamepadFamily(slot?)`. Every `navigator.getGamepads()` entry also has a `family` field (`'dualsense'`, `'dualshock'`, `'xbox'`, `'switch'`, `'siri_remote'`, `'keyboard'` or `'generic'`), so games can show platform-native button glyphs. The Swift classifier and both JS classifiers share test vectors.
- Native frame telemetry: `CouchKit.perf()` and the harness JSON report `avgRasterMs`, `avgSurfaceWaitMs`, `surfaceWaitCount` and `surfaceFallbackCount`. Per-probe harness averages start at zero, and a nested `CouchKitHarness.budget()` call is rejected. Swift hosts can turn on `frameTimingEnabled`, read `CanvasFrameTiming` through `frameTiming()`, take a window with `consumeFrameTimingWindow(frames:)` and reset the counters with `resetFrameTiming()`.
- Opt-in secure pad transports. `CouchKit.configure({ transport })` accepts `'lan'` (the default), `'relay'` or `'localTls'`, and `CouchKit.config()` returns the resolved, frozen config. Secure-only phone widgets (motion, orientation) declare `requires: ['secureContext']` with an optional non-secure `fallback`. The runtime and `couchkit-harness` validate declarative layouts, including per-seat `couchLayout` overrides, and report loudly when a layout needs a secure context its transport can't provide. Harness JSON lists them in `layoutErrors`, with suggested fixes. The phone SDK adds typed custom widget registration (`CouchPhoneWidgetRegistry`), optional capability metadata for `defineWidget`, `widgetRequirements()` and `isSecureContext()`. There is no hosted default relay: `'relay'` requires an explicit `relay: { url }` for a relay you operate, and `configure` throws without one. The stock tvOS controller and `couchkit-preview` attach no secure backend, so secure modes there report `secureContext: false` and an empty `padUrl()`; custom Swift hosts can attach an active `CouchPadTransportBackend` to their own `CouchPadServer`. `couchkit-harness` and the browser player report the declared transport's capability. Swift hosts can set `CouchPadConfig.transport`, attach a backend with `CouchPadServer.setTransportBackend(_:)` and check layouts with `CouchPadLayoutValidator.validate`, which returns `CouchPadLayoutIssue` values. See the new Secure Transports guide.
- `CouchKit3D` (experimental) adds the WebGL 2 calls that Three.js `UniformsGroup` materials and `readRenderTargetPixelsAsync` need: uniform buffers (`bindBufferBase`, `bindBufferRange`, `getUniformBlockIndex`, `uniformBlockBinding`, `getActiveUniformBlockParameter`, `getActiveUniformBlockName`, `getUniformIndices`, `getActiveUniforms`), sync objects (`fenceSync`, `clientWaitSync`, `waitSync`, `deleteSync`, `isSync`, `getSyncParameter`; `clientWaitSync` accepts only a timeout of 0), `getBufferSubData`, and the 7- and 8-argument `readPixels` overloads with `PIXEL_PACK_BUFFER` offsets and WebGL's argument checks. `WebGLSync` is available globally. `waitSync` validates arguments only. `PACK_ALIGNMENT` applies, but `PACK_ROW_LENGTH`, `PACK_SKIP_PIXELS` and `PACK_SKIP_ROWS` are ignored. Queries, samplers and transform feedback remain unsupported.

### Changed
- The no-build TypeScript stripper accepts chained postfix type operators in expression position: `x as const satisfies T`, `x as unknown as T`, `x! as T`, `x!! as T` and `x! satisfies T`. `typeof import("m")` in a type is now fully erased; before, `("m")` was left in place and ran as a call. Generic calls after a non-null assertion (`f!<T>(x)`) are still not erased.
- **Breaking:** The TypeScript stripper now rejects ambiguous `<` comparisons after `as` or `satisfies`, unterminated type arguments, and closing angle tokens that also consume operator text (`x as N<1>> -3`). Parenthesize the cast (`(x as T) < y`). A following line starting with `[`, `(`, `.`, `?.` or a template can also trigger an error unless the operand ends in postfix `++` or `--`. Add an explicit statement terminator where appropriate.
- **Breaking for LAN motion layouts:** the phone `tilt` widget now requires a secure context. A LAN layout that uses `tilt` must set `fallback: 'drag'` to keep the touch steering wheel. Without it, the phone shows an alert card, the TV shows a developer error overlay, and `couchkit-harness` fails with exit code 10.
- tvOS now snaps `CouchCanvasConfig.preferredFramesPerSecond` at startup with the same rules as `setFrameRate`, so a configured 10 fps starts at 15 on a 60 Hz display.
- A successful `couchkit-preview` reload now stops active sample sounds and resets to 60 fps and the LAN transport unless the new script sets them again. Retained pad layouts are revalidated.
- `CouchKit3D` (experimental) validates texture uploads strictly, following the WebGL rules. For supported client-memory pixel types, a mismatched or too-short view raises `INVALID_OPERATION` and uploads nothing. WebGL 2 adds byte-offset uploads from a bound `PIXEL_UNPACK_BUFFER` in `texImage2D`, `texSubImage2D` and `texImage3D`, and flipped 2D uploads handle padded rows and trailing bytes correctly. **Breaking (migration):** code that relied on the old lenient behaviour must change. For client-memory pixel uploads, use a typed array that matches `type`:
  - a raw `ArrayBuffer` throws `TypeError`, and a `DataView` raises `INVALID_OPERATION`;
  - on WebGL 1, a trailing `srcOffset` is ignored, so pass `subarray()` instead;
  - on WebGL 2, allocating with `null` plus any `srcOffset` throws `TypeError`, so omit the offset;
  - `texImage3D` with typed-array data needs `UNPACK_FLIP_Y_WEBGL` and `UNPACK_PREMULTIPLY_ALPHA_WEBGL` turned off.
  The six- and seven-argument 2D forms still accept ImageData-like sources. The exact rules are in the 3D guide's typed-array uploads section.
- **Breaking:** `CouchKit3D` (experimental) WebGL 1 and 2 `readPixels` now require a matching typed array large enough for the aligned rows. A mismatched or short view or `DataView` raises `INVALID_OPERATION`. A raw `ArrayBuffer` or missing required argument throws `TypeError`. On WebGL 2, argument seven can instead be a byte offset into a bound `PIXEL_PACK_BUFFER`. Argument eight is an element offset into a destination view.
- `ThreeFog3D` now uses static 64³ fog and adaptive quality, with `-tf_quality` and `-tf_fog_steps` overrides. The fog scene gains performance reporting (`-tf_seconds`) and memory soak mode (`-tf_soak`, `-tf_soak_gc`, `-tf_soak_no_churn`).

`CouchKit3D` remains experimental and is used as a local path package from a clone of this repository (`Packages/CouchKit3D`); it is not part of the tagged `CouchKit` product.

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
