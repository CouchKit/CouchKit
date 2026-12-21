import CoreGraphics
import Foundation

/// A smooth 1:1 sprite draw whose device edges are off the pixel grid. Quartz resamples it, so Quartz draws
/// it once onto a transparent scratch of the destination's size, through the same CTM and drawImage code the
/// CPU path runs. The GPU then blends those premultiplied pixels source-over against its resident destination.
enum MetalFractionalSprite {
    /// The device pixels to read back from the scratch, and the pixel-center bounds the CPU path draws within.
    struct Plan {
        let left, top, right, bottom: Int
    }

    enum Outcome {
        /// Not this fast path's draw. Every other route keeps its existing rule.
        case ineligible
        /// The CPU path returns before drawing: alpha rounds to zero, or no pixel center is visible.
        case skipped
        case draw(Plan)
    }

    // Quartz's own premultiplied pixels, padded by the resampling fringe.
    private static let margin = 2

    /// Mirrors the decisions `drawImageFast` makes before it hands a smooth, off-grid draw to Quartz.
    static func classify(_ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                         _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double,
                         sample: (Double, Double, Double, Double)) -> Outcome {
        let s = dst.state
        guard s.smooth, s.composite == .sourceOver, s.filter == nil, !s.shadowActive, s.canUseCGTransform, s.simpleCtm,
              s.sx == 1, s.sy == 1, !s.clipped || s.hasClipRect, (0...1).contains(s.alpha),
              dst !== src, dw > 0, dh > 0,
              let u = Int(exactly: sample.0), let v = Int(exactly: sample.1),
              let w = Int(exactly: sample.2), let h = Int(exactly: sample.3),
              (1...32767).contains(w), (1...32767).contains(h), u >= 0, v >= 0,
              w <= src.width, h <= src.height,
              u <= src.width - w, v <= src.height - h,
              Double(w) == dw, Double(h) == dh else { return .ineligible }
        let x0 = s.tx + dx, y0 = s.ty + dy
        let x1 = s.tx + (dx + dw), y1 = s.ty + (dy + dh)
        guard [x0, y0, x1, y1].allSatisfy({ $0.isFinite && abs($0) <= 1_000_000 }) else { return .ineligible }
        let ix0 = Int(ceil(x0 - 0.5)), iy0 = Int(ceil(y0 - 0.5))
        let ix1 = Int(ceil(x1 - 0.5)), iy1 = Int(ceil(y1 - 0.5))
        // The CPU blits a pixel-aligned 1:1 draw directly, with no Quartz.
        if x0 == Double(ix0), y0 == Double(iy0), x1 - x0 == Double(w), y1 - y0 == Double(h) { return .ineligible }
        if max(0, min(255, Int((s.alpha * 255).rounded()))) == 0 { return .skipped }
        let minX = s.hasClipRect ? max(0, s.clipX0) : 0, minY = s.hasClipRect ? max(0, s.clipY0) : 0
        let maxX = s.hasClipRect ? min(dst.width, s.clipX1) : dst.width
        let maxY = s.hasClipRect ? min(dst.height, s.clipY1) : dst.height
        if max(minX, ix0) >= min(maxX, ix1) || max(minY, iy0) >= min(maxY, iy1) { return .skipped }
        return .draw(Plan(left: max(minX, Int(floor(x0)) - margin), top: max(minY, Int(floor(y0)) - margin),
                          right: min(maxX, Int(ceil(x1)) + margin), bottom: min(maxY, Int(ceil(y1)) + margin)))
    }

    enum Result {
        case empty
        case source(MetalRasterSource)
        case refused
    }

    /// Pooled between draws, one canvas per destination size in use. Every draw clears what it touched, and a stray
    /// pixel outside the plan refuses it.
    final class Scratch {
        let pool = MetalScratchPool()
        private(set) var contextMismatches = 0, strayDraws = 0, emptyDraws = 0

        func raster(_ plan: Plan, _ dst: CouchBitmapCanvas, _ src: CouchBitmapCanvas,
                    _ sx: Double, _ sy: Double, _ sw: Double, _ sh: Double,
                    _ dx: Double, _ dy: Double, _ dw: Double, _ dh: Double) -> Result {
            let w = dst.width, h = dst.height
            guard let scratch = pool.take(width: w, height: h), let c = scratch.ctx, let bytes = scratch.bytes,
                  let words = scratch.pixels32, let real = dst.ctx, let image = src.snapshotImage() else { return .refused }
            let s = dst.state
            scratch.state = s
            c.saveGState()
            if s.hasClipRect {
                c.clip(to: CGRect(x: s.clipX0, y: s.clipY0, width: max(0, s.clipX1 - s.clipX0),
                                  height: max(0, s.clipY1 - s.clipY0)))
            }
            if s.clipped && !s.hasClipRect {
                // Only binary clips commute with saturated addition. Replay each path in its original CTM.
                guard let paths = s.coverageClips, !paths.isEmpty else { c.restoreGState(); return .refused }
                let base = c.ctm
                c.setAllowsAntialiasing(false)
                for path in paths {
                    c.concatenate(path.transform.concatenating(base.inverted()))
                    guard !path.smooth, c.ctm == path.transform else { c.restoreGState(); return .refused }
                    c.addPath(path.path)
                    c.clip(using: path.rule)
                    c.concatenate(base.concatenating(path.transform.inverted()))
                    guard c.ctm == base else { c.restoreGState(); return .refused }
                }
            }
            c.concatenate(s.ctm)
            scratch.applyStateToContext(c)
            // Quartz resamples from device coordinates, so the scratch must see the destination's exactly.
            let same = c.ctm == real.ctm && c.boundingBoxOfClipPath == real.boundingBoxOfClipPath
            if same {
                CouchCanvasEngine.drawImageSlow(dst: scratch, src: src, baseImg: image,
                                                sx: sx, sy: sy, sw: sw, sh: sh, dx: dx, dy: dy, dw: dw, dh: dh)
            }
            c.restoreGState()
            // The ring one pixel beyond the plan must stay clean, or the plan misjudged Quartz's reach.
            let ringLeft = max(0, plan.left - 1), ringTop = max(0, plan.top - 1)
            let ringRight = min(w, plan.right + 1), ringBottom = min(h, plan.bottom + 1)
            var left = plan.right, right = plan.left, top = plan.bottom, bottom = plan.top
            var stray = false
            for y in ringTop..<ringBottom {
                for x in ringLeft..<ringRight where words[y * w + x] != 0 {
                    if x >= plan.left, x < plan.right, y >= plan.top, y < plan.bottom {
                        left = min(left, x); right = max(right, x + 1); top = min(top, y); bottom = max(bottom, y + 1)
                    } else {
                        stray = true
                    }
                }
            }
            var pixels: [UInt8] = []
            if same, !stray, right > left {
                pixels.reserveCapacity((right - left) * (bottom - top) * 4)
                for y in top..<bottom {
                    pixels.append(contentsOf: UnsafeBufferPointer(start: bytes + (y * w + left) * 4, count: (right - left) * 4))
                }
            }
            for y in ringTop..<ringBottom { memset(bytes + (y * w + ringLeft) * 4, 0, (ringRight - ringLeft) * 4) }
            if !same { contextMismatches += 1 }
            if stray { strayDraws += 1 }
            guard same, !stray else { return .refused }
            guard right > left else {
                emptyDraws += 1
                return .empty
            }
            return .source(MetalRasterSource(x: left, y: top, width: right - left, height: bottom - top, pixels: pixels))
        }

        /// Test hook: true when no pixel of any pooled scratch is set.
        var isClean: Bool { pool.isClean }
    }
}
