import Foundation

/// Something with a length that is part of the way through: a song or a timer.
public struct RunningTime: Equatable, Sendable {
    public let total: Double
    /// Seconds in, as of `epoch`.
    private let elapsed, epoch: Double
    /// Zero while paused.
    private let speed: Double

    /// Ticks land just after a whole second, so that second counts as reached.
    private static let slack = 0.02

    public init(total: Double, elapsed: Double, at epoch: Double, speed: Double) {
        (self.total, self.elapsed, self.epoch, self.speed) = (total, elapsed, epoch, speed)
    }

    public func elapsed(at now: Double) -> Double {
        min(max(elapsed + max(now - epoch, 0) * speed, 0), total)
    }

    public func fraction(at now: Double) -> Double { total > 0 ? elapsed(at: now) / total : 0 }

    /// Whole seconds in and left. They change together and add up to the length.
    public func shown(at now: Double) -> (elapsed: Double, left: Double) {
        let length = total.rounded(.down)
        let whole = min((elapsed(at: now) + Self.slack).rounded(.down), length)
        return (whole, length - whole)
    }

    /// When to draw again: as the shown second changes, at most `perSecond` times
    /// a second, until the end. Nil when nothing moves.
    public func ticks(from now: Double, perSecond: Double = 1) -> (first: Double, every: Double, end: Double)? {
        let position = elapsed(at: now)
        guard speed > 0, position < total else { return nil }
        let next = ((position + Self.slack) * perSecond).rounded(.down) + 1
        return (now + (next / perSecond - position) / speed + Self.slack / 2, max(1, 1 / speed) / perSecond,
                now + (total - position) / speed + 1)
    }
}

extension NowPlaying {
    /// Nil when it has no length or position: a live stream, for one.
    public func running(at now: Double) -> RunningTime? {
        guard let duration, let position = position(at: now) else { return nil }
        return RunningTime(total: duration, elapsed: position, at: now,
                           speed: playing && timestampEpochMicros != nil ? speed : 0)
    }
}
