import Foundation
import CoreGraphics

// MARK: - Graphics State, Dash Bounds, Shadow & Transforms

extension CouchBitmapCanvas {
    @inline(__always)
    func syncCGPaintIfNeeded() {
        guard cgPaintDirty, let c = ctx else { return }
        cgPaintDirty = false
        c.setFillColor(
            red: CGFloat(state.fillR) / 255.0,
            green: CGFloat(state.fillG) / 255.0,
            blue: CGFloat(state.fillB) / 255.0,
            alpha: CGFloat(state.fillA) / 255.0
        )
        c.setAlpha(CGFloat(state.alpha))
        c.setBlendMode(state.composite.blendMode)
        c.interpolationQuality = state.smooth ? .low : .none
        c.setAllowsAntialiasing(state.smooth)
        c.setShouldAntialias(state.smooth)
    }

    // Re-applies the non-CTM gstate to a slot's context after a swap.
    func applyStateToContext(_ c: CGContext) {
        cgPaintDirty = false
        c.setFillColor(
            red: CGFloat(state.fillR) / 255.0,
            green: CGFloat(state.fillG) / 255.0,
            blue: CGFloat(state.fillB) / 255.0,
            alpha: CGFloat(state.fillA) / 255.0
        )
        c.setStrokeColor(
            red: CGFloat(state.strokeR) / 255.0,
            green: CGFloat(state.strokeG) / 255.0,
            blue: CGFloat(state.strokeB) / 255.0,
            alpha: CGFloat(state.strokeA) / 255.0
        )
        c.setLineWidth(CGFloat(Self.clampedLineWidth(state.lineWidth)))
        c.setLineCap(state.lineCap)
        c.setLineJoin(state.lineJoin)
        c.setMiterLimit(CGFloat(Self.clampedMiterLimit(state.miterLimit)))
        applyLineDash(c)
        c.setAlpha(CGFloat(state.alpha))
        c.setBlendMode(state.composite.blendMode)
        applyShadow(c)
        c.interpolationQuality = state.smooth ? .low : .none
        c.setAllowsAntialiasing(state.smooth)
        c.setShouldAntialias(state.smooth)
    }

    final class DashBound {
        var glyphs: GlyphDashCache?
        private let period: CGFloat
        private let thresholds: [CGFloat]

        // FastTwoSum recovers the rounding residual for nonnegative inputs.
        // Round down only when the addition rounded up, preserving exact sums and zeros.
        private static func lowerSum(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
            let sum = a + b
            guard sum.isFinite else { return .infinity }
            let residual = min(a, b) - (sum - max(a, b))
            return residual < 0 ? sum.nextDown : sum
        }

        init(_ segments: [CGFloat]) {
            period = segments.reduce(0, Self.lowerSum)
            let indices = stride(from: 0, to: segments.count, by: 2)
            let paints = indices.map { segments[$0] }.sorted()
            let gaps = indices.map { segments[$0 + 1] }.sorted()
            // At any phase the first painted interval may already be in progress.
            // To touch k more requires k gaps and k-1 complete paints. The shortest
            // such entries give a lower bound on distance, even with zero lengths.
            var distance: CGFloat = 0
            var minima: [CGFloat] = []
            for i in gaps.indices {
                if i > 0 { distance = Self.lowerSum(distance, paints[i - 1]) }
                distance = Self.lowerSum(distance, gaps[i])
                minima.append(distance)
            }
            thresholds = minima
        }

        func count(length: CGFloat) -> CGFloat {
            guard period.isFinite, period > 0, length.isFinite, length >= 0 else { return .infinity }
            let cycles = floor(length / period)
            guard cycles.isFinite else { return .infinity }
            // A rounded-up quotient crossing an integer already charges a whole
            // extra period. Otherwise the fused remainder needs at most one ulp.
            let remainder = length.addingProduct(-cycles, period).nextUp
            var low = 0, high = thresholds.count
            while low < high {
                let mid = (low + high) / 2
                if thresholds[mid] <= remainder { low = mid + 1 } else { high = mid }
            }
            return cycles * CGFloat(thresholds.count) + 1 + CGFloat(low)
        }

        func count(path: CGPath?, coarse: Bool = false) -> CGFloat {
            guard let path else { return 0 }
            var walk = ContourWalk(bound: self, coarse: coarse)
            withUnsafeMutablePointer(to: &walk) { pointer in
                path.apply(info: pointer) { info, element in
                    info!.assumingMemoryBound(to: ContourWalk.self).pointee.visit(element.pointee)
                }
            }
            walk.finish()
            return walk.total
        }

        private struct ContourWalk {
            let bound: DashBound
            let coarse: Bool
            var total: CGFloat = 0
            var length: CGFloat = 0
            var start = CGPoint.zero, last = CGPoint.zero
            var edges = 0
            mutating func finish() {
                guard edges > 0 else { return }
                if coarse {
                    // Manhattan distance bounds the control polygon. Doubling leaves
                    // room for rounding over up to 2^30 edges, with a unit floor for
                    // subnormals. Charge every paint in the partial period.
                    guard edges <= 1 << 30, length.isFinite, bound.period.isFinite, bound.period > 0 else {
                        total = .infinity
                        return
                    }
                    let cycles = floor(2 * max(1, length) / bound.period)
                    total += cycles * CGFloat(bound.thresholds.count) + 1 + CGFloat(bound.thresholds.count)
                } else {
                    total += bound.count(length: length)
                }
                length = 0
                edges = 0
            }
            mutating func walk(_ p: CGPoint) {
                edges += 1
                if coarse {
                    length += abs(p.x - last.x) + abs(p.y - last.y)
                } else if p != last {
                    let dx = abs(p.x - last.x).nextUp
                    let dy = abs(p.y - last.y).nextUp
                    length = (length + hypot(dx, dy).nextUp.nextUp).nextUp
                }
                last = p
            }
            mutating func visit(_ e: CGPathElement) {
                switch e.type {
                case .moveToPoint: finish(); start = e.points[0]; last = start
                case .addLineToPoint: walk(e.points[0])
                case .addQuadCurveToPoint: walk(e.points[0]); walk(e.points[1])
                case .addCurveToPoint: walk(e.points[0]); walk(e.points[1]); walk(e.points[2])
                case .closeSubpath: walk(start); finish()
                @unknown default: total = .infinity
                }
            }
        }
    }

    func withBoundedDash(_ c: CGContext, path: CGPath? = nil, estimate: ((DashBound) -> CGFloat)? = nil, _ stroke: () -> Void) {
        guard !state.lineDash.isEmpty else { return stroke() }
        let bound: DashBound
        if let cachedDash, cachedDash.segments == state.lineDash {
            bound = cachedDash.bound
        } else {
            guard state.lineDash.contains(where: { $0 > 0 }) else { return stroke() }
            bound = DashBound(state.lineDash)
            cachedDash = (state.lineDash, bound)
        }
        let count = estimate?(bound) ?? bound.count(path: path ?? c.path)
        if count <= maxDashCount { return stroke() }
        c.setLineDash(phase: 0, lengths: [])
        stroke()
        applyLineDash(c)
    }

    func applyLineDash(_ c: CGContext) {
        let total = state.lineDash.reduce(CGFloat(0), +)
        if !total.isFinite || total <= 0 {
            c.setLineDash(phase: 0, lengths: [])
        } else {
            // CoreGraphics steps through the pattern to reach the phase, so reduce it to within one period first
            // (fmod is exact; offsets already inside the period are unchanged).
            let offset = CGFloat(state.lineDashOffset)
            c.setLineDash(phase: abs(offset) < total ? offset : fmod(offset, total), lengths: state.lineDash)
        }
    }

    // Canvas shadow offsets are in canvas pixels and ignore the CTM; CoreGraphics shadow offsets are in the
    // (y-up) base space, so Y is negated.
    func applyShadow(_ c: CGContext) {
        if state.shadowActive {
            let color = CGColor(colorSpace: Self.colorSpace, components: [
                CGFloat(state.shadowR) / 255.0, CGFloat(state.shadowG) / 255.0,
                CGFloat(state.shadowB) / 255.0, CGFloat(state.shadowA) / 255.0,
            ])
            let ox = Self.clampedShadowOffset(state.shadowOffsetX)
            let oy = Self.clampedShadowOffset(state.shadowOffsetY)
            c.setShadow(offset: CGSize(width: ox, height: -oy),
                        blur: CGFloat(Self.clampedShadowBlur(state.shadowBlur)), color: color)
        } else {
            c.setShadow(offset: .zero, blur: 0, color: nil)
        }
    }

    // MARK: Transform

    private var cgBaseTransform: CGAffineTransform {
        return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(height))
    }

    func setUserTransform(_ m: CGAffineTransform) {
        guard m.a.isFinite, m.b.isFinite, m.c.isFinite, m.d.isFinite, m.tx.isFinite, m.ty.isFinite else { return }
        state.setCtm(m)
        guard !state.singular, let c = ctx else { return }
        let desired = m.concatenating(cgBaseTransform)
        let current = c.ctm
        if current == desired { return }
        c.concatenate(desired.concatenating(current.inverted()))
    }

    func concatUserTransform(_ t: CGAffineTransform) {
        guard t.a.isFinite, t.b.isFinite, t.c.isFinite, t.d.isFinite, t.tx.isFinite, t.ty.isFinite else { return }
        let wasSingular = state.singular
        state.setCtm(t.concatenating(state.ctm))
        if !wasSingular && !state.singular { ctx?.concatenate(t) }
    }

    func translate(x: Double, y: Double) {
        guard x.isFinite, y.isFinite else { return }
        var m = state.ctm
        m.tx = m.a * CGFloat(x) + m.c * CGFloat(y) + m.tx
        m.ty = m.b * CGFloat(x) + m.d * CGFloat(y) + m.ty
        state.setCtm(m)
        if !state.singular { ctx?.translateBy(x: CGFloat(x), y: CGFloat(y)) }
    }

    func scale(x: Double, y: Double) {
        guard x.isFinite, y.isFinite else { return }
        let wasSingular = state.singular
        var m = state.ctm
        m.a *= CGFloat(x)
        m.b *= CGFloat(x)
        m.c *= CGFloat(y)
        m.d *= CGFloat(y)
        state.setCtm(m)
        if !wasSingular && !state.singular { ctx?.scaleBy(x: CGFloat(x), y: CGFloat(y)) }
    }

    func rotate(_ angle: Double) {
        guard angle.isFinite, angle != 0 else { return }
        let wasSingular = state.singular
        let cs = CGFloat(cos(angle)), sn = CGFloat(sin(angle))
        var m = state.ctm
        let a = m.a, b = m.b, cc = m.c, d = m.d
        m.a = a * cs + cc * sn
        m.b = b * cs + d * sn
        m.c = cc * cs - a * sn
        m.d = d * cs - b * sn
        state.setCtm(m)
        if !wasSingular && !state.singular { ctx?.rotate(by: CGFloat(angle)) }
    }

    // MARK: Solid paint & stroke state setters

    func setFill(r: Int, g: Int, b: Int, a: Int) {
        let cr = max(0, min(255, r))
        let cg = max(0, min(255, g))
        let cb = max(0, min(255, b))
        let ca = max(0, min(255, a))
        if state.fillPaint == nil && state.fillR == cr && state.fillG == cg && state.fillB == cb && state.fillA == ca {
            return
        }
        state.fillR = cr
        state.fillG = cg
        state.fillB = cb
        state.fillA = ca
        state.fillPaint = nil
        cgPaintDirty = true
    }

    func setStroke(r: Int, g: Int, b: Int, a: Int) {
        let cr = max(0, min(255, r))
        let cg = max(0, min(255, g))
        let cb = max(0, min(255, b))
        let ca = max(0, min(255, a))
        state.strokeR = cr
        state.strokeG = cg
        state.strokeB = cb
        state.strokeA = ca
        state.strokePaint = nil
        ctx?.setStrokeColor(red: CGFloat(cr) / 255.0, green: CGFloat(cg) / 255.0, blue: CGFloat(cb) / 255.0, alpha: CGFloat(ca) / 255.0)
    }

    func setLineWidth(_ lw: Double) {
        guard lw.isFinite, lw > 0 else { return }
        state.lineWidth = lw
        ctx?.setLineWidth(CGFloat(Self.clampedLineWidth(lw)))
    }

    func setMiterLimit(_ limit: Double) {
        guard limit.isFinite, limit > 0 else { return }
        state.miterLimit = limit
        ctx?.setMiterLimit(CGFloat(Self.clampedMiterLimit(limit)))
    }

    @inline(__always)
    static func exactInt(_ v: Double) -> Int? {
        guard v.isFinite, v >= -1_000_000.0, v <= 1_000_000.0, v.rounded(.towardZero) == v else { return nil }
        return Int(v)
    }
}
