/// Seek distance waiting for the player, so a slow one gets one larger jump.
public struct SeekQueue {
    private var seconds = 0
    private var scheduled = false

    public init() {}

    /// True when the caller has to schedule a drain.
    public mutating func add(_ more: Int) -> Bool {
        seconds += more
        if scheduled { return false }
        scheduled = true
        return true
    }

    public mutating func drain() -> Int {
        defer { (seconds, scheduled) = (0, false) }
        return seconds
    }
}

/// AppleScript for moving the play position, and the text to show for its result.
public enum Player: String, CaseIterable, Sendable {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"

    public var stateScript: String {
        """
        with timeout of 5 seconds
            tell application id "\(rawValue)" to return (player state as text)
        end timeout
        """
    }

    /// Which running player to seek: a playing one, else a paused one, else the first.
    public static func choose(_ states: [(player: Player, state: String)]) -> Player? {
        for wanted in ["playing", "paused"] {
            if let match = states.first(where: { $0.state.hasPrefix(wanted) }) { return match.player }
        }
        return states.first?.player
    }

    /// Returns "position duration" in whole seconds, or nothing when stopped.
    public func seekScript(by seconds: Int) -> String {
        // Spotify reports track length in milliseconds.
        let length = self == .spotify ? "(duration of current track) / 1000" : "duration of current track"
        return """
        with timeout of 5 seconds
            tell application id "\(rawValue)"
                if player state is stopped then return ""
                set target to (player position) + (\(seconds))
                if target < 0 then set target to 0
                set player position to target
                return ((round target) as text) & " " & ((round (\(length))) as text)
            end tell
        end timeout
        """
    }

    public static func describe(_ output: String) -> String? {
        let parts = output.split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        func clock(_ seconds: Int) -> String {
            "\(seconds / 60):\(seconds % 60 < 10 ? "0" : "")\(seconds % 60)"
        }
        return "\(clock(min(parts[0], parts[1]))) / \(clock(parts[1]))"
    }
}
