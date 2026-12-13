export const ROOM_CODE_ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";
export const DEFAULT_ROOM_CODE_LENGTH = 16;
export const ROOM_CODE_REGEX = /^[A-Z0-9]{10,16}$/;

export const DEFAULT_ALLOWED_ASSET_PATHS = [
  "/pad",
  "/",
  "/couchkit-phone.js",
] as const;

export const ALLOWED_ASSET_CONTENT_TYPES = [
  "text/html",
  "application/javascript",
  "text/javascript",
  "text/css",
  "image/svg+xml",
  "image/png",
] as const;

export type AllowedAssetContentType =
  (typeof ALLOWED_ASSET_CONTENT_TYPES)[number];

export const DEFAULT_MAX_MESSAGE_BYTES = 65_536; // 64 KiB
export const DEFAULT_MAX_ASSET_BYTES = 524_288; // 512 KiB

const ALLOWED_MIME_SET: ReadonlySet<string> = new Set(
  ALLOWED_ASSET_CONTENT_TYPES,
);

const textEncoder = new TextEncoder();

export function isValidRoomCode(code: string): boolean {
  return ROOM_CODE_REGEX.test(code);
}

/**
 * Generates an unbiased uppercase alphanumeric room code using 5 bits of
 * CSPRNG output per character (`>= 65` bits of entropy for length 13..16;
 * 80 bits at the default length of 16).
 */
export function generateRoomCode(
  length: number = DEFAULT_ROOM_CODE_LENGTH,
): string {
  if (!Number.isInteger(length) || length < 13 || length > 16) {
    throw new RangeError("Room code length must be an integer in [13, 16].");
  }
  const randomBytes = new Uint8Array(length);
  crypto.getRandomValues(randomBytes);
  let out = "";
  for (let i = 0; i < length; i++) {
    const idx = (randomBytes[i] ?? 0) & 0x1f;
    out += ROOM_CODE_ALPHABET[idx] ?? "0";
  }
  return out;
}

export function base64UrlEncode(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.byteLength; i++) {
    binary += String.fromCharCode(bytes[i] ?? 0);
  }
  return btoa(binary)
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/g, "");
}

/**
 * Generates a 256-bit high-entropy TV handshake secret (32 random bytes, base64url).
 */
export function generateTvSecret(): string {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return base64UrlEncode(bytes);
}

/**
 * Generates an unpredictable opaque session / correlation identifier (128-bit random hex).
 */
export function generateOpaqueId(prefix: string = "s"): string {
  const bytes = new Uint8Array(16);
  crypto.getRandomValues(bytes);
  return `${prefix}_${bytesToHex(bytes)}`;
}

export function bytesToHex(bytes: Uint8Array): string {
  let hex = "";
  for (let i = 0; i < bytes.byteLength; i++) {
    hex += (bytes[i] ?? 0).toString(16).padStart(2, "0");
  }
  return hex;
}

export function hexToBytes(hex: string): Uint8Array | null {
  if (hex.length === 0 || hex.length % 2 !== 0 || !/^[0-9a-fA-F]+$/.test(hex)) {
    return null;
  }
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.byteLength; i++) {
    out[i] = Number.parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}

export async function sha256Bytes(input: string): Promise<Uint8Array> {
  const data = textEncoder.encode(input);
  const digest = await crypto.subtle.digest("SHA-256", data);
  return new Uint8Array(digest);
}

export async function sha256Hex(input: string): Promise<string> {
  return bytesToHex(await sha256Bytes(input));
}

/**
 * Constant-time byte slice comparison. Accumulates length and byte XOR
 * differences across the full span without early return.
 */
export function constantTimeEqual(a: Uint8Array, b: Uint8Array): boolean {
  const maxLen = Math.max(a.byteLength, b.byteLength);
  let diff = a.byteLength ^ b.byteLength;
  for (let i = 0; i < maxLen; i++) {
    const byteA = i < a.byteLength ? (a[i] ?? 0) : 0;
    const byteB = i < b.byteLength ? (b[i] ?? 0) : 0;
    diff |= byteA ^ byteB;
  }
  return diff === 0;
}

export async function verifyTvSecret(
  candidateSecret: string,
  expectedSha256Hex: string,
): Promise<boolean> {
  const expectedBytes = hexToBytes(expectedSha256Hex);
  const candidateBytes = await sha256Bytes(candidateSecret);
  if (!expectedBytes || expectedBytes.byteLength !== 32) {
    // Still run constant-time work against a dummy 32-byte zero array before failing.
    constantTimeEqual(candidateBytes, new Uint8Array(32));
    return false;
  }
  return constantTimeEqual(candidateBytes, expectedBytes);
}

/**
 * Validates WebSocket upgrade `Origin` header:
 * - Absent `Origin` (`null`) is allowed for native tvOS/macOS Swift clients.
 * - Same-origin (`origin === requestUrl.origin`) is allowed for phone browsers.
 * - Explicit `allowedOrigins` entries (`http:`/`https:` origins) are allowed.
 * - Cross-origin, `"null"`, malformed, or non-HTTP(S) origins are rejected.
 */
export function isOriginAllowed(
  originHeader: string | null,
  requestUrl: URL,
  allowedOrigins?: readonly string[],
): boolean {
  if (originHeader === null) {
    return true;
  }
  const trimmed = originHeader.trim();
  if (trimmed.length === 0 || trimmed.toLowerCase() === "null") {
    return false;
  }

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return false;
  }

  if (parsed.protocol !== "https:" && parsed.protocol !== "http:") {
    return false;
  }
  if (parsed.origin === "null") {
    return false;
  }
  if (parsed.origin === requestUrl.origin) {
    return true;
  }

  if (allowedOrigins && allowedOrigins.length > 0) {
    for (const entry of allowedOrigins) {
      try {
        const allowed = new URL(entry);
        if (
          (allowed.protocol === "https:" || allowed.protocol === "http:") &&
          allowed.origin !== "null" &&
          allowed.origin === parsed.origin
        ) {
          return true;
        }
      } catch {
        // Ignore malformed configured origin entry.
      }
    }
  }

  return false;
}

function hasControlOrWhitespace(value: string): boolean {
  for (let i = 0; i < value.length; i++) {
    const code = value.charCodeAt(i);
    if (code <= 0x20 || code === 0x7f) {
      return true;
    }
  }
  return false;
}

export function hasUnsafePathSyntax(path: string): boolean {
  if (path.length === 0 || !path.startsWith("/")) return true;
  if (hasControlOrWhitespace(path)) return true;
  if (
    path.includes("..") ||
    path.includes("%") ||
    path.includes("//") ||
    path.includes("\\") ||
    path.includes("?") ||
    path.includes("#") ||
    path.includes(":")
  ) {
    return true;
  }
  return false;
}

/**
 * Extracts the raw un-normalized path from `request.url` before `new URL()`
 * collapses `..` segments, and rejects query strings, fragments, percent-encoding,
 * double slashes, backslashes, or control characters.
 */
export function extractSafeRawRequestPath(
  rawRequestUrl: string,
): { ok: true; rawPath: string } | { ok: false } {
  const schemeIdx = rawRequestUrl.indexOf("://");
  let pathAndRest: string;
  if (schemeIdx !== -1) {
    const slashAfterHost = rawRequestUrl.indexOf("/", schemeIdx + 3);
    if (slashAfterHost === -1) {
      const restAfterHost = rawRequestUrl.slice(schemeIdx + 3);
      if (restAfterHost.includes("?") || restAfterHost.includes("#")) {
        return { ok: false };
      }
      pathAndRest = "/";
    } else {
      pathAndRest = rawRequestUrl.slice(slashAfterHost);
    }
  } else if (rawRequestUrl.startsWith("/")) {
    pathAndRest = rawRequestUrl;
  } else {
    return { ok: false };
  }

  if (hasControlOrWhitespace(pathAndRest)) return { ok: false };
  if (
    pathAndRest.includes("..") ||
    pathAndRest.includes("%") ||
    pathAndRest.includes("//") ||
    pathAndRest.includes("\\") ||
    pathAndRest.includes("?") ||
    pathAndRest.includes("#")
  ) {
    return { ok: false };
  }

  return { ok: true, rawPath: pathAndRest };
}

export type AssetPathValidationResult =
  | { ok: true; path: string }
  | { ok: false; reason: "unsafe_syntax" | "not_allowed" };

export function validateAssetPath(
  path: string,
  allowedAssetPaths: readonly string[] = DEFAULT_ALLOWED_ASSET_PATHS,
): AssetPathValidationResult {
  if (hasUnsafePathSyntax(path)) {
    return { ok: false, reason: "unsafe_syntax" };
  }
  for (const allowed of allowedAssetPaths) {
    if (path === allowed) {
      return { ok: true, path };
    }
  }
  return { ok: false, reason: "not_allowed" };
}

/**
 * Validates and canonicalizes an asset `Content-Type` against the strict allowlist:
 * `text/html`, `application/javascript`, `text/javascript`, `text/css`,
 * `image/svg+xml`, `image/png`, with optional `; charset=utf-8`.
 */
export function normalizeAllowedContentType(
  rawContentType: string,
): string | null {
  if (typeof rawContentType !== "string" || rawContentType.length === 0) {
    return null;
  }
  for (let i = 0; i < rawContentType.length; i++) {
    const code = rawContentType.charCodeAt(i);
    if (code < 0x20 || code === 0x7f) {
      return null;
    }
  }

  const parts = rawContentType.split(";");
  if (parts.length > 2) {
    return null;
  }

  const mime = (parts[0] ?? "").trim().toLowerCase();
  if (!ALLOWED_MIME_SET.has(mime)) {
    return null;
  }

  if (parts.length === 1) {
    return mime;
  }

  const param = (parts[1] ?? "").trim().toLowerCase();
  if (param !== "charset=utf-8") {
    return null;
  }

  return `${mime}; charset=utf-8`;
}

export function utf8ByteLength(text: string): number {
  return textEncoder.encode(text).byteLength;
}

/**
 * Checks whether `text` exceeds `maxBytes` when encoded as UTF-8, short-circuiting
 * in O(1) without allocation for unambiguously small or huge strings.
 */
export function exceedsUtf8Bytes(text: string, maxBytes: number): boolean {
  // Every UTF-16 code unit encodes to >= 1 UTF-8 byte.
  if (text.length > maxBytes) return true;
  // Every UTF-16 code unit encodes to <= 3 UTF-8 bytes (surrogate pairs: 2 units -> 4 bytes).
  if (text.length * 3 <= maxBytes) return false;
  return textEncoder.encode(text).byteLength > maxBytes;
}

export const PROXY_SECURITY_HEADERS: Readonly<Record<string, string>> = {
  "Cache-Control": "no-store",
  "X-Content-Type-Options": "nosniff",
  "Referrer-Policy": "no-referrer",
};

export function extractClientIp(request: Request): string {
  const cfIp = request.headers.get("CF-Connecting-IP");
  if (cfIp) {
    const trimmed = cfIp.trim();
    if (
      trimmed.length > 0 &&
      trimmed.length <= 64 &&
      !hasControlOrWhitespace(trimmed)
    ) {
      return trimmed;
    }
  }
  return "unknown";
}

// ---- Token-bucket rate limiter ----

export interface RateLimitConfig {
  capacity: number;
  refillPerSecond: number;
  maxTrackedKeys?: number;
}

interface BucketEntry {
  tokens: number;
  lastRefillMs: number;
}

export class TokenBucketLimiter {
  private readonly capacity: number;
  private readonly refillPerMs: number;
  private readonly maxTrackedKeys: number;
  private readonly nowFn: () => number;
  private readonly buckets: Map<string, BucketEntry> = new Map();

  constructor(config: RateLimitConfig, nowFn: () => number = Date.now) {
    if (
      !Number.isFinite(config.capacity) ||
      config.capacity <= 0 ||
      !Number.isFinite(config.refillPerSecond) ||
      config.refillPerSecond < 0
    ) {
      throw new RangeError("Invalid RateLimitConfig.");
    }
    this.capacity = config.capacity;
    this.refillPerMs = config.refillPerSecond / 1000;
    this.maxTrackedKeys = config.maxTrackedKeys ?? 4096;
    this.nowFn = nowFn;
  }

  public consume(key: string, cost: number = 1): boolean {
    if (cost <= 0) return true;
    const now = this.nowFn();
    let entry = this.buckets.get(key);

    if (!entry) {
      if (this.buckets.size >= this.maxTrackedKeys) {
        this.prune(now);
      }
      if (cost > this.capacity) {
        return false;
      }
      this.buckets.set(key, {
        tokens: this.capacity - cost,
        lastRefillMs: now,
      });
      return true;
    }

    const elapsedMs = Math.max(0, now - entry.lastRefillMs);
    const refilled = Math.min(
      this.capacity,
      entry.tokens + elapsedMs * this.refillPerMs,
    );
    entry.lastRefillMs = now;

    if (refilled < cost) {
      entry.tokens = refilled;
      return false;
    }

    entry.tokens = refilled - cost;
    // Refresh insertion order for LRU eviction when full.
    this.buckets.delete(key);
    this.buckets.set(key, entry);
    return true;
  }

  public delete(key: string): void {
    this.buckets.delete(key);
  }

  public clear(): void {
    this.buckets.clear();
  }

  public get trackedKeyCount(): number {
    return this.buckets.size;
  }

  private prune(now: number): void {
    for (const [k, entry] of this.buckets) {
      const elapsedMs = Math.max(0, now - entry.lastRefillMs);
      if (entry.tokens + elapsedMs * this.refillPerMs >= this.capacity) {
        this.buckets.delete(k);
      }
    }
    while (this.buckets.size >= this.maxTrackedKeys) {
      const oldestKey = this.buckets.keys().next().value;
      if (oldestKey === undefined) break;
      this.buckets.delete(oldestKey);
    }
  }
}
