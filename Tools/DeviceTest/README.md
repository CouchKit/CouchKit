# DeviceTest

DeviceTest is the Apple TV app and the scenes behind the device test kit. You drive it through `scripts/device-test/`; [Testing on Apple TV](../../docs/guide/testing-on-apple-tv.md) explains how to run it and what each check gates.

| path | what |
|---|---|
| `scenes.json` | golden scenes and their tolerances or known failures; GL errors that are known runtime bugs (`knownGLErrors`); perf smoke budget and A/B settings; soak settings |
| `src/main.js` | runs one scene per launch in a mode: `golden` (read the frame back), `screen` (HUD composited, screenshot), `perf` (frame timing), `soak` (memory footprint slope), `caps` (WebGL limits and extensions, no scene) |
| `src/scenes/` | the deterministic Three.js scenes, plus `gl-churn` for the memory soak |
| `ref/host.html` | the browser host for the reference frames (headless Chrome) |
| `compare/golden-compare.swift` | the reference-vs-TV diff: PSNR, max error, comparison sheets, verdicts |
| `tvos/` | the Apple TV app. Signing goes in `tvos/Config/Local.xcconfig` (gitignored; copy the `.example`) |

Each launch takes `-dt_scene <name> -dt_mode <mode> [-dt_seconds N]` and writes `Library/Caches/<scene>.<mode>.json` (`caps` ignores the scene name), plus `<scene>.png` for golden frames. In golden mode the drawing buffer is 960 pixels wide, the size of the browser canvas.
