/// What a slider does.
public enum SliderFunction: String, Codable, CaseIterable, Sendable {
    case off, volume, brightness, keyboardBrightness, scroll, zoom, apps, tabs, desktops, undoRedo, trackPosition

    public var title: String {
        switch self {
        case .off: "Off"
        case .volume: "Volume"
        case .brightness: "Display brightness"
        case .keyboardBrightness: "Keyboard brightness"
        case .scroll: "Scroll"
        case .zoom: "Zoom"
        case .apps: "Switch apps"
        case .tabs: "Switch tabs"
        case .desktops: "Switch desktops"
        case .undoRedo: "Undo / redo"
        case .trackPosition: "Position in track"
        }
    }
}

public struct EdgeSlider: Equatable, Codable, Sendable {
    public static let sensitivityRange = 0.5...2.0
    public var function: SliderFunction
    /// Higher means less travel per step.
    public var sensitivity: Double

    public init(_ function: SliderFunction, sensitivity: Double = 1) {
        (self.function, self.sensitivity) = (function, sensitivity)
    }
}

public struct Sliders: Equatable, Codable, Sendable {
    public var left = EdgeSlider(.brightness)
    public var right = EdgeSlider(.volume)
    public var bottom = EdgeSlider(.trackPosition)

    public init() {}

    public subscript(edge: Edge) -> EdgeSlider {
        get {
            switch edge {
            case .left: left
            case .right: right
            case .bottom: bottom
            }
        }
        set {
            switch edge {
            case .left: left = newValue
            case .right: right = newValue
            case .bottom: bottom = newValue
            }
        }
    }

    public var config: SliderConfig { config(edgeWidth: SliderEngine.edgeWidth) }

    public func config(edgeWidth: Double, rowHeight: Double = SliderEngine.rowHeight,
                       buttonsAtBottom: Bool = false) -> SliderConfig {
        var travel: [Edge: Double] = [:]
        for edge in Edge.allCases where self[edge].function != .off {
            let range = EdgeSlider.sensitivityRange
            travel[edge] = SliderEngine.stepTravel / min(max(self[edge].sensitivity, range.lowerBound), range.upperBound)
        }
        let widths = SliderEngine.edgeWidthRange
        let heights = SliderEngine.rowHeightRange
        return SliderConfig(travel, edgeWidth: min(max(edgeWidth, widths.lowerBound), widths.upperBound),
                            rowHeight: min(max(rowHeight, heights.lowerBound), heights.upperBound),
                            buttonsAtBottom: buttonsAtBottom)
    }
}
