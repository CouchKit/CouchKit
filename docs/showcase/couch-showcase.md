<script setup>
import { getShowcaseDemo } from '../.vitepress/theme/demos-data'

const demo = getShowcaseDemo('CouchShowcase')
</script>

# CouchShowcase

An interactive four-page demo and real-hardware stress lab for CouchKit (`Examples/CouchShowcase/game.ts`).

<ShowcaseMedia :poster="demo.src" :video-mp4="demo.videoMp4" :video-webm="demo.videoWebm" :alt="demo.alt" :poster-alt="demo.posterAlt" hero eager />

<BrowserPlayLauncher game="CouchShowcase" title="CouchShowcase" variant="banner" />

## What's inside

Navigate across the top tab bar with left/right on the Siri Remote, press down to interact with any page, and press Menu to return to the tab bar (or Menu again to exit to the Apple TV Home Screen).

1. **Gallery (Canvas2D & Filters):** Eight interactive cards demonstrating Bezier/quadratic gradient strokes, marching-ant dashes, `hsl()` shadows, blend modes (`lighter`, `multiply`, `screen`), `createPattern` with `DOMMatrix` transforms, `Path2D` hit-testing, `toDataURL` → `new Image()` round-trips, and a frosted-glass `ctx.filter = 'blur(6px)'` card with italic and `letterSpacing` text.
2. **Pads (Live Controller Switcher):** Displays a live join QR code, connected gamepad/phone state, and five declarative `CouchKit.setPadLayout` presets you can push to every connected phone in real time.
3. **Audio (Foley & Synth Soundboard):** Trigger all seven built-in `CouchAudioEngine` foley presets, custom synth tones/noise, the jazz music loop, music ducking, and controller haptics.
4. **Stress Lab (Real Hardware Benchmarks):** Four load modes (`CACHED` up to 2,000 sprites, `HEAVY` live Bezier + shadow bunnies, `SWARM` up to 4,000 individual draw calls, and `OVERDRAW` up to 22 rotated additive glow layers + blur), paired with a live `CouchKit.perf()` sparkline, pure RGB `IOSurface` color bars, and a Siri Remote input counter.

## Real Apple TV hardware notes

Tested in Release mode on a 2017 Apple TV 4K (`AppleTV6,2`, A10X):

- **`SWARM` (4,000 `fillRect` draw calls/frame):** holds 60 fps, confirming JS-to-Swift call overhead is not the bottleneck.
- **`CACHED` sprites:** runs on `CouchCanvasEngine`'s direct-pixel 1:1 blit fast path even with `imageSmoothingEnabled = true`.
- **`OVERDRAW` (360×360 rotated `'lighter'` layers):** holds 60 fps up to 4 layers before hitting CPU fill-rate limits — useful for calibrating visual budgets on older Apple TVs.

## Run it yourself

**On macOS:**

```bash
git clone https://github.com/CouchKit/CouchKit.git && cd CouchKit
swift run couchkit-preview Examples/CouchShowcase/game.ts --watch
```

**On Apple TV:**

1. Copy `AppleTVPlaytest/Config/Local.xcconfig.example` to `AppleTVPlaytest/Config/Local.xcconfig` and set `DEVELOPMENT_TEAM` to your Apple team ID. The project file needs no edits.
2. Open `AppleTVPlaytest/AppleTVPlaytest.xcodeproj` in Xcode.
3. Select the **`CouchShowcase`** scheme and your paired Apple TV, and confirm the Run configuration is **Release**.
4. Press **Run (`⌘R`)**. See [Apple TV Setup & Troubleshooting](/guide/apple-tv-setup) if you haven't paired your Apple TV yet.

Source: [`Examples/CouchShowcase/game.ts`](https://github.com/CouchKit/CouchKit/blob/main/Examples/CouchShowcase/game.ts)
