# Live Reload & Dev Loop

The fastest way to build a CouchKit game is on your Mac, with real phones in your friends' hands. `couchkit-preview --watch` reloads your script every time you save, and nobody has to re-scan the QR code.

```bash
swift run couchkit-preview game.js --watch
```

```
CouchKit Phone Pad URL: http://192.0.2.23:7742/pad
[couchkit-preview] Watching game.js for changes
[couchkit-preview] Reloaded game.js
```

## What happens on save

1. The file watcher sees the save. In-place writes and atomic rename saves (VS Code, Vim, Xcode) are both detected. If the file's inode is replaced, a 400 ms `stat` poll re-arms the watcher.
2. After a 150 ms debounce, the preview builds a **brand-new** `JSContext` and `CouchCanvasEngine`, then evaluates the bundled shim and your script into it.
3. If evaluation succeeds, the new context is swapped in immediately and `Reloaded game.js` is logged.
4. If your script throws while it loads, for example from a syntax error or a bad top-level call, the new context is thrown away. The previous version keeps running:

```
[couchkit-preview] Reload failed — keeping previous version running.
  /Users/you/my-game/game.js:42: error: SyntaxError: Unexpected token '}'
```

## What survives a reload

| Item | After a reload |
|---|---|
| Pad server and connected phones | **Kept.** The server is never restarted, so phones keep their seats and their gamepad input keeps flowing. |
| `localStorage` | **Kept** for the whole preview session (it's in memory, and cleared when you quit the preview) |
| Keyboard state (gamepad slot 0) | Kept |
| Game state (JS variables) | **Reset.** The script runs from the top in a fresh context. |
| Phone profiles and lobby picks | **Reset.** `getPadProfile` and a `createLobby` roster's names and colors live in the JS context, so they're empty until a phone sends them again. Reload a phone's page to re-send. |
| Offscreen canvases, images, fonts cached by your script | Rebuilt by your script |
| Music | Stopped, because the old context can no longer stop it. Call `playMusic` again at startup. |
| Pad layout | Your script calls `setPadLayout` again, which updates what `/pad` serves. Phones that are already connected keep their current page until they reload it, so push changes to them with `couchLayout` / `couchPatch` if you need to. |

Only `game.js` itself is watched. Files read with `CouchKit.loadText` (dictionaries, level data) are re-read on the next reload, so save `game.js` to pick up their changes.

::: warning Runtime errors after load
Only exceptions thrown **while the script is being evaluated** cause a rollback. Once the new version is swapped in, an exception inside a `requestAnimationFrame` callback, timer, or event handler is logged as `[couchkit-preview JS Exception] …` and the new version stays live. The window also shows the message, file, and line until the next reload.
:::

## Keep your place while you iterate

Game state resets on every reload, but `localStorage` doesn't. A few lines let you land back in the scene you're tuning instead of replaying from the title screen:

```js
const DEV_KEY = 'dev_resume';

// Restore on boot (in preview, localStorage outlives each reload).
const resume = JSON.parse(localStorage.getItem(DEV_KEY) || 'null');
if (resume) startLevel(resume.level, resume.seed);

// Remember where you are whenever it changes.
function onLevelStart(level, seed) {
  localStorage.setItem(DEV_KEY, JSON.stringify({ level, seed }));
}
```

Remove the key, or gate the restore on a debug flag, before you ship. On tvOS `localStorage` is persistent ([Saves, Profiles & Game Center](/guide/saves-and-game-center)).

## Playtesting with phones

- **Phones join like they will on Apple TV.** They scan the QR code your game draws with `CouchKit.drawQR(ctx, CouchKit.padUrl(), …)`, or open the printed URL.
- **The keyboard is player 1.** Phones fill slots 1–3 by default. Pass `--max-seats 8` (up to 16) to test bigger party games with more phones.
- **Simulate a Siri Remote with `--siri`.** The keyboard reports `isMicroGamepad: true` and `style: 'siri'` with one-frame arrow pulses, no B/Y buttons, and phone-first seat handoff so the first joining phone takes seat 0.
- **Same network.** The Mac and phones need the same Wi-Fi, without guest-network client isolation. If phones can't connect, allow `couchkit-preview` in the macOS firewall ([troubleshooting](/guide/apple-tv-setup#phone-ipad-↔-apple-tv-or-mac-preview)).
- **Port conflicts.** If `7742` is taken, the server falls back to a free port. Always use the live QR code or `CouchKit.padUrl()`.

| Keys | Gamepad slot 0 |
|---|---|
| Arrows / `WASD` | `axes[0..1]` and D-pad buttons 12–15 |
| `Space` / `Enter` / `Z` | button 0 (A) |
| `X` / `Backspace` | button 1 (B) |
| `C` / `Left Shift` | button 2 (X) |
| `V` | button 3 (Y) |
| `P` / `Escape` | button 9 (Start) |

The game also receives `keydown` / `keyup` events with `key` and `code`, so you can bind debug shortcuts (`F` to toggle a HUD, `R` to restart a level) that only matter in preview.

## The full loop

| Stage | Tool | What it catches |
|---|---|---|
| Edit and play | `couchkit-preview --watch` | Feel, layout, phone controls, audio |
| Before every push | `couchkit-harness` (pre-push hook) | JS exceptions, blank frames, failed asserts, frame-budget regressions |
| Before you call it done | Release build on Apple TV | The Metal renderer, real hardware speed, Siri Remote, TV overscan and distance |

```bash
# Headless gate: the preview's CoreGraphics renderer, deterministic clock, PNG keyframes
swift run -c release couchkit-harness --bundle game.js \
  --out-dir /tmp/snaps --budget-avg 12 --budget-max 45
```

See [CLI & CI](/reference/cli-and-ci) for probes, scripted input, and the downstream pre-push hook and deploy script.

::: tip Live reload is a Mac feature
On Apple TV, the script is bundled into the app, so each change is a Release build and install (see [Apple TV Setup](/guide/apple-tv-setup)). Do your iteration in the preview and use the device to check speed and feel.
:::

::: tip Browser smoke test
`Examples/web-play.html` runs the examples in a desktop browser with a stubbed `CouchKit` (Web Audio, no pad server). It is handy for a quick visual check, but it uses the browser's Canvas2D rather than `CouchCanvasEngine`, so trust the preview and harness for rendering and performance.
:::
