/// A ready-made choice of island features.
public struct IslandSet: Identifiable, Sendable {
    public let name, about: String
    public let features: Set<String>
    public var id: String { name }

    public static let all = [
        IslandSet(name: "Everyday", about: "Music, levels, meetings, timer, notes and files",
                  features: ["music", "volume", "brightness", "charging", "capsLock", "micCamera", "network", "bluetoothAudio",
                             "shelf", "notes", "downloads", "meetings", "timer", "keepAwake", "battery", "devices", "color"]),
        IslandSet(name: "Developer", about: "Terminal, stats, colours and notes, with few signs",
                  features: ["music", "charging", "capsLock", "micCamera", "recorder", "network", "shelf", "notes",
                             "downloads", "meetings", "timer", "keepAwake", "battery", "stats", "terminal", "color"]),
        IslandSet(name: "Minimal", about: "Music, the charger, and the microphone or camera in use",
                  features: ["music", "charging", "micCamera"]),
        IslandSet(name: "Student", about: "Notes, timer, files, a mirror and what is next",
                  features: ["music", "charging", "micCamera", "network", "bluetoothAudio", "shelf", "notes", "downloads",
                             "meetings", "timer", "keepAwake", "battery", "mirror"]),
        IslandSet(name: "Designer", about: "Colours, files, levels and screen recording",
                  features: ["music", "volume", "brightness", "charging", "micCamera", "recorder", "bluetoothAudio",
                             "shelf", "notes", "downloads", "devices", "color", "mirror"]),
    ]

    public struct Change: Equatable, Sendable {
        public var on: [String] = [], off: [String] = []
        /// In the set, but they need a permission: the user's to turn on.
        public var available: [String] = []
        /// Not in the set, but in use, so they stay as they are.
        public var kept: [String] = []
        public var isEmpty: Bool { on.isEmpty && off.isEmpty }
    }

    /// What applying it would do, in the order of `known`, the switches there are.
    /// Those `inUse` are never switched off.
    public func change(_ settings: Settings, known: [String], inUse: Set<String> = []) -> Change {
        var change = Change()
        let hidden = settings.islandHidden
        for id in known {
            switch (features.contains(id), !hidden.contains(id)) {
            case (true, false):
                if Settings.islandAskFirst.contains(id) { change.available.append(id) } else { change.on.append(id) }
            case (false, true): if inUse.contains(id) { change.kept.append(id) } else { change.off.append(id) }
            default: break
            }
        }
        return change
    }
}

extension Settings {
    /// Keeps what it changed, to be put back.
    public mutating func apply(_ change: IslandSet.Change) {
        var before: [String: Bool] = [:]
        for id in change.on { before[id] = false }
        for id in change.off { before[id] = true }
        for (id, was) in before { setIsland(id, on: !was) }
        islandUndo = before
    }

    /// Puts back what the last set changed. Switches it left alone stay as they are now.
    /// Neither does undoing switch off what is `inUse`.
    public mutating func undoIslandSet(inUse: Set<String> = []) {
        for (id, was) in islandUndo where was || !inUse.contains(id) { setIsland(id, on: was) }
        islandUndo = [:]
    }
}
