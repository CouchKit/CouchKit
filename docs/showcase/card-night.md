<script setup>
import { getShowcaseDemo } from '../.vitepress/theme/demos-data'

const demo = getShowcaseDemo('CouchPoker')
</script>

# Card Night

Three living-room card games — **Texas Hold'em**, **Blackjack**, and **Gin Rummy** — running from a single no-build TypeScript file (`Examples/CouchPoker/game.ts`).

<ShowcaseMedia :poster="demo.src" :video-mp4="demo.videoMp4" :video-webm="demo.videoWebm" :alt="demo.alt" :poster-alt="demo.posterAlt" hero eager />

<BrowserPlayLauncher game="CouchPoker" title="Card Night" variant="banner" />

## How it plays

Card Night is built for a group around one TV. Everyone scans the QR code on the table to join from their phone browser with no app install. Each player's cards stay private on their phone — hold the cards to peek, release to hide them from anyone sitting nearby.

- **Switch games without leaving the table:** Press Play/Pause on the Siri Remote (or flip from Table Setup) to switch between Texas Hold'em, Blackjack, and Gin Rummy.
- **Play solo or with friends:** Empty seats automatically fill with animated bots, and friends can join mid-session by scanning the QR code.
- **TV + phone haptics & sound:** Card slides, chip clinks, and the background jazz loop are all generated natively by `CouchAudioEngine` with zero bundled audio files.

## What it demonstrates in CouchKit

| Feature | How Card Night uses it |
|---|---|
| **Private phone hands** | Sends per-seat hand state with `CouchKit.sendToPad(slot, payload, { occupant })` so no player's cards ever reach another phone, even across seat handoffs. |
| **Player profiles & avatars** | Uses `CouchKit.onPadProfile` and `CouchKit.hostProfile()` to show names and portrait avatars around the table. |
| **60 fps CPU Canvas2D** | Pre-renders cards, felt textures, and UI panels into offscreen canvases and blits them on `CouchCanvasEngine`'s direct-pixel fast path (~8.9 ms avg on Mac, 60 fps on Apple TV 4K). |
| **Procedural audio** | Uses `CouchAudioEngine` for card/chip foley, `playMusic('jazz')`, and smooth volume ducking. |
| **Apple TV Home exit** | Calls `CouchKit.setMenuExitsApp(true)` while Table Setup is open, so pressing Menu once pauses and pressing Menu again returns to the Apple TV Home Screen. |

## Run it yourself

**On macOS:**

```bash
git clone https://github.com/CouchKit/CouchKit.git && cd CouchKit
swift run couchkit-preview Examples/CouchPoker/game.ts --watch
```

**On Apple TV:**

1. Copy `AppleTVPlaytest/Config/Local.xcconfig.example` to `AppleTVPlaytest/Config/Local.xcconfig` and set `DEVELOPMENT_TEAM` to your Apple team ID. The project file needs no edits.
2. Open `AppleTVPlaytest/AppleTVPlaytest.xcodeproj` in Xcode.
3. Select the **`CardNight`** scheme and your paired Apple TV, and confirm the Run configuration is **Release**.
4. Press **Run (`⌘R`)**. See [Apple TV Setup & Troubleshooting](/guide/apple-tv-setup) if you haven't paired your Apple TV yet.

Source: [`Examples/CouchPoker/game.ts`](https://github.com/CouchKit/CouchKit/blob/main/Examples/CouchPoker/game.ts)
