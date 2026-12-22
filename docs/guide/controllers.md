# Gamepads & Phone Controllers

Paired Xbox, DualSense, and MFi controllers, the Siri Remote, and Wi-Fi phones all appear in `navigator.getGamepads()`. For phones, `CouchKit.setPadLayout(spec)` builds a controller page from JSON using `couchkit-phone.js` and `CouchPhone.mount(app, spec)`. When you want full control over the phone screen, `CouchKit.setPadHTML(html)` serves your own HTML, CSS, and Canvas page. Action buttons and custom events arrive through `CouchKit.onPadMessage`, and `CouchKit.sendToPad()` sends private state back to a single seat.

<svg class="ck-ctrl-flow" viewBox="0 0 688 156" role="img" aria-label="Phone controller layout and input data flow" style="width:100%;max-width:688px;height:auto;margin:14px 0 12px;display:block;">
  <defs>
    <marker id="cf-arr" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="6" markerHeight="6" orient="auto-start-reverse">
      <path d="M 0 1 L 10 5 L 0 9 z" fill="var(--vp-c-text-2)" />
    </marker>
  </defs>
  <rect x="4" y="8" width="204" height="44" rx="9" fill="var(--vp-c-bg-soft)" stroke="var(--vp-c-divider)" />
  <text x="106" y="34" text-anchor="middle" font-size="12" font-weight="700" fill="var(--vp-c-text-1)">TV: setPadLayout(spec)</text>
  <line x1="208" y1="30" x2="250" y2="30" stroke="var(--vp-c-text-2)" stroke-width="1.4" marker-end="url(#cf-arr)" />

  <rect x="252" y="8" width="166" height="44" rx="9" fill="var(--vp-c-bg-soft)" stroke="var(--vp-c-divider)" />
  <text x="335" y="34" text-anchor="middle" font-size="12" font-weight="600" fill="var(--vp-c-text-2)">Phone: GET /pad</text>
  <line x1="418" y1="30" x2="460" y2="30" stroke="var(--vp-c-text-2)" stroke-width="1.4" marker-end="url(#cf-arr)" />

  <rect x="462" y="8" width="222" height="44" rx="9" fill="var(--vp-c-bg-soft)" class="ck-cf-s-mint" stroke-width="1.4" />
  <text x="573" y="34" text-anchor="middle" font-size="12" font-weight="700" class="ck-cf-mint">CouchPhone.mount(spec)</text>

  <rect x="4" y="68" width="388" height="36" rx="8" fill="var(--vp-c-bg-soft)" stroke="var(--vp-c-divider)" />
  <text x="18" y="90" font-size="12" fill="var(--vp-c-text-2)">Sticks, tilt, bit buttons  →  { t:'s', mx, my, b }</text>
  <line x1="392" y1="86" x2="432" y2="86" stroke="var(--vp-c-text-2)" stroke-width="1.4" marker-end="url(#cf-arr)" />
  <rect x="434" y="68" width="250" height="36" rx="8" fill="var(--vp-c-bg-soft)" class="ck-cf-s-blue" stroke-width="1.3" />
  <text x="559" y="90" text-anchor="middle" font-size="12" font-weight="700" class="ck-cf-blue">navigator.getGamepads()</text>

  <rect x="4" y="114" width="388" height="36" rx="8" fill="var(--vp-c-bg-soft)" stroke="var(--vp-c-divider)" />
  <text x="18" y="136" font-size="12" fill="var(--vp-c-text-2)">Actions, trays, buzzers  →  { t:'m', a, … }</text>
  <line x1="392" y1="132" x2="432" y2="132" stroke="var(--vp-c-text-2)" stroke-width="1.4" marker-end="url(#cf-arr)" />
  <rect x="434" y="114" width="250" height="36" rx="8" fill="var(--vp-c-bg-soft)" class="ck-cf-s-mint" stroke-width="1.3" />
  <text x="559" y="136" text-anchor="middle" font-size="12" font-weight="700" class="ck-cf-mint">CouchKit.onPadMessage</text>
</svg>

<style>
.ck-ctrl-flow .ck-cf-mint { fill: #047857; }
.ck-ctrl-flow .ck-cf-s-mint { stroke: #047857; }
.dark .ck-ctrl-flow .ck-cf-mint { fill: #34d399; }
.dark .ck-ctrl-flow .ck-cf-s-mint { stroke: #10b981; }
.ck-ctrl-flow .ck-cf-blue { fill: #0369a1; }
.ck-ctrl-flow .ck-cf-s-blue { stroke: #0369a1; }
.dark .ck-ctrl-flow .ck-cf-blue { fill: #60a5fa; }
.dark .ck-ctrl-flow .ck-cf-s-blue { stroke: #3b82f6; }
</style>

::: info When a layout takes effect
`setPadLayout` changes what `GET /pad` serves. Phones that are already connected keep their current page until they reload. To change a connected controller, send `couchLayout` or `couchPatch` (see [Live updates](#live-updates-couchlayout-couchpatch)).
:::

## How input maps to the gamepad

| Widget output | Wire field | `Gamepad` field |
|---|---|---|
| `joystick` / `tilt` with `axis: 'left'` (default) | `mx`, `my` | `axes[0]`, `axes[1]` (tilt drives x only) |
| `joystick` / `tilt` with `axis: 'right'` | `rx`, `ry` | `axes[2]`, `axes[3]` (tilt drives x only) |
| `button` / `buttons` item / `buzzer` with `bit: n` | bit `n` of `b` | `buttons[n]`, digital (`value` is 0 or 1) |
| `dpad` | bits 12–15 | `buttons[12..15]` (up, down, left, right) |
| Anything with `action: 'name'` | `{ t:'m', a:'name', … }` | `CouchKit.onPadMessage` |

Bits 0–16 follow the W3C standard mapping:

| Bit | 0 | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 | 9 | 10 | 11 | 12 | 13 | 14 | 15 | 16 |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| Button | A | B | X | Y | LB | RB | LT | RT | Select | Start | L3 | R3 | Up | Down | Left | Right | Home |

When several widgets drive the same stick, the one deflected furthest wins. Buttons are ORed across widgets. The phone sends state at most every 16 ms when axes change, and immediately on button presses and releases. Axis values are rounded to three decimals.

## Recipes

Each recipe is a complete spec. Call `setPadLayout` once at startup, before players scan the QR code.

::: tip Assemble it visually first
The [Phone Gamepad Designer](/pad-designer) builds these layouts with a live phone preview. Pick a starter preset or a blank canvas, tweak it, then copy the `setPadLayout()` call or share the layout as a link.
:::

### Floating stick + buttons

A dynamic stick appears wherever the thumb lands. The face buttons sit in a 2×2 grid.

```js
CouchKit.setPadLayout({
  title: 'Arena',
  orientation: 'auto',
  widgets: [
    { type: 'joystick', zone: 'left', mode: 'dynamic', deadzone: 0.12,
      shoulder: { label: 'LB', bit: 4 } },
    { type: 'buttons', zone: 'right', layout: 'grid-2x2', items: [
      { label: 'Y', bit: 3, color: 'gold' },
      { label: 'B', bit: 1, color: 'red' },
      { label: 'X', bit: 2, color: 'blue' },
      { label: 'A', bit: 0, color: 'green' },
    ] },
  ],
});

// Game loop
for (const gp of navigator.getGamepads()) {
  if (!gp) continue;
  move(gp.index, gp.axes[0], gp.axes[1]);
  if (gp.buttons[0].pressed) jump(gp.index);
}
```

The stick ticks a haptic when it reaches the rim. Set `edgeHaptic: false` to turn that off.

### 8-way D-pad + arcade buttons

`type: 'dpad'` maps a thumb disc to standard W3C D-pad bits `12–15` (Up, Down, Left, Right). Set `mode: '8way'` so sliding onto a diagonal holds both adjacent bits simultaneously (for example `buttons[12]` and `buttons[15]` for Up-Right):

```js
CouchKit.setPadLayout({
  title: 'Pixel Dungeon',
  orientation: 'landscape',
  widgets: [
    { type: 'dpad', zone: 'left', mode: '8way' },
    { type: 'buttons', zone: 'right', layout: 'row', items: [
      { label: 'B', sublabel: 'DASH', bit: 1, color: 'red' },
      { label: 'A', sublabel: 'JUMP', bit: 0, color: 'green' },
    ] },
  ],
});
```

### Brake · Tilt · Gas {#brake-·-tilt-·-gas-locked-landscape}

Tilt steers on `axes[0]`. The two big pedals map to the triggers.

```js
// Opt into a secure transport for real phone tilt:
CouchKit.configure({ transport: 'relay', relay: { url: 'https://relay.example.com' } });

CouchKit.setPadLayout({
  title: 'Coast GP',
  orientation: 'landscape',
  widgets: [
    { type: 'button', zone: 'left',  id: 'brake', label: 'BRAKE', color: 'red',   bit: 6 },
    { type: 'tilt',   zone: 'center', maxAngle: 35, deadzone: 4, recenterButton: true },
    { type: 'button', zone: 'right', id: 'gas',   label: 'GAS',   color: 'green', bit: 7 },
  ],
});

const steer = gp.axes[0];          // -1 (left) … 1 (right)
const gas   = gp.buttons[7].value; // 0 | 1
const brake = gp.buttons[6].value;
```

- `tilt` declares `requires: ['secureContext']`. Under default `'lan'` transport, omitting `fallback` fails loudly in `couchkit-harness`, on the TV screen/console, and on the phone widget — see [Secure Transports](/guide/secure-transports).
- Over trusted `https://` (`transport: 'relay'` or `'localTls'`), iOS shows **TAP TO ENABLE TILT** until the player grants motion access (`DeviceOrientationEvent.requestPermission`).
- To keep a tilt layout LAN-only on plain `http://`, pass `fallback: 'drag'` on the `tilt` widget so players explicitly get the touch-draggable steering wheel instead of a missing-capability error.
- `recenterButton: true` adds a **RECENTER** chip that zeroes the current angle.
- Steering follows screen rotation (0°, 90°, 180°, 270°).
- `invert: true` flips the direction.
- `CouchPhone.mount` automatically locks iOS Safari pinch-zoom, double-tap zoom, text selection, and callout menus (while leaving `<input>` fields editable).

### Card table {#card-table-cardtray-bettingbar-with-hold-to-confirm}

Private hole cards with hold-to-peek, an amount stepper with presets, and a **RAISE** that the player must hold for 600 ms. The ring fills while held; releasing early cancels.

```js
CouchKit.setPadLayout({
  title: 'Card Night',
  orientation: 'portrait',
  widgets: [
    { type: 'cardTray', id: 'hand', zone: 'center', cards: ['?', '?'], peek: true },
    { type: 'bettingBar', id: 'bet', zone: 'center',
      value: 20, step: 10, min: 20, max: 500, pot: 0,
      presets: ['MIN', '½ POT', 'POT', 'ALL-IN'],
      actions: [
        { id: 'fold',  label: 'FOLD',  color: 'dark', action: 'fold' },
        { id: 'call',  label: 'CALL',  color: 'blue', action: 'call' },
        { id: 'raise', label: 'RAISE', color: 'gold', action: 'raise', holdMs: 600 },
      ] },
  ],
});

// Deal and open the betting round for one seat (slot is 0-based; guard private cards with
// the seat's occupant id from `padconnect`, `lobby.state.seats`, or `onPadMessage`'s 4th arg)
CouchKit.sendToPad(slot, { couchPatch: {
  hand:  { cards: ['AS', '10H'], badge: 'BB' },
  bet:   { min: 40, max: stacks[slot], value: 40, pot: 120 },
  raise: { disabled: false },
} }, { occupant: seats[slot].occupant });

CouchKit.onPadMessage((slot, msg) => {
  switch (msg && msg.a) {
    case 'peek':  seats[slot].peeking = msg.on; break;   // { a:'peek', on }
    case 'fold':  fold(slot); break;
    case 'call':  call(slot); break;
    case 'raise': raise(slot, msg.amt); break;            // { a:'raise', amt }
  }
});
```

- **Card strings.** Rank followed by a suit letter: `'AS'`, `'KH'`, `'10D'`, `'7C'`. Unicode suits also work (`'Q♠'`). `'?'`, `'back'`, and `null` draw a card back. Objects such as `{ rank, suit, back }` work too.
- **Peek.** Hold-to-peek is the default. Set `peekMode: 'toggle'` for tap-to-toggle. Each change sends `{ a: 'peek', on }`.
- **`amt`.** Actions whose `action` is `raise` or `bet` (case-insensitive) carry the current amount as `amt`. Force it with `amt: true`, or suppress it with `amt: false`.
- **Presets.** `MIN`, `MAX` / `ALL-IN`, `POT`, `½ POT` (also `1/2 POT`, `HALF POT`), numeric strings, or `{ label, value }`. `POT` and `½ POT` read `pot`. When `max` is unbounded, `MAX` / `ALL-IN` is disabled. The same goes for `POT` and `½ POT` when `pot` is unset.
- **Stepper.** Holding `−` or `+` auto-repeats after 420 ms, then every 90 ms. Values clamp to `[min, max]`. `prefix: '$'` formats the amount.

### Party trivia / buzzer (phases)

Phases are named layouts. The TV switches every phone, or one seat, with `couchLayout`.

```js
CouchKit.setPadLayout({
  title: 'Quiz Night',
  orientation: 'portrait',
  initialPhase: 'lobby',
  phases: {
    lobby: { widgets: [
      { type: 'text', id: 'status', text: 'Waiting for the host…', size: 'lg' },
      { type: 'prompt', placeholder: 'Team name', submitLabel: 'JOIN', maxLength: 18, action: 'team' },
    ] },
    buzz: { widgets: [
      { type: 'buzzer', id: 'buzzer', label: 'BUZZ', lockoutMs: 1500 },
    ] },
    answer: { widgets: [
      { type: 'choices', id: 'q', prompt: '', choices: ['A', 'B', 'C', 'D'] },
    ] },
  },
});

let buzzedBy = -1;
function openBuzzers() {
  buzzedBy = -1;
  CouchKit.sendToPad(-1, { couchLayout: 'buzz' });   // -1 = every phone
}

CouchKit.onPadMessage((slot, msg) => {
  if (!msg) return;
  if (msg.a === 'team') setTeam(slot, msg.text);      // { a:'team', text }
  if (msg.a === 'buzz' && buzzedBy < 0) {             // buzzer default action
    buzzedBy = slot;
    CouchKit.playFoley('buzzer');
    CouchKit.sendToPad(-1, { couchPatch: { buzzer: { disabled: true } } });
    CouchKit.sendToPad(slot, {
      couchLayout: 'answer',
      couchPatch: { q: { prompt: 'Capital of Peru?', choices: ['Lima', 'Quito', 'La Paz', 'Bogotá'] } },
    });
  }
  if (msg.a === 'answer') grade(slot, msg.choice);    // index 0–3 for string choices
});
```

- `choices` shows up to four answers. It sends `{ a: 'answer', choice }` (or your custom `action`), where `choice` is the item's `value`, then its `id`, then its index. After the first tap it locks; set `lockOnAnswer: false` to allow changes. Patching new `choices`, or sending `reset: true`, unlocks it.
- `buzzer` sends `{ a: 'buzz' }` unless you give it a `bit` or `action`. `lockoutMs` greys it out after each press. Patch `{ lockout: ms }` to lock it now, or `{ unlock: true }` to release it.
- When one message carries both `couchLayout` and `couchPatch`, the phone applies the layout first, so the patch targets the new phase.

### Twin-stick

Two sticks on separate axes. Each control tracks one finger, so the two sticks never steal each other's touches.

```js
CouchKit.setPadLayout({
  title: 'Neon Swarm',
  orientation: 'landscape',
  widgets: [
    { type: 'joystick', zone: 'left',  axis: 'left',  shoulder: { label: 'DASH', bit: 4 } },
    { type: 'joystick', zone: 'right', axis: 'right', mode: 'static', shoulder: { label: 'BOMB', bit: 5 } },
  ],
});

const [mx, my, aimX, aimY] = gp.axes;
if (Math.hypot(aimX, aimY) > 0.3) fire(Math.atan2(aimY, aimX));
```

### Dual-stick FPS

Left stick moves, right stick aims. FIRE sits above the aim stick on the right trigger, ADS on the left trigger, and the face buttons cover jump, crouch, reload, and weapon swap.

```js
CouchKit.setPadLayout({
  title: 'Frontline',
  orientation: 'landscape',
  widgets: [
    { type: 'joystick', zone: 'left', axis: 'left', label: 'MOVE', shoulder: { label: 'ADS', bit: 6 } },
    { type: 'buttons', zone: 'center', layout: 'grid-2x2', items: [
      { label: 'Y', sublabel: 'SWAP',   color: 'gold',  bit: 3 },
      { label: 'B', sublabel: 'CROUCH', color: 'red',   bit: 1 },
      { label: 'X', sublabel: 'RELOAD', color: 'blue',  bit: 2 },
      { label: 'A', sublabel: 'JUMP',   color: 'green', bit: 0 },
    ] },
    { type: 'button', zone: 'center', id: 'pause', label: 'PAUSE', color: 'dark', size: 'sm', bit: 9 },
    { type: 'joystick', zone: 'right', axis: 'right', mode: 'static', deadzone: 0.08, label: 'AIM',
      shoulder: { label: 'FIRE', bit: 7 } },
  ],
});

const [moveX, moveY, lookX, lookY] = gp.axes;
if (gp.buttons[7].pressed) fire();
```

## Orientation and zones

| `orientation` | Behavior |
|---|---|
| `'auto'` (default) | Reflows when the device rotates. A grip chip in the top bar cycles **AUTO → PORTRAIT → LANDSCAPE** and is saved in `localStorage['couchkit_grip_v1']`. Hide it with `gripToggle: false`. |
| `'landscape'` / `'portrait'` | Locks the layout. If the device is held the other way, a **ROTATE DEVICE** overlay covers the controls. All inputs are released (sticks re-centered, buttons up) until the player rotates back. |

Zones place widgets:

- **Landscape:** `left | center | right` in one row. Side zones align to the bottom; the center zone is centered.
- **Portrait:** `center` on top, with `left` and `right` side by side in a thumb row at the bottom (44% of the height, at least 180 px).
- Widgets without a `zone` go to `center`. The runtime also accepts `left`, `center`, and `right` arrays directly on the spec in place of `widgets`.

Use per-orientation bodies when the two orientations need different controls:

```js
CouchKit.setPadLayout({
  orientation: 'auto',
  landscape: { widgets: [
    { type: 'joystick', zone: 'left' },
    { type: 'buttons', zone: 'right', layout: 'stack', items: [{ label: 'FIRE', bit: 0, color: 'red' }] },
  ] },
  portrait: { widgets: [
    { type: 'dpad', zone: 'left', mode: '8way' },
    { type: 'button', zone: 'right', label: 'FIRE', bit: 0, color: 'red' },
  ] },
});
```

### iPad thumb-zone ergonomics

On a large viewport, at least 600×600 CSS px, full-width zones would push buttons beyond a thumb's reach. The layout anchors clusters to the corners instead:

| Zone | Large-viewport rule |
|---|---|
| Landscape `left` / `right` | `clamp(240px, 27vw, 340px)` wide, at most 440 px tall, pinned to the bottom corners |
| Landscape / portrait `center` | Capped at 520 px and centered |
| Portrait thumb row | `clamp(240px, 34vh, 380px)` tall. Clusters are `clamp(220px, 36vw, 320px)` wide and pushed to the edges. |
| Trays (`cardTray`, `bettingBar`, `choices`, `prompt`) | Capped at 520 px |

The 600 px minimum height keeps landscape phones on the compact layout. You don't need to change your spec; the same layout scales from phone to iPad.

## Live updates {#live-updates-couchlayout-couchpatch}

Both are payloads for `CouchKit.sendToPad(slot, payload, opts?)`. `slot` is the 0-based seat, or `-1` to broadcast. Pass `{ occupant }` whenever sending private hand or rack state to a single seat.

```js
CouchKit.sendToPad(-1, { couchLayout: 'buzz' });                       // switch to a named phase
CouchKit.sendToPad(2,  { couchLayout: { widgets: [/* ... */] } });     // replace with an inline layout
CouchKit.sendToPad(2,  { couchPatch: { hand: { cards: ['QS', 'QH'] }, title: 'Your turn' } }, { occupant: seats[2].occupant });
CouchKit.sendToPad(2,  { couchPatch: { status: 'Locked in!' } });      // scalar → { value: 'Locked in!' }
```

**`couchLayout`**

- A string selects a phase from `phases`. An object is an inline layout and may carry its own `name`.
- The phase's layout keys (`widgets`, `left`, `center`, `right`, `landscape`, `portrait`) replace the base layout. Other keys, such as `title` and `orientation`, are inherited unless the phase sets them.
- Switching phases clears remembered patches.

**`couchPatch`**

- Maps a widget `id` to a patch object. A scalar patch becomes `{ value: … }`.
- `title` updates the top bar, unless a widget has the id `title`.
- Patches are remembered per id and replayed when a widget with that id mounts, for example after a rotation rebuild.

Patchable fields by widget:

| Widget | Patch keys |
|---|---|
| `button`, `buttons` items (by item `id`) | `label`, `sublabel`, `color`, `disabled`, `holdMs`, `bit`, `action`, `payload`, `haptic`. `value` sets `label`. |
| `buttons` | `items` (array of per-index patches), `disabled` |
| `cardTray` | `cards` (or an array `value`), `badge`, `label`, `peek` |
| `bettingBar` | `value`, `min`, `max` (`null` = unbounded), `step`, `pot`, `label`, `presets`, `actions` (per-index), `disabled` |
| `choices` | `prompt`, `choices`, `selected`, `locked`, `reset` |
| `buzzer` | `lockoutMs`, `lockout` (ms, lock now), `unlock`, plus all button keys |
| `prompt` | `label`, `placeholder`, `value`, `disabled` |
| `lobby` | `title`, `subtitle`, `isHost`, `canStart`, `humanCount`, `readyCount` |
| `text` | `text` or `value` |
| `joystick`, `tilt`, `dpad` | — |

Setting `disabled: true` on a button that is being held cancels the press immediately.

## Custom widgets {#custom-widgets-couchphone-definewidget}

A spec passed to `setPadLayout` can only use built-in widget types, because the generated page loads nothing but `couchkit-phone.js`. To add your own, serve a page with `setPadHTML` that registers the widget and then mounts:

```js
CouchKit.setPadHTML(`<!doctype html>
<html><head>
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
</head><body>
<script src="/couchkit-phone.js"></script>
<script>
CouchPhone.defineWidget('throttle', function (cfg, ctx) {
  var el = document.createElement('input');
  el.type = 'range'; el.min = 0; el.max = 100; el.value = 0;
  el.style.cssText = 'writing-mode:vertical-lr;direction:rtl;flex:1;touch-action:none';
  el.addEventListener('input', function () {
    if (ctx.blocked()) return;                       // rotate overlay is up
    ctx.setAxes('right', 0, -el.value / 100);        // ry: 0 … -1
  });
  return {
    el: el,
    patch: function (d) { if ('value' in d) el.value = d.value; },
    cancel: function () { el.value = 0; ctx.setAxes('right', 0, 0); },
  };
});
CouchPhone.mount(document.body, {
  title: 'Island Hopper',
  orientation: 'landscape',
  widgets: [
    { type: 'joystick', zone: 'left' },
    { type: 'throttle', id: 'thr', zone: 'right' },
  ],
});
</script></body></html>`);
```

A factory receives `(cfg, ctx)` and returns `{ el, patch?, cancel?, destroy?, mounted?, recenter?, wantsRecenterButton? }`. The `ctx` methods are listed in the [JavaScript API reference](/reference/js-api#couchphone-definewidget-type-factory). Always implement `cancel`: the runtime calls it when the rotate overlay appears and before the layout is rebuilt, so held input never sticks.

## Player profiles {#player-profiles-couchkit-profile-v1}

Each phone keeps a profile in `localStorage['couchkit_profile_v1']`:

```json
{ "name": "Ada", "emoji": "🦊", "color": "#5ce1ff", "avatar": "data:image/jpeg;base64,…" }
```

- `name` is trimmed to 18 characters, `emoji` to 8, and `color` to 24. `avatar` must be a `data:image/` URL.
- Storage is per origin, so every game served from the same host and port shares the profile.
- After `connect()` gets a seat, it pushes the profile as a `couchkit:profile` message. Pass `profile: false` to `connect` to turn that off.

On the TV:

```js
CouchKit.onPadProfile((slot, p) => {
  seats[slot].label = `${p.emoji} ${p.name}`;
  seats[slot].tint = p.color;
  seats[slot].avatar = p.avatarImage;  // CouchImage | null, drawable with ctx.drawImage
});
const p = CouchKit.getPadProfile(0);   // latest profile for seat 0, or null
```

On a custom pad page, compress a photo below the 64 KiB WebSocket frame limit before sending it:

```js
const conn = CouchPhone.connect({ onSeat: (seat) => console.log('P' + seat) });
fileInput.addEventListener('change', async () => {
  const avatar = await CouchPhone.compressAvatar(fileInput.files[0]); // 160 px JPEG, ≤ 48 KB
  conn.sendProfile({ name: nameInput.value, avatar });
});
```

`compressAvatar` center-crops to a square. If the result is over budget, it lowers quality to 0.45, then shrinks the size toward 48 px. It rejects the promise if the image still doesn't fit.

## Siri Remote and hardware controllers

All inputs appear in `navigator.getGamepads()` (`CouchPadConfig.maxSeats` slots, default 4, up to 16). `gp.style` is one of `'ps' | 'xbox' | 'nintendo' | 'siri' | 'phone'`, and `gp.remote` is `true` for phones.

A pad's position in the `navigator.getGamepads()` array is not a player ID, because it changes when someone joins or drops, so key players by `pad.index`.

**Seat priority on tvOS:**

1. Extended gamepads (DualSense, Xbox, MFi) take the first slots. Each keeps a stable `gp.index` (`maxSeats + n`) across reconnects.
2. Phones take the next seats. The pad server starts assigning after the hardware count, so the first phone joins as P2 when one controller is connected. A phone's `gp.index` is its 0-based server seat.
3. A Siri Remote fills a remaining seat unless a phone holds it. When no extended gamepad is connected and the first phone joins, that phone takes seat 0 and the Siri Remote shifts to the next open seat without carrying its ready state onto the phone.

**Quick taps on phones.** A phone button pressed and released between two frames still reads as pressed for one frame, the next frame `getGamepads()` is called; the Siri Remote's buttons already behave this way. Every call within that frame sees the same buttons. `CouchKit.padStats()` reports per seat how many taps this caught (`tapsLatched`), with sample age, arrival jitter and round-trip time; see [`padStats()`](/reference/js-api#padstats).

**Siri Remote mapping:**

| Input | Gamepad |
|---|---|
| Clickpad position (raw) | `axes[0]`, `axes[1]` |
| Click | `buttons[0]` |
| Play/Pause | `buttons[2]` |
| Menu | `buttons[9]` |
| Swipe or ring press | One-frame pulse on `buttons[12..15]` |

By default, Menu goes to the game. Call `CouchKit.setMenuExitsApp(true)` on root screens where Menu should exit to the Apple TV Home Screen, and `false` during gameplay or submenus.

### Default Siri Remote support

Build both menu navigation and gameplay for the Siri Remote unless your game needs an extended or MFi gamepad (tvOS App Review §2.4.3).

A Siri Remote sets `gp.isMicroGamepad === true` and `gp.style === 'siri'`, and provides only `axes[0..1]`, `buttons[12..15]`, `buttons[0]` (Select), `buttons[2]` (Play/Pause), and `buttons[9]` (Menu). It has no `B` (`1`), `Y` (`3`), shoulder/trigger (`4..7`), stick-click (`10..11`), or right-stick (`axes[2..3]`) inputs.

- **Menus:** Read `buttons[12..15]` for directional focus and skip raw `axes[0..1]` when `gp.isMicroGamepad` is true, so resting a thumb on the touchpad never triggers a move. Keep menus navigable with the Siri Remote even in gamepad-required games.
- **Gameplay:** Give every required action a Siri Remote path (touchpad/D-pad, Select, Play/Pause, Menu, or an on-screen focusable option). Avoid dead ends that only listen for `B`, `Y`, shoulders, or a second stick.
- **Prompts:** Check `gp.style === 'siri'` and pass `'A'`, `'X'`, or `'MENU'` to `CouchKit.drawPadBadge` rather than `'B'` or `'Y'`.
- **Gamepad-required opt-out:** For games that need two sticks or full shoulder buttons (such as twin-stick shooters), pass `ignoreMicroGamepads: true` to `CouchKit.createLobby(...)` so an idle Siri Remote does not claim a player seat, and declare the controller requirement in App Store Connect metadata.

### `CouchMicroNavTuning`

Swipes are relative: the first touch sample only sets an anchor, so the position where the thumb lands never fires a direction. Tune the feel on `CouchCanvasConfig.microNavTuning`:

```swift
let cfg = CouchCanvasConfig(
    scriptResource: "game",
    microNavTuning: .snappy   // swipeThreshold 0.36, repeatCooldown 0.13
)
```

| Field | Default | Meaning |
|---|---|---|
| `deadzone` | `0.02` | Touch magnitude treated as "thumb lifted" |
| `swipeThreshold` | `0.45` | Dominant-axis travel from the anchor that emits one step |
| `axisDominance` | `1.4` | Dominant axis must exceed the other by this factor |
| `repeatCooldown` | `0.17` s | Minimum time between steps in one drag |
| `liftCooldownCredit` | `0.09` s | Cooldown credited back on lift, so quick re-flicks register |
| `ringSuppressTouchWindow` | `0.24` s | Swipes ignored after a ring press |
| `swipeSuppressRingWindow` | `0.20` s | Ring presses ignored after a swipe |
| `maxQueueDepth` | `2` | Buffered ring presses |

Ring presses are ignored while an extended gamepad's D-pad is held, so a controller never double-fires.

### Haptics

`CouchKit.haptic(kindOrMs, slot?)` plays a CoreHaptics pattern on connected extended gamepads and sends a pulse to connected phones. Omit `slot` (or pass `-1`) to broadcast to every seat, or pass a player's `pad.index` / `seat.slot` (`>= 0`) to buzz only that phone seat (`0..<maxSeats`) or only that physical gamepad (`>= maxSeats`):

```js
CouchKit.haptic('light', pad.index);   // buzz the phone or controller that pressed the button
CouchKit.haptic('success', seat.slot); // buzz only the winning player in a createLobby roster
CouchKit.haptic('heavy');              // broadcast to everyone
```

Built-in kinds are `light`, `medium`, `heavy` / `impact`, `success`, and `error`. Unknown kinds play a 20 ms rumble. Add your own, and set per-kind phone pulse lengths (default 16 ms, `error` 22 ms, `heavy` / `impact` 28 ms):

```swift
let cfg = CouchCanvasConfig(
    scriptResource: "game",
    hapticPresets: [
        "goal": [.transient(intensity: 1, sharpness: 0.9),
                 .continuous(intensity: 0.7, sharpness: 0.3, at: 0.05, duration: 0.3)],
    ],
    remoteHapticDurationMs: ["goal": 60]
)
```

`CouchKit.haptic(ms, slot?)` with a number rumbles controllers and sends `{ t:'h', ms }` to phones (clamped to 1–120 ms).

- **Android phones** vibrate physically via `navigator.vibrate()` for both local widget taps and async TV-pushed pulses (even over non-HTTPS LAN `http://`).
- **iPhones (Safari 17.4+ / iOS 18+)** trigger real Taptic Engine ticks via an off-screen `<input type="checkbox" switch>` during local widget taps. Because iOS Safari does not allow unsolicited async Taptic pulses from WebSocket frames, TV-pushed pulses fall back automatically to a Web Audio micro-thud plus a subtle 110 ms accent ring flash on the pad border.

### `drawPadBadge`

Draw on-screen prompts that match each player's controller:

```js
const gp = navigator.getGamepads().find((pad) => pad?.index === seat);
CouchKit.drawPadBadge(ctx, 80, 650, 16, 'A', gp ? gp.style : 'xbox');
ctx.fillText('Confirm', 104, 650);
```

| `style` | Rendering |
|---|---|
| `'xbox'` (default) | Colored discs: A green, B red, X blue, Y yellow |
| `'nintendo'` | A red, B yellow, X blue, Y green |
| `'ps'` | Dark disc with shape glyphs. `A`/`CROSS`/`X_PS` ✕, `B`/`CIRCLE` ○, `X`/`SQUARE` □, anything else △ |
| `'siri'` | Dark disc with vector glyphs. `A`/`SELECT` → ●, `X`/`PLAY`/`PLAYPAUSE` → ▶, `MENU`/`BACK` → ‹ |
| `'phone'` | Dark disc with the label as text |

`r` defaults to 12 and is at least 6. Unknown labels are drawn as text.

## Multiplayer lobby

`CouchKit.createLobby(opts)` is the shortcut for the "scan the QR, pick a color, tap READY, host taps START" opener every CouchKit game needs. With the default `ignoreMicroGamepads: false`, the Siri Remote can navigate the lobby and claim a solo seat; set `ignoreMicroGamepads: true` only for controller-required titles. It bundles:

- A **headless state machine** (seats, settings, host, bot filling) you can read from `lobby.state` or subscribe to with `onChange`.
- A **phone widget** (`type: 'lobby'`) with a name input, six color swatches, a READY toggle, and a host-only START button.
- An optional **themed TV renderer** `lobby.draw(ctx, theme?)` that paints a crisp 1280×720 lobby card with the join QR, seat roster, settings rows, and a prominent CTA.

```js
const lobby = CouchKit.createLobby({
  title: 'Card Night',
  subtitle: 'For 2 to 4 players',
  minPlayers: 2,
  maxPlayers: 4,
  settings: [
    { key: 'mode',   label: 'Mode',   options: ['Classic', 'Blitz', 'Chaos'] },
    { key: 'rounds', label: 'Rounds', options: ['3', '5', '7'], value: '5' },
  ],
  playPhase: 'play',
  onStart(roster, settings) { startMatch(roster, settings); },
});

CouchKit.setPadLayout({
  phases: {
    lobby: { widgets: [{ type: 'lobby', zone: 'center', id: 'lobby', title: 'Card Night', subtitle: 'Scan to join' }] },
    play:  { /* real controller for the match */ },
  },
  initialPhase: 'lobby',
});

let prev = { up: false, down: false, left: false, right: false, select: false };
lobby.open();
function frame() {
  const pads = navigator.getGamepads();
  lobby.update(pads);

  // Siri Remote or hardware controller drives the lobby from the TV:
  const gp = pads.find((g) => g && g.connected && !g.remote);
  if (gp) {
    const cur = {
      up:     Boolean(gp.buttons[12]?.pressed),
      down:   Boolean(gp.buttons[13]?.pressed),
      left:   Boolean(gp.buttons[14]?.pressed),
      right:  Boolean(gp.buttons[15]?.pressed),
      select: Boolean(gp.buttons[0]?.pressed),
    };
    for (const dir of ['up', 'down', 'left', 'right', 'select']) {
      if (cur[dir] && !prev[dir]) lobby.handleInput(dir);
    }
    prev = cur;
  }

  lobby.draw(screen);
  requestAnimationFrame(frame);
}
requestAnimationFrame(frame);
```

### What happens on `start()`

1. Humans in `'human'` seats are copied into the roster, in seat order.
2. If `fillBots` is `true`, open seats are filled with `'bot'` entries named from `botNames`.
3. `playPhase` (if set) is broadcast to every phone as `{ couchLayout: playPhase }`, so they morph to the match layout without reconnecting.
4. `manageMenuExit` restores `setMenuExitsApp(false)` so the Menu button is delivered to your game again.
5. `onStart(roster, settings)` fires with the full roster and a snapshot of the current settings map.

See [JS API → `createLobby`](/reference/js-api#createlobby-opts) for the complete option / handle reference and the phone-to-TV wire protocol.
