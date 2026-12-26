import Foundation

/// Anything a button (later a shape) can do. Stored as a type name plus its
/// details, so a file from a newer build keeps actions and fields this one does not know.
public struct Action: Codable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case none
        case previous, playPause, next, mute, volumeUp, volumeDown
        case brightnessUp, brightnessDown, sleepDisplay, lockScreen
        case screenshot
        case missionControl, appWindows, showDesktop, spotlight
        case copy, cut, paste, undo, redo, selectAll, save, find
        case newTab, closeTab, reopenTab, nextTab, previousTab, newWindow, closeWindow, minimiseWindow
        case openApp, openFile, openFolder, openLink
        case keys, typeText, runShortcut

        public var title: String {
            switch self {
            case .none: "Nothing"
            case .previous: "Previous"
            case .playPause: "Play/Pause"
            case .next: "Next"
            case .mute: "Mute"
            case .volumeUp: "Volume up"
            case .volumeDown: "Volume down"
            case .brightnessUp: "Brightness up"
            case .brightnessDown: "Brightness down"
            case .sleepDisplay: "Sleep display"
            case .lockScreen: "Lock screen"
            case .screenshot: "Screenshot"
            case .missionControl: "Mission Control"
            case .appWindows: "App windows"
            case .showDesktop: "Show desktop"
            case .spotlight: "Spotlight"
            case .copy: "Copy"
            case .cut: "Cut"
            case .paste: "Paste"
            case .undo: "Undo"
            case .redo: "Redo"
            case .selectAll: "Select all"
            case .save: "Save"
            case .find: "Find"
            case .newTab: "New tab"
            case .closeTab: "Close tab"
            case .reopenTab: "Reopen tab"
            case .nextTab: "Next tab"
            case .previousTab: "Previous tab"
            case .newWindow: "New window"
            case .closeWindow: "Close window"
            case .minimiseWindow: "Minimise window"
            case .openApp: "Open app"
            case .openFile: "Open file"
            case .openFolder: "Open folder"
            case .openLink: "Open link"
            case .keys: "Keyboard shortcut"
            case .typeText: "Type text"
            case .runShortcut: "Run Shortcut"
            }
        }
    }

    public enum Capture: String, CaseIterable, Sendable { case full, area, window }

    public var type: String
    /// Path, link, text, Shortcut name, capture name, or the label of recorded keys.
    public var value: String?
    public var clipboard: Bool?
    public var keyCode: UInt16?
    public var flags: UInt64?
    /// Fields from a newer build, written back as they were.
    private var extra: [String: JSONValue] = [:]

    public init(_ kind: Kind, value: String? = nil, clipboard: Bool? = nil, stroke: KeyStroke? = nil) {
        (type, self.value, self.clipboard) = (kind.rawValue, value, clipboard)
        (keyCode, flags) = (stroke?.code, stroke?.flags)
    }

    private enum CodingKeys: String, CodingKey, CaseIterable { case type, value, clipboard, keyCode, flags }

    public init(from decoder: Decoder) throws {
        // Earlier builds stored a button as its bare name.
        if let name = try? decoder.singleValueContainer().decode(String.self) {
            type = name
            return
        }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        type = try values.decode(String.self, forKey: .type)
        value = try values.decodeIfPresent(String.self, forKey: .value)
        clipboard = try values.decodeIfPresent(Bool.self, forKey: .clipboard)
        keyCode = try values.decodeIfPresent(UInt16.self, forKey: .keyCode)
        flags = try values.decodeIfPresent(UInt64.self, forKey: .flags)
        let all = try decoder.container(keyedBy: AnyKey.self)
        for key in all.allKeys where CodingKeys(rawValue: key.stringValue) == nil {
            extra[key.stringValue] = try all.decode(JSONValue.self, forKey: key)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(type, forKey: .type)
        try values.encodeIfPresent(value, forKey: .value)
        try values.encodeIfPresent(clipboard, forKey: .clipboard)
        try values.encodeIfPresent(keyCode, forKey: .keyCode)
        try values.encodeIfPresent(flags, forKey: .flags)
        var all = encoder.container(keyedBy: AnyKey.self)
        for (name, field) in extra { try all.encode(field, forKey: AnyKey(name)) }
    }

    /// Nil for a type from a newer build.
    public var kind: Kind? { Kind(rawValue: type) }
    public var capture: Capture { value.flatMap(Capture.init) ?? .full }

    public var title: String {
        guard let kind else { return "Unknown action" }
        switch kind {
        case .screenshot: return "Screenshot \(capture.rawValue)"
        case .openApp, .openFile, .openFolder:
            return value.map { "Open " + ($0.split(separator: "/").last.map(String.init) ?? $0) } ?? kind.title
        case .openLink, .runShortcut, .keys: return value.flatMap { $0.isEmpty ? nil : $0 } ?? kind.title
        default: return kind.title
        }
    }

    /// The key press for actions that are one, nil for the rest.
    public func stroke(codes: KeyCodes = KeyCodes()) -> KeyStroke? {
        let command = KeyStroke.command, shift = KeyStroke.shift, control = KeyStroke.control
        func key(_ character: String, _ flags: UInt64 = KeyStroke.command) -> KeyStroke {
            KeyStroke(codes[character], flags)
        }
        switch kind {
        case .lockScreen: return key("q", command | control)
        case .spotlight: return KeyStroke(49, command)
        case .copy: return key("c")
        case .cut: return key("x")
        case .paste: return key("v")
        case .undo: return key("z")
        case .redo: return key("z", command | shift)
        case .selectAll: return key("a")
        case .save: return key("s")
        case .find: return key("f")
        case .newTab: return key("t")
        case .closeTab: return key("w")
        case .reopenTab: return key("t", command | shift)
        case .nextTab: return KeyStroke.step(.tabs, forward: true)
        case .previousTab: return KeyStroke.step(.tabs, forward: false)
        case .newWindow: return key("n")
        case .closeWindow: return key("w", command | shift)
        case .minimiseWindow: return key("m")
        case .screenshot:
            // The system's own screenshot shortcuts: 3 is the screen, 4 a selection; Control copies.
            return KeyStroke(capture == .full ? 20 : 21, command | shift | (clipboard == true ? control : 0))
        case .keys:
            guard let keyCode else { return nil }
            return KeyStroke(keyCode, flags ?? 0)
        default: return nil
        }
    }
}

/// The address to open for what the user typed as a link, or nil if blank.
public func linkAddress(_ text: String) -> String? {
    let link = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if link.isEmpty { return nil }
    // "name:rest" is a scheme, unless the rest is a port number after a host.
    if let match = link.wholeMatch(of: /([A-Za-z][A-Za-z0-9+.-]*):(.*)/) {
        let isPort = match.2.wholeMatch(of: /[0-9]+([\/?#].*)?/) != nil
        if !isPort || ["tel", "sms", "facetime", "facetime-audio"].contains(match.1.lowercased()) { return link }
    }
    return "https://" + link
}

/// Splits text into pieces one key event can carry, never inside a character.
/// Newlines come out on their own so they can be sent as Return.
public func typingChunks(_ text: String, limit: Int = 20) -> [String] {
    var chunks: [String] = []
    var current = ""
    for character in text {
        if character.isNewline {
            if !current.isEmpty { chunks.append(current) }
            chunks.append("\n")
            current = ""
            continue
        }
        if !current.isEmpty, current.utf16.count + String(character).utf16.count > limit {
            chunks.append(current)
            current = ""
        }
        current.append(character)
    }
    if !current.isEmpty { chunks.append(current) }
    return chunks
}
