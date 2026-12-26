/// One key that takes part in activation.
public struct ActivationKey: Hashable, Codable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable { case command, option, control, shift, fn }
    public enum Side: String, Codable, CaseIterable, Sendable { case left, right, either }

    public let kind: Kind
    public let side: Side

    /// fn has no sides.
    public init(_ kind: Kind, _ side: Side = .either) {
        self.kind = kind
        self.side = kind == .fn ? .either : side
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try values.decode(Kind.self, forKey: .kind), try values.decode(Side.self, forKey: .side))
    }

    // CGEventFlags bits: the generic mask, then the device-dependent left and right ones.
    private var bits: (generic: UInt64, left: UInt64, right: UInt64) {
        switch kind {
        case .command: (0x10_0000, 0x0008, 0x0010)
        case .option: (0x08_0000, 0x0020, 0x0040)
        case .control: (0x04_0000, 0x0001, 0x2000)
        case .shift: (0x02_0000, 0x0002, 0x0004)
        case .fn: (0x80_0000, 0, 0)
        }
    }

    private var keyCodes: (left: UInt16, right: UInt16) {
        switch kind {
        case .command: (55, 54)
        case .option: (58, 61)
        case .control: (59, 62)
        case .shift: (56, 60)
        case .fn: (63, 63)
        }
    }

    public func isDown(in flags: UInt64) -> Bool {
        switch side {
        case .left: flags & bits.left != 0
        case .right: flags & bits.right != 0
        case .either: flags & bits.generic != 0
        }
    }

    /// Whether the key may still be held, for spotting a lost release. Either
    /// source saying so is enough: per-key state reads false for held modifiers
    /// on some Macs. fn is read from the flags only.
    public func isPhysicallyDown(flags: UInt64, keyDown: (UInt16) -> Bool) -> Bool {
        if kind == .fn { return isDown(in: flags) }
        // A state without the left/right bits can only say the modifier is on.
        let sideless = flags & (bits.left | bits.right) == 0 && flags & bits.generic != 0
        switch side {
        case .left: return sideless || isDown(in: flags) || keyDown(keyCodes.left)
        case .right: return sideless || isDown(in: flags) || keyDown(keyCodes.right)
        case .either: return isDown(in: flags) || keyDown(keyCodes.left) || keyDown(keyCodes.right)
        }
    }

    /// The key codes this key can be, for the log.
    public var codes: [UInt16] {
        switch side {
        case .left: [keyCodes.left]
        case .right: [keyCodes.right]
        case .either: [keyCodes.left, keyCodes.right]
        }
    }

    /// `flags` with this key taken out; the other side of the same modifier is kept.
    func removed(from flags: UInt64) -> UInt64 {
        var result = flags
        if side != .right { result &= ~bits.left }
        if side != .left { result &= ~bits.right }
        if result & (bits.left | bits.right) == 0 { result &= ~bits.generic }
        return result
    }
}

/// All of these keys together turn pad mode on.
public struct ActivationKeys: Equatable, Codable, Sendable {
    public var keys: Set<ActivationKey>
    public static let standard = ActivationKeys([ActivationKey(.command, .left)])

    public init(_ keys: Set<ActivationKey>) { self.keys = keys }

    public func isDown(in flags: UInt64) -> Bool {
        !keys.isEmpty && keys.allSatisfy { $0.isDown(in: flags) }
    }

    public func isAnyDown(in flags: UInt64) -> Bool {
        keys.contains { $0.isDown(in: flags) }
    }

    public func isPhysicallyDown(flags: UInt64, keyDown: (UInt16) -> Bool) -> Bool {
        !keys.isEmpty && keys.allSatisfy { $0.isPhysicallyDown(flags: flags, keyDown: keyDown) }
    }

    /// True while any one of the keys is still held.
    public func isAnyPhysicallyDown(flags: UInt64, keyDown: (UInt16) -> Bool) -> Bool {
        keys.contains { $0.isPhysicallyDown(flags: flags, keyDown: keyDown) }
    }

    /// Whether a mouse or scroll event's own flags show the keys were let go,
    /// which catches a release whose event was lost. The system's state tables
    /// read empty mid-hold on some Macs, so they are not asked.
    public func released(accordingTo eventFlags: UInt64) -> Bool {
        !isPhysicallyDown(flags: eventFlags, keyDown: { _ in false })
    }

    /// Every key code that can be one of these keys.
    public var codes: Set<UInt16> { Set(keys.flatMap(\.codes)) }

    /// Flags for a click or scroll made while the pad is active, so it behaves as a plain one.
    public func stripped(from flags: UInt64) -> UInt64 {
        isDown(in: flags) ? keys.reduce(flags) { $1.removed(from: $0) } : flags
    }
}
