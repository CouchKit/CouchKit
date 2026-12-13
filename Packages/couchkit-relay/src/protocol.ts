export const MIN_PROTOCOL_VERSION = 1;
export const MAX_PROTOCOL_VERSION = 1;

export const PROTOCOL_MISMATCH_MESSAGE =
  "Protocol version mismatch: update your relay (npm update @couchkit/relay && wrangler deploy) or update CouchKit.";

export const RELAY_CLOSE_CODES = {
  NORMAL: 1000,
  BAD_REQUEST: 4000,
  AUTH_FAILED: 4001,
  PROTOCOL_MISMATCH: 4002,
  ROOM_EXPIRED: 4003,
  MESSAGE_TOO_LARGE: 4004,
  SUPERSEDED: 4005,
  RATE_LIMITED: 4008,
  ROOM_FULL: 4009,
  TV_OFFLINE: 4010,
} as const;

export type RelayCloseCode =
  (typeof RELAY_CLOSE_CODES)[keyof typeof RELAY_CLOSE_CODES];

export type RelayErrorCode =
  | "protocol_mismatch"
  | "auth_failed"
  | "bad_request"
  | "room_expired";

// ---- TV -> Relay wire messages ----

export interface TvHelloMessage {
  t: "hello";
  role: "tv";
  proto: number;
  min?: number;
  max?: number;
  secret: string;
}

export interface TvPhoneSendMessage {
  t: "phone:send";
  id: string;
  msg: string;
}

export interface TvPhoneCloseMessage {
  t: "phone:close";
  id: string;
  code?: number;
  reason?: string;
}

export interface TvRelayAssetResponseMessage {
  t: "relay:asset";
  id: string;
  status: number;
  contentType: string;
  body: string;
}

export type TvToRelayMessage =
  | TvHelloMessage
  | TvPhoneSendMessage
  | TvPhoneCloseMessage
  | TvRelayAssetResponseMessage;

// ---- Relay -> TV wire messages ----

export interface RelayWelcomeMessage {
  t: "welcome";
  proto: number;
  room: string;
  joinUrl: string;
  min: number;
  max: number;
}

export interface RelayErrorMessage {
  t: "error";
  code: RelayErrorCode;
  message: string;
  min?: number;
  max?: number;
}

export interface RelayPhoneOpenMessage {
  t: "phone:open";
  id: string;
}

export interface RelayPhoneDataMessage {
  t: "phone:data";
  id: string;
  msg: string;
}

export interface RelayPhoneCloseMessage {
  t: "phone:close";
  id: string;
  code: number;
}

export interface RelayAssetRequestMessage {
  t: "relay:asset";
  id: string;
  path: string;
}

export type RelayToTvMessage =
  | RelayWelcomeMessage
  | RelayErrorMessage
  | RelayPhoneOpenMessage
  | RelayPhoneDataMessage
  | RelayPhoneCloseMessage
  | RelayAssetRequestMessage;

// ---- HTTP responses ----

export interface CreateRoomResponse {
  room: string;
  tvSecret: string;
  tvWsPath: string;
  phoneWsPath: string;
  joinPath: string;
  proto: {
    min: number;
    max: number;
  };
  ttlSeconds: number;
}

export interface HealthzResponse {
  ok: true;
  proto: {
    min: number;
    max: number;
  };
}

// ---- Protocol negotiation ----

export interface ProtocolVersionRange {
  min: number;
  max: number;
}

export type ProtocolNegotiationResult =
  | {
      ok: true;
      version: number;
      min: number;
      max: number;
    }
  | {
      ok: false;
      reason: "invalid_range" | "protocol_mismatch";
      min: number;
      max: number;
      message: string;
    };

function isPositiveSafeInt(n: unknown): n is number {
  return typeof n === "number" && Number.isSafeInteger(n) && n >= 1;
}

export function negotiateProtocolVersion(
  client: { proto: number; min?: number; max?: number },
  server: ProtocolVersionRange = {
    min: MIN_PROTOCOL_VERSION,
    max: MAX_PROTOCOL_VERSION,
  },
): ProtocolNegotiationResult {
  if (!isPositiveSafeInt(client.proto)) {
    return {
      ok: false,
      reason: "invalid_range",
      min: server.min,
      max: server.max,
      message: "Invalid protocol version.",
    };
  }

  const clientMin = client.min ?? client.proto;
  const clientMax = client.max ?? client.proto;

  if (
    !isPositiveSafeInt(clientMin) ||
    !isPositiveSafeInt(clientMax) ||
    clientMin > clientMax ||
    client.proto < clientMin ||
    client.proto > clientMax
  ) {
    return {
      ok: false,
      reason: "invalid_range",
      min: server.min,
      max: server.max,
      message: "Invalid protocol version range.",
    };
  }

  const overlapMin = Math.max(clientMin, server.min);
  const overlapMax = Math.min(clientMax, server.max);

  if (overlapMin > overlapMax) {
    return {
      ok: false,
      reason: "protocol_mismatch",
      min: server.min,
      max: server.max,
      message: PROTOCOL_MISMATCH_MESSAGE,
    };
  }

  return {
    ok: true,
    version: overlapMax,
    min: server.min,
    max: server.max,
  };
}

// ---- Strict TV wire frame parsing & WebSocket close sanitization ----

const SESSION_ID_MAX_LEN = 128;

function isNonEmptyBoundedId(value: unknown): value is string {
  return (
    typeof value === "string" &&
    value.length > 0 &&
    value.length <= SESSION_ID_MAX_LEN
  );
}

export function parseTvMessage(raw: string): TvToRelayMessage | null {
  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    return null;
  }

  if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
    return null;
  }

  const rec = parsed as Record<string, unknown>;
  switch (rec.t) {
    case "hello": {
      if (
        rec.role !== "tv" ||
        typeof rec.proto !== "number" ||
        typeof rec.secret !== "string" ||
        rec.secret.length === 0 ||
        (rec.min !== undefined && typeof rec.min !== "number") ||
        (rec.max !== undefined && typeof rec.max !== "number")
      ) {
        return null;
      }
      const out: TvHelloMessage = {
        t: "hello",
        role: "tv",
        proto: rec.proto,
        secret: rec.secret,
      };
      if (rec.min !== undefined) out.min = rec.min;
      if (rec.max !== undefined) out.max = rec.max;
      return out;
    }
    case "phone:send": {
      if (!isNonEmptyBoundedId(rec.id) || typeof rec.msg !== "string") {
        return null;
      }
      return {
        t: "phone:send",
        id: rec.id,
        msg: rec.msg,
      };
    }
    case "phone:close": {
      if (
        !isNonEmptyBoundedId(rec.id) ||
        (rec.code !== undefined && typeof rec.code !== "number") ||
        (rec.reason !== undefined && typeof rec.reason !== "string")
      ) {
        return null;
      }
      const out: TvPhoneCloseMessage = {
        t: "phone:close",
        id: rec.id,
      };
      if (rec.code !== undefined) out.code = rec.code;
      if (rec.reason !== undefined) out.reason = rec.reason;
      return out;
    }
    case "relay:asset": {
      if (
        !isNonEmptyBoundedId(rec.id) ||
        typeof rec.status !== "number" ||
        !Number.isInteger(rec.status) ||
        typeof rec.contentType !== "string" ||
        typeof rec.body !== "string"
      ) {
        return null;
      }
      return {
        t: "relay:asset",
        id: rec.id,
        status: rec.status,
        contentType: rec.contentType,
        body: rec.body,
      };
    }
    default:
      return null;
  }
}

const reasonEncoder = new TextEncoder();
const reasonDecoder = new TextDecoder();

export function sanitizeCloseCode(
  code: number | undefined,
  fallback: number = RELAY_CLOSE_CODES.NORMAL,
): number {
  if (code === undefined) return fallback;
  if (!Number.isInteger(code)) return fallback;
  if (code === 1000 || (code >= 3000 && code <= 4999)) {
    return code;
  }
  return fallback;
}

export function sanitizeCloseReason(reason: string | undefined): string {
  if (!reason) return "";
  const bytes = reasonEncoder.encode(reason);
  if (bytes.byteLength <= 123) return reason;
  // Truncate safely without splitting a multi-byte UTF-8 sequence.
  let end = 123;
  while (end > 0 && ((bytes[end] ?? 0) & 0xc0) === 0x80) {
    end--;
  }
  return reasonDecoder.decode(bytes.subarray(0, end));
}
