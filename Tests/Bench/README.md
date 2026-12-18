# Rendering performance workflow

Every new or changed rendering API, including properties, overloads, native fast paths and WebGL extensions, needs a named correctness fixture **and** a representative, repeatable microbenchmark in the same change. Add the pair to the inventory below. Exercise real argument sizes, reuse and state changes. Check pixels, errors or call order against a reference, including the fallback path. A checksum only checks the stub bridge. Time the layer that changed. A shim row cannot establish native raster or GPU cost.

## Quick local loop

From the root, run the affected fixture and the shortest relevant benchmark first. For example, for a full-frame clear:

```bash
swift test -q --filter testWholeCanvasClearAfterALayerSwapDamagesTheFrontCopy
node --jitless Tests/Bench/canvas-hotpath.mjs --check
node Tests/Bench/game-sample.test.mjs
python3 -m unittest discover -s scripts/device-test -p 'test_*.py'
```

CI runs the deterministic checks. The short bench exercises bridge calls on two copies of the working shim. To measure, run `node --jitless Tests/Bench/canvas-hotpath.mjs` on a quiet host. The default baseline is `origin/main`. To pin the exact A/B base, export its shim and set `CK_BENCH_BASE_SHIM` to that file. Keep both revisions, Node version and raw logs.

The bench alternates both shims in one process after warmup. Compare the median of several invocations per row. Every comparable JIT-less row must be within **+2%** of base. Default Node JIT results are advisory because code tiering can dwarf the change. For a genuinely new call, record its first baseline in a separate head-only case and still run all common rows. Never substitute zero for a missing measurement. The [device gates](../../docs/guide/testing-on-apple-tv.md#rendering-release-evidence) apply independently.

For native dashed strokes use `CK_DASH_BENCH=1 swift test -j 2 -c release --filter DashBenchTests`. Run the same fixture on each revision, alternating order on a quiet host. Each row reports the segment count, operation and nanoseconds per stroke after warmup. Compare each row separately. The path is recreated per stroke. Text rows use a fixed label and 2,000 changing scores, each with a plain stroke and a linear gradient. The fixture sets each dash pattern once. It excludes bridge and pattern setup costs.

## Coverage and backfill

This inventory groups existing APIs by family. Rows name representative tests under `Tests/CouchKitTests` or `Packages/CouchKit3D/Tests/CouchKit3DTests`. Only the listed shim cases have microbench coverage here. Golden scenes, harness budgets and aggregate counters leave individual calls unmeasured.

| Surface | Correctness anchor | Current microbench | Next missing cases |
|---|---|---|---|
| Canvas rects and colors | Canvas2DParityTests, CouchCanvasTelemetryTests | fillRect, clearRect (full frame), cached and alternating fillStyle, cached strokeStyle | native full vs partial clear, strokeRect, alternate stroke, clip and composite fallback |
| Paths and Path2D | Canvas2DParityTests.testDashRestartsAtEachContour, CouchDrawListTests | lineTo, moveTo+lineTo+stroke, stroke(reused Path2D), DashBenchTests native dashed line | construct, curves, fill, clip, hit tests, painted paths |
| Native Canvas Batch | CouchCanvasBridgeValidationTests.testPathBatchReadsMutatedViewAfterReentrantCountCoercion | `CK_CANVAS_BENCH=1 swift test -j 2 -c release --filter CanvasBatchBench` · 200 short arc fills or 256-segment strokes with final readback per sample | device profiles |
| Images and pixels | CouchImageSourceTests, CouchCanvasBridgeValidationTests | drawImage sprite and atlas, fixed and alternating handles and Image objects | scaled blits, bitmap decode, pixel read/write and disposal |
| State, transforms, filters, gradients and patterns | Canvas2DFilterAndMatrixTests, Canvas2DParityTests | gap | save/restore, setTransform, cached paints vs rebuilds, blur and shadows |
| Native Canvas Reset | Canvas2DParityTests.testResetClearsTransformedBaseClip | `CK_CANVAS_BENCH=1 swift test -j 2 -c release --filter CanvasResetBench` · 100 transformed clips, resets and pixel reads per sample | device profiles |
| Text and draw lists | Canvas2DParityTests.testStrokeTextGlyphCacheFollowsFontPatternAndOccurrences, Canvas2DPolishTests, CouchDrawListTests | DashBenchTests native dashed strokeText | measureText, fillText, undashed strokeText, record vs replay and dispose |
| Offscreen canvases and presentation | CouchCanvasTelemetryTests | gap | allocation, resize, swap vs copy, compositor pressure |
| WebGL draw, state, uniforms, attributes and extensions | CouchGLBatchTests, CouchGLDrawValidationTests, CouchGLAttribUniformTests | gap | batched vs direct draws, instancing, state churn and queries |
| WebGL buffers, textures, shaders and targets | CouchGLUploadValidationTests, CouchGLShaderQueryTests, CouchGLReadbackTests | gap | upload sizes, compile/link, framebuffer switches, readPixels and sync |

Backfill changed APIs first, then the highest cumulative costs in real games on A8 and A10X. For each family enumerate remaining methods and overloads against the shim, native bindings and declarations. Add a fixture wherever the anchor lacks direct assertions. Replace each gap with its exact fixture, benchmark command and workload as coverage lands. A family closes only when every member has both. Record remaining gaps even for cold calls.

## Per-game attribution

For each affected game pin the revision, scene, seed, inputs, resolution, refresh target, warmup and measurement window. Run base and head interleaved under identical conditions. Use two separate launches of each signed Release build with a launch switch. Include `Tests/Bench/game-sample.js` in the diagnostic game bundle, start after warmup and use a unique run token.

```js
const sample = createGameSample(runToken);
if (profiling) ctx.clearRect = sample.trace('ctx.clearRect', ctx.clearRect);
// At the start of each measured frame
sample.frame();
// Once after the window, outside timing
console.log(JSON.stringify(sample.result()));
```

Wrap selected writable methods before callers cache them. For read-only bindings or setters instrument the call site. Use a fresh process without any wrappers for the clean run. Rank calls by cumulative `cpuMs` and also by count, per game and device. Include hot callers and changed operations. Inclusive times can overlap, include wrapper overhead and may charge a deferred flush to a later call. Never add nested totals or derive displayed FPS from submission time. Use a GPU trace for deferred execution and presentation evidence for actual displayed frames.

For an optimization, retain before/after profiles, microbench logs, clean frame p95 and worst, plus the matching fixture outputs or golden diff. Verify parity first, compare counts and cumulative time over equal workloads, and explain any worse tail. Claim a speedup only when it repeats on device. Preserve raw runs beside the [release evidence](../../docs/guide/testing-on-apple-tv.md#rendering-release-evidence).
