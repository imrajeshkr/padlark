/// A countdown on whatever clock the caller keeps: the app uses one that runs
/// through sleep and ignores changes to the date.
public struct Countdown: Equatable, Sendable {
    public static let longest = 24.0 * 3600

    /// What is written down, so it carries on across a restart: the date it
    /// ends, or what is left while paused.
    public struct Saved: Codable, Equatable, Sendable {
        var endDate: Double?
        var left: Double
        /// Missing in what older versions wrote.
        var total: Double?
    }

    /// When it ends; nil while paused.
    public private(set) var endsAt: Double?
    private var left: Double
    /// What it was set to, for showing how far along it is.
    public private(set) var total: Double

    public init(seconds: Double, at now: Double) {
        left = seconds.isFinite ? min(max(seconds, 1), Self.longest) : 1
        total = left
        endsAt = now + left
    }

    public func saved(at now: Double, date: Double) -> Saved {
        Saved(endDate: endsAt.map { date + ($0 - now) }, left: left, total: total)
    }

    public init(_ saved: Saved, at now: Double, date: Double) {
        let bounded = saved.left.isFinite ? min(max(saved.left, 1), Self.longest) : 1
        left = bounded
        // Whole seconds, so the time left reads the same everywhere it is shown.
        total = (saved.total.map { $0.isFinite ? min(max($0, bounded), Self.longest) : bounded } ?? bounded)
            .rounded(.up)
        // A date set back cannot make it longer than it was.
        endsAt = saved.endDate.map { now + min($0 - date, bounded) }
    }

    /// How long ago it ended, if it has.
    public func overdue(at now: Double) -> Double? { endsAt.flatMap { now >= $0 ? now - $0 : nil } }

    public var paused: Bool { endsAt == nil }
    public func remaining(at now: Double) -> Double { endsAt.map { max($0 - now, 0) } ?? left }
    public func finished(at now: Double) -> Bool { endsAt.map { now >= $0 } ?? false }

    public mutating func pause(at now: Double) {
        guard !paused, !finished(at: now) else { return }
        (left, endsAt) = (remaining(at: now), nil)
    }

    public mutating func resume(at now: Double) {
        if paused { endsAt = now + left }
    }

    /// How much longer it can be made, in whole seconds, so that what is shown
    /// stays in step: up to `seconds`, with at most `most` left. Nothing when
    /// less than a minute would fit.
    public func room(for seconds: Double, most: Double, at now: Double) -> Double {
        let room = min(seconds, most - remaining(at: now)).rounded(.down)
        return room >= 60 && !finished(at: now) ? room : 0
    }

    /// Also while paused. The length grows with it.
    public mutating func extend(by seconds: Double, most: Double, at now: Double) {
        let more = room(for: seconds, most: most, at: now)
        // `left` too: a restored countdown is never longer than that.
        (left, total, endsAt) = (left + more, total + more, endsAt.map { $0 + more })
    }
}
