# CouchWords

A 15×15 tabletop word game for 1–4 players (plus bots) with a full 172k-word dictionary loaded via `CouchKit.loadText('words.txt')`, private draggable letter racks on each player's phone, and live board previews on the TV.

## Run on Mac (live reload + real phone QR join)

From the repository root:

```bash
swift run couchkit-preview Examples/CouchWords/game.ts --watch
```

> Note: `words.txt` sits alongside `game.ts` and is loaded automatically via `CouchKit.loadText`.

## Headless frame-budget check

```bash
swift run -c release couchkit-harness --bundle Examples/CouchWords/game.ts \
  --out-dir /tmp/couch-words --budget-avg 12 --budget-max 45
```

## Single-screen browser preview

```bash
cd docs && npm run sync
python3 -m http.server 8080 --directory docs/public/play
# Open http://localhost:8080/?game=CouchWords
```

## Controls

| Input | Lobby | On the board |
|---|---|---|
| Phone / iPad | Tap avatar to edit profile/selfie · tap `READY` | Private 7-tile rack, tap/drag to reorder, shuffle, recall, submit word |
| Keyboard | Arrows navigate · `Enter` / `Space` start | Arrows move cursor · `A`–`Z` place tile · `Space` flip direction · `Backspace` undo · `Enter` play word |
| Siri Remote | Swipe / ring navigate · Select start | Swipe / ring move cursor (left/down at edge opens rack) · Select open rack (Classic), pan (Infinite), or place tile · Rack chips flip direction (`→`/`↓`), shuffle, undo/swap, pass · Play/Pause submit or QR · Menu undo / back / setup |
| Gamepad | D-pad navigate · A start | D-pad move cursor · A open rack / place / confirm · X flip direction · Y undo · B back / setup · Menu submit or QR |

## Word list

`words.txt` is the ENABLE word list (172,820 words, public domain), stored uppercase, one word per line.
