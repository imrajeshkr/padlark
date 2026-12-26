/// Swallows the system click that tap-to-click makes out of a button tap. That
/// click comes from a trackpad and arrives after the finger lifts; a physical
/// click has a finger down.
public struct TapClickFilter {
    public static let window = 0.3

    private var tappedAt: Double?
    /// Mouse buttons whose down was swallowed, so their up is too.
    private var swallowing: Set<Int> = []

    public init() {}

    public mutating func buttonTapped(at time: Double) { tappedAt = time }

    /// True if this mouse-down must not reach apps: it is the click made by a
    /// button tap, or a press that grabbed a slider.
    public mutating func mouseDown(at time: Double, fromTrackpad: Bool, fingersDown: Bool,
                                   grabbed: Bool = false, button: Int = 0) -> Bool {
        let tapClick = fromTrackpad && !fingersDown && tappedAt.map { time - $0 < Self.window } == true
        tappedAt = nil
        if grabbed || tapClick { swallowing.insert(button) } else { swallowing.remove(button) }
        return grabbed || tapClick
    }

    /// True if this mouse-up belongs to a swallowed mouse-down.
    public mutating func mouseUp(button: Int = 0) -> Bool {
        swallowing.remove(button) != nil
    }

    public func isSwallowing(button: Int) -> Bool { swallowing.contains(button) }
}
