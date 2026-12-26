/// Key codes that depend on the keyboard layout, by what they type with
/// Command held; the defaults are US ANSI.
public struct KeyCodes: Equatable, Sendable {
    private var map: [String: UInt16] = [
        "a": 0, "s": 1, "f": 3, "z": 6, "x": 7, "c": 8, "v": 9, "q": 12, "w": 13, "t": 17,
        "n": 45, "m": 46, "=": 24, "-": 27,
    ]

    public init() {}

    public subscript(character: String) -> UInt16 { map[character] ?? 0 }
    public var z: UInt16 { self["z"] }
    public var zoomIn: UInt16 { self["="] }
    public var zoomOut: UInt16 { self["-"] }

    /// Finds the keys by what they type. `translate` gives the text of a key code,
    /// one closure per layout in order of preference.
    public static func resolve(_ translate: [(UInt16) -> String?]) -> KeyCodes {
        var codes = KeyCodes()
        for character in codes.map.keys {
            // Some layouts only have "+" on its own key, the usual zoom-in shortcut there.
            let wanted = character == "=" ? ["=", "+"] : [character]
            search: for layout in translate {
                for text in wanted {
                    guard let code = (0..<51).first(where: { layout($0) == text }) else { continue }
                    codes.map[character] = code
                    break search
                }
            }
        }
        return codes
    }
}

/// A key press to send: virtual key code plus CGEventFlags bits.
public struct KeyStroke: Equatable, Sendable {
    public static let command: UInt64 = 0x10_0000
    public static let shift: UInt64 = 0x02_0000
    public static let control: UInt64 = 0x04_0000
    /// Arrow keys carry these; the desktop shortcuts need them.
    public static let arrow: UInt64 = 0x80_0000 | 0x20_0000

    public let code: UInt16
    public let flags: UInt64

    public init(_ code: UInt16, _ flags: UInt64) { (self.code, self.flags) = (code, flags) }

    /// The key for one step of a keyboard-driven slider, nil for the others.
    public static func step(_ function: SliderFunction, forward: Bool, codes: KeyCodes = KeyCodes()) -> KeyStroke? {
        switch function {
        case .zoom: KeyStroke(forward ? codes.zoomIn : codes.zoomOut, command)
        case .tabs: KeyStroke(48, forward ? control : control | shift)              // Tab
        case .desktops: KeyStroke(forward ? 124 : 123, control | arrow)             // right, left
        case .undoRedo: KeyStroke(codes.z, forward ? command | shift : command)
        case .apps: KeyStroke(48, forward ? command : command | shift)
        default: nil
        }
    }

    /// The flag bits a recorded or imported key press may carry: the modifiers and what arrow keys add.
    public static let storable: UInt64 = shift | control | 0x08_0000 | command | arrow

    /// Text such as "⇧⌘4"; `typed` is what the key produces without modifiers.
    /// A key with nothing visible to show is named by its code.
    public func label(typed: String?) -> String {
        // Arrow, function and navigation keys carry fn without it being held.
        let navigation: [UInt16: String] = [
            123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
            117: "⌦", 114: "Help", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7",
            100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
            106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
        ]
        let others: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "Esc", 71: "Clear", 76: "Keypad Enter",
            65: "Keypad .", 67: "Keypad *", 69: "Keypad +", 75: "Keypad /", 78: "Keypad -", 81: "Keypad =",
            82: "Keypad 0", 83: "Keypad 1", 84: "Keypad 2", 85: "Keypad 3", 86: "Keypad 4", 87: "Keypad 5",
            88: "Keypad 6", 89: "Keypad 7", 91: "Keypad 8", 92: "Keypad 9",
        ]
        let symbols: [(UInt64, String)] = [(Self.control, "⌃"), (0x08_0000, "⌥"), (Self.shift, "⇧"), (Self.command, "⌘")]
        let modifiers = symbols.filter { flags & $0.0 != 0 }.map(\.1).joined()
        // fn changes what an ordinary key does.
        let fn = flags & 0x80_0000 != 0 && navigation[code] == nil ? "fn " : ""
        let shown = typed.flatMap { text -> String? in
            let printable = !text.isEmpty && text.unicodeScalars.allSatisfy {
                switch $0.properties.generalCategory {
                case .control, .format, .privateUse, .unassigned, .surrogate,
                     .spaceSeparator, .lineSeparator, .paragraphSeparator: false
                default: true
                }
            }
            return printable ? text.uppercased() : nil
        }
        return fn + modifiers + (navigation[code] ?? others[code] ?? shown ?? "key \(code)")
    }
}
