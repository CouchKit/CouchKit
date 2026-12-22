# CouchKit — Agent Guide

CouchKit is a native Apple TV (tvOS 15+) and macOS (13+) runtime for TypeScript & JavaScript games and living-room apps. It runs Canvas2D (GPU-first resident Metal with exact CoreGraphics fallback, plus opt-in WebGL via `Packages/CouchKit3D`) on JavaScriptCore with zero third-party Swift/JS runtime dependencies, and serves zero-install Wi-Fi phone controllers over HTTP/WebSocket on port `7742`.

## Repository Map

- `Sources/CouchKit/` — Core Swift runtime:
  - `CouchGameViewController.swift` — tvOS host (`#if os(tvOS)`), frame loop, script loader, `CAMetalLayer` / `CALayer` presentation
  - `CouchCanvasEngine.swift`, `CouchCanvasBuffer.swift`, `CouchCanvasBridge.swift`, `CouchDrawList.swift`, `CouchCanvasFilter.swift` — Canvas2D engine (`1280×720` logical), CoreGraphics / IOSurface backing, JSC bridge, static draw lists, CSS filters
  - Resident Metal Canvas2D subsystem:
    - `CanvasMetalDiscovery.swift` — public `CouchMetalCanvasConfig` / `CouchMetalCanvasTelemetry` and route discovery
    - `ImmediateMetalSession.swift` — per-frame resident Metal session, backing lifecycle, draw batching, readback management
    - `ResidentMetalCanvas.swift` & `ResidentMetalPresenter.swift` — Metal pipeline/command encoder, offscreen sprite/window caches, direct `CAMetalLayer` presentation
    - `CanvasTextureBudget.swift` & `MetalRendererOptions.swift` — adaptive memory budget (`32→80 MiB`) and immutable renderer presets / `COUCHKIT_METAL_*` overrides
    - Supporting Metal helpers: `MetalBackingRect.swift`, `MetalCoverageReuse.swift`, `MetalFractionalSprite.swift`, `MetalFrostedSprite.swift`, `MetalLighterMap.swift`, `MetalMovingReflection.swift`, `MetalNativeReflection.swift`, `MetalPathMaskCache.swift`, `MetalRasterSource.swift`, `MetalScratchPool.swift`, `MetalShadowLayer.swift`, `MetalSpriteGeometry.swift`, `MetalTextMask.swift`, `ConvexClip.swift`
  - `CouchPadServer.swift`, `CouchPadTransport.swift`, `CouchPadTelemetry.swift` — LAN HTTP + WebSocket phone controller server (`:7742`)
  - `CouchAudioEngine.swift` — Procedural Web-Audio-style foley, mixed voices, ducking, and music loop
  - `CouchInputManager.swift`, `CouchTVInputSupport.swift` — GameController (Siri Remote, DualSense, Xbox, Switch, MFi) + Wi-Fi pad bridge
  - `CouchScriptResource.swift`, `CouchScriptError.swift` — Finds the bundled JavaScript game script and reports raw `.ts` that was never stripped; describes uncaught script exceptions with their script location
  - `Resources/` — Bundled `couchkit-shim.js`, `couchkit-phone.js`, `couchkit.d.ts`, `couchkit-phone.d.ts`
- `Sources/CouchKitTypeScript/` — Mac-only erasable TypeScript stripper: `CouchTypeScriptStripper` (facade), `Lexer`, `DelimiterMap`, `TypeScanner` + `TypeArgumentCursor` (type grammar), `Eraser` + extensions (statements, declarations, expressions), `Diagnostics`
- `Sources/CouchKitTypeScriptTool/` + `Plugins/CouchKitTypeScriptPlugin/` — SwiftPM/Xcode build tool plugin that turns a target's `.ts` into bundled `.js`
- `Sources/CouchKitPreview/` — `couchkit-preview` macOS desktop live-reload previewer (`--watch`)
- `Sources/CouchKitHarness/` — `couchkit-harness` headless CI runner (`--check-ts`, `--strip-ts`, `--print-types`, `--probes`, `--out-dir`, `--budget-avg`, `--budget-max`, `--json`)
- `Tests/` — Split SwiftPM test targets declared in `Package.swift`:
  - `CouchKitTests` — fast core runtime, Canvas2D parity, Metal/CPU parity, JS/Swift/`.d.ts` contract, audio, input, and pad server tests
  - `CouchKitTypeScriptTests` — stripper, build tool, and plugin tests (the plugin runs on this target's `PluginFixtures/`)
  - `CouchKitHarnessTests` — headless CLI integration tests
  - `CouchKitPreviewTests` — previewer tests
  - `Tests/Bench/` — Canvas2D hotpath benchmarks and fixtures
- `Packages/CouchKit3D/` — Experimental opt-in WebGL 1/2 (`CanvasNative`) layer beneath the 2D HUD (clone-based local package via `path: "../.."`)
- `Tools/DeviceTest/` + `scripts/device-test/` — Apple TV device test kit: golden frames vs browser reference, perf A/B, memory soak, sanitizers (`docs/guide/testing-on-apple-tv.md`)
- `Examples/` — Playable examples (`CouchPoker`, `Tsumiki`, `CouchWords`, `CouchSudoku`, `CouchShowcase`, `CouchDotsTS`) + `web-play.html`; `Examples/Package.swift` builds the TypeScript ones through the plugin
- `Templates/DownstreamGame/`, `Templates/NewGame/` & `skills/` — Downstream repo guardrails, the `AGENTS.md` that `new-game.sh` copies, and portable agent skills (`couchkit-game`, `couchkit-phone-ui`)
- `scripts/` — `verify` (single verification entrypoint), `sync-web-play.mjs` (`web-play.html` sync/check), `new-game.sh`, `bundle-game-script.sh`, `test-scaffold.sh`
- `docs/` — VitePress docs site (canonical `https://couchkit.github.io/` built by `CouchKit/couchkit.github.io`; `deploy-docs.yml` dispatches that workflow on `main` pushes touching `docs/**` or `Examples/**` when `DOCS_DISPATCH_TOKEN` is set, with `workflow_dispatch` as a manual fallback for project Pages)

## Verification Commands

```bash
# Fast inner loop (~8s): parallel CouchKitTests + CouchKitTypeScriptTests + JS syntax, web-play sync, and TS/ESLint checks
./scripts/verify

# Full local pre-push suite: COUCHKIT_FULL_TESTS=1 across all 4 split targets + CouchKit3D + plugin-built Examples + tvOS Release + Python tests + diff check
./scripts/verify --full

# Optional custom build/scratch paths (avoid polluting local checkout or system disk):
COUCHKIT_SCRATCH_PATH=/path/to/swift-scratch COUCHKIT_DERIVED_DATA=/path/to/derived-data ./scripts/verify --full

# Resync Examples/web-play.html after editing the shared Canvas2D block in couchkit-shim.js
node scripts/sync-web-play.mjs --write
node scripts/sync-web-play.mjs --check

# Headless frame-budget and screenshot gate
swift run -c release couchkit-harness --bundle Examples/CouchPoker/game.ts --out-dir /tmp/ck-snaps --budget-avg 12 --budget-max 45 --json

# Apple TV device tests (docs/guide/testing-on-apple-tv.md)
scripts/device-test/run-all --device <tv>                 # smoke
scripts/device-test/run-all --device <tv> --tier merge    # perf A/B + memory soak
scripts/device-test/memory                                # ASan/UBSan sim tests + leaks (no TV)

# Docs site (verify both /CouchKit/ and / bases; regenerates llms.txt & llms-full.txt)
cd docs && DOCS_BASE=/CouchKit/ npm run build && npm run build
```

## Rendering Changes

Follow [Tests/Bench](Tests/Bench/README.md) for every new or changed rendering API. Add the correctness fixture and representative microbenchmark together, keep Metal-vs-CPU parity verified, and use the [release evidence check](docs/guide/testing-on-apple-tv.md#rendering-release-evidence) before shipping.

## Non-Obvious Invariants

1. **Resident Metal & PowerVR A8 invariants:**
   - Default adaptive texture budget starts at `32 MiB` and adapts up to `80 MiB` while reserving `256 MiB` of system headroom (`CouchMetalCanvasConfig.enabledDefault`).
   - `MetalRendererOptions.fastAxisUV` **must remain `false`** in all default presets to preserve exact pixel sampling parity against CoreGraphics.
   - `ResidentMetalPresenter.swift` guards `drawable.addPresentedHandler` with `#if !targetEnvironment(simulator)` and substitutes `buffer.addCompletedHandler` (gated on `completed.status == .completed`) on Simulator, while `ResidentMetalCanvas.swift` registers `buffer.addCompletedHandler` unconditionally for frame-ledger tracking.
   - Fast fill/state runs update logical `CouchBitmapCanvas.GState` and mark `cgPaintDirty` lazily rather than eagerly mutating `CGContext` on every command; any CPU fallback must flush lazy paint state before CoreGraphics draws.
2. **Keep `Examples/web-play.html` synced with `couchkit-shim.js`.** Never hand-edit the `// BEGIN CouchKit shared Canvas2D` … `// END CouchKit shared Canvas2D` block in `Examples/web-play.html`; edit `Sources/CouchKit/Resources/couchkit-shim.js` and run `node scripts/sync-web-play.mjs --write`. CI and `./scripts/verify` enforce `--check`.
3. **Keep JS, Swift, and `.d.ts` contracts 1:1.** `CouchKitContractParityTests` enforces exact parity across `PATH_OPS`, `COMPOSITE_OPS`, `FILTER_OPCODES`, draw-list limits, `__CK_*` bridge hooks, `couchkit.d.ts`, `couchkit-phone.d.ts`, and `CouchKit.perf()` / `padStats()` fields. Update the matching `.d.ts` file, `docs/reference/js-api.md`, and tests for any public API change.
4. **No DOM or `fetch` on Apple TV.** tvOS has no `WKWebView`. TV scripts draw strictly through the Canvas2D context (`document.getElementById('game').getContext('2d')`) and `CouchKit.*` APIs. Full HTML/CSS runs on connected phones via `CouchKit.setPadLayout()` or `CouchKit.setPadHTML()`.
5. **Erasable TypeScript only for no-build `game.ts`, stripped on the Mac.** `CouchKit` must never depend on `CouchKitTypeScript`; tvOS apps ship the `.js` generated by `CouchKitTypeScriptPlugin`. Stripping supports type annotations, `interface`, `type`, generics, `as`, `satisfies`, and `import type`, and intentionally rejects runtime TS syntax (`enum`, `namespace`, parameter properties, decorators) — use `as const` objects or bundle with `esbuild`.
6. **Guard every private phone send with `occupant`.** Always pass `{ occupant }` to `CouchKit.sendToPad(slot, payload, { occupant })` for private hands/roles so a newly seated phone never receives a previous player's data.
7. **Always deploy tvOS with `-configuration Release`, and inspect harness PNGs after visual changes.** Debug (`-Onone`) builds cannot hold 60 fps on CPU fallback paths; render keyframes with `couchkit-harness --out-dir /tmp/...` to verify `1280×720` output visually.
