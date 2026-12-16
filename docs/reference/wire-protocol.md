# Wire Protocol

`CouchPadServer` serves **HTTP + WebSocket (RFC 6455)** over TCP from one seat table of `CouchPadConfig.maxSeats` slots (default `4`, clamped to `1...16`), for browser pads that join by QR code.

Every message is a JSON object with a string field `t`. This page describes what `CouchPadServer.swift` accepts and emits.

## Seats and slot numbering

| Context | Numbering |
|---|---|
| Server seat, `onPadMessage` slot, `sendToPad` slot, `getPadProfile` slot | **0-based** (`0` to `maxSeats - 1`; 0–3 by default) |
| `{ t:'ok', slot }` on the wire, `CouchPhone` `onSeat` | **1-based** (`1` to `maxSeats`; 1–4 by default) |
| tvOS `Gamepad.index` for a phone | 0-based server seat |
| tvOS `Gamepad.index` for an extended gamepad | `maxSeats + n` (stable; `4 + n` by default) |

- **Hardware first.** The game controller layer reports how many extended gamepads are connected (`setExtendedPadCount`). Phones are seated starting at that index, wrapping around. The server answers `full` when `active phones + hardware pads ≥ maxSeats`.
- **Eviction.** A seat is emptied when no `s`, `m`, `ping`, or `hi` arrives for **5 s**. Eviction is checked lazily when the server polls pads, sends, or assigns a seat.

### Seat reservation

A phone is seated by its `hi`, never by the WebSocket upgrade alone. The token in `hi` (`tok`) identifies it.

- **A dropped phone's seat stays reserved for its token** for **10 minutes** after the drop (close, `bye`, or eviction). The same token gets the same seat back. A phone with a different token, or with no token, is seated on a seat that nobody is holding.
- **Reserved seats count as taken.** When no unheld seat is left, a newcomer gets `full` until some reservation has been idle for `CouchPadConfig.seatHoldSeconds` (default **30 s**). Then the longest-idle reservation is released and the newcomer is seated. The phone that lost its reservation is a newcomer if it returns.
- **A phone that sends no token reserves nothing.** Its seat is free for anyone the moment it drops.

### Occupants

Each seat tenure has an **occupant id**: a positive integer that is never reused within a server run. A phone resuming its reserved seat keeps its id. Any other phone on that seat gets a new one. The game sees the id in `padconnect` / `paddisconnect` / `padreplaced` events and as the fourth argument of `onPadMessage`, and can make `sendToPad` deliver only to a specific occupant. The id never goes on the wire. See [Seat occupancy](/reference/js-api#seat-occupancy).

## HTTP

The server listens on `CouchPadConfig.httpPort` (default **7742**). If that port can't be bound, it falls back to an ephemeral port. It caps unseated pending connections at **32** by default (`4 × maxSeats` when higher, each timed out after **10 s**), reads the request headers up to **16 KiB** (`16384` bytes), and routes `GET` requests by path:

| Path | Response |
|---|---|
| `/`, `/pad`, `/pad?…`, `/?…` | `200` `text/html; charset=utf-8`: the current pad page (default pad, `setPadLayout` page, or `setPadHTML`) |
| `/couchkit-phone.js`, `/couchkit-phone.js?…` | `200` `application/javascript; charset=utf-8`: the phone SDK |
| anything else | `404` `text/plain` |

`200` responses carry `Cache-Control: no-store`. Every response is `Connection: close`.

**Join URL:** `http://<ipv4>:<port>/pad`. The address prefers `en0`/`en1`, skips loopback and `169.254.x.x`, and is cached for 5 s. `CouchKit.padUrl()` returns it, or `''` before the listener is ready.

## WebSocket

Any request with `Upgrade: websocket` and `Sec-WebSocket-Key` is upgraded, whatever its path. The SDK uses `/ws`.

```http
HTTP/1.1 101 Switching Protocols
Upgrade: websocket
Connection: Upgrade
Sec-WebSocket-Accept: <base64(SHA1(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"))>
```

The upgrade does not seat the connection and sends nothing. The phone must say `hi`; until then its `s` and `m` frames are dropped (`ping` is still answered).

**Framing**

| Opcode | Handling |
|---|---|
| `0x1` text | Parsed as one JSON message. Empty payloads are ignored. |
| `0x8` close | Seat emptied (it stays reserved for the token), connection cancelled |
| `0x9` ping | Answered with `0xA` pong (same payload) |
| other | Ignored |

- Client frames must be masked (RFC 6455); unmasked frames or non-zero RSV bits close the connection. Server frames are unmasked, use FIN, and use a 7-, 16-, or 64-bit length depending on payload size.
- **Max payload of a frame from a phone: 64 KiB.** Max buffered unread bytes: 128 KiB. Exceeding either closes the connection. Frames to phones are not capped by the server.
- Fragmented messages are not reassembled. Send each message as one frame.

## Messages: phone → TV

### `hi`: hello / seat claim

```json
{ "t": "hi", "n": "Ada", "tok": "9f2c4e0b7a1d4c3e8b6a5f0e1d2c3b4a" }
```

| Field | Type | Description |
|---|---|---|
| `n` | string | Display name (default `"Phone"`). Shown as `Gamepad.id` `"Phone (<n>)"`. |
| `tok` | string? | Seat token. `CouchPhone` uses 32 hex chars, and the SDK accepts stored tokens matching `[0-9a-zA-Z_-]{8,64}`. |

The reply is `ok` with the seat, or `full` (after which the server sends a WebSocket close frame and closes the connection).

**How the seat is chosen:**

1. **The token holds a seat.** The connection gets that seat and the same occupant id. If an older connection is still attached to it (a socket the phone abandoned), that connection is cancelled.
2. **Anything else** (new token, no token). The first seat nobody is holding, by the rules in [Seat reservation](#seat-reservation). This starts a new occupant.
3. **Repeat `hi` on a seated connection.** Same or no token: the name is refreshed and the seat kept. A first token on a connection that was seated without one is bound to its current seat, unless that token already holds another seat. Any other token change is a new claim: the connection gives up its seat and step 1 or 2 applies.

`CouchPhone.connect` waits 150 ms after an `ok` before it fires `onSeat` and pushes the profile, so repeated replies are announced once.

### `s`: gamepad state

```json
{ "t": "s", "mx": -0.42, "my": 0, "rx": 0, "ry": 0, "b": 4097, "n": "Ada", "c": 18342.6 }
```

| Field | Type | Description |
|---|---|---|
| `mx`, `my` | number | Left stick → `axes[0]`, `axes[1]`. Clamped to −1…1. Missing means `0`. |
| `rx`, `ry` | number | Right stick → `axes[2]`, `axes[3]` |
| `b` | integer | Button bitmask. Bit `i` → `buttons[i]` for `i` in 0–16. |
| `n` | string | Updates the display name. Omitting `n` on an `s` frame resets the display name to `"Phone"`. |
| `c` | number | Optional. The phone's clock when it sent the frame, in ms (`performance.now()`). The TV uses it only for arrival jitter in `CouchKit.padStats()`; the two clocks don't need to agree. |

There is no reply. An `s` frame from an unseated connection is dropped.

A press that starts and ends between two frames is not lost. The server latches each button's rising edge until a frame reads the seat, so that frame sees the button down once.

`CouchPhone.mount` sends `s` when its merged state changes, at most every 16 ms, and immediately on button presses and releases.

### `m`: custom message

```json
{ "t": "m", "a": "raise", "amt": 120, "tok": "9f2c…" }
```

Any keys are allowed. The server refreshes the seat's liveness and passes the **raw frame text**, with the sender's occupant id, to its host on the main queue. In the game, that becomes a `padmessage` event and `CouchKit.onPadMessage(slot, data, raw, occupant)`. Frames from unseated connections are dropped.

### `couchkit:profile`: profile push (an `m` message)

```json
{
  "t": "m",
  "type": "couchkit:profile",
  "name": "Ada",
  "emoji": "🦊",
  "color": "#5ce1ff",
  "photo": "data:image/jpeg;base64,/9j/4AAQ…",
  "tok": "9f2c…"
}
```

The shim normalizes it into `CouchPadProfile`: `name` ≤ 18, `emoji` ≤ 8, `color` ≤ 24 chars. A missing field keeps the previous value. `photo: null` clears the photo. The avatar is decoded into `avatarImage`, then `onPadProfile` listeners fire. Keep the whole frame under 64 KiB; `CouchPhone.compressAvatar` targets 48 KB.

### `ping`

```json
{ "t": "ping", "q": 42, "c": 18342.6, "r": 23.4 }
```

Refreshes seat liveness and replies with a `pong`, seated or not. `CouchPhone` pings every 1.5 s. All fields are optional:

| Field | Description |
|---|---|
| `q` | Sequence number, echoed in the `pong` |
| `c` | Sender clock in ms, echoed in the `pong`. The sender subtracts it from the time the `pong` arrives to get the round trip. |
| `r` | The sender's last round trip in ms. The TV keeps it for `CouchKit.padStats()`. |

### `bye`

```json
{ "t": "bye" }
```

Empties the seat immediately and closes the connection. Sent by `conn.close()`. The seat stays reserved for the token like after any other drop.

## Messages: TV → phone

| Message | When |
|---|---|
| `{"t":"ok","slot":N}` | After each accepted `hi` |
| `{"t":"full"}` | A `hi` found no seat; the server then sends a close frame and closes the connection |
| `{"t":"m","d":<payload>}` | `CouchKit.sendToPad(slot, payload, opts?)` |
| `{"t":"h","ms":N}` | `CouchKit.haptic(kindOrMs, slot?)` (targeted seat or broadcast) |
| `{"t":"pong","q":N,"c":T}` | Reply to `ping`; `q` and `c` are echoed when the ping had them |

`d` is spliced in verbatim from the game's JSON text. `CouchPhone` clamps `h.ms` to 1–120 (default 15), triggers `navigator.vibrate` where supported (e.g. Android Chrome over LAN HTTP), and otherwise falls back to a Web Audio micro-thud plus a 110 ms `.cpu-haptic-flash` accent ring unless `hapticOnPulse: false`.

### `couchLayout`

A `sendToPad` payload understood by `CouchPhone.mount`:

```json
{ "t": "m", "d": { "couchLayout": "buzz" } }
{ "t": "m", "d": { "couchLayout": { "name": "bonus", "orientation": "portrait", "widgets": [ { "type": "buzzer" } ] } } }
```

A string selects `spec.phases[name]`. Unknown names are ignored with a console warning. An object is an inline layout.

### `couchPatch`

```json
{ "t": "m", "d": { "couchPatch": { "hand": { "cards": ["AS", "KH"] }, "status": "Your turn", "title": "Hand 12" } } }
```

Keys are widget ids. Object values are passed to that widget's `patch`, and scalar values become `{ "value": … }`. `title` sets the top-bar title unless a widget is named `title`. When `d` holds both keys, `couchLayout` is applied first. See [Live updates](/guide/controllers#live-updates-couchlayout-couchpatch) for the patch keys of each widget.

## Session timeline

```
phone                                   TV
  │ GET /pad ─────────────────────────► │  pad HTML
  │ GET /couchkit-phone.js ───────────► │  SDK
  │ Upgrade: websocket (/ws) ─────────► │  101, no seat yet
  │ {"t":"hi","n":"Ada","tok":"9f2c…"} ►│  token holds seat 1 → resume it (padconnect)
  │ ◄──────────────────── {"t":"ok","slot":1}
  │ {"t":"m","type":"couchkit:profile",…} ► onPadProfile(0, …)
  │ {"t":"s","mx":…,"b":…} ───────────► │  navigator.getGamepads()[…]
  │ {"t":"ping"} every 1.5 s ─────────► │
  │ ◄──────────────────── {"t":"pong"}
  │ ◄──────────────── {"t":"m","d":{"couchLayout":"buzz"}}
  │ {"t":"m","a":"buzz","tok":"…"} ───► │  onPadMessage(0, { a:'buzz', … })
  │ ◄──────────────────── {"t":"h","ms":16}
  │ {"t":"bye"} ──────────────────────► │  seat emptied, kept for the token (paddisconnect)
```
