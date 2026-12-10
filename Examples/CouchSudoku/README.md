# CouchSudoku

Simultaneous co-op 9×9 Sudoku for 1–4 players. Every connected phone gets its own color-coded cursor on the shared TV board plus a dedicated `1–9` numpad and pencil-notes toggle so the whole couch can solve together in real time.

## Run on Mac (live reload + real phone QR join)

From the repository root:

```bash
swift run couchkit-preview Examples/CouchSudoku/game.ts --watch
```

## Headless frame-budget check

```bash
swift run -c release couchkit-harness --bundle Examples/CouchSudoku/game.ts \
  --out-dir /tmp/couch-sudoku --budget-avg 12 --budget-max 45
```

## Single-screen browser preview

```bash
cd docs && npm run sync
python3 -m http.server 8080 --directory docs/public/play
# Open http://localhost:8080/?game=CouchSudoku
```

## Controls

| Input | Lobby | Solving grid |
|---|---|---|
| Phone / iPad | Built-in lobby card (name, color, READY) | D-pad moves your cursor · `1`–`9` enter digit · toggle `NOTES` · `CLEAR` |
| Keyboard | Arrows pick difficulty · `Enter` / `Space` start | Arrows / `WASD` move · `1`–`9` digit · `Shift+1`–`9` pencil note · `N` toggle notes · `H` hint |
| Siri Remote | Swipe / ring navigate · Select start | Swipe / ring move · Select pick digit or erase · Play/Pause notes · Menu pause (hint, undo, redo, lobby) |
| Gamepad | D-pad / stick navigate · A start | D-pad / stick move · A pick digit · B erase · X notes · Y hint · L1/R1 undo/redo · Menu pause |
