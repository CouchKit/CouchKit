import Foundation
import IOSurface

/// A rect in canvas pixels, top-left origin.
public struct CouchOverlayRect: Equatable, Sendable {
    public let x: Int, y: Int, width: Int, height: Int
    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

/// One frame of the main 2D canvas for a surface that composites it (premultiplied RGBA8, top-left origin).
/// The consumer keeps up to `maxTargets` copies (a ring, so it never overwrites one still in flight); this
/// frame updates and draws copy `target`. `bytes` is valid only during the call. `changed` lists the regions
/// that differ from copy `target`'s contents; `reallocate` means that copy must take every pixel (first use,
/// a size change, or a reset). `isBlank` means every pixel is transparent, so drawing can be skipped.
public struct CouchOverlayFrame {
    public let bytes: UnsafePointer<UInt8>
    public let width: Int
    public let height: Int
    public let rowBytes: Int
    public let changed: [CouchOverlayRect]
    public let reallocate: Bool
    public let isBlank: Bool
    public let target: Int
    /// Diagnostics: pixels written since the previous frame (marked areas, before and after rounding to tiles).
    public let damagePixels: Int
    public let damageTilePixels: Int
    /// Zero-copy frames: the canvas's front IOSurface (premultiplied RGBA, stride `rowBytes`), to sample in
    /// place instead of uploading `changed`. The consumer holds an IOSurface use count while the GPU reads it.
    public let surface: IOSurfaceRef?

    public static let maxTargets = 4
}
