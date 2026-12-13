import { describe, expect, it } from "vitest";
import {
  ALLOWED_ASSET_CONTENT_TYPES,
  constantTimeEqual,
  DEFAULT_ALLOWED_ASSET_PATHS,
  DEFAULT_MAX_ASSET_BYTES,
  DEFAULT_MAX_MESSAGE_BYTES,
  exceedsUtf8Bytes,
  extractClientIp,
  extractSafeRawRequestPath,
  generateRoomCode,
  generateTvSecret,
  hexToBytes,
  isOriginAllowed,
  isValidRoomCode,
  normalizeAllowedContentType,
  ROOM_CODE_REGEX,
  sha256Bytes,
  sha256Hex,
  TokenBucketLimiter,
  utf8ByteLength,
  validateAssetPath,
  verifyTvSecret,
} from "../src/index.js";

describe("security primitives", () => {
  describe("room code generation & validation", () => {
    it("generates >= 64-bit entropy Crockford uppercase alphanumeric codes matching regex", () => {
      const seen = new Set<string>();
      for (let i = 0; i < 250; i++) {
        const code = generateRoomCode();
        expect(code).toHaveLength(16); // 16 * 5 = 80 bits entropy
        expect(code).toMatch(ROOM_CODE_REGEX);
        expect(isValidRoomCode(code)).toBe(true);
        // Crockford alphabet excludes ambiguous I, L, O, U
        expect(code).not.toMatch(/[ILOU]/);
        seen.add(code);
      }
      expect(seen.size).toBe(250);
    });

    it("supports configurable lengths in [13, 16] (>= 65 bits) and rejects weaker lengths", () => {
      expect(generateRoomCode(13)).toHaveLength(13);
      expect(isValidRoomCode(generateRoomCode(13))).toBe(true);
      expect(() => generateRoomCode(12)).toThrow(RangeError);
      expect(() => generateRoomCode(17)).toThrow(RangeError);
    });

    it("strictly validates room codes before Durable Object lookup", () => {
      expect(isValidRoomCode("ABCDEFGHIJ")).toBe(true);
      expect(isValidRoomCode("0123456789ABCDEF")).toBe(true);

      expect(isValidRoomCode("")).toBe(false);
      expect(isValidRoomCode("ABCDEFGHI")).toBe(false); // 9 chars < 10
      expect(isValidRoomCode("0123456789ABCDEFG")).toBe(false); // 17 chars > 16
      expect(isValidRoomCode("abcdefghij")).toBe(false); // lowercase
      expect(isValidRoomCode("ABCDE-FGHIJ")).toBe(false);
      expect(isValidRoomCode("../ABCDEFGH")).toBe(false);
      expect(isValidRoomCode("ABCDEFGHIJ ")).toBe(false);
    });
  });

  describe("tvSecret generation, SHA-256 hashing & constant-time compare", () => {
    it("generates 256-bit base64url secrets and verifies against SHA-256 hash", async () => {
      const secretA = generateTvSecret();
      const secretB = generateTvSecret();
      expect(secretA).not.toBe(secretB);
      expect(secretA).toMatch(/^[A-Za-z0-9_-]{43}$/);

      const hashA = await sha256Hex(secretA);
      expect(hashA).toMatch(/^[0-9a-f]{64}$/);

      expect(await verifyTvSecret(secretA, hashA)).toBe(true);
      expect(await verifyTvSecret(secretB, hashA)).toBe(false);
      expect(await verifyTvSecret(`${secretA}x`, hashA)).toBe(false);
      expect(await verifyTvSecret(secretA, "not-valid-hex")).toBe(false);
      expect(await verifyTvSecret(secretA, "0011")).toBe(false);
    });

    it("compares byte arrays in constant time across all positions and lengths", async () => {
      const digest = await sha256Bytes("couchkit-secret");
      const clone = new Uint8Array(digest);
      expect(constantTimeEqual(digest, clone)).toBe(true);

      for (const idx of [0, 15, 31]) {
        const flipped = new Uint8Array(digest);
        flipped[idx] = (flipped[idx] ?? 0) ^ 0x01;
        expect(constantTimeEqual(digest, flipped)).toBe(false);
      }

      expect(constantTimeEqual(new Uint8Array(0), new Uint8Array(0))).toBe(
        true,
      );
      expect(
        constantTimeEqual(new Uint8Array([1, 2, 3]), new Uint8Array([1, 2])),
      ).toBe(false);
      expect(hexToBytes("zz")).toBeNull();
      expect(hexToBytes("abc")).toBeNull();
    });
  });

  describe("asset path allowlist & raw URL traversal defenses", () => {
    it("accepts exact allowlisted paths", () => {
      for (const path of DEFAULT_ALLOWED_ASSET_PATHS) {
        expect(validateAssetPath(path)).toEqual({ ok: true, path });
      }
      expect(validateAssetPath("/custom.css", ["/custom.css"])).toEqual({
        ok: true,
        path: "/custom.css",
      });
    });

    it("rejects traversal, encoding, double slashes, control chars, query strings, and schemes", () => {
      const unsafeInputs = [
        "",
        "pad",
        "/../pad",
        "/pad/..",
        "/pad/../couchkit-phone.js",
        "/%2e%2e/pad",
        "/pad%20",
        "//pad",
        "/pad//extra",
        "/\\pad",
        "/pad?token=1",
        "/pad#frag",
        "https://evil.example/pad",
        "/http:pad",
        "/pad\r\nX-Injected: 1",
        "/pad\x00",
        "/pad ",
      ];
      for (const bad of unsafeInputs) {
        const res = validateAssetPath(bad);
        expect(res).toEqual({ ok: false, reason: "unsafe_syntax" });
      }

      expect(validateAssetPath("/tv")).toEqual({
        ok: false,
        reason: "not_allowed",
      });
      expect(validateAssetPath("/etc/passwd")).toEqual({
        ok: false,
        reason: "not_allowed",
      });
    });

    it("catches un-normalized raw request URLs before WHATWG URL collapses .. segments", () => {
      expect(
        extractSafeRawRequestPath("https://relay.example/r/ABCDEFGHIJ/pad"),
      ).toEqual({
        ok: true,
        rawPath: "/r/ABCDEFGHIJ/pad",
      });

      const badUrls = [
        "https://relay.example/r/ABCDEFGHIJ/../pad",
        "https://relay.example/r/ABCDEFGHIJ/foo/../pad",
        "https://relay.example/r/ABCDEFGHIJ/%2e%2e/pad",
        "https://relay.example/r/ABCDEFGHIJ//pad",
        "https://relay.example/r/ABCDEFGHIJ/pad?foo=bar",
        "https://relay.example/r/ABCDEFGHIJ/pad#frag",
        "https://relay.example/r/ABCDEFGHIJ/\\pad",
      ];
      for (const u of badUrls) {
        expect(extractSafeRawRequestPath(u)).toEqual({ ok: false });
      }
    });
  });

  describe("Content-Type allowlist", () => {
    it("allows strictly listed MIME types with optional charset=utf-8", () => {
      for (const mime of ALLOWED_ASSET_CONTENT_TYPES) {
        expect(normalizeAllowedContentType(mime)).toBe(mime);
        expect(normalizeAllowedContentType(`${mime}; charset=utf-8`)).toBe(
          `${mime}; charset=utf-8`,
        );
        expect(
          normalizeAllowedContentType(`  ${mime.toUpperCase()} ; CHARSET=UTF-8 `),
        ).toBe(`${mime}; charset=utf-8`);
      }
    });

    it("rejects unlisted MIME types, unexpected parameters, and header injection", () => {
      const disallowed = [
        "",
        "text/plain",
        "text/plain; charset=utf-8",
        "application/json",
        "application/octet-stream",
        "application/wasm",
        "image/jpeg",
        "text/html; charset=iso-8859-1",
        "text/html; charset=utf-8; extra=1",
        "text/html\r\nX-Evil: 1",
        "text/html\x00",
      ];
      for (const ct of disallowed) {
        expect(normalizeAllowedContentType(ct)).toBeNull();
      }
    });
  });

  describe("WebSocket Origin validation", () => {
    const reqUrl = new URL("https://relay.couchkit.example/r/ABCDEFGHIJ/ws");

    it("allows absent Origin (native Swift client), same-origin, and explicit allowedOrigins", () => {
      expect(isOriginAllowed(null, reqUrl)).toBe(true);
      expect(isOriginAllowed("https://relay.couchkit.example", reqUrl)).toBe(
        true,
      );
      expect(
        isOriginAllowed("https://play.couchkit.io", reqUrl, [
          "https://play.couchkit.io",
        ]),
      ).toBe(true);
    });

    it("rejects cross-origin, null-string origin, non-http(s) schemes, and malformed values", () => {
      expect(isOriginAllowed("https://evil.example", reqUrl)).toBe(false);
      expect(isOriginAllowed("http://relay.couchkit.example", reqUrl)).toBe(
        false,
      );
      expect(
        isOriginAllowed("https://relay.couchkit.example:8443", reqUrl),
      ).toBe(false);
      expect(isOriginAllowed("null", reqUrl)).toBe(false);
      expect(isOriginAllowed("", reqUrl)).toBe(false);
      expect(isOriginAllowed("file:///Users/test/index.html", reqUrl)).toBe(
        false,
      );
      expect(isOriginAllowed("not a url", reqUrl)).toBe(false);
    });
  });

  describe("token-bucket rate limiter & size helpers", () => {
    it("enforces burst capacity, refills over time, and bounds tracked key count", () => {
      let now = 1_000;
      const limiter = new TokenBucketLimiter(
        { capacity: 3, refillPerSecond: 2, maxTrackedKeys: 4 },
        () => now,
      );

      expect(limiter.consume("ip-1")).toBe(true);
      expect(limiter.consume("ip-1")).toBe(true);
      expect(limiter.consume("ip-1")).toBe(true);
      expect(limiter.consume("ip-1")).toBe(false);

      // Independent key has its own bucket
      expect(limiter.consume("ip-2")).toBe(true);

      // Advance 500ms -> +1 token
      now += 500;
      expect(limiter.consume("ip-1")).toBe(true);
      expect(limiter.consume("ip-1")).toBe(false);

      // Bounded key tracking under churn
      for (let i = 0; i < 20; i++) {
        limiter.consume(`churn-${i}`);
      }
      expect(limiter.trackedKeyCount).toBeLessThanOrEqual(4);
    });

    it("computes exact UTF-8 byte caps and extracts CF-Connecting-IP safely", () => {
      expect(DEFAULT_MAX_MESSAGE_BYTES).toBe(65_536);
      expect(DEFAULT_MAX_ASSET_BYTES).toBe(524_288);

      const emoji = "🎮".repeat(16_384); // 4 UTF-8 bytes each = 65,536 bytes
      expect(utf8ByteLength(emoji)).toBe(65_536);
      expect(exceedsUtf8Bytes(emoji, 65_536)).toBe(false);
      expect(exceedsUtf8Bytes(`${emoji}a`, 65_536)).toBe(true);

      const reqWithCf = new Request("https://relay.example/room", {
        headers: {
          "CF-Connecting-IP": "203.0.113.42",
          "X-Forwarded-For": "198.51.100.99",
        },
      });
      expect(extractClientIp(reqWithCf)).toBe("203.0.113.42");

      const reqWithoutCf = new Request("https://relay.example/room", {
        headers: { "X-Forwarded-For": "198.51.100.99" },
      });
      expect(extractClientIp(reqWithoutCf)).toBe("unknown");
    });
  });
});
