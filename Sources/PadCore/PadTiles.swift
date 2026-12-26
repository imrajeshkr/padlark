import CoreGraphics

/// The zones of the pad as drawn: 0..1 with the origin bottom-left, edge to edge.
/// They match what `SliderEngine` and `ButtonRow` decide for a finger.
public struct PadTiles: Equatable, Sendable {
    public var left: CGRect?, right: CGRect?, bottom: CGRect?
    public var middle: CGRect
    public var buttons: [CGRect]

    public init(left leftOn: Bool, right rightOn: Bool, bottom bottomOn: Bool, edgeWidth: Double,
                rowHeight: Double, buttonsAtBottom: Bool, widths: [Double]) {
        let rowY = buttonsAtBottom ? 0 : 1 - rowHeight, bodyY = buttonsAtBottom ? rowHeight : 0
        let bodyHeight = 1 - rowHeight
        var x = 0.0
        buttons = widths.map { width in
            defer { x += width }
            return CGRect(x: x, y: rowY, width: width, height: rowHeight)
        }
        left = leftOn ? CGRect(x: 0, y: bodyY, width: edgeWidth, height: bodyHeight) : nil
        right = rightOn ? CGRect(x: 1 - edgeWidth, y: bodyY, width: edgeWidth, height: bodyHeight) : nil
        let from = leftOn ? edgeWidth : 0, to = rightOn ? 1 - edgeWidth : 1
        // A bottom slider only has its own strip when the buttons are at the top.
        let strip = bottomOn && !buttonsAtBottom ? edgeWidth : 0
        bottom = strip > 0 ? CGRect(x: from, y: 0, width: to - from, height: strip) : nil
        middle = CGRect(x: from, y: bodyY + strip, width: to - from, height: bodyHeight - strip)
    }
}
