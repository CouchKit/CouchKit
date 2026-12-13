import { describe, expect, it } from "vitest";
import {
  MAX_PROTOCOL_VERSION,
  MIN_PROTOCOL_VERSION,
  negotiateProtocolVersion,
  PROTOCOL_MISMATCH_MESSAGE,
  parseTvMessage,
  RELAY_CLOSE_CODES,
  sanitizeCloseCode,
  sanitizeCloseReason,
} from "../src/index.js";

describe("relay wire protocol", () => {
  describe("version range negotiation", () => {
    it("exports protocol v1 bounds", () => {
      expect(MIN_PROTOCOL_VERSION).toBe(1);
      expect(MAX_PROTOCOL_VERSION).toBe(1);
    });

    it("selects the highest overlapping protocol version", () => {
      expect(negotiateProtocolVersion({ proto: 1 })).toEqual({
        ok: true,
        version: 1,
        min: 1,
        max: 1,
      });

      expect(
        negotiateProtocolVersion(
          { proto: 2, min: 1, max: 3 },
          { min: 1, max: 2 },
        ),
      ).toEqual({
        ok: true,
        version: 2,
        min: 1,
        max: 2,
      });

      expect(
        negotiateProtocolVersion(
          { proto: 2, min: 1, max: 2 },
          { min: 1, max: 1 },
        ),
      ).toEqual({
        ok: true,
        version: 1,
        min: 1,
        max: 1,
      });
    });

    it("returns structured protocol_mismatch with upgrade guidance when disjoint", () => {
      const mismatchNewer = negotiateProtocolVersion({
        proto: 99,
        min: 99,
        max: 99,
      });
      expect(mismatchNewer).toEqual({
        ok: false,
        reason: "protocol_mismatch",
        min: 1,
        max: 1,
        message: PROTOCOL_MISMATCH_MESSAGE,
      });
      if (!mismatchNewer.ok) {
        expect(mismatchNewer.message).toContain("update your relay");
        expect(mismatchNewer.message).toContain(
          "npm update @couchkit/relay && wrangler deploy",
        );
      }

      const mismatchOlder = negotiateProtocolVersion(
        { proto: 1, min: 1, max: 1 },
        { min: 2, max: 3 },
      );
      expect(mismatchOlder).toEqual({
        ok: false,
        reason: "protocol_mismatch",
        min: 2,
        max: 3,
        message: PROTOCOL_MISMATCH_MESSAGE,
      });
    });

    it("rejects malformed or inverted client version bounds", () => {
      expect(negotiateProtocolVersion({ proto: 0 }).ok).toBe(false);
      expect(negotiateProtocolVersion({ proto: -1 }).ok).toBe(false);
      expect(negotiateProtocolVersion({ proto: 1.5 }).ok).toBe(false);
      expect(
        negotiateProtocolVersion({ proto: 2, min: 3, max: 1 }),
      ).toMatchObject({
        ok: false,
        reason: "invalid_range",
      });
      expect(
        negotiateProtocolVersion({ proto: 5, min: 1, max: 3 }),
      ).toMatchObject({
        ok: false,
        reason: "invalid_range",
      });
    });
  });

  describe("TV wire message parsing", () => {
    it("parses hello, phone:send, phone:close, and relay:asset frames", () => {
      expect(
        parseTvMessage(
          JSON.stringify({
            t: "hello",
            role: "tv",
            proto: 1,
            min: 1,
            max: 2,
            secret: "sec_123",
          }),
        ),
      ).toEqual({
        t: "hello",
        role: "tv",
        proto: 1,
        min: 1,
        max: 2,
        secret: "sec_123",
      });

      const privatePayload = JSON.stringify({
        t: "m",
        d: { occupant: 3, hand: ["Ah", "Kh"] },
      });
      expect(
        parseTvMessage(
          JSON.stringify({
            t: "phone:send",
            id: "p_01",
            msg: privatePayload,
          }),
        ),
      ).toEqual({
        t: "phone:send",
        id: "p_01",
        msg: privatePayload,
      });

      expect(
        parseTvMessage(
          JSON.stringify({
            t: "phone:close",
            id: "p_01",
            code: 4000,
            reason: "Seat reset",
          }),
        ),
      ).toEqual({
        t: "phone:close",
        id: "p_01",
        code: 4000,
        reason: "Seat reset",
      });

      expect(
        parseTvMessage(
          JSON.stringify({
            t: "relay:asset",
            id: "a_01",
            status: 200,
            contentType: "text/html; charset=utf-8",
            body: "<!doctype html><title>Pad</title>",
          }),
        ),
      ).toEqual({
        t: "relay:asset",
        id: "a_01",
        status: 200,
        contentType: "text/html; charset=utf-8",
        body: "<!doctype html><title>Pad</title>",
      });
    });

    it("rejects malformed JSON and invalid control frames", () => {
      expect(parseTvMessage("{bad json")).toBeNull();
      expect(parseTvMessage("[]")).toBeNull();
      expect(parseTvMessage("null")).toBeNull();
      expect(
        parseTvMessage(
          JSON.stringify({ t: "hello", role: "phone", proto: 1, secret: "x" }),
        ),
      ).toBeNull();
      expect(
        parseTvMessage(
          JSON.stringify({ t: "hello", role: "tv", proto: 1, secret: "" }),
        ),
      ).toBeNull();
      expect(
        parseTvMessage(JSON.stringify({ t: "phone:send", id: "", msg: "{}" })),
      ).toBeNull();
      expect(
        parseTvMessage(
          JSON.stringify({ t: "phone:send", id: "p_1", msg: { raw: false } }),
        ),
      ).toBeNull();
      expect(
        parseTvMessage(
          JSON.stringify({
            t: "relay:asset",
            id: "a_1",
            status: 200.5,
            contentType: "text/html",
            body: "",
          }),
        ),
      ).toBeNull();
      expect(parseTvMessage(JSON.stringify({ t: "unknown" }))).toBeNull();
    });
  });

  describe("WebSocket close frame sanitization", () => {
    it("allows RFC 6455 normal/application codes and falls back on reserved codes", () => {
      expect(sanitizeCloseCode(1000)).toBe(1000);
      expect(sanitizeCloseCode(RELAY_CLOSE_CODES.PROTOCOL_MISMATCH)).toBe(4002);
      expect(sanitizeCloseCode(3999)).toBe(3999);

      expect(sanitizeCloseCode(undefined)).toBe(1000);
      expect(sanitizeCloseCode(1005)).toBe(1000);
      expect(sanitizeCloseCode(1006)).toBe(1000);
      expect(sanitizeCloseCode(1015)).toBe(1000);
      expect(sanitizeCloseCode(5000, 4000)).toBe(4000);
    });

    it("truncates close reasons to <= 123 UTF-8 bytes without broken surrogates", () => {
      expect(sanitizeCloseReason(undefined)).toBe("");
      expect(sanitizeCloseReason("Normal close")).toBe("Normal close");

      const longEmoji = "🎲".repeat(50); // 200 UTF-8 bytes
      const truncated = sanitizeCloseReason(longEmoji);
      expect(new TextEncoder().encode(truncated).byteLength).toBeLessThanOrEqual(
        123,
      );
      expect(truncated).toBe("🎲".repeat(30)); // 30 * 4 = 120 bytes
    });
  });
});
