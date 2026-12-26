import Foundation

/// Cuts a stream into lines. A line over the limit is dropped, and only newly
/// added bytes are searched for its end.
public struct LineSplitter {
    private let limit: Int
    private var partial = Data()
    private var skipping = false

    public init(limit: Int) { self.limit = limit }

    /// The lines `data` completes. `skipped` is true if a line was too long.
    public mutating func add(_ data: Data) -> (lines: [Data], skipped: Bool) {
        var lines: [Data] = [], skipped = false
        var rest = data[...]
        while let end = rest.firstIndex(of: 0x0A) {
            let piece = rest[..<end]
            rest = rest[rest.index(after: end)...]
            if skipping {
                skipping = false
            } else if partial.count + piece.count > limit {
                skipped = true
            } else {
                partial.append(piece)
                lines.append(partial)
            }
            partial = Data()
        }
        if !skipping {
            if partial.count + rest.count > limit {
                (partial, skipping, skipped) = (Data(), true, true)
            } else {
                partial.append(rest)
            }
        }
        return (lines, skipped)
    }
}

/// Whether artwork of this many pixels is worth decoding at all.
public func acceptableArtwork(width: Int, height: Int) -> Bool {
    width > 0 && height > 0 && width <= 8192 && height <= 8192 && width * height <= 40_000_000
}

/// `pgrep` pattern for this bundle's own `stream` processes, and no other's.
public func streamPattern(script: String) -> String {
    "^/usr/bin/perl " + NSRegularExpression.escapedPattern(for: script) + " .* stream "
}
