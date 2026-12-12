# CouchLanes (physics prototype)

A bowling physics lab. This is the simulation, a top-down debug view and a tuning harness. It has no final art, menus, scoring UI or phone controls yet.

```bash
swift run couchkit-preview Examples/CouchLanes/game.ts --watch
swift run -c release couchkit-harness --bundle Examples/CouchLanes/game.ts \
  --probes Examples/CouchLanes/probes.json --out-dir /tmp/ck-lanes --budget-avg 12 --budget-max 45
```

## Model

Everything is in metres, kilograms and seconds, top-down. `y` runs from the foul line to the pins (head pin at 18.288 m). `+x` is the bowler's right, and positive spin hooks left.

- **Ball.** Friction at the contact patch acts against the slip velocity `v + ω × r`. That one rule gives skid, then hook, then roll. The ball counts as hooking once that friction bends its path sideways harder than `hookLatAccel`, so a straight ball with no side spin skids and then rolls without hooking. Lane-phase readings (hook start, roll start, breakpoint) stop at first pin contact. A stopped ball still blocks pins, and rolls again if a hit leaves it faster than `wakeSpeed`. The oil pattern (12.2 m, heavier in the middle) sets μ, so the ball skids on the oil, hooks on the dry backend and rolls into the pins. A lighter ball bites slightly earlier. Ball mass also sets momentum transfer and deflection.
- **Pins.** Each pin is a 2D capsule. An upright pin is a circle that can rock about its base rim (standing → wobbling). Past the critical tilt it topples (fallen). Its plan-view length grows as it falls, so the head sweeps into neighbouring pins. Lying pins slide along their axis and roll sideways. Kickbacks bounce pins back onto the deck, and pins that reach the pit or settle in a gutter are out.
- **Shot end.** A shot ends when the ball is in the pit, in the channel past the pins, or stopped, and every pin is asleep. After first contact there is a pin-action deadline (`pinActionTime`), and every shot has a hard limit (`hardTimeLimit`). A shot that hits either deadline while something still moves is flagged `timedOut`.
- **Determinism.** The sim never calls `Math.random`. Each rack gets seeded spotting tolerance (±2 mm) and restitution spread, so the same throw and seed always give the same result.

All tuning constants live in `TUNING` at the top of `game.ts`.

The live view steps the sim at a fixed 60 Hz, whatever the display rate, and catches up by at most three frames after a hitch.

## Controls

| Input | Action |
|---|---|
| ↑ / ↓ | Select speed, aim, start board, spin or mass |
| ← / → | Adjust the selected value |
| A / Enter / Space | Throw |
| X / P | Next preset |
| Y / D | Toggle the auto demo |
| B / R / Esc | Re-rack |
| LB / S | Show or hide the tuning suite table |

## Test hook

`globalThis.__lanes` exposes:

- `runShot(input, seed?)`: runs one throw headlessly and returns `pinsDown`, `leave`, `split`, `wobbled`, `timedOut`, `frames` and a ball summary. The summary has entry board and angle, hook and roll start, deflection, and two channel flags: `gutterMiss` (into the channel before any pin) and `gutterAfterContact`. Deflection uses the ball's real velocity when it leaves the deck, before the channel roll-off animation.
- `parseThrow(raw)`: the single launch boundary. Missing or non-numeric fields fall back to defaults, and everything else is clamped to `TUNING.limits`, the same limits the on-screen controls use. A phone payload of `{ speed, aim, spin, massKg }` gets `startX` 0.
- `preset(id)`: returns a preset's throw input, with the aim solved so the ball crosses the head-pin line at the preset's target board.
- `suite(runs?)` and `suiteRow(id, runs?)`: strike rate, mean pins, split rate, timeouts and top leaves over jittered runs (about 1 board SD at the pins). They run synchronously, for headless use. Run counts are clamped to 1–`maxRuns`, and finished rows are cached.
- `view.play(id)`, `view.demo(on)` and `view.showSuite(runs?)`: drive the live view for harness snapshots. On screen, the suite table fills in over several frames, with a progress bar, inside a 6 ms per-frame budget.

A throw input looks like `{ speed, aim, startX, spin, massKg }`: speed in m/s, aim in radians, start position in metres, spin in revolutions per second, mass in kg.
