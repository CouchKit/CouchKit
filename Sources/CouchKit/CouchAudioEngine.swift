import Foundation
import AVFoundation
import JavaScriptCore
import os
import CouchAtomics

/// Cross-platform (tvOS + macOS) procedural & sample audio bridge backed by `AVAudioEngine`.
/// Provides separate SFX and Music channels with independent volumes, zero-asset synth tones,
/// filtered noise percussion, bundled sample playback, and a built-in chill lounge jazz loop.
public final class CouchAudioEngine: @unchecked Sendable {
    /// Fixed number of pre-allocated polyphonic sample-SFX player voices (`playSound`).
    public static let sfxVoicePoolSize = 12

    struct SfxVoice {
        let node: AVAudioPlayerNode
        var completion: DispatchGroup?
        var inUse: Bool { completion != nil }
        var generation: UInt64 = 0
        var startSeq: UInt64 = 0
        var priority: Int = 0
        var soundName: String? = nil
        var gain: Float = 1.0
    }

    struct SfxVoiceSnapshot: Equatable {
        let index: Int
        let inUse: Bool
        let generation: UInt64
        let startSeq: UInt64
        let priority: Int
        let soundName: String?
        let gain: Float
        let nodeVolume: Float
        let isNodePlaying: Bool
    }

    let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var sfxVoices: [SfxVoice]
    private var nextSfxStartSeq: UInt64 = 0
    private let musicPlayer = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private let queue = DispatchQueue(label: "io.github.couchkit.audio")
    private var isRunning = false
    private var muted = false
    private var sfxVolume: Float = 1.0
    private var musicVolume: Float = 0.4
    private var currentMusicName: String?
    private var currentMusicBuffer: AVAudioPCMBuffer?
    /// `sampleCache` key backing the current music track: the track name, or the built-in jazz
    /// key when the named track could not be loaded. Kept so the track can be evicted on change.
    private var currentMusicCacheKey: String?
    private var sampleCache: [String: AVAudioPCMBuffer] = [:]
    private static let builtinJazzKey = "__builtin_jazz__"
    private var observers: [NSObjectProtocol] = []

    private var duckFactor: Float = 1.0
    private var duckTimer: DispatchSourceTimer?
    private var activeDuck: DuckEnvelope?

    /// Overlapping, sample-scheduled voices (see `playVoiceTone`). Its frame counter is `audioTime`.
    let voices: VoiceMixer
    private let voiceNode: AVAudioSourceNode
    /// Guards `inflightVoices` and `epochValue`; shared by the JS thread and `queue`, never the render thread.
    private let admitLock: UnsafeMutablePointer<os_unfair_lock>
    private var inflightVoices = 0
    private var epochValue = 0
    /// False until the first successful engine start; every later (re)start flushes stale voices first.
    private var hasStartedOnce = false

    public init(sampleRate: Double = 44100) {
        self.format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let mixer = VoiceMixer(sampleRate: sampleRate)
        self.voices = mixer
        self.admitLock = .allocate(capacity: 1)
        self.admitLock.initialize(to: os_unfair_lock())
        // The render block is built in Objective-C and calls a @convention(c) function with the mixer as
        // a raw pointer, so CoreAudio never enters a Swift closure thunk (which retains its context). The
        // block owns a +1 reference on the mixer, released when the block is disposed, so a node (or an
        // AVAudioEngine) that outlives this object never renders into a freed mixer.
        self.sfxVoices = (0..<Self.sfxVoicePoolSize).map { _ in SfxVoice(node: AVAudioPlayerNode()) }
        self.voiceNode = couch_make_source_node(format, VoiceMixer.renderFunction,
                                                Unmanaged.passRetained(mixer).toOpaque(),
                                                VoiceMixer.releaseFunction)
        engine.attach(player)
        for voice in sfxVoices {
            engine.attach(voice.node)
        }
        engine.attach(musicPlayer)
        engine.attach(voiceNode)
        connectGraphLocked()
        player.volume = sfxVolume
        for voice in sfxVoices {
            voice.node.volume = sfxVolume * voice.gain
        }
        musicPlayer.volume = musicVolume
        voices.setGains(sfx: sfxVolume, music: musicVolume)
        engine.mainMixerNode.outputVolume = 0.85
        installObservers()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        duckTimer?.cancel()
        admitLock.deallocate()
    }

    /// Seconds of audio the voice bus has rendered: the clock `playVoiceTone(at:)` schedules against.
    /// It advances only while the engine runs, in steps of one hardware render quantum, and never goes back.
    public var audioTime: Double {
        Double(voices.framePosition) / format.sampleRate
    }

    /// Bumps whenever scheduled voices may have been lost or the clock stalled: background pause, resume,
    /// and every engine (re)start. A sequencer that sees it change should re-anchor to `audioTime`.
    public var audioEpoch: Int {
        os_unfair_lock_lock(admitLock); defer { os_unfair_lock_unlock(admitLock) }
        return epochValue
    }

    private func bumpEpoch() {
        os_unfair_lock_lock(admitLock); defer { os_unfair_lock_unlock(admitLock) }
        epochValue += 1
    }

    /// Name of the music track currently loaded on the music channel (playing or paused), if any.
    public var activeMusicTrack: String? {
        queue.sync { currentMusicName }
    }

    /// Music gain actually applied to the music channel: `musicVolume` scaled by any in-flight duck.
    public var effectiveMusicGain: Double {
        queue.sync { Double(musicPlayer.volume) }
    }

    /// User-selected music volume, unaffected by ducking.
    public var musicVolumeLevel: Double {
        queue.sync { Double(musicVolume) }
    }

    private func connectGraphLocked() {
        engine.connect(player, to: engine.mainMixerNode, format: format)
        for voice in sfxVoices {
            engine.connect(voice.node, to: engine.mainMixerNode, format: format)
        }
        engine.connect(musicPlayer, to: engine.mainMixerNode, format: format)
        engine.connect(voiceNode, to: engine.mainMixerNode, format: format)
    }

    private func stopAllSfxVoicesLocked() {
        for i in sfxVoices.indices {
            sfxVoices[i].generation &+= 1
            sfxVoices[i].completion = nil
            sfxVoices[i].soundName = nil
            sfxVoices[i].priority = 0
            sfxVoices[i].startSeq = 0
            sfxVoices[i].gain = 1.0
            sfxVoices[i].node.stop()
        }
    }

    private func reclaimFinishedSfxVoicesLocked() {
        for i in sfxVoices.indices where sfxVoices[i].completion?.wait(timeout: .now()) == .success {
            completeSfxVoiceLocked(index: i, generation: sfxVoices[i].generation)
        }
    }

    private func completeSfxVoiceLocked(index: Int, generation: UInt64) {
        guard sfxVoices.indices.contains(index),
              sfxVoices[index].generation == generation,
              sfxVoices[index].inUse else { return }
        sfxVoices[index].completion = nil
        sfxVoices[index].soundName = nil
        sfxVoices[index].priority = 0
        sfxVoices[index].startSeq = 0
        sfxVoices[index].gain = 1.0
    }

    private func applyMusicGainLocked() {
        musicPlayer.volume = musicVolume * duckFactor
        voices.setGains(sfx: sfxVolume, music: musicVolume * duckFactor)
    }

    // MARK: - Route change & interruption recovery

    private func installObservers() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            guard let self = self else { return }
            self.queue.async { [weak self] in self?.recoverLocked(reason: .configurationChange) }
        })
        #if os(tvOS) || os(iOS)
        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { [weak self] note in
            guard let self = self,
                  let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            self.queue.async { [weak self] in
                switch type {
                case .began: self?.handleInterruptionBeganLocked()
                case .ended: self?.recoverLocked(reason: .interruptionEnded)
                @unknown default: break
                }
            }
        })
        #endif
    }

    enum RecoveryReason { case configurationChange, interruptionEnded }

    private func handleInterruptionBeganLocked() {
        player.pause()
        stopAllSfxVoicesLocked()
        musicPlayer.pause()
        isRunning = false
    }

    /// Rebuilds the graph after the hardware route or session changed underneath the engine, then
    /// restarts it and re-arms the looping music buffer so playback resumes instead of going silent.
    private func recoverLocked(reason: RecoveryReason) {
        isRunning = false
        voices.flush()
        bumpEpoch()
        if engine.isRunning { engine.stop() }
        player.stop()
        stopAllSfxVoicesLocked()
        musicPlayer.stop()
        connectGraphLocked()
        engine.prepare()
        if let buf = currentMusicBuffer {
            musicPlayer.scheduleBuffer(buf, at: nil, options: [.loops], completionHandler: nil)
        }
        guard !muted else { return }
        ensureRunningLocked()
    }

    /// Test seam: switches the engine to offline manual rendering so tests can pull frames without hardware.
    func enableOfflineRenderingForTesting(maxFrames: AVAudioFrameCount = 4096) throws {
        try queue.sync {
            if engine.isRunning { engine.stop() }
            isRunning = false
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: maxFrames)
        }
    }

    /// Test seam: renders `frames` of the mixed output offline (after `enableOfflineRenderingForTesting`).
    func renderOfflineForTesting(frames: Int) throws -> [Float] {
        try queue.sync {
            ensureRunningLocked()
            var out: [Float] = []
            out.reserveCapacity(frames)
            let chunk = engine.manualRenderingMaximumFrameCount
            guard let buf = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: chunk) else { return out }
            while out.count < frames {
                let want = AVAudioFrameCount(min(Int(chunk), frames - out.count))
                let status = try engine.renderOffline(want, to: buf)
                guard status == .success, let ch = buf.floatChannelData?[0] else { break }
                out.append(contentsOf: UnsafeBufferPointer(start: ch, count: Int(buf.frameLength)))
            }
            return out
        }
    }

    /// Test seam: waits until queued voice work has been handed to the mixer.
    func drainQueueForTesting() { queue.sync {} }

    /// Test seam: the engine stops underneath us (as after a route change or media-services reset) while
    /// `isRunning` still says it is running; the next sound goes through `ensureRunningLocked`'s restart.
    func stopEngineUnderneathForTesting() { queue.sync { engine.stop() } }

    /// Test seam: like `stopEngineUnderneathForTesting`, but queued behind whatever `queue` is doing.
    func stopEngineUnderneathAsyncForTesting() { queue.async { self.engine.stop() } }

    /// Test seam: blocks `queue` until the returned closure is called.
    func holdQueueForTesting() -> () -> Void {
        let gate = DispatchSemaphore(value: 0)
        queue.async { gate.wait() }
        return { gate.signal() }
    }

    /// Test seam: the underlying engine, to keep it alive past this object.
    var engineForTesting: AVAudioEngine { engine }

    /// Test seam: simulates a background pause / resume on the audio queue.
    func pauseForBackgroundSync() { pauseForBackground(); queue.sync {} }

    /// Test seam: drives the same recovery path a route change or ended interruption would.
    func simulateRecovery() {
        queue.sync { recoverLocked(reason: .configurationChange) }
    }

    /// Test seam: simulates a headless environment where `AVAudioEngine.start()` throws / cannot start.
    var simulateEngineStartFailureForTesting = false

    /// Test seam: number of pre-allocated voices in the SFX pool.
    var sfxVoicePoolSizeForTesting: Int {
        queue.sync { sfxVoices.count }
    }

    /// Test seam: number of SFX pool voices currently marked `inUse`.
    var activeSfxVoiceCountForTesting: Int {
        queue.sync { sfxVoices.reduce(0) { $0 + ($1.inUse ? 1 : 0) } }
    }

    /// Test seam: immutable snapshot of all SFX pool voice states.
    var sfxVoiceSnapshotsForTesting: [SfxVoiceSnapshot] {
        queue.sync {
            sfxVoices.enumerated().map { idx, v in
                SfxVoiceSnapshot(
                    index: idx,
                    inUse: v.inUse,
                    generation: v.generation,
                    startSeq: v.startSeq,
                    priority: v.priority,
                    soundName: v.soundName,
                    gain: v.gain,
                    nodeVolume: v.node.volume,
                    isNodePlaying: v.node.isPlaying
                )
            }
        }
    }

    /// Test seam: invokes the SFX voice completion handler logic for `(index, generation)` synchronously on `queue`.
    func simulateSfxVoiceCompletionForTesting(index: Int, generation: UInt64) {
        queue.sync { completeSfxVoiceLocked(index: index, generation: generation) }
    }

    /// Test seam: returns the cached `AVAudioPCMBuffer` for `name`, if resident.
    func cachedSampleBufferForTesting(_ name: String) -> AVAudioPCMBuffer? {
        queue.sync { sampleCache[name] }
    }

    public func start() {
        queue.async { [weak self] in
            self?.ensureRunningLocked()
        }
    }

    /// Starts the engine if needed. Returns true only when this call restarted it (not the first cold start)
    /// and so flushed every voice admitted before it.
    @discardableResult
    private func ensureRunningLocked() -> Bool {
        guard !muted else { return false }
        if isRunning && engine.isRunning { return false }
        isRunning = false
        #if os(tvOS)
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, options: [.mixWithOthers])
        try? session.setActive(true)
        #endif
        // A restart (not the first cold start) must not replay voices admitted before it. Render discards
        // them, and hands their slots back, on its next callback. The one submission whose call triggered
        // this restart is re-stamped by its caller, so it still plays.
        let flushed = hasStartedOnce
        if flushed {
            voices.flush()
            stopAllSfxVoicesLocked()
        }
        if simulateEngineStartFailureForTesting {
            isRunning = false
            return false
        }
        do {
            try engine.start()
            hasStartedOnce = true
            if !player.isPlaying {
                player.play()
            }
            if currentMusicBuffer != nil && musicVolume > 0.001 && !musicPlayer.isPlaying {
                musicPlayer.play()
            }
            isRunning = true
            bumpEpoch()
            return flushed
        } catch {
            isRunning = false
            return false
        }
    }

    public func pauseForBackground() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.voices.flush()
            self.muted = true
            self.player.pause()
            self.stopAllSfxVoicesLocked()
            self.musicPlayer.pause()
            self.engine.pause()
            self.isRunning = false
            self.bumpEpoch()
        }
    }

    public func resumeFromBackground() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.muted = false
            self.bumpEpoch()
            self.ensureRunningLocked()
        }
    }

    public func setSfxVolume(_ volume: Double) {
        guard volume.isFinite else { return }
        let clamped = Float(max(0.0, min(1.0, volume)))
        queue.async { [weak self] in
            guard let self = self else { return }
            self.sfxVolume = clamped
            self.player.volume = clamped
            for voice in self.sfxVoices {
                voice.node.volume = clamped * voice.gain
            }
            self.applyMusicGainLocked()
        }
    }

    public func setMusicVolume(_ volume: Double) {
        let clamped = Float(max(0.0, min(1.0, volume)))
        queue.async { [weak self] in
            guard let self = self else { return }
            self.musicVolume = clamped
            self.applyMusicGainLocked()
            if clamped <= 0.001 {
                if self.musicPlayer.isPlaying { self.musicPlayer.pause() }
            } else if self.currentMusicBuffer != nil && !self.muted {
                self.ensureRunningLocked()
                if self.isRunning && !self.musicPlayer.isPlaying {
                    self.musicPlayer.play()
                }
            }
        }
    }

    public func playMusic(name: String, volume: Double? = nil) {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            if let v = volume {
                self.musicVolume = Float(max(0.0, min(1.0, v)))
                self.applyMusicGainLocked()
            }
            if self.currentMusicName == key && self.currentMusicBuffer != nil {
                if self.musicVolume > 0.001 && !self.muted {
                    self.ensureRunningLocked()
                    if self.isRunning && !self.musicPlayer.isPlaying { self.musicPlayer.play() }
                }
                return
            }
            let loaded = self.loadBundleAudioLocked(name: key)
            guard let buf = loaded ?? self.synthesizeChillJazzLoopLocked() else { return }
            let previousCacheKey = self.currentMusicCacheKey
            self.currentMusicName = key
            self.currentMusicBuffer = buf
            self.currentMusicCacheKey = loaded != nil ? key : Self.builtinJazzKey
            self.musicPlayer.stop()
            self.musicPlayer.scheduleBuffer(buf, at: nil, options: [.loops], completionHandler: nil)
            // Only one decoded music track stays resident (5.3 MB per 30 s mono loop).
            if let old = previousCacheKey, old != self.currentMusicCacheKey { self.sampleCache.removeValue(forKey: old) }
            if self.musicVolume > 0.001 && !self.muted {
                self.ensureRunningLocked()
                if self.isRunning { self.musicPlayer.play() }
            }
        }
    }

    public func stopMusic() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.musicPlayer.stop()
            self.currentMusicName = nil
            self.currentMusicBuffer = nil
            if let key = self.currentMusicCacheKey { self.sampleCache.removeValue(forKey: key) }
            self.currentMusicCacheKey = nil
        }
    }

    /// Drops decoded buffers for the named samples. The active music track is never evicted here
    /// (stop it first); unknown names are ignored. Sounds reload from the bundle on next use.
    @discardableResult
    public func unloadSounds(_ names: [String]) -> Int {
        queue.sync {
            var removed = 0
            for raw in names {
                let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty, key != currentMusicCacheKey else { continue }
                if sampleCache.removeValue(forKey: key) != nil { removed += 1 }
            }
            return removed
        }
    }

    /// Drops every decoded sample except the active music track.
    @discardableResult
    public func unloadAllSounds() -> Int {
        queue.sync {
            let keep = currentMusicCacheKey
            let doomed = sampleCache.keys.filter { $0 != keep }
            doomed.forEach { sampleCache.removeValue(forKey: $0) }
            return doomed.count
        }
    }

    /// Names of the decoded samples currently resident (music track included).
    public var residentSoundNames: [String] {
        queue.sync { sampleCache.keys.sorted() }
    }

    /// Total bytes of decoded PCM currently resident.
    public var residentSoundBytes: Int {
        queue.sync {
            sampleCache.values.reduce(0) { $0 + Int($1.frameCapacity) * Int($1.format.streamDescription.pointee.mBytesPerFrame) }
        }
    }

    /// Test seam: places a constant-valued mono buffer in the sample cache as if it had been decoded.
    func seedSampleCacheForTesting(_ name: String, frames: Int = 1024, value: Float = 0) {
        queue.sync {
            guard frames > 0,
                  let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
                  let ch = buf.floatChannelData?[0] else { return }
            buf.frameLength = AVAudioFrameCount(frames)
            for i in 0..<frames { ch[i] = value }
            sampleCache[name] = buf
        }
    }

    /// Sanitizes bridge priority numbers: non-finite values default to 0; finite values truncate and clamp safely.
    public static func priorityFromBridge(_ v: Double) -> Int {
        guard v.isFinite else { return 0 }
        let t = v.rounded(.towardZero)
        if t >= Double(Int32.max) { return Int(Int32.max) }
        if t <= Double(Int32.min) { return Int(Int32.min) }
        return Int(t)
    }

    public func playSound(name: String, volume: Double = 1.0) {
        playSound(name: name, volume: volume, priority: 0)
    }

    public func playSound(name: String, volume: Double = 1.0, priority: Int) {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, volume.isFinite else { return }
        let gain = Float(max(0.0, min(1.0, volume)))
        guard gain > 0.001 else { return }
        queue.async { [weak self] in
            guard let self = self, !self.muted, self.sfxVolume > 0.001 else { return }
            guard let src = self.loadBundleAudioLocked(name: key) else { return }
            self.ensureRunningLocked()
            guard self.isRunning, self.engine.isRunning else { return }

            self.reclaimFinishedSfxVoicesLocked()
            let idx: Int
            if let freeIdx = self.sfxVoices.firstIndex(where: { !$0.inUse }) {
                idx = freeIdx
            } else {
                var victimIdx = 0
                for i in 1..<self.sfxVoices.count {
                    let cand = self.sfxVoices[i]
                    let best = self.sfxVoices[victimIdx]
                    if cand.priority < best.priority || (cand.priority == best.priority && cand.startSeq < best.startSeq) {
                        victimIdx = i
                    }
                }
                if priority < self.sfxVoices[victimIdx].priority {
                    return
                }
                idx = victimIdx
            }

            self.sfxVoices[idx].generation &+= 1
            let capturedGen = self.sfxVoices[idx].generation
            self.sfxVoices[idx].node.stop()
            self.nextSfxStartSeq &+= 1
            // Each generation signals independently, even while decoding occupies the audio queue.
            let completion = DispatchGroup()
            completion.enter()
            self.sfxVoices[idx].completion = completion
            self.sfxVoices[idx].startSeq = self.nextSfxStartSeq
            self.sfxVoices[idx].priority = priority
            self.sfxVoices[idx].soundName = key
            self.sfxVoices[idx].gain = gain
            self.sfxVoices[idx].node.volume = self.sfxVolume * gain

            let callbackType: AVAudioPlayerNodeCompletionCallbackType =
                self.engine.isInManualRenderingMode ? .dataRendered : .dataPlayedBack
            self.sfxVoices[idx].node.scheduleBuffer(
                src,
                at: nil,
                options: [],
                completionCallbackType: callbackType
            ) { [weak self] _ in
                completion.leave()
                self?.queue.async { [weak self] in
                    self?.completeSfxVoiceLocked(index: idx, generation: capturedGen)
                }
            }
            if !self.sfxVoices[idx].node.isPlaying {
                self.sfxVoices[idx].node.play()
            }
        }
    }

    /// Stops active sample-SFX voices matching `name`, or stops all active sample-SFX pool voices when `name` is `nil`.
    public func stopSound(name: String? = nil) {
        if let raw = name {
            let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { return }
            queue.async { [weak self] in
                guard let self = self else { return }
                for i in self.sfxVoices.indices where self.sfxVoices[i].inUse && self.sfxVoices[i].soundName == key {
                    self.sfxVoices[i].generation &+= 1
                    self.sfxVoices[i].completion = nil
                    self.sfxVoices[i].soundName = nil
                    self.sfxVoices[i].priority = 0
                    self.sfxVoices[i].startSeq = 0
                    self.sfxVoices[i].gain = 1.0
                    self.sfxVoices[i].node.stop()
                }
            }
        } else {
            queue.async { [weak self] in
                self?.stopAllSfxVoicesLocked()
            }
        }
    }

    private var testDecoder: ((AVAudioEngine, [DispatchGroup]) -> AVAudioPCMBuffer?)?

    func setSampleDecoderForTesting(_ decode: @escaping (AVAudioEngine, [DispatchGroup]) -> AVAudioPCMBuffer?) {
        queue.sync { testDecoder = decode }
    }

    private func loadBundleAudioLocked(name: String) -> AVAudioPCMBuffer? {
        if let cached = sampleCache[name] { return cached }
        if let testDecoder { return testDecoder(engine, sfxVoices.compactMap(\.completion)) }
        let urlObj = URL(fileURLWithPath: name)
        let ext = urlObj.pathExtension.isEmpty ? nil : urlObj.pathExtension
        let base = ext != nil ? urlObj.deletingPathExtension().lastPathComponent : urlObj.lastPathComponent
        let exts = ext != nil ? [ext!] : ["m4a", "caf", "wav", "mp3"]
        var found: URL?
        for e in exts {
            if let u = Bundle.main.url(forResource: base, withExtension: e) {
                found = u
                break
            }
        }
        guard let fileURL = found,
              let file = try? AVAudioFile(forReading: fileURL) else { return nil }
        let srcFormat = file.processingFormat
        let srcFrames = AVAudioFrameCount(file.length)
        guard srcFrames > 0,
              let srcBuf = AVAudioPCMBuffer(pcmFormat: srcFormat, frameCapacity: srcFrames) else { return nil }
        do { try file.read(into: srcBuf) } catch { return nil }
        let dstBuf: AVAudioPCMBuffer
        if srcFormat.sampleRate == format.sampleRate && srcFormat.channelCount == format.channelCount {
            dstBuf = srcBuf
        } else if let conv = AVAudioConverter(from: srcFormat, to: format) {
            let ratio = format.sampleRate / srcFormat.sampleRate
            let cap = AVAudioFrameCount(ceil(Double(srcFrames) * ratio)) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cap) else { return nil }
            var provided = false
            var err: NSError?
            conv.convert(to: out, error: &err) { _, outStatus in
                if provided {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                provided = true
                outStatus.pointee = .haveData
                return srcBuf
            }
            guard err == nil, out.frameLength > 0 else { return nil }
            dstBuf = out
        } else {
            return nil
        }
        sampleCache[name] = dstBuf
        return dstBuf
    }

    /// Synthesizes a warm, non-fatiguing 8-bar late-night lounge jazz loop (~70 BPM):
    /// Rhodes electric-piano voicings (Dm9 -> G13 -> Cmaj9 -> A7alt), upright walking bass,
    /// and soft swung brush whispers, seamlessly crossfaded for infinite looping.
    private func synthesizeChillJazzLoopLocked() -> AVAudioPCMBuffer? {
        if let cached = sampleCache[Self.builtinJazzKey] { return cached }
        let sr = format.sampleRate
        let bpm = 70.0
        let beatSec = 60.0 / bpm
        let bars = 8
        let totalBeats = Double(bars * 4)
        let totalSec = totalBeats * beatSec
        let totalFrames = Int((totalSec * sr).rounded())
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(totalFrames)),
              let ch = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = AVAudioFrameCount(totalFrames)
        for i in 0..<totalFrames { ch[i] = 0 }

        func midiToHz(_ m: Double) -> Double { 440.0 * pow(2.0, (m - 69.0) / 12.0) }

        // 8-bar ii-V-I-VI chill jazz progression (MIDI notes for Rhodes voicings + walking bass)
        let chords: [[Double]] = [
            [62, 65, 69, 72, 76], // Dm9
            [62, 65, 69, 71, 76], // G13 (rootless)
            [60, 64, 67, 71, 74], // Cmaj9
            [61, 64, 67, 70, 74], // A7b9
            [62, 65, 69, 72, 76], // Dm9
            [60, 63, 68, 70, 74], // Fm9/Bb13 color
            [60, 64, 67, 71, 74], // Cmaj9
            [59, 64, 67, 70, 73], // A7alt turnaround
        ]
        let bassWalk: [[Double]] = [
            [38, 41, 45, 44], // D2 F2 A2 Ab2
            [43, 47, 50, 49], // G2 B2 D3 Db3
            [48, 43, 45, 47], // C3 G2 A2 B2
            [45, 43, 41, 40], // A2 G2 F2 E2
            [38, 45, 43, 41], // D2 A2 G2 F2
            [43, 41, 39, 43], // G2 F2 Eb2 G2
            [48, 47, 45, 43], // C3 B2 A2 G2
            [45, 40, 43, 39], // A2 E2 G2 Eb2 -> D2
        ]

        // 1. Render warm Rhodes electric-piano chords with gentle comping rhythm
        let twoPi = Double.pi * 2.0
        for bar in 0..<bars {
            let voicing = chords[bar]
            // Play on beat 1 (long warm swell) + soft swung comp on beat 3.66
            let hits: [(Double, Double, Double)] = [
                (Double(bar * 4), 3.3 * beatSec, 0.052),
                (Double(bar * 4) + 2.66, 1.3 * beatSec, 0.028),
            ]
            for (beatPos, dur, amp) in hits {
                let startSample = Int((beatPos * beatSec * sr).rounded())
                let len = Int((dur * sr).rounded())
                for (nIdx, midi) in voicing.enumerated() {
                    let f = midiToHz(midi)
                    let stagger = Int(Double(nIdx) * 0.014 * sr) // gentle rolled chord
                    let s0 = startSample + stagger
                    for i in 0..<len {
                        let idx = (s0 + i) % totalFrames
                        let t = Double(i) / sr
                        let attack = min(1.0, t / 0.025)
                        let decay = exp(-t * 1.15)
                        let trem = 0.90 + 0.10 * sin(twoPi * 3.4 * t)
                        // Rhodes bell tine + warm fundamental
                        let tine = 0.24 * sin(twoPi * f * 2.0 * t) * exp(-t * 5.5)
                        let body = sin(twoPi * f * t) + 0.14 * sin(twoPi * f * 3.0 * t) * exp(-t * 2.8)
                        ch[idx] += Float((body + tine) * attack * decay * trem * amp)
                    }
                }
            }
        }

        // 2. Render warm plucked upright walking bass
        for bar in 0..<bars {
            for b in 0..<4 {
                let f = midiToHz(bassWalk[bar][b])
                let startSample = Int((Double(bar * 4 + b) * beatSec * sr).rounded())
                let len = Int((beatSec * 0.96 * sr).rounded())
                for i in 0..<len {
                    let idx = (startSample + i) % totalFrames
                    let t = Double(i) / sr
                    let attack = min(1.0, t / 0.012)
                    let decay = exp(-t * 2.8)
                    let s = sin(twoPi * f * t) + 0.32 * sin(twoPi * f * 2.0 * t) * exp(-t * 6.0)
                    ch[idx] += Float(s * attack * decay * 0.14)
                }
            }
        }

        // 3. Whisper-soft brushed ride cymbal swing pattern
        var seed: UInt32 = 0x5A17_9C3D
        for bar in 0..<bars {
            // Classic jazz ride swing: beats 0, 1, 1.66, 2, 3, 3.66
            let swingHits: [(Double, Double)] = [(0, 0.022), (1.0, 0.018), (1.67, 0.014), (2.0, 0.020), (3.0, 0.018), (3.67, 0.014)]
            for (offset, amp) in swingHits {
                let s0 = Int(((Double(bar * 4) + offset) * beatSec * sr).rounded())
                let len = Int((0.065 * sr).rounded())
                var prev = 0.0
                var lp = 0.0
                for i in 0..<len {
                    let idx = (s0 + i) % totalFrames
                    seed = seed &* 1664525 &+ 1013904223
                    let rnd = Double(Int32(bitPattern: seed)) / Double(Int32.max)
                    // Gentle band-pass whisper (high-pass then low-pass)
                    let hp = rnd - prev * 0.82
                    prev = rnd
                    lp += 0.35 * (hp - lp)
                    let env = pow(1.0 - Double(i) / Double(len), 2.4)
                    ch[idx] += Float(lp * env * amp)
                }
            }
        }

        // 4. Warm master low-pass polish + soft saturation
        var warmLp = 0.0
        for i in 0..<totalFrames {
            let x = Double(ch[i])
            warmLp += 0.42 * (x - warmLp)
            ch[i] = Float(tanh(warmLp * 1.15) * 0.72)
        }

        sampleCache[Self.builtinJazzKey] = buf
        return buf
    }


    // MARK: - Synthesis primitives

    /// Additively renders an enveloped oscillator into `ch[offset..<offset+frames]` (bounded by `capacity`).
    static func renderTone(
        into ch: UnsafeMutablePointer<Float>, offset: Int, capacity: Int, sampleRate sr: Double,
        freq f0: Double, endFreq f1: Double, wave: Int, frames n: Int, volume: Float, decay: Double
    ) {
        guard n > 0 else { return }
        let attack = max(1, min(n / 6, Int(sr * 0.006)))
        let release = max(1, min(n / 2, Int(sr * 0.035)))
        var phase = 0.0
        let twoPi = Double.pi * 2.0
        for i in 0..<n {
            let idx = offset + i
            if idx >= capacity { break }
            let t = Double(i) / Double(max(1, n - 1))
            let f = f0 + (f1 - f0) * t
            phase += (twoPi * f) / sr
            if phase > twoPi { phase -= twoPi }

            let sample: Double
            switch wave {
            case 1: sample = phase < Double.pi ? 0.8 : -0.8
            case 2:
                let u = phase / twoPi
                sample = u < 0.5 ? (4.0 * u - 1.0) : (3.0 - 4.0 * u)
            case 3: sample = (phase / Double.pi) - 1.0
            default: sample = sin(phase)
            }

            var env: Double = 1.0
            if i < attack {
                env = Double(i) / Double(attack)
            } else if i > n - release {
                env = Double(n - i) / Double(release)
            }
            if decay > 0 { env *= exp(-Double(i) / sr * decay) }
            ch[idx] += Float(sample * env) * volume
        }
    }

    /// Additively renders a filtered noise burst. `swell` (0..<1) is the fraction of the burst spent
    /// rising before the tail; 0 gives the classic percussive decay.
    static func renderNoise(
        into ch: UnsafeMutablePointer<Float>, offset: Int, capacity: Int, sampleRate sr: Double,
        frames n: Int, volume: Float, lowpassHz: Double, highpassHz: Double, swell: Double, seed initialSeed: UInt32
    ) {
        guard n > 0 else { return }
        let dt = 1.0 / sr
        let lpAlpha: Double
        if lowpassHz > 20.0 && lowpassHz < sr * 0.45 {
            let rc = 1.0 / (2.0 * Double.pi * lowpassHz)
            lpAlpha = dt / (rc + dt)
        } else {
            lpAlpha = 1.0
        }
        let hpAlpha: Double?
        if highpassHz > 20.0 && highpassHz < sr * 0.45 {
            let rc = 1.0 / (2.0 * Double.pi * highpassHz)
            hpAlpha = rc / (rc + dt)
        } else {
            hpAlpha = nil
        }
        let rise = max(0.0, min(0.95, swell))
        var seed = initialSeed
        var lp = 0.0
        var hp = 0.0
        var prevLp = 0.0
        for i in 0..<n {
            let idx = offset + i
            if idx >= capacity { break }
            seed = seed &* 1664525 &+ 1013904223
            let rnd = Double(Int32(bitPattern: seed)) / Double(Int32.max)
            lp += lpAlpha * (rnd - lp)
            var x = lp
            if let a = hpAlpha {
                hp = a * (hp + lp - prevLp)
                prevLp = lp
                x = hp
            }
            let u = Double(i) / Double(max(1, n))
            let env: Double
            if rise > 0 && u < rise {
                let s = sin((u / rise) * Double.pi * 0.5)
                env = s * s
            } else {
                env = pow(1.0 - (u - rise) / (1.0 - rise), 1.8)
            }
            ch[idx] += Float(x * env) * volume
        }
    }

    private static func noiseSeed() -> UInt32 {
        0x1234_5678 ^ UInt32(truncatingIfNeeded: DispatchTime.now().uptimeNanoseconds)
    }

    /// Play a synthesized tone.
    /// - Parameters:
    ///   - freq: Start frequency in Hz.
    ///   - durationMs: Duration in milliseconds (clamped 10..2000).
    ///   - wave: 0 = sine, 1 = square, 2 = triangle, 3 = sawtooth.
    ///   - volume: 0.0...1.0.
    ///   - endFreq: Optional end frequency for pitch slides (<= 0 means constant pitch).
    public func playTone(freq: Double, durationMs: Double, wave: Int = 0, volume: Double = 0.25, endFreq: Double = 0) {
        let f0 = max(40.0, min(8000.0, freq))
        let f1 = endFreq > 0 ? max(40.0, min(8000.0, endFreq)) : f0
        let durSec = max(0.01, min(2.0, durationMs / 1000.0))
        let vol = Float(max(0.0, min(1.0, volume)))
        let sr = format.sampleRate
        let frameCount = AVAudioFrameCount(max(1, Int(sr * durSec)))

        queue.async { [weak self] in
            guard let self = self, !self.muted, self.sfxVolume > 0.001 else { return }
            self.ensureRunningLocked()
            guard self.isRunning,
                  let buf = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: frameCount),
                  let ch = buf.floatChannelData?[0] else { return }
            buf.frameLength = frameCount
            let n = Int(frameCount)
            ch.initialize(repeating: 0, count: n)
            Self.renderTone(into: ch, offset: 0, capacity: n, sampleRate: sr,
                            freq: f0, endFreq: f1, wave: wave, frames: n, volume: vol, decay: 0)
            self.player.scheduleBuffer(buf, at: nil, options: [], completionHandler: nil)
        }
    }

    /// Play a short noise burst (percussion, wood clacks, felt brushes, UI clicks).
    /// - Parameters:
    ///   - durationMs: Duration in milliseconds (clamped 10..1000).
    ///   - volume: 0.0...1.0.
    ///   - cutoffHz: Optional 1-pole low-pass cutoff frequency in Hz (<= 0 disables filtering).
    public func playNoise(durationMs: Double, volume: Double = 0.2, cutoffHz: Double = 0) {
        let durSec = max(0.01, min(1.0, durationMs / 1000.0))
        let vol = Float(max(0.0, min(1.0, volume)))
        let sr = format.sampleRate
        let frameCount = AVAudioFrameCount(max(1, Int(sr * durSec)))

        queue.async { [weak self] in
            guard let self = self, !self.muted, self.sfxVolume > 0.001 else { return }
            self.ensureRunningLocked()
            guard self.isRunning,
                  let buf = AVAudioPCMBuffer(pcmFormat: self.format, frameCapacity: frameCount),
                  let ch = buf.floatChannelData?[0] else { return }
            buf.frameLength = frameCount
            let n = Int(frameCount)
            ch.initialize(repeating: 0, count: n)
            Self.renderNoise(into: ch, offset: 0, capacity: n, sampleRate: sr, frames: n, volume: vol,
                             lowpassHz: cutoffHz, highpassHz: 0, swell: 0, seed: Self.noiseSeed())
            self.player.scheduleBuffer(buf, at: nil, options: [], completionHandler: nil)
        }
    }


    // MARK: - Mixed voices

    /// Output bus for a mixed voice: SFX follows `setSfxVolume`; music follows `setMusicVolume` and `duckMusic`.
    public enum VoiceBus: Int, Sendable { case sfx = 0, music = 1 }

    /// Envelope and timing for `playVoiceTone` / `playVoiceNoise`. Every field is sanitized before use:
    /// NaN and infinities fall back to defaults and finite values are clamped in floating point.
    public struct VoiceOptions: Equatable, Sendable {
        /// Absolute start time on the `audioTime` clock, in seconds; `<= 0` or past times start at the next render.
        public var at: Double = 0
        /// Linear attack in ms; nil keeps the 6 ms click guard.
        public var attackMs: Double? = nil
        /// Linear release at the end of the voice in ms; nil keeps the 35 ms default.
        public var releaseMs: Double? = nil
        /// Exponential decay rate per second (e.g. 9 falls about 80 dB over one second); 0 holds.
        public var decay: Double = 0
        public var bus: VoiceBus = .sfx
        public init(at: Double = 0, attackMs: Double? = nil, releaseMs: Double? = nil, decay: Double = 0, bus: VoiceBus = .sfx) {
            self.at = at; self.attackMs = attackMs; self.releaseMs = releaseMs; self.decay = decay; self.bus = bus
        }

        /// Parses loose bridge numbers: NaN, infinities and negatives mean "default"; `bus` must be exactly 0 or 1.
        public static func fromBridge(at: Double, attackMs: Double, releaseMs: Double, decay: Double, bus: Double) -> VoiceOptions {
            func opt(_ v: Double) -> Double? { v.isFinite && v >= 0 ? v : nil }
            return VoiceOptions(at: at, attackMs: opt(attackMs), releaseMs: opt(releaseMs), decay: decay,
                                bus: bus == 1 ? .music : .sfx).sanitized()
        }

        func sanitized() -> VoiceOptions {
            let maxMs = CouchAudioEngine.maxVoiceSeconds * 1000
            func ms(_ v: Double?) -> Double? { v.flatMap { $0.isFinite && $0 >= 0 ? Swift.min($0, maxMs) : nil } }
            return VoiceOptions(at: at.isFinite && at > 0 ? at : 0, attackMs: ms(attackMs), releaseMs: ms(releaseMs),
                                decay: decay.isFinite ? Swift.max(0, Swift.min(200, decay)) : 0, bus: bus)
        }
    }

    /// Furthest a voice may be scheduled ahead of the clock, and its longest body.
    static let maxVoiceLeadSeconds = 2.0
    static let maxVoiceSeconds = 2.0
    /// Voice submissions still crossing to the audio queue; beyond this the newest is dropped.
    static let maxInflightVoices = 128

    /// Bridge wave numbers: only exact 0...3 select an oscillator, anything else is a sine.
    public static func waveFromBridge(_ v: Double) -> Int {
        v == 0 || v == 1 || v == 2 || v == 3 ? Int(v) : 0
    }

    /// Plays a tone that overlaps other voices instead of queueing behind them, optionally at an exact
    /// `audioTime`. Frequency, duration and volume clamp like `playTone`; silent voices are skipped.
    public func playVoiceTone(freq: Double, durationMs: Double, wave: Int = 0, volume: Double = 0.25,
                              endFreq: Double = 0, options: VoiceOptions = VoiceOptions()) {
        guard let spec = MixedVoiceSpec.tone(freq: freq, durationMs: durationMs, wave: wave, volume: volume,
                                        endFreq: endFreq, options: options.sanitized(), sampleRate: format.sampleRate) else { return }
        submitVoice(spec, at: options.sanitized().at)
    }

    /// Plays a filtered noise burst that overlaps other voices. `options.attackMs` becomes a swell;
    /// `decay` and `releaseMs` are ignored (noise always tails off to zero).
    public func playVoiceNoise(durationMs: Double, volume: Double = 0.2, cutoffHz: Double = 0,
                               options: VoiceOptions = VoiceOptions()) {
        guard let spec = MixedVoiceSpec.noise(durationMs: durationMs, volume: volume, cutoffHz: cutoffHz,
                                         options: options.sanitized(), sampleRate: format.sampleRate,
                                         seed: Self.noiseSeed()) else { return }
        submitVoice(spec, at: options.sanitized().at)
    }

    /// Fades out (about 30 ms) and drops every pending and sounding mixed voice, or only those on `bus`.
    /// Real-time safe (one atomic increment). Every voice admitted before this call is stale, including
    /// ones still crossing to the audio queue, so none can start afterwards. Legacy queued tones and samples
    /// are unaffected.
    public func cancelVoices(bus: VoiceBus? = nil) {
        voices.cancel(bus: bus)
    }

    /// Overload policy: a voice must reserve one of `VoiceMixer.maxActive` (64) slots shared by queued,
    /// pending and sounding voices, and at most `maxInflightVoices` calls may be crossing to the audio queue.
    /// When either is full the newest voice is dropped; already-sounding notes are never cut.
    private func submitVoice(_ spec: MixedVoiceSpec, at: Double) {
        os_unfair_lock_lock(admitLock)
        let admitted = inflightVoices < Self.maxInflightVoices
        if admitted { inflightVoices += 1 }
        os_unfair_lock_unlock(admitLock)
        guard admitted else { voices.noteDropped(); return }
        // The ticket's generations are taken here, on the JS thread, so a cancel, pause or restart queued
        // ahead of this voice makes it stale even though it reaches `queue` afterwards.
        guard let ticket = voices.admit(bus: spec.bus) else {
            // Every slot is reserved (the drop is counted). A stopped graph may be what holds them, so the
            // restart check still runs: the restart's flush lets render discard the stale voices and return
            // their slots on its next callback. This note itself is dropped and never retried, so all slot
            // reclamation stays on the render thread and a later cancel can't be outlived by a retry.
            queue.async { [weak self] in
                guard let self = self else { return }
                defer { self.releaseInflight() }
                if self.voiceAudible(spec.bus) { self.ensureRunningLocked() }
            }
            return
        }
        queue.async { [weak self] in
            guard let self = self else { return }
            defer { self.releaseInflight() }
            let restarted = self.voiceAudible(spec.bus) && self.ensureRunningLocked()
            guard self.voiceAudible(spec.bus), self.isRunning else { self.voices.discard(); return }
            // Only the submission that itself restarted the engine moves to the new generation.
            let stamp = restarted
                ? VoiceMixer.Ticket(flushGen: self.voices.currentFlushGen, cancelGen: ticket.cancelGen)
                : ticket
            self.pushAdmittedLocked(spec, ticket: stamp, at: at)
        }
    }

    private func voiceAudible(_ bus: VoiceBus) -> Bool {
        !muted && (bus == .music ? musicVolume : sfxVolume) > 0.001
    }

    /// On `queue`: stamps the ticket, resolves `at` against the mixer clock (capped lead) and pushes.
    private func pushAdmittedLocked(_ spec: MixedVoiceSpec, ticket: VoiceMixer.Ticket, at: Double) {
        var s = spec
        s.flushGen = ticket.flushGen
        s.cancelGen = ticket.cancelGen
        if at > 0 {
            let sr = format.sampleRate
            let now = Double(voices.framePosition)
            let frame = Swift.min(at * sr, now + Self.maxVoiceLeadSeconds * sr)
            s.start = Int64(frame.rounded())
        }
        voices.submit(s)
    }

    private func releaseInflight() {
        os_unfair_lock_lock(admitLock)
        inflightVoices -= 1
        os_unfair_lock_unlock(admitLock)
    }

    // MARK: - Music ducking

    struct DuckEnvelope {
        let startFactor: Float
        let target: Float
        let durationMs: Double
        let attack: Double
        let hold: Double
        let release: Double
        let startedAt: UInt64

        init(from startFactor: Float, to target: Float, durationMs: Double, now: UInt64) {
            let d = durationMs / 1000.0
            self.startFactor = startFactor
            self.target = target
            self.durationMs = durationMs
            self.attack = max(0.02, min(0.15, d * 0.2))
            self.release = max(0.03, min(0.4, d * 0.35))
            self.hold = max(0.0, d - attack - release)
            self.startedAt = now
        }

        func elapsed(at now: UInt64) -> Double {
            Double(now &- startedAt) / 1_000_000_000
        }

        func isReleasing(at now: UInt64) -> Bool {
            elapsed(at: now) >= attack + hold
        }

        /// Duck factor at `now`, or nil once the envelope has fully restored to unity.
        func factor(at now: UInt64) -> Float? {
            let t = elapsed(at: now)
            func smooth(_ x: Double) -> Float {
                let c = max(0.0, min(1.0, x))
                return Float(c * c * (3.0 - 2.0 * c))
            }
            if t < attack { return startFactor + (target - startFactor) * smooth(t / attack) }
            if t < attack + hold { return target }
            let r = t - attack - hold
            if r < release { return target + (1.0 - target) * smooth(r / release) }
            return nil
        }
    }

    static let defaultDuckFactor = 0.35
    static let defaultDuckDurationMs = 450.0

    static func clampedDuckParameters(factor: Double, durationMs: Double) -> (factor: Double, durationMs: Double) {
        let f = factor.isFinite ? factor : defaultDuckFactor
        let d = durationMs.isFinite ? durationMs : defaultDuckDurationMs
        return (max(0.05, min(1.0, f)), max(50.0, min(5000.0, d)))
    }

    /// Smoothly dips the music channel to `musicVolume * factor`, holds, then restores to the
    /// current `musicVolume`. Repeated calls extend the duck and keep the deepest active target.
    public func duckMusic(factor: Double = 0.35, durationMs: Double = 450) {
        let p = Self.clampedDuckParameters(factor: factor, durationMs: durationMs)
        queue.async { [weak self] in
            self?.startDuckLocked(target: Float(p.factor), durationMs: p.durationMs)
        }
    }

    /// Test seam: the target factor and duration of the in-flight duck, if any.
    var activeDuckParameters: (factor: Double, durationMs: Double)? {
        queue.sync { activeDuck.map { (Double($0.target), $0.durationMs) } }
    }

    private func startDuckLocked(target requested: Float, durationMs: Double) {
        let now = DispatchTime.now().uptimeNanoseconds
        var target = requested
        if let active = activeDuck, !active.isReleasing(at: now) {
            target = min(target, active.target)
        }
        activeDuck = DuckEnvelope(from: duckFactor, to: target, durationMs: durationMs, now: now)
        if duckTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(2))
            timer.setEventHandler { [weak self] in self?.tickDuckLocked() }
            duckTimer = timer
            timer.resume()
        }
        tickDuckLocked()
    }

    private func tickDuckLocked() {
        let now = DispatchTime.now().uptimeNanoseconds
        if let env = activeDuck, let f = env.factor(at: now) {
            duckFactor = max(0.0, min(1.0, f))
        } else {
            duckFactor = 1.0
            activeDuck = nil
            duckTimer?.cancel()
            duckTimer = nil
        }
        applyMusicGainLocked()
    }

    // MARK: - Procedural foley

    enum FoleyVoice {
        case tone(freq: Double, endFreq: Double = 0, wave: Int = 0, durationMs: Double, volume: Double,
                  decay: Double = 0, delayMs: Double = 0)
        case noise(durationMs: Double, volume: Double, lowpassHz: Double = 0, highpassHz: Double = 0,
                   swell: Double = 0, delayMs: Double = 0)
    }

    struct FoleyPreset {
        let voices: [FoleyVoice]
        var duck: (factor: Double, durationMs: Double)? = nil
        /// Optional subtle pitch variation (+/- fraction, e.g. 0.018 = +/-1.8%) so rapid repeats sound organic.
        var jitter: Double = 0
    }

    public static let foleyPresets: [String] = [
        "uiTick", "confirm", "error", "cardSlide", "chipClink", "buzzer", "fanfare",
    ]

    static let foleyTable: [String: FoleyPreset] = [
        // Warm Apple TV-style wooden/glass tap: soft woody pitch drop + crisp micro-transient.
        "uiTick": FoleyPreset(voices: [
            .tone(freq: 980, endFreq: 460, wave: 0, durationMs: 24, volume: 0.16, decay: 115),
            .tone(freq: 2240, endFreq: 1720, wave: 0, durationMs: 14, volume: 0.055, decay: 185),
            .noise(durationMs: 9, volume: 0.045, lowpassHz: 6200, highpassHz: 1800),
        ], jitter: 0.018),
        // Warm Rhodes / marimba major-9th chime: crisp woody attack + glowing two-step bloom.
        "confirm": FoleyPreset(voices: [
            .tone(freq: 523.25, wave: 0, durationMs: 170, volume: 0.19, decay: 10),
            .tone(freq: 1046.5, wave: 2, durationMs: 120, volume: 0.06, decay: 16),
            .noise(durationMs: 8, volume: 0.03, lowpassHz: 3200, highpassHz: 900),
            .tone(freq: 659.26, wave: 0, durationMs: 240, volume: 0.14, decay: 8, delayMs: 55),
            .tone(freq: 783.99, wave: 0, durationMs: 360, volume: 0.21, decay: 5.5, delayMs: 95),
            .tone(freq: 1567.98, wave: 0, durationMs: 260, volume: 0.055, decay: 9, delayMs: 95),
            .tone(freq: 1174.66, wave: 0, durationMs: 280, volume: 0.04, decay: 7.5, delayMs: 95),
        ]),
        // Crisp wooden double-knock dip: immediately readable on TV speakers without muddy sub-bass.
        "error": FoleyPreset(voices: [
            .tone(freq: 220, endFreq: 168, wave: 2, durationMs: 105, volume: 0.26, decay: 22),
            .tone(freq: 440, endFreq: 310, wave: 0, durationMs: 55, volume: 0.08, decay: 38),
            .noise(durationMs: 24, volume: 0.07, lowpassHz: 1100, highpassHz: 240),
            .tone(freq: 172, endFreq: 124, wave: 2, durationMs: 145, volume: 0.28, decay: 16, delayMs: 118),
            .tone(freq: 344, endFreq: 230, wave: 0, durationMs: 70, volume: 0.075, decay: 30, delayMs: 118),
            .noise(durationMs: 30, volume: 0.06, lowpassHz: 850, highpassHz: 180, delayMs: 118),
        ]),
        // Soft linen-on-felt card glide: gentle whispery onset + warm baize swoosh + quiet settle.
        "cardSlide": FoleyPreset(voices: [
            .noise(durationMs: 18, volume: 0.065, lowpassHz: 3400, highpassHz: 1200),
            .tone(freq: 1100, endFreq: 560, wave: 0, durationMs: 18, volume: 0.025, decay: 130),
            .noise(durationMs: 140, volume: 0.12, lowpassHz: 2600, highpassHz: 650, swell: 0.42, delayMs: 10),
            .noise(durationMs: 44, volume: 0.055, lowpassHz: 900, highpassHz: 180, delayMs: 110),
        ], jitter: 0.025),
        // True inharmonic clay/ceramic modal synthesis (1.0 : 1.47 : 2.13) + second chip settle.
        "chipClink": FoleyPreset(voices: [
            .tone(freq: 2420, endFreq: 2380, wave: 0, durationMs: 58, volume: 0.13, decay: 68),
            .tone(freq: 3560, endFreq: 3510, wave: 0, durationMs: 44, volume: 0.095, decay: 92),
            .tone(freq: 5150, wave: 0, durationMs: 28, volume: 0.055, decay: 135),
            .noise(durationMs: 6, volume: 0.085, lowpassHz: 9000, highpassHz: 4200),
            .tone(freq: 2610, endFreq: 2570, wave: 0, durationMs: 64, volume: 0.11, decay: 62, delayMs: 48),
            .tone(freq: 3840, endFreq: 3790, wave: 0, durationMs: 46, volume: 0.08, decay: 86, delayMs: 48),
            .tone(freq: 5540, wave: 0, durationMs: 26, volume: 0.045, decay: 130, delayMs: 48),
            .noise(durationMs: 6, volume: 0.065, lowpassHz: 8800, highpassHz: 4000, delayMs: 48),
        ], jitter: 0.022),
        // Playful game-show double-honk ("eh-EHH" two-beat descending tritone drop).
        "buzzer": FoleyPreset(voices: [
            .tone(freq: 196.0, endFreq: 190.0, wave: 2, durationMs: 110, volume: 0.24, decay: 12.0),
            .tone(freq: 277.18, endFreq: 268.0, wave: 2, durationMs: 105, volume: 0.13, decay: 14.0),
            .tone(freq: 392.0, endFreq: 380.0, wave: 0, durationMs: 90, volume: 0.07, decay: 16.0),
            .noise(durationMs: 14, volume: 0.06, lowpassHz: 2000, highpassHz: 400),
            .tone(freq: 146.83, endFreq: 132.0, wave: 2, durationMs: 250, volume: 0.27, decay: 5.2, delayMs: 125),
            .tone(freq: 207.65, endFreq: 186.0, wave: 2, durationMs: 240, volume: 0.15, decay: 5.8, delayMs: 125),
            .tone(freq: 293.66, endFreq: 264.0, wave: 3, durationMs: 210, volume: 0.065, decay: 6.5, delayMs: 125),
            .noise(durationMs: 18, volume: 0.06, lowpassHz: 1700, highpassHz: 320, delayMs: 125),
        ]),
        // Snappy jazz Cmaj9 victory stinger: G4-B4-D5 pickup into a warm Cmaj9 bloom.
        "fanfare": FoleyPreset(voices: [
            .tone(freq: 392.00, wave: 0, durationMs: 120, volume: 0.16, decay: 14, delayMs: 0),
            .tone(freq: 783.99, wave: 2, durationMs: 90, volume: 0.05, decay: 18, delayMs: 0),
            .tone(freq: 493.88, wave: 0, durationMs: 120, volume: 0.16, decay: 14, delayMs: 75),
            .tone(freq: 587.33, wave: 0, durationMs: 140, volume: 0.17, decay: 12, delayMs: 150),
            .tone(freq: 130.81, wave: 0, durationMs: 720, volume: 0.22, decay: 2.2, delayMs: 240),
            .tone(freq: 261.63, wave: 2, durationMs: 650, volume: 0.12, decay: 2.8, delayMs: 240),
            .tone(freq: 329.63, wave: 0, durationMs: 640, volume: 0.13, decay: 2.6, delayMs: 245),
            .tone(freq: 493.88, wave: 0, durationMs: 620, volume: 0.12, decay: 2.8, delayMs: 252),
            .tone(freq: 587.33, wave: 0, durationMs: 600, volume: 0.13, decay: 2.8, delayMs: 260),
            .tone(freq: 783.99, wave: 0, durationMs: 560, volume: 0.11, decay: 3.2, delayMs: 268),
            .tone(freq: 1174.66, wave: 0, durationMs: 420, volume: 0.055, decay: 4.6, delayMs: 278),
            .noise(durationMs: 35, volume: 0.04, lowpassHz: 6500, highpassHz: 2400, swell: 0.2, delayMs: 240),
        ], duck: (factor: 0.4, durationMs: 650)),
    ]

    /// Renders a named foley preset to a single mono buffer, or nil for unknown names.
    func renderFoleyBuffer(_ name: String) -> AVAudioPCMBuffer? {
        guard let preset = Self.foleyTable[name] else { return nil }
        let sr = format.sampleRate
        func frames(_ ms: Double) -> Int { max(0, Int((ms / 1000.0) * sr)) }

        var total = 0
        for voice in preset.voices {
            switch voice {
            case let .tone(_, _, _, durationMs, _, _, delayMs):
                total = max(total, frames(delayMs) + frames(max(10, min(2000, durationMs))))
            case let .noise(durationMs, _, _, _, _, delayMs):
                total = max(total, frames(delayMs) + frames(max(10, min(1000, durationMs))))
            }
        }
        guard total > 0,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(total)),
              let ch = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = AVAudioFrameCount(total)
        ch.initialize(repeating: 0, count: total)

        var seed = Self.noiseSeed()
        let pitchScale: Double
        if preset.jitter > 0 {
            seed = seed &* 1664525 &+ 1013904223
            let u = (Double(seed & 0xFFFF) / 32767.5) - 1.0
            pitchScale = 1.0 + u * preset.jitter
        } else {
            pitchScale = 1.0
        }
        for voice in preset.voices {
            switch voice {
            case let .tone(freq, endFreq, wave, durationMs, volume, decay, delayMs):
                let f0 = max(40.0, min(8000.0, freq * pitchScale))
                let f1 = endFreq > 0 ? max(40.0, min(8000.0, endFreq * pitchScale)) : f0
                Self.renderTone(into: ch, offset: frames(delayMs), capacity: total, sampleRate: sr,
                                freq: f0, endFreq: f1, wave: wave, frames: frames(max(10, min(2000, durationMs))),
                                volume: Float(max(0, min(1, volume))), decay: decay)
            case let .noise(durationMs, volume, lowpassHz, highpassHz, swell, delayMs):
                seed = seed &* 1664525 &+ 1013904223
                Self.renderNoise(into: ch, offset: frames(delayMs), capacity: total, sampleRate: sr,
                                 frames: frames(max(10, min(1000, durationMs))), volume: Float(max(0, min(1, volume))),
                                 lowpassHz: lowpassHz, highpassHz: highpassHz, swell: swell, seed: seed)
            }
        }

        // Gentle tape-like soft saturation + peak guard so layered transients stay warm and never clip.
        var peak: Float = 0
        for i in 0..<total {
            let s = tanhf(ch[i] * 1.12) / 1.12
            ch[i] = s
            peak = max(peak, abs(s))
        }
        if peak > 0.95 {
            let g = 0.95 / peak
            for i in 0..<total { ch[i] *= g }
        }
        return buf
    }

    /// Plays a built-in procedural foley preset (see `foleyPresets`). Unknown names are ignored.
    public func playFoley(_ name: String) {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let preset = Self.foleyTable[key] else { return }
        if let duck = preset.duck {
            duckMusic(factor: duck.factor, durationMs: duck.durationMs)
        }
        queue.async { [weak self] in
            guard let self = self, !self.muted, self.sfxVolume > 0.001 else { return }
            self.ensureRunningLocked()
            guard self.isRunning, let buf = self.renderFoleyBuffer(key) else { return }
            self.player.scheduleBuffer(buf, at: nil, options: [], completionHandler: nil)
        }
    }

    public func install(into jsCtx: JSContext) {
        let toneFn: @convention(block) (Double, Double, Int, Double, Double) -> Void = { [weak self] freq, durMs, wave, vol, endFreq in
            self?.playTone(freq: freq, durationMs: durMs, wave: wave, volume: vol, endFreq: endFreq)
        }
        jsCtx.setObject(toneFn, forKeyedSubscript: "__CK_AUDIO_TONE" as NSString)

        let noiseFn: @convention(block) (Double, Double, Double) -> Void = { [weak self] durMs, vol, cutoffHz in
            self?.playNoise(durationMs: durMs, volume: vol, cutoffHz: cutoffHz)
        }
        jsCtx.setObject(noiseFn, forKeyedSubscript: "__CK_AUDIO_NOISE" as NSString)

        let voiceToneFn: @convention(block) (Double, Double, Double, Double, Double, Double, Double, Double, Double, Double) -> Void = {
            [weak self] freq, durMs, wave, vol, endFreq, at, attackMs, releaseMs, decay, bus in
            let w = CouchAudioEngine.waveFromBridge(wave)
            self?.playVoiceTone(freq: freq, durationMs: durMs, wave: w, volume: vol, endFreq: endFreq,
                                options: .fromBridge(at: at, attackMs: attackMs, releaseMs: releaseMs, decay: decay, bus: bus))
        }
        jsCtx.setObject(voiceToneFn, forKeyedSubscript: "__CK_AUDIO_VOICE_TONE" as NSString)

        let voiceNoiseFn: @convention(block) (Double, Double, Double, Double, Double, Double) -> Void = {
            [weak self] durMs, vol, cutoffHz, at, attackMs, bus in
            self?.playVoiceNoise(durationMs: durMs, volume: vol, cutoffHz: cutoffHz,
                                 options: .fromBridge(at: at, attackMs: attackMs, releaseMs: -1, decay: 0, bus: bus))
        }
        jsCtx.setObject(voiceNoiseFn, forKeyedSubscript: "__CK_AUDIO_VOICE_NOISE" as NSString)

        let timeFn: @convention(block) () -> Double = { [weak self] in
            self?.audioTime ?? -1
        }
        jsCtx.setObject(timeFn, forKeyedSubscript: "__CK_AUDIO_TIME" as NSString)

        let cancelFn: @convention(block) (JSValue?) -> Void = { [weak self] bus in
            let name = bus.flatMap { $0.isString ? $0.toString() : nil }
            self?.cancelVoices(bus: name == "music" ? .music : name == "sfx" ? .sfx : nil)
        }
        jsCtx.setObject(cancelFn, forKeyedSubscript: "__CK_AUDIO_CANCEL_VOICES" as NSString)

        let epochFn: @convention(block) () -> Double = { [weak self] in
            Double(self?.audioEpoch ?? 0)
        }
        jsCtx.setObject(epochFn, forKeyedSubscript: "__CK_AUDIO_EPOCH" as NSString)

        let sampleFn: @convention(block) (JSValue?, JSValue?, JSValue?) -> Void = { [weak self] nameVal, volVal, priVal in
            guard let nameVal, nameVal.isString, let name = nameVal.toString() else { return }
            let vol: Double
            if let volVal, !volVal.isUndefined {
                guard volVal.isNumber else { return }
                vol = volVal.toDouble()
            } else {
                vol = 1.0
            }
            let pri: Int
            if let priVal, !priVal.isUndefined, !priVal.isNull, priVal.isNumber {
                pri = CouchAudioEngine.priorityFromBridge(priVal.toDouble())
            } else {
                pri = 0
            }
            self?.playSound(name: name, volume: vol, priority: pri)
        }
        jsCtx.setObject(sampleFn, forKeyedSubscript: "__CK_AUDIO_SAMPLE" as NSString)

        let stopSoundFn: @convention(block) (JSValue?) -> Void = { [weak self] nameVal in
            guard let nameVal, !nameVal.isUndefined, !nameVal.isNull else {
                self?.stopSound(name: nil)
                return
            }
            guard nameVal.isString, let name = nameVal.toString() else { return }
            self?.stopSound(name: name)
        }
        jsCtx.setObject(stopSoundFn, forKeyedSubscript: "__CK_AUDIO_STOP_SOUND" as NSString)

        let sfxVolFn: @convention(block) (Double) -> Void = { [weak self] vol in
            self?.setSfxVolume(vol)
        }
        jsCtx.setObject(sfxVolFn, forKeyedSubscript: "__CK_AUDIO_SFX_VOL" as NSString)

        let musicPlayFn: @convention(block) (String, Double) -> Void = { [weak self] name, vol in
            self?.playMusic(name: name, volume: vol >= 0 ? vol : nil)
        }
        jsCtx.setObject(musicPlayFn, forKeyedSubscript: "__CK_AUDIO_MUSIC_PLAY" as NSString)

        let musicVolFn: @convention(block) (Double) -> Void = { [weak self] vol in
            self?.setMusicVolume(vol)
        }
        jsCtx.setObject(musicVolFn, forKeyedSubscript: "__CK_AUDIO_MUSIC_VOL" as NSString)

        let musicStopFn: @convention(block) () -> Void = { [weak self] in
            self?.stopMusic()
        }
        jsCtx.setObject(musicStopFn, forKeyedSubscript: "__CK_AUDIO_MUSIC_STOP" as NSString)

        let unloadFn: @convention(block) (JSValue) -> Void = { [weak self] names in
            guard names.isArray, let list = names.toArray() else { return }
            self?.unloadSounds(list.compactMap { $0 as? String })
        }
        jsCtx.setObject(unloadFn, forKeyedSubscript: "__CK_AUDIO_UNLOAD" as NSString)

        let unloadAllFn: @convention(block) () -> Void = { [weak self] in
            self?.unloadAllSounds()
        }
        jsCtx.setObject(unloadAllFn, forKeyedSubscript: "__CK_AUDIO_UNLOAD_ALL" as NSString)

        let duckFn: @convention(block) (Double, Double) -> Void = { [weak self] factor, durMs in
            self?.duckMusic(factor: factor, durationMs: durMs)
        }
        jsCtx.setObject(duckFn, forKeyedSubscript: "__CK_DUCK_MUSIC" as NSString)

        let foleyFn: @convention(block) (String) -> Void = { [weak self] name in
            self?.playFoley(name)
        }
        jsCtx.setObject(foleyFn, forKeyedSubscript: "__CK_PLAY_FOLEY" as NSString)
    }
}

/// One mixed voice's parameters, copied by value from the producer to the render thread.
struct MixedVoiceSpec: Sendable {
    enum Kind: UInt8, Sendable { case tone, noise }
    var kind: Kind = .tone
    var bus: CouchAudioEngine.VoiceBus = .sfx
    var wave: Int = 0
    /// Absolute start frame on the mixer clock; -1 starts at the next rendered frame.
    var start: Int64 = -1
    var frames: Int = 1
    var f0: Double = 440
    var f1: Double = 440
    var volume: Double = 0
    var attack: Int = 1
    var release: Int = 1
    /// Per-sample multiplier of the exponential decay (1 holds).
    var decayStep: Double = 1
    var lpAlpha: Double = 1
    /// High-pass coefficient; 0 disables it.
    var hpAlpha: Double = 0
    var swell: Double = 0
    var seed: UInt32 = 1
    /// Generations stamped at admission; render discards the voice once either is stale.
    var flushGen: Int64 = 0
    var cancelGen: Int64 = 0

    /// Fits attack and release inside `n` frames, scaling both down together when they overlap, so the
    /// envelope rises from 0, never jumps, and ends exactly at 0 on the last frame.
    static func fitEnvelope(frames n: Int, attack: Int, release: Int) -> (attack: Int, release: Int) {
        var a = max(1, attack), r = max(1, release)
        if a + r > n {
            let scale = Double(n) / Double(a + r)
            a = max(1, Int(Double(a) * scale))
            r = max(1, n - a)
        }
        return (a, r)
    }

    static func tone(freq: Double, durationMs: Double, wave: Int, volume: Double, endFreq: Double,
                     options: CouchAudioEngine.VoiceOptions, sampleRate sr: Double) -> MixedVoiceSpec? {
        guard volume.isFinite, volume > 0 else { return nil }
        let o = options.sanitized()
        let f0 = freq.isFinite ? max(40.0, min(8000.0, freq)) : 440
        let f1 = endFreq.isFinite && endFreq > 0 ? max(40.0, min(8000.0, endFreq)) : f0
        let durSec = durationMs.isFinite ? max(0.01, min(CouchAudioEngine.maxVoiceSeconds, durationMs / 1000.0)) : 0.1
        let n = max(2, Int(sr * durSec))
        let attackMs = max(0.5, o.attackMs ?? 6), releaseMs = max(1, o.releaseMs ?? 35)
        let env = fitEnvelope(frames: n, attack: Int((attackMs / 1000 * sr).rounded()), release: Int((releaseMs / 1000 * sr).rounded()))
        var s = MixedVoiceSpec()
        s.kind = .tone
        s.bus = o.bus
        s.wave = (0...3).contains(wave) ? wave : 0
        s.frames = n
        s.f0 = f0
        s.f1 = f1
        s.volume = min(1, volume)
        s.attack = env.attack
        s.release = env.release
        s.decayStep = exp(-o.decay / sr)
        return s
    }

    static func noise(durationMs: Double, volume: Double, cutoffHz: Double,
                      options: CouchAudioEngine.VoiceOptions, sampleRate sr: Double, seed: UInt32) -> MixedVoiceSpec? {
        guard volume.isFinite, volume > 0 else { return nil }
        let o = options.sanitized()
        let durSec = durationMs.isFinite ? max(0.01, min(1.0, durationMs / 1000.0)) : 0.08
        let n = max(2, Int(sr * durSec))
        var s = MixedVoiceSpec()
        s.kind = .noise
        s.bus = o.bus
        s.frames = n
        s.volume = min(1, volume)
        if cutoffHz.isFinite && cutoffHz > 20 && cutoffHz < sr * 0.45 {
            let rc = 1.0 / (2.0 * Double.pi * cutoffHz)
            s.lpAlpha = (1 / sr) / (rc + 1 / sr)
        }
        s.swell = o.attackMs.map { max(0, min(0.95, $0 / 1000.0 / durSec)) } ?? 0
        s.seed = seed
        return s
    }
}

/// Synthesizes mixed voices on the render thread from `MixedVoiceSpec`s. The render thread takes no locks:
/// - producers push specs into a preallocated single-producer/single-consumer ring (atomic head/tail);
///   several producer threads are serialized among themselves by `producerLock`, which render never touches;
/// - the clock, bus gains, per-bus cancel generations, the flush generation and the released-slot count are
///   independent 64-bit acquire/release atomics (`CouchAtomics`);
/// - every voice is stamped with the generations current at admission, and render discards it (or fades it,
///   if already sounding and cancelled) as soon as a generation moves on, even if the ring is backed up.
/// Admission reserves one of `maxActive` slots shared by queued, in-ring and sounding voices, so neither the
/// ring nor the active table can overflow. Nothing is allocated after `init`.
final class VoiceMixer {
    static let maxActive = 64
    static let pendingCapacity = 64
    private static let chunk = 512
    /// Length of the click-free fade `cancel` applies to voices that are already sounding.
    static let cancelFadeSeconds = 0.03
    /// Mixed noise ramps in over this long so a default burst never clicks on its first sample.
    static let noiseOnsetSeconds = 0.0015

    struct Voice {
        var spec: MixedVoiceSpec
        var i = 0
        var phase = 0.0
        var decayEnv = 1.0
        var lp = 0.0
        var hp = 0.0
        var prevLp = 0.0
        var seed: UInt32
        /// Frames left in a cancel fade-out; -1 when not cancelled.
        var fadeLeft = -1
        init(_ spec: MixedVoiceSpec) { self.spec = spec; self.seed = spec.seed }
    }

    /// Admission ticket: the generations to stamp on the voice. Each ticket holds one reserved slot until the
    /// voice ends, is discarded by render, or is handed back with `discard()`.
    struct Ticket { let flushGen: Int64; let cancelGen: Int64 }

    private enum Slot: Int32 {
        case head = 0, tail, clock, sfxGain, musicGain, cancelSfx, cancelMusic, flushGen, renderReleased, producerReleased
    }

    let sampleRate: Double
    /// C11 atomics shared with the render thread (`CouchAtomics`).
    private let shared: OpaquePointer
    private let ring: UnsafeMutablePointer<MixedVoiceSpec>
    // Producer side, guarded by `producerLock` (never taken by render).
    private let producerLock: UnsafeMutablePointer<os_unfair_lock>
    private var producerHead: Int64 = 0
    private var reserved: Int64 = 0
    private var dropped = 0
    // Render-thread state.
    private let active: UnsafeMutablePointer<Voice>
    private var activeCount = 0
    private var renderTail: Int64 = 0
    private var renderFrame: Int64 = 0
    /// Single-writer total of slots render has handed back, published with a plain release store.
    private var renderReleasedTotal: Int64 = 0
    private var sfxApplied: Float = 1
    private var musicApplied: Float = 1
    private let sfxBus: UnsafeMutablePointer<Float>
    private let musicBus: UnsafeMutablePointer<Float>

    init(sampleRate: Double = 44100) {
        self.sampleRate = sampleRate
        guard let shared = couch_audio_shared_create() else { fatalError("CouchAudioShared allocation failed") }
        self.shared = shared
        producerLock = .allocate(capacity: 1)
        producerLock.initialize(to: os_unfair_lock())
        ring = .allocate(capacity: Self.pendingCapacity)
        ring.initialize(repeating: MixedVoiceSpec(), count: Self.pendingCapacity)
        active = .allocate(capacity: Self.maxActive)
        active.initialize(repeating: Voice(MixedVoiceSpec()), count: Self.maxActive)
        sfxBus = .allocate(capacity: Self.chunk)
        sfxBus.initialize(repeating: 0, count: Self.chunk)
        musicBus = .allocate(capacity: Self.chunk)
        musicBus.initialize(repeating: 0, count: Self.chunk)
        store(.sfxGain, Int64(Float(1).bitPattern))
        store(.musicGain, Int64(Float(1).bitPattern))
    }

    deinit {
        ring.deinitialize(count: Self.pendingCapacity); ring.deallocate()
        active.deinitialize(count: Self.maxActive); active.deallocate()
        sfxBus.deallocate()
        musicBus.deallocate()
        couch_audio_shared_destroy(shared)
        producerLock.deallocate()
    }

    @inline(__always) private func load(_ s: Slot) -> Int64 { couch_audio_shared_load(shared, s.rawValue) }
    @inline(__always) private func store(_ s: Slot, _ v: Int64) { couch_audio_shared_store(shared, s.rawValue, v) }
    @inline(__always) @discardableResult private func add(_ s: Slot, _ d: Int64) -> Int64 { couch_audio_shared_fetch_add(shared, s.rawValue, d) }
    /// Slots handed back by render and by producers (discards, a full ring).
    @inline(__always) private func releasedTotal() -> Int64 { load(.renderReleased) + load(.producerReleased) }

    /// The flush generation now; producers stamp it when they push (see `CouchAudioEngine.submitVoice`).
    var currentFlushGen: Int64 { load(.flushGen) }
    private static func cancelSlot(_ bus: CouchAudioEngine.VoiceBus) -> Slot { bus == .music ? .cancelMusic : .cancelSfx }

    /// Frames rendered so far.
    var framePosition: Int64 { load(.clock) }

    /// Voices refused by the overload policy (the newest is always the one dropped).
    var droppedCount: Int {
        os_unfair_lock_lock(producerLock); defer { os_unfair_lock_unlock(producerLock) }
        return dropped
    }

    /// Slots currently reserved by queued, in-ring or sounding voices.
    var reservedCount: Int {
        os_unfair_lock_lock(producerLock); defer { os_unfair_lock_unlock(producerLock) }
        return Int(reserved - releasedTotal())
    }

    func noteDropped() {
        os_unfair_lock_lock(producerLock); defer { os_unfair_lock_unlock(producerLock) }
        dropped += 1
    }

    /// Bus gains; the render ramps to them across one buffer so changes never click.
    func setGains(sfx: Float, music: Float) {
        store(.sfxGain, Int64(sfx.bitPattern))
        store(.musicGain, Int64(music.bitPattern))
    }

    /// Reserves a slot and stamps the current generations, or returns nil (counting a drop) when all
    /// `maxActive` slots are taken.
    func admit(bus: CouchAudioEngine.VoiceBus) -> Ticket? {
        os_unfair_lock_lock(producerLock); defer { os_unfair_lock_unlock(producerLock) }
        return admitLocked(bus: bus)
    }

    /// Hands back an admitted slot whose voice will never be submitted.
    func discard() { add(.producerReleased, 1) }

    /// Pushes an admitted voice (its spec carries the ticket's generations). The reservation guarantees room;
    /// a full ring would mean a bookkeeping bug, so the voice is then dropped and its slot released.
    @discardableResult
    func submit(_ spec: MixedVoiceSpec) -> Bool {
        os_unfair_lock_lock(producerLock); defer { os_unfair_lock_unlock(producerLock) }
        return pushLocked(spec, beforePublish: nil)
    }

    private func pushLocked(_ spec: MixedVoiceSpec, beforePublish: (() -> Void)?) -> Bool {
        let tail = load(.tail)
        guard producerHead - tail < Int64(Self.pendingCapacity) else { dropped += 1; add(.producerReleased, 1); return false }
        ring[Int(producerHead % Int64(Self.pendingCapacity))] = spec
        beforePublish?()
        producerHead += 1
        store(.head, producerHead)
        return true
    }

    /// Convenience for tests and simple producers: admit, stamp and push in one call.
    @discardableResult
    func admitAndSubmit(_ spec: MixedVoiceSpec) -> Bool {
        guard let t = admit(bus: spec.bus) else { return false }
        var s = spec
        s.flushGen = t.flushGen
        s.cancelGen = t.cancelGen
        return submit(s)
    }

    /// Fades out (30 ms) every sounding voice on `bus` (nil = both) and discards those not yet started,
    /// including ones still queued or in flight: anything admitted before this call is stale.
    func cancel(bus: CouchAudioEngine.VoiceBus?) {
        if bus == nil || bus == .sfx { add(.cancelSfx, 1) }
        if bus == nil || bus == .music { add(.cancelMusic, 1) }
    }

    /// Discards every voice admitted so far, immediately and without a fade (background pause, engine restart).
    func flush() { add(.flushGen, 1) }


    /// Test seam: a producer that has written its ring slot but stalls before publishing it.
    func pushStalledForTesting(_ spec: MixedVoiceSpec, whileStalled body: () -> Void) {
        os_unfair_lock_lock(producerLock); defer { os_unfair_lock_unlock(producerLock) }
        guard let t = admitLocked(bus: spec.bus) else { return }
        var s = spec
        s.flushGen = t.flushGen
        s.cancelGen = t.cancelGen
        withoutActuallyEscaping(body) { stall in _ = pushLocked(s, beforePublish: stall) }
    }

    private func admitLocked(bus: CouchAudioEngine.VoiceBus) -> Ticket? {
        guard reserved - releasedTotal() < Int64(Self.maxActive) else { dropped += 1; return nil }
        reserved += 1
        return Ticket(flushGen: load(.flushGen), cancelGen: load(Self.cancelSlot(bus)))
    }

    var activeVoiceCountForTesting: Int { activeCount }

    /// Render callback: takes no locks and allocates nothing. Applies bus gains and a soft knee above 0.8,
    /// so the mixed bus alone never exceeds full scale.
    /// AVAudioSourceNode entry point, called from the C trampoline block. The mixer is borrowed (no
    /// reference counting) and the first (mono) buffer is written without the generic buffer-list wrapper.
    /// Balances the `passRetained` handed to the render block when that block is disposed.
    static let releaseFunction: CouchReleaseFunction = { context in
        guard let context else { return }
        Unmanaged<VoiceMixer>.fromOpaque(context).release()
    }

    static let renderFunction: CouchRenderFunction = { context, frameCount, bufferList in
        guard let context, let bufferList else { return noErr }
        let list = bufferList.assumingMemoryBound(to: AudioBufferList.self)
        guard list.pointee.mNumberBuffers > 0, let data = list.pointee.mBuffers.mData else { return noErr }
        let out = data.assumingMemoryBound(to: Float.self)
        Unmanaged<VoiceMixer>.fromOpaque(context)._withUnsafeGuaranteedRef {
            $0.render(into: out, frames: Int(frameCount))
        }
        return noErr
    }

    #if DEBUG
    /// Test seam: runs inside `render` after the ring head is acquired and before the generations are read.
    var testHookAfterHeadLoad: (() -> Void)?
    #endif

    /// Cancellation boundary: at the start of every callback render acquires the ring head and then reads the
    /// generations. A voice is committed once a callback that has read them renders its first sample; any
    /// cancel published before that read discards it unheard, any later cancel fades it out. Because the head
    /// is acquired first, every spec render can see was stamped no later than the generations it compares
    /// against, so a voice admitted after a cancel is never mistaken for a stale one.
    func render(into out: UnsafeMutablePointer<Float>, frames n: Int) {
        let head = load(.head)
        #if DEBUG
        testHookAfterHeadLoad?()
        #endif
        let flushGen = load(.flushGen)
        let cancelSfx = load(.cancelSfx), cancelMusic = load(.cancelMusic)
        let fade = max(1, Int(Self.cancelFadeSeconds * sampleRate))
        var released: Int64 = 0
        var v = 0
        while v < activeCount {
            let spec = active[v].spec
            let cancelNow = spec.bus == .music ? cancelMusic : cancelSfx
            if spec.flushGen < flushGen || (spec.cancelGen < cancelNow && active[v].i == 0) {
                activeCount -= 1
                active[v] = active[activeCount]
                released += 1
                continue
            }
            if spec.cancelGen < cancelNow && (active[v].fadeLeft < 0 || active[v].fadeLeft > fade) { active[v].fadeLeft = fade }
            v += 1
        }
        while renderTail < head {
            var spec = ring[Int(renderTail % Int64(Self.pendingCapacity))]
            renderTail += 1
            let cancelNow = spec.bus == .music ? cancelMusic : cancelSfx
            guard spec.flushGen >= flushGen, spec.cancelGen >= cancelNow, activeCount < Self.maxActive else { released += 1; continue }
            if spec.start < renderFrame { spec.start = renderFrame }
            active[activeCount] = Voice(spec)
            activeCount += 1
        }
        store(.tail, renderTail)
        let sfxTarget = Float(bitPattern: UInt32(truncatingIfNeeded: load(.sfxGain)))
        let musicTarget = Float(bitPattern: UInt32(truncatingIfNeeded: load(.musicGain)))
        let s0 = sfxApplied, m0 = musicApplied
        let ds = (sfxTarget - s0) / Float(max(1, n)), dm = (musicTarget - m0) / Float(max(1, n))
        var done = 0
        while done < n {
            let c = min(Self.chunk, n - done)
            let base = renderFrame + Int64(done)
            sfxBus.update(repeating: 0, count: c)
            musicBus.update(repeating: 0, count: c)
            var k = 0
            while k < activeCount {
                let finished = active[k].spec.bus == .music
                    ? Self.renderVoice(&active[k], into: musicBus, from: base, count: c, sampleRate: sampleRate)
                    : Self.renderVoice(&active[k], into: sfxBus, from: base, count: c, sampleRate: sampleRate)
                if finished { activeCount -= 1; active[k] = active[activeCount]; released += 1 } else { k += 1 }
            }
            for i in 0..<c {
                let g = Float(done + i)
                var x = sfxBus[i] * (s0 + ds * g) + musicBus[i] * (m0 + dm * g)
                let a = abs(x)
                if a > 0.8 { x = (x < 0 ? -1 : 1) * (0.8 + 0.2 * tanhf((a - 0.8) / 0.2)) }
                out[done + i] = x
            }
            done += c
        }
        renderFrame += Int64(n)
        sfxApplied = sfxTarget
        musicApplied = musicTarget
        if released > 0 {
            renderReleasedTotal += released
            store(.renderReleased, renderReleasedTotal)
        }
        store(.clock, renderFrame)
    }

    /// Cancel fade: 1 until cancelled, then a linear ramp that reaches 0 as `fadeLeft` runs out.
    @inline(__always)
    private static func fadeGain(_ v: inout Voice, sampleRate sr: Double) -> Double {
        guard v.fadeLeft > 0 else { return 1 }
        let total = max(1.0, (cancelFadeSeconds * sr).rounded(.down))
        v.fadeLeft -= 1
        return Double(v.fadeLeft) / total
    }

    /// Adds the part of a voice that falls in frames `[base, base + count)`; returns true once it has ended.
    private static func renderVoice(_ v: inout Voice, into bus: UnsafeMutablePointer<Float>, from base: Int64,
                                    count: Int, sampleRate sr: Double) -> Bool {
        let s = v.spec
        let offset = s.start > base ? Int(min(Int64(count), s.start - base)) : 0
        guard offset < count else { return false }
        let n = s.frames
        let vol = s.volume
        let twoPi = Double.pi * 2.0
        var k = offset
        if s.kind == .tone {
            let invSpan = 1.0 / Double(max(1, n - 1))
            while k < count && v.i < n {
                let i = v.i
                let f = s.f0 + (s.f1 - s.f0) * (Double(i) * invSpan)
                v.phase += (twoPi * f) / sr
                if v.phase > twoPi { v.phase -= twoPi }
                let sample: Double
                switch s.wave {
                case 1: sample = v.phase < Double.pi ? 0.8 : -0.8
                case 2:
                    let u = v.phase / twoPi
                    sample = u < 0.5 ? (4.0 * u - 1.0) : (3.0 - 4.0 * u)
                case 3: sample = (v.phase / Double.pi) - 1.0
                default: sample = sin(v.phase)
                }
                var env = i < s.attack ? Double(i) / Double(s.attack) : 1.0
                let fromEnd = n - 1 - i
                if fromEnd < s.release { env = min(env, Double(fromEnd) / Double(s.release)) }
                bus[k] += Float(sample * env * v.decayEnv * vol * Self.fadeGain(&v, sampleRate: sr))
                v.decayEnv *= s.decayStep
                v.i += 1
                k += 1
                if v.fadeLeft == 0 { return true }
            }
        } else {
            let rise = s.swell
            let invSpan = 1.0 / Double(max(1, n - 1))
            let onsetFrames = max(1, min(n / 4, Int(Self.noiseOnsetSeconds * sr)))
            while k < count && v.i < n {
                v.seed = v.seed &* 1664525 &+ 1013904223
                let rnd = Double(Int32(bitPattern: v.seed)) / Double(Int32.max)
                v.lp += s.lpAlpha * (rnd - v.lp)
                var x = v.lp
                if s.hpAlpha > 0 {
                    v.hp = s.hpAlpha * (v.hp + v.lp - v.prevLp)
                    v.prevLp = v.lp
                    x = v.hp
                }
                let u = Double(v.i) * invSpan
                let env: Double
                if rise > 0 && u < rise {
                    let q = sin((u / rise) * Double.pi * 0.5)
                    env = q * q
                } else {
                    env = pow(max(0, 1.0 - (u - rise) / (1.0 - rise)), 1.8)
                }
                let onset = v.i < onsetFrames ? Double(v.i) / Double(onsetFrames) : 1.0
                bus[k] += Float(x * env * onset * vol * Self.fadeGain(&v, sampleRate: sr))
                v.i += 1
                k += 1
                if v.fadeLeft == 0 { return true }
            }
        }
        return v.i >= n
    }
}

#if os(tvOS)
extension CouchAudioEngine: CouchAudioBridge {}
#endif
