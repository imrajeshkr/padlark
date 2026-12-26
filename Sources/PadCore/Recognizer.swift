import Foundation

/// The $1 unistroke method (Wobbrock, Wilson and Li, 2007), without its rotation
/// invariance: an upward and a rightward line are different shapes. Strokes are
/// scaled by their longer side only, so straight lines keep their form.
public enum Recognizer {
    static let pointCount = 64
    /// The least a drawing must score to count as a shape.
    public static let matchScore = 0.8
    /// How far the best shape must lead the next one.
    public static let lead = 0.03
    /// A new shape scoring this against an existing one is too close to it.
    public static let similarScore = 0.85

    /// The stroke resampled, centred on its centroid, longer side 1. Nil if it has no extent.
    public static func normalize(_ stroke: [Point]) -> [Point]? {
        let total = pathLength(stroke)
        guard total > 0 else { return nil }
        let spacing = total / Double(pointCount - 1)
        var result = [stroke[0]]
        var previous = stroke[0]
        var travelled = 0.0
        for point in stroke.dropFirst() {
            var length = previous.distance(to: point)
            while travelled + length >= spacing, result.count < pointCount {
                let t = (spacing - travelled) / length
                previous = Point(previous.x + t * (point.x - previous.x), previous.y + t * (point.y - previous.y))
                result.append(previous)
                length = previous.distance(to: point)
                travelled = 0
            }
            travelled += length
            previous = point
        }
        // Rounding can leave the last point off.
        while result.count < pointCount { result.append(stroke[stroke.count - 1]) }

        let xs = result.map(\.x), ys = result.map(\.y)
        let side = max(xs.max()! - xs.min()!, ys.max()! - ys.min()!)
        guard side > 0 else { return nil }
        let cx = xs.reduce(0, +) / Double(pointCount), cy = ys.reduce(0, +) / Double(pointCount)
        return result.map { Point(($0.x - cx) / side, ($0.y - cy) / side) }
    }

    /// 1 for identical normalized strokes, falling to 0 as they differ.
    static func score(_ a: [Point], _ b: [Point]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        let mean = zip(a, b).reduce(0) { $0 + $1.0.distance(to: $1.1) } / Double(a.count)
        return max(0, 1 - mean / 0.5)
    }

    static func best(_ drawn: [Point], _ shape: Shape) -> Double {
        shape.samples.map { score(drawn, $0) }.max() ?? 0
    }

    /// The one shape the stroke clearly is, or nil.
    public static func match(_ stroke: [Point], in shapes: [Shape]) -> Shape? {
        guard let drawn = normalize(stroke) else { return nil }
        let ranked = shapes.map { (shape: $0, score: best(drawn, $0)) }.sorted { $0.score > $1.score }
        guard let first = ranked.first, first.score >= matchScore else { return nil }
        if ranked.count > 1, first.score - ranked[1].score < lead { return nil }
        return first.shape
    }
}

/// A taught shape: three normalized drawings and what drawing it does.
public struct Shape: Equatable, Identifiable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var action: Action
    public var samples: [[Point]]

    public init(id: UUID = UUID(), name: String, action: Action = Action(.none), samples: [[Point]]) {
        (self.id, self.name, self.action, self.samples) = (id, name, action, samples)
    }

    /// "Shape n" with the lowest number no shape is using.
    public static func defaultName(for shapes: [Shape]) -> String {
        let used = Set(shapes.map(\.name))
        return (1...).lazy.map { "Shape \($0)" }.first { !used.contains($0) }!
    }

    private enum CodingKeys: String, CodingKey { case id, name, action, samples }

    // Samples are stored flat, x then y, to keep the file small.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        action = try values.decode(Action.self, forKey: .action)
        samples = try values.decode([[Double]].self, forKey: .samples).map { flat in
            stride(from: 0, to: flat.count - 1, by: 2).map { Point(flat[$0], flat[$0 + 1]) }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(action, forKey: .action)
        let flat = samples.map { $0.flatMap { [($0.x * 1e4).rounded() / 1e4, ($0.y * 1e4).rounded() / 1e4] } }
        try values.encode(flat, forKey: .samples)
    }
}

/// Collects the three drawings of a new shape.
public struct Teaching {
    public static let sampleCount = 3

    public enum Result: Equatable {
        case again(drawn: Int)
        /// Unlike the earlier drawings; it was not kept.
        case different(drawn: Int)
        /// Unlike them twice running, so the first ones were the odd ones: this
        /// drawing is now the first.
        case restarted
        /// All three are in. `similarTo` names an existing shape they resemble.
        case done(samples: [[Point]], similarTo: String?)
    }

    public private(set) var samples: [[Point]] = []

    private var misses = 0

    public init() {}

    public mutating func add(_ stroke: [Point], existing: [Shape]) -> Result {
        guard let sample = Recognizer.normalize(stroke) else { return .again(drawn: samples.count) }
        if samples.contains(where: { Recognizer.score(sample, $0) < Recognizer.matchScore }) {
            misses += 1
            if misses < 2 { return .different(drawn: samples.count) }
            (samples, misses) = ([sample], 0)
            return .restarted
        }
        misses = 0
        samples.append(sample)
        if samples.count < Self.sampleCount { return .again(drawn: samples.count) }
        let similar = existing
            .map { shape in (shape.name, samples.map { Recognizer.best($0, shape) }.max() ?? 0) }
            .filter { $0.1 >= Recognizer.similarScore }
            .max { $0.1 < $1.1 }
        return .done(samples: samples, similarTo: similar?.0)
    }
}
