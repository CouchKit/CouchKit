# Contributing to CouchKit

Thanks for your interest in contributing to CouchKit.

## Prerequisites

- **macOS 13+** with **Xcode 15+ / Swift 5.9+** (tvOS SDK required for tvOS builds)
- **Node.js 22+** and `npm` (for example TypeScript checks, ESLint, and VitePress docs)

## Local Development Workflow

Use `scripts/verify` as the single verification entrypoint:

```bash
# 1. Fast inner loop (<10s warm): parallel CouchKitTests and CouchKitTypeScriptTests +
#    JS syntax + web-play.html sync
#    (also runs npm run check when node_modules is installed)
./scripts/verify

# 2. Full pre-push suite: TypeScript/ESLint, JS/bench checks, scripts/device-test Python
#    unit tests, all split Swift targets (CouchKitTests, CouchKitTypeScriptTests,
#    CouchKitHarnessTests, CouchKitPreviewTests) with COUCHKIT_FULL_TESTS=1, CouchKit3D tests,
#    Examples built through CouchKitTypeScriptPlugin, tvOS Release build,
#    and git diff --check
npm ci
./scripts/verify --full

# 3. Headless syntax, snapshot & frame-budget gate
swift run -c release couchkit-harness \
  --bundle Examples/CouchPoker/game.ts \
  --out-dir /tmp/ck-snaps \
  --budget-avg 12 --budget-max 45 --json

# 4. Docs site (verify both subpath and root base builds)
cd docs && npm ci && DOCS_BASE=/CouchKit/ npm run build && npm run build
```

Pass `--skip-js` to skip standalone JS/TS/bench checks (Swift browser-fallback tests still invoke `node`). You can also override build directories via `COUCHKIT_SCRATCH_PATH` (SwiftPM `--scratch-path`; `CouchKit3D` uses `<path>-3d`, `Examples` uses `<path>-examples`) and `COUCHKIT_DERIVED_DATA` (`xcodebuild -derivedDataPath` during `--full`).

To playtest an example live on macOS with phone controllers over Wi-Fi:

```bash
swift run couchkit-preview Examples/CouchPoker/game.ts --watch
```

## Testing on Apple TV

A PR that changes runtime code (`Sources/`, `Packages/`) must include the device test report from at least one real Apple TV. Use several models if you have them; the Apple TV HD is the slowest supported model.

```bash
scripts/device-test/run-all --device "<your TV>"                 # every iteration, ~2 min
scripts/device-test/run-all --device "<your TV>" --tier merge    # before final review: perf A/B + memory soak
```

Paste the `report.md` it prints into the PR's **Device tests** section; a GitHub check verifies the section is there. Maintainers run the models you don't have before merging. Setup, tiers and gates are in [Testing on Apple TV](docs/guide/testing-on-apple-tv.md).

To report a problem you see on an Apple TV, run `scripts/device-test/report-issue --device "<your TV>"` and use the **Apple TV Issue** form ([Reporting an issue from your Apple TV](docs/guide/testing-on-apple-tv.md#reporting-an-issue-from-your-apple-tv)).

## Project Invariants

1. **Zero third-party dependencies in core `CouchKit`.** Core runtime targets (`CouchKit`, `couchkit-preview`, `couchkit-harness`) use Apple system frameworks only. Opt-in 3D dependencies belong strictly under `Packages/CouchKit3D/`.
2. **Erasable TypeScript only for no-build `game.ts`.** Built-in stripping supports type annotations, `interface`, `type`, generics, `as`, `satisfies`, and `import type`. Do not use runtime TS syntax (`enum`, runtime `namespace`, constructor parameter properties, decorators) in `Examples/*/game.ts`. Keep the stripper out of the tvOS runtime: `CouchKit` must not depend on `CouchKitTypeScript`.
3. **Guard every private phone send with `{ occupant }`.** Always pass `{ occupant }` to `CouchKit.sendToPad(slot, payload, { occupant })` for private hands, racks, or secret roles.
4. **Keep `.d.ts`, docs, and tests in sync.** Any new or changed `CouchKit.*` or `CouchPhone.*` API must update `Sources/CouchKit/Resources/couchkit.d.ts` or `couchkit-phone.d.ts`, `docs/reference/js-api.md`, and unit tests.
5. **Inspect visual output.** After rendering or UI changes, generate `1280x720` PNG keyframes via `couchkit-harness --out-dir /tmp/...` and visually inspect them.
6. **Release builds for Apple TV hardware.** Always deploy to tvOS with `-configuration Release`. Even with Metal Canvas2D enabled by default on tvOS, Debug (`-Onone`) builds drop far below 60 fps in Swift command encoding, JavaScriptCore calls, and CoreGraphics fallbacks.

## Submitting Pull Requests

- Keep PRs focused on a single bug fix, feature, or documentation improvement.
- Run the verification commands above before opening a PR, and the device tests for runtime changes.
- Never commit Apple Developer team IDs, signing profiles (`*.mobileprovision`, `*.p12`, `*.p8`), personal bundle IDs, or private `Local.xcconfig` files.
- For security-sensitive issues, follow [SECURITY.md](SECURITY.md) instead of opening a public issue or PR.
