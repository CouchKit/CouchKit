# CouchKit — Agent Guide

CouchKit is a native Apple TV (tvOS 15+) and macOS (13+) runtime for TypeScript & JavaScript games and living-room apps. It runs Canvas2D (and experimental opt-in WebGL via `Packages/CouchKit3D`) on JavaScriptCore with zero third-party Swift/JS runtime dependencies, and serves zero-install Wi-Fi phone controllers over HTTP/WebSocket on port `7742`.

## Repository Map

- `Sources/CouchKit/` — Core Swift runtime:
  - `CouchGameViewController.swift` — tvOS/macOS host, frame loop, script loader
  - `CouchCanvasEngine.swift` — CoreGraphics / IOSurface Canvas2D renderer (`1280×720` logical)
  - `CouchPadServer.swift` — LAN HTTP + WebSocket phone controller server (`:7742`)
  - `CouchAudioEngine.swift` — Procedural Web-Audio-style foley, ducking, and lounge loop
  - `CouchInputManager.swift` — GameController (Siri Remote, DualSense, Xbox, MFi) + Wi-Fi pad bridge
  - `CouchTypeScriptStripper.swift` — Built-in no-build erasable TypeScript stripper (`game.ts`)
  - `Resources/` — Bundled `couchkit-shim.js`, `couchkit-phone.js`, `couchkit.d.ts`, `couchkit-phone.d.ts`
- `Sources/CouchKitPreview/` — `couchkit-preview` macOS desktop live-reload previewer (`--watch`)
- `Sources/CouchKitHarness/` — `couchkit-harness` headless CI runner (`--check-ts`, `--strip-ts`, `--print-types`, `--probes`, `--out-dir`, `--budget-avg`, `--budget-max`, `--json`)
- `Packages/CouchKit3D/` — Experimental opt-in WebGL 1/2 (`CanvasNative`) layer beneath the 2D HUD (clone-based local package via `path: "../.."`)
- `Tools/DeviceTest/` + `scripts/device-test/` — Apple TV device test kit: golden frames vs a browser reference, perf A/B, memory soak, sanitizers (`docs/guide/testing-on-apple-tv.md`)
- `Examples/` — Playable TypeScript examples (`CouchPoker`, `CouchWords`, `CouchSudoku`, `CouchShowcase`, `CouchDotsTS`) + `web-play.html`
- `Templates/DownstreamGame/` — Starter `AGENTS.md`, `tsconfig.json`, `deploy-tvos.sh`, and pre-push hook for game repos
- `skills/` — Portable agent skills (`couchkit-game`, `couchkit-phone-ui`)
- `scripts/` — `new-game.sh` (scaffold a game), `bundle-game-script.sh` (Xcode build-phase TS stripper)
- `docs/` — VitePress docs site (deploys to `https://couchkit.github.io/CouchKit/` on push to `main`; root `https://couchkit.github.io/` is built by `CouchKit/couchkit.github.io`)

## Verification Commands

```bash
# Core Swift tests
swift test -q
swift test --package-path Packages/CouchKit3D -q

# TypeScript (strict + erasableSyntaxOnly) & ESLint across all examples
npm run check

# Headless syntax, frame-budget, and screenshot gate
swift run -c release couchkit-harness \
  --bundle Examples/CouchPoker/game.ts \
  --out-dir /tmp/ck-snaps \
  --budget-avg 12 --budget-max 45 --json

# Apple TV device tests (runtime PRs paste report.md into the PR; docs/guide/testing-on-apple-tv.md)
scripts/device-test/run-all --device <tv>                 # smoke, every iteration
scripts/device-test/run-all --device <tv> --tier merge    # perf A/B + memory soak, before merge
scripts/device-test/memory                                # ASan/UBSan sim tests + leaks --atExit (no TV)

# Docs site (verify both /CouchKit/ and / bases; also regenerates llms.txt & llms-full.txt)
cd docs && DOCS_BASE=/CouchKit/ npm run build && npm run build
```

## Rendering changes

Follow [Tests/Bench](Tests/Bench/README.md) for every new or changed rendering API. Add the correctness fixture and representative microbenchmark together, update the coverage inventory and verify optimizations against per-game profiles and clean runs. Use the [release evidence check](docs/guide/testing-on-apple-tv.md#rendering-release-evidence) before shipping.

## Non-Obvious Invariants

1. **No DOM or `fetch` on Apple TV.** tvOS has no `WKWebView`. TV scripts draw strictly through the Canvas2D context (`document.getElementById('game').getContext('2d')`) and `CouchKit.*` APIs. Full HTML/CSS runs on connected phones via `CouchKit.setPadLayout()` or `CouchKit.setPadHTML()`.
2. **Erasable TypeScript only for no-build `game.ts`.** Built-in stripping supports type annotations, `interface`, `type`, generics, `as`, `satisfies`, and `import type`. It intentionally rejects runtime TS syntax (`enum`, `namespace`, parameter properties, decorators) — use `as const` objects instead, or bundle with `esbuild`.
3. **Guard every private phone send with `occupant`.** Always pass `{ occupant }` to `CouchKit.sendToPad(slot, payload, { occupant })` for private cards, tile racks, or secret roles so a newly joined phone never receives a previous player's hand.
4. **Keep `couchkit.d.ts` and `couchkit-phone.d.ts` 1:1 with runtime code.** Any new `CouchKit.*` or `CouchPhone.*` API must update its `.d.ts` file, `docs/reference/js-api.md`, and unit tests.
5. **Always deploy tvOS with `-configuration Release`.** Debug (`-Onone`) builds cannot sustain 60 fps on the CPU Canvas2D rasterizer.
6. **Inspect harness PNGs after visual changes.** Render keyframes with `couchkit-harness --out-dir /tmp/...` and visually inspect the resulting `1280×720` PNGs before finishing UI work.
7. **Root docs site (`couchkit.github.io`).** The canonical docs site at `https://couchkit.github.io/` is built by `CouchKit/couchkit.github.io` (daily cron, automatic dispatch when `DOCS_DISPATCH_TOKEN` is set, or manual `gh workflow run deploy.yml -R CouchKit/couchkit.github.io`). Project Pages in `deploy-docs.yml` is manual-only (`workflow_dispatch`) to avoid duplicate deploys.
