import Foundation

/// Canonical hardware controller family exposed as `Gamepad.family` and `CouchKit.gamepadFamily(slot?)`.
public enum CouchControllerFamily: String, CaseIterable, Sendable, Equatable {
    case dualsense = "dualsense"
    case dualshock = "dualshock"
    case xbox = "xbox"
    case `switch` = "switch"
    case siriRemote = "siri_remote"
    case keyboard = "keyboard"
    case generic = "generic"

    /// Typed `GCController` extended-gamepad profile hint (`GCDualSenseGamepad`, `GCDualShockGamepad`, `GCXboxGamepad`).
    public enum HardwareProfile: Sendable, Equatable {
        case dualsense
        case dualshock
        case xbox
    }

    private static func isHexDigit(_ u: UInt8) -> Bool {
        (u >= 48 && u <= 57) || (u >= 97 && u <= 102)
    }

    private static func isAsciiWhitespace(_ u: UInt8) -> Bool {
        u == 32 || u == 9 || u == 10 || u == 13
    }

    private static func isBoundaryBefore(_ u: UInt8) -> Bool {
        isAsciiWhitespace(u) || u == 40 // '('
    }

    private static func isBoundaryAfter(_ u: UInt8) -> Bool {
        isAsciiWhitespace(u) || u == 41 || u == 45 // ')', '-'
    }

    private static func isLabeledFieldBoundaryAfter(_ u: UInt8) -> Bool {
        isAsciiWhitespace(u) || u == 41 || u == 44 || u == 59 || u == 45 // ')', ',', ';', '-'
    }

    private static func parseHexUInt16(_ bytes: [UInt8], start: Int, count: Int) -> UInt16? {
        guard count >= 1 && count <= 4 else { return nil }
        var val: UInt16 = 0
        for i in start..<(start + count) {
            let b = bytes[i]
            let digit: UInt16
            if b >= 48 && b <= 57 {
                digit = UInt16(b - 48)
            } else if b >= 97 && b <= 102 {
                digit = UInt16(b - 97 + 10)
            } else {
                return nil
            }
            val = (val << 4) | digit
        }
        return val
    }

    private static func parseLabeledHexField(_ bytes: [UInt8], label: [UInt8]) -> UInt16? {
        let n = bytes.count
        let m = label.count
        guard n > m else { return nil }
        var i = 0
        while i + m <= n {
            if i == 0 || isBoundaryBefore(bytes[i - 1]) || bytes[i - 1] == 44 || bytes[i - 1] == 59 {
                var matched = true
                for k in 0..<m where bytes[i + k] != label[k] {
                    matched = false
                    break
                }
                if matched {
                    var j = i + m
                    while j < n && isAsciiWhitespace(bytes[j]) { j += 1 }
                    if j + 1 < n && bytes[j] == 48 && bytes[j + 1] == 120 { // "0x"
                        j += 2
                    }
                    let hexStart = j
                    while j < n && isHexDigit(bytes[j]) { j += 1 }
                    let hexLen = j - hexStart
                    if hexLen >= 1 && hexLen <= 4 && (j == n || isLabeledFieldBoundaryAfter(bytes[j])) {
                        return parseHexUInt16(bytes, start: hexStart, count: hexLen)
                    }
                }
            }
            i += 1
        }
        return nil
    }

    /// Parses structured USB VID/PID pairs from labeled (`Vendor: 054c Product: 0ce6`) or
    /// Firefox-style hyphenated (`054c-0ce6-...` / `54c-df2-...`) controller ID strings.
    private static func parseUsbIds(from lowercased: String) -> (vid: UInt16?, pid: UInt16?) {
        let bytes = Array(lowercased.utf8)
        let labeledVid = parseLabeledHexField(bytes, label: Array("vendor:".utf8))
        let labeledPid = parseLabeledHexField(bytes, label: Array("product:".utf8))
        if labeledVid != nil || labeledPid != nil {
            return (labeledVid, labeledPid)
        }
        let n = bytes.count
        var i = 0
        while i < n {
            if i == 0 || isBoundaryBefore(bytes[i - 1]) {
                let vStart = i
                var j = i
                while j < n && isHexDigit(bytes[j]) { j += 1 }
                let vLen = j - vStart
                if (vLen == 3 || vLen == 4), j < n, bytes[j] == 45 { // '-'
                    let pStart = j + 1
                    var k = pStart
                    while k < n && isHexDigit(bytes[k]) { k += 1 }
                    let pLen = k - pStart
                    if (pLen == 3 || pLen == 4), (k == n || isBoundaryAfter(bytes[k])) {
                        return (
                            parseHexUInt16(bytes, start: vStart, count: vLen),
                            parseHexUInt16(bytes, start: pStart, count: pLen)
                        )
                    }
                }
            }
            i += 1
        }
        return (nil, nil)
    }

    /// Pure deterministic controller family classifier shared across tvOS `CouchInputManager`, desktop hosts, and tests.
    public static func classify(
        id: String? = nil,
        vendorName: String? = nil,
        productCategory: String? = nil,
        profile: HardwareProfile? = nil,
        isMicroGamepad: Bool = false,
        isRemote: Bool = false
    ) -> CouchControllerFamily {
        if isRemote {
            return .generic
        }
        if isMicroGamepad {
            return .siriRemote
        }
        if let profile {
            switch profile {
            case .dualsense: return .dualsense
            case .dualshock: return .dualshock
            case .xbox: return .xbox
            }
        }

        let parts = [id, vendorName, productCategory]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let s = parts.joined(separator: " ").lowercased()
        let usb = parseUsbIds(from: s)

        func matchesToken(_ pattern: String) -> Bool {
            s.range(of: "(?:^|[^a-z0-9])(?:\(pattern))(?![a-z0-9])", options: .regularExpression) != nil
        }

        // DualSense must precede DualShock / PlayStation / Sony / Sony VID (0x054c).
        if s.contains("dualsense")
            || s.contains("dual sense")
            || matchesToken(#"ps5|playstation\s*(?:\(r\)|®)?\s*5"#)
            || (usb.vid == 0x054c && (usb.pid == 0x0ce6 || usb.pid == 0x0df2))
        {
            return .dualsense
        }

        if s.contains("dualshock")
            || s.contains("dual shock")
            || matchesToken("ps[34]")
            || s.contains("playstation")
            || s.contains("sony")
            || usb.vid == 0x054c
        {
            return .dualshock
        }

        if s.contains("xbox")
            || s.contains("x-box")
            || s.contains("xinput")
            || usb.vid == 0x045e
        {
            return .xbox
        }

        if s.contains("nintendo")
            || s.contains("switch")
            || s.contains("joy-con")
            || s.contains("joycon")
            || s.contains("pro controller")
            || usb.vid == 0x057e
        {
            return .switch
        }

        if matchesToken("siri")
            || s.contains("apple tv remote")
            || s.contains("apple remote")
            || s.contains("tv remote")
            || s.contains("control center remote")
            || s.contains("microgamepad")
        {
            return .siriRemote
        }

        if s.contains("keyboard") {
            return .keyboard
        }

        return .generic
    }
}

/// Pure seat-priority router shared by tvOS `CouchInputManager` and cross-platform tests.
///
/// Priority matches the tvOS contract:
/// 1. Extended gamepads (Xbox / DualSense / MFi) take the first slots with stable `maxPadSlots + stableSlot` indices.
/// 2. Connected phones follow in ascending server-slot order, keeping their 0-based server slot as `Gamepad.index`.
/// 3. Siri Remote(s) fill remaining free slots in `extendedCount..<maxPadSlots` and step aside when phones claim them.
struct CouchTVPadSeatLayout: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        case extended(ordinal: Int, stableSlot: Int)
        case phone(slot: Int)
        case micro(ordinal: Int)
    }

    struct Assignment: Equatable, Sendable {
        /// Packed output position in `0..<maxPadSlots`.
        let outSlot: Int
        /// Value exposed as `Gamepad.index`.
        let gamepadIndex: Int
        let source: Source

        init(outSlot: Int, gamepadIndex: Int, source: Source) {
            self.outSlot = outSlot
            self.gamepadIndex = gamepadIndex
            self.source = source
        }
    }

    let assignments: [Assignment]
    let seatedMicroOrdinals: Set<Int>

    init(
        maxPadSlots: Int,
        extendedStableSlots: [Int],
        remoteSlots: Set<Int>,
        microCount: Int
    ) {
        let cap = max(1, maxPadSlots)
        var out: [Assignment] = []
        out.reserveCapacity(cap)
        var seatedMicro: Set<Int> = []

        let extendedCount = min(extendedStableSlots.count, cap)
        for i in 0..<extendedCount {
            let stableSlot = extendedStableSlots[i]
            out.append(Assignment(
                outSlot: out.count,
                gamepadIndex: cap + stableSlot,
                source: .extended(ordinal: i, stableSlot: stableSlot)
            ))
        }

        if !remoteSlots.isEmpty {
            for slot in 0..<cap where remoteSlots.contains(slot) {
                guard out.count < cap else { break }
                out.append(Assignment(
                    outSlot: out.count,
                    gamepadIndex: slot,
                    source: .phone(slot: slot)
                ))
            }
        }

        if out.count < cap && microCount > 0 {
            var micIdx = 0
            for slot in extendedCount..<cap where !remoteSlots.contains(slot) {
                guard micIdx < microCount && out.count < cap else { break }
                out.append(Assignment(
                    outSlot: out.count,
                    gamepadIndex: slot,
                    source: .micro(ordinal: micIdx)
                ))
                seatedMicro.insert(micIdx)
                micIdx += 1
            }
        }

        self.assignments = out
        self.seatedMicroOrdinals = seatedMicro
    }
}

/// Platform-neutral representation of tvOS `UIPress.PressType` handled by `CouchGameViewController`.
enum CouchTVPressKind: Equatable, Sendable {
    case upArrow
    case downArrow
    case leftArrow
    case rightArrow
    case select
    case playPause
    case menu
    case other
}

/// Snapshot of active extended-gamepad controls used to prevent UIKit press double-fires on the Siri Remote.
struct CouchTVExtendedPressState: Equatable, Sendable {
    var dpadPressed: Bool
    var leftThumbstickActive: Bool
    var buttonAPressed: Bool
    var buttonBPressed: Bool
    var buttonXPressed: Bool
    var buttonMenuPressed: Bool

    init(
        dpadPressed: Bool = false,
        leftThumbstickActive: Bool = false,
        buttonAPressed: Bool = false,
        buttonBPressed: Bool = false,
        buttonXPressed: Bool = false,
        buttonMenuPressed: Bool = false
    ) {
        self.dpadPressed = dpadPressed
        self.leftThumbstickActive = leftThumbstickActive
        self.buttonAPressed = buttonAPressed
        self.buttonBPressed = buttonBPressed
        self.buttonXPressed = buttonXPressed
        self.buttonMenuPressed = buttonMenuPressed
    }
}

enum CouchTVPressAction: Equatable, Sendable {
    case microNav(MicroNavDirection)
    case microSelect
    case microPlayPause
    case microMenu
    case swallow
    case forwardToSuper
}

/// Pure tvOS `UIPress` routing and Menu/Back swallow state machine for `CouchGameViewController`.
///
/// Guarantees:
/// - Clickpad ring arrows, Select, Play/Pause, and in-game Menu latch onto the primary Siri Remote
///   while suppressing double-fires when an extended gamepad is driving the same UIKit press.
/// - Extended gamepad B/Circle never exits the app even when `controllerUserInteractionEnabled == true`.
/// - An in-game Menu press (`controllerUserInteractionEnabled == false`) swallows both press and release,
///   so calling `CouchKit.setMenuExitsApp(true)` while Menu is still held never bounces straight to tvOS Home.
struct CouchTVMenuPressFilter: Equatable, Sendable {
    private(set) var swallowingMenuPress = false

    init() {}

    mutating func handleBegan(
        _ press: CouchTVPressKind,
        controllerUserInteractionEnabled: Bool,
        extended: CouchTVExtendedPressState
    ) -> CouchTVPressAction {
        switch press {
        case .upArrow:
            return shouldIgnoreMicroNav(controllerUserInteractionEnabled: controllerUserInteractionEnabled, extended: extended)
                ? .swallow : .microNav(.up)
        case .downArrow:
            return shouldIgnoreMicroNav(controllerUserInteractionEnabled: controllerUserInteractionEnabled, extended: extended)
                ? .swallow : .microNav(.down)
        case .leftArrow:
            return shouldIgnoreMicroNav(controllerUserInteractionEnabled: controllerUserInteractionEnabled, extended: extended)
                ? .swallow : .microNav(.left)
        case .rightArrow:
            return shouldIgnoreMicroNav(controllerUserInteractionEnabled: controllerUserInteractionEnabled, extended: extended)
                ? .swallow : .microNav(.right)
        case .select:
            return extended.buttonAPressed ? .swallow : .microSelect
        case .playPause:
            return extended.buttonXPressed ? .swallow : .microPlayPause
        case .menu:
            if extended.buttonBPressed {
                swallowingMenuPress = true
                return .swallow
            }
            if !controllerUserInteractionEnabled {
                swallowingMenuPress = true
                return extended.buttonMenuPressed ? .swallow : .microMenu
            }
            swallowingMenuPress = false
            return .forwardToSuper
        case .other:
            return .forwardToSuper
        }
    }

    /// Returns `true` when the matching `.menu` end/cancel event must be swallowed rather than forwarded to `super`.
    mutating func shouldSwallowMenuEndOrCancel() -> Bool {
        guard swallowingMenuPress else { return false }
        swallowingMenuPress = false
        return true
    }

    mutating func resetForBackground() {
        swallowingMenuPress = false
    }

    private func shouldIgnoreMicroNav(
        controllerUserInteractionEnabled: Bool,
        extended: CouchTVExtendedPressState
    ) -> Bool {
        if extended.dpadPressed { return true }
        if controllerUserInteractionEnabled && extended.leftThumbstickActive { return true }
        return false
    }
}
