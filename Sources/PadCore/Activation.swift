/// Whether pad mode is on, from the modifier and key events seen.
public struct Activation {
    public var keys: ActivationKeys { didSet { reset() } }
    public private(set) var held = false
    private var blocked = false

    public init(keys: ActivationKeys = .standard) { self.keys = keys }

    public var active: Bool { held && !blocked }

    /// A block lasts until every chosen key is up, so letting go of one key of a
    /// combination and pressing it again does not undo it.
    /// `buttonDown`: the key went down during a click or drag, which is a
    /// modified click, so stay off until release.
    public mutating func flagsChanged(_ flags: UInt64, buttonDown: Bool = false) {
        let down = keys.isDown(in: flags)
        if down, !held, buttonDown { blocked = true }
        held = down
        if !keys.isAnyDown(in: flags) { blocked = false }
    }

    /// Another key during the hold means a keyboard shortcut: stay off until release.
    public mutating func keyPressed() {
        if held { blocked = true }
    }

    public mutating func reset() { (held, blocked) = (false, false) }
}
