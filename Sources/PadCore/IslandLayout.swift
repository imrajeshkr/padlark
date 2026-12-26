import CoreGraphics

/// The open island widens for a column beside the player, and does not narrow
/// again while it is open: the pointer must not be left outside it.
public struct WidthLatch: Equatable, Sendable {
    private var held = false

    public init() {}

    public func wide(needed: Bool, open: Bool) -> Bool { needed || (open && held) }

    /// Call whenever the content or the open state changes.
    public mutating func note(needed: Bool, open: Bool) { held = open && (held || needed) }
}

/// Icons on the strip beside the notch: the Now icon, then the tools.
public enum StripIcons {
    public static let width: CGFloat = 22, gap: CGFloat = 1

    /// How many tools get their own icon in `space`, and whether "more" is needed
    /// for the rest.
    public static func fit(tools: Int, in space: CGFloat) -> (shown: Int, more: Bool) {
        let slots = max(Int((space + gap) / (width + gap)), 0)
        if tools + 1 <= slots { return (tools, false) }
        return (max(slots - 2, 0), true)
    }
}
