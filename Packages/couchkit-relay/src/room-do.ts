import { DurableObject } from "cloudflare:workers";
import {
  MAX_PROTOCOL_VERSION,
  MIN_PROTOCOL_VERSION,
  negotiateProtocolVersion,
  parseTvMessage,
  RELAY_CLOSE_CODES,
  type RelayToTvMessage,
  sanitizeCloseCode,
  sanitizeCloseReason,
} from "./protocol.js";
import {
  DEFAULT_ALLOWED_ASSET_PATHS,
  DEFAULT_MAX_ASSET_BYTES,
  DEFAULT_MAX_MESSAGE_BYTES,
  exceedsUtf8Bytes,
  generateOpaqueId,
  normalizeAllowedContentType,
  PROXY_SECURITY_HEADERS,
  type RateLimitConfig,
  TokenBucketLimiter,
  validateAssetPath,
  verifyTvSecret,
} from "./security.js";

export const DEFAULT_ROOM_TTL_SECONDS = 6 * 60 * 60; // 6 hours
export const DEFAULT_IDLE_GRACE_MS = 5 * 60 * 1000; // 5 minutes
export const DEFAULT_MAX_PHONES_PER_ROOM = 16;
export const DEFAULT_ASSET_TIMEOUT_MS = 5_000; // 5 seconds
export const DEFAULT_TV_HANDSHAKE_TIMEOUT_MS = 15_000; // 15 seconds

const MAX_CONCURRENT_ASSET_REQUESTS = 32;
const MAX_UNAUTHED_TV_SOCKETS = 4;
// Outer frame safety ceiling before JSON parsing on an authenticated TV socket
// (accommodates 512 KiB asset body + JSON string escaping overhead while bounding memory).
const HARD_TV_FRAME_CEILING_BYTES = 2 * 1024 * 1024;
const META_STORAGE_KEY = "meta";

export const DEFAULT_WS_UPGRADE_RATE_LIMIT: RateLimitConfig = {
  capacity: 30,
  refillPerSecond: 5,
};

export const DEFAULT_WS_MESSAGE_PER_CONN_RATE_LIMIT: RateLimitConfig = {
  capacity: 120,
  refillPerSecond: 120,
};

export const DEFAULT_WS_MESSAGE_PER_IP_RATE_LIMIT: RateLimitConfig = {
  capacity: 600,
  refillPerSecond: 600,
};

export const DEFAULT_ASSET_PROXY_RATE_LIMIT: RateLimitConfig = {
  capacity: 30,
  refillPerSecond: 3,
};

export interface RoomRateLimits {
  wsUpgradePerIp: RateLimitConfig;
  wsMessagePerConnection: RateLimitConfig;
  wsMessagePerIp: RateLimitConfig;
  assetProxyPerIp?: RateLimitConfig;
}

export interface RoomInitPayload {
  room: string;
  tvSecretHash: string;
  ttlSeconds: number;
  idleGraceMs: number;
  protoMin: number;
  protoMax: number;
  maxPhonesPerRoom: number;
  assetTimeoutMs: number;
  tvHandshakeTimeoutMs?: number;
  maxMessageBytes: number;
  maxAssetBytes: number;
  allowedAssetPaths: string[];
  rateLimits: RoomRateLimits;
}

export interface RoomMeta {
  room: string;
  tvSecretHash: string;
  createdAt: number;
  ttlExpiresAt: number;
  idleGraceMs: number;
  protoMin: number;
  protoMax: number;
  maxPhonesPerRoom: number;
  assetTimeoutMs: number;
  tvHandshakeTimeoutMs: number;
  maxMessageBytes: number;
  maxAssetBytes: number;
  allowedAssetPaths: string[];
  rateLimits: RoomRateLimits;
  alarmReason: "ttl" | "idle";
}

export interface TvSocketAttachment {
  role: "tv";
  sessionId: string;
  authed: boolean;
  proto: number | null;
  ip: string;
  joinUrl: string;
  connectedAt: number;
  closed?: boolean;
}

export interface PhoneSocketAttachment {
  role: "phone";
  sessionId: string;
  authed: true;
  proto: number;
  ip: string;
  connectedAt: number;
  closed?: boolean;
  closedNotified?: boolean;
}

export type SocketAttachment = TvSocketAttachment | PhoneSocketAttachment;

interface PendingAssetRequest {
  resolve: (response: Response) => void;
  timer: ReturnType<typeof setTimeout>;
}

export interface RelayEnv {
  ROOM: DurableObjectNamespace<RoomDurableObject>;
}

function jsonResponse(
  status: number,
  body: Record<string, unknown>,
  extraHeaders?: Record<string, string>,
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      ...PROXY_SECURITY_HEADERS,
      ...extraHeaders,
    },
  });
}

function emptyProxyErrorResponse(status: number, statusText: string): Response {
  return new Response(statusText, {
    status,
    headers: {
      "Content-Type": "text/plain; charset=utf-8",
      ...PROXY_SECURITY_HEADERS,
    },
  });
}

export class RoomDurableObject extends DurableObject<RelayEnv> {
  private cachedMeta: RoomMeta | null = null;
  private readonly pendingAssets: Map<string, PendingAssetRequest> = new Map();
  private readonly pendingTvHandshakeTimers: Map<
    string,
    ReturnType<typeof setTimeout>
  > = new Map();
  private upgradeIpLimiter: TokenBucketLimiter | null = null;
  private msgConnLimiter: TokenBucketLimiter | null = null;
  private msgIpLimiter: TokenBucketLimiter | null = null;
  private assetIpLimiter: TokenBucketLimiter | null = null;

  constructor(ctx: DurableObjectState, env: RelayEnv) {
    super(ctx, env);
  }

  public override async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);

    if (request.method === "POST" && url.pathname === "/internal/init") {
      return this.handleInit(request);
    }

    if (request.method === "GET" && url.pathname === "/internal/tv") {
      return this.handleTvUpgrade(request);
    }

    if (request.method === "GET" && url.pathname === "/internal/ws") {
      return this.handlePhoneUpgrade(request);
    }

    if (request.method === "POST" && url.pathname === "/internal/asset") {
      return this.handleAssetProxy(request);
    }

    return jsonResponse(404, { error: "not_found", message: "Not found." });
  }

  public override async webSocketMessage(
    ws: WebSocket,
    message: string | ArrayBuffer,
  ): Promise<void> {
    const att = this.readAttachment(ws);
    if (!att || att.closed) {
      this.safeClose(ws, RELAY_CLOSE_CODES.BAD_REQUEST, "Unknown socket");
      return;
    }

    const meta = await this.loadActiveMeta();
    if (!meta) {
      if (att.role === "tv") {
        this.sendToTv(ws, {
          t: "error",
          code: "room_expired",
          message: "Room expired.",
        });
      }
      await this.expireRoom();
      return;
    }

    const connLimiter = this.getMsgConnLimiter(meta);
    const ipLimiter = this.getMsgIpLimiter(meta);
    if (!connLimiter.consume(att.sessionId) || !ipLimiter.consume(att.ip)) {
      if (att.role === "phone") {
        this.closePhoneAndNotifyTv(
          ws,
          att,
          RELAY_CLOSE_CODES.RATE_LIMITED,
          "Rate limit exceeded",
        );
      } else {
        this.markClosed(ws, att);
        this.safeClose(
          ws,
          RELAY_CLOSE_CODES.RATE_LIMITED,
          "Rate limit exceeded",
        );
        if (att.authed) {
          this.handleTvDeparture();
        }
      }
      return;
    }

    if (att.role === "phone") {
      this.handlePhoneMessage(ws, att, message, meta);
      return;
    }

    await this.handleTvMessage(ws, att, message, meta);
  }

  public override async webSocketClose(
    ws: WebSocket,
    code: number,
    _reason: string,
    _wasClean: boolean,
  ): Promise<void> {
    await this.handleSocketTerminated(ws, code);
  }

  public override async webSocketError(
    ws: WebSocket,
    _error: unknown,
  ): Promise<void> {
    await this.handleSocketTerminated(ws, 1006);
  }

  public override async alarm(): Promise<void> {
    const meta = await this.readStoredMeta();
    if (!meta) {
      this.abortPendingAssets(503, "Room expired");
      await this.ctx.storage.deleteAll();
      return;
    }

    const now = Date.now();
    const activeAuthedCount = this.getOpenAuthedSockets().length;

    // If an idle grace alarm fired right after an authenticated client reconnected while TTL is still valid,
    // restore the room's main TTL alarm instead of tearing down active sockets.
    if (
      meta.alarmReason === "idle" &&
      activeAuthedCount > 0 &&
      now < meta.ttlExpiresAt
    ) {
      meta.alarmReason = "ttl";
      this.cachedMeta = meta;
      await this.ctx.storage.put(META_STORAGE_KEY, meta);
      await this.ctx.storage.setAlarm(meta.ttlExpiresAt);
      return;
    }

    await this.expireRoom();
  }

  // ---- Internal HTTP handlers ----

  private async handleInit(request: Request): Promise<Response> {
    let payload: RoomInitPayload;
    try {
      payload = (await request.json()) as RoomInitPayload;
    } catch {
      return jsonResponse(400, {
        error: "bad_request",
        message: "Invalid init payload.",
      });
    }

    const existing = await this.readStoredMeta();
    const now = Date.now();
    if (existing && now < existing.ttlExpiresAt) {
      return jsonResponse(409, {
        error: "room_exists",
        message: "Room already initialized.",
      });
    }

    const ttlMs = Math.max(
      1_000,
      Math.floor((payload.ttlSeconds || DEFAULT_ROOM_TTL_SECONDS) * 1000),
    );
    const createdAt = now;
    const ttlExpiresAt = createdAt + ttlMs;

    const meta: RoomMeta = {
      room: payload.room,
      tvSecretHash: payload.tvSecretHash,
      createdAt,
      ttlExpiresAt,
      idleGraceMs: Math.max(
        1_000,
        payload.idleGraceMs ?? DEFAULT_IDLE_GRACE_MS,
      ),
      protoMin: payload.protoMin ?? MIN_PROTOCOL_VERSION,
      protoMax: payload.protoMax ?? MAX_PROTOCOL_VERSION,
      maxPhonesPerRoom: Math.max(
        1,
        payload.maxPhonesPerRoom ?? DEFAULT_MAX_PHONES_PER_ROOM,
      ),
      assetTimeoutMs: Math.max(
        50,
        payload.assetTimeoutMs ?? DEFAULT_ASSET_TIMEOUT_MS,
      ),
      tvHandshakeTimeoutMs: Math.max(
        20,
        payload.tvHandshakeTimeoutMs ?? DEFAULT_TV_HANDSHAKE_TIMEOUT_MS,
      ),
      maxMessageBytes: Math.max(
        256,
        payload.maxMessageBytes ?? DEFAULT_MAX_MESSAGE_BYTES,
      ),
      maxAssetBytes: Math.max(
        1024,
        payload.maxAssetBytes ?? DEFAULT_MAX_ASSET_BYTES,
      ),
      allowedAssetPaths:
        payload.allowedAssetPaths && payload.allowedAssetPaths.length > 0
          ? [...payload.allowedAssetPaths]
          : [...DEFAULT_ALLOWED_ASSET_PATHS],
      rateLimits: payload.rateLimits ?? {
        wsUpgradePerIp: DEFAULT_WS_UPGRADE_RATE_LIMIT,
        wsMessagePerConnection: DEFAULT_WS_MESSAGE_PER_CONN_RATE_LIMIT,
        wsMessagePerIp: DEFAULT_WS_MESSAGE_PER_IP_RATE_LIMIT,
      },
      alarmReason: "idle",
    };

    this.cachedMeta = meta;
    this.upgradeIpLimiter = null;
    this.msgConnLimiter = null;
    this.msgIpLimiter = null;
    this.assetIpLimiter = null;

    const initialAlarmAt = Math.min(meta.ttlExpiresAt, now + meta.idleGraceMs);
    await this.ctx.storage.put(META_STORAGE_KEY, meta);
    await this.ctx.storage.setAlarm(initialAlarmAt);

    return jsonResponse(201, { ok: true });
  }

  private async handleTvUpgrade(request: Request): Promise<Response> {
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
      return jsonResponse(426, {
        error: "upgrade_required",
        message: "Expected WebSocket upgrade.",
      });
    }

    const meta = await this.loadActiveMeta();
    if (!meta) {
      return jsonResponse(404, {
        error: "room_expired",
        message: "Room not found or expired.",
      });
    }

    const clientIp = request.headers.get("X-CouchKit-Client-IP") ?? "unknown";
    if (!this.getUpgradeLimiter(meta).consume(clientIp)) {
      return jsonResponse(429, {
        error: "rate_limited",
        message: "Too many connection attempts.",
      });
    }

    // Evict stale unauthenticated TV handshakes and cap concurrent unauthed /tv sockets.
    const now = Date.now();
    const handshakeTtlMs =
      meta.tvHandshakeTimeoutMs ?? DEFAULT_TV_HANDSHAKE_TIMEOUT_MS;
    let unauthedTvCount = 0;
    for (const existing of this.ctx.getWebSockets("role:tv")) {
      if (existing.readyState !== 1) continue;
      const existingAtt = this.readAttachment(existing);
      if (!existingAtt || existingAtt.closed || existingAtt.authed) continue;
      if (now - existingAtt.connectedAt >= handshakeTtlMs) {
        this.clearTvHandshakeTimer(existingAtt.sessionId);
        this.markClosed(existing, existingAtt);
        this.safeClose(
          existing,
          RELAY_CLOSE_CODES.AUTH_FAILED,
          "Handshake timeout",
        );
      } else {
        unauthedTvCount++;
      }
    }
    if (unauthedTvCount >= MAX_UNAUTHED_TV_SOCKETS) {
      return jsonResponse(429, {
        error: "too_many_pending_handshakes",
        message: "Too many unauthenticated TV handshakes in progress.",
      });
    }

    const publicOrigin =
      request.headers.get("X-CouchKit-Public-Origin") ?? "https://localhost";
    const joinUrl = `${publicOrigin}/r/${meta.room}/pad`;
    const sessionId = generateOpaqueId("tv");

    const pair = new WebSocketPair();
    const client = pair[0];
    const server = pair[1];

    const attachment: TvSocketAttachment = {
      role: "tv",
      sessionId,
      authed: false,
      proto: null,
      ip: clientIp,
      joinUrl,
      connectedAt: now,
      closed: false,
    };

    this.ctx.acceptWebSocket(server, ["role:tv", `id:${sessionId}`]);
    server.serializeAttachment(attachment);

    // Enforce the unauthenticated TV handshake deadline independently of subsequent upgrades.
    const handshakeTimer = setTimeout(() => {
      this.pendingTvHandshakeTimers.delete(sessionId);
      const currentAtt = this.readAttachment(server);
      if (
        server.readyState === 1 &&
        currentAtt &&
        currentAtt.role === "tv" &&
        !currentAtt.authed &&
        !currentAtt.closed
      ) {
        this.markClosed(server, currentAtt);
        this.safeClose(
          server,
          RELAY_CLOSE_CODES.AUTH_FAILED,
          "Handshake timeout",
        );
      }
    }, handshakeTtlMs);
    this.pendingTvHandshakeTimers.set(sessionId, handshakeTimer);

    return new Response(null, { status: 101, webSocket: client });
  }

  private async handlePhoneUpgrade(request: Request): Promise<Response> {
    if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
      return jsonResponse(426, {
        error: "upgrade_required",
        message: "Expected WebSocket upgrade.",
      });
    }

    const meta = await this.loadActiveMeta();
    if (!meta) {
      return jsonResponse(404, {
        error: "room_expired",
        message: "Room not found or expired.",
      });
    }

    const clientIp = request.headers.get("X-CouchKit-Client-IP") ?? "unknown";
    if (!this.getUpgradeLimiter(meta).consume(clientIp)) {
      return jsonResponse(429, {
        error: "rate_limited",
        message: "Too many connection attempts.",
      });
    }

    const tvWs = this.getAuthedTvSocket();
    if (!tvWs) {
      return jsonResponse(503, {
        error: "tv_offline",
        message: "TV host is not connected.",
      });
    }

    const activePhones = this.getOpenSockets("role:phone");
    if (activePhones.length >= meta.maxPhonesPerRoom) {
      return jsonResponse(429, {
        error: "room_full",
        message: "Room has reached maximum phone connections.",
      });
    }

    const phoneId = generateOpaqueId("p");
    const pair = new WebSocketPair();
    const client = pair[0];
    const server = pair[1];

    const attachment: PhoneSocketAttachment = {
      role: "phone",
      sessionId: phoneId,
      authed: true,
      proto: meta.protoMin,
      ip: clientIp,
      connectedAt: Date.now(),
      closed: false,
      closedNotified: false,
    };

    this.ctx.acceptWebSocket(server, ["role:phone", `id:${phoneId}`]);
    server.serializeAttachment(attachment);

    if (!this.sendToTv(tvWs, { t: "phone:open", id: phoneId })) {
      this.markClosed(server, attachment, true);
      this.safeClose(server, RELAY_CLOSE_CODES.TV_OFFLINE, "TV offline");
      return jsonResponse(503, {
        error: "tv_offline",
        message: "TV host is not connected.",
      });
    }

    await this.ensureTtlAlarm(meta);

    return new Response(null, { status: 101, webSocket: client });
  }

  private async handleAssetProxy(request: Request): Promise<Response> {
    const meta = await this.loadActiveMeta();
    if (!meta) {
      return emptyProxyErrorResponse(404, "Room not found");
    }

    const clientIp = request.headers.get("X-CouchKit-Client-IP") ?? "unknown";
    if (!this.getAssetIpLimiter(meta).consume(clientIp)) {
      return emptyProxyErrorResponse(429, "Too Many Asset Requests");
    }

    let body: { path?: unknown };
    try {
      body = (await request.json()) as { path?: unknown };
    } catch {
      return emptyProxyErrorResponse(400, "Bad Request");
    }

    if (typeof body.path !== "string") {
      return emptyProxyErrorResponse(400, "Bad Request");
    }

    const pathCheck = validateAssetPath(body.path, meta.allowedAssetPaths);
    if (!pathCheck.ok) {
      return pathCheck.reason === "unsafe_syntax"
        ? emptyProxyErrorResponse(400, "Bad Request")
        : emptyProxyErrorResponse(404, "Not Found");
    }

    const tvWs = this.getAuthedTvSocket();
    if (!tvWs) {
      return emptyProxyErrorResponse(503, "TV Offline");
    }

    if (this.pendingAssets.size >= MAX_CONCURRENT_ASSET_REQUESTS) {
      return emptyProxyErrorResponse(503, "Too Many Pending Asset Requests");
    }

    const assetId = generateOpaqueId("a");

    return new Promise<Response>((resolve) => {
      const timer = setTimeout(() => {
        this.pendingAssets.delete(assetId);
        resolve(emptyProxyErrorResponse(504, "Asset Proxy Timeout"));
      }, meta.assetTimeoutMs);

      this.pendingAssets.set(assetId, { resolve, timer });

      const sent = this.sendToTv(tvWs, {
        t: "relay:asset",
        id: assetId,
        path: pathCheck.path,
      });

      if (!sent) {
        clearTimeout(timer);
        this.pendingAssets.delete(assetId);
        resolve(emptyProxyErrorResponse(503, "TV Offline"));
      }
    });
  }

  // ---- WebSocket message handlers ----

  private handlePhoneMessage(
    ws: WebSocket,
    att: PhoneSocketAttachment,
    message: string | ArrayBuffer,
    meta: RoomMeta,
  ): void {
    if (message instanceof ArrayBuffer) {
      const code =
        message.byteLength > meta.maxMessageBytes
          ? RELAY_CLOSE_CODES.MESSAGE_TOO_LARGE
          : RELAY_CLOSE_CODES.BAD_REQUEST;
      const reason =
        code === RELAY_CLOSE_CODES.MESSAGE_TOO_LARGE
          ? "Message too large"
          : "Binary frames not supported";
      this.closePhoneAndNotifyTv(ws, att, code, reason);
      return;
    }

    if (exceedsUtf8Bytes(message, meta.maxMessageBytes)) {
      this.closePhoneAndNotifyTv(
        ws,
        att,
        RELAY_CLOSE_CODES.MESSAGE_TOO_LARGE,
        "Message too large",
      );
      return;
    }

    const tvWs = this.getAuthedTvSocket();
    if (!tvWs) {
      this.markClosed(ws, att, true);
      this.safeClose(ws, RELAY_CLOSE_CODES.TV_OFFLINE, "TV offline");
      return;
    }

    this.sendToTv(tvWs, {
      t: "phone:data",
      id: att.sessionId,
      msg: message,
    });
  }

  private async handleTvMessage(
    ws: WebSocket,
    att: TvSocketAttachment,
    message: string | ArrayBuffer,
    meta: RoomMeta,
  ): Promise<void> {
    if (message instanceof ArrayBuffer) {
      const maxAllowed = att.authed
        ? Math.max(meta.maxMessageBytes, meta.maxAssetBytes)
        : meta.maxMessageBytes;
      const code =
        message.byteLength > maxAllowed
          ? RELAY_CLOSE_CODES.MESSAGE_TOO_LARGE
          : RELAY_CLOSE_CODES.BAD_REQUEST;
      this.markClosed(ws, att);
      this.safeClose(
        ws,
        code,
        code === RELAY_CLOSE_CODES.MESSAGE_TOO_LARGE
          ? "Message too large"
          : "Binary frames not supported",
      );
      if (att.authed) this.handleTvDeparture();
      return;
    }

    if (!att.authed) {
      this.clearTvHandshakeTimer(att.sessionId);
      const handshakeTtlMs =
        meta.tvHandshakeTimeoutMs ?? DEFAULT_TV_HANDSHAKE_TIMEOUT_MS;
      if (Date.now() - att.connectedAt >= handshakeTtlMs) {
        this.sendToTv(ws, {
          t: "error",
          code: "auth_failed",
          message: "TV handshake timed out.",
        });
        this.markClosed(ws, att);
        this.safeClose(ws, RELAY_CLOSE_CODES.AUTH_FAILED, "Handshake timeout");
        return;
      }
      if (exceedsUtf8Bytes(message, meta.maxMessageBytes)) {
        this.markClosed(ws, att);
        this.safeClose(
          ws,
          RELAY_CLOSE_CODES.MESSAGE_TOO_LARGE,
          "Message too large",
        );
        return;
      }

      const parsed = parseTvMessage(message);
      if (!parsed || parsed.t !== "hello") {
        this.sendToTv(ws, {
          t: "error",
          code: "bad_request",
          message: "Expected TV hello handshake as first message.",
        });
        this.markClosed(ws, att);
        this.safeClose(ws, RELAY_CLOSE_CODES.BAD_REQUEST, "Expected hello");
        return;
      }

      const secretOk = await verifyTvSecret(parsed.secret, meta.tvSecretHash);
      if (!secretOk) {
        this.sendToTv(ws, {
          t: "error",
          code: "auth_failed",
          message: "Invalid TV secret.",
        });
        this.markClosed(ws, att);
        this.safeClose(ws, RELAY_CLOSE_CODES.AUTH_FAILED, "Auth failed");
        return;
      }

      const clientVersion: { proto: number; min?: number; max?: number } = {
        proto: parsed.proto,
      };
      if (parsed.min !== undefined) clientVersion.min = parsed.min;
      if (parsed.max !== undefined) clientVersion.max = parsed.max;

      const negotiation = negotiateProtocolVersion(clientVersion, {
        min: meta.protoMin,
        max: meta.protoMax,
      });

      if (!negotiation.ok) {
        if (negotiation.reason === "protocol_mismatch") {
          this.sendToTv(ws, {
            t: "error",
            code: "protocol_mismatch",
            min: negotiation.min,
            max: negotiation.max,
            message: negotiation.message,
          });
          this.markClosed(ws, att);
          this.safeClose(
            ws,
            RELAY_CLOSE_CODES.PROTOCOL_MISMATCH,
            "Protocol mismatch",
          );
          return;
        }

        this.sendToTv(ws, {
          t: "error",
          code: "bad_request",
          message: negotiation.message,
        });
        this.markClosed(ws, att);
        this.safeClose(ws, RELAY_CLOSE_CODES.BAD_REQUEST, "Invalid version");
        return;
      }

      // Supersede any stale TV connection and reset phones so they re-run `hi` seating.
      this.supersedePreviousTvSockets(ws);

      const updated: TvSocketAttachment = {
        ...att,
        authed: true,
        proto: negotiation.version,
      };
      ws.serializeAttachment(updated);

      await this.ensureTtlAlarm(meta);

      this.sendToTv(ws, {
        t: "welcome",
        proto: negotiation.version,
        room: meta.room,
        joinUrl: att.joinUrl,
        min: meta.protoMin,
        max: meta.protoMax,
      });
      return;
    }

    // Authenticated TV socket: protect against multi-MB frames before JSON.parse.
    const hardCeiling = Math.max(
      HARD_TV_FRAME_CEILING_BYTES,
      meta.maxAssetBytes * 2 + 4096,
    );
    if (exceedsUtf8Bytes(message, hardCeiling)) {
      this.markClosed(ws, att);
      this.safeClose(
        ws,
        RELAY_CLOSE_CODES.MESSAGE_TOO_LARGE,
        "Message too large",
      );
      this.handleTvDeparture();
      return;
    }

    const parsed = parseTvMessage(message);
    if (!parsed) {
      const code = exceedsUtf8Bytes(message, meta.maxMessageBytes)
        ? RELAY_CLOSE_CODES.MESSAGE_TOO_LARGE
        : RELAY_CLOSE_CODES.BAD_REQUEST;
      if (code === RELAY_CLOSE_CODES.BAD_REQUEST) {
        this.sendToTv(ws, {
          t: "error",
          code: "bad_request",
          message: "Malformed TV control frame.",
        });
      }
      this.markClosed(ws, att);
      this.safeClose(
        ws,
        code,
        code === RELAY_CLOSE_CODES.MESSAGE_TOO_LARGE
          ? "Message too large"
          : "Malformed message",
      );
      this.handleTvDeparture();
      return;
    }

    if (parsed.t === "relay:asset") {
      this.handleTvAssetReply(parsed, meta);
      return;
    }

    // Non-asset TV messages enforce the strict 64 KiB `maxMessageBytes` cap.
    if (exceedsUtf8Bytes(message, meta.maxMessageBytes)) {
      this.markClosed(ws, att);
      this.safeClose(
        ws,
        RELAY_CLOSE_CODES.MESSAGE_TOO_LARGE,
        "Message too large",
      );
      this.handleTvDeparture();
      return;
    }

    switch (parsed.t) {
      case "hello": {
        this.sendToTv(ws, {
          t: "error",
          code: "bad_request",
          message: "Handshake already completed.",
        });
        this.markClosed(ws, att);
        this.safeClose(ws, RELAY_CLOSE_CODES.BAD_REQUEST, "Duplicate hello");
        this.handleTvDeparture();
        return;
      }
      case "phone:send": {
        if (exceedsUtf8Bytes(parsed.msg, meta.maxMessageBytes)) {
          this.markClosed(ws, att);
          this.safeClose(
            ws,
            RELAY_CLOSE_CODES.MESSAGE_TOO_LARGE,
            "Message too large",
          );
          this.handleTvDeparture();
          return;
        }
        const phoneWs = this.findOpenPhoneSocket(parsed.id);
        if (phoneWs) {
          try {
            phoneWs.send(parsed.msg);
          } catch {
            const phoneAtt = this.readAttachment(phoneWs);
            if (phoneAtt && phoneAtt.role === "phone") {
              this.closePhoneAndNotifyTv(
                phoneWs,
                phoneAtt,
                1011,
                "Delivery failed",
              );
            }
          }
        }
        return;
      }
      case "phone:close": {
        const phoneWs = this.findOpenPhoneSocket(parsed.id);
        if (phoneWs) {
          const phoneAtt = this.readAttachment(phoneWs);
          const closeCode = sanitizeCloseCode(
            parsed.code,
            RELAY_CLOSE_CODES.NORMAL,
          );
          const closeReason = sanitizeCloseReason(parsed.reason);
          if (phoneAtt && phoneAtt.role === "phone") {
            this.closePhoneAndNotifyTv(
              phoneWs,
              phoneAtt,
              closeCode,
              closeReason,
            );
          } else {
            this.safeClose(phoneWs, closeCode, closeReason);
          }
        }
        return;
      }
    }
  }

  private handleTvAssetReply(
    reply: {
      id: string;
      status: number;
      contentType: string;
      body: string;
    },
    meta: RoomMeta,
  ): void {
    const pending = this.pendingAssets.get(reply.id);
    if (!pending) {
      return;
    }
    clearTimeout(pending.timer);
    this.pendingAssets.delete(reply.id);

    if (reply.status !== 200 && reply.status !== 404) {
      pending.resolve(emptyProxyErrorResponse(502, "Invalid Asset Status"));
      return;
    }

    const normalizedCt = normalizeAllowedContentType(reply.contentType);
    if (!normalizedCt) {
      pending.resolve(
        emptyProxyErrorResponse(502, "Disallowed Asset Content-Type"),
      );
      return;
    }

    if (exceedsUtf8Bytes(reply.body, meta.maxAssetBytes)) {
      pending.resolve(emptyProxyErrorResponse(502, "Asset Too Large"));
      return;
    }

    pending.resolve(
      new Response(reply.body, {
        status: reply.status,
        headers: {
          "Content-Type": normalizedCt,
          ...PROXY_SECURITY_HEADERS,
        },
      }),
    );
  }

  // ---- Lifecycle & cleanup helpers ----

  private async handleSocketTerminated(
    ws: WebSocket,
    code: number,
  ): Promise<void> {
    const att = this.readAttachment(ws);
    if (att) {
      this.msgConnLimiter?.delete(att.sessionId);

      if (att.role === "phone") {
        const alreadyNotified = att.closedNotified === true;
        this.markClosed(ws, att, true);
        if (!alreadyNotified) {
          const tvWs = this.getAuthedTvSocket();
          if (tvWs) {
            this.sendToTv(tvWs, {
              t: "phone:close",
              id: att.sessionId,
              code: Number.isInteger(code) && code > 0 ? code : 1006,
            });
          }
        }
      } else {
        this.clearTvHandshakeTimer(att.sessionId);
        const wasAuthed = att.authed;
        this.markClosed(ws, att);
        if (wasAuthed && !this.getAuthedTvSocket()) {
          this.handleTvDeparture();
        }
      }
    }

    this.safeClose(ws, sanitizeCloseCode(code, 1000), "");

    const meta = await this.readStoredMeta();
    if (!meta) return;

    if (Date.now() >= meta.ttlExpiresAt) {
      await this.expireRoom();
      return;
    }

    if (this.getOpenAuthedSockets().length === 0 && meta.alarmReason !== "idle") {
      meta.alarmReason = "idle";
      this.cachedMeta = meta;
      const idleAt = Math.min(meta.ttlExpiresAt, Date.now() + meta.idleGraceMs);
      await this.ctx.storage.put(META_STORAGE_KEY, meta);
      await this.ctx.storage.setAlarm(idleAt);
    }
  }

  private handleTvDeparture(): void {
    this.abortPendingAssets(503, "TV Offline");
    for (const phoneWs of this.getOpenSockets("role:phone")) {
      const phoneAtt = this.readAttachment(phoneWs);
      if (phoneAtt && phoneAtt.role === "phone") {
        this.markClosed(phoneWs, phoneAtt, true);
      }
      this.safeClose(phoneWs, RELAY_CLOSE_CODES.TV_OFFLINE, "TV disconnected");
    }
  }

  private supersedePreviousTvSockets(currentWs: WebSocket): void {
    let supersededAuthed = false;
    for (const other of this.ctx.getWebSockets("role:tv")) {
      if (other === currentWs) continue;
      const att = this.readAttachment(other);
      if (att && !att.closed) {
        if (att.authed) supersededAuthed = true;
        this.markClosed(other, att);
      }
      this.safeClose(
        other,
        RELAY_CLOSE_CODES.SUPERSEDED,
        "Superseded by new TV connection",
      );
    }
    if (supersededAuthed) {
      this.handleTvDeparture();
    }
  }

  private closePhoneAndNotifyTv(
    phoneWs: WebSocket,
    att: PhoneSocketAttachment,
    code: number,
    reason: string,
  ): void {
    const alreadyNotified = att.closedNotified === true;
    this.markClosed(phoneWs, att, true);
    this.msgConnLimiter?.delete(att.sessionId);
    this.safeClose(phoneWs, code, reason);
    if (!alreadyNotified) {
      const tvWs = this.getAuthedTvSocket();
      if (tvWs) {
        this.sendToTv(tvWs, {
          t: "phone:close",
          id: att.sessionId,
          code,
        });
      }
    }
  }

  private abortPendingAssets(status: number, statusText: string): void {
    for (const [id, pending] of this.pendingAssets) {
      clearTimeout(pending.timer);
      this.pendingAssets.delete(id);
      pending.resolve(emptyProxyErrorResponse(status, statusText));
    }
  }

  private clearTvHandshakeTimer(sessionId: string): void {
    const timer = this.pendingTvHandshakeTimers.get(sessionId);
    if (timer !== undefined) {
      clearTimeout(timer);
      this.pendingTvHandshakeTimers.delete(sessionId);
    }
  }

  private clearAllTvHandshakeTimers(): void {
    for (const [id, timer] of this.pendingTvHandshakeTimers) {
      clearTimeout(timer);
      this.pendingTvHandshakeTimers.delete(id);
    }
  }

  private async expireRoom(): Promise<void> {
    this.clearAllTvHandshakeTimers();
    this.abortPendingAssets(503, "Room expired");

    for (const ws of this.ctx.getWebSockets()) {
      const att = this.readAttachment(ws);
      if (att?.role === "tv" && !att.closed) {
        this.sendToTv(ws, {
          t: "error",
          code: "room_expired",
          message: "Room expired.",
        });
      }
      if (att) {
        if (att.role === "phone") {
          this.markClosed(ws, att, true);
        } else {
          this.markClosed(ws, att);
        }
      }
      this.safeClose(ws, RELAY_CLOSE_CODES.ROOM_EXPIRED, "Room expired");
    }

    this.cachedMeta = null;
    this.upgradeIpLimiter?.clear();
    this.msgConnLimiter?.clear();
    this.msgIpLimiter?.clear();
    this.assetIpLimiter?.clear();

    await this.ctx.storage.deleteAll();
  }

  private async ensureTtlAlarm(meta: RoomMeta): Promise<void> {
    if (meta.alarmReason === "idle") {
      meta.alarmReason = "ttl";
      this.cachedMeta = meta;
      await this.ctx.storage.put(META_STORAGE_KEY, meta);
      await this.ctx.storage.setAlarm(meta.ttlExpiresAt);
    }
  }

  private async readStoredMeta(): Promise<RoomMeta | null> {
    if (this.cachedMeta) {
      return this.cachedMeta;
    }
    const stored = await this.ctx.storage.get<RoomMeta>(META_STORAGE_KEY);
    if (!stored) {
      return null;
    }
    this.cachedMeta = stored;
    return stored;
  }

  private async loadActiveMeta(): Promise<RoomMeta | null> {
    const meta = await this.readStoredMeta();
    if (!meta) return null;
    if (Date.now() >= meta.ttlExpiresAt) {
      await this.expireRoom();
      return null;
    }
    return meta;
  }

  private readAttachment(ws: WebSocket): SocketAttachment | null {
    try {
      const raw = ws.deserializeAttachment() as unknown;
      if (typeof raw !== "object" || raw === null) return null;
      const att = raw as Partial<SocketAttachment>;
      if (att.role !== "tv" && att.role !== "phone") return null;
      return raw as SocketAttachment;
    } catch {
      return null;
    }
  }

  private markClosed(
    ws: WebSocket,
    att: SocketAttachment,
    closedNotified?: boolean,
  ): void {
    try {
      if (att.role === "phone") {
        const next: PhoneSocketAttachment = {
          ...att,
          closed: true,
          closedNotified: closedNotified ?? att.closedNotified ?? false,
        };
        ws.serializeAttachment(next);
      } else {
        const next: TvSocketAttachment = {
          ...att,
          closed: true,
        };
        ws.serializeAttachment(next);
      }
    } catch {
      // Ignore attachment serialization errors on already-terminated sockets.
    }
  }

  private getOpenSockets(tag?: string): WebSocket[] {
    const list =
      tag !== undefined
        ? this.ctx.getWebSockets(tag)
        : this.ctx.getWebSockets();
    const open: WebSocket[] = [];
    for (const ws of list) {
      if (ws.readyState !== 1) continue;
      const att = this.readAttachment(ws);
      if (!att || att.closed) continue;
      open.push(ws);
    }
    return open;
  }

  private getOpenAuthedSockets(): WebSocket[] {
    const open: WebSocket[] = [];
    for (const ws of this.ctx.getWebSockets()) {
      if (ws.readyState !== 1) continue;
      const att = this.readAttachment(ws);
      if (!att || att.closed || !att.authed) continue;
      open.push(ws);
    }
    return open;
  }

  private getAuthedTvSocket(): WebSocket | null {
    for (const ws of this.ctx.getWebSockets("role:tv")) {
      if (ws.readyState !== 1) continue;
      const att = this.readAttachment(ws);
      if (att && att.role === "tv" && att.authed && !att.closed) {
        return ws;
      }
    }
    return null;
  }

  private findOpenPhoneSocket(phoneId: string): WebSocket | null {
    for (const ws of this.ctx.getWebSockets(`id:${phoneId}`)) {
      if (ws.readyState !== 1) continue;
      const att = this.readAttachment(ws);
      if (
        att &&
        att.role === "phone" &&
        att.sessionId === phoneId &&
        !att.closed
      ) {
        return ws;
      }
    }
    return null;
  }

  private sendToTv(tvWs: WebSocket, payload: RelayToTvMessage): boolean {
    try {
      tvWs.send(JSON.stringify(payload));
      return true;
    } catch {
      return false;
    }
  }

  private safeClose(ws: WebSocket, code: number, reason: string): void {
    try {
      ws.close(sanitizeCloseCode(code, 1000), sanitizeCloseReason(reason));
    } catch {
      // Socket already closed.
    }
  }

  private getUpgradeLimiter(meta: RoomMeta): TokenBucketLimiter {
    if (!this.upgradeIpLimiter) {
      this.upgradeIpLimiter = new TokenBucketLimiter(
        meta.rateLimits.wsUpgradePerIp,
      );
    }
    return this.upgradeIpLimiter;
  }

  private getMsgConnLimiter(meta: RoomMeta): TokenBucketLimiter {
    if (!this.msgConnLimiter) {
      this.msgConnLimiter = new TokenBucketLimiter(
        meta.rateLimits.wsMessagePerConnection,
      );
    }
    return this.msgConnLimiter;
  }

  private getMsgIpLimiter(meta: RoomMeta): TokenBucketLimiter {
    if (!this.msgIpLimiter) {
      this.msgIpLimiter = new TokenBucketLimiter(meta.rateLimits.wsMessagePerIp);
    }
    return this.msgIpLimiter;
  }

  private getAssetIpLimiter(meta: RoomMeta): TokenBucketLimiter {
    if (!this.assetIpLimiter) {
      this.assetIpLimiter = new TokenBucketLimiter(
        meta.rateLimits.assetProxyPerIp ?? DEFAULT_ASSET_PROXY_RATE_LIMIT,
      );
    }
    return this.assetIpLimiter;
  }
}
