import Foundation

/// Latency and input-delivery figures for one phone seat, over its recent samples.
///
/// Times are milliseconds. `nil` means not measured yet: the phone has sent no stamped sample, no ping with a
/// round-trip time, or the game has not polled the seat since it was taken.
public struct CouchPadSeatStats: Sendable, Equatable {
    public var slot: Int
    /// Samples (`t:'s'`) received since the seat was taken.
    public var samples: Int
    /// Sample rate over the recent window.
    public var samplesPerSecond: Double
    /// How old the newest sample was when a frame polled the seat.
    public var sampleAgeP50Ms: Double?
    public var sampleAgeP95Ms: Double?
    /// Arrival delay beyond the fastest recent sample (one-way delay variation). A head-of-line stall on the socket
    /// shows up here as a spike, independent of clock offset between phone and TV.
    public var transitJitterP50Ms: Double?
    public var transitJitterP95Ms: Double?
    public var transitJitterMaxMs: Double?
    /// Round-trip time the phone measured with ping/pong and reported back.
    public var rttP50Ms: Double?
    public var rttP95Ms: Double?
    /// Presses released before the next frame polled. The latch delivered them for one frame.
    public var tapsLatched: Int
    /// Extra presses of a button that was already pressed and released within the same frame. Those merge into one.
    public var tapsMerged: Int
}

/// Fixed-capacity ring of recent values.
struct CouchPadRing {
    private var values: [Double]
    private var next = 0
    private(set) var count = 0

    init(capacity: Int) {
        values = Array(repeating: 0, count: max(1, capacity))
    }

    mutating func append(_ v: Double) {
        values[next] = v
        next = (next + 1) % values.count
        count = min(count + 1, values.count)
    }

    /// Oldest to newest.
    var ordered: [Double] {
        if count < values.count { return Array(values[0..<count]) }
        return Array(values[next...] + values[..<next])
    }

    var newest: Double? { count == 0 ? nil : values[(next - 1 + values.count) % values.count] }
    var oldest: Double? { count == 0 ? nil : values[count < values.count ? 0 : next] }

    /// Nearest-rank percentiles (`p` in 0...1) of the values in the ring.
    func percentiles(_ ps: [Double]) -> [Double]? {
        guard count > 0 else { return nil }
        let sorted = ordered.sorted()
        return ps.map { p in sorted[min(sorted.count - 1, max(0, Int((p * Double(sorted.count)).rounded(.up)) - 1))] }
    }
}

/// Per-seat button latch and latency bookkeeping. Owned by `CouchPadServer` under its lock.
///
/// A press that starts and ends between two frames would never be seen by a game that polls `getGamepads()` once
/// per frame. Rising edges are therefore latched until the next frame consumes them: that frame sees the button
/// down, even if it is already up again. Buttons that are only held are delivered as they are, so a release is
/// never delayed.
struct CouchPadSeatTelemetry {
    static let sampleWindow = 256
    static let rttWindow = 64

    private(set) var heldMask = 0
    /// Buttons with a rising edge since the last frame consumed the latch.
    private(set) var risenMask = 0
    private var frame: UInt64 = 0
    private var frameMask = 0
    private(set) var samples = 0
    private(set) var tapsLatched = 0
    private(set) var tapsMerged = 0
    private var lastSampleAt: CFAbsoluteTime = 0
    private var arrivals = CouchPadRing(capacity: 64)
    private var sampleAgeMs = CouchPadRing(capacity: sampleWindow)
    /// Arrival time minus the phone's send stamp, relative to the first stamped sample (removes the clock offset).
    private var transitMs = CouchPadRing(capacity: sampleWindow)
    private var transitBase: Double?
    private var rttMs = CouchPadRing(capacity: rttWindow)

    /// Records one sample. `sentAtMs` is the phone's own clock at send (`c`), when it stamped the sample.
    mutating func recordSample(mask: Int, sentAtMs: Double?, now: CFAbsoluteTime) {
        let rising = mask & ~heldMask
        tapsMerged += (rising & risenMask).nonzeroBitCount
        risenMask |= rising
        heldMask = mask
        samples += 1
        lastSampleAt = now
        arrivals.append(now)
        if let c = sentAtMs, c.isFinite, c >= 0, c <= 1e15 {
            let offset = now * 1000 - c
            if offset.isFinite {
                if transitBase == nil { transitBase = offset }
                if let base = transitBase {
                    let delta = offset - base
                    if delta.isFinite { transitMs.append(delta) }
                }
            }
        }
    }

    mutating func recordRTT(ms: Double) {
        guard ms.isFinite, ms >= 0, ms <= 60_000 else { return }
        rttMs.append(ms)
    }

    /// Buttons for `frame`. The first call in a frame consumes the latch; later calls in that frame repeat its answer.
    mutating func buttons(forFrame f: UInt64, now: CFAbsoluteTime) -> Int {
        if f != 0 && f == frame { return frameMask }
        tapsLatched += (risenMask & ~heldMask).nonzeroBitCount
        let delivered = heldMask | risenMask
        risenMask = 0
        if samples > 0 { sampleAgeMs.append(max(0, (now - lastSampleAt) * 1000)) }
        frame = f
        frameMask = delivered
        return delivered
    }

    func stats(slot: Int) -> CouchPadSeatStats {
        var rate = 0.0
        if arrivals.count > 1, let first = arrivals.oldest, let last = arrivals.newest, last > first {
            rate = Double(arrivals.count - 1) / (last - first)
        }
        let age = sampleAgeMs.percentiles([0.5, 0.95])
        let rtt = rttMs.percentiles([0.5, 0.95])
        var jitter: [Double]?
        var jitterMax: Double?
        if transitMs.count > 0 {
            let values = transitMs.ordered
            let floor = values.min() ?? 0
            var ring = CouchPadRing(capacity: values.count)
            for v in values { ring.append(v - floor) }
            jitter = ring.percentiles([0.5, 0.95])
            jitterMax = (values.max() ?? floor) - floor
        }
        return CouchPadSeatStats(
            slot: slot,
            samples: samples,
            samplesPerSecond: rate,
            sampleAgeP50Ms: age?[0],
            sampleAgeP95Ms: age?[1],
            transitJitterP50Ms: jitter?[0],
            transitJitterP95Ms: jitter?[1],
            transitJitterMaxMs: jitterMax,
            rttP50Ms: rtt?[0],
            rttP95Ms: rtt?[1],
            tapsLatched: tapsLatched,
            tapsMerged: tapsMerged
        )
    }
}

extension CouchPadSeatStats {
    /// The seat as `CouchKit.padStats()` returns it. Unmeasured figures are left out.
    public var jsValue: [String: Double] {
        var out: [String: Double] = [
            "slot": Double(slot),
            "samples": Double(samples),
            "samplesPerSecond": samplesPerSecond,
            "tapsLatched": Double(tapsLatched),
            "tapsMerged": Double(tapsMerged),
        ]
        out["sampleAgeP50Ms"] = sampleAgeP50Ms
        out["sampleAgeP95Ms"] = sampleAgeP95Ms
        out["transitJitterP50Ms"] = transitJitterP50Ms
        out["transitJitterP95Ms"] = transitJitterP95Ms
        out["transitJitterMaxMs"] = transitJitterMaxMs
        out["rttP50Ms"] = rttP50Ms
        out["rttP95Ms"] = rttP95Ms
        return out
    }

    /// Totals across seats for `CouchKit.perf()`: rates and taps add up, latencies take the worst seat.
    public static func perfFields(_ seats: [CouchPadSeatStats]) -> [String: Double] {
        var out: [String: Double] = ["padSeats": Double(seats.count)]
        guard !seats.isEmpty else { return out }
        out["padSamplesPerSec"] = seats.reduce(0) { $0 + $1.samplesPerSecond }
        out["padTapsLatched"] = Double(seats.reduce(0) { $0 + $1.tapsLatched })
        out["padTapsMerged"] = Double(seats.reduce(0) { $0 + $1.tapsMerged })
        out["padSampleAgeP95Ms"] = seats.compactMap(\.sampleAgeP95Ms).max()
        out["padTransitJitterP95Ms"] = seats.compactMap(\.transitJitterP95Ms).max()
        out["padRttP95Ms"] = seats.compactMap(\.rttP95Ms).max()
        return out
    }
}
