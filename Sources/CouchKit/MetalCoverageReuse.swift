import CoreGraphics

struct MetalCoveragePath: Equatable {
    let path: CGPath
    let transform: CGAffineTransform
    let rule: CGPathFillRule
    let smooth: Bool

    init?(_ path: CGPath, _ transform: CGAffineTransform, _ rule: CGPathFillRule, smooth: Bool) {
        var count = 0
        path.applyWithBlock { _ in count += 1 }
        guard count <= 128 else { return nil }
        self.path = path
        self.transform = transform
        self.rule = rule
        self.smooth = smooth
    }
}

struct MetalCoverageKey: Equatable {
    let canvasID: Int
    let generation: UInt64
    let paths: [MetalCoveragePath]
    let integers: [Int]
    let scalars: [UInt64]

    init(_ canvas: CouchBitmapCanvas, paths: [MetalCoveragePath], integers: [Int], scalars: [Double] = []) {
        canvasID = canvas.id
        generation = canvas.generation
        self.paths = paths
        self.integers = [canvas.width, canvas.height] + integers
        self.scalars = scalars.map(\.bitPattern)
    }
}

struct MetalCoverageReuse<Value> {
    private var entries: [(key: MetalCoverageKey, value: Value, bytes: Int)] = []
    private var bytes = 0

    mutating func value(for key: MetalCoverageKey) -> Value? {
        guard let index = entries.firstIndex(where: { $0.key == key }) else { return nil }
        let entry = entries.remove(at: index)
        entries.append(entry)
        return entry.value
    }

    mutating func insert(_ value: Value, for key: MetalCoverageKey, bytes size: Int) {
        let limit = 2 * 1024 * 1024
        guard size <= limit else { return }
        while entries.count >= 32 || bytes + size > limit {
            bytes -= entries.removeFirst().bytes
        }
        entries.append((key, value, size))
        bytes += size
    }
}
