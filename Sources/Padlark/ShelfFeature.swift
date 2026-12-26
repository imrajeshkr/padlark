import AppKit
import PadCore
import SwiftUI

/// Files kept at hand. The shelf holds references: it never copies, moves or
/// deletes a file.
final class ShelfFeature: IslandFeature, FileTaker, ObservableObject {
    let id = "shelf"
    @Published private(set) var items: [ShelfItem] = []
    /// Where each file is. No entry: not looked up yet. A nil URL: missing.
    @Published private(set) var places: [UUID: URL?] = [:]
    enum Drag { case none, welcome, temporary }
    /// Files over the island.
    @Published private(set) var drag = Drag.none
    @Published private(set) var problem: String?
    private let store: Keeper<[ShelfItem]>
    /// Finding a file can wait on a slow disk.
    private let disk = DispatchQueue(label: "local.padlark.shelf", qos: .userInitiated)

    var tool: IslandTool? {
        IslandTool(id: id, title: "Shelf", symbol: "tray") { [self] in AnyView(ShelfView(feature: self)) }
    }

    init(directory: URL = .applicationSupportDirectory.appending(path: "Padlark")) {
        store = Keeper(directory.appending(path: "shelf.json"))
        store.tell = { [weak self] in if self?.problem != $0 { self?.problem = $0 } }
    }

    func start(_ model: IslandModel) {
        if !store.loaded { items = store.load() ?? [] }
    }

    /// Also when the app quits.
    func stop() {
        leave()
        store.save()
    }

    /// Fills the shelf without a file, for rendering.
    func preview(_ items: [(ShelfItem, URL?)], drag: Drag = .none, problem: String? = nil) {
        self.items = items.map(\.0)
        places = Dictionary(uniqueKeysWithValues: items.map { ($0.0.id, $0.1) })
        (self.drag, self.problem) = (drag, problem)
    }

    /// A temporary file is left alone, so that what made it still saves it.
    func offer(_ files: [URL]) -> Bool {
        drag = files.contains(where: Shelf.isTemporary) ? .temporary : .welcome
        return drag == .welcome
    }

    func leave() { if drag != .none { drag = .none } }

    func take(_ files: [URL]) {
        let items = items
        disk.async { [weak self] in
            let result = Shelf.items(for: files, besides: items)
            let found = result.new.map { $0.locate()?.url }
            DispatchQueue.main.async {
                guard let self else { return }
                // Another drop may have brought the same file while this one was looked up.
                var here = Set(self.places.values.compactMap { $0.map(Shelf.key) })
                var new: [ShelfItem] = []
                for (item, url) in zip(result.new, found) where url.map({ here.insert(Shelf.key($0)).inserted }) ?? true {
                    self.places[item.id] = .some(url)
                    new.append(item)
                }
                if !new.isEmpty { self.keep(new + self.items) }
                if result.failed > 0 { self.problem = "\(result.failed) could not be added." }
            }
        }
    }

    /// Files move while the shelf is closed, so it looks each time it is shown.
    func look() {
        let items = items
        guard store.loaded, !items.isEmpty else { return }
        disk.async { [weak self] in
            var places: [UUID: URL?] = [:], fresh: [UUID: ShelfItem] = [:]
            for item in items {
                let found = item.locate()
                places[item.id] = .some(found?.url)
                if let found { fresh[item.id] = item.refreshed(at: found.url, stale: found.stale) }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                let merged = self.places.merging(places) { $1 }
                if merged != self.places { self.places = merged }
                let next = self.items.map { fresh[$0.id] ?? $0 }
                if next != self.items { self.keep(next) }
            }
        }
    }

    func remove(_ id: UUID) {
        places[id] = nil
        keep(items.filter { $0.id != id })
    }

    func clear() {
        places = [:]
        keep([])
    }

    private func keep(_ next: [ShelfItem]) {
        items = next
        store.keep(next)
    }
}

struct ShelfView: View {
    @ObservedObject var feature: ShelfFeature

    private var welcome: Bool { feature.drag == .welcome }

    var body: some View {
        ZStack {
            if feature.items.isEmpty { empty } else { files }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(white: 1, opacity: welcome ? 0.07 : 0))
            if feature.drag != .none || feature.items.isEmpty {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(welcome ? Ink.text : Color(white: 0.32),
                                  style: StrokeStyle(lineWidth: 1, dash: welcome ? [] : [5, 4]))
            }
        }
        .onAppear { feature.look() }
    }

    private var empty: some View {
        VStack(spacing: 4) {
            Image(systemName: "tray.and.arrow.down").font(.system(size: 24, weight: .light))
            Text(welcome ? "Let go to keep it here" : feature.drag == .temporary ? "Temporary file" : "Drop files here")
                .font(.system(size: 13, weight: .medium))
            Text(verbatim: message ?? "Originals stay where they are").font(.system(size: 11)).foregroundStyle(Ink.dim)
        }
    }

    private var message: String? {
        feature.drag == .temporary ? "Save it somewhere first, or it would soon vanish from here." : feature.problem
    }

    private var files: some View {
        VStack(spacing: 4) {
            row
            if let message {
                Text(verbatim: message).font(.system(size: 11)).foregroundStyle(Ink.dim).lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal, 8)
            }
        }
    }

    private var row: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 2) {
                    ForEach(feature.items) { item in
                        FileTile(name: (feature.places[item.id] ?? nil)?.lastPathComponent ?? item.name,
                                 state: state(item)) { feature.remove(item.id) }
                    }
                }
            }
            .frame(height: FileTile.height)
            .mask(EdgeFade())
            VStack(spacing: 6) {
                Text("\(feature.items.count)").font(.system(size: 15, weight: .medium)).monospacedDigit()
                    .accessibilityLabel("\(feature.items.count) files")
                SmallButton("Clear") { feature.clear() }
            }
            .frame(width: 58)
        }
    }

    private func state(_ item: ShelfItem) -> FileTile.State {
        switch feature.places[item.id] {
        case .some(.some(let url)): .ready(url)
        case .some(.none): .missing
        case .none: .pending
        }
    }
}
