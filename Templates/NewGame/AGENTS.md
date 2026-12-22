# <Game Name> — CouchKit Game Guide

## Files

- `game.ts` — the whole game. It runs in JavaScriptCore on Apple TV, which has no DOM, CSS, or network `fetch`.
- `couchkit.d.ts` — types for `CouchKit.*`, copied from the CouchKit checkout that created this folder. After you update CouchKit, refresh it with `swift run couchkit-harness --print-types > /path/to/this-game/couchkit.d.ts`.
- `tsconfig.json` — strict type checking. `erasableSyntaxOnly` rejects `enum`, runtime `namespace`, constructor parameter properties, and decorators, which CouchKit cannot strip.
- `probes.json` — scenes that `couchkit-harness` renders and times.

## Check every change

Run the type check in this folder:

```bash
npx -p typescript tsc --noEmit
```

Run the CouchKit commands from a CouchKit checkout:

```bash
# Play it on the Mac. Reloads when game.ts changes.
swift run couchkit-preview /path/to/this-game/game.ts --watch

# Render each probe and check the frame budget.
swift run -c release couchkit-harness \
  --bundle /path/to/this-game/game.ts \
  --probes /path/to/this-game/probes.json \
  --out-dir /tmp/game-snapshots \
  --budget-avg 12 --budget-max 45 --json
```

- Open the PNGs in `/tmp/game-snapshots` after a visual change.
- Add a probe to `probes.json` for every new scene and every fixed regression.
- Draw gradients, shadows, and static backgrounds to an offscreen canvas once instead of every frame.

## Players

- Key players, scores, and haptics by `pad.index`. A pad's position in `navigator.getGamepads()` is not a player ID, because it changes when someone joins or drops.
- Pass `{ occupant }` to `CouchKit.sendToPad` for private data, so a new phone in a seat never receives the last player's cards.

## Siri Remote (tvOS App Review §2.4.3)

- Support the Siri Remote for menus and gameplay unless the game requires an extended gamepad.
- The Siri Remote (`gp.isMicroGamepad`) has only `axes[0..1]` (raw touchpad), `buttons[12..15]` (swipe and ring pulses), `buttons[0]` (Select), `buttons[2]` (Play/Pause), and `buttons[9]` (Menu). Give every required action one of these.
- Drive menus with `buttons[12..15]`, not the raw touchpad axes.
- Call `CouchKit.setMenuExitsApp(true)` on the root menu and `false` during play and in submenus.

## Apple TV app

This folder has no Xcode project. To make one, follow [Ship to Apple TV](https://couchkit.github.io/guide/quickstart#_5-ship-to-apple-tv-release-only).

- Always build with `-configuration Release`. Debug builds cannot hold 60 fps on Apple TV.
- Give the app its own bundle identifier. Installing over another app's identifier replaces that app and mixes their saved data.
