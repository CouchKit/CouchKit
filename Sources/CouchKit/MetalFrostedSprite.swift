import CoreGraphics

/// A resident sprite drawn 1:1 through `blur(sigma)` and an optional clip, exactly as the CPU filter pipeline
/// does it (see `CouchBitmapCanvas.drawFiltered`). The sprite never leaves the GPU: Core Image blurs the cached
/// texture in destination coordinates inside the submission's command buffer, and the result is composed with the
/// clip coverage that Quartz would have applied.
struct MetalFrostedSprite {
    /// Cached sprite id.
    let source: Int
    /// Device position of the sprite's top-left corner. It may lie partly outside the region or the canvas.
    let x, y: Int
    /// Integer device rect that the CPU path renders and composes, inside the canvas.
    let region: ResidentMetalCanvas.Crop
    let sigma: Double
    /// One 8-bit clip coverage byte per region pixel, nil when no clip applies.
    let coverage: [UInt8]?

    static let maxRegionBytes = 4 * 1024 * 1024
    static let maxOffset = 1 << 16
}

extension CouchBitmapCanvas {
    /// The clip coverage Quartz applies to a draw over `region`, one byte per pixel. The coverage is read by
    /// drawing opaque white through the live clip onto a cleared copy of the region of this canvas's own CPU
    /// buffer, then putting the previous bytes back. Nothing is read from the GPU, no damage is recorded and the
    /// buffer is left byte for byte as it was, so no front-to-back sync is needed.
    func clipCoverage(x0: Int, y0: Int, w: Int, h: Int) -> [UInt8]? {
        withClearedBitmapRegion(x0: x0, y0: y0, w: w, h: h) { context in
            context.concatenate(context.ctm.inverted())
            context.fill(CGRect(x: x0, y: height - y0 - h, width: w, height: h))
        }
    }

    /// Measure the rectangle in the live Quartz transform and clip, preserving the current path and CPU bytes.
    func fillRectCoverage(_ rect: CGRect, in region: PixelBounds) -> [UInt8]? {
        withClearedBitmapRegion(x0: region.x0, y0: region.y0, w: region.x1 - region.x0, h: region.y1 - region.y0) { context in
            let path = context.isPathEmpty ? nil : context.path
            context.fill(rect)
            context.beginPath()
            if let path { context.addPath(path) }
        }
    }

    private func withClearedBitmapRegion(x0: Int, y0: Int, w: Int, h: Int,
                                         draw: (CGContext) -> Void) -> [UInt8]? {
        guard let main = ctx, let data = main.data, main.bytesPerRow == width * 4, main.width == width,
              main.height == height, x0 >= 0, y0 >= 0, w > 0, h > 0, x0 + w <= width, y0 + h <= height else { return nil }
        let rowBytes = width * 4
        var saved = [UInt8](repeating: 0, count: w * h * 4)
        saved.withUnsafeMutableBytes { saved in
            for row in 0..<h {
                let line = data + (y0 + row) * rowBytes + x0 * 4
                memcpy(saved.baseAddress! + row * w * 4, line, w * 4)
                memset(line, 0, w * 4)
            }
        }
        // Flush lazy CG paint state before saveGState so restoreGState preserves synced outer paint and antialiasing.
        syncCGPaintIfNeeded()
        main.setAllowsAntialiasing(state.smooth)
        main.setShouldAntialias(state.smooth)
        main.saveGState()
        main.setBlendMode(.normal)
        main.setAlpha(1)
        main.setShadow(offset: .zero, blur: 0, color: nil)
        main.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        draw(main)
        main.restoreGState()
        var coverage = [UInt8](repeating: 0, count: w * h)
        for row in 0..<h {
            let line = (data + (y0 + row) * rowBytes + x0 * 4).assumingMemoryBound(to: UInt8.self)
            for column in 0..<w { coverage[row * w + column] = line[column * 4 + 3] }
            _ = saved.withUnsafeBytes { memcpy(line, $0.baseAddress! + row * w * 4, w * 4) }
        }
        return coverage
    }
}
