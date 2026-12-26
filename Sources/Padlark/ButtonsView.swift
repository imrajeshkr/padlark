import AppKit
import PadCore
import SwiftUI

struct ButtonsView: View {
    @ObservedObject var model: SettingsModel
    @State private var shortcuts: [String] = []

    private var count: Binding<Int> {
        Binding { model.layout.buttons.count } set: { count in
            var buttons = model.layout.buttons
            while buttons.count < count { buttons.append(Action(.none)) }
            model.layout.buttonWidths = []
            model.layout.buttons = Array(buttons.prefix(count))
        }
    }

    var body: some View {
        Form {
            Stepper("Buttons: \(model.layout.buttons.count)", value: count, in: 1...ButtonRow.maxButtons)
            widths
            ForEach(model.layout.buttons.indices, id: \.self) { index in
                Section("Button \(index + 1)") {
                    ActionEditor(action: action(at: index), model: model, shortcuts: shortcuts)
                }
            }
        }
        .formStyle(.grouped)
        .task { shortcuts = await Task.detached { shortcutNames() }.value }
    }

    // Guarded: a row can outlive its button for one update when the count drops.
    private func action(at index: Int) -> Binding<Action> {
        Binding { model.layout.buttons.indices.contains(index) ? model.layout.buttons[index] : Action(.none) }
        set: { if model.layout.buttons.indices.contains(index) { model.layout.buttons[index] = $0 } }
    }

    @ViewBuilder private var widths: some View {
        let count = model.layout.buttons.count
        if (2...ButtonRow.adjustableUpTo).contains(count) {
            let widths = ButtonRow.widths(count: count, custom: model.layout.buttonWidths)
            ForEach(0..<count - 1, id: \.self) { divider in
                Slider(value: Binding {
                    widths.prefix(divider + 1).reduce(0, +)
                } set: {
                    model.layout.buttonWidths = ButtonRow.moving(divider: divider, to: ($0 * 20).rounded() / 20, in: widths)
                }, in: 0...1) { Text("Divider \(divider + 1)") }
            }
            Text("Widths: " + widths.map { "\(Int(($0 * 100).rounded()))%" }.joined(separator: " / "))
                .foregroundStyle(.secondary)
        }
    }
}

/// Picks what one button does, and its details.
struct ActionEditor: View {
    @Binding var action: Action
    let model: SettingsModel
    let shortcuts: [String]
    @State private var recording = false

    private var kind: Binding<Action.Kind> {
        Binding { action.kind ?? .none } set: { if $0 != action.kind { action = Action($0) } }
    }

    private var text: Binding<String> {
        Binding { action.value ?? "" } set: { action.value = $0 }
    }

    var body: some View {
        Picker("Does", selection: kind) {
            ForEach(Action.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .onChange(of: action.kind) { stopRecording() }
        .onDisappear(perform: stopRecording)
        switch action.kind {
        case .screenshot:
            Picker("Capture", selection: Binding { action.capture } set: { action.value = $0.rawValue }) {
                ForEach(Action.Capture.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
            }
            Toggle("To clipboard", isOn: Binding { action.clipboard == true } set: { action.clipboard = $0 })
        case .openApp, .openFile, .openFolder:
            LabeledContent(action.value ?? "Nothing chosen") { Button("Choose…", action: choose) }
        case .openLink:
            TextField("Link", text: text)
        case .typeText:
            TextField("Text", text: text, axis: .vertical)
        case .keys:
            LabeledContent(action.value ?? "Not recorded") {
                Button(recording ? "Press the keys (Esc cancels)" : "Record…", action: record)
                    .disabled(recording || model.recordKeys == nil)
            }
        case .runShortcut:
            Picker("Shortcut", selection: text) {
                Text("Choose…").tag("")
                ForEach(shortcuts, id: \.self) { Text($0).tag($0) }
                if let current = action.value, !current.isEmpty, !shortcuts.contains(current) {
                    Text(current).tag(current)
                }
            }
        default:
            EmptyView()
        }
    }

    /// Only this editor's own recording; cancelling calls back and clears the flag.
    private func stopRecording() {
        if recording { model.cancelRecording?() }
    }

    private func record() {
        recording = true
        model.recordKeys? { stroke, label in
            recording = false
            if let stroke { action = Action(.keys, value: label, stroke: stroke) }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = action.kind == .openFolder
        panel.canChooseFiles = action.kind != .openFolder
        if action.kind == .openApp {
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(filePath: "/Applications")
        }
        if panel.runModal() == .OK { action.value = panel.url?.path }
    }
}
