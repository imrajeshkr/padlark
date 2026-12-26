import AppKit
import PadCore
import SwiftUI
import UniformTypeIdentifiers

/// Per-app layouts, templates and layout files.
struct LayoutsView: View {
    @ObservedObject var model: SettingsModel
    @State private var note: String?

    private var editedName: String {
        model.settings.apps.first { $0.bundleID == model.editing }?.name ?? "Global"
    }

    var body: some View {
        Form {
            Section("Apps with their own layout") {
                ForEach(model.settings.apps) { app in
                    LabeledContent(app.name) {
                        Button("Edit") { model.editing = app.bundleID }
                        Button("Remove", role: .destructive) {
                            if confirm("Remove the layout for \(app.name)?", details: "Its edges, buttons and shapes are deleted.",
                                       action: "Remove") { model.removeApp(app.bundleID) }
                        }
                    }
                }
                Button("Add app…", action: addApp)
            }
            Section("Templates, applied to the \(editedName) layout") {
                HStack {
                    ForEach(Template.allCases, id: \.self) { template in
                        Button(template.rawValue) { apply(template) }
                    }
                }
            }
            Section("Layout files") {
                HStack {
                    Button("Export \(editedName)…", action: export)
                    Button("Import into \(editedName)…", action: importFile)
                }
                if let note { Text(note).foregroundStyle(.orange) }
            }
        }
        .formStyle(.grouped)
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(filePath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier else { return }
        model.addApp(bundleID: bundleID, name: url.deletingPathExtension().lastPathComponent)
    }

    private func apply(_ template: Template) {
        let message = "Replace the edges and buttons of the \(editedName) layout with “\(template.rawValue)”?"
        if confirm(message, details: "Shapes are kept.") { template.apply(to: &model.layout) }
    }

    private static let fileType = UTType(filenameExtension: "padlark") ?? .json

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Self.fileType]
        panel.nameFieldStringValue = "\(editedName).padlark"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try LayoutFile(model.layout).data().write(to: url, options: .atomic)
            note = nil
        } catch {
            note = "Export failed: \(error.localizedDescription)"
        }
    }

    /// Nothing from the file is used before the user has seen what it would do.
    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.fileType]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= LayoutFile.maxBytes else { throw LayoutFile.Unusable() }
            var layout = try LayoutFile.read(Data(contentsOf: url))
            layout.relabelKeys(KeyboardLayout.label)
            let shapes = layout.shapes.isEmpty
                ? "The file has no shapes; yours are kept."
                : "Your \(model.layout.shapes.count) shapes are replaced by the \(layout.shapes.count) in the file."
            let details = shapes + "\n\nThe file sets:\n" + layout.assignments(keyLabel: KeyboardLayout.label)
                .joined(separator: "\n")
            if confirm("Replace the \(editedName) layout with this file?", details: details) {
                model.layout = model.layout.importing(layout)
            }
            note = nil
        } catch {
            note = error.localizedDescription
        }
    }

    /// Cancel is the default button.
    private func confirm(_ message: String, details: String, action: String = "Apply") -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 420, height: 180)
        let text = scroll.documentView as? NSTextView
        text?.string = details
        text?.isEditable = false
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: action)
        return alert.runModal() == .alertSecondButtonReturn
    }
}
