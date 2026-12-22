# CouchDotsTS (No-Build TypeScript Starter)

A complete single-file TypeScript couch arena game that runs **directly without a bundler or Node build step**. `couchkit-preview` and `couchkit-harness` strip erasable TypeScript syntax (`interface`, `type`, annotations, generics, `as const`, `satisfies`) as they load it, and `CouchKitTypeScriptPlugin` does the same when you build an Apple TV app. Line numbers stay 1:1.

## Run on Mac (live reload + real phone QR join)

From the repository root:

```bash
swift run couchkit-preview Examples/CouchDotsTS/game.ts --watch
```

Scan the QR code in the lobby from any phone on the same Wi-Fi, or press `Enter` / `Space` to start solo against bots.

## Static TypeScript check & headless budget gate

```bash
# 1. Static erasable-TS + JavaScriptCore syntax validation (fails with file:line:col on enum/namespace/imports)
swift run couchkit-harness --check-ts Examples/CouchDotsTS/game.ts

# 2. Optional full type check with TypeScript 5.8+ (erasableSyntaxOnly: true)
npx tsc -p Examples/CouchDotsTS/tsconfig.json

# 3. Headless native CouchCanvasEngine frame-budget & snapshot gate
swift run -c release couchkit-harness --bundle Examples/CouchDotsTS/game.ts \
  --out-dir /tmp/couchdots-ts --budget-avg 12 --budget-max 45
```

## Controls

| Input | Lobby | Arena |
|---|---|---|
| Keyboard | Arrows navigate · `Enter` / `Space` start | Arrows / `WASD` move · `Space` dash · `Esc` lobby |
| Phone / iPad | Built-in `lobby` widget (name, color, selfie, READY) | Floating joystick + `DASH` (bit 0) + `PING` action |
| Siri Remote | Swipe / ring navigate · Select start | Touchpad / D-pad move · Select dash · Play/Pause ping · Menu lobby |
| Gamepad | D-pad / stick navigate · A start | Left stick / D-pad move · A dash · X ping · Menu lobby |

## What this example demonstrates

- Erasable TypeScript with no bundler (`interface`, `type`, `as const`, `satisfies CouchPadLayoutSpec`, generics)
- `CouchKit.createLobby` with phase switching (`lobby` → `play`)
- Per-seat haptics (`CouchKit.haptic('medium', p.slot)`) so only the scoring player's phone buzzes
- Live selfie/profile avatars via `CouchKit.onPadProfile`
