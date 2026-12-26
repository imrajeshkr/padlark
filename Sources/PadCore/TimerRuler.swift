import Foundation

/// The ruler a timer is set with: a step a minute up to an hour, then one every
/// five minutes. A place on it counts steps, so ticks are evenly spaced.
public enum TimerRuler {
    public static let minutes = 1...180
    /// The last minute with a step of its own, and the step after it.
    private static let fine = 60, coarse = 5
    public static let first = 1.0, last = Double(fine + (minutes.upperBound - fine) / coarse)
    public static let steps = Int(first)...Int(last)

    /// What a step stands for.
    public static func minutes(step: Int) -> Int {
        let step = min(max(step, steps.lowerBound), steps.upperBound)
        return step <= fine ? step : fine + (step - fine) * coarse
    }

    /// The step nearest to a place, in minutes.
    public static func minutes(at place: Double) -> Int { minutes(step: Int(clamp(place).rounded())) }

    /// Where a number of minutes is; a typed one may be between two steps.
    public static func place(of minutes: Int) -> Double {
        let minutes = clamp(minutes)
        return minutes <= fine ? Double(minutes) : Double(fine) + Double(minutes - fine) / Double(coarse)
    }

    public static func clamp(_ minutes: Int) -> Int { min(max(minutes, Self.minutes.lowerBound), Self.minutes.upperBound) }
    public static func clamp(_ place: Double) -> Double { place.isFinite ? min(max(place, first), last) : first }

    /// One step more or less: from between two, to the nearer end in that direction.
    public static func next(_ minutes: Int, up: Bool) -> Int {
        let place = place(of: minutes)
        return Self.minutes(step: Int(up ? place.rounded(.down) + 1 : place.rounded(.up) - 1))
    }

    /// Steps with a number: every five minutes, then every half hour.
    public static func isMajor(step: Int) -> Bool {
        let minutes = minutes(step: step)
        return minutes == Self.minutes.lowerBound || minutes % (minutes <= fine ? 5 : 30) == 0
    }
}

/// The time being set, and what is typed over it.
public struct TimerSetting: Equatable, Sendable {
    public static let usual = 25, quick = [5, 15, 25, 45]

    public private(set) var minutes: Int
    /// The time before typing began; nil when not typing.
    private var before: Int?

    public init(_ minutes: Int = usual) { self.minutes = TimerRuler.clamp(minutes) }

    public var typing: Bool { before != nil }

    public mutating func set(_ minutes: Int) { self.minutes = TimerRuler.clamp(minutes) }
    public mutating func step(up: Bool) { minutes = TimerRuler.next(minutes, up: up) }

    public mutating func beginTyping() { before = before ?? minutes }

    /// Takes the field's text and gives back what belongs there: digits only, no
    /// more than the longest time. Empty stands for the time before.
    public mutating func type(_ text: String) -> String {
        var value = 0
        for digit in text.compactMap(\.wholeNumberValue) where (0...9).contains(digit) {
            value = min(value * 10 + digit, TimerRuler.minutes.upperBound)
        }
        minutes = value > 0 ? value : before ?? minutes
        return value > 0 ? String(value) : ""
    }

    public mutating func endTyping(cancel: Bool = false) {
        if cancel, let before { minutes = before }
        before = nil
    }

    /// The date it would end if started at `now`.
    public func end(from now: Double) -> Double { now + Double(minutes * 60) }
}

/// The ruler moving under a finger, and on its own after it: it slows down like a
/// scroll and comes to rest exactly on a step. Places and speeds are in steps.
public struct RulerSlide: Equatable, Sendable {
    private struct Sample: Equatable, Sendable { var time, place: Double }
    private struct Glide: Equatable, Sendable { var from, to, start, decay: Double }

    /// How long a fling carries, the quick settling onto a step, and what counts as there.
    private static let carry = 0.3, settle = 0.09, near = 0.05
    /// The speed is taken over this long; a finger still for `rested` has none.
    private static let window = 0.1, rested = 0.06

    public private(set) var place: Double
    private var samples: [Sample] = []
    private var glide: Glide?
    /// Moved, or caught between steps, since the finger came down.
    private var loose = false
    /// The sign of the last movement.
    private var heading = 0.0

    public init(_ place: Double) { self.place = TimerRuler.clamp(place) }

    public var gliding: Bool { glide != nil }

    /// A finger comes down: whatever moved stops.
    public mutating func grab(at now: Double) {
        advance(to: now)
        // Fingers resting, then moving, come down twice.
        loose = loose || gliding
        glide = nil
        (samples, heading) = ([Sample(time: now, place: place)], 0)
    }

    public mutating func move(by steps: Double, at now: Double) {
        guard steps.isFinite, steps != 0 else { return }
        glide = nil
        loose = true
        // Turning back: only what follows counts towards the speed.
        if steps * heading < 0, let turn = samples.last { samples = [turn] }
        heading = steps
        place = TimerRuler.clamp(place + steps)
        samples.append(Sample(time: now, place: place))
        samples.removeAll { now - $0.time > Self.window }
    }

    /// The finger lifts. Without `momentum` it is on the nearest step at once. Left
    /// alone if it was only touched: a typed time may be between steps.
    public mutating func release(at now: Double, momentum: Bool = true) {
        defer { (samples, loose) = ([], false) }
        guard loose else { return }
        guard momentum else { return place = place.rounded() }
        var speed = 0.0
        if let first = samples.first, let last = samples.last, now - last.time < Self.rested, last.time - first.time > 0.004 {
            speed = (last.place - first.place) / (last.time - first.time)
        }
        let target = TimerRuler.clamp((place + speed * Self.carry).rounded())
        // Starts as fast as the finger was, wherever the nearest step is.
        let decay = speed == 0 ? Self.settle : min(max((target - place) / speed, Self.settle), 0.4)
        start(to: target, decay: decay, at: now)
    }

    /// Goes to a place asked for in another way.
    public mutating func go(to target: Double, at now: Double, animated: Bool) {
        advance(to: now)
        (samples, loose) = ([], false)
        let target = TimerRuler.clamp(target)
        if animated { start(to: target, decay: Self.settle, at: now) } else { (place, glide) = (target, nil) }
    }

    /// Moves on to `now`. False once at rest.
    @discardableResult public mutating func advance(to now: Double) -> Bool {
        guard let glide else { return false }
        let left = (glide.to - glide.from) * exp(-max(now - glide.start, 0) / glide.decay)
        if abs(left) < Self.near { finish() } else { place = glide.to - left }
        return gliding
    }

    /// To where it was going, at once.
    public mutating func finish() {
        if let glide { place = glide.to }
        glide = nil
    }

    private mutating func start(to target: Double, decay: Double, at now: Double) {
        glide = abs(target - place) < Self.near ? nil : Glide(from: place, to: target, start: now, decay: decay)
        if glide == nil { place = target }
    }
}

/// Which way a two-finger scroll goes. Decided once, at its start, so a vertical
/// one never moves the ruler, however it wanders.
public struct ScrollAxis: Equatable, Sendable {
    private static let enough = 2.0
    private var sum = (x: 0.0, y: 0.0)
    private var sideways: Bool?

    public init() {}

    public static func == (a: ScrollAxis, b: ScrollAxis) -> Bool { a.sum == b.sum && a.sideways == b.sideways }

    /// The sideways movement to use, including what it took to decide.
    public mutating func take(x: Double, y: Double) -> Double {
        if let sideways { return sideways ? x : 0 }
        sum = (sum.x + x, sum.y + y)
        guard max(abs(sum.x), abs(sum.y)) >= Self.enough else { return 0 }
        sideways = abs(sum.x) > abs(sum.y)
        return sideways == true ? sum.x : 0
    }
}

/// Lets a tick through for a new step, but not so often that they run together.
public struct StepTicks: Equatable, Sendable {
    public static let gap = 0.045
    private var step: Int?
    private var last = -Double.infinity

    public init() {}

    public mutating func shouldTick(step: Int, at now: Double) -> Bool {
        defer { self.step = step }
        guard let old = self.step, old != step, now - last >= Self.gap else { return false }
        last = now
        return true
    }
}
