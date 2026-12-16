# Canvas hot-path bench

`canvas-hotpath.mjs` times the Canvas2D shim's hottest calls against `origin/main`'s shim, with both loaded in one node process and run alternately. Run it by hand from the repository root:

```bash
node --jitless Tests/Bench/canvas-hotpath.mjs   # the gate
node Tests/Bench/canvas-hotpath.mjs             # advisory
```

## Which numbers gate a change

On Apple TV, JavaScriptCore runs without a JIT. The gate is:

- `node --jitless` within +2% of main for every row (median of several runs), and
- p95 frame time within +2% of main on device (interleaved A/B on at least two Apple TVs).

Default node mode (with JIT) is advisory only. Under JIT, one process can read 10% slower than the next for the same code, depending on how V8 tiers and inlines each loop. Running main's shim against an identical copy of itself has read anywhere from +150% to +180% for `fillRect` and +18% to +109% for `moveTo+lineTo+stroke`. A JIT-mode delta is worth a look only when it is far larger than that spread and repeats across many runs.
