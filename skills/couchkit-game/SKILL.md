---
name: couchkit-game
description: Build, iterate, and verify an Apple TV + Wi-Fi phone game in TypeScript or JavaScript using CouchKit. Use when creating a new CouchKit game, debugging tvOS Canvas2D/JSC rendering or frame budgets, or preparing a Release Apple TV deploy.
---

# Building a CouchKit Game

Use this workflow whenever you create or modify a CouchKit game (`game.ts` or `game.js`).

## 1. Know the Runtime Boundaries

- **TV screen (`game.ts`):** Runs inside Apple's JavaScriptCore with a `1280×720` logical Canvas2D surface (`document.getElementById('game').getContext('2d')`), standard `navigator.getGamepads()`, `requestAnimationFrame`, `setTimeout` / `setInterval` (frame precision), `localStorage`, and the `CouchKit.*` namespace. There is **no DOM, CSS, network `fetch`, `Audio`, or `WKWebView`** on Apple TV.
- **Phones (`/pad`):** Real Safari/Chrome web pages served over home Wi-Fi (`:7742`). Configure declaratively with `CouchKit.setPadLayout(spec)` or serve full custom HTML/CSS/Canvas with `CouchKit.setPadHTML(html)` + `/couchkit-phone.js`.
- **No-build TypeScript (`game.ts`):** Keep `"erasableSyntaxOnly": true` in `tsconfig.json`. Allowed: type annotations, `interface`, `type`, generics, `as`, `satisfies`, `import type`. Avoid `enum`, runtime `namespace`, constructor parameter properties, and decorators (use `as const` objects instead).
- **Exact API types:** Read `Sources/CouchKit/Resources/couchkit.d.ts` (or run `swift run couchkit-harness --print-types` in a downstream repo).

## 2. Scaffold or Start Fast

From the CouchKit repo root, scaffold a clean starter with:

```bash
./scripts/new-game.sh Examples/MyGame --name "My Game" --template arcade
# Templates: arcade | dual-stick | cards | custom-html
```

## 3. Core Game Loop Checklist

1. **Draw the join QR code** when seats are open using `CouchKit.padUrl()` and `CouchKit.drawQR(ctx, url, x, y, size)` (poll `padUrl()` in the frame loop until non-empty).
2. **Support the Siri Remote by default alongside phones and gamepads:** Read `navigator.getGamepads()` each frame (`axes` `[lx, ly, rx, ry]`, 17 standard buttons) so the Siri Remote, DualSense, Xbox, and Wi-Fi phones all drive the game.
   - Key players and haptics by `pad.index` in an object or `Map`. Array position is not a player ID: it changes when someone joins or drops.
   - **Default Siri Remote rule (tvOS App Review §2.4.3):** Support the Siri Remote for both menu navigation and gameplay by default, unless the game requires an extended or MFi gamepad.
   - A Siri Remote (`gp.isMicroGamepad` or `gp.style === 'siri'`) provides only `axes[0..1]` (raw touchpad position), `buttons[12..15]` (discrete swipe/clickpad ring pulses), `buttons[0]` (Select), `buttons[2]` (Play/Pause), and `buttons[9]` (Menu). Do not gate required menu or gameplay actions behind `B` (`1`), `Y` (`3`), shoulders/triggers (`4..7`), stick clicks (`10..11`), or the right stick (`axes[2..3]`) without a Siri Remote equivalent.
   - Drive menus from `buttons[12..15]` and ignore raw `axes[0..1]` when `gp.isMicroGamepad` is true so thumb-down position never misfires a direction.
   - Call `CouchKit.setMenuExitsApp(true)` on root menus and `false` during gameplay or submenus (`CouchKit.createLobby` manages this automatically when `manageMenuExit: true`).
   - Adapt on-screen prompts when `gp.style === 'siri'` (`CouchKit.drawPadBadge(ctx, x, y, r, 'A' | 'X' | 'MENU', 'siri')`).
   - Pass `ignoreMicroGamepads: true` in `CouchKit.createLobby(...)` only for controller-required games (such as twin-stick shooters).
3. **Synthesize tactile sound without audio files:** Call `CouchKit.playFoley('uiTick' | 'confirm' | 'error' | 'cardSlide' | 'chipClink' | 'buzzer' | 'fanfare')` or `CouchKit.playTone(...)`, and `CouchKit.haptic('medium', slot)` for tactile phone feedback.
4. **Stay under 60 fps CPU budget (16.67 ms/frame; gate at <= 12 ms avg / <= 45 ms max):**
   - Cache static backgrounds, boards, and sprite sheets onto offscreen canvases (`document.createElement('canvas')`) at startup instead of redrawing gradients or shadows every frame.
   - Avoid allocating large arrays or `createLinearGradient` inside hot per-tile loops.
   - Read `CouchKit.perf()` during profiling to inspect draw vs. present time.

## 4. Mandatory Self-Verification Loop

Never finish a visual or gameplay edit without running the headless gate and inspecting the rendered screenshots:

```bash
# 1. Static TypeScript + CouchKit stripper check
npx tsc --noEmit
swift run couchkit-harness --check-ts path/to/game.ts --json

# 2. Headless render, probes, and frame-budget gate
swift run -c release couchkit-harness \
  --bundle path/to/game.ts \
  --probes path/to/probes.json \
  --out-dir /tmp/ck-verify \
  --budget-avg 12 --budget-max 45 --json
```

3. Open and visually inspect every PNG written to `/tmp/ck-verify/` to verify typography legibility from 10 feet away, QR placement, safe margins (keep HUD inside `64px` TV overscan margin), and zero overlapping text.
4. For interactive playtesting with real phones on Wi-Fi, run:
   ```bash
   swift run couchkit-preview path/to/game.ts --watch
   ```

## 5. Deploying to Apple TV Hardware

- **Bundling `game.ts`:** add it to the app target's Copy Bundle Resources phase, add `CouchKitTypeScriptPlugin` under Build Phases → Run Build Tool Plug-ins, and set `EXCLUDED_SOURCE_FILE_NAMES = *.ts *.mts *.cts`. The build bundles `game.js`; tvOS does not run raw `.ts`. Pass `-skipPackagePluginValidation` to `xcodebuild`.
- **Always build `-configuration Release`**, never Debug (`-Onone` tanks CPU Canvas2D blits).
- Give every game a unique `PRODUCT_BUNDLE_IDENTIFIER` so installs never overwrite another game's app or `localStorage`.
- Run `couchkit-harness` before every hardware deploy.
