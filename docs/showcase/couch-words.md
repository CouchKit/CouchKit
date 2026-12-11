<script setup>
import { getShowcaseDemo } from '../.vitepress/theme/demos-data'

const demo = getShowcaseDemo('CouchWords')
</script>

# CouchWords

A living-room crossword-style word game for **one to four players**, running from a single no-build TypeScript file (`Examples/CouchWords/game.ts`) plus a word list (`words.txt`).

<ShowcaseMedia :poster="demo.src" :video-mp4="demo.videoMp4" :video-webm="demo.videoWebm" :alt="demo.alt" :poster-alt="demo.posterAlt" hero eager />

<BrowserPlayLauncher game="CouchWords" title="CouchWords" variant="banner" />

## How it plays

CouchWords adapts to whoever is in the room:

- **Solo on the TV:** When no phone is connected, Seat 1's wooden tile rack appears right on the TV so you can play a full match against bots using only the Siri Remote or a gamepad.
- **Multiplayer with phones:** Scan the QR code and every player gets a private tile rack and zoomable board on their phone, with drag-and-drop placement, shuffle, swap, and recall.
- **Classic or Infinite boards:** Play a standard 15×15 board (60 or 100 tiles) or an expanding Infinite board that scrolls as the crossword grows.
- **House rules:** Pick Casual, Tabletop (challengeable plays), or Strict rules, and toggle **Word Check** on or off. When Word Check is on, phones get a built-in Word Lookup button backed by the TV's dictionary; when off, lookup is hidden and disabled on the TV.

## What it demonstrates in CouchKit

| Feature | How CouchWords uses it |
|---|---|
| **Custom mobile controller** | Embeds a full touch-friendly board and tile rack via `CouchKit.setPadHTML(...)`, locked against Safari pinch-zoom and accidental text selection. |
| **Bundled dictionary loading** | Loads `words.txt` synchronously at startup with `CouchKit.loadText('words.txt')` for instant move validation and bot AI. |
| **Adaptive privacy** | `Solo TV Rack` defaults to `Auto`: tiles show on the TV when playing solo and stay hidden on phones as soon as a phone joins. |
| **Consistent performance** | Caches tile sprites and static board chrome to hold ~5.0 ms avg in `couchkit-harness` and locked 60 fps on Apple TV. |

## Run it yourself

**On macOS:**

```bash
git clone https://github.com/CouchKit/CouchKit.git && cd CouchKit
swift run couchkit-preview Examples/CouchWords/game.ts --watch
```

**On Apple TV:**

1. Copy `AppleTVPlaytest/Config/Local.xcconfig.example` to `AppleTVPlaytest/Config/Local.xcconfig` and set `DEVELOPMENT_TEAM` to your Apple team ID. The project file needs no edits.
2. Open `AppleTVPlaytest/AppleTVPlaytest.xcodeproj` in Xcode.
3. Select the **`CouchWords`** scheme and your paired Apple TV, and confirm the Run configuration is **Release**.
4. Press **Run (`⌘R`)**. See [Apple TV Setup & Troubleshooting](/guide/apple-tv-setup) if you haven't paired your Apple TV yet.

Source: [`Examples/CouchWords/game.ts`](https://github.com/CouchKit/CouchKit/blob/main/Examples/CouchWords/game.ts)
