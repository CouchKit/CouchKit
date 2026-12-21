import Foundation
import CoreGraphics
import CoreImage

// A parsed, non-identity Canvas2D `filter` chain. The shim encodes it as [opcode, amount]* pairs with amounts
// already validated and clamped (lengths in px, angles in radians); the color matrices are the Filter Effects
// spec's shorthand definitions, computed on gamma-encoded sRGB values as browsers do.
final class CanvasFilter {
    enum Stage {
        case blur(sigma: Double)
        case colorMatrix(r: CIVector, g: CIVector, b: CIVector, a: CIVector, bias: CIVector)
    }

    /// Upper bound on Gaussian blur radius (px) — both per-stage and cumulative across chained blurs —
    /// so hostile values cannot overflow spread or stall software CoreImage.
    static let maxBlurSigma = 128.0
    /// Upper bound on distinct blur stages retained in a single filter chain.
    static let maxBlurStages = 8
    /// Upper bound on brightness/contrast/saturate factors so 8-bit sRGB saturation stays identical without
    /// overflowing CoreImage's internal float32 vectors to Infinity/NaN.
    static let maxColorFactor = 65_536.0

    let stages: [Stage]
    // Pixels a filtered draw can spread beyond the shape's own bounds (3 sigma of all blurs combined).
    let spread: CGFloat

    init?(encoded: [Double]) {
        var stages: [Stage] = []
        var sigmaSum = 0.0
        var blurStageCount = 0
        var i = 0
        while i + 1 < encoded.count {
            let amount = encoded[i + 1]
            guard amount.isFinite, let opcode = CouchBitmapCanvas.exactInt(encoded[i]),
                  let stage = Self.stage(opcode: opcode, amount: amount) else { return nil }
            if case let .blur(sigma) = stage {
                let remaining = Self.maxBlurSigma - sigmaSum
                if remaining > 0 && blurStageCount < Self.maxBlurStages {
                    let effective = min(sigma, remaining)
                    sigmaSum += effective
                    blurStageCount += 1
                    stages.append(.blur(sigma: effective))
                }
            } else {
                stages.append(stage)
            }
            i += 2
        }
        guard !stages.isEmpty else { return nil }
        self.stages = stages
        self.spread = CGFloat(min(sigmaSum * 3, Double(CouchBitmapCanvas.maxDimension)).rounded(.up))
    }

    private static func stage(opcode: Int, amount v: Double) -> Stage? {
        switch opcode {
        case 0: return v > 0 ? .blur(sigma: min(v, Self.maxBlurSigma)) : nil
        case 1:
            guard v >= 0 else { return nil }
            return linear(slope: min(v, Self.maxColorFactor), intercept: 0)
        case 2:
            guard v >= 0 else { return nil }
            let f = min(v, Self.maxColorFactor)
            return linear(slope: f, intercept: 0.5 - 0.5 * f)
        case 3:
            let s = 1 - min(1, max(0, v))
            return matrix([0.2126 + 0.7874 * s, 0.7152 - 0.7152 * s, 0.0722 - 0.0722 * s,
                           0.2126 - 0.2126 * s, 0.7152 + 0.2848 * s, 0.0722 - 0.0722 * s,
                           0.2126 - 0.2126 * s, 0.7152 - 0.7152 * s, 0.0722 + 0.9278 * s])
        case 4:
            guard v >= 0 else { return nil }
            let f = min(v, Self.maxColorFactor)
            return matrix([0.213 + 0.787 * f, 0.715 - 0.715 * f, 0.072 - 0.072 * f,
                           0.213 - 0.213 * f, 0.715 + 0.285 * f, 0.072 - 0.072 * f,
                           0.213 - 0.213 * f, 0.715 - 0.715 * f, 0.072 + 0.928 * f])
        case 5:
            let s = 1 - min(1, max(0, v))
            return matrix([0.393 + 0.607 * s, 0.769 - 0.769 * s, 0.189 - 0.189 * s,
                           0.349 - 0.349 * s, 0.686 + 0.314 * s, 0.168 - 0.168 * s,
                           0.272 - 0.272 * s, 0.534 - 0.534 * s, 0.131 + 0.869 * s])
        case 6:
            let cs = cos(v), sn = sin(v)
            return matrix([0.213 + cs * 0.787 - sn * 0.213, 0.715 - cs * 0.715 - sn * 0.715, 0.072 - cs * 0.072 + sn * 0.928,
                           0.213 - cs * 0.213 + sn * 0.143, 0.715 + cs * 0.285 + sn * 0.140, 0.072 - cs * 0.072 - sn * 0.283,
                           0.213 - cs * 0.213 - sn * 0.787, 0.715 - cs * 0.715 + sn * 0.715, 0.072 + cs * 0.928 + sn * 0.072])
        case 7:
            let a = min(1, max(0, v))
            return linear(slope: 1 - 2 * a, intercept: a)
        case 8:
            let a = min(1, max(0, v))
            return .colorMatrix(r: CIVector(x: 1, y: 0, z: 0, w: 0), g: CIVector(x: 0, y: 1, z: 0, w: 0),
                                b: CIVector(x: 0, y: 0, z: 1, w: 0), a: CIVector(x: 0, y: 0, z: 0, w: CGFloat(a)),
                                bias: CIVector(x: 0, y: 0, z: 0, w: 0))
        default: return nil
        }
    }

    private static func linear(slope: Double, intercept: Double) -> Stage {
        let s = CGFloat(slope), b = CGFloat(intercept)
        return .colorMatrix(r: CIVector(x: s, y: 0, z: 0, w: 0), g: CIVector(x: 0, y: s, z: 0, w: 0),
                            b: CIVector(x: 0, y: 0, z: s, w: 0), a: CIVector(x: 0, y: 0, z: 0, w: 1),
                            bias: CIVector(x: b, y: b, z: b, w: 0))
    }

    private static func matrix(_ m: [Double]) -> Stage {
        let v = m.map { CGFloat($0) }
        return .colorMatrix(r: CIVector(x: v[0], y: v[1], z: v[2], w: 0), g: CIVector(x: v[3], y: v[4], z: v[5], w: 0),
                            b: CIVector(x: v[6], y: v[7], z: v[8], w: 0), a: CIVector(x: 0, y: 0, z: 0, w: 1),
                            bias: CIVector(x: 0, y: 0, z: 0, w: 0))
    }

    // Each primitive clamps to [0, 1] before the next, per the Filter Effects model.
    func apply(to input: CIImage, region: CGRect) -> CIImage {
        var image = input
        for stage in stages {
            switch stage {
            case let .blur(sigma):
                image = image.applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: sigma]).cropped(to: region)
            case let .colorMatrix(r, g, b, a, bias):
                image = image.applyingFilter("CIColorMatrix", parameters: [
                    "inputRVector": r, "inputGVector": g, "inputBVector": b, "inputAVector": a, "inputBiasVector": bias,
                ]).applyingFilter("CIColorClamp")
            }
        }
        return image
    }

    // No color management: the filter math runs on the canvas's raw sRGB values.
    static let ciContext = CIContext(options: [
        .workingColorSpace: NSNull(),
        .outputColorSpace: NSNull(),
        .cacheIntermediates: false,
    ])
}

// MARK: - Canvas filter pipeline

extension CouchBitmapCanvas {
    private func filterScratchContext() -> CGContext? {
        if let c = filterScratch, c.width == width, c.height == height { return c }
        guard let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: Self.colorSpace, bitmapInfo: Self.bitmapInfo.rawValue),
              c.bytesPerRow == width * 4, c.data != nil else { return nil }
        c.translateBy(x: 0, y: CGFloat(height))
        c.scaleBy(x: 1, y: -1)
        filterScratch = c
        return c
    }

    // Integer device-space rect a filtered draw must render: the shape's bounds (or the whole canvas) intersected
    // with the clip, both grown by the filter's spread so blur from just outside still reaches visible pixels.
    func filterRegion(_ main: CGContext, bounds: CGRect?, spread: CGFloat) -> CGRect? {
        var r = CGRect(x: 0, y: 0, width: width, height: height)
        if let b = bounds, !b.isNull, !b.isInfinite, b.minX.isFinite, b.minY.isFinite, b.maxX.isFinite, b.maxY.isFinite {
            r = r.intersection(b.insetBy(dx: -spread - 1, dy: -spread - 1))
        }
        if state.clipped {
            let clip = state.hasClipRect
                ? CGRect(x: state.clipX0, y: state.clipY0, width: state.clipX1 - state.clipX0, height: state.clipY1 - state.clipY0)
                : main.boundingBoxOfClipPath.applying(state.ctm)
            if !clip.isNull, !clip.isInfinite,
               clip.minX.isFinite, clip.minY.isFinite, clip.maxX.isFinite, clip.maxY.isFinite {
                r = r.intersection(clip.insetBy(dx: -spread, dy: -spread))
            }
        }
        if r.isNull || r.isEmpty { return nil }
        r = r.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        return r.isNull || r.isEmpty ? nil : r
    }

    // Canvas2D filter model: `draw` (one of this canvas's own slow-path draw calls) renders the shape alone into a
    // scratch context, with no globalAlpha, compositing, shadow or clip; the filter runs on that image; the result
    // is composited onto the canvas with the real globalAlpha, composite operation, shadow and clip.
    func drawFiltered(_ filter: CanvasFilter, bounds: CGRect?, _ draw: () -> Void) {
        guard let main = ctx, state.canUseCGTransform,
              let region = filterRegion(main, bounds: bounds, spread: filter.spread),
              let scratch = filterScratchContext(), let scratchBytes = scratch.data else { return }
        syncCGPaintIfNeeded()
        ensureBackSynced()
        let x0 = Int(region.minX), y0 = Int(region.minY), w = Int(region.width), h = Int(region.height)
        let rowBytes = width * 4
        for row in y0..<(y0 + h) {
            (scratchBytes + row * rowBytes + x0 * 4).initializeMemory(as: UInt8.self, repeating: 0, count: w * 4)
        }

        let saved = state
        scratch.saveGState()
        scratch.concatenate(state.ctm)
        if !main.isPathEmpty, let path = main.path { scratch.addPath(path) }
        state.alpha = 1
        state.composite = .sourceOver
        state.shadowActive = false
        state.filter = nil
        state.clipped = false
        state.hasClipRect = false
        applyStateToContext(scratch)
        ctx = scratch
        draw()
        ctx = main
        state = saved
        scratch.beginPath()
        scratch.restoreGState()

        // Memory row 0 is the canvas top; Core Image's origin is bottom-left.
        let ciRegion = CGRect(x: x0, y: height - y0 - h, width: w, height: h)
        let input = CIImage(bitmapData: Data(bytesNoCopy: scratchBytes, count: rowBytes * height, deallocator: .none),
                            bytesPerRow: rowBytes, size: CGSize(width: width, height: height),
                            format: .RGBA8, colorSpace: nil)
        let output = filter.apply(to: input.cropped(to: ciRegion), region: ciRegion)
        let outBytes = w * h * 4
        if (filterOutput?.byteCount ?? 0) < outBytes { filterOutput = PixelBufferBox(byteCount: outBytes) }
        guard let box = filterOutput else { return }
        CanvasFilter.ciContext.render(output, toBitmap: box.bytes, rowBytes: w * 4, bounds: ciRegion,
                                      format: .RGBA8, colorSpace: nil)
        let retained = Unmanaged.passRetained(box).toOpaque()
        guard let provider = CGDataProvider(dataInfo: retained, data: box.bytes, size: outBytes,
                                            releaseData: releasePixelBufferBox) else {
            Unmanaged<PixelBufferBox>.fromOpaque(retained).release()
            return
        }
        guard let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                  space: Self.colorSpace, bitmapInfo: Self.bitmapInfo, provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return }
        main.saveGState()
        main.concatenate(main.ctm.inverted())
        main.interpolationQuality = .none
        withComposite(main, layerForShadow: false) { c in
            c.draw(image, in: CGRect(x: x0, y: height - y0 - h, width: w, height: h))
        }
        main.restoreGState()
        markDirty()
    }
}
