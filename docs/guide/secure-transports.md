# Secure Transports

By default, CouchKit is **LAN-only unless you enable the relay transport**. `CouchPadServer` serves `/pad` over plain `http://` and `/ws` over `ws://` on your home Wi-Fi with zero accounts, zero cloud dependencies, and instant QR join.

That works for joysticks, D-pads, buttons, card trays, buzzers, prompts, and lobbies. It does **not** satisfy browser Secure Context rules (`window.isSecureContext === true`), which iOS Safari and modern mobile browsers enforce before exposing motion and orientation sensors (`DeviceOrientationEvent` and `DeviceMotionEvent`).

Games that use secure-only widgets must opt into a secure transport explicitly with `CouchKit.configure(...)`, or declare an explicit non-secure fallback on the widget.

## Choosing a transport

Choose one of the following calls to `CouchKit.configure(...)` at startup (before or alongside `CouchKit.setPadLayout(...)`):

```ts
// Default: LAN-only plain HTTP/WebSocket (no secure context)
CouchKit.configure({ transport: 'lan' });

// Opt-in HTTPS/WSS through a relay you operate (relay.url is required)
CouchKit.configure({
  transport: 'relay',
  relay: { url: 'https://relay.example.com' },
});

// Opt-in local HTTPS/WSS served on the LAN
CouchKit.configure({ transport: 'localTls' });
```

| Transport | Secure Context (`https://`) | Network path | When to use it |
|---|---|---|---|
| `'lan'` *(default)* | No (`http://`) | Direct local Wi-Fi (`TCP :7742`) | Standard CouchKit games without motion sensors, or layouts with explicit widget fallbacks |
| `'relay'` | Yes, once a relay backend is active | Proxied over HTTPS/WSS through the configured relay host | Motion and orientation games that need warning-free HTTPS on any phone without installing local certificates |
| `'localTls'` | Yes, once a local TLS backend is active | Direct local Wi-Fi over local HTTPS/WSS | Controlled LAN setups where phones trust a local TLS certificate |

Read the active validated configuration at any time with `CouchKit.config()`, which returns a frozen `{ transport, secureContext, relay }` object.

### Active host backends vs. headless CI

- In **`couchkit-harness`** (headless CI with no live network server), choosing either `'relay'` with an explicit `relay.url` or `'localTls'` declares the game's transport opt-in so CI verifies that every secure-only widget is paired with a secure transport or an explicit fallback.
- On a live **`CouchPadServer`** (tvOS or `couchkit-preview`), `'relay'` and `'localTls'` require an active `CouchPadTransportBackend` attached to `CouchPadServer` (such as the `@couchkit/relay` client). If no secure backend is attached yet, `CouchPadServer.joinURL()` returns `''` instead of advertising a plain `http://` LAN URL, `CouchKit.config().secureContext` stays `false`, and the TV runtime displays a developer error rather than silently downgrading to HTTP.

### Boundary validation

`CouchKit.configure(...)` parses and validates input at the runtime boundary and throws immediately on bad values:

- `transport` must be `'lan'`, `'relay'`, or `'localTls'` (omitting it defaults to `'lan'`).
- `relay` is only allowed when `transport` is `'relay'`.
- `relay.url` must be an `https://` URL with a non-empty host, a valid port (`1–65535` if specified), and no embedded credentials, query string, or fragment. `relay.url` is required under `'relay'`: CouchKit has no hosted default relay, so omitting `relay` or `relay.url` throws.

## Widget capability requirements

Phone widgets declare the capabilities they need instead of failing silently when loaded over plain HTTP. The built-in `tilt` widget requires `secureContext`. The custom widgets `swing` and `motion` have the same capability metadata. You must register their factories with `CouchPhone.defineWidget` before mounting them, even over HTTPS. Registration replaces the predeclared requirements. Repeat `{ requires: ['secureContext'] }` as the third argument for both widgets to keep the check. A two-argument call clears it unless the factory itself declares `requires`.

When a layout uses a `secureContext` widget while `secureContext` is unavailable (and no explicit fallback is set), CouchKit fails loudly in three places:

1. **`couchkit-harness` fails the run (exit `10`).** CI catches the mismatch before you ever ship to Apple TV, reporting the widget type, its location in the layout, and both ways to fix it.
2. **The TV runtime displays a developer error on screen and logs to the console.** A high-contrast overlay composites cleanly above the game canvas without mutating game pixels, paths, or clips, naming the blocked widgets and how to fix them.
3. **The phone widget shows what is missing.** Instead of silently turning into a different control, the phone renders an alert card explaining that HTTPS (`secureContext`) is required and how to enable it.

## Explicit non-secure fallbacks

If you want a layout to stay LAN-only and fall back to touch controls on plain HTTP, opt in explicitly on the widget:

```ts
CouchKit.setPadLayout({
  title: 'Coast GP',
  orientation: 'landscape',
  widgets: [
    { type: 'button', zone: 'left',  label: 'BRAKE', color: 'red',   bit: 6 },
    { type: 'tilt',   zone: 'center', maxAngle: 35, recenterButton: true, fallback: 'drag' },
    { type: 'button', zone: 'right', label: 'GAS',   color: 'green', bit: 7 },
  ],
});
```

- On `tilt`, set `fallback: 'drag'` to allow the touch-draggable steering wheel over LAN HTTP.
- On custom or motion widgets that require `secureContext`, set an explicit fallback such as `fallback: 'flick'` (handled by that widget's implementation).
- Leaving `fallback` unset keeps loud failure enforcement active so you never ship a broken motion control by accident.

## Declaring requirements on custom widgets

Because `CouchKit.setPadLayout(...)` serves a generated page that loads only `couchkit-phone.js`, custom widgets are registered inside a `CouchKit.setPadHTML(...)` page with `CouchPhone.defineWidget(type, factory, { requires: ['secureContext'] })` and mounted with `CouchPhone.mount(...)`:

```js
// Inside a setPadHTML() page that loads /couchkit-phone.js:
CouchPhone.defineWidget('swing', (cfg, ctx) => {
  // Runs over HTTPS, or over HTTP when cfg.fallback is explicitly set
  const el = document.createElement('div');
  el.textContent = cfg.fallback === 'flick' ? 'FLICK TO THROW' : 'SWING PHONE';
  return { el };
}, { requires: ['secureContext'] });

CouchPhone.mount('#app', {
  title: 'Bowling',
  center: {
    type: 'swing',
    id: 'bowl',
    // Omit fallback to fail loudly over HTTP, or add fallback: 'flick' to allow LAN play
  },
});
```

For built-in declarative `CouchKit.setPadLayout(...)` widgets that gate a secure-only feature on the TV side too, add `requires: ['secureContext']` directly on the widget entry so `couchkit-harness` and the TV runtime enforce it before a phone connects:

```ts
CouchKit.setPadLayout({
  center: {
    type: 'button',
    id: 'throw',
    label: 'SWING',
    action: 'swing',
    requires: ['secureContext'],
    // Omit fallback to require 'relay' / 'localTls', or add fallback: 'flick' for LAN play
  },
});
```

You can also inspect capability state on the phone with `CouchPhone.isSecureContext()` and `CouchPhone.widgetRequirements(type)`.
