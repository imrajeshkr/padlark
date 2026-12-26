/// A short, still, one-finger tap on the button row, reported as a button index.
public struct TapRecognizer {
    public static let maxDuration = 0.3
    public static let maxMovement = 0.04
    /// A tap counts this far beyond the drawn row: a fingertip at the pad's edge
    /// is not reported exactly where the user sees it.
    public static let slack = 0.03

    private var start: (id: Int, x: Double, y: Double, time: Double)?
    private var spoiled = false

    public init() {}

    public mutating func feed(_ touches: [Touch], at time: Double, active: Bool, widths: [Double],
                              row: SliderConfig = .standard) -> Int? {
        guard let touch = touches.first else {
            defer { (start, spoiled) = (nil, false) }
            guard let start, !spoiled, active, time - start.time <= Self.maxDuration else { return nil }
            return ButtonRow.index(at: start.x, widths: widths)
        }
        if start == nil {
            start = (touch.id, touch.x, touch.y, time)
            if !row.isInRow(touch.y, slack: Self.slack) { spoiled = true }
        }
        if !active || touches.count > 1 || start?.id != touch.id
            || abs(touch.x - start!.x) > Self.maxMovement || abs(touch.y - start!.y) > Self.maxMovement {
            spoiled = true
        }
        return nil
    }

    /// A finger is down that would fire a button if it lifted now.
    public func isPending(at time: Double) -> Bool {
        start.map { !spoiled && time - $0.time <= Self.maxDuration } ?? false
    }

    /// A physical click happened: the finger on the pad is not tapping a button.
    public mutating func cancel() {
        if start != nil { spoiled = true }
    }
}
