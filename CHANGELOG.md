# Changelog

All notable changes to CouchKit are documented in this file.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html) (`0.x` pre-1.0 minor releases may include breaking changes).

## [0.6.0] - Unreleased

### Added
- `CouchKitTypeScriptPlugin`, a SwiftPM build tool plugin for Xcode app targets and SwiftPM targets. It strips each `.ts`, `.mts`, and `.cts` file in the target to a bundled `.js` file at build time, ignores `.d.ts`, keeps line numbers and UTF-8 byte offsets 1:1, and reports unsupported TypeScript and JavaScript syntax errors as clickable `file:line:col: error:` diagnostics. It has no Node.js or third-party dependency.
- `CouchKitTypeScript`, a Mac library product containing `CouchTypeScriptStripper` and `CouchTypeScriptError`, for custom tooling. `couchkit-preview` and `couchkit-harness` now link it; live `.ts` reload, `--check-ts`, and `--strip-ts` work as before.
- `CouchGameViewController(scriptBundle:)`, which loads the game script and `CouchKit.loadText` files from a bundle other than `Bundle.main`. Pass `.module` when a SwiftPM target owns the script.
- `CouchGameViewController(configureContext:)` and `CouchJSBridge.bootContext(_:shimSource:shimURL:configureContext:evaluateScript:)`, allowing host apps to register custom native JS bindings after the shim and render surface install and before the game script runs.
- `Examples/Package.swift`, which builds every TypeScript example through the plugin (`swift build --package-path Examples`).
- `setTimeout`, `setInterval`, `clearTimeout`, and `clearInterval` on the TV runtime. Callbacks run at the start of a frame and pause while the app is in the background. A callback that throws does not stop the others.
- `CouchCanvasConfig.showsScriptErrors` (default `true` in `DEBUG`, `false` in Release), which covers the game with the message, file, and line of an uncaught script exception, in Release builds too. Script load failures always show the overlay. `couchkit-preview` always shows it.
- `CouchScriptError`, `CouchJSBridge.installExceptionHandler(into:showsOverlay:shimName:onError:)`, and `CouchJSBridge.showScriptError(_:in:)` for custom hosts.
- `CouchTypeScriptError.syntaxError`, for scripts JavaScriptCore cannot parse.
- `Audio`, `AudioContext`, `WebSocket`, and `XMLHttpRequest` now exist on the TV runtime and throw an error that names the CouchKit replacement. Code that tests for them with `typeof` or `window.AudioContext` now finds them.

### Changed
- **Breaking (TypeScript on tvOS):** the `CouchKit` library no longer contains the TypeScript stripper, and `CouchGameViewController` evaluates only JavaScript. An app that bundles raw `game.ts` logs an error and runs no script until you add the plugin.
- **Breaking (Swift API):** `CouchTypeScriptStripper` and `CouchTypeScriptError` moved from `CouchKit` to `CouchKitTypeScript`.
- `CouchCanvasConfig.scriptResource` now defaults to `"game"` (matching the docs and examples), and values ending in `.ts`, `.mts`, or `.cts` load the generated `.js` file. A name with a subdirectory, such as `"Scripts/game"`, also matches a `game.js` that the build flattened into the bundle root.
- `CouchKitTypeScriptPlugin` emits a build warning when a target has no `.ts`, `.mts`, or `.cts` scripts (for example, when scripts live inside a folder reference or SwiftPM `.copy` directory).
- `scripts/bundle-game-script.sh` strips only with a prebuilt `couchkit-harness`. It no longer falls back to Node.js or to copying raw `.ts`; without a harness it removes the old output and fails the build. It refuses to run when the source and destination are the same file.
- `Templates/DownstreamGame/deploy-tvos.sh` drops `STRIPPED_OUT`, passes `-skipPackagePluginValidation` to `xcodebuild`, and stops before installing if a `.ts` game did not produce a nonempty `.js` of the same name or if the app contains raw TypeScript source.
- `AppleTVPlaytest` bundles its TypeScript games with the plugin instead of Run Script phases.
- `scripts/new-game.sh` copies `couchkit.d.ts` into the new game, so the folder type-checks anywhere, and writes a shorter `AGENTS.md` that mentions only files it created.
- `tsconfig.json` templates and examples now target `ES2021` (`lib: ["ES2021", "DOM"]`) to match the tvOS 15.0 minimum deployment target.

### Fixed
- `console.log`, `info`, `warn`, and `error` reach `NSLog` on tvOS and stdout in `couchkit-preview`. They previously printed nothing. Objects print as JSON.
- Uncaught exceptions report the script's file, line, and column on tvOS, in `couchkit-preview`, and in `couchkit-harness`, and name the line that called CouchKit when the error is thrown inside the shim.
- A syntax error in a plain `.js` file is reported as `game.js:2: error: SyntaxError: …` instead of as unsupported TypeScript with a wrong column.
- `new Image()` and `CouchKit.loadImage` log a warning when they downscale a `data:` image to the 512 px cap.
- The Quickstart sample and the `arcade` template key players and haptics by `pad.index`, so controls no longer swap when a phone drops or a gamepad joins.
- `CouchPadServer` now retries its configured HTTP port with exponential backoff when a ready listener fails before falling back to an ephemeral port, retries ephemeral listener failures, and `CouchGameViewController.onDidBecomeActive` restarts the server if the session is still active.

### Migrating from 0.5
1. Keep `game.ts` in your tvOS app target's **Copy Bundle Resources** phase, or add it there if a Run Script phase used to bundle it.
2. Add `CouchKitTypeScriptPlugin` under **Build Phases → Run Build Tool Plug-ins**, and remove any Run Script phase that stripped the same file.
3. Set `EXCLUDED_SOURCE_FILE_NAMES = *.ts *.mts *.cts` on the target so the app contains only the generated `game.js`.
4. Pass `-skipPackagePluginValidation` to `xcodebuild` in scripts and CI, where Xcode cannot show its trust prompt.
5. In Mac tools that call the stripper from Swift, add the `CouchKitTypeScript` product and `import CouchKitTypeScript`.

Games written in JavaScript or bundled with `esbuild` need no changes.

## [0.5.0] - 2026-12-21

### Added
- Resident Metal Canvas2D renderer on tvOS with automatic CoreGraphics fallback and zero-readback `CAMetalLayer` presentation. Common `fillRect`, `clearRect`, `drawImage` sprites, solid paths and residual strokes, cached GPU text coverage masks (`fillText` and `strokeText`), and supported `CouchDrawList` commands run directly on Metal. Compiled render and compute pipelines persist on disk in an `MTLBinaryArchive` under `Library/Caches/CouchKit/MetalPipelines` on Apple GPU Family 3+ / Mac GPU Family 2 devices (and compile directly without archiving on Apple TV HD / A8), and unused pipelines compile lazily on first use.
- Swift Metal Canvas2D configuration and telemetry: `CouchMetalCanvasConfig` (`.enabledDefault` starts at a `32 MiB` texture budget and scales adaptively up to `80 MiB` while keeping a `256 MiB` memory reserve; `.disabled` forces CPU CoreGraphics), `CouchCanvasConfig.metalCanvas`, `CouchMetalCanvasTelemetry`, `CouchMetalCanvasError`, and `CouchCanvasEngine` methods `enableMetalCanvas(device:config:)`, `disableMetalCanvas()`, `isMetalCanvasConfigured`, `isMetalCanvasActive`, `metalCanvasTelemetry()`, `metalPerfFields()`, `presentResidentMetal(into:pixelated:clearColor:)`, and `encodeResidentMetal(...)`. `CouchKit.perf()` adds `metalCanvasActive`, `metalRoutedDraws`, `metalFallbacks`, `metalReadbacks`, `metalWaits`, and `metalTextureMB` whenever Metal Canvas2D is configured.
- TV runtime Web APIs so stock Three.js `GLTFLoader.parse` works directly on `.glb` buffers with embedded PNG/JPEG textures: `TextDecoder`, `TextEncoder`, `AbortController`, `AbortSignal`, `self`, `Blob`, `URL` / `URL.createObjectURL` / `URL.revokeObjectURL`, local in-memory `fetch` for `blob:` and `data:` URLs (network URLs reject with `TypeError`), `createImageBitmap(blob)`, and full-resolution `blob:` URL decoding in `HTMLImageElement` (up to `16,384 px`).
- `CouchKit3D` (experimental) completes Khronos WebGL 1.0 and WebGL 2.0 IDL coverage (excluding `makeXRCompatible()`, as Apple TV has no WebXR runtime):
  - WebGL 2 sampler objects (`createSampler`, `deleteSampler`, `isSampler`, `bindSampler`, `samplerParameteri`/`f`, `getSamplerParameter`), query objects (`createQuery`, `deleteQuery`, `isQuery`, `beginQuery`, `endQuery`, `getQuery`, `getQueryParameter` with event-loop deferred availability), and transform feedback (`createTransformFeedback`, `deleteTransformFeedback`, `isTransformFeedback`, `bindTransformFeedback`, `beginTransformFeedback`, `endTransformFeedback`, `pauseTransformFeedback`, `resumeTransformFeedback`, `transformFeedbackVaryings`, `getTransformFeedbackVarying`).
  - Inspection getters, predicates, and remaining WebGL 1/2 methods: `getFramebufferAttachmentParameter`, `getRenderbufferParameter`, `getBufferParameter`, `getUniform`, `getVertexAttrib`, `getVertexAttribOffset`, `getAttachedShaders`, `getIndexedParameter`, `getInternalformatParameter`, `getFragDataLocation`, `validateProgram`, `is*` predicates, `copyBufferSubData`, `drawRangeElements`, `sampleCoverage`, integer vertex attributes (`vertexAttribI4i`/`I4ui`/`I4iv`/`I4uiv`), and non-square matrix uniforms (`uniformMatrix{2x3,3x2,2x4,4x2,3x4,4x3}fv`).
  - Driver-probed extension objects via `getSupportedExtensions()` and `getExtension(name)`: `EXT_color_buffer_float`, `EXT_color_buffer_half_float`, `EXT_float_blend`, `OES_texture_float_linear`, `OES_texture_half_float_linear`, `EXT_texture_filter_anisotropic`, `WEBGL_debug_renderer_info`, and `WEBGL_lose_context` (`loseContext()` and `restoreContext()` dispatching `webglcontextlost` and `webglcontextrestored` asynchronously on `gl.canvas`).
  - Native `CouchGLBatch` batching for `bindBufferBase`, `bindBufferRange`, `uniform*iv`, and `uniform*uiv`.
- Swift Configuration reference (`docs/reference/configuration.md`), local verification runner (`scripts/verify`, with `--full` for heavy stress and fuzz suites), browser-player sync tool (`scripts/sync-web-play.mjs`), `CouchKit.padStats()` support in `Examples/web-play.html`, and optional build-slot coordination (`BUILD_SLOT` / `BUILD_SLOT_JOBS`) in `scripts/device-test`.

### Changed
- **Breaking (Canvas2D resource caps and bounds):** `CouchCanvasEngine` caps live offscreen canvases (`defaultMaxOffscreenCanvases = 256`, configurable via `maxOffscreenCanvases`) and patterns (`defaultMaxPatterns = 256`, configurable via `maxPatterns`). Applied blur sigma and `shadowBlur` clamp at `512` while preserving the assigned JS getter values, filter spread caps at `16,384 px`, painted dash work is bounded across contours and stroked glyphs, and extreme finite CoreGraphics geometry and filter inputs clamp safely instead of stalling or crashing.
- **Breaking (`CouchKit3D` uniform validation):** `uniform*fv`, `uniform*iv`, and `uniformMatrix*fv` validate array lengths, `srcOffset`/`srcLength` ranges, and uniform locations strictly per the WebGL specification.
- Canvas2D path batches dispatch through the JavaScriptCore C API, QR rasters cache by payload, exact 2× `lighter` draws use an accelerated fast path, and `CouchPadServer` parses 60 Hz phone state frames with a zero-allocation UTF-8 scanner.
- Pruned obsolete internal `COUCHKIT_*` A/B environment variables; the four supported diagnostic flags (`COUCHKIT_METAL_CANVAS`, `COUCHKIT_HUD_GL`, `COUCHKIT_HUD_GL_STATS`, `COUCHKIT_GL_MASK_RIGHT_SHIFT`) are documented in `docs/reference/configuration.md`.
- `ThreeFog3D` adds quality-governor step-up hysteresis, stall filtering, and a 60 fps automatic floor.
- Split Swift package test targets into `CouchKitTests`, `CouchKitHarnessTests`, and `CouchKitPreviewTests`, and wired all seven 2D examples into CI.

### Fixed
- `ctx.reset()` now clears the underlying clip region, including transformed clips.
- Normalized `arc()` and `ellipse()` angles to a single turn (with trigonometric reduction for extreme finite angles) so CoreGraphics no longer hangs in unbounded Bezier loops or drops multi-turn arcs.
- `CouchTypeScriptStripper` fixes ASI statement boundaries, generic call expressions, and nested closing angle brackets (`>>`, `>>>`).
- `CouchKit3D` (experimental) automatically masks variable right shifts (`>>` and `>>=`) in GLSL ES 3.00 shaders on Apple TV HD (A8), including comma-separated `const` declarations and block-scoped variables, while keeping `getShaderSource()` equal to the original shader source.
- `CouchKit3D` (experimental) handles WebGL 2 default-framebuffer `drawBuffers`, `readBuffer`, and `getParameter` calls per spec.

`CouchKit3D` remains experimental and is used as a local path package from a clone of this repository (`Packages/CouchKit3D`); it is not part of the tagged `CouchKit` product.

## [0.4.1] - 2026-12-16

### Added
- Static Canvas2D draw lists: `ctx.beginDrawList()`, `ctx.endDrawList()`, `ctx.drawList(list, dx?, dy?)`, and opaque `CouchDrawList` handles (`commandCount`, `disposed`, `dispose()`). Recording captures static Canvas2D calls without mutating the live canvas and replays them in a single native crossing while preserving the destination context's state stack, path, styles, and transform. Bounded per list (`8,192` commands, `65,536` path words, `512 KiB` string/color payload) and per engine (`64` live lists, `16` active recorders; list IDs strictly below `2^53`; `endDrawList()` returns `null` when empty, not recording, or over engine limits). In 0.4.1, active recordings require primitive arguments, runtime-created image and `Path2D` objects, and single numeric `roundRect` radii, and disallow `setLineDash` while recording (replayed strokes use the player's dash). `Examples/web-play.html` implements matching browser draw-list semantics. Swift hosts gain `CouchCanvasEngine.invalidateDrawLists()`.
- Phone pad latency improvements and telemetry: per-seat short-tap latching delivers sub-frame taps for one frame via `CouchPadServer.activePads(frame:)` without delaying held-button releases; `CouchPadConfig.tcpNoDelay` defaults to `true`; `CouchKit.padStats()` returns per-seat `CouchPadSeatStats` (`samples`, `samplesPerSecond`, `sampleAgeP50Ms`/`P95Ms`, `transitJitterP50Ms`/`P95Ms`/`MaxMs`, `rttP50Ms`/`P95Ms`, `tapsLatched`, `tapsMerged`); and `CouchKit.perf()` adds `padSeats`, `padSamplesPerSec`, `padSampleAgeP95Ms`, `padTransitJitterP95Ms`, `padRttP95Ms`, `padTapsLatched`, and `padTapsMerged` rollup fields while phones are connected. The phone SDK (`couchkit-phone.js`) adds `conn.latency()`, `onLatency`, and an RTT badge while seated. Swift hosts gain `CouchPadServer.seatStats()`, `CouchPadSeatStats`, `CouchPadSeatStats.jsValue`, and `CouchPadSeatStats.perfFields(_:)`.
- Apple TV device test kit (`scripts/device-test/run-all`, `golden`, `memory`, `report`, `pad-load.mjs`, and `Tools/DeviceTest`) with `smoke`, `merge`, and `soak` tiers covering browser-reference golden frames, interleaved performance A/B, a 4-phone pad-load gate (checking frame p95 delta, per-seat tap delivery, seat coverage, and disconnects while reporting RTT, transit jitter, and sample age), tvOS Simulator ASan+UBSan, macOS `leaks --atExit` (gating on zero CouchKit-attributed stack lines), and on-device memory soaks, plus a PR `Device tests` report check (`.github/workflows/device-report.yml`) and guide (`docs/guide/testing-on-apple-tv.md`).
- Privacy-scrubbed Apple TV diagnostic bundle collector (`scripts/device-test/report-issue`) and GitHub issue form (`.github/ISSUE_TEMPLATE/apple-tv-issue.yml`), collecting salted-UDID device metadata (never the TV name), allowlisted crash summaries (`--include-raw-crash` opt-in), scrubbed console logs, metadata-stripped PNG screenshots (`IHDR`, `IDAT`, `IEND`, plus `PLTE` for indexed PNGs), and—when run with the `DeviceTest` host—frame timing, memory footprint, and WebGL capabilities.
- `CouchKit3D` (experimental) compressed textures: `getExtension` and `getSupportedExtensions` expose driver-supported `WEBGL_compressed_texture_etc`, `WEBGL_compressed_texture_astc` (with `getSupportedProfiles()`), `WEBGL_compressed_texture_pvrtc`, and `WEBGL_compressed_texture_etc1`; `getParameter(COMPRESSED_TEXTURE_FORMATS)` reports enabled formats; `compressedTexImage2D` and `compressedTexSubImage2D` (WebGL 1 & 2) and `compressedTexImage3D` and `compressedTexSubImage3D` (WebGL 2 `TEXTURE_2D_ARRAY` only) support typed-array views, plus WebGL 2 `srcOffset`/`srcLengthOverride` and `PIXEL_UNPACK_BUFFER` uploads with WebGL size and alignment validation, enabling Three.js `CompressedTexture`.
- `CouchKit3D` (experimental) render-target calls: `copyTexImage2D` and `copyTexSubImage2D` on WebGL 1 and 2. On WebGL 2 only, `framebufferTextureLayer`, `copyTexSubImage3D`, `clearBufferiv`, `clearBufferuiv`, `clearBufferfi`, `invalidateFramebuffer` and `invalidateSubFramebuffer`. Three.js `WebGL3DRenderTarget`, `WebGLArrayRenderTarget`, `copyFramebufferToTexture`, `copyTextureToTexture` and integer render-target clears now work. Copies that read their own destination raise `INVALID_OPERATION`. `clearBufferfv` now checks its value count and the color buffer's type.
- `CouchKit3D` (experimental) `getShaderSource`, `vertexAttrib1fv`/`2fv`/`3fv` (alongside `vertexAttrib4fv`), and WebGL 2 unsigned integer uniforms (`uniform{2,3,4}ui` and `uniform{1..4}uiv`) with WebIDL sequence validation and fast plain-Array conversion for Three.js `ShaderMaterial` paths.

### Changed
- **Breaking:** Canvas2D bridge and shim validation and compatibility changes:
  - Offscreen or resized canvases exceeding `16,384 px` per side or `256 MiB` drop their native backing buffer to `0×0` (JS `width`/`height` getters retain the requested dimensions), and decoded `data:` URL images exceeding `67,108,864` pixels fail to load.
  - `drawImage` and `createPattern` accept only runtime-created images, canvases, image bitmaps, and contexts; copies, proxies, or plain objects with an `_id` draw nothing and create no pattern, and derived/proxied canvas or image receivers can throw `TypeError`. Evicted `CouchImage` handles report `_id === 0` and are not drawn.
  - `putImageData` (and direct `__CK_C_GET_IMG`/`__CK_C_PUT_IMG` bridge calls) require a typed array (`DataView` is no longer accepted); `getImageData()` continues to allocate its own `Uint8ClampedArray`.
  - Dash, filter, gradient, and pattern number lists over `65,536` entries (after odd-length dash duplication) are ignored; invalid pattern transforms fall back to identity; dash offsets are reduced modulo one period, and strokes requiring more than `1,000,000` dashes draw solid.
  - Comma-separated `rgb()`/`rgba()` colors now reject mixed channel units, comma-separated `rgb()`/`rgba()`/`hsl()`/`hsla()` reject `none` (including alpha), and browser offscreen canvases in `Examples/web-play.html` now start at `0×0`.
  - Non-finite geometry, font sizes, transforms, and filter opcodes are ignored or fall back safely, and path batches validate `Float64Array` bounds, alignment, exact-integer opcodes/IDs, and arity—skipping unknown integer canvas IDs and stopping at the first invalid record.
- **Breaking:** `CouchKit3D` (experimental) vector/matrix uniforms (`uniform*fv`/`iv`/`uiv`/`Matrix*fv`), `vertexAttrib*fv` (including `vertexAttrib4fv`), `drawBuffers`, and `clearBufferfv` now reject non-iterable array-like objects, and WebGL 1 contexts now reject `READ_FRAMEBUFFER` and `DRAW_FRAMEBUFFER` framebuffer targets.
- **Swift source compatibility:** `CouchPadServer.activePads()` is now `activePads(frame: UInt64? = nil)`. Ordinary zero-argument calls continue to work; unapplied zero-argument function references must be updated.

`CouchKit3D` remains experimental and is used as a local path package from a clone of this repository (`Packages/CouchKit3D`); it is not part of the tagged `CouchKit` product.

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
