import XCTest
import JavaScriptCore
import AVFoundation
@testable import CouchKit

final class CouchAudioEngineTests: XCTestCase {
    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.01)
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

    func testRecoveryKeepsMusicTrackAndGain() {
        let audio = CouchAudioEngine()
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

    func testRecoveryWhileBackgroundedDoesNotCrash() {
        let audio = CouchAudioEngine()
        audio.playMusic(name: "lounge", volume: 0.3)
        audio.pauseForBackground()
        audio.simulateRecovery()
        audio.resumeFromBackground()
        XCTAssertEqual(audio.activeMusicTrack, "lounge")
    }

    func testConfigurationChangeNotificationIsObserved() {
        let audio = CouchAudioEngine()
        audio.playMusic(name: "lounge", volume: 0.3)
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: audio.engine)
        XCTAssertEqual(audio.activeMusicTrack, "lounge")
    }

    // MARK: - Sample and music eviction

    func testMusicTrackChangeEvictsPreviousTrackOnly() {
        let audio = CouchAudioEngine()
        ["trackA", "trackB", "shot"].forEach { audio.seedSampleCacheForTesting($0) }
        audio.playMusic(name: "trackA", volume: 0.3)
        XCTAssertEqual(audio.activeMusicTrack, "trackA")
        XCTAssertEqual(audio.residentSoundNames, ["shot", "trackA", "trackB"], "nothing evicted before a change")

        audio.playMusic(name: "trackB")
        XCTAssertEqual(audio.activeMusicTrack, "trackB")
        XCTAssertEqual(audio.residentSoundNames, ["shot", "trackB"], "previous track evicted, sfx untouched")
    }

    func testReplayingActiveTrackKeepsItResident() {
        let audio = CouchAudioEngine()
        audio.seedSampleCacheForTesting("trackA")
        audio.playMusic(name: "trackA")
        audio.playMusic(name: "trackA", volume: 0.2)
        XCTAssertEqual(audio.residentSoundNames, ["trackA"])
        XCTAssertEqual(audio.activeMusicTrack, "trackA")
    }

    func testBuiltInJazzFallbackIsEvictedWhenTrackChanges() {
        let audio = CouchAudioEngine()
        audio.playMusic(name: "__no_such_bundle_track__")
        XCTAssertEqual(audio.activeMusicTrack, "__no_such_bundle_track__")
        XCTAssertEqual(audio.residentSoundNames, ["__builtin_jazz__"])

        audio.seedSampleCacheForTesting("trackB")
        audio.playMusic(name: "trackB")
        XCTAssertEqual(audio.residentSoundNames, ["trackB"])
    }

    func testStopMusicEvictsActiveTrack() {
        let audio = CouchAudioEngine()
        ["trackA", "shot"].forEach { audio.seedSampleCacheForTesting($0) }
        audio.playMusic(name: "trackA")
        audio.stopMusic()
        XCTAssertNil(audio.activeMusicTrack)
        XCTAssertEqual(audio.residentSoundNames, ["shot"])
    }

    func testUnloadSoundsDropsNamedSamplesAndKeepsActiveMusic() {
        let audio = CouchAudioEngine()
        ["trackA", "shot", "door", "step"].forEach { audio.seedSampleCacheForTesting($0) }
        audio.playMusic(name: "trackA")

        XCTAssertEqual(audio.unloadSounds(["shot", "nope", "", "  door  "]), 2)
        XCTAssertEqual(audio.residentSoundNames, ["step", "trackA"])

        XCTAssertEqual(audio.unloadSounds(["trackA"]), 0, "the active music track is not unloadable")
        XCTAssertEqual(audio.residentSoundNames, ["step", "trackA"])
        XCTAssertEqual(audio.activeMusicTrack, "trackA")
    }

    func testUnloadAllSoundsKeepsOnlyActiveMusic() {
        let audio = CouchAudioEngine()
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
}
