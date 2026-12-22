# CouchKit Examples

Every example below is a self-contained script that runs natively on macOS (`couchkit-preview`), headlessly in CI (`couchkit-harness`), and on Apple TV (`tvOS 15+`).

Run commands from the **CouchKit repository root**:

| Example | File | Language | What it shows | Quick run on Mac |
|---|---|---|---|---|
| **[CouchDotsTS](CouchDotsTS/README.md)** | `CouchDotsTS/game.ts` | No-build TypeScript | Minimal erasable `.ts` starter, `createLobby`, floating stick, per-seat `haptic(kind, slot)`, selfie avatars | `swift run couchkit-preview Examples/CouchDotsTS/game.ts --watch` |
| **[Card Night (`CouchPoker`)](CouchPoker/README.md)** | `CouchPoker/game.ts` | No-build TypeScript | Texas Hold'em, Blackjack, Gin Rummy; private hold-to-peek phone hands, betting bar, selfie medallions | `swift run couchkit-preview Examples/CouchPoker/game.ts --watch` |
| **[Tsumiki](Tsumiki/game.js)** | `Tsumiki/game.js` | No-build JavaScript | Modern and classic 1–2P block-stacker; Focus Mode, reactive mixed-voice music, adaptive 4/8-way phone pads | `swift run couchkit-preview Examples/Tsumiki/game.js --watch` |
| **[CouchWords](CouchWords/README.md)** | `CouchWords/game.ts` | No-build TypeScript | 15×15 crossword board, private draggable letter rack, 172k-word dictionary (`loadText`), bots | `swift run couchkit-preview Examples/CouchWords/game.ts --watch` |
| **[CouchSudoku](CouchSudoku/README.md)** | `CouchSudoku/game.ts` | No-build TypeScript | Simultaneous co-op multi-cursor 9×9 Sudoku with per-phone numpad & pencil notes | `swift run couchkit-preview Examples/CouchSudoku/game.ts --watch` |
| **[CouchShowcase](CouchShowcase/README.md)** | `CouchShowcase/game.ts` | No-build TypeScript | 4-page Canvas2D gallery, live controller switcher, audio/foley lab, and 2000-sprite stress test | `swift run couchkit-preview Examples/CouchShowcase/game.ts --watch` |

## Build for Apple TV

`CouchKitTypeScriptPlugin` strips each `game.ts` to `game.js` at build time. Build all the TypeScript examples that way with:

```bash
swift build --package-path Examples
```

`AppleTVPlaytest/AppleTVPlaytest.xcodeproj` packages Card Night, CouchWords, CouchShowcase, and Tsumiki as Apple TV apps. For the others, add `game.ts` and the plugin to your own app target ([Quickstart](../docs/guide/quickstart.md#bundle-the-script)).

## Typecheck & lint all examples

```bash
npm ci && npm run check
```

## Single-screen browser preview

To try the examples in a desktop browser without compiling Swift (single-screen keyboard/gamepad mode, no LAN phone server):

```bash
cd docs && npm run sync
python3 -m http.server 8080 --directory docs/public/play
# Open http://localhost:8080/?game=CouchPoker
```

## Headless frame-budget check

```bash
swift run -c release couchkit-harness --bundle Examples/CouchPoker/game.ts \
  --out-dir /tmp/snaps --budget-avg 12 --budget-max 45
```
