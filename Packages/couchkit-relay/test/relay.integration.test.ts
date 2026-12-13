import {
  env as rawEnv,
  evictDurableObject,
  runDurableObjectAlarm,
  runInDurableObject,
  SELF,
} from "cloudflare:test";
import { describe, expect, it } from "vitest";
import {
  type CreateRoomResponse,
  createRelayHandler,
  DEFAULT_MAX_ASSET_BYTES,
  DEFAULT_MAX_MESSAGE_BYTES,
  type HealthzResponse,
  MAX_PROTOCOL_VERSION,
  MIN_PROTOCOL_VERSION,
  RELAY_CLOSE_CODES,
  type RelayAssetRequestMessage,
  type RelayEnv,
  type RelayErrorMessage,
  type RelayPhoneCloseMessage,
  type RelayPhoneDataMessage,
  type RelayPhoneOpenMessage,
  type RelayToTvMessage,
  type RelayWelcomeMessage,
  ROOM_CODE_REGEX,
  type RoomMeta,
  sha256Hex,
} from "../src/index.js";

const env = rawEnv as unknown as RelayEnv;
const BASE_URL = "https://relay.couchkit.test";

interface CloseInfo {
  code: number;
  reason: string;
}

class TestWsClient {
  public readonly ws: WebSocket;
  private readonly queue: string[] = [];
  private readonly waiters: Array<(msg: string) => void> = [];
  private closed: CloseInfo | null = null;
  private readonly closeWaiters: Array<(info: CloseInfo) => void> = [];

  constructor(ws: WebSocket) {
    this.ws = ws;
    ws.addEventListener("message", (ev: MessageEvent) => {
      const data =
        typeof ev.data === "string"
          ? ev.data
          : new TextDecoder().decode(ev.data as ArrayBuffer);
      const waiter = this.waiters.shift();
      if (waiter) {
        waiter(data);
      } else {
        this.queue.push(data);
      }
    });
    ws.addEventListener("close", (ev: CloseEvent) => {
      const info: CloseInfo = { code: ev.code, reason: ev.reason };
      this.closed = info;
      while (this.closeWaiters.length > 0) {
        this.closeWaiters.shift()?.(info);
      }
    });
    ws.accept();
  }

  public sendRaw(payload: string | ArrayBuffer): void {
    this.ws.send(payload);
  }

  public sendJson(payload: unknown): void {
    this.ws.send(JSON.stringify(payload));
  }

  public nextRaw(timeoutMs: number = 3_000): Promise<string> {
    const queued = this.queue.shift();
    if (queued !== undefined) {
      return Promise.resolve(queued);
    }
    return new Promise<string>((resolve, reject) => {
      const timer = setTimeout(() => {
        const idx = this.waiters.indexOf(onMsg);
        if (idx !== -1) this.waiters.splice(idx, 1);
        reject(
          new Error(
            `Timed out waiting for WebSocket message (closed=${JSON.stringify(this.closed)})`,
          ),
        );
      }, timeoutMs);

      const onMsg = (msg: string): void => {
        clearTimeout(timer);
        resolve(msg);
      };
      this.waiters.push(onMsg);
    });
  }

  public async nextJson<T = RelayToTvMessage>(
    timeoutMs: number = 3_000,
  ): Promise<T> {
    const raw = await this.nextRaw(timeoutMs);
    return JSON.parse(raw) as T;
  }

  public waitForClose(timeoutMs: number = 3_000): Promise<CloseInfo> {
    if (this.closed) {
      return Promise.resolve(this.closed);
    }
    return new Promise<CloseInfo>((resolve, reject) => {
      const timer = setTimeout(() => {
        const idx = this.closeWaiters.indexOf(onClose);
        if (idx !== -1) this.closeWaiters.splice(idx, 1);
        reject(new Error("Timed out waiting for WebSocket close."));
      }, timeoutMs);

      const onClose = (info: CloseInfo): void => {
        clearTimeout(timer);
        resolve(info);
      };
      this.closeWaiters.push(onClose);
    });
  }

  public get bufferedCount(): number {
    return this.queue.length;
  }

  public close(code: number = 1000, reason: string = ""): void {
    try {
      this.ws.close(code, reason);
    } catch {
      // Already closed.
    }
  }
}

async function createRoom(
  fetcher: { fetch(input: RequestInfo | URL, init?: RequestInit): Promise<Response> } = SELF,
  ip?: string,
): Promise<CreateRoomResponse> {
  const headers: Record<string, string> = {};
  if (ip) headers["CF-Connecting-IP"] = ip;
  const res = await fetcher.fetch(`${BASE_URL}/room`, {
    method: "POST",
    headers,
  });
  expect(res.status).toBe(200);
  return (await res.json()) as CreateRoomResponse;
}

async function upgradeWs(
  path: string,
  headers: Record<string, string> = {},
  fetcher: { fetch(input: RequestInfo | URL, init?: RequestInit): Promise<Response> } = SELF,
): Promise<{ res: Response; client: TestWsClient }> {
  const res = await fetcher.fetch(`${BASE_URL}${path}`, {
    headers: {
      Upgrade: "websocket",
      ...headers,
    },
  });
  expect(res.status).toBe(101);
  expect(res.webSocket).not.toBeNull();
  return { res, client: new TestWsClient(res.webSocket!) };
}

async function connectAuthedTv(
  roomInfo: CreateRoomResponse,
  fetcher: { fetch(input: RequestInfo | URL, init?: RequestInit): Promise<Response> } = SELF,
): Promise<{ tv: TestWsClient; welcome: RelayWelcomeMessage }> {
  const { client: tv } = await upgradeWs(roomInfo.tvWsPath, {}, fetcher);
  tv.sendJson({
    t: "hello",
    role: "tv",
    proto: MIN_PROTOCOL_VERSION,
    min: MIN_PROTOCOL_VERSION,
    max: MAX_PROTOCOL_VERSION,
    secret: roomInfo.tvSecret,
  });
  const welcome = await tv.nextJson<RelayWelcomeMessage>();
  expect(welcome.t).toBe("welcome");
  return { tv, welcome };
}

describe("@couchkit/relay workerd integration", () => {
  it("serves GET /healthz and returns 404 on unknown routes", async () => {
    const res = await SELF.fetch(`${BASE_URL}/healthz`);
    expect(res.status).toBe(200);
    expect(res.headers.get("Cache-Control")).toBe("no-store");
    const body = (await res.json()) as HealthzResponse;
    expect(body).toEqual({
      ok: true,
      proto: {
        min: MIN_PROTOCOL_VERSION,
        max: MAX_PROTOCOL_VERSION,
      },
    });

    const unknown = await SELF.fetch(`${BASE_URL}/unknown-route`);
    expect(unknown.status).toBe(404);

    const badRoomCode = await SELF.fetch(`${BASE_URL}/r/bad_code/pad`);
    expect(badRoomCode.status).toBe(404);
  });

  it("allocates a room, stores only the SHA-256 secret hash, and completes TV hello -> welcome", async () => {
    const roomInfo = await createRoom();
    expect(roomInfo.room).toMatch(ROOM_CODE_REGEX);
    expect(roomInfo.tvWsPath).toBe(`/r/${roomInfo.room}/tv`);
    expect(roomInfo.phoneWsPath).toBe(`/r/${roomInfo.room}/ws`);
    expect(roomInfo.joinPath).toBe(`/r/${roomInfo.room}/pad`);
    expect(roomInfo.proto).toEqual({ min: 1, max: 1 });
    expect(roomInfo.ttlSeconds).toBe(21_600);

    // Verify DO storage stores only SHA-256 digest, never raw tvSecret.
    const stub = env.ROOM.get(env.ROOM.idFromName(roomInfo.room));
    const expectedHash = await sha256Hex(roomInfo.tvSecret);
    const storedMeta = await runInDurableObject(stub, async (_instance, state) => {
      const all = await state.storage.list();
      const serialized = JSON.stringify([...all.entries()]);
      expect(serialized).not.toContain(roomInfo.tvSecret);
      return state.storage.get<RoomMeta>("meta");
    });
    expect(storedMeta?.tvSecretHash).toBe(expectedHash);

    const { tv, welcome } = await connectAuthedTv(roomInfo);
    expect(welcome).toEqual({
      t: "welcome",
      proto: 1,
      room: roomInfo.room,
      joinUrl: `${BASE_URL}/r/${roomInfo.room}/pad`,
      min: 1,
      max: 1,
    });
    tv.close();
  });

  it("rejects bad TV secret with auth_failed and close code 4001", async () => {
    const roomInfo = await createRoom();
    const { client: tv } = await upgradeWs(roomInfo.tvWsPath);

    tv.sendJson({
      t: "hello",
      role: "tv",
      proto: 1,
      secret: "wrong-secret-value-0000000000000000000000000",
    });

    const err = await tv.nextJson<RelayErrorMessage>();
    expect(err).toMatchObject({
      t: "error",
      code: "auth_failed",
    });

    const close = await tv.waitForClose();
    expect(close.code).toBe(RELAY_CLOSE_CODES.AUTH_FAILED); // 4001
  });

  it("rejects protocol version mismatch (proto: 99) with structured protocol_mismatch error and close 4002", async () => {
    const roomInfo = await createRoom();
    const { client: tv } = await upgradeWs(roomInfo.tvWsPath);

    tv.sendJson({
      t: "hello",
      role: "tv",
      proto: 99,
      min: 99,
      max: 99,
      secret: roomInfo.tvSecret,
    });

    const err = await tv.nextJson<RelayErrorMessage>();
    expect(err.t).toBe("error");
    expect(err.code).toBe("protocol_mismatch");
    expect(err.min).toBe(MIN_PROTOCOL_VERSION);
    expect(err.max).toBe(MAX_PROTOCOL_VERSION);
    expect(err.message).toContain("update your relay");
    expect(err.message).toContain(
      "npm update @couchkit/relay && wrangler deploy",
    );

    const close = await tv.waitForClose();
    expect(close.code).toBe(RELAY_CLOSE_CODES.PROTOCOL_MISMATCH); // 4002
  });

  it("proxies on-demand assets (/pad, /, /couchkit-phone.js) from TV without caching", async () => {
    const roomInfo = await createRoom();

    // Before TV connects -> 503 TV-offline
    const offlinePad = await SELF.fetch(`${BASE_URL}${roomInfo.joinPath}`);
    expect(offlinePad.status).toBe(503);
    expect(offlinePad.headers.get("Cache-Control")).toBe("no-store");

    const { tv } = await connectAuthedTv(roomInfo);

    // 1. Valid /pad HTML proxy
    const padHtml =
      "<!doctype html><html><head><title>CouchKit Pad</title></head><body>Ready</body></html>";
    const padPromise = SELF.fetch(`${BASE_URL}${roomInfo.joinPath}`);
    const padReq = await tv.nextJson<RelayAssetRequestMessage>();
    expect(padReq).toMatchObject({
      t: "relay:asset",
      path: "/pad",
    });
    tv.sendJson({
      t: "relay:asset",
      id: padReq.id,
      status: 200,
      contentType: "text/html; charset=utf-8",
      body: padHtml,
    });

    const padRes = await padPromise;
    expect(padRes.status).toBe(200);
    expect(padRes.headers.get("Content-Type")).toBe("text/html; charset=utf-8");
    expect(padRes.headers.get("Cache-Control")).toBe("no-store");
    expect(padRes.headers.get("X-Content-Type-Options")).toBe("nosniff");
    expect(await padRes.text()).toBe(padHtml);

    // 2. Valid /couchkit-phone.js (~105 KiB > 64 KiB message cap, <= 512 KiB asset cap)
    const sdkJs = `/* couchkit-phone.js */\nwindow.CouchPhone = {};\n${"// pad\n".repeat(15_000)}`;
    expect(sdkJs.length).toBeGreaterThan(DEFAULT_MAX_MESSAGE_BYTES);
    expect(sdkJs.length).toBeLessThan(DEFAULT_MAX_ASSET_BYTES);

    const sdkPromise = SELF.fetch(
      `${BASE_URL}/r/${roomInfo.room}/couchkit-phone.js`,
    );
    const sdkReq = await tv.nextJson<RelayAssetRequestMessage>();
    expect(sdkReq).toMatchObject({
      t: "relay:asset",
      path: "/couchkit-phone.js",
    });
    tv.sendJson({
      t: "relay:asset",
      id: sdkReq.id,
      status: 200,
      contentType: "application/javascript; charset=utf-8",
      body: sdkJs,
    });

    const sdkRes = await sdkPromise;
    expect(sdkRes.status).toBe(200);
    expect(sdkRes.headers.get("Content-Type")).toBe(
      "application/javascript; charset=utf-8",
    );
    expect(sdkRes.headers.get("Cache-Control")).toBe("no-store");
    expect(await sdkRes.text()).toBe(sdkJs);

    // 3. Root /r/<code> and /r/<code>/ map to "/"
    for (const suffix of ["", "/"]) {
      const rootPromise = SELF.fetch(`${BASE_URL}/r/${roomInfo.room}${suffix}`);
      const rootReq = await tv.nextJson<RelayAssetRequestMessage>();
      expect(rootReq.path).toBe("/");
      tv.sendJson({
        t: "relay:asset",
        id: rootReq.id,
        status: 200,
        contentType: "text/html",
        body: padHtml,
      });
      const rootRes = await rootPromise;
      expect(rootRes.status).toBe(200);
      expect(await rootRes.text()).toBe(padHtml);
    }

    // Confirm zero asset content is cached or persisted in DO storage.
    const stub = env.ROOM.get(env.ROOM.idFromName(roomInfo.room));
    await runInDurableObject(stub, async (_instance, state) => {
      const keys = [...(await state.storage.list()).keys()];
      expect(keys).toEqual(["meta"]);
    });

    tv.close();
  });

  it("rejects oversized assets (502), disallowed Content-Types (502), and path traversal (400/404)", async () => {
    const roomInfo = await createRoom();
    const { tv } = await connectAuthedTv(roomInfo);

    // 1. Oversized asset (> 512 KiB) -> 502 Bad Gateway
    const oversizedPromise = SELF.fetch(`${BASE_URL}${roomInfo.joinPath}`);
    const oversizedReq = await tv.nextJson<RelayAssetRequestMessage>();
    tv.sendJson({
      t: "relay:asset",
      id: oversizedReq.id,
      status: 200,
      contentType: "text/html; charset=utf-8",
      body: "x".repeat(DEFAULT_MAX_ASSET_BYTES + 1),
    });
    const oversizedRes = await oversizedPromise;
    expect(oversizedRes.status).toBe(502);

    // 2. Disallowed Content-Type -> 502 Bad Gateway
    const badCtPromise = SELF.fetch(`${BASE_URL}${roomInfo.joinPath}`);
    const badCtReq = await tv.nextJson<RelayAssetRequestMessage>();
    tv.sendJson({
      t: "relay:asset",
      id: badCtReq.id,
      status: 200,
      contentType: "application/octet-stream",
      body: "binary-payload",
    });
    const badCtRes = await badCtPromise;
    expect(badCtRes.status).toBe(502);

    // 3. Path traversal, percent-encoded slashes, double slashes, query strings & unallowed paths -> 400 / 404 (never reaches TV WS)
    for (const badTarget of [
      `${BASE_URL}/r/${roomInfo.room}/../pad`,
      `${BASE_URL}/r/${roomInfo.room}/../../etc/passwd`,
      `${BASE_URL}/r/${roomInfo.room}/%2fpad`,
      `${BASE_URL}/r/${roomInfo.room}/pad%2f..%2fsecret`,
      `${BASE_URL}/r/${roomInfo.room}//pad`,
      `${BASE_URL}/r/${roomInfo.room}/pad?x=1`,
    ]) {
      const r = await SELF.fetch(badTarget);
      expect([400, 404]).toContain(r.status);
    }
    // Simulate `curl --path-as-is` raw un-normalized `request.url` reaching the Worker fetch handler directly
    const asIsHandler = createRelayHandler();
    const rawAsIsRes = await asIsHandler.fetch(
      {
        url: `${BASE_URL}/r/${roomInfo.room}/foo/../pad`,
        method: "GET",
        headers: new Headers(),
      } as unknown as Request,
      env,
    );
    expect(rawAsIsRes.status).toBe(400);
    const disallowedPathRes = await SELF.fetch(
      `${BASE_URL}/r/${roomInfo.room}/secret.json`,
    );
    expect(disallowedPathRes.status).toBe(404);
    expect(tv.bufferedCount).toBe(0);

    tv.close();
  });

  it("returns 504 Gateway Timeout when TV fails to answer relay:asset within timeout", async () => {
    const fastTimeoutHandler = createRelayHandler({ assetTimeoutMs: 120 });
    const fetcher = {
      fetch: (input: RequestInfo | URL, init?: RequestInit): Promise<Response> =>
        fastTimeoutHandler.fetch(new Request(input, init), env),
    };

    const roomInfo = await createRoom(fetcher);
    const { tv } = await connectAuthedTv(roomInfo, fetcher);

    const resPromise = fetcher.fetch(`${BASE_URL}${roomInfo.joinPath}`);
    const assetReq = await tv.nextJson<RelayAssetRequestMessage>();
    expect(assetReq.t).toBe("relay:asset");
    // Intentionally do not respond from TV.
    const res = await resPromise;
    expect(res.status).toBe(504);

    tv.close();
  });

  it("forwards phone <-> TV frames verbatim (preserving occupant-guarded private payloads), survives DO hibernation, and supports TV phone:close", async () => {
    const roomInfo = await createRoom();
    const { tv } = await connectAuthedTv(roomInfo);

    // Connect Phone 1 (same-origin browser)
    const { client: phone1 } = await upgradeWs(roomInfo.phoneWsPath, {
      Origin: BASE_URL,
    });
    const open1 = await tv.nextJson<RelayPhoneOpenMessage>();
    expect(open1.t).toBe("phone:open");
    expect(open1.id).toMatch(/^p_[0-9a-f]{32}$/);

    // Connect Phone 2
    const { client: phone2 } = await upgradeWs(roomInfo.phoneWsPath, {
      Origin: BASE_URL,
    });
    const open2 = await tv.nextJson<RelayPhoneOpenMessage>();
    expect(open2.t).toBe("phone:open");
    expect(open2.id).not.toBe(open1.id);

    // Phone 1 sends CouchKit wire frames (`hi`, `s`, `m`, `ping`)
    const phoneFrames = [
      JSON.stringify({ t: "hi", n: "Alice", tok: "tok_alice_001" }),
      JSON.stringify({ t: "s", mx: 0.75, my: -0.5, b: 5 }),
      JSON.stringify({ t: "m", action: "raise", amount: 250, tok: "tok_alice_001" }),
      JSON.stringify({ t: "ping" }),
    ];

    for (const rawFrame of phoneFrames) {
      phone1.sendRaw(rawFrame);
      const forwarded = await tv.nextJson<RelayPhoneDataMessage>();
      expect(forwarded).toEqual({
        t: "phone:data",
        id: open1.id,
        msg: rawFrame,
      });
    }

    // TV sends private occupant-guarded poker hand ONLY to Phone 1
    const secretHandForPhone1 = JSON.stringify({
      t: "m",
      d: {
        type: "poker:hand",
        occupant: 1,
        cards: ["As", "Ks"],
      },
    });
    tv.sendJson({
      t: "phone:send",
      id: open1.id,
      msg: secretHandForPhone1,
    });

    expect(await phone1.nextRaw()).toBe(secretHandForPhone1);
    expect(phone2.bufferedCount).toBe(0);

    // Evict Durable Object with WebSocket hibernation to verify serialized attachments survive!
    const stub = env.ROOM.get(env.ROOM.idFromName(roomInfo.room));
    await evictDurableObject(stub, { webSockets: "hibernate" });

    // Post-hibernation Phone 2 -> TV and TV -> Phone 2 still work seamlessly
    const postHibernateMsg = JSON.stringify({
      t: "hi",
      n: "Bob",
      tok: "tok_bob_002",
    });
    phone2.sendRaw(postHibernateMsg);
    const fromBob = await tv.nextJson<RelayPhoneDataMessage>();
    expect(fromBob).toEqual({
      t: "phone:data",
      id: open2.id,
      msg: postHibernateMsg,
    });

    const replyToBob = JSON.stringify({ t: "ok", slot: 1 });
    tv.sendJson({
      t: "phone:send",
      id: open2.id,
      msg: replyToBob,
    });
    expect(await phone2.nextRaw()).toBe(replyToBob);

    // TV-initiated phone:close on Phone 1
    tv.sendJson({
      t: "phone:close",
      id: open1.id,
      code: 4000,
      reason: "Table closed",
    });
    const phone1Close = await phone1.waitForClose();
    expect(phone1Close.code).toBe(4000);
    expect(phone1Close.reason).toBe("Table closed");
    const tvCloseNotice1 = await tv.nextJson<RelayPhoneCloseMessage>();
    expect(tvCloseNotice1).toEqual({
      t: "phone:close",
      id: open1.id,
      code: 4000,
    });

    // Phone 2 disconnects on its own -> TV receives phone:close
    phone2.close(1000, "Leaving");
    const tvCloseNotice2 = await tv.nextJson<RelayPhoneCloseMessage>();
    expect(tvCloseNotice2.t).toBe("phone:close");
    expect(tvCloseNotice2.id).toBe(open2.id);

    tv.close();
  });

  it("enforces abuse controls: oversized 4004, rate-limit 4008, cross-origin 403, phone cap 429, and room-create throttle 429", async () => {
    const customHandler = createRelayHandler({
      maxPhonesPerRoom: 2,
      allowedOrigins: ["https://companion.couchkit.test"],
      rateLimits: {
        roomCreate: { capacity: 3, refillPerSecond: 0.05 },
        wsMessagePerConnection: { capacity: 10, refillPerSecond: 1 },
      },
    });
    const fetcher = {
      fetch: (input: RequestInfo | URL, init?: RequestInit): Promise<Response> =>
        customHandler.fetch(new Request(input, init), env),
    };

    const roomInfo = await createRoom(fetcher, "198.51.100.10");

    // 1. Cross-origin WebSocket upgrades rejected with 403
    const crossOriginTv = await fetcher.fetch(`${BASE_URL}${roomInfo.tvWsPath}`, {
      headers: {
        Upgrade: "websocket",
        Origin: "https://attacker.example",
      },
    });
    expect(crossOriginTv.status).toBe(403);

    const crossOriginPhone = await fetcher.fetch(
      `${BASE_URL}${roomInfo.phoneWsPath}`,
      {
        headers: {
          Upgrade: "websocket",
          Origin: "https://attacker.example",
        },
      },
    );
    expect(crossOriginPhone.status).toBe(403);

    // Connect TV (absent Origin, like native tvOS/macOS URLSessionWebSocketTask)
    const { tv } = await connectAuthedTv(roomInfo, fetcher);

    // 2. Explicit allowedOrigins succeeds alongside same-origin
    const { client: p1 } = await upgradeWs(
      roomInfo.phoneWsPath,
      { Origin: "https://companion.couchkit.test" },
      fetcher,
    );
    const openP1 = await tv.nextJson<RelayPhoneOpenMessage>();
    expect(openP1.t).toBe("phone:open");

    const { client: p2 } = await upgradeWs(
      roomInfo.phoneWsPath,
      { Origin: BASE_URL },
      fetcher,
    );
    const openP2 = await tv.nextJson<RelayPhoneOpenMessage>();
    expect(openP2.t).toBe("phone:open");

    // 3. Phone cap enforced (3rd phone rejected with 429)
    const excessPhone = await fetcher.fetch(
      `${BASE_URL}${roomInfo.phoneWsPath}`,
      {
        headers: {
          Upgrade: "websocket",
          Origin: BASE_URL,
        },
      },
    );
    expect(excessPhone.status).toBe(429);

    // 4. Oversized message (> 64 KiB) closes phone WS with 4004
    const oversizedMsg = JSON.stringify({
      t: "m",
      pad: "A".repeat(DEFAULT_MAX_MESSAGE_BYTES + 10),
    });
    p1.sendRaw(oversizedMsg);
    const p1Close = await p1.waitForClose();
    expect(p1Close.code).toBe(RELAY_CLOSE_CODES.MESSAGE_TOO_LARGE); // 4004
    const p1CloseNotice = await tv.nextJson<RelayPhoneCloseMessage>();
    expect(p1CloseNotice).toEqual({
      t: "phone:close",
      id: openP1.id,
      code: RELAY_CLOSE_CODES.MESSAGE_TOO_LARGE,
    });

    // 5. Per-connection message rate limit closes p2 with 4008
    for (let i = 0; i < 15; i++) {
      try {
        p2.sendJson({ t: "s", i });
      } catch {
        break;
      }
    }
    const p2Close = await p2.waitForClose();
    expect(p2Close.code).toBe(RELAY_CLOSE_CODES.RATE_LIMITED); // 4008

    tv.close();

    // 6. POST /room per-IP creation throttle (capacity 3 for IP 198.51.100.55)
    for (let i = 0; i < 3; i++) {
      const okRes = await fetcher.fetch(`${BASE_URL}/room`, {
        method: "POST",
        headers: { "CF-Connecting-IP": "198.51.100.55" },
      });
      expect(okRes.status).toBe(200);
    }
    const throttledRes = await fetcher.fetch(`${BASE_URL}/room`, {
      method: "POST",
      headers: { "CF-Connecting-IP": "198.51.100.55" },
    });
    expect(throttledRes.status).toBe(429);
  });

  it("deletes all Durable Object storage on TTL alarm and rejects subsequent room access cleanly", async () => {
    const roomInfo = await createRoom();
    const { tv } = await connectAuthedTv(roomInfo);
    const { client: phone } = await upgradeWs(roomInfo.phoneWsPath, {
      Origin: BASE_URL,
    });
    await tv.nextJson<RelayPhoneOpenMessage>();

    const stub = env.ROOM.get(env.ROOM.idFromName(roomInfo.room));
    const alarmRan = await runDurableObjectAlarm(stub);
    expect(alarmRan).toBe(true);

    // Active sockets receive room_expired / close 4003
    const tvClose = await tv.waitForClose();
    expect(tvClose.code).toBe(RELAY_CLOSE_CODES.ROOM_EXPIRED);
    const phoneClose = await phone.waitForClose();
    expect(phoneClose.code).toBe(RELAY_CLOSE_CODES.ROOM_EXPIRED);

    // Storage is completely empty
    const remainingKeys = await runInDurableObject(
      stub,
      async (_instance, state) => [...(await state.storage.list()).keys()],
    );
    expect(remainingKeys).toEqual([]);

    // Subsequent HTTP & WS requests fail cleanly with 404 and do not repopulate storage
    const padAfter = await SELF.fetch(`${BASE_URL}${roomInfo.joinPath}`);
    expect(padAfter.status).toBe(404);

    const tvAfter = await SELF.fetch(`${BASE_URL}${roomInfo.tvWsPath}`, {
      headers: { Upgrade: "websocket" },
    });
    expect(tvAfter.status).toBe(404);

    const phoneAfter = await SELF.fetch(`${BASE_URL}${roomInfo.phoneWsPath}`, {
      headers: { Upgrade: "websocket", Origin: BASE_URL },
    });
    expect(phoneAfter.status).toBe(404);

    const keysAfterProbe = await runInDurableObject(
      stub,
      async (_instance, state) => [...(await state.storage.list()).keys()],
    );
    expect(keysAfterProbe).toEqual([]);
  });

  it("handles TV disconnect & reconnect cleanly: aborts in-flight asset proxy (503), closes phones (4010), and allows TV resume within idle grace", async () => {
    const roomInfo = await createRoom();
    const { tv: tv1 } = await connectAuthedTv(roomInfo);

    const { client: phone } = await upgradeWs(roomInfo.phoneWsPath, {
      Origin: BASE_URL,
    });
    await tv1.nextJson<RelayPhoneOpenMessage>();

    // Start an in-flight asset request and drop TV before replying
    const inFlightAsset = SELF.fetch(`${BASE_URL}${roomInfo.joinPath}`);
    const assetReq = await tv1.nextJson<RelayAssetRequestMessage>();
    expect(assetReq.path).toBe("/pad");

    tv1.close(1000, "Wi-Fi drop");

    // In-flight asset resolves immediately with 503 (no 5s hang), and phone receives 4010 close
    const abortedAssetRes = await inFlightAsset;
    expect(abortedAssetRes.status).toBe(503);

    const phoneClose = await phone.waitForClose();
    expect(phoneClose.code).toBe(RELAY_CLOSE_CODES.TV_OFFLINE); // 4010

    // Phone WS upgrade while TV is offline -> 503
    const offlinePhoneUpgrade = await SELF.fetch(
      `${BASE_URL}${roomInfo.phoneWsPath}`,
      {
        headers: { Upgrade: "websocket", Origin: BASE_URL },
      },
    );
    expect(offlinePhoneUpgrade.status).toBe(503);

    // TV reconnects with same tvSecret within idle grace -> room resumes cleanly
    const { tv: tv2, welcome } = await connectAuthedTv(roomInfo);
    expect(welcome.room).toBe(roomInfo.room);

    const { client: resumedPhone } = await upgradeWs(roomInfo.phoneWsPath, {
      Origin: BASE_URL,
    });
    const reopened = await tv2.nextJson<RelayPhoneOpenMessage>();
    expect(reopened.t).toBe("phone:open");

    resumedPhone.close();
    tv2.close();
  });

  it("rejects TV control frames before hello (4000) and oversized TV phone:send frames (4004)", async () => {
    const roomInfo = await createRoom();

    // 1. Sending phone:send before hello -> bad_request + 4000
    const { client: unauthedTv } = await upgradeWs(roomInfo.tvWsPath);
    unauthedTv.sendJson({ t: "phone:send", id: "p_none", msg: "{}" });
    const err = await unauthedTv.nextJson<RelayErrorMessage>();
    expect(err.code).toBe("bad_request");
    expect((await unauthedTv.waitForClose()).code).toBe(
      RELAY_CLOSE_CODES.BAD_REQUEST,
    );

    // 2. Authenticated TV sending >64 KiB phone:send -> 4004
    const { tv } = await connectAuthedTv(roomInfo);
    tv.sendJson({
      t: "phone:send",
      id: "p_none",
      msg: "X".repeat(DEFAULT_MAX_MESSAGE_BYTES + 1),
    });
    expect((await tv.waitForClose()).code).toBe(
      RELAY_CLOSE_CODES.MESSAGE_TOO_LARGE,
    );
  });

  it("prevents unauthenticated /tv rate-limit floods from disrupting active rooms and caps concurrent unauthed /tv sockets", async () => {
    const tightHandler = createRelayHandler({
      rateLimits: {
        wsMessagePerConnection: { capacity: 10, refillPerSecond: 10 },
        wsMessagePerIp: { capacity: 1, refillPerSecond: 0 },
        wsUpgradePerIp: { capacity: 100, refillPerSecond: 100 },
      },
    });
    const fetcher = {
      fetch: (input: RequestInfo | URL, init?: RequestInit) =>
        tightHandler.fetch(new Request(input, init), env),
    };

    const createRes = await fetcher.fetch(`${BASE_URL}/room`, {
      method: "POST",
      headers: { "CF-Connecting-IP": "198.51.100.70" },
    });
    expect(createRes.status).toBe(200);
    const roomInfo = (await createRes.json()) as CreateRoomResponse;

    const { tv } = await connectAuthedTv(roomInfo, fetcher);
    const { client: phone } = await upgradeWs(
      roomInfo.phoneWsPath,
      { Origin: BASE_URL, "CF-Connecting-IP": "198.51.100.71" },
      fetcher,
    );
    const openMsg = await tv.nextJson<RelayPhoneOpenMessage>();

    // Attacker IP consumes its 1 message token on an unauthed /tv socket (bad_request 4000),
    // then opens a second unauthed /tv socket that deterministically hits RATE_LIMITED (4008).
    // Because neither attacker socket is authenticated, handleTvDeparture() must NOT fire!
    const { client: attacker1 } = await upgradeWs(
      roomInfo.tvWsPath,
      { "CF-Connecting-IP": "198.51.100.99" },
      fetcher,
    );
    attacker1.sendRaw("bad1");
    expect((await attacker1.waitForClose()).code).toBe(
      RELAY_CLOSE_CODES.BAD_REQUEST,
    );

    const { client: attacker2 } = await upgradeWs(
      roomInfo.tvWsPath,
      { "CF-Connecting-IP": "198.51.100.99" },
      fetcher,
    );
    attacker2.sendRaw("bad2");
    expect((await attacker2.waitForClose()).code).toBe(
      RELAY_CLOSE_CODES.RATE_LIMITED,
    );

    // Phone and TV remain connected and can still exchange frames.
    phone.sendRaw(JSON.stringify({ t: "ping" }));
    const forwarded = await tv.nextJson<RelayPhoneDataMessage>();
    expect(forwarded.id).toBe(openMsg.id);
    expect(forwarded.msg).toBe(JSON.stringify({ t: "ping" }));

    // Concurrent unauthed /tv sockets are capped at 4; the 5th returns HTTP 429.
    const unauthedSockets: TestWsClient[] = [];
    for (let i = 0; i < 4; i++) {
      const { client } = await upgradeWs(
        roomInfo.tvWsPath,
        { "CF-Connecting-IP": `198.51.100.${10 + i}` },
        fetcher,
      );
      unauthedSockets.push(client);
    }
    const fifthRes = await fetcher.fetch(`${BASE_URL}${roomInfo.tvWsPath}`, {
      headers: {
        Upgrade: "websocket",
        "CF-Connecting-IP": "198.51.100.20",
      },
    });
    expect(fifthRes.status).toBe(429);

    for (const s of unauthedSockets) s.close();
    phone.close();
    tv.close();
  });

  it("rate-limits per-IP asset proxy requests (429) without stalling the TV", async () => {
    const tightHandler = createRelayHandler({
      rateLimits: {
        assetProxyPerIp: { capacity: 2, refillPerSecond: 0 },
      },
    });
    const fetcher = {
      fetch: (input: RequestInfo | URL, init?: RequestInit) =>
        tightHandler.fetch(new Request(input, init), env),
    };

    const createRes = await fetcher.fetch(`${BASE_URL}/room`, {
      method: "POST",
      headers: { "CF-Connecting-IP": "198.51.100.80" },
    });
    expect(createRes.status).toBe(200);
    const roomInfo = (await createRes.json()) as CreateRoomResponse;
    const { tv } = await connectAuthedTv(roomInfo, fetcher);

    for (let i = 0; i < 2; i++) {
      const p = fetcher.fetch(`${BASE_URL}${roomInfo.joinPath}`, {
        headers: { "CF-Connecting-IP": "198.51.100.81" },
      });
      const req = await tv.nextJson<RelayAssetRequestMessage>();
      tv.sendJson({
        t: "relay:asset",
        id: req.id,
        status: 200,
        contentType: "text/html; charset=utf-8",
        body: "<html>ok</html>",
      });
      const res = await p;
      expect(res.status).toBe(200);
    }

    const throttled = await fetcher.fetch(`${BASE_URL}${roomInfo.joinPath}`, {
      headers: { "CF-Connecting-IP": "198.51.100.81" },
    });
    expect(throttled.status).toBe(429);
    tv.close();
  });

  it("closes unauthenticated /tv sockets after tvHandshakeTimeoutMs independently of subsequent upgrades and preserves existing idle alarm deadline", async () => {
    const timedHandler = createRelayHandler({
      idleGraceMs: 60_000,
      tvHandshakeTimeoutMs: 60,
    });
    const fetcher = {
      fetch: (input: RequestInfo | URL, init?: RequestInit) =>
        timedHandler.fetch(new Request(input, init), env),
    };

    const createRes = await fetcher.fetch(`${BASE_URL}/room`, {
      method: "POST",
      headers: { "CF-Connecting-IP": "198.51.100.90" },
    });
    expect(createRes.status).toBe(200);
    const roomInfo = (await createRes.json()) as CreateRoomResponse;

    const stub = env.ROOM.get(env.ROOM.idFromName(roomInfo.room));
    const initialIdleAlarm = await runInDurableObject(
      stub,
      async (_instance, state) => state.storage.getAlarm(),
    );
    expect(typeof initialIdleAlarm).toBe("number");

    // Wait briefly so any recalculated idle deadline would move strictly forward.
    await new Promise((r) => setTimeout(r, 25));

    // Open an unauthenticated /tv socket and send nothing: it must close automatically
    // after 60 ms without any subsequent /tv upgrade arriving.
    const { client: silentTv } = await upgradeWs(
      roomInfo.tvWsPath,
      { "CF-Connecting-IP": "198.51.100.91" },
      fetcher,
    );
    const closeInfo = await silentTv.waitForClose();
    expect(closeInfo.code).toBe(RELAY_CLOSE_CODES.AUTH_FAILED);

    // Closing an unauthenticated socket on an already-idle room must preserve the original idle deadline.
    const alarmAfterClose = await runInDurableObject(
      stub,
      async (_instance, state) => state.storage.getAlarm(),
    );
    expect(alarmAfterClose).toBe(initialIdleAlarm);
  });
});
