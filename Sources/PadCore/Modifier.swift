/// The two keys of one modifier, for sending it without touching a key the user holds.
public struct Modifier: Equatable, Sendable {
    public static let command = Modifier(left: 55, right: 54, flag: 0x10_0000, leftBit: 0x08, rightBit: 0x10)
    public static let control = Modifier(left: 59, right: 62, flag: 0x04_0000, leftBit: 0x01, rightBit: 0x2000)

    public let left, right: UInt16
    public let flag, leftBit, rightBit: UInt64

    /// The side nobody is holding, or nil when both are down.
    public func freeKey(isDown: (UInt16) -> Bool) -> UInt16? {
        !isDown(left) ? left : !isDown(right) ? right : nil
    }

    public func isDown(_ isDown: (UInt16) -> Bool) -> Bool { isDown(left) || isDown(right) }

    /// Whether the flags say this side is down; without left/right bits, both count.
    public func flagsShow(_ key: UInt16, in flags: UInt64) -> Bool {
        guard key == left || key == right else { return false }
        if flags & (leftBit | rightBit) == 0 { return flags & flag != 0 }
        return flags & (key == left ? leftBit : rightBit) != 0
    }

    /// The bits of every modifier and fn, generic and left/right.
    public static let allBits: UInt64 = 0x9E_0000 | 0x207F

    /// Flags for sending `key` down while the user holds `held`: what the user
    /// holds stays on, so the event never reads as letting it go.
    public func flags(pressing key: UInt16, held: UInt64) -> UInt64 {
        (held & Self.allBits) | flag | (key == left ? leftBit : rightBit)
    }

    /// Flags for sending our key up again: just what the user holds.
    public func flags(releasingWhileHeld held: UInt64) -> UInt64 { held & Self.allBits }
}

/// The Command key held for the app switcher, tied to one gesture.
public struct SwitcherState {
    /// Goes up whenever a gesture ends; steps made before that are stale.
    public private(set) var generation = 0
    public private(set) var held: UInt16?

    public init() {}

    /// False if the gesture these steps belong to is over.
    public func accepts(_ generation: Int) -> Bool { generation == self.generation }

    public mutating func holding(_ key: UInt16) { held = key }

    /// Ends the gesture and returns the key to let go of, if any.
    public mutating func end() -> UInt16? {
        generation += 1
        defer { held = nil }
        return held
    }
}
