# Security & App Store Review

CouchKit is built for local living-room play on trusted home Wi-Fi: **1–16 players (4 phone seats by default)** joining an Apple TV with the phone or iPad in their pocket. For the technical sweet-spot and runtime capability matrix, see **[What is CouchKit → Is CouchKit right for your game?](/guide/#is-couchkit-right-for-your-game)**.

This page covers the LAN trust model, built-in payload bounds, and what to check before submitting to the tvOS App Store.

## Security & LAN trust model

**Trust boundary: trusted home Wi-Fi (LAN-only unless you enable the relay transport).**

By default (`transport: 'lan'`), `CouchPadServer` listens on your local network (`TCP :7742` for HTTP + WebSocket) with **no TLS and no authentication**. This is by design: there is no login, PIN, or pairing step, so joining is instant for guests on the couch. If your game needs motion or orientation sensors (`secureContext`), you can opt into a secure transport explicitly (`transport: 'relay'` or `transport: 'localTls'`) — see [Secure Transports](/guide/secure-transports). Design for three consequences:

1. **Treat all phone messages as untrusted input.** Any device that can reach the TV over the network can open `/ws`, say `hi`, take a free seat, and send `{ t: 'm', ... }` frames to `CouchKit.onPadMessage`. Always validate seat ownership, legal turn state, action whitelists, and numeric ranges on the TV side — never trust a phone payload to mutate chips, scores, or game state directly.
2. **Never interpolate untrusted text into `CouchKit.setPadHTML`.** `CouchKit.setPadLayout` escapes JSON safely (`<` → `\u003c`, `U+2028`/`U+2029`) and `couchkit-phone.js` renders all labels with `textContent` (zero `innerHTML` or `eval`). If you use the raw `setPadHTML` escape hatch, escape any player-supplied strings yourself.
3. **Seats are reserved for the phone that held them, not authenticated.** When a phone drops (a locked screen, a reload), its seat is kept for its reconnect token for 10 minutes and other phones are seated elsewhere. Only when no other seat is free can a newcomer take over a reservation, once it has been idle for 30 s (`CouchPadConfig.seatHoldSeconds`). The game is told when a seat changes hands (`padreplaced`), and `CouchKit.sendToPad(slot, payload, { occupant })` delivers private data only to the phone it was dealt to — see [Seat occupancy](/reference/js-api#seat-occupancy). A plain `sendToPad(slot, payload)` goes to whichever phone holds the seat. The token (16 random bytes in `CouchPhone`) is sent over cleartext WebSocket, so a device that captures it can claim that seat. Don't use CouchKit's LAN pad server for sensitive accounts, payments, or internet-exposed deployments.

### Built-in safety bounds

- HTTP request headers are capped at **16 KiB** (`16384` bytes), and unseated pending connections are capped at **32** by default (`4 × maxSeats` when higher) with a **10 s** timeout.
- WebSocket frames from phones must be masked with zero RSV bits (RFC 6455) and are capped at **64 KiB** with **128 KiB** per-connection receive buffers (framing violations or overflow disconnect the client).
- Profile fields are truncated (`name` 18 chars, `emoji` 8 chars, `color` 24 chars). `CouchPhone` normalizes `avatar` to a `data:image/` URL on the phone, and on the TV `photo` decodes as base64 through `ImageIO` capped at **512 px**.
- `CouchKit.loadText` on tvOS resolves strictly through the `scriptBundle` passed to `CouchGameViewController`, then `Bundle.main` (no filesystem path traversal).

## App Store submission checklist

When you're ready to submit a CouchKit tvOS app to the App Store:

- [ ] **Required `Info.plist` keys:** `NSLocalNetworkUsageDescription` (clear plain-English reason, e.g. *"Connects iPhones and iPads on your Wi-Fi as game controllers"*) and `NSAppTransportSecurity` → `NSAllowsLocalNetworking = true`.
- [ ] **Works without a phone (§2.4.3):** App Review requires Apple TV apps to work with the **Siri Remote**, unless an extended or MFi game controller requirement is configured and disclosed in App Store Connect metadata. CouchKit's default is to support the Siri Remote for both menu navigation and gameplay, and keep menus Siri-Remote-navigable even in controller-required games. Only pass `ignoreMicroGamepads: true` in `CouchKit.createLobby` for titles that require a full controller. See [Default Siri Remote support](/guide/controllers#default-siri-remote-support) and `CouchMicroNavTuning` in [Gamepads & Phone Controllers](/guide/controllers).
- [ ] **Bundled JS only (Guideline 2.5.2):** Ship your game script inside the signed tvOS app bundle — never fetch or execute remote JavaScript in production App Store builds (keep any dev live-reload module out of your release target).
- [ ] **Release archive & frame budget:** Verify `couchkit-harness` passes (`--budget-avg 12 --budget-max 45`) and test a **Release** build on physical Apple TV hardware before uploading to App Store Connect.
- [ ] **Review notes:** Briefly tell App Review that the app is LAN-only by default (starting a local HTTP/WebSocket server on the user's Wi-Fi for optional phone controllers, with no external server or account required) — or, if you enabled `transport: 'relay'`, disclose the relay host you configured.
