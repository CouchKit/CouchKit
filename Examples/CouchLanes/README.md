# CouchLanes (physics prototype)

A bowling physics lab. This is the simulation, a top-down debug view and a tuning harness. It has no final art, menus, scoring UI or phone controls yet.

```bash
swift run couchkit-preview Examples/CouchLanes/game.ts --watch
swift run -c release couchkit-harness --bundle Examples/CouchLanes/game.ts \
  --probes Examples/CouchLanes/probes.json --out-dir /tmp/ck-lanes --budget-avg 12 --budget-max 45
```

## Model

Everything is in metres, kilograms and seconds, top-down. `y` runs from the foul line to the pins (head pin at 18.288 m). `+x` is the bowler's right, and positive spin hooks left.

- **Ball.** Friction at the contact patch acts against the slip velocity `v + ω × r`. That one rule gives skid, then hook, then roll. The oil pattern (12.2 m, heavier in the middle) sets μ, so the ball skids on the oil, hooks on the dry backend and rolls into the pins. A lighter ball bites slightly earlier. Ball mass also sets momentum transfer and deflection.
- **Pins.** Each pin is a 2D capsule. An upright pin is a circle that can rock about its base rim (standing → wobbling). Past the critical tilt it topples (fallen). Its plan-view length grows as it falls, so the head sweeps into neighbouring pins. Lying pins slide along their axis and roll sideways. Kickbacks bounce pins back onto the deck, and pins that reach the pit or settle in a gutter are out.
- **Determinism.** The sim never calls `Math.random`. Each rack gets seeded spotting tolerance (±2 mm) and restitution spread, so the same throw and seed always give the same result.

All tuning constants live in `TUNING` at the top of `game.ts`.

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

- `runShot(input, seed?)`: runs one throw headlessly and returns `pinsDown`, `leave`, `split`, `wobbled`, a ball summary (entry board and angle, hook and roll start, deflection) and `frames`.
- `preset(id)`: returns a preset's throw input, with the aim solved so the ball crosses the head-pin line at the preset's target board.
- `suite(runs?)` and `suiteRow(id, runs?)`: strike rate, mean pins, split rate and top leaves over jittered runs (about 1 board SD at the pins).
- `view.play(id)`, `view.demo(on)` and `view.showSuite()`: drive the live view for harness snapshots.

A throw input looks like `{ speed, aim, startX, spin, massKg }`: speed in m/s, aim in radians, start position in metres, spin in revolutions per second, mass in kg.
