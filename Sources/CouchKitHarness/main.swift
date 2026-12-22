import Foundation
import JavaScriptCore
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import CouchKit
import CouchKitTypeScript

private struct ProbeSpec: Decodable {
    let name: String
    let eval: String?
    let warmup: Int?
    let measure: Int?
    let budgetAvg: Double?
    let budgetMax: Double?
    let snapshot: String?
    let assertExpr: String?

    enum CodingKeys: String, CodingKey {
        case name, eval, warmup, measure, budgetAvg, budgetMax, snapshot
        case assertExpr = "assert"
    }
}

private struct ProbeReport: Encodable {
    let name: String
    let warmupFrames: Int
    let measuredFrames: Int
    let avgMs: Double
    let avgTickMs: Double
    let avgRasterMs: Double?
    let avgPresentMs: Double
    let avgSurfaceWaitMs: Double?
    let surfaceWaitCount: Int?
    let surfaceFallbackCount: Int?
    let maxMs: Double
    let budgetAvgMs: Double?
    let budgetMaxMs: Double?
    let passed: Bool
    let frameHash: String
    let snapshotPath: String?
    let error: String?
}

private struct HarnessReport: Encodable {
    let bundle: String
    let shim: String
    let passed: Bool
    let exceptions: [String]
    let layoutErrors: [String]
    let probes: [ProbeReport]
}

private struct CheckTSReport: Encodable {
    let file: String
    let ok: Bool
    let error: String?
}

private func printJSON<T: Encodable>(_ value: T) {
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .sortedKeys]
    if let data = try? enc.encode(value), let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

private func savePNG(_ image: CGImage, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "CouchKitHarness", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create PNG destination at \(url.path)"])
    }
    CGImageDestinationAddImage(dest, image, nil)
    if !CGImageDestinationFinalize(dest) {
        throw NSError(domain: "CouchKitHarness", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize PNG at \(url.path)"])
    }
}

private func hashAndCheckImage(_ image: CGImage) -> (hash: String, nonBlank: Bool) {
    let w = image.width, h = image.height
    guard w > 0, h > 0,
          let data = image.dataProvider?.data,
          let ptr = CFDataGetBytePtr(data) else {
        return ("0000000000000000", false)
    }
    let len = CFDataGetLength(data)
    let step = max(4, (len / 4096) & ~3)
    var hVal: UInt64 = 14695981039346656037
    var nonZero = 0
    var i = 0
    while i + 3 < len {
        let r = ptr[i], g = ptr[i + 1], b = ptr[i + 2], a = ptr[i + 3]
        if (r | g | b) != 0 && a != 0 { nonZero += 1 }
        hVal ^= UInt64(r) &+ (UInt64(g) << 8) &+ (UInt64(b) << 16) &+ (UInt64(a) << 24)
        hVal &*= 1099511628211
        i += step
    }
    return (String(format: "%016llx", hVal), nonZero > 8)
}

private func usage() {
    let text = """
    Usage:
      couchkit-harness --bundle <game.js|game.ts> [options]
      couchkit-harness --check-ts <game.ts> [--json]
      couchkit-harness --strip-ts <game.ts> [--out <game.js>]
      couchkit-harness --print-types [tv|phone]

    Options:
      --bundle <path>       Path to the CouchKit JS or erasable TS game script (required for runs)
      --check-ts <path>     Statically validate erasable TypeScript and JS syntax without running
      --strip-ts <path>     Validate and strip TypeScript to JavaScript (Xcode targets normally use CouchKitTypeScriptPlugin)
      --print-types [kind]  Print bundled TypeScript declarations: 'tv' (couchkit.d.ts, default) or 'phone' (couchkit-phone.d.ts)
      --out <path>          Output file path for --strip-ts (prints to stdout if omitted)
      --shim <path>         Path to DOM/Canvas shim JS (default: bundled couchkit-shim.js)
      --probes <path>       Path to JSON array of scene probes
      --script <path>       Path to JS/TS probe script using CouchKitHarness.* API
      --out-dir <dir>       Output directory for PNG keyframes
      --frames <N>          Warmup frames for default mode (default: 60)
      --measure <N>         Measured steady-state frames for budget check (default: 30)
      --budget-avg <ms>     Fail (exit 11) if avg frame time exceeds <ms>
      --budget-max <ms>     Fail (exit 12) if max frame time exceeds <ms>
      --iosurface           Use IOSurface-backed main buffers (default: plain memory for headless speed)
      --siri                Expose slot 0 as a Siri Remote (isMicroGamepad: true, style: 'siri', index: 0)
      --pad-url <url>       Override CouchKit.padUrl() (default: http://127.0.0.1:7742/pad)
      --allow-blank         Do not fail if a rendered frame is blank
      --json                Print structured JSON report to stdout
    """
    fputs(text + "\n", stderr)
}

private struct HarnessPadMeta {
    var id: String
    var index: Int
    var remote: Bool
    var isMicroGamepad: Bool
    var style: String
    var family: String
}

private final class HarnessHost {
    let ctx: JSContext
    let engine: CouchCanvasEngine
    let bundleDir: URL
    let outDir: URL?
    let allowBlank: Bool
    let padURL: String
    var fakeNow: Double = 1000.0
    var targetFramesPerSecond: Int = 60
    var stepIntervalMs: Double { 1000.0 / Double(targetFramesPerSecond) }
    var exceptions: [String] = []
    var transport: CouchPadTransport = .lan
    var layoutIssuesBySource: [String: [CouchPadLayoutIssue]] = [:]
    var storage: [String: String] = [:]

    var layoutErrors: [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for key in layoutIssuesBySource.keys.sorted() {
            for issue in layoutIssuesBySource[key] ?? [] {
                let line = "\(issue.message) \(issue.fixHint)"
                if seen.insert(line).inserted {
                    out.append(line)
                }
            }
        }
        return out
    }
    static let maxPads = CouchPadConfig.defaultMaxSeats
    var padButtons: [[Double]] = Array(repeating: Array(repeating: 0.0, count: 17), count: maxPads)
    var padAxes: [[Double]] = Array(repeating: Array(repeating: 0.0, count: 4), count: maxPads)
    var padConnected: [Bool] = [true] + Array(repeating: false, count: max(0, maxPads - 1))
    var padMeta: [HarnessPadMeta]
    var padOccupants: [Int] = [1] + Array(repeating: 0, count: max(0, maxPads - 1))
    var nextPadOccupant: Int = 2
    var padMetaVersion: Int32 = 1
    var reports: [ProbeReport] = []
    var tickFn: JSValue?
    var hasMeasuredProbe = false
    var lastAvgRasterMs = 0.0
    var lastAvgSurfaceWaitMs = 0.0
    var activeProbeStartTiming: CanvasFrameTiming?
    var activeProbeCompletedTiming: CanvasFrameTiming?
    var activeProbeFramesCompleted = 0

    init(
        bundleURL: URL,
        shimURL: URL,
        outDir: URL?,
        allowBlank: Bool,
        useIOSurface: Bool,
        padURL: String = "http://127.0.0.1:7742/pad",
        simulateSiriRemote: Bool = false
    ) throws {
        guard let jsCtx = JSContext() else {
            throw NSError(domain: "CouchKitHarness", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create JSContext"])
        }
        self.ctx = jsCtx
        self.engine = CouchCanvasEngine(prefersIOSurface: useIOSurface)
        self.bundleDir = bundleURL.deletingLastPathComponent()
        self.outDir = outDir
        self.allowBlank = allowBlank
        self.padURL = padURL
        self.padMeta = (0..<Self.maxPads).map { i in
            if i == 0 {
                if simulateSiriRemote {
                    return HarnessPadMeta(
                        id: "Siri Remote",
                        index: 0,
                        remote: false,
                        isMicroGamepad: true,
                        style: "siri",
                        family: CouchControllerFamily.siriRemote.rawValue
                    )
                }
                let defaultId = "DualSense Wireless Controller"
                return HarnessPadMeta(
                    id: defaultId,
                    index: Self.maxPads,
                    remote: false,
                    isMicroGamepad: false,
                    style: "ps",
                    family: CouchControllerFamily.classify(
                        id: defaultId,
                        isMicroGamepad: false,
                        isRemote: false
                    ).rawValue
                )
            }
            return HarnessPadMeta(
                id: "Phone \(i)",
                index: i,
                remote: true,
                isMicroGamepad: false,
                style: "phone",
                family: CouchControllerFamily.generic.rawValue
            )
        }
        installBindings()
        let shimSrc = try String(contentsOf: shimURL, encoding: .utf8)
        ctx.evaluateScript(shimSrc, withSourceURL: shimURL)
        let rawBundleSrc = try String(contentsOf: bundleURL, encoding: .utf8)
        let bundleSrc = try CouchTypeScriptStripper.validateAndStrip(source: rawBundleSrc, url: bundleURL)
        ctx.evaluateScript(bundleSrc, withSourceURL: bundleURL)
        self.tickFn = ctx.objectForKeyedSubscript("__CK_TICK")
    }

    private func installBindings() {
        ctx.exceptionHandler = { [weak self] _, exc in
            let base = exc?.toString() ?? "unknown JS exception"
            let line = exc?.objectForKeyedSubscript("line")?.toInt32() ?? 0
            let col = exc?.objectForKeyedSubscript("column")?.toInt32() ?? 0
            let msg = line > 0 ? "\(base) (line \(line):\(col))" : base
            self?.exceptions.append(msg)
            fputs("[couchkit-harness JS EXC] \(msg)\n", stderr)
        }

        CouchJSBridge.installNow(into: ctx) { [weak self] in self?.fakeNow ?? 0 }
        CouchJSBridge.installLog(into: ctx) { _ in }
        CouchJSBridge.installStorage(
            into: ctx,
            get: { [weak self] key in self?.storage[key] },
            set: { [weak self] key, val in self?.storage[key] = val },
            remove: { [weak self] key in self?.storage.removeValue(forKey: key) }
        )
        CouchJSBridge.installLoadText(into: ctx) { [weak self] name in
            guard let self = self else { return nil }
            let direct = self.bundleDir.appendingPathComponent(name)
            if let s = try? String(contentsOf: direct, encoding: .utf8) { return s }
            let base = URL(fileURLWithPath: name).lastPathComponent
            let fallback = self.bundleDir.appendingPathComponent(base)
            return try? String(contentsOf: fallback, encoding: .utf8)
        }

        let padMetaFn: @convention(block) () -> [[String: Any]] = { [weak self] in
            guard let self = self else { return [] }
            var out: [[String: Any]] = []
            out.reserveCapacity(Self.maxPads)
            for i in 0..<Self.maxPads {
                let connected = self.padConnected[i]
                let meta = self.padMeta[i]
                let idStr = connected ? meta.id : ""
                let entry: [String: Any] = [
                    "id": idStr,
                    "index": connected ? meta.index : -1,
                    "connected": connected,
                    "mapping": "standard",
                    "remote": connected && meta.remote,
                    "isMicroGamepad": connected && meta.isMicroGamepad,
                    "style": connected ? meta.style : "xbox",
                    "family": connected ? meta.family : CouchControllerFamily.generic.rawValue
                ]
                out.append(entry)
            }
            return out
        }
        let pollPadsFn: @convention(block) (JSValue) -> Int32 = { [weak self] bufVal in
            guard let self = self else { return 0 }
            let ref = bufVal.jsValueRef
            var exc: JSValueRef? = nil
            let ty = JSValueGetTypedArrayType(self.ctx.jsGlobalContextRef, ref, &exc)
            guard ty == kJSTypedArrayTypeFloat64Array else { return 0 }
            let byteLen = JSObjectGetTypedArrayByteLength(self.ctx.jsGlobalContextRef, ref, &exc)
            let byteOff = JSObjectGetTypedArrayByteOffset(self.ctx.jsGlobalContextRef, ref, &exc)
            guard byteLen >= Self.maxPads * 23 * MemoryLayout<Double>.stride,
                  let rawPtr = JSObjectGetTypedArrayBytesPtr(self.ctx.jsGlobalContextRef, ref, &exc) else { return 0 }
            let ptr = rawPtr.advanced(by: byteOff).assumingMemoryBound(to: Double.self)
            for i in 0..<(Self.maxPads * 23) { ptr[i] = 0.0 }
            for slot in 0..<Self.maxPads {
                let base = slot * 23
                let connected = self.padConnected[slot]
                ptr[base] = connected ? 1.0 : 0.0
                ptr[base + 1] = Double(connected ? self.padMeta[slot].index : -1)
                for a in 0..<4 { ptr[base + 2 + a] = self.padAxes[slot][a] }
                for b in 0..<17 { ptr[base + 6 + b] = self.padButtons[slot][b] }
            }
            return self.padMetaVersion
        }
        let getPadsFn: @convention(block) () -> [[String: Any]] = { [weak self] in
            guard let self = self else { return [] }
            return (0..<Self.maxPads).compactMap { slot in
                guard self.padConnected[slot] else { return nil }
                let meta = self.padMeta[slot]
                return [
                    "id": meta.id,
                    "index": meta.index,
                    "connected": true,
                    "remote": meta.remote,
                    "isMicroGamepad": meta.isMicroGamepad,
                    "style": meta.style,
                    "family": meta.family,
                    "axes": self.padAxes[slot],
                    "buttons": self.padButtons[slot]
                ]
            }
        }

        let noop0: @convention(block) () -> Void = {}
        let noop1D: @convention(block) (Double) -> Void = { _ in }
        let noop1S: @convention(block) (String) -> Void = { _ in }
        let noop1B: @convention(block) (Bool) -> Void = { _ in }
        let noop1V: @convention(block) (JSValue) -> Void = { _ in }
        let noop1OptV: @convention(block) (JSValue?) -> Void = { _ in }
        let noopTone: @convention(block) (Double, Double, Int, Double, Double) -> Void = { _, _, _, _, _ in }
        let noopNoise: @convention(block) (Double, Double, Double) -> Void = { _, _, _ in }
        let noopVoiceTone: @convention(block) (Double, Double, Double, Double, Double, Double, Double, Double, Double, Double) -> Void = { _, _, _, _, _, _, _, _, _, _ in }
        let noopVoiceNoise: @convention(block) (Double, Double, Double, Double, Double, Double) -> Void = { _, _, _, _, _, _ in }
        let noopTime: @convention(block) () -> Double = { -1 }
        let noopEpoch: @convention(block) () -> Double = { 0 }
        let noopMusic: @convention(block) (String, Double) -> Void = { _, _ in }
        let noopDuck: @convention(block) (Double, Double) -> Void = { _, _ in }
        let noopPadSend: @convention(block) (Int, String) -> Void = { _, _ in }
        let padSendToFn: @convention(block) (Int, String, Int) -> Bool = { [weak self] slot, _, occupant in
            guard let self = self,
                  occupant > 0,
                  slot >= 0, slot < Self.maxPads,
                  self.padConnected[slot],
                  self.padOccupants[slot] == occupant else { return false }
            return true
        }
        let padOccupantFn: @convention(block) (Int) -> Int = { [weak self] slot in
            guard let self = self, slot >= 0, slot < Self.maxPads, self.padConnected[slot] else { return 0 }
            return self.padOccupants[slot]
        }
        let noopHapticMs: @convention(block) (Int, Int) -> Void = { _, _ in }
        let noopHapticKind: @convention(block) (String, Int) -> Void = { _, _ in }
        let setFrameRateFn: @convention(block) (Double) -> Int = { [weak self] requested in
            guard let self = self, let applied = requested == 0 ? 60 : CouchFrameRate.resolve(requested, displayMaximum: 60) else { return 0 }
            self.targetFramesPerSecond = applied
            return applied
        }
        let perfFn: @convention(block) () -> [String: Double] = { [weak self] in
            guard let self = self else { return [:] }
            let m = self.engine.metrics()
            let t = self.engine.frameTiming()
            let fps = Double(self.targetFramesPerSecond)
            let avgRasterMs: Double
            let avgSurfaceWaitMs: Double
            if let start = self.activeProbeStartTiming {
                if let completed = self.activeProbeCompletedTiming, self.activeProbeFramesCompleted > 0 {
                    let denom = Double(self.activeProbeFramesCompleted)
                    avgRasterMs = max(0.0, completed.rasterMs - start.rasterMs) / denom
                    avgSurfaceWaitMs = max(0.0, completed.surfaceWaitMs - start.surfaceWaitMs) / denom
                } else {
                    avgRasterMs = 0
                    avgSurfaceWaitMs = 0
                }
            } else if self.hasMeasuredProbe {
                avgRasterMs = self.lastAvgRasterMs
                avgSurfaceWaitMs = self.lastAvgSurfaceWaitMs
            } else {
                avgRasterMs = t.avgRasterMs
                avgSurfaceWaitMs = t.avgSurfaceWaitMs
            }
            return [
                "fps": fps,
                "avgTickMs": 1,
                "maxTickMs": 2,
                "avgPresentMs": 0.5,
                "avgRasterMs": avgRasterMs,
                "avgSurfaceWaitMs": avgSurfaceWaitMs,
                "hitches": 0,
                "offscreenCount": Double(m.offscreenCount),
                "peakOffscreenCount": Double(m.peakOffscreenCount),
                "totalCanvasMB": m.totalCanvasMB,
                "surfaceWaitCount": Double(t.surfaceWaitCount),
                "surfaceFallbackCount": Double(t.surfaceFallbackCount),
            ]
        }

        ctx.setObject(padMetaFn, forKeyedSubscript: "__CK_GET_PAD_META" as NSString)
        ctx.setObject(pollPadsFn, forKeyedSubscript: "__CK_POLL_PADS" as NSString)
        CouchJSBridge.installMaxPads(into: ctx, count: Self.maxPads)
        ctx.setObject(getPadsFn, forKeyedSubscript: "__CK_GET_PADS" as NSString)
        let configuredPadURL = self.padURL
        CouchJSBridge.installPadURL(into: ctx) { configuredPadURL }
        ctx.setObject(noop1S, forKeyedSubscript: "__CK_PAD_SET_HTML" as NSString)
        ctx.setObject(noop1S, forKeyedSubscript: "__CK_PAD_SET_LAYOUT" as NSString)
        CouchJSBridge.installTransportConfig(
            into: ctx,
            get: { [weak self] in self?.transport ?? .lan },
            set: { [weak self] transport in self?.transport = transport }
        )
        CouchJSBridge.installLayoutValidator(
            into: ctx,
            transport: { [weak self] in self?.transport ?? .lan },
            onIssues: { [weak self] source, issues in
                guard let self = self else { return }
                if source == "layout" || source == "inline:broadcast" {
                    for key in self.layoutIssuesBySource.keys where key.hasPrefix("inline:") {
                        self.layoutIssuesBySource.removeValue(forKey: key)
                    }
                }
                if issues.isEmpty {
                    self.layoutIssuesBySource.removeValue(forKey: source)
                } else {
                    self.layoutIssuesBySource[source] = issues
                }
                for issue in issues {
                    fputs("[couchkit-harness LAYOUT ERROR] \(issue.message) \(issue.fixHint)\n", stderr)
                }
            }
        )
        ctx.setObject(noopPadSend, forKeyedSubscript: "__CK_PAD_SEND" as NSString)
        ctx.setObject(padSendToFn, forKeyedSubscript: "__CK_PAD_SEND_TO" as NSString)
        ctx.setObject(padOccupantFn, forKeyedSubscript: "__CK_PAD_OCCUPANT" as NSString)
        ctx.setObject(noopHapticMs, forKeyedSubscript: "__CK_REMOTE_HAPTIC" as NSString)
        ctx.setObject(noopHapticKind, forKeyedSubscript: "__CK_HAPTIC_PATTERN" as NSString)
        ctx.setObject(noop1B, forKeyedSubscript: "__CK_SET_MENU_EXITS" as NSString)
        ctx.setObject(setFrameRateFn, forKeyedSubscript: "__CK_SET_FRAME_RATE" as NSString)
        ctx.setObject(perfFn, forKeyedSubscript: "__CK_PERF" as NSString)
        ctx.setObject(noopTone, forKeyedSubscript: "__CK_AUDIO_TONE" as NSString)
        ctx.setObject(noopNoise, forKeyedSubscript: "__CK_AUDIO_NOISE" as NSString)
        ctx.setObject(noopVoiceTone, forKeyedSubscript: "__CK_AUDIO_VOICE_TONE" as NSString)
        ctx.setObject(noopVoiceNoise, forKeyedSubscript: "__CK_AUDIO_VOICE_NOISE" as NSString)
        ctx.setObject(noopTime, forKeyedSubscript: "__CK_AUDIO_TIME" as NSString)
        ctx.setObject(noopEpoch, forKeyedSubscript: "__CK_AUDIO_EPOCH" as NSString)
        ctx.setObject(noop1OptV, forKeyedSubscript: "__CK_AUDIO_CANCEL_VOICES" as NSString)
        ctx.setObject(noopMusic, forKeyedSubscript: "__CK_AUDIO_MUSIC_PLAY" as NSString)
        ctx.setObject(noop0, forKeyedSubscript: "__CK_AUDIO_MUSIC_STOP" as NSString)
        ctx.setObject(noop1D, forKeyedSubscript: "__CK_AUDIO_SFX_VOL" as NSString)
        ctx.setObject(noop1D, forKeyedSubscript: "__CK_AUDIO_MUSIC_VOL" as NSString)
        ctx.setObject(noopMusic, forKeyedSubscript: "__CK_AUDIO_SAMPLE" as NSString)
        ctx.setObject(noop1V, forKeyedSubscript: "__CK_AUDIO_UNLOAD" as NSString)
        ctx.setObject(noop0, forKeyedSubscript: "__CK_AUDIO_UNLOAD_ALL" as NSString)
        ctx.setObject(noop1S, forKeyedSubscript: "__CK_PLAY_FOLEY" as NSString)
        ctx.setObject(noopDuck, forKeyedSubscript: "__CK_DUCK_MUSIC" as NSString)

        engine.install(into: ctx)
        installHarnessAPI()
    }

    private func installHarnessAPI() {
        let api = JSValue(newObjectIn: ctx)!
        let stepJS: @convention(block) (Int) -> Void = { [weak self] n in self?.step(max(0, n)) }
        let setBtnJS: @convention(block) (Int, Int, Double) -> Void = { [weak self] slot, btn, val in
            guard let self = self, slot >= 0, slot < Self.maxPads, btn >= 0, btn < 17 else { return }
            if !self.padConnected[slot] {
                self.padConnected[slot] = true
                self.padOccupants[slot] = self.nextPadOccupant
                self.nextPadOccupant += 1
                self.padMetaVersion &+= 1
            }
            self.padButtons[slot][btn] = val
        }
        let setAxisJS: @convention(block) (Int, Int, Double) -> Void = { [weak self] slot, axis, val in
            guard let self = self, slot >= 0, slot < Self.maxPads, axis >= 0, axis < 4 else { return }
            if !self.padConnected[slot] {
                self.padConnected[slot] = true
                self.padOccupants[slot] = self.nextPadOccupant
                self.nextPadOccupant += 1
                self.padMetaVersion &+= 1
            }
            self.padAxes[slot][axis] = val
        }
        let setPadMetaJS: @convention(block) (Int, JSValue) -> Void = { [weak self] slot, opts in
            guard let self = self, slot >= 0, slot < Self.maxPads, opts.isObject else { return }
            var meta = self.padMeta[slot]
            var needsReclassify = false
            if let v = opts.objectForKeyedSubscript("id"), v.isString, let s = v.toString() {
                meta.id = s
                needsReclassify = true
            }
            if let v = opts.objectForKeyedSubscript("index"), v.isNumber {
                meta.index = Int(v.toInt32())
            }
            if let v = opts.objectForKeyedSubscript("remote"), v.isBoolean {
                meta.remote = v.toBool()
                needsReclassify = true
            }
            if let v = opts.objectForKeyedSubscript("isMicroGamepad"), v.isBoolean {
                meta.isMicroGamepad = v.toBool()
                needsReclassify = true
            }
            if let v = opts.objectForKeyedSubscript("style"), v.isString, let s = v.toString() {
                meta.style = s
            }
            if meta.remote {
                meta.family = CouchControllerFamily.generic.rawValue
            } else if meta.isMicroGamepad {
                meta.family = CouchControllerFamily.siriRemote.rawValue
            } else if let v = opts.objectForKeyedSubscript("family"), v.isString, let s = v.toString() {
                meta.family = CouchControllerFamily(rawValue: s)?.rawValue ?? CouchControllerFamily.generic.rawValue
            } else if needsReclassify {
                meta.family = CouchControllerFamily.classify(
                    id: meta.id,
                    isMicroGamepad: meta.isMicroGamepad,
                    isRemote: meta.remote
                ).rawValue
            }
            self.padMeta[slot] = meta
            if let v = opts.objectForKeyedSubscript("connected"), v.isBoolean {
                let nextConnected = v.toBool()
                if nextConnected && !self.padConnected[slot] {
                    self.padConnected[slot] = true
                    self.padOccupants[slot] = self.nextPadOccupant
                    self.nextPadOccupant += 1
                } else if !nextConnected && self.padConnected[slot] {
                    self.padConnected[slot] = false
                    self.padOccupants[slot] = 0
                    self.padAxes[slot] = Array(repeating: 0.0, count: 4)
                    self.padButtons[slot] = Array(repeating: 0.0, count: 17)
                }
            }
            self.padMetaVersion &+= 1
        }
        let dispatchKeyJS: @convention(block) (String, String, String) -> Void = { [weak self] type, key, code in
            self?.ctx.objectForKeyedSubscript("__CK_DISPATCH")?.call(withArguments: [
                type, ["type": type, "key": key, "code": code, "repeat": false]
            ])
        }
        let snapshotJS: @convention(block) (String) -> String = { [weak self] name in
            guard let self = self, let dir = self.outDir else { return "" }
            self.step(1)
            guard let img = self.engine.presentMainImage() ?? self.engine.mainImage() else { return "" }
            let url = dir.appendingPathComponent(name)
            try? savePNG(img, to: url)
            return url.path
        }
        let budgetJS: @convention(block) (String, Int, Double, Double) -> Bool = { [weak self] name, frames, maxAvg, maxPeak in
            guard let self, self.activeProbeStartTiming == nil else { return false }
            let rep = self.measureProbe(name: name, warmup: 0, measure: max(1, frames), budgetAvg: maxAvg > 0 ? maxAvg : nil, budgetMax: maxPeak > 0 ? maxPeak : nil, snapshotName: nil, assertExpr: nil)
            self.reports.append(rep)
            return rep.passed
        }
        api.setObject(stepJS, forKeyedSubscript: "step" as NSString)
        api.setObject(setBtnJS, forKeyedSubscript: "setPadButton" as NSString)
        api.setObject(setAxisJS, forKeyedSubscript: "setPadAxis" as NSString)
        api.setObject(setPadMetaJS, forKeyedSubscript: "setPadMeta" as NSString)
        api.setObject(dispatchKeyJS, forKeyedSubscript: "dispatchKey" as NSString)
        api.setObject(snapshotJS, forKeyedSubscript: "snapshot" as NSString)
        api.setObject(budgetJS, forKeyedSubscript: "budget" as NSString)
        ctx.setObject(api, forKeyedSubscript: "CouchKitHarness" as NSString)
    }

    func step(_ count: Int) {
        for _ in 0..<count {
            autoreleasepool {
                fakeNow += stepIntervalMs
                tickFn?.call(withArguments: [fakeNow])
            }
        }
    }

    func measureProbe(
        name: String,
        warmup: Int,
        measure: Int,
        budgetAvg: Double?,
        budgetMax: Double?,
        snapshotName: String?,
        assertExpr: String?
    ) -> ProbeReport {
        let excStart = exceptions.count
        step(warmup)
        let n = max(1, measure)
        let wasTimingEnabled = engine.frameTimingEnabled
        engine.frameTimingEnabled = true
        let startTiming = engine.frameTiming()
        activeProbeStartTiming = startTiming
        activeProbeCompletedTiming = nil
        activeProbeFramesCompleted = 0
        var maxMs = 0.0
        var tickSumMs = 0.0
        var presentSumMs = 0.0
        var lastImg: CGImage? = nil
        let t0 = CFAbsoluteTimeGetCurrent()
        for i in 0..<n {
            autoreleasepool {
                let f0 = CFAbsoluteTimeGetCurrent()
                fakeNow += stepIntervalMs
                tickFn?.call(withArguments: [fakeNow])
                let f1 = CFAbsoluteTimeGetCurrent()
                if i == n - 1 {
                    lastImg = engine.presentMainImage()
                } else {
                    _ = engine.presentMainDrawable()
                }
                let f2 = CFAbsoluteTimeGetCurrent()
                tickSumMs += (f1 - f0) * 1000.0
                presentSumMs += (f2 - f1) * 1000.0
                let dt = (f2 - f0) * 1000.0
                if dt > maxMs { maxMs = dt }
                activeProbeFramesCompleted = i + 1
                activeProbeCompletedTiming = engine.frameTiming()
            }
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
        let endTiming = engine.frameTiming()
        activeProbeStartTiming = nil
        activeProbeCompletedTiming = nil
        engine.frameTimingEnabled = wasTimingEnabled
        let avgMs = elapsedMs / Double(n)
        let avgTickMs = tickSumMs / Double(n)
        let avgPresentMs = presentSumMs / Double(n)
        let avgRasterMs = max(0.0, endTiming.rasterMs - startTiming.rasterMs) / Double(n)
        let avgSurfaceWaitMs = max(0.0, endTiming.surfaceWaitMs - startTiming.surfaceWaitMs) / Double(n)
        let probeSurfaceWaitCount = max(0, endTiming.surfaceWaitCount - startTiming.surfaceWaitCount)
        let probeSurfaceFallbackCount = max(0, endTiming.surfaceFallbackCount - startTiming.surfaceFallbackCount)
        hasMeasuredProbe = true
        lastAvgRasterMs = avgRasterMs
        lastAvgSurfaceWaitMs = avgSurfaceWaitMs

        var snapPath: String? = nil
        var frameHash = "0000000000000000"
        var nonBlank = false
        var errs: [String] = []
        if let img = lastImg ?? engine.mainImage() {
            let check = hashAndCheckImage(img)
            frameHash = check.hash
            nonBlank = check.nonBlank
            if let snap = snapshotName, let dir = outDir {
                let url = dir.appendingPathComponent(snap)
                do {
                    try savePNG(img, to: url)
                    snapPath = url.path
                } catch {
                    errs.append(error.localizedDescription)
                }
            }
        }

        if !allowBlank && !nonBlank {
            errs.append("Rendered frame appears blank")
        }
        let currentLayoutErrors = self.layoutErrors
        if !currentLayoutErrors.isEmpty {
            errs.append(contentsOf: currentLayoutErrors)
        }
        if let expr = assertExpr, !expr.isEmpty {
            let ok = ctx.evaluateScript(expr)?.toBool() ?? false
            if !ok { errs.append("Assertion failed: \(expr)") }
        }
        if let bAvg = budgetAvg, avgMs > bAvg {
            errs.append(String(format: "Avg frame time %.2fms exceeded budget %.2fms", avgMs, bAvg))
        }
        if let bMax = budgetMax, maxMs > bMax {
            errs.append(String(format: "Max frame time %.2fms exceeded budget %.2fms", maxMs, bMax))
        }
        let probeHadExceptions = exceptions.count > excStart
        let errStr = errs.isEmpty ? nil : errs.joined(separator: "; ")

        return ProbeReport(
            name: name,
            warmupFrames: warmup,
            measuredFrames: n,
            avgMs: avgMs,
            avgTickMs: avgTickMs,
            avgRasterMs: avgRasterMs,
            avgPresentMs: avgPresentMs,
            avgSurfaceWaitMs: avgSurfaceWaitMs,
            surfaceWaitCount: probeSurfaceWaitCount,
            surfaceFallbackCount: probeSurfaceFallbackCount,
            maxMs: maxMs,
            budgetAvgMs: budgetAvg,
            budgetMaxMs: budgetMax,
            passed: errStr == nil && !probeHadExceptions,
            frameHash: frameHash,
            snapshotPath: snapPath,
            error: errStr
        )
    }
}

// ---- CLI Entry Point ----
var args = Array(CommandLine.arguments.dropFirst())
var bundlePath: String? = nil
var checkTsPath: String? = nil
var stripTsPath: String? = nil
var stripOutPath: String? = nil
var printTypesTarget: String? = nil
var shimPath: String? = nil
var probesPath: String? = nil
var scriptPath: String? = nil
var outDirPath: String? = nil
var warmupFrames = 60
var measureFrames = 30
var budgetAvg: Double? = nil
var budgetMax: Double? = nil
var useIOSurface = false
var simulateSiriRemote = false
var padURL = "http://127.0.0.1:7742/pad"
var allowBlank = false
var emitJSON = false

var idx = 0
while idx < args.count {
    let raw = args[idx]
    let eqIdx = raw.hasPrefix("--") ? raw.firstIndex(of: "=") : nil
    let a = eqIdx.map { String(raw[..<$0]) } ?? raw
    let inlineVal = eqIdx.map { String(raw[raw.index(after: $0)...]) }
    func requireVal(_ flag: String) -> String {
        if let v = inlineVal, !v.isEmpty { return v }
        guard idx + 1 < args.count else {
            fputs("couchkit-harness: missing value for \(flag)\n", stderr)
            exit(2)
        }
        idx += 1
        return args[idx]
    }
    func requireInt(_ flag: String) -> Int {
        let s = requireVal(flag)
        guard let v = Int(s) else {
            fputs("couchkit-harness: invalid integer for \(flag): \(s)\n", stderr)
            exit(2)
        }
        return v
    }
    func requireDouble(_ flag: String) -> Double {
        let s = requireVal(flag)
        guard let v = Double(s) else {
            fputs("couchkit-harness: invalid number for \(flag): \(s)\n", stderr)
            exit(2)
        }
        return v
    }
    switch a {
    case "--bundle": bundlePath = requireVal(a)
    case "--check-ts": checkTsPath = requireVal(a)
    case "--strip-ts": stripTsPath = requireVal(a)
    case "--print-types":
        if let v = inlineVal, !v.isEmpty {
            printTypesTarget = v
        } else if idx + 1 < args.count && !args[idx + 1].hasPrefix("-") {
            idx += 1
            printTypesTarget = args[idx]
        } else {
            printTypesTarget = "tv"
        }
    case "--out": stripOutPath = requireVal(a)
    case "--shim": shimPath = requireVal(a)
    case "--probes": probesPath = requireVal(a)
    case "--script": scriptPath = requireVal(a)
    case "--out-dir": outDirPath = requireVal(a)
    case "--frames": warmupFrames = max(0, requireInt(a))
    case "--measure": measureFrames = max(1, requireInt(a))
    case "--budget-avg": budgetAvg = requireDouble(a)
    case "--budget-max": budgetMax = requireDouble(a)
    case "--iosurface": useIOSurface = true
    case "--no-iosurface": useIOSurface = false
    case "--siri": simulateSiriRemote = true
    case "--pad-url": padURL = requireVal(a)
    case "--allow-blank": allowBlank = true
    case "--json": emitJSON = true
    case "-h", "--help": usage(); exit(0)
    default:
        if a.hasPrefix("-") {
            fputs("couchkit-harness: unknown option '\(raw)'\n", stderr)
            usage()
            exit(2)
        }
        if bundlePath == nil {
            bundlePath = raw
        } else {
            fputs("couchkit-harness: unexpected argument '\(raw)'\n", stderr)
            usage()
            exit(2)
        }
    }
    idx += 1
}

if let target = printTypesTarget {
    let text: String?
    switch target.lowercased() {
    case "tv", "couchkit", "main":
        text = CouchKitResources.loadBundledTypes()
    case "phone", "pad", "couchkit-phone":
        text = CouchKitResources.loadBundledPhoneTypes()
    default:
        fputs("couchkit-harness: unknown --print-types target '\(target)' (expected 'tv' or 'phone')\n", stderr)
        exit(2)
    }
    guard let content = text else {
        fputs("couchkit-harness: could not load bundled TypeScript declarations for '\(target)'\n", stderr)
        exit(1)
    }
    FileHandle.standardOutput.write(Data(content.utf8))
    exit(0)
}

if let tsPath = checkTsPath ?? stripTsPath {
    let tsURL = URL(fileURLWithPath: tsPath)
    guard FileManager.default.fileExists(atPath: tsURL.path) else {
        let msg = "file not found: \(tsURL.path)"
        if emitJSON && checkTsPath != nil {
            printJSON(CheckTSReport(file: tsURL.path, ok: false, error: msg))
        } else {
            fputs("couchkit-harness: \(msg)\n", stderr)
        }
        exit(2)
    }
    do {
        let raw = try String(contentsOf: tsURL, encoding: .utf8)
        let stripped = try CouchTypeScriptStripper.validateAndStrip(source: raw, url: tsURL)
        if stripTsPath != nil {
            if let outPath = stripOutPath {
                let outURL = URL(fileURLWithPath: outPath)
                try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try stripped.write(to: outURL, atomically: true, encoding: .utf8)
                print("  ok   strip-ts  \(tsURL.lastPathComponent) -> \(outURL.path)")
            } else {
                FileHandle.standardOutput.write(Data(stripped.utf8))
            }
        } else if emitJSON {
            printJSON(CheckTSReport(file: tsURL.path, ok: true, error: nil))
        } else {
            print("  ok   check-ts  \(tsURL.path)")
        }
        exit(0)
    } catch {
        if emitJSON && checkTsPath != nil {
            printJSON(CheckTSReport(file: tsURL.path, ok: false, error: error.localizedDescription))
        } else {
            fputs("\(error.localizedDescription)\n", stderr)
        }
        exit(1)
    }
}

guard let resolvedBundle = bundlePath else {
    usage()
    exit(2)
}

let bundleURL = URL(fileURLWithPath: resolvedBundle)
guard FileManager.default.fileExists(atPath: bundleURL.path) else {
    fputs("couchkit-harness: bundle not found: \(bundleURL.path)\n", stderr)
    exit(2)
}

let shimURL: URL
if let sp = shimPath {
    shimURL = URL(fileURLWithPath: sp)
} else if let bundled = CouchKitResources.bundledShimURL {
    shimURL = bundled
} else {
    fputs("couchkit-harness: could not locate couchkit-shim.js; pass --shim <path>\n", stderr)
    exit(2)
}

let outDirURL = outDirPath.map { URL(fileURLWithPath: $0, isDirectory: true) }

do {
    let host = try HarnessHost(bundleURL: bundleURL, shimURL: shimURL, outDir: outDirURL, allowBlank: allowBlank, useIOSurface: useIOSurface, padURL: padURL, simulateSiriRemote: simulateSiriRemote)

    if let pPath = probesPath {
        let data = try Data(contentsOf: URL(fileURLWithPath: pPath))
        let specs = try JSONDecoder().decode([ProbeSpec].self, from: data)
        for spec in specs {
            if let evalCode = spec.eval, !evalCode.isEmpty {
                host.ctx.evaluateScript(evalCode)
            }
            let rep = host.measureProbe(
                name: spec.name,
                warmup: spec.warmup ?? warmupFrames,
                measure: spec.measure ?? measureFrames,
                budgetAvg: spec.budgetAvg ?? budgetAvg,
                budgetMax: spec.budgetMax ?? budgetMax,
                snapshotName: spec.snapshot ?? (outDirURL != nil ? "\(spec.name).png" : nil),
                assertExpr: spec.assertExpr
            )
            host.reports.append(rep)
        }
    } else if let sPath = scriptPath {
        let scriptURL = URL(fileURLWithPath: sPath)
        let rawScript = try String(contentsOf: scriptURL, encoding: .utf8)
        let src = try CouchTypeScriptStripper.validateAndStrip(source: rawScript, url: scriptURL)
        host.ctx.evaluateScript(src, withSourceURL: scriptURL)
        if host.reports.isEmpty {
            let rep = host.measureProbe(
                name: "default",
                warmup: 0,
                measure: measureFrames,
                budgetAvg: budgetAvg,
                budgetMax: budgetMax,
                snapshotName: outDirURL != nil ? "frame.png" : nil,
                assertExpr: nil
            )
            host.reports.append(rep)
        }
    } else {
        let rep = host.measureProbe(
            name: "default",
            warmup: warmupFrames,
            measure: measureFrames,
            budgetAvg: budgetAvg,
            budgetMax: budgetMax,
            snapshotName: outDirURL != nil ? "frame.png" : nil,
            assertExpr: nil
        )
        host.reports.append(rep)
    }

    let allPassed = host.exceptions.isEmpty && host.layoutErrors.isEmpty && host.reports.allSatisfy(\.passed)
    let summary = HarnessReport(
        bundle: bundleURL.path,
        shim: shimURL.path,
        passed: allPassed,
        exceptions: host.exceptions,
        layoutErrors: host.layoutErrors,
        probes: host.reports
    )

    if emitJSON {
        printJSON(summary)
    } else {
        for r in host.reports {
            let status = r.passed ? "  ok  " : " FAIL "
            var line = String(format: "%@ %-24s avg=%5.2fms max=%5.2fms hash=%@", status, (r.name as NSString).utf8String!, r.avgMs, r.maxMs, r.frameHash)
            if let snap = r.snapshotPath { line += " -> \(snap)" }
            if let err = r.error { line += " [\(err)]" }
            print(line)
        }
    }

    if !host.exceptions.isEmpty { exit(1) }
    if let failed = host.reports.first(where: { !$0.passed }) {
        if let bAvg = failed.budgetAvgMs, failed.avgMs > bAvg { exit(11) }
        if let bMax = failed.budgetMaxMs, failed.maxMs > bMax { exit(12) }
        exit(10)
    }
    if !host.layoutErrors.isEmpty { exit(10) }
} catch {
    if emitJSON {
        printJSON(HarnessReport(
            bundle: bundleURL.path,
            shim: shimURL.path,
            passed: false,
            exceptions: [error.localizedDescription],
            layoutErrors: [],
            probes: []
        ))
    } else {
        fputs("couchkit-harness error: \(error.localizedDescription)\n", stderr)
    }
    exit(1)
}
