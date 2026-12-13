import {
  type CreateRoomResponse,
  type HealthzResponse,
  MAX_PROTOCOL_VERSION,
  MIN_PROTOCOL_VERSION,
} from "./protocol.js";
import {
  DEFAULT_ASSET_PROXY_RATE_LIMIT,
  DEFAULT_ASSET_TIMEOUT_MS,
  DEFAULT_IDLE_GRACE_MS,
  DEFAULT_MAX_PHONES_PER_ROOM,
  DEFAULT_ROOM_TTL_SECONDS,
  DEFAULT_TV_HANDSHAKE_TIMEOUT_MS,
  DEFAULT_WS_MESSAGE_PER_CONN_RATE_LIMIT,
  DEFAULT_WS_MESSAGE_PER_IP_RATE_LIMIT,
  DEFAULT_WS_UPGRADE_RATE_LIMIT,
  type RelayEnv,
  type RoomInitPayload,
} from "./room-do.js";
import {
  DEFAULT_ALLOWED_ASSET_PATHS,
  DEFAULT_MAX_ASSET_BYTES,
  DEFAULT_MAX_MESSAGE_BYTES,
  extractClientIp,
  extractSafeRawRequestPath,
  generateRoomCode,
  generateTvSecret,
  isOriginAllowed,
  isValidRoomCode,
  PROXY_SECURITY_HEADERS,
  type RateLimitConfig,
  sha256Hex,
  TokenBucketLimiter,
  validateAssetPath,
} from "./security.js";

export const DEFAULT_ROOM_CREATE_RATE_LIMIT: RateLimitConfig = {
  capacity: 30,
  refillPerSecond: 1,
};

export interface RelayOptions {
  /** Additional browser `Origin` values allowed on WebSocket upgrades. */
  allowedOrigins?: readonly string[];
  /** Allowed sub-paths for on-demand TV asset proxying. Default: `["/pad", "/", "/couchkit-phone.js"]`. */
  allowedAssetPaths?: readonly string[];
  /** Room lifetime in seconds. Default: `21600` (6 hours). */
  ttlSeconds?: number;
  /** Idle grace period in milliseconds with zero connected sockets. Default: `300000` (5 minutes). */
  idleGraceMs?: number;
  /** Maximum concurrent phone WebSockets per room. Default: `16`. */
  maxPhonesPerRoom?: number;
  /** On-demand TV asset proxy timeout in milliseconds. Default: `5000`. */
  assetTimeoutMs?: number;
  /** Unauthenticated TV WebSocket hello handshake deadline in milliseconds. Default: `15000`. */
  tvHandshakeTimeoutMs?: number;
  /** Maximum UTF-8 byte size for phone/TV messages. Default: `65536` (64 KiB). */
  maxMessageBytes?: number;
  /** Maximum UTF-8 byte size for proxied asset bodies. Default: `524288` (512 KiB). */
  maxAssetBytes?: number;
  /** Token-bucket rate limit overrides. */
  rateLimits?: {
    roomCreate?: RateLimitConfig;
    wsUpgradePerIp?: RateLimitConfig;
    wsMessagePerConnection?: RateLimitConfig;
    wsMessagePerIp?: RateLimitConfig;
    assetProxyPerIp?: RateLimitConfig;
  };
}

function jsonResponse(
  status: number,
  payload: unknown,
  extraHeaders?: Record<string, string>,
): Response {
  return new Response(JSON.stringify(payload), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      ...PROXY_SECURITY_HEADERS,
      ...extraHeaders,
    },
  });
}

export interface RelayHandler extends ExportedHandler<RelayEnv> {
  fetch(
    request: Request,
    env: RelayEnv,
    ctx?: ExecutionContext,
  ): Promise<Response>;
}

export function createRelayHandler(
  options: RelayOptions = {},
): RelayHandler {
  const ttlSeconds = Math.max(
    1,
    Math.floor(options.ttlSeconds ?? DEFAULT_ROOM_TTL_SECONDS),
  );
  const idleGraceMs = Math.max(
    1_000,
    Math.floor(options.idleGraceMs ?? DEFAULT_IDLE_GRACE_MS),
  );
  const maxPhonesPerRoom = Math.max(
    1,
    Math.floor(options.maxPhonesPerRoom ?? DEFAULT_MAX_PHONES_PER_ROOM),
  );
  const assetTimeoutMs = Math.max(
    50,
    Math.floor(options.assetTimeoutMs ?? DEFAULT_ASSET_TIMEOUT_MS),
  );
  const tvHandshakeTimeoutMs = Math.max(
    20,
    Math.floor(
      options.tvHandshakeTimeoutMs ?? DEFAULT_TV_HANDSHAKE_TIMEOUT_MS,
    ),
  );
  const maxMessageBytes = Math.max(
    256,
    Math.floor(options.maxMessageBytes ?? DEFAULT_MAX_MESSAGE_BYTES),
  );
  const maxAssetBytes = Math.max(
    1024,
    Math.floor(options.maxAssetBytes ?? DEFAULT_MAX_ASSET_BYTES),
  );
  const allowedAssetPaths =
    options.allowedAssetPaths && options.allowedAssetPaths.length > 0
      ? [...options.allowedAssetPaths]
      : [...DEFAULT_ALLOWED_ASSET_PATHS];

  for (const p of allowedAssetPaths) {
    const check = validateAssetPath(p, [p]);
    if (!check.ok) {
      throw new Error(`Invalid allowedAssetPath entry: ${p}`);
    }
  }

  const roomCreateLimiter = new TokenBucketLimiter(
    options.rateLimits?.roomCreate ?? DEFAULT_ROOM_CREATE_RATE_LIMIT,
  );

  const roomRateLimits = {
    wsUpgradePerIp:
      options.rateLimits?.wsUpgradePerIp ?? DEFAULT_WS_UPGRADE_RATE_LIMIT,
    wsMessagePerConnection:
      options.rateLimits?.wsMessagePerConnection ??
      DEFAULT_WS_MESSAGE_PER_CONN_RATE_LIMIT,
    wsMessagePerIp:
      options.rateLimits?.wsMessagePerIp ?? DEFAULT_WS_MESSAGE_PER_IP_RATE_LIMIT,
    assetProxyPerIp:
      options.rateLimits?.assetProxyPerIp ?? DEFAULT_ASSET_PROXY_RATE_LIMIT,
  };

  return {
    async fetch(
      request: Request,
      env: RelayEnv,
      _ctx?: ExecutionContext,
    ): Promise<Response> {
      const rawCheck = extractSafeRawRequestPath(request.url);
      if (!rawCheck.ok) {
        return jsonResponse(400, {
          error: "bad_request",
          message: "Malformed or unsafe request URL.",
        });
      }

      let reqUrl: URL;
      try {
        reqUrl = new URL(request.url);
      } catch {
        return jsonResponse(400, {
          error: "bad_request",
          message: "Invalid request URL.",
        });
      }

      const rawPath = rawCheck.rawPath;

      // GET /healthz
      if (rawPath === "/healthz") {
        if (request.method !== "GET") {
          return jsonResponse(404, { error: "not_found", message: "Not found." });
        }
        const body: HealthzResponse = {
          ok: true,
          proto: {
            min: MIN_PROTOCOL_VERSION,
            max: MAX_PROTOCOL_VERSION,
          },
        };
        return jsonResponse(200, body);
      }

      // POST /room
      if (rawPath === "/room") {
        if (request.method !== "POST") {
          return jsonResponse(404, { error: "not_found", message: "Not found." });
        }

        const clientIp = extractClientIp(request);
        if (!roomCreateLimiter.consume(clientIp)) {
          return jsonResponse(429, {
            error: "rate_limited",
            message: "Too many room creation requests.",
          });
        }

        const contentLength = Number(
          request.headers.get("Content-Length") ?? "0",
        );
        if (!Number.isFinite(contentLength) || contentLength > 4096) {
          return jsonResponse(400, {
            error: "bad_request",
            message: "Request body too large.",
          });
        }

        let createdRoom: string | null = null;
        let tvSecret: string | null = null;

        for (let attempt = 0; attempt < 2; attempt++) {
          const candidateRoom = generateRoomCode();
          if (!isValidRoomCode(candidateRoom)) {
            throw new Error("Generated room code failed validation.");
          }
          const candidateSecret = generateTvSecret();
          const tvSecretHash = await sha256Hex(candidateSecret);

          const stub = env.ROOM.get(env.ROOM.idFromName(candidateRoom));
          const initPayload: RoomInitPayload = {
            room: candidateRoom,
            tvSecretHash,
            ttlSeconds,
            idleGraceMs,
            protoMin: MIN_PROTOCOL_VERSION,
            protoMax: MAX_PROTOCOL_VERSION,
            maxPhonesPerRoom,
            assetTimeoutMs,
            tvHandshakeTimeoutMs,
            maxMessageBytes,
            maxAssetBytes,
            allowedAssetPaths,
            rateLimits: roomRateLimits,
          };

          const initRes = await stub.fetch(
            "https://do.internal/internal/init",
            {
              method: "POST",
              headers: { "Content-Type": "application/json" },
              body: JSON.stringify(initPayload),
            },
          );

          if (initRes.status === 201) {
            createdRoom = candidateRoom;
            tvSecret = candidateSecret;
            break;
          }
          if (initRes.status !== 409) {
            return jsonResponse(500, {
              error: "internal_error",
              message: "Failed to initialize room.",
            });
          }
        }

        if (!createdRoom || !tvSecret) {
          return jsonResponse(503, {
            error: "room_unavailable",
            message: "Could not allocate room.",
          });
        }

        const responseBody: CreateRoomResponse = {
          room: createdRoom,
          tvSecret,
          tvWsPath: `/r/${createdRoom}/tv`,
          phoneWsPath: `/r/${createdRoom}/ws`,
          joinPath: `/r/${createdRoom}/pad`,
          proto: {
            min: MIN_PROTOCOL_VERSION,
            max: MAX_PROTOCOL_VERSION,
          },
          ttlSeconds,
        };
        return jsonResponse(200, responseBody);
      }

      // Room routes: GET /r/<code>...
      if (rawPath.startsWith("/r/")) {
        if (request.method !== "GET") {
          return jsonResponse(404, { error: "not_found", message: "Not found." });
        }

        const rest = rawPath.slice(3);
        const slashIdx = rest.indexOf("/");
        const code = slashIdx === -1 ? rest : rest.slice(0, slashIdx);
        const subPath = slashIdx === -1 ? "/" : rest.slice(slashIdx);

        // Validate room code BEFORE `env.ROOM.idFromName(code)`.
        if (!isValidRoomCode(code)) {
          return jsonResponse(404, {
            error: "not_found",
            message: "Invalid room code.",
          });
        }

        // WebSocket upgrades: /r/<code>/tv and /r/<code>/ws
        if (subPath === "/tv" || subPath === "/ws") {
          const originHeader = request.headers.get("Origin");
          if (
            !isOriginAllowed(originHeader, reqUrl, options.allowedOrigins)
          ) {
            return jsonResponse(403, {
              error: "forbidden_origin",
              message: "WebSocket Origin is not allowed.",
            });
          }

          if (request.headers.get("Upgrade")?.toLowerCase() !== "websocket") {
            return jsonResponse(426, {
              error: "upgrade_required",
              message: "Expected WebSocket upgrade.",
            });
          }

          const stub = env.ROOM.get(env.ROOM.idFromName(code));
          const headers = new Headers(request.headers);
          headers.set("X-CouchKit-Client-IP", extractClientIp(request));
          headers.set("X-CouchKit-Public-Origin", reqUrl.origin);

          const targetUrl =
            subPath === "/tv"
              ? "https://do.internal/internal/tv"
              : "https://do.internal/internal/ws";

          return stub.fetch(
            new Request(targetUrl, {
              method: "GET",
              headers,
            }),
          );
        }

        // On-demand asset proxy: /r/<code>, /r/<code>/, /r/<code>/pad, /r/<code>/couchkit-phone.js
        const assetCheck = validateAssetPath(subPath, allowedAssetPaths);
        if (!assetCheck.ok) {
          return assetCheck.reason === "unsafe_syntax"
            ? jsonResponse(400, {
                error: "bad_request",
                message: "Invalid asset path.",
              })
            : jsonResponse(404, {
                error: "not_found",
                message: "Not found.",
              });
        }

        const stub = env.ROOM.get(env.ROOM.idFromName(code));
        return stub.fetch("https://do.internal/internal/asset", {
          method: "POST",
          headers: {
            "Content-Type": "application/json",
            "X-CouchKit-Client-IP": extractClientIp(request),
          },
          body: JSON.stringify({ path: assetCheck.path }),
        });
      }

      return jsonResponse(404, { error: "not_found", message: "Not found." });
    },
  };
}
