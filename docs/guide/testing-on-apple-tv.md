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
scripts/device-test/run-all --device "My TV"            # smoke: ~3 min per TV, run it on every iteration
scripts/device-test/run-all --device "My TV" --tier merge   # before merge: ~20 min per TV
```

`--device` takes the TV's name or UDID, as `xcrun devicectl list devices` shows them. Separate several TVs with commas; they run in parallel.

When it finishes, it prints `report.md`. The file and each TV's bundle are written under `~/.local/state/couchkit/device-test/<time>/`, or the directory you pass with `--out`. Paste that into the PR's **Device tests** section. The PR template has the section, and a GitHub check checks the full PR head SHA, tier, TV results and gate rows; the check doesn't run anything itself. The template exemption applies when every changed path ends in `.md`. CI checks changed paths against the PR merge base, including both sides of renames. A known failure needs a scene-specific issue and a matching observed error. For example, the glTF exception covers the missing TextDecoder reference in #27. A different crash still fails.

## The tiers

| tier | when | what runs on each TV | pass |
|---|---|---|---|
| `smoke` | every PR iteration | all golden scenes, then 30 s of frame timing on the fog scene, then the fog scene again under 4 synthetic phones | no GL, shader or JS errors; golden frames within tolerance; frame-time p95 within the budget in `scenes.json`; under phone load, p95 within +0.8 ms of the plain run and every short tap seen |
| `merge` | once before merge (once per stack tip) | smoke, then perf A/B against the base commit (2 rounds × 60 s per arm, interleaved), then a 5.5 min memory soak | p95 within +2% of base; footprint slope after warmup ≤ 0.1 MB/min |
| `soak` | nightly, on idle TVs | a 45 min memory soak with a liveness line every 5 min | flat footprint, frames still coming |

These host checks run with every tier, and need no TV:

- the CouchKit3D tests on a tvOS simulator, with Address Sanitizer and Undefined Behavior Sanitizer;
- the macOS test bundles under `leaks --atExit`. This gate is zero leaked objects allocated from CouchKit code.

Run them alone with `scripts/device-test/memory`, or skip them with `--no-host`.

## What each check does

**Golden frames.**
- `Tools/DeviceTest` renders fixed Three.js scenes: fog in a 3D texture, a textured glTF, MSAA, a half-float render target, instancing, a shadow map, sRGB and linear colour, ShaderMaterial attribute defaults and unsigned integer uniforms, and the HUD composited over WebGL.
- Each scene renders in headless Chrome (WebGL 2 on ANGLE Metal) and on the TV at the same 960×540 size, and the two frames are diffed.
- `comp-<scene>.png` shows the reference, each TV, and the difference ×4.
- Each scene has its own tolerance (PSNR, and the share of pixels off by more than a threshold).
- A scene that is known to fail on tvOS because of an open issue is listed in `scenes.json` with the issue, and reports `XFAIL` instead of failing. Once it starts to pass it reports `XPASS`; remove the entry in the PR that fixes it.
- Each launch passes the app a fresh run token, which the app echoes in its report. If the app never starts, crashes, or the TV is asleep, the job reports an error instead of picking up an earlier run's result.
- Setup and the first frames of every run, and all of a golden or screen run, check `getError` after every GL call, so each GL error is reported with the call that raised it, for example `0x502@frame0 drawBuffers(Array)`. A GL error that is a known runtime bug with an open issue goes in `knownGLErrors` in `scenes.json`, matched by code and call name. It is shown next to the scene's result but doesn't fail it. Any other GL error does.

**Perf A/B.**
- The base arm builds the same test app against the base commit's runtime: `origin/main`'s merge base, or `--base <ref>`.
- The TV alternates base, head, base, head. Each scene and round needs a distinct launch token.
- Per arm it reports p50/p95/p99 and worst frame interval, dropped frames per minute, render CPU time, and the average JS tick (`CouchKit.perf().avgTickMs`), which includes the time spent in native calls.

**Pad load.**
- `scripts/device-test/pad-load.mjs` runs on the Mac and joins the TV's pad server as 4 phones (`padLoad` in `scenes.json`). The Mac and the TV must be on the same network; `--no-pad-load` skips the gate.
- Each phone streams stick samples at 60 Hz, taps A for 6 ms (shorter than a frame) every 250 ms, and pings every 250 ms.
- The report checks the generator settings against `scripts/device-test/pad-load.json`. The generator timeout includes a 60 s margin. A valid run needs measured RTT and sample age. To allow scheduling jitter, each seat must sustain at least 80% of the configured activity. For the 30 s window that means at least 1,440 samples received, 48 samples/s and 96 taps sent per seat.
- The app plays the fog scene and polls `navigator.getGamepads()` every frame, as a game does. It counts the taps it sees and reports `CouchKit.padStats()`.
- The gate passes when:
  - frame p95 stays within 0.8 ms of the plain smoke run;
  - every tap reaches the game (one per phone may still be in flight when the run ends);
  - no socket drops.
- The report's **Phone input** table also gives:
  - samples per second;
  - sample age at poll;
  - arrival jitter, which is where head-of-line stalls show;
  - round trips, including how many took longer than a frame.
- To load a game other than the test app, run the generator by hand against the pad URL it logs: `node scripts/device-test/pad-load.mjs --join http://<tv-ip>:7742/pad --seats 4 --seconds 120 --out load.json`. The game's own `CouchKit.padStats()` and `CouchKit.perf()` show the TV's side.

**Memory soak.**
- Every frame creates, uses and deletes textures, buffers, framebuffers, renderbuffers, shaders and programs.
- Every 30 frames it also creates and disposes a Three.js mesh, material and render target.
- The footprint is sampled every 10 s after a GC hint. The checker recomputes the slope from samples at or after the 60 s warmup, including the final sample. It checks elapsed time against the frame counts and interval percentiles in each chunk.

## Input latency by hand

The pad-load gate measures the network and the frame loop. Two things it can't measure need a person:

**Press to photon.**
1. Film the phone and the TV together with a 240 fps camera; most current phones can.
2. Use a scene that changes on a button press, for example a full-screen flash.
3. Tap the phone's button 20 times, a second or more apart.
4. Step through the video frame by frame. For each tap, count the frames from the finger first touching the glass to the TV first changing. Each frame is 4.2 ms.
5. Report the median and the worst of the 20. The figure includes the phone's touch latency and the TV's display latency, so compare runs on the same phone, TV and picture mode (Game mode on, if the TV has one).

**Lossy Wi-Fi.**
- Apple's Network Link Conditioner shapes the phone's link. It ships in Additional Tools for Xcode on the Mac. On an iPhone, it's under Settings → Developer once the phone is paired with Xcode.
- Run the conditioner on the phone that holds the pad, or on the Mac running `pad-load.mjs`, then watch `padStats()` jitter and RTT, or the generator's `rttOverFrame`.
- Profiles to try:

| profile | what it stands for |
|---|---|
| Wi-Fi (no loss) | the baseline |
| `Lossy 1%`: 1% loss, no added delay | a busy apartment block |
| `Lossy 5%`: 5% loss, 10 ms delay | the far end of a house, through walls |
| `High Latency DNS` or 3G | a phone that roamed off Wi-Fi; the pad should fail visibly, not lag silently |

- Create the two `Lossy` profiles yourself in the conditioner (Manage Profiles → +, packet loss on both directions).
- The pad runs over TCP, so a lost packet stalls every sample behind it until the retransmit arrives: head-of-line blocking. An isolated stall longer than a frame (16.7 ms) shows up as a spike in `transitJitterMaxMs`, and sustained stalls push `transitJitterP95Ms` above 16.7 ms.

## Several TVs, several machines

Each run writes `<run>/<tv>/bundle.json`. To combine runs from different machines, or from TVs you ran separately, into one PR section:

```bash
scripts/device-test/report merge ~/runs/a/*/bundle.json ~/runs/b/*/bundle.json --out report.md
```

## Contributors and maintainers

- **Contributors:** run `smoke` on at least one Apple TV for every PR that changes runtime code, and `merge` before asking for the final review. A long `soak` run is welcome.
- **Maintainers:** before merging, run `merge` on the models the contributor didn't cover. Cover both Apple TV HD (A8) and first-generation Apple TV 4K (A10X). Newer models add coverage. Maintainers also run `soak` nightly on main.

## Rendering release evidence

Keep contributor smoke fast. A single TV with the current head's smoke report suffices for the PR check. For release, run the merge tier from a clean checkout into a fresh directory. Keep each TV folder under its run directory with the host report alongside. Combine only runs with the same tier and full head and base IDs. For a renderer change, include the per-game evidence described below.

```bash
base=$(git merge-base HEAD origin/main)
head=$(git rev-parse HEAD)
scripts/device-test/run-all --tier merge --base "$base" --device "HD,4K" --out "$run"
scripts/device-test/report merge "$run"/*/bundle.json --release --base "$base" --head "$head" \
  --rendering "$run/rendering.json" --out "$run/release.md"
```

Set `run` outside the checkout and replace the TV names. Omit `--rendering` for unrelated changes. Release validation requires both target models, merge gates including pad load, passing host checks, and verified signed Release identities for both arms. The merge run preserves its signed inputs under `apps/`. Keep those apps and the build logs private. A new commit or rebuild requires fresh evidence. Ordinary `report merge` combines compatible reports without imposing release coverage. Regenerate older bundles from their raw runs when they lack per-round metadata, seat activity or launch evidence. Keep the original artifacts for comparison.

For rendering work, prepare `rendering.json` alongside the raw artifacts using the [bench workflow](https://github.com/CouchKit/CouchKit/blob/main/Tests/Bench/README.md). The synthetic `rendering()` fixture in `scripts/device-test/test_evidence.py` shows the full JSON shape. Use real measurements only.

- Top-level `base` and `head` are the same full CouchKit SHAs as the bundles.
- `apis` maps each affected operation to `fixture`, `benchmark`, `parity` (true after comparison), `baseMs` and `headMs` (medians in ms). Only a new operation uses `new: true` in place of `baseMs`.
- `games` maps each game, revision and scenario label to entries for `AppleTV5,3` and `AppleTV6,2`. Each has `base` and `head` objects with `build`, `profile` and `clean`. Save the two separate game sample results verbatim. Profile rows contain call counts and cumulative CPU milliseconds. Clean rows contain frame interval p95 and max in ms. Check the +2% gate separately for each comparable benchmark and clean p95.
- Each game build records `sha` (CouchKit revision), `configuration` (Release) and `cdhash` from `codesign -dv --verbose=4 Game.app` after `codesign --verify --strict Game.app`. Keep the app, signing verification and install log for review. DeviceTest records its own app identities separately.

The offline check validates supplied records. Reviewers still verify coverage against the diff, match signed artifacts to installs and inspect raw measurements and parity outputs. Keep device details private when sharing evidence.

## Shared TVs

If several people or agents share TVs, set `DEVICE_LOCK` to a lock tool that has a `device-lock exec --device <tv> --holder <name> -- <command>` interface and a `tvctl` next to it that wraps `devicectl`. Every TV session then holds that TV's lock while it runs, and waits in line when the TV is busy. `DEVICE_LOCK_WAIT_SEC` sets how long to wait; the default is 3600. `DEVICE_LOCK_PRIORITY` is passed as `--priority` if set; the soak tier uses `soak` when it's unset, so nightly soaks yield to PR runs. With `DEVICE_LOCK` set, `--device` takes the lock's names for the TVs, or a class such as `any-a8` for whichever TV of that class is free, instead of devicectl names. Unset, the kit calls `devicectl` directly.

## Reporting an issue from your Apple TV

When something goes wrong on a real TV, one command collects what a maintainer needs, scrubbed of anything that identifies you or your TV:

```bash
scripts/device-test/report-issue --device "My TV"                                 # the DeviceTest host app
scripts/device-test/report-issue --device "My TV" --bundle-id com.example.mygame   # a CouchKit game already on the TV
scripts/device-test/report-issue --device "My TV" --app path/to/MyGame.app         # install a build first
```

With no app given it builds and installs the DeviceTest host, which needs the same signing setup as the test kit. For a game, it first takes a screenshot of what the TV shows. Then it relaunches the game with its console attached for 30 seconds (`--seconds` changes that), so reproduce the issue during that window. `--no-launch` skips the relaunch and the console with it.

**What it collects**

| field | where it comes from |
|---|---|
| Apple TV model, chip, tvOS | `devicectl device info details`; the chip from the same table the test reports use |
| CouchKit version and commit | the newest release in `CHANGELOG.md` and `git describe` of the checkout you run it from. If your game was built with another version, say so in the issue |
| app bundle ID, version, build configuration | the app's `Info.plist` or `devicectl device info apps`. The bundle ID keeps only its last segment; configuration is `Debug` when the runtime logs its Debug-build warning, inferred from how the app was built when known, or `unknown` |
| console | the last 500 lines of the app's console, with counts of JS exceptions, errors and hitches over 50 ms |
| crash logs | allowlisted JSON summaries of the newest two crash logs for the app on the TV (and the newest jetsam event if it names the app): exception, codes, signal, termination, faulting thread, top frames, app version/build, OS, timestamp. Pass `--include-raw-crash` to also include scrubbed raw `.ips` files in the zip |
| frame time | DeviceTest only: p50/p95/p99 frame time and dropped frames over 30 s of the smoke scene |
| memory | DeviceTest only: the footprint over a 20 s run, its peak, and the memory still available |
| WebGL | DeviceTest only: version strings, limits (`getParameter`) and extensions |
| screenshot | `devicectl device capture screenshot`, taken before anything is relaunched and re-encoded to pixels only (IHDR, IDAT, IEND); `--no-screenshot` skips it |

Some data needs the DeviceTest host. A game reports only hitches over 50 ms, not frame-time percentiles. `devicectl` reports no memory figures for a process. tvOS keeps no console history, so logs come only from a launch with the console attached. The bundle lists what it couldn't collect, and why.

**Privacy.** The tool minimizes collection first, then scrubs what remains:
- the TV's name is never written (only its model, chip, and a short salted hash of the UDID);
- crash logs ship as an allowlisted summary by default; raw `.ips` files are omitted unless you opt in with `--include-raw-crash`;
- the bundle ID keeps only its last segment, and private prefix segments are scrubbed everywhere;
- screenshots are re-encoded to keep only image pixel chunks (stripping ICC profiles and ancillary metadata);
- home paths become `~`, and credentials (`Authorization`, `Cookie`/`Set-Cookie`, `Bearer`/`Basic`/`Digest`/`Token`, keyed secrets/tokens/passwords/API keys), ECIDs, serial numbers, team IDs, signing identities, and user/host names are scrubbed from console lines and opted-in crash logs.

The outputs are checked again before they are saved, and nothing is written if any captured value still looks private. `--self-test` runs the scrubber's tests, which don't need a TV.

**Attaching it.** The command prints the folder, which is `~/.local/state/couchkit/device-test/issue-<time>/` unless you pass `--out`. It holds:
- `bundle.json`: the `couchkit-device-test/1` schema with `kind: "issue-report"`;
- `summary.md`;
- `couchkit-issue-<time>.zip`, with the bundle, the console log, the WebGL caps, the re-encoded screenshot, and (only if `--include-raw-crash` was passed) scrubbed raw crash logs.

Open an [Apple TV issue](https://github.com/CouchKit/CouchKit/issues/new?template=apple-tv-issue.yml) and paste `summary.md` into its **Diagnostics** field. Review the zip, then attach it by dragging it into the issue. Read `console.log` and look at the screenshot before you post: the scrubber can't recognise everything, and the screenshot shows whatever was on the TV.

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
