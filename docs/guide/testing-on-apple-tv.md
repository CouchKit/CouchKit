# Testing on Apple TV

The simulator and `swift test` can't tell you whether a change holds 60 fps on a real Apple TV, leaks memory over time, or draws the same pixels as a desktop browser. The device test kit in `scripts/device-test/` checks those three things on your own TV with your own signing team. A PR that changes runtime code (`Sources/`, `Packages/`) includes its report.

## What you need

- **Hardware:** a Mac with Xcode, and an Apple TV paired with it for development (see [Apple TV Setup](./apple-tv-setup)). Any model works.
  - The Apple TV HD (A8) is the slowest model CouchKit supports, so it is the one that catches performance regressions.
  - If you have several models, run on all of them.
- **Signing:** your Apple Developer team in `Tools/DeviceTest/tvos/Config/Local.xcconfig`. Copy `Local.xcconfig.example` and set `DEVELOPMENT_TEAM` to your team ID, which you can find in Xcode under Settings → Accounts, or on the Membership page at developer.apple.com. Set `BUNDLE_ID_PREFIX` only if Xcode says the default bundle ID is unavailable. The file is gitignored; never commit it.
- **Software:**
  - Node 22+; `npm ci` runs on first use.
  - Google Chrome, for the browser reference frames. Set `CHROME=` to use another binary.
  - A tvOS simulator, for the sanitizer run.

## One command

```bash
scripts/device-test/run-all --device "Living Room"            # smoke: ~2 min per TV, run it on every iteration
scripts/device-test/run-all --device "Living Room" --tier merge   # before merge: ~20 min per TV
```

`--device` takes the TV's name or UDID, as `xcrun devicectl list devices` shows them. Separate several TVs with commas; they run in parallel.

When it finishes, it prints `report.md`. The file and each TV's bundle are written under `~/.local/state/couchkit/device-test/<time>/`, or the directory you pass with `--out`. Paste that into the PR's **Device tests** section. The PR template has the section, and a GitHub check verifies that it's there and well formed; the check doesn't run anything itself. It fails when a TV's result is `FAIL`: fix the gate, or, if the failure is a known runtime bug, list it in `scenes.json` with its issue.

## The tiers

| tier | when | what runs on each TV | pass |
|---|---|---|---|
| `smoke` | every PR iteration | all golden scenes, then 30 s of frame timing on the fog scene | no GL, shader or JS errors; golden frames within tolerance; frame-time p95 within the budget in `scenes.json` |
| `merge` | once before merge (once per stack tip) | smoke, then perf A/B against the base commit (2 rounds × 60 s per arm, interleaved), then a 5.5 min memory soak | p95 within +2% of base; footprint slope after warmup ≤ 0.1 MB/min |
| `soak` | nightly, on idle TVs | a 45 min memory soak with a liveness line every 5 min | flat footprint, frames still coming |

These host checks run with every tier, and need no TV:

- the CouchKit3D tests on a tvOS simulator, with Address Sanitizer and Undefined Behavior Sanitizer;
- the macOS test bundles under `leaks --atExit`. This gate is zero leaked objects allocated from CouchKit code.

Run them alone with `scripts/device-test/memory`, or skip them with `--no-host`.

## What each check does

**Golden frames.**
- `Tools/DeviceTest` renders fixed Three.js scenes: fog in a 3D texture, a textured glTF, MSAA, a half-float render target, instancing, a shadow map, sRGB and linear colour, and the HUD composited over WebGL.
- Each scene renders in headless Chrome (WebGL 2 on ANGLE Metal) and on the TV at the same 960×540 size, and the two frames are diffed.
- `comp-<scene>.png` shows the reference, each TV, and the difference ×4.
- Each scene has its own tolerance (PSNR, and the share of pixels off by more than a threshold).
- A scene that is known to fail on tvOS because of an open issue is listed in `scenes.json` with the issue, and reports `XFAIL` instead of failing. Once it starts to pass it reports `XPASS`; remove the entry in the PR that fixes it.
- Each launch passes the app a fresh run token, which the app echoes in its report. If the app never starts, crashes, or the TV is asleep, the job reports an error instead of picking up an earlier run's result.
- Setup and the first frames of every run, and all of a golden or screen run, check `getError` after every GL call, so each GL error is reported with the call that raised it, for example `0x502@frame0 drawBuffers(Array)`. A GL error that is a known runtime bug with an open issue goes in `knownGLErrors` in `scenes.json`, matched by code and call name. It is shown next to the scene's result but doesn't fail it. Any other GL error does.

**Perf A/B.**
- The base arm builds the same test app against the base commit's runtime: `origin/main`'s merge base, or `--base <ref>`.
- Head and base alternate on the TV: base, head, base, head.
- Per arm it reports p50/p95/p99 frame time, dropped frames per minute, render CPU time, and the average JS tick (`CouchKit.perf().avgTickMs`), which includes the time spent in native calls.

**Memory soak.**
- Every frame creates, uses and deletes textures, buffers, framebuffers, renderbuffers, shaders and programs.
- Every 30 frames it also creates and disposes a Three.js mesh, material and render target.
- The footprint is sampled every 10 s after a GC hint. The slope is fitted over the samples taken after a 60 s warmup.

## Several TVs, several machines

Each run writes `<run>/<tv>/bundle.json`. To combine runs from different machines, or from TVs you ran separately, into one PR section:

```bash
scripts/device-test/report merge ~/runs/a/*/bundle.json ~/runs/b/*/bundle.json --out report.md
```

## Contributors and maintainers

- **Contributors:** run `smoke` on at least one Apple TV for every PR that changes runtime code, and `merge` before asking for the final review. A long `soak` run is welcome.
- **Maintainers:** before merging, run `merge` on the models the contributor didn't cover. At minimum that is an Apple TV HD (A8) and an Apple TV 4K (A10X or newer). Maintainers also run `soak` nightly on main.

## Shared TVs

If several people or agents share TVs, set `DEVICE_LOCK` to a lock tool that has a `device-lock exec --device <tv> --holder <name> -- <command>` interface and a `tvctl` next to it that wraps `devicectl`. Every TV session then holds that TV's lock while it runs, and waits in line when the TV is busy. `DEVICE_LOCK_WAIT_SEC` sets how long to wait; the default is 3600. `DEVICE_LOCK_PRIORITY` is passed as `--priority` if set; the soak tier uses `soak` when it's unset, so nightly soaks yield to PR runs. With `DEVICE_LOCK` set, `--device` takes the lock's names for the TVs, or a class such as `any-a8` for whichever TV of that class is free, instead of devicectl names. Unset, the kit calls `devicectl` directly.

## Adding a scene

A PR that changes how CouchKit3D draws adds a golden scene that covers the change:

1. Add `Tools/DeviceTest/src/scenes/<name>.js`.
   - It exports `{ setup(ctx) → { render(frame) } }`, and `setup` may be async.
   - `ctx` has `THREE`, `renderer`, `gl`, `hud`, `width`, `height` and `warn(text)`.
   - It draws the same frame every time: no `Math.random`, no clocks.
2. Register the scene in `src/scenes/index.js`.
3. Add the scene to `golden` in `scenes.json` with:
   - `capture`: `gl` to read the frame back, or `screen` to take a TV screenshot with the HUD composited;
   - a `tolerance`.
4. Run `scripts/device-test/golden` to see the reference frame, then run it with `--device` to compare. Set the tolerance just loose enough for the GPU differences you can see and explain.
