import Foundation

/// The adapter's `stream --micros` output, merged line by line. Everything in it
/// comes from whatever app or web page is playing, so it is not to be trusted.
public struct MediaFeed {
    /// Longest text kept from a title, artist or album.
    public static let textLimit = 200

    private var payload: [String: Any] = [:]

    public init() {}

    /// False for a line that is not an update.
    public mutating func apply(_ line: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "data", let update = object["payload"] as? [String: Any] else { return false }
        if object["diff"] as? Bool == true {
            for (key, value) in update { payload[key] = value is NSNull ? nil : value }
        } else {
            payload = update.filter { !($0.value is NSNull) }
        }
        return true
    }

    /// Nil while nothing is playing or paused.
    public var item: NowPlaying? {
        var timing = payload
        timing["artworkData"] = nil
        guard let data = try? JSONSerialization.data(withJSONObject: timing) else { return nil }
        return try? JSONDecoder().decode(NowPlaying.self, from: data)
    }

    public var title: String { text("title") }
    public var artist: String { text("artist") }
    /// Base64, as received.
    public var artwork: String? { payload["artworkData"] as? String }

    private func text(_ key: String) -> String {
        Self.clean(payload[key] as? String ?? "")
    }

    /// One line of bounded length, without control or direction-changing characters.
    public static func clean(_ text: String) -> String {
        var kept = String.UnicodeScalarView()
        for scalar in text.unicodeScalars.prefix(textLimit) {
            if CharacterSet.newlines.contains(scalar) {
                kept.append(" ")
            } else if !CharacterSet.controlCharacters.contains(scalar) {
                kept.append(scalar)
            }
        }
        return String(kept)
    }
}

/// Seconds as m:ss or h:mm:ss. Takes only the bounded values `NowPlaying` gives.
public func clockText(_ seconds: Double) -> String {
    let total = seconds.isFinite ? Int(min(max(seconds, 0), NowPlaying.longest)) : 0
    let tail = String(format: "%02d", total % 60)
    return total < 3600 ? "\(total / 60):\(tail)" : "\(total / 3600):\(String(format: "%02d", total / 60 % 60)):\(tail)"
}
