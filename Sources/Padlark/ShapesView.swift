import PadCore
import SwiftUI

struct ShapesView: View {
    @ObservedObject var model: SettingsModel
    @State private var shortcuts: [String] = []

    var body: some View {
        Form {
            if let teaching = model.teaching {
                LabeledContent("Hold \(model.settings.activation.title) and draw it in the middle of the pad: "
                    + "\(teaching.session.samples.count + 1) of \(Teaching.sampleCount)") {
                    Button("Cancel") { model.stopTeaching() }
                }
            } else {
                Button("New shape…") { model.teach() }
            }
            if let note = model.teachingNote { Text(note).foregroundStyle(.orange) }
            ForEach(model.layout.shapes) { shape in
                Section {
                    HStack {
                        preview(shape)
                        TextField("Name", text: binding(shape, \.name))
                        Button("Redraw") { model.teach(replacing: shape.id) }
                        Button("Delete", role: .destructive) {
                            model.stopTeaching()
                            model.layout.shapes.removeAll { $0.id == shape.id }
                        }
                    }
                    ActionEditor(action: binding(shape, \.action), model: model, shortcuts: shortcuts)
                }
            }
        }
        .formStyle(.grouped)
        .task { shortcuts = await Task.detached { shortcutNames() }.value }
        .onDisappear { model.stopTeaching() }
    }

    // By id, so a row still alive after a delete writes nowhere.
    private func binding<Value>(_ shape: PadCore.Shape, _ path: WritableKeyPath<PadCore.Shape, Value>) -> Binding<Value> {
        Binding {
            (model.layout.shapes.first { $0.id == shape.id } ?? shape)[keyPath: path]
        } set: { value in
            if let index = model.layout.shapes.firstIndex(where: { $0.id == shape.id }) {
                model.layout.shapes[index][keyPath: path] = value
            }
        }
    }

    /// The first drawing, with a dot where it starts.
    private func preview(_ shape: PadCore.Shape) -> some View {
        Canvas { context, size in
            // Points are centred on the centroid with the longer side 1; y points up.
            let points = (shape.samples.first ?? []).map {
                CGPoint(x: size.width / 2 + $0.x * size.width * 0.6, y: size.height / 2 - $0.y * size.height * 0.6)
            }
            guard let start = points.first else { return }
            var path = Path()
            path.addLines(points)
            context.stroke(path, with: .color(.primary), lineWidth: 1.5)
            context.fill(Path(ellipseIn: CGRect(x: start.x - 3, y: start.y - 3, width: 6, height: 6)),
                         with: .color(.accentColor))
        }
        .frame(width: 44, height: 44)
    }
}
