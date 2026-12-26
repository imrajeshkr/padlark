import Foundation

public enum ButtonPosition: String, Codable, CaseIterable, Sendable { case top, bottom }

public struct Settings: Equatable, Codable, Sendable {
    /// 2 moved sliders, buttons and shapes into layouts. 3 changed the defaults
    /// for the activation key, edge width and indicator; 4 and 5 the edge width again. 6 made the button row taller and turned the
    /// bottom slider on.
    public static let currentVersion = 6

    public var version = currentVersion
    public var activation = ActivationKeys.standard
    public var haptics = true
    /// The panel at the notch.
    public var island = true
    /// Island features switched off, by name.
    public var islandOff: Set<String> = []
    /// Features off until asked for, because the system asks the user for access.
    public static let islandAskFirst: Set<String> = ["downloads", "meetings", "devices", "mirror"]
    /// Those of them switched on.
    public var islandOn: Set<String> = []
    /// What the last ready-made set changed, and how it was before.
    public var islandUndo: [String: Bool] = [:]
    public var edgeWidth = SliderEngine.edgeWidth
    public var rowHeight = SliderEngine.rowHeight
    public var buttonPosition = ButtonPosition.bottom
    public var indicator = IndicatorMode.fullPad
    public var indicatorPosition = IndicatorPosition.bottom
    public var global = Layout()
    public var apps: [AppLayout] = []

    public init() {}

    /// Every island feature that is off, whichever way it starts out.
    public var islandHidden: Set<String> { islandOff.union(Self.islandAskFirst.subtracting(islandOn)) }

    public mutating func setIsland(_ feature: String, on: Bool) {
        if on { islandOff.remove(feature) } else { islandOff.insert(feature) }
        guard Self.islandAskFirst.contains(feature) else { return }
        if on { islandOn.insert(feature) } else { islandOn.remove(feature) }
    }

    /// The layout in use while the app with this bundle identifier is in front.
    public func layout(for bundleID: String?) -> Layout {
        apps.first { $0.bundleID == bundleID }?.layout ?? global
    }

    private enum CodingKeys: String, CodingKey {
        case version, activation, haptics, island, islandOff, islandOn, islandUndo, edgeWidth, indicator, buttonPosition, indicatorPosition, global, apps
        case rowHeight = "topHeight"
    }

    private enum Version1Keys: String, CodingKey { case showIndicator }

    /// Missing fields take their defaults, so files from earlier builds still load.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let stored = try values.decode(Int.self, forKey: .version)
        activation = try values.decodeIfPresent(ActivationKeys.self, forKey: .activation) ?? activation
        haptics = try values.decodeIfPresent(Bool.self, forKey: .haptics) ?? haptics
        island = try values.decodeIfPresent(Bool.self, forKey: .island) ?? island
        islandOff = try values.decodeIfPresent(Set<String>.self, forKey: .islandOff) ?? islandOff
        islandOn = try values.decodeIfPresent(Set<String>.self, forKey: .islandOn) ?? islandOn
        islandUndo = try values.decodeIfPresent([String: Bool].self, forKey: .islandUndo) ?? islandUndo
        let width = try values.decodeIfPresent(Double.self, forKey: .edgeWidth) ?? edgeWidth
        let widths = SliderEngine.edgeWidthRange
        edgeWidth = min(max(width, widths.lowerBound), widths.upperBound)
        indicator = try values.decodeIfPresent(IndicatorMode.self, forKey: .indicator) ?? indicator
        indicatorPosition = try values.decodeIfPresent(IndicatorPosition.self, forKey: .indicatorPosition)
            ?? indicatorPosition
        apps = try values.decodeIfPresent([AppLayout].self, forKey: .apps) ?? apps
        if stored == 1 {
            // Version 1 had one layout, at the top level.
            global = try Layout(from: decoder)
            let old = try decoder.container(keyedBy: Version1Keys.self)
            if try old.decodeIfPresent(Bool.self, forKey: .showIndicator) == false { indicator = .none }
        } else {
            global = try values.decodeIfPresent(Layout.self, forKey: .global) ?? global
        }
        if stored < 3 {
            // Values still at the old defaults move to the new ones; choices stay.
            if activation == ActivationKeys([ActivationKey(.command, .right)]) { activation = .standard }
            if abs(edgeWidth - 0.12) < 1e-9 { edgeWidth = SliderEngine.edgeWidth }
            if indicator == .indicator { indicator = .fullPad }
        }
        if stored == 3, abs(edgeWidth - 0.25) < 1e-9 { edgeWidth = SliderEngine.edgeWidth }
        if stored == 4, abs(edgeWidth - 0.18) < 1e-9 { edgeWidth = SliderEngine.edgeWidth }
        let height = try values.decodeIfPresent(Double.self, forKey: .rowHeight) ?? rowHeight
        let heights = SliderEngine.rowHeightRange
        rowHeight = min(max(height, heights.lowerBound), heights.upperBound)
        buttonPosition = try values.decodeIfPresent(ButtonPosition.self, forKey: .buttonPosition) ?? buttonPosition
        if stored < 6 {
            if abs(rowHeight - 0.07) < 1e-9 { rowHeight = SliderEngine.rowHeight }
            if global.sliders.bottom == EdgeSlider(.off) { global.sliders.bottom = Sliders().bottom }
        }
        version = (1..<Self.currentVersion).contains(stored) ? Self.currentVersion : stored
    }

    var isValid: Bool {
        version == Self.currentVersion && !activation.keys.isEmpty && global.isValid
            && apps.allSatisfy { !$0.bundleID.isEmpty && $0.layout.isValid }
    }
}

/// settings.json in one directory. Only a missing file is a fresh start: a bad
/// file is moved aside, and one that cannot be read or moved is never written over.
public struct SettingsStore {
    public struct Blocked: LocalizedError {
        public var errorDescription: String? { "the existing settings file is being left untouched" }
    }

    public let url: URL
    private var blocked = false

    public init(directory: URL) { url = directory.appendingPathComponent("settings.json") }

    /// `problem` is text for the user when the file on disk could not be used.
    public mutating func load() -> (settings: Settings, problem: String?) {
        blocked = false
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return (Settings(), nil)
        } catch {
            blocked = true
            return (Settings(), "Settings could not be read, so changes are not saved: \(error.localizedDescription)")
        }
        if let settings = try? JSONDecoder().decode(Settings.self, from: data), settings.isValid {
            return (settings, nil)
        }
        let aside = url.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
        do {
            try FileManager.default.moveItem(at: url, to: aside)
            return (Settings(), "The settings file was not usable and was kept as \(aside.lastPathComponent).")
        } catch {
            blocked = true
            return (Settings(), "The settings file is not usable and could not be moved, so changes are not saved.")
        }
    }

    public func save(_ settings: Settings) throws {
        if blocked { throw Blocked() }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(settings).write(to: url, options: .atomic)
    }
}
