import Foundation
import CoreGraphics
import IOSurface

// Conservative record of which 32x32 pixel tiles of a buffer may hold non-zero pixels. Pixels outside marked
// tiles are guaranteed zero, so a full-canvas clearRect only has to zero the marked tiles. A HUD that clears and
// redraws a few panels each frame then touches a fraction of the buffer instead of all of it.
struct CanvasTileMask {
    static let tileShift = 5
    static let tileSize = 1 << tileShift
    let width: Int
    let height: Int
    let cols: Int
    let rows: Int
    private let wordsPerRow: Int
    private var bits: [UInt64]
    private(set) var isFull: Bool
    private(set) var isEmpty: Bool
    // Sum of the clamped pixel areas marked since the last reset (overlaps counted again): the requested
    // extent before rounding out to tiles. Diagnostics only.
    private(set) var markedPixels = 0

    init(width: Int, height: Int) {
        self.width = max(0, width)
        self.height = max(0, height)
        cols = (self.width + Self.tileSize - 1) >> Self.tileShift
        rows = (self.height + Self.tileSize - 1) >> Self.tileShift
        wordsPerRow = max(1, (cols + 63) >> 6)
        bits = [UInt64](repeating: 0, count: wordsPerRow * rows)
        isFull = false
        isEmpty = true
    }

    mutating func markAll() {
        isFull = true
        isEmpty = false
        markedPixels = width * height
    }

    // Pixels covered by the marked tiles (clamped to the buffer).
    var tilePixels: Int {
        var n = 0
        forEachRun { y0, y1, x0, x1 in n += (y1 - y0) * (x1 - x0) }
        return n
    }

    mutating func reset() {
        if !isEmpty {  // a full mask may still hold sparse bits from before it filled
            for i in bits.indices { bits[i] = 0 }
        }
        isFull = false
        isEmpty = true
        markedPixels = 0
    }

    // Marks the tiles overlapping the half-open pixel rect [x0, x1) x [y0, y1) (top-left origin), clamped.
    mutating func mark(x0: Int, y0: Int, x1: Int, y1: Int) {
        if isFull { return }
        let cx0 = max(0, x0), cy0 = max(0, y0), cx1 = min(width, x1), cy1 = min(height, y1)
        guard cx0 < cx1, cy0 < cy1 else { return }
        markedPixels += (cx1 - cx0) * (cy1 - cy0)
        let tc0 = cx0 >> Self.tileShift, tc1 = (cx1 - 1) >> Self.tileShift
        let tr0 = cy0 >> Self.tileShift, tr1 = (cy1 - 1) >> Self.tileShift
        if tc0 == 0 && tr0 == 0 && tc1 == cols - 1 && tr1 == rows - 1 {
            markAll()
            return
        }
        isEmpty = false
        for row in tr0...tr1 {
            let base = row * wordsPerRow
            for col in tc0...tc1 {
                bits[base + (col >> 6)] |= UInt64(1) << UInt64(col & 63)
            }
        }
    }

    // Marks a device-space rect (top-left origin, fractional), rounded outward.
    mutating func mark(_ r: CGRect) {
        if isFull { return }
        guard r.minX.isFinite, r.minY.isFinite, r.maxX.isFinite, r.maxY.isFinite, !r.isEmpty else {
            if !r.isEmpty { markAll() }
            return
        }
        let lim = CGFloat(Int32.max)
        mark(x0: Int(max(-lim, min(lim, r.minX.rounded(.down)))), y0: Int(max(-lim, min(lim, r.minY.rounded(.down)))),
             x1: Int(max(-lim, min(lim, r.maxX.rounded(.up)))), y1: Int(max(-lim, min(lim, r.maxY.rounded(.up)))))
    }

    mutating func formUnion(_ other: CanvasTileMask) {
        if isFull || other.isEmpty { return }
        if other.isFull || other.width != width || other.height != height { markAll(); return }
        if isEmpty { self = other; return }
        for i in bits.indices { bits[i] |= other.bits[i] }
        markedPixels += other.markedPixels
    }

    // Pixel rects (top-left origin, half-open) covering the marked tiles: one per horizontal run of tiles,
    // with a run merged into the rect directly above it when both span the same columns.
    func rects() -> [CouchOverlayRect] {
        var out: [CouchOverlayRect] = []
        var openAbove: [Int: Int] = [:], openHere: [Int: Int] = [:]  // x0 -> index in `out`, previous / this row
        var lastY = -1
        forEachRun { y0, y1, x0, x1 in
            if y0 != lastY { openAbove = lastY >= 0 && y0 == lastY + Self.tileSize ? openHere : [:]; openHere = [:]; lastY = y0 }
            if let i = openAbove[x0], out[i].width == x1 - x0 {
                out[i] = CouchOverlayRect(x: x0, y: out[i].y, width: x1 - x0, height: y1 - out[i].y)
                openHere[x0] = i
            } else {
                openHere[x0] = out.count
                out.append(CouchOverlayRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0))
            }
        }
        return out
    }

    // Calls body(y0, y1, x0, x1) for each horizontal run of marked tiles, clamped to the buffer.
    func forEachRun(_ body: (Int, Int, Int, Int) -> Void) {
        if isEmpty { return }
        if isFull {
            body(0, height, 0, width)
            return
        }
        for row in 0..<rows {
            let base = row * wordsPerRow
            var col = 0
            while col < cols {
                guard bits[base + (col >> 6)] & (UInt64(1) << UInt64(col & 63)) != 0 else { col += 1; continue }
                let start = col
                while col < cols && bits[base + (col >> 6)] & (UInt64(1) << UInt64(col & 63)) != 0 { col += 1 }
                let y0 = row << Self.tileShift
                body(y0, min(height, y0 + Self.tileSize), start << Self.tileShift, min(width, col << Self.tileShift))
            }
        }
    }
}

// Pixel storage for one canvas buffer: either heap memory or an IOSurface whose RGBA byte layout matches the
// heap layout exactly (stride == width * 4), so every CPU fast path is backing-agnostic.
// IOSurface CPU-access discipline: the canvas's active (drawing) buffer holds a read-write lock for as long as it
// is active; presented buffers are unlocked and only take short read-only locks for CPU reads (sync, getImageData).
final class PixelBufferBox {
    let bytes: UnsafeMutablePointer<UInt8>
    let pixels32: UnsafeMutablePointer<UInt32>
    let byteCount: Int
    let surface: IOSurfaceRef?
    private(set) var cpuWriteLocked = false
    // Both initializers zero the pixels, so a new buffer starts with no marked tiles.
    var tiles = CanvasTileMask(width: 0, height: 0)
    // Tiles where this buffer differs from the canvas's current content as of the last swap (nil: unknown,
    // sync everything). Maintained by CouchBitmapCanvas.swapToBackSlot / ensureBackSynced.
    var syncPending: CanvasTileMask?

    private struct SendablePropertyList: @unchecked Sendable {
        let value: CFPropertyList?
    }

    // 'RGBA' (kCVPixelFormatType_32RGBA): byte order R, G, B, A == CGImageAlphaInfo.premultipliedLast + byteOrder32Big.
    private static let rgbaPixelFormat: UInt32 = 0x5247_4241
    private static let sRGBPropertyList = SendablePropertyList(
        value: CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList()
    )

    init(byteCount: Int) {
        self.byteCount = byteCount
        let ptr = UnsafeMutablePointer<UInt8>.allocate(capacity: byteCount)
        ptr.initialize(repeating: 0, count: byteCount)
        self.bytes = ptr
        self.pixels32 = UnsafeMutableRawPointer(ptr).assumingMemoryBound(to: UInt32.self)
        self.surface = nil
    }

    init?(surfaceWidth width: Int, height: Int) {
        let rowBytes = width * 4
        let props: [CFString: Any] = [
            kIOSurfaceWidth: width,
            kIOSurfaceHeight: height,
            kIOSurfaceBytesPerElement: 4,
            kIOSurfaceBytesPerRow: rowBytes,
            kIOSurfacePixelFormat: Self.rgbaPixelFormat,
        ]
        guard let s = IOSurfaceCreate(props as CFDictionary),
              IOSurfaceGetBytesPerRow(s) == rowBytes,
              IOSurfaceGetWidth(s) == width,
              IOSurfaceGetHeight(s) == height,
              IOSurfaceLock(s, [], nil) == KERN_SUCCESS else { return nil }
        if let colorSpace = Self.sRGBPropertyList.value {
            IOSurfaceSetValue(s, "IOSurfaceColorSpace" as CFString, colorSpace)
        }
        let count = rowBytes * height
        let base = IOSurfaceGetBaseAddress(s)
        base.initializeMemory(as: UInt8.self, repeating: 0, count: count)
        IOSurfaceUnlock(s, [], nil)
        self.surface = s
        self.byteCount = count
        self.bytes = base.assumingMemoryBound(to: UInt8.self)
        self.pixels32 = base.assumingMemoryBound(to: UInt32.self)
    }

    var isInUseByCompositor: Bool {
        guard let s = surface else { return false }
        return IOSurfaceIsInUse(s)
    }

    func lockForCPUWrite() {
        guard let s = surface, !cpuWriteLocked else { return }
        if IOSurfaceLock(s, [], nil) == KERN_SUCCESS { cpuWriteLocked = true }
    }

    func unlockCPUWrite() {
        guard let s = surface, cpuWriteLocked else { return }
        IOSurfaceUnlock(s, [], nil)
        cpuWriteLocked = false
    }

    // Short read-only lock for CPU reads of a presented (unlocked) surface. Returns true if a lock was taken.
    func lockForCPURead() -> Bool {
        guard let s = surface, !cpuWriteLocked else { return false }
        return IOSurfaceLock(s, .readOnly, nil) == KERN_SUCCESS
    }

    func unlockCPURead() {
        guard let s = surface else { return }
        IOSurfaceUnlock(s, .readOnly, nil)
    }

    deinit {
        unlockCPUWrite()
        if surface == nil {
            bytes.deallocate()
        }
    }
}

let releasePixelBufferBox: CGDataProviderReleaseDataCallback = { info, _, _ in
    if let info = info {
        Unmanaged<PixelBufferBox>.fromOpaque(info).release()
    }
}
