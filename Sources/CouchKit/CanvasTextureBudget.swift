import Foundation
#if os(tvOS)
import os
#endif

/// Bytes the process may still allocate before the OS terminates it. `bytes(0)` is real exhaustion.
enum TextureHeadroom: Equatable {
    case unknown
    case bytes(Int)

    /// tvOS reports `os_proc_available_memory()`. Every other platform has no equivalent, so it is unknown.
    static func system() -> TextureHeadroom {
        #if os(tvOS)
        return .bytes(max(0, Int(clamping: os_proc_available_memory())))
        #else
        return .unknown
        #endif
    }
}

/// Byte limit for resident Metal textures. `fixed` is an explicit constant limit and never changes.
/// `adaptive` is the default in `CouchMetalCanvasConfig` (`adaptiveBudget: true`, 32 MiB initial,
/// 80 MiB ceiling, 256 MiB reserve): the limit follows headroom samples taken at frame boundaries.
/// Confined to the JS producer thread, like the engine that owns it.
final class CanvasTextureBudget {
    typealias HeadroomProvider = () -> TextureHeadroom
    typealias Clock = () -> TimeInterval

    static let adaptiveCeilingCap = 512 * 1024 * 1024
    static let entryCap = 4096

    /// Provisional values. Nothing here is measured on a device.
    struct Policy: Equatable {
        /// Limit before any evidence of spare memory. Same as the fixed default.
        var initialBytes = 32 * 1024 * 1024
        /// Hard upper bound on total resident texture bytes, surfaces included.
        var ceilingBytes = 96 * 1024 * 1024
        /// Headroom that is never granted away: upload staging, the JS heap and the game.
        var reserveBytes = 256 * 1024 * 1024
        /// Extra headroom, beyond the reserve, that growth needs. This gap is the hysteresis band.
        var growMarginBytes = 64 * 1024 * 1024
        var growStepBytes = 8 * 1024 * 1024
        /// Consecutive ample samples needed before each growth step.
        var growSamples = 3
        /// The provider is called at most once per this many frame boundaries.
        var sampleIntervalFrames = 30
        /// Past this age the last sample no longer justifies a limit above `initialBytes`.
        var maxSampleAgeSeconds = 2.0
        /// Frames an entry must stay unreferenced before eviction may take it.
        var coldFrames = 120
        /// Independent of the byte limit. Fixed budgets default to `ResidentMetalCanvas.maxCachedSources` unless configured.
        var maxEntries = 256
        /// Total cache bytes and slots protected for writable offscreen textures.
        var writableBytes = 0
        var writableEntries = 0

        func normalized() -> Policy {
            var p = self
            p.ceilingBytes = min(max(0, ceilingBytes), CanvasTextureBudget.adaptiveCeilingCap)
            p.initialBytes = min(max(0, initialBytes), p.ceilingBytes)
            p.reserveBytes = max(0, reserveBytes)
            p.growMarginBytes = max(0, growMarginBytes)
            p.growStepBytes = max(1, growStepBytes)
            p.growSamples = max(1, growSamples)
            p.sampleIntervalFrames = max(1, sampleIntervalFrames)
            p.maxSampleAgeSeconds = max(0, maxSampleAgeSeconds)
            p.coldFrames = max(0, coldFrames)
            p.maxEntries = min(max(1, maxEntries), CanvasTextureBudget.entryCap)
            p.writableBytes = min(max(0, writableBytes), p.ceilingBytes)
            p.writableEntries = min(max(0, writableEntries), p.maxEntries)
            return p
        }

        /// Samples at or above this are ample: growth may be considered.
        var growThreshold: Int { reserveBytes + growMarginBytes + 2 * growStepBytes }
    }

    enum Mode: Equatable { case fixed, adaptive }
    enum Pressure: String { case unknown, exhausted, low, hold, ample }
    /// Why a cold candidate could not be evicted at a frame boundary.
    enum Deferral: String, CaseIterable { case pending, gpuNewer, inFlight, hot, notReconstructible, mayBecomeSource }

    struct Usage: Equatable {
        /// All resident texture bytes by `allocatedSize`: surfaces, sprite asset and cached sources.
        var total: Int
        /// The part that is never discretionary: surfaces and sprite asset.
        var baseline: Int
    }

    struct Demand: Equatable {
        /// Total resident bytes that the largest denied admission would have needed.
        var requiredBytes = 0
        var byteDenials = 0
        var entryDenials = 0
    }

    struct TrimReport: Equatable {
        var evicted = 0
        var freedBytes = 0
        var remainingExcess = 0
        var deferrals: [Deferral: Int] = [:]
    }

    struct Telemetry: Equatable {
        var mode = Mode.fixed
        var limitBytes = 0
        var initialBytes = 0
        var ceilingBytes = 0
        var maxEntries = 0
        var lastHeadroom: TextureHeadroom?
        var pressure: Pressure?
        var samples = 0, unknownSamples = 0
        var grows = 0, grownBytes = 0
        var shrinks = 0, shrunkBytes = 0
        var deniedByteAdmissions = 0, deniedEntryAdmissions = 0, ceilingDenials = 0
        var evictions = 0, evictedBytes = 0
        /// Boundaries that ended with resident bytes above the limit.
        var trimDeferrals = 0
        var trimExcessBytes = 0
        var deferrals: [Deferral: Int] = [:]
        /// True while excess bytes could not be trimmed. Growth is refused while set.
        var growthFrozen = false
    }

    let mode: Mode
    let policy: Policy
    let maxEntries: Int
    private let provider: HeadroomProvider
    private let clock: Clock
    private(set) var limit: Int
    private var stored = Telemetry()
    private var sampledAt: TimeInterval?
    private var framesSinceSample = 0
    private var streak = 0
    private var pendingDemand = 0
    private var exhausted = false

    var writableBytes: Int { isAdaptive ? policy.writableBytes : 0 }
    var writableEntries: Int { isAdaptive ? policy.writableEntries : 0 }
    var isAdaptive: Bool { mode == .adaptive }
    var coldFrames: Int { policy.coldFrames }

    private init(mode: Mode, policy: Policy, limit: Int, maxEntries: Int,
                 provider: @escaping HeadroomProvider, clock: @escaping Clock) {
        self.mode = mode
        self.policy = policy
        self.limit = limit
        self.maxEntries = maxEntries
        self.provider = provider
        self.clock = clock
    }

    static func fixed(_ limit: Int, maxEntries: Int = ResidentMetalCanvas.maxCachedSources) -> CanvasTextureBudget {
        CanvasTextureBudget(mode: .fixed, policy: Policy().normalized(),
                            limit: max(0, limit),
                            maxEntries: min(max(1, maxEntries), CanvasTextureBudget.entryCap),
                            provider: { .unknown }, clock: { 0 })
    }

    static func adaptive(
        _ policy: Policy = Policy(),
        headroom: @escaping HeadroomProvider = TextureHeadroom.system,
        clock: @escaping Clock = { ProcessInfo.processInfo.systemUptime }
    ) -> CanvasTextureBudget {
        let p = policy.normalized()
        return CanvasTextureBudget(mode: .adaptive, policy: p, limit: p.initialBytes,
                                   maxEntries: p.maxEntries, provider: headroom, clock: clock)
    }

    /// What a new session or cache entry may be admitted against. Never grows between samples.
    func admissionLimit() -> Int {
        guard isAdaptive else { return limit }
        if exhausted { return 0 }
        if limit > policy.initialBytes, isStale() { return policy.initialBytes }
        return limit
    }

    private func isStale() -> Bool {
        guard let sampledAt else { return true }
        return clock() - sampledAt > policy.maxSampleAgeSeconds
    }

    var telemetry: Telemetry {
        var t = stored
        t.mode = mode
        t.limitBytes = limit
        t.initialBytes = isAdaptive ? policy.initialBytes : limit
        t.ceilingBytes = isAdaptive ? policy.ceilingBytes : limit
        t.maxEntries = maxEntries
        return t
    }

    /// Frame-boundary step. The only place the provider is called and the only place the limit changes.
    /// `usage` is nil while no session exists, so only the headroom state is tracked.
    func boundary(usage: Usage?, demand: Demand) {
        guard isAdaptive else { return }
        stored.deniedByteAdmissions += demand.byteDenials
        stored.deniedEntryAdmissions += demand.entryDenials
        pendingDemand = max(pendingDemand, demand.requiredBytes)
        framesSinceSample += 1
        guard sampledAt == nil || framesSinceSample >= policy.sampleIntervalFrames else { return }
        framesSinceSample = 0
        let sample = provider()
        sampledAt = clock()
        stored.samples += 1
        stored.lastHeadroom = sample
        let demanded = pendingDemand
        pendingDemand = 0
        let before = limit
        switch sample {
        case .unknown:
            stored.unknownSamples += 1
            stored.pressure = .unknown
            exhausted = false
            streak = 0
            if usage != nil { limit = min(limit, max(usage!.baseline, policy.initialBytes)) }
        case .bytes(let headroom):
            exhausted = headroom <= 0
            let spare = headroom - policy.reserveBytes
            let pressure: Pressure
            if exhausted { pressure = .exhausted }
            else if spare < 0 { pressure = .low }
            else if headroom < policy.growThreshold { pressure = .hold }
            else { pressure = .ample }
            stored.pressure = pressure
            streak = pressure == .ample ? streak + 1 : 0
            guard let usage else { break }
            // Each granted byte may need a transient staging byte, so only half the spare is lent.
            let supportable = usage.total + (spare > 0 ? spare / 2 : spare)
            limit = min(limit, exhausted ? usage.baseline : max(usage.baseline, supportable))
            if pressure == .ample, streak >= policy.growSamples, demanded > 0, !stored.growthFrozen,
               usage.total <= limit {
                if demanded > policy.ceilingBytes {
                    stored.ceilingDenials += 1
                } else {
                    let next = min(policy.ceilingBytes, supportable, limit + policy.growStepBytes)
                    if next > limit {
                        stored.grows += 1
                        stored.grownBytes += next - limit
                        limit = next
                        streak = 0
                    }
                }
            }
        }
        if limit < before {
            stored.shrinks += 1
            stored.shrunkBytes += before - limit
        }
    }

    func recordTrim(_ report: TrimReport) {
        stored.evictions += report.evicted
        stored.evictedBytes += report.freedBytes
        stored.trimExcessBytes = report.remainingExcess
        stored.growthFrozen = report.remainingExcess > 0
        guard report.remainingExcess > 0 else { return }
        stored.trimDeferrals += 1
        for (reason, count) in report.deferrals { stored.deferrals[reason, default: 0] += count }
    }
}
