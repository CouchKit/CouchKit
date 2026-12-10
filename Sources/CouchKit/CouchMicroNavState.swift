import Foundation

public enum MicroNavDirection: Equatable, Sendable {
    case up, down, left, right
}

/// Tuning for Siri Remote discrete navigation. All times are in seconds; distances are in
/// normalized clickpad units (-1...1 per axis).
public struct CouchMicroNavTuning: Equatable, Sendable {
    /// Touch magnitude at or below which the thumb is considered lifted.
    public var deadzone: Double
    /// Minimum dominant-axis travel from the anchor to emit a swipe step.
    public var swipeThreshold: Double
    /// Dominant axis must exceed the other axis by this factor (rejects diagonal wobble).
    public var axisDominance: Double
    /// Minimum time between consecutive swipe steps during one continuous drag.
    public var repeatCooldown: Double
    /// On thumb lift, the cooldown reference is pulled back by this amount so quick re-flicks register.
    public var liftCooldownCredit: Double
    /// After a ring press, touch swipes are ignored for this long.
    public var ringSuppressTouchWindow: Double
    /// After a touch swipe, ring presses are ignored for this long.
    public var swipeSuppressRingWindow: Double
    /// Maximum buffered ring presses awaiting dispatch.
    public var maxQueueDepth: Int

    public init(
        deadzone: Double = 0.02,
        swipeThreshold: Double = 0.45,
        axisDominance: Double = 1.4,
        repeatCooldown: Double = 0.17,
        liftCooldownCredit: Double = 0.09,
        ringSuppressTouchWindow: Double = 0.24,
        swipeSuppressRingWindow: Double = 0.20,
        maxQueueDepth: Int = 2
    ) {
        self.deadzone = deadzone
        self.swipeThreshold = swipeThreshold
        self.axisDominance = axisDominance
        self.repeatCooldown = repeatCooldown
        self.liftCooldownCredit = liftCooldownCredit
        self.ringSuppressTouchWindow = ringSuppressTouchWindow
        self.swipeSuppressRingWindow = swipeSuppressRingWindow
        self.maxQueueDepth = maxQueueDepth
    }

    public static let `default` = CouchMicroNavTuning()
    public static let snappy = CouchMicroNavTuning(swipeThreshold: 0.36, repeatCooldown: 0.13)
}

/// Per-controller discrete navigation state for a Siri Remote clickpad.
///
/// Combines physical clickpad-ring presses (buffered) with relative touch-delta swipes:
/// the first touch sample only anchors, so thumb-down position never emits a direction.
public struct CouchMicroNavState: Equatable, Sendable {
    public private(set) var queuedNav: [MicroNavDirection] = []
    public private(set) var touchActive = false
    private var anchorX = 0.0
    private var anchorY = 0.0
    /// Time of the last emitted touch swipe; drives ring-press suppression.
    private var lastSwipeTime = -Double.infinity
    /// Reference time for drag repeat cooldown; credited backwards on thumb lift.
    private var cooldownReference = -Double.infinity
    private var suppressTouchUntil = -Double.infinity

    public init() {}

    /// Buffers a clickpad-ring press. Returns `true` if the press was queued.
    @discardableResult
    public mutating func enqueueRingPress(_ dir: MicroNavDirection, now: Double, tuning: CouchMicroNavTuning = .default) -> Bool {
        guard now - lastSwipeTime >= tuning.swipeSuppressRingWindow else { return false }
        suppressTouchUntil = now + tuning.ringSuppressTouchWindow
        touchActive = false
        guard queuedNav.count < tuning.maxQueueDepth else { return false }
        queuedNav.append(dir)
        return true
    }

    /// Advances one frame with the current clickpad sample. Returns at most one direction.
    public mutating func poll(x: Double, y: Double, now: Double, tuning: CouchMicroNavTuning = .default) -> MicroNavDirection? {
        if !queuedNav.isEmpty {
            return queuedNav.removeFirst()
        }
        if hypot(x, y) <= tuning.deadzone {
            if touchActive {
                touchActive = false
                cooldownReference = min(cooldownReference, now - tuning.liftCooldownCredit)
            }
            return nil
        }
        guard now >= suppressTouchUntil else { return nil }
        guard touchActive else {
            touchActive = true
            anchorX = x
            anchorY = y
            return nil
        }
        guard now - cooldownReference >= tuning.repeatCooldown else { return nil }

        let dx = x - anchorX
        let dy = y - anchorY
        let ax = abs(dx)
        let ay = abs(dy)
        let dir: MicroNavDirection
        if ax >= tuning.swipeThreshold && ax >= ay * tuning.axisDominance {
            dir = dx > 0 ? .right : .left
        } else if ay >= tuning.swipeThreshold && ay >= ax * tuning.axisDominance {
            dir = dy > 0 ? .down : .up
        } else {
            return nil
        }
        anchorX = x
        anchorY = y
        lastSwipeTime = now
        cooldownReference = now
        return dir
    }

    public mutating func clearQueue() {
        queuedNav.removeAll(keepingCapacity: true)
    }

    /// Clears buffered ring presses, active touch anchor, and swipe/ring suppression timers
    /// (e.g. when a Siri Remote loses its seat so stale state never fires when re-seated).
    public mutating func reset() {
        queuedNav.removeAll(keepingCapacity: true)
        touchActive = false
        anchorX = 0.0
        anchorY = 0.0
        lastSwipeTime = -Double.infinity
        cooldownReference = -Double.infinity
        suppressTouchUntil = -Double.infinity
    }
}

/// Snapshot of one frame's discrete Siri Remote inputs (latched buttons + 1-frame nav pulse).
struct CouchMicroFrameSample: Equatable, Sendable {
    let select: Bool
    let playPause: Bool
    let menu: Bool
    let nav: MicroNavDirection?

    init(select: Bool, playPause: Bool, menu: Bool, nav: MicroNavDirection?) {
        self.select = select
        self.playPause = playPause
        self.menu = menu
        self.nav = nav
    }
}

/// Combines `CouchMicroNavState` with per-frame snapshot caching so multiple `navigator.getGamepads()`
/// calls within the same frame see identical discrete nav pulses and latched button taps.
struct CouchMicroPadFrameState: Equatable, Sendable {
    var nav = CouchMicroNavState()
    private var cachedFrameSeq: UInt64 = 0
    private var cachedSample: CouchMicroFrameSample?

    init() {}

    /// Advances discrete nav and consumes quick-tap latches once per `frameSeq` (when `frameSeq > 0`).
    /// Subsequent polls during the same `frameSeq` return the cached sample without double-consuming.
    mutating func sample(
        frameSeq: UInt64,
        x: Double,
        y: Double,
        now: Double,
        liveSelect: Bool,
        livePlayPause: Bool,
        liveMenu: Bool,
        consumeLatches: () -> (menu: Bool, select: Bool, playPause: Bool),
        tuning: CouchMicroNavTuning = .default
    ) -> CouchMicroFrameSample {
        if frameSeq > 0, cachedFrameSeq == frameSeq, let existing = cachedSample {
            return existing
        }
        let latched = consumeLatches()
        let dir = nav.poll(x: x, y: y, now: now, tuning: tuning)
        let result = CouchMicroFrameSample(
            select: liveSelect || latched.select,
            playPause: livePlayPause || latched.playPause,
            menu: liveMenu || latched.menu,
            nav: dir
        )
        if frameSeq > 0 {
            cachedFrameSeq = frameSeq
            cachedSample = result
        } else {
            cachedFrameSeq = 0
            cachedSample = nil
        }
        return result
    }

    mutating func reset() {
        nav.reset()
        cachedFrameSeq = 0
        cachedSample = nil
    }
}
