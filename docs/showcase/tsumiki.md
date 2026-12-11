<script setup>
import { withBase } from 'vitepress'
import { getShowcaseDemo } from '../.vitepress/theme/demos-data'

const demo = getShowcaseDemo('Tsumiki')
</script>

# Tsumiki

*Good vibes, clean lines.* Tsumiki (積み木) is Japanese for building blocks.

A single-file (`Examples/Tsumiki/game.js`) modern and classic block-stacker for **one or two players** built on `CouchCanvasEngine` and `CouchAudioEngine`. It runs at **~0.8 ms/frame** on CPU Canvas2D with reactive pentatonic music.

<ShowcaseMedia :poster="demo.src" :video-mp4="demo.videoMp4" :video-webm="demo.videoWebm" :alt="demo.alt" :poster-alt="demo.posterAlt" hero eager />

<BrowserPlayLauncher game="Tsumiki" title="Tsumiki" variant="banner" />

## Modes & Mechanics

- **Modern Guideline:** **Relax** (endless, steady speed), **Marathon** (150 lines, rising speed), **Sprint 40L**, **Ultra 2:00**, and **2-Player Versus** (couch 2P or CPU Easy/Normal/Hard with shared piece sequences, garbage cancellation, and speed-ups every 40 s).
  - Full 7-bag randomizer, SRS wall kicks (including I-piece kicks), 3-corner T-Spin Mini & Full detection, Hold, 5-Next preview, ghost piece, 500 ms lock delay, DAS `133 ms` / ARR `30 ms`, and IRS/IHS buffered rotation & hold.
- **Classic (strict rules):** Frame-exact 60 Hz gravity table through the **Level 29 Killscreen**, `16f / 6f` wall-charge DAS, classic rotation with zero wall kicks, 0 ms lock delay + authentic 10–18f ARE, 1-reroll randomizer, cycling brand palettes, Quad Rate %, and I-piece drought meter.
- **Focus Mode:** Hides the corner title mark, labels, and extra chrome on a dark vignette with a larger centered well, borderless **Hold** / **Next**, and tabular **Lines** / **Score**. Toggle via the title screen (`HUD: Full / Focus`), Pause menu, **`F`** key, or **L3/R3** stick click.

<img :src="withBase('/images/tsumiki-classic.webp')" alt="Tsumiki Classic mode rendered natively by CouchCanvasEngine" width="1280" height="720" decoding="async" class="ck-showcase-hero" />

## What it demonstrates in CouchKit

| Feature | How Tsumiki uses it |
|---|---|
| **Reactive mixed-voice music** | Schedules sample-accurate chords and bass pulses on `CouchKit.audioTime()` via mixed-voice `playTone` / `playNoise`, thickening harmony layers as the stack climbs and strumming on clears. |
| **Title screen & attract well** | Uses `CouchKit.createLobby` for seating, settings, and phone join state while drawing a custom strings-and-attract title screen directly on the Canvas2D stage. |
| **Sub-millisecond Canvas2D** | Pre-bakes piece sprites, background plates, and cached well stacks to run under `1 ms/frame` in `couchkit-harness` and a locked 60 fps on Apple TV. |
| **Adaptive phone controllers** | Pushes declarative 8-way D-pad + dedicated `DROP` + rotate/hold layouts over Wi-Fi, automatically switching to a 4-way layout in Classic mode. |

## Controls

- **Gamepad (PS5 / Xbox / MFi):** D-pad or Left Stick to move (with a `140 ms` slide lockout cone on Stick Up to prevent accidental hard drops), `A` CW, `B`/`X` CCW, `Y`/`LB`/`RB`/`LT`/`RT` Hold, `D-Pad Up` Hard Drop, `Menu` Pause, `L3`/`R3` Focus toggle.
- **Phone Controller:** Declarative 8-way D-pad, dedicated `DROP` button, CW/CCW rotate, Hold, and per-button haptics (switches to a 4-way layout in Classic).
- **Siri Remote & Keyboard:** Swipe/click support on tvOS; in the browser or macOS preview, use `←`/`→` Move, `↓` Soft Drop, `Space` Hard Drop, `↑`/`X` CW, `Z` CCW, `C`/`Shift` Hold, `F` Focus, and `P`/`Esc` Pause.

## Run it yourself

**On macOS:**

```bash
git clone https://github.com/CouchKit/CouchKit.git && cd CouchKit
swift run couchkit-preview Examples/Tsumiki/game.js --watch
```

**On Apple TV:**

1. Copy `AppleTVPlaytest/Config/Local.xcconfig.example` to `AppleTVPlaytest/Config/Local.xcconfig` and set `DEVELOPMENT_TEAM` to your Apple team ID. The project file needs no edits.
2. Open `AppleTVPlaytest/AppleTVPlaytest.xcodeproj` in Xcode.
3. Select the **`Tsumiki`** scheme and your paired Apple TV, and confirm the Run configuration is **Release**.
4. Press **Run (`⌘R`)**. See [Apple TV Setup & Troubleshooting](/guide/apple-tv-setup) if you haven't paired your Apple TV yet.

Source: [`Examples/Tsumiki/game.js`](https://github.com/CouchKit/CouchKit/blob/main/Examples/Tsumiki/game.js)
