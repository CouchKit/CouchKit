import Foundation
import CoreGraphics

// MARK: - Path Helpers Shared by Direct Calls and Draw-List Replay

extension CouchBitmapCanvas {
    @inline(__always)
    func pathContextForMutation() -> CGContext? {
        hasPendingRect = false
        pendingRectInvalid = true
        return state.singular ? nil : ctx
    }

    func pathBegin() {
        hasPendingRect = false
        pendingRectInvalid = false
        ctx?.beginPath()
    }

    func pathMoveTo(x: Double, y: Double) {
        guard x.isFinite, y.isFinite, let c = pathContextForMutation() else { return }
        c.move(to: CGPoint(x: x, y: y))
    }

    func pathLineTo(x: Double, y: Double) {
        guard x.isFinite, y.isFinite, let c = pathContextForMutation() else { return }
        if c.isPathEmpty {
            c.move(to: CGPoint(x: x, y: y))
        } else {
            c.addLine(to: CGPoint(x: x, y: y))
        }
    }

    func pathClose() {
        guard let c = ctx, !c.isPathEmpty else { return }
        c.closePath()
    }

    func pathQuadTo(cpx: Double, cpy: Double, x: Double, y: Double) {
        guard cpx.isFinite, cpy.isFinite, x.isFinite, y.isFinite, let c = pathContextForMutation() else { return }
        if c.isPathEmpty { c.move(to: CGPoint(x: cpx, y: cpy)) }
        c.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: cpx, y: cpy))
    }

    func pathBezierTo(c1x: Double, c1y: Double, c2x: Double, c2y: Double, x: Double, y: Double) {
        guard c1x.isFinite, c1y.isFinite, c2x.isFinite, c2y.isFinite, x.isFinite, y.isFinite,
              let c = pathContextForMutation() else { return }
        if c.isPathEmpty { c.move(to: CGPoint(x: c1x, y: c1y)) }
        c.addCurve(to: CGPoint(x: x, y: y), control1: CGPoint(x: c1x, y: c1y), control2: CGPoint(x: c2x, y: c2y))
    }

    func pathArcTo(x1: Double, y1: Double, x2: Double, y2: Double, r: Double) {
        guard x1.isFinite, y1.isFinite, x2.isFinite, y2.isFinite, r.isFinite, r >= 0,
              let c = pathContextForMutation() else { return }
        if c.isPathEmpty {
            c.move(to: CGPoint(x: x1, y: y1))
            return
        }
        let p0 = c.currentPointOfPath
        let p1 = CGPoint(x: x1, y: y1), p2 = CGPoint(x: x2, y: y2)
        let cross = (p1.x - p0.x) * (p2.y - p1.y) - (p1.y - p0.y) * (p2.x - p1.x)
        if p0 == p1 || p1 == p2 || r == 0 || cross == 0 {
            c.addLine(to: p1)
        } else {
            c.addArc(tangent1End: p1, tangent2End: p2, radius: CGFloat(r))
        }
    }

    func pathRect(x: Double, y: Double, w: Double, h: Double) {
        guard x.isFinite, y.isFinite, w.isFinite, h.isFinite else { return }
        if !pendingRectInvalid && !hasPendingRect && state.simpleCtm {
            let rx0 = state.tx + x * state.sx
            let ry0 = state.ty + y * state.sy
            let rx1 = state.tx + (x + w) * state.sx
            let ry1 = state.ty + (y + h) * state.sy
            if let ix0 = Self.exactInt(min(rx0, rx1)),
               let iy0 = Self.exactInt(min(ry0, ry1)),
               let ix1 = Self.exactInt(max(rx0, rx1)),
               let iy1 = Self.exactInt(max(ry0, ry1)) {
                hasPendingRect = true
                pendingClipX0 = ix0
                pendingClipY0 = iy0
                pendingClipX1 = ix1
                pendingClipY1 = iy1
            } else {
                pendingRectInvalid = true
            }
        } else {
            hasPendingRect = false
            pendingRectInvalid = true
        }
        if state.singular { return }
        ctx?.addRect(CGRect(x: x, y: y, width: w, height: h))
    }

    /// Reduces any finite angle to `[0, 2π)` while preserving exact `sin`/`cos` phase across the entire
    /// finite `Double` range (libm Payne-Hanek reduction via `atan2(sin, cos)` avoids 53-bit `fmod` phase loss).
    static func reduceAngle(_ angle: Double) -> Double {
        let tau = Double.pi * 2
        if angle == 0 || abs(angle) == tau {
            return 0
        }
        if angle > 0 && angle < tau {
            return angle
        }
        if angle > -tau && angle < 0 {
            let r = angle + tau
            return r >= tau ? 0 : r
        }
        var r = atan2(sin(angle), cos(angle))
        if r < 0 { r += tau }
        if r >= tau || r == 0 { return 0 }
        return r
    }

    /// Reduces arbitrary finite Canvas2D arc angles to an equivalent single-turn pair (`|end - start| <= 2π`)
    /// per the HTML Canvas 2D specification so CoreGraphics `CGContext.addArc` never iterates over unbounded
    /// revolutions (which can hang CoreGraphics on macOS 15 or drop arcs past 1,000 turns on newer macOS).
    static func normalizeArcAngles(start sa: Double, end ea: Double, ccw: Bool) -> (start: CGFloat, end: CGFloat) {
        let tau = Double.pi * 2
        let s = reduceAngle(sa)
        if sa == ea {
            return (CGFloat(s), CGFloat(s))
        }
        if !ccw {
            if ea > sa {
                let delta = ea - sa
                if delta >= tau {
                    return (CGFloat(s), CGFloat(s + tau))
                }
                return (CGFloat(s), CGFloat(s + delta))
            } else {
                let back = sa - ea
                if back < tau {
                    let sweep = tau - back
                    return (CGFloat(s), CGFloat(s + sweep))
                }
                let e = reduceAngle(ea)
                var sweep = e - s
                if sweep < 0 { sweep += tau }
                return (CGFloat(s), CGFloat(s + sweep))
            }
        } else {
            if sa > ea {
                let delta = sa - ea
                if delta >= tau {
                    return (CGFloat(s), CGFloat(s - tau))
                }
                return (CGFloat(s), CGFloat(s - delta))
            } else {
                let ahead = ea - sa
                if ahead < tau {
                    let sweep = tau - ahead
                    return (CGFloat(s), CGFloat(s - sweep))
                }
                let e = reduceAngle(ea)
                var sweep = s - e
                if sweep < 0 { sweep += tau }
                return (CGFloat(s), CGFloat(s - sweep))
            }
        }
    }

    func pathArc(cx: Double, cy: Double, r: Double, sa: Double, ea: Double, ccw: Bool) {
        guard cx.isFinite, cy.isFinite, r.isFinite, sa.isFinite, ea.isFinite, r >= 0,
              let c = pathContextForMutation() else { return }
        let (s, e) = Self.normalizeArcAngles(start: sa, end: ea, ccw: ccw)
        c.addArc(center: CGPoint(x: cx, y: cy), radius: CGFloat(r), startAngle: s, endAngle: e, clockwise: ccw)
    }

    func pathEllipse(cx: Double, cy: Double, rx: Double, ry: Double, rot: Double, sa: Double, ea: Double, ccw: Bool) {
        guard cx.isFinite, cy.isFinite, rx.isFinite, ry.isFinite, rot.isFinite, sa.isFinite, ea.isFinite,
              rx >= 0, ry >= 0, let c = pathContextForMutation() else { return }
        let tau = Double.pi * 2
        let fullSweep = ccw ? (sa - ea >= tau) : (ea - sa >= tau)
        let (s, e) = Self.normalizeArcAngles(start: sa, end: ea, ccw: ccw)
        let rNorm = Self.reduceAngle(rot)
        if fullSweep && rot == 0 && sa == 0 && c.isPathEmpty && rx > 0 && ry > 0 {
            c.addEllipse(in: CGRect(x: cx - rx, y: cy - ry, width: rx * 2, height: ry * 2))
        } else if rx == ry {
            let rotShift = CGFloat(rNorm)
            c.addArc(center: CGPoint(x: cx, y: cy), radius: CGFloat(rx),
                     startAngle: s + rotShift, endAngle: e + rotShift, clockwise: ccw)
        } else if rx > 0 && ry > 0 {
            c.saveGState()
            c.translateBy(x: CGFloat(cx), y: CGFloat(cy))
            c.rotate(by: CGFloat(rNorm))
            c.scaleBy(x: CGFloat(rx), y: CGFloat(ry))
            c.addArc(center: .zero, radius: 1, startAngle: s, endAngle: e, clockwise: ccw)
            c.restoreGState()
        } else {
            let sweep = Double(e - s)
            let cr = cos(rNorm), sr = sin(rNorm)
            let steps = 32
            for i in 0...steps {
                let t = Double(s) + sweep * Double(i) / Double(steps)
                let ux = rx * cos(t), uy = ry * sin(t)
                let p = CGPoint(x: cx + ux * cr - uy * sr, y: cy + ux * sr + uy * cr)
                if i == 0 && c.isPathEmpty { c.move(to: p) } else { c.addLine(to: p) }
            }
        }
    }

    func pathRoundRect(x: Double, y: Double, w: Double, h: Double, radius: Double) {
        guard x.isFinite, y.isFinite, w.isFinite, h.isFinite, radius.isFinite, let c = pathContextForMutation() else { return }
        let rr = max(0.0, min(radius, min(abs(w), abs(h)) * 0.5))
        let rect = CGRect(x: x, y: y, width: w, height: h)
        let path = CGPath(roundedRect: rect, cornerWidth: CGFloat(rr), cornerHeight: CGFloat(rr), transform: nil)
        c.addPath(path)
    }

    func pathRoundRect4(x x0: Double, y y0: Double, w w0: Double, h h0: Double, tl tl0: Double, tr tr0: Double, br br0: Double, bl bl0: Double) {
        guard x0.isFinite, y0.isFinite, w0.isFinite, h0.isFinite,
              tl0.isFinite, tr0.isFinite, br0.isFinite, bl0.isFinite, let c = pathContextForMutation() else { return }
        var x = x0, y = y0, w = w0, h = h0
        var tl = max(0, tl0), tr = max(0, tr0), br = max(0, br0), bl = max(0, bl0)
        if w < 0 { x += w; w = -w; swap(&tl, &tr); swap(&bl, &br) }
        if h < 0 { y += h; h = -h; swap(&tl, &bl); swap(&tr, &br) }
        var scale = 1.0
        if tl + tr > 0 { scale = min(scale, w / (tl + tr)) }
        if bl + br > 0 { scale = min(scale, w / (bl + br)) }
        if tl + bl > 0 { scale = min(scale, h / (tl + bl)) }
        if tr + br > 0 { scale = min(scale, h / (tr + br)) }
        if scale < 1 { tl *= scale; tr *= scale; br *= scale; bl *= scale }
        c.move(to: CGPoint(x: x + tl, y: y))
        c.addLine(to: CGPoint(x: x + w - tr, y: y))
        if tr > 0 { c.addArc(tangent1End: CGPoint(x: x + w, y: y), tangent2End: CGPoint(x: x + w, y: y + tr), radius: CGFloat(tr)) }
        c.addLine(to: CGPoint(x: x + w, y: y + h - br))
        if br > 0 { c.addArc(tangent1End: CGPoint(x: x + w, y: y + h), tangent2End: CGPoint(x: x + w - br, y: y + h), radius: CGFloat(br)) }
        c.addLine(to: CGPoint(x: x + bl, y: y + h))
        if bl > 0 { c.addArc(tangent1End: CGPoint(x: x, y: y + h), tangent2End: CGPoint(x: x, y: y + h - bl), radius: CGFloat(bl)) }
        c.addLine(to: CGPoint(x: x, y: y + tl))
        if tl > 0 { c.addArc(tangent1End: CGPoint(x: x, y: y), tangent2End: CGPoint(x: x + tl, y: y), radius: CGFloat(tl)) }
        c.closePath()
        c.move(to: CGPoint(x: x0, y: y0))
    }

    func replayCompactPathBatch(_ words: [Double]) {
        let end = words.count
        var i = 0
        while i < end {
            let op = Int(words[i])
            let a = i + 1
            switch op {
            case 1:
                pathBegin()
                i = a
            case 2:
                guard a + 2 <= end else { return }
                pathMoveTo(x: words[a], y: words[a + 1])
                i = a + 2
            case 3:
                guard a + 2 <= end else { return }
                pathLineTo(x: words[a], y: words[a + 1])
                i = a + 2
            case 4:
                pathClose()
                i = a
            case 5:
                guard a + 4 <= end else { return }
                pathQuadTo(cpx: words[a], cpy: words[a + 1], x: words[a + 2], y: words[a + 3])
                i = a + 4
            case 6:
                guard a + 6 <= end else { return }
                pathBezierTo(c1x: words[a], c1y: words[a + 1], c2x: words[a + 2], c2y: words[a + 3], x: words[a + 4], y: words[a + 5])
                i = a + 6
            case 7:
                guard a + 5 <= end else { return }
                pathArcTo(x1: words[a], y1: words[a + 1], x2: words[a + 2], y2: words[a + 3], r: words[a + 4])
                i = a + 5
            case 8:
                guard a + 4 <= end else { return }
                pathRect(x: words[a], y: words[a + 1], w: words[a + 2], h: words[a + 3])
                i = a + 4
            case 9:
                guard a + 6 <= end else { return }
                pathArc(cx: words[a], cy: words[a + 1], r: words[a + 2], sa: words[a + 3], ea: words[a + 4], ccw: words[a + 5] != 0)
                i = a + 6
            case 10:
                guard a + 8 <= end else { return }
                pathEllipse(cx: words[a], cy: words[a + 1], rx: words[a + 2], ry: words[a + 3], rot: words[a + 4], sa: words[a + 5], ea: words[a + 6], ccw: words[a + 7] != 0)
                i = a + 8
            case 11:
                guard a + 5 <= end else { return }
                pathRoundRect(x: words[a], y: words[a + 1], w: words[a + 2], h: words[a + 3], radius: words[a + 4])
                i = a + 5
            case 12:
                guard a + 8 <= end else { return }
                pathRoundRect4(x: words[a], y: words[a + 1], w: words[a + 2], h: words[a + 3], tl: words[a + 4], tr: words[a + 5], br: words[a + 6], bl: words[a + 7])
                i = a + 8
            default:
                return
            }
        }
    }

    func stashCurrentPath() {
        guard let c = ctx else { return }
        pathStash.append((c.isPathEmpty ? nil : c.path, hasPendingRect, pendingRectInvalid,
                          (pendingClipX0, pendingClipY0, pendingClipX1, pendingClipY1)))
        c.beginPath()
        hasPendingRect = false
        pendingRectInvalid = false
    }

    func unstashCurrentPath(floor: Int = 0) {
        guard let c = ctx, pathStash.count > floor, let entry = pathStash.popLast() else { return }
        c.beginPath()
        if let p = entry.path { c.addPath(p) }
        hasPendingRect = entry.hasPendingRect
        pendingRectInvalid = entry.pendingRectInvalid
        (pendingClipX0, pendingClipY0, pendingClipX1, pendingClipY1) = entry.clip
    }
}
