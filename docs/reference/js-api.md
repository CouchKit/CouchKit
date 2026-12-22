# JavaScript & TypeScript API

This page covers two runtimes, backed by full TypeScript declarations in `Sources/CouchKit/Resources/couchkit.d.ts` (TV runtime, JSON pad layouts, experimental `CouchKit3D`) and `Sources/CouchKit/Resources/couchkit-phone.d.ts` (phone SDK). Single-file erasable `.ts` scripts run directly in `couchkit-preview` and `couchkit-harness`, and `CouchKitTypeScriptPlugin` strips them to `.js` when you build your tvOS app; plain `.js` works with `// @ts-check`, and a bundler (`esbuild` / Vite) is optional when you want multi-file modules or non-erasable TS:

- **TV side.** `couchkit-shim.js` runs in JavaScriptCore on the host and exposes the typed `CouchKit` global plus a minimal browser environment (`CouchKitAPI`, `CouchPadLayoutSpec`, `CouchLobby`, `CouchGamepad`).
- **Phone side.** `couchkit-phone.js` is served at `GET /couchkit-phone.js` and exposes `window.CouchPhone` (version `1.1.0`, typed in `couchkit-phone.d.ts`).

Signatures and defaults below are taken from those files.

## At a glance

| Area | Members |
|---|---|
| [Environment (TV)](#environment-tv) | `document`, `window` / `self` (`1280×720`), `requestAnimationFrame`, `localStorage`, `new Image()`, `createImageBitmap`, `TextDecoder` / `TextEncoder`, `AbortController` / `AbortSignal`, `Blob`, `URL.createObjectURL`, local `fetch`, `Path2D`, `DOMMatrix`, [events](#events) |
| [Gamepads](#gamepads) | `navigator.getGamepads()` (`family`, `style`, `remote`, `isMicroGamepad`, 4 axes, 17 buttons), `CouchControllerFamily` |
| [Canvas & Typography](#couchkit-canvas) | [`CouchKit.canvas`](#couchkit-canvas), CoreText weights/families, [`loadFont`](#loadfont-path), [draw lists](#draw-lists) (`beginDrawList`, `endDrawList`, `drawList`, `CouchDrawList`) |
| [Pad server](#pad-server) | [`configure`](#configure-config), [`config`](#config), [`padUrl`](#padurl), [`setPadLayout`](#setpadlayout-spec), [`setPadHTML`](#setpadhtml-html), [`sendToPad`](#sendtopad-slot-payload), [`padOccupant`](#padoccupant-slot), [`onPadMessage`](#onpadmessage-cb), [seat events](#seat-occupancy) |
| [Profiles](#profiles) | [`getPadProfile`](#getpadprofile-slot), [`onPadProfile`](#onpadprofile-cb), [`hostProfile`](#hostprofile) |
| [Game Center](#game-center) | [`submitScore`](#submitscore-leaderboardid-value), [`unlockAchievement`](#unlockachievement-achievementid-percent), [`showGameCenter`](#showgamecenter) |
| [Haptics & input](#haptics-input) | [`gamepadFamily`](#gamepadfamily-slot), [`haptic`](#haptic-kindorms-slot), [`setMenuExitsApp`](#setmenuexitsapp-exits) |
| [Audio](#audio) | [`playFoley`](#playfoley-name), [`playTone`](#playtone-freq-durationms-wave-volume-endfreq-opts), [`playNoise`](#playnoise-durationms-volume-cutoffhz-opts), [`audioTime`](#audiotime), [`audioEpoch`](#audioepoch), [`cancelVoices`](#cancelvoices-bus), [`playSound`](#playsound-name-volume), [`stopSound`](#stopsound-name), [`setSfxVolume`](#setsfxvolume-volume), [`playMusic`](#playmusic-name-volume), [`setMusicVolume`](#setmusicvolume-volume), [`stopMusic`](#stopmusic), [`duckMusic`](#duckmusic-factor-durationms) |
| [Drawing & assets](#drawing-helpers) | [`drawQR`](#drawqr-ctx-text-x-y-size-darkcolor-lightcolor), [`drawPadBadge`](#drawpadbadge-ctx-x-y-r-button-style), [`loadImage`](#loadimage-dataurl), [`loadText`](#loadtext-filename) |
| [Lobby & telemetry](#multiplayer-lobby) | [`createLobby`](#createlobby-opts), [`perf`](#perf), [`padStats`](#padstats), [`setFrameRate`](#setframerate-fps) |
| [3D surface (`CouchKit3D`)](/guide/3d#the-javascript-side) | `CouchKit.gl`, `CouchKit.canvas3d`, `loadBinary`, `decodeImage`, `loadImageData`, `memoryInfo`, `collectGarbage`, `poseCompose`, `posePalette`, `poseEvalClip`, `poseBlend`, `poseRenormRot` (experimental opt-in companion package) |
| [Layout spec](#couchpadlayoutspec) | [`CouchPadLayoutSpec`](#couchpadlayoutspec) widgets (`joystick`, `tilt`, `buttons`, `dpad`, `cardTray`, `bettingBar`, `choices`, `buzzer`, `prompt`, `text`, `lobby`), [extra options](#extra-layout-widget-options) |
| [Phone SDK (`CouchPhone`)](#couchphone) | [`connect`](#couchphone-connect-opts), [`mount`](#couchphone-mount-root-spec), [`defineWidget`](#couchphone-definewidget-type-factory-meta), [`isSecureContext`](#couchphone-issecurecontext), [`widgetRequirements`](#couchphone-widgetrequirements-type), [`loadProfile`](#couchphone-loadprofile), [`saveProfile`](#couchphone-saveprofile-partial), [`compressAvatar`](#couchphone-compressavatar-fileordataurl-opts), [`haptic`](#couchphone-haptic-msorkind-opts), [`setSoundMode`](#couchphone-setsoundmode-mode), [`unlockAudio`](#couchphone-unlockaudio), [`requestWakeLock`](#couchphone-requestwakelock-releasewakelock), [`requestTiltPermission`](#couchphone-requesttiltpermission) |

## Environment (TV)

The shim provides only what canvas games need:

| Global | Notes |
|---|---|
| `document.getElementById(id)` | Returns the main canvas for `'game'`, `'canvas'`, `'screen'`; otherwise `null` |
| `document.querySelector(sel)` | Returns the main canvas for `'canvas'`, `'#game'`, `'#canvas'` |
| `document.createElement('canvas')` | Offscreen canvas. `'img'` returns an `HTMLImageElement`; any other tag returns a stub `{ style: {} }`. `document.createElementNS(ns, tag)` does the same. |
| `document.body.appendChild` | No-op |
| `window` / `self` | Aliases of the global object (`globalThis`). `innerWidth` = 1280, `innerHeight` = 720. |
| `requestAnimationFrame(cb)` / `cancelAnimationFrame(id)` | Callbacks run once per host tick with `nowMs` |
| `setTimeout(fn, ms?, ...args)` / `setInterval` / `clearTimeout` / `clearInterval` | Frame precision: due callbacks run at the start of a host tick, before `requestAnimationFrame` callbacks, and an interval runs at most once per tick. Timers pause while the app is in the background. |
| `performance.now()` | Milliseconds since host start |
| `console.log` / `info` / `warn` / `error` | Written to `NSLog` (tvOS) or stdout (preview), and to Safari's Web Inspector when it is attached. `couchkit-harness` discards them. Objects print as JSON, up to 1,000 nested objects per argument. |
| `localStorage.getItem` / `setItem` / `removeItem` | Persistent, see below. No `clear`, `key`, or `length`. |
| `navigator.getGamepads()` | Returns `maxSeats` entries (`Gamepad` or `null`, default 4, up to 16) |
| `TextDecoder` / `TextEncoder` | WHATWG UTF-8 encoding/decoding (`fatal`, `ignoreBOM`, `stream: true`, `ArrayBuffer` / `ArrayBufferView` subarrays, and `encodeInto`) |
| `AbortController` / `AbortSignal` | `new AbortController()`, `.signal`, `.abort(reason?)`, `.aborted`, `.reason`, `.onabort`, `addEventListener`/`removeEventListener` (`once`, `signal`), `.throwIfAborted()`, `AbortSignal.abort(reason?)`, `AbortSignal.any(signals)` |
| `Blob` | In-memory binary container supporting `ArrayBuffer`, `ArrayBufferView`, `Blob`, and strings; `.size`, `.type`, `.slice()`, `.arrayBuffer()`, `.bytes()`, `.text()` |
| `URL` / `URL.createObjectURL` / `URL.revokeObjectURL` | URL parser plus a bounded revocable `blob:` object URL registry (preserving any host `URL` constructor) |
| `fetch(url, init?)` | Local in-memory `blob:` and `data:` URLs only (honors `init.signal`; returns a `Response` with `.blob()`, `.arrayBuffer()`, `.bytes()`, `.text()`, `.json()`). Network URLs reject with a `TypeError`. |
| `new Image()` / `HTMLImageElement` | Decodes base64 `data:` URLs (max 512 px edge; a larger image is downscaled with a warning) via `CouchKit.loadImage` and `blob:` object URLs natively (up to 16,384 px); fires `onload`/`onerror` on a microtask |
| `createImageBitmap(source, [sx, sy, sw, sh], options?)` / `ImageBitmap` | Decodes a `Blob` or copies an image, canvas, `ImageData`, or another `ImageBitmap` (optionally a sub-rectangle) into a new bitmap. Resolves synchronously, so the `Promise` settles on the next microtask. Supports `imageOrientation: 'flipY'`, `premultiplyAlpha`, `colorSpaceConversion: 'none'`, `resizeWidth`, `resizeHeight`; `close()` frees it. Drawable with `ctx.drawImage`, and a texture source in [CouchKit3D](/guide/3d#textures-from-images-and-canvases). |
| `DOMMatrix` / `Path2D` | 2D matrix math and reusable/SVG paths on `window` |
| `addEventListener` / `removeEventListener` | On `window` or `document`; both share one registry |

::: warning Not a web view on the TV
Not provided on the TV runtime: HTML/CSS DOM layout (`document.body.appendChild` is a no-op), outbound network `fetch` / `XMLHttpRequest` (`fetch` handles in-memory `blob:` and `data:` URLs only), client `WebSocket`, and browser `Audio` / `AudioContext` (use `CouchKit.playTone` / `playNoise` / `playFoley` / `playSound` / `playMusic`). `Audio`, `AudioContext`, `WebSocket`, and `XMLHttpRequest` exist only to throw an error that names the CouchKit replacement, so `if (window.AudioContext)` does not detect support. Connected **phones** run in a real mobile browser and have standard browser APIs.
:::

**`localStorage` on tvOS** is backed by `UserDefaults` under `CouchCanvasConfig.localStoragePrefix` (default `tv_`). With `useCloudStorage: true`, writes are mirrored to iCloud key-value storage under `cloudStoragePrefix` (default `icloud_`), and reads prefer the cloud value. `couchkit-preview` and `couchkit-harness` keep storage in memory.

### JavaScript baseline

CouchKit's minimum Apple TV target is **tvOS 15.0**, so TV game scripts should stick to **ES2021** syntax and standard library APIs. The `tsconfig.json` templates set `"target": "ES2021"` and `"lib": ["ES2021", "DOM"]` so `tsc` catches newer ECMAScript built-ins at type-check time (note that `DOM` still declares browser globals such as `structuredClone()`).

Because `CouchKitTypeScriptPlugin`, `couchkit-preview`, and `couchkit-harness` run on your Mac's newer JavaScriptCore, they do not reject syntax or built-ins added after tvOS 15.0. If your app ships to tvOS 15.0, avoid post-ES2021 features such as `Array.prototype.at()`, `Array.prototype.findLast()`, `Object.hasOwn()`, and `structuredClone()` (tvOS 15.4+), `Array.prototype.toSorted()` (tvOS 16.0+), and class `static { }` initialization blocks (tvOS 16.4+).

### Events

| Event | Payload | Dispatched by |
|---|---|---|
| `padmessage` | `{ type, slot, raw, occupant }` (`CouchPadMessageEvent`) | A phone sent a `t:'m'` frame |
| `padconnect` | `{ type, slot, occupant, previousOccupant, replaced }` (`CouchPadConnectEvent`) | A phone sat down on a seat, new or returning. See [Seat occupancy](#seat-occupancy). |
| `paddisconnect` | `{ type, slot, occupant, reserved }` (`CouchPadDisconnectEvent`) | The phone on a seat dropped or left |
| `padreplaced` | `{ type, slot, occupant, previousOccupant }` (`CouchPadReplacedEvent`) | A different phone than before now holds the seat. Fires just before its `padconnect`. |
| `pagehide` / `pageshow` | `{ type }` | App resigned / became active (tvOS) |
| `hostprofile` | `{ type }` | Game Center sign-in or photo loaded (tvOS, `useGameCenter: true`) |
| `keydown` / `keyup` | `{ type, key, code }` | `couchkit-preview` keyboard, `CouchKitHarness.dispatchKey` |

## Gamepads

```ts
type CouchControllerFamily =
  | 'dualsense'
  | 'dualshock'
  | 'xbox'
  | 'switch'
  | 'siri_remote'
  | 'keyboard'
  | 'generic';

navigator.getGamepads(): (CouchGamepad | null)[]   // length = CouchPadConfig.maxSeats (default 4, up to 16)
```

Each connected entry uses the standard mapping: 4 axes and 17 buttons (`{ pressed, value }`, where `pressed` means `value > 0.5`). Pad objects are reused between calls, so read them each frame instead of keeping references. A pad's position in the `navigator.getGamepads()` array is not a player ID, because it changes when someone joins or drops, so key players by `pad.index`.

| Field | Type | Notes |
|---|---|---|
| `index` | `number` | Phone = 0-based server seat (matches the `onPadMessage` / `sendToPad` slot). tvOS extended gamepad = `maxSeats + n` (stable). `couchkit-preview` keyboard = `maxSeats`. |
| `id` | `string` | e.g. `"DualSense Wireless Controller"`, `"Phone (Ada)"` |
| `mapping` | `'standard'` | |
| `axes` | `[lx, ly, rx, ry]` | −1…1, y down |
| `buttons` | 17 × `{ pressed, value }` | Bit layout in [Controllers](/guide/controllers#how-input-maps-to-the-gamepad) |
| `family` | `CouchControllerFamily` | Canonical hardware controller family for platform-native button glyphs (Wi-Fi phone pads report `'generic'`) |
| `style` | `'ps' \| 'xbox' \| 'nintendo' \| 'siri' \| 'phone'` | Badge palette style used by [`drawPadBadge`](#drawpadbadge-ctx-x-y-r-button-style) (preserved for backwards compatibility) |
| `remote` | `boolean` | `true` for phones |
| `isMicroGamepad` | `boolean` | `true` for Siri Remote |

Hardware triggers report analog `value`s. Phone buttons are always `0` or `1`.

## `CouchKit`

### `CouchKit.canvas`

```ts
readonly canvas: HTMLCanvasElement
```

The 1280×720 main canvas. `document.getElementById('game')` returns the same object.

### Typography & Fonts

`CouchCanvasEngine` renders text through Apple's CoreText with full 9-weight variable system fonts, CSS fallback lists, tabular numerals, and optional custom `.ttf`/`.otf` loading:

- **Weights (`100`–`900`):** `ctx.font = '800 56px ui-rounded, system-ui'` — numeric weights (`100`–`900`), `bold`, `bolder`, `lighter`, and `italic`/`oblique` all resolve cleanly across both Apple system fonts and named families.
- **Native Apple system designs (zero bundled font files):**
  - `system-ui` / `-apple-system` / `sans-serif` → **SF Pro**
  - `ui-rounded` → **SF Pro Rounded**
  - `ui-serif` / `serif` → **New York**
  - `ui-monospace` / `monospace` → **SF Mono**
- **Tabular numerals:** Set `ctx.fontVariantNumeric = 'tabular-nums'` (saved/restored with `ctx.save()` / `ctx.restore()`, reset to `'normal'`) so live scores, clocks, and counters keep a fixed digit width without horizontal jitter.
- **Tracking:** `ctx.letterSpacing = '1.8px'` (or `'0px'` / `'normal'`).

#### `loadFont(path)`

```ts
CouchKit.loadFont(path: string): string | null
```

Registers a bundled or local `.ttf` / `.otf` file for the current process via `CTFontManagerRegisterFontsForURL` and returns its family name (or `null` if not found). The path is tried as given, then relative to the app bundle and its resources, then relative to the working directory. Full resolution rules are in [Rendering & Performance → Text & typography](/guide/rendering-and-perf#text-typography).

### Draw lists {#draw-lists}

```ts
interface CouchDrawList {
  readonly commandCount: number;
  readonly disposed: boolean;
  dispose(): void;
}

// On CanvasRenderingContext2D:
ctx.beginDrawList(): void
ctx.endDrawList(): CouchDrawList | null
ctx.drawList(list: CouchDrawList, dx?: number, dy?: number): void
```

Records a sequence of static Canvas2D commands once into a native `CouchDrawList` and replays them every frame in a single JS→native call, avoiding per-command JavaScriptCore bridge overhead for unchanging HUD chrome, board grids, and menu backdrops.

- **Capture-only recording.** `ctx.beginDrawList()` diverts subsequent supported calls on `ctx` into a native recorder without mutating any canvas pixels. At `ctx.endDrawList()`, the outer JS and native context state (`fillStyle`, `font`, transforms, current path, and `save()` / `restore()` depth) is restored untouched.
- **Recording subset.** While recording, arguments must already be primitives of the expected type, image sources must be runtime-created, `setLineDash` is not allowed, and `roundRect` radii must be a single number. Outside the subset the call throws `TypeError` and records nothing. This is a documented limit, not a security boundary.
- **Primitive-only arguments while recording.** While `ctx` is recording, every argument and every assigned style must already be a primitive of the expected type: a number for coordinates and sizes, a string for text, fonts, colors and enum styles, a boolean for flags, and `undefined` for an omitted optional argument. Any other value, such as an object with `valueOf()` or a number passed as text, makes the command throw a `TypeError` that names the command. The command then records nothing, charges nothing and runs no user code. These values are allowed: `Path2D` objects that the runtime created, image sources that the runtime created, and `CanvasGradient` or `CanvasPattern` objects, which log a warning and are ignored. Every argument stored in a `Path2D` must be a primitive of the expected type when a recording context fills, strokes or clips it. Otherwise the call throws a `TypeError` before any argument is converted and records nothing. No array is accepted while recording:
  - `setLineDash()` throws `TypeError: setLineDash: not allowed while recording a draw list; set the dash on the context that plays the list`. Set the dash on the context that calls `drawList()`; recorded strokes use it.
  - `roundRect()` radii, on the context or stored in a `Path2D`, must be one number or omitted. Anything else throws `TypeError: roundRect: radii must be one number while recording a draw list` before it is read.

  `putImageData()`, `CouchKit.drawQR()`, nested `ctx.drawList()`, `isPointInPath()` and `isPointInStroke()` are ignored while recording and read no arguments. `createImageData()` and `toDataURL()` are not recorded and convert their arguments as usual. Live contexts convert arguments as before. A `Path2D` keeps the arguments it was given and converts them when it is filled, stroked, clipped or hit-tested on a live context. If user code run to read an argument (`valueOf()`, `toString()`, a getter, an iterator or a Proxy trap) begins a recording, the rest of that call is either recorded or rejected with a `TypeError` that records nothing; if that code throws, nothing is recorded or charged. Calling `beginDrawList()` from such code while the same context fills, strokes or clips a `Path2D` throws `TypeError: beginDrawList: not allowed while this context is drawing a Path2D` and leaves the current path unchanged. As before, `fill()` and `clip()` compare the fill rule to `'evenodd'` without converting it, `roundRect()` reads its radii before its coordinates, and live contexts accept gradients, patterns and `Path2D` look-alikes (a Proxy or `Object.create()` derivative of a `Path2D`). A recording context draws only `Path2D` objects that the runtime created and throws a `TypeError` for a look-alike.
- **Runtime handles only.** `drawImage()` and `createPattern()` accept only images, canvases and contexts that the runtime created: `CouchKit.loadImage()` results, loaded `Image` objects (including `document.createElement('img')`; setting `src` on an object derived from an image throws a `TypeError`), `ImageBitmap` objects from `createImageBitmap()` (in `web-play.html` too), `CouchKit.canvas`, canvases from `document.createElement('canvas')`, and their contexts. After `bitmap.close()`, live draws, patterns and recorded draw lists that use the bitmap draw nothing. Copies, object spreads, `Object.create()` derivatives, Proxies and plain objects with an `_id` draw nothing, and `createPattern()` returns `null` for them. Setting `width` or `height` or calling `getContext()` on an object that the runtime did not create throws a `TypeError` and does not change the original canvas or its context. Replay reads no properties of the source object; it checks only that the runtime still holds the same source.
- **Return values & errors.** Calling `beginDrawList()` while `ctx` is already recording, or while 16 recordings are open across the engine, throws an `Error`. `drawList()`, `dispose()` and `commandCount` throw `TypeError: drawList: argument must be a CouchDrawList returned by endDrawList()` (named after the member) for any value that `endDrawList()` did not return, including a `Proxy` or `Object.create()` copy of a list. They never read properties of that value. Only `endDrawList()` creates lists: calling the list constructor throws `TypeError: Illegal constructor`. Calling `endDrawList()` returns `null` when `ctx` is not recording, when zero commands were recorded, or when `64` undisposed draw lists are already live. Resizing `ctx.canvas` during recording aborts the active recorder cleanly.
- **Isolated replay.** `ctx.drawList(list, dx, dy)` shifts user space by `(dx, dy)` (default `0, 0`) on top of the caller's current transform, clip, and `globalAlpha` (`setTransform` / `resetTransform` inside the list compose relative to that replay origin, and internal `globalAlpha` assignments scale by the caller's `globalAlpha`). Unbalanced `save()` or `restore()` calls inside `list` are bounded to the replay scope and cannot corrupt the caller's stack. If the caller has a gradient or pattern, replay uses the last solid color for that fill or stroke until the list sets its own color. Replay time is included in `CouchKit.perf().avgRasterMs`.
- **v1 supported commands.** `fillRect`, `strokeRect`, `clearRect`, `drawImage`, `fillText`, `strokeText`, all path-building methods (including `Path2D` passed to `fill` / `stroke`), `fill` (`'nonzero'` / `'evenodd'`), `stroke`, `save`, `restore`, `translate`, `scale`, `rotate`, `transform`, `setTransform`, `resetTransform`, solid-color `fillStyle` / `strokeStyle`, `globalAlpha`, `globalCompositeOperation`, `lineWidth`, `lineCap`, `lineJoin`, `miterLimit`, `lineDashOffset`, `imageSmoothingEnabled`, `font`, `fontVariantNumeric`, `letterSpacing`, `textAlign`, and `textBaseline`. `CouchKit.drawPadBadge(ctx, …)` also records cleanly because it builds on these primitives. A recorded stroke uses the line dash of the context that plays the list.
- **Browser text styles.** In `web-play.html`, live and recording contexts track styles such as `fontVariantNumeric` even when the browser lacks a corresponding property. Ending capture restores the live value. Resizing resets the context. Replay skips styles the browser cannot render. If a non-configurable property on the context prevents isolation, `beginDrawList()` throws a `TypeError` before recording starts.
- **Browser path copies.** Both `new Path2D(path)` and `new path.constructor(path)` use the shared path encoder in `web-play.html`. The same path word limit applies to copies, SVG paths and paths built on the context.
- **Image dimensions.** `drawImage` reads current pixels at replay. After a positive resize, the three-argument form uses the new source dimensions for both rectangles. The five-argument form scales the full resized source into the recorded destination. The nine-argument form keeps both recorded rectangles. Replay skips freed or recycled sources. Assigning the same cached URL to `Image.src` preserves replay. Replay draws the pixels an image had when it was recorded, even after its `src` changes, on both hosts. Once the image cache evicts a source, live draws and new recordings also skip it, and `createPattern()` returns `null`.
- **v1 exclusions.** `CanvasGradient`, `CanvasPattern`, `shadow*`, `ctx.filter`, `ctx.clip()`, `putImageData()`, `CouchKit.drawQR()`, and nested `ctx.drawList()` are not recorded in v1; calling or assigning them during recording logs a one-time warning and leaves native state and live pixels unchanged. `isPointInPath()` and `isPointInStroke()` return `false` while recording. Bake gradients, patterns, shadows, or blurs into an offscreen sprite canvas first and record `ctx.drawImage(sprite, …)` inside the list.
- **Path batching.** The native shim and `web-play.html` use the same Canvas2D code for validation, batching and payload charges. Live and recording contexts share one 8,192-word path queue. Each uninterrupted run of path operations on a recording context costs one command per batch. Switching contexts starts a new run. A valid `globalAlpha` or `fontVariantNumeric` assignment, successful `createPattern()`, `measureText()`, `getTransform()` or `getImageData()` flushes the queue across all contexts. `getLineDash()`, an empty live `restore()`, a live `setLineDash([-1])`, text with zero maximum width and `roundRect()` with a nonfinite radius leave it open. A recorded `restore()` always counts, even on an empty stack.
- **Offscreen canvases.** In both hosts, `document.createElement('canvas')` starts at 0 × 0. Set both dimensions before using it as a pattern. An unsized source returns `null` without flushing the path queue.
- **Pad helpers.** Layout validation flushes pending paths when setting pad HTML or a layout, applying a delivered inline layout or revalidating retained layouts with `configure()`. Phase names are captured when the layout is installed. Call `setPadLayout()` again to apply changes to those names. The two hosts build the same badge commands. For example, a standalone Siri `A` costs 11 commands and Siri `MENU` costs 14.
- **Caps & lifecycle.** Each list records up to **`8,192`** native commands, **`65,536`** path words and **512 KiB** of variable payload. Recorded text, resolved font families and solid colors cost 2 bytes per UTF-16 code unit. For example, `font = 'caption'` resolves to `sans-serif` and costs 20 bytes. While recording, font shorthand longer than its resolved family by more than 64 code units is stored in normalized form to bound snapshot storage. Invalid colors are ignored without consuming payload. Comma-separated `rgb()` and `rgba()` require the first three channels to use either all numbers or all percentages. Space-separated channels may mix units. Comma-separated RGB and HSL functions reject `none` in any channel, including alpha. Enum values and numeric letter spacing use no variable payload. Recording stops at the first overflow so dropped paths cannot trigger stale fills or strokes. Each engine allows up to **`64`** undisposed lists. Call `list.dispose()` (idempotent) before replacing a list so its slot is freed immediately; `FinalizationRegistry` acts as a GC backstop. Replaying a disposed list is a no-op.

### Pad server

#### `configure(config)`

```ts
type CouchPadTransportMode = 'lan' | 'relay' | 'localTls';

type CouchKitConfig =
  | { transport?: 'lan' | 'localTls' }                   // default 'lan' (LAN-only)
  | { transport: 'relay'; relay: { url: string } };      // relay.url is required: there is no hosted default relay

interface CouchKitResolvedConfig {
  readonly transport: CouchPadTransportMode;
  readonly secureContext: boolean;
  readonly relay: { readonly url: string } | null;
}

configure(config: CouchKitConfig): CouchKitResolvedConfig
```

Configures the pad transport mode and parses it into a strong native `CouchPadTransport` at the boundary. CouchKit stays LAN-only unless you explicitly opt into `'relay'` or `'localTls'`.

- Throws on non-object input, unknown `transport` values, `relay` options paired with `'lan'` or `'localTls'`, or a `relay.url` that is not a valid `https://` origin (valid port `1–65535`, no credentials, query string, or fragment).
- In `couchkit-harness`, `secureContext` reflects the declared transport (`true` for `'relay'` and `'localTls'`). On a live `CouchPadServer` (tvOS / `couchkit-preview`), `secureContext` is `true` only when a `CouchPadTransportBackend` is attached and active; otherwise `padUrl()` returns `''` instead of advertising plain HTTP.
- Re-validates the active pad layout (and any active per-seat inline `couchLayout` overrides) against the new transport and clears or raises any TV developer error overlay accordingly. See [Secure Transports](/guide/secure-transports).

#### `config()`

```ts
config(): CouchKitResolvedConfig
```

Returns the active validated, frozen pad transport configuration (`{ transport, secureContext, relay }`).

#### `padUrl()`

```ts
padUrl(): string
```

The join URL, `http://<lan-ipv4>:<port>/pad`, or `''` while the server isn't listening. Poll it from the frame loop; it becomes available shortly after launch. The harness always returns `http://127.0.0.1:7742/pad`.

#### `setPadLayout(spec)`

```ts
setPadLayout(spec: CouchPadLayoutSpec | string): void
```

Serves a declarative controller at `/pad`. Objects are `JSON.stringify`'d. A string must be JSON text for a spec object; anything that doesn't parse to an object mounts an empty layout. The page `<title>` is `spec.title`, or `CouchPadConfig.pageTitle` if unset. Connected phones pick it up when they reload. See [Gamepads & Phone Controllers](/guide/controllers).

#### `setPadHTML(html)`

```ts
setPadHTML(html: string): void
```

Serves arbitrary HTML at `/pad`. Load `<script src="/couchkit-phone.js">` to use `CouchPhone`.

#### `sendToPad(slot, payload, opts?)` {#sendtopad-slot-payload}

```ts
sendToPad(slot: number, payload: unknown, opts?: { occupant?: number }): boolean
```

Sends `{"t":"m","d":<payload>}` to the phone in 0-based `slot`, or to every WebSocket phone when `slot` is `-1`. Non-string payloads are `JSON.stringify`'d. A **string is sent as-is and must already be valid JSON text**. Payloads with `couchLayout` / `couchPatch` drive mounted layouts.

- A `slot` that is `null`, `undefined`, `NaN`, or otherwise not a number sends nothing. Broadcasting takes an explicit `-1`.
- **`opts.occupant`** makes the send *guarded*: it is delivered only while that [occupant](#seat-occupancy) holds the seat, and dropped otherwise. Use it for everything private (hands, racks, secret roles). A guarded send never broadcasts, and an `occupant` of `0` or `undefined` is always dropped.
- Returns `false` when the message was dropped: no usable slot, or a guard that didn't match. `true` means it was handed to the pad server, not that a phone received it.

#### `padOccupant(slot)`

```ts
padOccupant(slot: number): number
```

The [occupant id](#seat-occupancy) of the phone connected on `slot`, or `0` when the seat is empty. Store the id when you bind a player to a seat and reuse that stored id for every private send. Looking it up again at send time would address whoever sits there now.

#### `onPadMessage(cb)`

```ts
onPadMessage(cb: (slot: number, data: any, raw: string, occupant: number) => void): void
```

Called for every `t:'m'` frame from a phone. `slot` is 0-based. `raw` is the whole frame as received. `data` is the parsed frame (`null` if it isn't JSON), so it includes the wire fields `t: 'm'` and `tok` next to your own keys. `occupant` is the [occupant id](#seat-occupancy) of the phone that sent it. Profile pushes (`type: 'couchkit:profile'`) also arrive here; filter them out if you handle profiles with `onPadProfile`. Listeners can't be removed.

```js
CouchKit.onPadMessage((slot, msg) => {
  if (!msg || msg.type === 'couchkit:profile') return;
  if (msg.a === 'answer') grade(slot, msg.choice);
});
```

#### Seat occupancy

Every phone that sits down gets an **occupant id**: a positive integer that is never reused. A phone keeps its id when it reconnects with its seat token (a screen lock, a page reload). A different phone on the same seat always gets a new id, and so does a phone that says hello without a token. The pad server keeps a dropped phone's seat for it, so another phone lands on a different seat while one is free; the full rules are in the [wire protocol](/reference/wire-protocol#seats-and-slot-numbering).

| Event | When | Fields |
|---|---|---|
| `padconnect` | A phone sat down, for the first time or again | `slot`, `occupant`, `previousOccupant` (the seat's last occupant, `0` if none), `replaced` |
| `paddisconnect` | The phone dropped or left | `slot`, `occupant`, `reserved` (the seat is being kept for its token) |
| `padreplaced` | A different phone than the seat's last occupant sat down. Fires just before that phone's `padconnect`. | `slot`, `occupant`, `previousOccupant` |

A slot number alone doesn't tell you who is holding the phone. For private data, bind the player to the occupant and guard each send:

```js
const players = new Map();                       // occupant id -> player

CouchKit.onPadMessage((slot, msg, raw, occupant) => {
  if (msg && msg.a === 'join') players.set(occupant, { slot, hand: deal() });
});

function sendHand(occupant) {
  const p = players.get(occupant);
  if (p) CouchKit.sendToPad(p.slot, { couchPatch: { hand: { cards: p.hand } } }, { occupant });
}

addEventListener('padconnect', (e) => sendHand(e.occupant));      // the same phone is back: resync it
addEventListener('padreplaced', (e) => players.delete(e.previousOccupant));
```

On `padreplaced`, CouchKit drops the previous phone's [profile](#profiles) for that seat, and a `createLobby` lobby resets the seat's name, color, and READY state. `couchkit-harness` has no pad server: `padOccupant` returns `0` there and guarded sends return `false`, so don't make game state depend on that return value.

### Profiles

#### `getPadProfile(slot)`

```ts
getPadProfile(slot: number): CouchPadProfile | null
```

The latest profile shared by the phone in `slot`, or `null`. It is cleared when a different phone takes the seat (`padreplaced`).

#### `onPadProfile(cb)`

```ts
onPadProfile(cb: (slot: number, profile: CouchPadProfile) => void): void
```

Called whenever a phone pushes a profile.

```ts
interface CouchPadProfile {
  readonly slot: number;
  readonly name: string;    // trimmed, ≤ 18 chars
  readonly emoji: string;   // trimmed, ≤ 8 chars
  readonly color: string;   // trimmed, ≤ 24 chars
  readonly photo: string;   // data URL or ''
  readonly avatarImage: CouchImage | null;
}
```

Fields missing from a push keep their previous value. `photo: null` clears the photo.

#### `hostProfile()`

```ts
hostProfile(): CouchHostProfile | null   // { name, photo, avatarImage }
```

The signed-in Game Center player, or `null`. Requires `CouchCanvasConfig.useGameCenter = true`. Listen for `hostprofile` to know when it becomes available.

### Game Center

All three are no-ops unless `useGameCenter` is enabled and the player is authenticated.

#### `submitScore(leaderboardId, value)`

```ts
submitScore(leaderboardId: string, value: number): void
```

Submits `value` (truncated to an integer) to the App Store Connect leaderboard `leaderboardId`.

#### `unlockAchievement(achievementId, percent?)`

```ts
unlockAchievement(achievementId: string, percent?: number): void
```

Reports progress on `achievementId`. `percent` defaults to `100`, clamps to `0–100`, and presents Apple's completion banner at `100`.

#### `showGameCenter()`

```ts
showGameCenter(): void
```

Presents the tvOS Game Center leaderboards and achievements dashboard.

### Haptics & input

#### `gamepadFamily(slot?)`

```ts
gamepadFamily(slot?: number): CouchControllerFamily
```

Returns the canonical `CouchControllerFamily` (`'dualsense' | 'dualshock' | 'xbox' | 'switch' | 'siri_remote' | 'keyboard' | 'generic'`) for the connected entry at 0-based `navigator.getGamepads()` index `slot` (default `0`), or `'generic'` when the slot is disconnected, out of range, invalid, or a Wi-Fi phone pad.

#### `haptic(kindOrMs, slot?)`

```ts
haptic(kindOrMs: 'light' | 'medium' | 'heavy' | 'impact' | 'success' | 'error' | string | number, slot?: number): void
```

- **String:** a CoreHaptics pattern on extended gamepads, plus a phone pulse of `remoteHapticDurationMs[kind]` ms (default 16, `error` 22, `heavy` / `impact` 28). Unknown strings play a 20 ms rumble, unless `hapticPresets` defines them.
- **Number:** rumbles gamepads and sends a pulse of that many ms to phones. Phones clamp it to 1–120.
- **`slot` (optional):** matches [`sendToPad`](#sendtopad-slot-payload) routing. Omit `slot` or pass `-1` to broadcast to all seats; pass a player's `pad.index` / `seat.slot` (`>= 0`) to target only that phone seat (`0..<maxSeats`) or only that physical gamepad (`>= maxSeats`).

#### `setMenuExitsApp(exits)`

```ts
setMenuExitsApp(exits: boolean): void
```

tvOS. `false` (the startup state) delivers Menu to the game as `buttons[9]`. `true` lets Menu exit the app.

### Audio

Details, envelopes, and native clamps are in [Audio & Foley](/guide/audio-and-foley). `CouchWave` values: `0` sine · `1` square · `2` triangle · `3` sawtooth.

#### `playFoley(name)`

```ts
playFoley(name: 'uiTick' | 'confirm' | 'error' | 'cardSlide' | 'chipClink' | 'buzzer' | 'fanfare' | string): void
```

Synthesizes one of the seven built-in acoustic foley presets on the SFX bus (`fanfare` automatically ducks music to `0.4` for `650 ms`).

#### `playTone(freq?, durationMs?, wave?, volume?, endFreq?, opts?)` {#playtone-freq-durationms-wave-volume-endfreq-opts}

```ts
playTone(
  freq?: number,
  durationMs?: number,
  wave?: CouchWave,
  volume?: number,
  endFreq?: number,
  opts?: CouchVoiceOptions,
): void
```

Plays a synthesized oscillator tone. Defaults: `freq = 440`, `durationMs = 100`, `wave = 0` (sine), `volume = 0.25`, `endFreq = 0` (hold pitch). Without `opts`, tones queue sequentially on the SFX bus; pass `opts` (`CouchVoiceOptions`) to play an overlapping mixed voice scheduled on the `audioTime()` clock.

#### `playNoise(durationMs?, volume?, cutoffHz?, opts?)` {#playnoise-durationms-volume-cutoffhz-opts}

```ts
playNoise(durationMs?: number, volume?: number, cutoffHz?: number, opts?: CouchVoiceOptions): void
```

Plays white noise (optionally 1-pole low-passed when `cutoffHz > 0`). Defaults: `durationMs = 80`, `volume = 0.2`, `cutoffHz = 0`. Pass `opts` (`CouchVoiceOptions`) to play an overlapping mixed voice (`attack` becomes a swell; `release` and `decay` are ignored).

```ts
interface CouchVoiceOptions {
  /** Absolute start on the `audioTime()` clock in seconds; 0 or a past time plays now. Capped at 2 s ahead. */
  at?: number;
  /** Linear attack in ms (default 6). */
  attack?: number;
  /** Linear release at the end of the voice in ms (default 35). */
  release?: number;
  /** Exponential decay per second; about 9 falls 80 dB over one second. Default 0 (hold). */
  decay?: number;
  /** `'music'` follows `setMusicVolume` and `duckMusic`; default `'sfx'`. */
  bus?: 'sfx' | 'music';
}
```

#### `audioTime()`

```ts
audioTime(): number
```

Returns seconds rendered on the mixed-voice audio clock that `CouchVoiceOptions.at` schedules against, or `-1` when the host has no audio clock (such as `couchkit-harness` or before browser unlock).

#### `audioEpoch()`

```ts
audioEpoch(): number
```

Monotonic counter that increments on background pause/resume, engine (re)start (including audio route changes), and initial browser unlock (`0` without audio). When it changes, pending mixed voices may have been dropped and the clock may have stalled, so sequencers should re-anchor to `audioTime()`.

#### `cancelVoices(bus?)`

```ts
cancelVoices(bus?: 'music' | 'sfx'): void
```

Fades out over ~30 ms (click-free) and drops every pending and sounding mixed voice, or only those on `'music'` or `'sfx'`. Legacy queued `playTone` / `playNoise`, samples, foley, and `playMusic` are unaffected.

#### `playSound(name, volume?, options?)` {#playsound-name-volume}

```ts
interface CouchSoundOptions {
  /** Voice-stealing priority when all 12 SFX voices are busy (default 0; higher wins, ties steal oldest). */
  priority?: number;
}

playSound(name: string, volume?: number, options?: CouchSoundOptions): void
```

Bundled sample playback requires tvOS or macOS. The browser preview (`web-play.html`) accepts `playSound` and `stopSound` as no-ops.

Decodes and caches a bundled audio sample (`m4a`, `caf`, `wav`, `mp3`) from `Bundle.main` and plays it on a pre-allocated 12-voice polyphonic SFX pool (`volume` defaults to `1`, clamped `0–1`, combined with `setSfxVolume` via per-voice node gain without copying the decoded buffer). Up to 12 sample voices overlap simultaneously. When all 12 voices are busy, the engine steals the active voice with the lowest `priority` (default `0`, truncated toward zero and clamped to `-2147483648` through `2147483647`, with non-finite values treated as `0`), breaking ties by the oldest playing voice; if the incoming sound has a strictly lower `priority` than every active voice, it is dropped.

#### `stopSound(name?)`

```ts
stopSound(name?: string | null): void
```

Stops every active `playSound` voice matching `name` (unknown or empty names are a no-op), or stops all active SFX pool voices when `name` is omitted (`undefined` / `null`). Does not affect `playMusic`, mixed voices, or legacy queued `playTone` / `playNoise` / `playFoley`.

#### `setSfxVolume(volume)`

```ts
setSfxVolume(volume: number): void
```

Sets the SFX bus gain, clamped to `0–1`.

#### `playMusic(name?, volume?)`

```ts
playMusic(name?: string, volume?: number): void
```

Loops a bundled track from `Bundle.main`, or synthesizes the built-in 8-bar lounge `'jazz'` loop when `name` is `'jazz'` (default) or no bundle file matches. Omit `volume` to keep the current music level.

#### `setMusicVolume(volume)`

```ts
setMusicVolume(volume: number): void
```

Sets the Music bus gain, clamped to `0–1` (pauses at `≤ 0.001` and resumes when raised).

#### `stopMusic()`

```ts
stopMusic(): void
```

Stops and unloads the active music loop.

#### `duckMusic(factor?, durationMs?)`

```ts
duckMusic(factor?: number, durationMs?: number): void
```

Smoothly dips music gain to `musicVolume × factor` and restores it along smoothstep ramps. Defaults: `factor = 0.35` (clamped `0.05–1`), `durationMs = 450` (clamped `50–5000`).

### Drawing helpers

#### `drawQR(ctx, text, x, y, size?, darkColor?, lightColor?)`

```ts
drawQR(ctx: CanvasRenderingContext2D, text: string, x: number, y: number,
       size?: number, darkColor?: string, lightColor?: string): boolean
```

Draws a QR code (error correction level M) into the `size`×`size` square whose top-left corner is `(x, y)`. The square includes a light quiet zone of `max(4, round(size × 0.08))` px. `size` defaults to `120`, `darkColor` to `'#111111'`, and `lightColor` to `'#ffffff'`. Returns `false` for empty text, when unsupported, or on failure.

#### `drawPadBadge(ctx, x, y, r?, button?, style?)`

```ts
drawPadBadge(ctx: CanvasRenderingContext2D, x: number, y: number,
             r?: number, button?: CouchPadButton, style?: CouchPadStyle): void
```

Draws a controller button badge centered at `(x, y)`. `r` defaults to `12` (minimum 6), `button` to `'A'`, and `style` to `'xbox'`. Buttons: `A`, `B`, `X`, `Y`, `MENU`, `SELECT`, `PLAY`, `PLAYPAUSE`, `BACK`, `CROSS`, `CIRCLE`, `SQUARE`, `TRIANGLE`, `X_PS`; other labels are drawn as text. See [drawPadBadge](/guide/controllers#drawpadbadge) for per-style rendering. Arguments after `style` are ignored. While `ctx` is recording a draw list, the arguments follow its [primitive-only rule](#draw-lists).

#### `loadImage(dataUrl)`

```ts
loadImage(dataUrl: string): CouchImage | null   // { _id, width, height, complete: true }
```

Decodes a base64 `data:` URL in any ImageIO format. The cache holds the 64 most recently used URL strings. Eviction invalidates the returned handle and any `Image` using that entry. Load the URL again to get a fresh handle. Keep the returned object intact. Copying its fields does not copy the underlying resource. The longest edge is capped at 512 px, and downscaling logs a warning. See [Draw a sprite](/guide/rendering-and-perf#draw-a-sprite) for full-size images. Draw the result with `ctx.drawImage`.

#### `loadText(filename)`

```ts
loadText(filename: string): string | null
```

Reads a UTF-8 file that ships with the game:

- **tvOS:** the `scriptBundle` passed to `CouchGameViewController`, then `Bundle.main`, by name and extension
- **Preview:** next to the script
- **Harness:** next to the bundle, falling back to the base name

### Multiplayer lobby

#### `createLobby(opts)`

```ts
createLobby(opts: CouchLobbyOptions): CouchLobby
```

A first-class lobby plumbing: headless seat state, a cooperating `'lobby'` phone widget, and an optional themed TV renderer.

```js
const lobby = CouchKit.createLobby({
  title: 'Card Night',
  subtitle: 'For 2 to 4 players',
  minPlayers: 2,
  maxPlayers: 4,
  fillBots: true,
  botNames: ['Ada', 'Milo', 'Nora', 'Cleo'],
  settings: [
    { key: 'mode',   label: 'Mode',   options: ['Classic', 'Blitz', 'Chaos'] },
    { key: 'rounds', label: 'Rounds', options: ['3', '5', '7'], value: '5' },
  ],
  playPhase: 'play',
  onChange(state) { ui.setLobbyState(state); },
  onStart(roster, settings) { startMatch(roster, settings); },
});

CouchKit.setPadLayout({
  title: 'Card Night',
  phases: {
    lobby: { widgets: [{ type: 'lobby', zone: 'center', id: 'lobby', title: 'Card Night' }] },
    play:  { /* real controller */ },
  },
  initialPhase: 'lobby',
});

lobby.open();
// each frame while the lobby is up:
lobby.update();                    // polls navigator.getGamepads()
lobby.draw(ctx);                   // themed 1280x720 Canvas2D
// drive it from the TV's own gamepad / menu ('up' | 'down' | 'left' | 'right' | 'select' | 'back'):
lobby.handleInput('select');
```

| Option | Default |
|---|---|
| `title` | — (required) |
| `subtitle` | `''` |
| `minPlayers` | `1` |
| `maxPlayers` | `4` (clamped to 1–16) |
| `fillBots` | `true` — `start()` fills open seats |
| `botNames` | `['Ada', 'Milo', 'Nora', 'Cleo', 'Sam', 'Jules', 'Tess', 'Leo']` |
| `settings` | `[]` — `{ key, label, options: string[], value? }` |
| `playPhase` | — on `start()`, broadcasts `{ couchLayout: playPhase }` to switch phones to this layout |
| `manageMenuExit` | `true` — `open()` sets `setMenuExitsApp(true)`, and `start()`, `close()`, or `destroy()` restores `false` |
| `ignoreMicroGamepads` | `false` — when `true`, Siri Remote / micro gamepads never claim a seat (useful when an idle remote would otherwise take P1 in a twin-stick game) |
| `autoReadyPhones` | `true` while `setPadHTML` is active, `false` otherwise — when `true`, connected phones start ready without waiting for `{ couchLobby: 'ready' }`. Set `true` if your phone page or layout has no `'lobby'` widget |
| `onChange(state)` | — fires on every change |
| `onStart(roster, settings)` | — `roster` is humans + filled bots, sorted by seat |

The returned `CouchLobby` exposes:

| Member | Description |
|---|---|
| `state` | Fresh `CouchLobbyState` snapshot (replaced, not mutated, on every change) |
| `open()` / `close()` | Open/close the lobby |
| `start()` | Build the final roster and fire `onStart` |
| `setSetting(key, value)` / `cycleSetting(key, dir?)` | Update a setting (clamps to its `options`) |
| `handleInput(action)` | `'up' \| 'down' \| 'left' \| 'right' \| 'select' \| 'back'`. `'select'` cycles the focused setting row or starts when START is focused. Plays `uiTick` on navigation/cycling and `confirm` on start. |
| `update(pads?)` | Poll `pads` (defaults to `navigator.getGamepads()`) and resync seats |
| `draw(ctx, theme?)` | Themed 1280×720 lobby renderer. `theme`: `{ bg, panel, accent, text, dim }` |
| `destroy()` | Remove the internal `padmessage` / `padconnect` / `padreplaced` listeners |

**Seat kinds:** `'human'` (connected phone or gamepad), `'bot'` (added at `start()` when `fillBots` is true), `'open'` (unclaimed placeholder). The first `'human'` seat is the **host** — only its phone can send `{ couchLobby: 'start' }`.

Each seat in `state.seats` and in the `onStart` roster carries `occupant`: the [occupant id](#seat-occupancy) of the phone on it, or `0` for bots, open seats, and hardware gamepads. Pass it as `sendToPad`'s `occupant` option when you deal to that seat.

**Wire protocol (phone to TV).** The `'lobby'` widget sends these as plain `conn.send(obj)` messages:

| Payload | Description |
|---|---|
| `{ couchLobby: 'ready', name, color, ready }` | Toggle READY |
| `{ couchLobby: 'name', name }` | Name changed |
| `{ couchLobby: 'color', color }` | Color changed |
| `{ couchLobby: 'start' }` | Host start |

**Wire protocol (TV to phone).** The lobby broadcasts a per-slot snapshot through `sendToPad(slot, { couchPatch: { lobby: {...} } })` so each phone sees its own `isHost` / `mySeat`. The widget uses it to light the host-only START button and the status line. The broadcast is skipped while `setPadHTML` is active — custom pages render every frame themselves — so a custom pad relays host/Start state from `lobby.state` / `onChange`; switching to a mounted layout re-broadcasts the current snapshot.

### Telemetry

#### `perf()`

```ts
perf(): CouchPerfMetrics | null
```

```ts
interface CouchPerfMetrics {
  readonly fps: number;
  readonly avgTickMs: number;
  readonly maxTickMs: number;
  readonly avgPresentMs: number;
  readonly avgRasterMs?: number;
  readonly avgSurfaceWaitMs?: number;
  readonly hitches: number;
  readonly offscreenCount?: number;
  readonly peakOffscreenCount?: number;
  readonly totalCanvasMB?: number;
  readonly surfaceWaitCount?: number;
  readonly surfaceFallbackCount?: number;
  /** Phone seats connected. The `pad*` fields below are present only while at least one is. */
  readonly padSeats?: number;
  /** Samples per second, summed over seats. */
  readonly padSamplesPerSec?: number;
  /** Worst seat's p95 age of its newest sample when a frame polled it, in ms. */
  readonly padSampleAgeP95Ms?: number;
  /** Worst seat's p95 arrival delay beyond its fastest recent sample, in ms. */
  readonly padTransitJitterP95Ms?: number;
  /** Worst seat's p95 round-trip time, as its phone measured it, in ms. */
  readonly padRttP95Ms?: number;
  /** Short taps the latch delivered, summed over seats. */
  readonly padTapsLatched?: number;
  /** Repeat taps merged within one frame, summed over seats. */
  readonly padTapsMerged?: number;
  /** Present when resident Metal Canvas2D is configured (`1` while active, `0` otherwise). */
  readonly metalCanvasActive?: number;
  /** Total Canvas2D draw calls routed directly to resident Metal. */
  readonly metalRoutedDraws?: number;
  /** Total Canvas2D operations that fell back to CoreGraphics/CPU. */
  readonly metalFallbacks?: number;
  /** Synchronous GPU-to-CPU readbacks triggered by CPU fallback or pixel reads. */
  readonly metalReadbacks?: number;
  /** CPU waits on in-flight Metal submissions. */
  readonly metalWaits?: number;
  /** Current resident Metal texture memory in MiB. */
  readonly metalTextureMB?: number;
}
```

The `pad*` fields summarize `padStats()` while phones are seated. The `metal*` fields appear only when the host has configured resident Metal Canvas2D.

During a measured harness tick, raster and surface wait averages include only completed frames of the current probe. Both averages are zero until that probe completes its first frame. Nested `CouchKitHarness.budget()` calls return `false` and leave those averages unchanged.

Field meanings are in [Rendering & Performance](/guide/rendering-and-perf#telemetry-couchkit-perf).

#### `padStats()`

```ts
padStats(): CouchPadSeatStats[]
```

```ts
/** Latency and input-delivery figures for one phone seat (`CouchKit.padStats()`). Times are in ms; a field is
 * missing until it has been measured. */
interface CouchPadSeatStats {
  readonly slot: number;
  /** Samples received since the phone took the seat. */
  readonly samples: number;
  readonly samplesPerSecond: number;
  /** Age of the seat's newest sample when a frame polled it. */
  readonly sampleAgeP50Ms?: number;
  readonly sampleAgeP95Ms?: number;
  /** Arrival delay beyond the fastest recent sample: network queueing and head-of-line stalls. */
  readonly transitJitterP50Ms?: number;
  readonly transitJitterP95Ms?: number;
  readonly transitJitterMaxMs?: number;
  /** Round trip the phone timed with ping/pong and reported. */
  readonly rttP50Ms?: number;
  readonly rttP95Ms?: number;
  /** Presses released before the next frame. The short-tap latch shows each one as down for one frame. */
  readonly tapsLatched: number;
  /** Extra presses of a button that was already pressed and released in the same frame. Those merge into one. */
  readonly tapsMerged: number;
}
```

One entry per connected phone seat, ordered by slot. The headless harness has no pad server, so it returns `[]`.

- **Sample age** is how stale a seat's input was when the game read it. The built-in pad page sends on change and at least once a second, while `CouchPhone.mount` sends on change and keeps alive with pings, so an idle phone's age is large. Read it under steady input, such as the pad-load generator.
- **Transit jitter** uses the send stamp the phone adds to each sample (`c`). Only variation is measured, so the phone and TV clocks don't need to agree. A p95 above one frame (16.7 ms) means samples queue behind each other on the socket.
- **RTT** comes from ping/pong. `couchkit-phone.js` pings every 1.5 s, times the echo, and reports the result on its next ping.
- **Short taps.** When a phone presses and releases a button between two frames, the next frame's `getGamepads()` reads it as pressed, and the frame after that as released. `tapsLatched` counts those taps. Two taps of one button inside one frame still read as one press; `tapsMerged` counts the extra ones.


#### `setFrameRate(fps)`

```ts
setFrameRate(fps: number): number | null
```

Sets the target frame rate at runtime and returns the rate applied. The request snaps to the nearest even divisor of the display rate, so every frame is held for the same number of refreshes: **15, 20, 30 or 60** on a 60 Hz TV (a 50 Hz output offers 25 and 50). Ties go to the higher rate (`45` → `60`), anything above the display maximum is capped (`120` → `60`), and anything between 0 and the lowest rate snaps up to it (`1` → `15`). An even 30 fps looks smoother than an uneven 40–60.

- `setFrameRate(0)` restores the rate the host started with and returns it: `CouchCanvasConfig.preferredFramesPerSecond`, snapped the same way (so a configured `10` starts and resets at `15`), or the display's native rate when that is `0` (60 by default).
- Calls made off the main thread are applied in call order; the last request always wins.
- Negative, non-finite, or non-number values are refused: the call returns `null` and the rate is unchanged.
- Without a native host (the browser player, `web-play.html`) the call returns `null` and frame scheduling stays with the browser.

Where it applies:

- **tvOS:** updates `CADisplayLink.preferredFramesPerSecond` on the main thread, capped at `UIScreen.main.maximumFramesPerSecond`.
- **`couchkit-preview`:** updates the tick timer interval with the same snapping (60 Hz display), and resets to `60` fps across live reloads unless the reloaded script calls `setFrameRate` again.
- **`couchkit-harness`:** updates the synthetic `requestAnimationFrame` / `performance.now()` step interval (`1000 / fps` ms) with the same snapping.

## `CouchPadLayoutSpec`

Declared in `couchkit.d.ts`. It must be JSON-serializable.

```ts
interface CouchPadLayoutSpec {
  title?: string;
  orientation?: 'auto' | 'landscape' | 'portrait';   // default 'auto'
  widgets?: CouchPadWidget[];
  landscape?: { widgets?: CouchPadWidget[] };       // replaces widgets while landscape
  portrait?:  { widgets?: CouchPadWidget[] };       // replaces widgets while portrait
  phases?: { [name: string]: { widgets?: CouchPadWidget[]; orientation?: CouchPadOrientation } };
  initialPhase?: string;
}
```

Every widget accepts `id?: string` (the target for `couchPatch`) and `zone?: 'left' | 'center' | 'right'`.

| `type` | Declared fields (defaults) | Emits |
|---|---|---|
| `joystick` | `axis` (`'left'`), `mode` (`'dynamic'` \| `'static'`), `deadzone` (`0–0.9`, default `0.12`), `radius` (px, auto 44–96), `shoulder: CouchPadButtonItem` | `mx,my` / `rx,ry` |
| `tilt` | `axis` (`'left'`), `maxAngle` (`35`°), `deadzone` (`4`°), `recenterButton` | `mx` / `rx` |
| `button` | `CouchPadButtonItem` fields | bit or `{ a }` |
| `buttons` | `layout` (`'grid-2x2'` \| `'stack'` \| `'row'`), `items: CouchPadButtonItem[]` | bits or `{ a }` |
| `dpad` | `mode` (`'4way'` \| `'8way'`) | bits 12–15 |
| `cardTray` | `cards: string[]`, `peek`, `badge` | `{ a:'peek', on }` |
| `bettingBar` | `value`, `step` (`1`), `min` (`0`), `max` (∞), `presets: string[]`, `actions: CouchPadButtonItem[]` | `{ a, amt? }` |
| `choices` | `prompt`, `choices: string[]` (2–4) | `{ a:'answer', choice }` |
| `buzzer` | `label` (`'BUZZ'`), `color` (`'red'`), `bit`, `action`, `lockoutMs` (`0`) | bit or `{ a:'buzz' }` |
| `prompt` | `placeholder` (`'Type here…'`), `submitLabel` (`'SEND'`), `maxLength` (`80`) | `{ a:'prompt', text }` |
| `lobby` | `title` (`'LOBBY'`), `subtitle`, `namePlaceholder` | `{ couchLobby: 'ready' \| 'name' \| 'color' \| 'start', ... }` |

```ts
interface CouchPadButtonItem {
  id?: string;
  label: string;
  sublabel?: string;
  color?: 'green' | 'gold' | 'blue' | 'red' | 'purple' | 'dark';   // default 'dark'
  bit?: number;        // held while pressed; wins over action
  action?: string;     // sends { a: action } on press
  disabled?: boolean;
  holdMs?: number;     // hold-to-confirm ring; release early cancels
}
```

### Extra layout & widget options

All of these options are supported by `couchkit-phone.js` and declared in `couchkit.d.ts`:

| Where | Option |
|---|---|
| Spec | `left` / `center` / `right` (widget or array, instead of `widgets`), `haptics` (`true`), `gripToggle` (`true`), `className`, `name` (fallback display name) |
| Any widget | `flex` (CSS `flex` on the widget element), `requires` (`CouchPadCapability[]`, e.g. `['secureContext']`), `fallback` (explicit non-secure fallback string, e.g. `'drag'` on `tilt` or `'flick'` on motion widgets) |
| Button item | `payload` (object merged into the action message), `haptic` (press haptic kind or ms, default `'light'`, or `false` to mute), `amt` (boolean on `bettingBar` actions: `true` forces attaching the stepper amount, `false` suppresses it; omitted auto-attaches for `'raise'`/`'bet'`) |
| `joystick` | `label`, `edgeHaptic` (`true`) |
| `tilt` | `invert`, `label` (`'TILT TO STEER'`), `permissionLabel`, `httpFallbackLabel`, `noDataLabel`, `deniedLabel`, `fallback: 'drag'` (required on `'lan'` transport to opt into drag-wheel steering instead of failing loudly) |
| `button` | `size: 'sm'` |
| `dpad` | `ways: 8` or `diagonals: true` (same as `'8way'`), `deadzone` (`0.2`) |
| `cardTray` | `label`, `peek` (boolean), `peekMode: 'hold' \| 'toggle'` (default `'hold'`), `emptyLabel` (`'NO CARDS'`); cards may be objects `{ rank, suit, back }` |
| `bettingBar` | `pot`, `prefix`, `label`, `disabled`; presets may be `{ label, value }` |
| `choices` | `action` (`'answer'`), `lockOnAnswer` (`true`); choices may be button items with `value` |
| `buzzer` | `sublabel`, `payload`, `haptic` (default `'heavy'`, or `false` to mute), `disabled`, `holdMs` |
| `prompt` | `action` (`'prompt'`), `label`, `color` (`'green'`), `blurOnSubmit` (`true`) |
| New type `text` | `text`, `size: 'sm' \| 'md' \| 'lg'` (construction-only; `couchPatch` updates `text` or `value`) |

## `CouchPhone`

```ts
window.CouchPhone: {
  __couchkit: true;
  version: '1.1.0';
  PROFILE_KEY: 'couchkit_profile_v1';
  GRIP_KEY: 'couchkit_grip_v1';
  loadProfile(); saveProfile(partial); compressAvatar(fileOrDataUrl, opts?);
  haptic(msOrKind, opts?); setSoundMode(mode); unlockAudio();
  requestWakeLock(); releaseWakeLock();
  connect(opts?); mount(root, spec); defineWidget(type, factory, meta?);
  isSecureContext(); widgetRequirements(type);
  requestTiltPermission();
}
```

Loading the script twice is a no-op. The first `pointerdown`, `touchend`, or `keydown` unlocks Web Audio automatically. When the page becomes visible again, the SDK reacquires a requested wake lock and resumes audio.

### `CouchPhone.connect(opts?)`

Opens the WebSocket to `ws(s)://<host>/ws`, says hello with the seat token, keeps the connection alive, and reconnects with backoff.

| Option | Default | Description |
|---|---|---|
| `url` | same host, `/ws` | WebSocket URL |
| `name` | — | Display name if the profile has none (falls back to `'Player'`) |
| `profile` | `true` | `false` disables the automatic profile push; an object is saved first |
| `tagToken` | `true` | Add `tok` to outgoing `t:'m'` messages |
| `hapticOnPulse` | `true` | Vibrate on TV `h` pulses |
| `minDelay` / `maxDelay` | `800` / `3000` ms | Reconnect backoff: `min(maxDelay, minDelay × 1.6^attempt)` |
| `pingInterval` | `1500` ms | Keepalive `ping` period; each ping also times a round trip |
| `deadAfter` | `6000` ms | Drop and reconnect after this much silence (once a `pong` has been seen) |

| Callback | Args |
|---|---|
| `onState` | `(status, conn)`. `status`: `'idle' \| 'connecting' \| 'open' \| 'seated' \| 'full' \| 'reconnecting' \| 'closed'` |
| `onOpen` | `(conn)` |
| `onSeat` | `(seat, conn)`. `seat` is **1-based** (`1`–`maxSeats`, `P1`–`P4` by default, up to `16`) |
| `onFull` | `(conn)`. The server closes the socket after `full`; the SDK reconnects with backoff (`minDelay`..`maxDelay`) while keeping `status` as `'full'` until seated or a non-full disconnect. |
| `onClose` | `(conn)`. Fires only if a seat was held. |
| `onMessage` | `(d, conn)`. `d` is the TV's `sendToPad` payload. |
| `onHaptic` | `(ms, conn, vibrated)`. `ms` is clamped to 1–120; `vibrated` is `true` when physical vibration fired, or `false` when falling back to audio/visual feedback (e.g. async TV pulses on iPhone). |
| `onLatency` | `(latency, conn)` after each timed ping round trip. `latency` is the same object `conn.latency()` returns. |

Returns a connection:

| Member | Description |
|---|---|
| `token` | Seat token (32 hex chars, kept in `localStorage` and `sessionStorage` as `couchkit_tok_v1`) |
| `send(obj)` | Sends `obj`. `t` defaults to `'m'`, `tok` is added for `t:'m'`, and the send time `c` for `t:'s'`. Returns `false` if the socket isn't open. |
| `sendProfile(partial?)` | Saves `partial` (if given) and pushes the profile |
| `close()` | Sends `bye`, stops timers, status `'closed'` |
| `state()` | `{ status, seat, connected, token, attempt }` |
| `latency()` | `{ rttMs, rttP50Ms, rttP95Ms, count }` over the last 32 ping round trips, in ms; `null` until the first one. `CouchPhone.mount` shows `rttMs` next to the seat label. |

The SDK also reconnects on `visibilitychange`, `pageshow` (including restores from the back/forward cache), and `online`.

### `CouchPhone.mount(root, spec)`

Builds the declarative controller into `root` (an element, CSS selector string, or `null`/`undefined`; defaults to `document.body`) and returns a handle. `spec` is a `CouchPadLayoutSpec` plus these extras:

| Extra | Description |
|---|---|
| `connect` | Options for the internal `connect()` |
| `conn` | An existing connection to reuse (it won't be closed on `destroy`) |
| `onMessage(d, ui)` | Every TV message, after `couchLayout`/`couchPatch` handling |
| `onAction(msg, ui)` | Every widget action, before it is sent |
| `onPhase(name, ui)` | After a phase switch |

| Handle member | Description |
|---|---|
| `conn`, `el` | Connection and root element |
| `setPhase(nameOrSpec)` | Same as receiving `couchLayout`. Returns `boolean` (`false` when destroyed, invalid, or unknown phase). |
| `patch(obj \| json)` | Same as receiving `couchPatch` (scalar/array values auto-wrap as `{ value }`). Returns `boolean`. |
| `handleMessage(d)` | Apply a TV payload (object or JSON string) manually. Returns `boolean` (`true` if handled). |
| `recenter()` | Recenter every tilt widget. Returns `boolean` (`true` if any widget recentered). |
| `phase()`, `orientation()` | Current phase name and `'landscape' \| 'portrait'` |
| `state()` | Merged `{ mx, my, rx, ry, b }` |
| `widget(id)` | Widget instance or `null` |
| `destroy()` | Release all inputs on the TV, remove the DOM, and close the connection if `mount` owns it |

### `CouchPhone.defineWidget(type, factory, meta?)` {#couchphone-definewidget-type-factory-meta}

Registers a widget type for `mount`. It throws `TypeError` for a non-string `type` or a non-function `factory`. Built-in names can be overridden.

For TypeScript, declare each custom name and its options in the global registry, then register the factory with `defineWidget` at runtime. Built-in names keep their existing option types.

```ts
// In a global .d.ts file
interface CouchPhoneWidgetRegistry {
  swing: { sensitivity?: number };
}
```

Pass optional `meta` (`{ requires?: CouchPadCapability[] }`, e.g. `{ requires: ['secureContext'] }`) to declare transport capability requirements. When a required capability is missing on the phone and the widget spec does not set an explicit `fallback`, `mount` renders a loud missing-capability alert card and logs to `console.error` instead of invoking `factory`.

```ts
type WidgetFactory = (cfg: object, ctx: WidgetCtx) => {
  el: HTMLElement;
  patch?(d: object): void;      // receives couchPatch[cfg.id]
  cancel?(): void;              // release held input (rotate overlay, rebuild)
  destroy?(): void;
  mounted?(): void;             // after insertion into the DOM
  recenter?(): void;            // RECENTER chip
  wantsRecenterButton?: boolean;
};
```

| `ctx` member | Description |
|---|---|
| `id` | Widget id (`cfg.id` or an auto id) |
| `setAxes(axis, x, y)` | `axis: 'left' \| 'right'`, values clamped to −1…1 |
| `setBit(bit, on)` | Integer 0–30. Only 0–16 reach `Gamepad.buttons`. |
| `action(name, extra?)` | Sends `{ t:'m', a: name, ...extra, tok }` |
| `send(obj)` | Raw `conn.send` |
| `haptic(kind)` | Respects `spec.haptics` |
| `remember(data)` | Merge into this widget's patch memory |
| `blocked()` | `true` while the rotate overlay is up |
| `orientation()` | `'landscape' \| 'portrait'` |
| `sub(key)` | Child context with its own input slot |
| `child(cfg, key)` | Create a nested widget instance |
| `register(key, fn)` | Subscribe `fn` to `couchPatch[key]` |

### Profile helpers

#### `CouchPhone.loadProfile()`

Reads and normalizes `{ name, emoji, color, avatar }` (`avatar: string | null`) from `localStorage['couchkit_profile_v1']`.

#### `CouchPhone.saveProfile(partial)`

Merges, normalizes, and persists `partial` into `localStorage['couchkit_profile_v1']` (keeping `avatar` in memory if browser storage quota fails) and returns the saved profile.

#### `CouchPhone.compressAvatar(fileOrDataUrl, opts?)`

Returns `Promise<string>` resolving to a square-cropped JPEG data URL sized under the 64 KiB WebSocket frame limit. Options (`opts`): `size` (`160`), `quality` (`0.78`), `maxBytes` (`49152`), `type` (`'image/jpeg'`), `background` (`'#111'`).

### Device helpers

#### `CouchPhone.haptic(msOrKind, opts?)`

Triggers device haptics with automatic fallbacks across mobile browsers:

- **Android:** calls `navigator.vibrate(...)` (works for both local taps and async TV-pushed `{"t":"h","ms":N}` pulses over LAN HTTP).
- **iPhone (Safari 17.4+ / iOS 18+):** for local widget taps inside an active user gesture, toggles an off-screen (`aria-hidden`) `<input type="checkbox" switch>` label to fire real Taptic Engine ticks.
- **Async TV pulses on iPhone / browsers without `navigator.vibrate`:** falls back to a subtle Web Audio micro-thud, and `CouchPhone.mount` adds a brief `110 ms` `.cpu-haptic-flash` inset accent ring on the pad root.

Named kinds: `'tap'`, `'light'`, `'select'`, `'medium'`, `'heavy'`, `'success'`, `'warn'`, `'error'`; numbers clamp to `1–400` ms. `opts.sound: true | false` forces or mutes the fallback tone. Returns `true` if physical vibration/Taptic fired.

#### `CouchPhone.setSoundMode(mode)`

Sets the haptic fallback audio mode: `'fallback'` (default, tone only when `navigator.vibrate` is unavailable), `'always'`, or `'off'`. Returns the active mode.

#### `CouchPhone.unlockAudio()`

Returns `Promise<boolean>` after resuming the phone's shared `AudioContext`.

#### `CouchPhone.requestWakeLock()` / `releaseWakeLock()`

Acquires or releases a browser Screen Wake Lock (`requestWakeLock()` returns `Promise<boolean>`; `releaseWakeLock()` returns `void`), automatically re-acquiring on `visibilitychange` when the tab returns to the foreground.

#### `CouchPhone.requestTiltPermission()`

Returns `Promise<'granted' | 'denied'>` for `DeviceOrientationEvent` motion access (resolves `'granted'` immediately on browsers without a permission gate).

#### `CouchPhone.isSecureContext()`

Returns `true` when the phone pad page is running in a browser Secure Context (`window.isSecureContext`, falling back to `location.protocol === 'https:'`).

#### `CouchPhone.widgetRequirements(type)`

Returns a fresh array of capability requirements (`CouchPadCapability[]`) declared for widget `type` (e.g. `['secureContext']` for `'tilt'`).
