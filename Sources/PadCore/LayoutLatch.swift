/// Which app's layout is in use. It does not change while the pad is in use, so
/// a gesture ends in the layout it started in.
public struct LayoutLatch: Sendable {
    public private(set) var app: String?

    public init(app: String?) { self.app = app }

    /// True if the layout in use changed.
    public mutating func update(front: String?, busy: Bool) -> Bool {
        guard !busy, front != app else { return false }
        app = front
        return true
    }
}
