import XCTest
import JavaScriptCore
import AVFoundation
@testable import CouchKit

final class CouchAudioEngineTests: XCTestCase {
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.002)
        }
        return condition()
    }

    // MARK: - Foley

    func testFoleyPresetsListsAllSeven() {
        let expected = ["uiTick", "confirm", "error", "cardSlide", "chipClink", "buzzer", "fanfare"]
        XCTAssertEqual(CouchAudioEngine.foleyPresets, expected)
        XCTAssertEqual(Set(CouchAudioEngine.foleyTable.keys), Set(expected))
    }

    func testEveryPresetRendersAudibleUnclippedBuffer() throws {
        let audio = CouchAudioEngine()
        for name in CouchAudioEngine.foleyPresets {
            let buf = try XCTUnwrap(audio.renderFoleyBuffer(name), name)
            let n = Int(buf.frameLength)
            XCTAssertGreaterThan(n, 0, name)
            XCTAssertLessThan(n, 44100, "\(name) should be a short one-shot")
            let ch = try XCTUnwrap(buf.floatChannelData?[0])
            var peak: Float = 0
            for i in 0..<n {
                XCTAssertTrue(ch[i].isFinite, name)
                peak = max(peak, abs(ch[i]))
            }
            XCTAssertGreaterThan(peak, 0.01, "\(name) should be audible")
            XCTAssertLessThanOrEqual(peak, 0.95 + 1e-4, "\(name) should not clip")
        }
    }

    func testUnknownFoleyIsNoOp() {
        let audio = CouchAudioEngine()
        XCTAssertNil(audio.renderFoleyBuffer("doesNotExist"))
        audio.playFoley("doesNotExist")
        audio.playFoley("")
        XCTAssertNil(audio.activeDuckParameters)
    }

    func testFanfareDucksMusic() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        audio.playFoley("fanfare")
        let duck = try XCTUnwrap(audio.activeDuckParameters)
        XCTAssertEqual(duck.factor, 0.4, accuracy: 1e-6)
        XCTAssertEqual(duck.durationMs, 650, accuracy: 1e-6)
    }

    // MARK: - Ducking

    func testDuckParameterClamping() {
        var p = CouchAudioEngine.clampedDuckParameters(factor: 0, durationMs: 1)
        XCTAssertEqual(p.factor, 0.05)
        XCTAssertEqual(p.durationMs, 50)

        p = CouchAudioEngine.clampedDuckParameters(factor: 7, durationMs: 99_999)
        XCTAssertEqual(p.factor, 1.0)
        XCTAssertEqual(p.durationMs, 5000)

        p = CouchAudioEngine.clampedDuckParameters(factor: .nan, durationMs: .infinity)
        XCTAssertEqual(p.factor, 0.35)
        XCTAssertEqual(p.durationMs, 450)

        p = CouchAudioEngine.clampedDuckParameters(factor: 0.5, durationMs: 800)
        XCTAssertEqual(p.factor, 0.5)
        XCTAssertEqual(p.durationMs, 800)
    }

    func testDuckMusicAppliesClampedValues() throws {
        let audio = CouchAudioEngine()
        audio.duckMusic(factor: -3, durationMs: 10)
        let duck = try XCTUnwrap(audio.activeDuckParameters)
        XCTAssertEqual(duck.factor, 0.05, accuracy: 1e-6)
        XCTAssertEqual(duck.durationMs, 50, accuracy: 1e-6)
    }

    func testDuckDipsHoldsAndRestoresMusicGain() {
        let audio = CouchAudioEngine()
        audio.setMusicVolume(0.4)
        XCTAssertEqual(audio.effectiveMusicGain, 0.4, accuracy: 1e-6)

        audio.duckMusic(factor: 0.5, durationMs: 1000)
        XCTAssertTrue(waitUntil(timeout: 0.6) { abs(audio.effectiveMusicGain - 0.2) < 0.005 },
                      "gain should settle at musicVolume * factor during hold")
        XCTAssertEqual(audio.musicVolumeLevel, 0.4, accuracy: 1e-6)

        XCTAssertTrue(waitUntil(timeout: 2.0) { audio.activeDuckParameters == nil })
        XCTAssertEqual(audio.effectiveMusicGain, 0.4, accuracy: 1e-6)
    }

    func testMutingMusicMidDuckStaysMuted() {
        let audio = CouchAudioEngine()
        audio.setMusicVolume(0.4)
        audio.duckMusic(factor: 0.5, durationMs: 800)
        XCTAssertTrue(waitUntil(timeout: 0.5) { audio.effectiveMusicGain < 0.25 })

        audio.setMusicVolume(0)
        XCTAssertEqual(audio.effectiveMusicGain, 0, accuracy: 1e-6)

        XCTAssertTrue(waitUntil(timeout: 2.0) { audio.activeDuckParameters == nil })
        XCTAssertEqual(audio.effectiveMusicGain, 0, accuracy: 1e-6, "restore must not exceed user volume")
    }

    func testRaisingVolumeMidDuckNeverExceedsUserVolume() {
        let audio = CouchAudioEngine()
        audio.setMusicVolume(0.4)
        audio.duckMusic(factor: 0.5, durationMs: 1000)
        XCTAssertTrue(waitUntil(timeout: 0.6) { abs(audio.effectiveMusicGain - 0.2) < 0.005 })

        audio.setMusicVolume(0.3)
        XCTAssertEqual(audio.effectiveMusicGain, 0.15, accuracy: 0.005)

        var maxSeen = 0.0
        _ = waitUntil(timeout: 2.0) {
            maxSeen = max(maxSeen, audio.effectiveMusicGain)
            return audio.activeDuckParameters == nil
        }
        XCTAssertLessThanOrEqual(maxSeen, 0.3 + 1e-6)
        XCTAssertEqual(audio.effectiveMusicGain, 0.3, accuracy: 1e-6)
    }

    func testRepeatedDuckKeepsDeepestTargetAndExtends() throws {
        let audio = CouchAudioEngine()
        audio.duckMusic(factor: 0.5, durationMs: 1000)
        audio.duckMusic(factor: 0.2, durationMs: 1000)
        XCTAssertEqual(try XCTUnwrap(audio.activeDuckParameters).factor, 0.2, accuracy: 1e-6)

        audio.duckMusic(factor: 0.9, durationMs: 1500)
        let extended = try XCTUnwrap(audio.activeDuckParameters)
        XCTAssertEqual(extended.factor, 0.2, accuracy: 1e-6, "shallower re-duck must not lift an active duck")
        XCTAssertEqual(extended.durationMs, 1500, accuracy: 1e-6)
    }

    // MARK: - Recovery

    func testRecoveryKeepsMusicTrackAndGain() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        audio.playMusic(name: "__no_such_bundle_track__", volume: 0.5)
        XCTAssertEqual(audio.activeMusicTrack, "__no_such_bundle_track__")

        audio.simulateRecovery()
        audio.simulateRecovery()
        XCTAssertEqual(audio.activeMusicTrack, "__no_such_bundle_track__")
        XCTAssertEqual(audio.effectiveMusicGain, 0.5, accuracy: 1e-6)

        audio.stopMusic()
        audio.simulateRecovery()
        XCTAssertNil(audio.activeMusicTrack)
    }

    func testRecoveryWhileBackgroundedDoesNotCrash() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        audio.seedSampleCacheForTesting("lounge")
        audio.playMusic(name: "lounge", volume: 0.3)
        audio.pauseForBackground()
        audio.simulateRecovery()
        audio.resumeFromBackground()
        XCTAssertEqual(audio.activeMusicTrack, "lounge")
    }

    func testConfigurationChangeNotificationIsObserved() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        audio.seedSampleCacheForTesting("lounge")
        audio.playMusic(name: "lounge", volume: 0.3)
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: audio.engine)
        XCTAssertEqual(audio.activeMusicTrack, "lounge")
    }

    // MARK: - Sample and music eviction

    func testMusicTrackChangeEvictsPreviousTrackOnly() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        ["trackA", "trackB", "shot"].forEach { audio.seedSampleCacheForTesting($0) }
        audio.playMusic(name: "trackA", volume: 0.3)
        XCTAssertEqual(audio.activeMusicTrack, "trackA")
        XCTAssertEqual(audio.residentSoundNames, ["shot", "trackA", "trackB"], "nothing evicted before a change")

        audio.playMusic(name: "trackB")
        XCTAssertEqual(audio.activeMusicTrack, "trackB")
        XCTAssertEqual(audio.residentSoundNames, ["shot", "trackB"], "previous track evicted, sfx untouched")
    }

    func testReplayingActiveTrackKeepsItResident() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        audio.seedSampleCacheForTesting("trackA")
        audio.playMusic(name: "trackA")
        audio.playMusic(name: "trackA", volume: 0.2)
        XCTAssertEqual(audio.residentSoundNames, ["trackA"])
        XCTAssertEqual(audio.activeMusicTrack, "trackA")
    }

    func testBuiltInJazzFallbackIsEvictedWhenTrackChanges() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        audio.playMusic(name: "__no_such_bundle_track__")
        XCTAssertEqual(audio.activeMusicTrack, "__no_such_bundle_track__")
        XCTAssertEqual(audio.residentSoundNames, ["__builtin_jazz__"])

        audio.seedSampleCacheForTesting("trackB")
        audio.playMusic(name: "trackB")
        XCTAssertEqual(audio.residentSoundNames, ["trackB"])
    }

    func testStopMusicEvictsActiveTrack() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        ["trackA", "shot"].forEach { audio.seedSampleCacheForTesting($0) }
        audio.playMusic(name: "trackA")
        audio.stopMusic()
        XCTAssertNil(audio.activeMusicTrack)
        XCTAssertEqual(audio.residentSoundNames, ["shot"])
    }

    func testUnloadSoundsDropsNamedSamplesAndKeepsActiveMusic() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        ["trackA", "shot", "door", "step"].forEach { audio.seedSampleCacheForTesting($0) }
        audio.playMusic(name: "trackA")

        XCTAssertEqual(audio.unloadSounds(["shot", "nope", "", "  door  "]), 2)
        XCTAssertEqual(audio.residentSoundNames, ["step", "trackA"])

        XCTAssertEqual(audio.unloadSounds(["trackA"]), 0, "the active music track is not unloadable")
        XCTAssertEqual(audio.residentSoundNames, ["step", "trackA"])
        XCTAssertEqual(audio.activeMusicTrack, "trackA")
    }

    func testUnloadAllSoundsKeepsOnlyActiveMusic() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        ["trackA", "shot", "door"].forEach { audio.seedSampleCacheForTesting($0) }
        XCTAssertEqual(audio.unloadAllSounds(), 3, "no music playing: everything goes")
        XCTAssertEqual(audio.residentSoundNames, [])

        ["trackA", "shot", "door"].forEach { audio.seedSampleCacheForTesting($0) }
        audio.playMusic(name: "trackA")
        XCTAssertEqual(audio.unloadAllSounds(), 2)
        XCTAssertEqual(audio.residentSoundNames, ["trackA"])
        XCTAssertGreaterThan(audio.residentSoundBytes, 0)
    }

    func testUnloadBridgeDropsSamplesAndToleratesBadArguments() throws {
        let audio = CouchAudioEngine()
        let ctx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, exc in exceptions.append(exc?.toString() ?? "?") }
        audio.install(into: ctx)
        XCTAssertEqual(ctx.evaluateScript("typeof __CK_AUDIO_UNLOAD")?.toString(), "function")
        XCTAssertEqual(ctx.evaluateScript("typeof __CK_AUDIO_UNLOAD_ALL")?.toString(), "function")

        ["a", "b", "c"].forEach { audio.seedSampleCacheForTesting($0) }
        ctx.evaluateScript("__CK_AUDIO_UNLOAD(['a', 'zzz', 7]); __CK_AUDIO_UNLOAD(); __CK_AUDIO_UNLOAD(null); __CK_AUDIO_UNLOAD('b');")
        XCTAssertEqual(exceptions, [])
        XCTAssertEqual(audio.residentSoundNames, ["b", "c"], "non-string entries are skipped; non-array arguments are ignored")

        ctx.evaluateScript("__CK_AUDIO_UNLOAD(['b']);")
        XCTAssertEqual(audio.residentSoundNames, ["c"])
        ctx.evaluateScript("__CK_AUDIO_UNLOAD_ALL();")
        XCTAssertEqual(audio.residentSoundNames, [])
        XCTAssertEqual(exceptions, [])
    }

    // MARK: - Mixed voices

    private typealias Opts = CouchAudioEngine.VoiceOptions

    private func spec(_ frames: Int, vol: Double = 0.5, start: Int64 = -1, bus: CouchAudioEngine.VoiceBus = .sfx,
                      attackMs: Double = 1, releaseMs: Double = 1) -> MixedVoiceSpec {
        var s = MixedVoiceSpec.tone(freq: 441, durationMs: Double(frames) / 44.1, wave: 0, volume: vol, endFreq: 0,
                               options: Opts(attackMs: attackMs, releaseMs: releaseMs, bus: bus), sampleRate: 44100)!
        s.start = start
        return s
    }

    private func render(_ m: VoiceMixer, _ n: Int, chunk: Int = 512) -> [Float] {
        var out = [Float](repeating: 0, count: n)
        var done = 0
        out.withUnsafeMutableBufferPointer { buf in
            while done < n {
                let c = min(chunk, n - done)
                m.render(into: buf.baseAddress! + done, frames: c)
                done += c
            }
        }
        return out
    }

    private func peak(_ a: ArraySlice<Float>) -> Float { a.map(abs).max() ?? 0 }

    func testMixerSumsOverlappingVoicesInsteadOfQueueing() {
        let m = VoiceMixer()
        m.admitAndSubmit(spec(4410, vol: 0.2, start: 0))
        m.admitAndSubmit(spec(4410, vol: 0.3, start: 0, bus: .music))
        let both = render(m, 8820)
        let solo = VoiceMixer()
        solo.admitAndSubmit(spec(4410, vol: 0.2, start: 0))
        let one = render(solo, 8820)
        XCTAssertGreaterThan(peak(both[1000..<3000]), peak(one[1000..<3000]) * 2.0)
        XCTAssertEqual(peak(both[4410...]), 0, "both voices end together, nothing queued after")
        XCTAssertEqual(m.framePosition, 8820)
    }

    func testScheduledVoiceStartsOnItsExactFrameAndPastStartsPlayNow() {
        let m = VoiceMixer()
        _ = render(m, 512)
        m.admitAndSubmit(spec(800, start: 1500))
        let out = render(m, 2048)
        XCTAssertEqual(peak(out[0..<(1500 - 512)]), 0)
        let first = out.firstIndex { $0 != 0 }.map { $0 + 512 }
        XCTAssertEqual(first, 1501, "frame 1500 is the envelope's zero; the first non-zero sample is the next one")
        m.admitAndSubmit(spec(800, start: 10))
        let late = render(m, 512)
        XCTAssertEqual(late.firstIndex { $0 != 0 }, 1, "a past start plays from the next rendered frame")
    }

    func testVoiceStraddlingRenderBoundariesIsContinuous() {
        func run(_ chunk: Int) -> [Float] {
            let m = VoiceMixer()
            _ = render(m, 300, chunk: 300)
            m.admitAndSubmit(spec(5000, start: 700, attackMs: 20, releaseMs: 20))
            return render(m, 6000, chunk: chunk)
        }
        let whole = run(6000), odd = run(37), quantum = run(512)
        XCTAssertEqual(whole, odd, "callback size must not change a single sample")
        XCTAssertEqual(whole, quantum)
        XCTAssertGreaterThan(peak(whole[...]), 0.4)
    }

    func testEnvelopeFitsInsideShortVoicesAndAlwaysEndsAtZero() {
        let sr = 44100.0
        for (attack, release) in [(90.0, 35.0), (0.0, 0.0), (2000.0, 2000.0), (100.0, 0.0)] {
            let s = MixedVoiceSpec.tone(freq: 100, durationMs: 100, wave: 0, volume: 1, endFreq: 0,
                                   options: Opts(attackMs: attack, releaseMs: release), sampleRate: sr)!
            XCTAssertLessThanOrEqual(s.attack + s.release, s.frames)
            var envJump = 0.0, last = 0.0
            for i in 0..<s.frames {
                var env = i < s.attack ? Double(i) / Double(s.attack) : 1
                if s.frames - 1 - i < s.release { env = min(env, Double(s.frames - 1 - i) / Double(s.release)) }
                envJump = max(envJump, abs(env - last)); last = env
            }
            XCTAssertLessThan(envJump, 0.05, "attack \(attack) release \(release) must not step")
            XCTAssertEqual(last, 0)
            let m = VoiceMixer()
            var started = s; started.start = 0
            m.admitAndSubmit(started)
            let out = render(m, s.frames + 10)
            XCTAssertEqual(out[s.frames - 1], 0, accuracy: 1e-7)
        }
    }

    func testRingWrapsFillsAndEmpties() {
        let m = VoiceMixer()
        XCTAssertEqual(peak(render(m, 512)[...]), 0, "empty ring renders silence")
        // Push and drain far more than the ring's capacity in short voices so head/tail wrap many times.
        for round in 0..<5 {
            for _ in 0..<40 { XCTAssertTrue(m.admitAndSubmit(spec(100, vol: 0.1))) }
            _ = render(m, 512)
            XCTAssertEqual(m.activeVoiceCountForTesting, 0, "round \(round): 100-frame voices finish within one callback")
            XCTAssertEqual(m.reservedCount, 0)
        }
        // Full: the reservation stops admission at capacity before the ring can overflow.
        for _ in 0..<VoiceMixer.pendingCapacity { XCTAssertTrue(m.admitAndSubmit(spec(44100, start: 0))) }
        XCTAssertFalse(m.admitAndSubmit(spec(44100, start: 0)))
        _ = render(m, 64)
        XCTAssertEqual(m.activeVoiceCountForTesting, VoiceMixer.pendingCapacity)
    }

    func testAdmissionCapIsExactly64AcrossQueuedRingAndSoundingVoices() {
        let m = VoiceMixer()
        var tickets: [VoiceMixer.Ticket] = []
        for _ in 0..<30 { tickets.append(m.admit(bus: .sfx)!) }   // still "in flight" to the audio queue
        for _ in 0..<20 { XCTAssertTrue(m.admitAndSubmit(spec(44100, start: 0))) }
        _ = render(m, 64)                                              // 20 sounding
        for _ in 0..<14 { XCTAssertTrue(m.admitAndSubmit(spec(44100, start: 0))) } // 14 in the ring
        XCTAssertEqual(m.reservedCount, 64)
        XCTAssertNil(m.admit(bus: .music), "the 65th reservation is refused")
        XCTAssertEqual(m.droppedCount, 1)
        m.discard()
        XCTAssertNotNil(m.admit(bus: .music), "a discarded ticket frees exactly one slot")
        XCTAssertNil(m.admit(bus: .music))
        _ = tickets
    }

    func testRenderNeverBlocksOnAStalledProducerAndTheClockAdvances() {
        let m = VoiceMixer()
        m.admitAndSubmit(spec(44100, vol: 0.3, start: 0))
        _ = render(m, 512)
        var during: [Float] = []
        let started = Date()
        m.pushStalledForTesting(spec(44100, vol: 0.3, start: 0)) {
            during = render(m, 1024)
            XCTAssertEqual(m.framePosition, 1536, "clock is published even while a producer is mid-push")
            XCTAssertEqual(m.activeVoiceCountForTesting, 1, "an unpublished slot is invisible to render")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.5)
        XCTAssertGreaterThan(peak(during[...]), 0.1, "voices already handed over keep sounding")
        _ = render(m, 64)
        XCTAssertEqual(m.activeVoiceCountForTesting, 2, "the push lands once published")
    }

    func testStaleCancelGenerationRejectsVoicesAdmittedBeforeTheCancel() {
        let m = VoiceMixer()
        let early = m.admit(bus: .music)!                // admitted, still crossing to the audio queue
        m.cancel(bus: .music)
        var s = spec(44100, vol: 0.4, start: 0, bus: .music)
        s.flushGen = early.flushGen; s.cancelGen = early.cancelGen
        m.submit(s)                                      // arrives after cancel returned
        m.admitAndSubmit(spec(44100, vol: 0.2, start: 0, bus: .sfx))
        _ = render(m, 2048)
        XCTAssertEqual(m.activeVoiceCountForTesting, 1, "only the sfx voice survives")
        XCTAssertEqual(m.reservedCount, 1, "the rejected voice released its slot")
        XCTAssertTrue(m.admitAndSubmit(spec(44100, vol: 0.4, start: 0, bus: .music)), "voices admitted after cancel play")
        _ = render(m, 64)
        XCTAssertEqual(m.activeVoiceCountForTesting, 2)
    }

    #if DEBUG
    func testCancelRacingAFreshSubmitKeepsTheFreshVoice() {
        let m = VoiceMixer()
        let stale = m.admit(bus: .music)!
        var old = spec(44100, vol: 0.3, start: 0, bus: .music)
        old.flushGen = stale.flushGen; old.cancelGen = stale.cancelGen
        m.submit(old)
        // Between render's head acquire and its generation read, a cancel lands and a fresh voice is published.
        m.testHookAfterHeadLoad = {
            m.cancel(bus: .music)
            m.admitAndSubmit(self.spec(44100, vol: 0.3, start: 0, bus: .music))
        }
        _ = render(m, 512)
        m.testHookAfterHeadLoad = nil
        XCTAssertEqual(m.activeVoiceCountForTesting, 0, "the voice admitted before the cancel is discarded unheard")
        _ = render(m, 512)
        XCTAssertEqual(m.activeVoiceCountForTesting, 1, "the fresh voice survives into the next callback")
    }
    #endif

    func testCancelThenFreshSubmitPlaysOnlyTheFreshVoice() {
        let m = VoiceMixer()
        let early = m.admit(bus: .music)!
        m.cancel(bus: .music)
        var late = spec(44100, vol: 0.3, start: 0, bus: .music)
        late.flushGen = early.flushGen; late.cancelGen = early.cancelGen
        m.submit(late)
        m.admitAndSubmit(spec(44100, vol: 0.3, start: 0, bus: .music))
        _ = render(m, 512)
        XCTAssertEqual(m.activeVoiceCountForTesting, 1, "the fresh voice plays; the stale one never does")
    }

    func testVoiceAdmittedBehindAQueuedStopAndRestartNeverSounds() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        _ = try audio.renderOfflineForTesting(frames: 512)
        let release = audio.holdQueueForTesting()
        audio.stopEngineUnderneathAsyncForTesting()
        audio.start()                                                  // restart queued behind the stop
        audio.playVoiceTone(freq: 440, durationMs: 500, volume: 0.5)   // admitted while the old graph runs
        release()
        audio.drainQueueForTesting()
        XCTAssertEqual(peak(try audio.renderOfflineForTesting(frames: 8192)[...]), 0)
        XCTAssertEqual(audio.voices.reservedCount, 0)
        audio.playVoiceTone(freq: 440, durationMs: 200, volume: 0.5)
        audio.drainQueueForTesting()
        XCTAssertGreaterThan(peak(try audio.renderOfflineForTesting(frames: 4096)[...]), 0.1, "later voices play")
    }

    func testVoiceAdmittedBehindAQueuedPauseAndResumeNeverSounds() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        _ = try audio.renderOfflineForTesting(frames: 512)
        let release = audio.holdQueueForTesting()
        audio.pauseForBackground()
        audio.resumeFromBackground()
        audio.playVoiceTone(freq: 440, durationMs: 500, volume: 0.5)   // admitted before the pause ran
        release()
        audio.drainQueueForTesting()
        XCTAssertEqual(peak(try audio.renderOfflineForTesting(frames: 8192)[...]), 0)
        XCTAssertEqual(audio.voices.reservedCount, 0)
    }

    /// Fills every slot with long, near-silent voices and stops the graph underneath the engine.
    private func saturatedStoppedEngine() throws -> CouchAudioEngine {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        _ = try audio.renderOfflineForTesting(frames: 512)
        for _ in 0..<64 { audio.playVoiceTone(freq: 440, durationMs: 1900, volume: 0.001) }
        audio.drainQueueForTesting()
        _ = try audio.renderOfflineForTesting(frames: 512)
        XCTAssertEqual(audio.voices.activeVoiceCountForTesting, 64)
        XCTAssertEqual(audio.voices.reservedCount, 64)
        audio.stopEngineUnderneathForTesting()
        return audio
    }

    func testFullMixerWithAStoppedGraphRestartsAndDropsTheNewNote() throws {
        let audio = try saturatedStoppedEngine()
        let epoch = audio.audioEpoch
        audio.playVoiceTone(freq: 440, durationMs: 300, volume: 0.5)   // mixer full, graph stopped
        audio.drainQueueForTesting()
        XCTAssertGreaterThan(audio.audioEpoch, epoch, "the full-mixer note still restarted the graph")
        XCTAssertEqual(audio.voices.droppedCount, 1, "the note itself is dropped and counted")
        XCTAssertEqual(peak(try audio.renderOfflineForTesting(frames: 4096)[...]), 0)
        XCTAssertEqual(audio.voices.activeVoiceCountForTesting, 0)
        XCTAssertEqual(audio.voices.reservedCount, 0, "render returned each stale slot exactly once")
        audio.playVoiceTone(freq: 440, durationMs: 300, volume: 0.5)
        audio.drainQueueForTesting()
        XCTAssertGreaterThan(peak(try audio.renderOfflineForTesting(frames: 4096)[...]), 0.3, "the next note plays")
        XCTAssertEqual(audio.voices.reservedCount, 1)
    }

    func testNoteCancelledWhileTheFullMixerRestartIsQueuedNeverSounds() throws {
        let audio = try saturatedStoppedEngine()
        let release = audio.holdQueueForTesting()
        audio.playVoiceTone(freq: 330, durationMs: 500, volume: 0.5, options: .init(bus: .music))
        audio.cancelVoices(bus: .music)                                 // before the audio queue runs
        release()
        audio.drainQueueForTesting()
        XCTAssertEqual(peak(try audio.renderOfflineForTesting(frames: 8192)[...]), 0)
        XCTAssertEqual(audio.voices.reservedCount, 0)
    }

    func testSourceNodeOutlivingTheEngineObjectKeepsItsMixer() throws {
        var audio: CouchAudioEngine? = CouchAudioEngine()
        try audio!.enableOfflineRenderingForTesting()
        _ = try audio!.renderOfflineForTesting(frames: 512)
        audio!.playVoiceTone(freq: 440, durationMs: 1000, volume: 0.5)
        audio!.drainQueueForTesting()
        var avEngine: AVAudioEngine? = audio!.engineForTesting
        weak var weakAudio = audio
        weak var mixer = audio!.voices
        audio = nil
        XCTAssertNil(weakAudio, "the CouchAudioEngine is gone")
        XCTAssertNotNil(mixer, "the render block still owns the mixer")
        let buf = AVAudioPCMBuffer(pcmFormat: avEngine!.manualRenderingFormat, frameCapacity: 4096)!
        var loudest: Float = 0
        for _ in 0..<4 {
            XCTAssertEqual(try avEngine!.renderOffline(4096, to: buf), .success)
            loudest = max(loudest, peak(Array(UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)))[...]))
        }
        XCTAssertGreaterThan(loudest, 0.1, "rendering after teardown still reads a live mixer")
        autoreleasepool { avEngine = nil }
        XCTAssertNil(mixer, "disposing the block releases the mixer")
    }

    func testPendingActiveVoiceCancelledBeforeItsStartFrameNeverSounds() {
        let m = VoiceMixer()
        m.admitAndSubmit(spec(44100, vol: 0.5, start: 6000, bus: .music))
        _ = render(m, 512)
        XCTAssertEqual(m.activeVoiceCountForTesting, 1, "drained into the active table, waiting for frame 6000")
        m.cancel(bus: .music)
        XCTAssertEqual(peak(render(m, 20_000)[...]), 0)
        XCTAssertEqual(m.activeVoiceCountForTesting, 0)
        XCTAssertEqual(m.reservedCount, 0)
    }

    func testDirectRestartDoesNotReplayAScheduledVoiceButPlaysTheTrigger() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        _ = try audio.renderOfflineForTesting(frames: 512)
        audio.playVoiceTone(freq: 440, durationMs: 1500, volume: 0.5, options: .init(at: audio.audioTime + 0.5))
        audio.drainQueueForTesting()
        _ = try audio.renderOfflineForTesting(frames: 512)          // drained, waiting for its start frame
        audio.stopEngineUnderneathForTesting()
        XCTAssertEqual(peak(try audio.renderOfflineForTesting(frames: 44100)[...]), 0,
                       "the restart in ensureRunningLocked flushed the note scheduled before the stop")
        audio.stopEngineUnderneathForTesting()
        audio.playVoiceTone(freq: 440, durationMs: 200, volume: 0.5)   // this submission performs the restart
        audio.drainQueueForTesting()
        XCTAssertGreaterThan(peak(try audio.renderOfflineForTesting(frames: 8192)[...]), 0.1, "the triggering note plays")
    }

    func testFlushGenerationDiscardsQueuedVoicesEvenAfterARestart() {
        let m = VoiceMixer()
        m.admitAndSubmit(spec(44100, start: 0))
        _ = render(m, 512)
        m.admitAndSubmit(spec(44100, start: 2000))       // queued, not yet drained
        let inFlight = m.admit(bus: .sfx)!                // admitted before the pause
        m.flush()                                         // background pause / engine restart
        var late = spec(44100, start: 0)
        late.flushGen = inFlight.flushGen; late.cancelGen = inFlight.cancelGen
        m.submit(late)
        XCTAssertEqual(peak(render(m, 8192)[...]), 0, "nothing admitted before the flush ever sounds")
        XCTAssertEqual(m.reservedCount, 0)
    }

    func testMixedNoiseRampsInWithoutAnOnsetClick() {
        let m = VoiceMixer()
        var s = MixedVoiceSpec.noise(durationMs: 100, volume: 1, cutoffHz: 0, options: Opts(), sampleRate: 44100, seed: 7)!
        s.start = 0
        m.admitAndSubmit(s)
        let out = render(m, 4410)
        let onset = Int(VoiceMixer.noiseOnsetSeconds * 44100)
        XCTAssertEqual(out[0], 0)
        for i in 0..<onset { XCTAssertLessThanOrEqual(abs(out[i]), Float(i) / Float(onset) + 1e-6) }
        XCTAssertGreaterThan(peak(out[onset..<(onset + 400)]), 0.3)
    }

    func testWaveValidationAcceptsOnlyExactIntegers0To3() {
        for (v, w) in [(0.0, 0), (1.0, 1), (2.0, 2), (3.0, 3), (2.5, 0), (-0.0, 0), (3.0000001, 0), (4, 0), (-1, 0), (.nan, 0), (.infinity, 0)] {
            XCTAssertEqual(CouchAudioEngine.waveFromBridge(v), w, "\(v)")
        }
        XCTAssertEqual(MixedVoiceSpec.tone(freq: 440, durationMs: 50, wave: 7, volume: 0.1, endFreq: 0, options: Opts(), sampleRate: 44100)?.wave, 0)
    }

    func testFlushDropsPendingAndActiveVoices() {
        let m = VoiceMixer()
        m.admitAndSubmit(spec(44100, start: 0))
        _ = render(m, 512)
        m.admitAndSubmit(spec(44100, start: 4000))
        m.flush()
        XCTAssertEqual(peak(render(m, 8192)[...]), 0)
    }

    func testCancelFadesSoundingVoicesOnOneBusAndDropsPendingOnes() {
        let m = VoiceMixer()
        let music = spec(44100, vol: 0.4, start: 0, bus: .music)
        var sfx = spec(44100, vol: 0.3, start: 0, bus: .sfx); sfx.f0 = 2000; sfx.f1 = 2000
        m.admitAndSubmit(music)
        m.admitAndSubmit(sfx)
        m.admitAndSubmit(spec(44100, vol: 0.4, start: 3000, bus: .music))
        _ = render(m, 1024)
        m.cancel(bus: .music)
        m.admitAndSubmit(spec(44100, vol: 0.4, start: 50_000, bus: .music))
        let fade = Int(VoiceMixer.cancelFadeSeconds * 44100)
        let out = render(m, 8192, chunk: 256)
        XCTAssertEqual(m.activeVoiceCountForTesting, 2, "the sfx voice and the music voice queued after the cancel remain")
        // Sines step at most ~0.11 per sample here; a hard cut of the 0.4 music voice would step far more.
        var maxJump: Float = 0
        for i in 1..<(fade + 64) { maxJump = max(maxJump, abs(out[i] - out[i - 1])) }
        XCTAssertLessThan(maxJump, 0.15, "the cancel fade must not click")
        XCTAssertLessThanOrEqual(peak(out[(fade + 10)...]), 0.3 + 1e-3, "after the fade only the sfx voice sounds")
        XCTAssertGreaterThan(peak(out[(fade + 10)...]), 0.2)
        m.cancel(bus: nil)
        let rest = render(m, 2048)
        XCTAssertEqual(peak(rest[(fade + 2)...]), 0)
        XCTAssertEqual(m.activeVoiceCountForTesting, 0)
        XCTAssertEqual(peak(render(m, 60_000)[...]), 0, "the future music voice was cancelled before it started")
    }

    func testCancelThroughTheEngineSilencesMusicVoices() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        _ = try audio.renderOfflineForTesting(frames: 512)
        audio.playVoiceTone(freq: 220, durationMs: 1900, wave: 2, volume: 0.5, options: .init(attackMs: 5, bus: .music))
        audio.drainQueueForTesting()
        let before = try audio.renderOfflineForTesting(frames: 4096)
        XCTAssertGreaterThan(peak(before[...]), 0.05)
        audio.cancelVoices(bus: .music)
        audio.drainQueueForTesting()
        let after = try audio.renderOfflineForTesting(frames: 8192)
        XCTAssertEqual(peak(after[2048...]), 0, "faded and dropped within the 30 ms fade")
    }

    func testInFlightVoiceCannotStartAfterCancelVoicesReturns() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        _ = try audio.renderOfflineForTesting(frames: 512)
        audio.playVoiceTone(freq: 330, durationMs: 1500, volume: 0.5, options: .init(bus: .music))
        audio.cancelVoices(bus: .music)          // the call above may still be crossing to the audio queue
        audio.drainQueueForTesting()
        XCTAssertEqual(peak(try audio.renderOfflineForTesting(frames: 8192)[...]), 0)
    }

    func testEngineAdmitsExactly64MixedVoices() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        _ = try audio.renderOfflineForTesting(frames: 512)
        for _ in 0..<100 { audio.playVoiceTone(freq: 440, durationMs: 1500, volume: 0.001) }
        audio.drainQueueForTesting()
        _ = try audio.renderOfflineForTesting(frames: 512)
        XCTAssertEqual(audio.voices.activeVoiceCountForTesting, 64)
        XCTAssertEqual(audio.voices.droppedCount, 36)
    }

    func testMixerAppliesBusGainsAndSoftKnee() {
        let m = VoiceMixer()
        m.setGains(sfx: 0.5, music: 0.25)
        _ = render(m, 64)
        var loud = spec(4410, vol: 1, start: 64); loud.wave = 1
        for _ in 0..<6 { m.admitAndSubmit(loud) }
        let out = render(m, 4410)
        XCTAssertGreaterThan(peak(out[...]), 0.8)
        XCTAssertLessThanOrEqual(peak(out[...]), 1.0)
        let q = VoiceMixer()
        q.setGains(sfx: 0.5, music: 0.25)
        _ = render(q, 64)
        var sq = spec(4410, vol: 0.4, start: 64, attackMs: 1); sq.wave = 1
        q.admitAndSubmit(sq)
        var sqm = sq; sqm.bus = .music
        q.admitAndSubmit(sqm)
        let mid = render(q, 2000)[1000]
        XCTAssertEqual(abs(mid), 0.8 * 0.4 * 0.5 + 0.8 * 0.4 * 0.25, accuracy: 1e-5)
    }

    func testTwoSecondVoiceTwoSecondsAheadIsWholeAt96kHz() {
        let m = VoiceMixer(sampleRate: 96000)
        var s = MixedVoiceSpec.tone(freq: 440, durationMs: 2000, wave: 0, volume: 0.5, endFreq: 0, options: Opts(), sampleRate: 96000)!
        s.start = 192_000
        m.admitAndSubmit(s)
        let out = render(m, 192_000 + 192_000 + 1000, chunk: 4096)
        XCTAssertEqual(peak(out[0..<192_000]), 0)
        XCTAssertGreaterThan(peak(out[(192_000 + 190_000)..<(192_000 + 191_000)]), 0.05, "tail still sounding near the end")
        XCTAssertEqual(peak(out[(192_000 + 192_000)...]), 0)
    }

    func testVoiceOptionsSanitizeEveryParameter() {
        let bad: [Double] = [.nan, .infinity, -.infinity, -1, -1e30, 1e30, .greatestFiniteMagnitude]
        for v in bad {
            let o = Opts.fromBridge(at: v, attackMs: v, releaseMs: v, decay: v, bus: v)
            XCTAssertTrue(o.at == 0 || (o.at.isFinite && o.at > 0))
            XCTAssertLessThanOrEqual(o.attackMs ?? 0, 2000)
            XCTAssertLessThanOrEqual(o.releaseMs ?? 0, 2000)
            XCTAssertTrue((0...200).contains(o.decay))
            XCTAssertEqual(o.bus, .sfx)
            XCTAssertEqual(CouchAudioEngine.waveFromBridge(v), 0)
            for f in bad + [440] {
                XCTAssertNoThrow(MixedVoiceSpec.tone(freq: f, durationMs: v, wave: Int(clamping: Int64(exactly: f.rounded()) ?? 0), volume: f,
                                                endFreq: v, options: Opts(at: v, attackMs: v, releaseMs: v, decay: v), sampleRate: 44100))
                XCTAssertNoThrow(MixedVoiceSpec.noise(durationMs: f, volume: v, cutoffHz: f, options: Opts(attackMs: v), sampleRate: 44100, seed: 1))
            }
        }
        XCTAssertEqual(Opts.fromBridge(at: 1.5, attackMs: 300, releaseMs: 800, decay: 900, bus: 1),
                       Opts(at: 1.5, attackMs: 300, releaseMs: 800, decay: 200, bus: .music))
        XCTAssertEqual(Opts.fromBridge(at: 0, attackMs: 0, releaseMs: 0, decay: 0, bus: 1.5).bus, .sfx)
        XCTAssertEqual(CouchAudioEngine.waveFromBridge(2), 2)
        XCTAssertNil(MixedVoiceSpec.tone(freq: 440, durationMs: 100, wave: 0, volume: 0, endFreq: 0, options: Opts(), sampleRate: 44100),
                     "silent voices are skipped before synthesis")
    }

    func testExtremeInputsThroughTheEngineNeverTrap() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        _ = try audio.renderOfflineForTesting(frames: 1024)
        let bad: [Double] = [.nan, .infinity, -.infinity, -1e30, 1e30, 1e20, -5, 0]
        for v in bad {
            audio.playVoiceTone(freq: v, durationMs: v, wave: Int.max, volume: 0.1, endFreq: v,
                                options: Opts(at: v, attackMs: v, releaseMs: v, decay: v, bus: .music))
            audio.playVoiceNoise(durationMs: v, volume: 0.1, cutoffHz: v, options: Opts(at: v, attackMs: v))
        }
        audio.drainQueueForTesting()
        let out = try audio.renderOfflineForTesting(frames: 44100)
        XCTAssertTrue(out.allSatisfy { $0.isFinite && abs($0) <= 1 })
    }

    func testVoicesOverlapAndLandOnScheduledFrameThroughTheEngine() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        _ = try audio.renderOfflineForTesting(frames: 4096)
        let t0 = audio.audioTime
        XCTAssertEqual(t0, 4096.0 / 44100.0, accuracy: 1e-9)
        audio.playVoiceTone(freq: 440, durationMs: 400, volume: 0.3, options: .init(at: t0 + 0.1))
        audio.playVoiceTone(freq: 660, durationMs: 400, volume: 0.3, options: .init(at: t0 + 0.1, bus: .music))
        audio.drainQueueForTesting()
        let out = try audio.renderOfflineForTesting(frames: 44100)
        let startFrame = Int((0.1 * 44100).rounded())
        XCTAssertEqual(peak(out[0...startFrame]), 0, "nothing sounds before the scheduled frame")
        XCTAssertEqual(out.firstIndex { abs($0) > 1e-6 } ?? -1, startFrame + 1, accuracy: 1)
        let win = Array(out[(startFrame + 4410)..<(startFrame + 8820)])
        func energy(_ hz: Double) -> Double {
            var re = 0.0, im = 0.0
            for (i, x) in win.enumerated() { let ph = 2 * Double.pi * hz * Double(i) / 44100; re += Double(x) * cos(ph); im += Double(x) * sin(ph) }
            return (re * re + im * im).squareRoot() / Double(win.count)
        }
        XCTAssertGreaterThan(energy(440), 0.03)
        XCTAssertGreaterThan(energy(660), 0.01, "music-bus voice (0.4 default gain) overlaps the SFX voice")
        XCTAssertLessThan(energy(550), 0.005)
    }

    func testMutedMusicBusSkipsMusicVoicesOnly() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        audio.setMusicVolume(0)
        _ = try audio.renderOfflineForTesting(frames: 1024)
        audio.playVoiceTone(freq: 440, durationMs: 100, volume: 0.5, options: .init(bus: .music))
        audio.drainQueueForTesting()
        XCTAssertEqual(peak(try audio.renderOfflineForTesting(frames: 8192)[...]), 0)
        audio.playVoiceNoise(durationMs: 100, volume: 0.5, cutoffHz: 2000)
        audio.drainQueueForTesting()
        XCTAssertGreaterThan(peak(try audio.renderOfflineForTesting(frames: 8192)[...]), 0.01)
    }

    func testEpochBumpsOnStartPauseResumeAndRecoveryAndPauseClearsVoices() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        let e0 = audio.audioEpoch
        _ = try audio.renderOfflineForTesting(frames: 512)
        let e1 = audio.audioEpoch
        XCTAssertGreaterThan(e1, e0, "engine start bumps the epoch")
        audio.playVoiceTone(freq: 440, durationMs: 1500, volume: 0.5, options: .init(at: audio.audioTime + 0.5))
        audio.drainQueueForTesting()
        audio.pauseForBackgroundSync()
        let e2 = audio.audioEpoch
        XCTAssertGreaterThan(e2, e1)
        audio.resumeFromBackground()
        audio.drainQueueForTesting()
        XCTAssertGreaterThan(audio.audioEpoch, e2)
        XCTAssertEqual(peak(try audio.renderOfflineForTesting(frames: 44100)[...]), 0, "pause dropped the scheduled note")
        let e3 = audio.audioEpoch
        audio.simulateRecovery()
        XCTAssertGreaterThan(audio.audioEpoch, e3)
    }

    func testInstallRegistersVoiceClockAndEpochBridgesAndToleratesExtremeNumbers() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        let ctx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, exc in exceptions.append(exc?.toString() ?? "?") }
        audio.install(into: ctx)
        XCTAssertEqual(ctx.evaluateScript("typeof __CK_AUDIO_VOICE_TONE")?.toString(), "function")
        XCTAssertEqual(ctx.evaluateScript("typeof __CK_AUDIO_VOICE_NOISE")?.toString(), "function")
        XCTAssertEqual(ctx.evaluateScript("typeof __CK_AUDIO_TIME()")?.toString(), "number")
        XCTAssertEqual(ctx.evaluateScript("typeof __CK_AUDIO_EPOCH()")?.toString(), "number")
        XCTAssertEqual(ctx.evaluateScript("typeof __CK_AUDIO_CANCEL_VOICES")?.toString(), "function")
        ctx.evaluateScript("""
            var bad = [NaN, Infinity, -Infinity, 1e30, -1e30, 1e20, 1.7976931348623157e308, -1, 0, 'x', null, undefined, {}];
            __CK_AUDIO_VOICE_TONE(440, 200, 0, 0.2, 0, 0, 30, 400, 6, 1);
            __CK_AUDIO_VOICE_TONE();
            __CK_AUDIO_VOICE_NOISE();
            for (var i = 0; i < bad.length; i++) {
              var v = bad[i];
              __CK_AUDIO_VOICE_TONE(v, v, v, v, v, v, v, v, v, v);
              __CK_AUDIO_VOICE_TONE(440, 100, v, 0.1, 0, v, v, v, v, v);
              __CK_AUDIO_VOICE_NOISE(v, v, v, v, v, v);
              __CK_AUDIO_VOICE_NOISE(80, 0.1, 900, v, v, v);
              __CK_AUDIO_TONE(v, v, v, v, v);
              __CK_AUDIO_TONE(440, 50, v, 0.01, 0);
              __CK_AUDIO_NOISE(v, v, v);
              __CK_AUDIO_CANCEL_VOICES(v);
            }
            __CK_AUDIO_CANCEL_VOICES();
            __CK_AUDIO_CANCEL_VOICES('music');
            __CK_AUDIO_CANCEL_VOICES('sfx');
            """)
        audio.drainQueueForTesting()
        XCTAssertEqual(exceptions, [])
    }

    // MARK: - JS bridge

    func testInstallRegistersFoleyAndDuckBridges() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        let ctx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, exc in exceptions.append(exc?.toString() ?? "?") }
        audio.install(into: ctx)

        XCTAssertEqual(ctx.evaluateScript("typeof __CK_PLAY_FOLEY")?.toString(), "function")
        XCTAssertEqual(ctx.evaluateScript("typeof __CK_DUCK_MUSIC")?.toString(), "function")

        let presets = CouchAudioEngine.foleyPresets.map { "'\($0)'" }.joined(separator: ",")
        ctx.evaluateScript("""
            [\(presets)].forEach(function (n) { __CK_PLAY_FOLEY(n); });
            __CK_PLAY_FOLEY('nope');
            __CK_PLAY_FOLEY('');
            __CK_PLAY_FOLEY();
            __CK_PLAY_FOLEY(null);
            __CK_PLAY_FOLEY(42);
            __CK_DUCK_MUSIC(0.3, 400);
            __CK_DUCK_MUSIC();
            __CK_DUCK_MUSIC(-1, 1e9);
            __CK_DUCK_MUSIC('x', 'y');
            """)
        XCTAssertEqual(exceptions, [])

        let duck = try XCTUnwrap(audio.activeDuckParameters)
        XCTAssertGreaterThanOrEqual(duck.factor, 0.05)
        XCTAssertLessThanOrEqual(duck.factor, 1.0)
        XCTAssertLessThanOrEqual(duck.durationMs, 5000)
    }

    // MARK: - Polyphonic SFX voice pool (playSound / stopSound)

    func testSfxVoicePoolAttachesAll12VoicesOnceWithZeroNodeGrowth() throws {
        let audio = CouchAudioEngine()
        XCTAssertEqual(CouchAudioEngine.sfxVoicePoolSize, 12)
        XCTAssertEqual(audio.sfxVoicePoolSizeForTesting, 12)
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 0)

        let initialNodeIDs = Set(audio.engineForTesting.attachedNodes.map(ObjectIdentifier.init))
        // 12 SFX pool nodes + legacy serial SFX player + musicPlayer + mixed voiceNode (+ mainMixerNode / outputNode).
        XCTAssertGreaterThanOrEqual(initialNodeIDs.count, 15)

        try audio.enableOfflineRenderingForTesting()
        audio.seedSampleCacheForTesting("tap", frames: 2048, value: 0.1)
        for i in 0..<30 {
            audio.playSound(name: "tap", volume: 0.8, priority: i % 5)
        }
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 12)
        _ = try audio.renderOfflineForTesting(frames: 512)

        audio.stopSound(name: "tap")
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 0)

        for _ in 0..<8 { audio.playSound(name: "tap", volume: 0.5) }
        audio.drainQueueForTesting()
        audio.simulateRecovery()
        audio.simulateRecovery()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 0)

        for _ in 0..<6 { audio.playSound(name: "tap", volume: 0.5) }
        audio.stopSound()
        audio.drainQueueForTesting()

        let finalNodeIDs = Set(audio.engineForTesting.attachedNodes.map(ObjectIdentifier.init))
        XCTAssertEqual(finalNodeIDs, initialNodeIDs, "SFX voice pool must never allocate or attach new nodes after init")
    }

    /// `mainMixerNode.outputVolume` (0.85) times `AVAudioMixerNode`'s equal-power center pan law (`sqrt(0.5)`).
    private static let offlineMixerGain: Float = 0.85 * Float(0.5.squareRoot())

    func testConcurrentPlaySoundOverlapsInPoolAndSumsAmplitudeOffline() throws {
        let solo = CouchAudioEngine()
        try solo.enableOfflineRenderingForTesting()
        solo.seedSampleCacheForTesting("a", frames: 1024, value: 0.2)
        solo.playSound(name: "a", volume: 1.0)
        solo.drainQueueForTesting()
        XCTAssertEqual(solo.activeSfxVoiceCountForTesting, 1)
        let outSolo = try solo.renderOfflineForTesting(frames: 2048)
        XCTAssertEqual(outSolo[256], 0.2 * Self.offlineMixerGain, accuracy: 1e-4)
        XCTAssertEqual(peak(outSolo[1024..<2048]), 0, accuracy: 1e-6)

        let poly = CouchAudioEngine()
        try poly.enableOfflineRenderingForTesting()
        poly.seedSampleCacheForTesting("a", frames: 1024, value: 0.2)
        poly.seedSampleCacheForTesting("b", frames: 1024, value: 0.3)
        poly.playSound(name: "a", volume: 1.0)
        poly.playSound(name: "b", volume: 1.0)
        poly.drainQueueForTesting()
        XCTAssertEqual(poly.activeSfxVoiceCountForTesting, 2)
        let activeNames = poly.sfxVoiceSnapshotsForTesting.filter(\.inUse).compactMap(\.soundName)
        XCTAssertEqual(activeNames, ["a", "b"])

        let outBoth = try poly.renderOfflineForTesting(frames: 2048)
        XCTAssertEqual(outBoth[256], (0.2 + 0.3) * Self.offlineMixerGain, accuracy: 1e-4, "overlapping samples must mix simultaneously")
        XCTAssertEqual(outBoth[256], outSolo[256] * 2.5, accuracy: 1e-4)
        XCTAssertEqual(peak(outBoth[1024..<2048]), 0, accuracy: 1e-6, "second sample must not be queued serially after first")
    }

    func testLegacyPlayToneRemainsSeriallyQueuedOnDedicatedPlayer() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        // Two 50 ms tones (~2205 frames each) queued on legacy serial player should span ~4410 frames without consuming SFX pool voices.
        audio.playTone(freq: 440, durationMs: 50, wave: 0, volume: 0.4)
        audio.playTone(freq: 660, durationMs: 50, wave: 0, volume: 0.4)
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 0, "legacy playTone must not consume sample SFX pool voices")
        let out = try audio.renderOfflineForTesting(frames: 5000)
        XCTAssertGreaterThan(peak(out[400..<1800]), 0.1)
        XCTAssertGreaterThan(peak(out[2600..<4000]), 0.1, "second legacy tone plays serially after the first")
    }

    func testPoolExhaustionStealsLowestPriorityVoiceFirst() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        let priorities = [5, 5, 4, 6, 1, 7, 3, 8, 9, 5, 4, 2]
        for i in 0..<12 {
            let name = "s\(i)"
            audio.seedSampleCacheForTesting(name, frames: 4096, value: 0.05)
            audio.playSound(name: name, volume: 1.0, priority: priorities[i])
        }
        audio.seedSampleCacheForTesting("newcomer", frames: 4096, value: 0.2)
        audio.drainQueueForTesting()
        let before = audio.sfxVoiceSnapshotsForTesting
        XCTAssertEqual(before.filter(\.inUse).count, 12)
        XCTAssertEqual(before[4].priority, 1)

        // Slot 4 has the lowest priority (1), even though slots 0..3 started earlier.
        audio.playSound(name: "newcomer", volume: 0.9, priority: 3)
        audio.drainQueueForTesting()
        let after = audio.sfxVoiceSnapshotsForTesting
        XCTAssertEqual(after.filter(\.inUse).count, 12)
        XCTAssertEqual(after[4].soundName, "newcomer")
        XCTAssertEqual(after[4].priority, 3)
        XCTAssertGreaterThan(after[4].generation, before[4].generation)
        for i in 0..<12 where i != 4 {
            XCTAssertEqual(after[i].soundName, "s\(i)")
            XCTAssertEqual(after[i].generation, before[i].generation)
        }
    }

    func testEqualPriorityStealTieBreakStealsOldestStartSeqVoice() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        for i in 0..<12 {
            audio.seedSampleCacheForTesting("v\(i)", frames: 4096, value: 0.05)
            audio.playSound(name: "v\(i)", volume: 1.0, priority: 2)
        }
        audio.seedSampleCacheForTesting("reused0", frames: 4096, value: 0.05)
        audio.seedSampleCacheForTesting("steal1", frames: 4096, value: 0.05)
        audio.seedSampleCacheForTesting("steal2", frames: 4096, value: 0.05)
        audio.drainQueueForTesting()

        // Complete slot 0 and reuse it so slot 0 gets the newest startSeq while slot 1 is now the oldest.
        let gen0 = audio.sfxVoiceSnapshotsForTesting[0].generation
        audio.simulateSfxVoiceCompletionForTesting(index: 0, generation: gen0)
        audio.playSound(name: "reused0", volume: 1.0, priority: 2)
        audio.drainQueueForTesting()

        let mid = audio.sfxVoiceSnapshotsForTesting
        XCTAssertGreaterThan(mid[0].startSeq, mid[11].startSeq)
        XCTAssertLessThan(mid[1].startSeq, mid[2].startSeq)

        // Next equal-priority steal must pick slot 1 (oldest startSeq), not slot 0 (lowest index).
        audio.playSound(name: "steal1", volume: 1.0, priority: 2)
        audio.playSound(name: "steal2", volume: 1.0, priority: 2)
        audio.drainQueueForTesting()

        let after = audio.sfxVoiceSnapshotsForTesting
        XCTAssertEqual(after[0].soundName, "reused0", "slot 0 was newer and must not be stolen")
        XCTAssertEqual(after[1].soundName, "steal1", "oldest voice (slot 1) stolen first")
        XCTAssertEqual(after[2].soundName, "steal2", "second-oldest voice (slot 2) stolen next")
    }

    func testCompletionDuringDelayedDecodeFreesVoicesBeforePrioritySelection() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        audio.seedSampleCacheForTesting("short", frames: 256, value: 0.02)
        let sample = try XCTUnwrap(audio.cachedSampleBufferForTesting("short"))
        for _ in 0..<12 { audio.playSound(name: "short", priority: 10) }
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 12)

        audio.setSampleDecoderForTesting { engine, completions in
            // Hold the cache miss open until real callbacks fire, without draining the audio queue.
            guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 1024),
                  (try? engine.renderOffline(1024, to: buffer)) == .success else {
                XCTFail("Offline rendering failed")
                return nil
            }
            XCTAssertEqual(completions.count, 12)
            let deadline = DispatchTime.now() + 2
            for completion in completions {
                XCTAssertEqual(completion.wait(timeout: deadline), .success)
            }
            return sample
        }
        audio.playSound(name: "uncached", priority: 0)
        XCTAssertEqual(audio.sfxVoiceSnapshotsForTesting.compactMap(\.soundName), ["uncached"])
    }

    func testLowerPriorityNewcomerIsDroppedWhenPoolIsFullOfHigherPriorityVoices() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        for i in 0..<12 {
            audio.seedSampleCacheForTesting("hi\(i)", frames: 4096, value: 0.05)
            audio.playSound(name: "hi\(i)", volume: 1.0, priority: 5 + i)
        }
        audio.seedSampleCacheForTesting("low", frames: 4096, value: 0.2)
        audio.seedSampleCacheForTesting("equal", frames: 4096, value: 0.2)
        audio.drainQueueForTesting()
        let before = audio.sfxVoiceSnapshotsForTesting

        // Priority 4 (< min active priority 5) and priority 0 must be dropped without touching any active voice.
        audio.playSound(name: "low", volume: 1.0, priority: 4)
        audio.playSound(name: "low", volume: 1.0, priority: 0)
        audio.playSound(name: "low", volume: 1.0, priority: -10)
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.sfxVoiceSnapshotsForTesting, before)

        // Equal priority (5 == min active priority 5) IS permitted to steal slot 0.
        audio.playSound(name: "equal", volume: 1.0, priority: 5)
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.sfxVoiceSnapshotsForTesting[0].soundName, "equal")
    }

    func testStaleCompletionCallbackCannotFreeStolenOrReusedVoice() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        for i in 0..<12 {
            audio.seedSampleCacheForTesting("p\(i)", frames: 4096, value: 0.05)
            audio.playSound(name: "p\(i)", volume: 1.0, priority: i == 0 ? 1 : 5)
        }
        audio.seedSampleCacheForTesting("stolen", frames: 4096, value: 0.2)
        audio.seedSampleCacheForTesting("afterStop", frames: 4096, value: 0.2)
        audio.drainQueueForTesting()

        let staleGenFromSteal = audio.sfxVoiceSnapshotsForTesting[0].generation
        audio.playSound(name: "stolen", volume: 1.0, priority: 3) // steals slot 0
        audio.drainQueueForTesting()
        let stolenGen = audio.sfxVoiceSnapshotsForTesting[0].generation
        XCTAssertGreaterThan(stolenGen, staleGenFromSteal)

        // Stale completion from pre-steal buffer arrives late: must be ignored.
        audio.simulateSfxVoiceCompletionForTesting(index: 0, generation: staleGenFromSteal)
        XCTAssertTrue(audio.sfxVoiceSnapshotsForTesting[0].inUse)
        XCTAssertEqual(audio.sfxVoiceSnapshotsForTesting[0].soundName, "stolen")

        // Stop "stolen" and reuse slot 0; completion from "stolen" must also be ignored.
        audio.stopSound(name: "stolen")
        audio.playSound(name: "afterStop", volume: 1.0, priority: 4)
        audio.drainQueueForTesting()
        let reusedGen = audio.sfxVoiceSnapshotsForTesting[0].generation
        XCTAssertGreaterThan(reusedGen, stolenGen)

        audio.simulateSfxVoiceCompletionForTesting(index: 0, generation: stolenGen)
        XCTAssertTrue(audio.sfxVoiceSnapshotsForTesting[0].inUse)
        XCTAssertEqual(audio.sfxVoiceSnapshotsForTesting[0].soundName, "afterStop")

        // Out-of-range indices are safe no-ops; matching generation releases the slot cleanly.
        audio.simulateSfxVoiceCompletionForTesting(index: -1, generation: reusedGen)
        audio.simulateSfxVoiceCompletionForTesting(index: 99, generation: reusedGen)
        XCTAssertTrue(audio.sfxVoiceSnapshotsForTesting[0].inUse)

        audio.simulateSfxVoiceCompletionForTesting(index: 0, generation: reusedGen)
        XCTAssertFalse(audio.sfxVoiceSnapshotsForTesting[0].inUse)
        XCTAssertNil(audio.sfxVoiceSnapshotsForTesting[0].soundName)
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 11)
    }

    func testStopSoundStopsMatchingVoicesOnlyAndNilStopsAll() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        audio.seedSampleCacheForTesting("laser", frames: 4096, value: 0.2)
        audio.seedSampleCacheForTesting("hum", frames: 4096, value: 0.3)

        audio.playSound(name: "laser", volume: 1.0)
        audio.playSound(name: "hum", volume: 1.0)
        audio.playSound(name: "laser", volume: 1.0)
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 3)

        // Unknown and empty names must not touch active voices.
        audio.stopSound(name: "unknown")
        audio.stopSound(name: "")
        audio.stopSound(name: "   ")
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 3)

        // Stopping "laser" stops both laser instances and leaves "hum" sounding.
        audio.stopSound(name: "  laser  ")
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 1)
        let snaps = audio.sfxVoiceSnapshotsForTesting
        XCTAssertFalse(snaps[0].inUse)
        XCTAssertTrue(snaps[1].inUse)
        XCTAssertEqual(snaps[1].soundName, "hum")
        XCTAssertFalse(snaps[2].inUse)

        let outHumOnly = try audio.renderOfflineForTesting(frames: 512)
        XCTAssertEqual(outHumOnly[128], 0.3 * Self.offlineMixerGain, accuracy: 1e-4)

        // stopSound() with nil stops every remaining pool voice.
        audio.playSound(name: "laser", volume: 1.0)
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 2)
        audio.stopSound()
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 0)

        let outSilence = try audio.renderOfflineForTesting(frames: 512)
        XCTAssertEqual(peak(outSilence[...]), 0, accuracy: 1e-6)
    }

    func testPerVoiceGainUsesNodeVolumeWithoutCopyingBufferAndUpdatesLiveWithSetSfxVolume() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        audio.seedSampleCacheForTesting("pad", frames: 4096, value: 0.4)
        let cachedBefore = try XCTUnwrap(audio.cachedSampleBufferForTesting("pad"))

        audio.playSound(name: "pad", volume: 0.5)
        audio.drainQueueForTesting()

        let cachedAfter = try XCTUnwrap(audio.cachedSampleBufferForTesting("pad"))
        XCTAssertTrue(cachedBefore === cachedAfter, "cached buffer reference must remain unchanged")
        XCTAssertEqual(cachedAfter.floatChannelData?[0][0], 0.4, "cached PCM samples must not be scaled in place")

        let snap1 = audio.sfxVoiceSnapshotsForTesting[0]
        XCTAssertTrue(snap1.inUse)
        XCTAssertEqual(snap1.gain, 0.5, accuracy: 1e-6)
        XCTAssertEqual(snap1.nodeVolume, 0.5, accuracy: 1e-6)

        let firstChunk = try audio.renderOfflineForTesting(frames: 1024)
        XCTAssertEqual(firstChunk[256], 0.4 * 0.5 * Self.offlineMixerGain, accuracy: 1e-4)

        // Change global SFX volume mid-playback: active voice node.volume must update live to sfxVolume * gain.
        audio.setSfxVolume(0.5)
        audio.drainQueueForTesting()
        let snap2 = audio.sfxVoiceSnapshotsForTesting[0]
        XCTAssertEqual(snap2.gain, 0.5, accuracy: 1e-6)
        XCTAssertEqual(snap2.nodeVolume, 0.25, accuracy: 1e-6)

        let secondChunk = try audio.renderOfflineForTesting(frames: 1024)
        XCTAssertEqual(secondChunk[512], 0.4 * 0.25 * Self.offlineMixerGain, accuracy: 1e-4)
        XCTAssertEqual(secondChunk[512], firstChunk[256] * 0.5, accuracy: 1e-4)
    }

    func testPauseRecoveryAndUnderlyingStopResetPoolVoicesAndSubsequentPlaySoundWorks() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        audio.seedSampleCacheForTesting("chime", frames: 4096, value: 0.4)

        // 1. Background pause resets active voices; muted plays are ignored; resume allows fresh playback.
        audio.playSound(name: "chime", volume: 1.0)
        audio.playSound(name: "chime", volume: 1.0)
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 2)

        audio.pauseForBackgroundSync()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 0)
        audio.playSound(name: "chime", volume: 1.0) // ignored while backgrounded/muted
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 0)

        audio.resumeFromBackground()
        audio.playSound(name: "chime", volume: 0.5)
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 1)
        let afterResume = try audio.renderOfflineForTesting(frames: 512)
        XCTAssertEqual(afterResume[128], 0.4 * 0.5 * Self.offlineMixerGain, accuracy: 1e-4)

        // 2. Route-change / interruption recovery resets pool and reconnects all 12 voices cleanly.
        audio.playSound(name: "chime", volume: 0.5)
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 2)
        audio.simulateRecovery()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 0)

        audio.playSound(name: "chime", volume: 1.0)
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 1)
        let afterRecovery = try audio.renderOfflineForTesting(frames: 512)
        XCTAssertEqual(afterRecovery[128], 0.4 * 1.0 * Self.offlineMixerGain, accuracy: 1e-4)

        // 3. Engine stopping underneath resets stale pre-stop voices on restart and plays only the triggering sound.
        audio.playSound(name: "chime", volume: 1.0)
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 2)
        audio.stopEngineUnderneathForTesting()

        audio.playSound(name: "chime", volume: 0.25)
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 1, "restart must flush stale voices before scheduling trigger")
        let afterRestart = try audio.renderOfflineForTesting(frames: 512)
        XCTAssertEqual(afterRestart[128], 0.4 * 0.25 * Self.offlineMixerGain, accuracy: 1e-4)
    }

    func testHeadlessUnstartedAndNonFiniteInputsNeverTrapAndLeavePoolClean() throws {
        // 1. Simulated headless engine where AVAudioEngine.start() fails.
        let headless = CouchAudioEngine()
        headless.simulateEngineStartFailureForTesting = true
        headless.seedSampleCacheForTesting("beep", frames: 512, value: 0.5)
        headless.playSound(name: "beep", volume: 1.0, priority: 5)
        headless.drainQueueForTesting()
        XCTAssertFalse(headless.engineForTesting.isRunning)
        XCTAssertEqual(headless.activeSfxVoiceCountForTesting, 0, "failed engine start must not reserve a voice slot")
        headless.stopSound(name: "beep")
        headless.stopSound()
        headless.drainQueueForTesting()
        XCTAssertFalse(headless.engineForTesting.isRunning)
        XCTAssertEqual(headless.activeSfxVoiceCountForTesting, 0)

        // 2. Unstarted engine with stop / invalid / missing-sample calls stays unstarted and clean.
        let cold = CouchAudioEngine()
        cold.stopSound()
        cold.stopSound(name: "nope")
        cold.setSfxVolume(.nan)
        cold.setSfxVolume(.infinity)
        cold.playSound(name: "", volume: 1.0)
        cold.playSound(name: "   \n\t ", volume: 1.0)
        cold.playSound(name: "__missing_bundle_sample__", volume: 1.0)
        cold.drainQueueForTesting()
        XCTAssertFalse(cold.engineForTesting.isRunning)
        XCTAssertEqual(cold.activeSfxVoiceCountForTesting, 0)

        // 3. Running offline engine rejects NaN, +/-Infinity, <= 0.001 gain, empty names, and sfxVolume <= 0.001 without taking slots.
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        audio.seedSampleCacheForTesting("beep", frames: 512, value: 0.5)
        for badVol in [Double.nan, .infinity, -.infinity, 0.0, -1.0, 0.0005] {
            audio.playSound(name: "beep", volume: badVol, priority: 9)
        }
        audio.playSound(name: "", volume: 1.0)
        audio.playSound(name: "   ", volume: 1.0)
        audio.setSfxVolume(0)
        audio.playSound(name: "beep", volume: 1.0)
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 0)
        let silent = try audio.renderOfflineForTesting(frames: 512)
        XCTAssertEqual(peak(silent[...]), 0, accuracy: 1e-6)

        // 4. Bridge priority sanitizer clamps extremes without trapping.
        XCTAssertEqual(CouchAudioEngine.priorityFromBridge(.nan), 0)
        XCTAssertEqual(CouchAudioEngine.priorityFromBridge(.infinity), 0)
        XCTAssertEqual(CouchAudioEngine.priorityFromBridge(-.infinity), 0)
        XCTAssertEqual(CouchAudioEngine.priorityFromBridge(1e30), Int(Int32.max))
        XCTAssertEqual(CouchAudioEngine.priorityFromBridge(-1e30), Int(Int32.min))
        XCTAssertEqual(CouchAudioEngine.priorityFromBridge(.greatestFiniteMagnitude), Int(Int32.max))
        XCTAssertEqual(CouchAudioEngine.priorityFromBridge(-.greatestFiniteMagnitude), Int(Int32.min))
        XCTAssertEqual(CouchAudioEngine.priorityFromBridge(4.9), 4)
        XCTAssertEqual(CouchAudioEngine.priorityFromBridge(-4.9), -4)
    }

    func testPrioritiesJustOutsideInt32RangeTieAtBounds() {
        for bound in [Double(Int32.min), Double(Int32.max)] {
            let outside = bound + (bound < 0 ? -1 : 1)
            XCTAssertEqual(CouchAudioEngine.priorityFromBridge(outside), Int(bound))
            XCTAssertEqual(CouchAudioEngine.priorityFromBridge(bound), Int(bound))
        }
    }

    func testPlaySoundAndStopSoundJSBridgeAndShimParity() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        for name in ["a", "b", "c", "d", "e", "f", "g"] {
            audio.seedSampleCacheForTesting(name, frames: 4096, value: 0.1)
        }

        let ctx = try XCTUnwrap(JSContext())
        var exceptions: [String] = []
        ctx.exceptionHandler = { _, exc in exceptions.append(exc?.toString() ?? "?") }
        let canvas = CouchCanvasEngine()
        canvas.install(into: ctx)
        audio.install(into: ctx)
        let shim = try XCTUnwrap(CouchKitResources.loadBundledShim())
        ctx.evaluateScript(shim)
        XCTAssertEqual(exceptions, [])
        XCTAssertEqual(ctx.evaluateScript("typeof __CK_AUDIO_SAMPLE")?.toString(), "function")
        XCTAssertEqual(ctx.evaluateScript("typeof __CK_AUDIO_STOP_SOUND")?.toString(), "function")
        XCTAssertEqual(ctx.evaluateScript("typeof CouchKit.playSound")?.toString(), "function")
        XCTAssertEqual(ctx.evaluateScript("typeof CouchKit.stopSound")?.toString(), "function")

        withExtendedLifetime(canvas) {
            ctx.evaluateScript("""
                // Legacy 1-arg and 2-arg calls + new 3-arg options call
                CouchKit.playSound('a');
                CouchKit.playSound('b', 0.4);
                CouchKit.playSound('c', 0.7, { priority: 8.9 });
                CouchKit.playSound('d', undefined, { priority: -3.7 });
                // Direct legacy 2-arg and 3-arg native bridge calls
                __CK_AUDIO_SAMPLE('e', 0.6);
                __CK_AUDIO_SAMPLE('f', 0.5, 1e30);
                __CK_AUDIO_SAMPLE('g', 0.5, NaN);
                // Malformed calls that must not throw or consume extra slots
                CouchKit.playSound();
                CouchKit.playSound(null);
                CouchKit.playSound(42);
                CouchKit.playSound({});
                CouchKit.playSound('', 1.0, { priority: 5 });
                CouchKit.playSound('a', NaN);
                CouchKit.playSound('a', Infinity);
                CouchKit.playSound('a', -Infinity);
                CouchKit.playSound('a', 'not-a-number');
                CouchKit.playSound('a', 0);
                __CK_AUDIO_SAMPLE();
                __CK_AUDIO_SAMPLE(null, 'bad', {});
            """)
        }
        audio.drainQueueForTesting()
        XCTAssertEqual(exceptions, [])
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 7)

        let active = audio.sfxVoiceSnapshotsForTesting.filter(\.inUse)
        XCTAssertEqual(active.map(\.soundName), ["a", "b", "c", "d", "e", "f", "g"])
        XCTAssertEqual(active[0].gain, 1.0, accuracy: 1e-5)
        XCTAssertEqual(active[0].priority, 0)
        XCTAssertEqual(active[1].gain, 0.4, accuracy: 1e-5)
        XCTAssertEqual(active[1].priority, 0)
        XCTAssertEqual(active[2].gain, 0.7, accuracy: 1e-5)
        XCTAssertEqual(active[2].priority, 8)
        XCTAssertEqual(active[3].gain, 1.0, accuracy: 1e-5)
        XCTAssertEqual(active[3].priority, -3)
        XCTAssertEqual(active[4].gain, 0.6, accuracy: 1e-5)
        XCTAssertEqual(active[4].priority, 0)
        XCTAssertEqual(active[5].priority, Int(Int32.max))
        XCTAssertEqual(active[6].priority, 0)

        withExtendedLifetime(canvas) {
            ctx.evaluateScript("""
                // Malformed stopSound args must be safe no-ops (must NOT clear all active voices!)
                CouchKit.stopSound('unknown');
                CouchKit.stopSound('');
                CouchKit.stopSound(123);
                CouchKit.stopSound({});
                __CK_AUDIO_STOP_SOUND(123);
                __CK_AUDIO_STOP_SOUND({});
            """)
        }
        audio.drainQueueForTesting()
        XCTAssertEqual(exceptions, [])
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 7)

        withExtendedLifetime(canvas) {
            ctx.evaluateScript("CouchKit.stopSound('c'); CouchKit.stopSound('e');")
        }
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 5)
        XCTAssertEqual(audio.sfxVoiceSnapshotsForTesting.filter(\.inUse).compactMap(\.soundName), ["a", "b", "d", "f", "g"])

        withExtendedLifetime(canvas) {
            ctx.evaluateScript("CouchKit.stopSound();")
        }
        audio.drainQueueForTesting()
        XCTAssertEqual(exceptions, [])
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 0)
    }

    func testPlaySoundTwoArgSourceCompatAndNaturalCompletionReclaimsSlot() throws {
        let audio = CouchAudioEngine()
        try audio.enableOfflineRenderingForTesting()
        audio.seedSampleCacheForTesting("blip", frames: 256, value: 0.4)

        // Source compatibility: explicit two-parameter method reference and closure assignment must compile.
        let legacyPlay: (String, Double) -> Void = audio.playSound(name:volume:)
        legacyPlay("blip", 0.5)
        audio.drainQueueForTesting()
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 1)

        // Render past the 256-frame sample so AVAudioPlayerNode's real completion callback reclaims the voice.
        let rendered = try audio.renderOfflineForTesting(frames: 1024)
        XCTAssertEqual(rendered[64], 0.4 * 0.5 * Self.offlineMixerGain, accuracy: 1e-4)

        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline {
            audio.drainQueueForTesting()
            if audio.activeSfxVoiceCountForTesting == 0 { break }
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertEqual(audio.activeSfxVoiceCountForTesting, 0, "natural AVAudioPlayerNode completion should free the voice slot")
    }
}
