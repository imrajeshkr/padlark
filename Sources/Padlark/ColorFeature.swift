import AppKit
import PadCore
import SwiftUI

/// Picks a colour anywhere on the screen and keeps the latest ones.
final class ColorFeature: IslandFeature, ObservableObject {
    let id = "color"
    @Published private(set) var book = ColorBook()
    /// The one whose values are on show.
    @Published var selected: PickedColor?
    @Published private(set) var copied: PickedColor.Format?
    @Published private(set) var problem: String?
    private let store: Keeper<ColorBook>
    private let board: NSPasteboard
    private var sampler: NSColorSampler?
    private var settle: DispatchWorkItem?
    private weak var model: IslandModel?

    var tool: IslandTool? {
        IslandTool(id: id, title: "Color", symbol: "eyedropper") { [self] in AnyView(ColorView(feature: self)) }
    }

    init(directory: URL = .applicationSupportDirectory.appending(path: "Padlark"), board: NSPasteboard = .general) {
        store = Keeper(directory.appending(path: "colors.json"))
        self.board = board
        store.tell = { [weak self] in if self?.problem != $0 { self?.problem = $0 } }
    }

    func start(_ model: IslandModel) {
        self.model = model
        if !store.loaded { book = store.load() ?? ColorBook() }
        selected = selected ?? book.colors.first
    }

    func stop() {
        store.save()
        model = nil
    }

    /// The system's own magnifier. It needs no permission and gives only the colour.
    func pick() {
        guard sampler == nil else { return }
        let sampler = NSColorSampler()
        self.sampler = sampler
        sampler.show { [weak self] color in
            DispatchQueue.main.async {
                self?.sampler = nil
                if let color { self?.picked(color) }
            }
        }
    }

    func picked(_ color: NSColor) {
        // Not after it was switched off meanwhile.
        guard let model, let color = color.usingColorSpace(.sRGB) else { return }
        let next = PickedColor(srgb: Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent))
        change { $0.add(next) }
        selected = next
        copy(next, book.format)
        model.flash(id, Sign(rank: 0, leading: .symbol("eyedropper"), trailing: .text("Copied")))
    }

    func copy(_ color: PickedColor, _ format: PickedColor.Format) {
        board.clearContents()
        board.setString(color.text(format), forType: .string)
        change { $0.format = format }
        copied = format
        settle?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.copied = nil }
        settle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    func remove(_ color: PickedColor) {
        change { $0.remove(color) }
        if selected == color { selected = book.colors.first }
    }

    func clear() {
        change { $0.clear() }
        selected = nil
    }

    private func change(_ edit: (inout ColorBook) -> Void) {
        var next = book
        edit(&next)
        guard next != book else { return }
        book = next
        store.keep(next)
    }

    func preview(_ colors: [PickedColor], copied: PickedColor.Format? = nil, problem: String? = nil) {
        for color in colors.reversed() { book.add(color) }
        (selected, self.copied, self.problem) = (colors.first, copied, problem)
    }
}

extension PickedColor {
    var color: Color { Color(.sRGB, red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255) }
}

struct ColorView: View {
    @ObservedObject var feature: ColorFeature

    var body: some View {
        if let selected = feature.selected {
            VStack(spacing: 8) {
                HStack(spacing: 14) {
                    RoundedRectangle(cornerRadius: 16, style: .continuous).fill(selected.color)
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color(white: 1, opacity: 0.14)))
                        .frame(width: 84)
                        .accessibilityLabel(selected.text(.hex))
                    VStack(spacing: 4) { ForEach(PickedColor.Format.allCases, id: \.self) { value(selected, $0) } }
                    Button { feature.pick() } label: {
                        VStack(spacing: 5) {
                            Image(systemName: "eyedropper").font(.system(size: 18))
                            Text("Pick").font(.system(size: 11))
                        }
                        .frame(width: 58).frame(maxHeight: .infinity)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Ink.tile))
                    }
                    .buttonStyle(Pressable())
                }
                HStack(spacing: 3) {
                    ForEach(feature.book.colors, id: \.self) { ColorDot(color: $0, selected: $0 == selected, feature: feature) }
                    Spacer(minLength: 0)
                    SmallButton("Clear") { feature.clear() }.fixedSize()
                }
                .frame(height: 26)
                if let problem = feature.problem { Text(problem).font(.system(size: 10)).foregroundStyle(Ink.dim).lineLimit(1) }
            }
        } else {
            ToolMessage(symbol: "eyedropper", title: "Pick any colour on the screen",
                        text: feature.problem ?? "It is copied as \(feature.book.format.rawValue) and kept here.") {
                SmallButton("Pick a Colour") { feature.pick() }
            }
        }
    }

    private func value(_ color: PickedColor, _ format: PickedColor.Format) -> some View {
        Button { feature.copy(color, format) } label: {
            HStack(spacing: 8) {
                Text(format.rawValue).foregroundStyle(Ink.dim).frame(width: 28, alignment: .leading)
                Text(feature.copied == format ? "Copied" : color.text(format)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: feature.copied == format ? "checkmark" : "doc.on.doc").font(.system(size: 10)).foregroundStyle(Ink.dim)
            }
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .padding(.horizontal, 10).frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(white: 0.13)))
        }
        .buttonStyle(Pressable())
        .accessibilityLabel("Copy \(color.text(format))")
    }
}

/// One recent colour; its cross comes with the pointer.
struct ColorDot: View {
    let color: PickedColor
    let selected: Bool
    let feature: ColorFeature
    @State var over = false

    var body: some View {
        Button { feature.selected = color } label: {
            Circle().fill(color.color).overlay(Circle().stroke(Color(white: 1, opacity: 0.14)))
                .padding(3)
                .overlay(Circle().stroke(selected ? Ink.text : .clear, lineWidth: 1.5))
                .frame(width: 23, height: 23)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(color.text(.hex))
        .overlay(alignment: .topTrailing) {
            if over {
                Button { feature.remove(color) } label: {
                    Image(systemName: "xmark").font(.system(size: 6, weight: .bold)).foregroundStyle(Ink.text)
                        .frame(width: 12, height: 12).background(Circle().fill(Color(white: 0.3)))
                }
                .buttonStyle(.plain).offset(x: 3, y: -3)
                .accessibilityLabel("Remove \(color.text(.hex))")
            }
        }
        .onHover { over = $0 }
    }
}
