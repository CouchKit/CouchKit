import CoreGraphics
import Foundation

/// A clip path that is one simple convex polygon in canvas device pixels. A draw whose whole device extent lies
/// inside it, with a margin for the curve flattening, meets full coverage everywhere, so the clip changes no pixel.
struct ConvexClip {
    private struct Edge {
        let nx, ny, c: Double
    }

    private let edges: [Edge]
    /// Flattening error bound plus a fixed safety distance, in device pixels.
    private let margin: Double

    private static let curveSteps = 24
    private static let maxVertices = 1024
    private static let safety = 0.05

    /// `toDevice` maps the path's coordinates to canvas pixels (y down). Nil unless the path is exactly one closed,
    /// non-degenerate, convex, once-wound subpath.
    init?(path: CGPath, toDevice: CGAffineTransform) {
        var points = [CGPoint]()
        var subpaths = 0
        var started = false
        var closed = false
        var failed = false
        var deviation = 0.0
        var current = CGPoint.zero
        func device(_ p: CGPoint) -> CGPoint { p.applying(toDevice) }
        func begin() {
            if closed { failed = true; return }
            if !started {
                subpaths += 1
                if subpaths > 1 { failed = true; return }
                points.append(current)
                started = true
            }
        }
        path.applyWithBlock { raw in
            if failed { return }
            let e = raw.pointee
            let p = e.points
            switch e.type {
            case .moveToPoint:
                current = device(p[0])
                started = false
                closed = false
            case .addLineToPoint:
                begin()
                if failed { return }
                current = device(p[0])
                points.append(current)
            case .addQuadCurveToPoint, .addCurveToPoint:
                begin()
                if failed { return }
                let isCubic = e.type == .addCurveToPoint
                let a = current
                let c1 = device(p[0])
                let c2 = isCubic ? device(p[1]) : c1
                let b = device(p[isCubic ? 2 : 1])
                let bound = isCubic
                    ? 6 * max(hypot(a.x - 2 * c1.x + c2.x, a.y - 2 * c1.y + c2.y),
                              hypot(c1.x - 2 * c2.x + b.x, c1.y - 2 * c2.y + b.y))
                    : 2 * hypot(a.x - 2 * c1.x + b.x, a.y - 2 * c1.y + b.y)
                let dt = 1.0 / Double(Self.curveSteps)
                deviation = max(deviation, bound * dt * dt / 8)
                for i in 1...Self.curveSteps {
                    let t = Double(i) * dt, u = 1 - t
                    let x, y: Double
                    if isCubic {
                        x = u*u*u*a.x + 3*u*u*t*c1.x + 3*u*t*t*c2.x + t*t*t*b.x
                        y = u*u*u*a.y + 3*u*u*t*c1.y + 3*u*t*t*c2.y + t*t*t*b.y
                    } else {
                        x = u*u*a.x + 2*u*t*c1.x + t*t*b.x
                        y = u*u*a.y + 2*u*t*c1.y + t*t*b.y
                    }
                    points.append(CGPoint(x: x, y: y))
                }
                current = b
            case .closeSubpath:
                if started { closed = true }
            @unknown default:
                failed = true
            }
            if points.count > Self.maxVertices { failed = true }
        }
        guard !failed, subpaths == 1, points.count >= 3,
              points.allSatisfy({ $0.x.isFinite && $0.y.isFinite && abs($0.x) < 1e7 && abs($0.y) < 1e7 })
        else { return nil }

        var vertices = [CGPoint]()
        for p in points where vertices.last.map({ hypot($0.x - p.x, $0.y - p.y) > 1e-9 }) ?? true { vertices.append(p) }
        while vertices.count > 1, let f = vertices.first, let l = vertices.last, hypot(f.x - l.x, f.y - l.y) <= 1e-9 {
            vertices.removeLast()
        }
        guard vertices.count >= 3 else { return nil }

        var area2 = 0.0
        for i in vertices.indices {
            let a = vertices[i], b = vertices[(i + 1) % vertices.count]
            area2 += a.x * b.y - b.x * a.y
        }
        guard abs(area2) > 1e-6 else { return nil }
        let sign: Double = area2 > 0 ? 1 : -1

        var turning = 0.0
        var built = [Edge]()
        let tolerance = 1e-9
        for i in vertices.indices {
            let a = vertices[i], b = vertices[(i + 1) % vertices.count], c = vertices[(i + 2) % vertices.count]
            let ux = b.x - a.x, uy = b.y - a.y, vx = c.x - b.x, vy = c.y - b.y
            let cross = ux * vy - uy * vx
            let scale = hypot(ux, uy) * hypot(vx, vy)
            if cross * sign < -tolerance * scale { return nil }
            turning += atan2(cross, ux * vx + uy * vy)
            let length = hypot(ux, uy)
            // Inward normal of the edge a->b for the polygon's orientation.
            let nx = -uy / length * sign, ny = ux / length * sign
            built.append(Edge(nx: nx, ny: ny, c: nx * a.x + ny * a.y))
        }
        guard abs(abs(turning) - 2 * .pi) < 1e-6 else { return nil }
        edges = built
        margin = deviation + Self.safety
    }

    /// True when every pixel whose centre lies in the device rectangle has full coverage. The rectangle is grown by
    /// half a pixel because a pixel is written when its centre is inside, and its square then reaches half a pixel out.
    func covers(minX: Double, minY: Double, maxX: Double, maxY: Double) -> Bool {
        guard minX.isFinite, minY.isFinite, maxX.isFinite, maxY.isFinite else { return false }
        let x0 = minX - 0.5, y0 = minY - 0.5, x1 = maxX + 0.5, y1 = maxY + 0.5
        for e in edges {
            for (x, y) in [(x0, y0), (x1, y0), (x0, y1), (x1, y1)] where e.nx * x + e.ny * y - e.c < margin { return false }
        }
        return true
    }
}
