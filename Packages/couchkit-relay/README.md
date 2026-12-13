# `@couchkit/relay`

Cloudflare Worker + SQLite-backed Durable Object relay for [CouchKit](https://couchkit.github.io/) Apple TV and macOS games.

When guest Wi-Fi client isolation, college/hotel APs, or cellular connections prevent phones from reaching the Apple TV's local HTTP/WebSocket server on port `7742`, `@couchkit/relay` bridges phone browsers and the TV over outbound HTTPS/WSS—with zero runtime dependencies and zero persistent game or controller asset storage.

## How It Works

1. **Room allocation (`POST /room`)** — The TV host allocates an ephemeral room with an 80-bit random room code and a 256-bit `tvSecret`. Only the SHA-256 digest of `tvSecret` is stored inside the room's `RoomDurableObject`.
2. **Versioned TV handshake (`GET /r/<code>/tv`)** — The TV opens a hibernatable WebSocket and sends `{ t: "hello", role: "tv", proto, min, max, secret }`. The relay verifies `tvSecret` in constant time and negotiates a mutually supported protocol version before replying with `welcome` (or a structured `protocol_mismatch` error + close `4002`).
3. **On-demand asset proxy (`GET /r/<code>/pad`, `/r/<code>/couchkit-phone.js`)** — Phone HTML and `couchkit-phone.js` are fetched live over the attached TV WebSocket (`relay:asset`), checked against strict path and `Content-Type` allowlists and a 512 KiB size cap, and returned with `Cache-Control: no-store` and `X-Content-Type-Options: nosniff`. Nothing is cached or stored beyond the in-flight response.
4. **Opaque phone frame forwarding (`GET /r/<code>/ws`)** — Phone WebSocket frames (`hi`, `s`, `m`, `ping`, `bye`) and `occupant`-guarded TV `phone:send` frames are forwarded verbatim as opaque UTF-8 strings without relay inspection.
5. **Ephemeral cleanup** — Rooms expire via a Durable Object alarm (default 6-hour TTL or 5-minute idle grace once all sockets disconnect), closing any remaining sockets and calling `ctx.storage.deleteAll()`.

## Quick Deploy

Use [`Templates/RelayWorker`](../../Templates/RelayWorker) or create a thin Worker entry point:

```ts
export { default, RoomDurableObject } from "@couchkit/relay";
```

To customize limits or allowed origins:

```ts
import { createRelayHandler, RoomDurableObject } from "@couchkit/relay";

export { RoomDurableObject };
export default createRelayHandler({
  ttlSeconds: 21_600,
  maxPhonesPerRoom: 16,
  assetTimeoutMs: 5_000,
  allowedOrigins: [],
});
```

### Cloudflare Workers Free Plan

SQLite-backed Durable Objects (`new_sqlite_classes = ["RoomDurableObject"]`) are available on the Cloudflare Workers Free plan as well as Workers Paid. The Free plan enforces hard daily request, WebSocket, and SQLite quota limits rather than billing overages; upgrade to Workers Paid if you run sustained public sessions.

## Upgrading

When CouchKit bumps the relay wire protocol version, update your deployed Worker:

```bash
npm update @couchkit/relay && npx wrangler deploy
```

## Development

```bash
npm run typecheck
npm run build
npm test
```
