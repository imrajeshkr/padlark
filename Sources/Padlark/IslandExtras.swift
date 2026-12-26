import PadCore
import SwiftUI

/// Terminal, colours and mirror, and their switches.
enum IslandExtras {
    static let switches = [("terminal", "Terminal"), ("color", "Color picker"), ("mirror", "Mirror")]

    static func features() -> [IslandFeature] { [TerminalFeature(), ColorFeature(), MirrorFeature()] }
}

/// Everything in the Island tab: the sets, then every switch by what it is for.
struct IslandSettings: View {
    struct Group { let title: String, about: String?, ids: [String] }

    static let groups = [
        Group(title: "Signs beside the notch", about: nil,
              ids: ["music", "volume", "brightness", "charging", "capsLock", "micCamera", "recorder", "network", "bluetoothAudio"]),
        Group(title: "Tools", about: nil, ids: ["shelf", "notes", "timer", "keepAwake", "battery", "stats", "terminal", "color"]),
        Group(title: "Needs your permission", about: "macOS asks for access. Everything stays on this Mac.",
              ids: ["downloads", "meetings", "devices", "mirror"]),
    ]

    private static let about = [
        "downloads": "Recent files, and downloads in progress.",
        "meetings": "What is coming up in your calendar, with a button to join.",
        "devices": "What is connected, with batteries.",
        "mirror": "The camera is on only while Mirror is open. macOS asks the first time you open it.",
        "terminal": "Your own shell. It starts when you first open it and ends when Padlark quits.",
    ]

    @Binding var settings: PadCore.Settings
    var chosen: IslandSet.ID?
    @ObservedObject var life = TerminalLife.shared

    var body: some View {
        EndingToggle(isOn: $settings.island, endsShell: true, life: life) { Text("Island at the notch") }
        Section {
            IslandSetsSettings(settings: $settings, chosen: chosen, life: life)
        } header: {
            Text("Ready-made sets")
        }
        .disabled(!settings.island)
        ForEach(Self.groups, id: \.title) { group in
            Section {
                ForEach(group.ids, id: \.self) { toggle($0) }
            } header: {
                Text(group.title)
            } footer: {
                if let about = group.about {
                    Text(about).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .disabled(!settings.island)
        }
    }

    static func name(_ id: String) -> String { Island.switches.first { $0.0 == id }?.1 ?? id }

    private func toggle(_ id: String) -> some View {
        EndingToggle(isOn: Binding(get: { !settings.islandHidden.contains(id) }, set: { settings.setIsland(id, on: $0) }),
                     endsShell: id == "terminal", life: life) {
            Text(Self.name(id))
            if let about = Self.about[id] { Text(about) }
        }
    }
}

/// A switch that asks first when turning it off would end programs in the terminal.
struct EndingToggle<Label: View>: View {
    @Binding var isOn: Bool
    let endsShell: Bool
    let life: TerminalLife
    @ViewBuilder let label: Label
    @State private var asking = false

    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: { on in
            if Self.asks(on: on, endsShell: endsShell, life: life) { asking = true } else { isOn = on }
        })) { label }
            .alert("Turn off and end what is running?", isPresented: $asking) {
                Button("Turn Off", role: .destructive) { isOn = false }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Programs running in the island\u{2019}s terminal will end.")
            }
    }

    static func asks(on: Bool, endsShell: Bool, life: TerminalLife) -> Bool { !on && endsShell && life.busy }
}

/// Ready-made sets: choose one, see what it would change, then apply it.
struct IslandSetsSettings: View {
    @Binding var settings: PadCore.Settings
    @State var chosen: IslandSet.ID?
    @ObservedObject var life: TerminalLife

    /// A shell is never ended by a set.
    private var inUse: Set<String> { life.running ? ["terminal"] : [] }

    var body: some View {
        Picker("Set", selection: $chosen) {
            Text("Choose\u{2026}").tag(IslandSet.ID?.none)
            ForEach(IslandSet.all) { Text($0.name).tag(Optional($0.id)) }
        }
        if let set = IslandSet.all.first(where: { $0.id == chosen }) {
            let change = set.change(settings, known: Island.switches.map(\.0), inUse: inUse)
            VStack(alignment: .leading, spacing: 4) {
                Text(set.about)
                if change.isEmpty { Text("Nothing to change.").foregroundStyle(.secondary) }
                list("Turns on", change.on)
                list("Turns off", change.off)
                list("Stays on, because a shell is running", change.kept)
                list("Available, for you to turn on", change.available)
                if !change.available.isEmpty {
                    Text("These need a permission, so a set never turns them on.")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Button("Apply \(set.name)") {
                settings.apply(set.change(settings, known: Island.switches.map(\.0), inUse: inUse))
                chosen = nil
            }
            .disabled(change.isEmpty)
        }
        if !settings.islandUndo.isEmpty {
            LabeledContent("The last set changed \(settings.islandUndo.count == 1 ? "1 switch" : "\(settings.islandUndo.count) switches")") {
                Button("Undo") { settings.undoIslandSet(inUse: inUse) }
            }
        }
    }

    @ViewBuilder private func list(_ title: String, _ ids: [String]) -> some View {
        if !ids.isEmpty {
            (Text(title + ": ").foregroundStyle(.secondary) + Text(ids.map(IslandSettings.name).joined(separator: ", "))).font(.callout)
        }
    }
}
