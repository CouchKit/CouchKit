import Foundation

/// Transparent canvases kept between image assists, one per destination size in use, most recently used first.
/// A frame that draws sprites onto the screen and onto a smaller layer alternates sizes, and a single kept canvas
/// would be rebuilt and cleared at every switch. Callers hand each canvas back as transparent as they took it.
/// The pool never holds more than `maxCanvases` canvases or `maxBytes` bytes. Larger canvases are temporary.
final class MetalScratchPool {
    static let maxCanvases = 4
    static let maxBytes = 12 * 1024 * 1024

    private var kept: [CouchBitmapCanvas] = []
    private(set) var builds = 0, reuses = 0, evictions = 0

    func take(width: Int, height: Int) -> CouchBitmapCanvas? {
        if let i = kept.firstIndex(where: { $0.width == width && $0.height == height }) {
            if i != 0 { kept.insert(kept.remove(at: i), at: 0) }
            reuses += 1
            return kept[0]
        }
        let fresh = CouchBitmapCanvas(id: -1)
        fresh.resize(w: width, h: height)
        guard fresh.ctx != nil, fresh.bytes != nil else { return nil }
        builds += 1
        guard fresh.width * fresh.height * 4 <= Self.maxBytes else { return fresh }
        kept.insert(fresh, at: 0)
        while kept.count > 1, kept.count > Self.maxCanvases || kept.reduce(0, { $0 + $1.width * $1.height * 4 }) > Self.maxBytes {
            kept.removeLast()
            evictions += 1
        }
        return fresh
    }

    var count: Int { kept.count }

    /// Test hook: true when no pixel of any kept canvas is set.
    var isClean: Bool {
        kept.allSatisfy { canvas in
            guard let bytes = canvas.bytes else { return true }
            return UnsafeBufferPointer(start: bytes, count: canvas.width * canvas.height * 4).allSatisfy { $0 == 0 }
        }
    }
}
