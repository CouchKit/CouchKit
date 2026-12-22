# Security Policy

## Supported Versions

CouchKit is currently in `0.x` pre-1.0 development. Security fixes are applied to `main` and shipped in the next release tag.

| Version | Supported |
| --- | --- |
| `main` / latest `0.x` | Yes |
| Older `0.x` tags | No |

## Trust Model & Threat Boundaries

CouchKit is designed for **local living-room play on trusted home Wi-Fi** (1–16 players; 4 phone seats by default) and is **LAN-only unless you enable the relay transport** (`CouchKit.configure({ transport: 'relay', relay: { url: 'https://relay.example.com' } })`). It is **not** designed for untrusted networks, internet-facing deployments, accounts, or payments.

### LAN Pad Server (`CouchPadServer`, TCP port `:7742`)

- **Network exposure:** `CouchPadServer` binds TCP port `7742` across local network interfaces (falling back to an ephemeral port if `7742` is unavailable) with **no TLS and no authentication**. Instant zero-install QR join is a deliberate product trade-off on a trusted home LAN.
- **Untrusted phone input:** Any device on the same LAN that can reach the TV can open `/ws`, send `hi`, take a free seat, and send custom `{ t: "m", ... }` payloads to `CouchKit.onPadMessage`. Games must validate seat ownership, legal turn state, action allowlists, and numeric bounds on the TV side rather than trusting client payloads.
- **Allowlisted HTTP routes only:** `CouchPadServer` serves only `/`, `/pad` (with optional query string), and `/couchkit-phone.js`; all other paths return `404`. It never serves files from the filesystem. On tvOS, `CouchKit.loadText` resolves strictly inside `Bundle.main`, and `CouchKit3D`'s default asset resolver rejects absolute paths and `..` traversal segments.

### Bounded Payload & Resource Limits

`CouchPadServer`, `CouchCanvasEngine`, and `couchkit-phone.js` enforce hard caps on untrusted LAN traffic:

- **HTTP request read cap:** `16 KiB` (`16384` bytes) per request (`Connection: close`, `Cache-Control: no-store`).
- **Pending-connection cap:** At most `32` concurrent unseated connections by default (`4 × maxSeats` when higher, up to `64`), each timed out after `10 s`.
- **WebSocket frame & buffer caps:** `64 KiB` (`65536` bytes) per incoming WebSocket frame and `128 KiB` (`131072` bytes) per-connection receive buffer; client frames must be masked with zero RSV bits (RFC 6455). Violating any framing rule or cap disconnects the client immediately.
- **Seat eviction & reservations:** Silent seats are evicted after `5 s`. Dropped seats are reserved for their reconnect token for `10 minutes` (`600 s`), with a `30 s` default idle hold (`CouchPadConfig.seatHoldSeconds`) before a newcomer can claim a reserved seat when all seats are occupied.
- **Player profile & avatar bounds:** `name` is trimmed to `18` characters, `emoji` to `8`, and `color` to `24` (enforced on both phone and TV). Phone avatars are compressed to `<= 48 KiB` data URLs, and TV-side `ImageIO` decoding caps decoded dimensions at `512 px` on the longest side.

### Zero `innerHTML` / `eval` Sinks in the Phone SDK

- `CouchKit.setPadLayout` serializes layout JSON with `<` escaped as `\u003c` and `U+2028`/`U+2029` escaped before embedding into the served HTML document.
- `Sources/CouchKit/Resources/couchkit-phone.js` renders all labels and dynamic text via `textContent` — there are **zero `innerHTML` or `eval` sinks** in `Sources/`.
- If a game opts into the raw `CouchKit.setPadHTML` escape hatch, the game author is responsible for escaping any player-supplied text before interpolating it into HTML.

### Occupant Isolation & Session Tokens

- Every seat tenure receives a monotonically increasing **occupant ID** that is never reused within a server run and never transmitted on the wire.
- Games sending private per-player state (hole cards, tile racks, secret roles) **must** pass `{ occupant }` to `CouchKit.sendToPad(slot, payload, { occupant })` and listen for `padreplaced` / `paddisconnect` so a newly joined phone on the same seat never receives the previous player's private state.
- Phone reconnect tokens (`16` random bytes hex) are stored in browser storage and sent in cleartext over local WebSocket (`hi.tok`). Any attacker able to sniff or inject traffic on the LAN can capture a token and reclaim that seat; do not expose port `:7742` outside a trusted home network.

## Reporting a Vulnerability

Please do **not** open a public GitHub issue for suspected security vulnerabilities.

Report vulnerabilities privately using **GitHub Security Advisories**:

- https://github.com/CouchKit/CouchKit/security/advisories/new

Include as much of the following as you can:

- Affected component (`CouchPadServer`, `couchkit-phone.js`, `couchkit-shim.js`, `CouchKitTypeScript`, `CouchKitTypeScriptPlugin`, `CouchKit3D`, etc.)
- Minimal reproduction steps or proof-of-concept payload
- Impact assessment and suggested remediation, if known

You can expect an acknowledgement within **5 business days** and a coordinated disclosure timeline once a fix is verified.
