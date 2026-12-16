import Foundation

/// Frame rates `CouchKit.setFrameRate` can apply: the even divisors of the display rate (15, 20, 30 and 60 on a
/// 60 Hz panel), so every frame is held for the same number of refreshes.
public enum CouchFrameRate {
    /// Rates offered for a display whose maximum is `displayMaximum` fps. Unknown (non-positive) maxima count as 60;
    /// faster panels are paced like 60 Hz ones.
    public static func supported(displayMaximum: Int) -> [Int] {
        let base = displayMaximum > 0 ? min(displayMaximum, 60) : 60
        return [4, 3, 2, 1].compactMap { divisor in base % divisor == 0 ? base / divisor : nil }
    }

    /// The supported rate nearest to `requested` (ties go to the higher rate), or nil when `requested` is not a
    /// finite number above zero. Zero is not a rate: hosts treat it as "restore the default".
    public static func resolve(_ requested: Double, displayMaximum: Int) -> Int? {
        guard requested.isFinite, requested > 0 else { return nil }
        return supported(displayMaximum: displayMaximum).min { a, b in
            let da = abs(Double(a) - requested), db = abs(Double(b) - requested)
            return da != db ? da < db : a > b
        }
    }
}

extension CouchFrameRate {
    /// The `CADisplayLink.preferredFramesPerSecond` a host starts with for a configured preference, and the rate it
    /// reports for it. A positive preference snaps like a runtime request; zero keeps the display's native rate (on
    /// panels faster than 60 Hz, which are paced like 60 Hz ones, zero pins the link to 60 so the two agree).
    /// `setFrameRate(0)` restores exactly this.
    public static func configured(_ preferred: Int, displayMaximum: Int) -> (linkValue: Int, reported: Int) {
        let native = resolve(Double(displayMaximum > 0 ? displayMaximum : 60), displayMaximum: displayMaximum) ?? 60
        // Zero keeps the native cadence when that is the reported rate; faster panels are pinned to it instead.
        guard preferred > 0 else { return (displayMaximum > native ? native : 0, native) }
        let rate = resolve(Double(preferred), displayMaximum: displayMaximum) ?? native
        return (rate, rate)
    }
}

/// Keeps `setFrameRate` requests in call order when some arrive off the main thread: every request records the
/// latest value, and each apply (immediate or queued) installs whatever is latest at that moment.
public final class CouchFrameRateRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var latest: Int?

    public init() {}

    /// Records `linkValue` as the latest request, then applies it now (`onMain`) or through `enqueue`.
    public func submit(_ linkValue: Int, onMain: Bool, enqueue: (@escaping () -> Void) -> Void, apply: @escaping (Int) -> Void) {
        lock.lock(); latest = linkValue; lock.unlock()
        let drain: () -> Void = { [self] in
            lock.lock(); let value = latest; lock.unlock()
            if let value { apply(value) }
        }
        if onMain { drain() } else { enqueue(drain) }
    }
}
