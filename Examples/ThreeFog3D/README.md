# ThreeFog3D

A Three.js r187 `WebGLRenderer` running on CouchKit3D's WebGL 2 context. The camera drifts down a pillared hall through volumetric fog. The fog is a static 64³ `Data3DTexture`, built once, uploaded with `texStorage3D` and `texSubImage3D`, and raymarched in the fragment shader, which scrolls through it over time. The HUD in the corner shows the shader precision formats, the active attribute and uniform counts Three read from `getActiveAttrib`/`getActiveUniform`, and the frame rate.

It exists to exercise the shader-query and 3D-texture APIs on real Apple TV hardware.

## Run it

```bash
cp tvos/Config/Local.xcconfig.example tvos/Config/Local.xcconfig   # set your team and bundle id prefix
DEVICE_ID=<apple-tv-udid> ./deploy.sh
```

`deploy.sh` bundles `src/main.js` with esbuild, builds the tvOS app in Release, then installs and launches it. Arguments after the script name are passed to the app:

- `-tf_render_scale 0.6` sets the drawing-buffer scale. The default is 0.6 on Apple TV HD and 0.75 on Apple TV 4K.
- `-tf_capture 1` saves `frame-6s.png` and `frame-12s.png` to the app's `Library/Caches`, next to the `report.json` stats file. `deploy.sh` prints the `devicectl device copy from` command that fetches them.
- `-tf_fixed 1` renders one deterministic frame (t = 6 s), saves it as `fixed.png` with `readPixels`, and reads the 3D texture back through the GPU to check it against the uploaded bytes. The same bundle runs in a desktop browser for a reference frame.
- `-tf_scene smoke` runs a raw-WebGL scene that only uses long-standing calls, for frame-time A/B runs against `main`. It logs p50/p95/p99 frame times, dropped frames per minute and per-call micro-benchmarks.
- `-tf_soak 1` keeps `texSubImage3D` and the shader queries busy and logs the memory footprint every 10 s (the perf window and upload bench are skipped, so `report.json` holds the memory series). Add `-tf_soak_gc 1` to request a GC before each sample, or `-tf_soak_no_churn 1` for a control run.
- `-tf_fog_steps 0` turns the fog off, to measure what it costs on the GPU. `-tf_seconds N` sets the measurement window.

## Quality per device

The demo picks a quality level for each device and shows it in the overlay (`quality …`, GPU tier, fog steps, fog volume size, render scale). The levels are in `src/quality.js`:

| level | target | fog steps |
|---|---|---|
| `full` | 60 fps | 20 |
| `hd-60` | 60 fps | 12 |
| `hd-60-lite` | 60 fps | 8 |
| `hd-30` | 30 fps | 16 |

- **Starting level:** the Apple TV HD (A8, `AppleTV5,x`) starts at `hd-60`. Newer models start at `full`.
- **Adaptive governor:** after a 3 s warmup, the governor ignores isolated stalls and brief `<= 200 ms` bursts, and steps down one level whenever sustained misses exceed 3% across two consecutive 2-second windows. Auto mode stays at or above 60 fps (`hd-60-lite` is the auto floor; `hd-30` is manual-only). After holding `< 0.5%` misses for 10 s, it probes back up one level with exponential backoff (up to 160 s) and a 60 s oscillation cooldown so it never thrashes. The overlay and perf report show the rate the host actually applied.
- **Render scale:** set at launch from the model, 0.6 on the HD and 0.75 elsewhere.
- **Pinning:** `-tf_quality <level>` disables the governor and pins a level (including sub-60 levels such as `hd-30` via `CouchKit.setFrameRate(30)`). Fixed frames always use `full`; perf runs (`-tf_seconds`) and soaks hold their starting level.

