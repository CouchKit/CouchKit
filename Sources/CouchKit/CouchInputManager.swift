#if os(tvOS)
import Foundation
import QuartzCore
import GameController
@preconcurrency import CoreHaptics
import JavaScriptCore

@MainActor
public final class CouchInputManager {
    public typealias MicroNavDirection = CouchKit.MicroNavDirection

    private final class LatchedButtons: @unchecked Sendable {
        private let lock = NSLock()
        private var menu: Set<ObjectIdentifier> = []
        private var select: Set<ObjectIdentifier> = []
        private var playPause: Set<ObjectIdentifier> = []

        func insertMenu(_ key: ObjectIdentifier) {
            lock.lock(); menu.insert(key); lock.unlock()
        }

        func insertSelect(_ key: ObjectIdentifier) {
            lock.lock(); select.insert(key); lock.unlock()
        }

        func insertPlayPause(_ key: ObjectIdentifier) {
            lock.lock(); playPause.insert(key); lock.unlock()
        }

        func intersect(_ live: Set<ObjectIdentifier>) {
            lock.lock()
            menu.formIntersection(live)
            select.formIntersection(live)
            playPause.formIntersection(live)
            lock.unlock()
        }

        func take(_ key: ObjectIdentifier) -> (menu: Bool, select: Bool, playPause: Bool) {
            lock.lock()
            defer { lock.unlock() }
            return (menu.remove(key) != nil, select.remove(key) != nil, playPause.remove(key) != nil)
        }

        func clear() {
            lock.lock()
            menu.removeAll()
            select.removeAll()
            playPause.removeAll()
            lock.unlock()
        }
    }

    private final class HapticEngineStore: @unchecked Sendable {
        var engines: [ObjectIdentifier: CHHapticEngine] = [:]

        func stopAll() {
            let values = Array(engines.values)
            engines.removeAll()
            for eng in values { eng.stop(completionHandler: nil) }
        }
    }

    private struct CachedController {
        let controller: GCController
        let idStr: String
        let stableSlot: Int
        let isMicroGamepad: Bool
        let style: String
        let family: CouchControllerFamily
    }

    private struct SlotMeta: Sendable {
        var connected: Bool = false
        var index: Int = -1
        var id: String = ""
        var mapping: String = "standard"
        var remote: Bool = false
        var isMicroGamepad: Bool = false
        var style: String = "xbox"
        var family: String = CouchControllerFamily.generic.rawValue
    }

    /// Gamepad slots exposed to JS; phone seats are `0..<maxPadSlots`, hardware pads report `maxPadSlots + n`.
    let maxPadSlots: Int
    private static let padSlotStride = 23 // [0]=connected, [1]=index, [2..5]=axes[0..3], [6..22]=buttons[0..16]

    private var controllers: [GCController] = []
    private var extendedControllers: [CachedController] = []
    private var microControllers: [CachedController] = []
    private var extendedSlotById: [ObjectIdentifier: Int] = [:]
    private var slotMeta: [SlotMeta]
    private var remoteRawNames: [String]
    private var remoteFormattedIds: [String]
    private var metaVersion: Int = 1
    private let hapticStore = HapticEngineStore()
    private var hapticEngines: [ObjectIdentifier: CHHapticEngine] {
        get { hapticStore.engines }
        set { hapticStore.engines = newValue }
    }
    private var patternCache: [String: CHHapticPattern] = [:]
    private var microFrameStates: [ObjectIdentifier: CouchMicroPadFrameState] = [:]
    private var frameSeq: UInt64 = 0
    // Siri Remote quick taps (Menu, Select, Play/Pause) can be shorter than a 60fps poll window;
    // `GCMicroGamepad.h` warns that per-frame `isPressed` checks drop them. Each press edge sets a latch
    // here (via `pressedChangedHandler` or UIKit `pressesBegan`), and the first `writeController` poll of
    // a frame clears the latch and caches that frame's sample so multiple `getGamepads()` calls in one tick
    // observe the exact same discrete pulses. The lock covers handlers firing from another queue.
    private let latchedButtons = LatchedButtons()
    public var microNavTuning: CouchMicroNavTuning = .default
    weak var remoteServer: CouchPadServer? {
        didSet { remoteServer?.setExtendedPadCount(extendedControllers.count) }
    }

    init(maxPadSlots: Int = CouchPadConfig.defaultMaxSeats) {
        let n = CouchPadConfig.clampSeats(maxPadSlots)
        self.maxPadSlots = n
        self.slotMeta = Array(repeating: SlotMeta(), count: n)
        self.remoteRawNames = Array(repeating: "", count: n)
        self.remoteFormattedIds = Array(repeating: "", count: n)
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshControllers),
            name: .GCControllerDidConnect, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshControllers),
            name: .GCControllerDidDisconnect, object: nil
        )
        refreshControllersOnMain()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        let store = hapticStore
        if Thread.isMainThread {
            store.stopAll()
        } else {
            DispatchQueue.main.async { store.stopAll() }
        }
        latchedButtons.clear()
    }

    private static func formatId(for c: GCController, fallbackIndex: Int) -> String {
        let vendor = c.vendorName ?? "tvOS Controller \(fallbackIndex)"
        let cat = c.productCategory
        return vendor.localizedCaseInsensitiveContains(cat) ? vendor : "\(vendor) (\(cat))"
    }

    private static func classifyStyle(for c: GCController, isMicro: Bool) -> String {
        if isMicro { return "siri" }
        let combined = ((c.vendorName ?? "") + " " + c.productCategory).lowercased()
        if combined.contains("dualsense") || combined.contains("dualshock") || combined.contains("playstation") || combined.contains("sony") {
            return "ps"
        }
        if combined.contains("nintendo") || combined.contains("joy-con") || combined.contains("switch") || combined.contains("pro controller") {
            return "nintendo"
        }
        if combined.contains("siri") || combined.contains("remote") {
            return "siri"
        }
        return "xbox"
    }

    private static func classifyFamily(for c: GCController, isMicro: Bool) -> CouchControllerFamily {
        let profile: CouchControllerFamily.HardwareProfile?
        if c.extendedGamepad is GCDualSenseGamepad {
            profile = .dualsense
        } else if c.extendedGamepad is GCDualShockGamepad {
            profile = .dualshock
        } else if c.extendedGamepad is GCXboxGamepad {
            profile = .xbox
        } else {
            profile = nil
        }
        return CouchControllerFamily.classify(
            vendorName: c.vendorName,
            productCategory: c.productCategory,
            profile: profile,
            isMicroGamepad: isMicro || (c.extendedGamepad == nil && c.microGamepad != nil),
            isRemote: false
        )
    }

    @objc nonisolated func refreshControllers() {
        if Thread.isMainThread {
            MainActor.assumeIsolated { self.refreshControllersOnMain() }
        } else {
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.refreshControllersOnMain() }
            }
        }
    }

    private func refreshControllersOnMain() {
        let all = GCController.controllers()
        // Prioritize full Extended Gamepads ahead of Siri Remote so Xbox/PS5 controllers automatically take P1/P2.
        let ext = all.filter { $0.extendedGamepad != nil }
        let mic = all.filter { $0.extendedGamepad == nil && $0.microGamepad != nil }
        controllers = ext + mic
        // Preserve stable hardware pad slot IDs across connects/disconnects so removing P1 never moves P2 into P1's seat.
        let liveExtIds = Set(ext.map { ObjectIdentifier($0) })
        extendedSlotById = extendedSlotById.filter { liveExtIds.contains($0.key) }
        var usedExtSlots = Set(extendedSlotById.values)
        var nextExtended: [CachedController] = []
        nextExtended.reserveCapacity(ext.count)
        for c in ext {
            let oid = ObjectIdentifier(c)
            let slot: Int
            if let existing = extendedSlotById[oid] {
                slot = existing
            } else {
                var free = 0
                while usedExtSlots.contains(free) { free += 1 }
                extendedSlotById[oid] = free
                usedExtSlots.insert(free)
                slot = free
            }
            nextExtended.append(CachedController(
                controller: c,
                idStr: Self.formatId(for: c, fallbackIndex: maxPadSlots + slot),
                stableSlot: slot,
                isMicroGamepad: false,
                style: Self.classifyStyle(for: c, isMicro: false),
                family: Self.classifyFamily(for: c, isMicro: false)
            ))
        }
        extendedControllers = nextExtended.sorted { $0.stableSlot < $1.stableSlot }
        microControllers = mic.enumerated().map { (i, c) in
            CachedController(
                controller: c,
                idStr: Self.formatId(for: c, fallbackIndex: i),
                stableSlot: i,
                isMicroGamepad: true,
                style: "siri",
                family: Self.classifyFamily(for: c, isMicro: true)
            )
        }
        remoteServer?.setExtendedPadCount(ext.count)
        // Prune haptic engines for disconnected controllers
        let liveIds = Set(controllers.map { ObjectIdentifier($0) })
        for (k, eng) in hapticEngines where !liveIds.contains(k) {
            eng.stop(completionHandler: nil)
            hapticEngines.removeValue(forKey: k)
        }
        let liveMicIds = Set(mic.map { ObjectIdentifier($0) })
        microFrameStates = microFrameStates.filter { liveMicIds.contains($0.key) }
        latchedButtons.intersect(liveMicIds)
        let latched = latchedButtons
        for c in mic {
            c.microGamepad?.reportsAbsoluteDpadValues = true
            c.microGamepad?.allowsRotation = false
            // Latch quick Siri Remote Menu, Select, and Play/Pause taps so a single-frame poll never drops them.
            let oid = ObjectIdentifier(c)
            c.microGamepad?.buttonMenu.pressedChangedHandler = { _, _, pressed in
                guard pressed else { return }
                latched.insertMenu(oid)
            }
            c.microGamepad?.buttonA.pressedChangedHandler = { _, _, pressed in
                guard pressed else { return }
                latched.insertSelect(oid)
            }
            c.microGamepad?.buttonX.pressedChangedHandler = { _, _, pressed in
                guard pressed else { return }
                latched.insertPlayPause(oid)
            }
        }
        metaVersion &+= 1
    }

    private func engine(for controller: GCController) -> CHHapticEngine? {
        guard let h = controller.haptics else { return nil }
        let key = ObjectIdentifier(controller)
        if let existing = hapticEngines[key] {
            return existing
        }
        guard let created = h.createEngine(withLocality: .default) else { return nil }
        created.playsHapticsOnly = true
        created.isAutoShutdownEnabled = true
        created.resetHandler = { [weak self, weak created] in
            guard let self = self, let eng = created else { return }
            DispatchQueue.main.async { [weak self, weak eng] in
                MainActor.assumeIsolated {
                    guard let self = self, let eng = eng, self.hapticEngines[key] === eng else { return }
                    do {
                        try eng.start()
                    } catch {
                        self.hapticEngines.removeValue(forKey: key)
                    }
                }
            }
        }
        created.stoppedHandler = { [weak self, weak created] _ in
            guard let self = self, let eng = created else { return }
            DispatchQueue.main.async { [weak self, weak eng] in
                MainActor.assumeIsolated {
                    guard let self = self, let eng = eng, self.hapticEngines[key] === eng else { return }
                    self.hapticEngines.removeValue(forKey: key)
                }
            }
        }
        do {
            try created.start()
            hapticEngines[key] = created
            return created
        } catch {
            return nil
        }
    }

    private func playPattern(_ pattern: CHHapticPattern, slot: Int? = nil) {
        guard !extendedControllers.isEmpty else { return }
        for entry in extendedControllers {
            if let target = slot, (maxPadSlots + entry.stableSlot) != target { continue }
            let c = entry.controller
            guard let eng = engine(for: c) else { continue }
            do {
                try eng.start()
                let player = try eng.makePlayer(with: pattern)
                try player.start(atTime: CHHapticTimeImmediate)
            } catch {
                // Engine may have been invalidated after controller reconnect; drop so next call recreates it
                hapticEngines.removeValue(forKey: ObjectIdentifier(c))
            }
        }
    }

    // Native PS5 DualSense / Xbox / DualShock tactile controller rumble via CoreHaptics!
    func rumble(ms: Int, slot: Int? = nil) {
        guard !extendedControllers.isEmpty else { return }
        let clamped = max(5, min(220, ms))
        let cacheKey = "ms_\(clamped)"
        if let cached = patternCache[cacheKey] {
            playPattern(cached, slot: slot)
            return
        }
        let intensity = Float(min(1.0, max(0.28, Double(clamped) / 30.0)))
        let sharpness: Float = clamped <= 10 ? 0.85 : clamped >= 24 ? 0.35 : 0.62
        let duration = max(0.045, min(0.26, Double(clamped) / 120.0))
        var evs: [CHHapticEvent] = [
            CHHapticEvent(
                eventType: .hapticTransient,
                parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: min(1.0, intensity * 1.05)),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: min(1.0, sharpness + 0.15))
                ],
                relativeTime: 0
            )
        ]
        if clamped >= 10 {
            evs.append(
                CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity * 0.88),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness * 0.7)
                    ],
                    relativeTime: 0.01,
                    duration: duration
                )
            )
        }
        if let pat = try? CHHapticPattern(events: evs, parameters: []) {
            if patternCache.count < 48 { patternCache[cacheKey] = pat }
            playPattern(pat, slot: slot)
        }
    }

    public struct HapticStep: Sendable {
        public let continuous: Bool
        public let intensity: Float
        public let sharpness: Float
        public let relativeTime: TimeInterval
        public let duration: TimeInterval

        public static func transient(intensity: Float, sharpness: Float, at time: TimeInterval = 0) -> HapticStep {
            HapticStep(continuous: false, intensity: intensity, sharpness: sharpness, relativeTime: time, duration: 0)
        }
        public static func continuous(intensity: Float, sharpness: Float, at time: TimeInterval, duration: TimeInterval) -> HapticStep {
            HapticStep(continuous: true, intensity: intensity, sharpness: sharpness, relativeTime: time, duration: duration)
        }
    }

    public var customHapticPresets: [String: [HapticStep]] = [:]

    // Multi-layered CoreHaptics impact signatures on PS5 DualSense / Xbox controllers.
    func rumblePattern(kind: String, slot: Int? = nil) {
        guard !extendedControllers.isEmpty else { return }
        if let cached = patternCache[kind] {
            playPattern(cached, slot: slot)
            return
        }
        let steps: [HapticStep]
        if let custom = customHapticPresets[kind] {
            steps = custom
        } else {
            switch kind {
            case "heavy", "impact":
                steps = [
                    .transient(intensity: 1.0, sharpness: 0.85, at: 0),
                    .continuous(intensity: 0.92, sharpness: 0.30, at: 0.01, duration: 0.20)
                ]
            case "medium":
                steps = [
                    .transient(intensity: 0.82, sharpness: 0.80, at: 0),
                    .continuous(intensity: 0.55, sharpness: 0.45, at: 0.01, duration: 0.09)
                ]
            case "light":
                steps = [
                    .transient(intensity: 0.55, sharpness: 0.75, at: 0)
                ]
            case "success":
                steps = [
                    .continuous(intensity: 0.85, sharpness: 0.45, at: 0, duration: 0.14),
                    .transient(intensity: 0.80, sharpness: 0.78, at: 0.18)
                ]
            case "error":
                steps = [
                    .transient(intensity: 0.65, sharpness: 0.85, at: 0),
                    .transient(intensity: 0.65, sharpness: 0.85, at: 0.09)
                ]
            default:
                rumble(ms: 20, slot: slot)
                return
            }
        }
        let evs: [CHHapticEvent] = steps.map { s in
            let params = [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: s.intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: s.sharpness)
            ]
            return s.continuous
                ? CHHapticEvent(eventType: .hapticContinuous, parameters: params, relativeTime: s.relativeTime, duration: s.duration)
                : CHHapticEvent(eventType: .hapticTransient, parameters: params, relativeTime: s.relativeTime)
        }
        if let pat = try? CHHapticPattern(events: evs, parameters: []) {
            patternCache[kind] = pat
            playPattern(pat, slot: slot)
        }
    }

    /// Advances the frame sequence so multiple `navigator.getGamepads()` calls within one frame share
    /// the same discrete Siri Remote pulses and quick-tap latches instead of double-consuming them.
    func beginFrame() {
        frameSeq &+= 1
        if frameSeq == 0 { frameSeq = 1 }
    }

    /// Snapshot of active extended-gamepad buttons/axes used by `CouchTVMenuPressFilter`.
    var extendedPressState: CouchTVExtendedPressState {
        var state = CouchTVExtendedPressState()
        for entry in extendedControllers {
            guard let gp = entry.controller.extendedGamepad else { continue }
            if gp.dpad.up.isPressed || gp.dpad.down.isPressed || gp.dpad.left.isPressed || gp.dpad.right.isPressed {
                state.dpadPressed = true
            }
            if abs(gp.leftThumbstick.xAxis.value) > 0.25 || abs(gp.leftThumbstick.yAxis.value) > 0.25 {
                state.leftThumbstickActive = true
            }
            if gp.buttonA.isPressed { state.buttonAPressed = true }
            if gp.buttonB.isPressed { state.buttonBPressed = true }
            if gp.buttonX.isPressed { state.buttonXPressed = true }
            if gp.buttonMenu.isPressed { state.buttonMenuPressed = true }
        }
        return state
    }

    /// Enqueue a crisp 1-frame discrete D-pad pulse for physical Siri Remote clickpad ring presses.
    /// UIPress events carry no controller identity, so presses route to the primary Siri Remote.
    /// Ignored when an extended gamepad's D-pad (or left stick during UIKit focus mode) is active.
    func triggerMicroNav(_ direction: MicroNavDirection, includeThumbstickGuard: Bool = false) {
        guard let primary = microControllers.first else { return }
        let ext = extendedPressState
        if ext.dpadPressed || (includeThumbstickGuard && ext.leftThumbstickActive) {
            return
        }
        let key = ObjectIdentifier(primary.controller)
        microFrameStates[key, default: CouchMicroPadFrameState()]
            .nav.enqueueRingPress(direction, now: CACurrentMediaTime(), tuning: microNavTuning)
    }

    /// True when any connected extended gamepad (DualSense/Xbox/MFi) currently has its B / Circle button held.
    var isExtendedBButtonPressed: Bool {
        extendedPressState.buttonBPressed
    }

    /// Latch a 1-frame Select (buttonA) pulse from UIKit `pressesBegan` unless an extended gamepad A is pressed.
    func triggerMicroSelect() {
        guard let primary = microControllers.first, !extendedPressState.buttonAPressed else { return }
        latchedButtons.insertSelect(ObjectIdentifier(primary.controller))
    }

    /// Latch a 1-frame Play/Pause (buttonX) pulse from UIKit `pressesBegan` unless an extended gamepad X is pressed.
    func triggerMicroPlayPause() {
        guard let primary = microControllers.first, !extendedPressState.buttonXPressed else { return }
        latchedButtons.insertPlayPause(ObjectIdentifier(primary.controller))
    }

    /// Latch a 1-frame Menu (buttonMenu) pulse from UIKit `pressesBegan` when in-game (`controllerUserInteractionEnabled == false`),
    /// unless an extended gamepad B or Menu is pressed. Covers Simulator, CEC, and Control Center remotes.
    func triggerMicroMenu() {
        let ext = extendedPressState
        guard let primary = microControllers.first, !ext.buttonBPressed, !ext.buttonMenuPressed else { return }
        latchedButtons.insertMenu(ObjectIdentifier(primary.controller))
    }

    @inline(__always)
    private func writeController(_ entry: CachedController, index: Int, into base: UnsafeMutablePointer<Double>) {
        let c = entry.controller
        base[0] = 1.0
        base[1] = Double(index)
        if let gp = c.extendedGamepad {
            // Standard W3C Gamepad mapping matching src/input/input.ts
            base[2] = Double(gp.leftThumbstick.xAxis.value)
            base[3] = Double(-gp.leftThumbstick.yAxis.value)
            base[4] = Double(gp.rightThumbstick.xAxis.value)
            base[5] = Double(-gp.rightThumbstick.yAxis.value)

            base[6]  = gp.buttonA.isPressed ? 1.0 : 0.0
            base[7]  = gp.buttonB.isPressed ? 1.0 : 0.0
            base[8]  = gp.buttonX.isPressed ? 1.0 : 0.0
            base[9]  = gp.buttonY.isPressed ? 1.0 : 0.0
            base[10] = gp.leftShoulder.isPressed ? 1.0 : 0.0
            base[11] = gp.rightShoulder.isPressed ? 1.0 : 0.0
            base[12] = Double(gp.leftTrigger.value)
            base[13] = Double(gp.rightTrigger.value)
            base[14] = (gp.buttonOptions?.isPressed ?? false) ? 1.0 : 0.0
            base[15] = gp.buttonMenu.isPressed ? 1.0 : 0.0
            base[16] = (gp.leftThumbstickButton?.isPressed ?? false) ? 1.0 : 0.0
            base[17] = (gp.rightThumbstickButton?.isPressed ?? false) ? 1.0 : 0.0
            base[18] = gp.dpad.up.isPressed ? 1.0 : 0.0
            base[19] = gp.dpad.down.isPressed ? 1.0 : 0.0
            base[20] = gp.dpad.left.isPressed ? 1.0 : 0.0
            base[21] = gp.dpad.right.isPressed ? 1.0 : 0.0
            base[22] = (gp.buttonHome?.isPressed ?? false) ? 1.0 : 0.0
        } else if let mp = c.microGamepad {
            // Apple TV Siri Remote mapping:
            // Continuous axes[0..1] stay raw for analog steering games (e.g. skating).
            // Discrete D-pad buttons[12..15] use relative touch-delta swipes + physical clickpad ring pulses
            // so thumb-down position never misfires a direction and swipes step 1 button cleanly.
            let x = Double(mp.dpad.xAxis.value)
            let y = Double(-mp.dpad.yAxis.value)
            base[2]  = x
            base[3]  = y
            base[4]  = 0.0
            base[5]  = 0.0
            let key = ObjectIdentifier(c)
            var state = microFrameStates[key] ?? CouchMicroPadFrameState()
            let sample = state.sample(
                frameSeq: frameSeq,
                x: x,
                y: y,
                now: CACurrentMediaTime(),
                liveSelect: mp.buttonA.isPressed,
                livePlayPause: mp.buttonX.isPressed,
                liveMenu: mp.buttonMenu.isPressed,
                consumeLatches: { latchedButtons.take(key) },
                tuning: microNavTuning
            )
            microFrameStates[key] = state
            base[6]  = sample.select ? 1.0 : 0.0
            base[7]  = 0.0
            base[8]  = sample.playPause ? 1.0 : 0.0
            base[9]  = 0.0
            base[10] = 0.0
            base[11] = 0.0
            base[12] = 0.0
            base[13] = 0.0
            base[14] = 0.0
            base[15] = sample.menu ? 1.0 : 0.0
            base[16] = 0.0
            base[17] = 0.0
            base[18] = sample.nav == .up ? 1.0 : 0.0
            base[19] = sample.nav == .down ? 1.0 : 0.0
            base[20] = sample.nav == .left ? 1.0 : 0.0
            base[21] = sample.nav == .right ? 1.0 : 0.0
            base[22] = 0.0
        } else {
            for k in 2..<Self.padSlotStride { base[k] = 0.0 }
        }
    }

    @inline(__always)
    private func writeCouchPad(_ r: CouchPadState, into base: UnsafeMutablePointer<Double>) {
        base[0] = 1.0
        base[1] = Double(r.slot)
        base[2] = r.mx
        base[3] = r.my
        base[4] = r.rx
        base[5] = r.ry
        let m = r.buttonsMask
        // Bitmask matches W3C Gamepad buttons 0..16
        for i in 0..<17 {
            base[6 + i] = (m & (1 << i)) != 0 ? 1.0 : 0.0
        }
    }

    @inline(__always)
    private func updateSlotMeta(_ outSlot: Int, connected: Bool, index: Int, id: String, remote: Bool, isMicroGamepad: Bool, style: String, family: String) {
        var cur = slotMeta[outSlot]
        if cur.connected != connected || cur.index != index || cur.remote != remote || cur.id != id || cur.isMicroGamepad != isMicroGamepad || cur.style != style || cur.family != family {
            cur.connected = connected
            cur.index = index
            cur.id = id
            cur.mapping = "standard"
            cur.remote = remote
            cur.isMicroGamepad = isMicroGamepad
            cur.style = style
            cur.family = family
            slotMeta[outSlot] = cur
            metaVersion &+= 1
        }
    }

    private func writePads(into dst: UnsafeMutablePointer<Double>) -> Int {
        let remotes = remoteServer?.activePads(frame: frameSeq) ?? [:]
        let layout = CouchTVPadSeatLayout(
            maxPadSlots: maxPadSlots,
            extendedStableSlots: extendedControllers.map(\.stableSlot),
            remoteSlots: Set(remotes.keys),
            microCount: microControllers.count
        )
        for assignment in layout.assignments {
            let outSlot = assignment.outSlot
            let base = dst + outSlot * Self.padSlotStride
            switch assignment.source {
            case let .extended(ordinal, _):
                let entry = extendedControllers[ordinal]
                writeController(entry, index: assignment.gamepadIndex, into: base)
                updateSlotMeta(outSlot, connected: true, index: assignment.gamepadIndex, id: entry.idStr, remote: false, isMicroGamepad: entry.isMicroGamepad, style: entry.style, family: entry.family.rawValue)
            case let .phone(slot):
                guard let r = remotes[slot] else { continue }
                if remoteRawNames[slot] != r.name || remoteFormattedIds[slot].isEmpty {
                    remoteRawNames[slot] = r.name
                    remoteFormattedIds[slot] = "Phone (\(r.name))"
                }
                writeCouchPad(r, into: base)
                updateSlotMeta(outSlot, connected: true, index: assignment.gamepadIndex, id: remoteFormattedIds[slot], remote: true, isMicroGamepad: false, style: "phone", family: CouchControllerFamily.generic.rawValue)
            case let .micro(ordinal):
                let entry = microControllers[ordinal]
                writeController(entry, index: assignment.gamepadIndex, into: base)
                updateSlotMeta(outSlot, connected: true, index: assignment.gamepadIndex, id: entry.idStr, remote: false, isMicroGamepad: true, style: "siri", family: entry.family.rawValue)
            }
        }
        // Drop buffered ring presses, touch anchors, and latched button taps for any unseated Siri Remote
        // so stale presses never fire late when a seat later opens.
        for (ordinal, entry) in microControllers.enumerated() where !layout.seatedMicroOrdinals.contains(ordinal) {
            let key = ObjectIdentifier(entry.controller)
            microFrameStates[key]?.reset()
            _ = latchedButtons.take(key)
        }
        // Zero any remaining disconnected slots in place.
        var outSlot = layout.assignments.count
        while outSlot < self.maxPadSlots {
            let base = dst + outSlot * Self.padSlotStride
            for k in 0..<Self.padSlotStride { base[k] = 0.0 }
            updateSlotMeta(outSlot, connected: false, index: -1, id: "", remote: false, isMicroGamepad: false, style: "xbox", family: CouchControllerFamily.generic.rawValue)
            outSlot += 1
        }
        return metaVersion
    }

    func install(into jsCtx: JSContext) {
        // Zero-allocation per-frame gamepad poll writing maxPadSlots x 23 doubles directly into JS Float64Array.
        // Query byteOffset/byteLength BEFORE obtaining rawPtr (JSC invalidates temporary pointers across API calls).
        let pollPadsFn: @convention(block) (JSValue) -> Int = { [weak self, weak jsCtx] arrVal in
            guard let ctxRef = jsCtx?.jsGlobalContextRef,
                  JSValueGetTypedArrayType(ctxRef, arrVal.jsValueRef, nil) == kJSTypedArrayTypeFloat64Array,
                  let objRef = JSValueToObject(ctxRef, arrVal.jsValueRef, nil) else { return 0 }
            let byteOff = JSObjectGetTypedArrayByteOffset(ctxRef, objRef, nil)
            let byteLen = JSObjectGetTypedArrayByteLength(ctxRef, objRef, nil)
            let rawPtr = JSObjectGetTypedArrayBytesPtr(ctxRef, objRef, nil)
            return MainActor.assumeIsolated {
                guard let self = self else { return 0 }
                let neededBytes = self.maxPadSlots * Self.padSlotStride * MemoryLayout<Double>.stride
                guard byteLen >= neededBytes, let rawPtr else { return 0 }
                let dst = rawPtr.advanced(by: byteOff).assumingMemoryBound(to: Double.self)
                return self.writePads(into: dst)
            }
        }
        jsCtx.setObject(pollPadsFn, forKeyedSubscript: "__CK_POLL_PADS" as NSString)
        let padCount = maxPadSlots
        let maxPadsFn: @convention(block) () -> Int = { padCount }
        jsCtx.setObject(maxPadsFn, forKeyedSubscript: "__CK_MAX_PADS" as NSString)

        // Lightweight metadata snapshot called from JS only when metaVersion changes (connect/disconnect/rename).
        let getPadMetaFn: @convention(block) () -> [[String: Any]] = { [weak self] in
            let meta = MainActor.assumeIsolated { self?.slotMeta ?? [] }
            return meta.map { m in
                [
                    "id": m.id,
                    "mapping": m.mapping,
                    "remote": m.remote,
                    "isMicroGamepad": m.isMicroGamepad,
                    "style": m.style,
                    "family": m.family
                ]
            }
        }
        jsCtx.setObject(getPadMetaFn, forKeyedSubscript: "__CK_GET_PAD_META" as NSString)

        let padUrlFn: @convention(block) () -> String = { [weak self] in
            MainActor.assumeIsolated { self?.remoteServer?.joinURL() ?? "" }
        }
        jsCtx.setObject(padUrlFn, forKeyedSubscript: "__CK_PAD_URL" as NSString)
    }
}
#endif
