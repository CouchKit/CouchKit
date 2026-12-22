#if os(macOS)
import Foundation
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import JavaScriptCore
import CouchKit
import CouchKitTypeScript

private func previewLog(_ message: String) {
    print("[couchkit-preview] \(message)")
    fflush(stdout)
}

private enum PreviewBootError: LocalizedError {
    case missingShim
    case unreadableScript(path: String, underlying: Error)
    case jsException(file: String, message: String)

    var errorDescription: String? {
        switch self {
        case .missingShim:
            return "Failed to load bundled couchkit-shim.js"
        case let .unreadableScript(path, underlying):
            return "Failed to read \(path): \(underlying.localizedDescription)"
        case let .jsException(file, message):
            return "\(file) threw during evaluation: \(message)"
        }
    }
}

final class PreviewHost {
    private(set) var jsCtx: JSContext
    private(set) var canvasEngine: CouchCanvasEngine
    let audioEngine = CouchAudioEngine()
    let remoteServer: CouchPadServer
    let startTime = CFAbsoluteTimeGetCurrent()
    let scriptPath: String
    var tickFn: JSValue?
    var virtualButtonsMask: Int = 0
    var virtualAxisX: Double = 0
    var virtualAxisY: Double = 0
    var heldKeys: Set<String> = []
    private var pendingSiriNavMask: Int = 0
    private var frameSiriNavMask: Int = 0
    private var siriNavFrameSeq: UInt64 = 0
    private var siriNavConsumedFrameSeq: UInt64 = 0
    private var metaVersion: Int = 1
    private var padLayout: CouchLocalPadLayout
    private var storage: [String: String] = [:]
    private var committedPadLayoutJSON: String?
    private var activeStaged: StagedContext?
    private let onStopMusic: (() -> Void)?
    let headless: Bool
    let simulateSiriRemote: Bool
    private(set) var menuExitsApp: Bool = false
    private(set) var targetFramesPerSecond: Int = 60
    private(set) var headlessNowMs: Double = 0.0
    var onFrameRateChange: ((Int) -> Void)?

    /// The rate preview runs at for a `setFrameRate` request (0 restores 60), or nil when the request is refused.
    static func effectiveFramesPerSecond(_ requested: Double) -> Int? {
        requested == 0 ? 60 : CouchFrameRate.resolve(requested, displayMaximum: 60)
    }

    var tickIntervalSeconds: Double {
        1.0 / Double(targetFramesPerSecond)
    }

    init(
        scriptPath: String,
        title: String,
        port: UInt16,
        maxSeats: Int,
        headless: Bool,
        simulateSiriRemote: Bool = false,
        onStopMusic: (() -> Void)? = nil
    ) throws {
        self.headless = headless
        self.simulateSiriRemote = simulateSiriRemote
        self.scriptPath = scriptPath
        self.onStopMusic = onStopMusic
        self.padLayout = CouchLocalPadLayout(
            remotes: [:],
            maxSeats: maxSeats,
            localId: simulateSiriRemote ? "Siri Remote" : "Mac Keyboard",
            localIsMicroGamepad: simulateSiriRemote,
            localStyle: simulateSiriRemote ? "siri" : "xbox"
        )
        self.remoteServer = CouchPadServer(config: CouchPadConfig(httpPort: port, pageTitle: title, maxSeats: maxSeats))
        remoteServer.setExtendedPadCount(simulateSiriRemote ? 0 : CouchLocalPadLayout.localPadCount)
        let staged = try Self.stage(scriptPath: scriptPath, initialStorage: storage)
        self.jsCtx = staged.ctx
        self.canvasEngine = staged.engine
        CouchJSBridge.routePadEvents(from: remoteServer) { [weak self] in self?.jsCtx }
        installHostHooks(into: staged)
        if !headless {
            remoteServer.start()
        }
        try evaluate(staged, strict: false)
        commit(staged, stopPreviousMusic: false)
    }

    /// Rebuilds the JS world from disk. Evaluates cleanly before stopping music or mutating live
    /// phone pad HTML/layout so a broken reload leaves the previous working game & pads untouched.
    @discardableResult
    func reload() -> Bool {
        do {
            let staged = try Self.stage(scriptPath: scriptPath, initialStorage: storage)
            installHostHooks(into: staged)
            try evaluate(staged, strict: true)
            commit(staged, stopPreviousMusic: true)
            previewLog("Reloaded \(URL(fileURLWithPath: scriptPath).lastPathComponent)")
            return true
        } catch {
            fputs("[couchkit-preview] Reload failed — keeping previous version running.\n  \(error.localizedDescription)\n", stderr)
            return false
        }
    }

    private enum StagedState {
        case staging
        case committed
        case superseded
    }

    private enum PendingPadUpdate {
        case customHTML(String)
        case layoutJSON(String)
    }

    private final class StagedContext {
        let ctx: JSContext
        let engine: CouchCanvasEngine
        let errors: BootErrorBox
        let scriptURL: URL
        let gameSrc: String
        var state: StagedState = .staging
        var stagedStorage: [String: String]
        var stagedTransport: CouchPadTransport = .lan
        var pendingPadUpdate: PendingPadUpdate?
        var hadPadModeChange = false
        var pendingActions: [() -> Void] = []

        init(
            ctx: JSContext,
            engine: CouchCanvasEngine,
            errors: BootErrorBox,
            scriptURL: URL,
            gameSrc: String,
            initialStorage: [String: String]
        ) {
            self.ctx = ctx
            self.engine = engine
            self.errors = errors
            self.scriptURL = scriptURL
            self.gameSrc = gameSrc
            self.stagedStorage = initialStorage
        }
    }

    private final class BootErrorBox {
        var isBooting = true
        var messages: [String] = []
    }

    private static func stage(scriptPath: String, initialStorage: [String: String]) throws -> StagedContext {
        let scriptURL = URL(fileURLWithPath: scriptPath)
        let rawSrc: String
        do {
            rawSrc = try String(contentsOf: scriptURL, encoding: .utf8)
        } catch {
            throw PreviewBootError.unreadableScript(path: scriptPath, underlying: error)
        }
        let gameSrc = try CouchTypeScriptStripper.validateAndStrip(source: rawSrc, url: scriptURL)
        let ctx = JSContext()!
        let errors = BootErrorBox()
        ctx.exceptionHandler = { [errors] _, exc in
            let base = exc?.toString() ?? "unknown"
            let line = exc?.objectForKeyedSubscript("line")?.toInt32() ?? 0
            let col = exc?.objectForKeyedSubscript("column")?.toInt32() ?? 0
            let message = line > 0 ? "\(base) (line \(line):\(col))" : base
            if errors.isBooting {
                errors.messages.append(message)
            } else {
                fputs("[couchkit-preview JS Exception] \(message)\n", stderr)
            }
        }
        return StagedContext(
            ctx: ctx,
            engine: CouchCanvasEngine(),
            errors: errors,
            scriptURL: scriptURL,
            gameSrc: gameSrc,
            initialStorage: initialStorage
        )
    }

    /// Strict evaluation throws on the first JS exception so a reload can be rejected;
    /// lenient evaluation (first launch) logs and continues so the window still opens.
    private func evaluate(_ staged: StagedContext, strict: Bool) throws {
        func check(_ file: String) throws {
            guard !staged.errors.messages.isEmpty else { return }
            if strict {
                throw PreviewBootError.jsException(file: file, message: staged.errors.messages[0])
            }
            for message in staged.errors.messages {
                fputs("[couchkit-preview JS Exception] \(file): \(message)\n", stderr)
            }
            staged.errors.messages.removeAll()
        }

        staged.engine.install(into: staged.ctx)
        guard let shimSrc = CouchKitResources.loadBundledShim() else {
            throw PreviewBootError.missingShim
        }
        staged.ctx.evaluateScript(shimSrc, withSourceURL: CouchKitResources.bundledShimURL)
        try check("couchkit-shim.js")

        let scriptDir = staged.scriptURL.deletingLastPathComponent()
        CouchJSBridge.installLoadText(into: staged.ctx) { name in
            let candidate = scriptDir.appendingPathComponent(name)
            return try? String(contentsOf: candidate, encoding: .utf8)
        }

        if let retainedLayout = committedPadLayoutJSON {
            staged.ctx.objectForKeyedSubscript("__CK_SEED_RETAINED_PHASES")?.call(withArguments: [retainedLayout])
        }
        staged.ctx.evaluateScript(staged.gameSrc, withSourceURL: staged.scriptURL)
        try check(staged.scriptURL.lastPathComponent)
    }

    private func commit(_ staged: StagedContext, stopPreviousMusic: Bool) {
        activeStaged?.state = .superseded
        if stopPreviousMusic {
            if let onStopMusic = onStopMusic {
                onStopMusic()
            } else if !headless {
                audioEngine.stopMusic()
                audioEngine.stopSound()
            }
        }
        storage = staged.stagedStorage
        applyTargetFrameRate(60)
        remoteServer.setTransport(staged.stagedTransport)
        if let padUpdate = staged.pendingPadUpdate {
            switch padUpdate {
            case let .customHTML(html):
                committedPadLayoutJSON = nil
                remoteServer.setCustomPadHTML(html)
            case let .layoutJSON(json):
                committedPadLayoutJSON = json
                remoteServer.setPadLayoutJSON(json)
            }
            staged.pendingPadUpdate = nil
        } else if !staged.hadPadModeChange, let retainedLayout = committedPadLayoutJSON {
            // If a reload omitted setPadLayout/setPadHTML, the server retains the prior layout page;
            // sync and re-validate it before flushing buffered inline sends so inline issues are preserved.
            staged.ctx.objectForKeyedSubscript("__CK_SYNC_RETAINED_LAYOUT")?.call(withArguments: [retainedLayout])
        }
        let actions = staged.pendingActions
        staged.pendingActions.removeAll()
        for action in actions {
            action()
        }
        staged.state = .committed
        staged.errors.isBooting = false
        activeStaged = staged
        jsCtx = staged.ctx
        canvasEngine = staged.engine
        tickFn = staged.ctx.objectForKeyedSubscript("__CK_TICK")
    }

    /// Host-side hooks bound to this PreviewHost; re-run per context. Never restarts `remoteServer`.
    /// Side effects during `.staging` are buffered and applied only when `commit` runs.
    private func installHostHooks(into staged: StagedContext) {
        let jsCtx = staged.ctx
        let performOrBuffer: (@escaping () -> Void) -> Void = { [weak staged] action in
            guard let staged = staged else { return }
            switch staged.state {
            case .staging:
                staged.pendingActions.append(action)
            case .committed:
                action()
            case .superseded:
                break
            }
        }

        CouchJSBridge.installNow(into: jsCtx) { [weak self] in
            guard let self = self else { return 0 }
            if self.headless {
                return self.headlessNowMs
            }
            return (CFAbsoluteTimeGetCurrent() - self.startTime) * 1000.0
        }
        CouchJSBridge.installLog(into: jsCtx) { msg in print("[JS] \(msg)") }
        CouchJSBridge.installStorage(
            into: jsCtx,
            get: { [weak self, weak staged] key in
                guard let self = self, let staged = staged else { return nil }
                switch staged.state {
                case .staging: return staged.stagedStorage[key]
                case .committed: return self.storage[key]
                case .superseded: return nil
                }
            },
            set: { [weak self, weak staged] key, val in
                guard let self = self, let staged = staged else { return }
                switch staged.state {
                case .staging: staged.stagedStorage[key] = val
                case .committed: self.storage[key] = val
                case .superseded: break
                }
            },
            remove: { [weak self, weak staged] key in
                guard let self = self, let staged = staged else { return }
                switch staged.state {
                case .staging: staged.stagedStorage.removeValue(forKey: key)
                case .committed: self.storage.removeValue(forKey: key)
                case .superseded: break
                }
            }
        )

        if !headless {
            let toneFn: @convention(block) (Double, Double, Int, Double, Double) -> Void = { [weak self] freq, durMs, wave, vol, endFreq in
                performOrBuffer { self?.audioEngine.playTone(freq: freq, durationMs: durMs, wave: wave, volume: vol, endFreq: endFreq) }
            }
            let noiseFn: @convention(block) (Double, Double, Double) -> Void = { [weak self] durMs, vol, cutoffHz in
                performOrBuffer { self?.audioEngine.playNoise(durationMs: durMs, volume: vol, cutoffHz: cutoffHz) }
            }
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
                performOrBuffer { self?.audioEngine.playSound(name: name, volume: vol, priority: pri) }
            }
            let stopSoundFn: @convention(block) (JSValue?) -> Void = { [weak self] nameVal in
                guard let nameVal, !nameVal.isUndefined, !nameVal.isNull else {
                    performOrBuffer { self?.audioEngine.stopSound(name: nil) }
                    return
                }
                guard nameVal.isString, let name = nameVal.toString() else { return }
                performOrBuffer { self?.audioEngine.stopSound(name: name) }
            }
            let sfxVolFn: @convention(block) (Double) -> Void = { [weak self] vol in
                performOrBuffer { self?.audioEngine.setSfxVolume(vol) }
            }
            let musicPlayFn: @convention(block) (String, Double) -> Void = { [weak self] name, vol in
                performOrBuffer { self?.audioEngine.playMusic(name: name, volume: vol >= 0 ? vol : nil) }
            }
            let musicVolFn: @convention(block) (Double) -> Void = { [weak self] vol in
                performOrBuffer { self?.audioEngine.setMusicVolume(vol) }
            }
            let musicStopFn: @convention(block) () -> Void = { [weak self] in
                performOrBuffer { self?.audioEngine.stopMusic() }
            }
            let unloadFn: @convention(block) (JSValue) -> Void = { [weak self] names in
                guard names.isArray, let list = names.toArray() else { return }
                let strList = list.compactMap { $0 as? String }
                performOrBuffer { self?.audioEngine.unloadSounds(strList) }
            }
            let unloadAllFn: @convention(block) () -> Void = { [weak self] in
                performOrBuffer { self?.audioEngine.unloadAllSounds() }
            }
            let duckFn: @convention(block) (Double, Double) -> Void = { [weak self] factor, durMs in
                performOrBuffer { self?.audioEngine.duckMusic(factor: factor, durationMs: durMs) }
            }
            let voiceToneFn: @convention(block) (Double, Double, Double, Double, Double, Double, Double, Double, Double, Double) -> Void = {
                [weak self] freq, durMs, wave, vol, endFreq, at, attackMs, releaseMs, decay, bus in
                let w = CouchAudioEngine.waveFromBridge(wave)
                let opts = CouchAudioEngine.VoiceOptions.fromBridge(at: at, attackMs: attackMs, releaseMs: releaseMs, decay: decay, bus: bus)
                performOrBuffer { self?.audioEngine.playVoiceTone(freq: freq, durationMs: durMs, wave: w, volume: vol, endFreq: endFreq, options: opts) }
            }
            let voiceNoiseFn: @convention(block) (Double, Double, Double, Double, Double, Double) -> Void = {
                [weak self] durMs, vol, cutoffHz, at, attackMs, bus in
                let opts = CouchAudioEngine.VoiceOptions.fromBridge(at: at, attackMs: attackMs, releaseMs: -1, decay: 0, bus: bus)
                performOrBuffer { self?.audioEngine.playVoiceNoise(durationMs: durMs, volume: vol, cutoffHz: cutoffHz, options: opts) }
            }
            let timeFn: @convention(block) () -> Double = { [weak self, weak staged] in
                guard let self = self, let staged = staged, staged.state == .committed else { return -1 }
                return self.audioEngine.audioTime
            }
            let epochFn: @convention(block) () -> Double = { [weak self, weak staged] in
                guard let self = self, let staged = staged, staged.state != .superseded else { return 0 }
                return Double(self.audioEngine.audioEpoch)
            }
            let cancelVoicesFn: @convention(block) (JSValue?) -> Void = { [weak self] bus in
                let name = bus.flatMap { $0.isString ? $0.toString() : nil }
                let target: CouchAudioEngine.VoiceBus? = name == "music" ? .music : name == "sfx" ? .sfx : nil
                performOrBuffer { self?.audioEngine.cancelVoices(bus: target) }
            }
            let foleyFn: @convention(block) (String) -> Void = { [weak self] name in
                performOrBuffer { self?.audioEngine.playFoley(name) }
            }
            jsCtx.setObject(toneFn, forKeyedSubscript: "__CK_AUDIO_TONE" as NSString)
            jsCtx.setObject(noiseFn, forKeyedSubscript: "__CK_AUDIO_NOISE" as NSString)
            jsCtx.setObject(voiceToneFn, forKeyedSubscript: "__CK_AUDIO_VOICE_TONE" as NSString)
            jsCtx.setObject(voiceNoiseFn, forKeyedSubscript: "__CK_AUDIO_VOICE_NOISE" as NSString)
            jsCtx.setObject(timeFn, forKeyedSubscript: "__CK_AUDIO_TIME" as NSString)
            jsCtx.setObject(epochFn, forKeyedSubscript: "__CK_AUDIO_EPOCH" as NSString)
            jsCtx.setObject(cancelVoicesFn, forKeyedSubscript: "__CK_AUDIO_CANCEL_VOICES" as NSString)
            jsCtx.setObject(sampleFn, forKeyedSubscript: "__CK_AUDIO_SAMPLE" as NSString)
            jsCtx.setObject(stopSoundFn, forKeyedSubscript: "__CK_AUDIO_STOP_SOUND" as NSString)
            jsCtx.setObject(sfxVolFn, forKeyedSubscript: "__CK_AUDIO_SFX_VOL" as NSString)
            jsCtx.setObject(musicPlayFn, forKeyedSubscript: "__CK_AUDIO_MUSIC_PLAY" as NSString)
            jsCtx.setObject(musicVolFn, forKeyedSubscript: "__CK_AUDIO_MUSIC_VOL" as NSString)
            jsCtx.setObject(musicStopFn, forKeyedSubscript: "__CK_AUDIO_MUSIC_STOP" as NSString)
            jsCtx.setObject(unloadFn, forKeyedSubscript: "__CK_AUDIO_UNLOAD" as NSString)
            jsCtx.setObject(unloadAllFn, forKeyedSubscript: "__CK_AUDIO_UNLOAD_ALL" as NSString)
            jsCtx.setObject(duckFn, forKeyedSubscript: "__CK_DUCK_MUSIC" as NSString)
            jsCtx.setObject(foleyFn, forKeyedSubscript: "__CK_PLAY_FOLEY" as NSString)
        } else {
            let noop0: @convention(block) () -> Void = {}
            let noop1D: @convention(block) (Double) -> Void = { _ in }
            let noop1S: @convention(block) (String) -> Void = { _ in }
            let noop1V: @convention(block) (JSValue) -> Void = { _ in }
            let noop1OptV: @convention(block) (JSValue?) -> Void = { _ in }
            let noopTone: @convention(block) (Double, Double, Int, Double, Double) -> Void = { _, _, _, _, _ in }
            let noopNoise: @convention(block) (Double, Double, Double) -> Void = { _, _, _ in }
            let noopVoiceTone: @convention(block) (Double, Double, Double, Double, Double, Double, Double, Double, Double, Double) -> Void = { _, _, _, _, _, _, _, _, _, _ in }
            let noopVoiceNoise: @convention(block) (Double, Double, Double, Double, Double, Double) -> Void = { _, _, _, _, _, _ in }
            let noopTime: @convention(block) () -> Double = { -1 }
            let noopEpoch: @convention(block) () -> Double = { 0 }
            let noopSample: @convention(block) (JSValue?, JSValue?, JSValue?) -> Void = { _, _, _ in }
            let noopMusic: @convention(block) (String, Double) -> Void = { _, _ in }
            let noopDuck: @convention(block) (Double, Double) -> Void = { _, _ in }
            jsCtx.setObject(noopTone, forKeyedSubscript: "__CK_AUDIO_TONE" as NSString)
            jsCtx.setObject(noopNoise, forKeyedSubscript: "__CK_AUDIO_NOISE" as NSString)
            jsCtx.setObject(noopVoiceTone, forKeyedSubscript: "__CK_AUDIO_VOICE_TONE" as NSString)
            jsCtx.setObject(noopVoiceNoise, forKeyedSubscript: "__CK_AUDIO_VOICE_NOISE" as NSString)
            jsCtx.setObject(noopTime, forKeyedSubscript: "__CK_AUDIO_TIME" as NSString)
            jsCtx.setObject(noopEpoch, forKeyedSubscript: "__CK_AUDIO_EPOCH" as NSString)
            jsCtx.setObject(noop1OptV, forKeyedSubscript: "__CK_AUDIO_CANCEL_VOICES" as NSString)
            jsCtx.setObject(noopSample, forKeyedSubscript: "__CK_AUDIO_SAMPLE" as NSString)
            jsCtx.setObject(noop1OptV, forKeyedSubscript: "__CK_AUDIO_STOP_SOUND" as NSString)
            jsCtx.setObject(noop1D, forKeyedSubscript: "__CK_AUDIO_SFX_VOL" as NSString)
            jsCtx.setObject(noopMusic, forKeyedSubscript: "__CK_AUDIO_MUSIC_PLAY" as NSString)
            jsCtx.setObject(noop1D, forKeyedSubscript: "__CK_AUDIO_MUSIC_VOL" as NSString)
            jsCtx.setObject(noop0, forKeyedSubscript: "__CK_AUDIO_MUSIC_STOP" as NSString)
            jsCtx.setObject(noop1V, forKeyedSubscript: "__CK_AUDIO_UNLOAD" as NSString)
            jsCtx.setObject(noop0, forKeyedSubscript: "__CK_AUDIO_UNLOAD_ALL" as NSString)
            jsCtx.setObject(noopDuck, forKeyedSubscript: "__CK_DUCK_MUSIC" as NSString)
            jsCtx.setObject(noop1S, forKeyedSubscript: "__CK_PLAY_FOLEY" as NSString)
        }

        let pollPadsFn: @convention(block) (JSValue) -> Int = { [weak self, weak jsCtx] arrVal in
            guard let self = self,
                  let ctxRef = jsCtx?.jsGlobalContextRef,
                  JSValueGetTypedArrayType(ctxRef, arrVal.jsValueRef, nil) == kJSTypedArrayTypeFloat64Array,
                  let objRef = JSValueToObject(ctxRef, arrVal.jsValueRef, nil) else { return 0 }
            let byteOff = JSObjectGetTypedArrayByteOffset(ctxRef, objRef, nil)
            let byteLen = JSObjectGetTypedArrayByteLength(ctxRef, objRef, nil)
            let padCount = self.remoteServer.maxSeats
            guard byteLen >= padCount * 23 * MemoryLayout<Double>.stride,
                  let rawPtr = JSObjectGetTypedArrayBytesPtr(ctxRef, objRef, nil) else { return 0 }
            let dst = rawPtr.advanced(by: byteOff).assumingMemoryBound(to: Double.self)
            dst.initialize(repeating: 0.0, count: padCount * 23)

            // Position 0 is the local keyboard (or phones first when simulating Siri Remote, matching tvOS).
            let remotes = self.remoteServer.activePads(frame: self.siriNavFrameSeq)
            let layout = CouchLocalPadLayout(
                remotes: remotes,
                maxSeats: padCount,
                localId: self.simulateSiriRemote ? "Siri Remote" : "Mac Keyboard",
                localIsMicroGamepad: self.simulateSiriRemote,
                localStyle: self.simulateSiriRemote ? "siri" : "xbox"
            )
            if layout != self.padLayout {
                self.padLayout = layout
                self.metaVersion += 1
            }
            for (pos, entry) in layout.entries.enumerated() {
                let base = dst + pos * 23
                base[0] = 1.0
                base[1] = Double(entry.index)
                if let slot = entry.remoteSlot, let r = remotes[slot] {
                    base[2] = r.mx
                    base[3] = r.my
                    base[4] = r.rx
                    base[5] = r.ry
                    for i in 0..<17 {
                        base[6 + i] = (r.buttonsMask & (1 << i)) != 0 ? 1.0 : 0.0
                    }
                } else {
                    base[2] = self.virtualAxisX
                    base[3] = self.virtualAxisY
                    var mask = self.virtualButtonsMask
                    if self.simulateSiriRemote {
                        if self.siriNavFrameSeq > 0 {
                            if self.siriNavConsumedFrameSeq != self.siriNavFrameSeq {
                                self.frameSiriNavMask = self.pendingSiriNavMask
                                self.pendingSiriNavMask = 0
                                self.siriNavConsumedFrameSeq = self.siriNavFrameSeq
                            }
                            mask |= self.frameSiriNavMask
                        } else if self.pendingSiriNavMask != 0 {
                            mask |= self.pendingSiriNavMask
                            self.pendingSiriNavMask = 0
                        }
                    }
                    for i in 0..<17 {
                        base[6 + i] = (mask & (1 << i)) != 0 ? 1.0 : 0.0
                    }
                }
            }
            return self.metaVersion
        }
        jsCtx.setObject(pollPadsFn, forKeyedSubscript: "__CK_POLL_PADS" as NSString)

        let padCount = remoteServer.maxSeats
        let getPadMetaFn: @convention(block) () -> [[String: Any]] = { [weak self] in
            guard let self = self else { return [] }
            return self.padLayout.entries.map { entry in
                let family: CouchControllerFamily
                if entry.remoteSlot != nil {
                    family = .generic
                } else if entry.isMicroGamepad {
                    family = .siriRemote
                } else {
                    family = CouchControllerFamily.classify(
                        id: entry.id,
                        isMicroGamepad: entry.isMicroGamepad,
                        isRemote: false
                    )
                }
                return [
                    "id": entry.id,
                    "mapping": "standard",
                    "remote": entry.remoteSlot != nil,
                    "isMicroGamepad": entry.isMicroGamepad,
                    "style": entry.style,
                    "family": family.rawValue,
                ]
            }
        }
        jsCtx.setObject(getPadMetaFn, forKeyedSubscript: "__CK_GET_PAD_META" as NSString)
        let setMenuExitsFn: @convention(block) (Bool) -> Void = { [weak self] exits in
            performOrBuffer { self?.menuExitsApp = exits }
        }
        jsCtx.setObject(setMenuExitsFn, forKeyedSubscript: "__CK_SET_MENU_EXITS" as NSString)
        let setFrameRateFn: @convention(block) (Double) -> Int = { [weak self] requested in
            guard let effective = Self.effectiveFramesPerSecond(requested) else { return 0 }
            performOrBuffer { self?.applyTargetFrameRate(effective) }
            return effective
        }
        jsCtx.setObject(setFrameRateFn, forKeyedSubscript: "__CK_SET_FRAME_RATE" as NSString)
        let padStatsFn: @convention(block) () -> [[String: Double]] = { [weak self] in
            self?.remoteServer.seatStats().map(\.jsValue) ?? []
        }
        jsCtx.setObject(padStatsFn, forKeyedSubscript: "__CK_PAD_STATS" as NSString)
        CouchJSBridge.installMaxPads(into: jsCtx, count: padCount)
        CouchJSBridge.installPadURL(into: jsCtx) { [weak self, weak staged] in
            guard let self, let staged else { return "" }
            switch staged.state {
            case .staging: return self.remoteServer.joinURL(for: staged.stagedTransport)
            case .committed: return self.remoteServer.joinURL()
            case .superseded: return ""
            }
        }

        let hapticFn: @convention(block) (Int, Int) -> Void = { [weak self] ms, slot in
            performOrBuffer {
                guard let self = self else { return }
                if slot < 0 {
                    self.remoteServer.sendHaptic(ms: ms, slot: nil)
                } else if slot < self.remoteServer.maxSeats {
                    self.remoteServer.sendHaptic(ms: ms, slot: slot)
                }
            }
        }
        let patternFn: @convention(block) (String, Int) -> Void = { [weak self] kind, slot in
            performOrBuffer {
                guard let self = self else { return }
                let ms = kind == "heavy" || kind == "impact" ? 28 : (kind == "error" ? 22 : 16)
                if slot < 0 {
                    self.remoteServer.sendHaptic(ms: ms, slot: nil)
                } else if slot < self.remoteServer.maxSeats {
                    self.remoteServer.sendHaptic(ms: ms, slot: slot)
                }
            }
        }
        jsCtx.setObject(hapticFn, forKeyedSubscript: "__CK_REMOTE_HAPTIC" as NSString)
        jsCtx.setObject(patternFn, forKeyedSubscript: "__CK_HAPTIC_PATTERN" as NSString)

        let padSetHtmlFn: @convention(block) (String) -> Void = { [weak self, weak staged] html in
            guard let self = self, let staged = staged else { return }
            switch staged.state {
            case .staging:
                staged.hadPadModeChange = true
                staged.pendingPadUpdate = .customHTML(html)
            case .committed:
                self.committedPadLayoutJSON = nil
                self.remoteServer.setCustomPadHTML(html)
            case .superseded:
                break
            }
        }
        let padSetLayoutFn: @convention(block) (String) -> Void = { [weak self, weak staged] json in
            guard let self = self, let staged = staged else { return }
            switch staged.state {
            case .staging:
                staged.hadPadModeChange = true
                staged.pendingPadUpdate = .layoutJSON(json)
            case .committed:
                self.committedPadLayoutJSON = json
                self.remoteServer.setPadLayoutJSON(json)
            case .superseded:
                break
            }
        }
        jsCtx.setObject(padSetHtmlFn, forKeyedSubscript: "__CK_PAD_SET_HTML" as NSString)
        jsCtx.setObject(padSetLayoutFn, forKeyedSubscript: "__CK_PAD_SET_LAYOUT" as NSString)

        let getTransport: () -> CouchPadTransport = { [weak self, weak staged] in
            guard let self = self, let staged = staged else { return .lan }
            switch staged.state {
            case .staging: return staged.stagedTransport
            case .committed: return self.remoteServer.transport
            case .superseded: return .lan
            }
        }
        let getProvidesSecure: () -> Bool = { [weak self, weak staged] in
            guard let self = self, let staged = staged else { return false }
            switch staged.state {
            case .staging:
                return staged.stagedTransport.providesSecureContext && self.remoteServer.hasActiveSecureBackend
            case .committed:
                return self.remoteServer.providesActiveSecureContext
            case .superseded:
                return false
            }
        }
        CouchJSBridge.installTransportConfig(
            into: jsCtx,
            get: getTransport,
            set: { [weak self, weak staged] transport in
                guard let self = self, let staged = staged else { return }
                switch staged.state {
                case .staging:
                    staged.stagedTransport = transport
                case .committed:
                    self.remoteServer.setTransport(transport)
                case .superseded:
                    break
                }
            },
            providesSecureContext: getProvidesSecure
        )
        CouchJSBridge.installLayoutValidator(
            into: jsCtx,
            transport: getTransport,
            providesSecureContext: getProvidesSecure
        )

        let padSendFn: @convention(block) (Int, String) -> Void = { [weak self] slot, json in
            performOrBuffer { self?.remoteServer.sendCustom(slot: slot, jsonPayload: json) }
        }
        let padSendToFn: @convention(block) (Int, String, Int) -> Bool = { [weak self, weak staged] slot, json, occupant in
            guard let self = self, let staged = staged else { return false }
            switch staged.state {
            case .staging:
                guard occupant > 0, self.remoteServer.occupant(ofSlot: slot) == occupant else { return false }
                staged.pendingActions.append { [weak self] in
                    _ = self?.remoteServer.sendCustom(slot: slot, jsonPayload: json, occupant: occupant)
                }
                return true
            case .committed:
                return self.remoteServer.sendCustom(slot: slot, jsonPayload: json, occupant: occupant)
            case .superseded:
                return false
            }
        }
        let padOccupantFn: @convention(block) (Int) -> Int = { [weak self] slot in
            self?.remoteServer.occupant(ofSlot: slot) ?? 0
        }
        jsCtx.setObject(padSendFn, forKeyedSubscript: "__CK_PAD_SEND" as NSString)
        jsCtx.setObject(padSendToFn, forKeyedSubscript: "__CK_PAD_SEND_TO" as NSString)
        jsCtx.setObject(padOccupantFn, forKeyedSubscript: "__CK_PAD_OCCUPANT" as NSString)
    }

    private func applyTargetFrameRate(_ effective: Int) {
        let changed = targetFramesPerSecond != effective
        targetFramesPerSecond = effective
        if changed {
            onFrameRateChange?(effective)
        }
    }

    func tick(nowMs: Double) -> CGImage? {
        if headless {
            headlessNowMs = nowMs
        }
        siriNavFrameSeq &+= 1
        if siriNavFrameSeq == 0 { siriNavFrameSeq = 1 }
        tickFn?.call(withArguments: [nowMs])
        return canvasEngine.presentMainImage()
    }

    func updateVirtualPadFromKeys() {
        var x = 0.0
        var y = 0.0
        var mask = 0
        if heldKeys.contains("ArrowLeft") || heldKeys.contains("KeyA") {
            x -= 1
            if !simulateSiriRemote { mask |= (1 << 14) }
        }
        if heldKeys.contains("ArrowRight") || heldKeys.contains("KeyD") {
            x += 1
            if !simulateSiriRemote { mask |= (1 << 15) }
        }
        if heldKeys.contains("ArrowUp") || heldKeys.contains("KeyW") {
            y -= 1
            if !simulateSiriRemote { mask |= (1 << 12) }
        }
        if heldKeys.contains("ArrowDown") || heldKeys.contains("KeyS") {
            y += 1
            if !simulateSiriRemote { mask |= (1 << 13) }
        }
        if heldKeys.contains("Space") || heldKeys.contains("Enter") || heldKeys.contains("KeyZ") { mask |= (1 << 0) } // A / Select
        if !simulateSiriRemote && (heldKeys.contains("KeyX") || heldKeys.contains("Backspace")) { mask |= (1 << 1) } // B
        if heldKeys.contains("KeyC") || heldKeys.contains("ShiftLeft") { mask |= (1 << 2) } // X / Play-Pause
        if !simulateSiriRemote && heldKeys.contains("KeyV") { mask |= (1 << 3) } // Y
        if heldKeys.contains("KeyP") || heldKeys.contains("Escape") { mask |= (1 << 9) } // Menu / Pause-Start
        virtualAxisX = x
        virtualAxisY = y
        virtualButtonsMask = mask
    }

    func dispatchKey(type: String, key: String, code: String) {
        if type == "keydown" {
            let wasHeld = heldKeys.contains(code)
            heldKeys.insert(code)
            if simulateSiriRemote && !wasHeld {
                switch code {
                case "ArrowUp", "KeyW": pendingSiriNavMask |= (1 << 12)
                case "ArrowDown", "KeyS": pendingSiriNavMask |= (1 << 13)
                case "ArrowLeft", "KeyA": pendingSiriNavMask |= (1 << 14)
                case "ArrowRight", "KeyD": pendingSiriNavMask |= (1 << 15)
                default: break
                }
            }
        } else if type == "keyup" {
            heldKeys.remove(code)
        }
        updateVirtualPadFromKeys()
        jsCtx.objectForKeyedSubscript("__CK_DISPATCH")?.call(withArguments: [
            type,
            ["type": type, "key": key, "code": code]
        ])
    }
}

private func writePNG(_ image: CGImage, to path: String) throws {
    let url = URL(fileURLWithPath: path)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "CouchKitPreview", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create PNG destination at \(path)"])
    }
    CGImageDestinationAddImage(dest, image, nil)
    if !CGImageDestinationFinalize(dest) {
        throw NSError(domain: "CouchKitPreview", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize PNG at \(path)"])
    }
}

private final class CanvasNSView: NSView {
    var host: PreviewHost?
    override var acceptsFirstResponder: Bool { true }

    private static func mapKey(_ ev: NSEvent) -> (key: String, code: String) {
        switch ev.keyCode {
        case 123: return ("ArrowLeft", "ArrowLeft")
        case 124: return ("ArrowRight", "ArrowRight")
        case 125: return ("ArrowDown", "ArrowDown")
        case 126: return ("ArrowUp", "ArrowUp")
        case 36: return ("Enter", "Enter")
        case 48: return ("Tab", "Tab")
        case 49: return (" ", "Space")
        case 51: return ("Backspace", "Backspace")
        case 53: return ("Escape", "Escape")
        default:
            let ch = ev.charactersIgnoringModifiers ?? ""
            let lower = ch.lowercased()
            if lower.count == 1, let c = lower.first {
                if c >= "a" && c <= "z" { return (lower, "Key\(lower.uppercased())") }
                if c >= "0" && c <= "9" { return (lower, "Digit\(lower)") }
            }
            return (ch, ch)
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) {
            super.keyDown(with: event)
            return
        }
        let mapped = Self.mapKey(event)
        host?.dispatchKey(type: "keydown", key: mapped.key, code: mapped.code)
    }

    override func keyUp(with event: NSEvent) {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command) {
            super.keyUp(with: event)
            return
        }
        let mapped = Self.mapKey(event)
        host?.dispatchKey(type: "keyup", key: mapped.key, code: mapped.code)
    }
}

/// Watches a single file for edits, including editors that save atomically by writing a temp
/// file and renaming it over the original (Vim, VS Code, Xcode). A vnode source gives low-latency
/// events; an mtime poll re-arms the source whenever the inode changes so the watch is never lost.
final class ScriptWatcher: @unchecked Sendable {
    private struct Signature: Equatable {
        let inode: UInt64
        let size: Int64
        let mtimeSec: Int
        let mtimeNsec: Int
    }

    private let path: String
    private let debounce: DispatchTimeInterval
    private let pollInterval: DispatchTimeInterval
    private let onChange: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var watchedInode: UInt64?
    private var pollTimer: DispatchSourceTimer?
    private var pendingReload: DispatchWorkItem?
    private var lastSignature: Signature?

    init(
        path: String,
        debounce: DispatchTimeInterval = .milliseconds(150),
        pollInterval: DispatchTimeInterval = .milliseconds(400),
        onChange: @escaping () -> Void
    ) {
        self.path = path
        self.debounce = debounce
        self.pollInterval = pollInterval
        self.onChange = onChange
    }

    deinit { stop() }

    func start() {
        lastSignature = currentSignature()
        armSource()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + pollInterval, repeating: pollInterval, leeway: .milliseconds(50))
        timer.setEventHandler { [weak self] in self?.poll() }
        timer.resume()
        pollTimer = timer
    }

    func stop() {
        pendingReload?.cancel()
        pendingReload = nil
        pollTimer?.cancel()
        pollTimer = nil
        disarmSource()
    }

    private func currentSignature() -> Signature? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        return Signature(
            inode: UInt64(st.st_ino),
            size: Int64(st.st_size),
            mtimeSec: Int(st.st_mtimespec.tv_sec),
            mtimeNsec: Int(st.st_mtimespec.tv_nsec)
        )
    }

    private func armSource() {
        disarmSource()
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .rename, .delete],
            queue: .main
        )
        src.setEventHandler { [weak self, weak src] in
            guard let self = self, let src = src else { return }
            let events = src.data
            if events.contains(.rename) || events.contains(.delete) {
                self.disarmSource()
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50)) { [weak self] in
                    self?.armSource()
                }
            }
            self.scheduleReload()
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
        watchedInode = currentSignature()?.inode
    }

    private func disarmSource() {
        source?.cancel()
        source = nil
        watchedInode = nil
    }

    private func poll() {
        let sig = currentSignature()
        if let sig = sig, source == nil || watchedInode != sig.inode {
            armSource()
        }
        if sig != lastSignature, sig != nil {
            scheduleReload()
        }
    }

    private func scheduleReload() {
        pendingReload?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.pendingReload = nil
            guard let sig = self.currentSignature() else { return }
            self.lastSignature = sig
            self.onChange()
        }
        pendingReload = work
        DispatchQueue.main.asyncAfter(deadline: .now() + debounce, execute: work)
    }
}

private final class PreviewAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var onCleanup: (() -> Void)?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func windowWillClose(_ notification: Notification) {
        onCleanup?()
        NSApplication.shared.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        onCleanup?()
    }
}

@MainActor
private final class PreviewTickTarget: NSObject {
    private let host: PreviewHost
    private weak var view: CanvasNSView?

    init(host: PreviewHost, view: CanvasNSView) {
        self.host = host
        self.view = view
    }

    @objc func onTick(_ timer: Timer) {
        let nowMs = (CFAbsoluteTimeGetCurrent() - host.startTime) * 1000.0
        if let img = host.tick(nowMs: nowMs) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            view?.layer?.contents = img
            CATransaction.commit()
        }
    }
}

@MainActor
private func installMainMenu(appTitle: String) {
    let mainMenu = NSMenu()

    let appMenuItem = NSMenuItem()
    mainMenu.addItem(appMenuItem)
    let appMenu = NSMenu()
    appMenu.addItem(withTitle: "Hide \(appTitle)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
    hideOthers.keyEquivalentModifierMask = [.command, .option]
    appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
    appMenu.addItem(.separator())
    appMenu.addItem(withTitle: "Quit \(appTitle)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    appMenuItem.submenu = appMenu

    let windowMenuItem = NSMenuItem()
    mainMenu.addItem(windowMenuItem)
    let windowMenu = NSMenu(title: "Window")
    windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    windowMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    windowMenuItem.submenu = windowMenu

    NSApplication.shared.mainMenu = mainMenu
    NSApplication.shared.windowsMenu = windowMenu
}

struct PreviewCLIOptions: Equatable {
    var scriptPath: String
    var headless: Bool = false
    var watch: Bool = false
    var simulateSiriRemote: Bool = false
    var frames: Int = 60
    var outPath: String? = nil
    var port: UInt16 = 7742
    var title: String = "CouchKit Preview"
    var maxSeats: Int = CouchPadConfig.defaultMaxSeats
}

enum PreviewCLIParseResult: Equatable {
    case run(PreviewCLIOptions)
    case help
    case error(String)
}

enum PreviewCLI {
    static let usageText = """
    Usage:
      couchkit-preview <path-to-game.ts|game.js> [options]

    Options:
      --watch               Hot-reload when the script changes on disk (ignored with --headless)
      --siri                Simulate Apple TV Siri Remote (isMicroGamepad: true, style: 'siri')
      --port <port>         Phone pad server HTTP port (default: 7742)
      --title <name>        Window and phone pad page title (default: CouchKit Preview)
      --max-seats <N>       Maximum phone/gamepad seats, 1-16 (default: 4)
      --headless            Render without opening a window or starting the pad server
      --frames <N>          Frames to render in --headless mode (default: 60)
      --out <path>          Write final --headless frame as PNG
      -h, --help            Show this help message
    """

    static func parse(_ args: [String]) -> PreviewCLIParseResult {
        var scriptPath: String? = nil
        var headless = false
        var watch = false
        var simulateSiriRemote = false
        var frames = 60
        var outPath: String? = nil
        var port: UInt16 = 7742
        var title = "CouchKit Preview"
        var maxSeats = CouchPadConfig.defaultMaxSeats

        var i = 0
        while i < args.count {
            let raw = args[i]
            let eqIdx = raw.hasPrefix("--") ? raw.firstIndex(of: "=") : nil
            let flag = eqIdx.map { String(raw[..<$0]) } ?? raw
            let inlineVal = eqIdx.map { String(raw[raw.index(after: $0)...]) }

            func nextValue(for name: String) -> String? {
                if let v = inlineVal {
                    return v.isEmpty ? nil : v
                }
                guard i + 1 < args.count else { return nil }
                i += 1
                return args[i]
            }

            switch flag {
            case "-h", "--help":
                return .help
            case "--headless":
                if inlineVal != nil { return .error("couchkit-preview: option '\(flag)' does not take a value") }
                headless = true
            case "--watch":
                if inlineVal != nil { return .error("couchkit-preview: option '\(flag)' does not take a value") }
                watch = true
            case "--siri":
                if inlineVal != nil { return .error("couchkit-preview: option '\(flag)' does not take a value") }
                simulateSiriRemote = true
            case "--frames":
                guard let s = nextValue(for: flag) else {
                    return .error("couchkit-preview: missing value for \(flag)")
                }
                guard let f = Int(s) else {
                    return .error("couchkit-preview: invalid integer for \(flag): \(s)")
                }
                frames = max(1, f)
            case "--out":
                guard let s = nextValue(for: flag) else {
                    return .error("couchkit-preview: missing value for \(flag)")
                }
                outPath = s
            case "--port":
                guard let s = nextValue(for: flag) else {
                    return .error("couchkit-preview: missing value for \(flag)")
                }
                guard let p = UInt16(s) else {
                    return .error("couchkit-preview: invalid port for \(flag): \(s)")
                }
                port = p
            case "--max-seats":
                guard let s = nextValue(for: flag) else {
                    return .error("couchkit-preview: missing value for \(flag)")
                }
                guard let n = Int(s) else {
                    return .error("couchkit-preview: invalid integer for \(flag): \(s)")
                }
                maxSeats = CouchPadConfig.clampSeats(n)
            case "--title":
                guard let s = nextValue(for: flag) else {
                    return .error("couchkit-preview: missing value for \(flag)")
                }
                title = s
            default:
                if flag.hasPrefix("-") {
                    return .error("couchkit-preview: unknown option '\(raw)'")
                }
                if scriptPath == nil {
                    scriptPath = raw
                } else {
                    return .error("couchkit-preview: unexpected argument '\(raw)'")
                }
            }
            i += 1
        }

        guard let resolvedScript = scriptPath else {
            return .error("")
        }
        return .run(PreviewCLIOptions(
            scriptPath: resolvedScript,
            headless: headless,
            watch: watch,
            simulateSiriRemote: simulateSiriRemote,
            frames: frames,
            outPath: outPath,
            port: port,
            title: title,
            maxSeats: maxSeats
        ))
    }
}

// ---- CLI Entry Point ----
let cliOptions: PreviewCLIOptions
switch PreviewCLI.parse(Array(CommandLine.arguments.dropFirst())) {
case .help:
    print(PreviewCLI.usageText)
    exit(0)
case let .error(message):
    if !message.isEmpty {
        fputs("\(message)\n", stderr)
    }
    fputs("\(PreviewCLI.usageText)\n", stderr)
    exit(1)
case let .run(options):
    cliOptions = options
}

let resolvedScript = cliOptions.scriptPath
let headless = cliOptions.headless
let watch = cliOptions.watch
let simulateSiriRemote = cliOptions.simulateSiriRemote
let frames = cliOptions.frames
let outPath = cliOptions.outPath
let port = cliOptions.port
let title = cliOptions.title
let maxSeats = cliOptions.maxSeats

do {
    let host = try PreviewHost(scriptPath: resolvedScript, title: title, port: port, maxSeats: maxSeats, headless: headless, simulateSiriRemote: simulateSiriRemote)

    if headless {
        if watch {
            fputs("[couchkit-preview] --watch is ignored in --headless mode.\n", stderr)
        }
        var lastImg: CGImage?
        var simulatedNowMs = 0.0
        for f in 0..<frames {
            if f > 0 {
                simulatedNowMs += host.tickIntervalSeconds * 1000.0
            }
            if let img = host.tick(nowMs: simulatedNowMs) {
                lastImg = img
            }
        }
        let finalImg = lastImg ?? host.canvasEngine.mainImage()
        if let outPath = outPath {
            guard let img = finalImg else {
                fputs("ERROR: No frame rendered.\n", stderr)
                exit(2)
            }
            try writePNG(img, to: outPath)
            print("Rendered \(frames) frames -> \(outPath) (\(img.width)x\(img.height))")
        } else {
            print("Rendered \(frames) frames headlessly.")
        }
        exit(0)
    }

    MainActor.assumeIsolated {
        runPreviewGUI(host: host, title: title, resolvedScript: resolvedScript, watch: watch)
    }
} catch {
    fputs("couchkit-preview error: \(error.localizedDescription)\n", stderr)
    exit(1)
}

@MainActor
private func runPreviewGUI(host: PreviewHost, title: String, resolvedScript: String, watch: Bool) {
    let app = NSApplication.shared
    let appDelegate = PreviewAppDelegate()
    app.delegate = appDelegate
    app.setActivationPolicy(.regular)
    installMainMenu(appTitle: title)

    let win = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered,
        defer: false
    )
    win.isReleasedWhenClosed = false
    win.delegate = appDelegate
    win.title = title
    win.center()

    let view = CanvasNSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
    view.wantsLayer = true
    view.layer?.backgroundColor = NSColor(red: 0.02, green: 0.03, blue: 0.06, alpha: 1.0).cgColor
    view.layer?.contentsGravity = .resizeAspect
    view.host = host
    win.contentView = view
    win.makeKeyAndOrderFront(nil)
    win.makeFirstResponder(view)
    app.activate(ignoringOtherApps: true)

    let remoteServer = host.remoteServer
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
        let url = remoteServer.joinURL()
        if !url.isEmpty {
            print("CouchKit Phone Pad URL: \(url)")
        }
    }

    let tickTarget = PreviewTickTarget(host: host, view: view)
    var timer: Timer?
    let scheduleTickTimer: (Int) -> Void = { fps in
        timer?.invalidate()
        let interval = 1.0 / Double(fps > 0 ? fps : 60)
        let next = Timer.scheduledTimer(
            timeInterval: interval,
            target: tickTarget,
            selector: #selector(PreviewTickTarget.onTick(_:)),
            userInfo: nil,
            repeats: true
        )
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }
    host.onFrameRateChange = { fps in
        if Thread.isMainThread {
            MainActor.assumeIsolated { scheduleTickTimer(fps) }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { scheduleTickTimer(fps) }
            }
        }
    }
    scheduleTickTimer(host.targetFramesPerSecond)

    var watcher: ScriptWatcher?
    if watch {
        watcher = ScriptWatcher(path: resolvedScript) { host.reload() }
        watcher?.start()
        previewLog("Watching \(URL(fileURLWithPath: resolvedScript).lastPathComponent) for changes")
    }

    var didCleanup = false
    appDelegate.onCleanup = {
        guard !didCleanup else { return }
        didCleanup = true
        host.onFrameRateChange = nil
        timer?.invalidate()
        timer = nil
        watcher?.stop()
        host.audioEngine.stopMusic()
        host.remoteServer.stop()
    }

    let sigIntSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
    signal(SIGINT, SIG_IGN)
    sigIntSrc.setEventHandler {
        MainActor.assumeIsolated {
            appDelegate.onCleanup?()
        }
        exit(0)
    }
    sigIntSrc.resume()

    let sigTermSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
    signal(SIGTERM, SIG_IGN)
    sigTermSrc.setEventHandler {
        MainActor.assumeIsolated {
            appDelegate.onCleanup?()
        }
        exit(0)
    }
    sigTermSrc.resume()

    withExtendedLifetime((appDelegate, tickTarget, watcher, sigIntSrc, sigTermSrc)) {
        app.run()
    }
}
#else
print("couchkit-preview is only available on macOS.")
#endif
