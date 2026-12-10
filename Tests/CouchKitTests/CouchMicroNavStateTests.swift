import XCTest
@testable import CouchKit

final class CouchMicroNavStateTests: XCTestCase {
    private let frame = 1.0 / 60.0

    /// Drags linearly from `from` to `to` over `frames` samples starting at `start`, collecting emitted directions.
    private func drag(
        _ s: inout CouchMicroNavState,
        from: (Double, Double), to: (Double, Double),
        frames: Int, start: Double, tuning: CouchMicroNavTuning = .default
    ) -> [MicroNavDirection] {
        var out: [MicroNavDirection] = []
        for i in 0...frames {
            let t = Double(i) / Double(frames)
            let x = from.0 + (to.0 - from.0) * t
            let y = from.1 + (to.1 - from.1) * t
            if let d = s.poll(x: x, y: y, now: start + Double(i) * frame, tuning: tuning) { out.append(d) }
        }
        return out
    }

    func testThumbDownAtAnyQuadrantEmitsNothing() {
        let points: [(Double, Double)] = [(0.9, 0), (-0.9, 0), (0, 0.9), (0, -0.9), (0.7, 0.7), (-0.7, -0.7), (0.7, -0.7), (-0.7, 0.7)]
        for p in points {
            var s = CouchMicroNavState()
            XCTAssertNil(s.poll(x: p.0, y: p.1, now: 10.0), "thumb-down at \(p) misfired")
            XCTAssertNil(s.poll(x: p.0, y: p.1, now: 10.5), "resting thumb at \(p) misfired")
            XCTAssertTrue(s.touchActive)
        }
    }

    func testCleanSwipesEmitExactlyOneStep() {
        let cases: [((Double, Double), (Double, Double), MicroNavDirection)] = [
            ((-0.3, 0.1), (0.3, 0.1), .right),
            ((0.3, 0.1), (-0.3, 0.1), .left),
            ((0.1, -0.3), (0.1, 0.3), .down),
            ((0.1, 0.3), (0.1, -0.3), .up),
        ]
        for (from, to, expected) in cases {
            var s = CouchMicroNavState()
            XCTAssertEqual(drag(&s, from: from, to: to, frames: 6, start: 1.0), [expected])
        }
    }

    func testSwipeThroughDeadCenterReadsAsLiftAndReanchors() {
        // The clickpad reports exact center as (0, 0), indistinguishable from a lifted thumb.
        var s = CouchMicroNavState()
        XCTAssertEqual(drag(&s, from: (-0.3, 0), to: (0.3, 0), frames: 6, start: 1.0), [])
    }

    func testDiagonalWobbleEmitsNothing() {
        var s = CouchMicroNavState()
        // ax = 0.5, ay = 0.45: both over threshold but neither axis dominates by 1.4x.
        XCTAssertEqual(drag(&s, from: (-0.25, -0.2), to: (0.25, 0.25), frames: 8, start: 1.0), [])
    }

    func testSubThresholdDriftEmitsNothing() {
        var s = CouchMicroNavState()
        XCTAssertEqual(drag(&s, from: (0.1, 0.1), to: (0.5, 0.1), frames: 30, start: 1.0), [])
    }

    func testContinuousDragRespectsRepeatCooldown() {
        var s = CouchMicroNavState()
        XCTAssertNil(s.poll(x: -0.9, y: 0, now: 1.0))
        XCTAssertEqual(s.poll(x: -0.4, y: 0, now: 1.02), .right)
        // Another full threshold of travel inside the cooldown is held back.
        XCTAssertNil(s.poll(x: 0.1, y: 0, now: 1.10))
        // Once the cooldown elapses, the accumulated travel from the last anchor fires.
        XCTAssertEqual(s.poll(x: 0.1, y: 0, now: 1.20), .right)
    }

    func testThumbLiftReanchorsAndAllowsQuickConsecutiveFlicks() {
        var s = CouchMicroNavState()
        XCTAssertNil(s.poll(x: -0.3, y: 0, now: 0.00))
        XCTAssertEqual(s.poll(x: 0.3, y: 0, now: 0.05), .right)
        XCTAssertNil(s.poll(x: 0, y: 0, now: 0.08))
        XCTAssertFalse(s.touchActive)
        // New thumb-down anchors at its own position rather than the previous anchor.
        XCTAssertNil(s.poll(x: -0.3, y: 0, now: 0.10))
        // 0.12s after the first flick: inside the raw 0.17 cooldown, but the lift credit lets it through.
        XCTAssertEqual(s.poll(x: 0.3, y: 0, now: 0.17), .right)

        var noLift = CouchMicroNavState()
        XCTAssertNil(noLift.poll(x: -0.3, y: 0, now: 0.00))
        XCTAssertEqual(noLift.poll(x: 0.3, y: 0, now: 0.05), .right)
        XCTAssertNil(noLift.poll(x: 0.9, y: 0, now: 0.17), "without a lift the drag cooldown still applies")
    }

    func testRingPressSuppressesSubsequentTouchSwipe() {
        var s = CouchMicroNavState()
        XCTAssertNil(s.poll(x: -0.3, y: 0, now: 1.0))
        XCTAssertTrue(s.enqueueRingPress(.right, now: 1.01))
        XCTAssertFalse(s.touchActive)
        XCTAssertEqual(s.poll(x: -0.3, y: 0, now: 1.02), .right)
        // The click's own thumb motion inside the suppression window must not double-step.
        XCTAssertNil(s.poll(x: 0.0, y: 0, now: 1.05))
        XCTAssertNil(s.poll(x: 0.4, y: 0, now: 1.10))
        XCTAssertNil(s.poll(x: 0.9, y: 0, now: 1.20))
        // After the window, the next sample only anchors (no stale delta from before the click).
        XCTAssertNil(s.poll(x: 0.9, y: 0, now: 1.26))
        XCTAssertTrue(s.touchActive)
        XCTAssertEqual(s.poll(x: 0.3, y: 0, now: 1.30), .left)
    }

    func testTouchSwipeSuppressesSubsequentRingPress() {
        var s = CouchMicroNavState()
        XCTAssertNil(s.poll(x: -0.3, y: 0, now: 1.0))
        XCTAssertEqual(s.poll(x: 0.3, y: 0, now: 1.05), .right)
        XCTAssertFalse(s.enqueueRingPress(.right, now: 1.15))
        XCTAssertTrue(s.queuedNav.isEmpty)
        XCTAssertNil(s.poll(x: 0.3, y: 0, now: 1.16))
        XCTAssertTrue(s.enqueueRingPress(.right, now: 1.26))
        XCTAssertEqual(s.poll(x: 0.3, y: 0, now: 1.27), .right)
    }

    func testRingQueueEmitsOnePerFrameAndCapsDepth() {
        var s = CouchMicroNavState()
        XCTAssertTrue(s.enqueueRingPress(.up, now: 1.0))
        XCTAssertTrue(s.enqueueRingPress(.left, now: 1.001))
        XCTAssertFalse(s.enqueueRingPress(.down, now: 1.002))
        XCTAssertEqual(s.queuedNav, [.up, .left])
        XCTAssertEqual(s.poll(x: 0, y: 0, now: 1.01), .up)
        XCTAssertEqual(s.poll(x: 0, y: 0, now: 1.02), .left)
        XCTAssertNil(s.poll(x: 0, y: 0, now: 1.03))
    }

    func testIndependentStatesNeverInterfere() {
        var a = CouchMicroNavState()
        var b = CouchMicroNavState()
        XCTAssertTrue(a.enqueueRingPress(.up, now: 1.0))
        XCTAssertTrue(b.queuedNav.isEmpty)

        XCTAssertNil(b.poll(x: -0.3, y: 0, now: 1.01))
        XCTAssertEqual(b.poll(x: 0.3, y: 0, now: 1.03), .right, "a's ring suppression must not leak into b")
        XCTAssertTrue(a.enqueueRingPress(.down, now: 1.04), "b's swipe must not suppress a's ring press")

        XCTAssertEqual(a.poll(x: 0, y: 0, now: 1.05), .up)
        XCTAssertEqual(a.poll(x: 0, y: 0, now: 1.06), .down)
        XCTAssertNil(b.poll(x: 0.3, y: 0, now: 1.06))
    }

    func testSnappyTuningLowersThresholdAndCooldown() {
        XCTAssertEqual(CouchMicroNavTuning.snappy.swipeThreshold, 0.36)
        XCTAssertEqual(CouchMicroNavTuning.snappy.repeatCooldown, 0.13)
        XCTAssertEqual(CouchMicroNavTuning.snappy.deadzone, CouchMicroNavTuning.default.deadzone)
        XCTAssertEqual(CouchMicroNavTuning.snappy.maxQueueDepth, CouchMicroNavTuning.default.maxQueueDepth)

        var std = CouchMicroNavState()
        var snap = CouchMicroNavState()
        XCTAssertEqual(drag(&std, from: (-0.2, 0.1), to: (0.2, 0.1), frames: 4, start: 1.0), [])
        XCTAssertEqual(drag(&snap, from: (-0.2, 0.1), to: (0.2, 0.1), frames: 4, start: 1.0, tuning: .snappy), [.right])

        var s = CouchMicroNavState()
        XCTAssertNil(s.poll(x: -0.9, y: 0, now: 1.0, tuning: .snappy))
        XCTAssertEqual(s.poll(x: -0.5, y: 0, now: 1.01, tuning: .snappy), .right)
        XCTAssertNil(s.poll(x: -0.1, y: 0, now: 1.13, tuning: .snappy))
        XCTAssertEqual(s.poll(x: -0.1, y: 0, now: 1.15, tuning: .snappy), .right)
    }

    func testClearQueueDropsStaleBufferedPresses() {
        var s = CouchMicroNavState()
        s.enqueueRingPress(.left, now: 1.0)
        s.enqueueRingPress(.left, now: 1.01)
        s.clearQueue()
        XCTAssertTrue(s.queuedNav.isEmpty)
        XCTAssertNil(s.poll(x: 0, y: 0, now: 1.02))
        XCTAssertTrue(s.enqueueRingPress(.right, now: 1.03))
        XCTAssertEqual(s.poll(x: 0, y: 0, now: 1.04), .right)
    }

    func testBackwardsCompatibleTypealias() {
        #if os(tvOS)
        let d: CouchInputManager.MicroNavDirection = .up
        XCTAssertEqual(d, MicroNavDirection.up)
        #endif
    }

    func testResetClearsQueueTouchAnchorAndSuppression() {
        var s = CouchMicroNavState()
        XCTAssertNil(s.poll(x: -0.4, y: 0, now: 1.0))
        XCTAssertTrue(s.touchActive)
        XCTAssertTrue(s.enqueueRingPress(.right, now: 1.05))
        XCTAssertFalse(s.queuedNav.isEmpty)

        s.reset()
        XCTAssertTrue(s.queuedNav.isEmpty)
        XCTAssertFalse(s.touchActive)
        // Immediately after reset, ring suppression is gone so a new touch anchors cleanly without misfiring.
        XCTAssertNil(s.poll(x: 0.4, y: 0, now: 1.06))
        XCTAssertTrue(s.touchActive)
        XCTAssertEqual(s.poll(x: -0.2, y: 0, now: 1.08), .left)
    }

    func testMicroPadFrameStateCachesDiscretePulsesAcrossSameFramePolls() {
        var state = CouchMicroPadFrameState()
        XCTAssertTrue(state.nav.enqueueRingPress(.down, now: 1.0))
        XCTAssertTrue(state.nav.enqueueRingPress(.right, now: 1.01))

        var pending = (menu: true, select: true, playPause: true)
        var consumeCount = 0
        func consume() -> (menu: Bool, select: Bool, playPause: Bool) {
            consumeCount += 1
            let out = pending
            pending = (false, false, false)
            return out
        }

        // First poll in frame 1 (e.g. lobby.update()) consumes latches and pops `.down`.
        let first = state.sample(
            frameSeq: 1, x: 0, y: 0, now: 1.02,
            liveSelect: false, livePlayPause: false, liveMenu: false,
            consumeLatches: consume
        )
        XCTAssertEqual(first, CouchMicroFrameSample(select: true, playPause: true, menu: true, nav: .down))
        XCTAssertEqual(consumeCount, 1)

        // Second poll in the SAME frame (e.g. game loop navigator.getGamepads()) sees the exact same snapshot.
        let second = state.sample(
            frameSeq: 1, x: 0, y: 0, now: 1.02,
            liveSelect: false, livePlayPause: false, liveMenu: false,
            consumeLatches: consume
        )
        XCTAssertEqual(second, first)
        XCTAssertEqual(consumeCount, 1, "same-frame poll must not double-consume latches or nav queue")

        // Next frame (frame 2) clears the 1-frame latches and pops the second queued ring press `.right`.
        let frame2 = state.sample(
            frameSeq: 2, x: 0, y: 0, now: 1.04,
            liveSelect: false, livePlayPause: false, liveMenu: false,
            consumeLatches: consume
        )
        XCTAssertEqual(frame2, CouchMicroFrameSample(select: false, playPause: false, menu: false, nav: .right))
        XCTAssertEqual(consumeCount, 2)

        // Reset drops cached sample and queue.
        state.reset()
        let frame2AfterReset = state.sample(
            frameSeq: 2, x: 0, y: 0, now: 1.04,
            liveSelect: false, livePlayPause: false, liveMenu: false,
            consumeLatches: consume
        )
        XCTAssertEqual(frame2AfterReset, CouchMicroFrameSample(select: false, playPause: false, menu: false, nav: nil))
    }

    func testMicroPadFrameStateOutsideFrameLoopPollsFresh() {
        var state = CouchMicroPadFrameState()
        XCTAssertTrue(state.nav.enqueueRingPress(.up, now: 1.0))
        var latchedMenu = true
        let s1 = state.sample(
            frameSeq: 0, x: 0, y: 0, now: 1.01,
            liveSelect: false, livePlayPause: false, liveMenu: false,
            consumeLatches: {
                let m = latchedMenu; latchedMenu = false
                return (m, false, false)
            }
        )
        let s2 = state.sample(
            frameSeq: 0, x: 0, y: 0, now: 1.02,
            liveSelect: false, livePlayPause: false, liveMenu: false,
            consumeLatches: { (false, false, false) }
        )
        XCTAssertEqual(s1, CouchMicroFrameSample(select: false, playPause: false, menu: true, nav: .up))
        XCTAssertEqual(s2, CouchMicroFrameSample(select: false, playPause: false, menu: false, nav: nil))
    }

    func testTVPadSeatLayoutPriorityAndSiriHandoff() {
        // Solo Siri Remote takes slot 0.
        let solo = CouchTVPadSeatLayout(maxPadSlots: 4, extendedStableSlots: [], remoteSlots: [], microCount: 1)
        XCTAssertEqual(solo.assignments, [.init(outSlot: 0, gamepadIndex: 0, source: .micro(ordinal: 0))])
        XCTAssertEqual(solo.seatedMicroOrdinals, [0])

        // Phone joins server slot 0 -> Phone takes outSlot 0 (index 0), Siri shifts to outSlot 1 (index 1).
        let withPhone = CouchTVPadSeatLayout(maxPadSlots: 4, extendedStableSlots: [], remoteSlots: [0], microCount: 1)
        XCTAssertEqual(withPhone.assignments, [
            .init(outSlot: 0, gamepadIndex: 0, source: .phone(slot: 0)),
            .init(outSlot: 1, gamepadIndex: 1, source: .micro(ordinal: 0)),
        ])
        XCTAssertEqual(withPhone.seatedMicroOrdinals, [0])

        // Extended gamepad joins while phone holds slot 0 -> Extended gets index 4, Phone keeps 0, Siri takes 1.
        let mixed = CouchTVPadSeatLayout(maxPadSlots: 4, extendedStableSlots: [0], remoteSlots: [0], microCount: 1)
        XCTAssertEqual(mixed.assignments, [
            .init(outSlot: 0, gamepadIndex: 4, source: .extended(ordinal: 0, stableSlot: 0)),
            .init(outSlot: 1, gamepadIndex: 0, source: .phone(slot: 0)),
            .init(outSlot: 2, gamepadIndex: 1, source: .micro(ordinal: 0)),
        ])
        XCTAssertEqual(mixed.seatedMicroOrdinals, [0])

        // Full table (4 phones) -> Siri Remote is cleanly unseated.
        let full = CouchTVPadSeatLayout(maxPadSlots: 4, extendedStableSlots: [], remoteSlots: [0, 1, 2, 3], microCount: 1)
        XCTAssertEqual(full.assignments.count, 4)
        XCTAssertTrue(full.seatedMicroOrdinals.isEmpty)

        // Phone 1 leaves leaving gap [0, 2, 3] -> Siri Remote steps into free slot 1 with unique index.
        let gap = CouchTVPadSeatLayout(maxPadSlots: 4, extendedStableSlots: [], remoteSlots: [0, 2, 3], microCount: 1)
        XCTAssertEqual(gap.assignments.last, .init(outSlot: 3, gamepadIndex: 1, source: .micro(ordinal: 0)))
        XCTAssertEqual(Set(gap.assignments.map(\.gamepadIndex)).count, 4)
    }

    func testTVMenuPressFilterPreventsMidPressHomeExitAndGuardsExtendedControllers() {
        var filter = CouchTVMenuPressFilter()

        // 1. In-game Menu press (controllerUserInteractionEnabled == false) latches Siri Menu and swallows release,
        // even if JS flips setMenuExitsApp(true) before the user lifts their thumb.
        XCTAssertEqual(
            filter.handleBegan(.menu, controllerUserInteractionEnabled: false, extended: .init()),
            .microMenu
        )
        XCTAssertTrue(filter.swallowingMenuPress)
        XCTAssertTrue(filter.shouldSwallowMenuEndOrCancel(), "release of in-game Menu press must be swallowed")
        XCTAssertFalse(filter.swallowingMenuPress)

        // 2. Subsequent fresh Menu press on root menu (controllerUserInteractionEnabled == true) exits to Home.
        XCTAssertEqual(
            filter.handleBegan(.menu, controllerUserInteractionEnabled: true, extended: .init()),
            .forwardToSuper
        )
        XCTAssertFalse(filter.shouldSwallowMenuEndOrCancel())

        // 3. Extended gamepad B/Circle on root menu never exits app and never latches Siri Menu.
        XCTAssertEqual(
            filter.handleBegan(.menu, controllerUserInteractionEnabled: true, extended: .init(buttonBPressed: true)),
            .swallow
        )
        XCTAssertTrue(filter.shouldSwallowMenuEndOrCancel())

        // 4. Extended gamepad Menu in-game is swallowed without double-firing onto Siri Remote.
        XCTAssertEqual(
            filter.handleBegan(.menu, controllerUserInteractionEnabled: false, extended: .init(buttonMenuPressed: true)),
            .swallow
        )
        XCTAssertTrue(filter.shouldSwallowMenuEndOrCancel())

        // 5. Select and Play/Pause route to Siri Remote unless extended A/X is pressed.
        XCTAssertEqual(filter.handleBegan(.select, controllerUserInteractionEnabled: false, extended: .init()), .microSelect)
        XCTAssertEqual(filter.handleBegan(.select, controllerUserInteractionEnabled: true, extended: .init(buttonAPressed: true)), .swallow)
        XCTAssertEqual(filter.handleBegan(.playPause, controllerUserInteractionEnabled: false, extended: .init()), .microPlayPause)
        XCTAssertEqual(filter.handleBegan(.playPause, controllerUserInteractionEnabled: true, extended: .init(buttonXPressed: true)), .swallow)

        // 6. Extended D-pad always guards ring nav; extended left thumbstick only guards during UIKit focus mode.
        XCTAssertEqual(filter.handleBegan(.rightArrow, controllerUserInteractionEnabled: false, extended: .init(dpadPressed: true)), .swallow)
        XCTAssertEqual(filter.handleBegan(.rightArrow, controllerUserInteractionEnabled: false, extended: .init(leftThumbstickActive: true)), .microNav(.right))
        XCTAssertEqual(filter.handleBegan(.rightArrow, controllerUserInteractionEnabled: true, extended: .init(leftThumbstickActive: true)), .swallow)

        // 7. Backgrounding clears in-flight swallow flag so a dropped pressesEnded never traps the user.
        _ = filter.handleBegan(.menu, controllerUserInteractionEnabled: false, extended: .init())
        XCTAssertTrue(filter.swallowingMenuPress)
        filter.resetForBackground()
        XCTAssertFalse(filter.swallowingMenuPress)
    }
}
