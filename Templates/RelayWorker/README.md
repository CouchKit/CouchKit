# CouchKit Relay Worker Template

Deploy your own [CouchKit](https://couchkit.github.io/) phone controller relay on Cloudflare Workers + Durable Objects in under a minute.

Use a relay when guest Wi-Fi client isolation, hotel/campus networks, or cellular data prevent player phones from reaching the Apple TV directly over LAN port `7742`. The relay proxies controller HTML/JS on demand from the connected TV and forwards WebSocket frames verbatim without caching or storing game state.

## Deploy

1. Copy this folder into a standalone directory and install dependencies:

   ```bash
   npm install
   ```

2. Authenticate Wrangler with your Cloudflare account (first time only):

   ```bash
   npx wrangler login
   ```

3. Deploy the Worker:

   ```bash
   npm run deploy
   ```

   Wrangler prints your relay URL (for example, `https://couchkit-relay.<your-subdomain>.workers.dev`). Pass that URL to your CouchKit app's relay configuration.

## Local Development & Typechecking

```bash
npm run typecheck
npm run dev
```

## Upgrading

If CouchKit reports a `protocol_mismatch` error after updating the SDK, pull the latest `@couchkit/relay` and redeploy:

```bash
npm update @couchkit/relay && npx wrangler deploy
```

## Custom Configuration

Need custom room TTLs, phone connection caps, or extra allowed WebSocket `Origin`s? Replace `src/index.ts` with `createRelayHandler`:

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

## Cloudflare Pricing Note

`RoomDurableObject` uses SQLite-backed Durable Objects (`new_sqlite_classes = ["RoomDurableObject"]`), which work on the **Cloudflare Workers Free plan**. The Free plan enforces hard daily request, WebSocket, and SQLite quota limits rather than charging surprise overage fees; upgrade to Workers Paid if you host high-volume public sessions.
