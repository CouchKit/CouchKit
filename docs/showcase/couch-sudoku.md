<script setup>
import { getShowcaseDemo } from '../.vitepress/theme/demos-data'

const demo = getShowcaseDemo('CouchSudoku')
</script>

# CouchSudoku

A calm **1–4 player co-op Sudoku** on warm editorial paper, running from a single no-build TypeScript file (`Examples/CouchSudoku/game.ts`).

<ShowcaseMedia :poster="demo.src" :video-mp4="demo.videoMp4" :video-webm="demo.videoWebm" :alt="demo.alt" :poster-alt="demo.posterAlt" hero eager />

<BrowserPlayLauncher game="CouchSudoku" title="CouchSudoku" variant="banner" />

## How it plays

CouchSudoku brings up to four players onto one shared 9×9 board:

- **Technique-graded unique-solution puzzles:** Every puzzle is verified for a single unique solution across **Easy**, **Medium**, **Hard**, and **Expert** (22–26 clues), generated incrementally in the background with zero frame stalls.
- **Thoughtful solving tools:** 3×3 pencil-mark mini-grids with optional **Auto-Clean Notes**, full **Undo / Redo** history, **Smart Hints** with plain-English explanations, toggleable **Mistake Check**, and clean-solve **Best Times** in `localStorage`.
- **Solo or 1–4 player co-op with late join:** Start solo from the pre-game lobby or scan the QR code on your phone anytime — even mid-puzzle — to claim your own colored cursor and touch number pad.

## What it demonstrates in CouchKit

| Feature | How CouchSudoku uses it |
|---|---|
| **CoreText editorial typography** | Combines Apple's **New York (`ui-serif`)** headings, 9-weight **SF Pro (`system-ui`)** digits, `letterSpacing`, and `fontVariantNumeric = 'tabular-nums'` clocks. |
| **Declarative multi-phase phone pad** | Uses `CouchKit.setPadLayout` with `lobby` and `play` phases (portrait D-pad, 3×3 digit grid with live remaining counts via `couchPatch`, plus Notes / Erase / Undo / Hint). |
| **Pre-game lobby + mid-match join** | Uses `CouchKit.createLobby` for difficulty and rule picks before starting, while keeping `onPadMessage` open so friends can scan in mid-puzzle. |
| **Sub-millisecond CPU Canvas2D** | Caches board paper and static chrome on offscreen canvases to run at **~0.6–1.2 ms/frame** in `couchkit-harness`. |

## Run it yourself

**On macOS:**

```bash
git clone https://github.com/CouchKit/CouchKit.git && cd CouchKit
swift run couchkit-preview Examples/CouchSudoku/game.ts --watch
```

**On Apple TV:**

CouchSudoku does not have a dedicated scheme in `AppleTVPlaytest`. To run it on your Apple TV, bundle `Examples/CouchSudoku/game.ts` in a tvOS app target following [Quickstart → Ship to Apple TV](/guide/quickstart#_5-ship-to-apple-tv-release-only).

Source: [`Examples/CouchSudoku/game.ts`](https://github.com/CouchKit/CouchKit/blob/main/Examples/CouchSudoku/game.ts)
