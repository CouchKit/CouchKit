import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import JavaScriptCore
import zlib
@testable import CouchKit

/// Web platform shims added to `couchkit-shim.js` so Three.js `GLTFLoader` (and standard web libraries) run on
/// JavaScriptCore without polyfills:
///   - `TextDecoder` / `TextEncoder` (WHATWG UTF-8, BOM, fatal, streaming, subarrays, `encodeInto`)
///   - `AbortController` / `AbortSignal` (`abort`, `any`, `throwIfAborted`, `onabort`, `{ once, signal }`)
///   - `self` global alias
///   - `Blob` (`size`, `type`, `slice`, `arrayBuffer`, `bytes`, `text`)
///   - `URL` + `URL.createObjectURL` / `URL.revokeObjectURL` (preserving any host `URL` constructor)
///   - local `fetch` (`blob:` and `data:` URLs only; network URLs reject)
///   - embedded PNG decoding from `blob:` URLs via `HTMLImageElement` (`createElementNS`) and `createImageBitmap(blob)`
final class CouchWebAPIShimTests: XCTestCase {
    private var ctx: JSContext!
    private var engine: CouchCanvasEngine!
    private var exceptions: [String] = []

    override func setUpWithError() throws {
        ctx = JSContext()!
        exceptions = []
        ctx.exceptionHandler = { [weak self] _, exc in self?.exceptions.append(exc?.toString() ?? "unknown") }
        engine = CouchCanvasEngine(prefersIOSurface: false)
        engine.install(into: ctx)
        ctx.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        XCTAssertEqual(exceptions, [], "Shim evaluation failed")
    }

    override func tearDown() {
        XCTAssertEqual(exceptions, [], "Unexpected JS exceptions")
        ctx = nil
        engine = nil
    }

    @discardableResult
    private func js(_ script: String, file: StaticString = #filePath, line: UInt = #line) -> JSValue {
        let before = exceptions.count
        let v = ctx.evaluateScript(script)!
        if exceptions.count > before {
            XCTFail("JS exception: \(exceptions[before...].joined(separator: "; "))", file: file, line: line)
            exceptions.removeSubrange(before...)
        }
        return v
    }

    private func json(_ script: String, file: StaticString = #filePath, line: UInt = #line) -> [String: Any] {
        let raw = js("JSON.stringify((function(){ \(script) })())", file: file, line: line).toString()!
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            XCTFail("Expected JSON object, got: \(raw)", file: file, line: line)
            return [:]
        }
        return obj
    }

    static func pngBytes(width: Int, height: Int, pixels: [UInt8], space: CGColorSpace) throws -> [UInt8] {
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let image = try XCTUnwrap(CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return [UInt8](out as Data)
    }

    // MARK: - TextDecoder / TextEncoder

    func testTextDecoderAndTextEncoderUTF8RoundTripAndEdgeCases() {
        let r = json("""
        const enc = new TextEncoder();
        const dec = new TextDecoder();
        const decKeepBom = new TextDecoder('UTF-8', { ignoreBOM: true });
        const decFatal = new TextDecoder(' unicode-1-1-utf-8 ', { fatal: true });

        // Round-trip: ASCII, 2-byte, 3-byte, 4-byte astral emoji.
        const sample = 'héllo ✓ 🚀';
        const encoded = enc.encode(sample);
        const decoded = dec.decode(encoded);

        // Subarray with non-zero byteOffset & byteLength + DataView + ArrayBuffer.
        const padded = new Uint8Array(encoded.length + 6);
        padded.fill(0x58);
        padded.set(encoded, 3);
        const subDecoded = dec.decode(padded.subarray(3, 3 + encoded.length));
        const dvDecoded = dec.decode(new DataView(padded.buffer, 3, encoded.length));
        const abDecoded = dec.decode(encoded.buffer);
        const emptyDecoded = dec.decode();

        // BOM stripping vs ignoreBOM: true, plus mid-stream BOM preservation and reset across calls.
        const withBom = new Uint8Array([0xEF, 0xBB, 0xBF, 0x68, 0x69]);
        const bomStripped = dec.decode(withBom);
        const bomKept = decKeepBom.decode(withBom);
        const midBom = dec.decode(new Uint8Array([0x61, 0xEF, 0xBB, 0xBF, 0x62]));
        const twoBoms = dec.decode(new Uint8Array([0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF]));

        // Streaming decode across 3-byte, 4-byte, and split BOM boundaries.
        const streamDec = new TextDecoder();
        const s1 = streamDec.decode(new Uint8Array([0xEF, 0xBB]), { stream: true });
        const s2 = streamDec.decode(new Uint8Array([0xBF, 0xE2]), { stream: true });
        const s3 = streamDec.decode(new Uint8Array([0x9C]), { stream: true });
        const s4 = streamDec.decode(new Uint8Array([0x93, 0xF0, 0x9F]), { stream: true });
        const s5 = streamDec.decode(new Uint8Array([0x9A, 0x80]), { stream: false });

        // Trailing truncated sequence flushed on non-streaming decode().
        const truncDec = new TextDecoder();
        const t1 = truncDec.decode(new Uint8Array([0xE2, 0x9C]), { stream: true });
        const t2 = truncDec.decode();

        // Invalid UTF-8 sequences: overlong, surrogate, > U+10FFFF, maximal subpart rewind.
        const badOverlong2 = dec.decode(new Uint8Array([0xC0, 0xAF]));
        const badOverlong3 = dec.decode(new Uint8Array([0xE0, 0x80, 0xAF]));
        const badOverlong4 = dec.decode(new Uint8Array([0xF0, 0x80, 0x80, 0xAF]));
        const badSurrogate = dec.decode(new Uint8Array([0xED, 0xA0, 0x80]));
        const badOverflow = dec.decode(new Uint8Array([0xF4, 0x90, 0x80, 0x80]));
        const badRewind = dec.decode(new Uint8Array([0xE2, 0x9C, 0x41]));

        const catchName = (fn) => { try { fn(); return 'none'; } catch (e) { return e.name; } };
        const fatalErrors = [
          catchName(() => decFatal.decode(new Uint8Array([0xC0, 0xAF]))),
          catchName(() => decFatal.decode(new Uint8Array([0xE0, 0x80, 0xAF]))),
          catchName(() => decFatal.decode(new Uint8Array([0xED, 0xA0, 0x80]))),
          catchName(() => decFatal.decode(new Uint8Array([0xF4, 0x90, 0x80, 0x80]))),
          catchName(() => decFatal.decode(new Uint8Array([0xE2, 0x9C]))),
        ];
        // Fatal decoder must recover cleanly after throwing.
        const fatalRecovered = decFatal.decode(enc.encode('ok'));
        const badLabel = catchName(() => new TextDecoder('latin1'));

        // TextEncoder lone surrogates -> U+FFFD (EF BF BD).
        const loneHigh = Array.from(enc.encode('\\uD800a'));
        const loneLow = Array.from(enc.encode('\\uDC00'));
        const reversed = Array.from(enc.encode('\\uDC00\\uD800'));

        // encodeInto exact fit, truncation before multi-byte, astral read=2, subarray target.
        const dstSmall = new Uint8Array(5); // 'h' (1) + 'é' (2) + 'l' (1) + 'l' (1) = 5
        const rSmall = enc.encodeInto('héllo', dstSmall);
        const dstTrunc = new Uint8Array(4); // 'a' (1) + '✓' (3) = 4; stops before '🚀' (4)
        const rTrunc = enc.encodeInto('a✓🚀', dstTrunc);
        const dstAstral = new Uint8Array(6); // '🚀' (4, read 2) + 'x' (1, read 1) = 5; stops before 'é' (2)
        const rAstral = enc.encodeInto('🚀xé', dstAstral);
        const backing = new Uint8Array(10);
        backing.fill(0xAA);
        const subDst = backing.subarray(2, 6);
        const rSub = enc.encodeInto('🚀', subDst);
        const badEncodeInto = catchName(() => enc.encodeInto('hi', new Int8Array(4)));

        return {
          encEncoding: enc.encoding,
          decEncoding: dec.encoding,
          decFlags: [dec.fatal, dec.ignoreBOM, decKeepBom.ignoreBOM, decFatal.fatal],
          decoded, subDecoded, dvDecoded, abDecoded, emptyDecoded,
          bomStripped, bomKeptCode0: bomKept.charCodeAt(0), bomKeptLen: bomKept.length,
          midBomCodes: [midBom.charCodeAt(0), midBom.charCodeAt(1), midBom.charCodeAt(2)],
          twoBomsCodes: Array.from(twoBoms, (c) => c.charCodeAt(0)),
          streamParts: [s1, s2, s3, s4, s5],
          truncParts: [t1, t2],
          badCounts: [
            badOverlong2 === '\\uFFFD\\uFFFD',
            badOverlong3 === '\\uFFFD\\uFFFD\\uFFFD',
            badOverlong4 === '\\uFFFD\\uFFFD\\uFFFD\\uFFFD',
            badSurrogate === '\\uFFFD\\uFFFD\\uFFFD',
            badOverflow === '\\uFFFD\\uFFFD\\uFFFD\\uFFFD',
            badRewind === '\\uFFFDA',
          ],
          fatalErrors, fatalRecovered, badLabel,
          loneHigh, loneLow, reversed,
          rSmall, smallBytes: Array.from(dstSmall),
          rTrunc, truncBytes: Array.from(dstTrunc),
          rAstral, astralBytes: Array.from(dstAstral.subarray(0, rAstral.written)),
          rSub, backingBytes: Array.from(backing),
          badEncodeInto,
        };
        """)

        XCTAssertEqual(r["encEncoding"] as? String, "utf-8")
        XCTAssertEqual(r["decEncoding"] as? String, "utf-8")
        XCTAssertEqual(r["decFlags"] as? [Bool], [false, false, true, true])
        XCTAssertEqual(r["decoded"] as? String, "héllo ✓ 🚀")
        XCTAssertEqual(r["subDecoded"] as? String, "héllo ✓ 🚀")
        XCTAssertEqual(r["dvDecoded"] as? String, "héllo ✓ 🚀")
        XCTAssertEqual(r["abDecoded"] as? String, "héllo ✓ 🚀")
        XCTAssertEqual(r["emptyDecoded"] as? String, "")
        XCTAssertEqual(r["bomStripped"] as? String, "hi")
        XCTAssertEqual(r["bomKeptCode0"] as? Int, 0xFEFF)
        XCTAssertEqual(r["bomKeptLen"] as? Int, 3)
        XCTAssertEqual(r["midBomCodes"] as? [Int], [0x61, 0xFEFF, 0x62])
        XCTAssertEqual(r["twoBomsCodes"] as? [Int], [0xFEFF])
        XCTAssertEqual(r["streamParts"] as? [String], ["", "", "", "✓", "🚀"])
        XCTAssertEqual(r["truncParts"] as? [String], ["", "\u{FFFD}"])
        XCTAssertEqual(r["badCounts"] as? [Bool], [true, true, true, true, true, true])
        XCTAssertEqual(r["fatalErrors"] as? [String], ["TypeError", "TypeError", "TypeError", "TypeError", "TypeError"])
        XCTAssertEqual(r["fatalRecovered"] as? String, "ok")
        XCTAssertEqual(r["badLabel"] as? String, "RangeError")
        XCTAssertEqual(r["loneHigh"] as? [Int], [0xEF, 0xBF, 0xBD, 0x61])
        XCTAssertEqual(r["loneLow"] as? [Int], [0xEF, 0xBF, 0xBD])
        XCTAssertEqual(r["reversed"] as? [Int], [0xEF, 0xBF, 0xBD, 0xEF, 0xBF, 0xBD])

        let rSmall = r["rSmall"] as? [String: Int]
        XCTAssertEqual(rSmall?["read"], 4)
        XCTAssertEqual(rSmall?["written"], 5)
        XCTAssertEqual(r["smallBytes"] as? [Int], [0x68, 0xC3, 0xA9, 0x6C, 0x6C])

        let rTrunc = r["rTrunc"] as? [String: Int]
        XCTAssertEqual(rTrunc?["read"], 2)
        XCTAssertEqual(rTrunc?["written"], 4)
        XCTAssertEqual(r["truncBytes"] as? [Int], [0x61, 0xE2, 0x9C, 0x93])

        let rAstral = r["rAstral"] as? [String: Int]
        XCTAssertEqual(rAstral?["read"], 3)
        XCTAssertEqual(rAstral?["written"], 5)
        XCTAssertEqual(r["astralBytes"] as? [Int], [0xF0, 0x9F, 0x9A, 0x80, 0x78])

        let rSub = r["rSub"] as? [String: Int]
        XCTAssertEqual(rSub?["read"], 2)
        XCTAssertEqual(rSub?["written"], 4)
        XCTAssertEqual(r["backingBytes"] as? [Int], [0xAA, 0xAA, 0xF0, 0x9F, 0x9A, 0x80, 0xAA, 0xAA, 0xAA, 0xAA])
        XCTAssertEqual(r["badEncodeInto"] as? String, "TypeError")
    }

    // MARK: - AbortController / AbortSignal

    func testAbortControllerAndAbortSignal() {
        let r = json("""
        const ac = new AbortController();
        const sig = ac.signal;
        const events = [];
        sig.onabort = (e) => events.push('onabort:' + e.type + ':' + (e.target === sig));
        const removed = () => events.push('removed');
        sig.addEventListener('abort', removed);
        sig.removeEventListener('abort', removed);
        sig.addEventListener('abort', () => events.push('once'), { once: true });

        const cleanupAC = new AbortController();
        sig.addEventListener('abort', () => events.push('cleaned'), { signal: cleanupAC.signal });
        cleanupAC.abort();

        const beforeAborted = sig.aborted;
        const beforeReasonUndef = sig.reason === undefined;
        sig.throwIfAborted(); // should not throw

        ac.abort();
        ac.abort('ignored-second'); // second abort must be a no-op

        let thrownName = null;
        try { sig.throwIfAborted(); } catch (e) { thrownName = e && e.name; }

        // Custom reasons (including falsy 0 and null) and AbortSignal.abort.
        const acZero = new AbortController();
        acZero.abort(0);
        const preDefault = AbortSignal.abort();
        const preCustom = AbortSignal.abort('stop');

        // AbortSignal.any (live & pre-aborted).
        const a1 = new AbortController(), a2 = new AbortController();
        const combined = AbortSignal.any([a1.signal, a2.signal]);
        let combinedFired = 0;
        combined.addEventListener('abort', () => { combinedFired++; });
        a2.abort('from-a2');
        a1.abort('from-a1');
        const preAny = AbortSignal.any([new AbortController().signal, preCustom]);

        let illegalCtor = 'none';
        try { new AbortSignal(); } catch (e) { illegalCtor = e.name; }

        return {
          isSignal: sig instanceof AbortSignal,
          beforeAborted,
          beforeReasonUndef,
          afterAborted: sig.aborted,
          reasonName: sig.reason && sig.reason.name,
          thrownName,
          events,
          zeroReason: acZero.signal.reason,
          preDefault: [preDefault.aborted, preDefault.reason && preDefault.reason.name],
          preCustom: [preCustom.aborted, preCustom.reason],
          combined: [combined.aborted, combined.reason, combinedFired],
          preAny: [preAny.aborted, preAny.reason],
          illegalCtor,
        };
        """)

        XCTAssertEqual(r["isSignal"] as? Bool, true)
        XCTAssertEqual(r["beforeAborted"] as? Bool, false)
        XCTAssertEqual(r["beforeReasonUndef"] as? Bool, true)
        XCTAssertEqual(r["afterAborted"] as? Bool, true)
        XCTAssertEqual(r["reasonName"] as? String, "AbortError")
        XCTAssertEqual(r["thrownName"] as? String, "AbortError")
        XCTAssertEqual(r["events"] as? [String], ["onabort:abort:true", "once"])
        XCTAssertEqual(r["zeroReason"] as? Int, 0)
        XCTAssertEqual(r["preDefault"] as? [AnyHashable], [AnyHashable(true), AnyHashable("AbortError")])
        XCTAssertEqual(r["preCustom"] as? [AnyHashable], [AnyHashable(true), AnyHashable("stop")])
        XCTAssertEqual(r["combined"] as? [AnyHashable], [AnyHashable(true), AnyHashable("from-a2"), AnyHashable(1)])
        XCTAssertEqual(r["preAny"] as? [AnyHashable], [AnyHashable(true), AnyHashable("stop")])
        XCTAssertEqual(r["illegalCtor"] as? String, "TypeError")
    }

    // MARK: - self, Blob, URL.createObjectURL / revokeObjectURL

    func testSelfBlobAndObjectURL() {
        js("""
        var asyncOut = null;
        (async function () {
          const raw = new Uint8Array([10, 20, 65, 66, 67, 30]);
          const sub = raw.subarray(2, 5); // 'ABC'
          const b1 = new Blob(['hé', sub, new DataView(raw.buffer, 2, 1)], { type: 'Text/Plain; charset=UTF-8' });
          // Mutating the source buffer must NOT mutate the Blob.
          raw.fill(0);

          const b2 = new Blob([b1, '!'], { type: 'invalid\\n' });
          const sliced = b1.slice(-3, undefined, 'Application/Octet-Stream');
          const emptySlice = b1.slice(5, 2);

          const ab = await b1.arrayBuffer();
          new Uint8Array(ab)[0] = 0; // mutating returned copy must not mutate b1
          const bytesAgain = await b1.bytes();
          const text = await b1.text();
          const slicedText = await sliced.text();
          const bomText = await new Blob([new Uint8Array([0xEF, 0xBB, 0xBF, 0x6F, 0x6B])]).text();

          const url = self.URL.createObjectURL(b1);
          const parsedBlob = new URL(url);
          const parsedRel = new URL('tex.png', 'https://example.com:8443/models/crate.gltf?v=1#top');
          let badObjUrl = 'none', badUrlCtor = 'none';
          try { URL.createObjectURL({}); } catch (e) { badObjUrl = e.name; }
          try { new URL('not a url'); } catch (e) { badUrlCtor = e.name; }

          asyncOut = {
            selfMatches: self === globalThis && self === window,
            b1Size: b1.size,
            b1Type: b1.type,
            b2Size: b2.size,
            b2Type: b2.type,
            slicedSize: sliced.size,
            slicedType: sliced.type,
            emptySliceSize: emptySlice.size,
            firstBytePreserved: bytesAgain[0] === 0x68,
            text,
            slicedText,
            bomText,
            urlStartsBlob: url.indexOf('blob:') === 0,
            parsedBlobProtocol: parsedBlob.protocol,
            parsedRelHref: parsedRel.href,
            parsedRelOrigin: parsedRel.origin,
            badObjUrl,
            badUrlCtor,
          };
          URL.revokeObjectURL(url);
        })().catch((e) => { out = { error: String(e) + ' ' + ((e && e.stack) || '') }; });
        """)
        let r = json("return asyncOut;")
        XCTAssertEqual(r["selfMatches"] as? Bool, true)
        XCTAssertEqual(r["b1Size"] as? Int, 7) // 'h'(1) + 'é'(2) + 'ABC'(3) + 'A'(1)
        XCTAssertEqual(r["b1Type"] as? String, "text/plain; charset=utf-8")
        XCTAssertEqual(r["b2Size"] as? Int, 8)
        XCTAssertEqual(r["b2Type"] as? String, "")
        XCTAssertEqual(r["slicedSize"] as? Int, 3)
        XCTAssertEqual(r["slicedType"] as? String, "application/octet-stream")
        XCTAssertEqual(r["emptySliceSize"] as? Int, 0)
        XCTAssertEqual(r["firstBytePreserved"] as? Bool, true)
        XCTAssertEqual(r["text"] as? String, "héABCA")
        XCTAssertEqual(r["slicedText"] as? String, "BCA")
        XCTAssertEqual(r["bomText"] as? String, "ok")
        XCTAssertEqual(r["urlStartsBlob"] as? Bool, true)
        XCTAssertEqual(r["parsedBlobProtocol"] as? String, "blob:")
        XCTAssertEqual(r["parsedRelHref"] as? String, "https://example.com:8443/models/tex.png")
        XCTAssertEqual(r["parsedRelOrigin"] as? String, "https://example.com:8443")
        XCTAssertEqual(r["badObjUrl"] as? String, "TypeError")
        XCTAssertEqual(r["badUrlCtor"] as? String, "TypeError")
    }

    /// If a host already provides a `URL` constructor (e.g., future JSC), the shim preserves it and only attaches
    /// `createObjectURL` / `revokeObjectURL`.
    func testShimPreservesExistingHostURLConstructor() throws {
        let fresh = JSContext()!
        var freshErrors: [String] = []
        fresh.exceptionHandler = { _, exc in freshErrors.append(exc?.toString() ?? "unknown") }
        let localEngine = CouchCanvasEngine(prefersIOSurface: false)
        localEngine.install(into: fresh)
        fresh.evaluateScript("function HostURL(s) { this.href = 'host:' + s; } globalThis.URL = HostURL;")
        fresh.evaluateScript(try XCTUnwrap(CouchKitResources.loadBundledShim()))
        XCTAssertEqual(freshErrors, [])
        let ok = fresh.evaluateScript("""
        (function () {
          const preserved = URL === HostURL && new URL('x').href === 'host:x';
          const u = URL.createObjectURL(new Blob(['hi']));
          URL.revokeObjectURL(u);
          return preserved && typeof u === 'string' && u.startsWith('blob:');
        })()
        """)?.toBool()
        XCTAssertEqual(ok, true)
    }

    // MARK: - Embedded PNG via blob: URL (HTMLImageElement + createImageBitmap + fetch)

    func testBlobImageLoadingBothPathsAndGLBEndToEnd() throws {
        let srgbPx: [UInt8] = [
            255, 0, 0, 255,    0, 255, 0, 255,
            0, 0, 255, 255,    255, 255, 0, 255,
        ]
        let srgbPng = try Self.pngBytes(width: 2, height: 2, pixels: srgbPx, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)))
        let p3Px: [UInt8] = [200, 60, 30, 255]
        let p3Png = try Self.pngBytes(width: 1, height: 1, pixels: p3Px, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3)))
        // Verify blob: decoding is not capped at the 512 px data-URL limit.
        let widePx = [UInt8](repeating: 255, count: 600 * 2 * 4)
        let widePng = try Self.pngBytes(width: 600, height: 2, pixels: widePx, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)))

        let beforeOffscreen = engine.metrics().offscreenCount

        js("""
        var srgbBytes = new Uint8Array([\(srgbPng.map(String.init).joined(separator: ","))]);
        var p3Bytes = new Uint8Array([\(p3Png.map(String.init).joined(separator: ","))]);
        var wideBytes = new Uint8Array([\(widePng.map(String.init).joined(separator: ","))]);
        var out = null;

        function readPx(id, w, h) {
          const d = new Uint8Array(w * h * 4);
          __CK_C_GET_IMG(id, d, 0, 0, w, h);
          return Array.from(d);
        }

        function buildMinimalGLB(png) {
          const jsonObj = {
            asset: { version: '2.0', generator: 'héllo ✓' },
            images: [{ bufferView: 0, mimeType: 'image/png' }],
            bufferViews: [{ buffer: 0, byteOffset: 0, byteLength: png.length }],
            buffers: [{ byteLength: png.length }],
          };
          const jsonBytes = new TextEncoder().encode(JSON.stringify(jsonObj));
          const jsonLen = (jsonBytes.length + 3) & ~3;
          const binLen = (png.length + 3) & ~3;
          const glb = new Uint8Array(12 + 8 + jsonLen + 8 + binLen);
          const dv = new DataView(glb.buffer);
          dv.setUint32(0, 0x46546C67, true);
          dv.setUint32(4, 2, true);
          dv.setUint32(8, glb.length, true);
          dv.setUint32(12, jsonLen, true);
          dv.setUint32(16, 0x4E4F534A, true);
          glb.fill(0x20, 20, 20 + jsonLen);
          glb.set(jsonBytes, 20);
          const binStart = 20 + jsonLen;
          dv.setUint32(binStart, binLen, true);
          dv.setUint32(binStart + 4, 0x004E4942, true);
          glb.set(png, binStart + 8);
          return glb.buffer;
        }

        (async function () {
          // 1. Parse GLB using TextDecoder (magic + JSON chunk with UTF-8), AbortController, self.URL, Blob.
          const glb = buildMinimalGLB(srgbBytes);
          const td = new TextDecoder();
          const magic = td.decode(new Uint8Array(glb, 0, 4));
          const dv = new DataView(glb);
          const jsonLen = dv.getUint32(12, true);
          const meta = JSON.parse(td.decode(new Uint8Array(glb, 20, jsonLen)));
          const binOff = 20 + jsonLen + 8;
          const bv = meta.bufferViews[0];
          const pngSlice = new Uint8Array(glb, binOff + bv.byteOffset, bv.byteLength);

          const blob = new Blob([pngSlice], { type: meta.images[0].mimeType });
          const blobUrl = (self.URL || self.webkitURL).createObjectURL(blob);

          // 2. Path A (ImageLoader): document.createElementNS('http://www.w3.org/1999/xhtml', 'img') + blob URL.
          const imgA = await new Promise((resolve, reject) => {
            const el = document.createElementNS('http://www.w3.org/1999/xhtml', 'img');
            el.addEventListener('load', function onLoad() {
              el.removeEventListener('load', onLoad, false);
              resolve(el);
            }, false);
            el.addEventListener('error', reject, false);
            el.src = blobUrl;
          });
          const imgAPixels = readPx(imgA.__imgId, 2, 2);

          // Draw Path A image onto a 2D canvas.
          const c2d = document.createElement('canvas');
          c2d.width = 2; c2d.height = 2;
          c2d.getContext('2d').drawImage(imgA, 0, 0);
          const drawn2D = Array.from(c2d.getContext('2d').getImageData(0, 0, 2, 2).data);
          c2d.width = 0; c2d.height = 0;

          // 3. Path B (ImageBitmapLoader): fetch(blobUrl, { signal }) -> res.blob() -> createImageBitmap(blob, opts).
          const ac = new AbortController();
          const res = await fetch(blobUrl, { signal: ac.signal });
          const fetchedBlob = await res.blob();
          const bitmap = await createImageBitmap(fetchedBlob, { premultiplyAlpha: 'none', colorSpaceConversion: 'none' });
          const bitmapPixels = readPx(bitmap._id, 2, 2);
          const flipped = await createImageBitmap(fetchedBlob, { imageOrientation: 'flipY' });
          const flippedPixels = readPx(flipped._id, 2, 2);

          // 4. Display P3 raw decode: works for BOTH createImageBitmap(blob, { colorSpaceConversion: 'none' })
          //    and HTMLImageElement.__rawImgId() EVEN AFTER URL.revokeObjectURL().
          const p3Blob = new Blob([p3Bytes], { type: 'image/png' });
          const p3Url = URL.createObjectURL(p3Blob);
          const p3Img = document.createElementNS('http://www.w3.org/1999/xhtml', 'img');
          p3Img.src = p3Url;
          URL.revokeObjectURL(p3Url);
          const p3ImgRawAfterRevoke = readPx(p3Img.__rawImgId(), 1, 1);
          const p3BmpRaw = await createImageBitmap(p3Blob, { colorSpaceConversion: 'none' });
          const p3BmpRawPixels = readPx(p3BmpRaw._id, 1, 1);
          const p3BmpConv = await createImageBitmap(p3Blob);
          const p3BmpConvPixels = readPx(p3BmpConv._id, 1, 1);

          // 5. High-res (>512px) PNG via blob URL keeps full dimensions.
          const wideBlob = new Blob([wideBytes], { type: 'image/png' });
          const wideUrl = URL.createObjectURL(wideBlob);
          const wideImg = new Image();
          wideImg.src = wideUrl;
          const wideBmp = await createImageBitmap(wideBlob);
          const wideDims = [wideImg.naturalWidth, wideImg.naturalHeight, wideBmp.width, wideBmp.height];
          URL.revokeObjectURL(wideUrl);

          // 6. Revoking blobUrl prevents new loads / fetches, and fetch handles data: URLs & rejects network/aborted.
          URL.revokeObjectURL(blobUrl);
          const revokedImgErrored = await new Promise((resolve) => {
            const el = new Image();
            el.onload = () => resolve(false);
            el.onerror = () => resolve(true);
            el.src = blobUrl;
          });
          const rejectName = async (p) => { try { await p; return 'none'; } catch (e) { return e && e.name; } };
          const fetchRevokedErr = await rejectName(fetch(blobUrl));
          const fetchNetErr = await rejectName(fetch('https://example.com/model.glb'));
          const abortedAC = new AbortController();
          abortedAC.abort();
          const fetchAbortErr = await rejectName(fetch('data:text/plain,ok', { signal: abortedAC.signal }));
          const dataRes = await fetch('data:application/json;base64,eyJuIjo0Mn0=');
          const dataJson = await dataRes.json();
          const dataPlain = await (await fetch('data:text/plain,hello%20tv')).text();
          const badBlobBmpErr = await rejectName(createImageBitmap(new Blob(['not a png'], { type: 'image/png' })));

          // Close bitmaps so offscreen count checks confirm no leaked temporary canvases.
          bitmap.close();
          flipped.close();
          p3BmpRaw.close();
          p3BmpConv.close();
          wideBmp.close();

          out = {
            magic,
            generator: meta.asset.generator,
            resOk: res.ok && res.status === 200 && res.headers.get('content-type') === 'image/png',
            imgADims: [imgA.naturalWidth, imgA.naturalHeight],
            imgAPixels,
            drawn2D,
            bitmapDims: [bitmap.width, bitmap.height],
            bitmapPixels,
            flippedPixels,
            p3ImgRawAfterRevoke,
            p3BmpRawPixels,
            p3Differs: JSON.stringify(p3BmpRawPixels) !== JSON.stringify(p3BmpConvPixels),
            wideDims,
            revokedImgErrored,
            fetchRevokedErr,
            fetchNetErr,
            fetchAbortErr,
            dataJsonN: dataJson.n,
            dataPlain,
            badBlobBmpErr,
          };
        })().catch((e) => { out = { error: String(e) + ' ' + ((e && e.stack) || '') }; });
        """)

        let r = json("return out;")
        XCTAssertEqual(r["magic"] as? String, "glTF")
        XCTAssertEqual(r["generator"] as? String, "héllo ✓")
        XCTAssertEqual(r["resOk"] as? Bool, true)
        XCTAssertEqual(r["imgADims"] as? [Int], [2, 2])
        XCTAssertEqual(r["imgAPixels"] as? [Int], srgbPx.map(Int.init))
        XCTAssertEqual(r["drawn2D"] as? [Int], srgbPx.map(Int.init))
        XCTAssertEqual(r["bitmapPixels"] as? [Int], srgbPx.map(Int.init))
        // Flipped 2x2: bottom row (blue, yellow) first, then top row (red, green).
        XCTAssertEqual(r["flippedPixels"] as? [Int], [0, 0, 255, 255, 255, 255, 0, 255, 255, 0, 0, 255, 0, 255, 0, 255])
        XCTAssertEqual(r["p3ImgRawAfterRevoke"] as? [Int], p3Px.map(Int.init))
        XCTAssertEqual(r["p3BmpRawPixels"] as? [Int], p3Px.map(Int.init))
        XCTAssertEqual(r["p3Differs"] as? Bool, true)
        XCTAssertEqual(r["wideDims"] as? [Int], [600, 2, 600, 2])
        XCTAssertEqual(r["revokedImgErrored"] as? Bool, true)
        XCTAssertEqual(r["fetchRevokedErr"] as? String, "TypeError")
        XCTAssertEqual(r["fetchNetErr"] as? String, "TypeError")
        XCTAssertEqual(r["fetchAbortErr"] as? String, "AbortError")
        XCTAssertEqual(r["dataJsonN"] as? Int, 42)
        XCTAssertEqual(r["dataPlain"] as? String, "hello tv")
        XCTAssertEqual(r["badBlobBmpErr"] as? String, "InvalidStateError")

        // Verify temporary decode canvases used by createImageBitmap(blob) were freed.
        // Cached HTMLImageElement entries (srgb, p3 converted + p3 raw, wide = 4) remain in the image LRU cache.
        XCTAssertLessThanOrEqual(engine.metrics().offscreenCount, beforeOffscreen + 4,
                                 "createImageBitmap(blob) must not leak temporary offscreen canvases")
    }

    // MARK: - Helpers for synthetic PNG headers

    /// Builds a valid compressed 1-bit grayscale PNG of arbitrary dimensions (e.g. a tiny `16384x16384` PNG bomb).
    private static func makeSolidPNG(width: Int, height: Int) -> [UInt8] {
        let rowLen = 1 + (width + 7) / 8
        var raw = [UInt8](repeating: 0, count: rowLen * height)
        var destLen = compressBound(uLong(raw.count))
        var compressed = [UInt8](repeating: 0, count: Int(destLen))
        let rc = compress2(&compressed, &destLen, &raw, uLong(raw.count), Z_BEST_SPEED)
        precondition(rc == Z_OK, "zlib compress2 failed: \(rc)")
        compressed.removeSubrange(Int(destLen)..<compressed.count)

        var out: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        func appendChunk(_ type: String, _ payload: [UInt8]) {
            let len = UInt32(payload.count)
            out.append(contentsOf: [UInt8((len >> 24) & 0xFF), UInt8((len >> 16) & 0xFF), UInt8((len >> 8) & 0xFF), UInt8(len & 0xFF)])
            let body = Array(type.utf8) + payload
            out.append(contentsOf: body)
            let c = UInt32(zlib.crc32(0, body, uInt(body.count)))
            out.append(contentsOf: [UInt8((c >> 24) & 0xFF), UInt8((c >> 16) & 0xFF), UInt8((c >> 8) & 0xFF), UInt8(c & 0xFF)])
        }
        let uw = UInt32(width), uh = UInt32(height)
        let ihdr: [UInt8] = [
            UInt8((uw >> 24) & 0xFF), UInt8((uw >> 16) & 0xFF), UInt8((uw >> 8) & 0xFF), UInt8(uw & 0xFF),
            UInt8((uh >> 24) & 0xFF), UInt8((uh >> 16) & 0xFF), UInt8((uh >> 8) & 0xFF), UInt8(uh & 0xFF),
            1, 0, 0, 0, 0, // 1-bit grayscale
        ]
        appendChunk("IHDR", ihdr)
        appendChunk("IDAT", compressed)
        appendChunk("IEND", [])
        return out
    }

    // MARK: - Resource Guards & Edge-Case Regressions

    func testImageDecodePreflightAndResourceGuards() throws {
        let validPng = try Self.pngBytes(
            width: 2,
            height: 2,
            pixels: [UInt8](repeating: 255, count: 16),
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        )
        // 16384x16384 exceeds the 256 MiB pixel buffer limit; 16385x1 exceeds maxDimension (16384).
        let bomb16k = Self.makeSolidPNG(width: 16_384, height: 16_384)
        let bombWide = Self.makeSolidPNG(width: 16_385, height: 1)

        // Confirm ImageIO reads the declared dimensions from our compressed PNG headers.
        for (bytes, expW, expH) in [(bomb16k, 16_384, 16_384), (bombWide, 16_385, 1)] {
            let src = try XCTUnwrap(CGImageSourceCreateWithData(Data(bytes) as CFData, nil))
            let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any])
            XCTAssertEqual((props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, expW)
            XCTAssertEqual((props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, expH)
        }

        let baselineActive = engine.activeOffscreenCanvasCount

        // 1. Oversized PNG headers must be rejected at ImageIO preflight before decoding any huge bitmap.
        XCTAssertEqual(engine.loadImageFromData(Data(bomb16k), maxDimension: CouchBitmapCanvas.maxDimension), [])
        XCTAssertEqual(engine.loadImageFromData(Data(bombWide), maxDimension: CouchBitmapCanvas.maxDimension), [])
        XCTAssertEqual(engine.activeOffscreenCanvasCount, baselineActive)

        // 2. Oversized encoded byte length (> 64 MiB) must be rejected before copying into Data.
        let overLimit = CouchCanvasEngine.maxEncodedImageBytes + 1
        let bomb16kB64 = Data(bomb16k).base64EncodedString()
        js("""
        var oversizedOut = null;
        (async function () {
          const bigAB = new ArrayBuffer(\(overLimit));
          const bigU8 = new Uint8Array(bigAB);
          const fromTyped = __CK_C_LOAD_IMAGE_BYTES(bigU8, false);
          const fromAB = __CK_C_LOAD_IMAGE_BYTES(bigAB, false);
          const bomb16 = await (await fetch('data:image/png;base64,\(bomb16kB64)')).bytes();
          const bombWide = new Uint8Array([\(bombWide.map(String.init).joined(separator: ","))]);
          oversizedOut = {
            fromTypedLen: fromTyped.length,
            fromABLen: fromAB.length,
            bomb16Len: __CK_C_LOAD_IMAGE_BYTES(bomb16, false).length,
            bombWideLen: __CK_C_LOAD_IMAGE_BYTES(bombWide, false).length,
          };
        })();
        """)
        let rOversized = json("return oversizedOut;")
        XCTAssertEqual(rOversized["fromTypedLen"] as? Int, 0)
        XCTAssertEqual(rOversized["fromABLen"] as? Int, 0)
        XCTAssertEqual(rOversized["bomb16Len"] as? Int, 0)
        XCTAssertEqual(rOversized["bombWideLen"] as? Int, 0)
        XCTAssertEqual(engine.activeOffscreenCanvasCount, baselineActive)

        // 3. Full offscreen canvas pool must reject before copying/decoding.
        let savedMax = engine.maxOffscreenCanvases
        engine.maxOffscreenCanvases = baselineActive
        defer { engine.maxOffscreenCanvases = savedMax }

        XCTAssertEqual(engine.loadImageFromData(Data(validPng), maxDimension: CouchBitmapCanvas.maxDimension), [])
        js("""
        var poolOut = null;
        (async function () {
          const png = new Uint8Array([\(validPng.map(String.init).joined(separator: ","))]);
          const direct = __CK_C_LOAD_IMAGE_BYTES(png, false);
          let bmpErr = 'none';
          try {
            await createImageBitmap(new Blob([png], { type: 'image/png' }));
          } catch (e) {
            bmpErr = e && e.name;
          }
          poolOut = { directLen: direct.length, bmpErr };
        })();
        """)
        let rPool = json("return poolOut;")
        XCTAssertEqual(rPool["directLen"] as? Int, 0)
        XCTAssertEqual(rPool["bmpErr"] as? String, "InvalidStateError")
        XCTAssertEqual(engine.activeOffscreenCanvasCount, baselineActive)
    }

    func testCreateImageBitmapRejectsOversizedOutputWithoutSlotLeak() throws {
        let png = try Self.pngBytes(
            width: 2,
            height: 2,
            pixels: [UInt8](repeating: 255, count: 16),
            space: XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        )
        let beforeActive = engine.activeOffscreenCanvasCount

        js("""
        var bmpGuardOut = null;
        (async function () {
          const blob = new Blob([new Uint8Array([\(png.map(String.init).joined(separator: ","))])], { type: 'image/png' });
          const rejectName = async (p) => { try { await p; return 'none'; } catch (e) { return e && e.name; } };

          // 16384x16384 exceeds the 256 MiB buffer byte cap (1 GiB) even though each side <= 16384.
          const err16k = await rejectName(createImageBitmap(blob, { resizeWidth: 16384, resizeHeight: 16384 }));
          // Just over 256 MiB (8193 x 8192 x 4 = 268,468,224 > 268,435,456).
          const errOver256 = await rejectName(createImageBitmap(blob, { resizeWidth: 8193, resizeHeight: 8192 }));

          // Simulate a draw failure after output canvas allocation to verify output slot cleanup.
          const origDraw = globalThis.__CK_C_DRAW_IMG;
          globalThis.__CK_C_DRAW_IMG = function () { throw new Error('injected draw failure'); };
          let drawErr = 'none';
          try {
            await createImageBitmap(blob);
          } catch (e) {
            drawErr = e && e.message;
          } finally {
            globalThis.__CK_C_DRAW_IMG = origDraw;
          }

          bmpGuardOut = { err16k, errOver256, drawErr };
        })();
        """)

        let r = json("return bmpGuardOut;")
        XCTAssertEqual(r["err16k"] as? String, "InvalidStateError")
        XCTAssertEqual(r["errOver256"] as? String, "InvalidStateError")
        XCTAssertEqual(r["drawErr"] as? String, "injected draw failure")
        XCTAssertEqual(engine.activeOffscreenCanvasCount, beforeActive,
                       "Rejected createImageBitmap calls must not leak offscreen canvas slots")

        // Also verify tight pool (room for temporary blob decode canvas only, not output canvas) leaves 0 leaked slots.
        let savedMax = engine.maxOffscreenCanvases
        engine.maxOffscreenCanvases = beforeActive + 1
        defer { engine.maxOffscreenCanvases = savedMax }

        js("""
        var tightOut = null;
        (async function () {
          const blob = new Blob([new Uint8Array([\(png.map(String.init).joined(separator: ","))])], { type: 'image/png' });
          let err = 'none';
          try { await createImageBitmap(blob); } catch (e) { err = e && e.name; }
          tightOut = { err };
        })();
        """)
        let rTight = json("return tightOut;")
        XCTAssertEqual(rTight["err"] as? String, "InvalidStateError")
        XCTAssertEqual(engine.activeOffscreenCanvasCount, beforeActive,
                       "Temporary blob decode slot must be released when output canvas allocation fails")
    }

    func testAbortSignalSymmetricCleanupAndExceptionIsolation() {
        let r = json("""
        // 1. Throwing onabort and throwing addEventListener callback must not stop subsequent listeners or AbortSignal.any().
        const srcAC = new AbortController();
        const trace = [];
        srcAC.signal.onabort = () => {
          trace.push('onabort-throw');
          throw new Error('onabort failure');
        };
        srcAC.signal.addEventListener('abort', () => {
          trace.push('first-throw');
          throw new Error('listener failure');
        });
        const composite = AbortSignal.any([srcAC.signal]);
        composite.addEventListener('abort', () => trace.push('composite:' + composite.reason));
        srcAC.signal.addEventListener('abort', () => trace.push('after-any'));

        let abortThrew = false;
        try {
          srcAC.abort('stop-all');
        } catch (_) {
          abortThrew = true;
        }

        // 2. Explicit removeEventListener detaches the cleanup handler from the external signal.
        const extAC = new AbortController();
        let extRemoveCalls = 0;
        const origExtRemove = extAC.signal.removeEventListener;
        extAC.signal.removeEventListener = function (type, fn) {
          if (type === 'abort') extRemoveCalls++;
          return origExtRemove.call(this, type, fn);
        };
        const targetAC = new AbortController();
        let readdedFired = 0;
        const cb = () => { readdedFired++; };
        targetAC.signal.addEventListener('abort', cb, { signal: extAC.signal });
        targetAC.signal.removeEventListener('abort', cb);
        const removeCallsAfterExplicit = extRemoveCalls;

        // Re-add cb without extAC.signal; aborting extAC must NOT remove the new listener.
        targetAC.signal.addEventListener('abort', cb);

        // 3. Auto-removal after { once: true } also detaches from the external signal.
        const extOnceAC = new AbortController();
        let extOnceRemoveCalls = 0;
        const origOnceRemove = extOnceAC.signal.removeEventListener;
        extOnceAC.signal.removeEventListener = function (type, fn) {
          if (type === 'abort') extOnceRemoveCalls++;
          return origOnceRemove.call(this, type, fn);
        };
        const onceTargetAC = new AbortController();
        let onceFired = 0;
        onceTargetAC.signal.addEventListener('abort', () => { onceFired++; }, { once: true, signal: extOnceAC.signal });
        onceTargetAC.abort();

        extAC.abort();
        targetAC.abort();

        return {
          abortThrew,
          trace,
          compositeAborted: composite.aborted,
          compositeReason: composite.reason,
          removeCallsAfterExplicit,
          readdedFired,
          onceFired,
          extOnceRemoveCalls,
        };
        """)

        XCTAssertEqual(r["abortThrew"] as? Bool, false)
        XCTAssertEqual(r["trace"] as? [String], ["onabort-throw", "first-throw", "composite:stop-all", "after-any"])
        XCTAssertEqual(r["compositeAborted"] as? Bool, true)
        XCTAssertEqual(r["compositeReason"] as? String, "stop-all")
        XCTAssertEqual(r["removeCallsAfterExplicit"] as? Int, 1)
        XCTAssertEqual(r["readdedFired"] as? Int, 1)
        XCTAssertEqual(r["onceFired"] as? Int, 1)
        XCTAssertEqual(r["extOnceRemoveCalls"] as? Int, 1)
    }

    func testLocalFetchPostCallAndBodyAbort() {
        js("""
        var fetchAbortOut = null;
        (async function () {
          const catchReason = async (p) => {
            try { await p; return 'resolved'; }
            catch (e) { return typeof e === 'string' ? e : (e && e.name) || String(e); }
          };

          const blob = new Blob(['{"ok":true}'], { type: 'application/json' });
          const blobUrl = URL.createObjectURL(blob);

          // 1. Abort immediately after calling fetch() on blob: and data: URLs.
          const ac1 = new AbortController();
          const pBlob = fetch(blobUrl, { signal: ac1.signal });
          ac1.abort('post-fetch-blob');
          const postFetchBlob = await catchReason(pBlob);

          const ac2 = new AbortController();
          const pData = fetch('data:text/plain,hello', { signal: ac2.signal });
          ac2.abort('post-fetch-data');
          const postFetchData = await catchReason(pData);

          // 2. Abort after fetch() resolves but before reading body via every reader (including clone()).
          const ac3 = new AbortController();
          const res1 = await fetch(blobUrl, { signal: ac3.signal });
          const res2 = res1.clone();
          const res3 = res1.clone();
          const res4 = res1.clone();
          const res5 = res1.clone();
          ac3.abort('before-body');
          const beforeText = await catchReason(res1.text());
          const beforeArrayBuffer = await catchReason(res2.arrayBuffer());
          const beforeBytes = await catchReason(res3.bytes());
          const beforeJson = await catchReason(res4.json());
          const beforeBlob = await catchReason(res5.blob());

          // 3. Abort immediately after starting response.text() / arrayBuffer() / json() before microtask settles.
          const ac4 = new AbortController();
          const resMid = await fetch('data:text/plain,midstream', { signal: ac4.signal });
          const pText = resMid.text();
          ac4.abort('mid-text');
          const midText = await catchReason(pText);

          const ac5 = new AbortController();
          const resMidAB = await fetch('data:text/plain,midstream', { signal: ac5.signal });
          const pAB = resMidAB.arrayBuffer();
          ac5.abort('mid-ab');
          const midAB = await catchReason(pAB);

          const ac6 = new AbortController();
          const resBadJson = await fetch('data:application/json,{not-valid-json', { signal: ac6.signal });
          const pBadJson = resBadJson.json();
          ac6.abort('mid-json');
          const midJson = await catchReason(pBadJson);

          const ac7 = new AbortController();
          const resBadJsonTick = await fetch('data:application/json,{not-valid-json', { signal: ac7.signal });
          const pBadJsonTick = resBadJsonTick.json();
          await Promise.resolve();
          ac7.abort('mid-json-tick');
          const midJsonTick = await catchReason(pBadJsonTick);

          // 4. clone() after abort (unused body) preserves signal & rejects on read; clone()/read after bodyUsed fails with TypeError.
          const ac8 = new AbortController();
          const resAbortClone = await fetch('data:text/plain,clone-me', { signal: ac8.signal });
          ac8.abort('stop');
          const clonedAfterAbort = resAbortClone.clone();
          const clonedReadAfterAbort = await catchReason(clonedAfterAbort.text());
          let cloneUsedAfterAbortErr = 'none';
          try { clonedAfterAbort.clone(); } catch (e) { cloneUsedAfterAbortErr = e && e.name; }
          const secondReadAfterAbortErr = await catchReason(clonedAfterAbort.text());

          const resUsed = await fetch('data:text/plain,once');
          const usedFirst = await resUsed.text();
          let cloneAfterUsedErr = 'none';
          try { resUsed.clone(); } catch (e) { cloneAfterUsedErr = e && e.name; }
          const readAfterUsedErr = await catchReason(resUsed.text());

          // 5. Revoking blob URL right after calling fetch() (without aborting) still resolves.
          const pRevokeRace = fetch(blobUrl);
          URL.revokeObjectURL(blobUrl);
          const raceText = await (await pRevokeRace).text();

          fetchAbortOut = {
            postFetchBlob,
            postFetchData,
            beforeText,
            beforeArrayBuffer,
            beforeBytes,
            beforeJson,
            beforeBlob,
            midText,
            midAB,
            midJson,
            midJsonTick,
            clonedReadAfterAbort,
            cloneUsedAfterAbortErr,
            secondReadAfterAbortErr,
            usedFirst,
            cloneAfterUsedErr,
            readAfterUsedErr,
            raceText,
          };
        })();
        """)

        let r = json("return fetchAbortOut;")
        XCTAssertEqual(r["postFetchBlob"] as? String, "post-fetch-blob")
        XCTAssertEqual(r["postFetchData"] as? String, "post-fetch-data")
        XCTAssertEqual(r["beforeText"] as? String, "before-body")
        XCTAssertEqual(r["beforeArrayBuffer"] as? String, "before-body")
        XCTAssertEqual(r["beforeBytes"] as? String, "before-body")
        XCTAssertEqual(r["beforeJson"] as? String, "before-body")
        XCTAssertEqual(r["beforeBlob"] as? String, "before-body")
        XCTAssertEqual(r["midText"] as? String, "mid-text")
        XCTAssertEqual(r["midAB"] as? String, "mid-ab")
        XCTAssertEqual(r["midJson"] as? String, "mid-json")
        XCTAssertEqual(r["midJsonTick"] as? String, "mid-json-tick")
        XCTAssertEqual(r["clonedReadAfterAbort"] as? String, "stop")
        XCTAssertEqual(r["cloneUsedAfterAbortErr"] as? String, "TypeError")
        XCTAssertEqual(r["secondReadAfterAbortErr"] as? String, "TypeError")
        XCTAssertEqual(r["usedFirst"] as? String, "once")
        XCTAssertEqual(r["cloneAfterUsedErr"] as? String, "TypeError")
        XCTAssertEqual(r["readAfterUsedErr"] as? String, "TypeError")
        XCTAssertEqual(r["raceText"] as? String, "{\"ok\":true}")
    }

    func testLocalFetchUnicodeAndPercentEncodedDataURLs() {
        js("""
        var dataUrlOut = null;
        (async function () {
          const literalUnicode = await (await fetch('data:text/plain,héllo')).text();
          const mixedUnicode = await (await fetch('data:text/plain,héllo%20🚀%20%C3%A9')).text();
          const pctUtf8 = await (await fetch('data:text/plain,%C3%A9')).text();
          const pctBase64Text = await (await fetch('data:text/plain;base64,SGVsbG8%3D')).text();
          const pctBase64Json = await (await fetch('data:application/json;base64,eyJuIjo0Mn0%3D')).json();
          // Base64 for bytes [0x6B, 0xE6, 0xFC] is "a+b8" -> percent-encode '+' as %2B and pad '=' as %3D for "a+b/".
          const pctBase64Symbols = Array.from(await (await fetch('data:application/octet-stream;base64,a%2Bb%2F')).bytes());

          dataUrlOut = {
            literalUnicode,
            mixedUnicode,
            pctUtf8,
            pctBase64Text,
            pctBase64JsonN: pctBase64Json.n,
            pctBase64Symbols,
          };
        })();
        """)

        let r = json("return dataUrlOut;")
        XCTAssertEqual(r["literalUnicode"] as? String, "héllo")
        XCTAssertEqual(r["mixedUnicode"] as? String, "héllo 🚀 é")
        XCTAssertEqual(r["pctUtf8"] as? String, "é")
        XCTAssertEqual(r["pctBase64Text"] as? String, "Hello")
        XCTAssertEqual(r["pctBase64JsonN"] as? Int, 42)
        // Base64 "a+b/" -> [0x6B, 0xE6, 0xFF]
        XCTAssertEqual(r["pctBase64Symbols"] as? [Int], [0x6B, 0xE6, 0xFF])
    }
}
