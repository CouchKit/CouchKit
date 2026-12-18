import XCTest
import JavaScriptCore
@testable import CouchKit

final class CouchQRCacheTests: XCTestCase {
    private struct Args {
        let text: String
        let size: Double
        let dark: Int
        let light: Int
    }

    private let dim = 80
    private let base = Args(text: "hello qr cache", size: 64, dark: 0x000000, light: 0xFFFFFF)

    /// One engine + context + canvas, kept alive for the duration of a test.
    private final class Harness {
        let ctx = JSContext()!
        let engine: CouchCanvasEngine
        let id: Int

        init(dim: Int) {
            ctx.exceptionHandler = { _, error in XCTFail(error?.toString() ?? "JS exception") }
            engine = CouchCanvasEngine(prefersIOSurface: false)
            engine.install(into: ctx)
            id = Int(ctx.evaluateScript(
                "(function () { var id = __CK_C_CREATE(0); __CK_C_RESIZE(id, \(dim), \(dim)); return id; })()"
            )!.toInt32())
        }

        func draw(_ args: Args) {
            let result = ctx.evaluateScript(
                "__CK_C_RESET(\(id)); __CK_C_DRAW_QR(\(id), '\(args.text)', 0, 0, \(args.size), \(args.dark), \(args.light));"
            )
            XCTAssertEqual(result?.toBool(), true)
        }

        /// Whole-canvas RGBA readback.
        func read(dim: Int) -> [Int] {
            let v = ctx.evaluateScript(
                "(function () { var a = new Uint8ClampedArray(\(dim * dim * 4)); __CK_C_GET_IMG(\(id), a, 0, 0, \(dim), \(dim), false); return Array.from(a); })()"
            )!
            return (v.toArray() as? [NSNumber])?.map(\.intValue) ?? []
        }
    }

    private func freshDraw(_ args: Args, dim: Int) -> [Int] {
        let h = Harness(dim: dim)
        h.draw(args)
        XCTAssertEqual(h.engine.qrCacheHitCount, 0)
        let pixels = h.read(dim: dim)
        XCTAssertFalse(pixels.allSatisfy({ $0 == 0 }), "QR draw produced an all-transparent canvas")
        return pixels
    }

    func testCachedRedrawIsByteIdentical() {
        let h = Harness(dim: dim)
        h.draw(base)
        let first = h.read(dim: dim)
        XCTAssertFalse(first.allSatisfy({ $0 == 0 }), "base QR draw produced an all-transparent canvas")

        // Second draw in the same engine must hit the cache and composite identically.
        XCTAssertEqual(h.engine.qrCacheHitCount, 0)
        h.draw(base)
        XCTAssertEqual(h.engine.qrCacheHitCount, 1, "second draw did not hit the cache")
        XCTAssertEqual(h.read(dim: dim), first, "cached redraw differs from the original draw")

        // A fresh engine's first draw of the same args must match too.
        XCTAssertEqual(freshDraw(base, dim: dim), first, "fresh engine draw differs from cached engine draw")
    }

    func testDifferentTextDiffersAndMatchesFreshEngine() {
        let other = Args(text: "hello qr cache!", size: base.size, dark: base.dark, light: base.light)
        let h = Harness(dim: dim)
        h.draw(base) // fill the cache with base's raster first; the variant must miss it
        h.draw(other)
        let pixels = h.read(dim: dim)

        XCTAssertNotEqual(pixels, freshDraw(base, dim: dim), "different text produced identical pixels")
        XCTAssertEqual(pixels, freshDraw(other, dim: dim), "different-text draw differs from a fresh engine's first draw")
    }

    func testSizeAndEachColorIndependentlyAffectTheCacheKey() {
        let h = Harness(dim: dim)
        h.draw(base)
        let first = h.read(dim: dim)
        for variant in [
            Args(text: base.text, size: 72, dark: base.dark, light: base.light),
            Args(text: base.text, size: base.size, dark: 0x1F2C3D, light: base.light),
            Args(text: base.text, size: base.size, dark: base.dark, light: 0xFFF8E1)
        ] {
            h.draw(variant)
            let pixels = h.read(dim: dim)
            XCTAssertNotEqual(pixels, first)
            XCTAssertEqual(pixels, freshDraw(variant, dim: dim))
        }
        XCTAssertEqual(h.engine.qrCacheHitCount, 0)
    }

    func testNinthRasterEvictsOldestEvenAfterAHit() {
        let h = Harness(dim: dim)
        let entries = (0..<9).map { Args(text: "entry-\($0)", size: base.size, dark: base.dark, light: base.light) }
        for entry in entries.prefix(8) { h.draw(entry) }
        XCTAssertEqual(h.engine.qrCacheHitCount, 0)
        h.draw(entries[0])
        XCTAssertEqual(h.engine.qrCacheHitCount, 1)
        h.draw(entries[8])
        h.draw(entries[1])
        XCTAssertEqual(h.engine.qrCacheHitCount, 2)
        h.draw(entries[0])
        XCTAssertEqual(h.engine.qrCacheHitCount, 2)
        XCTAssertEqual(h.read(dim: dim), freshDraw(entries[0], dim: dim))
    }

    func testCanonicallyEquivalentUnicodeTextsDoNotShareACacheEntry() {
        let precomposed = Args(text: "é", size: base.size, dark: base.dark, light: base.light)
        let decomposed = Args(text: "e\u{301}", size: base.size, dark: base.dark, light: base.light)
        let h = Harness(dim: dim)
        h.draw(precomposed)
        let first = h.read(dim: dim)
        XCTAssertFalse(first.allSatisfy({ $0 == 0 }), "precomposed QR draw produced an all-transparent canvas")

        // Swift String equality treats "é" and "e\u{301}" as the same string, but their UTF-8
        // bytes differ, so the decomposed draw must miss the cache and render its own raster.
        h.draw(decomposed)
        let second = h.read(dim: dim)

        XCTAssertNotEqual(second, first, "canonically equivalent text reused the precomposed QR raster")
        XCTAssertEqual(second, freshDraw(decomposed, dim: dim), "decomposed draw differs from a fresh engine's first draw")
    }
}
