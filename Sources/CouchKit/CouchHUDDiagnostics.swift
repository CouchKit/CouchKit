import Foundation

/// COUCHKIT_HUD_GL_STATS=1: per-300-frame counters for the main canvas's back-buffer syncs (with the call sites
/// that made a sync copy the whole canvas) and for native text drawing time by string. Off, every hook is one
/// predictable branch. On, a lock covers the counters: engines on separate threads share them.
enum CouchHUDDiagnostics {
    private static let maxTextLabels = 256
    static let enabled: Bool = {
        let v = ProcessInfo.processInfo.environment["COUCHKIT_HUD_GL_STATS"]
        return v != nil && v != "0"
    }()

    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var frames = 0
        var syncs = 0, syncBytes = 0, fullNoMask = 0, fullMaskFull = 0, fullSize = 0
        var fullDamage: [String: Int] = [:]
        var textTime: [String: (ns: UInt64, count: Int)] = [:]
        var textNs: UInt64 = 0
    }

    private static let state = State()
    private static let timebase: mach_timebase_info_data_t = {
        var t = mach_timebase_info_data_t()
        mach_timebase_info(&t)
        return t
    }()

    enum FullSyncReason { case noMask, maskFull, sizeMismatch }

    static func noteSync(bytes: Int, full: FullSyncReason?) {
        state.lock.lock(); defer { state.lock.unlock() }
        state.syncs += 1
        state.syncBytes += bytes
        switch full {
        case .noMask?: state.fullNoMask += 1
        case .maskFull?: state.fullMaskFull += 1
        case .sizeMismatch?: state.fullSize += 1
        case nil: break
        }
    }

    /// The main canvas's swap-chain damage just became the whole canvas, from `site`.
    static func noteFullDamage(_ site: String) {
        state.lock.lock(); defer { state.lock.unlock() }
        state.fullDamage[site, default: 0] += 1
    }

    static func noteTextTime(_ text: String, state s: CouchBitmapCanvas.GState, isStroke: Bool, onMain: Bool, ticks: UInt64) {
        let ns = ticks * UInt64(timebase.numer) / UInt64(timebase.denom)
        let scale = String(format: "%.3g", Double(s.ctm.a))
        let label = "\(onMain ? "main" : "offscreen") \(isStroke ? "stroke" : "fill") \(s.fontWeight) \(s.fontSize)px "
            + "\(s.fontFamily) x\(scale)\(s.shadowActive ? " shadow" : "") '\(text.prefix(24))'"
        state.lock.lock(); defer { state.lock.unlock() }
        state.textNs += ns
        let key = state.textTime[label] != nil || state.textTime.count < maxTextLabels - 1 ? label : "(other strings)"
        let e = state.textTime[key] ?? (0, 0)
        state.textTime[key] = (e.ns + ns, e.count + 1)
    }

    /// Advances the 300-frame window; called once per presentation of the main canvas (overlay or layer).
    static func endFrame() {
        state.lock.lock(); defer { state.lock.unlock() }
        state.frames += 1
        guard state.frames >= 300 else { return }
        let n = Double(state.frames)
        let sites = state.fullDamage.sorted { $0.value > $1.value }.prefix(8).map { "\($0.key) x\($0.value)" }
        NSLog("[CouchKit] HUD sync stats (%d frames): %.2f/frame, KB/frame %.1f, full %d (noMask %d maskFull %d size %d); "
              + "full damage from: %@", state.frames, Double(state.syncs) / n, Double(state.syncBytes) / 1024 / n,
              state.fullNoMask + state.fullMaskFull + state.fullSize, state.fullNoMask, state.fullMaskFull, state.fullSize,
              sites.isEmpty ? "none" : sites.joined(separator: ", "))
        let top = state.textTime.sorted { $0.value.ns > $1.value.ns }.prefix(6)
            .map { String(format: "%.3fms/frame x%d ", Double($0.value.ns) / 1e6 / n, $0.value.count) + $0.key }
        NSLog("[CouchKit] HUD text time %.3f ms/frame; top: %@", Double(state.textNs) / 1e6 / n, top.joined(separator: " | "))
        state.frames = 0
        state.syncs = 0; state.syncBytes = 0; state.fullNoMask = 0; state.fullMaskFull = 0; state.fullSize = 0
        state.fullDamage = [:]
        state.textTime = [:]
        state.textNs = 0
    }
}
