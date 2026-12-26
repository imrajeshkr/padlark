import AppKit
import PadCore
import ServiceManagement

/// The settings the UI edits; every change is saved and applied at once.
final class SettingsModel: ObservableObject {
    private var store: SettingsStore
    var onChange: ((Settings) -> Void)?
    /// Captures the next key press, system shortcuts included. Set by the app.
    var recordKeys: ((@escaping (KeyStroke?, String) -> Void) -> Void)?
    var cancelRecording: (() -> Void)?

    /// The app whose layout is being edited; nil is the global one.
    @Published var editing: String? {
        didSet {
            stopTeaching()
            cancelRecording?()
        }
    }

    var layout: Layout {
        get { settings.layout(for: editing) }
        set {
            if editing == nil {
                settings.global = newValue
            } else if let index = settings.apps.firstIndex(where: { $0.bundleID == editing }) {
                settings.apps[index].layout = newValue
            }
        }
    }

    /// Adds a layout for an app, starting as a copy of the global one, and edits it.
    func addApp(bundleID: String, name: String) {
        if !settings.apps.contains(where: { $0.bundleID == bundleID }) {
            settings.apps.append(AppLayout(bundleID: bundleID, name: name, layout: settings.global))
        }
        editing = bundleID
    }

    func removeApp(_ bundleID: String) {
        if editing == bundleID { editing = nil }
        settings.apps.removeAll { $0.bundleID == bundleID }
    }

    /// The shape being taught: its drawings so far, and which shape it replaces.
    @Published private(set) var teaching: (session: Teaching, replacing: Shape.ID?)?
    @Published var teachingNote: String?

    func teach(replacing id: Shape.ID? = nil) {
        if id == nil, layout.shapes.count >= Layout.maxShapes {
            teachingNote = "A layout holds \(Layout.maxShapes) shapes. Delete one first."
            return
        }
        teaching = (Teaching(), id)
        teachingNote = nil
    }

    func stopTeaching() {
        teaching = nil
        teachingNote = nil
    }

    /// A stroke from the pad: a drawing for the shape being taught, else one to perform.
    func drew(_ stroke: [Point], in active: Layout, perform: (Action) -> Void, unmatched: () -> Void) {
        guard var current = teaching else {
            if let shape = Recognizer.match(stroke, in: active.shapes) {
                perform(shape.action)
            } else if !active.shapes.isEmpty {
                unmatched()
            }
            return
        }
        let others = layout.shapes.filter { $0.id != current.replacing }
        switch current.session.add(stroke, existing: others) {
        case .again:
            teachingNote = nil
            teaching = current
        case .different:
            teachingNote = "That looked different from the earlier ones; draw it again."
            teaching = current
        case .restarted:
            teachingNote = "Different again, so starting over from this drawing."
            teaching = current
        case let .done(samples, similar):
            teachingNote = similar.map { "Close to “\($0)”: they may be confused. Redraw or delete one." }
            teaching = nil
            if let index = layout.shapes.firstIndex(where: { $0.id == current.replacing }) {
                layout.shapes[index].samples = samples
            } else {
                layout.shapes.append(Shape(name: Shape.defaultName(for: layout.shapes), samples: samples))
            }
        }
    }

    @Published var settings: Settings {
        didSet {
            do { try store.save(settings) } catch { problem = "Could not save: \(error.localizedDescription)" }
            onChange?(settings)
        }
    }
    @Published var problem: String?
    @Published private(set) var loginStatus = SMAppService.mainApp.status

    init(directory: URL = .applicationSupportDirectory.appending(path: "Padlark")) {
        store = SettingsStore(directory: directory)
        let loaded = store.load()
        settings = loaded.settings
        problem = loaded.problem
    }

    var launchAtLogin: Bool {
        get { loginStatus == .enabled || loginStatus == .requiresApproval }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                problem = nil
            } catch {
                problem = "Launch at login: \(error.localizedDescription)"
            }
            refreshLoginStatus()
        }
    }

    func refreshLoginStatus() { loginStatus = SMAppService.mainApp.status }
}

extension ActivationKey {
    var title: String {
        if kind == .fn { return "fn" }
        let name = kind.rawValue.capitalized
        return side == .either ? "either \(name)" : "\(side.rawValue) \(name)"
    }
}

extension ActivationKeys {
    var title: String {
        keys.map(\.title).sorted().joined(separator: " + ")
    }
}
