# Rendering & Performance

The standard tvOS host uses Metal for supported Canvas2D draws and CoreGraphics for the rest. The same JavaScript Canvas2D calls work on both paths. The browser uses its own Canvas2D implementation. The preview and harness use CoreGraphics by default, so measure Metal performance on the target device.

## Frame loop

<svg viewBox="0 0 680 124" role="img" aria-label="CADisplayLink frame loop calling __CK_TICK and presentMainDrawable" style="width:100%;max-width:680px;height:auto;margin:10px 0 12px;display:block;">
  <rect x="0" y="0" width="680" height="124" rx="12" fill="var(--vp-c-bg-soft)" stroke="var(--vp-c-divider)" />
  <text x="20" y="28" font-size="12.5" font-weight="700" fill="var(--vp-c-text-1)">CADisplayLink (preferredFramesPerSecond, default 60 Hz)</text>
  <text x="36" y="56" font-size="12" font-weight="600" fill="var(--vp-c-brand-1)">1. __CK_TICK(nowMs)</text>
  <text x="240" y="56" font-size="12" fill="var(--vp-c-text-2)">→ runs every queued requestAnimationFrame callback</text>
  <text x="36" y="82" font-size="12" font-weight="600" fill="var(--vp-c-brand-1)">2. presentMainDrawable()</text>
  <text x="240" y="82" font-size="12" fill="var(--vp-c-text-2)">→ IOSurface (zero-copy) | CGImage | nil if unchanged</text>
  <text x="58" y="106" font-size="12" fill="var(--vp-c-text-2)">└─ canvasView.layer.contents = drawable</text>
</svg>

`tick` is the time spent in your rAF callbacks. `present` is the time spent publishing the frame. A frame where `tick + present > 50 ms` counts as a **hitch** and is logged:

```
[MyGame] Hitch: 63.2ms (tick=58.9ms, present=4.3ms)
```

## Measured frame budgets {#measured-frame-budgets-couchkit-harness}

Steady-state 30-frame Release measurements on Apple Silicon via `couchkit-harness` (1280×720 CPU `CouchCanvasEngine` rasterizer):

<svg class="ck-perf-chart" viewBox="0 0 680 190" role="img" aria-label="Measured average and max frame times vs 12ms CI gate and 16.67ms 60fps budget" style="width:100%;max-width:680px;height:auto;margin:12px 0 6px;display:block;">
  <rect x="0" y="0" width="680" height="190" rx="12" fill="var(--vp-c-bg-soft)" stroke="var(--vp-c-divider)" />
  <!-- Grid & reference lines (scale: x = 150 + ms * 26, max 18ms -> 618) -->
  <line x1="150" y1="30" x2="150" y2="148" stroke="var(--vp-c-divider)" />
  <line x1="280" y1="30" x2="280" y2="148" stroke="var(--vp-c-divider)" stroke-dasharray="3 3" />
  <line x1="410" y1="30" x2="410" y2="148" stroke="var(--vp-c-divider)" stroke-dasharray="3 3" />
  <!-- 12ms CI gate -->
  <line x1="462" y1="26" x2="462" y2="152" class="ck-pc-s-amber" stroke-width="1.5" stroke-dasharray="5 3" />
  <text x="456" y="20" text-anchor="end" font-size="12" font-weight="700" class="ck-pc-amber">12 ms CI gate</text>
  <!-- 16.67ms 60fps budget -->
  <line x1="583.4" y1="26" x2="583.4" y2="152" class="ck-pc-s-red" stroke-width="1.5" stroke-dasharray="5 3" />
  <text x="589" y="20" text-anchor="start" font-size="12" font-weight="700" class="ck-pc-red">16.67 ms</text>

  <!-- Row 1: CouchWords (avg 4.70ms, max 5.07ms) -->
  <text x="138" y="64" text-anchor="end" font-size="12.5" font-weight="700" fill="var(--vp-c-text-1)">CouchWords</text>
  <rect x="150" y="44" width="122.2" height="16" rx="4" fill="#10b981" />
  <text x="278" y="56" font-size="12" font-weight="600" fill="var(--vp-c-text-1)">avg 4.70 ms</text>
  <rect x="150" y="64" width="131.8" height="12" rx="3" fill="#34d399" opacity="0.65" />
  <text x="288" y="74" font-size="12" fill="var(--vp-c-text-2)">max 5.07 ms</text>

  <!-- Row 2: Card Night (avg 9.46ms, max 9.96ms) -->
  <text x="138" y="122" text-anchor="end" font-size="12.5" font-weight="700" fill="var(--vp-c-text-1)">Card Night</text>
  <rect x="150" y="102" width="246.0" height="16" rx="4" fill="#3b82f6" />
  <text x="402" y="114" font-size="12" font-weight="600" fill="var(--vp-c-text-1)">avg 9.46 ms</text>
  <rect x="150" y="122" width="259.0" height="12" rx="3" fill="#60a5fa" opacity="0.65" />
  <text x="415" y="132" font-size="12" fill="var(--vp-c-text-2)">max 9.96 ms</text>

  <!-- Axis ticks -->
  <text x="150" y="172" text-anchor="middle" font-size="12" fill="var(--vp-c-text-2)">0 ms</text>
  <text x="280" y="172" text-anchor="middle" font-size="12" fill="var(--vp-c-text-2)">5 ms</text>
  <text x="410" y="172" text-anchor="middle" font-size="12" fill="var(--vp-c-text-2)">10 ms</text>
  <text x="540" y="172" text-anchor="middle" font-size="12" fill="var(--vp-c-text-2)">15 ms</text>
</svg>

<style>
.ck-perf-chart .ck-pc-amber { fill: #b45309; }
.ck-perf-chart .ck-pc-s-amber { stroke: #b45309; }
.dark .ck-perf-chart .ck-pc-amber { fill: #fbbf24; }
.dark .ck-perf-chart .ck-pc-s-amber { stroke: #f59e0b; }
.ck-perf-chart .ck-pc-red { fill: #be123c; }
.ck-perf-chart .ck-pc-s-red { stroke: #be123c; }
.dark .ck-perf-chart .ck-pc-red { fill: #f87171; }
.dark .ck-perf-chart .ck-pc-s-red { stroke: #ef4444; }
</style>

Every bundled example also clears the CI gate on its **default probe** (the scene each game opens on after 120 warmup frames, then 30 measured frames). This is the same command the downstream pre-push hook runs:

```bash
swift run -c release couchkit-harness --bundle Examples/CouchPoker/game.ts \
  --out-dir /tmp/snaps --frames 120 --measure 30
```

| Example | Opening scene | avg | max |
|---|---|---|---|
| CouchSudoku | Opening screen | 0.61 ms | 0.95 ms |
| CouchWords | Opening screen | 1.50 ms | 1.90 ms |
| Card Night (`CouchPoker`) | Lobby with join QR | 1.51 ms | 1.78 ms |
| CouchShowcase | Canvas2D gallery (8 live effect cards) | 4.28 ms | 4.82 ms |

Measured on Apple Silicon, Release build. Apple TV hardware is slower than a Mac, so treat these as relative costs and confirm on a device. The chart above measures heavier in-game scenes.

## Canvas2D: what the shim supports

The main canvas is 1280×720. The layer scales it to the display with `contentsGravity = .resizeAspect`. Scaling uses nearest-neighbor when `CouchCanvasConfig.pixelated` is `true` (default) and linear filtering when it is `false`.

### Choosing the Canvas2D backend

On tvOS, choose the backend when creating the host. The default tries Metal and falls back to CPU if setup fails. A 3D surface that composites the CPU overlay keeps Canvas2D on the CPU.

```swift
let standard = CouchGameViewController()
let cpu = CouchGameViewController(config: CouchCanvasConfig(metalCanvas: .disabled))
```

Create only the controller you need. To change the setting, recreate the host with the same game configuration and the new `metalCanvas` value. Use `.enabledDefault` to restore Metal preference. There is no in-game JavaScript switch.

The default Metal backend uses an adaptive texture budget starting at `32 MiB` and scaling up to `80 MiB` while keeping a `256 MiB` memory reserve (configurable via [`CouchMetalCanvasConfig`](/reference/configuration#couchmetalcanvasconfig)).

Custom hosts start with CPU rendering. Call `try engine.enableMetalCanvas()` before drawing and present with `presentResidentMetal(into:)`. Call `try engine.disableMetalCanvas()` between frames to synchronize pixels and return to CPU rendering.

**GPU operations**
- **Common `fillRect` and `clearRect` operations**: solid unclipped, offscreen-clamped, integer-rect-clipped, and fractional clipped fills (`source-over`, `lighter`, `destination-out`), plus integer-aligned `clearRect` clears on the main canvas and resident offscreen canvases.
- **Solid path and residual stroke coverage**: unantialiased solid path fills (`fill`), cached path/coverage masks, residual and translucent solid strokes (`stroke`), additive solid geometry, and covered/reflection path clips under the default Metal configuration.
- **Cached GPU text coverage masks (`fillText` / `strokeText`)**: common solid `fillText` and `strokeText` draws (supporting `textAlign`, `textBaseline`, `maxWidth`, `letterSpacing`, transforms, `globalAlpha`, `source-over` / `lighter` / `destination-out`, integer rect clips, and covered convex path clips) execute via bounded LRU-cached GPU text masks with `0` GPU-to-CPU readbacks; color emoji/glyphs, gradients, patterns, shadows, `ctx.filter`, unsupported clips, and other composite modes fall back cleanly to CoreGraphics.
- **Native `drawList()` replay**: supported commands inside a `CouchDrawList` (`fillRect`, `clearRect`, `drawImage`, solid `fill`, solid `stroke`, cached `fillText` / `strokeText`, transforms, and nested `save` / `restore`) replay directly on resident Metal with `0` GPU-to-CPU readbacks; unsupported commands inside a list fall back per-command to CoreGraphics while preserving ordering and outer state isolation.
- **Common sprite `drawImage` operations**: 1:1 unclipped and rect-clipped blits, scaled/mirrored/quarter-turn mapped `source-over` sprites, exact 2× and direct fractional `lighter` blits, full-source compositing, and optional bounded sampled windows for budget-refused sources.
- **Resident presentation without CPU readback**: `CouchGameViewController` presents the resident Metal destination directly into a BGRA8 `CAMetalLayer` via `ResidentMetalPresenter` (honoring `pixelated` nearest/linear filtering and `backgroundColor`), with `0` CPU readbacks on pure GPU frames.
- **Deferred `putImageData` uploads**: pixel uploads track dirty rectangles and upload on demand rather than forcing readbacks.

**CPU fallback and read boundaries:**
- Other operations (`strokeRect`, `ctx.filter` including `blur()`, antialiased or gradient/pattern-painted paths and strokes, gradient/pattern/shadowed/filtered/emoji text, gradients, patterns, shadows, unsupported arbitrary path clips, and non-axis-aligned/fractional `clearRect`) and explicit CPU reads (`getImageData`, `toDataURL`, `createPattern`, and developer error overlays) synchronize GPU-owned pixels back to the CPU backing automatically, then re-upload only the dirty region on the next GPU draw.
- Full-canvas `clearRect` fallbacks and `ctx.reset()` skip GPU readback while preserving clip reset and ordering.
- The host uses CPU presentation if no device or resident session is available. A missed drawable keeps the previous frame. After a Metal error, the host resumes CPU drawing only if retirement synchronizes the canvas successfully. If `try engine.disableMetalCanvas()` throws, discard the engine. The standard host stops the session in that case.

**Observability:**
- Swift: `engine.isMetalCanvasConfigured`, `engine.isMetalCanvasActive`, and `engine.metalCanvasTelemetry()`.
- JS: `CouchKit.perf()` exposes `metalCanvasActive`, `metalRoutedDraws`, `metalFallbacks`, `metalReadbacks`, `metalWaits`, and `metalTextureMB` when configured.

**Remaining gaps:**
- `ctx.filter` (including `blur()`), shadows, gradients/patterns, color emoji text runs, `strokeRect`, and unsupported arbitrary path clips remain on the CPU/CoreGraphics fallback path under default Metal presets; common solid `fillText`/`strokeText`, solid unantialiased path fills, residual/translucent solid strokes, and supported `drawList()` commands route natively through Metal.
- `couchkit-preview` and `couchkit-harness` remain on the CPU reference path by default.

| Area | Supported |
|---|---|
| State | `save`, `restore` (all properties below, including line dash, shadows, `filter`, and fill/stroke paints), `reset`, `getContextAttributes` |
| Transforms | `translate`, `scale`, `rotate`, `transform`, `setTransform(a, b, c, d, e, f)`, `setTransform(matrix)` (a `DOMMatrix` or `{ a, b, c, d, e, f }`), `resetTransform`, `getTransform()` (a new `DOMMatrix` snapshot of the current transform) |
| `DOMMatrix` | `DOMMatrix` and `DOMMatrixReadOnly` on `window`, 2D only. Constructors: none, `[a, b, c, d, e, f]` (or 16 values), `{ a…f }` / `{ m11…m42 }`, or a CSS string (`'matrix(a, b, c, d, e, f)'`, `translate`, `scale`, `rotate`, `skew*`). Properties `a`–`f`, `m11`–`m44`, `is2D`, `isIdentity`. Methods `translate`, `scale`, `rotate`, `skewX`, `skewY`, `multiply`, `inverse` and their `…Self` forms, plus `preMultiplySelf`, `flipX`, `flipY`, `transformPoint`, `toFloat32Array`, `toFloat64Array`, `toString`, `fromMatrix` |
| Rects | `fillRect`, `strokeRect`, `clearRect` |
| Paths | `beginPath`, `moveTo`, `lineTo`, `closePath`, `quadraticCurveTo`, `bezierCurveTo`, `arcTo`, `arc`, `ellipse` (rotation, start/end angles, `counterclockwise`), `rect`, `roundRect` (1–4 radii), `fill(rule)`, `stroke`, `clip(rule)` (`'nonzero'` / `'evenodd'`) |
| `Path2D` | `new Path2D()`, `new Path2D(path)`, `new Path2D('M 10 10 H 50 V 50 Z')` (SVG path data: every command `M L H V C S Q T A Z`, absolute and relative), the path methods above, `addPath(path, matrix?)`. Accepted by `fill`, `stroke`, `clip`, `isPointInPath`, and `isPointInStroke`. |
| Hit testing | `isPointInPath(x, y, rule?)`, `isPointInStroke(x, y)`, both in canvas pixels |
| Text | `fillText` / `strokeText` with `maxWidth` (squeezes horizontally to fit), `measureText` (`width` plus `actualBoundingBox*` and `fontBoundingBox*`), `letterSpacing` (CSS length: `'0px'`, `'2px'`, `'-0.5px'`). Rendered glyph spacing and `measureText().width` stay in sync via CoreText kerning. |
| Images | `drawImage` with 3, 5, or 9 arguments. Sources are a `CouchImage` from `CouchKit.loadImage`, an `Image` from `new Image()`, or another canvas. |
| `new Image()` | `window.Image` / `HTMLImageElement`. Assigning `img.src` loads through `CouchKit.loadImage` (a base64 `data:` URL or bare base64 string, capped at 512 px on its longest edge — no filename or HTTP URL loading). Dimensions and `complete` land synchronously; `onload` / `onerror` fire on a microtask, so `img.src = url; img.onload = fn` works in either order. `addEventListener('load' \| 'error', fn)` / `removeEventListener` also work. Accepted by both `drawImage` and `createPattern`. |
| Pixels | `createImageData`, `getImageData`, `putImageData` (with a dirty rect), `canvas.toDataURL(type?, quality?)` |
| Paints | Colors, `createLinearGradient`, `createRadialGradient`, `createPattern(canvasOrImage, 'repeat' \| 'repeat-x' \| 'repeat-y' \| 'no-repeat')`. All three work as `fillStyle` and `strokeStyle`, and apply to rects, paths, and text. `CanvasPattern.setTransform(matrix)` (a `DOMMatrix`, `DOMMatrixReadOnly`, or `{ a, b, c, d, e, f }`) shifts / rotates / scales the repeating tile without touching the context CTM; non-finite components collapse to identity. |
| Shadows | `shadowBlur`, `shadowColor`, `shadowOffsetX`, `shadowOffsetY` |
| Filters | `filter` with `none`, `blur()`, `brightness()`, `contrast()`, `grayscale()`, `saturate()`, `sepia()`, `hue-rotate()`, `invert()`, `opacity()`, chained left to right (`'blur(4px) brightness(1.2)'`) |
| Properties | `lineWidth`, `lineCap`, `lineJoin`, `miterLimit`, `setLineDash` / `getLineDash`, `lineDashOffset`, `globalAlpha`, `globalCompositeOperation`, `imageSmoothingEnabled`, `font`, `textAlign`, `textBaseline` |
| Draw lists | `beginDrawList()`, `endDrawList()`, `drawList(list, dx?, dy?)`, `CouchDrawList` (`commandCount`, `disposed`, `dispose()`) |

Invalid values are ignored rather than applied, as in browsers: unparseable colors, non-positive `lineWidth` / `miterLimit`, `globalAlpha` outside 0–1, unknown composite operations, and non-finite transform or path arguments. Negative radii in `arc`, `arcTo`, `ellipse`, and gradients throw `IndexSizeError`. Getters return normalized values: `fillStyle` reads back as `#rrggbb` or `rgba(r, g, b, a)`. Setting `width` or `height` resets the context state.

**Not provided:** `createConicGradient`, the `drop-shadow()` and `url()` filter functions, `direction` (stored only), 3D `DOMMatrix` components, `drawFocusIfNeeded`, and `createImageBitmap`.

**Colors.** Hex (`#rgb`, `#rgba`, `#rrggbb`, `#rrggbbaa`). `rgb()` / `rgba()` and `hsl()` / `hsla()` in both comma syntax (`hsl(120, 100%, 50%)`) and space syntax (`hsl(120deg 100% 50% / 0.5)`), with percentages and `deg` / `rad` / `grad` / `turn` hues. All 148 CSS named colors plus `transparent`. Parsed colors are cached, up to 512 strings.

**Compositing.** Every standard `globalCompositeOperation` maps to a `CGBlendMode`: `source-over`, `source-in`, `source-out`, `source-atop`, `destination-over`, `destination-in`, `destination-out`, `destination-atop`, `lighter`, `copy`, `xor`, `multiply`, `screen`, `overlay`, `darken`, `lighten`, `color-dodge`, `color-burn`, `hard-light`, `soft-light`, `difference`, `exclusion`, `hue`, `saturation`, `color`, `luminosity`. `source-in`, `source-out`, `destination-in`, `destination-atop`, and `copy` affect the whole clip region, as in browsers. These five run in a transparency layer the size of the clip region, so use them sparingly.

**Shadows.** Shadows use `CGContext.setShadow`. Offsets are in canvas pixels and ignore the transform, as in browsers. `shadowBlur` passes straight to CoreGraphics, whose blur is close to the browser's but not identical. A shadow is off when `shadowColor` is transparent, or when blur and both offsets are 0. Shadows on gradient, pattern, or clipped-text paints render through a transparency layer. `clearRect` never casts a shadow.

**Filters.** `ctx.filter` runs on CoreImage (`CIGaussianBlur` and `CIColorMatrix`), with no third-party code. Each filtered draw call renders its shape into a scratch buffer with no alpha, compositing, shadow, or clip. The filter chain runs on that buffer, and the result is composited with the current `globalAlpha`, `globalCompositeOperation`, shadow, and clip. That is the order the Canvas2D spec defines. The work is limited to the shape's bounds plus the blur spread (3σ). Text has no tight bounds, so filtered `fillText` / `strokeText` filter the whole clip region.

- Units: `blur()` takes `px` (or a bare `0`). `hue-rotate()` takes `deg`, `rad`, `grad`, or `turn`. The other functions take a number or a percentage. `grayscale`, `sepia`, `invert`, and `opacity` clamp at 1. Each function clamps colors to 0–1 before the next one runs.
- The color math is the Filter Effects spec's matrices applied to sRGB values, which is what browsers do. `blur()` is a true Gaussian, so it can differ from a browser's blur by a level or two at the edges.
- `filter` reads back exactly as assigned. Invalid lists, negative amounts, and unsupported functions are ignored, so the previous filter stays.
- `clearRect`, `putImageData`, and `CouchKit.drawQR` ignore the filter.
- A canvas allocates two scratch buffers the first time it draws with a filter: one the size of the canvas and one the size of the largest filtered region. They are freed when the canvas is resized or released. They don't count toward `CouchKit.perf()` canvas bytes.
- With `filter` set to `'none'` (the default), or to a list of no-op functions like `'blur(0) brightness(1)'`, no filter state exists natively and draw calls don't do any extra work.

**Patterns.** `createPattern` copies the source canvas or image when you call it, so later drawing to the source doesn't change the pattern. Tiles are anchored at the user-space origin and follow the current transform. `pattern.setTransform(matrix)` applies a pattern-local transform on top of that origin, independent of the context CTM: a scroll, rotation, or scale affects only the tile without altering `ctx.getTransform()`. Passing `setTransform()` with no argument (or any matrix with a non-finite component) resets to identity. Native pattern memory is freed when the JS `CanvasPattern` is garbage-collected (via `FinalizationRegistry`).

**`toDataURL`.** PNG by default. JPEG with `'image/jpeg'`, flattened onto black, with `quality` from 0 to 1 (default 0.92). Other types fall back to PNG. A canvas with no pixels returns `"data:,"`. Pass the result to `CouchKit.loadImage` to decode it back. That downscales anything larger than 512 px.

**Antialiasing.** Off by default, so drawing is pixel-exact. `imageSmoothingEnabled = true` turns on path antialiasing and smooth image and pattern scaling. Text is always antialiased.

## Text & typography

Text renders through CoreText using Apple's system fonts, so a game gets SF Pro, SF Pro Rounded, New York, and SF Mono at every weight without bundling any font files.

```js
ctx.font = '800 56px ui-rounded, system-ui';   // SF Pro Rounded Heavy
ctx.font = 'italic 300 28px ui-serif';         // New York Light Italic
ctx.fontVariantNumeric = 'tabular-nums';       // fixed-width digits for scores and clocks
ctx.letterSpacing = '1.5px';
```

| `ctx.font` part | Behavior |
|---|---|
| Size | `px` size (minimum 1) |
| Weight | `100`–`900`, `normal` (400), `bold` / `bolder` (700), `lighter` (300). Applied to system fonts and to named families that have the weight. |
| Style | `italic` / `oblique`. Uses the family's italic face, or a synthetic slant when it has none. |
| Family list | Comma-separated and resolved left to right, like CSS. The first family that resolves wins. |
| `tabular-nums` | Allowed inside `ctx.font`. Same effect as `ctx.fontVariantNumeric = 'tabular-nums'`. |

| Family keyword | Resolves to |
|---|---|
| `system-ui`, `-apple-system`, `sans-serif`, `SF Pro` | SF Pro |
| `ui-rounded`, `rounded`, `SF Pro Rounded` | SF Pro Rounded |
| `ui-serif`, `serif`, `New York` | New York |
| `ui-monospace`, `monospace`, `SF Mono` | SF Mono |
| Any other name | Looked up in CoreText by family or PostScript name. If nothing matches, the next family in the list is tried, and SF Pro is the final fallback. |

- **`fontVariantNumeric`** accepts `'normal'` and `'tabular-nums'`. It is saved and restored with `save()` / `restore()`.
- **Custom fonts.** `CouchKit.loadFont('Display.otf')` registers a `.ttf` / `.otf` for the process and returns its family name (or `null` if the file isn't found). Use that name in `ctx.font`. The path is tried as given, then relative to the app bundle and its resources, then relative to the working directory (which is how `couchkit-preview` finds fonts in your project).
- **Caching.** Resolved fonts are cached by family list, size, weight, italic, and tabular numerals (up to 128 entries), so switching between a handful of styles each frame costs nothing extra.

See [JavaScript API → Typography & Fonts](/reference/js-api#typography-fonts).

## Tips

### Clear the whole canvas first

Start every frame with a full-canvas opaque `fillRect(0, 0, 1280, 720)` or a full `clearRect`. After a swap, the new back buffer lazily copies the previous frame, a 3.6 MB `memcpy`, on its first partial draw. A full-canvas fill or clear skips that copy.

### Stay on the fast path

`fillRect` and `clearRect` write pixels directly, bypassing CoreGraphics, when all of these hold:

- the rect lands on integer pixel coordinates
- the transform has no rotation or skew (translate, scale, and mirroring are fine)
- any clip is a plain rectangle

`fillRect`, and the 1:1 / scaled `drawImage` blit, also need:

- the composite operation is `source-over`
- no shadow is active
- `filter` is `'none'`
- `fillStyle` is a color, not a gradient or pattern (`fillRect` only)

`clearRect` ignores compositing, shadows, and filters, so those never take it off the fast path. Round coordinates (`x | 0`) for HUD panels, tiles, and bars. Reset shadows (`shadowColor = 'transparent'`, or wrap shadowed drawing in `save()` / `restore()`) before bulk rect and sprite drawing.

### End frames in a clean state

The zero-copy swap needs, at present time:

- a balanced `save` / `restore` stack
- no active clip
- an identity transform (the full matrix is tracked, so `setTransform` / `resetTransform` count)
- an empty path

If any of these fails, the frame is presented by copying. Wrap transformed drawing in `save()` / `restore()` instead of undoing `translate` by hand.

### Cache sprites in offscreen canvases

Filters, gradients, patterns, shadows, rounded panels, and text are the most expensive calls. A blurred or color-filtered draw makes a CoreImage pass every time it runs. Render these once and blit them:

```js
function makeSprite(w, h, draw) {
  const c = document.createElement('canvas');
  c.width = w;
  c.height = h;
  draw(c.getContext('2d'));
  return c;
}

const chip = makeSprite(64, 64, (g) => {
  const grad = g.createRadialGradient(28, 26, 4, 32, 32, 30);
  grad.addColorStop(0, '#ffe08a');
  grad.addColorStop(1, '#b8860b');
  g.fillStyle = grad;
  g.beginPath();
  g.arc(32, 32, 30, 0, Math.PI * 2);
  g.fill();
});

// Every frame
ctx.drawImage(chip, x, y);
```

### Free offscreen canvases explicitly

Native pixel buffers are **not** tied to JavaScript garbage collection. A canvas releases its buffer, and its id is recycled, only when **both** dimensions are set to zero:

```js
chip.width = 0;
chip.height = 0;   // buffer freed now
```

Creating canvases per frame without releasing them grows `offscreenCount` and `totalCanvasMB` up to `CouchCanvasEngine.defaultMaxOffscreenCanvases` (`256` by default), after which new offscreen allocations fail cleanly until existing canvases are released. Watch these values in `CouchKit.perf()`.

### Record static HUDs with draw lists

Offscreen sprite caching trades raster work for pixel memory (a full `1280×720` layer costs 3.6 MB). On tvOS, JavaScriptCore runs without a JIT, so a static HUD or board grid with hundreds of panels, lines, badges, and labels spends significant tick time just crossing the JS→native bridge every frame. Record static vector/text chrome once with `beginDrawList()` / `endDrawList()` and replay it in a single native call without allocating an extra pixel buffer:

```ts
let hudChrome: CouchDrawList | null = null;

function rebuildHudChrome(ctx: CanvasRenderingContext2D): void {
  hudChrome?.dispose();
  ctx.beginDrawList();
  ctx.fillStyle = '#111827';
  ctx.fillRect(0, 0, 1280, 64);
  ctx.font = '700 22px ui-rounded, system-ui';
  ctx.fillStyle = '#e5e7eb';
  ctx.fillText('ROUND 1', 32, 40);
  CouchKit.drawPadBadge(ctx, 1180, 32, 13, 'A', 'ps');
  hudChrome = ctx.endDrawList();
}

// Once at scene setup (and whenever static layout changes):
rebuildHudChrome(ctx);

// Every frame: one JS -> native call
if (hudChrome) ctx.drawList(hudChrome, 0, 0);
```

Recording is capture-only (no pixels are drawn until `ctx.drawList(…)` runs) and leaves outer context state untouched. Keep gradients, shadows, and `ctx.filter` blurs in small offscreen sprites and reference them with `ctx.drawImage(sprite, x, y)` inside the draw list. Call `list.dispose()` when replacing a list so you stay well within the 64-live-list cap. See [JavaScript API → Draw lists](/reference/js-api#draw-lists) for v1 limits and supported commands.

::: tip Metal backend replay
On tvOS's default Metal Canvas2D backend, supported draw-list commands (`fillRect`, integer `clearRect`, `drawImage`, solid unantialiased `fill`, solid `stroke`, and cached `fillText` / `strokeText`) replay directly on resident Metal with `0` GPU-to-CPU readbacks. Unsupported commands inside a list (such as `strokeRect`, antialiased path fills, or color emoji text) fall back per-command to CoreGraphics and resume Metal on subsequent commands. Keep pure-GPU HUD draw lists free of `strokeRect` (use thin `fillRect` borders or `stroke()` paths instead) to keep `metalReadbacks` at `0` in `CouchKit.perf()`.
:::

### Draw a sprite

CouchKit cannot load `hero.png` by name yet. Encode it as text next to your script, and add the `.b64` file to **Copy Bundle Resources** for Apple TV:

```bash
base64 -i hero.png -o hero.b64
```

```js
const hero = new Image();
hero.src = 'data:image/png;base64,' + CouchKit.loadText('hero.b64').trim();

// In your frame function:
ctx.drawImage(hero, 600, 320);                         // the whole image
ctx.drawImage(hero, 64, 0, 64, 64, 600, 320, 64, 64);  // the second 64×64 frame of a sheet
```

`new Image()` and `CouchKit.loadImage` shrink a `data:` image whose longest edge is over **512 px** and log a warning, which breaks the source rectangles of a large sprite sheet. Load those at full size with `createImageBitmap`:

```js
let sheet = null; // draw it once it is ready
fetch('data:image/png;base64,' + CouchKit.loadText('sheet.b64').trim())
  .then((response) => response.blob())
  .then((blob) => createImageBitmap(blob))
  .then((bitmap) => { sheet = bitmap; });
```

### Decode images once

`CouchKit.loadImage(dataUrl)` decodes a `data:` URL into an offscreen canvas and caches it by URL string. Images are downscaled so the longest edge is at most **512 px**, with a warning in the log. Each decoded image counts toward `offscreenCount`.

## Zero-copy presentation {#zero-copy-presentation-iosurface}

The main canvas is double-buffered, with a pool of up to four slots. When the engine is created with `prefersIOSurface: true`, each slot is backed by an `IOSurface` whose RGBA layout matches the CoreGraphics context. `CouchGameViewController` uses `CouchCanvasEngine()`, whose default is `true`.

```swift
public init(prefersIOSurface: Bool = true)
public var frameTimingEnabled: Bool         // default false; enabled by CouchGameViewController & measured harness probes

public func presentMainDrawable() -> Any?   // IOSurface (zero-copy) | CGImage | nil
public func presentMainImage() -> CGImage?  // always a CGImage, or nil if unchanged
public func mainImage() -> CGImage?         // snapshot, ignores dirty state
public func metrics() -> CanvasMetrics
public func frameTiming() -> CanvasFrameTiming
public func install(into jsCtx: JSContext)
```

- **`presentMainDrawable()`** publishes the front `IOSurface` directly as `CALayer.contents`, with no `CGImage` and no pixel copy. It then switches drawing to a back slot that CoreAnimation is not using (`IOSurfaceIsInUse == false`). It returns `nil` when nothing was drawn since the last present.
- If the surface can't be used, it falls back to a zero-copy `CGImage` over the buffer, then to a snapshot copy. This happens when `IOSurface` allocation fails or the canvas state blocks a swap (see [End frames in a clean state](#end-frames-in-a-clean-state)).
- Code that holds a returned surface outside a `CALayer` must call `IOSurfaceIncrementUseCount` itself.
- Only the main canvas uses `IOSurface`. Offscreen canvases are single-buffered heap memory.

## Telemetry {#telemetry-couchkit-perf}

```js
const p = CouchKit.perf();
if (p) {
  ctx.fillStyle = '#9fb3c8';
  ctx.font = '14px monospace';
  ctx.fillText(
    `${p.fps.toFixed(0)} fps  tick ${p.avgTickMs.toFixed(1)}/${p.maxTickMs.toFixed(1)} ms  ` +
    `present ${p.avgPresentMs.toFixed(1)} ms  hitches ${p.hitches}  ` +
    `canvases ${p.offscreenCount}/${p.peakOffscreenCount}  ${p.totalCanvasMB.toFixed(1)} MB`,
    16, 704);
}
```

| Field | Meaning |
|---|---|
| `fps` | Frames per second over the last 30-frame window on tvOS (or the effective synthetic target rate from `setFrameRate`, default `60`, in `couchkit-harness`) |
| `avgTickMs` / `maxTickMs` | Average and max JS tick time in that window (includes native Canvas2D calls invoked from JS) |
| `avgRasterMs` | Average native Canvas2D raster time per frame in that window (rects, paths, text, images, batched path building, and `drawList` replay inside `CouchCanvasEngine`) |
| `avgPresentMs` | Average present time in that window |
| `avgSurfaceWaitMs` | Average time per frame spent in `IOSurface` back-slot selection, buffer swap, and CPU read/write lock management on the present path (`0` on plain-memory buffers) |
| `hitches` | Frames over 50 ms (tick + present) since launch |
| `offscreenCount` | Offscreen canvases currently holding a pixel buffer, including `loadImage` results |
| `peakOffscreenCount` | High-water mark of `offscreenCount` |
| `totalCanvasMB` | Main canvas (all pooled slots) + offscreen buffers, in MiB |
| `surfaceWaitCount` | Cumulative swaps that skipped at least one compositor-held (`IOSurfaceIsInUse`) back slot (`CouchCanvasEngine` never spins waiting on the compositor; it allocates up to 4 pooled slots or detaches a busy slot instead) |
| `surfaceFallbackCount` | Cumulative presentations on an `IOSurface`-preferred main canvas that fell back off the zero-copy swap path (for example, ending a frame inside an unclosed `save()` or active `clip()`) |

The counters are maintained incrementally, so `perf()` is O(1) and safe to call every frame. Natively, `CouchCanvasEngine.metrics()` returns `CanvasMetrics` (`mainCanvasBytes`, `offscreenBytes`, `totalCanvasBytes`, `usesIOSurface`), and `CouchCanvasEngine.frameTiming()` returns `CanvasFrameTiming` (`rasterMs`, `avgRasterMs`, `surfaceWaitMs`, `avgSurfaceWaitMs`, `surfaceWaitCount`, `surfaceFallbackCount`). Per-draw `mach_absolute_time()` accumulation is gated by `engine.frameTimingEnabled` (default `false` on bare `CouchCanvasEngine()` instances, `true` in `CouchGameViewController` and during measured `couchkit-harness` probes).

`perf()` returns `null` when the host doesn't provide `__CK_PERF`. Hosts that do: `CouchGameViewController` and `couchkit-harness`. In the harness, `fps` reports the effective synthetic target frame rate (`setFrameRate`, default `60`) immediately, wall-clock `avgTickMs` / `maxTickMs` / `avgPresentMs` / `hitches` remain fixed placeholders in `perf()`, and canvas memory plus `avgRasterMs` (and `avgSurfaceWaitMs`, `surfaceWaitCount`, `surfaceFallbackCount` when `--iosurface` is passed) are real.

### Interpreting timings

A timed WebGL draw measures CPU submission, including any blocking or queued work it flushes. GPU execution may happen later. DeviceTest measures intervals between frame callbacks. A callback or tick may miss presentation, so visible FPS needs a presentation trace or external capture. For renderer changes follow the [fixture and microbenchmark inventory](https://github.com/CouchKit/CouchKit/blob/main/Tests/Bench/README.md) and [release evidence check](./testing-on-apple-tv#rendering-release-evidence).

## Release-only rules for tvOS

1. **Always build Release.** `CouchGameViewController` logs `WARNING: Debug (-Onone) build — use Release (-O) for 60fps tvOS testing` at launch in `DEBUG`. Debug timings are meaningless for this engine.
2. **Gate before deploying.** Run `couchkit-harness` with budgets of `--budget-avg 12 --budget-max 45`. The 60 fps frame is 16.67 ms, which leaves headroom for present and system work.
3. **Run the harness in Release too** (`swift run -c release couchkit-harness …`). Measurements from a Debug harness are not comparable to device numbers.
4. **Don't rebuild offscreen canvases or gradients every frame.** Cache them, and release them with `width = height = 0`.
5. **Drop to 30 fps for heavy live effects.** If a scene has to run `filter` or large `shadowBlur` draws every frame and misses the budget, set `CouchCanvasConfig(preferredFramesPerSecond: 30)` at launch — or call `CouchKit.setFrameRate(30)` dynamically for that scene (rates snap to 15, 20, 30 or 60; `CouchKit.setFrameRate(0)` restores the configured rate) — instead of shipping 60 fps hitches.
6. **Check keyframes after visual changes.** The harness writes 16:9 PNGs to `--out-dir`.

The `Templates/DownstreamGame/` scripts enforce rules 1–3. See [CLI & CI](/reference/cli-and-ci#downstream-game-template).
