/// One finger on one trackpad.
public struct FingerKey: Equatable, Sendable {
    public var device, id: Int
    public init(device: Int, id: Int) { (self.device, self.id) = (device, id) }
}

/// Which finger owns the track slider, and how its slide ends. A slide that is
/// cancelled or stopped stays over until every finger has lifted.
public struct SlideGesture: Sendable {
    public enum Step: Equatable, Sendable { case begin, move, commit, cancel }
    private enum State: Sendable { case idle, sliding(FingerKey, Edge), over }
    private var state = State.idle

    public init() {}

    public var sliding: Bool { if case .sliding = state { true } else { false } }

    /// `owned` is the track slider the one finger down belongs to, if the pad is on.
    public mutating func frame(_ fingers: [FingerKey], owned: Edge?) -> [Step] {
        switch state {
        case .idle:
            guard fingers.count == 1, let owned else { return [] }
            state = .sliding(fingers[0], owned)
            return [.begin, .move]
        case .sliding(let finger, let edge):
            if fingers.count > 1 {
                state = .over
                return [.cancel]
            }
            // Lifted: go there. A different finger waits for its own frame.
            if fingers.first != finger {
                state = .idle
                return [.commit]
            }
            if owned != edge {
                state = .over
                return [.cancel]
            }
            return [.move]
        case .over:
            if fingers.isEmpty { state = .idle }
            return []
        }
    }

    /// The pad went off or the item changed, with the finger perhaps still down.
    /// `seek` only when the user let go of the activation key.
    public mutating func stop(seek: Bool) -> [Step] {
        guard sliding else { return [] }
        state = .over
        return [seek ? .commit : .cancel]
    }

    /// The trackpad went away: no lift will ever come.
    public mutating func reset() -> [Step] {
        let was = sliding
        state = .idle
        return was ? [.cancel] : []
    }
}

/// A slide along the track: the finger moves an offset from where playback is,
/// slowly for fine steps and quickly to get further. Positions are seconds; the
/// finger is 0..1 of the pad.
public struct Scrub: Equatable, Sendable {
    /// Seek while the finger is still down, instead of once when it lifts.
    public static let seekWhileSliding = false
    /// Movement through the track between haptic ticks.
    public static let tickEvery = 5.0
    /// Less than this is not worth a seek.
    public static let leastSeek = 1.0

    public let duration: Double
    public private(set) var target = 0.0
    /// The finger has left the dead zone a resting finger stays in.
    public private(set) var moved = false
    private var offset = 0.0
    private var x, time, speed, travelled: Double
    private let start: Double

    public init(duration: Double, x: Double, at time: Double) {
        self.duration = duration
        (self.x, self.start, self.time, speed, travelled) = (x, x, time, 0, 0)
    }

    /// Short of the very end, which would skip to the next item.
    private var end: Double { max(duration - 1, 0) }

    public var worthSeeking: Bool { abs(offset) >= Self.leastSeek }

    /// What a full-width slide covers at normal speed.
    public static func span(_ duration: Double) -> Double { min(max(duration * 0.4, 30), 900) }

    /// By finger speed in pad widths a second.
    static func gain(_ speed: Double) -> Double {
        switch speed {
        case ..<0.1: 0.2
        case ..<0.5: 0.2 + (speed - 0.1) * 2
        case ..<2: 1 + (speed - 0.5)
        default: 2.5
        }
    }

    /// Follows the finger; `live` is where playback is now. True when a haptic
    /// tick is due: every few seconds of the track, and on reaching either end.
    public mutating func move(to newX: Double, at now: Double, live: Double) -> Bool {
        var dx = newX - x
        let dt = min(max(now - time, 0.004), 0.2)
        // Smoothed: frames are a few milliseconds apart and jitter.
        speed += 0.35 * (abs(dx) / dt - speed)
        (x, time) = (newX, now)
        if !moved {
            let out = abs(newX - start) - TapRecognizer.maxMovement
            moved = out > 0
            // Only what is past the dead zone counts.
            dx = moved ? (newX > start ? out : -out) : 0
        }
        let before = offset, was = target
        offset += dx * Self.span(duration) * Self.gain(speed)
        offset = min(max(offset, min(-live, 0)), max(end - live, 0))
        target = min(max(live + offset, 0), end)
        travelled += abs(offset - before)
        let reachedEnd = offset != before && target != was && (target == 0 || target == end)
        guard travelled >= Self.tickEvery || reachedEnd else { return false }
        travelled = 0
        return true
    }
}

/// After a seek the player reports its old position for a while; until it
/// reports one near the target, or for this long at most, the target is shown.
public struct SeekHold: Equatable, Sendable {
    public static let limit = 2.0, near = 2.0

    private let item: String
    private let target, duration, since, speed: Double

    /// `speed` is zero while paused.
    public init(item: String, target: Double, duration: Double, speed: Double, at now: Double) {
        (self.item, self.target, self.duration, self.speed, since) = (item, target, duration, speed, now)
    }

    /// The position to show, or nil once the report can be trusted or the item
    /// is another one.
    public func shows(item current: String, reported: Double?, at now: Double) -> Double? {
        let expected = min(target + max(now - since, 0) * speed, duration)
        if current != item || now - since >= Self.limit { return nil }
        if let reported, abs(reported - expected) <= Self.near { return nil }
        return expected
    }
}
