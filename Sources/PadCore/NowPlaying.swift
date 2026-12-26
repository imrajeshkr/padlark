import Foundation

/// What is playing, as the adapter's `get --micros` reports it. Titles are not
/// read. The values come from whatever app or web page is playing.
public struct NowPlaying: Decodable, Equatable, Sendable {
    public struct Command: Decodable, Equatable, Sendable {
        public var id: Int
        public var enabled: Bool?
        public init(id: Int, enabled: Bool? = true) { (self.id, self.enabled) = (id, enabled) }
    }

    /// The system's command for jumping to a position.
    public static let seekCommand = 24
    /// In seconds; anything from here up is nonsense.
    public static let longest = 1e7

    public var bundleIdentifier: String?
    public var playing: Bool
    public var durationMicros: Double?
    public var elapsedTimeMicros: Double?
    public var timestampEpochMicros: Double?
    public var playbackRate: Double?
    public var supportedCommands: [Command]?

    public init(bundleIdentifier: String? = nil, playing: Bool, durationMicros: Double? = nil,
                elapsedTimeMicros: Double? = nil, timestampEpochMicros: Double? = nil, playbackRate: Double? = nil,
                supportedCommands: [Command]? = nil) {
        (self.bundleIdentifier, self.playing, self.durationMicros) = (bundleIdentifier, playing, durationMicros)
        (self.elapsedTimeMicros, self.timestampEpochMicros) = (elapsedTimeMicros, timestampEpochMicros)
        (self.playbackRate, self.supportedCommands) = (playbackRate, supportedCommands)
    }

    /// Nil when nothing is playing or the adapter could not say.
    public static func parse(_ output: String) -> NowPlaying? {
        try? JSONDecoder().decode(NowPlaying.self, from: Data(output.utf8))
    }

    /// The length in seconds, if it is one that can be moved in.
    public var duration: Double? {
        guard let seconds = durationMicros.map({ $0 / 1e6 }), seconds > 0, seconds < Self.longest else { return nil }
        return seconds
    }

    /// Where playback is at `epoch`. The reported elapsed time is as of the
    /// timestamp; a playing item with no usable rate counts as normal speed.
    public func position(at epoch: Double) -> Double? {
        guard let duration, var position = elapsedTimeMicros.map({ $0 / 1e6 }) else { return nil }
        if playing, let stamp = timestampEpochMicros {
            position += max(epoch - stamp / 1e6, 0) * speed
        }
        return position.isFinite ? min(max(position, 0), duration) : nil
    }

    var speed: Double { playbackRate.map { $0 > 0 && $0 < 100 ? $0 : 1 } ?? 1 }

    /// An app that lists its commands and leaves this one out cannot seek.
    public var canSeek: Bool {
        guard let commands = supportedCommands, !commands.isEmpty else { return true }
        return commands.contains { $0.id == Self.seekCommand && $0.enabled != false }
    }
}

/// Where to jump to. A player reports its old position for about a second after
/// a seek, so until then the last target is what counts.
public struct SeekMemory {
    public static let lag = 1.5
    private var last: (app: String?, duration: Double, target: Double, time: Double)?

    public init() {}

    /// The same for a position chosen outright.
    public mutating func jump(_ item: NowPlaying, to seconds: Double, at now: Double) -> Double? {
        guard let duration = item.duration, seconds.isFinite else { return nil }
        // Short of the very end, which would skip to the next item.
        let target = min(max(seconds, 0), max(duration - 1, 0))
        last = (item.bundleIdentifier, duration, target, now)
        return target
    }

    /// Seconds into the item, or nil if it has no position to move. `now` is
    /// seconds since 1970, as the item's timestamp is.
    public mutating func target(_ item: NowPlaying, by seconds: Int, at now: Double) -> Double? {
        guard let duration = item.duration, var position = item.position(at: now) else { return nil }
        if let last, last.app == item.bundleIdentifier, last.duration == duration,
           (0..<Self.lag).contains(now - last.time) {
            position = last.target + (item.playing ? (now - last.time) * item.speed : 0)
        }
        return jump(item, to: position + Double(seconds), at: now)
    }
}
