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
