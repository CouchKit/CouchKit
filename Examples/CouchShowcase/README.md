# CouchShowcase

A four-page demo of CouchKit features, plus a stress lab for testing on real hardware. It's one self-contained no-build TypeScript file (`game.ts`) that uses only Canvas2D and `CouchKit.*`, with no external assets. It runs in `couchkit-preview`, in `couchkit-harness`, and on Apple TV.

```bash
swift run couchkit-preview Examples/CouchShowcase/game.ts --watch

swift run -c release couchkit-harness --bundle Examples/CouchShowcase/game.ts \
  --out-dir /tmp/showcase --budget-avg 12 --budget-max 45
```

## Pages

| # | Page | What it exercises |
|---|---|---|
| 1 | **Canvas2D Gallery** | Bézier/quadratic ribbon with a gradient stroke. Marching ants (`setLineDash`, `lineDashOffset`, `roundRect`). `shadowBlur` cards and a 24-wedge `hsl()` wheel. `lighter` / `multiply` / `screen` Venn diagrams. `createPattern` tiles. `Path2D` + `isPointInPath` hit test. A `toDataURL` snapshot decoded with `CouchKit.loadImage`. A frosted `ctx.filter = 'blur(6px)'` card. |
| 2 | **Controllers** | `drawQR` + `padUrl()`, and five `setPadLayout` phases switched live with `sendToPad(-1, { couchLayout })`: Floating Stick + Buttons, Brake / Tilt / Gas, Twin-Stick, Card Betting Bar, Party Trivia / Buzzer. Live stick scopes, a 17-button LED strip, an `onPadMessage` log, and `drawPadBadge` in every style. |
| 3 | **Audio & Foley** | All 7 foley presets. Jazz `playMusic` / `stopMusic`. `duckMusic(0.3, 600)` with its envelope plotted. `playTone` sweep, `playNoise` snare and whoosh. Haptics: `light` / `medium` / `heavy` / `success` / `error`. |
| 4 | **Stress Lab** | BunnyMark with 50 to 2000 sprites. Heavy mode swaps cached sprite blits for live Bézier + `shadowBlur` + `lighter` drawing. Pure `#FF0000` / `#00FF00` / `#0000FF` / `#FFFFFF` / `#000000` bars for catching color-channel swaps. Siri Remote pulse counters and a raw `axes[0..1]` plot. A `CouchKit.perf()` HUD with a 60-frame sparkline. |

## Controls

| Input | Page | Select item | Activate | Extra |
|---|---|---|---|---|
| Keyboard | `◀ ▶`, `1`-`4` | `▲ ▼` | `Enter` / `Space` | `H` heavy mode, `R` reset counters, `M` music, `Esc` back |
| DualSense / Xbox | D-pad `◀ ▶`, LB / RB | D-pad `▲ ▼` | A / ✕ | X heavy mode, Y reset, B back. The left stick steers the hit-test dot. |
| Siri Remote | Ring `◀ ▶` | Ring `▲ ▼` | Click | Play/Pause toggles heavy mode, Menu goes back (exits the app from the Gallery) |
| Phone / iPad | Tab row (`1`-`4`) on every layout | | | Its sticks and buttons drive the gauges on page 2 |

The phone layout is a single `setPadLayout` spec with five `phases`. Every phase starts with a tab row whose buttons send `{ a: 'tab0' }` through `{ a: 'tab3' }`. Phones never drive menu focus, so testing a layout on page 2 has no side effects.

On the Stress Lab, ◀ ▶ from a controller or remote only increments the counters, so you can count ring presses without leaving the page. Use Menu / B, LB / RB, the phone tabs, or the keyboard to leave.

## Notes

- Each page's static chrome is drawn once into a cached 1280×720 canvas. It's redrawn only when the controller style changes, which happens because the footer hints follow the active controller.
- The frosted card probes `ctx.filter` at startup. If the engine renders blur, the card uses it. Otherwise it falls back to a 1/6-scale smoothed resample.
- `CouchKit.perf()` returns `null` in `couchkit-preview`. In that case the HUD shows rAF-measured fps and JS work time and labels them `JS fallback`. In the harness, the timing fields are fixed placeholders.
- Snapshot badges are cached by hue, so the stamp demo decodes at most 8 images.
- Debug hooks for harness probes: `showcase.setPage(n)`, `showcase.act('select')`, `showcase.lab.step = 4`, `showcase.lab.heavy = true`.
