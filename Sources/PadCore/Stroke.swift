/// A point of a stroke, in pad coordinates.
public struct Point: Equatable, Sendable {
    public var x, y: Double
    public init(_ x: Double, _ y: Double) { (self.x, self.y) = (x, y) }

    func distance(to other: Point) -> Double {
        ((x - other.x) * (x - other.x) + (y - other.y) * (y - other.y)).squareRoot()
    }
}

/// One finger's path across the middle of the pad, reported when it lifts.
public struct StrokeRecorder {
    /// Shorter than this is a tap or a twitch, not a shape.
    public static let minLength = 0.15
    /// And its bounding box's longer side must reach this, so a resting finger
    /// that trembles in place is not a shape.
    public static let minExtent = 0.1
    /// Closer to the previous point than this is jitter.
    public static let minSpacing = 0.005

    private var finger: Int?
    private var points: [Point] = []
    private var spoiled = false

    public init() {}

    /// Points come out in units of the pad's height, `aspect` being its width in
    /// those units, so shapes keep their real proportions.
    public mutating func feed(_ touches: [Touch], active: Bool, sliders: SliderConfig = .standard,
                              aspect: Double = 1) -> [Point]? {
        guard let touch = touches.first else {
            defer { (finger, points, spoiled) = (nil, [], false) }
            guard !spoiled, active, pathLength(points) >= Self.minLength, extent(points) >= Self.minExtent
            else { return nil }
            return points
        }
        if finger == nil {
            finger = touch.id
            if sliders.isInRow(touch.y) || SliderEngine.zone(of: touch, sliders) != nil { spoiled = true }
        }
        if !active || touches.count > 1 || finger != touch.id { spoiled = true }
        let point = Point(touch.x * aspect, touch.y)
        if !spoiled, points.last.map({ $0.distance(to: point) > Self.minSpacing }) ?? true { points.append(point) }
        return nil
    }

    /// A physical click happened: this finger is not drawing.
    public mutating func cancel() {
        if finger != nil { spoiled = true }
    }
}

/// The longer side of the bounding box.
func extent(_ points: [Point]) -> Double {
    let xs = points.map(\.x), ys = points.map(\.y)
    guard let left = xs.min(), let right = xs.max(), let bottom = ys.min(), let top = ys.max() else { return 0 }
    return max(right - left, top - bottom)
}

func pathLength(_ points: [Point]) -> Double {
    zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) }
}
