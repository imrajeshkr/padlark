import Foundation

/// What the pad does: its edges, buttons and shapes. One is global; apps can have their own.
public struct Layout: Equatable, Codable, Sendable {
    public var sliders = Sliders()
    public var buttons = [Action(.previous), Action(.playPause), Action(.next)]
    /// Fractions for up to three buttons; empty means equal.
    public var buttonWidths: [Double] = []
    public var shapes: [Shape] = []

    /// Teaching and importing stop here. Settings already over it still load.
    public static let maxShapes = 100

    public init() {}

    /// This layout replaced by one from a file; a file without shapes keeps these.
    public func importing(_ file: Layout) -> Layout {
        var result = file
        if file.shapes.isEmpty { result.shapes = shapes }
        return result
    }

    /// Missing fields take their defaults.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        sliders = try values.decodeIfPresent(Sliders.self, forKey: .sliders) ?? sliders
        buttons = try values.decodeIfPresent([Action].self, forKey: .buttons) ?? buttons
        buttonWidths = try values.decodeIfPresent([Double].self, forKey: .buttonWidths) ?? buttonWidths
        shapes = try values.decodeIfPresent([Shape].self, forKey: .shapes) ?? shapes
    }

    var isValid: Bool {
        (1...ButtonRow.maxButtons).contains(buttons.count)
            && Set(shapes.map(\.id)).count == shapes.count
            && shapes.allSatisfy { shape in
                shape.samples.count <= Teaching.sampleCount
                    && shape.samples.allSatisfy { $0.count == Recognizer.pointCount }
            }
    }
}

/// The layout used while one app is in front.
public struct AppLayout: Equatable, Codable, Sendable, Identifiable {
    public var bundleID: String
    public var name: String
    public var layout: Layout
    public var id: String { bundleID }

    public init(bundleID: String, name: String, layout: Layout) {
        (self.bundleID, self.name, self.layout) = (bundleID, name, layout)
    }
}

/// Our ready-made layouts. Applying one keeps the shapes already taught.
public enum Template: String, CaseIterable, Sendable {
    case everyday = "Everyday", browsing = "Browsing", writing = "Writing", desktop = "Desktop"

    public func apply(to layout: inout Layout) {
        let (left, right, buttons): (SliderFunction, SliderFunction, [Action]) = switch self {
        case .everyday:
            (.brightness, .volume, [Action(.previous), Action(.playPause), Action(.next)])
        case .browsing:
            (.scroll, .tabs, [Action(.newTab), Action(.closeTab), Action(.reopenTab)])
        case .writing:
            (.scroll, .undoRedo, [Action(.copy), Action(.cut), Action(.paste), Action(.selectAll), Action(.save)])
        case .desktop:
            (.apps, .desktops, [Action(.missionControl), Action(.appWindows), Action(.showDesktop),
                                Action(.spotlight), Action(.screenshot, value: "area")])
        }
        layout.sliders = Sliders()
        layout.sliders.left = EdgeSlider(left)
        layout.sliders.right = EdgeSlider(right)
        layout.buttons = buttons
        layout.buttonWidths = []
    }
}

/// A .padlark file. Its contents are someone else's: check and show them before use.
public struct LayoutFile: Codable, Sendable {
    public static let maxBytes = 1_000_000
    public var padlark = 1
    public var layout: Layout

    public init(_ layout: Layout) { self.layout = layout }

    public struct Unusable: LocalizedError {
        public var errorDescription: String? { "This is not a layout file this version of Padlark can use." }
        public init() {}
    }

    public func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    public static func read(_ data: Data) throws -> Layout {
        guard data.count <= maxBytes, let file = try? JSONDecoder().decode(LayoutFile.self, from: data),
              file.padlark == 1, file.layout.isValid, file.layout.shapes.count <= Layout.maxShapes else { throw Unusable() }
        return file.layout
    }
}

extension Layout {
    /// Everything this layout does, one line per edge, button and shape, with what
    /// gets opened, typed, run or pressed in full. `keyLabel` names a key press;
    /// the label stored in a file is not trusted.
    public func assignments(keyLabel: (KeyStroke) -> String) -> [String] {
        func describe(_ action: Action) -> String {
            let detail = visible(action.value ?? "")
            return switch action.kind {
            case .openApp: "open app \(detail)"
            case .openFile: "open file \(detail)"
            case .openFolder: "open folder \(detail)"
            case .openLink: "open link \(linkAddress(action.value ?? "").map(visible) ?? "")"
            case .typeText: "type “\(detail)”"
            case .runShortcut: "run Shortcut “\(detail)”"
            case .keys: "press \(action.stroke().map { visible(keyLabel($0)) } ?? "nothing")"
            case .screenshot: "screenshot \(action.capture.rawValue)\(action.clipboard == true ? " to clipboard" : "")"
            case let kind?: kind.title
            case nil: "unknown action “\(visible(action.type))”"
            }
        }
        return Edge.allCases.map { "\($0.rawValue.capitalized) edge: \(sliders[$0].function.title)" }
            + buttons.enumerated().map { "Button \($0.offset + 1): \(describe($0.element))" }
            + shapes.map { "Shape “\(visible($0.name))”: \(describe($0.action))" }
    }

    /// Drops stray flag bits from recorded keys and labels them from the keys themselves.
    public mutating func relabelKeys(_ keyLabel: (KeyStroke) -> String) {
        func relabel(_ action: inout Action) {
            guard action.kind == .keys else { return }
            action.flags = action.flags.map { $0 & KeyStroke.storable }
            action.value = action.stroke().map(keyLabel)
        }
        for index in buttons.indices { relabel(&buttons[index]) }
        for index in shapes.indices { relabel(&shapes[index].action) }
    }
}

/// Text with newlines, tabs and invisible or direction-changing characters spelled out.
public func visible(_ text: String) -> String {
    text.unicodeScalars.map { scalar in
        if Character(scalar).isNewline { return "⏎" }
        switch scalar {
        case "\t": return "⇥"
        default:
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator:
                return "\\u{\(String(scalar.value, radix: 16, uppercase: true))}"
            default:
                return String(scalar)
            }
        }
    }.joined()
}
