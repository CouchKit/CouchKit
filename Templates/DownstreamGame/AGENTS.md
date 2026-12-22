# <Game Name> — CouchKit Downstream Workflow & Regression Guardrails

Copy this template into your CouchKit game repository's root `AGENTS.md` and customize the app scheme, device ID, and probe list.

## 1. Device Deploys (Always Release, Never Debug)
- **Apple TV (`tvOS`):** Always run `./scripts/deploy-tvos.sh` (or `npm run deploy:tvos`).
  - Always build with `-configuration Release`. Debug (`-Onone`) tanks `CouchCanvasEngine` CPU blits on Apple TV hardware.
  - Never deploy to hardware before the headless `couchkit-harness` frame-budget and snapshot gate passes.

## 2. Pre-Deploy Regression Gates
1. **Static TypeScript & syntax gate (for no-build `game.ts`):**
   - Keep `tsconfig.json` (`"erasableSyntaxOnly": true`, `"noEmit": true`) in the repo root so `tsc --noEmit` catches non-erasable TS (`enum`, runtime `namespace`, constructor parameter properties) immediately.
   - Add `game.ts` to the tvOS app target and `CouchKitTypeScriptPlugin` to its **Run Build Tool Plug-ins** phase. Each build strips `game.ts` to `game.js` in the app; the tvOS runtime does not run raw `.ts`. Set `EXCLUDED_SOURCE_FILE_NAMES = *.ts *.mts *.cts` on the target to keep the source out of the app.
   - Run `couchkit-harness --check-ts game.ts` for the same check without a build. Any unsupported TS construct exits non-zero with an Xcode-formatted `file:line:col: error:` message and exact workaround.
   - If your game needs `enum`, decorators, multi-file ES module `import`s, or npm packages, add an optional bundler (`esbuild src/main.ts --bundle --format=iife --outfile=game.js`) instead of no-build `.ts`.
2. Run your syntax/typecheck + bundle build + `couchkit-harness` before every hardware deploy:
   ```bash
   swift run -c release --package-path Packages/CouchKit couchkit-harness \
     --bundle path/to/game.ts \
     --probes build/tvos-probes.json \
     --out-dir /tmp/tvos-snapshots \
     --budget-avg 12 \
     --budget-max 45
   ```
3. Inspect the generated 16:9 PNG keyframes in `/tmp/tvos-snapshots/` after visual or layout changes.
4. Add a targeted probe or assertion in `build/tvos-probes.json` for every new scene, interactive mode, or fixed regression.
5. Keep steady-state `CouchCanvasEngine` frame budgets under **12 ms avg / 45 ms max** (60 fps = 16.67 ms budget) and avoid per-frame offscreen canvas rebuilds or uncached gradient allocations.

## Bundle Identifier
- Every app or game gets its own `PRODUCT_BUNDLE_IDENTIFIER` (for example `com.yourteam.<gamename>`). Never borrow another app's id: installing over it replaces that app on the Apple TV and mixes its saved data.
- Free Personal Team signing profiles expire every 7 days and require Xcode to reissue them before re-installing on hardware.

## Siri Remote by Default (tvOS App Review §2.4.3)
- Support the **Siri Remote** for both menu navigation and gameplay by default unless this game requires an extended or MFi gamepad.
- Siri Remote (`gp.isMicroGamepad` / `gp.style === 'siri'`) exposes only `axes[0..1]` (raw touchpad), `buttons[12..15]` (discrete swipe/ring pulses), `buttons[0]` (Select), `buttons[2]` (Play/Pause), and `buttons[9]` (Menu). Never gate required controls behind `B` (`1`), `Y` (`3`), shoulders/triggers (`4..7`), stick clicks (`10..11`), or the right stick (`axes[2..3]`) without a Siri Remote equivalent.
- Drive menus with `buttons[12..15]` (ignore raw `axes[0..1]` when `gp.isMicroGamepad` is true so thumb-down position never misfires).
- Call `CouchKit.setMenuExitsApp(true)` on root menus and `false` during gameplay or submenus (`CouchKit.createLobby` handles this when `manageMenuExit: true`).
- Adapt on-screen button hints when `gp.style === 'siri'` (`CouchKit.drawPadBadge(ctx, x, y, r, 'A' | 'X' | 'MENU', 'siri')`).
- Pass `ignoreMicroGamepads: true` in `CouchKit.createLobby(...)` only for controller-required games (and declare the controller requirement in tvOS metadata).

## 3. Worktree Isolation & Local Pre-Push Hook
- Run parallel feature threads in separate git worktrees (`git worktree add`) so uncommitted work never leaks into another thread's tvOS bundle or deploy.
- Enable the local pre-push hook once per checkout:
  ```bash
  git config core.hooksPath .githooks
  chmod +x .githooks/pre-push
  ```
