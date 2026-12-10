# Card Night (`CouchPoker`)

Three tabletop card games in one single-file CouchKit script — **Texas Hold'em**, **Blackjack**, and **Gin Rummy** — built for 1–6 players with private hold-to-peek phone hands, tactile betting controls, custom selfie medallions, and procedural lounge jazz.

## Run on Mac (live reload + real phone QR join)

From the repository root:

```bash
swift run couchkit-preview Examples/CouchPoker/game.ts --watch
```

A 1280×720 window opens straight into the Card Night lobby with a live QR code. Scan from phones on the same Wi-Fi to deal private hole cards to each player's browser, or press `Enter` / `Space` to play solo against bots.

## Headless frame-budget check

```bash
swift run -c release couchkit-harness --bundle Examples/CouchPoker/game.ts \
  --out-dir /tmp/card-night --budget-avg 12 --budget-max 45
```

## Single-screen browser preview

```bash
cd docs && npm run sync
python3 -m http.server 8080 --directory docs/public/play
# Open http://localhost:8080/?game=CouchPoker
```

## Controls

| Input | Lobby | At the table |
|---|---|---|
| Phone / iPad | Built-in lobby card (name, selfie, color, READY) | Hold-to-peek private cards, bet stepper, `FOLD` / `CALL` / `RAISE` (or `HIT` / `STAND` / `DRAW`) |
| Keyboard | Arrows choose game/table/bots · `Enter` / `Space` start | `P` peek · `F` fold · `C` / `Space` call · `R` raise · `↑`/`↓` bet · `Esc` setup |
| Siri Remote / Gamepad | D-pad / ring navigate · Select start | D-pad adjust bet · Select / A confirm · Menu setup |
