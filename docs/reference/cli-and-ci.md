# CLI & CI

CouchKit ships two macOS executables: `couchkit-preview` for interactive development and `couchkit-harness` for headless checks. Both load the bundled `couchkit-shim.js` and render with the real `CouchCanvasEngine`. They use its CoreGraphics renderer; Apple TV uses Metal by default, so check speed and final pixels on a device.

## `couchkit-preview`

```bash
swift run couchkit-preview <game.js|game.ts> \
  [--watch] [--siri] [--port 7742] [--title Name] [--max-seats 4]

swift run couchkit-preview <game.js|game.ts> \
  --headless [--frames 60] [--out frame.png]
```

| Flag | Default | Description |
|---|---|---|
| `<game.js\|game.ts>` | required | First non-flag argument. `.ts` files are statically validated and type-stripped automatically (1:1 line numbers). |
| `--watch` | off | Hot-reload on save (ignored with `--headless`) |
| `--siri` | off | Simulate an Apple TV Siri Remote (`isMicroGamepad: true`, `style: 'siri'`, one-frame arrow pulses, continuous axes, and phone seat handoff) |
| `--port N` | `7742` | Pad server HTTP port |
| `--title S` | `CouchKit Preview` | Window title and pad page title |
| `--max-seats N` | `4` | Seat count for the pad server and `navigator.getGamepads()`, clamped to 1–16. Use it to test 5–16 player party games with real phones. |
| `--headless` | off | No window and no pad server. Render `--frames` frames and exit. |
| `--frames N` | `60` | Frames to render in headless mode (minimum 1) |
| `--out PATH` | — | Write the final headless frame as PNG |

**Exit codes:** `0` success · `1` usage error or boot failure · `2` headless mode rendered no frame for `--out`.

**Interactive mode**

- A resizable 1280×720 window uses a `Timer` that defaults to 60 Hz. `CouchKit.setFrameRate(fps)` changes the target interval to `1000 / targetFps` ms. Preview and harness snap the request to 15, 20, 30 or 60 fps like a 60 Hz Apple TV, and `0` restores 60 fps.
- The pad server starts, and about 300 ms later `CouchKit Phone Pad URL: …` is printed.
- Audio plays through `CouchAudioEngine`.
- Gamepad position 0 is the keyboard, with `Gamepad.index` set to `maxSeats` (like a tvOS hardware gamepad). The keyboard reserves one seat, so up to `maxSeats − 1` phones join and fill the following positions. Each phone's `Gamepad.index` is its server seat, the same number `onPadMessage`, `sendToPad`, and `getPadProfile` use, exactly as on tvOS.
- `localStorage` is in memory for the process lifetime.
- `console` output goes to stdout with a `[JS]` prefix.
- An uncaught exception goes to stderr and covers the canvas with its message, file, and line until the next reload. Headless frames show it too.
- `loadText` reads files next to the script.

**`--watch` semantics** (see [Live Reload & Dev Loop](/guide/live-reload) for the workflow)

| Situation | Behavior |
|---|---|
| File saved (in-place or atomic rename) | Debounced 150 ms, then a new context is staged from disk |
| New script evaluates cleanly | Swapped in. Logs `[couchkit-preview] Reloaded game.js`. |
| New script throws during evaluation | Rejected. Logs `Reload failed — keeping previous version running.` with the error. |
| Connected phones | Untouched; the pad server is never restarted |
| Music | Stopped on reload |
| Watch loss (inode replaced) | A 400 ms `stat` poll re-arms the file watcher |

## `couchkit-harness`

```bash
swift run -c release couchkit-harness --bundle <game.js|game.ts> [options]

# Static erasable-TypeScript + JavaScriptCore syntax check (no execution)
swift run couchkit-harness --check-ts <game.ts> [--json]

# Strip game.ts to game.js by hand (Xcode targets normally use CouchKitTypeScriptPlugin)
swift run couchkit-harness --strip-ts <game.ts> [--out <game.js>]

# Print bundled TypeScript declarations (tv = couchkit.d.ts, phone = couchkit-phone.d.ts)
swift run couchkit-harness --print-types [tv|phone]
```

Runs the bundle in a fresh `JSContext` against `CouchCanvasEngine` with a deterministic clock. The clock starts at 1000 ms. Each frame in `step(n)` advances it by `1000 / targetFps` ms (60 fps by default, about 33.33 ms per frame after `CouchKit.setFrameRate(30)`). Audio, haptics, and pad-page bindings are no-ops. Gamepad slot 0 is a simulated connected DualSense (`style: 'ps'`, `index: 4`). `CouchKit.perf().fps` reports the effective target (30 in this example). `perf()` also returns real canvas memory counters, native raster and `IOSurface` telemetry (`avgRasterMs`, `avgSurfaceWaitMs`, `surfaceWaitCount`, `surfaceFallbackCount`), and fixed placeholders for wall-clock `avgTickMs` / `maxTickMs` / `avgPresentMs` / `hitches`.

| Flag | Default | Description |
|---|---|---|
| `--bundle PATH` | required (for runs) | Game script (`.js` or single-file erasable `.ts`; may also be the first positional argument) |
| `--check-ts PATH` | — | Statically validate erasable TypeScript + JavaScriptCore syntax and exit `0` / `1` with Xcode-formatted `file:line:col: error:` diagnostics (or `{ file, ok, error? }` with `--json`; exits `2` if the file is missing) |
| `--strip-ts PATH` | — | Statically validate and emit stripped JavaScript (write to `--out PATH` or stdout), for build steps that cannot use [`CouchKitTypeScriptPlugin`](/guide/quickstart#bundle-the-script) |
| `--print-types [tv\|phone]` | `tv` | Print bundled TypeScript declarations to stdout: `tv` (`couchkit.d.ts`, aliases `couchkit`, `main`) or `phone` (`couchkit-phone.d.ts`, aliases `pad`, `couchkit-phone`) |
| `--out PATH` | stdout | Output `.js` path for `--strip-ts` |
| `--shim PATH` | bundled `couchkit-shim.js` | Custom shim |
| `--probes PATH` | — | JSON array of scene probes (takes precedence over `--script`) |
| `--script PATH` | — | JS or erasable TS driver using the `CouchKitHarness` API (`.ts` files are stripped automatically) |
| `--out-dir DIR` | — | Write PNG keyframes here |
| `--frames N` | `60` | Warmup frames (default mode, and probes without `warmup`) |
| `--measure N` | `30` | Measured steady-state frames (minimum 1) |
| `--budget-avg MS` | — | Fail when average frame time exceeds `MS` |
| `--budget-max MS` | — | Fail when the slowest frame exceeds `MS` |
| `--iosurface` / `--no-iosurface` | `--no-iosurface` | Use `IOSurface`-backed main buffers (`--iosurface`) or plain CPU memory (`--no-iosurface`, default for headless speed) |
| `--siri` | off | Expose slot 0 as a Siri Remote (`id: 'Siri Remote'`, `index: 0`, `isMicroGamepad: true`, `style: 'siri'`) instead of the default DualSense |
| `--allow-blank` | off | Don't fail on a blank frame (8 or fewer sampled non-black pixels) |
| `--json` | off | Print structured JSON output to stdout (supported for both bundle runs and `--check-ts`) |
| `-h`, `--help` | | Usage |

Flags accept `--flag value` or `--flag=value`.

A measured frame is one tick plus one `presentMainImage()`. Frame time is wall-clock time, so run the harness with `-c release`.

### Exit codes

| Code | Meaning |
|---|---|
| `0` | All probes passed |
| `1` | A JS exception was thrown (at load or during any probe), or a fatal error such as unreadable probes JSON |
| `2` | Usage error: missing or invalid flag, bundle not found, shim not found |
| `10` | A probe failed for a non-budget reason: blank frame, failed `assert`, unmet pad widget capability requirement (e.g. a `secureContext` widget under `'lan'` without an explicit `fallback`), or PNG write error |
| `11` | The first failing probe exceeded its average budget |
| `12` | The first failing probe exceeded its max budget |

### Modes

| Mode | Runs |
|---|---|
| Default | One probe named `default`: `--frames` warmup, then `--measure` measured frames. Snapshot: `frame.png`. |
| `--probes` | Each probe in order, in the **same** context, so state carries over |
| `--script` | Evaluates the script. If it recorded no `budget()` reports, adds a `default` probe (no warmup) with `frame.png`. |

### Probes JSON

```json
[
  { "name": "title", "warmup": 90, "measure": 30, "budgetAvg": 8, "budgetMax": 30,
    "assert": "typeof game !== 'undefined' && game.screen === 'title'" },
  { "name": "table-4p", "eval": "game.startMatch(4)", "warmup": 120, "snapshot": "table-4p.png" },
  { "name": "showdown", "eval": "game.debugJumpTo('showdown')", "budgetMax": 45 }
]
```

| Key | Type | Default | Description |
|---|---|---|---|
| `name` | string | required | Report name and default snapshot `<name>.png` (when `--out-dir` is set) |
| `eval` | string | — | Evaluated before warmup |
| `warmup` | int | `--frames` | Frames stepped before measuring |
| `measure` | int | `--measure` | Measured frames |
| `budgetAvg` / `budgetMax` | number (ms) | `--budget-avg` / `--budget-max` | Per-probe budgets |
| `snapshot` | string | `<name>.png` | PNG file name in `--out-dir` |
| `assert` | string | — | JS expression evaluated after measuring. A falsy result fails the probe. |

A probe also fails when a JS exception is thrown while it runs.

### Script API: `CouchKitHarness`

```js
// scenes.js
CouchKitHarness.step(60);                          // advance 60 frames
CouchKitHarness.setPadButton(0, 9, 1);             // slot 0, Start, pressed
CouchKitHarness.step(2);
CouchKitHarness.setPadButton(0, 9, 0);
CouchKitHarness.snapshot('menu.png');              // steps 1 frame, writes PNG, returns path
CouchKitHarness.dispatchKey('keydown', 'ArrowDown', 'ArrowDown');
CouchKitHarness.step(10);
if (!CouchKitHarness.budget('menu-scroll', 30, 10, 40)) console.error('menu over budget');
```

| Function | Description |
|---|---|
| `step(n)` | Tick `n` frames |
| `setPadButton(slot, button, value)` | Set `buttons[button]` (0–16) on `slot` (0–3). Connects the slot if needed. |
| `setPadAxis(slot, axis, value)` | Set `axes[axis]` (0–3) on `slot` (0–3). Connects the slot if needed. |
| `setPadMeta(slot, opts)` | Update `{ connected?, index?, id?, remote?, isMicroGamepad?, style? }` on `slot` (0–3) and refresh metadata. |
| `dispatchKey(type, key, code)` | Dispatch a `keydown`/`keyup` event `{ type, key, code, repeat: false }` |
| `snapshot(name)` | Step one frame and write `<out-dir>/<name>`. Returns the path, or `''` without `--out-dir`. |
| `budget(name, frames, maxAvgMs, maxPeakMs)` | Measure `frames` frames as a probe. Pass `0` to skip a limit. Returns `passed`. During a measured tick, nested calls return `false` without running or recording another probe. |

### Output

Text mode prints one line per probe:

```
  ok   title     avg= 1.12ms max= 3.40ms hash=1f0c9a77e2b3d415 -> /tmp/snaps/title.png
 FAIL  showdown  avg=14.80ms max=52.10ms hash=8a1d0e4c33f2b9a0 -> /tmp/snaps/showdown.png
                 [Max frame time 52.10ms exceeded budget 45.00ms]
```

`--json` prints a pretty, key-sorted report:

```json
{
  "bundle" : "/path/game.ts",
  "exceptions" : [],
  "passed" : true,
  "probes" : [
    {
      "avgMs" : 1.12,
      "avgPresentMs" : 0.14,
      "avgRasterMs" : 0.41,
      "avgSurfaceWaitMs" : 0,
      "avgTickMs" : 0.98,
      "budgetAvgMs" : 8,
      "budgetMaxMs" : 30,
      "frameHash" : "1f0c9a77e2b3d415",
      "maxMs" : 3.4,
      "measuredFrames" : 30,
      "name" : "title",
      "passed" : true,
      "snapshotPath" : "/tmp/snaps/title.png",
      "surfaceFallbackCount" : 0,
      "surfaceWaitCount" : 0,
      "warmupFrames" : 90
    }
  ],
  "shim" : "/path/couchkit-shim.js"
}
```

`avgTickMs` is the mean JS tick duration (including native Canvas2D calls), `avgRasterMs` is the mean native Canvas2D raster time inside those ticks, `avgPresentMs` is the mean present duration, and `frameHash` is a sampled FNV-1a-style hash of the last measured frame (use it to spot unintended visual changes between runs). When `--iosurface` is set, `avgSurfaceWaitMs` reports the mean `IOSurface` slot-selection, swap, and CPU lock time on the present path, `surfaceWaitCount` counts swaps that had to skip a compositor-held (`IOSurfaceIsInUse`) slot, and `surfaceFallbackCount` counts presentations that fell back off the zero-copy swap path (all three are `0` on the default plain-memory buffer). `nil` fields are omitted from the JSON.

With `--check-ts <game.ts> --json`, the output is `{ "file": "/path/game.ts", "ok": true }` (or `"ok": false` with `"error": "..."` on failure).

## Repo verification (`scripts/verify`) {#repo-verification-scripts-verify}

Contributors working in the CouchKit repository can run one verification entrypoint instead of chaining individual Swift, Node, Python, and `xcodebuild` commands:

```bash
./scripts/verify          # fast parallel inner loop (<10s warm)
./scripts/verify --full   # full local pre-push suite
```

| Mode / Flag | What it runs |
|---|---|
| `./scripts/verify` | Parallel core Swift tests (`CouchKitTests`, `CouchKitTypeScriptTests`), JS syntax checks (`couchkit-shim.js`, `couchkit-phone.js`, `sync-web-play.mjs`), `web-play.html` sync verification (`node scripts/sync-web-play.mjs --check`), and `npm run check` (TypeScript + ESLint) when `node_modules` is installed. |
| `./scripts/verify --full` | `npm run check` (required unless `--skip-js`), runtime JS syntax + `web-play.html` sync + `Examples/Tsumiki/game.js` + benchmark self-checks, Python device-test unit tests (`scripts/device-test/test_*.py`), `COUCHKIT_FULL_TESTS=1` across all split Swift test targets (`CouchKitTests`, `CouchKitTypeScriptTests`, `CouchKitHarnessTests`, `CouchKitPreviewTests`), `CouchKit3D` Swift tests, the TypeScript examples built through `CouchKitTypeScriptPlugin` (`swift build --package-path Examples`), a tvOS Release build (`xcodebuild -scheme CouchKit -configuration Release -destination 'generic/platform=tvOS'`), and `git diff --check`. |
| `--skip-js` | Skips standalone JS syntax, benchmark, and TypeScript/ESLint checks. Swift browser-fallback tests in `CouchKitTests` still invoke `node`. |
| `-h`, `--help` | Print usage and exit. |

Optional environment variables:

| Env var | Purpose |
|---|---|
| `COUCHKIT_SCRATCH_PATH` | Custom SwiftPM `--scratch-path` (the `CouchKit3D` package uses `${COUCHKIT_SCRATCH_PATH}-3d`, and `Examples` uses `${COUCHKIT_SCRATCH_PATH}-examples`). |
| `COUCHKIT_DERIVED_DATA` | Custom `xcodebuild -derivedDataPath` for the `--full` tvOS Release build. |

CI additionally builds the `CardNight` tvOS app through `CouchKitTypeScriptPlugin` and the release CLIs (`couchkit-preview`, `couchkit-harness`), runs `--check-ts` on all TypeScript examples, executes `scripts/test-scaffold.sh`, runs headless `couchkit-harness` budget gates, and builds the VitePress docs site.

## Downstream game template

This template is for a repository with its own Xcode project. For a new game, start with [`scripts/new-game.sh`](/guide/quickstart#_1-write-a-game).

`Templates/DownstreamGame/` contains drop-in guardrails for a game repository that vendors CouchKit at `Packages/CouchKit`.

| File | Copy to | Purpose |
|---|---|---|
| `AGENTS.md` | repo root | Release-only deploy rules, pre-deploy gates, snapshot review, worktree isolation |
| `tsconfig.json` | repo root | Strict TypeScript config (`strict`, `noEmit`, `erasableSyntaxOnly`, `checkJs`) referencing `couchkit.d.ts` |
| `githooks/pre-push` | `.githooks/pre-push` | Runs `--check-ts` (for `.ts`) or `node --check` (for `.js`) and the harness gate before every push |
| `deploy-tvos.sh` | `scripts/deploy-tvos.sh` | Validates `.ts` bundles, runs the harness gate, builds Release, installs with `devicectl` |

### Pre-push hook

```bash
git config core.hooksPath .githooks
chmod +x .githooks/pre-push
```

| Env var | Default |
|---|---|
| `COUCHKIT_DIR` | `Packages/CouchKit` |
| `GAME_BUNDLE` | `game.js` (also supports `.ts` / `.mts` / `.cts`) |
| `PROBES_FILE` | — (default single-probe mode) |
| `SNAPSHOT_DIR` | `/tmp/tvos-snapshots` |
| `BUDGET_AVG` / `BUDGET_MAX` | `12` / `45` |

The hook requires `swift` on `PATH` (and `node` when checking `.js`). For `.ts`/`.mts`/`.cts` bundles it runs `couchkit-harness --check-ts "$GAME_BUNDLE"`; for `.js` bundles it runs `node --check "$GAME_BUNDLE"`. It reuses a prebuilt `$COUCHKIT_DIR/.build/release/couchkit-harness` binary if present (otherwise `swift run -c release`), then runs the frame-budget gate. A non-zero exit blocks the push.

### Release deploy

```bash
DEVICE_ID=<apple-tv-hardware-udid> \
SCHEME=MyGame \
PROJECT=MyGame.xcodeproj \
GAME_BUNDLE=game.ts \
  ./scripts/deploy-tvos.sh
```

| Env var | Default |
|---|---|
| `DEVICE_ID`, `SCHEME`, `PROJECT`, `GAME_BUNDLE` | required (use the hardware UDID from `xcrun xctrace list devices` or Xcode's Devices window so both `xcodebuild` and `devicectl` accept it) |
| `COUCHKIT_DIR` | `Packages/CouchKit` |
| `DEVICE_LOCK` | — (when set, the deploy re-runs itself under `$DEVICE_LOCK exec --device $DEVICE_ID --holder <name> -- <script>` unless `$DEVICE_LOCK held --device $DEVICE_ID` says it already holds that Apple TV, so only one deploy uses a given TV at a time; `DEVICE_LOCK_HOLDER` names the holder) |
| `PROBES_FILE` | — |
| `DERIVED_DATA` | `/tmp/<SCHEME>-ReleaseDD` |
| `SNAPSHOT_DIR` | `/tmp/tvos-snapshots` |
| `BUDGET_AVG` / `BUDGET_MAX` | `12` / `45` |

Steps, each stopping the script on failure (`set -euo pipefail`):

0. For `.ts` / `.mts` / `.cts` bundles: `couchkit-harness --check-ts "$GAME_BUNDLE"`
1. `couchkit-harness` snapshot and frame-budget gate
2. `xcodebuild … -configuration Release -destination "id=$DEVICE_ID" -skipPackagePluginValidation build -quiet`, then a check that a `.ts` game produced a nonempty `.js` of the same name and that the app contains no raw `.ts`, `.mts`, or `.cts` source
3. `xcrun devicectl device install app --device "$DEVICE_ID" "$DERIVED_DATA/Build/Products/Release-appletvos/$SCHEME.app"`

### CI example

An illustrative GitHub Actions job. Adapt the paths to your repository.

```yaml
# .github/workflows/couchkit.yml
jobs:
  harness:
    runs-on: macos-14
    steps:
      - uses: actions/checkout@v4
        with: { submodules: true }
      - run: node --check game.js
      - run: |
          swift run -c release --package-path Packages/CouchKit couchkit-harness \
            --bundle game.js --probes build/tvos-probes.json \
            --out-dir snapshots --budget-avg 12 --budget-max 45 --json > harness.json
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: harness
          path: |
            snapshots/
            harness.json
```
