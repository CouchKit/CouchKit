# Secure Transports

By default, CouchKit is **LAN-only unless you enable the relay transport**. `CouchPadServer` serves `/pad` over plain `http://` and `/ws` over `ws://` on your home Wi-Fi with zero accounts, zero cloud dependencies, and instant QR join.

That works for joysticks, D-pads, buttons, card trays, buzzers, prompts, and lobbies. It does **not** satisfy browser Secure Context rules (`window.isSecureContext === true`), which iOS Safari and modern mobile browsers enforce before exposing motion and orientation sensors (`DeviceOrientationEvent` and `DeviceMotionEvent`).

Games that use secure-only widgets must opt into a secure transport explicitly with `CouchKit.configure(...)`, or declare an explicit non-secure fallback on the widget.

## Choosing a transport

Call `CouchKit.configure(...)` once at startup (before or alongside `CouchKit.setPadLayout(...)`):

```ts
// Default: LAN-only plain HTTP/WebSocket (no secure context)
CouchKit.configure({ transport: 'lan' });

// Opt-in HTTPS/WSS through the official CouchKit relay (https://relay.couchkit.dev)
CouchKit.configure({ transport: 'relay' });

// Opt-in HTTPS/WSS through your own self-hosted relay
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
| `'relay'` | Yes (`https://`) | Proxied over HTTPS/WSS through the configured relay host | Motion and orientation games that need warning-free HTTPS on any phone without installing local certificates |
| `'localTls'` | Yes (`https://`) | Direct local Wi-Fi over local HTTPS/WSS | Controlled LAN setups where phones trust a local TLS certificate |

Read the active validated configuration at any time with `CouchKit.config()`, which returns a frozen `{ transport, secureContext, relay }` object.

### Boundary validation

`CouchKit.configure(...)` parses and validates input at the runtime boundary and throws immediately on bad values:

- `transport` must be `'lan'`, `'relay'`, or `'localTls'` (omitting it defaults to `'lan'`).
- `relay` is only allowed when `transport` is `'relay'`.
- `relay.url` must be an `https://` URL with a non-empty host and no embedded credentials, query string, or fragment. Omitting `relay` or `relay.url` under `'relay'` defaults to the official relay (`https://relay.couchkit.dev`).

## Widget capability requirements

Phone widgets declare the capabilities they need instead of failing silently when loaded over plain HTTP. Built-in motion and orientation widgets (`tilt`, `swing`, `motion`) declare `requires: ['secureContext']`.

When a layout uses a `secureContext` widget while `transport` is `'lan'` (and no explicit fallback is set), CouchKit fails loudly in three places:

1. **`couchkit-harness` fails the run (exit `10`).** CI catches the mismatch before you ever ship to Apple TV, reporting the widget type, its location in the layout, and both ways to fix it.
2. **The TV runtime displays a developer error on screen and logs to the console.** A high-contrast overlay names the blocked widgets and shows the exact `CouchKit.configure(...)` or `fallback` change needed.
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
- On motion or custom widgets that require `secureContext`, set an explicit fallback such as `fallback: 'flick'` (handled by that widget's implementation).
- Leaving `fallback` unset keeps loud failure enforcement active so you never ship a broken motion control by accident.

## Declaring requirements on custom widgets

Custom phone widgets registered with `CouchPhone.defineWidget` can participate in the same capability gate by passing `{ requires: ['secureContext'] }` as the third argument:

```js
CouchPhone.defineWidget('swing', (cfg, ctx) => {
  // Runs over HTTPS, or over HTTP when cfg.fallback is explicitly set
  // ...
}, { requires: ['secureContext'] });
```

On the TV layout side, include `requires: ['secureContext']` on the widget entry so `couchkit-harness` and the TV runtime enforce the requirement before a phone ever connects:

```ts
CouchKit.setPadLayout({
  center: {
    type: 'swing',
    id: 'bowl',
    requires: ['secureContext'],
    // Omit fallback to require 'relay' / 'localTls', or add fallback: 'flick' to allow LAN play
  },
});
```

You can also inspect capability state on the phone with `CouchPhone.isSecureContext()` and `CouchPhone.widgetRequirements(type)`.
