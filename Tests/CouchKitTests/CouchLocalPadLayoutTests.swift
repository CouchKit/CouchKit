import XCTest
@testable import CouchKit

final class CouchLocalPadLayoutTests: XCTestCase {
    private func phone(_ slot: Int, _ name: String) -> CouchPadState {
        CouchPadState(slot: slot, connected: true, name: name)
    }

    func testPhoneIndexIsItsServerSeatSoPrivateMessagesRouteCorrectly() {
        let layout = CouchLocalPadLayout(remotes: [1: phone(1, "Ada"), 2: phone(2, "Milo")], maxSeats: 4)
        XCTAssertEqual(layout.entries.map(\.index), [4, 1, 2])
        XCTAssertEqual(layout.entries.map(\.remoteSlot), [nil, 1, 2])
        XCTAssertEqual(layout.entries.map(\.id), ["Mac Keyboard", "Phone (Ada)", "Phone (Milo)"])
    }

    func testSeatGapKeepsEachPhonesIdentity() {
        // Seat 2 disconnected: positions pack, but seat 3 must still report index 3, not 2.
        let layout = CouchLocalPadLayout(remotes: [1: phone(1, "Ada"), 3: phone(3, "Nora")], maxSeats: 4)
        XCTAssertEqual(layout.entries.map(\.index), [4, 1, 3])
    }

    func testLocalPadNeverCollidesWithAPhoneSeat() {
        for seats in 1...16 {
            let remotes = Dictionary(uniqueKeysWithValues: (0..<seats).map { ($0, phone($0, "P\($0)")) })
            let layout = CouchLocalPadLayout(remotes: remotes, maxSeats: seats)
            let indices = layout.entries.map(\.index)
            XCTAssertEqual(Set(indices).count, indices.count, "duplicate Gamepad.index with \(seats) seats")
            XCTAssertEqual(layout.entries.first?.index, seats)
        }
    }

    func testCapsAtMaxSeatsPositionsAndSkipsDisconnected() {
        var remotes = Dictionary(uniqueKeysWithValues: (0..<4).map { ($0, phone($0, "P\($0)")) })
        remotes[1]?.connected = false
        let layout = CouchLocalPadLayout(remotes: remotes, maxSeats: 3)
        XCTAssertEqual(layout.entries.count, 3)
        XCTAssertEqual(layout.entries.map(\.remoteSlot), [nil, 0, 2])
    }

    func testLayoutEqualityDetectsRenamesForMetadataRefresh() {
        let a = CouchLocalPadLayout(remotes: [1: phone(1, "Ada")], maxSeats: 4)
        let b = CouchLocalPadLayout(remotes: [1: phone(1, "Ada L.")], maxSeats: 4)
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a, CouchLocalPadLayout(remotes: [1: phone(1, "Ada")], maxSeats: 4))
    }

    func testSiriModeHandsOffSeatToPhonesAndReportsMetadataParity() {
        let solo = CouchLocalPadLayout(remotes: [:], maxSeats: 4, localId: "Siri Remote", localIsMicroGamepad: true)
        XCTAssertEqual(solo.entries.count, 1)
        XCTAssertEqual(solo.entries[0].index, 0)
        XCTAssertNil(solo.entries[0].remoteSlot)
        XCTAssertTrue(solo.entries[0].isMicroGamepad)
        XCTAssertEqual(solo.entries[0].style, "siri")

        // Phone joins seat 0 -> phone takes index 0, Siri Remote moves to index 1.
        let withPhone = CouchLocalPadLayout(
            remotes: [0: phone(0, "Ada")],
            maxSeats: 4,
            localId: "Siri Remote",
            localIsMicroGamepad: true
        )
        XCTAssertEqual(withPhone.entries.map(\.index), [0, 1])
        XCTAssertEqual(withPhone.entries.map(\.isMicroGamepad), [false, true])
        XCTAssertEqual(withPhone.entries.map(\.style), ["phone", "siri"])

        // When all seats are taken by phones, Siri Remote steps aside cleanly.
        let full = CouchLocalPadLayout(
            remotes: [0: phone(0, "Ada"), 1: phone(1, "Milo")],
            maxSeats: 2,
            localId: "Siri Remote",
            localIsMicroGamepad: true
        )
        XCTAssertEqual(full.entries.map(\.index), [0, 1])
        XCTAssertEqual(full.entries.map(\.isMicroGamepad), [false, false])
        XCTAssertEqual(full.entries.map(\.style), ["phone", "phone"])
    }
}
