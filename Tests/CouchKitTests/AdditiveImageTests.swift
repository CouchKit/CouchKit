import XCTest
import CoreGraphics
@testable import CouchKit

final class AdditiveImageTests: XCTestCase {
    private func canvas(_ id: Int, _ w: Int, _ h: Int, buffered: Bool = false) -> CouchBitmapCanvas {
        let c = CouchBitmapCanvas(id: id, doubleBuffered: buffered)
        c.resize(w: w, h: h)
        return c
    }

    private func configure(_ d: CouchBitmapCanvas, _ alpha: Double) {
        d.scale(x: 2, y: 2)
        d.state.composite = .lighter
        d.ctx!.setBlendMode(.plusLighter)
        d.state.alpha = alpha
        d.ctx!.setAlpha(alpha)
    }

    private func draw(_ d: CouchBitmapCanvas, _ s: CouchBitmapCanvas, x: Double = 0, y: Double = 0,
                      reference: Bool = false) {
        let w = Double(s.width), h = Double(s.height)
        if reference {
            CouchCanvasEngine.drawImageSlow(dst: d, src: s, baseImg: s.snapshotImage()!,
                                            sx: 0, sy: 0, sw: w, sh: h, dx: x, dy: y, dw: w, dh: h)
        } else {
            d.drawImage(from: s, sx: 0, sy: 0, sw: w, sh: h, dx: x, dy: y, dw: w, dh: h)
        }
    }

    func testFloatBelowFirstMidpointAccumulates() {
        let s = canvas(1, 16, 16), d = canvas(2, 32, 32), r = canvas(3, 32, 32)
        memset(s.pixels32!, 255, 16 * 16 * 4)
        let alpha = Double(Float(0.5 / 255).nextDown)
        configure(d, alpha)
        configure(r, alpha)
        for i in 1...3 {
            draw(d, s)
            draw(r, s, reference: true)
            XCTAssertEqual(r.pixels32![0], UInt32(i) * 0x01010101)
            XCTAssertEqual(d.pixels32![0], r.pixels32![0])
        }
    }

    private func fast(_ d: CouchBitmapCanvas, _ s: CouchBitmapCanvas, x: Double = 0) -> Bool {
        d.drawImageFast(src: s, sx: 0, sy: 0, sw: Double(s.width), sh: Double(s.height),
                        dx: x, dy: 0, dw: Double(s.width), dh: Double(s.height))
    }

    private func ramp() -> CouchBitmapCanvas {
        let s = canvas(1, 16, 16)
        for i in 0..<256 {
            let a = UInt32(i)
            let r = (a * 37) % (a + 1)
            let g = (a * 113) % (a + 1)
            s.pixels32![i] = r | (g << 8) | (a << 16) | (a << 24)
        }
        return s
    }

    func testMidpointsAndNeighborsAgainstCoreGraphics() {
        let s = ramp(), d = canvas(2, 32, 32), r = canvas(3, 32, 32)
        configure(d, 1)
        configure(r, 1)
        for i in 0..<255 {
            let midpoint = (Double(i) + 0.5) / 255
            let f = Float(midpoint)
            for a in [midpoint.nextDown, midpoint, midpoint.nextUp,
                      Double(f.nextDown), Double(f), Double(f.nextUp)] {
                for c in [d, r] {
                    c.state.alpha = a
                    c.ctx!.setAlpha(a)
                    for j in 0..<1024 {
                        c.pixels32![j] = j.isMultiple(of: 2) ? 0 : 0xf5c13709
                    }
                }
                XCTAssertFalse(fast(d, s), "alpha \(a)")
                for pass in 1...3 {
                    draw(d, s)
                    draw(r, s, reference: true)
                    XCTAssertEqual(memcmp(d.pixels32!, r.pixels32!, 4096), 0, "alpha \(a), pass \(pass)")
                }
            }
        }
    }

    func testFastPathAndAsymmetricCrops() {
        let s = ramp()
        for a in [0, 0.001, 0.002, 0.06, 0.301, 0.501, 0.99, 0.999, 1] {
            let d = canvas(2, 40, 36), r = canvas(3, 40, 36)
            configure(d, a)
            configure(r, a)
            XCTAssertTrue(fast(d, s))
            draw(r, s, reference: true)
            for (x, y) in [(-3.0, 1.0), (7, -2), (3, 5), (0, 0), (19, 17), (-16, 0)] {
                draw(d, s, x: x, y: y)
                draw(r, s, x: x, y: y, reference: true)
                XCTAssertEqual(memcmp(d.pixels32!, r.pixels32!, 40 * 36 * 4), 0, "alpha \(a), \(x), \(y)")
            }
        }
    }

    func testPendingFrontReadBackSyncAndSnapshotInvalidation() throws {
        let s = canvas(1, 3, 5, buffered: true), d = canvas(2, 12, 16, buffered: true)
        for c in [s, d] {
            memset(c.pixels32!, c === s ? 255 : 23, c.width * c.height * 4)
            c.markDirty()
            XCTAssertNotNil(c.presentImage())
            XCTAssertTrue(c.needsSyncFromFront)
        }
        let old = try XCTUnwrap(d.snapshotImage())
        configure(d, 0.06)
        draw(d, s, x: 1, y: 2)
        XCTAssertTrue(s.needsSyncFromFront)
        XCTAssertFalse(d.needsSyncFromFront)
        XCTAssertTrue(d.dirty)
        XCTAssertEqual(d.pixels32![0], 0x17171717)
        let index = 4 * d.width + 2
        XCTAssertEqual(d.pixels32![index], 0x26262626)
        let updated = try XCTUnwrap(d.snapshotImage())
        XCTAssertFalse(old === updated)
        XCTAssertEqual((old.dataProvider!.data! as Data)[index * 4], 23)
        XCTAssertEqual((updated.dataProvider!.data! as Data)[index * 4], 38)
    }

    func testDrawListReplay() throws {
        let engine = CouchCanvasEngine(prefersIOSurface: false)
        let s = ramp(), d = canvas(2, 32, 32), r = canvas(3, 32, 32)
        engine.setCanvas(s, for: s.id)
        engine.setCanvas(d, for: d.id)
        XCTAssertTrue(engine.beginDrawList(canvasId: d.id))
        let recorder = try XCTUnwrap(d.recorder)
        recorder.recordScale(x: 2, y: 2)
        recorder.recordComposite(.lighter)
        recorder.recordGlobalAlpha(0.06)
        recorder.recordDrawImage(srcId: s.id, srcGeneration: s.generation, sizing: .natural,
                                 sx: 0, sy: 0, sw: 16, sh: 16, dx: 0, dy: 0, dw: 16, dh: 16)
        let list = try XCTUnwrap(engine.endDrawList(canvasId: d.id))
        configure(r, 0.06)
        for _ in 0..<3 {
            engine.replayDrawList(list, on: d.id)
            draw(r, s, reference: true)
            XCTAssertEqual(memcmp(d.pixels32!, r.pixels32!, 4096), 0)
            XCTAssertEqual(d.state.alpha, 1)
        }
    }

    func testUnsupportedDrawsDeclineWithoutWriting() throws {
        let s = ramp()
        for (width, height) in [(41, 40), (40, 41)] {
            let d = canvas(2, width, height)
            configure(d, 0.06)
            XCTAssertFalse(fast(d, s))
        }
        let d = canvas(2, 40, 40)
        configure(d, 0.06)
        XCTAssertFalse(fast(d, d))
        XCTAssertFalse(fast(d, s, x: 0.5))
        d.state.filter = try XCTUnwrap(CanvasFilter(encoded: [0, 1]))
        XCTAssertFalse(fast(d, s))
        d.state.filter = nil
        d.state.shadowActive = true
        XCTAssertFalse(fast(d, s))
        d.state.shadowActive = false
        d.state.smooth = true
        XCTAssertFalse(fast(d, s))
        d.state.smooth = false
        d.state.clipped = true
        XCTAssertFalse(fast(d, s))
        d.state.clipped = false
        d.translate(x: 1, y: 0)
        XCTAssertFalse(fast(d, s))
        d.rotate(.pi / 2)
        XCTAssertFalse(fast(d, s))
        XCTAssertTrue(UnsafeBufferPointer(start: d.pixels32!, count: 1600).allSatisfy { $0 == 0 })
    }

    func testActualFallbackDraws() {
        let s = ramp()
        let effects: [(CouchBitmapCanvas) -> Void] = [
            { $0.state.filter = CanvasFilter(encoded: [1, 0.5]) },
            {
                $0.state.shadowActive = true
                $0.state.shadowA = 255
                $0.state.shadowOffsetX = 3
                $0.applyShadow($0.ctx!)
            },
            { $0.translate(x: 1, y: 2) },
            { $0.setUserTransform(CGAffineTransform(a: 0, b: 2, c: -2, d: 0, tx: 32, ty: 0)) },
            { $0.scale(x: 0.5, y: 1) },
            {
                $0.state.clipped = true
                $0.ctx!.clip(to: CGRect(x: 1, y: 1, width: 9, height: 7))
            }
        ]
        for effect in effects {
            let d = canvas(2, 40, 40)
            // Matching IDs force the reference through the normal fallback, including filter handling.
            let r = canvas(s.id, 40, 40)
            for c in [d, r] {
                configure(c, 0.06)
                effect(c)
            }
            XCTAssertFalse(fast(d, s))
            draw(d, s)
            draw(r, s)
            XCTAssertEqual(memcmp(d.pixels32!, r.pixels32!, 6400), 0)
            XCTAssertTrue(UnsafeBufferPointer(start: d.pixels32!, count: 1600).contains { $0 != 0 })
        }
        let d = ramp(), r = ramp(), independent = ramp()
        configure(d, 0.06)
        configure(r, 0.06)
        draw(d, d)
        draw(r, independent, reference: true)
        XCTAssertEqual(memcmp(d.pixels32!, r.pixels32!, 1024), 0)
    }

    func testFastPathOutsideMidpointMargin() {
        let s = ramp(), d = canvas(2, 32, 32), r = canvas(3, 32, 32)
        configure(d, 1)
        configure(r, 1)
        for i in 0..<255 {
            let midpoint = (Double(i) + 0.5) / 255
            for a in [midpoint - 0.000001, midpoint + 0.000001] {
                for c in [d, r] {
                    c.state.alpha = a
                    c.ctx!.setAlpha(a)
                    memset(c.pixels32!, 0, 4096)
                }
                for _ in 0..<3 {
                    XCTAssertTrue(fast(d, s))
                    draw(r, s, reference: true)
                    XCTAssertEqual(memcmp(d.pixels32!, r.pixels32!, 4096), 0, "alpha \(a)")
                }
            }
        }
    }
}
