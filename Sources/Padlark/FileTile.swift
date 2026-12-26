import AppKit
import PadCore
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

enum Ink {
    static let text = Color(white: 0.92), dim = Color(white: 0.60), tile = Color(white: 0.17)
}

/// A feature that takes files dropped on the notch or the open island.
protocol FileTaker: IslandFeature {
    /// Files are over the island. False leaves them with whoever drags them.
    func offer(_ files: [URL]) -> Bool
    /// They are no longer.
    func leave()
    func take(_ files: [URL])
}

/// Takes file drops for the whole island, around its SwiftUI view.
final class FileDropView: NSView {
    var taker: () -> FileTaker? = { nil }
    var moved: () -> Void = {}
    var done: () -> Void = {}
    /// Decided once, when the drag comes in.
    private var accepted = false

    init(around view: NSView) {
        super.init(frame: view.frame)
        view.autoresizingMask = [.width, .height]
        addSubview(view)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    /// Something that leaves the file where it is, whatever the other side offers.
    private func operation(_ info: NSDraggingInfo) -> NSDragOperation {
        guard accepted, taker() != nil else { return [] }
        return [.link, .copy].first { info.draggingSourceOperationMask.contains($0) } ?? []
    }

    private func files(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    override func draggingEntered(_ info: NSDraggingInfo) -> NSDragOperation {
        let files = files(info)
        // Files from the island itself are already here.
        accepted = info.draggingSource == nil && !files.isEmpty && taker()?.offer(files) == true
        moved()
        return operation(info)
    }

    override func draggingUpdated(_ info: NSDraggingInfo) -> NSDragOperation {
        moved()
        return operation(info)
    }

    override func draggingExited(_ info: NSDraggingInfo?) {
        accepted = false
        taker()?.leave()
        moved()
    }

    override func performDragOperation(_ info: NSDraggingInfo) -> Bool {
        let files = files(info)
        guard operation(info) != [], !files.isEmpty else { return false }
        taker()?.take(files)
        return true
    }

    override func draggingEnded(_ info: NSDraggingInfo) {
        accepted = false
        taker()?.leave()
        // The button is still going up.
        DispatchQueue.main.async { [weak self] in self?.done() }
    }
}

/// Opening and revealing, never more than that.
enum FileOpener {
    static func open(_ url: URL) {
        NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if error != nil { DispatchQueue.main.async { NSSound.beep() } }
        }
    }

    static func reveal(_ url: URL) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
}

/// A file: click to open, drag it out, small buttons under the pointer.
struct FileTile: View {
    /// `pending`: not looked for yet, so there is nothing to open or drag.
    enum State: Equatable { case ready(URL), pending, missing, downloading(Double?) }

    static let height: CGFloat = 100
    let name: String
    let state: State
    /// When its contents last changed, if known: its picture is drawn again.
    var changed: Date?
    /// Takes the file off the list. Nil where that is not possible.
    var remove: (() -> Void)?
    /// Drawn as if under the pointer, for rendering to a file.
    var hovered = false
    @SwiftUI.State private var over = false

    private var url: URL? { if case .ready(let url) = state { url } else { nil } }
    private var note: String? {
        switch state {
        case .ready, .pending: nil
        case .missing: "Missing"
        case .downloading(let fraction): fraction.map { "\(Int($0 * 100))%" } ?? "Downloading"
        }
    }

    var body: some View {
        let over = over || hovered
        ZStack(alignment: .top) {
            VStack(spacing: 5) {
                picture.frame(width: 56, height: 56)
                VStack(spacing: 0) {
                    // Verbatim: any text can be in a file name.
                    Text(verbatim: name).lineLimit(note == nil ? 2 : 1).truncationMode(.middle)
                        .multilineTextAlignment(.center)
                    if let note { Text(note).foregroundStyle(Ink.dim).monospacedDigit() }
                }
                .font(.system(size: 11))
                .foregroundStyle(state == .missing ? Ink.dim : Ink.text)
            }
            .padding(.top, 7).padding(.horizontal, 4)
            .accessibilityHidden(true)
            FileGrip(name: note.map { "\(name), \($0)" } ?? name, url: url, remove: remove)
            if over {
                HStack {
                    if let url { small("magnifyingglass", "Show in Finder") { FileOpener.reveal(url) } }
                    Spacer()
                    if let remove { small("xmark", "Remove from Shelf", remove) }
                }
                .padding(4)
            }
        }
        .frame(width: 88, height: Self.height, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(over ? Ink.tile : .clear))
        .onHover { self.over = $0 }
        .help(name)
    }

    @ViewBuilder private var picture: some View {
        switch state {
        case .ready(let url): FileIcon(url: url, changed: changed).id(url)
        case .pending: FileIcon.placeholder(URL(fileURLWithPath: name)).resizable().scaledToFit().opacity(0.6)
        case .missing:
            RoundedRectangle(cornerRadius: 6).strokeBorder(Ink.dim, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .overlay(Image(systemName: "questionmark").font(.system(size: 18)).foregroundStyle(Ink.dim))
                .padding(.horizontal, 6).padding(.vertical, 2)
        case .downloading(let fraction):
            ZStack {
                Circle().stroke(Ink.tile, lineWidth: 3)
                Circle().trim(from: 0, to: fraction ?? 0).stroke(Ink.text, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: "arrow.down").font(.system(size: 17, weight: .medium))
            }
            .padding(6)
        }
    }

    private func small(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(Ink.text)
                .frame(width: 18, height: 18).background(Circle().fill(Color(white: 0.32)))
        }
        .buttonStyle(Pressable())
        .help(title)
        .accessibilityLabel(title)
    }
}

/// The file type's icon at once, then the file's own picture.
private struct FileIcon: View {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 100
        return cache
    }()

    let url: URL
    let changed: Date?
    @State private var image: NSImage?

    var body: some View {
        (image.map { Image(nsImage: $0) } ?? Self.placeholder(url))
            .resizable().scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .task(id: changed) {
                // An edited file is a new picture.
                guard let key = await Self.key(url) else { return }
                if let known = Self.cache.object(forKey: key as NSString) { return image = known }
                let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 56, height: 56), scale: 2,
                                                           representationTypes: .all)
                guard let found = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else { return }
                Self.cache.setObject(found.nsImage, forKey: key as NSString)
                image = found.nsImage
            }
    }

    /// Off the main thread, since a disk can be slow. Nil when the file is gone.
    private static func key(_ url: URL) async -> String? {
        await Task.detached {
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            return (attributes?[.modificationDate] as? Date).map { "\($0.timeIntervalSinceReferenceDate) \(url.path)" }
        }.value
    }

    /// From the name alone, without touching the disk.
    static func placeholder(_ url: URL) -> Image {
        Image(nsImage: NSWorkspace.shared.icon(for: url.hasDirectoryPath ? .folder : UTType(filenameExtension: url.pathExtension) ?? .data))
    }
}

/// The part of a tile that takes the mouse: a click opens, a drag carries the file
/// to another app, a right click has the rest. SwiftUI's own drag offers no say in
/// what the other side may do with the file.
private struct FileGrip: NSViewRepresentable {
    let name: String
    let url: URL?
    let remove: (() -> Void)?

    func makeNSView(context: Context) -> Grip { Grip() }

    func updateNSView(_ view: Grip, context: Context) {
        (view.url, view.remove) = (url, remove)
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.button)
        view.setAccessibilityLabel(name)
    }

    final class Grip: NSView, NSDraggingSource {
        var url: URL?
        var remove: (() -> Void)?
        private var press: NSEvent?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { press = event }

        override func mouseUp(with event: NSEvent) {
            defer { press = nil }
            if press != nil, bounds.contains(convert(event.locationInWindow, from: nil)) { open() }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let press, let url else { return }
            let from = press.locationInWindow, to = event.locationInWindow
            guard hypot(to.x - from.x, to.y - from.y) > 4 else { return }
            self.press = nil
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let place = convert(from, from: nil)
            item.setDraggingFrame(NSRect(x: place.x - 20, y: place.y - 20, width: 40, height: 40),
                                  contents: NSWorkspace.shared.icon(forFile: url.path))
            beginDraggingSession(with: [item], event: press, source: self)
        }

        /// A copy or an alias. Not `.generic`, which may be taken as a move.
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? [.copy, .link] : []
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = NSMenu()
            if url != nil {
                menu.addItem(withTitle: "Open", action: #selector(open), keyEquivalent: "").target = self
                menu.addItem(withTitle: "Show in Finder", action: #selector(reveal), keyEquivalent: "").target = self
            }
            if remove != nil {
                menu.addItem(withTitle: "Remove from Shelf", action: #selector(takeOff), keyEquivalent: "").target = self
            }
            return menu.items.isEmpty ? nil : menu
        }

        override func accessibilityPerformPress() -> Bool {
            open()
            return url != nil
        }

        @objc private func open() { url.map(FileOpener.open) }
        @objc private func reveal() { url.map(FileOpener.reveal) }
        @objc private func takeOff() { remove?() }
    }
}

/// Lets a scrolling list run out softly at its far edge.
struct EdgeFade: View {
    var axis = Axis.horizontal

    var body: some View {
        if axis == .horizontal {
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 16)
            }
        } else {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 10)
            }
        }
    }
}

/// A symbol with a line or two beside it, for a tool with nothing to list.
struct ToolMessage<Actions: View>: View {
    let symbol, title, text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 26, weight: .light)).foregroundStyle(Ink.dim).frame(width: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(text).font(.system(size: 11)).foregroundStyle(Ink.dim).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) { actions }.padding(.top, 4)
            }
        }
        .frame(maxWidth: 370)
    }
}

struct SmallButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, _ action: @escaping () -> Void) { (self.title, self.action) = (title, action) }

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(Ink.text)
                .padding(.horizontal, 10).frame(height: 22).background(Capsule().fill(Ink.tile))
        }
        .buttonStyle(Pressable())
    }
}
