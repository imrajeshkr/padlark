/// A contact on the pad; x and y are 0..1 with the origin bottom-left.
public struct Touch: Equatable, Sendable {
    public let id: Int
    public let x, y: Double
    public init(id: Int, x: Double, y: Double) { (self.id, self.x, self.y) = (id, x, y) }
}

public enum Edge: String, CaseIterable, Hashable, Sendable { case left, right, bottom }

/// One slider step; `direction` is +1 (up or right) or -1.
public struct Step: Equatable, Sendable {
    public let edge: Edge
    public let direction: Int
    public init(_ edge: Edge, _ direction: Int) { (self.edge, self.direction) = (edge, direction) }
}

/// Which edges are sliders, and how far a finger travels per step on each.
public struct SliderConfig: Equatable, Sendable {
    public var travel: [Edge: Double]
    /// How far in from each side, and up from the bottom, the sliders reach.
    public var edgeWidth: Double
    /// The height of the button row, and which end of the pad it is at.
    public var rowHeight: Double
    public var buttonsAtBottom: Bool
    public static let standard = SliderConfig([.left: SliderEngine.stepTravel, .right: SliderEngine.stepTravel])
    public init(_ travel: [Edge: Double], edgeWidth: Double = SliderEngine.edgeWidth,
                rowHeight: Double = SliderEngine.rowHeight, buttonsAtBottom: Bool = false) {
        (self.travel, self.edgeWidth, self.rowHeight) = (travel, edgeWidth, rowHeight)
        self.buttonsAtBottom = buttonsAtBottom
    }

    /// Whether a height on the pad is on the button row, `slack` beyond it included.
    public func isInRow(_ y: Double, slack: Double = 0) -> Bool {
        (buttonsAtBottom ? y : 1 - y) < rowHeight + slack
    }
}

/// Turns finger frames into edge slider steps. The zone a finger lands in is
/// its zone until it lifts; a second finger cancels until all fingers lift.
public struct SliderEngine {
    /// The default edge width, and how far it can be adjusted.
    public static let edgeWidth = 0.09
    public static let edgeWidthRange = 0.06...0.4
    /// A press this far in from a side still takes that side's slider.
    public static let grabWidth = 0.4
    public static let stepTravel = 0.05
    /// From the button row, a vertical slide this far in from a side drives its slider.
    public static let rowSlideWidth = 0.35
    /// The default height of the button row, and how far it can be adjusted.
    /// Fingers landing in it belong to the buttons.
    public static let rowHeight = 0.12
    public static let rowHeightRange = 0.04...0.25

    private var finger: (id: Int, edge: Edge?, mark: Double)?
    private var cancelled = false
    private var lastY = 0.0
    /// A finger on the button row that no slider has taken yet: a tap or press
    /// there stays a button. Moving up or down near a side makes it that side's
    /// slider; moving along a bottom row makes it the bottom slider.
    private var waiting: (x: Double, y: Double, side: Edge?)?

    /// The slider the finger on the pad belongs to.
    public var owned: Edge? { cancelled ? nil : finger?.edge }

    /// Hands the finger on the pad to a side slider, counting travel from here.
    /// False if there is no finger to take, as after a second finger.
    public mutating func grab(_ edge: Edge) -> Bool {
        guard !cancelled, let id = finger?.id else { return false }
        finger = (id, edge, lastY)
        waiting = nil
        return true
    }

    /// A button was clicked: the finger on the row is not sliding after that.
    public mutating func clicked() { waiting = nil }

    public init() {}

    public mutating func feed(_ touches: [Touch], active: Bool, config: SliderConfig = .standard) -> [Step] {
        guard let touch = touches.first else {
            (finger, cancelled, waiting) = (nil, false, nil)
            return []
        }
        if touches.count > 1 { cancelled = true }
        if cancelled { return [] }
        lastY = touch.y
        if finger?.id != touch.id {
            let edge = Self.zone(of: touch, config)
            finger = (touch.id, edge, Self.position(of: touch, on: edge))
            let width = max(config.edgeWidth, Self.rowSlideWidth)
            waiting = config.isInRow(touch.y)
                ? (touch.x, touch.y, Self.column(of: touch, config, width: width)) : nil
        }
        if let start = waiting {
            let (dx, dy) = (abs(touch.x - start.x), abs(touch.y - start.y))
            let limit = TapRecognizer.maxMovement
            // Past what a tap allows; travel counts from where the finger landed.
            if !active {
                waiting = (touch.x, touch.y, start.side)
            } else if let side = start.side, dy > limit, dy > dx {
                finger = (touch.id, side, start.y)
                waiting = nil
            } else if config.buttonsAtBottom, config.travel[.bottom] != nil, dx > limit, dx > dy {
                finger = (touch.id, .bottom, start.x)
                waiting = nil
            }
        }
        let position = Self.position(of: touch, on: finger?.edge)
        guard active else {
            finger?.mark = position   // travel counts from activation
            return []
        }
        guard let edge = finger?.edge, let mark = finger?.mark, let travel = config.travel[edge] else { return [] }
        // The epsilon keeps an exact multiple of the step from rounding down.
        let count = Int((position - mark) / travel + (position > mark ? 1e-9 : -1e-9))
        finger?.mark = mark + Double(count) * travel
        return Array(repeating: Step(edge, count > 0 ? 1 : -1), count: abs(count))
    }

    private static func position(of touch: Touch, on edge: Edge?) -> Double {
        edge == .bottom ? touch.x : touch.y
    }

    /// The side slider whose column this is, at any height.
    private static func column(of touch: Touch, _ config: SliderConfig, width: Double) -> Edge? {
        if touch.x <= width, config.travel[.left] != nil { return .left }
        if touch.x >= 1 - width, config.travel[.right] != nil { return .right }
        return nil
    }

    /// The slider a finger landing here belongs to. The side edges take the bottom corners.
    static func zone(of touch: Touch, _ config: SliderConfig) -> Edge? {
        if config.isInRow(touch.y) { return nil }
        if let side = column(of: touch, config, width: config.edgeWidth) { return side }
        if !config.buttonsAtBottom, touch.y <= config.edgeWidth, config.travel[.bottom] != nil { return .bottom }
        return nil
    }
}
