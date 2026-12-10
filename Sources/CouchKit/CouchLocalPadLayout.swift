import Foundation

/// Gamepad layout for hosts that put one local virtual pad (the macOS preview keyboard) ahead of phones.
///
/// Keeps the tvOS identity contract: a phone's `Gamepad.index` is its 0-based server seat, the same number
/// `onPadMessage`, `sendToPad`, and `getPadProfile` use. Local pads get indices at `maxSeats` and above, like
/// tvOS extended gamepads, so they never collide with a phone seat. Array positions stay packed.
public struct CouchLocalPadLayout: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        /// Value reported as `Gamepad.index`.
        public let index: Int
        /// Server seat for a phone, or `nil` for the local pad.
        public let remoteSlot: Int?
        public let id: String
        public let isMicroGamepad: Bool
        public let style: String

        public init(
            index: Int,
            remoteSlot: Int?,
            id: String,
            isMicroGamepad: Bool = false,
            style: String? = nil
        ) {
            self.index = index
            self.remoteSlot = remoteSlot
            self.id = id
            self.isMicroGamepad = isMicroGamepad
            self.style = style ?? (remoteSlot != nil ? "phone" : (isMicroGamepad ? "siri" : "xbox"))
        }
    }

    public let entries: [Entry]

    /// Local extended pads reserve server seats so phones are seated after them and the server reports `full` when
    /// every `navigator.getGamepads()` position is taken.
    public static let localPadCount = 1

    public init(
        remotes: [Int: CouchPadState],
        maxSeats: Int,
        localId: String = "Mac Keyboard",
        localIsMicroGamepad: Bool = false,
        localStyle: String? = nil
    ) {
        let capacity = max(1, maxSeats)
        let resolvedStyle = localStyle ?? (localIsMicroGamepad ? "siri" : "xbox")
        if localIsMicroGamepad {
            // Mirror tvOS Siri Remote priority: connected phones claim their server seats first,
            // and the local Siri Remote fills the lowest free seat (or steps aside when all seats are full).
            var out: [Entry] = []
            var takenSlots: Set<Int> = []
            for slot in remotes.keys.sorted() where out.count < capacity {
                guard let pad = remotes[slot], pad.connected else { continue }
                takenSlots.insert(slot)
                out.append(Entry(index: slot, remoteSlot: slot, id: "Phone (\(pad.name))", isMicroGamepad: false, style: "phone"))
            }
            if out.count < capacity,
               let freeSlot = (0..<capacity).first(where: { !takenSlots.contains($0) }) {
                out.append(Entry(index: freeSlot, remoteSlot: nil, id: localId, isMicroGamepad: true, style: resolvedStyle))
            }
            entries = out
        } else {
            var out = [Entry(index: capacity, remoteSlot: nil, id: localId, isMicroGamepad: false, style: resolvedStyle)]
            for slot in remotes.keys.sorted() where out.count < capacity {
                guard let pad = remotes[slot], pad.connected else { continue }
                out.append(Entry(index: slot, remoteSlot: slot, id: "Phone (\(pad.name))", isMicroGamepad: false, style: "phone"))
            }
            entries = out
        }
    }
}
